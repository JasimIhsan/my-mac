import AppKit
import Foundation
import SwiftUI

struct CategoryState {
    var items: [CleanItem] = []
    var isScanning = false
    var hasScanned = false
    var notice: CleanerNotice?
    var lastScan: Date?
    /// Breakdown of what the category's space is made of (System Data).
    var insights: [StorageInsight] = []

    var cleanableBytes: Int64 { items.filter(\.isCleanable).reduce(0) { $0 + $1.size } }
}

struct QuickCleanReport: Equatable {
    let date: Date
    let freedBytes: Int64
    let itemCount: Int
    let failureCount: Int
}

struct PendingClean: Identifiable {
    let id = UUID()
    let items: [CleanItem]
}

enum SidebarSelection: Hashable {
    case all
    case category(String)
    case history
    case uninstaller
    case storage
    case git
    case services
    case files
    case updates
    case power
    case awake
    case devTools
    case activity(ActivityPage)
}

@MainActor
final class AppViewModel: ObservableObject {
    let settings: AppSettings
    let log: LogStore
    let history: CleaningHistory
    let cleaners: [any Cleaner]
    let uninstaller: UninstallerModel
    let updater: UpdaterModel
    let activity: ActivityModel
    let storage = StorageModel()
    let services: ServicesModel
    let files = FilesModel()
    let updates: UpdatesModel
    let power: PowerModel
    let awake = KeepAwakeModel()
    let devTools = DevToolsModel()
    let loginItem = LoginItem()
    let git: GitAccountsModel
    private var didLaunch = false
    private let permissions = PermissionTracker()

    @Published var states: [String: CategoryState] = [:]
    @Published var selection: Set<String> = []
    @Published var deniedPaths: [String] = []
    @Published var fullDiskAccessDismissed = false

    // Cleaning flow
    @Published var pendingClean: PendingClean?
    @Published var isCleaning = false
    @Published var lastResult: CleanResult?
    /// What the last Quick Clean did; shown in the menu bar and on the Storage page.
    @Published var lastQuickClean: QuickCleanReport?
    private var quickCleanInProgress = false

    private var scanTask: Task<Void, Never>?

    init(settings: AppSettings? = nil, log: LogStore? = nil, history: CleaningHistory? = nil) {
        let settings = settings ?? AppSettings()
        let log = log ?? LogStore()
        self.settings = settings
        self.log = log
        self.history = history ?? CleaningHistory()
        let shell = ShellRunner(log: log.sink)
        uninstaller = UninstallerModel(shell: shell, log: log, history: self.history)
        updater = UpdaterModel(shell: shell, log: log)
        activity = ActivityModel(shell: shell, log: log)
        services = ServicesModel(shell: shell)
        updates = UpdatesModel(shell: shell)
        power = PowerModel(shell: shell)
        git = GitAccountsModel(shell: shell)
        let env = CleanerEnvironment(shell: shell, log: log.sink,
                                     settings: settings.box, permissions: permissions)
        cleaners = [
            DockerCleaner(env: env),
            PackageCacheCleaner(env: env),
            NodeModulesCleaner(env: env),
            XcodeCleaner(env: env),
            AndroidCleaner(env: env),
            OtherToolsCleaner(env: env),
            SystemDataCleaner(env: env),
        ]
        for c in cleaners { states[c.id] = CategoryState() }
    }

    /// Starts the work that runs for as long as My Mac does: RAM and CPU sampling, the update check, Git accounts
    /// and, unless the app started quietly at login, the first scan. Safe to call more than once; not run under tests.
    func launch() {
        guard !didLaunch, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        didLaunch = true
        Task {
            await BackgroundLaunch.waitUntilDecided()
            if !BackgroundLaunch.isQuiet { scanIfNeeded() }
        }
        updater.check()
        activity.start()
        if awake.startAtLaunch { awake.start(minutes: nil) }
        // Coming from the standalone switcher, which started at login: keep that behaviour.
        if git.importFromStandaloneApp(), !loginItem.isOn { loginItem.set(true) }
        git.start()
    }

