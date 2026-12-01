import Foundation

/// Uso de un agente en un momento dado: la unidad que suma Analytics. Los tokens van como los da cada agente:
/// `input` y `cached` no se solapan en Claude pero sí en Codex, así que el total de tokens es solo entrada + salida.
public struct UsageRecord: Codable, Equatable, Sendable {
    public var date: Date
    public var provider: ChatProvider
    public var model: String
    public var conversationID: UUID
    public var input: Int
    public var output: Int
    public var cached: Int
    public var reasoning: Int
    public var costUSD: Double?
    public init(date: Date = Date(), provider: ChatProvider, model: String, conversationID: UUID, usage: ChatTokenUsage) {
        self.date = date; self.provider = provider; self.model = model; self.conversationID = conversationID
        input = usage.input; output = usage.output; cached = usage.cached; reasoning = usage.reasoning; costUSD = usage.costUSD
    }
    public var tokens: Int { input + output }
}

/// Convierte cada lectura de tokens en lo gastado desde la anterior.
public enum UsageDelta {
    /// Codex, OpenCode y Stellar informan de totales acumulados; Claude y Antigravity informan de cada turno por separado.
    static func reportsRunningTotal(_ provider: ChatProvider) -> Bool { provider == .codex || provider == .opencode || provider == .stellar }

    /// Lo gastado entre `previous` y `current`, o nil si no hay nada nuevo.
    /// shortcut: si un mensaje nuevo de OpenCode llega con todas las cifras >= las del anterior se resta de más y se pierde ese gasto, reconocer el id de mensaje si importa.
    public static func between(_ previous: ChatTokenUsage?, _ current: ChatTokenUsage, provider: ChatProvider) -> ChatTokenUsage? {
        var spent = current
        if reportsRunningTotal(provider), let previous,
           current.input >= previous.input, current.output >= previous.output, current.cached >= previous.cached, current.reasoning >= previous.reasoning {
            spent = ChatTokenUsage(input: current.input - previous.input, output: current.output - previous.output,
                                   cached: current.cached - previous.cached, reasoning: current.reasoning - previous.reasoning,
                                   costUSD: current.costUSD.map { max(0, $0 - (previous.costUSD ?? 0)) })
        }
        let nothing = spent.input == 0 && spent.output == 0 && spent.cached == 0 && spent.reasoning == 0 && (spent.costUSD ?? 0) == 0
        return nothing ? nil : spent
    }
}

/// Registro de solo añadir, una línea JSON por entrada. Las líneas ilegibles se saltan para que un fallo no pierda el resto.
public final class UsageLedger: @unchecked Sendable {
    public let url: URL
    private let queue = DispatchQueue(label: "dev.jack.usage.ledger", qos: .utility)
    public init(url: URL) { self.url = url }

    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    public func append(_ record: UsageRecord) {
        queue.async { [url] in
            guard var line = try? Self.encoder.encode(record) else { return }
            line.append(0x0A)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        }
    }

    /// Espera a las escrituras pendientes y lee todo el registro, de la más antigua a la más reciente.
    public func load() -> [UsageRecord] {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return [] }
            return data.split(separator: 0x0A).compactMap { try? Self.decoder.decode(UsageRecord.self, from: Data($0)) }
        }
    }
}

public struct UsageTotals: Equatable, Sendable {
    public var input = 0, output = 0, cached = 0, reasoning = 0, turns = 0
    public var costUSD = 0.0
    public var tokens: Int { input + output }
    public init() {}
}

public enum UsageStats {
    /// Suma los registros; `since` incluye el instante dado y `until` lo excluye.
    public static func totals(_ records: [UsageRecord], since: Date? = nil, until: Date? = nil) -> UsageTotals {
        var total = UsageTotals()
        for record in records where record.date >= (since ?? .distantPast) && record.date < (until ?? .distantFuture) {
            total.input += record.input; total.output += record.output; total.cached += record.cached; total.reasoning += record.reasoning
            total.costUSD += record.costUSD ?? 0; total.turns += 1
        }
        return total
    }

    /// Totales por agente, por modelo o por lo que devuelva `key`.
    public static func grouped<Key: Hashable>(_ records: [UsageRecord], by key: (UsageRecord) -> Key) -> [Key: UsageTotals] {
        Dictionary(grouping: records, by: key).mapValues { totals($0) }
    }

    /// Totales por día natural, del más antiguo al más reciente; los días sin uso no aparecen.
    public static func byDay(_ records: [UsageRecord], calendar: Calendar = .current) -> [(day: Date, totals: UsageTotals)] {
        Dictionary(grouping: records) { calendar.startOfDay(for: $0.date) }
            .map { (day: $0.key, totals: totals($0.value)) }
            .sorted { $0.day < $1.day }
    }
}
