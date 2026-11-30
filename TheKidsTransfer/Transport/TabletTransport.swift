import Foundation

enum TransportError: LocalizedError, Equatable {
    case disconnected
    case cancelled
    case notFound(String)
    case protectedFolder(String)
    case directoryCollision(String)
    case insufficientSpace(required: UInt64, available: UInt64)
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .disconnected:
            return "The tablet was disconnected. Reconnect the USB cable and try again."
        case .cancelled:
            return "Transfer cancelled."
        case .notFound(let path):
            return "Could not find \(path) on the tablet."
        case .protectedFolder(let name):
            return "“\(name)” is a protected tablet folder and cannot be deleted."
        case .directoryCollision(let name):
            return "A folder named “\(name)” already exists at the destination. Choose a different folder on your Mac."
        case .insufficientSpace(let required, let available):
            let req = ByteCountFormatter.string(fromByteCount: Int64(clamping: required), countStyle: .file)
            let avail = ByteCountFormatter.string(fromByteCount: Int64(clamping: available), countStyle: .file)
            return "Not enough free space on the tablet (need \(req), \(avail) available)."
        case .operationFailed(let message):
            return message
        }
    }
}

/// Shared non-destructive local file staging helper used by both MTP and ADB downloads.
/// Prevents `LIBMTP_Get_File_To_File` / `adb pull` from truncating existing files on error
/// or recursively deleting a colliding Mac directory.
enum SafeLocalFileTransfer {
    struct StagedDestination {
        let finalURL: URL
        let tempURL: URL
    }

    static func prepareStagedFile(in directory: URL, filename: String) throws -> StagedDestination {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let finalURL = directory.appendingPathComponent(filename)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: finalURL.path, isDirectory: &isDir), isDir.boolValue {
            throw TransportError.directoryCollision(filename)
        }

        // Exclusively create a temp file in the same directory so final replacement is atomic.
        let safePrefix = ".thekids-download-\(UUID().uuidString.prefix(8)).tmp"
        let tempURL = directory.appendingPathComponent(safePrefix)
        let fd = open(tempURL.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else {
            throw TransportError.operationFailed("Could not create temporary file in \(directory.lastPathComponent).")
        }
        close(fd)
        return StagedDestination(finalURL: finalURL, tempURL: tempURL)
    }

    static func commitStagedFile(_ staged: StagedDestination, modificationDate: Date?) throws {
        let fm = FileManager.default
        // Ensure normal user-readable permissions (libmtp writes 0740 executable mode by default).
        var attrs: [FileAttributeKey: Any] = [.posixPermissions: 0o644]
        if let modDate = modificationDate {
            attrs[.modificationDate] = modDate
        }
        try? fm.setAttributes(attrs, ofItemAtPath: staged.tempURL.path)

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: staged.finalURL.path, isDirectory: &isDir) {
            if isDir.boolValue {
                cleanupTempFile(staged.tempURL)
                throw TransportError.directoryCollision(staged.finalURL.lastPathComponent)
            }
            _ = try fm.replaceItemAt(staged.finalURL, withItemAt: staged.tempURL)
        } else {
            try fm.moveItem(at: staged.tempURL, to: staged.finalURL)
        }
    }

    static func cleanupTempFile(_ tempURL: URL) {
        try? FileManager.default.removeItem(at: tempURL)
    }
}

/// Unified interface implemented by native USB MTP and optional USB ADB fallback.
/// Implementations are called strictly from TransferViewModel's serial transport queue.
protocol TabletTransport: AnyObject {
    var transportKind: TransportKind { get }
    var deviceName: String { get }

    func storageVolume() throws -> StorageVolume?
    func listDirectory(path: String) throws -> [TabletItem]
    func ensureFolder(path: String) throws
    func uploadFile(
        localURL: URL,
        toDirectoryPath: String,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws
    func downloadItem(
        _ item: TabletItem,
        toLocalDirectory: URL,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws
    func deleteItem(_ item: TabletItem) throws
    func beginBatchTransfer()
    func endBatchTransfer()
    func isAlive() -> Bool
    func close()
}

extension TabletTransport {
    func beginBatchTransfer() {}
    func endBatchTransfer() {}
}
