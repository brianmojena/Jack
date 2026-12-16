import AppIntents
import SwiftUI

typealias ActivityState = JackActivityAttributes.ContentState

enum Hue {
    static let running = Color(red: 0.25, green: 0.95, blue: 0.72)
    static let waiting = Color(red: 1.0, green: 0.62, blue: 0.2)
    static let queued = Color(red: 0.55, green: 0.6, blue: 1.0)

    static func tint(_ state: ActivityState) -> Color { state.waiting > 0 ? waiting : state.running > 0 ? running : queued }

    static func provider(_ name: String) -> Color {
        switch name {
        case "claude": Color(red: 0.95, green: 0.55, blue: 0.38)
        case "codex": Color(red: 0.35, green: 0.85, blue: 0.65)
        case "opencode": Color(red: 0.62, green: 0.7, blue: 0.85)
        case "stellar": Color(red: 0.72, green: 0.5, blue: 1.0)
        case "antigravity": Color(red: 0.35, green: 0.62, blue: 1.0)
        case "qoder": Color(red: 1.0, green: 0.45, blue: 0.65)
        default: Color(red: 0.7, green: 0.7, blue: 0.75)
        }
    }

    static func symbol(_ status: ActivityState.Agent.Status) -> String {
        switch status {
        case .running: "waveform"
        case .waiting: "hand.raised.fill"
        case .queued: "clock.fill"
        }
    }
}

/// The lock-screen / banner card.
struct ActivityCard: View {
    let state: ActivityState
    let started: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let approval = state.approval { ApprovalCard(approval: approval) }
            VStack(spacing: 6) {
                ForEach(state.agents.prefix(state.approval == nil ? 3 : 2)) { AgentRow(agent: $0) }
            }
            // Fills by itself with the clock, so the card moves even between updates.
            ProgressView(timerInterval: started...started.addingTimeInterval(8 * 3600), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(Hue.tint(state))
        }
        .padding(16)
        .background { Glow(tint: Hue.tint(state)) }
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Orb(tint: Hue.tint(state), size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text("Jack").font(.system(.headline, design: .rounded, weight: .bold))
                Text(summary).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            Clock(started: started, tint: Hue.tint(state))
        }
    }

    private var summary: String {
        let agents = state.total == 1 ? "1 agente" : "\(state.total) agentes"
        if state.waiting > 0 { return "\(agents) · \(state.waiting) espera\(state.waiting == 1 ? "" : "n") tu respuesta" }
        if state.running > 0 { return "\(agents) · \(state.running) trabajando" }
        return "\(agents) en cola"
    }
}

struct AgentRow: View {
    let agent: ActivityState.Agent

    var body: some View {
        let color = Hue.provider(agent.provider)
        HStack(spacing: 10) {
            Image(systemName: Hue.symbol(agent.status)).font(.system(size: 12, weight: .bold))
                .foregroundStyle(agent.status == .waiting ? Hue.waiting : color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(agent.name).font(.system(.subheadline, design: .rounded, weight: .semibold)).lineLimit(1)
                Text(agent.detail).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Capsule().fill(color).frame(width: 4, height: 22).shadow(color: color.opacity(0.8), radius: 4)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A permission the user can answer without opening Jack.
struct ApprovalCard: View {
    let approval: ActivityState.Approval

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Hue.waiting)
                Text("\(approval.agent) pide permiso").font(.system(.subheadline, design: .rounded, weight: .bold))
                Spacer(minLength: 0)
            }
            Text(approval.tool).font(.system(.caption, design: .monospaced, weight: .semibold)).foregroundStyle(Hue.waiting)
            if !approval.detail.isEmpty {
                Text(approval.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }
            HStack(spacing: 8) {
                Button(intent: RespondToApprovalIntent(conversationID: approval.conversationID, approvalID: approval.approvalID, allow: false)) {
                    Label("Denegar", systemImage: "xmark").frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                Button(intent: RespondToApprovalIntent(conversationID: approval.conversationID, approvalID: approval.approvalID, allow: true)) {
                    Label("Permitir", systemImage: "checkmark").frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(.black).background(Hue.waiting, in: Capsule())
                }
            }
            .buttonStyle(.plain).font(.system(.subheadline, design: .rounded, weight: .bold))
        }
        .padding(12)
        .background(Hue.waiting.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Hue.waiting.opacity(0.45), lineWidth: 1))
    }
}

struct Clock: View {
    let started: Date
    let tint: Color

    var body: some View {
        Text(started, style: .timer)
            .font(.system(.subheadline, design: .rounded, weight: .bold)).monospacedDigit()
            .multilineTextAlignment(.trailing).foregroundStyle(tint)
            .frame(width: 70, alignment: .trailing)
    }
}

/// Jack's mark inside a glowing orb whose color follows the state.
struct Orb: View {
    let tint: Color
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.55)).blur(radius: size * 0.28).scaleEffect(1.15)
            Circle().fill(LinearGradient(colors: [tint, tint.opacity(0.45), Color(red: 0.1, green: 0.12, blue: 0.2)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().stroke(.white.opacity(0.35), lineWidth: 1)
            JackMark().frame(width: size * 0.62, height: size * 0.62)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Jack")
    }
}

struct JackMark: View {
    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 20
            ZStack {
                ForEach(0..<6) { index in
                    ZStack(alignment: .bottom) {
                        Capsule().frame(width: 2 * unit, height: 8 * unit)
                        Circle().frame(width: 5 * unit, height: 5 * unit)
                            .foregroundStyle(index == 0 ? Color.orange : .white)
                    }
                    .offset(y: 4 * unit)
                    .rotationEffect(.degrees(Double(index) * 60))
                    .opacity(index.isMultiple(of: 2) ? 1 : 0.55)
                }
                Circle().frame(width: 5 * unit, height: 5 * unit)
            }
            .foregroundStyle(.white)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// Colored light behind the card.
struct Glow: View {
    let tint: Color

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.06, blue: 0.12), Color(red: 0.09, green: 0.07, blue: 0.18)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [tint.opacity(0.45), .clear], center: .topLeading, startRadius: 0, endRadius: 220)
            RadialGradient(colors: [Color(red: 0.6, green: 0.4, blue: 1).opacity(0.25), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 200)
        }
    }
}
