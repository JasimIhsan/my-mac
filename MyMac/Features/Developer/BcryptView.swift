import AppKit
import SwiftUI

/// Hash a password with bcrypt, or check one against an existing hash.
struct BcryptView: View {
    @ObservedObject var model: DevToolsModel
    @State private var isWorking = false
    @State private var matched: Bool?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Text or password", text: model.input(.bcrypt))
                .textFieldStyle(.roundedBorder)
                .onSubmit(makeHash)
            HStack(spacing: 12) {
                Stepper("Cost: \(model.bcryptCost)", value: $model.bcryptCost, in: Bcrypt.costRange)
                    .help("Higher is slower to crack and slower to compute. 10 is usual.")
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button("Make Hash", action: makeHash)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isWorking || password.isEmpty)
            }
            if password.utf8.count > Bcrypt.maxBytes {
                Text("bcrypt only uses the first \(Bcrypt.maxBytes) bytes of this text.")
                    .font(Theme.caption).foregroundStyle(Theme.caution)
            }
            if !model.bcryptHash.isEmpty {
                HStack(spacing: 10) {
                    Text(model.bcryptHash).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.bcryptHash, forType: .string)
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .card(padding: 10)
            }

            SectionTitle("Check against a hash")
                .padding(.top, 8)
            HStack(spacing: 8) {
                TextField("Paste a bcrypt hash to compare with the text above", text: $model.bcryptCompare)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(compare)
                Button("Check", action: compare)
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(isWorking || password.isEmpty || model.bcryptCompare.isEmpty)
            }
            if let matched {
                Pill(text: matched ? "Matches" : "Doesn't match", color: matched ? Theme.safe : Theme.danger)
            }
            if let error {
                Text(error).font(Theme.caption).foregroundStyle(Theme.caution)
            }
            Text("bcrypt is one-way: a hash can be checked against text, but never turned back into it.")
                .font(Theme.caption).foregroundStyle(Theme.textTertiary)
        }
        // An old result would be about different text.
        .onChange(of: password) { _ in matched = nil; error = nil; model.bcryptHash = "" }
        .onChange(of: model.bcryptCompare) { _ in matched = nil; error = nil }
    }

    private var password: String { model.inputs[.bcrypt] ?? "" }

    private func makeHash() {
        let text = password, cost = model.bcryptCost
        perform({ try Bcrypt.hash(text, cost: cost) }) { if text == password { model.bcryptHash = $0 } }
    }

    private func compare() {
        guard !model.bcryptCompare.isEmpty else { return }
        let text = password, hash = model.bcryptCompare
        perform({ try Bcrypt.matches(text, hash: hash) }) { if text == password { matched = $0 } }
    }

    /// High costs take seconds, so the work happens off the main thread.
    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T, then: @escaping (T) -> Void) {
        guard !isWorking, !password.isEmpty else { return }
        isWorking = true
        error = nil
        Task {
            do {
                then(try await Task.detached(operation: work).value)
            } catch let failure {
                error = (failure as? DevToolError)?.message ?? UserMessage.failure("make the hash", error: failure).displayText
            }
            isWorking = false
        }
    }
}
