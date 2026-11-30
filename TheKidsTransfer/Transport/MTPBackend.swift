import Foundation

private final class MTPProgressBox {
    let handler: (UInt64, UInt64) -> Bool
    init(_ handler: @escaping (UInt64, UInt64) -> Bool) {
        self.handler = handler
    }
}

private let mtpProgressBridge: LIBMTP_progressfunc_t = { sent, total, data in
    guard let data = data else { return 0 }
    let box = Unmanaged<MTPProgressBox>.fromOpaque(data).takeUnretainedValue()
    return box.handler(sent, total) ? 0 : 1
}

/// Holds an open MTP device whose storage is not exposed yet (e.g. tablet screen locked).
/// Keeping the session open lets us poll `LIBMTP_Get_Storage` without repeatedly calling
/// `LIBMTP_Release_Device` (which triggers `libusb_reset_device` / USB re-enumeration on macOS).
final class PendingMTPSession {
    let deviceName: String
    private var device: UnsafeMutablePointer<LIBMTP_mtpdevice_t>?

    init(device: UnsafeMutablePointer<LIBMTP_mtpdevice_t>, deviceName: String) {
        self.device = device
        self.deviceName = deviceName
    }

    deinit {
        close()
    }

    enum StorageCheckResult {
        case promoted(MTPBackend)
        case stillLocked
        case disconnected
    }

    func checkStorage() -> StorageCheckResult {
        guard let dev = device else { return .disconnected }
        LIBMTP_Clear_Errorstack(dev)
        let rc = LIBMTP_Get_Storage(dev, Int32(LIBMTP_STORAGE_SORTBY_NOTSORTED))
        if rc == 0, dev.pointee.storage != nil {
            self.device = nil
            return .promoted(MTPBackend(device: dev))
        }
        // Check if USB link actually died vs simply 0 storages returned.
        if let stack = LIBMTP_Get_Errorstack(dev) {
            let errCode = stack.pointee.errornumber
            LIBMTP_Clear_Errorstack(dev)
            if errCode == LIBMTP_ERROR_NO_DEVICE_ATTACHED || errCode == LIBMTP_ERROR_CONNECTING {
                close()
                return .disconnected
            }
        }
        return .stillLocked
    }

    func close() {
        if let dev = device {
            LIBMTP_Release_Device(dev)
            device = nil
        }
    }
}

enum MTPOpenOutcome {
    case connected(MTPBackend)
    case lockedNoStorage(PendingMTPSession)
    case busyClaimed(deviceName: String)
    case noDevice
}

/// Native USB MTP backend backed by embedded libmtp + libusb.
/// All calls must run on a single serial queue (libmtp is not thread-safe).
final class MTPBackend: TabletTransport {
    private static let mtpInitOnce: Void = {
        LIBMTP_Init()
    }()

    private static let rootObjectID: UInt32 = 0xFFFF_FFFF

    let transportKind: TransportKind = .mtp
    private(set) var deviceName: String = "TheKids Tablet"

    private var device: UnsafeMutablePointer<LIBMTP_mtpdevice_t>?
    private var defaultStorageId: UInt32 = 0
    /// Lowercased normalized path -> MTP folder object ID.
    private var folderIdCache: [String: UInt32] = ["/": rootObjectID]

    private struct CachedEntry {
        let itemId: UInt32
        let isFolder: Bool
        let size: UInt64
    }

    private var isInBatch = false
    /// Lowercased dir path -> (lowercased filename -> CachedEntry), populated on demand during a batch upload.
    private var batchChildrenCache: [String: [String: CachedEntry]] = [:]
    private var cachedFreeBytes: UInt64?

