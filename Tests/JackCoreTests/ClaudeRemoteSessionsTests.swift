import XCTest
@testable import JackCore

final class ClaudeRemoteSessionsTests: XCTestCase {
    /// Runs the exact script a remote machine would, against a fake config dir.
    func testRemoteListScriptFeedsTheParser() throws {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("jack-remote-\(UUID().uuidString)")
        let folder = config.appendingPathComponent("projects/-srv-app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config) }
        let lines = [
            #"{"type":"user","cwd":"/srv/app","entrypoint":"cli","message":{"content":"arregla el login"}}"#,
            #"{"type":"ai-title","aiTitle":"Login roto é"}"#,
        ]
        try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("abc.jsonl"), atomically: true, encoding: .utf8)
        try #"{"type":"user","cwd":"/srv/app","entrypoint":"sdk-cli","message":{"content":"otro programa"}}"#
            .write(to: folder.appendingPathComponent("sdk.jsonl"), atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClaudeSessions.remoteListCommand(limit: 10)]
        process.environment = ["CLAUDE_CONFIG_DIR": config.path, "PATH": "/usr/bin:/bin"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        let sessions = ClaudeSessions.parseRemoteList(output)
        XCTAssertEqual(sessions.map(\.id), ["abc"], "sessions of other programs are left out")
        XCTAssertEqual(sessions.first?.title, "Login roto é")
        XCTAssertEqual(sessions.first?.projectPath, "/srv/app")
        XCTAssertGreaterThan(sessions.first?.updatedAt.timeIntervalSince1970 ?? 0, 1_000_000_000)
    }

    @MainActor func testRemoteImportKeepsTheMachineAndSkipsLocalFolderCheck() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("jack-remote-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let store = ChatStore(archive: ChatArchive(directory: base), preferences: nil)
        let session = ClaudeSessionSummary(id: "r1", title: "Remota", projectPath: "/srv/app", updatedAt: Date())
        let machine = ChatRemoteEndpoint(destination: "ruben@10.0.0.2", sshPort: 2222)
        XCTAssertEqual(store.importClaudeSessions([session], remote: machine), 1)
        XCTAssertEqual(store.conversations.first?.remote, ChatRemoteEndpoint(destination: "ruben@10.0.0.2", sshPort: 2222, remotePath: "/srv/app"))
        XCTAssertEqual(store.importClaudeSessions([session], remote: machine), 0)
    }
}

final class MachineInfoTests: XCTestCase {
    func testMachineInfoScriptPrintsPowerLine() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", SSHTransport.machineInfoCommand]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertNotNil(text.range(of: #"^\d+ núcleos · \d+ GB · carga [\d.]+\n$"#, options: .regularExpression), text)
    }
}
