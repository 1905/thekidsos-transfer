import Foundation

/// Safe storage visibility & upload guard for parents using TheKids OS tablets.
/// Hides Android/OEM system folders, dotfiles, debug dumps, and macOS metadata junk,
/// and protects standard top-level user folders from accidental deletion.
enum StorageFilter {
    /// Book formats discovered automatically by the ReadMe app (BookScanner.kt).
    static let supportedBookExtensions: Set<String> = ["pdf", "epub", "cbz"]

    /// Android/OEM system directories hidden at storage root.
    static let hiddenRootDirectories: Set<String> = [
        "android",
        "miui",
        "lost.dir",
        "system volume information",
        "alarms",
        "notifications",
        "ringtones",
        "twrp",
        "obb",
        "data",
        "cache",
        "tmp",
        "temp",
        "log",
        "logs",
        "debug",
        "dicts",
        "notetemplate",
        "coloros",
        "heytap",
        "tencent",
        "xiaomi",
    ]

    /// System/junk filenames hidden at every folder depth.
    static let hiddenNamesEverywhere: Set<String> = [
        ".ds_store",
        "thumbs.db",
        "desktop.ini",
        "__macosx",
        ".nomedia",
        ".trash",
        ".trashes",
        ".thumbnails",
        ".spotlight-v100",
        ".fseventsd",
        ".temporaryitems",
    ]

    /// Temporary/database file extensions hidden at every folder depth.
    static let hiddenExtensionsEverywhere: Set<String> = [
        "part",
        "tmp",
        "crdownload",
        "db",
        "db-wal",
        "db-shm",
        "db-journal",
        "nomedia",
        "apk",
    ]

    /// Stray debug/dump extensions hidden only at the storage root (e.g. UIAutomator XML dumps).
    static let hiddenRootFileExtensions: Set<String> = [
        "xml",
        "log",
        "bak",
    ]

    /// Standard top-level folders that should not be accidentally deleted by parents.
    static let protectedRootFolders: Set<String> = [
        "books",
        "movies",
        "music",
        "pictures",
        "documents",
        "download",
        "dcim",
        "audiobooks",
        "podcasts",
        "recordings",
    ]

    static func isSupportedBook(filename: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return supportedBookExtensions.contains(ext)
    }

    /// Returns true if an entry on the tablet should be shown to parents.
    static func isVisible(name: String, isFolder: Bool, parentPath: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Hide all dotfiles / hidden folders (.Trash, .thumbnails, .ksync, ._*, etc.)
        if trimmed.hasPrefix(".") { return false }

        let lower = trimmed.lowercased()
        if hiddenNamesEverywhere.contains(lower) { return false }

        let normalizedParent = TabletItem.normalizePath(parentPath)
        if isFolder {
            if normalizedParent == "/" && hiddenRootDirectories.contains(lower) {
                return false
            }
            // Also hide reverse-DNS package cache folders (e.g. com.xiaomi.*)
            if lower.hasPrefix("com.") || lower.hasPrefix("org.") || lower.hasPrefix("net.") {
                return false
            }
            return true
        }

        // File checks
        let ext = (lower as NSString).pathExtension
        if hiddenExtensionsEverywhere.contains(ext) { return false }
        if normalizedParent == "/" && hiddenRootFileExtensions.contains(ext) { return false }
        return true
    }

    /// Returns true if a local Mac file/folder should be skipped based on filename alone.
    static func shouldSkipOnUpload(url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.isEmpty || name.hasPrefix(".") { return true }
        let lower = name.lowercased()
        if hiddenNamesEverywhere.contains(lower) { return true }
        if name.hasPrefix("._") { return true }
        if let vals = try? url.resourceValues(forKeys: [.isHiddenKey]), vals.isHidden == true {
            return true
        }
        return false
    }

    /// Returns true if a local Mac file/folder should be skipped when uploading into `destinationParentPath`,
    /// keeping upload rules strictly consistent with browser visibility rules so copied items never vanish.
    static func shouldSkipOnUpload(url: URL, isDirectory: Bool, destinationParentPath: String) -> Bool {
        if shouldSkipOnUpload(url: url) { return true }
        let name = url.lastPathComponent
        return !isVisible(name: name, isFolder: isDirectory, parentPath: destinationParentPath)
    }

    /// Returns true if creating a folder with `name` inside `parentPath` is allowed and visible.
    static func isAllowedNewFolderName(_ name: String, in parentPath: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              trimmed != ".",
              trimmed != ".." else {
            return false
        }
        return isVisible(name: trimmed, isFolder: true, parentPath: parentPath)
    }

    /// Returns true if deleting the given path should be blocked to keep storage safe.
    static func isProtectedFolder(path: String) -> Bool {
        let normalized = TabletItem.normalizePath(path)
        if normalized == "/" { return true }
        let components = normalized.split(separator: "/").map(String.init)
        guard components.count == 1 else { return false }
        return protectedRootFolders.contains(components[0].lowercased())
    }
}
