import SwiftUI

@main
struct TheKidsTransferApp: App {
    @State private var viewModel = TransferViewModel()

    var body: some Scene {
        Window("TheKids Transfer", id: "main") {
            ContentView(vm: viewModel)
                .frame(minWidth: 780, minHeight: 500)
                .navigationTitle("TheKids Transfer")
        }
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Books to ReadMe…") {
                    viewModel.chooseAndAddBooks()
                }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!viewModel.isConnected || viewModel.isTransferring || viewModel.isLoadingDirectory)

                Button("Copy Files to Tablet…") {
                    viewModel.chooseAndAddFiles()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!viewModel.isConnected || viewModel.isTransferring || viewModel.isLoadingDirectory)

                Divider()

                Button("New Folder…") {
                    viewModel.showNewFolderSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!viewModel.isConnected || viewModel.isTransferring || viewModel.isLoadingDirectory)
            }

            CommandMenu("Tablet") {
                Button("Refresh") {
                    viewModel.refresh()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.isTransferring)

                Button("Go to Parent Folder") {
                    viewModel.navigateUp()
                }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(!viewModel.isConnected || !viewModel.canNavigateUp || viewModel.isTransferring)

                Divider()

                Button("Copy Selected to Mac…") {
                    viewModel.chooseAndDownloadSelected()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!viewModel.isConnected || viewModel.selectedItems.isEmpty || viewModel.isTransferring)

                Button("Delete Selected…") {
                    viewModel.showDeleteConfirmation = true
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!viewModel.isConnected || !viewModel.canDeleteSelection || viewModel.isTransferring)
            }
        }
    }
}
