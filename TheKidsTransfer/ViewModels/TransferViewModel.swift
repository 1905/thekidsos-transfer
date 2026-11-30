import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class TransferViewModel {
    var connectionState: ConnectionState = .waitingForCable
    var storage: StorageVolume?
    var currentPath: String = "/Books"
    var items: [TabletItem] = []
    var selection: Set<TabletItem.ID> = []
    var searchQuery: String = "" {
        didSet {
            pruneSelectionToFiltered()
        }
    }
    var isLoadingDirectory: Bool = false
    var transferProgress: TransferProgressInfo?
    var banner: StatusBanner?
    var showNewFolderSheet: Bool = false
    var showDeleteConfirmation: Bool = false

    private let transportQueue = DispatchQueue(label: "com.thekidscomputer.transfer.transport")
    private let usbWatcher = USBWatcher()
    private var transport: TabletTransport?
    private var pendingMTPSession: PendingMTPSession?
    private var pollTimer: Timer?
    private var bannerDismissWorkItem: DispatchWorkItem?
    private var hasStarted = false

    private let stateLock = NSLock()
    private var _cancelRequested = false
    private var _probeScheduled = false
    private var _connectionToken: UInt64 = 0
    private var _navigationToken: UInt64 = 0

    var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    var isTransferring: Bool {
        transferProgress != nil
    }

    var isInBooksArea: Bool {
        currentPath == "/Books" || currentPath.hasPrefix("/Books/")
    }

    var filteredItems: [TabletItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// Always intersect selection with `filteredItems` so hidden search-filtered items
    /// can never be deleted or copied accidentally.
    var selectedItems: [TabletItem] {
        filteredItems.filter { selection.contains($0.id) }
    }

    var canDeleteSelection: Bool {
        !selectedItems.isEmpty && selectedItems.allSatisfy { !$0.isProtectedRootFolder }
    }

    var canNavigateUp: Bool {
        currentPath != "/"
    }

    var breadcrumbs: [(name: String, path: String)] {
        var crumbs: [(String, String)] = [("Storage", "/")]
        guard currentPath != "/" else { return crumbs }
        let parts = currentPath.split(separator: "/").map(String.init)
        var running = ""
        for part in parts {
            running += "/\(part)"
            crumbs.append((part, running))
        }
        return crumbs
    }

    static var shouldAutoStartHardware: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil {
            return env["THEKIDS_LIVE_SCREENSHOT_TEST"] == "1"
        }
        return true
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        guard Self.shouldAutoStartHardware else { return }

        usbWatcher.start { [weak self] in
            self?.handleUSBTopologyChange()
        }

        pollTimer?.invalidate()
        // Poll ONLY when a USB tablet is plugged in and awaiting unlock / File transfer / app release.
        // Never poll or launch adb when no USB tablet is attached (.waitingForCable).
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard !self.isConnected, !self.isTransferring else { return }
            switch self.connectionState {
            case .needsFileTransfer, .lockedNoStorage, .busyClaimed, .connecting:
                self.scheduleProbe()
            case .waitingForCable, .connected:
                break
            }
        }
        scheduleProbe(forceEvenWithoutUSBHint: false)
    }

    func stop() {
        hasStarted = false
        pollTimer?.invalidate()
        pollTimer = nil
        usbWatcher.stop()
        _ = bumpConnectionToken()
        transportQueue.async { [weak self] in
            self?.pendingMTPSession?.close()
            self?.pendingMTPSession = nil
            self?.transport?.close()
            self?.transport = nil
        }
    }

    func retryConnect() {
        scheduleProbe(forceEvenWithoutUSBHint: true)
    }

    // MARK: - Connection Management

    private func handleUSBTopologyChange() {
        transportQueue.async { [weak self] in
            guard let self else { return }
            if let active = self.transport {
                // Only tear down an active session if the session itself is no longer alive.
                // Never disconnect a working tablet because of an unrelated USB peripheral event.
                if !active.isAlive() {
                    self.teardownActiveTransportOnQueue(detectedTablets: USBWatcher.connectedAndroidTablets())
                    self.scheduleProbe()
                }
                return
            }

            let usbTablets = USBWatcher.connectedAndroidTablets()
            if usbTablets.isEmpty, let pending = self.pendingMTPSession {
                pending.close()
                self.pendingMTPSession = nil
            }
            self.scheduleProbe()
        }
    }

    private func scheduleProbe(forceEvenWithoutUSBHint: Bool = false) {
        stateLock.lock()
        if _probeScheduled {
            stateLock.unlock()
            return
        }
        _probeScheduled = true
        stateLock.unlock()

        transportQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock()
                self._probeScheduled = false
                self.stateLock.unlock()
            }
            self.probeAndConnectOnQueue(forceEvenWithoutUSBHint: forceEvenWithoutUSBHint)
        }
    }

    private func probeAndConnectOnQueue(forceEvenWithoutUSBHint: Bool) {
        guard transport == nil else { return }

        // If we already hold a pending MTP session awaiting screen unlock, check storage
        // directly without releasing/resetting USB (avoiding macOS USBDeviceReEnumerate loops).
        if let pending = pendingMTPSession {
            switch pending.checkStorage() {
            case .promoted(let backend):
                pendingMTPSession = nil
                finishConnectOnQueue(backend)
                return
            case .stillLocked:
                let name = pending.deviceName
                DispatchQueue.main.async {
                    self.connectionState = .lockedNoStorage(deviceName: name)
                }
                return
            case .disconnected:
                pendingMTPSession = nil
            }
        }

        let usbTablets = USBWatcher.connectedAndroidTablets()
        if usbTablets.isEmpty && !forceEvenWithoutUSBHint {
            // No USB tablet attached — avoid calling LIBMTP_Detect_Raw_Devices or spawning adb.
            DispatchQueue.main.async {
                self.resetToDisconnected(state: .waitingForCable)
            }
            return
        }

        if let first = usbTablets.first {
            DispatchQueue.main.async {
                if case .waitingForCable = self.connectionState {
                    self.connectionState = .connecting(deviceName: first.name)
                }
            }
        }

        // 1. Prefer native USB MTP (works for every parent's TheKids tablet with zero ADB).
        switch MTPBackend.openFirstAvailable() {
        case .connected(let mtp):
            finishConnectOnQueue(mtp)
            return
        case .lockedNoStorage(let pending):
            // Check if USB ADB is already active on a developer/provisioned tablet;
            // otherwise keep the pending MTP session open and guide parent to unlock.
            if let adb = ADBBackend.openFirstAvailable() {
                pending.close()
                finishConnectOnQueue(adb)
                return
            }
            pendingMTPSession = pending
            let name = pending.deviceName
            DispatchQueue.main.async {
                self.resetToDisconnected(state: .lockedNoStorage(deviceName: name))
            }
            return
        case .busyClaimed(let busyName):
            if let adb = ADBBackend.openFirstAvailable() {
                finishConnectOnQueue(adb)
                return
            }
            let display = usbTablets.first?.name ?? busyName
            DispatchQueue.main.async {
                self.resetToDisconnected(state: .busyClaimed(deviceName: display))
            }
            return
        case .noDevice:
            break
        }

        // 2. Fallback to USB ADB if USB debugging is active while USB is still in Charging mode.
        if let adb = ADBBackend.openFirstAvailable() {
            finishConnectOnQueue(adb)
            return
        }

        // 3. Not ready for file transfer yet — show accurate state.
        let nextState: ConnectionState = usbTablets.first.map { .needsFileTransfer(deviceName: $0.name) } ?? .waitingForCable
        DispatchQueue.main.async {
            self.resetToDisconnected(state: nextState)
        }
    }

    private func finishConnectOnQueue(_ backend: TabletTransport) {
        let connTok = bumpConnectionToken()
        let navTok = bumpNavigationToken()
        transport = backend
        let volume = try? backend.storageVolume()
        let deviceName = backend.deviceName
        let kind = backend.transportKind

        // Start inside /Books when present so parents see the ReadMe library right away.
        var initialPath = "/Books"
        var initialItems: [TabletItem] = []
        if let bookItems = try? backend.listDirectory(path: "/Books") {
            initialItems = bookItems
        } else {
            initialPath = "/"
            initialItems = (try? backend.listDirectory(path: "/")) ?? []
        }

        DispatchQueue.main.async {
            guard self.currentConnectionToken() == connTok,
                  self.currentNavigationToken() == navTok else { return }
            self.storage = volume
            self.currentPath = initialPath
            self.items = initialItems
            self.selection.removeAll()
            self.searchQuery = ""
            self.isLoadingDirectory = false
            self.connectionState = .connected(deviceName: deviceName, transportKind: kind)
        }
    }

    private func teardownActiveTransportOnQueue(detectedTablets: [DetectedUSBTablet]) {
        _ = bumpConnectionToken()
        transport?.close()
        transport = nil
        pendingMTPSession?.close()
        pendingMTPSession = nil
        let nextState: ConnectionState = detectedTablets.first.map { .needsFileTransfer(deviceName: $0.name) } ?? .waitingForCable
        DispatchQueue.main.async {
            self.resetToDisconnected(state: nextState)
        }
    }

    private func handleTransportFailureOnQueue(
        _ error: Error,
        active: TabletTransport,
        fallbackTitle: String
    ) {
        let disconnected: Bool
        if case TransportError.disconnected = error {
            disconnected = true
        } else {
            disconnected = !active.isAlive()
        }

        if disconnected {
            teardownActiveTransportOnQueue(detectedTablets: USBWatcher.connectedAndroidTablets())
        } else {
            DispatchQueue.main.async {
                self.isLoadingDirectory = false
                self.showBanner(style: .error, title: fallbackTitle, detail: error.localizedDescription)
            }
        }
    }

    private func resetToDisconnected(state: ConnectionState) {
        storage = nil
        items = []
        selection.removeAll()
        isLoadingDirectory = false
        transferProgress = nil
        connectionState = state
    }

    // MARK: - Browsing

    func navigate(to path: String, createIfMissing: Bool = false) {
        guard !isTransferring else { return }
        let target = TabletItem.normalizePath(path)
        let connTok = currentConnectionToken()
        let navTok = bumpNavigationToken()

        selection.removeAll()
        searchQuery = ""
        isLoadingDirectory = true

        transportQueue.async { [weak self] in
            guard let self else { return }
            guard let active = self.transport, self.currentConnectionToken() == connTok else {
                DispatchQueue.main.async {
                    self.isLoadingDirectory = false
                    self.resetToDisconnected(
                        state: USBWatcher.connectedAndroidTablets().first.map { .needsFileTransfer(deviceName: $0.name) } ?? .waitingForCable
                    )
                }
                return
            }

            do {
                if createIfMissing && target != "/" {
                    try active.ensureFolder(path: target)
                }
                let listed = try active.listDirectory(path: target)
                DispatchQueue.main.async {
                    guard self.currentConnectionToken() == connTok,
                          self.currentNavigationToken() == navTok else { return }
                    self.currentPath = target
                    self.items = listed
                    self.isLoadingDirectory = false
                }
            } catch {
                self.handleTransportFailureOnQueue(error, active: active, fallbackTitle: "Could not open folder")
            }
        }
    }

    func navigateInto(_ item: TabletItem) {
        guard item.isFolder, !isTransferring else { return }
        navigate(to: item.path)
    }

    func navigateUp() {
        guard currentPath != "/", !isTransferring else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        navigate(to: parent.isEmpty ? "/" : parent)
    }

    func refresh() {
        guard !isTransferring else { return }
        guard isConnected else {
            scheduleProbe(forceEvenWithoutUSBHint: true)
            return
        }
        let target = currentPath
        let connTok = currentConnectionToken()
        let navTok = bumpNavigationToken()
        isLoadingDirectory = true

        transportQueue.async { [weak self] in
            guard let self else { return }
            guard let active = self.transport, self.currentConnectionToken() == connTok else {
                DispatchQueue.main.async {
                    self.isLoadingDirectory = false
                    self.resetToDisconnected(
                        state: USBWatcher.connectedAndroidTablets().first.map { .needsFileTransfer(deviceName: $0.name) } ?? .waitingForCable
                    )
                }
                return
            }

            do {
                let listed = try active.listDirectory(path: target)
                let volume = try? active.storageVolume()
                DispatchQueue.main.async {
                    guard self.currentConnectionToken() == connTok,
                          self.currentNavigationToken() == navTok else { return }
                    self.currentPath = target
                    self.items = listed
                    if let volume { self.storage = volume }
                    self.selection = self.selection.filter { id in listed.contains(where: { $0.id == id }) }
                    self.isLoadingDirectory = false
                }
            } catch {
                self.handleTransportFailureOnQueue(error, active: active, fallbackTitle: "Refresh failed")
            }
        }
    }

    // MARK: - Folder Creation & Deletion

    func createFolder(named rawName: String) {
        guard isConnected, !isTransferring else { return }
        let name = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let parentDir = currentPath

        guard StorageFilter.isAllowedNewFolderName(name, in: parentDir) else {
            showBanner(
                style: .error,
                title: "Reserved or hidden folder name",
                detail: "Choose a visible name that does not start with a dot or match a hidden system folder."
            )
            return
        }

        let newPath = TabletItem.joinPath(parentDir, name)
        let connTok = currentConnectionToken()
        let navTok = bumpNavigationToken()
        isLoadingDirectory = true

        transportQueue.async { [weak self] in
            guard let self else { return }
            guard let active = self.transport, self.currentConnectionToken() == connTok else {
                DispatchQueue.main.async { self.isLoadingDirectory = false }
                return
            }
            do {
                try active.ensureFolder(path: newPath)
                let listed = try active.listDirectory(path: parentDir)
                DispatchQueue.main.async {
                    guard self.currentConnectionToken() == connTok,
                          self.currentNavigationToken() == navTok else { return }
                    self.currentPath = parentDir
                    self.items = listed
                    self.isLoadingDirectory = false
                    self.showBanner(style: .success, title: "Created folder “\(name)”", detail: nil)
                }
            } catch {
                self.handleTransportFailureOnQueue(error, active: active, fallbackTitle: "Could not create folder")
            }
        }
    }

    func deleteSelectedItems() {
        guard isConnected, !isTransferring else { return }
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        if let protected = targets.first(where: { $0.isProtectedRootFolder }) {
            showBanner(
                style: .error,
                title: "Protected folder",
                detail: "“\(protected.name)” is a core tablet folder and cannot be deleted."
            )
            return
        }

        let current = currentPath
        let connTok = currentConnectionToken()
        let navTok = bumpNavigationToken()
        selection.removeAll()
        isLoadingDirectory = true

        transportQueue.async { [weak self] in
            guard let self else { return }
            guard let active = self.transport, self.currentConnectionToken() == connTok else {
                DispatchQueue.main.async {
                    self.isLoadingDirectory = false
                    self.resetToDisconnected(
                        state: USBWatcher.connectedAndroidTablets().first.map { .needsFileTransfer(deviceName: $0.name) } ?? .waitingForCable
                    )
                }
                return
            }

            var deletedCount = 0
            var firstError: Error?
            var disconnected = false

            for item in targets {
                do {
                    try active.deleteItem(item)
                    deletedCount += 1
                } catch TransportError.disconnected {
                    disconnected = true
                    break
                } catch {
                    if firstError == nil { firstError = error }
                }
            }

            if disconnected || !active.isAlive() {
                self.teardownActiveTransportOnQueue(detectedTablets: USBWatcher.connectedAndroidTablets())
                return
            }

            let listed = try? active.listDirectory(path: current)
            let volume = try? active.storageVolume()
            DispatchQueue.main.async {
                guard self.currentConnectionToken() == connTok,
                      self.currentNavigationToken() == navTok else { return }
                if let listed {
                    self.currentPath = current
                    self.items = listed
                }
                if let volume { self.storage = volume }
                self.isLoadingDirectory = false
                if let err = firstError {
                    self.showBanner(style: .error, title: "Some items could not be deleted", detail: err.localizedDescription)
                } else {
                    let label = deletedCount == 1 ? "Deleted 1 item" : "Deleted \(deletedCount) items"
                    self.showBanner(style: .success, title: label, detail: nil)
                }
            }
        }
    }

    // MARK: - Uploads & Downloads

    func chooseAndAddBooks() {
        guard isConnected, !isTransferring else { return }
        let panel = NSOpenPanel()
        panel.title = "Add Books to ReadMe"
        panel.message = "Choose PDF, EPUB, or CBZ books (or a folder of books) to copy to your tablet."
        panel.prompt = "Add to Books"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.pdf]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        if let cbz = UTType(filenameExtension: "cbz") { types.append(cbz) }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let destination = isInBooksArea ? currentPath : "/Books"
        upload(urls: panel.urls, to: destination)
    }

    func chooseAndAddFiles() {
        guard isConnected, !isTransferring else { return }
        let panel = NSOpenPanel()
        panel.title = "Copy Files to Tablet"
        panel.message = "Choose files or folders to copy into \(currentPath == "/" ? "Tablet Storage" : currentPath)."
        panel.prompt = "Copy to Tablet"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        upload(urls: panel.urls, to: currentPath)
    }

    func chooseAndDownloadSelected() {
        guard isConnected, !isTransferring else { return }
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = "Copy from Tablet to Mac"
        panel.message = "Choose a folder on your Mac to save \(targets.count == 1 ? "“\(targets[0].name)”" : "\(targets.count) items")."
        panel.prompt = "Save Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let dest = panel.url else { return }
        download(items: targets, to: dest)
    }

    func upload(urls: [URL], to destinationPath: String? = nil) {
        guard isConnected, !isTransferring, !isLoadingDirectory, !urls.isEmpty else { return }
        let targetDir = TabletItem.normalizePath(destinationPath ?? currentPath)
        let refreshDir = currentPath
        let connTok = currentConnectionToken()
        setCancelRequested(false)

        // Lock UI immediately on main thread before dispatching so rapid drops cannot overlap.
        transferProgress = TransferProgressInfo(
            title: "Preparing files…",
            currentFilename: urls.first?.lastPathComponent ?? "",
            itemIndex: 0,
            itemCount: urls.count,
            bytesSent: 0,
            bytesTotal: 0,
            isIndeterminate: true
        )

        transportQueue.async { [weak self] in
            guard let self else { return }
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .suddenTerminationDisabled],
                reason: "Copying files to TheKids tablet"
            )
            defer { ProcessInfo.processInfo.endActivity(activity) }

            guard let active = self.transport, self.currentConnectionToken() == connTok else {
                DispatchQueue.main.async { self.transferProgress = nil }
                return
            }

            let plan = Self.buildUploadPlan(urls: urls, rootRemoteDir: targetDir)
            if self.isCancelRequested() {
                DispatchQueue.main.async {
                    self.transferProgress = nil
                    self.showBanner(style: .success, title: "Transfer cancelled", detail: nil)
                }
                return
            }

            guard !plan.files.isEmpty || !plan.emptyFolders.isEmpty else {
                let errDetail: String
                if let readErr = plan.readErrors.first {
                    errDetail = readErr
                } else if plan.skippedCount > 0 {
                    errDetail = "Skipped \(plan.skippedCount) hidden or system-filtered item(s)."
                } else {
                    errDetail = "No visible files were found to copy."
                }
                DispatchQueue.main.async {
                    self.transferProgress = nil
                    self.showBanner(style: .error, title: "Nothing to copy", detail: errDetail)
                }
                return
            }

            active.beginBatchTransfer()
            defer { active.endBatchTransfer() }

            let totalFiles = plan.files.count
            let totalBytes = plan.totalBytes
            var completedBytes: UInt64 = 0
            var copiedBooks = 0
            var copiedFiles = 0
            var createdFolders = 0
            var cancelled = false
            var disconnected = false
            var failures: [String] = plan.readErrors

            for emptyDir in plan.emptyFolders {
                if self.isCancelRequested() { cancelled = true; break }
                do {
                    try active.ensureFolder(path: emptyDir)
                    createdFolders += 1
                } catch TransportError.disconnected {
                    disconnected = true
                    break
                } catch {
                    failures.append("\(emptyDir): \(error.localizedDescription)")
                }
            }

            if !cancelled && !disconnected {
                for (index, task) in plan.files.enumerated() {
                    if self.isCancelRequested() { cancelled = true; break }
                    let filename = task.localURL.lastPathComponent
                    let baseBytes = completedBytes
                    var lastUIUpdate = CFAbsoluteTimeGetCurrent()

                    DispatchQueue.main.async {
                        self.transferProgress = TransferProgressInfo(
                            title: "Copying to Tablet…",
                            currentFilename: filename,
                            itemIndex: index + 1,
                            itemCount: totalFiles,
                            bytesSent: baseBytes,
                            bytesTotal: totalBytes
                        )
                    }

                    do {
                        try active.uploadFile(localURL: task.localURL, toDirectoryPath: task.remoteDir) { sent, _ in
                            if self.isCancelRequested() { return false }
                            let now = CFAbsoluteTimeGetCurrent()
                            if now - lastUIUpdate >= 0.08 {
                                lastUIUpdate = now
                                let progressBytes = min(totalBytes, baseBytes + sent)
                                DispatchQueue.main.async {
                                    self.transferProgress = TransferProgressInfo(
                                        title: "Copying to Tablet…",
                                        currentFilename: filename,
                                        itemIndex: index + 1,
                                        itemCount: totalFiles,
                                        bytesSent: progressBytes,
                                        bytesTotal: totalBytes
                                    )
                                }
                            }
                            return true
                        }
                        completedBytes += task.sizeBytes
                        copiedFiles += 1
                        if StorageFilter.isSupportedBook(filename: filename) {
                            copiedBooks += 1
                        }
                    } catch TransportError.cancelled {
                        cancelled = true
                        break
                    } catch TransportError.disconnected {
                        disconnected = true
                        break
                    } catch TransportError.insufficientSpace(let req, let avail) {
                        failures.append(TransportError.insufficientSpace(required: req, available: avail).localizedDescription)
                        break
                    } catch {
                        failures.append("“\(filename)”: \(error.localizedDescription)")
                        if !active.isAlive() {
                            disconnected = true
                            break
                        }
                    }
                }
            }

            if disconnected || !active.isAlive() {
                self.teardownActiveTransportOnQueue(detectedTablets: USBWatcher.connectedAndroidTablets())
                return
            }

            let listed = try? active.listDirectory(path: refreshDir)
            let volume = try? active.storageVolume()
            let skipped = plan.skippedCount

            DispatchQueue.main.async {
                guard self.currentConnectionToken() == connTok else { return }
                self.transferProgress = nil
                if let listed, self.currentPath == refreshDir {
                    self.items = listed
                }
                if let volume { self.storage = volume }

                if cancelled {
                    self.showBanner(
                        style: .success,
                        title: "Transfer cancelled",
                        detail: copiedFiles > 0 ? "\(copiedFiles) file(s) copied before stopping." : nil
                    )
                } else if !failures.isEmpty {
                    let prefix = copiedFiles > 0 ? "Copied \(copiedFiles), \(failures.count) failed" : "Copy failed"
                    self.showBanner(style: .error, title: prefix, detail: failures.first)
                } else if copiedBooks > 0 {
                    let bookWord = copiedBooks == 1 ? "book" : "books"
                    let folderLabel = targetDir == "/" ? "tablet storage" : (targetDir as NSString).lastPathComponent
                    var detail = "Open ReadMe on the tablet — new PDF, EPUB & CBZ books appear automatically in New."
                    if skipped > 0 {
                        detail += " (\(skipped) hidden/system item(s) skipped.)"
                    }
                    self.showBanner(
                        style: .bookAdded,
                        title: "Copied \(copiedBooks) \(bookWord) to \(folderLabel)",
                        detail: detail
                    )
                } else if copiedFiles > 0 {
                    let fileWord = copiedFiles == 1 ? "1 file" : "\(copiedFiles) files"
                    let detail = skipped > 0 ? "\(skipped) hidden/system item(s) skipped." : nil
                    self.showBanner(style: .success, title: "Copied \(fileWord) to tablet", detail: detail)
                } else if createdFolders > 0 {
                    let folderWord = createdFolders == 1 ? "1 folder" : "\(createdFolders) folders"
                    self.showBanner(style: .success, title: "Created \(folderWord) on tablet", detail: nil)
                }
            }
        }
    }

    func download(items targets: [TabletItem], to localDirectory: URL) {
        guard isConnected, !isTransferring, !isLoadingDirectory, !targets.isEmpty else { return }
        let connTok = currentConnectionToken()
        setCancelRequested(false)

        // Lock UI immediately on main thread before enumerating remote folders.
        transferProgress = TransferProgressInfo(
            title: "Preparing download…",
            currentFilename: targets.first?.name ?? "",
            itemIndex: 0,
            itemCount: targets.count,
            bytesSent: 0,
            bytesTotal: 0,
            isIndeterminate: true
        )

        transportQueue.async { [weak self] in
            guard let self else { return }
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .suddenTerminationDisabled],
                reason: "Copying files from TheKids tablet"
            )
            defer { ProcessInfo.processInfo.endActivity(activity) }

            guard let active = self.transport, self.currentConnectionToken() == connTok else {
                DispatchQueue.main.async { self.transferProgress = nil }
                return
            }

            // Pre-walk selected items (including folders) into a flat download plan with exact byte counts.
            let plan: DownloadPlan
            do {
                plan = try self.buildDownloadPlan(items: targets, baseLocalDir: localDirectory, using: active)
            } catch TransportError.cancelled {
                DispatchQueue.main.async {
                    self.transferProgress = nil
                    self.showBanner(style: .success, title: "Download cancelled", detail: nil)
                }
                return
            } catch TransportError.disconnected {
                self.teardownActiveTransportOnQueue(detectedTablets: USBWatcher.connectedAndroidTablets())
                return
            } catch {
                self.handleTransportFailureOnQueue(error, active: active, fallbackTitle: "Download failed")
                DispatchQueue.main.async { self.transferProgress = nil }
                return
            }

            let totalFiles = plan.files.count
            let totalBytes = plan.totalBytes
            var completedBytes: UInt64 = 0
            var savedFiles = 0
            var createdDirs = 0
            var cancelled = false
            var disconnected = false
            var failures: [String] = []

            for emptyDir in plan.directories {
                if self.isCancelRequested() { cancelled = true; break }
                do {
                    try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
                    createdDirs += 1
                } catch {
                    failures.append("\(emptyDir.lastPathComponent): \(error.localizedDescription)")
                }
            }

            if !cancelled {
                for (index, task) in plan.files.enumerated() {
                    if self.isCancelRequested() { cancelled = true; break }
                    let baseBytes = completedBytes
                    var lastUIUpdate = CFAbsoluteTimeGetCurrent()

                    DispatchQueue.main.async {
                        self.transferProgress = TransferProgressInfo(
                            title: "Copying to Mac…",
                            currentFilename: task.item.name,
                            itemIndex: index + 1,
                            itemCount: max(1, totalFiles),
                            bytesSent: baseBytes,
                            bytesTotal: totalBytes
                        )
                    }

                    do {
                        try active.downloadItem(task.item, toLocalDirectory: task.localDir) { sent, _ in
                            if self.isCancelRequested() { return false }
                            let now = CFAbsoluteTimeGetCurrent()
                            if now - lastUIUpdate >= 0.08 {
                                lastUIUpdate = now
                                let progressBytes = min(totalBytes, baseBytes + sent)
                                DispatchQueue.main.async {
                                    self.transferProgress = TransferProgressInfo(
                                        title: "Copying to Mac…",
                                        currentFilename: task.item.name,
                                        itemIndex: index + 1,
                                        itemCount: max(1, totalFiles),
                                        bytesSent: progressBytes,
                                        bytesTotal: totalBytes
                                    )
                                }
                            }
                            return true
                        }
                        completedBytes += task.item.size
                        savedFiles += 1
                    } catch TransportError.cancelled {
                        cancelled = true
                        break
                    } catch TransportError.disconnected {
                        disconnected = true
                        break
                    } catch {
                        failures.append("“\(task.item.name)”: \(error.localizedDescription)")
                        if !active.isAlive() {
                            disconnected = true
                            break
                        }
                    }
                }
            }

            if disconnected {
                self.teardownActiveTransportOnQueue(detectedTablets: USBWatcher.connectedAndroidTablets())
                return
            }

            DispatchQueue.main.async {
                guard self.currentConnectionToken() == connTok else { return }
                self.transferProgress = nil
                if cancelled {
                    self.showBanner(
                        style: .success,
                        title: "Download cancelled",
                        detail: savedFiles > 0 ? "\(savedFiles) file(s) saved before stopping." : nil
                    )
                } else if !failures.isEmpty {
                    let prefix = savedFiles > 0 ? "Saved \(savedFiles), \(failures.count) failed" : "Download failed"
                    self.showBanner(style: .error, title: prefix, detail: failures.first)
                } else if savedFiles > 0 {
                    let countLabel = targets.count == 1 ? "“\(targets[0].name)”" : "\(savedFiles) file(s)"
                    self.showBanner(
                        style: .success,
                        title: "Saved \(countLabel) to \(localDirectory.lastPathComponent)",
                        detail: nil
                    )
                } else if createdDirs > 0 {
                    let countLabel = targets.count == 1 ? "“\(targets[0].name)”" : "\(createdDirs) folder(s)"
                    self.showBanner(
                        style: .success,
                        title: "Saved \(countLabel) to \(localDirectory.lastPathComponent)",
                        detail: nil
                    )
                }
            }
        }
    }

    func cancelTransfer() {
        setCancelRequested(true)
    }

    func dismissBanner() {
        bannerDismissWorkItem?.cancel()
        banner = nil
    }

    // MARK: - Helpers

    private func pruneSelectionToFiltered() {
        let visibleIDs = Set(filteredItems.map(\.id))
        let pruned = selection.intersection(visibleIDs)
        if pruned != selection {
            selection = pruned
        }
    }

    private func showBanner(style: StatusBanner.Style, title: String, detail: String?) {
        bannerDismissWorkItem?.cancel()
        let next = StatusBanner(style: style, title: title, detail: detail)
        banner = next
        let duration: TimeInterval = style == .error ? 8.0 : (style == .bookAdded ? 7.5 : 4.5)
        let work = DispatchWorkItem { [weak self] in
            if self?.banner?.id == next.id {
                self?.banner = nil
            }
        }
        bannerDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func setCancelRequested(_ value: Bool) {
        stateLock.lock()
        _cancelRequested = value
        stateLock.unlock()
    }

    private func isCancelRequested() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _cancelRequested
    }

    private func bumpConnectionToken() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        _connectionToken &+= 1
        return _connectionToken
    }

    private func currentConnectionToken() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _connectionToken
    }

    private func bumpNavigationToken() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        _navigationToken &+= 1
        return _navigationToken
    }

    private func currentNavigationToken() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _navigationToken
    }

    // MARK: - Transfer Planning

    private struct UploadTask {
        let localURL: URL
        let remoteDir: String
        let sizeBytes: UInt64
    }

    private struct UploadPlan {
        var files: [UploadTask] = []
        var emptyFolders: [String] = []
        var totalBytes: UInt64 = 0
        var skippedCount: Int = 0
        var readErrors: [String] = []
    }

    private struct DownloadTask {
        let item: TabletItem
        let localDir: URL
    }

    private struct DownloadPlan {
        var files: [DownloadTask] = []
        var directories: [URL] = []
        var totalBytes: UInt64 = 0
    }

    private func buildDownloadPlan(
        items: [TabletItem],
        baseLocalDir: URL,
        using active: TabletTransport
    ) throws -> DownloadPlan {
        var plan = DownloadPlan()

        func walk(_ item: TabletItem, into localDir: URL) throws {
            if isCancelRequested() { throw TransportError.cancelled }
            if item.isFolder {
                let subLocal = localDir.appendingPathComponent(item.name)
                plan.directories.append(subLocal)
                let children = try active.listDirectory(path: item.path)
                for child in children {
                    try walk(child, into: subLocal)
                }
            } else {
                plan.files.append(DownloadTask(item: item, localDir: localDir))
                plan.totalBytes += item.size
            }
        }

        for item in items {
            try walk(item, into: baseLocalDir)
        }
        return plan
    }

    private static func buildUploadPlan(urls: [URL], rootRemoteDir: String) -> UploadPlan {
        var plan = UploadPlan()
        let fm = FileManager.default
        var visitedDirs = Set<String>()

        func walk(_ rawURL: URL, into remoteDir: String) {
            let normalizedURL = (rawURL as NSURL).filePathURL ?? rawURL.standardizedFileURL
            let resolvedURL = normalizedURL.resolvingSymlinksInPath()

            var isDirObj: ObjCBool = false
            guard fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDirObj) else {
                plan.readErrors.append("Could not find “\(normalizedURL.lastPathComponent)” on your Mac.")
                return
            }
            let isDir = isDirObj.boolValue

            // Check both macOS metadata junk and tablet destination visibility rules.
            if StorageFilter.shouldSkipOnUpload(url: normalizedURL, isDirectory: isDir, destinationParentPath: remoteDir) {
                plan.skippedCount += 1
                return
            }

            if isDir {
                let canonicalDir = resolvedURL.path
                guard visitedDirs.insert(canonicalDir).inserted else {
                    // Symlink loop guard
                    return
                }
                let subRemote = TabletItem.joinPath(remoteDir, normalizedURL.lastPathComponent)
                let children: [URL]
                do {
                    children = try fm.contentsOfDirectory(
                        at: resolvedURL,
                        includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .isHiddenKey],
                        options: [.skipsHiddenFiles]
                    )
                } catch {
                    plan.readErrors.append("Could not read folder “\(normalizedURL.lastPathComponent)”: \(error.localizedDescription)")
                    return
                }

                let beforeCount = plan.files.count + plan.emptyFolders.count
                for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                    walk(child, into: subRemote)
                }
                let addedSomething = (plan.files.count + plan.emptyFolders.count) > beforeCount
                if !addedSomething && children.isEmpty {
                    plan.emptyFolders.append(subRemote)
                }
            } else {
                do {
                    let attrs = try fm.attributesOfItem(atPath: resolvedURL.path)
                    let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    // Keep original filename (in case symlink had a clean display name) while reading resolved target.
                    plan.files.append(UploadTask(localURL: normalizedURL, remoteDir: remoteDir, sizeBytes: size))
                    plan.totalBytes += size
                } catch {
                    plan.readErrors.append("Cannot read “\(normalizedURL.lastPathComponent)”: \(error.localizedDescription)")
                }
            }
        }

        for url in urls {
            walk(url, into: rootRemoteDir)
        }
        return plan
    }
}
