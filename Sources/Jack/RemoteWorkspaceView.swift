import JackCore
import SwiftUI

/// Normal only: a machine reached over SSH as a workspace of its own. New agents start there, its chats
/// are listed, and the Claude Code sessions already on it can be brought in and continued.
struct RemoteWorkspaceView: View {
    @ObservedObject var store: ChatStore
    let onStart: (NewAgentRequest) -> Void
    @State private var destination = LastRemote.destination
    @State private var remotePath = LastRemote.path
    @State private var message = ""
    @State private var sessions: [ClaudeSessionSummary]?
    @State private var failure: String?
    @State private var info: String?
    @State private var reload = 0

    private var machine: ChatRemoteEndpoint? { remoteEndpoint(enabled: true, destination: destination, remotePath: remotePath) }
    private var cleanDestination: String { destination.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var chats: [ChatConversation] {
        store.conversations.filter { $0.remote?.destination == cleanDestination }.sorted { $0.updatedAt > $1.updatedAt }
    }
    /// Sessions on the machine that Jack does not have yet.
    private var available: [ClaudeSessionSummary] {
        let known = Set(store.conversations.compactMap { $0.provider == .claude ? $0.sessionID : nil })
        return (sessions ?? []).filter { !known.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SSH").font(.system(size: 22, weight: .semibold))
                    Text(info ?? "Trabaja en otra máquina con su potencia: los agentes, su terminal y sus proyectos corren allí.")
                        .font(.system(size: 12)).foregroundStyle(JackPalette.muted)
                }
                RemoteEndpointForm(destination: $destination, remotePath: $remotePath)
                composer
                if !chats.isEmpty { chatsSection }
                sessionsSection
            }
            .padding(24).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(JackPalette.canvas)
        // Reads the machine 1 s after the destination stops changing; the form checks the connection itself.
        .task(id: "\(cleanDestination)#\(reload)") {
            sessions = nil; failure = nil; info = nil
            guard machine != nil, cleanDestination.contains("@") || cleanDestination.contains(".") else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            async let power = SSHTransport.machineInfo(destination: cleanDestination, sshPort: nil)
            do {
                sessions = try await ClaudeSessions.listRemote(destination: cleanDestination, sshPort: nil, limit: 100)
            } catch { failure = error.localizedDescription }
            info = await power.map { "\(cleanDestination) · \($0)" }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(remotePath == "~" ? "¿Qué hacemos en \(cleanDestination)?" : "¿Qué hacemos en el proyecto? Jack lo busca en \(cleanDestination)", text: $message, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...6)
                .onSubmit(start)
            Button(action: start) { ComposerSendIcon(enabled: canStart) }
                .buttonStyle(.jackPress(radius: 12)).disabled(!canStart)
                .help("Empezar en esa máquina").accessibilityLabel("Empezar en esa máquina")
        }
        .padding(12)
        .background(JackPalette.panel, in: RoundedRectangle(cornerRadius: JackPalette.radius(12)))
    }

    private var canStart: Bool { machine != nil && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func start() {
        guard canStart, let machine else { return }
        LastRemote.destination = machine.destination
        LastRemote.path = machine.remotePath ?? ""
        onStart(NewAgentRequest(provider: .claude, model: "", effort: store.defaultEffort(for: .claude),
                                firstMessage: message.trimmingCharacters(in: .whitespacesAndNewlines), remote: machine))
        message = ""
    }

    private var chatsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Chats en esta máquina")
            ForEach(chats) { chat in
                row(title: chat.title, subtitle: chat.projectPath, date: chat.updatedAt, action: "Abrir") { store.select(chat.id) }
            }
        }
    }

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionTitle("Sesiones de Claude Code en el servidor")
                Spacer()
                Button("Importar todas (\(available.count))") { importSessions(available) }
                    .font(.system(size: 11)).buttonStyle(.link).disabled(available.isEmpty)
                Button("Actualizar", systemImage: "arrow.clockwise") { reload += 1 }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(JackPalette.muted)
            }
            if let failure {
                Text(failure).font(.system(size: 12)).foregroundStyle(JackPalette.amber)
            } else if sessions == nil {
                if machine != nil { ProgressView().controlSize(.small) }
                else { Text("Escribe el destino de la máquina.").font(.system(size: 12)).foregroundStyle(JackPalette.muted) }
            } else if available.isEmpty {
                Text("No hay sesiones nuevas.").font(.system(size: 12)).foregroundStyle(JackPalette.muted)
            }
            ForEach(available.prefix(60)) { session in
                row(title: session.title, subtitle: session.projectPath, date: session.updatedAt, action: "Continuar") {
                    importSessions([session])
                    if let id = store.conversations.first(where: { $0.sessionID == session.id })?.id { store.select(id) }
                }
            }
        }
    }

    private func importSessions(_ list: [ClaudeSessionSummary]) {
        guard let machine else { return }
        store.importClaudeSessions(list, remote: machine)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(JackPalette.muted)
    }

    private func row(title: String, subtitle: String, date: Date, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(subtitle).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(JackPalette.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(date, style: .relative).font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            Button(action, action: perform).font(.system(size: 11)).buttonStyle(.link)
        }
        .padding(.vertical, 5).padding(.horizontal, 10)
        .background(JackPalette.panel, in: RoundedRectangle(cornerRadius: JackPalette.radius(8)))
    }
}
