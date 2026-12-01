import XCTest
@testable import JackCore

final class UsageLedgerTests: XCTestCase {
    private func usage(_ input: Int, _ output: Int, cached: Int = 0, reasoning: Int = 0, cost: Double? = nil) -> ChatTokenUsage {
        ChatTokenUsage(input: input, output: output, cached: cached, reasoning: reasoning, costUSD: cost)
    }

    // MARK: restas

    func testPerTurnProvidersAreRecordedAsReported() {
        let previous = usage(500, 50, cost: 0.4)
        let spent = UsageDelta.between(previous, usage(120, 30, cost: 0.1), provider: .claude)
        XCTAssertEqual(spent, usage(120, 30, cost: 0.1), "Claude informa cada turno por separado: no se resta")
        XCTAssertEqual(UsageDelta.between(nil, usage(7, 1), provider: .antigravity), usage(7, 1))
    }

    func testRunningTotalProvidersAreSubtracted() {
        let spent = UsageDelta.between(usage(100, 10, cached: 40, reasoning: 3, cost: 1), usage(150, 30, cached: 60, reasoning: 5, cost: 1.75), provider: .codex)
        XCTAssertEqual(spent, usage(50, 20, cached: 20, reasoning: 2, cost: 0.75))
    }

    func testFirstReadingOfARunningTotalCountsInFull() {
        XCTAssertEqual(UsageDelta.between(nil, usage(80, 8), provider: .opencode), usage(80, 8))
    }

    func testARunningTotalThatDropsIsTreatedAsANewCounter() {
        // OpenCode abre un mensaje nuevo con cifras más bajas, y Stellar reinicia al limpiar el chat.
        XCTAssertEqual(UsageDelta.between(usage(900, 90), usage(40, 4), provider: .opencode), usage(40, 4))
        XCTAssertEqual(UsageDelta.between(usage(900, 90), usage(40, 4), provider: .stellar), usage(40, 4))
    }

    func testNothingNewIsNotRecorded() {
        XCTAssertNil(UsageDelta.between(usage(100, 10), usage(100, 10), provider: .codex))
        XCTAssertNil(UsageDelta.between(nil, usage(0, 0), provider: .claude))
        XCTAssertNil(UsageDelta.between(nil, usage(0, 0, cost: 0), provider: .claude))
    }

    func testCostOnlyRecordsKeepTheirCost() {
        XCTAssertEqual(UsageDelta.between(nil, usage(0, 0, cost: 0.02), provider: .claude)?.costUSD, 0.02)
    }

    // MARK: almacén

    private func temporaryLedger() -> UsageLedger {
        UsageLedger(url: FileManager.default.temporaryDirectory.appendingPathComponent("jack-usage-" + UUID().uuidString).appendingPathComponent("usage.jsonl"))
    }

    private func record(_ day: TimeInterval, provider: ChatProvider = .claude, model: String = "m", input: Int = 10, output: Int = 5, cost: Double? = nil) -> UsageRecord {
        UsageRecord(date: Date(timeIntervalSince1970: day), provider: provider, model: model, conversationID: UUID(), usage: usage(input, output, cost: cost))
    }

    func testLedgerKeepsRecordsInOrderAndSurvivesReopening() {
        let ledger = temporaryLedger()
        defer { try? FileManager.default.removeItem(at: ledger.url.deletingLastPathComponent()) }
        XCTAssertEqual(ledger.load(), [])
        let first = record(1_000, input: 1), second = record(2_000, provider: .codex, input: 2, cost: 0.5)
        ledger.append(first); ledger.append(second)
        XCTAssertEqual(ledger.load(), [first, second])
        XCTAssertEqual(UsageLedger(url: ledger.url).load(), [first, second])
    }

    func testUnreadableLinesAreSkippedWithoutLosingTheRest() throws {
        let ledger = temporaryLedger()
        defer { try? FileManager.default.removeItem(at: ledger.url.deletingLastPathComponent()) }
        let good = record(1_000)
        ledger.append(good)
        _ = ledger.load()
        let handle = try FileHandle(forWritingTo: ledger.url)
        try handle.seekToEnd(); try handle.write(contentsOf: Data("{ esto no es json\n".utf8)); try handle.close()
        let later = record(3_000)
        ledger.append(later)
        XCTAssertEqual(ledger.load(), [good, later])
    }

    // MARK: agregaciones

    func testTotalsSumTokensCostAndTurnsWithinTheRange() {
        let records = [record(100, input: 10, output: 1, cost: 0.1), record(200, input: 20, output: 2, cost: 0.2), record(300, input: 40, output: 4)]
        let all = UsageStats.totals(records)
        XCTAssertEqual(all.tokens, 77); XCTAssertEqual(all.turns, 3); XCTAssertEqual(all.costUSD, 0.3, accuracy: 1e-9)
        let range = UsageStats.totals(records, since: Date(timeIntervalSince1970: 200), until: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(range.input, 20, "since incluye el instante y until lo excluye")
        XCTAssertEqual(UsageStats.totals([]), UsageTotals())
    }

    func testGroupedSplitsByProviderAndByModel() {
        let records = [record(1, provider: .claude, model: "a", input: 10), record(2, provider: .claude, model: "b", input: 20), record(3, provider: .codex, model: "b", input: 40)]
        let byProvider = UsageStats.grouped(records, by: \.provider)
        XCTAssertEqual(byProvider[.claude]?.input, 30); XCTAssertEqual(byProvider[.codex]?.input, 40)
        XCTAssertEqual(UsageStats.grouped(records, by: \.model)["b"]?.input, 60)
    }

    func testByDayUsesCalendarDaysOldestFirstAndSkipsEmptyDays() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day: TimeInterval = 86_400
        let records = [record(5 * day + 3_600, input: 1), record(day + 10, input: 2), record(day + 80_000, input: 4)]
        let days = UsageStats.byDay(records, calendar: calendar)
        XCTAssertEqual(days.map(\.totals.input), [6, 1])
        XCTAssertEqual(days.map(\.day), [Date(timeIntervalSince1970: day), Date(timeIntervalSince1970: 5 * day)])
    }
}
