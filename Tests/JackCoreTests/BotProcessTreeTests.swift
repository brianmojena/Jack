import XCTest
@testable import JackCore

/// A timed-out check must not leave what it started running.
final class BotProcessTreeTests: XCTestCase {
    private func alive(_ marker: String) -> Bool {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-f", marker]; p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        return !pipe.fileHandleForReading.readDataToEndOfFile().isEmpty
    }

    func testVerifyTimeoutKillsBackgroundJobsToo() async {
        let marker = "sleep 7\(Int.random(in: 100...999))"
        defer { _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/pkill"), arguments: ["-f", marker]) }
        let result = await BotVerifier.run("\(marker) & \(marker); true", in: NSTemporaryDirectory(), timeout: 1)
        XCTAssertTrue(result.timedOut)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(alive(marker), "the background sleep survived the timeout")
    }
}
