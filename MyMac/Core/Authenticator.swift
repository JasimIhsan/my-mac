import LocalAuthentication

/// Asks for Touch ID or the login password before anything is removed for good.
enum Authenticator {
    enum Outcome: Equatable {
        case approved
        case cancelled
        case unavailable(String)
    }

    static func confirm(reason: String) async -> Outcome {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var error: NSError?
        // .deviceOwnerAuthentication = Touch ID when available, with the account password as fallback.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .unavailable(UserMessage.failure("This Mac can't ask for Touch ID or your password right now.", detail: error?.localizedDescription).displayText)
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                ? .approved : .cancelled
        } catch let laError as LAError where [.userCancel, .appCancel, .systemCancel].contains(laError.code) {
            return .cancelled
        } catch {
            return .unavailable(UserMessage.failure("Touch ID or your password couldn't be checked. Please try again.", detail: error.localizedDescription).displayText)
        }
    }
}
