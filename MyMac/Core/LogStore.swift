import Foundation

struct LogEntry: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case command, stdout, stderr, info, error }
    let id = UUID()
    let date = Date()
    let kind: Kind
    let text: String
}

/// Every command run and its output, for the Log window.
@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []
    private let limit = 5_000

    nonisolated var sink: ShellRunner.LogSink {
        { [weak self] entry in
            Task { @MainActor in self?.append(entry) }
        }
    }

    func append(_ entry: LogEntry) {
        entries.append(entry)
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    func clear() { entries.removeAll() }

    var plainText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return entries.map { "[\(f.string(from: $0.date))] \($0.text)" }.joined(separator: "\n")
    }
}
