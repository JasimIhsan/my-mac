import Foundation

struct HistoryEntry: Identifiable, Codable, Hashable {
    struct Item: Codable, Hashable {
        var category: String
        var name: String
        var size: Int64
    }

    var id = UUID()
    var date: Date
    var dryRun: Bool
    var freedBytes: Int64
    var items: [Item]
    var failures: [String]
}

/// Past cleanups, saved to ~/Library/Application Support/My Mac/history.json.
@MainActor
final class CleaningHistory: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    private let fileURL: URL

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("My Mac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("history.json")
        load()
    }

    var totalFreed: Int64 { entries.filter { !$0.dryRun }.reduce(0) { $0 + $1.freedBytes } }

    func add(_ entry: HistoryEntry) {
        entries.insert(entry, at: 0)
        if entries.count > 500 { entries.removeLast(entries.count - 500) }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(entries) { try? data.write(to: fileURL, options: .atomic) }
    }
}