    static func openFirstAvailable() -> MTPOpenOutcome {
        _ = mtpInitOnce
        var rawdevs: UnsafeMutablePointer<LIBMTP_raw_device_t>?
        var numdevs: Int32 = 0
        let err = LIBMTP_Detect_Raw_Devices(&rawdevs, &numdevs)
        guard err == LIBMTP_ERROR_NONE, numdevs > 0, let rawdevs = rawdevs else {
            if let rawdevs = rawdevs { free(rawdevs) }
            return .noDevice
        }
        defer { free(rawdevs) }

        var lockedCandidate: PendingMTPSession?
        var busyName: String?

        for i in 0..<Int(numdevs) {
            let raw = rawdevs[i]
            let rawName = raw.device_entry.product.map { String(cString: $0) }
                ?? raw.device_entry.vendor.map { String(cString: $0) }
                ?? "TheKids Tablet"

            // Open uncached so connecting takes <0.5s instead of walking every file on the pad.
            guard let dev = LIBMTP_Open_Raw_Device_Uncached(&rawdevs[i]) else {
                if busyName == nil { busyName = rawName }
                continue
            }

            LIBMTP_Clear_Errorstack(dev)
            let storageErr = LIBMTP_Get_Storage(dev, Int32(LIBMTP_STORAGE_SORTBY_NOTSORTED))
            if storageErr == 0, dev.pointee.storage != nil {
                lockedCandidate?.close()
                return .connected(MTPBackend(device: dev))
            }

            // Device opened over MTP, but 0 storages are exposed (screen locked or charging-only MTP).
            if lockedCandidate == nil {
                let name = readDeviceName(dev)
                lockedCandidate = PendingMTPSession(device: dev, deviceName: name)
            } else {
                LIBMTP_Release_Device(dev)
            }
        }

        if let locked = lockedCandidate {
            return .lockedNoStorage(locked)
        }
        if let busyName {
            return .busyClaimed(deviceName: busyName)
        }
        return .noDevice
    }

    fileprivate init(device: UnsafeMutablePointer<LIBMTP_mtpdevice_t>) {
        self.device = device
        self.defaultStorageId = device.pointee.storage?.pointee.id ?? 0
        self.deviceName = Self.readDeviceName(device)
    }

    deinit {
        close()
    }

    func close() {
        if let dev = device {
            LIBMTP_Release_Device(dev)
            device = nil
        }
        invalidateCaches()
    }

    func beginBatchTransfer() {
        isInBatch = true
        batchChildrenCache.removeAll()
        if let vol = try? storageVolume() {
            cachedFreeBytes = vol.freeBytes
        } else {
            cachedFreeBytes = nil
        }
    }

    func endBatchTransfer() {
        isInBatch = false
        batchChildrenCache.removeAll()
        cachedFreeBytes = nil
    }

    func isAlive() -> Bool {
        guard let dev = device else { return false }
        LIBMTP_Clear_Errorstack(dev)
        let rc = LIBMTP_Get_Storage(dev, Int32(LIBMTP_STORAGE_SORTBY_NOTSORTED))
        if rc != 0 || dev.pointee.storage == nil {
            LIBMTP_Clear_Errorstack(dev)
            return false
        }
        return true
    }

    func storageVolume() throws -> StorageVolume? {
        guard let dev = device else { throw TransportError.disconnected }
        LIBMTP_Clear_Errorstack(dev)
        let rc = LIBMTP_Get_Storage(dev, Int32(LIBMTP_STORAGE_SORTBY_NOTSORTED))
        if rc != 0 {
            let msg = consumeErrorMessage(dev)
            throw msg.isEmpty ? TransportError.disconnected : TransportError.operationFailed(msg)
        }
        guard let storage = dev.pointee.storage else { return nil }
        defaultStorageId = storage.pointee.id
        cachedFreeBytes = storage.pointee.FreeSpaceInBytes
        let desc = storage.pointee.StorageDescription.map { String(cString: $0) } ?? "Tablet Storage"
        return StorageVolume(
            id: storage.pointee.id,
            name: desc.isEmpty ? "Tablet Storage" : desc,
            capacityBytes: storage.pointee.MaxCapacity,
            freeBytes: storage.pointee.FreeSpaceInBytes
        )
    }

    func listDirectory(path: String) throws -> [TabletItem] {
        let normalized = TabletItem.normalizePath(path)
        guard let parentId = try resolveFolderId(path: normalized, createIfMissing: false) else {
            throw TransportError.notFound(normalized)
        }
        return try rawChildren(parentId: parentId, parentPath: normalized)
            .filter { StorageFilter.isVisible(name: $0.name, isFolder: $0.isFolder, parentPath: normalized) }
            .sorted(by: Self.defaultSort)
    }

