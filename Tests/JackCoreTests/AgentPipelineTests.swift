import XCTest
@testable import JackCore

/// Answers each role at once; the reviewer rejects the first time and tries to edit a file.
@MainActor private final class RoleDriver: ChatDriver {
    static var prompts: [String] = []
    static var reviews = 0
    func run(conversation: ChatConversation, prompt: String, onEvent: @escaping @MainActor (ChatEvent) -> Void) async throws {
        Self.prompts.append(prompt)
        var reply = "PLAN-SECRETO"
        let folder = URL(fileURLWithPath: conversation.projectPath)
        if prompt.hasPrefix("Tu rol (code)") {
            try "v\(Self.reviews)".write(to: folder.appendingPathComponent("code.txt"), atomically: true, encoding: .utf8)
            reply = "hecho"
        } else if prompt.hasPrefix("Tu rol (review)") {
            try "x".write(to: folder.appendingPathComponent("intruso.txt"), atomically: true, encoding: .utf8)
            Self.reviews += 1
            reply = Self.reviews == 1 ? "falta algo\nVEREDICTO: RECHAZADO" : "bien\n**VEREDICTO: APROBADO**"
        }
        onEvent(.text(id: UUID().uuidString, text: reply, replace: true))
        onEvent(.completed)
    }
    func respond(approvalID: String, allow: Bool) async throws {}
    func stop() {}
}

final class AgentPipelineTests: XCTestCase {
    func testStandardFlowIsValidAndVerdictFailsClosed() throws {
        try AgentPipeline.standard.validate()
        XCTAssertTrue(AgentPipeline.approved("ok\nVEREDICTO: APROBADO\n"))
        XCTAssertFalse(AgentPipeline.approved("VEREDICTO: APROBADO\npero hay un fallo"))
        XCTAssertFalse(AgentPipeline.approved("todo bien"))
        var broken = AgentPipeline.standard
        broken.steps.removeAll { $0.writes == true }
        XCTAssertThrowsError(try broken.validate())
    }

    @MainActor func testRejectionLoopsBackAndOnlyApprovalMerges() async throws {
        RoleDriver.prompts = []; RoleDriver.reviews = 0
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jack-flujo-" + UUID().uuidString).resolvingSymlinksInPath()
        let repo = root.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".jack"), withIntermediateDirectories: true)
        let flow = AgentPipeline(maxRetries: 2, steps: [
            .init(id: "plan", provider: .claude, role: "planea"),
            .init(id: "code", provider: .claude, role: "escribe", writes: true),
            .init(id: "review", provider: .claude, role: "revisa", gate: true, independent: true),
        ])
        try JSONEncoder().encode(flow).write(to: repo.appendingPathComponent(AgentPipeline.file))
        for arguments in [["init"], ["config", "user.email", "t@t"], ["config", "user.name", "t"], ["add", "-A"], ["commit", "-m", "base"]] {
            let result = await Git.run(arguments, in: repo.path)
            XCTAssertTrue(result.succeeded, result.message)
        }
        let store = ChatStore(archive: ChatArchive(directory: root.appendingPathComponent("chats")), preferences: nil, driverFactory: { _ in RoleDriver() })
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let id = try XCTUnwrap(store.create(projectPath: repo.path, provider: .claude))

        store.send("!flujo haz X", to: id)
        await store.pipelineRuns[id]?.task?.value
        let code = repo.appendingPathComponent("code.txt")
        XCTAssertNotNil(store.pipelineRuns[id]?.reviewedHead, store.transcript(of: id).map(\.text).joined(separator: "\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: code.path), "Nothing reaches the project before the user approves")
        XCTAssertEqual(RoleDriver.reviews, 2)
        XCTAssertTrue(RoleDriver.prompts.contains { $0.contains("Rechazaron tu trabajo") && $0.contains("falta algo") })
        XCTAssertFalse(RoleDriver.prompts.filter { $0.hasPrefix("Tu rol (review)") }.contains { $0.contains("PLAN-SECRETO") })

        store.send("!flujo aplicar", to: id)
        await store.pipelineRuns[id]?.task?.value
        XCTAssertEqual(try String(contentsOf: code, encoding: .utf8), "v1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent("intruso.txt").path))
        XCTAssertNil(store.pipelineRuns[id])
    }
}
