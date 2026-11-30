import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    var vm: TransferViewModel
    @State private var targetedFolderId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            brandHeader
            deviceCard
            Divider()
                .overlay(TKOSTheme.border)
                .padding(.horizontal, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tablet folders")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)

                    ForEach(QuickFolder.curated) { folder in
                        sidebarRow(folder)
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 11))
                    .foregroundStyle(TKOSTheme.successGreen)
                Text("System files hidden")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TKOSTheme.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .padding(.top, 14)
        .frame(width: 236)
        .background(TKOSTheme.deepNavy)
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            Image("BrandDino")
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 34)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(TKOSTheme.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(TKOSTheme.border, lineWidth: 1)
                        )
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("TheKids Transfer")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
                Text("for TheKids OS")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TKOSTheme.textSecondary)
            }
        }
        .padding(.horizontal, 14)
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch vm.connectionState {
            case .connected(let name, let kind):
                HStack(spacing: 7) {
                    Circle()
                        .fill(TKOSTheme.successGreen)
                        .frame(width: 8, height: 8)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text(kind.rawValue)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(TKOSTheme.accentYellow)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(TKOSTheme.accentYellow.opacity(0.14)))
                }

                if let storage = vm.storage, storage.capacityBytes > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(TKOSTheme.border)
                                Capsule()
                                    .fill(TKOSTheme.accentYellow)
                                    .frame(width: max(6, geo.size.width * storage.usedFraction))
                            }
                        }
                        .frame(height: 6)

                        Text("\(storage.freeString) free of \(storage.capacityString)")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(TKOSTheme.textSecondary)
                    }
                }

            case .needsFileTransfer(let name):
                HStack(spacing: 7) {
                    Circle()
                        .fill(TKOSTheme.accentYellow)
                        .frame(width: 8, height: 8)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                        .lineLimit(1)
                }
                Text("Switch USB to File transfer")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TKOSTheme.accentYellow)

            case .lockedNoStorage(let name):
                HStack(spacing: 7) {
                    Circle()
                        .fill(TKOSTheme.accentYellow)
                        .frame(width: 8, height: 8)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                        .lineLimit(1)
                }
                Text("Unlock tablet screen")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TKOSTheme.accentYellow)

            case .busyClaimed(let name):
                HStack(spacing: 7) {
                    Circle()
                        .fill(TKOSTheme.dangerRed)
                        .frame(width: 8, height: 8)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                        .lineLimit(1)
                }
                Text("Busy in another Mac app")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TKOSTheme.dangerRed)

            case .connecting(let name):
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(name ?? "Connecting…")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                        .lineLimit(1)
                }

            case .waitingForCable:
                HStack(spacing: 7) {
                    Circle()
                        .fill(TKOSTheme.textSecondary.opacity(0.45))
                        .frame(width: 8, height: 8)
                    Text("No tablet connected")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(TKOSTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(TKOSTheme.border, lineWidth: 1)
                )
        )
        .padding(.horizontal, 12)
    }

    private func sidebarRow(_ folder: QuickFolder) -> some View {
        let isSelected = vm.isConnected && (
            folder.path == "/"
                ? vm.currentPath == "/"
                : (vm.currentPath == folder.path || vm.currentPath.hasPrefix(folder.path + "/"))
        )
        let isInteractive = vm.isConnected && !vm.isTransferring && !vm.isLoadingDirectory
        let isDropTarget = isInteractive && targetedFolderId == folder.id

        return Button {
            guard isInteractive else { return }
            vm.navigate(to: folder.path, createIfMissing: folder.path != "/")
        } label: {
            HStack(spacing: 10) {
                Image(systemName: folder.sfSymbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSelected ? TKOSTheme.accentInk : folder.tint)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(folder.title)
                        .font(.system(size: 13, weight: isSelected ? .bold : .medium, design: .rounded))
                        .foregroundStyle(isSelected ? TKOSTheme.accentInk : TKOSTheme.textPrimary)
                    if let subtitle = folder.subtitle {
                        Text(subtitle)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(isSelected ? TKOSTheme.accentInk.opacity(0.75) : TKOSTheme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? TKOSTheme.accentYellow : (isDropTarget ? TKOSTheme.surfaceHover : Color.clear))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isDropTarget ? TKOSTheme.accentYellow : Color.clear, lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .opacity(vm.isConnected ? (vm.isTransferring ? 0.65 : 1.0) : 0.45)
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { targetedFolderId == folder.id },
                set: { targetedFolderId = $0 ? folder.id : nil }
            )
        ) { providers in
            guard isInteractive else { return false }
            extractDroppedFileURLs(from: providers) { urls in
                if !urls.isEmpty {
                    vm.upload(urls: urls, to: folder.path)
                }
            }
            return true
        }
    }
}

func extractDroppedFileURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
    var urls: [URL] = []
    let lock = NSLock()
    let group = DispatchGroup()

    for provider in providers {
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
        group.enter()
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            defer { group.leave() }
            let raw: URL?
            if let data = item as? Data {
                raw = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                raw = direct
            } else if let str = item as? String {
                raw = URL(string: str)
            } else {
                raw = nil
            }
            if let raw, raw.isFileURL {
                // Convert macOS Finder file-reference URLs (file:///.file/id=...) to real POSIX file paths.
                let normalized = (raw as NSURL).filePathURL ?? raw.standardizedFileURL
                lock.lock()
                urls.append(normalized)
                lock.unlock()
            }
        }
    }

    group.notify(queue: .main) {
        completion(urls)
    }
}
