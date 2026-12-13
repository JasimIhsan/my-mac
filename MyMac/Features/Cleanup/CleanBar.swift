import SwiftUI

/// What's selected, and the button that cleans it.
struct CleanBar: View {
    @EnvironmentObject var model: AppViewModel

    var body: some View {
        let count = model.selectedItems.count
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.isCleaning ? "Cleaning…" : (count == 1 ? "1 item selected" : "\(count) items selected")
                     + (model.isCleaning ? "" : " across all categories"))
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(ByteFormat.string(model.selectedBytes)).font(Theme.number(17))
                    Text(model.selectionUsesTrash ? "after emptying the Trash" : "to free")
                        .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            if model.isCleaning { ProgressView().controlSize(.small) }
            Button("Deselect All") { model.setSelection(model.allItems, selected: false) }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(count == 0 || model.isCleaning)
            Button { model.cleanSelected() } label: {
                Label("Review & Clean", systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(count == 0 || model.isCleaning)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Review the selected items before anything is removed (⌘⌫)")
        }
        .floatingBar()
    }
}
