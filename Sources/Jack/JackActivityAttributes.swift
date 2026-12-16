import Foundation

struct JackActivityAttributes: Codable {
    let started: Date

    struct ContentState: Codable, Hashable {
        var running = 0
        var waiting = 0
        var queued = 0
        /// The agents worth showing, those waiting for you first. Kept to a few: ActivityKit state is capped at 4 KB.
        var agents: [Agent] = []
        /// A permission the user can answer from the activity itself.
        var approval: Approval?

        var total: Int { running + waiting + queued }

        struct Agent: Codable, Hashable, Identifiable {
            var id: String
            var name: String
            /// What it is doing now, one short line.
            var detail: String
            var status: Status
            /// `ChatProvider.rawValue`, only to pick a color.
            var provider: String
            enum Status: String, Codable { case running, waiting, queued }
        }

        struct Approval: Codable, Hashable {
            var conversationID: String
            var approvalID: String
            var agent: String
            var tool: String
            var detail: String
        }
    }
}

#if !SWIFT_PACKAGE
import ActivityKit

@available(macOS 27.3, *)
extension JackActivityAttributes: ActivityAttributes {}
#endif
