import Foundation
import SwiftUI

struct TabletItem: Identifiable, Hashable, Sendable {
    /// Stable identifier within the active transport ("mtp:<id>" or "adb:<path>").
    let id: String
    let name: String
    /// Normalized path relative to shared storage root, e.g. "/Books/Dog Man.pdf".
    let path: String
    let size: UInt64
    let isFolder: Bool
    let modificationDate: Date?
    /// MTP object handle (0 when using ADB).
    let mtpObjectId: UInt32
    /// MTP storage handle (0 when using ADB).
    let storageId: UInt32

    var fileExtension: String {
        guard !isFolder else { return "" }
        return (name as NSString).pathExtension.lowercased()
    }

    var isSupportedBook: Bool {
        !isFolder && StorageFilter.isSupportedBook(filename: name)
    }

    var isProtectedRootFolder: Bool {
        isFolder && StorageFilter.isProtectedFolder(path: path)
    }

    var sizeString: String {
        if isFolder { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file)
    }

    var dateString: String {
        guard let date = modificationDate else { return "—" }
        return Self.dateFormatter.string(from: date)
    }

    var sortableDate: Date {
        modificationDate ?? .distantPast
    }

    var kindLabel: String {
        if isFolder { return "Folder" }
        switch fileExtension {
        case "pdf": return "PDF Book"
        case "epub": return "EPUB Book"
        case "cbz": return "Comic Book"
        case "mp4", "mkv", "mov", "avi", "webm": return "Video"
        case "mp3", "m4a", "m4b", "flac", "wav", "ogg": return "Audio"
        case "jpg", "jpeg", "png", "webp", "heic", "gif": return "Image"
        case "txt", "md", "rtf", "doc", "docx": return "Document"
        default:
            return fileExtension.isEmpty ? "File" : fileExtension.uppercased()
        }
    }

    var sfSymbol: String {
        if isFolder {
            switch name.lowercased() {
            case "books": return "books.vertical.fill"
            case "movies": return "film.fill"
            case "music": return "music.note.list"
            case "pictures", "dcim": return "photo.on.rectangle.angled"
            case "documents": return "doc.text.fill"
            case "download": return "arrow.down.circle.fill"
            case "audiobooks": return "headphones"
            default: return "folder.fill"
            }
        }
        switch fileExtension {
        case "pdf", "epub", "cbz": return "book.closed.fill"
        case "mp4", "mkv", "mov", "avi", "webm": return "play.rectangle.fill"
        case "mp3", "m4a", "m4b", "flac", "wav", "ogg": return "waveform"
        case "jpg", "jpeg", "png", "webp", "heic", "gif": return "photo.fill"
        case "txt", "md", "rtf", "doc", "docx": return "doc.text.fill"
        case "zip", "rar", "7z": return "archivebox.fill"
        default: return "doc.fill"
        }
    }

    var iconColor: Color {
        if isFolder {
            switch name.lowercased() {
            case "books": return TKOSTheme.accentYellow
            case "movies": return TKOSTheme.mediaCoral
            case "music", "audiobooks": return TKOSTheme.musicPurple
            case "pictures", "dcim": return TKOSTheme.successGreen
            default: return TKOSTheme.folderBlue
            }
        }
        if isSupportedBook { return TKOSTheme.accentYellow }
        switch fileExtension {
        case "mp4", "mkv", "mov", "avi", "webm": return TKOSTheme.mediaCoral
        case "mp3", "m4a", "m4b", "flac", "wav", "ogg": return TKOSTheme.musicPurple
        case "jpg", "jpeg", "png", "webp", "heic", "gif": return TKOSTheme.successGreen
        default: return TKOSTheme.textSecondary
        }
    }

    static func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else { return "/" }
        let components = trimmed
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        return components.isEmpty ? "/" : "/" + components.joined(separator: "/")
    }

    static func joinPath(_ parent: String, _ name: String) -> String {
        let cleanParent = normalizePath(parent)
        let cleanName = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanName.isEmpty { return cleanParent }
        return cleanParent == "/" ? "/\(cleanName)" : "\(cleanParent)/\(cleanName)"
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}
