import AppKit
import SwiftUI

/// Reasoning effort as a Control Center style slider: a brain that fills the pill up to the chosen level,
/// which turns into a field of lights at the top one.
/// The pointer drags it freely and it settles on the nearest level, with a haptic tick on each one it crosses.
struct EffortSlider: View {
    struct Stop: Equatable {
        let id: String?
        let title: String
    }

    let stops: [Stop]
    /// Index of the saved level.
    let selected: Int
    let disabled: Bool
    let onCommit: (Stop) -> Void

    private let width: CGFloat = 264
    private let height: CGFloat = 40
    /// Where the lowest level's fill ends: just past the brain, so even that level reads as filled.
    private let floor: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Level shown; follows the saved one, and moves first on release so the fill never snaps back.
    @State private var level: Int
    /// Fill edge while dragging, in points.
    @State private var dragX: CGFloat?
    @State private var pressed = false
    @FocusState private var focused: Bool
    /// Counts arrivals at the top level, to flash once on each.
    @State private var arrivals = 0

    init(stops: [Stop], selected: Int, disabled: Bool, onCommit: @escaping (Stop) -> Void) {
        self.stops = stops; self.selected = selected; self.disabled = disabled; self.onCommit = onCommit
        _level = State(initialValue: min(max(selected, 0), max(stops.count - 1, 0)))
    }

    private var last: Int { max(stops.count - 1, 0) }
    private func position(_ index: Int) -> CGFloat { last == 0 ? width : floor + (width - floor) * CGFloat(index) / CGFloat(last) }
    private func nearest(_ x: CGFloat) -> Int { last == 0 ? 0 : min(max(Int(((x - floor) / (width - floor) * CGFloat(last)).rounded()), 0), last) }
    private var fillX: CGFloat { dragX ?? position(level) }
    /// Level nearest the fill edge, so the name and description follow it live while dragging.
    private var current: Int { nearest(fillX) }
    private var currentStop: Stop? { stops.indices.contains(current) ? stops[current] : nil }
    private var atTop: Bool { stops.count > 2 && current == last }
    /// Centre of the brain when the fill ends at `x`.
    private func brain(_ x: CGFloat) -> CGFloat { x - 20 }
    private var recommended: Int? { stops.firstIndex { $0.id == "high" } }
    private var still: Bool { reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Razonamiento").font(.headline)
                    Spacer()
                    Text(currentStop?.title ?? "").font(.headline).foregroundStyle(atTop ? AnyShapeStyle(LinearGradient(colors: [.purple, .blue], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(JackPalette.accent))
                        .id(current).transition(.blurReplace)
                }
                Text(Self.detail(for: currentStop?.id))
                    .font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .id(current).transition(.opacity)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: current)
            VStack(spacing: 5) {
                HStack {
                    Text("Rápido")
                    Spacer()
                    Text("Profundo")
                }
                slider
                if let recommended {
                    Text("Recomendado").fixedSize()
                        .frame(width: 80)
                        .position(x: min(max(brain(position(recommended)), 40), width - 40), y: 6)
                        .frame(width: width, height: 12)
                }
            }
            .font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(width: width)
        .opacity(disabled ? 0.5 : 1)
        .onChange(of: selected) { _, new in if dragX == nil { level = min(max(new, 0), last) } }
        .onChange(of: atTop) { _, top in if top, !still { arrivals += 1 } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Esfuerzo de razonamiento")
        .accessibilityValue(currentStop?.title ?? "")
        .accessibilityAdjustableAction { direction in
            guard !disabled else { return }
            let next = current + (direction == .increment ? 1 : -1)
            if stops.indices.contains(next) { choose(next) }
        }
    }

    private var slider: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.primary.opacity(0.09))
            ZStack {
                // Deepens as it grows, with a soft light from above.
                LinearGradient(colors: [JackPalette.accent.opacity(0.28), JackPalette.accent.opacity(0.9)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)
                if atTop {
                    EffortGalaxy(still: still).transition(.opacity)
                }
            }
            .frame(width: fillX)
            .clipShape(Capsule())
            ForEach(Array(stops.indices), id: \.self) { index in
                let x = brain(position(index))
                let covered = x <= fillX
                // The recommended level is a short bar; the rest are dots. Both step aside under the brain.
                Capsule().fill(covered ? Color.white.opacity(0.65) : Color.primary.opacity(0.28))
                    .frame(width: 3, height: index == recommended ? 12 : 3)
                    .opacity(atTop || abs(x - brain(fillX)) < 14 ? 0 : 1)
                    .offset(x: x - 1.5)
            }
            Image(systemName: "brain.fill")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : current)
                .frame(width: 28, height: height)
                .scaleEffect(pressed ? 1.15 : 1)
                .offset(x: brain(fillX) - 14)
        }
        .frame(width: width, height: height)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(focused ? JackPalette.accent.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: focused ? 2 : 0.5))
        // The flash on reaching the top level; it spills past the pill, so it sits outside the clip.
        .overlay(alignment: .leading) {
            Circle()
                .fill(RadialGradient(colors: [.white, .white.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 30))
                .frame(width: 60, height: 60)
                .keyframeAnimator(initialValue: 1.0, trigger: arrivals) { flash, progress in
                    flash.scaleEffect(0.3 + progress * 1.4).opacity(1 - progress)
                } keyframes: { _ in
                    MoveKeyframe(0)
                    CubicKeyframe(1, duration: 0.6)
                }
                .offset(x: brain(fillX) - 30)
                .allowsHitTesting(false)
        }
        .scaleEffect(pressed ? 1.02 : 1)
        .contentShape(Capsule())
        .pointerStyle(disabled ? .default : pressed ? .grabActive : .grabIdle)
        .focusable(!disabled)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            guard !disabled else { return }
            if !pressed {
                tick(.generic)
                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7)) { pressed = true }
            }
            let before = current
            dragX = min(max(value.location.x, floor), width)
            if current != before { tick(.levelChange) }
        }.onEnded { _ in
            guard let x = dragX else { return }
            let index = nearest(x)
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75)) {
                level = index; dragX = nil; pressed = false
            }
            tick(.alignment)
            if index != selected, stops.indices.contains(index) { onCommit(stops[index]) }
        })
    }

    /// Arrow keys move one level.
    private func step(_ delta: Int) -> KeyPress.Result {
        let next = current + delta
        guard !disabled, stops.indices.contains(next) else { return .ignored }
        choose(next)
        return .handled
    }

    /// Jumps to a level, for VoiceOver and the keyboard.
    private func choose(_ index: Int) {
        guard index != level || dragX != nil else { return }
        tick(.levelChange)
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.75)) { level = index; dragX = nil }
        if index != selected { onCommit(stops[index]) }
    }

    private func tick(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    static func detail(for id: String?) -> String {
        switch id {
        case nil: "El modelo decide cuánto razonar."
        case "minimal": "Casi sin razonar: respuestas inmediatas."
        case "low": "Respuestas rápidas con poco razonamiento."
        case "medium": "Equilibrio entre velocidad y calidad."
        case "high": "Razona a fondo; lo habitual para código."
        case "xhigh": "Muy profundo: tarda más y gasta más cuota."
        case "max": "Máximo razonamiento, lo más lento y costoso."
        default: "Nivel propio del modelo."
        }
    }
}

