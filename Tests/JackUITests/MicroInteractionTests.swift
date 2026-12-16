import AppKit
import SwiftUI
import XCTest
@testable import Jack

@MainActor final class MicroInteractionTests: XCTestCase {
    func testGlyphAnimatesInCoreAnimationOnlyWhenAllowed() {
        func animations(_ layer: CALayer) -> Int {
            (layer.animationKeys()?.count ?? 0) + (layer.mask.map(animations) ?? 0) + (layer.sublayers ?? []).reduce(0) { $0 + animations($1) }
        }
        for variant in ThinkingGlyph.Variant.allCases {
            let view = ThinkingGlyphView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
            view.show(variant, animated: true)
            XCTAssertGreaterThan(animations(view.layer!), 0, "\(variant)")
            view.show(variant, animated: false)
            XCTAssertEqual(animations(view.layer!), 0, "\(variant)")
        }
    }
}
