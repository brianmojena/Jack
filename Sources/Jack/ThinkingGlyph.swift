import AppKit
import SwiftUI

/// A tiny sphere of light for what a working agent is doing.
/// Core Animation moves it in the render server, so a long turn costs Jack no CPU and redraws no view.
struct ThinkingGlyph: NSViewRepresentable {
    enum Variant: CaseIterable {
        /// A band of light sweeps down a striped sphere.
        case thinking
        /// A wave of dots, like words coming out.
        case writing
        /// Dashes turning around the sphere: a tool at work.
        case working
        /// The same turn, upright: getting ready.
        case preparing
    }

    let variant: Variant
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> ThinkingGlyphView { ThinkingGlyphView() }
    func updateNSView(_ view: ThinkingGlyphView, context: Context) {
        view.show(variant, animated: !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ThinkingGlyphView, context: Context) -> CGSize? {
        CGSize(width: ThinkingGlyphView.side, height: ThinkingGlyphView.side)
    }
}

final class ThinkingGlyphView: NSView {
    static let side: CGFloat = 16
    private var variant = ThinkingGlyph.Variant.thinking
    private var animated = false
    private var built = false

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ next: ThinkingGlyph.Variant, animated move: Bool) {
        guard !built || next != variant || move != animated else { return }
        let changed = built && next != variant
        variant = next; animated = move
        build()
        if changed, move {
            let fade = CATransition()
            fade.duration = 0.25
            layer?.add(fade, forKey: "variant")
        }
    }

    // Core Animation drops animations of layers that leave the window.
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if built, window != nil { build() } }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); if built { build() } }

    private func build() {
        guard let layer else { return }
        built = true
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        var ink = CGColor(gray: 0.5, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance { ink = NSColor.labelColor.cgColor }
        let side = Self.side, middle = side / 2
        let upright = variant == .writing || variant == .preparing
        // The sphere itself: faint stripes clipped to a circle.
        let sphere = CALayer()
        sphere.frame = CGRect(x: 0, y: 0, width: side, height: side)
        sphere.cornerRadius = middle
        sphere.masksToBounds = true
        layer.addSublayer(sphere)
        sphere.addSublayer(stripes(ink, upright: upright, opacity: variant == .thinking ? 0.18 : 0.1))

        switch variant {
        case .thinking:
            let lit = stripes(ink, upright: false, opacity: 1)
            let band = CAGradientLayer()
            band.frame = sphere.bounds
            band.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
            lit.mask = band
            sphere.addSublayer(lit)
            if animated {
                loop(band, "position.y", from: -middle, to: side + middle, duration: 1.8)
            }
        case .writing:
            for index in 0..<5 {
                let x = 2.4 + CGFloat(index) * 2.8, offset = Double(index) * 0.9
                let dot = mark(ink, size: CGSize(width: 2.2, height: 2.2), in: layer)
                move(dot, along: \.y, around: CGPoint(x: x, y: middle), radius: 4, offset: offset, fades: false, duration: 1.1)
            }
        case .working, .preparing:
            for index in 0..<4 {
                let row = 3 + CGFloat(index) * 3.35, offset = Double(index) * 0.8
                let size = upright ? CGSize(width: 1.7, height: 4) : CGSize(width: 4, height: 1.7)
                let dash = mark(ink, size: size, in: layer)
                move(dash, along: upright ? \.y : \.x, around: upright ? CGPoint(x: row, y: middle) : CGPoint(x: middle, y: row),
                     radius: 5, offset: offset, fades: true, duration: 1.4)
            }
        }
    }

    private func stripes(_ color: CGColor, upright: Bool, opacity: Float) -> CALayer {
        let container = CALayer()
        container.frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        container.opacity = opacity
        for index in 0..<5 {
            let stripe = CALayer(), edge = 0.7 + CGFloat(index) * 3.2
            stripe.backgroundColor = color
            stripe.frame = upright ? CGRect(x: edge, y: 0, width: 1.8, height: Self.side) : CGRect(x: 0, y: edge, width: Self.side, height: 1.8)
            container.addSublayer(stripe)
        }
        return container
    }

    private func mark(_ color: CGColor, size: CGSize, in parent: CALayer) -> CALayer {
        let mark = CALayer()
        mark.bounds = CGRect(origin: .zero, size: size)
        mark.cornerRadius = min(size.width, size.height) / 2
        mark.backgroundColor = color
        parent.addSublayer(mark)
        return mark
    }

    /// A sine wave along one axis; `fades` dims the half that would be behind the sphere.
    /// The first sample is also the still picture, for Reduce Motion and Low Power Mode.
    private func move(_ mark: CALayer, along axis: WritableKeyPath<CGPoint, CGFloat>, around center: CGPoint, radius: CGFloat,
                      offset: Double, fades: Bool, duration: Double) {
        let phases = (0...32).map { Double($0) / 32 * 2 * .pi + offset }
        let points = phases.map { phase -> CGPoint in
            var point = center
            point[keyPath: axis] += radius * CGFloat(sin(phase))
            return point
        }
        let opacities = phases.map { fades ? Float(0.2 + 0.8 * max(0, cos($0))) : 1 }
        mark.position = points[0]
        mark.opacity = opacities[0]
        guard animated else { return }
        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.values = points.map { NSValue(point: $0) }
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = opacities
        for animation in [travel, light] {
            animation.duration = duration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            mark.add(animation, forKey: animation.keyPath)
        }
    }

    private func loop(_ target: CALayer, _ keyPath: String, from: CGFloat, to: CGFloat, duration: Double) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        target.add(animation, forKey: keyPath)
    }
}