/// Twinkling pixels, thicker towards the top end. Drawn only while the popover shows the top level.
private struct EffortGalaxy: View {
    let still: Bool
    private static let tints: [Color] = [.purple, .pink, .cyan, .white, .indigo]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { timeline in
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.09, green: 0.06, blue: 0.2)))
                let time = still ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let cell: CGFloat = 5.7
                for column in 0..<Int(size.width / cell) + 1 {
                    let reach = Double(CGFloat(column) * cell / size.width)
                    for row in 0..<Int(size.height / cell) + 1 {
                        // A fixed pseudo-random number per cell: the field stays put and only its light changes.
                        let seed = abs(sin(Double(column) * 12.9898 + Double(row) * 78.233) * 43758.5453).truncatingRemainder(dividingBy: 1)
                        let glow = 0.5 + 0.5 * sin(time * (1.5 + seed * 3) + seed * 40)
                        let alpha = (0.2 + 0.8 * glow) * (0.3 + 0.7 * reach * reach) * (seed > 0.25 ? 1 : 0.3)
                        context.fill(Path(roundedRect: CGRect(x: CGFloat(column) * cell + 1, y: CGFloat(row) * cell + 0.5, width: 4.2, height: 4.2), cornerRadius: 1),
                                     with: .color(Self.tints[Int(seed * 997) % Self.tints.count].opacity(alpha)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The composer's reasoning control: a brain with the level, opening a popover with the slider.
struct EffortPopupButton: View {
    let stops: [EffortSlider.Stop]
    let selected: Int
    let disabled: Bool
    var footer = "Se aplica al próximo mensaje"
    let onCommit: (EffortSlider.Stop) -> Void
    @State private var shown = false
    @State private var hovering = false

    var body: some View {
        Button { shown.toggle() } label: {
            Label(stops.indices.contains(selected) ? stops[selected].title : "Razonamiento", systemImage: "brain")
                .foregroundStyle(shown ? JackPalette.accent : JackPalette.muted)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.primary.opacity(hovering || shown ? 0.09 : 0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Esfuerzo de razonamiento")
        .popover(isPresented: $shown, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                EffortSlider(stops: stops, selected: selected, disabled: disabled, onCommit: onCommit)
                if disabled {
                    Label("Detén el agente para cambiarlo", systemImage: "pause.circle")
                        .font(.caption).foregroundStyle(JackPalette.amber)
                } else {
                    Text(footer).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(16)
        }
    }
}
