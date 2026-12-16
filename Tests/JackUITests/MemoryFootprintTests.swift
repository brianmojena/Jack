import AppKit
import JackCore
import SwiftUI
import XCTest
@testable import Jack

/// Opt-in memory measurement: `JACK_PERF_DATA=<copy of Chats> swift test --filter MemoryFootprintTests`.
/// Opens the main window off screen on that copy, walks through its chats and prints the footprint.
@MainActor final class MemoryFootprintTests: XCTestCase {
    private final class IdleDriver: ChatDriver {
        func run(conversation: ChatConversation, prompt: String, onEvent: @escaping @MainActor (ChatEvent) -> Void) async throws {
            // A long turn: tool calls and streamed Markdown, as a real agent does.
            for step in 0..<150 {
                onEvent(.tool(id: "t\(step)", title: "Bash", detail: "swift build --step \(step)", status: "running"))
                try await Task.sleep(for: .milliseconds(30))
                onEvent(.tool(id: "t\(step)", title: "Bash", detail: "swift build --step \(step)", status: "completed"))
                onEvent(.text(id: "m\(step)", text: "Paso **\(step)** en `Sources/File.swift`.\n\n```swift\nlet x = \(step)\n```\n", replace: true))
                try await Task.sleep(for: .milliseconds(30))
            }
            onEvent(.completed)
        }
        func respond(approvalID: String, allow: Bool) async throws {}
        func stop() {}
    }

    private var retained: NSWindow?

    func testFootprintWalkingThroughChats() async throws {
        guard let path = ProcessInfo.processInfo.environment["JACK_PERF_DATA"] else { throw XCTSkip("Set JACK_PERF_DATA") }
        _ = NSApplication.shared
        UserDefaults.standard.set(true, forKey: ClaudeImportSheet.offeredKey)
        print("MEM before store \(footprint())")
        let store = ChatStore(archive: ChatArchive(directory: URL(fileURLWithPath: path)), preferences: nil, driverFactory: { _ in IdleDriver() })
        defer { store.shutdown() }
        CustomizationAppearance.shared.connect(to: store.customization)
        print("MEM store loaded \(footprint()) chats=\(store.conversations.count)")
        let view = MainWindowView(store: store, workspace: WorkspaceSessions(), memory: WindowMemory(), batterySaver: BatterySaver(), updateChecker: UpdateChecker())
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 1440, height: 860), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
        try await Task.sleep(for: .seconds(2))
        print("MEM window open \(footprint())")
        // Settings opened once and closed, as macOS keeps it: the window stays alive off screen.
        if ProcessInfo.processInfo.environment["JACK_PERF_SETTINGS"] != nil {
            let settings = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 700, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            settings.isReleasedWhenClosed = false
            settings.contentView = NSHostingView(rootView: ReleasedWhenClosed { SettingsView(store: store, updateChecker: UpdateChecker()) })
            settings.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .seconds(2))
            settings.close()
            retained = settings
        }
        let folder = FileManager.default.temporaryDirectory.path
        let id = try XCTUnwrap(store.create(projectPath: folder, provider: .claude))
        for turn in 1...3 {
            store.send("trabaja", to: id)
            while store.isBusy(id) { try await Task.sleep(for: .milliseconds(200)) }
            print("MEM turn \(turn) \(footprint()) \(observations())")
        }
        let chats = store.conversations.filter { $0.parentID == nil && $0.botAgentID == nil && $0.id != id }.prefix(30).map(\.id)
        for chat in chats { store.select(chat); try await Task.sleep(for: .milliseconds(120)) }
        print("MEM after switching \(footprint()) \(observations())")
        malloc_zone_pressure_relief(nil, 0)
        try await Task.sleep(for: .seconds(1))
        print("MEM after pressure relief \(footprint())")
        let breakdown = Process()
        breakdown.executableURL = URL(fileURLWithPath: "/bin/sh")
        breakdown.arguments = ["-c", "/usr/bin/footprint \(getpid()) 2>/dev/null | head -18"]
        try breakdown.run(); breakdown.waitUntilExit()
        window.orderOut(nil)
    }

    private func footprint() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return "\(info.phys_footprint / 1_048_576) MB"
    }

    private func observations() -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/heap \(getpid()) 2>/dev/null | grep -E 'ObservationTracking.Id>|_DictionaryStorage<Swift.Int, Observation.Obs|All zones: [0-9]+ nodes .[0-9]'"]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return "\n" + String(decoding: data, as: UTF8.self)
    }
}
