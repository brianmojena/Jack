import XCTest
@testable import JackCore

final class AntigravityACPTests: XCTestCase {
    private func events(_ update: [String: Any], state: inout AntigravityACP.State) -> [ChatEvent] {
        var sawText = false
        return AntigravityACP.updateEvents(update, namespace: "n", state: &state, sawText: &sawText)
    }

    func testToolUpdatesKeepTheTitleAndMapTheirStatus() {
        var state = AntigravityACP.State()
        let start = events(["sessionUpdate": "tool_call", "toolCallId": "c1", "title": "Run ls", "status": "in_progress",
                            "rawInput": ["command": "ls"]], state: &state)
        guard case let .tool(id, title, detail, status) = start.first else { return XCTFail("no tool event") }
        XCTAssertEqual(id, "antigravity-n-tool-c1")
        XCTAssertEqual([title, detail, status], ["Run ls", "ls", "running"])
        // An update carries only what changed: title and input must survive it.
        let done = events(["sessionUpdate": "tool_call_update", "toolCallId": "c1", "status": "completed",
                           "content": [["type": "content", "content": ["type": "text", "text": "a.txt"]]]], state: &state)
        guard case let .tool(_, title2, detail2, status2) = done.first else { return XCTFail("no tool event") }
        XCTAssertEqual([title2, detail2, status2], ["Run ls", "a.txt", "completed"])
    }

