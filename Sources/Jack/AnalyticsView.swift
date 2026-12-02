import Charts
import JackCore
import SwiftUI

/// Normal only: how much the agents were used, read from the usage ledger (`Chats/usage.jsonl`).
struct AnalyticsView: View {
    @ObservedObject var store: ChatStore
    @State private var records: [UsageRecord] = []
    @State private var period = Period.week
    @State private var isLoading = true
    @State private var grouping = Grouping.agent
    @State private var sortOrder = [KeyPathComparator(\Row.tokens, order: .reverse)]

    enum Grouping: String, CaseIterable, Identifiable {
        case agent = "Agente", model = "Modelo", chat = "Chat"
        var id: String { rawValue }
    }

    struct Row: Identifiable {
        let name: String
        let totals: UsageTotals
        let hasReportedCost: Bool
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
        let key: (UsageRecord) -> String
        switch grouping {
        case .agent: key = { $0.provider.title }
        case .model: key = { $0.model.isEmpty ? "—" : $0.model }
        case .chat:
            let titles = Dictionary(store.conversations.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            key = { titles[$0.conversationID] ?? "Chat borrado" }
        }
        return Dictionary(grouping: records, by: key).map { name, records in
            Row(name: name, totals: UsageStats.totals(records), hasReportedCost: records.contains { $0.costUSD != nil })
        }.sorted(using: sortOrder)
    }

