import Foundation
import SwiftUI

struct QuickFolder: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String?
    /// Normalized tablet path, e.g. "/Books" or "/".
    let path: String
    let sfSymbol: String
    let tint: Color

    static let curated: [QuickFolder] = [
        QuickFolder(
            id: "books",
            title: "Books",
            subtitle: "Auto-detected by ReadMe",
            path: "/Books",
            sfSymbol: "books.vertical.fill",
            tint: TKOSTheme.accentYellow
        ),
        QuickFolder(
            id: "movies",
            title: "Movies",
            subtitle: nil,
            path: "/Movies",
            sfSymbol: "film.fill",
            tint: TKOSTheme.mediaCoral
        ),
        QuickFolder(
            id: "music",
            title: "Music",
            subtitle: nil,
            path: "/Music",
            sfSymbol: "music.note.list",
            tint: TKOSTheme.musicPurple
        ),
        QuickFolder(
            id: "audiobooks",
            title: "Audiobooks",
            subtitle: nil,
            path: "/Audiobooks",
            sfSymbol: "headphones",
            tint: TKOSTheme.bookTeal
        ),
        QuickFolder(
            id: "pictures",
            title: "Pictures",
            subtitle: nil,
            path: "/Pictures",
            sfSymbol: "photo.on.rectangle.angled",
            tint: TKOSTheme.successGreen
        ),
        QuickFolder(
            id: "dcim",
            title: "Camera Photos",
            subtitle: nil,
            path: "/DCIM",
            sfSymbol: "camera.fill",
            tint: TKOSTheme.successGreen
        ),
        QuickFolder(
            id: "documents",
            title: "Documents",
            subtitle: nil,
            path: "/Documents",
            sfSymbol: "doc.text.fill",
            tint: TKOSTheme.folderBlue
        ),
        QuickFolder(
            id: "download",
            title: "Downloads",
            subtitle: nil,
            path: "/Download",
            sfSymbol: "arrow.down.circle.fill",
            tint: TKOSTheme.folderBlue
        ),
        QuickFolder(
            id: "all",
            title: "All Storage",
            subtitle: "Safe filtered view",
            path: "/",
            sfSymbol: "internaldrive.fill",
            tint: TKOSTheme.textSecondary
        ),
    ]
}