    func testMessagesThoughtsCommandsModesAndContext() {
        var state = AntigravityACP.State()
        var saw = false
        let text = AntigravityACP.updateEvents(["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "hola"]],
                                               namespace: "n", state: &state, sawText: &saw)
        guard case let .text(_, value, replace) = text.first else { return XCTFail() }
        XCTAssertTrue(saw); XCTAssertEqual(value, "hola"); XCTAssertFalse(replace)
        let thought = events(["sessionUpdate": "agent_thought_chunk", "content": ["type": "text", "text": "pienso"]], state: &state)
        guard case let .reasoning(_, thinking, _) = thought.first else { return XCTFail() }
        XCTAssertEqual(thinking, "pienso")
        let commands = events(["sessionUpdate": "available_commands_update",
                               "availableCommands": [["name": "plan", "description": "Plan", "input": ["hint": "tarea"]]]], state: &state)
        guard case let .commands(list) = commands.first else { return XCTFail() }
        XCTAssertEqual(list, [ChatCommand(name: "plan", description: "Plan", argumentHint: "tarea")])
        XCTAssertTrue(events(["sessionUpdate": "current_mode_update", "currentModeId": "default"], state: &state).isEmpty)
        guard case let .mode(mode) = events(["sessionUpdate": "current_mode_update", "currentModeId": "plan"], state: &state).first else { return XCTFail() }
        XCTAssertEqual(mode, "plan")
        guard case let .context(used, window) = events(["sessionUpdate": "usage_update", "used": 10, "size": 100], state: &state).first else { return XCTFail() }
        XCTAssertEqual([used, window], [10, 100])
    }

    func testPermissionRequestBecomesAnApprovalAndAnswersWithTheMatchingOption() throws {
        let options: [[String: Any]] = [["optionId": "o1", "name": "Allow", "kind": "allow_once"],
                                        ["optionId": "o2", "name": "Always", "kind": "allow_always"],
                                        ["optionId": "o3", "name": "Reject", "kind": "reject_once"]]
        let request = AntigravityACP.approval(rpcID: 7, params: ["toolCall": ["toolCallId": "c", "title": "Run rm", "rawInput": ["command": "rm x"]],
                                                                  "options": options])
        XCTAssertEqual(request.approval.id, "antigravity-acp-7")
        XCTAssertEqual(request.approval.title, "Run rm")
        XCTAssertEqual(request.approval.detail, "rm x")
        XCTAssertEqual(request.approval.choices, [ChatApprovalChoice(id: "always", title: "Always")])
        func option(_ choice: String) -> String? {
            ((AntigravityACP.permissionResult(request.pending, choice: choice)["outcome"] as? [String: Any])?["optionId"]) as? String
        }
        XCTAssertEqual(option("allow"), "o1")
        XCTAssertEqual(option("always"), "o2")
        XCTAssertEqual(option("deny"), "o3")
        let bare = PendingApproval(payload: ["rpcID": 1, "options": [[String: Any]]()], provider: "antigravity")
        XCTAssertEqual((AntigravityACP.permissionResult(bare, choice: "allow")["outcome"] as? [String: Any])?["outcome"] as? String, "cancelled")
    }

    func testThoughtLevelOnlyForEffortsACPKnows() {
        XCTAssertEqual(AntigravityACP.thoughtLevel("xhigh"), "xhigh")
        XCTAssertNil(AntigravityACP.thoughtLevel("max"))
        XCTAssertNil(AntigravityACP.thoughtLevel(""))
    }

    /// A scripted `agy acp`: the turn asks for a permission and only answers once the reply arrives.
    @MainActor func testDriverAsksForPermissionInTheChatAndCompletesTheTurn() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("jack-acp-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("agy")
        try """
        #!/usr/bin/env python3
        import sys, json
        def send(o): print(json.dumps(o), flush=True)
        for line in sys.stdin:
            m = json.loads(line)
            method, i = m.get("method"), m.get("id")
            if method == "initialize": send({"jsonrpc": "2.0", "id": i, "result": {"protocolVersion": 1}})
            elif method == "session/new": send({"jsonrpc": "2.0", "id": i, "result": {"sessionId": "s1"}})
            elif method == "session/prompt":
                send({"jsonrpc": "2.0", "id": 99, "method": "session/request_permission", "params": {"sessionId": "s1",
                      "toolCall": {"toolCallId": "c1", "title": "Run ls"},
                      "options": [{"optionId": "yes", "name": "Allow", "kind": "allow_once"}, {"optionId": "no", "name": "No", "kind": "reject_once"}]}})
                answer = json.loads(sys.stdin.readline())
                outcome = answer["result"]["outcome"].get("optionId")
                send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "s1", "update":
                      {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "got " + str(outcome)}}}})
                send({"jsonrpc": "2.0", "id": i, "result": {"stopReason": "end_turn"}})
            elif i is not None: send({"jsonrpc": "2.0", "id": i, "result": {}})
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let key = "providerExecutablePath.antigravity"
        let previous = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set(script.path, forKey: key)
        defer { if let previous { UserDefaults.standard.set(previous, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }

        let driver = ChatDriverFactory.make(.antigravity)
        var log: [ChatEvent] = []
        let conversation = ChatConversation(projectPath: NSTemporaryDirectory(), provider: .antigravity)
        try await driver.run(conversation: conversation, prompt: "hola", delegation: nil) { event in
            log.append(event)
            if case let .approval(approval) = event {
                Task { @MainActor in try await driver.respond(approvalID: approval.id, choice: "allow", message: nil) }
            }
        }
        XCTAssertTrue(log.contains { if case let .session(id) = $0 { return id == "s1" }; return false })
        XCTAssertTrue(log.contains { if case let .approval(a) = $0 { return a.title == "Run ls" }; return false })
        XCTAssertTrue(log.contains { if case let .text(_, text, _) = $0 { return text == "got yes" }; return false })
        XCTAssertTrue(log.contains { if case .completed = $0 { return true }; return false })
    }
}

final class AntigravityBypassTests: XCTestCase {
    func testBypassIsTheSkipPermissionsFlagNeverAMode() {
        XCTAssertEqual(ChatRunConfiguration.antigravityModeArguments(ChatRunMode.bypass.id), ["--dangerously-skip-permissions"])
        XCTAssertEqual(ChatRunConfiguration.antigravityModeArguments("auto"), ["--mode", "auto"])
        XCTAssertEqual(ChatRunConfiguration.antigravityModeArguments(nil), [])
        var conversation = ChatConversation(projectPath: NSTemporaryDirectory(), provider: .antigravity)
        conversation.mode = ChatRunMode.bypass.id
        for arguments in [ChatRunConfiguration.antigravityArguments(conversation),
                          TerminalWorkspaceEntry.antigravityArguments(conversation: conversation)] {
            XCTAssertTrue(arguments.contains("--dangerously-skip-permissions"))
            XCTAssertFalse(arguments.contains("--mode"))
        }
    }
}
