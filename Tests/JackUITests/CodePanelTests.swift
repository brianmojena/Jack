import JackCore
import XCTest
@testable import Jack

@MainActor final class CodePanelTests: XCTestCase {
    func testHunksAndIgnoredFolders() {
        XCTAssertEqual(CodeViewModel.changedLines(inDiff: "@@ -1 +1 @@\n-a\n+b\n@@ -5,0 +6,2 @@ func x\n+c\n+d\n@@ -9,2 +10,0 @@\n"), [1, 6, 7])
        XCTAssertFalse(CodeViewModel.isSource("/p/.build/x.o", under: "/p"))
        XCTAssertFalse(CodeViewModel.isSource("/p/.git/index", under: "/p"))
        XCTAssertTrue(CodeViewModel.isSource("/build/p/Sources/a.swift", under: "/build/p"))
    }

    func testFollowsTheFileBeingWrittenAndStaysOnAPickedOne() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("jack-code-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.swift"), b = folder.appendingPathComponent("b.swift")
        try "uno\ndos\n".write(to: a, atomically: true, encoding: .utf8)
        for arguments in [["init"], ["config", "user.email", "t@t"], ["config", "user.name", "t"], ["add", "-A"], ["commit", "-m", "base"]] {
            let result = await Git.run(arguments, in: folder.path)
            XCTAssertTrue(result.succeeded, result.message)
        }
        let model = CodeViewModel(root: folder.path)
        model.start()
        defer { model.stop() }
        try "uno\nDOS\n".write(to: a, atomically: true, encoding: .utf8)
        try await wait { model.document.path == a.path && model.document.changed == [2] }
        // A write seen through FSEvents moves the viewer to that file.
        try await Task.sleep(for: .seconds(1))
        try "nuevo\n".write(to: b, atomically: true, encoding: .utf8)
        try await wait { model.document.path == b.path }
        model.show(a.path)
        try await wait { model.document.path == a.path }
        XCTAssertFalse(model.follow)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition())
    }
}
