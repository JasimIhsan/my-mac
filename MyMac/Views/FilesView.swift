import AppKit
import SwiftUI

/// Large files and duplicate files in the folders you choose.
struct FilesView: View {
    @ObservedObject var model: FilesModel
    @State private var tab = Tab.large
    @State private var minimumMB = 100
    @State private var confirming = false

    private enum Tab: String { case large = "Large files", duplicates = "Duplicates" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Large & Duplicate Files",
                       subtitle: "Find what takes the most space, and files you have more than once.",
                       icon: "doc.on.doc.fill", color: Theme.accent) {
                if model.isScanning {
                    Button("Cancel") { model.cancel() }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button { model.scan() } label: {
                        Label(model.result == nil ? "Scan" : "Rescan", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.folders.isEmpty)
                }
            }
            folderBar.padding(.horizontal, 24).padding(.bottom, 12)
            if let message = model.message {
                Banner(style: .info, title: "Done", message: message, onDismiss: { model.message = nil })
                    .padding(.horizontal, 24).padding(.bottom, 12)
            }
            if model.isScanning {
                EmptyState(icon: "magnifyingglass", title: model.progress, loading: true)
            } else if let result = model.result {
                results(result)
            } else {
                EmptyState(icon: "doc.text.magnifyingglass", title: "Nothing scanned yet",
                           message: "Press Scan. Nothing is removed until you select files and confirm.")
            }
            if !model.selected.isEmpty && !model.isScanning { actionBar }
        }
        .onChange(of: tab) { _ in model.clearSelection() }
        .onChange(of: minimumMB) { _ in model.clearSelection() }
        .confirmationDialog("Move \(model.selected.count) file\(model.selected.count == 1 ? "" : "s") to the Trash?",
                            isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.trashSelected() }
        } message: {
            Text("\(ByteFormat.string(model.selectedBytes)) in total. You can put them back from the Trash.")
        }
    }

    private var folderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.folders, id: \.path) { folder in
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                        Text(folder.lastPathComponent)
                        Button { model.removeFolder(folder) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(Theme.textTertiary)
                            .help("Don't scan this folder")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).frame(height: Theme.controlHeight)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .help((folder.path as NSString).abbreviatingWithTildeInPath)
                }
                Button { model.chooseFolder() } label: { Label("Add Folder…", systemImage: "plus") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .disabled(model.isScanning)
    }

    @ViewBuilder private func results(_ result: FileScanResult) -> some View {
        let large = result.large.filter { $0.size >= Int64(minimumMB) * 1_000_000 }
        let wasted = result.duplicates.reduce(Int64(0)) { $0 + $1.wastedBytes }

        HStack(spacing: 10) {
            Picker("", selection: $tab) {
                Text("\(Tab.large.rawValue) (\(large.count))").tag(Tab.large)
                Text("\(Tab.duplicates.rawValue) (\(result.duplicates.count))").tag(Tab.duplicates)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            if tab == .large {
                Picker("Bigger than", selection: $minimumMB) {
                    Text("50 MB").tag(50)
                    Text("100 MB").tag(100)
                    Text("500 MB").tag(500)
                    Text("1 GB").tag(1000)
                }
                .fixedSize()
            } else if !result.duplicates.isEmpty {
                Text("\(ByteFormat.string(wasted)) in extra copies")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                Button("Select Extra Copies") { model.selectExtraCopies() }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 10)

        if tab == .large && large.isEmpty {
            EmptyState(icon: "checkmark.circle", title: "No files that big")
        } else if tab == .duplicates && result.duplicates.isEmpty {
            EmptyState(icon: "checkmark.circle", title: "No duplicate files")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if tab == .large {
                        ForEach(large) { row($0) }
                    } else {
                        ForEach(result.duplicates) { group in
                            Text("\(group.files.count) COPIES · \(ByteFormat.string(group.files[0].diskSize)) EACH")
                                .font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                                .padding(.top, 8)
                            ForEach(group.files) { row($0) }
                        }
                    }
                    Text("\(result.filesChecked) files checked. Hidden files, apps and photo libraries, node_modules, "
                         + "~/Library and files that are only in iCloud are skipped, and duplicates inside Git projects "
                         + "aren't listed."
                         + (result.unreadableFolders > 0 ? " \(result.unreadableFolders) folders couldn't be read." : ""))
                        .font(Theme.caption).foregroundStyle(Theme.textTertiary).padding(.top, 8)
                }
                .padding(.horizontal, 24).padding(.bottom, 16)
            }
        }
    }

    private func row(_ file: FoundFile) -> some View {
        let isOn = model.selected.contains(file.path)
        let allowed = model.canSelect(file)
        return HStack(spacing: 10) {
            CheckCircle(isOn: isOn, enabled: allowed) { model.toggle(file) }
                .help(allowed ? "Select" : "At least one copy is always kept")
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(file.folder).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if file.inRepository { Pill(text: "Git project", color: Theme.caution) }
            Text(file.modified, style: .date).font(Theme.caption).foregroundStyle(Theme.textTertiary)
            Text(ByteFormat.string(file.diskSize)).font(Theme.number(12.5, weight: .semibold))
                .frame(width: 80, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(GhostIconButtonStyle())
            .help("Show in Finder")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(isOn ? Theme.accent : Theme.stroke))
    }

    private var actionBar: some View {
        HStack {
            Text("\(model.selected.count) selected · \(ByteFormat.string(model.selectedBytes))")
                .font(Theme.number(13, weight: .medium))
            Spacer()
            Button("Deselect All") { model.clearSelection() }.buttonStyle(SecondaryButtonStyle())
            Button { confirming = true } label: { Label("Move to Trash", systemImage: "trash") }
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(Theme.card)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}
