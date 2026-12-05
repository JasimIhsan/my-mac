import AppKit
import Combine
import Foundation

@MainActor
final class UninstallerModel: ObservableObject {
    enum Tab: Hashable { case apps, leftovers }
    enum Sort: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name", lastUsed = "Last Used"
        var id: String { rawValue }
    }

    @Published var tab: Tab = .apps
    @Published var sort: Sort = .size
    @Published var search = ""
    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var orphans: [OrphanGroup] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasScanned = false
    @Published var selectedAppID: String? { didSet { if let id = selectedAppID { loadDetails(appID: id) } } }
    @Published var selectedOrphanID: String?
    /// Measured files of each app, by app id.
    @Published private(set) var details: [String: [Leftover]] = [:]
    @Published private(set) var loading: Set<String> = []
    /// Leftover ids the user unticked.
    @Published var excluded: Set<String> = []
    @Published private(set) var runningIDs: Set<String> = []
    @Published var pending: UninstallPlan?
    @Published var lastResult: UninstallResult?
    @Published private(set) var isUninstalling = false

    private let shell: ShellRunner
    private let log: LogStore
    private let history: CleaningHistory
    private let locations = AppUninstaller.locations()
    private var index = LeftoverIndex()
    private var receipts: [String] = []
    private var observers: [NSObjectProtocol] = []

    init(shell: ShellRunner, log: LogStore, history: CleaningHistory) {
        self.shell = shell
        self.log = log
        self.history = history
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRunning() }
            })
        }
    }

    // MARK: Derived

    var visibleApps: [InstalledApp] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = query.isEmpty ? apps : apps.filter {
            $0.name.lowercased().contains(query) || $0.bundleID.lowercased().contains(query)
        }
        switch sort {
        case .size: return filtered.sorted { $0.bundleSize > $1.bundleSize }
        case .name: return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .lastUsed: return filtered.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    var visibleOrphans: [OrphanGroup] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = query.isEmpty ? orphans : orphans.filter { $0.key.lowercased().contains(query) }
        return list.sorted { $0.size > $1.size }
    }

    var selectedApp: InstalledApp? { apps.first { $0.id == selectedAppID } }
    var selectedOrphan: OrphanGroup? { orphans.first { $0.id == selectedOrphanID } }
    func isRunning(_ app: InstalledApp) -> Bool { runningIDs.contains(app.bundleID) }

    func chosen(_ items: [Leftover]) -> [Leftover] { items.filter { !excluded.contains($0.id) } }

    // MARK: Scanning

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        let (shell, locations) = (shell, locations)
        Task {
            let scanned = await Task.detached(priority: .userInitiated) { () -> ([InstalledApp], LeftoverIndex, [String], [OrphanGroup]) in
                let urls = AppUninstaller.findAppBundles()
                let apps = await Parallel.compactMap(urls) { url -> InstalledApp? in
                    guard var app = AppUninstaller.readApp(url) else { return nil }
                    app.bundleSize = SizeCalculator.size(of: url).bytes
                    return app
                }
                let index = AppUninstaller.buildIndex(locations)
                let pkgs = await shell.run("pkgutil", ["--pkgs"], timeout: 30, quiet: true)
                let receipts = AppUninstaller.parseReceipts(pkgs.stdout)
                var orphans = AppUninstaller.orphans(in: index, apps: apps) { id in
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
                }
                for i in orphans.indices {
                    orphans[i].leftovers = orphans[i].leftovers.map { AppUninstaller.measure($0, locations: locations) }
                }
                return (apps, index, receipts, orphans.filter { $0.size > 0 || $0.leftovers.count > 1 })
            }.value
            (apps, index, receipts, orphans) = scanned
            details = [:]
            isScanning = false
            hasScanned = true
            if selectedAppID == nil || selectedApp == nil { selectedAppID = visibleApps.first?.id }
            else if let id = selectedAppID { loadDetails(appID: id) }
            if selectedOrphan == nil { selectedOrphanID = visibleOrphans.first?.id }
            refreshRunning()
        }
    }

    private func loadDetails(appID: String) {
        guard details[appID] == nil, !loading.contains(appID),
              let app = apps.first(where: { $0.id == appID }) else { return }
        loading.insert(appID)
        let (index, apps, receipts, locations) = (index, apps, receipts, locations)
        Task {
            let items = await Task.detached(priority: .userInitiated) {
                AppUninstaller.leftovers(for: app, in: index, allApps: apps, receipts: receipts)
                    .map { AppUninstaller.measure($0, locations: locations) }
            }.value
            details[appID] = items
            excluded.formUnion(items.filter { !$0.preselected }.map(\.id))
            loading.remove(appID)
        }
    }

    func refreshRunning() {
        runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func quit(_ app: InstalledApp) {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).forEach { $0.terminate() }
    }

    // MARK: Uninstalling

    func requestUninstall(_ app: InstalledApp) {
        let items = chosen(details[app.id] ?? [])
        guard !items.isEmpty else { return }
        let includesApp = items.contains { $0.match == .bundle }
        pending = UninstallPlan(title: includesApp ? app.name : "\(app.name)'s files", app: app, items: items)
    }

    func requestRemove(_ group: OrphanGroup) {
        let items = chosen(group.leftovers)
        guard !items.isEmpty else { return }
        pending = UninstallPlan(title: "leftovers of \(group.key)", app: nil, items: items)
    }

    func perform(_ plan: UninstallPlan, useTrash: Bool, dryRun: Bool) {
        pending = nil
        isUninstalling = true
        let engine = UninstallEngine(shell: shell, log: log.sink, locations: locations)
        Task {
            let result = await engine.run(plan, useTrash: useTrash, dryRun: dryRun)
            history.add(HistoryEntry(
                date: Date(), dryRun: dryRun, freedBytes: result.freedBytes,
                items: result.removed.map { .init(category: "Uninstaller", name: $0.receiptID ?? AppSettings.abbreviate($0.url),
                                                  size: $0.size ?? 0) },
                failures: result.failures.map { "\($0.itemName): \($0.message)" }))
            isUninstalling = false
            lastResult = result
            if !dryRun && !result.removed.isEmpty {
                if plan.app != nil, result.removed.contains(where: { $0.match == .bundle }) { selectedAppID = nil }
                scan()
            }
        }
    }
}
