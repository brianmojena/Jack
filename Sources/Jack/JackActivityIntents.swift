#if !SWIFT_PACKAGE
import AppIntents

/// Where the activity's buttons reach Jack. The app sets `handler`; the extension only needs the type to draw the buttons,
/// because a `LiveActivityIntent` runs in the app's process.
enum JackActivityActions {
    @MainActor static var handler: ((_ conversationID: String, _ approvalID: String, _ allow: Bool) -> Void)?
}

@available(macOS 27.3, *)
struct RespondToApprovalIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Responder a un permiso de Jack"
    static let openAppWhenRun = false

    @Parameter(title: "Chat") var conversationID: String
    @Parameter(title: "Permiso") var approvalID: String
    @Parameter(title: "Permitir") var allow: Bool

    init() {}
    init(conversationID: String, approvalID: String, allow: Bool) {
        self.conversationID = conversationID; self.approvalID = approvalID; self.allow = allow
    }

    @MainActor func perform() async throws -> some IntentResult {
        JackActivityActions.handler?(conversationID, approvalID, allow)
        return .result()
    }
}
#endif
