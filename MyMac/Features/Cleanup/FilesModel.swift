import AppKit

/// Runs the large and duplicate file scan and moves chosen files to the Trash.
@MainActor
final class FilesModel: ObservableObject {
    @Published private(set) var folders: [URL]
    @Published private(set) var result: FileScanResult?
    @Published private(set) var isScanning = false
    @Published private(set) var progress = ""
    @Published private(set) var selected: Set<String> = []
    @Published var message: String?
    /// The paths that couldn't be moved and why, for developer builds.
    @Published var messageDetail: String?
    @Published var messageIsWarning = false

    private var task: Task<Void, Never>?
    private let defaults: UserDefaults
    private static let key = "fileFinderFolders"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let home = FileManager.default.homeDirectoryForCurrentUser
        folders = defaults.stringArray(forKey: Self.key)?.map { URL(fileURLWithPath: $0) }
            ?? ["Downloads", "Documents", "Desktop", "Movies"].map { home.appendingPathComponent($0) }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        setFolders(folders + panel.urls.filter { url in !folders.contains { $0.path == url.path } })
    }

    func removeFolder(_ folder: URL) {
        setFolders(folders.filter { $0 != folder })
    }

    private func setFolders(_ new: [URL]) {
        folders = new
        defaults.set(new.map(\.path), forKey: Self.key)
    }

    func scan() {
        guard !isScanning, !folders.isEmpty else { return }
        isScanning = true
        message = nil
        selected = []
        progress = "Starting…"
        let roots = folders
        task = Task {
            let worker = Task.detached(priority: .userInitiated) { [weak self] in
                try FileFinder.scan(roots: roots) { text in
                    Task { @MainActor in self?.progress = text }
                }
            }
            let outcome = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            if case .success(let found) = outcome { result = found }
            isScanning = false
        }
    }

    func cancel() { task?.cancel() }

    func canSelect(_ file: FoundFile) -> Bool {
        selected.contains(file.path)
            || FileFinder.canSelect(file.path, selected: selected, duplicates: result?.duplicates ?? [])
    }

    func toggle(_ file: FoundFile) {
        if selected.contains(file.path) {
            selected.remove(file.path)
        } else if canSelect(file) {
            selected.insert(file.path)
        }
    }

    /// Selects every copy except the one worth keeping in each set.
    func selectExtraCopies() {
        var new: Set<String> = []
        for group in result?.duplicates ?? [] {
            let keeper = group.suggestedKeeper
            new.formUnion(group.files.filter { $0 != keeper }.map(\.path))
        }
        selected = new
    }

    func clearSelection() { selected = [] }

    var selectedBytes: Int64 {
        guard let result else { return 0 }
        var sizes: [String: Int64] = [:]
        for file in result.large + result.duplicates.flatMap(\.files) { sizes[file.path] = file.diskSize }
        return selected.reduce(0) { $0 + (sizes[$1] ?? 0) }
    }

    func trashSelected() {
        guard var current = result else { return }
        var moved: Set<String> = []
        var freed: Int64 = 0
        var problems: [String] = []
        for file in FileFinder.removable(selected, in: current) {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: file.path), resultingItemURL: nil)
                moved.insert(file.path)
                freed += file.diskSize
            } catch {
                problems.append("\(file.path): \(error.localizedDescription)")
            }
        }
        let kept = selected.count - moved.count
        current.large.removeAll { moved.contains($0.path) }
        current.duplicates = current.duplicates.compactMap { group in
            var group = group
            group.files.removeAll { moved.contains($0.path) }
            return group.files.count > 1 ? group : nil
        }
        result = current
        selected = []
        message = "Moved \(moved.count) file\(moved.count == 1 ? "" : "s") (\(ByteFormat.string(freed))) to the Trash. "
            + "Empty the Trash to free the space."
            + (kept > 0 ? " \(kept) stayed because they changed since the scan or couldn't be moved." : "")
        messageDetail = problems.isEmpty ? nil : problems.joined(separator: "\n")
        messageIsWarning = kept > 0
    }
}
