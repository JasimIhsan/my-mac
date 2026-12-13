import SwiftUI

/// What's typed into the utilities, kept while you move around the app. Never saved to disk.
@MainActor
final class DevToolsModel: ObservableObject {
    enum Tool: String, CaseIterable {
        case json = "JSON", jwt = "JWT", base64 = "Base64", url = "URL", time = "Timestamp", uuid = "UUID", hash = "Hash", bcrypt = "bcrypt"
    }

    @Published var tool = Tool.json
    @Published var inputs: [Tool: String] = [:]
    @Published var minify = false
    @Published var decode = false
    @Published var uuids: [String] = []
    @Published var uuidCount = 1
    @Published var lowercaseUUIDs = true
    @Published var bcryptCost = 10
    @Published var bcryptHash = ""
    @Published var bcryptCompare = ""

    func input(_ tool: Tool) -> Binding<String> {
        Binding(get: { self.inputs[tool] ?? "" }, set: { self.inputs[tool] = $0 })
    }

    func generateUUIDs() {
        uuids = (0..<uuidCount).map { _ in lowercaseUUIDs ? UUID().uuidString.lowercased() : UUID().uuidString }
    }
}
