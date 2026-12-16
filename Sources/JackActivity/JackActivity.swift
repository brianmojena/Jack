import ActivityKit
import SwiftUI
import WidgetKit

@main
struct JackActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JackActivityAttributes.self) { context in
            ActivityCard(state: context.state, started: context.attributes.started)
                .activityBackgroundTint(Color(red: 0.05, green: 0.06, blue: 0.12))
        } dynamicIsland: { context in
            let state = context.state
            let tint = Hue.tint(state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Orb(tint: tint, size: 34) }
                DynamicIslandExpandedRegion(.trailing) { Clock(started: context.attributes.started, tint: tint) }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.waiting > 0 ? "Te necesitan" : "\(state.total) trabajando")
                        .font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(tint)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if let approval = state.approval { ApprovalCard(approval: approval) }
                        ForEach(state.agents.prefix(state.approval == nil ? 3 : 1)) { AgentRow(agent: $0) }
                    }
                }
            } compactLeading: {
                Orb(tint: tint, size: 20)
            } compactTrailing: {
                if state.waiting > 0 {
                    Label("\(state.waiting)", systemImage: "hand.raised.fill")
                        .labelStyle(.titleAndIcon).foregroundStyle(Hue.waiting)
                        .accessibilityLabel("\(state.waiting) en espera")
                } else {
                    Text("\(state.total)").monospacedDigit().foregroundStyle(tint)
                        .accessibilityLabel("\(state.total) agentes")
                }
            } minimal: {
                Orb(tint: tint, size: 20)
            }
            .keylineTint(tint)
        }
    }
}
