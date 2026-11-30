import SwiftUI

struct NewFolderSheet: View {
    @Binding var isPresented: Bool
    var onCreate: (String) -> Void

    @State private var folderName: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New folder")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(TKOSTheme.textPrimary)

            TextField("Folder name (e.g. Dog Man)", text: $folderName)
                .textFieldStyle(.plain)
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(TKOSTheme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(TKOSTheme.background)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(TKOSTheme.border, lineWidth: 1)
                        )
                )
                .focused($isFocused)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel") {
                    isPresented = false
                }
                .buttonStyle(TKOSSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

                Button("Create") {
                    submit()
                }
                .buttonStyle(TKOSPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 340)
        .background(TKOSTheme.surface)
        .onAppear {
            isFocused = true
        }
    }

    private func submit() {
        let trimmed = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed)
        isPresented = false
    }
}
