import AppKit
import JackCore
import SwiftUI
import XCTest
@testable import Jack

@MainActor final class AnalyticsRenderTests: XCTestCase {
    private final class IdleDriver: ChatDriver {
        func run(conversation: ChatConversation, prompt: String, onEvent: @escaping @MainActor (ChatEvent) -> Void) async throws { onEvent(.completed) }
        func respond(approvalID: String, allow: Bool) async throws {}
        func stop() {}
    }

    func testAnalyticsRendersAtWideAndNarrowSizesAndWithoutUsage() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("jack-analytics-" + UUID().uuidString)
        let store = ChatStore(archive: ChatArchive(directory: folder), preferences: nil, driverFactory: { _ in IdleDriver() })
        defer { store.shutdown(); try? FileManager.default.removeItem(at: folder) }
        try await render(store, width: 900, height: 700, scheme: .dark, name: "analytics-empty")
        let chat = UUID()
        for day in 0..<7 {
            for (index, provider) in [ChatProvider.codex, .claude, .opencode].enumerated() {
                store.usageLedger.append(UsageRecord(
                    date: Calendar.current.date(byAdding: .day, value: -day, to: Date())!,
                    provider: provider, model: "model-\(index)", conversationID: chat,
                    usage: ChatTokenUsage(input: (day + 1) * 21_700 * (index + 1), output: (7 - day) * 3_200,
                                          costUSD: provider == .claude ? Double(day + 1) * 0.32 : nil)))
            }
        }
        XCTAssertEqual(store.usageLedger.load().count, 21)
        try await render(store, width: 1280, height: 960, scheme: .dark, name: "analytics-dark")
        try await render(store, width: 900, height: 900, scheme: .light, name: "analytics-light")
        try await render(store, width: 390, height: 1400, scheme: .dark, name: "analytics-narrow")
    }

    private func render(_ store: ChatStore, width: CGFloat, height: CGFloat, scheme: ColorScheme, name: String) async throws {
        let host = NSHostingView(rootView: AnalyticsView(store: store).preferredColorScheme(scheme))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        // Let the real ledger task and the native table finish before taking the picture.
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        XCTAssertEqual(host.bounds.width, width, accuracy: 1)
        if let directory = ProcessInfo.processInfo.environment["JACK_SNAPSHOT_DIR"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
        window.orderOut(nil)
    }
}
