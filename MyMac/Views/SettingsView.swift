import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var model: AppViewModel
    @State private var selectedRoot: String?

    var body: some View {
        Form {
            Section("Safety") {
                Toggle("Dry run by default", isOn: $settings.dryRun)
                Text("When on, cleaning only logs what would be removed.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Deleted files", selection: $settings.useTrash) {
                    Text("Move to Trash").tag(true)
                    Text("Delete permanently").tag(false)
                }
                .pickerStyle(.radioGroup)
                Text("Tool commands (docker, npm cache clean, xcrun simctl…) always remove things directly.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("node_modules") {
                Stepper(value: $settings.stalenessDays, in: 1...365) {
                    Text("Pre-select projects untouched for \(settings.stalenessDays)+ days")
                }
                Text("A project counts as touched when its package.json, lockfile or git state changes.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Scan folders") {
                List(selection: $selectedRoot) {
                    ForEach(settings.scanRoots, id: \.self) { root in
                        HStack {
                            Image(systemName: "folder")
                            Text(root)
                            Spacer()
                            if !FileManager.default.fileExists(atPath: AppSettings.expand(root).path) {
                                Text("Not found").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tag(root)
                    }
                }
                .frame(height: 120)
                HStack {
                    Button("Add Folder…", action: addFolder)
                    Button("Remove") {
                        settings.scanRoots.removeAll { $0 == selectedRoot }
                        selectedRoot = nil
                    }
                    .disabled(selectedRoot == nil)
                    Spacer()
                    Button("Reset to Defaults") { settings.scanRoots = AppSettings.defaultRoots }
                }
            }

            Section("Updates") {
                LabeledContent("Source folder") {
                    Text(model.updater.sourceURL.map(AppSettings.abbreviate) ?? "Not set")
                        .lineLimit(1).truncationMode(.middle)
                }
                Text("Update builds My Mac from this folder and installs the new version. "
                     + "Installed: \(UpdaterModel.version) (\(model.updater.installedDescription)).")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Change…") {
                        if let url = UpdaterModel.pickSourceFolder() {
                            model.updater.sourceURL = url
                            model.updater.check()
                        }
                    }
                    Spacer()
                    Button("Check for Updates…") {
                        model.updater.showSheet = true
                        model.updater.check()
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Rescan Now") { model.rescan() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let path = AppSettings.abbreviate(url)
            // The whole home folder or the disk root would make the node_modules scan very slow.
            guard url.path != "/", url.path != FileManager.default.homeDirectoryForCurrentUser.path else { continue }
            if !settings.scanRoots.contains(path) { settings.scanRoots.append(path) }
        }
    }
}
