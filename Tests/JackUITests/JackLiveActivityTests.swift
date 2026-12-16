import JackCore
import XCTest
@testable import Jack

final class JackLiveActivityTests: XCTestCase {
    func testCountsOnlyActiveAgents() {
        typealias State = JackActivityAttributes.ContentState
        let state = State(statuses: [.idle, .running, .waiting, .queued, .failed, .running])
        XCTAssertEqual(state, State(running: 2, waiting: 1, queued: 1))
        XCTAssertEqual(state.total, 4)
        XCTAssertEqual(State(statuses: [.idle, .failed]).total, 0)
    }

    func testWaitingAgentComesFirstWithItsPermission() {
        let busy = ChatConversation(title: "Trabaja", projectPath: "/tmp", provider: .codex)
        let asking = ChatConversation(title: "Pide permiso", projectPath: "/tmp", provider: .claude)
        let state = JackActivityAttributes.ContentState(
            conversations: [busy, asking], statuses: [busy.id: .running, asking.id: .waiting],
            approvals: [asking.id: [ChatApproval(id: "a1", title: "Bash", detail: "rm -rf build\nls")]])
        XCTAssertEqual(state.agents.map(\.name), ["Pide permiso", "Trabaja"])
        XCTAssertEqual(state.approval?.approvalID, "a1")
        XCTAssertEqual(state.approval?.detail, "rm -rf build ls")
    }
}
