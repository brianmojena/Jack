import SwiftUI

enum BotMochiMood: Equatable { case idle, listening, thinking, working, proposing, done, sleeping }

/// A soft mochi shaped like the Jack mark (Resources/Logo/jack-mark.svg, viewBox 64x64): a core with a face,
/// three thick arms ending in balls and three thin, faint ones. One Canvas, 30 fps at most, and no clock at all
/// when Reduce Motion is on.
struct BotMochi: View {
    var mood: BotMochiMood
    var dream: String?
    var size: CGFloat = 140

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Arms from the mark: (end x, end y, ball radius), relative to the core at 32,32.
    private static let thick: [(CGFloat, CGFloat, CGFloat)] = [(20.5, -12, 6), (-20.5, -12, 6), (0, 22, 6.4)]
    private static let thin: [(CGFloat, CGFloat, CGFloat)] = [(0, -22, 4.4), (19, 11, 4.4), (-19, 11, 4.4)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            Canvas { ctx, canvas in
                draw(&ctx, canvas, reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .top) {
            if let dream, !dream.isEmpty {
                cloud(dream)
                    .offset(y: -size * 0.12)
                    .alignmentGuide(.top) { $0[.bottom] }
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: dream)
        .accessibilityElement()
        .accessibilityLabel(dream ?? "Mochi")
    }

    private var accent: Color? {
        switch mood {
        case .listening: BC.blue
        case .thinking: BC.yellow
        case .working, .done: BC.green
        case .proposing: BC.pink
        default: nil
        }
    }

    /// Comic thought cloud: three growing bubbles leading to a rounded card with the text.
    private func cloud(_ text: String) -> some View {
        VStack(spacing: 3) {
            Text(text)
                .font(BC.sf(max(10, size * 0.085)))
                .foregroundStyle(BC.ink)
                .lineLimit(3)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: size * 1.4)
                .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 0) {
                VStack(alignment: .trailing, spacing: 2) {
                    Circle().fill(Color.white.opacity(0.95)).frame(width: size * 0.07, height: size * 0.07)
                    Circle().fill(Color.white.opacity(0.95)).frame(width: size * 0.045, height: size * 0.045)
                    Circle().fill(Color.white.opacity(0.95)).frame(width: size * 0.03, height: size * 0.03)
                }
            }
        }
        .fixedSize()
    }

    private func draw(_ ctx: inout GraphicsContext, _ canvas: CGSize, _ t: Double) {
        let k = min(canvas.width, canvas.height) / 64
        let T = CGFloat(t)
        let sleeping = mood == .sleeping
        let breath = 1 + 0.03 * sin(T * (sleeping ? 1.2 : 2.2))
        var bounce: CGFloat = 0, lean: CGFloat = 0, stretch: CGFloat = 1, open: CGFloat = 1
        switch mood {
        case .working: bounce = -abs(sin(T * 4)) * 3
        case .done: bounce = -abs(sin(T * 3)) * 5
        case .listening: lean = -0.12 + 0.03 * sin(T * 3); stretch = 1.06
        case .proposing: open = 1.12
        default: break
        }

        // Glow behind, only when there is an accent.
        if let accent {
            let pulse = 0.5 + 0.5 * sin(T * 2.5)
            let colors = mood == .proposing ? [BC.pink, BC.blue] : [accent]
            for (i, c) in colors.enumerated() {
                let r = (26 + 4 * pulse) * k
                let center = CGPoint(x: (32 + CGFloat(i) * 4 - 2) * k, y: (32 + bounce) * k)
                ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                         with: .radialGradient(Gradient(colors: [c.opacity(0.35), c.opacity(0)]), center: center, startRadius: 0, endRadius: r))
            }
        }

        // Body transform: breathe/stretch/lean around the core, plus the bounce.
        var g = ctx
        g.translateBy(x: 32 * k, y: (32 + bounce) * k)
        g.rotate(by: .radians(Double(lean)))
        g.scaleBy(x: breath / (stretch > 1 ? 1.03 : 1), y: breath * stretch)
        g.scaleBy(x: k, y: k)

        func end(_ a: (CGFloat, CGFloat, CGFloat), _ i: Int, _ thinArm: Bool) -> CGPoint {
            var x = a.0 * open, y = a.1 * open
            if mood == .thinking { // arms ripple
                let w = 0.16 * sin(T * 2.4 + CGFloat(i) * 1.7 + (thinArm ? 1 : 0))
                (x, y) = (x * cos(w) - y * sin(w), x * sin(w) + y * cos(w))
            }
            // Jelly: balls lag and wobble a little.
            let j = sleeping ? 0.3 : 1.0
            return CGPoint(x: x + j * 0.8 * sin(T * 2 + CGFloat(i)), y: y + j * 0.8 * cos(T * 2.3 + CGFloat(i)))
        }

