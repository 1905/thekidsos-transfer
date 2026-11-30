import SwiftUI

struct ContentView: View {
    @Bindable var vm: TransferViewModel

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(vm: vm)

            Rectangle()
                .fill(TKOSTheme.border)
                .frame(width: 1)

            ZStack(alignment: .bottom) {
                if vm.isConnected {
                    connectedWorkspace
                } else {
                    ConnectGuideView(vm: vm)
                }

                if let banner = vm.banner {
                    bannerView(banner)
                        .padding(.horizontal, 18)
                        .padding(.bottom, vm.isConnected ? 50 : 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let progress = vm.transferProgress {
                    transferOverlay(progress)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TKOSTheme.background)
        }
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.2), value: vm.banner?.id)
        .sheet(isPresented: $vm.showNewFolderSheet) {
            NewFolderSheet(isPresented: $vm.showNewFolderSheet) { name in
                vm.createFolder(named: name)
            }
        }
        .alert(
            "Delete \(vm.selectedItems.count == 1 ? "“\(vm.selectedItems[0].name)”" : "\(vm.selectedItems.count) items")?",
            isPresented: $vm.showDeleteConfirmation
        ) {
            Button("Delete", role: .destructive) {
                vm.deleteSelectedItems()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deleted files are removed permanently from the tablet.")
        }
        .onAppear {
            vm.start()
        }
        .onDisappear {
            vm.stop()
        }
    }

    private var connectedWorkspace: some View {
        VStack(spacing: 0) {
            topActionBar
            Rectangle().fill(TKOSTheme.border).frame(height: 1)

            if vm.isInBooksArea {
                booksTipBar
                Rectangle().fill(TKOSTheme.border.opacity(0.6)).frame(height: 1)
            }

            FileBrowserView(vm: vm)

            Rectangle().fill(TKOSTheme.border).frame(height: 1)
            bottomStatusBar
        }
    }

    private var topActionBar: some View {
        HStack(spacing: 10) {
            Button {
                vm.navigateUp()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(TKOSSecondaryButtonStyle())
            .disabled(!vm.canNavigateUp || vm.isTransferring)
            .help("Go to parent folder (⌘↑)")

            // Breadcrumb trail
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(vm.breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(TKOSTheme.textSecondary.opacity(0.6))
                        }
                        Button {
                            vm.navigate(to: crumb.path)
                        } label: {
                            Text(crumb.name)
                                .font(.system(size: 13, weight: idx == vm.breadcrumbs.count - 1 ? .bold : .medium, design: .rounded))
                                .foregroundStyle(idx == vm.breadcrumbs.count - 1 ? TKOSTheme.textPrimary : TKOSTheme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(idx == vm.breadcrumbs.count - 1 ? TKOSTheme.surface : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isTransferring)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Search box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(TKOSTheme.textSecondary)
                TextField("Filter", text: $vm.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
                    .frame(width: 110)
                if !vm.searchQuery.isEmpty {
                    Button {
                        vm.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(TKOSTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(TKOSTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(TKOSTheme.border, lineWidth: 1)
                    )
            )

            Button {
                vm.showNewFolderSheet = true
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .buttonStyle(TKOSSecondaryButtonStyle())
            .disabled(vm.isTransferring || vm.isLoadingDirectory)
            .help("New Folder (⇧⌘N)")

            Button {
                vm.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(TKOSSecondaryButtonStyle())
            .disabled(vm.isTransferring)
            .help("Refresh (⌘R)")

            Button {
                vm.chooseAndAddFiles()
            } label: {
                Label("Add Files", systemImage: "plus")
            }
            .buttonStyle(TKOSSecondaryButtonStyle())
            .disabled(vm.isTransferring || vm.isLoadingDirectory)

            Button {
                vm.chooseAndAddBooks()
            } label: {
                Label("Add Books", systemImage: "books.vertical.fill")
            }
            .buttonStyle(TKOSPrimaryButtonStyle())
            .disabled(vm.isTransferring || vm.isLoadingDirectory)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(TKOSTheme.background)
    }

    private var booksTipBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TKOSTheme.accentYellow)
            Text("Drop PDF, EPUB, or CBZ books here — ReadMe automatically shows new books in the ")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(TKOSTheme.textSecondary)
            + Text("New")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(TKOSTheme.accentYellow)
            + Text(" category.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(TKOSTheme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(TKOSTheme.surface.opacity(0.65))
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 12) {
            let count = vm.filteredItems.count
            Text(count == 1 ? "1 item" : "\(count) items")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(TKOSTheme.textSecondary)

            if !vm.selectedItems.isEmpty {
                Text("· \(vm.selectedItems.count) selected")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
            }

            Spacer()

            if !vm.selectedItems.isEmpty {
                Button {
                    vm.chooseAndDownloadSelected()
                } label: {
                    Label("Copy to Mac", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(TKOSSecondaryButtonStyle())
                .disabled(vm.isTransferring)

                Button {
                    vm.showDeleteConfirmation = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(TKOSSecondaryButtonStyle(destructive: true))
                .disabled(!vm.canDeleteSelection || vm.isTransferring)
                .help(vm.canDeleteSelection ? "Delete selected items" : "Core tablet folders are protected")
            } else {
                Text("Drag files from Finder to copy to tablet")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(TKOSTheme.textSecondary.opacity(0.8))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(TKOSTheme.deepNavy)
    }

    private func bannerView(_ banner: StatusBanner) -> some View {
        let icon: String
        let accent: Color
        switch banner.style {
        case .bookAdded:
            icon = "books.vertical.fill"
            accent = TKOSTheme.accentYellow
        case .success:
            icon = "checkmark.circle.fill"
            accent = TKOSTheme.successGreen
        case .error:
            icon = "exclamationmark.triangle.fill"
            accent = TKOSTheme.dangerRed
        }

        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
                if let detail = banner.detail {
                    Text(detail)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                }
            }

            Spacer(minLength: 8)

            Button {
                vm.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(TKOSTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(TKOSTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(accent.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        )
    }

    private func transferOverlay(_ progress: TransferProgressInfo) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                HStack {
                    Text(progress.title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(TKOSTheme.textPrimary)
                    Spacer()
                    if !progress.isIndeterminate {
                        Text("\(progress.itemIndex) / \(progress.itemCount)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(TKOSTheme.accentYellow)
                            .monospacedDigit()
                    }
                }

                Text(progress.currentFilename)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(TKOSTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if progress.isIndeterminate {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(TKOSTheme.accentYellow)
                } else {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(TKOSTheme.accentYellow)
                }

                HStack {
                    if let detail = progress.byteDetail {
                        Text(detail)
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(TKOSTheme.textSecondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button("Cancel") {
                        vm.cancelTransfer()
                    }
                    .buttonStyle(TKOSSecondaryButtonStyle())
                }
            }
            .padding(22)
            .frame(width: 380)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(TKOSTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(TKOSTheme.border, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.5), radius: 22, y: 8)
            )
        }
    }
}
