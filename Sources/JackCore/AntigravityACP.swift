import Foundation

/// Agent Client Protocol (`agy acp`): the JSON-RPC over stdio that lets Antigravity ask for permissions,
/// announce its `/` commands and receive images inside Jack's chat, instead of the headless NDJSON.
enum AntigravityACP {
    /// What one turn must remember between updates: `tool_call_update` carries only the fields that changed.
    struct State {
        var tools: [String: (title: String, detail: String)] = [:]
    }

    static func updateEvents(_ update: [String: Any], namespace: String, state: inout State, sawText: inout Bool) -> [ChatEvent] {
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk":
            guard let text = text(update["content"]), !text.isEmpty else { return [] }
            sawText = true
            return [.text(id: "antigravity-\(namespace)-message", text: text, replace: false)]
        case "agent_thought_chunk":
            guard let text = text(update["content"]), !text.isEmpty else { return [] }
            return [.reasoning(id: "antigravity-\(namespace)-reasoning", text: text, replace: false)]
        case "tool_call", "tool_call_update":
            guard let callID = update["toolCallId"] as? String else { return [] }
            var known = state.tools[callID] ?? (title: "Herramienta", detail: "")
            if let title = update["title"] as? String, !title.isEmpty { known.title = title }
            let detail = detail(update)
            if !detail.isEmpty { known.detail = detail }
            state.tools[callID] = known
            let status: String
            switch update["status"] as? String {
            case "completed": status = "completed"
            case "failed": status = "failed"
            default: status = "running"
            }
            return [.tool(id: "antigravity-\(namespace)-tool-\(callID)", title: known.title, detail: known.detail, status: status)]
        case "available_commands_update":
            let commands = (update["availableCommands"] as? [[String: Any]] ?? []).compactMap { entry -> ChatCommand? in
                guard let name = entry["name"] as? String, !name.isEmpty else { return nil }
                let hint = (entry["input"] as? [String: Any])?["hint"] as? String ?? ""
                return ChatCommand(name: name, description: entry["description"] as? String ?? "", argumentHint: hint)
            }
            return commands.isEmpty ? [] : [.commands(commands)]
        case "current_mode_update":
            // "default" is the absence of a mode in Jack, so it is left alone.
            guard let mode = update["currentModeId"] as? String, ["plan", "accept-edits", "auto"].contains(mode) else { return [] }
            return [.mode(mode)]
        case "usage_update":
            guard let used = update["used"] as? Int else { return [] }
            return [.context(used: used, window: update["size"] as? Int)]
        default:
            return []
        }
    }

    /// A `session/request_permission` request as an approval card, with what the reply needs to answer it.
    static func approval(rpcID: Any, params: [String: Any]) -> (approval: ChatApproval, pending: PendingApproval) {
        let call = params["toolCall"] as? [String: Any] ?? [:]
        let options = params["options"] as? [[String: Any]] ?? []
        let id = "antigravity-acp-\(rpcID)"
        let title = (call["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Antigravity solicita permiso"
        var approval = ChatApproval(id: id, title: title, detail: detail(call))
        if let always = options.first(where: { $0["kind"] as? String == "allow_always" }) {
            approval.choices = [.init(id: "always", title: always["name"] as? String ?? "Permitir siempre")]
        }
        return (approval, PendingApproval(payload: ["rpcID": rpcID, "options": options], provider: "antigravity"))
    }

    /// The JSON-RPC result for `choice` ("allow", "always" or "deny"). Without a matching option the request is cancelled.
    static func permissionResult(_ pending: PendingApproval, choice: String) -> [String: Any] {
        let options = pending.payload["options"] as? [[String: Any]] ?? []
        let kinds: [String]
        switch choice {
        case "allow": kinds = ["allow_once", "allow_always"]
        case "always": kinds = ["allow_always"]
        default: kinds = ["reject_once", "reject_always"]
        }
        for kind in kinds {
            if let option = options.first(where: { $0["kind"] as? String == kind }), let optionID = option["optionId"] as? String {
                return ["outcome": ["outcome": "selected", "optionId": optionID]]
            }
        }
        return ["outcome": ["outcome": "cancelled"]]
    }

    /// Jack's reasoning effort as ACP's `thought_level`; others (none, max) have no equivalent.
    static func thoughtLevel(_ effort: String) -> String? {
        ["low", "medium", "high", "xhigh"].contains(effort) ? effort : nil
    }

    /// Text, then one image block per attachment the model can see; the rest travel as paths in the text.
    static func promptBlocks(text: String, attachments: [String]) -> [[String: Any]] {
        var blocks: [[String: Any]] = [["type": "text", "text": text]]
        for path in attachments {
            guard let image = ChatAttachments.inlineImage(path) else { continue }
            blocks.append(["type": "image", "mimeType": image.mediaType, "data": image.data.base64EncodedString()])
        }
        return blocks
    }

    private static func text(_ content: Any?) -> String? {
        (content as? [String: Any])?["text"] as? String
    }

    /// The tool's input, then what it produced, as the transcript shows it.
    private static func detail(_ call: [String: Any]) -> String {
        var parts: [String] = []
        if let input = call["rawInput"] as? [String: Any], !input.isEmpty {
            parts.append(input["command"] as? String ?? boundedJSON(input))
        } else if let input = call["rawInput"] as? String, !input.isEmpty {
            parts.append(input)
        }
        for item in call["content"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "content":
                if let value = text(item["content"]), !value.isEmpty { parts.append(value) }
            case "diff":
                let path = item["path"] as? String ?? ""
                let old = (item["oldText"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { "-\($0)" }
                let new = (item["newText"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { "+\($0)" }
                parts.append(([path] + old + new).joined(separator: "\n"))
            default:
                break
            }
        }
        if let output = call["rawOutput"] as? String, !output.isEmpty { parts.append(output) }
        else if let output = call["rawOutput"] as? [String: Any], !output.isEmpty { parts.append(boundedJSON(output)) }
        return String(parts.joined(separator: "\n").suffix(64 * 1024))
    }
}
