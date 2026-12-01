import SwiftUI

struct ConnectGuideView: View {
    var vm: TransferViewModel

    var body: some View {
        VStack(spacing: 22) {
            Image("BrandDino")
                .resizable()
                .scaledToFit()
                .frame(height: 118)

            switch vm.connectionState {
            case .needsFileTransfer(let deviceName):
                statusPill(color: TKOSTheme.accentYellow, text: "\(deviceName) plugged in")

                VStack(spacing: 8) {
                    Text("Switch your tablet to File transfer")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)

                    Text("Follow these quick steps on the tablet while keeping the USB cable plugged in:")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    stepRow(number: "1", title: "Open Parents mode", detail: "Tap the gear icon in the bottom-right corner (or Parents on the lock screen) and enter your Parent PIN.")
                    stepRow(number: "2", title: "Unlock tablet temporarily", detail: "Go to Tablet → Kid lock → tap Unlock tablet (stay on the Parents screen).")
                    stepRow(number: "3", title: "Turn on File transfer", detail: "Swipe down twice from the top-left edge, tap Android System → “Charging this device via USB” (Tap for more options), and pick File transfers/Android Auto.")
                }
                .padding(18)
                .frame(maxWidth: 490)
                .background(cardBackground)

                Button {
                    vm.retryConnect()
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(TKOSPrimaryButtonStyle())

            case .lockedNoStorage(let deviceName):
                statusPill(color: TKOSTheme.accentYellow, text: "\(deviceName) connected · storage locked")

                VStack(spacing: 8) {
                    Text("Unlock your tablet screen")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)

                    Text("Android hides internal storage over USB while the screen is locked or sleeping.")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                }

                VStack(alignment: .leading, spacing: 12) {
                    stepRow(number: "1", title: "Wake and unlock the tablet", detail: "Keep the screen awake on the Parents screen while copying files.")
                    stepRow(number: "2", title: "Confirm File transfer is selected", detail: "Swipe down twice from the top-left edge and make sure USB is set to File transfers/Android Auto.")
                }
                .padding(18)
                .frame(maxWidth: 490)
                .background(cardBackground)

                Button {
                    vm.retryConnect()
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(TKOSPrimaryButtonStyle())

            case .busyClaimed(let deviceName):
                statusPill(color: TKOSTheme.dangerRed, text: "\(deviceName) is busy in another app")

                VStack(spacing: 8) {
                    Text("Close other USB transfer apps")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)

                    Text("Only one Mac app can talk to a tablet over USB MTP at a time.")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    stepRow(number: "1", title: "Quit competing apps", detail: "Quit Android File Transfer, OpenMTP, Image Capture, Photos, or Preview if open.")
                    stepRow(number: "2", title: "Reconnect", detail: "Click Check again below (or unplug and replug the USB cable).")
                }
                .padding(18)
                .frame(maxWidth: 490)
                .background(cardBackground)

                Button {
                    vm.retryConnect()
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(TKOSPrimaryButtonStyle())

            case .connecting(let deviceName):
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(TKOSTheme.accentYellow)
                    Text("Connecting to \(deviceName ?? "your tablet")…")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                    Text("Opening safe storage view")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                }

            default:
                VStack(spacing: 8) {
                    Text("Connect your TheKids tablet")
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                    Text("Plug in your tablet with a USB cable to browse storage and drop books, movies, or music.")
                        .font(.system(size: 13.5, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }

                HStack(spacing: 12) {
                    featurePill(icon: "books.vertical.fill", tint: TKOSTheme.accentYellow, text: "PDF, EPUB & CBZ → ReadMe New")
                    featurePill(icon: "shield.lefthalf.filled", tint: TKOSTheme.successGreen, text: "System files safely hidden")
                }

                Button {
                    vm.retryConnect()
                } label: {
                    Label("Scan USB", systemImage: "cable.connector")
                }
                .buttonStyle(TKOSSecondaryButtonStyle())
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TKOSTheme.background)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(TKOSTheme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(TKOSTheme.border, lineWidth: 1)
            )
    }

    private func statusPill(color: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.12)))
    }

    private func stepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(TKOSTheme.accentInk)
                .frame(width: 24, height: 24)
                .background(Circle().fill(TKOSTheme.accentYellow))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
                Text(detail)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(TKOSTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func featurePill(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(TKOSTheme.textPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(TKOSTheme.surface)
                .overlay(Capsule().stroke(TKOSTheme.border, lineWidth: 1))
        )
    }
}
