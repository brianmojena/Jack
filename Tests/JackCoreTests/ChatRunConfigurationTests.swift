import XCTest
@testable import JackCore

final class ChatRunConfigurationTests: XCTestCase {
    func testCodexPlanAndAutoUseNativeSettings() throws {
        var conversation = ChatConversation(projectPath: "/tmp", provider: .codex)
        conversation.mode = "plan"
        let plan = ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Plan this")
        let collaboration = try XCTUnwrap(plan["collaborationMode"] as? [String: Any])
        XCTAssertEqual(collaboration["mode"] as? String, "plan")
        XCTAssertEqual((collaboration["settings"] as? [String: Any])?["reasoning_effort"] as? String, "high")
        conversation.mode = "auto"
        let auto = ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Implement")
        XCTAssertEqual(auto["approvalPolicy"] as? String, "never")
        XCTAssertEqual((auto["sandboxPolicy"] as? [String: Any])?["type"] as? String, "workspaceWrite")
        conversation.mode = "default"
        let normal = ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Continue")
        XCTAssertEqual(normal["approvalPolicy"] as? String, "on-request")
        XCTAssertEqual((normal["sandboxPolicy"] as? [String: Any])?["type"] as? String, "workspaceWrite")
        conversation.mode = ChatRunMode.codexUnrestricted.id
        let unrestricted = ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Continue")
        XCTAssertEqual(unrestricted["approvalPolicy"] as? String, "never")
        XCTAssertEqual((unrestricted["sandboxPolicy"] as? [String: Any])?["type"] as? String, "dangerFullAccess")
        let light = ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Continue", lightMode: true)
        XCTAssertEqual(light["approvalPolicy"] as? String, "on-request")
        XCTAssertEqual((light["sandboxPolicy"] as? [String: Any])?["type"] as? String, "workspaceWrite")
        conversation.mode = "auto"
        XCTAssertEqual(ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Continue", lightMode: true)["approvalPolicy"] as? String, "never")
    }
    func testOpenCodeModeAndEffortAreSentAsAgentAndVariant() throws {
        var conversation = ChatConversation(projectPath: "/tmp", provider: .opencode, model: "google/gemini-test")
        conversation.mode = "plan"; conversation.variant = "high"
        let body = ChatRunConfiguration.openCodePrompt(conversation, prompt: "Plan")
        XCTAssertEqual(body["agent"] as? String, "plan")
        XCTAssertEqual(body["variant"] as? String, "high")
        XCTAssertEqual((body["model"] as? [String: String])?["providerID"], "google")
        conversation.mode = nil; conversation.variant = nil
        let automatic = ChatRunConfiguration.openCodePrompt(conversation, prompt: "Continue")
        XCTAssertNil(automatic["variant"])
        XCTAssertNil(automatic["agent"])
    }
    func testClaudeUsesSelectedPermissionMode() {
        var conversation = ChatConversation(projectPath: "/tmp", provider: .claude)
        conversation.mode = "auto"
        XCTAssertEqual(ChatRunConfiguration.claudeSettings(conversation).prefix(2), ["--permission-mode", "auto"])
        conversation.mode = "plan"
        XCTAssertEqual(ChatRunConfiguration.claudeSettings(conversation).prefix(2), ["--permission-mode", "plan"])
    }
    func testBypassIsOnlyAnExplicitClaudeModeAndStaysSelectable() {
        XCTAssertFalse(ChatRunMode.choices(for: .claude).contains(ChatRunMode.bypass), "only the Normal window adds it")
        var conversation = ChatConversation(projectPath: "/tmp", provider: .claude)
        XCTAssertTrue(ChatRunConfiguration.claudeSettings(conversation).contains("--allow-dangerously-skip-permissions"))
        conversation.mode = ChatRunMode.bypass.id
        XCTAssertEqual(ChatRunConfiguration.claudeSettings(conversation).prefix(2), ["--permission-mode", "bypassPermissions"])
    }
    @MainActor func testNormalBlocksNativeSubagentsWhileLightKeepsThem() throws {
        let chat = ChatConversation(projectPath: "/tmp", provider: .claude)
        let normal = ChatRunConfiguration.claudeRemoteArgs(conversation: chat, delegation: nil)
        XCTAssertEqual(normal[normal.firstIndex(of: "--disallowedTools")! + 1], "Agent,Task")
        XCTAssertFalse(ChatRunConfiguration.claudeRemoteArgs(conversation: chat, delegation: nil, lightMode: true).contains("--disallowedTools"))
        XCTAssertEqual(normal[normal.firstIndex(of: "--thinking-display")! + 1], "summarized")
        XCTAssertFalse(ChatRunConfiguration.claudeRemoteArgs(conversation: chat, delegation: nil, lightMode: true).contains("--thinking-display"))
        let config = try XCTUnwrap(ChatRunConfiguration.openCodeConfig(chat, delegation: nil, blockNativeSubagents: true))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any])
        XCTAssertEqual((object["permission"] as? [String: Any])?["task"] as? String, "deny")
        XCTAssertNil(ChatRunConfiguration.openCodeConfig(chat, delegation: nil))
    }
    @MainActor func testNormalDisablesSuggestionsWhileLightKeepsExistingLaunch() {
        var chat = ChatConversation(projectPath: "/tmp", provider: .claude)
        for parent in [nil, UUID()] as [UUID?] {
            chat.parentID = parent
            let normal = ChatRunConfiguration.claudeRemoteArgs(conversation: chat, delegation: nil)
            let i = normal.firstIndex(of: "--prompt-suggestions")!
            XCTAssertEqual(normal[i + 1], "false")
            XCTAssertEqual(ChatRunConfiguration.claudeSuggestionEnvironment(chat, lightMode: false)["CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION"], "false")
            let light = ChatRunConfiguration.claudeRemoteArgs(conversation: chat, delegation: nil, lightMode: true)
            XCTAssertTrue(light.contains("--prompt-suggestions"))
            XCTAssertFalse(light.contains("false"))
            XCTAssertEqual(ChatRunConfiguration.claudeSuggestionEnvironment(chat, lightMode: true)["CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION"], parent == nil ? "true" : nil)
        }
    }

    func testClaudeEffortIsOnlySentToModelsThatSupportIt() {
        var conversation = ChatConversation(projectPath: "/tmp", provider: .claude, model: "opus", effort: "xhigh")
        XCTAssertEqual(ChatRunConfiguration.claudeSettings(conversation).suffix(2), ["--effort", "xhigh"])
        conversation.model = "haiku"
        XCTAssertFalse(ChatRunConfiguration.claudeSettings(conversation).contains("--effort"))
        conversation.model = "claude-opus-4-6"
        XCTAssertFalse(ChatRunConfiguration.claudeSettings(conversation).contains("--effort"))
        conversation.effort = "max"
        XCTAssertEqual(ChatRunConfiguration.claudeSettings(conversation).suffix(2), ["--effort", "max"])
    }
    func testClaudeEffortLevelsPerModel() {
        XCTAssertEqual(ChatModelChoice.claudeCatalog.map(\.id), ["fable", "opus", "sonnet", "haiku"])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "sonnet"), ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "claude-fable-5-1"), ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "claude-haiku-4-5"), [])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "claude-haiku-5-5"), ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "haiku"), [])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "claude-sonnet-4-5"), [])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "claude-opus-4-5"), ["low", "medium", "high"])
        XCTAssertEqual(ChatModelChoice.claudeEfforts(for: "claude-sonnet-4-6"), ["low", "medium", "high", "max"])
    }
    func testClaudeCatalogIncludesVersionsAndSubtitles() {
        let catalog = ChatModelChoice.claudeCatalog
        XCTAssertEqual(catalog.count, 4)

        XCTAssertEqual(catalog[0].id, "fable")
        XCTAssertEqual(catalog[0].title, "Fable 5.1")
        XCTAssertEqual(catalog[0].subtitle, "El más capaz")

        XCTAssertEqual(catalog[1].id, "opus")
        XCTAssertEqual(catalog[1].title, "Opus 5.5")
        XCTAssertEqual(catalog[1].subtitle, "Muy capaz")

        XCTAssertEqual(catalog[2].id, "sonnet")
        XCTAssertEqual(catalog[2].title, "Sonnet 5.5")
        XCTAssertEqual(catalog[2].subtitle, "Equilibrado")

        XCTAssertEqual(catalog[3].id, "haiku")
        XCTAssertEqual(catalog[3].title, "Haiku 4.5")
        XCTAssertEqual(catalog[3].subtitle, "Rápido y económico")
    }
    func testClaudeTitleMapsFullModelIDsToReadableTitles() {
        // Test aliases
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "fable"), "Fable 5.1")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "opus"), "Opus 5.5")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "sonnet"), "Sonnet 5.5")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "haiku"), "Haiku 4.5")

        // Test full IDs
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-fable-5-1"), "Fable 5.1")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-sonnet-5-5"), "Sonnet 5.5")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-haiku-4-5-20251001"), "Haiku 4.5")

        // Test other versions
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-opus-4-6"), "Opus 4.6")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "opus-4-6"), "Opus 4.6")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-sonnet-4-6"), "Sonnet 4.6")
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "claude-opus-4-5"), "Opus 4.5")

        // Test fallback for unrecognized IDs
        XCTAssertEqual(ChatModelChoice.claudeTitle(for: "unknown-model"), "unknown-model")
    }
    func testChatModelChoiceSubtitleIsOptional() {
        let withSubtitle = ChatModelChoice(id: "test", title: "Test", subtitle: "A test model")
        XCTAssertEqual(withSubtitle.subtitle, "A test model")

        let withoutSubtitle = ChatModelChoice(id: "test", title: "Test")
        XCTAssertNil(withoutSubtitle.subtitle)

        // Verify backward compatibility with existing init calls
        let defaultInit = ChatModelChoice(id: "test", title: "Test", efforts: ["low", "medium"])
        XCTAssertNil(defaultInit.subtitle)
    }
    func testCodexPlanningQuestionsAreSurfacedAndRetainRPCID() throws {
        var session: String?
        var approvals: [String: PendingApproval] = [:]
        let events = CodexProtocol.event(["id": 77, "method": "item/tool/requestUserInput", "params": [
            "questions": [["id": "scope", "header": "Scope", "question": "Which scope?", "options": [["label": "Small", "description": "Focused change"]]]]
        ]], session: &session, approvals: &approvals)
        guard case .approval(let request) = events.first else { return XCTFail("Expected planning question") }
        XCTAssertEqual(request.questions.first?.id, "scope")
        XCTAssertEqual(request.questions.first?.options?.first?.label, "Small")
        XCTAssertEqual(approvals[request.id]?.payload["rpcID"] as? Int, 77)
    }
    @MainActor func testModeAndVariantPersistAndChangingModelResetsVariant() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let archive = ChatArchive(directory: folder)
        let store = ChatStore(archive: archive, preferences: nil)
        defer { store.shutdown(); try? FileManager.default.removeItem(at: folder) }
        store.create(projectPath: NSTemporaryDirectory(), provider: .opencode, model: "google/a")
        let id = try XCTUnwrap(store.selectedID)
        store.updateMode(id: id, mode: "plan", supported: [.init(id: "plan", title: "Plan")])
        store.updateVariant(id: id, variant: "high", supported: ["low", "high"])
        store.updateVariant(id: id, variant: "invalid", supported: ["low", "high"])
        archive.flush()
        XCTAssertEqual(try archive.load(id)?.mode, "plan")
        XCTAssertEqual(try archive.load(id)?.variant, "high")
        store.updateSettings(id: id, model: "google/b", effort: "high")
        XCTAssertNil(store.selectedConversation?.variant)
        XCTAssertEqual(store.selectedConversation?.mode, "plan")
    }

    func testDelegationConfigPointsEveryProviderAtJacksServer() throws {
        let delegation = ChatDelegation(url: URL(string: "http://127.0.0.1:4321/mcp")!, token: "secret-token")

        let claude = ChatRunConfiguration.claudeDelegation(delegation)
        let claudeConfig = try XCTUnwrap(claude.firstIndex(of: "--mcp-config").map { claude[$0 + 1] })
        let claudeServer = try XCTUnwrap(((JSONSerialization.jsonObject(with: Data(claudeConfig.utf8)) as? [String: Any])?["mcpServers"] as? [String: Any])?["jack"] as? [String: Any])
        XCTAssertEqual(claudeServer["url"] as? String, "http://127.0.0.1:4321/mcp")
        XCTAssertEqual((claudeServer["headers"] as? [String: String])?["Authorization"], "Bearer secret-token")
        XCTAssertEqual(claude.firstIndex(of: "--allowedTools").map { claude[$0 + 1] }, "mcp__jack")

        let codex = ChatRunConfiguration.codexDelegation(delegation)
        XCTAssertTrue(codex.contains("mcp_servers.jack.url=\"http://127.0.0.1:4321/mcp\""))
        XCTAssertTrue(codex.contains("mcp_servers.jack.bearer_token_env_var=\"JACK_MCP_TOKEN\""))
        XCTAssertFalse(codex.joined().contains("secret-token"), "Codex reads the token from the environment")

        let openCode = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(ChatRunConfiguration.openCodeDelegation(delegation).utf8)) as? [String: Any])
        let server = try XCTUnwrap((openCode["mcp"] as? [String: Any])?["jack"] as? [String: Any])
        XCTAssertEqual(server["type"] as? String, "remote")
        XCTAssertEqual(server["url"] as? String, "http://127.0.0.1:4321/mcp")
        XCTAssertEqual((server["headers"] as? [String: String])?["Authorization"], "Bearer secret-token")
    }
    func testExtraDirectoriesReachEveryProvider() throws {
        var conversation = ChatConversation(projectPath: "/work/app", provider: .claude, model: "opus")
        XCTAssertFalse(ChatRunConfiguration.claudeSettings(conversation).contains("--add-dir"))
        XCTAssertNil(ChatRunConfiguration.openCodeConfig(conversation, delegation: nil))
        conversation.extraDirectories = ["/work/lib", "/work/app", "/work/lib", "/work/docs"]
        XCTAssertEqual(conversation.additionalDirectories, ["/work/lib", "/work/docs"])

        let claude = ChatRunConfiguration.claudeSettings(conversation)
        XCTAssertEqual(Array(claude.prefix(4)), ["--add-dir", "/work/lib", "--add-dir", "/work/docs"])
        XCTAssertTrue(claude[4].hasPrefix("--"), "the variadic --add-dir must be closed by another flag")

        let codex = ChatRunConfiguration.codexTurn(conversation, threadID: "thread", prompt: "Hi", lightMode: true)
        XCTAssertEqual((codex["sandboxPolicy"] as? [String: Any])?["writableRoots"] as? [String],
                       ["/work/app", "/work/lib", "/work/docs", ProgressFiles.directory(for: conversation.id).path], "the last one lets jack-progress report from the sandbox")

        let config = try XCTUnwrap(ChatRunConfiguration.openCodeConfig(conversation, delegation: nil))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any])
        let rules = try XCTUnwrap((object["permission"] as? [String: Any])?["external_directory"] as? [String: String])
        XCTAssertEqual(rules["/work/lib/**"], "allow")
        XCTAssertEqual(rules["/work/docs"], "allow")
        XCTAssertNil(object["mcp"])
    }
    func testAttachmentsReachEveryProvider() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("captura.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]).write(to: image)
        let notes = folder.appendingPathComponent("notas.txt")
        try Data("hola".utf8).write(to: notes)

        var conversation = ChatConversation(projectPath: "/work/app", provider: .claude, model: "opus")
        conversation.messages = [ChatMessage(role: "user", text: "Mira esto", attachments: [image.path, notes.path])]
        XCTAssertEqual(conversation.attachmentDirectories, [folder.path])

        let blocks = try XCTUnwrap(ChatRunConfiguration.claudeContent(conversation, prompt: "Mira esto") as? [[String: Any]])
        XCTAssertEqual(blocks.count, 2, "text plus one image; the text file travels as a path")
        XCTAssertTrue((blocks[0]["text"] as? String)?.contains(notes.path) == true)
        XCTAssertEqual((blocks[1]["source"] as? [String: Any])?["media_type"] as? String, "image/png")
        XCTAssertEqual(Array(ChatRunConfiguration.claudeSettings(conversation).prefix(2)), ["--add-dir", folder.path])

        let codex = try XCTUnwrap(ChatRunConfiguration.codexTurn(conversation, threadID: "t", prompt: "Mira esto")["input"] as? [[String: Any]])
        XCTAssertEqual(codex.last?["type"] as? String, "localImage")
        XCTAssertEqual(codex.last?["path"] as? String, image.path)

        let parts = try XCTUnwrap(ChatRunConfiguration.openCodePrompt(conversation, prompt: "Mira esto")["parts"] as? [[String: Any]])
        XCTAssertEqual(parts.last?["mime"] as? String, "image/png")
        XCTAssertTrue((parts.last?["url"] as? String)?.hasPrefix("data:image/png;base64,") == true)

        conversation.messages.append(ChatMessage(role: "assistant", text: "Visto"))
        XCTAssertEqual(ChatRunConfiguration.claudeContent(conversation, prompt: "Sigue") as? String, "Sigue")
    }
}
