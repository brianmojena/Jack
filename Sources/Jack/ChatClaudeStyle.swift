import JackCore
import SwiftUI

/// Normal only: the "Claude" look of the conversation. Prose in the system font at a larger size with open spacing, inline code
/// in a soft pill, and the agent's tool calls and reasoning folded into one quiet summary line that opens on click.
enum ClaudeStyle {
    static let value = "claude"
    /// This look has its own size, apart from the usual one, so a size enlarged for the other look does not carry over.
    static let sizeKey = "transcriptClaudeSize"
    static let defaultSize: Double = 15
    static let sizeRange: ClosedRange<Double> = 12...22
    /// Space added between letters: the system font sits tighter than Claude's.
    static let trackingKey = "transcriptClaudeTracking"
    static let defaultTracking: Double = 0.3
    static let trackingRange: ClosedRange<Double> = 0...1
    static let paragraphGap: CGFloat = 12
    static let lineGap: CGFloat = 3.5
    static let horizontalPadding: CGFloat = 34
    /// More air between turns than in the usual look.
    static func turnSpacing(_ previous: String, _ current: String) -> CGFloat {
        if previous == "user" || current == "user" { return 46 }
        return 14
    }
}

/// One run of consecutive tool calls and reasoning, shown as "Ejecutó 7 comandos, leyó 3 archivos ›".
struct ToolGroupRow: View {
    let messages: [ChatMessage]
    let projectPath: String
    let isStreaming: Bool
    let fontSize: CGFloat
    var tracking: CGFloat = 0
    @State private var expanded = false

    private var tools: [ChatMessage] { messages.filter { $0.role == "tool" } }
    private func isRunning(_ message: ChatMessage) -> Bool { ["running", "inProgress", "pending", "background"].contains(message.status) }
    private var running: Bool { isStreaming && (tools.contains(where: isRunning) || tools.isEmpty) }

    private var summary: String {
        if running {
            if let current = tools.last(where: isRunning) {
                let tool = ToolPresentation(message: current, projectPath: projectPath)
                return ([tool.verb(running: true), tool.subject].filter { !$0.isEmpty }).joined(separator: " ")
            }
            return "Pensando…"
        }
        guard !tools.isEmpty else { return "Pensó" }
        return Self.summary(of: tools.map { ToolPresentation(message: $0, projectPath: projectPath) },
                            failed: tools.filter { $0.status == "failed" }.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if running { ProgressView().controlSize(.mini) }
                    Text(summary).tracking(tracking).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.system(size: fontSize - 6, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.system(size: fontSize))
                .foregroundStyle(JackPalette.muted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(messages) { message in
                        if message.role == "tool" {
                            ToolActivityRow(message: message, projectPath: projectPath, design: .default)
                        } else if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(message.text.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.system(size: fontSize - 1.5)).lineSpacing(3)
                                .foregroundStyle(JackPalette.muted)
                                .textSelection(.enabled)
                                .padding(.leading, 10)
                                .overlay(alignment: .leading) { Rectangle().fill(JackPalette.hairline).frame(width: 2) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Ejecutó 7 comandos, leyó 3 archivos, editó un archivo", in the order each kind first appeared.
    static func summary(of tools: [ToolPresentation], failed: Int) -> String {
        var order: [ToolPresentation.Kind] = []
        var counts: [ToolPresentation.Kind: Int] = [:]
        for tool in tools {
            if counts[tool.kind] == nil { order.append(tool.kind) }
            counts[tool.kind, default: 0] += 1
        }
        var parts = order.map { phrase($0, counts[$0] ?? 0) }
        if failed > 0 { parts.append(failed == 1 ? "1 falló" : "\(failed) fallaron") }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func phrase(_ kind: ToolPresentation.Kind, _ n: Int) -> String {
        switch kind {
        case .command: n == 1 ? "ejecutó un comando" : "ejecutó \(n) comandos"
        case .read: n == 1 ? "leyó un archivo" : "leyó \(n) archivos"
        case .edit: n == 1 ? "editó un archivo" : "editó \(n) archivos"
        case .search: n == 1 ? "buscó una vez" : "buscó \(n) veces"
        case .web: n == 1 ? "consultó la web" : "consultó la web \(n) veces"
        case .agent, .delegate: n == 1 ? "delegó una tarea" : "delegó \(n) tareas"
        case .todo: "actualizó las tareas"
        case .question: n == 1 ? "hizo una pregunta" : "hizo \(n) preguntas"
        case .plan: "presentó un plan"
        case .mcp, .other: n == 1 ? "usó una herramienta" : "usó \(n) herramientas"
        }
    }
}
