import Foundation

/// A Homebrew service (`brew services`): Postgres, Redis and the like.
struct BrewService: Identifiable, Equatable, Sendable {
    let name: String
    /// brew's own word: started, stopped, none, error, scheduled…
    let status: String
    /// The user it runs as; nil when it isn't loaded.
    let user: String?

    var id: String { "brew:" + name }
    var isRunning: Bool { status == "started" || status == "scheduled" }
    var hasError: Bool { status == "error" }
    /// Services run by root need sudo, which My Mac doesn't use for this.
    var needsAdmin: Bool { user == "root" }

    var statusText: String {
        switch status {
        case "started": return "Running"
        case "scheduled": return "Scheduled"
        case "error": return "Stopped with an error"
        case "none", "stopped": return "Stopped"
        default: return status.capitalized
        }
    }
}

struct DevContainer: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// running, exited, paused, created…
    let state: String
    /// Docker's description, e.g. "Up 2 hours (healthy)".
    let status: String
    /// The Docker Compose project it belongs to, if any.
    let project: String?

    var isRunning: Bool { state == "running" || state == "restarting" || state == "paused" }
}

/// The containers of one Compose project, or a single container that isn't part of one.
struct ContainerGroup: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isProject: Bool
    let containers: [DevContainer]

    var runningCount: Int { containers.filter(\.isRunning).count }
    var isRunning: Bool { runningCount > 0 }
    var isFullyRunning: Bool { runningCount == containers.count }
}

enum ServiceAction: String, Sendable {
    case start, stop, restart
}

enum DevServicesParser {
    static let containerArguments = [
        "ps", "-a", "--format",
        "{{.ID}}\t{{.Names}}\t{{.State}}\t{{.Status}}\t{{.Label \"com.docker.compose.project\"}}",
    ]

    /// `brew services list --json`. Homebrew may print notices first, so parsing starts at the array.
    static func brewServices(_ json: String) -> [BrewService] {
        struct Entry: Decodable { let name: String; let status: String?; let user: String? }
        guard let start = json.firstIndex(of: "["),
              let entries = try? JSONDecoder().decode([Entry].self, from: Data(json[start...].utf8)) else { return [] }
        return entries.map { BrewService(name: $0.name, status: $0.status ?? "none", user: $0.user) }
            .sorted { $0.name < $1.name }
    }

    static func containers(_ output: String) -> [DevContainer] {
        output.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 4, !f[0].isEmpty else { return nil }
            let project = f.count > 4 && !f[4].isEmpty ? f[4] : nil
            return DevContainer(id: f[0], name: f[1], state: f[2], status: f[3], project: project)
        }
    }

    /// Projects first, then lone containers; whatever is running comes first within each.
    static func group(_ containers: [DevContainer]) -> [ContainerGroup] {
        let byKey = Dictionary(grouping: containers) { $0.project.map { "project:" + $0 } ?? "container:" + $0.id }
        return byKey.map { key, list in
            ContainerGroup(id: key, name: list[0].project ?? list[0].name, isProject: list[0].project != nil,
                           containers: list.sorted { $0.name < $1.name })
        }
        .sorted {
            if $0.isRunning != $1.isRunning { return $0.isRunning }
            if $0.isProject != $1.isProject { return $0.isProject }
            return $0.name < $1.name
        }
    }

    /// The containers an action applies to: start only what's stopped, stop only what's running.
    static func targets(_ action: ServiceAction, in containers: [DevContainer]) -> [String] {
        switch action {
        case .start: return containers.filter { !$0.isRunning }.map(\.id)
        case .stop: return containers.filter(\.isRunning).map(\.id)
        case .restart: return containers.filter(\.isRunning).map(\.id)
        }
    }
}
