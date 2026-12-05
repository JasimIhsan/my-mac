import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var model: AppViewModel
    @Binding var selection: SidebarSelection?

    var body: some View {
        List(selection: $selection) {
            Section {
                row(title: "All Items", icon: "square.stack.3d.up", bytes: model.totalReclaimable,
                    scanning: model.isScanning)
                    .tag(SidebarSelection.all)
            }
            Section("Categories") {
                ForEach(model.cleaners, id: \.id) { cleaner in
                    let state = model.states[cleaner.id] ?? CategoryState()
                    row(title: cleaner.name, icon: cleaner.icon,
                        bytes: cleaner.isImplemented ? state.cleanableBytes : nil,
                        scanning: state.isScanning, dimmed: !cleaner.isImplemented,
                        warning: state.notice.map { $0.kind != .info } ?? false)
                        .tag(SidebarSelection.category(cleaner.id))
                }
            }
            Section("Apps") {
                Label("Uninstaller", systemImage: "xmark.app")
                    .tag(SidebarSelection.uninstaller)
            }
            Section {
                Label("History", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarSelection.history)
            }
        }
        .listStyle(.sidebar)
    }

    private func row(title: String, icon: String, bytes: Int64?, scanning: Bool,
                     dimmed: Bool = false, warning: Bool = false) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            if scanning {
                ProgressView().controlSize(.small)
            } else if warning {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if let bytes {
                Text(ByteFormat.string(bytes)).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("Soon").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .opacity(dimmed ? 0.6 : 1)
    }
}
