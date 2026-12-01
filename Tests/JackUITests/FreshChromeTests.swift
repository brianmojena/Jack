import AppKit
import XCTest
import SwiftUI
import JackCore
@testable import Jack

final class FreshChromeTests: XCTestCase {
    func testNormalNewIsNormalOnlyAndKeepsBasicsSolidSurfaces() {
        XCTAssertEqual(InterfaceStyle.fresh.title, "Normal New")
        XCTAssertFalse(InterfaceStyle.fresh.availableInLight, "Las funcionalidades nuevas no llegan a Light")
        XCTAssertEqual(InterfaceStyle.allCases.filter(\.availableInLight), [.basic, .ice], "Light conserva sus estilos de siempre")
    }

    @MainActor private func fittingSize<V: View>(_ view: V, width: CGFloat) -> NSSize {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.environment(\.interfaceStyle, .fresh).frame(width: width))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @MainActor func testTopBarHasTheStripHeightWithAndWithoutTheSidebar() {
        for sidebarVisible in [true, false] {
            let size = fittingSize(FreshTopBar(project: "Jack", title: "Rediseñar pantalla Normal", sidebarVisible: sidebarVisible, onShowSidebar: {}) { Text("x") }, width: 700)
            XCTAssertEqual(size.height, JackMetrics.stripHeight, accuracy: 0.5)
            XCTAssertEqual(size.width, 700, accuracy: 0.5)
        }
    }

    @MainActor func testQuotaFooterShowsOneLinePerProviderWithAQuota() {
        let window = UsageWindow(id: "five_hour", title: "5 h", usedPercent: 42)
        let none = fittingSize(FreshQuotaFooter(usage: [:], refreshing: false, refresh: {}), width: 260)
        let one = fittingSize(FreshQuotaFooter(usage: [.claude: ProviderUsage(provider: .claude, windows: [window])], refreshing: false, refresh: {}), width: 260)
        let two = fittingSize(FreshQuotaFooter(usage: [.claude: ProviderUsage(provider: .claude, windows: [window]), .codex: ProviderUsage(provider: .codex, windows: [window])], refreshing: false, refresh: {}), width: 260)
        XCTAssertGreaterThan(none.height, 0)
        XCTAssertGreaterThan(two.height, one.height, "Cada proveedor con cuota añade una línea")
    }
}
