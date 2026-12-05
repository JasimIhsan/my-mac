import Foundation

/// Xcode build products, archives, device support files and unavailable simulators.
final class XcodeCleaner: Cleaner, @unchecked Sendable {
    let id = "xcode"
    let name = "Xcode"
    let icon = "hammer"
    let description = "DerivedData, archives, device support files and simulators for runtimes that are no longer installed."
    let riskLevel = RiskLevel.caution

    private let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    var notice: CleanerNotice? { noticeBox.notice }

    init(env: CleanerEnvironment) { self.env = env }

    var developer: URL { env.path("Library/Developer") }
    var derivedData: URL { developer.appendingPathComponent("Xcode/DerivedData") }
    var archives: URL { developer.appendingPathComponent("Xcode/Archives") }
    var simulatorCaches: URL { developer.appendingPathComponent("CoreSimulator/Caches") }
    var deviceSupportFolders: [URL] {
        ["iOS", "watchOS", "tvOS", "visionOS", "macOS"].map {
            developer.appendingPathComponent("Xcode/\($0) DeviceSupport")
        }
    }

    var validator: PathValidator {
        PathValidator(roots: [AllowedRoot(derivedData, .descendantsOnly),
                              AllowedRoot(archives, .descendantsOnly),
                              AllowedRoot(simulatorCaches, .selfAndDescendants)]
                      + deviceSupportFolders.map { AllowedRoot($0, .descendantsOnly) })
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        async let simulators = unavailableSimulators()
        var items: [CleanItem] = []
        items += scanDerivedData()
        items += scanArchives()
        items += scanDeviceSupport()
        if SizeCalculator.exists(simulatorCaches) {
            let size = env.measure(simulatorCaches, .init(trackModificationDates: true))
            if size.bytes > 0 {
                items.append(CleanItem(id: "xcode.simcaches", cleanerID: id, name: "Simulator caches",
                                       detail: AppSettings.abbreviate(simulatorCaches), size: size.bytes,
                                       lastModified: size.latestModification, risk: .safe,
                                       action: .delete(simulatorCaches), preselected: true))
            }
        }
        if let sims = await simulators { items.append(sims) }
        if items.isEmpty {
            noticeBox.notice = CleanerNotice(kind: .info, title: "Nothing to clean",
                                             message: "No DerivedData, archives or device support files were found.")
        }
        return items
    }

    private func children(of url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles])) ?? []
    }

    private func scanDerivedData() -> [CleanItem] {
        children(of: derivedData).compactMap { folder in
            let size = env.measure(folder, .init(trackModificationDates: true))
            guard size.bytes > 0 else { return nil }
            // "MyApp-abcdefghijk" → "MyApp"
            let raw = folder.lastPathComponent
            let display = raw.range(of: "-", options: .backwards).map { String(raw[..<$0.lowerBound]) } ?? raw
            return CleanItem(id: "xcode.dd:" + folder.path, cleanerID: id, name: display,
                             detail: "DerivedData · " + raw, size: size.bytes,
                             lastModified: size.latestModification ?? SizeCalculator.modificationDate(folder),
                             risk: .safe, action: .delete(folder), preselected: true)
        }
        .sorted { $0.size > $1.size }
    }

    private func scanArchives() -> [CleanItem] {
        children(of: archives).flatMap { dateFolder in
            children(of: dateFolder).filter { $0.pathExtension == "xcarchive" }.map { archive in
                let size = env.measure(archive)
                let plist = NSDictionary(contentsOf: archive.appendingPathComponent("Info.plist"))
                let appName = plist?["Name"] as? String ?? archive.deletingPathExtension().lastPathComponent
                let props = plist?["ApplicationProperties"] as? [String: Any]
                let version = props?["CFBundleShortVersionString"] as? String
                let build = props?["CFBundleVersion"] as? String
                let date = plist?["CreationDate"] as? Date ?? SizeCalculator.modificationDate(archive)
                var item = CleanItem(
                    id: "xcode.archive:" + archive.path, cleanerID: id,
                    name: appName + (version.map { " \($0)" } ?? "") + (build.map { " (\($0))" } ?? ""),
                    detail: "Archive · " + archive.lastPathComponent, size: size.bytes, lastModified: date,
                    risk: .caution, action: .delete(archive))
                item.note = "Archives hold the dSYMs needed to symbolicate crash reports for that release."
                return item
            }
        }
        .sorted { ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast) }
    }

    private func scanDeviceSupport() -> [CleanItem] {
        deviceSupportFolders.flatMap { folder -> [CleanItem] in
            let platform = folder.lastPathComponent.replacingOccurrences(of: " DeviceSupport", with: "")
            let versions = children(of: folder)
            // Keep the newest version per platform unselected: it's probably the device you use.
            let newest = versions.max { Self.compareVersions($0.lastPathComponent, $1.lastPathComponent) }
            return versions.map { v in
                let size = env.measure(v)
                var item = CleanItem(
                    id: "xcode.ds:" + v.path, cleanerID: id, name: "\(platform) \(v.lastPathComponent)",
                    detail: "Device support", size: size.bytes, lastModified: SizeCalculator.modificationDate(v),
                    risk: .safe, action: .delete(v), preselected: v != newest)
                item.note = "Xcode copies these again the next time that device is connected."
                return item
            }
        }
    }

    /// "17.4.1 (21E236)" style folder names, compared by their numeric version.
    static func compareVersions(_ a: String, _ b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let head = s.split(separator: " ").first.map(String.init) ?? s
            return head.split(separator: ".").map { Int($0) ?? 0 }
        }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    private func unavailableSimulators() async -> CleanItem? {
        guard env.shell.which("xcrun") != nil else { return nil }
        let result = await env.shell.run("xcrun", ["simctl", "list", "devices", "unavailable", "-j"], timeout: 60)
        guard result.succeeded, let data = result.stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runtimes = json["devices"] as? [String: [[String: Any]]] else { return nil }
        let devices = runtimes.values.flatMap { $0 }
        guard !devices.isEmpty else { return nil }

        let devicesRoot = developer.appendingPathComponent("CoreSimulator/Devices")
        var total: Int64 = 0
        for device in devices {
            if let udid = device["udid"] as? String {
                total += env.measure(devicesRoot.appendingPathComponent(udid)).bytes
            }
        }
        let names = devices.compactMap { $0["name"] as? String }
        var item = CleanItem(
            id: "xcode.unavailable-sims", cleanerID: id,
            name: "\(devices.count) unavailable simulator\(devices.count == 1 ? "" : "s")",
            detail: names.prefix(4).joined(separator: ", ") + (names.count > 4 ? "…" : ""),
            size: total, lastModified: nil, risk: .safe,
            action: .shell(tool: "xcrun", args: ["simctl", "delete", "unavailable"], fallbackDelete: nil, measure: nil),
            preselected: true)
        item.note = "Simulators whose iOS runtime is no longer installed. They can't be launched anyway."
        return item
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        await env.perform(items, validator: validator, dryRun: dryRun)
    }
}
