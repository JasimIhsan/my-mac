import AppKit
import SwiftUI

/// What's typed into the utilities, kept while you move around the app. Never saved to disk.
@MainActor
final class DevToolsModel: ObservableObject {
    enum Tool: String, CaseIterable {
        case json = "JSON", jwt = "JWT", base64 = "Base64", url = "URL", time = "Timestamp", uuid = "UUID", hash = "Hash"
    }

    @Published var tool = Tool.json
    @Published var inputs: [Tool: String] = [:]
    @Published var minify = false
    @Published var decode = false
    @Published var uuids: [String] = []
    @Published var uuidCount = 1
    @Published var lowercaseUUIDs = true

    func input(_ tool: Tool) -> Binding<String> {
        Binding(get: { self.inputs[tool] ?? "" }, set: { self.inputs[tool] = $0 })
    }

    func generateUUIDs() {
        uuids = (0..<uuidCount).map { _ in lowercaseUUIDs ? UUID().uuidString.lowercased() : UUID().uuidString }
    }
}

struct DevToolsView: View {
    @ObservedObject var model: DevToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Developer Utilities",
                       subtitle: "Format, decode and convert. Everything stays on your Mac.",
                       icon: "wrench.and.screwdriver.fill", color: Theme.accent) { EmptyView() }
            Picker("", selection: $model.tool) {
                ForEach(DevToolsModel.Tool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 24).padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 10) {
                switch model.tool {
                case .json: json
                case .jwt: jwt
                case .base64, .url: encoder
                case .time: timestamp
                case .uuid: uuid
                case .hash: hash
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Pieces

    private func editor(_ tool: DevToolsModel.Tool, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(placeholder).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("Paste") { model.inputs[tool] = NSPasteboard.general.string(forType: .string) ?? "" }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Clear") { model.inputs[tool] = "" }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled((model.inputs[tool] ?? "").isEmpty)
            }
            CodeEditor(text: model.input(tool)).boxed()
        }
    }

    private func copyButton(_ text: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } label: { Label("Copy", systemImage: "doc.on.doc") }
            .buttonStyle(SecondaryButtonStyle())
    }

    private func output(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                copyButton(text)
            }
            CodeEditor(text: .constant(text), isEditable: false).boxed()
        }
    }

    private func problem(_ error: Error) -> some View {
        Label((error as? DevToolError)?.message ?? error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
            .font(Theme.caption).foregroundStyle(Theme.caution)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .textSelection(.enabled)
    }

    private func values(_ rows: [(label: String, value: String)]) -> some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.label) { row in
                HStack(spacing: 10) {
                    Text(row.label).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                        .frame(width: 130, alignment: .leading)
                    Text(row.value).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .lineLimit(2).truncationMode(.middle)
                    Spacer()
                    copyButton(row.value)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    // MARK: Tools

    @ViewBuilder private var json: some View {
        let input = model.inputs[.json] ?? ""
        editor(.json, placeholder: "Paste JSON")
        Picker("", selection: $model.minify) {
            Text("Format").tag(false)
            Text("Minify").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        if input.isEmpty {
            output("Result", "")
        } else {
            switch Result(catching: { try DevTools.formatJSON(input, minify: model.minify) }) {
            case .success(let text): output("Valid JSON", text)
            case .failure(let error): problem(error)
            }
        }
    }

    @ViewBuilder private var jwt: some View {
        let input = model.inputs[.jwt] ?? ""
        editor(.jwt, placeholder: "Paste a token").frame(maxHeight: 130)
        if !input.isEmpty {
            switch Result(catching: { try DevTools.decodeJWT(input) }) {
            case .success(let token):
                HStack(spacing: 10) {
                    if let expires = token.expiresAt {
                        Pill(text: expires < Date() ? "Expired" : "Not expired",
                             color: expires < Date() ? Theme.danger : Theme.safe)
                        Text("Expires \(expires.formatted(date: .abbreviated, time: .standard))")
                    }
                    if let issued = token.issuedAt {
                        Text("Issued \(issued.formatted(date: .abbreviated, time: .standard))")
                    }
                    Spacer()
                    Text("Signature not verified")
                }
                .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                HStack(spacing: 10) {
                    output("Header", token.header)
                    output("Payload", token.payload)
                }
            case .failure(let error): problem(error)
            }
        } else {
            Spacer()
        }
    }

    @ViewBuilder private var encoder: some View {
        let tool = model.tool
        let input = model.inputs[tool] ?? ""
        Picker("", selection: $model.decode) {
            Text("Encode").tag(false)
            Text("Decode").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        editor(tool, placeholder: model.decode ? "Paste encoded text" : "Type or paste text")
        switch Result(catching: { () throws -> String in
            if input.isEmpty { return "" }
            if tool == .base64 { return model.decode ? try DevTools.base64Decode(input) : DevTools.base64Encode(input) }
            return model.decode ? try DevTools.urlDecode(input) : DevTools.urlEncode(input)
        }) {
        case .success(let text): output("Result", text)
        case .failure(let error): problem(error)
        }
    }

    @ViewBuilder private var timestamp: some View {
        let input = model.inputs[.time] ?? ""
        HStack(spacing: 8) {
            TextField("Unix time, or a date like 2026-01-31 14:30:00", text: model.input(.time))
                .textFieldStyle(.roundedBorder)
            Button("Now") { model.inputs[.time] = String(Int(Date().timeIntervalSince1970)) }
                .buttonStyle(SecondaryButtonStyle())
        }
        if let date = DevTools.parseDate(input) {
            values(DevTools.describe(date))
        } else if !input.isEmpty {
            problem(DevToolError("That isn't a Unix time or a date I can read."))
        }
    }

    @ViewBuilder private var uuid: some View {
        HStack(spacing: 12) {
            Stepper("How many: \(model.uuidCount)", value: $model.uuidCount, in: 1...100)
            Toggle("Lowercase", isOn: $model.lowercaseUUIDs).toggleStyle(.checkbox)
            Spacer()
            Button("Generate") { model.generateUUIDs() }.buttonStyle(PrimaryButtonStyle())
        }
        output("UUIDs", model.uuids.joined(separator: "\n"))
    }

    @ViewBuilder private var hash: some View {
        editor(.hash, placeholder: "Type or paste text")
        values(DevTools.hashes(model.inputs[.hash] ?? ""))
    }
}

private extension View {
    func boxed() -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
    }
}

/// A plain monospaced text box. SwiftUI's own editor turns straight quotes into curly ones, which breaks JSON.
private struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable = true

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false
        view.isEditable = isEditable
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 6, height: 8)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { text.wrappedValue = view.string }
        }
    }
}