    func ensureFolder(path: String) throws {
        let normalized = TabletItem.normalizePath(path)
        guard try resolveFolderId(path: normalized, createIfMissing: true) != nil else {
            throw TransportError.operationFailed("Could not create folder \(normalized).")
        }
    }

    func uploadFile(
        localURL: URL,
        toDirectoryPath: String,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws {
        guard let dev = device else { throw TransportError.disconnected }
        if !onProgress(0, 0) { throw TransportError.cancelled }

        // Resolve symlinks and verify readability BEFORE modifying anything on the tablet.
        let resolvedURL = localURL.resolvingSymlinksInPath()
        let readHandle: FileHandle
        do {
            readHandle = try FileHandle(forReadingFrom: resolvedURL)
            try? readHandle.close()
        } catch {
            throw TransportError.operationFailed("Cannot read “\(localURL.lastPathComponent)” on your Mac.")
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.path)
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0

        let dirPath = TabletItem.normalizePath(toDirectoryPath)
        guard let parentId = try resolveFolderId(path: dirPath, createIfMissing: true) else {
            throw TransportError.operationFailed("Could not open folder \(dirPath) on the tablet.")
        }

        let filename = localURL.lastPathComponent
        let dirKey = dirPath.lowercased()
        let nameKey = filename.lowercased()

        // Use per-batch directory cache so dropping many files is O(1) instead of O(N^2) USB metadata queries.
        var dirMap: [String: CachedEntry]
        if isInBatch, let cached = batchChildrenCache[dirKey] {
            dirMap = cached
        } else {
            let children = try rawChildren(parentId: parentId, parentPath: dirPath)
            dirMap = Dictionary(
                uniqueKeysWithValues: children.map {
                    ($0.name.lowercased(), CachedEntry(itemId: $0.mtpObjectId, isFolder: $0.isFolder, size: $0.size))
                }
            )
            if isInBatch {
                batchChildrenCache[dirKey] = dirMap
            }
        }

        let existingMatch = dirMap[nameKey]
        if let existing = existingMatch, existing.isFolder {
            throw TransportError.operationFailed("A folder named “\(filename)” already exists on the tablet.")
        }

        // Check free space BEFORE sending (if replacing, temporary file needs `size` free until swap completes).
        let freeBytes: UInt64?
        if let cached = cachedFreeBytes {
            freeBytes = cached
        } else {
            freeBytes = (try? storageVolume())?.freeBytes
        }
        if let free = freeBytes, free > 0, size > free {
            throw TransportError.insufficientSpace(required: size, available: free)
        }

        if let existing = existingMatch {
            // Safe recoverable replacement:
            // 1) Upload new content under a hidden temp name (.part is ignored by ReadMe BookScanner).
            // 2) Rename old -> backup, rename temp -> target, delete backup.
            // 3) If rename fails, restore old and delete temp so the original is never lost.
            let token = String(UUID().uuidString.prefix(8))
            let tempName = ".tkos-tmp-\(token).part"
            let backupName = ".tkos-bak-\(token).part"

            let uploadedId = try sendRawFile(
                dev: dev,
                localPath: resolvedURL.path,
                remoteFilename: tempName,
                displayFilename: filename,
                parentId: parentId,
                size: size,
                onProgress: onProgress
            )

            // Rename existing file to backup name.
            let renamedOld = renameMTPObject(dev: dev, itemId: existing.itemId, parentId: parentId, newName: backupName)
            if renamedOld {
                // Rename newly uploaded file into final target name.
                if renameMTPObject(dev: dev, itemId: uploadedId, parentId: parentId, newName: filename) {
                    // Clean up backup copy.
                    LIBMTP_Clear_Errorstack(dev)
                    _ = LIBMTP_Delete_Object(dev, existing.itemId)
                    LIBMTP_Clear_Errorstack(dev)
                    updateBatchCacheAfterUpload(dirKey: dirKey, nameKey: nameKey, newId: uploadedId, size: size, replacedOldSize: existing.size)
                    return
                } else {
                    // Roll back backup -> original name, remove temp upload.
                    _ = renameMTPObject(dev: dev, itemId: existing.itemId, parentId: parentId, newName: filename)
                    LIBMTP_Clear_Errorstack(dev)
                    _ = LIBMTP_Delete_Object(dev, uploadedId)
                    LIBMTP_Clear_Errorstack(dev)
                    throw TransportError.operationFailed("Could not replace “\(filename)” on the tablet; the original file was preserved.")
                }
            } else {
                // MTP responder does not support SetObjectPropValue(ObjectFileName).
                // Preserve existing file safely rather than risking silent loss.
                LIBMTP_Clear_Errorstack(dev)
                _ = LIBMTP_Delete_Object(dev, uploadedId)
                LIBMTP_Clear_Errorstack(dev)
                throw TransportError.operationFailed("“\(filename)” already exists on the tablet and could not be safely replaced. Delete it first to overwrite.")
            }
        } else {
            // Brand new file: upload directly under temp `.part` name so interrupted transfers
            // are never half-indexed by ReadMe, then rename into place (with fallback to direct name).
            let token = String(UUID().uuidString.prefix(8))
            let tempName = ".tkos-tmp-\(token).part"
            let uploadedId = try sendRawFile(
                dev: dev,
                localPath: resolvedURL.path,
                remoteFilename: tempName,
                displayFilename: filename,
                parentId: parentId,
                size: size,
                onProgress: onProgress
            )
            if renameMTPObject(dev: dev, itemId: uploadedId, parentId: parentId, newName: filename) {
                updateBatchCacheAfterUpload(dirKey: dirKey, nameKey: nameKey, newId: uploadedId, size: size, replacedOldSize: 0)
            } else {
                // Fallback for MTP responders that don't support rename on brand-new files:
                // remove temp and send directly under final name.
                LIBMTP_Clear_Errorstack(dev)
                _ = LIBMTP_Delete_Object(dev, uploadedId)
                LIBMTP_Clear_Errorstack(dev)
                let directId = try sendRawFile(
                    dev: dev,
                    localPath: resolvedURL.path,
                    remoteFilename: filename,
                    displayFilename: filename,
                    parentId: parentId,
                    size: size,
                    onProgress: onProgress
                )
                updateBatchCacheAfterUpload(dirKey: dirKey, nameKey: nameKey, newId: directId, size: size, replacedOldSize: 0)
            }
        }
    }

    func downloadItem(
        _ item: TabletItem,
        toLocalDirectory: URL,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws {
        guard let dev = device else { throw TransportError.disconnected }
        if !onProgress(0, item.size) { throw TransportError.cancelled }

        if item.isFolder {
            let destDir = toLocalDirectory.appendingPathComponent(item.name)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let children = try listDirectory(path: item.path)
            for child in children {
                if !onProgress(0, child.size) { throw TransportError.cancelled }
                try downloadItem(child, toLocalDirectory: destDir, onProgress: onProgress)
            }
            return
        }

        let staged = try SafeLocalFileTransfer.prepareStagedFile(in: toLocalDirectory, filename: item.name)
        var committed = false
        defer {
            if !committed {
                SafeLocalFileTransfer.cleanupTempFile(staged.tempURL)
            }
        }

        let box = MTPProgressBox(onProgress)
        let unmanaged = Unmanaged.passRetained(box)
        defer { unmanaged.release() }

        LIBMTP_Clear_Errorstack(dev)
        let rc = LIBMTP_Get_File_To_File(
            dev,
            item.mtpObjectId,
            staged.tempURL.path,
            mtpProgressBridge,
            unmanaged.toOpaque()
        )
        if rc != 0 {
            let errMsg = consumeErrorMessage(dev)
            if !onProgress(0, item.size) {
                throw TransportError.cancelled
            }
            if !isAlive() {
                throw TransportError.disconnected
            }
            throw TransportError.operationFailed(
                errMsg.isEmpty ? "Could not copy “\(item.name)” from the tablet." : "Could not copy “\(item.name)”: \(errMsg)"
            )
        }

        try SafeLocalFileTransfer.commitStagedFile(staged, modificationDate: item.modificationDate)
        committed = true
    }

    func deleteItem(_ item: TabletItem) throws {
        guard let dev = device else { throw TransportError.disconnected }
        if item.isProtectedRootFolder {
            throw TransportError.protectedFolder(item.name)
        }

        if item.isFolder {
            try deleteFolderRecursively(dev: dev, folderId: item.mtpObjectId, folderPath: item.path)
        } else {
            LIBMTP_Clear_Errorstack(dev)
            let rc = LIBMTP_Delete_Object(dev, item.mtpObjectId)
            if rc != 0 {
                let errMsg = consumeErrorMessage(dev)
                if !isAlive() { throw TransportError.disconnected }
                throw TransportError.operationFailed(
                    errMsg.isEmpty ? "Could not delete “\(item.name)”." : "Could not delete “\(item.name)”: \(errMsg)"
                )
            }
        }

        evictCaches(for: item)
    }

    // MARK: - Internals

    private func sendRawFile(
        dev: UnsafeMutablePointer<LIBMTP_mtpdevice_t>,
        localPath: String,
        remoteFilename: String,
        displayFilename: String,
        parentId: UInt32,
        size: UInt64,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws -> UInt32 {
        guard let fileInfo = LIBMTP_new_file_t() else {
            throw TransportError.operationFailed("Out of memory preparing upload.")
        }
        defer { LIBMTP_destroy_file_t(fileInfo) }

        fileInfo.pointee.filename = strdup(remoteFilename)
        fileInfo.pointee.parent_id = parentId
        fileInfo.pointee.storage_id = defaultStorageId
        fileInfo.pointee.filetype = Self.mtpFileType(for: displayFilename)
        fileInfo.pointee.filesize = size

        let box = MTPProgressBox(onProgress)
        let unmanaged = Unmanaged.passRetained(box)
        defer { unmanaged.release() }

        LIBMTP_Clear_Errorstack(dev)
        let rc = LIBMTP_Send_File_From_File(
            dev,
            localPath,
            fileInfo,
            mtpProgressBridge,
            unmanaged.toOpaque()
        )
        if rc != 0 {
            let errMsg = consumeErrorMessage(dev)
            // Clean up any partial object handle if libmtp received one before failing/cancelling.
            if fileInfo.pointee.item_id != 0 {
                LIBMTP_Clear_Errorstack(dev)
                _ = LIBMTP_Delete_Object(dev, fileInfo.pointee.item_id)
                LIBMTP_Clear_Errorstack(dev)
            }
            if !onProgress(0, size) {
                throw TransportError.cancelled
            }
            if errMsg.localizedCaseInsensitiveContains("storage full") || errMsg.localizedCaseInsensitiveContains("no space") {
                throw TransportError.operationFailed("The tablet storage is full while copying “\(displayFilename)”.")
            }
            if !isAlive() {
                throw TransportError.disconnected
            }
            throw TransportError.operationFailed(
                errMsg.isEmpty ? "Could not copy “\(displayFilename)” to the tablet." : "Could not copy “\(displayFilename)”: \(errMsg)"
            )
        }
        return fileInfo.pointee.item_id
    }

    private func renameMTPObject(
        dev: UnsafeMutablePointer<LIBMTP_mtpdevice_t>,
        itemId: UInt32,
        parentId: UInt32,
        newName: String
    ) -> Bool {
        guard itemId != 0, let fileMeta = LIBMTP_new_file_t() else { return false }
        defer { LIBMTP_destroy_file_t(fileMeta) }
        fileMeta.pointee.item_id = itemId
        fileMeta.pointee.parent_id = parentId
        fileMeta.pointee.storage_id = defaultStorageId
        LIBMTP_Clear_Errorstack(dev)
        let rc = newName.withCString { cStr in
            LIBMTP_Set_File_Name(dev, fileMeta, cStr)
        }
        if rc != 0 {
            LIBMTP_Clear_Errorstack(dev)
            return false
        }
        return true
    }

    private func deleteFolderRecursively(
        dev: UnsafeMutablePointer<LIBMTP_mtpdevice_t>,
        folderId: UInt32,
        folderPath: String
    ) throws {
        // Delete children bottom-up so MTP responders never leave descendants orphaned.
        let children = try rawChildren(parentId: folderId, parentPath: folderPath)
        for child in children {
            if child.isFolder {
                try deleteFolderRecursively(dev: dev, folderId: child.mtpObjectId, folderPath: child.path)
            } else {
                LIBMTP_Clear_Errorstack(dev)
                let rc = LIBMTP_Delete_Object(dev, child.mtpObjectId)
                if rc != 0 {
                    let errMsg = consumeErrorMessage(dev)
                    if !isAlive() { throw TransportError.disconnected }
                    throw TransportError.operationFailed(
                        errMsg.isEmpty ? "Could not delete “\(child.name)”." : "Could not delete “\(child.name)”: \(errMsg)"
                    )
                }
            }
        }
        LIBMTP_Clear_Errorstack(dev)
        let rc = LIBMTP_Delete_Object(dev, folderId)
        if rc != 0 {
            let errMsg = consumeErrorMessage(dev)
            if !isAlive() { throw TransportError.disconnected }
            throw TransportError.operationFailed(
                errMsg.isEmpty ? "Could not delete folder “\((folderPath as NSString).lastPathComponent)”." : errMsg
            )
        }
    }

    private func updateBatchCacheAfterUpload(
        dirKey: String,
        nameKey: String,
        newId: UInt32,
        size: UInt64,
        replacedOldSize: UInt64
    ) {
        if isInBatch {
            var map = batchChildrenCache[dirKey] ?? [:]
            map[nameKey] = CachedEntry(itemId: newId, isFolder: false, size: size)
            batchChildrenCache[dirKey] = map
        }
        if let free = cachedFreeBytes {
            let netDelta = size > replacedOldSize ? size - replacedOldSize : 0
            cachedFreeBytes = free > netDelta ? free - netDelta : 0
        }
    }

    private func evictCaches(for item: TabletItem) {
        let lowerPath = TabletItem.normalizePath(item.path).lowercased()
        let parentLower = TabletItem.normalizePath((item.path as NSString).deletingLastPathComponent).lowercased()
        batchChildrenCache[parentLower]?.removeValue(forKey: item.name.lowercased())

        if item.isFolder {
            folderIdCache = folderIdCache.filter { key, _ in
                key != lowerPath && !key.hasPrefix(lowerPath + "/")
            }
            batchChildrenCache = batchChildrenCache.filter { key, _ in
                key != lowerPath && !key.hasPrefix(lowerPath + "/")
            }
        }
    }

    private func invalidateCaches() {
        folderIdCache = ["/": Self.rootObjectID]
        batchChildrenCache.removeAll()
        cachedFreeBytes = nil
    }

    private func resolveFolderId(path: String, createIfMissing: Bool) throws -> UInt32? {
        let normalized = TabletItem.normalizePath(path)
        let key = normalized.lowercased()
        if key == "/" { return Self.rootObjectID }
        if let cached = folderIdCache[key] {
            return cached
        }

        guard let dev = device else { throw TransportError.disconnected }
        let parts = normalized.split(separator: "/").map(String.init)
        var currentPath = "/"
        var currentId = Self.rootObjectID

        for part in parts {
            let nextPath = TabletItem.joinPath(currentPath, part)
            let nextKey = nextPath.lowercased()
            if let cached = folderIdCache[nextKey] {
                currentId = cached
                currentPath = nextPath
                continue
            }

            let children = try rawChildren(parentId: currentId, parentPath: currentPath)
            if let existing = children.first(where: { $0.isFolder && $0.name.caseInsensitiveCompare(part) == .orderedSame }) {
                folderIdCache[nextKey] = existing.mtpObjectId
                currentId = existing.mtpObjectId
                currentPath = nextPath
            } else if createIfMissing {
                guard let nameCopy = strdup(part) else {
                    throw TransportError.operationFailed("Out of memory creating folder.")
                }
                LIBMTP_Clear_Errorstack(dev)
                let createdId = LIBMTP_Create_Folder(dev, nameCopy, currentId, defaultStorageId)
                free(nameCopy)
                guard createdId != 0 else {
                    let errMsg = consumeErrorMessage(dev)
                    if !isAlive() { throw TransportError.disconnected }
                    throw TransportError.operationFailed(
                        errMsg.isEmpty ? "Could not create folder “\(part)”." : "Could not create folder “\(part)”: \(errMsg)"
                    )
                }
                folderIdCache[nextKey] = createdId
                if isInBatch {
                    var map = batchChildrenCache[currentPath.lowercased()] ?? [:]
                    map[part.lowercased()] = CachedEntry(itemId: createdId, isFolder: true, size: 0)
                    batchChildrenCache[currentPath.lowercased()] = map
                }
                currentId = createdId
                currentPath = nextPath
            } else {
                return nil
            }
        }
        return currentId
    }

    private func rawChildren(parentId: UInt32, parentPath: String) throws -> [TabletItem] {
        guard let dev = device else { throw TransportError.disconnected }
        LIBMTP_Clear_Errorstack(dev)
        var cursor = LIBMTP_Get_Files_And_Folders(dev, defaultStorageId, parentId)

        if cursor == nil {
            // Distinguish genuine empty folder from MTP/USB transport error via libmtp's errorstack.
            if let stack = LIBMTP_Get_Errorstack(dev) {
                let errText = stack.pointee.error_text.map { String(cString: $0) } ?? ""
                LIBMTP_Clear_Errorstack(dev)
                invalidateCaches()
                if !isAlive() {
                    throw TransportError.disconnected
                }
                throw TransportError.operationFailed(
                    errText.isEmpty ? "Could not read folder \(parentPath)." : errText
                )
            }
            return []
        }

        var items: [TabletItem] = []
        while let f = cursor {
            let name = f.pointee.filename.map { String(cString: $0) } ?? "(unknown)"
            let isFolder = f.pointee.filetype == LIBMTP_FILETYPE_FOLDER
            let modDate = f.pointee.modificationdate > 0
                ? Date(timeIntervalSince1970: TimeInterval(f.pointee.modificationdate))
                : nil
            let fullPath = TabletItem.joinPath(parentPath, name)
            if isFolder {
                folderIdCache[fullPath.lowercased()] = f.pointee.item_id
            }
            items.append(
                TabletItem(
                    id: "mtp:\(f.pointee.item_id)",
                    name: name,
                    path: fullPath,
                    size: f.pointee.filesize,
                    isFolder: isFolder,
                    modificationDate: modDate,
                    mtpObjectId: f.pointee.item_id,
                    storageId: f.pointee.storage_id
                )
            )
            let next = f.pointee.next
            LIBMTP_destroy_file_t(f)
            cursor = next
        }
        return items
    }

    private func consumeErrorMessage(_ dev: UnsafeMutablePointer<LIBMTP_mtpdevice_t>) -> String {
        var parts: [String] = []
        var err = LIBMTP_Get_Errorstack(dev)
        while let node = err {
            if let text = node.pointee.error_text {
                let str = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !str.isEmpty { parts.append(str) }
            }
            err = node.pointee.next
        }
        LIBMTP_Clear_Errorstack(dev)
        return parts.last ?? ""
    }

    private static func readDeviceName(_ dev: UnsafeMutablePointer<LIBMTP_mtpdevice_t>) -> String {
        if let rawModel = LIBMTP_Get_Modelname(dev) {
            let model = String(cString: rawModel).trimmingCharacters(in: .whitespacesAndNewlines)
            free(rawModel)
            if !model.isEmpty { return model }
        }
        if let rawFriendly = LIBMTP_Get_Friendlyname(dev) {
            let friendly = String(cString: rawFriendly).trimmingCharacters(in: .whitespacesAndNewlines)
            free(rawFriendly)
            if !friendly.isEmpty { return friendly }
        }
        return "TheKids Tablet"
    }

    private static func mtpFileType(for filename: String) -> LIBMTP_filetype_t {
        switch (filename as NSString).pathExtension.lowercased() {
        case "mp4", "m4v": return LIBMTP_FILETYPE_MP4
        case "mp3": return LIBMTP_FILETYPE_MP3
        case "jpg", "jpeg": return LIBMTP_FILETYPE_JPEG
        case "png": return LIBMTP_FILETYPE_PNG
        default: return LIBMTP_FILETYPE_UNKNOWN
        }
    }

    private static func defaultSort(_ a: TabletItem, _ b: TabletItem) -> Bool {
        if a.isFolder != b.isFolder { return a.isFolder }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}
