import XCTest
@testable import JackCore

@MainActor final class BotRoutinePrecheckTests: XCTestCase {
    private let past = Date(timeIntervalSince1970: 1_000)

    private func make(precheck: String?, outcome: BotStore.PrecheckOutcome? = nil) -> (BotStore, BotRoutine, () -> [String]) {
        let store = BotStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let agent = BotAgent(name: "Ada", projectPath: NSTemporaryDirectory(), provider: .claude)
        store.upsert(agent)
        var routine = BotRoutine(agentID: agent.id, name: "R", instruction: "mira", startAt: past, createdAt: past)
        routine.precheck = precheck
        store.upsert(routine)
        var sent: [String] = []
        store.run = { _, routine in sent.append(routine.instruction); return .success(UUID()) }
        if let outcome { store.precheckRunner = { _, _ in outcome } }
        return (store, routine, { sent })
    }

    private func settle(_ store: BotStore, _ id: UUID, until done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func testExitZeroWakesAgentAndAppendsOutput() async {
        let (store, routine, sent) = make(precheck: "x", outcome: .wake(output: "3 PRs nuevos"))
        store.fireDue()
        await settle(store, routine.id) { !sent().isEmpty }
        XCTAssertEqual(sent(), ["mira\n\nResultado de la precomprobación: 3 PRs nuevos"])
    }

    func testExitZeroWithoutOutputKeepsInstruction() async {
        let (store, routine, sent) = make(precheck: "x", outcome: .wake(output: ""))
        store.fireDue()
        await settle(store, routine.id) { !sent().isEmpty }
        XCTAssertEqual(sent(), ["mira"])
    }

    func testNonZeroSkipsAndRecordsIt() async {
        let (store, routine, sent) = make(precheck: "x", outcome: .skip)
        store.fireDue()
        await settle(store, routine.id) { store.routines[0].lastError != nil }
        XCTAssertTrue(sent().isEmpty)
        XCTAssertTrue(store.routines[0].lastError?.hasPrefix("Omitida") == true)
        XCTAssertNotNil(store.routines[0].lastRunAt)
        _ = routine
    }

    func testFailureOrTimeoutFailsOpenAndNotesIt() async {
        let (store, routine, sent) = make(precheck: "x", outcome: .failed("tiempo agotado (30 s)"))
        store.fireDue()
        await settle(store, routine.id) { !sent().isEmpty }
        XCTAssertEqual(sent(), ["mira"])
        XCTAssertTrue(store.routines[0].lastError?.contains("tiempo agotado") == true)
    }

    func testOldRoutineWithoutPrecheckDecodesAndRunsSynchronously() throws {
        let data = try JSONEncoder().encode(BotRoutine(agentID: UUID(), name: "R", instruction: "i", startAt: past))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "precheck")
        let old = try JSONDecoder().decode(BotRoutine.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.precheck)
        let (store, _, sent) = make(precheck: nil)
        store.fireDue()
        XCTAssertEqual(sent(), ["mira"], "Without precheck nothing becomes asynchronous")
    }

    func testRealProcessesExitCodes() async {
        let dir = NSTemporaryDirectory()
        let ok = await BotStore.runPrecheck("echo hola; true", dir)
        XCTAssertEqual(ok, .wake(output: "hola"))
        let no = await BotStore.runPrecheck("false", dir)
        XCTAssertEqual(no, .skip)
        let missing = await BotStore.runPrecheck("comando_que_no_existe_jack", dir)
        guard case .failed = missing else { return XCTFail("\(missing)") }
        let badDir = await BotStore.runPrecheck("true", "/no/existe/jack")
        guard case .failed = badDir else { return XCTFail("\(badDir)") }
    }

    func testOnlyTheStoreAndTheEditorKnowPrecheck() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let core = root.appendingPathComponent("Sources/JackCore")
        for name in try FileManager.default.contentsOfDirectory(atPath: core.path) where name.hasSuffix(".swift") && name != "BotStore.swift" {
            let text = try String(contentsOf: core.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("precheck"), "\(name) must not read or set precheck")
        }
    }
}
