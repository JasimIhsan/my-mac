import Foundation

enum UpdateSource: String, CaseIterable, Sendable {
    case formula = "Homebrew packages"
    case cask = "Homebrew apps"
    case npm = "Global npm packages"
    case rust = "Rust"
}

/// Something installed that has a newer version.
struct OutdatedPackage: Identifiable, Equatable, Sendable {
    let source: UpdateSource
    let name: String
    let installed: String
    let latest: String
    /// Pinned in Homebrew: the user asked for it to stay where it is.
    var pinned = false

    var id: String { "\(source.rawValue):\(name)" }

    /// The first number changed, so something may work differently afterwards.
    var isMajor: Bool {
        guard let old = installed.split(separator: ".").first.flatMap({ Int($0) }),
              let new = latest.split(separator: ".").first.flatMap({ Int($0) }),
              // Date-style versions (2026-10-20) aren't major releases.
              old < 1000, new < 1000 else { return false }
        return new > old
    }

    var updateCommand: (tool: String, arguments: [String]) {
        switch source {
        case .formula: return ("brew", ["upgrade", "--formula", name])
        case .cask: return ("brew", ["upgrade", "--cask", name])
        case .npm: return ("npm", ["install", "-g", "\(name)@latest"])
        case .rust: return ("rustup", name == "rustup" ? ["self", "update"] : ["update", name])
        }
    }

    var commandLine: String {
        ([updateCommand.tool] + updateCommand.arguments).map(ShellRunner.quote).joined(separator: " ")
    }
}

/// A language or runtime and the version in use.
struct ToolVersion: Identifiable, Equatable, Sendable {
    let name: String
    let version: String
    var id: String { name }
}

enum ToolUpdatesParser {
    /// `brew outdated --json=v2`. Nil if the output isn't that.
    static func brew(_ json: String) -> [OutdatedPackage]? {
        struct Entry: Decodable { let name: String; let installed_versions: [String]; let current_version: String; let pinned: Bool? }
        struct Output: Decodable { let formulae: [Entry]; let casks: [Entry] }
        guard let start = json.firstIndex(of: "{"),
              let output = try? JSONDecoder().decode(Output.self, from: Data(json[start...].utf8)) else { return nil }
        func map(_ entries: [Entry], _ source: UpdateSource) -> [OutdatedPackage] {
            entries.map {
                OutdatedPackage(source: source, name: $0.name, installed: $0.installed_versions.last ?? "?",
                                latest: $0.current_version, pinned: $0.pinned ?? false)
            }.sorted { $0.name < $1.name }
        }
        return map(output.formulae, .formula) + map(output.casks, .cask)
    }

    /// `npm outdated -g --json`. Empty output means everything is current; nil means it failed.
    static func npm(_ json: String) -> [OutdatedPackage]? {
        let text = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return [] }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              object["error"] == nil else { return nil }
        return object.compactMap { name, value in
            guard let info = value as? [String: Any], let current = info["current"] as? String,
                  let latest = info["latest"] as? String, current != latest else { return nil }
            return OutdatedPackage(source: .npm, name: name, installed: current, latest: latest)
        }.sorted { $0.name < $1.name }
    }

    /// `rustup check`, with lines like "stable-… - update available: 1.2.0 (abc 2026-01-01) -> 1.3.0 (…)".
    static func rustup(_ output: String) -> [OutdatedPackage] {
        output.split(separator: "\n").compactMap { line in
            let line = String(line)
            guard let separator = line.range(of: " - "),
                  let marker = line.range(of: "update available", options: .caseInsensitive),
                  let arrow = line.range(of: "->"), marker.upperBound <= arrow.lowerBound,
                  let old = version(in: String(line[marker.upperBound..<arrow.lowerBound])),
                  let new = version(in: String(line[arrow.upperBound...])) else { return nil }
            return OutdatedPackage(source: .rust, name: String(line[..<separator.lowerBound]), installed: old, latest: new)
        }
    }

    /// The first dotted number in a `--version` output.
    static func version(in output: String) -> String? {
        output.range(of: #"\d+(\.\d+)+"#, options: .regularExpression).map { String(output[$0]) }
    }
}
