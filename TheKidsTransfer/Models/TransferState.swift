import Foundation

enum ConnectionState: Equatable {
    case waitingForCable
    case needsFileTransfer(deviceName: String)
    case lockedNoStorage(deviceName: String)
    case busyClaimed(deviceName: String)
    case connecting(deviceName: String?)
    case connected(deviceName: String, transportKind: TransportKind)
}

enum TransportKind: String, Equatable, Sendable {
    case mtp = "USB"
    case adb = "USB · Direct"
}

struct StorageVolume: Equatable, Sendable {
    let id: UInt32
    let name: String
    let capacityBytes: UInt64
    let freeBytes: UInt64

    var usedBytes: UInt64 {
        capacityBytes >= freeBytes ? capacityBytes - freeBytes : 0
    }

    var usedFraction: Double {
        guard capacityBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(capacityBytes)))
    }

    var freeString: String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: freeBytes), countStyle: .file)
    }

    var capacityString: String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: capacityBytes), countStyle: .file)
    }
}

struct TransferProgressInfo: Equatable, Sendable {
    let title: String
    let currentFilename: String
    let itemIndex: Int
    let itemCount: Int
    let bytesSent: UInt64
    let bytesTotal: UInt64
    var isIndeterminate: Bool = false

    var fraction: Double {
        if bytesTotal > 0 {
            return min(1.0, max(0.0, Double(min(bytesSent, bytesTotal)) / Double(bytesTotal)))
        }
        guard itemCount > 0 else { return 0 }
        return min(1.0, Double(itemIndex) / Double(itemCount))
    }

    var byteDetail: String? {
        guard bytesTotal > 0 else { return nil }
        let clampedSent = min(bytesSent, bytesTotal)
        let sent = ByteCountFormatter.string(fromByteCount: Int64(clamping: clampedSent), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: bytesTotal), countStyle: .file)
        return "\(sent) of \(total)"
    }
}

struct StatusBanner: Equatable, Identifiable {
    enum Style: Equatable {
        case success
        case bookAdded
        case error
    }

    let id = UUID()
    let style: Style
    let title: String
    let detail: String?
}