        let white = Color.white
        // Thin, faint arms.
        for (i, a) in Self.thin.enumerated() {
            let e = end(a, i, true)
            var p = Path(); p.move(to: .zero); p.addLine(to: e)
            g.stroke(p, with: .color(white.opacity(0.45)), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
            g.fill(Path(ellipseIn: CGRect(x: e.x - a.2, y: e.y - a.2, width: a.2 * 2, height: a.2 * 2)), with: .color(white.opacity(0.45)))
        }
        // Thick arms and balls; while working the balls pulse in sequence.
        for (i, a) in Self.thick.enumerated() {
            let e = end(a, i, false)
            var p = Path(); p.move(to: .zero); p.addLine(to: e)
            g.stroke(p, with: .color(white), style: StrokeStyle(lineWidth: 4.6, lineCap: .round))
            let pulse = mood == .working ? max(0, sin(T * 6 - CGFloat(i) * 2.1)) : 0
            let r = a.2 * (1 + 0.28 * pulse)
            g.fill(Path(ellipseIn: CGRect(x: e.x - r, y: e.y - r, width: r * 2, height: r * 2)), with: .color(white))
            if pulse > 0.05 {
                g.fill(Path(ellipseIn: CGRect(x: e.x - r, y: e.y - r, width: r * 2, height: r * 2)), with: .color(BC.green.opacity(0.6 * pulse)))
            }
        }
        // Core, bigger than in the mark so the face fits.
        let core: CGFloat = 10
        g.fill(Path(ellipseIn: CGRect(x: -core, y: -core, width: core * 2, height: core * 2)), with: .color(white))
        face(&g, T)

        // Thought bubbles and Zs live outside the body transform, still in canvas space.
        var o = ctx
        o.scaleBy(x: k, y: k)
        if mood == .thinking {
            for i in 0..<3 {
                let ph = (T * 0.7 + CGFloat(i) / 3).truncatingRemainder(dividingBy: 1)
                let r = 1.2 + CGFloat(i) * 0.9
                let c = CGPoint(x: 50 + CGFloat(i) * 3, y: 14 - ph * 8)
                o.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(BC.yellow.opacity(Double(sin(ph * .pi)) * 0.9)))
            }
        }
        if sleeping {
            for i in 0..<2 {
                let ph = (T * 0.35 + CGFloat(i) * 0.5).truncatingRemainder(dividingBy: 1)
                let text = Text("z").font(.system(size: 6 + CGFloat(i) * 3, weight: .bold, design: .rounded)).foregroundColor(BC.blue.opacity(Double(sin(ph * .pi))))
                o.draw(text, at: CGPoint(x: 46 + ph * 8, y: 18 - ph * 10 - CGFloat(i) * 3))
            }
        }
    }

    private func face(_ g: inout GraphicsContext, _ T: CGFloat) {
        let ink = BC.ink
        let blink = mood != .sleeping && mood != .done && T.truncatingRemainder(dividingBy: 3.6) < 0.12
        let ey: CGFloat = -1.5, ex: CGFloat = 4
        for s in [-1, 1] as [CGFloat] {
            let c = CGPoint(x: s * ex, y: ey)
            var p = Path()
            if mood == .done { // happy ^ ^
                p.move(to: CGPoint(x: c.x - 1.9, y: c.y + 1)); p.addQuadCurve(to: CGPoint(x: c.x + 1.9, y: c.y + 1), control: CGPoint(x: c.x, y: c.y - 2.4))
                g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            } else if mood == .sleeping || blink {
                p.move(to: CGPoint(x: c.x - 1.8, y: c.y)); p.addQuadCurve(to: CGPoint(x: c.x + 1.8, y: c.y), control: CGPoint(x: c.x, y: c.y + 1.4))
                g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            } else {
                let r: CGFloat = mood == .listening ? 1.9 : 1.5
                g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(ink))
            }
            g.fill(Path(ellipseIn: CGRect(x: s * 6.8 - 1.6, y: 2.2, width: 3.2, height: 1.8)), with: .color(BC.pink.opacity(0.55)))
        }
        var m = Path()
        let my: CGFloat = 3.2
        switch mood {
        case .listening: m.addEllipse(in: CGRect(x: -1, y: my - 0.6, width: 2, height: 2.4)); g.fill(m, with: .color(ink)); return
        case .thinking: m.move(to: CGPoint(x: -1.6, y: my + 0.4)); m.addLine(to: CGPoint(x: 1.6, y: my - 0.2))
        case .working, .done: m.move(to: CGPoint(x: -2.4, y: my - 0.4)); m.addQuadCurve(to: CGPoint(x: 2.4, y: my - 0.4), control: CGPoint(x: 0, y: my + 3.4))
        case .sleeping: m.move(to: CGPoint(x: -1, y: my + 0.3)); m.addLine(to: CGPoint(x: 1, y: my + 0.3))
        default: m.move(to: CGPoint(x: -2, y: my - 0.2)); m.addQuadCurve(to: CGPoint(x: 2, y: my - 0.2), control: CGPoint(x: 0, y: my + 1.8))
        }
        g.stroke(m, with: .color(ink), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
    }
}

#Preview("Mochi") {
    let moods: [(BotMochiMood, String?)] = [
        (.idle, nil), (.listening, "¿Me hablas?"), (.thinking, "Mmm… ¿y si lo hacemos con un solo archivo y sin dependencias nuevas, ordenando antes los pendientes de la mesa y revisando el resto del plan?"),
        (.working, nil), (.proposing, nil), (.done, nil), (.sleeping, "Sueño con ovejas eléctricas")
    ]
    return ScrollView(.horizontal) {
        HStack(spacing: 36) {
            ForEach(moods.indices, id: \.self) { i in
                BotMochi(mood: moods[i].0, dream: moods[i].1, size: 140)
            }
        }
        .padding(.top, 120).padding(32)
    }
    .frame(width: 1200, height: 360)
    .background(BC.canvas)
}