    var body: some View {
        let shown = shown
        let total = UsageStats.totals(shown)
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    if isLoading {
                        ProgressView("Cargando consumo…")
                            .frame(maxWidth: .infinity, minHeight: 360)
                    } else if shown.isEmpty {
                        emptyState
                    } else {
                        summary(total, records: shown, narrow: geometry.size.width < 640)
                        activity(shown)
                        breakdown(shown, total: total, narrow: geometry.size.width < 640)
                        Label("El coste incluye solo lo informado por los agentes; no equivale a tu factura.", systemImage: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(JackPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(geometry.size.width < 640 ? 20 : 32)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(JackPalette.primaryText)
        .background(JackPalette.canvas)
        .task {
            records = await Task.detached { [ledger = store.usageLedger] in ledger.load() }.value
            isLoading = false
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center) {
                heading
                Spacer(minLength: 24)
                periodPicker
            }
            VStack(alignment: .leading, spacing: 20) {
                heading
                periodPicker
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Analytics").font(.system(size: 28, weight: .semibold))
            Text("Uso y consumo de tus agentes.")
                .font(.system(size: 14)).foregroundStyle(JackPalette.muted)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var periodPicker: some View {
        Picker("Periodo", selection: $period) {
            ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 260)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 36, weight: .light)).foregroundStyle(JackPalette.muted)
            Text("Todavía no hay actividad").font(.system(size: 20, weight: .semibold))
            Text(records.isEmpty
                 ? "Al trabajar con un agente, aquí verás los tokens, los turnos y el coste que informe."
                 : "No hay consumo en este periodo. Prueba con un intervalo más amplio.")
                .font(.system(size: 14)).foregroundStyle(JackPalette.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            if !records.isEmpty {
                Button("Ver todo el historial") { period = .all }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }

    private func summary(_ total: UsageTotals, records: [UsageRecord], narrow: Bool) -> some View {
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                            : AnyLayout(HStackLayout(alignment: .top, spacing: 32))
        return layout {
            metric("Tokens consumidos", value: Self.compact(total.tokens),
                   detail: "\(Self.compact(total.fresh)) entrada · \(Self.compact(total.output)) salida · \(Self.compact(total.cached)) en caché", prominent: true)
            if !narrow { Divider() }
            metric("Coste API informado", value: records.contains { $0.costUSD != nil } ? total.costUSD.formatted(.currency(code: "USD")) : "—",
                   detail: records.contains { $0.costUSD != nil } ? "USD · puede ser parcial" : "Sin datos de coste")
            if !narrow { Divider() }
            metric("Turnos", value: total.turns.formatted(),
                   detail: "Chats: \(Set(records.map(\.conversationID)).count.formatted())")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(JackPalette.panel, in: RoundedRectangle(cornerRadius: JackPalette.radius(16)))
    }

    private func metric(_ title: String, value: String, detail: String, prominent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(JackPalette.muted)
            Text(value).font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(prominent ? JackPalette.accent : JackPalette.primaryText)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.system(size: 12)).foregroundStyle(JackPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func activity(_ records: [UsageRecord]) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    chartHeading
                    Spacer()
                    chartLegend
                }
                VStack(alignment: .leading, spacing: 12) { chartHeading; chartLegend }
            }
            daily(records)
        }
        .padding(24)
        .background(JackPalette.panel, in: RoundedRectangle(cornerRadius: JackPalette.radius(16)))
    }

    private var chartHeading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Actividad diaria").font(.system(size: 16, weight: .semibold))
            Text("Consumo de tokens a lo largo del periodo")
                .font(.system(size: 12)).foregroundStyle(JackPalette.muted)
        }
    }

    private var chartLegend: some View {
        HStack(spacing: 16) {
            Label { Text("Entrada") } icon: { Circle().fill(JackPalette.accent.opacity(0.4)).frame(width: 7, height: 7) }
            Label { Text("Salida") } icon: { Circle().fill(JackPalette.accent).frame(width: 7, height: 7) }
        }
        .font(.system(size: 12)).foregroundStyle(JackPalette.muted)
    }

    private func breakdown(_ records: [UsageRecord], total: UsageTotals, narrow: Bool) -> some View {
        let rows = rows(records)
        return VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Desglose de consumo").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    groupingPicker
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Desglose de consumo").font(.system(size: 16, weight: .semibold))
                    groupingPicker
                }
            }
            if narrow {
                compactBreakdown(rows)
            } else {
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn(grouping.rawValue, value: \.name) { row in
                        HStack(spacing: 10) {
                            if grouping == .agent, let provider = ChatProvider.allCases.first(where: { $0.title == row.name }) {
                                ProviderMark(provider: provider, size: 16)
                            }
                            Text(row.name).font(.system(size: 13, weight: .medium)).lineLimit(1).help(row.name)
                        }
                        .padding(.vertical, 8)
                    }
                    .width(min: 90, ideal: 240)
                    TableColumn("Tokens", value: \.tokens) { row in
                        VStack(alignment: .trailing, spacing: 5) {
                            Text(Self.compact(row.tokens)).monospacedDigit()
                            GeometryReader { geometry in
                                Capsule().fill(JackPalette.panelStrong)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(JackPalette.accent.opacity(0.7))
                                            .frame(width: geometry.size.width * (total.tokens > 0 ? CGFloat(row.tokens) / CGFloat(total.tokens) : 0))
                                    }
                            }
                            .frame(width: 64, height: 3).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .help("\(row.tokens.formatted()) tokens")
                    }.width(80)
                    TableColumn("Coste", value: \.cost) { row in
                        Text(row.hasReportedCost ? row.cost.formatted(.currency(code: "USD")) : "—").monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }.width(80)
                    TableColumn("Turnos", value: \.turns) { row in
                        Text(row.turns.formatted()).monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }.width(55)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
                .frame(height: min(480, max(180, CGFloat(rows.count) * 48 + 36)))
                .background(JackPalette.panel, in: RoundedRectangle(cornerRadius: JackPalette.radius(12)))
                .clipShape(RoundedRectangle(cornerRadius: JackPalette.radius(12)))
            }
        }
    }

    private func compactBreakdown(_ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Menu("Ordenar por") {
                Button("Nombre · A–Z") { sortOrder = [KeyPathComparator(\.name)] }
                Button("Tokens · mayor a menor") { sortOrder = [KeyPathComparator(\.tokens, order: .reverse)] }
                Button("Coste · mayor a menor") { sortOrder = [KeyPathComparator(\.cost, order: .reverse)] }
                Button("Turnos · mayor a menor") { sortOrder = [KeyPathComparator(\.turns, order: .reverse)] }
            }
            .fixedSize().padding(.bottom, 8)
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(row.name).fontWeight(.medium).lineLimit(2).help(row.name)
                            Spacer(minLength: 0)
                            Text(Self.compact(row.tokens)).monospacedDigit().fixedSize()
                        }
                        HStack {
                            Text(row.hasReportedCost ? row.cost.formatted(.currency(code: "USD")) : "Coste no informado")
                            Spacer()
                            Text("Turnos: \(row.turns.formatted())")
                        }
                        .foregroundStyle(JackPalette.muted)
                    }
                    .font(.system(size: 14)).padding(.vertical, 16)
                    .accessibilityElement(children: .combine)
                    Divider()
                }
            }
        }
    }

    private var groupingPicker: some View {
        Picker("Agrupar por", selection: $grouping) {
            ForEach(Grouping.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 230)
    }

    private func daily(_ records: [UsageRecord]) -> some View {
        let calendar = Calendar.current
        let days = UsageStats.byDay(records)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let start = period.since ?? days.first?.day ?? end
        return Chart(days, id: \.day) { day in
            BarMark(x: .value("Día", day.day, unit: .day), y: .value("Tokens de entrada", day.totals.fresh))
                .foregroundStyle(JackPalette.accent.opacity(0.4))
                .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted) + ", entrada")
                .accessibilityValue(day.totals.fresh.formatted())
            BarMark(x: .value("Día", day.day, unit: .day), y: .value("Tokens de salida", day.totals.output))
                .foregroundStyle(JackPalette.accent)
                .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted) + ", salida")
                .accessibilityValue(day.totals.output.formatted())
        }
        .chartXScale(domain: start...end)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) {
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                    .foregroundStyle(JackPalette.hairline)
                AxisValueLabel { if let n = value.as(Int.self) { Text(Self.compact(n)) } }
            }
        }
        .frame(height: 220)
    }

    private static func compact(_ n: Int) -> String { n.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }
}
