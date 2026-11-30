import SwiftUI

/// Visual tokens matching TKOS_DESIGN_GUIDE.md and https://thekids.computer.
enum TKOSTheme {
    static let background = Color(hex: 0x0B0A26)
    static let deepNavy = Color(hex: 0x090B27)
    static let surface = Color(hex: 0x15142F)
    static let surfaceHover = Color(hex: 0x1E1D42)
    static let border = Color(hex: 0x2A2954)

    static let textPrimary = Color(hex: 0xF5EFE3)
    static let textSecondary = Color(hex: 0x9E9CBA)

    static let accentYellow = Color(hex: 0xFFD64A)
    static let accentYellowHover = Color(hex: 0xFFE27A)
    static let accentInk = Color(hex: 0x0B0A26)

    static let folderBlue = Color(hex: 0x60A5FA)
    static let bookTeal = Color(hex: 0x38BDF8)
    static let mediaCoral = Color(hex: 0xFB7185)
    static let musicPurple = Color(hex: 0xC084FC)
    static let successGreen = Color(hex: 0x4ADE80)
    static let dangerRed = Color(hex: 0xFF6B6B)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

struct TKOSPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(TKOSTheme.accentInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed ? TKOSTheme.accentYellowHover : TKOSTheme.accentYellow)
                    .opacity(isEnabled ? 1.0 : 0.45)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct TKOSSecondaryButtonStyle: ButtonStyle {
    var destructive: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(destructive ? TKOSTheme.dangerRed : TKOSTheme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed ? TKOSTheme.surfaceHover : TKOSTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(
                                destructive ? TKOSTheme.dangerRed.opacity(0.35) : TKOSTheme.border,
                                lineWidth: 1
                            )
                    )
                    .opacity(isEnabled ? 1.0 : 0.45)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
