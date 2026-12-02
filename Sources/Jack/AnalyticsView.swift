import Charts
import JackCore
import SwiftUI

/// Normal only: how much the agents were used, read from the usage ledger (`Chats/usage.jsonl`).
struct AnalyticsView: View {
    @ObservedObject var store: ChatStore
    @State private var records: [UsageRecord] = []
    @State private var period = Period.week

    enum Period: String, CaseIterable, Identifiable {
        case today = "Hoy", week = "7 días", month = "30 días", all = "Todo"
        var id: String { rawValue }
        var since: Date? {
            let start = Calendar.current.startOfDay(for: Date())
            switch self {
            case .today: return start
            case .week: return Calendar.current.date(byAdding: .day, value: -6, to: start)
            case .month: return Calendar.current.date(byAdding: .day, value: -29, to: start)
            case .all: return nil
            }
        }
    }

    private var shown: [UsageRecord] {
        guard let since = period.since else { return records }
        return records.filter { $0.date >= since }
    }

    var body: some View {
        let shown = shown
        let total = UsageStats.totals(shown)
        VStack(spacing: 0) {
            HStack {
                Text("Analytics").font(.system(size: 15, weight: .semibold))
                Spacer()
                Picker("Periodo", selection: $period) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if shown.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "chart.bar").font(.system(size: 26)).foregroundStyle(JackPalette.faint)
                    Text("Sin consumo registrado").font(.system(size: 13, weight: .semibold))
                    Text("Cada turno de un agente queda anotado aquí desde la versión 0.4.2.")
                        .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 10) {
                            tile("Tokens", Self.compact(total.tokens), "\(Self.compact(total.input)) entrada · \(Self.compact(total.output)) salida")
                            tile("Coste API", total.costUSD.formatted(.currency(code: "USD")), "estimado por los agentes que lo informan")
                            tile("Turnos", "\(total.turns)", "\(Set(shown.map(\.conversationID)).count) chats")
                        }
                        daily(shown)
                        breakdown("Por agente", UsageStats.grouped(shown) { $0.provider.title })
                        breakdown("Por modelo", UsageStats.grouped(shown) { $0.model.isEmpty ? "—" : $0.model })
                        breakdown("Por chat", UsageStats.grouped(shown) { id in
                            store.conversations.first { $0.id == id.conversationID }?.title ?? "Chat borrado"
                        }, limit: 8)
                    }
                    .padding(20)
                }
            }
        }
        .background(JackPalette.canvas)
        .task { records = await Task.detached { [ledger = store.usageLedger] in ledger.load() }.value }
    }

    private func tile(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            Text(value).font(.system(size: 22, weight: .semibold).monospacedDigit())
            Text(detail).font(.system(size: 10.5)).foregroundStyle(JackPalette.faint).lineLimit(1)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(JackPalette.panel, in: RoundedRectangle(cornerRadius: JackPalette.radius(8)))
    }

    private func daily(_ records: [UsageRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tokens por día").font(.system(size: 12, weight: .semibold))
            Chart(UsageStats.byDay(records), id: \.day) { day in
                BarMark(x: .value("Día", day.day, unit: .day), y: .value("Tokens", day.totals.tokens))
                    .foregroundStyle(JackPalette.accent)
            }
            .chartYAxis { AxisMarks { AxisGridLine(); AxisValueLabel() } }
            .frame(height: 150)
        }
    }

    private func breakdown(_ title: String, _ groups: [String: UsageTotals], limit: Int = 12) -> some View {
        let rows = groups.sorted { $0.value.tokens > $1.value.tokens }.prefix(limit)
        let most = max(rows.first?.value.tokens ?? 1, 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold))
            ForEach(Array(rows), id: \.key) { row in
                HStack(spacing: 10) {
                    Text(row.key).font(.system(size: 12)).lineLimit(1).frame(width: 200, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(JackPalette.accent.opacity(0.7))
                            .frame(width: max(3, proxy.size.width * CGFloat(row.value.tokens) / CGFloat(most)), height: 6)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }.frame(height: 14)
                    Text(Self.compact(row.value.tokens)).font(.system(size: 11).monospacedDigit()).frame(width: 56, alignment: .trailing)
                    Text(row.value.costUSD.formatted(.currency(code: "USD"))).font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(JackPalette.muted).frame(width: 64, alignment: .trailing)
                }
            }
        }
    }

    private static func compact(_ n: Int) -> String { n.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }
}
