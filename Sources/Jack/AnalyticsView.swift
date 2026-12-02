import Charts
import JackCore
import SwiftUI

/// Normal only: how much the agents were used, read from the usage ledger (`Chats/usage.jsonl`).
struct AnalyticsView: View {
    @ObservedObject var store: ChatStore
    @State private var records: [UsageRecord] = []
    @State private var period = Period.week
    @State private var grouping = Grouping.agent
    @State private var sortOrder = [KeyPathComparator(\Row.tokens, order: .reverse)]

    enum Grouping: String, CaseIterable, Identifiable {
        case agent = "Agente", model = "Modelo", chat = "Chat"
        var id: String { rawValue }
    }

    struct Row: Identifiable {
        let name: String
        let totals: UsageTotals
        var id: String { name }
        var tokens: Int { totals.tokens }
        var cost: Double { totals.costUSD }
        var turns: Int { totals.turns }
    }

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

    private func rows(_ records: [UsageRecord]) -> [Row] {
        let groups: [String: UsageTotals]
        switch grouping {
        case .agent: groups = UsageStats.grouped(records) { $0.provider.title }
        case .model: groups = UsageStats.grouped(records) { $0.model.isEmpty ? "—" : $0.model }
        case .chat:
            let titles = Dictionary(store.conversations.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            groups = UsageStats.grouped(records) { titles[$0.conversationID] ?? "Chat borrado" }
        }
        return groups.map { Row(name: $0.key, totals: $0.value) }.sorted(using: sortOrder)
    }

    var body: some View {
        let shown = shown
        let total = UsageStats.totals(shown)
        VStack(spacing: 0) {
            HStack {
                Text("Analytics").font(.title3.weight(.semibold))
                Spacer()
                Picker("Periodo", selection: $period) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if shown.isEmpty {
                ContentUnavailableView("Sin consumo registrado", systemImage: "chart.bar",
                                       description: Text("Cada turno de un agente queda anotado aquí desde la versión 0.4.2."))
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        tile("Tokens", Self.compact(total.tokens), "\(Self.compact(total.input)) entrada · \(Self.compact(total.output)) salida")
                        tile("Coste API", total.costUSD.formatted(.currency(code: "USD")), "según los agentes que lo informan")
                        tile("Turnos", "\(total.turns)", "\(Set(shown.map(\.conversationID)).count) chats")
                    }
                    GroupBox("Tokens por día") { daily(shown).padding(.top, 6) }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Desglose").font(.headline)
                            Spacer()
                            Picker("Agrupar por", selection: $grouping) {
                                ForEach(Grouping.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        Table(rows(shown), sortOrder: $sortOrder) {
                            TableColumn(grouping.rawValue, value: \.name)
                            TableColumn("Tokens", value: \.tokens) { Text(Self.compact($0.tokens)).monospacedDigit() }.width(80)
                            TableColumn("Coste", value: \.cost) { Text($0.cost.formatted(.currency(code: "USD"))).monospacedDigit() }.width(80)
                            TableColumn("Turnos", value: \.turns) { Text("\($0.turns)").monospacedDigit() }.width(60)
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(minHeight: 160)
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(20)
            }
        }
        .background(JackPalette.canvas)
        .task { records = await Task.detached { [ledger = store.usageLedger] in ledger.load() }.value }
    }

    private func tile(_ title: String, _ value: String, _ detail: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.title.weight(.semibold).monospacedDigit())
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
        }
    }

    private func daily(_ records: [UsageRecord]) -> some View {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let start = period.since ?? UsageStats.byDay(records).first?.day ?? end
        return Chart(UsageStats.byDay(records), id: \.day) { day in
            BarMark(x: .value("Día", day.day, unit: .day), y: .value("Tokens", day.totals.tokens))
                .foregroundStyle(JackPalette.accent)
                .cornerRadius(3)
        }
        .chartXScale(domain: start...end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated).day(), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel { if let n = value.as(Int.self) { Text(Self.compact(n)) } }
            }
        }
        .frame(height: 140)
    }

    private static func compact(_ n: Int) -> String { n.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }
}