    /// Runs the first scan if none has run yet. After a quiet start this happens when the menu or window is opened.
    func scanIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              !isScanning, states.values.allSatisfy({ !$0.hasScanned }) else { return }
        rescan()
    }

    // MARK: Derived values

    var allItems: [CleanItem] { cleaners.flatMap { states[$0.id]?.items ?? [] } }
    var isScanning: Bool { states.values.contains { $0.isScanning } }
    var scanProgress: Double {
        let done = states.values.filter { !$0.isScanning }.count
        return Double(done) / Double(max(states.count, 1))
    }
    var totalReclaimable: Int64 { states.values.reduce(0) { $0 + $1.cleanableBytes } }
    var selectedItems: [CleanItem] { allItems.filter { selection.contains($0.id) && $0.isCleanable } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var selectionUsesTrash: Bool { settings.useTrash && selectedItems.contains(where: \.isFileDeletion) }
    var showFullDiskAccessBanner: Bool { !deniedPaths.isEmpty && !fullDiskAccessDismissed }

    func cleaner(_ id: String) -> (any Cleaner)? { cleaners.first { $0.id == id } }

    func items(for selection: SidebarSelection?) -> [CleanItem] {
        switch selection {
        case .category(let id): return states[id]?.items ?? []
        default: return allItems
        }
    }

    // MARK: Scanning

    func rescan(only ids: Set<String>? = nil) {
        if ids == nil { scanTask?.cancel() }
        permissions.reset()
        let targets = cleaners.filter { ids?.contains($0.id) ?? true }
        for c in targets { states[c.id]?.isScanning = true }
        log.append(LogEntry(kind: .info, text: "Scanning " + targets.map(\.name).joined(separator: ", ") + "…"))

        scanTask = Task { [weak self] in
            // Each category scans on its own background task; results arrive as each finishes.
            await withTaskGroup(of: (String, [CleanItem], CleanerNotice?, [StorageInsight]).self) { group in
                for cleaner in targets {
                    group.addTask(priority: .utility) {
                        let items = await cleaner.scan()
                        return (cleaner.id, items, cleaner.notice, (cleaner as? InsightProviding)?.insights ?? [])
                    }
                }
                for await (id, items, notice, insights) in group {
                    self?.apply(id: id, items: items, notice: notice, insights: insights)
                }
            }
            self?.deniedPaths = self?.permissions.deniedPaths ?? []
        }
    }

    private func apply(id: String, items: [CleanItem], notice: CleanerNotice?, insights: [StorageInsight]) {
        let previousIDs = Set(states[id]?.items.map(\.id) ?? [])
        states[id] = CategoryState(items: items, isScanning: false, hasScanned: true, notice: notice,
                                   lastScan: Date(), insights: insights)
        // Keep the user's choices for items that are still there; pre-select new ones as the cleaner suggests.
        let currentIDs = Set(items.map(\.id))
        selection.subtract(previousIDs.subtracting(currentIDs))
        for item in items where !previousIDs.contains(item.id) && item.preselected && item.isCleanable {
            selection.insert(item.id)
        }
        log.append(LogEntry(kind: .info, text: "\(cleaner(id)?.name ?? id): \(items.count) items, "
                            + ByteFormat.string(states[id]?.cleanableBytes ?? 0) + " reclaimable"))
    }

    // MARK: Selection

    /// Idempotent, so a table re-applying a checkbox value never flips it.
    func setSelected(_ item: CleanItem, _ selected: Bool) {
        guard item.isCleanable, selection.contains(item.id) != selected else { return }
        if selected { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    func toggle(_ item: CleanItem) {
        guard item.isCleanable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func setSelection(_ items: [CleanItem], selected: Bool) {
        let ids = Set(items.filter(\.isCleanable).map(\.id))
        let updated = selected ? selection.union(ids) : selection.subtracting(ids)
        if updated != selection { selection = updated }
    }

    // MARK: Cleaning

    /// Selects every safe item and opens the confirmation sheet.
    func smartClean() {
        let safe = allItems.filter { $0.risk == .safe && $0.isCleanable && ($0.safety?.isSafe ?? true) }
        selection = Set(safe.map(\.id))
        requestClean(safe)
    }

    func cleanSelected() { requestClean(selectedItems) }

    // MARK: Quick Clean

    /// Caches that are safe to remove without review.
    var quickCleanItems: [CleanItem] { QuickClean.items(in: allItems) }
    var quickCleanBytes: Int64 { quickCleanItems.reduce(0) { $0 + $1.size } }
    var canQuickClean: Bool { !isScanning && !isCleaning && !quickCleanItems.isEmpty }

    /// Removes the safe caches right away. They are deleted for good, not moved to the Trash,
    /// because the Trash wouldn't give the space back and every one of them is rebuilt by its app.
    func quickCleanCaches() {
        let items = quickCleanItems
        guard canQuickClean else { return }
        quickCleanInProgress = true
        log.append(LogEntry(kind: .info, text: "Quick Clean: \(items.count) safe caches (\(ByteFormat.string(quickCleanBytes)))"))
        performClean(items, dryRun: false, useTrash: false)
    }

    func requestClean(_ items: [CleanItem]) {
        guard !items.isEmpty, !isCleaning else { return }
        pendingClean = PendingClean(items: items.sorted { ($0.cleanerID, $1.size) < ($1.cleanerID, $0.size) })
    }

    func performClean(_ items: [CleanItem], dryRun: Bool, useTrash: Bool) {
        pendingClean = nil
        isCleaning = true
        log.append(LogEntry(kind: .info, text: (dryRun ? "Dry run: " : "Cleaning ")
                            + "\(items.count) items (\(ByteFormat.string(items.reduce(0) { $0 + $1.size })))"
            + (items.contains(where: \.isFileDeletion) ? (useTrash ? ", files to Trash" : ", files deleted permanently") : "")))

        let groups = Dictionary(grouping: items, by: \.cleanerID)
        let cleaners = self.cleaners
        Task {
            var total = CleanResult(dryRun: dryRun, useTrash: useTrash)
            await CleanOptions.$useTrash.withValue(useTrash) {
                for cleaner in cleaners {
                    guard let group = groups[cleaner.id], !group.isEmpty else { continue }
                    do {
                        total.merge(try await cleaner.clean(items: group, dryRun: dryRun))
                    } catch {
                        total.failures += group.map { CleanFailure(itemName: $0.name, message: error.localizedDescription) }
                    }
                }
            }
            finishClean(total, cleanerIDs: Set(groups.keys))
        }
    }

    private func finishClean(_ result: CleanResult, cleanerIDs: Set<String>) {
        isCleaning = false
        if quickCleanInProgress {
            // The menu bar and Storage page show this; no dialog for a one-click action.
            quickCleanInProgress = false
            lastQuickClean = QuickCleanReport(date: Date(), freedBytes: result.freedBytes,
                                              itemCount: result.cleaned.count, failureCount: result.failures.count)
            storage.refreshDisk()
        } else {
            lastResult = result
        }
        let names = Dictionary(uniqueKeysWithValues: cleaners.map { ($0.id, $0.name) })
        history.add(HistoryEntry(
            date: Date(), dryRun: result.dryRun, freedBytes: result.freedBytes,
            items: result.cleaned.map { .init(category: names[$0.cleanerID] ?? $0.cleanerID, name: $0.name, size: $0.size) },
            failures: result.failures.map { "\($0.itemName): \($0.message)" }))
        log.append(LogEntry(kind: result.failures.isEmpty ? .info : .error,
            text: (result.dryRun ? "Dry run finished: would free " : "Finished: freed ")
                + ByteFormat.string(result.freedBytes)
                + (result.failures.isEmpty ? "" : ", \(result.failures.count) failed")))
        if !result.dryRun {
            selection.subtract(result.cleaned.map(\.id))
            rescan(only: cleanerIDs)
        }
    }

    // MARK: Full Disk Access

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
