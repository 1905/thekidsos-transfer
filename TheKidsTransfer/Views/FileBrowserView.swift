import SwiftUI
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @Bindable var vm: TransferViewModel
    @State private var sortOrder = [KeyPathComparator(\TabletItem.name, comparator: .localizedStandard)]
    @State private var isDropTargeted = false

    private var sortedItems: [TabletItem] {
        let visible = vm.filteredItems
        let folders = visible.filter { $0.isFolder }.sorted(using: sortOrder)
        let files = visible.filter { !$0.isFolder }.sorted(using: sortOrder)
        return folders + files
    }

    var body: some View {
        ZStack {
            if vm.isLoadingDirectory && vm.items.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(TKOSTheme.accentYellow)
                    Text("Loading folder…")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(TKOSTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sortedItems.isEmpty {
                emptyFolderState
            } else {
                Table(sortedItems, selection: $vm.selection, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name) { item in
                        HStack(spacing: 9) {
                            Image(systemName: item.sfSymbol)
                                .font(.system(size: 15))
                                .foregroundStyle(item.iconColor)
                                .frame(width: 20)

                            Text(item.name)
                                .font(.system(size: 13, weight: item.isFolder ? .semibold : .regular, design: .rounded))
                                .foregroundStyle(TKOSTheme.textPrimary)
                                .lineLimit(1)

                            if item.isSupportedBook {
                                Text("ReadMe")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(TKOSTheme.accentYellow)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(TKOSTheme.accentYellow.opacity(0.14)))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .width(min: 200)

                    TableColumn("Kind", value: \.kindLabel) { item in
                        Text(item.kindLabel)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(TKOSTheme.textSecondary)
                    }
                    .width(min: 75, ideal: 92, max: 115)

                    TableColumn("Size", value: \.size) { item in
                        Text(item.sizeString)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(TKOSTheme.textSecondary)
                            .monospacedDigit()
                    }
                    .width(min: 65, ideal: 80, max: 100)

                    TableColumn("Modified", value: \.sortableDate) { item in
                        Text(item.dateString)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(TKOSTheme.textSecondary)
                    }
                    .width(min: 115, ideal: 138, max: 165)
                }
                .scrollContentBackground(.hidden)
                .background(TKOSTheme.background)
                .contextMenu(forSelectionType: TabletItem.ID.self) { ids in
                    let chosen = vm.filteredItems.filter { ids.contains($0.id) }
                    if chosen.count == 1, let first = chosen.first, first.isFolder {
                        Button {
                            vm.navigateInto(first)
                        } label: {
                            Label("Open Folder", systemImage: "folder")
                        }
                        .disabled(vm.isTransferring)
                    }
                    if !chosen.isEmpty {
                        Button {
                            vm.selection = ids
                            vm.chooseAndDownloadSelected()
                        } label: {
                            Label("Copy to Mac…", systemImage: "square.and.arrow.down")
                        }
                        .disabled(vm.isTransferring)
                        Divider()
                        Button(role: .destructive) {
                            vm.selection = ids
                            vm.showDeleteConfirmation = true
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(vm.isTransferring || chosen.contains(where: { $0.isProtectedRootFolder }))
                    } else {
                        Button {
                            vm.showNewFolderSheet = true
                        } label: {
                            Label("New Folder…", systemImage: "folder.badge.plus")
                        }
                        .disabled(vm.isTransferring || vm.isLoadingDirectory)
                        Button {
                            vm.chooseAndAddFiles()
                        } label: {
                            Label("Copy Files Here…", systemImage: "plus.circle")
                        }
                        .disabled(vm.isTransferring || vm.isLoadingDirectory)
                    }
                } primaryAction: { ids in
                    guard !vm.isTransferring, !vm.isLoadingDirectory else { return }
                    if let firstId = ids.first,
                       let item = vm.filteredItems.first(where: { $0.id == firstId }),
                       item.isFolder {
                        vm.navigateInto(item)
                    }
                }
            }

            // Loading scrim when switching folders while previous items are still on screen.
            if vm.isLoadingDirectory && !vm.items.isEmpty {
                ZStack {
                    TKOSTheme.background.opacity(0.6)
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(TKOSTheme.accentYellow)
                        Text("Loading folder…")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(TKOSTheme.textPrimary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(TKOSTheme.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(TKOSTheme.border, lineWidth: 1)
                            )
                    )
                }
            }

            if isDropTargeted && !vm.isTransferring && !vm.isLoadingDirectory {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(TKOSTheme.accentYellow.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                            .foregroundStyle(TKOSTheme.accentYellow)
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: vm.isInBooksArea ? "books.vertical.fill" : "arrow.down.doc.fill")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(TKOSTheme.accentYellow)
                            Text("Drop to copy into \(vm.currentPath == "/" ? "Tablet Storage" : (vm.currentPath as NSString).lastPathComponent)")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(TKOSTheme.textPrimary)
                        }
                        .padding(20)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(TKOSTheme.surface.opacity(0.95))
                        )
                    }
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard !vm.isTransferring, !vm.isLoadingDirectory else { return false }
            extractDroppedFileURLs(from: providers) { urls in
                if !urls.isEmpty {
                    vm.upload(urls: urls)
                }
            }
            return true
        }
    }

    private var emptyFolderState: some View {
        VStack(spacing: 12) {
            Image(systemName: vm.searchQuery.isEmpty ? (vm.isInBooksArea ? "books.vertical" : "folder") : "magnifyingglass")
                .font(.system(size: 34))
                .foregroundStyle(TKOSTheme.textSecondary.opacity(0.7))

            if vm.searchQuery.isEmpty {
                Text(vm.isInBooksArea ? "Drop books here" : "This folder is empty")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
                Text(
                    vm.isInBooksArea
                        ? "Drag PDF, EPUB, or CBZ files from Finder here — ReadMe will show them in New."
                        : "Drag files or folders from Finder anywhere in this window to copy them."
                )
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(TKOSTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

                Button {
                    if vm.isInBooksArea { vm.chooseAndAddBooks() } else { vm.chooseAndAddFiles() }
                } label: {
                    Label(vm.isInBooksArea ? "Add Books…" : "Add Files…", systemImage: "plus")
                }
                .buttonStyle(TKOSPrimaryButtonStyle())
                .disabled(vm.isTransferring || vm.isLoadingDirectory)
                .padding(.top, 4)
            } else {
                Text("No matches for “\(vm.searchQuery)”")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(TKOSTheme.textPrimary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
