import AppKit
import JackCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: ChatStore
    let updateChecker: UpdateChecker

    var body: some View {
        TabView {
            GeneralSettings(store: store, updateChecker: updateChecker)
                .tabItem { Label("General", systemImage: "gearshape") }
            AgentExecutablesSettings(store: store)
                .tabItem { Label("Agentes", systemImage: "terminal") }
            ShortcutsSettings()
                .tabItem { Label("Atajos", systemImage: "keyboard") }
            if !store.lightModeEnabled {
                CustomizationSettingsView(center: store.customization)
                    .tabItem { Label("Personalización", systemImage: "paintpalette") }
            }
        }
        .frame(width: store.lightModeEnabled ? 520 : 720)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var store: ChatStore
    let updateChecker: UpdateChecker
    @AppStorage("collapsedSpaces") private var collapsedSpaces = ""
    @AppStorage("delegationEnabled") private var delegationEnabled = true
    @AppStorage("imageGenerationEnabled") private var imageGenerationEnabled = true
    @AppStorage("transcriptMonospaced") private var transcriptMonospaced = false
    @AppStorage(TranscriptFont.key) private var transcriptFontSize = TranscriptFont.defaultSize
    @AppStorage(TranscriptFont.styleKey) private var transcriptStyle = ""
    @AppStorage(ClaudeStyle.sizeKey) private var claudeSize = ClaudeStyle.defaultSize
    @AppStorage(ClaudeStyle.trackingKey) private var claudeTracking = ClaudeStyle.defaultTracking
    @AppStorage(InterfaceStyle.key) private var interfaceStyle = InterfaceStyle.basic
    @AppStorage(SimulatorSession.lightModeKey) private var simulatorLightMode = true
    @AppStorage(SimulatorSession.idleMinutesKey) private var simulatorIdleMinutes = 10
    @AppStorage(SimulatorSession.shutdownOnQuitKey) private var simulatorShutdownOnQuit = true
    @State private var importingClaude = false

    var body: some View {
        Form {
            Section {
                Picker("Agentes en paralelo", selection: Binding(get: { store.maxConcurrent }, set: store.setConcurrency)) {
                    ForEach([1, 2, 3, 4, 6, 8], id: \.self) { Text("\($0)").tag($0) }
                    Divider()
                    Text("Sin límite").tag(0)
                    if ![0, 1, 2, 3, 4, 6, 8].contains(store.maxConcurrent) {
                        Text("\(store.maxConcurrent)").tag(store.maxConcurrent)
                    }
                }
            } footer: {
                Text("Los mensajes que superen el límite esperan en cola. En un MacBook Air, 2–4 agentes a la vez mantienen el equipo fresco y fluido.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            Section {
                Toggle("Los agentes pueden delegar en otros agentes", isOn: $delegationEnabled)
            } header: {
                Text("Delegación")
            } footer: {
                Text("Codex, Claude Code y OpenCode reciben herramientas para crear otros agentes, enviarles tareas y esperar sus resultados. Los sub-agentes no pueden delegar a su vez. Los sub-agentes aparecen bajo su agente en la barra lateral y te piden permisos a ti. Se aplica al próximo mensaje.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            Section {
                Toggle("Los agentes pueden crear imágenes", isOn: $imageGenerationEnabled)
                    .disabled(!store.imageGenerationSupported)
            } header: {
                Text("Image Playground")
            } footer: {
                Text(store.imageGenerationSupported
                     ? "Cuando un agente necesita una imagen, escribe un prompt y Jack abre Image Playground en su chat, con estilo realista por defecto. Tú eliges el resultado y se guarda en el proyecto. Se aplica al próximo mensaje."
                     : "Image Playground no está disponible en este Mac: activa Apple Intelligence en Ajustes del Sistema.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            if !store.lightModeEnabled { VoiceCredentialSettings() }
            if !store.lightModeEnabled { JackRemoteSettings(store: store) }
            if !store.lightModeEnabled { UpdateSettings(checker: updateChecker) }
            Section {
                Toggle("Modo ligero", isOn: $simulatorLightMode)
                Picker("Apagar si no lo miras durante", selection: $simulatorIdleMinutes) {
                    Text("5 minutos").tag(5)
                    Text("10 minutos").tag(10)
                    Text("30 minutos").tag(30)
                    Divider()
                    Text("Nunca").tag(0)
                }
                Toggle("Apagarlo al salir de Jack", isOn: $simulatorShutdownOnQuit)
            } header: {
                Text("Simulador de iOS")
            } footer: {
                Text("El modo ligero desactiva en el simulador Siri, Apple Intelligence, Spotlight, sugerencias, Mail, News y Tiempo de uso: unos 350 MB y 40 procesos menos. Se aplica la próxima vez que Jack lo encienda. Jack solo apaga los simuladores que encendió él y nunca mientras Xcode compila o pasa tests.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            Section {
                Picker("Interfaz", selection: Binding(get: { store.lightModeEnabled && !interfaceStyle.availableInLight ? .basic : interfaceStyle }, set: { interfaceStyle = $0 })) {
                    ForEach(InterfaceStyle.allCases.filter { !store.lightModeEnabled || $0.availableInLight }) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if !store.lightModeEnabled {
                    Picker("Estilo de la conversación", selection: $transcriptStyle) {
                        Text("Jack").tag("")
                        Text("Claude").tag(ClaudeStyle.value)
                    }
                    .pickerStyle(.segmented)
                }
                Toggle("Conversación con letra monoespaciada", isOn: $transcriptMonospaced)
                    .disabled(!store.lightModeEnabled && transcriptStyle == ClaudeStyle.value)
                if !store.lightModeEnabled, transcriptStyle == ClaudeStyle.value {
                    LabeledContent("Tamaño de la letra (estilo Claude)") {
                        HStack {
                            Stepper(value: $claudeSize, in: ClaudeStyle.sizeRange, step: 0.5) {
                                Text(String(format: "%.1f pt", claudeSize)).monospacedDigit()
                            }
                            Button("Restablecer") { claudeSize = ClaudeStyle.defaultSize }
                                .disabled(claudeSize == ClaudeStyle.defaultSize)
                        }
                    }
                    LabeledContent("Separación entre letras") {
                        HStack {
                            Slider(value: $claudeTracking, in: ClaudeStyle.trackingRange, step: 0.05).frame(width: 140)
                            Text(String(format: "%.2f pt", claudeTracking)).monospacedDigit()
                            Button("Restablecer") { claudeTracking = ClaudeStyle.defaultTracking }
                                .disabled(claudeTracking == ClaudeStyle.defaultTracking)
                        }
                    }
                } else if !store.lightModeEnabled {
                    LabeledContent("Tamaño de la letra") {
                        HStack {
                            Stepper(value: $transcriptFontSize, in: TranscriptFont.range, step: 1) {
                                Text("\(Int(transcriptFontSize)) pt").monospacedDigit()
                            }
                            Button("Restablecer") { transcriptFontSize = TranscriptFont.defaultSize }
                                .disabled(transcriptFontSize == TranscriptFont.defaultSize)
                        }
                    }
                }
            } header: {
                Text("Apariencia")
            } footer: {
                Text("Basic es la interfaz densa de siempre. Ice usa la estructura nativa de macOS con Liquid Glass: barra lateral flotante, barra de herramientas del sistema y el editor flotando sobre la conversación." + (store.lightModeEnabled ? "" : " Terminal organiza Claude Code y shells nativos por proyecto, con pestañas y paneles divididos. Oficina 2D recupera el estudio animado con agentes, paseos y detalles interactivos. Oficina 3D muestra a tus agentes como personajes en una oficina: pulsa un personaje o un escritorio para ponerlo a trabajar, ver lo que hace y escribirle. CodeOS convierte Jack en una consola a pantalla completa: tus proyectos como juegos, perfiles para compartir la cuenta de Claude y el chat de cada proyecto en Ice."))
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            Section {
                LabeledContent("Chats de la terminal y de la app de Claude") {
                    Button("Importar…") { importingClaude = true }
                }
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Trae tus chats recientes de Claude Code para seguirlos en Jack. Los que ya están en Jack no se duplican.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            Section("Barra lateral") {
                LabeledContent("Spaces plegados") {
                    HStack {
                        let count = collapsedSpaces.split(separator: "\n").count
                        Text(count == 0 ? "Ninguno" : "\(count)").foregroundStyle(JackPalette.muted)
                        Button("Desplegar todos") { collapsedSpaces = "" }.disabled(count == 0)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
        .sheet(isPresented: $importingClaude) { claudeImportSheet }
    }
}

private struct VoiceCredentialSettings: View {
    @State private var apiKey = ""
    @State private var status: String?
    @State private var failed = false

    var body: some View {
        Section {
            SecureField("API key de Groq", text: $apiKey)
            HStack {
                Button("Guardar") { save() }
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Borrar guardada", role: .destructive) { remove() }
                if let status {
                    Text(status).font(.system(size: 11))
                        .foregroundStyle(failed ? JackPalette.amber : JackPalette.muted)
                }
            }
        } header: {
            Text("Dictado por voz")
        } footer: {
            Text("La clave se guarda en el llavero de este usuario y no se muestra al abrir Ajustes. También puedes definir GROQ_API_KEY en el entorno.")
                .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
        }
    }

    private func save() {
        do {
            try VoiceConfig.saveAPIKey(apiKey)
            apiKey = ""
            failed = false
            status = "Clave guardada."
        } catch {
            failed = true
            status = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try VoiceConfig.deleteAPIKey()
            apiKey = ""
            failed = false
            status = "Clave guardada borrada."
        } catch {
            failed = true
            status = error.localizedDescription
        }
    }
}

private extension GeneralSettings {
    var claudeImportSheet: some View {
        ClaudeImportSheet(imported: Set(store.conversations.compactMap { $0.provider == .claude ? $0.sessionID : nil })) { sessions in
            store.importClaudeSessions(sessions)
            importingClaude = false
        } onCancel: { importingClaude = false }
    }
}

/// Normal mode only: lets Pixel on the iPhone drive Jack's agents.
private struct JackRemoteSettings: View {
    let store: ChatStore
    @ObservedObject private var server: JackRemoteServer
    @AppStorage("jackRemoteEnabled") private var enabled = false
    @State private var copied = false

    init(store: ChatStore) {
        self.store = store
        _server = ObservedObject(wrappedValue: store.remote)
    }

    var body: some View {
        Section {
            Toggle("Controlar Jack desde Pixel", isOn: $enabled)
                .onChange(of: enabled) { _, value in store.applyRemote(enabled: value) }
            if enabled {
                LabeledContent("Estado") { Text(statusText).foregroundStyle(statusColor) }
                LabeledContent("Código de vinculación") {
                    Text(server.pairingCode).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                HStack {
                    Button(copied ? "Copiado" : "Copiar código") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(server.pairingCode, forType: .string)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    Button("Generar otro código") { server.regenerateCode() }
                }
            }
        } header: {
            Text("Jack Remote")
        } footer: {
            Text("Pixel en tu iPhone ve tus agentes, lee lo que hacen, les escribe y responde a sus permisos. Funciona en tu red local o por Tailscale mientras Jack está abierto. Quien tenga el código puede hacer que tus agentes ejecuten comandos en este Mac: no lo compartas. Generar otro código desvincula todos los dispositivos. No está disponible en el modo ligero.")
                .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
        }
        .onAppear { if enabled { store.applyRemote(enabled: true) } }
    }

    private var statusText: String {
        switch server.status {
        case .off: "Apagado"
        case .starting: "Iniciando…"
        case .ready: server.clientCount == 0 ? "Esperando a Pixel" : server.clientCount == 1 ? "1 dispositivo conectado" : "\(server.clientCount) dispositivos conectados"
        case .failed(let message): "Error: \(message)"
        }
    }

    private var statusColor: Color {
        if case .failed = server.status { return .red }
        return JackPalette.muted
    }
}

private struct AgentExecutablesSettings: View {
    @ObservedObject var store: ChatStore
    @AppStorage("providerExecutablePath.codex") private var codexPath = ""
    @AppStorage("providerExecutablePath.claude") private var claudePath = ""
    @AppStorage("providerExecutablePath.opencode") private var opencodePath = ""
    @AppStorage("providerExecutablePath.antigravity") private var antigravityPath = ""
    @AppStorage("providerExecutablePath.qoder") private var qoderPath = ""
    @AppStorage(ChatDriverFactory.claudeKeepAliveKey) private var claudeKeepAlive = 5
    @AppStorage(StellarServer.contextLengthKey) private var stellarContext = StellarServer.defaultContextLength
    @AppStorage(StellarServer.customServerURLKey) private var stellarServer = ""
    @AppStorage(StellarServer.apiURLKey) private var apiURL = ""
    @AppStorage(StellarServer.apiModelKey) private var apiModel = ""
    @AppStorage(StellarServer.apiContextKey) private var apiContext = StellarServer.defaultAPIContextLength
    @State private var apiKey = ""
    @State private var apiStatus = ""
    @State private var apiLoading = false

    var body: some View {
        Form {
            Section {
                Picker("Contexto máximo", selection: $stellarContext) {
                    Text("8 K tokens").tag(8_192)
                    Text("16 K tokens").tag(16_384)
                    Text("32 K tokens").tag(32_768)
                    Text("64 K tokens").tag(65_536)
                }
                TextField("Otro servidor compatible con OpenAI", text: $stellarServer, prompt: Text("http://127.0.0.1:8000"))
                if !stellarServer.isEmpty, URL(string: stellarServer).map(StellarServer.isLocal) != true {
                    Text("Solo se admiten direcciones locales o de tu red privada.").font(.system(size: 11)).foregroundStyle(JackPalette.amber)
                }
            } header: {
                HStack(spacing: 6) { Text("Stellar Code"); BetaBadge() }
            } footer: {
                Text(store.lightModeEnabled
                     ? "Stellar Code usa solo modelos locales: Ollama (11434, se inicia solo si está instalado), MLX (mlx_lm.server, 8080) y LM Studio (1234). Más contexto necesita más memoria."
                     : "Stellar usa Ollama (11434, se inicia solo si está instalado), MLX (8080) y LM Studio (1234). Puedes vincular un modelo de Ollama Cloud mediante tu sesión local de Ollama; la conversación y los archivos leídos se enviarán al servicio de nube y pueden consumir cuota de tu cuenta. Más contexto necesita más memoria.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            if !store.lightModeEnabled {
                Section {
                    TextField("URL base", text: $apiURL, prompt: Text("https://api.ejemplo.com/v1"))
                    TextField("Modelo (opcional)", text: $apiModel, prompt: Text("Solo si la API no da su lista"))
                    TextField("Contexto si la API no lo indica", value: $apiContext, format: .number)
                    SecureField("Clave de API", text: $apiKey)
                        .onAppear { apiKey = StellarAPIKeychain.key() ?? "" }
                        .onChange(of: apiKey) { _, value in StellarAPIKeychain.setKey(value) }
                    Button(apiLoading ? "Buscando…" : "Buscar modelos") {
                        apiLoading = true
                        Task {
                            do {
                                let names = try await StellarModels.listRemoteAPIModels()
                                apiStatus = names.isEmpty ? "La API no devolvió modelos." : "Elígelos en el selector de modelo de Stellar: " + names.joined(separator: ", ")
                            } catch { apiStatus = error.localizedDescription }
                            await store.refreshLocalModels()
                            apiLoading = false
                        }
                    }
                    .disabled(apiLoading)
                    if !apiStatus.isEmpty { Text(apiStatus).font(.system(size: 11)).textSelection(.enabled) }
                } header: {
                    Text("Stellar Code · API remota")
                } footer: {
                    Text("Compatible con OpenAI y solo por HTTPS. La conversación y los archivos leídos se envían a ese servicio y pueden costar dinero. La clave se guarda en el Llavero.")
                        .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
                }
            }
            if !store.lightModeEnabled {
                LocalModelProfilesSection(store: store)
                ImageServerSection(store: store)
                RemoteBuildHostSection()
            }
            Section {
                ProviderExecutableRow(provider: .codex, path: $codexPath, allowsScan: !store.lightModeEnabled, allowsUpdate: !store.lightModeEnabled)
                ProviderExecutableRow(provider: .claude, path: $claudePath, allowsScan: !store.lightModeEnabled, allowsUpdate: !store.lightModeEnabled)
                ProviderExecutableRow(provider: .opencode, path: $opencodePath, allowsScan: !store.lightModeEnabled, allowsUpdate: !store.lightModeEnabled)
                if !store.lightModeEnabled {
                    ProviderExecutableRow(provider: .antigravity, path: $antigravityPath, allowsScan: true, allowsUpdate: true)
                    ProviderExecutableRow(provider: .qoder, path: $qoderPath, allowsScan: true, allowsUpdate: true)
                }
            } header: {
                Text("Ejecutables")
            } footer: {
                Text("Jack busca cada agente en tu PATH. Elige una ruta solo si está instalado en otro sitio; no cambia la configuración global del agente. En modo Normal, «Actualizar» usa el método con el que lo instalaste (Homebrew, npm o su propio actualizador) y no se ejecuta sin que lo pidas.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
            Section {
                Picker("Mantener abierto tras responder", selection: $claudeKeepAlive) {
                    Text("1 minuto").tag(1)
                    Text("5 minutos").tag(5)
                    Text("15 minutos").tag(15)
                    Text("30 minutos").tag(30)
                    Divider()
                    Text("Cerrar al responder").tag(0)
                }
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Abierto, el siguiente mensaje empieza al instante, puedes escribirle mientras trabaja y sus subagentes en segundo plano siguen hasta avisarte. Cada sesión abierta ocupa unos 350 MB; nunca se cierra mientras tiene tareas en segundo plano.")
                    .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
    }
}

private struct ProviderExecutableRow: View {
    let provider: ChatProvider
    @Binding var path: String
    let allowsScan: Bool
    /// Normal mode only: Light never shows an update button nor reads versions.
    let allowsUpdate: Bool
    @State private var isScanning = false
    @State private var version: String?
    @State private var isUpdating = false
    @State private var updateNote: (text: String, failed: Bool)?
    @State private var didScan = false
    @State private var scannedPath: String?

    private var resolved: String? {
        ExecutableResolver.resolve(provider.executableName, override: path.isEmpty ? nil : path)
    }

    var body: some View {
        let resolved = self.resolved
        HStack(alignment: .center, spacing: 10) {
            providerGlyph(provider, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(provider.title).font(.system(size: 13, weight: .semibold))
                    if !path.isEmpty {
                        Text(path == scannedPath ? "Detectado" : "Personalizado").font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(JackPalette.panelStrong, in: Capsule())
                            .foregroundStyle(JackPalette.muted)
                    }
                }
                if let resolved {
                    Label((resolved as NSString).abbreviatingWithTildeInPath, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(JackPalette.muted)
                        .labelStyle(StatusLabelStyle(color: JackPalette.green))
                        .lineLimit(1).truncationMode(.middle)
                        .help(resolved)
                } else {
                    Label(didScan ? "No encontrado tras escanear" : "No encontrado", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(JackPalette.amber)
                }
                if let updateNote {
                    Text(updateNote.text).font(.system(size: 11)).lineLimit(3)
                        .foregroundStyle(updateNote.failed ? JackPalette.red : JackPalette.muted)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            if allowsUpdate, resolved != nil {
                if let version { Text(version).font(.system(size: 11, design: .monospaced)).foregroundStyle(JackPalette.muted) }
                Button(action: update) {
                    if isUpdating {
                        ProgressView().controlSize(.small).frame(width: 74)
                    } else {
                        Label("Actualizar", systemImage: "arrow.down.circle")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isUpdating || !AgentUpdater.canUpdate(provider, override: path.isEmpty ? nil : path))
                .help("Actualiza \(provider.title) con el mismo método con el que lo instalaste")
            }
            if !path.isEmpty {
                Button("Restablecer") { path = ""; scannedPath = nil; didScan = false }.buttonStyle(.borderless)
            }
            if allowsScan {
                Button(action: scan) {
                    if isScanning {
                        ProgressView().controlSize(.small).frame(width: 58)
                    } else {
                        Label("Escanear", systemImage: "magnifyingglass")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isScanning)
                .help("Buscar de nuevo en el PATH del shell y en las rutas locales habituales")
            }
            Button("Elegir…", action: choose)
        }
        .padding(.vertical, 3)
        .task(id: resolved) {
            guard allowsUpdate, resolved != nil else { return }
            version = await AgentUpdater.installedVersion(of: provider, override: path.isEmpty ? nil : path)
        }
    }

    private func update() {
        guard !isUpdating else { return }
        isUpdating = true
        updateNote = nil
        let override = path.isEmpty ? nil : path
        Task {
            do {
                let result = try await AgentUpdater.update(provider, override: override)
                version = result.after
                updateNote = result.changed
                    ? ("Actualizado de \(result.before ?? "?") a \(result.after ?? "?").", false)
                    : ("Ya estaba en la última versión.", false)
            } catch {
                updateNote = (error.localizedDescription, true)
            }
            isUpdating = false
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Seleccionar ejecutable de \(provider.title)"
        panel.prompt = "Seleccionar"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path
        scannedPath = nil
        didScan = false
    }

    private func scan() {
        guard !isScanning else { return }
        isScanning = true
        didScan = false
        let command = provider.executableName
        let currentPath = path.isEmpty ? nil : path
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ExecutableResolver.scan(command, override: currentPath)
            }.value
            didScan = true
            scannedPath = result
            if let result { path = result }
            isScanning = false
        }
    }
}

private struct StatusLabelStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}

private struct ShortcutsSettings: View {
    private let shortcuts: [(String, String)] = [
        ("Nuevo agente", "⌘N"),
        ("Agente anterior / siguiente", "⌥⌘↑  ⌥⌘↓"),
        ("Ir al agente 1–9 de la barra", "⌘1 … ⌘9"),
        ("Escribir mensaje", "⌘L"),
        ("Enviar · nueva línea", "↩  ⇧↩"),
        ("Interrumpir y enviar", "⌘↩"),
        ("Preguntar al margen sin interrumpir (como /btw) · cerrar", "⌥↩  ⎋"),
        ("Detener agente (devuelve los mensajes en espera)", "⌘."),
        ("Cambiar modo de Claude Code", "⇧⇥"),
        ("Mensajes enviados anteriores", "↑ ↓"),
        ("Usar la sugerencia", "⇥"),
        ("Permitir · rechazar permiso", "⌘↩  ⎋"),
        ("Permitir siempre", "⌥⌘↩"),
        ("Marcar como no leído", "⇧⌘U"),
        ("Buscar agentes", "⌘F"),
        ("Cerrar pestaña del agente", "⌘W"),
        ("Mostrar u ocultar barra lateral", "⌃⌘S"),
        ("Terminal · navegador · archivos", "⌃`  ⇧⌘B  ⇧⌘E"),
    ]

    var body: some View {
        Form {
            Section("Teclado") {
                ForEach(shortcuts, id: \.0) { title, keys in
                    LabeledContent(title) {
                        Text(keys).font(.system(size: 12, design: .rounded).weight(.medium)).foregroundStyle(JackPalette.secondaryText)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 400)
    }
}

struct ChatRenameSheet: View {
    @Binding var title: String
    let onSave: () -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Renombrar conversación").font(.system(size: 16, weight: .semibold))
            TextField("Título", text: $title)
                .textFieldStyle(.roundedBorder).focused($focused).onSubmit(onSave)
            HStack {
                Spacer()
                Button("Cancelar", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Guardar", action: onSave).buttonStyle(.borderedProminent).tint(JackPalette.accent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 370).background(JackPalette.canvas)
        .onAppear { focused = true }
    }
}

struct ChatConversationSettingsSheet: View {
    @ObservedObject var store: ChatStore
    let conversation: ChatConversation
    let onClose: () -> Void

    private var current: ChatConversation {
        store.conversations.first { $0.id == conversation.id } ?? conversation
    }
    private var busy: Bool {
        let status = store.statuses[conversation.id] ?? .idle
        return status == .running || status == .waiting || status == .queued
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Configuración de \(conversation.provider.title)").font(.system(size: 16, weight: .semibold))
            Text("MODELO · ESFUERZO · MODO")
                .font(.system(size: 9, weight: .bold)).tracking(0.7).foregroundStyle(JackPalette.muted)
            ChatModelPicker(allowsCloud: true, store: store, conversation: current, busy: busy)
                .font(.system(size: 12, weight: .medium))
            Text(busy ? "Detén el agente para cambiar sus opciones." : "Los cambios se guardan al seleccionarlos y se aplican al próximo mensaje.")
                .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
            HStack {
                Spacer()
                Button("Listo", action: onClose)
                    .buttonStyle(.borderedProminent).tint(JackPalette.accent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 510).background(JackPalette.canvas)
    }
}


/// Your own models for Claude Code: each one has a main URL, an optional alternate URL for the same server
/// (LAN and Tailscale, for example) and one API key shared by both. Normal mode only.
private struct LocalModelProfilesSection: View {
    @ObservedObject var store: ChatStore
    @State private var profiles = LocalModelProfile.load()
    @State private var keys: [String: String] = [:]
    @State private var status: [String: String] = [:]

    var body: some View {
        Section {
            ForEach($profiles) { $profile in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Nombre", text: $profile.name, prompt: Text("Mi modelo en el Mac Studio"))
                        Button(role: .destructive) { remove(profile) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                    TextField("Modelo", text: $profile.model, prompt: Text("Nombre exacto que usa el servidor"))
                    ForEach(profile.addresses.indices, id: \.self) { index in
                        HStack {
                            TextField(index == 0 ? "Dirección" : "Dirección \(index + 1)", text: $profile.addresses[index],
                                      prompt: Text(index == 0 ? "http://192.168.1.20:8000" : "https://mi-servidor.ejemplo.com"))
                            if profile.addresses.count > 1 {
                                Button { profile.addresses.remove(at: index) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                            }
                        }
                    }
                    Button("Añadir otra dirección del mismo servidor") { profile.addresses.append("") }.buttonStyle(.link)
                    SecureField("Clave de API (la misma para todas)", text: Binding(
                        get: { keys[profile.id] ?? LocalModelKeychain.key(for: profile.id) ?? "" },
                        set: { keys[profile.id] = $0; LocalModelKeychain.setKey($0, for: profile.id) }))
                    HStack {
                        Button("Probar") { test(profile) }
                        if let text = status[profile.id] { Text(text).font(.system(size: 11)).textSelection(.enabled) }
                    }
                }
                .padding(.vertical, 4)
            }
            Button("Añadir modelo local") { profiles.append(LocalModelProfile()) }
        } header: {
            HStack(spacing: 6) { Text("Claude Code · Modelos locales"); BetaBadge() }
        } footer: {
            Text("Aparecen en el selector de modelo de Claude Code junto a los de Anthropic; eliges uno por conversación. El servidor debe aceptar la API de Anthropic (oMLX la acepta). Un mismo servidor puede tener varias direcciones (red local, VPN, internet…): Jack prueba en orden hasta que una responde. La clave se guarda en el Llavero.")
                .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
        }
        .onChange(of: profiles) { _, list in LocalModelProfile.save(list) }
    }

    private func remove(_ profile: LocalModelProfile) {
        LocalModelKeychain.setKey("", for: profile.id)
        profiles.removeAll { $0.id == profile.id }
    }

    private func test(_ profile: LocalModelProfile) {
        status[profile.id] = "Probando…"
        Task {
            var results: [String] = []
            for url in profile.urls { results.append((await LocalModelEndpoint.reachable(url) ? "✓ " : "✗ ") + url) }
            status[profile.id] = results.isEmpty ? "Falta una URL válida." : results.joined(separator: "   ")
        }
    }
}


/// A Mac reached over SSH that only compiles Xcode projects. The agent gets its details and runs the commands itself. Normal mode only.
private struct RemoteBuildHostSection: View {
    @AppStorage(RemoteBuildHost.enabledKey) private var enabled = false
    @AppStorage(RemoteBuildHost.destinationKey) private var destination = ""
    @AppStorage(RemoteBuildHost.portKey) private var port = 0
    @AppStorage(RemoteBuildHost.folderKey) private var folder = ""
    @AppStorage(RemoteBuildHost.resultsKey) private var results = ""
    @State private var status = ""
    @State private var testing = false

    var body: some View {
        Section {
            Toggle("Compilar proyectos Xcode en otro Mac", isOn: $enabled)
            if enabled {
                TextField("Destino SSH", text: $destination, prompt: Text("usuario@mac-ultra.local o un alias de ~/.ssh/config"))
                TextField("Puerto SSH (0 = el predeterminado)", value: $port, format: .number)
                TextField("Carpeta de compilaciones en ese Mac", text: $folder, prompt: Text(RemoteBuildHost.defaultFolder))
                TextField("Carpeta local de resultados", text: $results, prompt: Text(RemoteBuildHost.defaultResults))
                HStack {
                    Button(testing ? "Probando…" : "Probar conexión") { test() }.disabled(testing || destination.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !status.isEmpty { Text(status).font(.system(size: 11)).textSelection(.enabled) }
                }
            }
        } header: {
            HStack(spacing: 6) { Text("Compilaciones por SSH"); BetaBadge() }
        } footer: {
            Text("Los agentes de Jack saben que ese Mac existe solo para compilar: ahí copian el proyecto, bajan las dependencias, compilan y traen de vuelta lo necesario. No compilan en este Mac ni desarrollan en el otro. La carpeta se conserva entre compilaciones, con sus dependencias y notas. Necesita acceso SSH con clave.")
                .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
        }
    }

    private func test() {
        testing = true; status = ""
        let target = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let sshPort = port > 0 ? port : nil
        Task {
            let output = await Task.detached { () -> String in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                process.arguments = SSHTransport.baseOptions + (sshPort.map { ["-p", String($0)] } ?? []) + [target, "xcodebuild -version 2>&1 | head -2; df -h ~ | tail -1"]
                let pipe = Pipe()
                process.standardOutput = pipe; process.standardError = pipe
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch { return error.localizedDescription }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return process.terminationStatus == 0 ? "✓ " + text.replacingOccurrences(of: "\n", with: " · ") : "✗ " + (text.isEmpty ? "No se pudo conectar." : text)
            }.value
            status = output; testing = false
        }
    }
}


/// Where `generate_image` creates pictures: Image Playground, or your own server with an OpenAI-style images API
/// (Flux on oMLX, for example). The picture appears in the chat when it is ready. Normal mode only.
private struct ImageServerSection: View {
    @ObservedObject var store: ChatStore
    @AppStorage(ImageServer.backendKey) private var backend = ""
    @State private var profile = ImageServer.profile()
    @State private var key = ""
    @State private var status = ""

    var body: some View {
        Section {
            Picker("Generador de imágenes", selection: $backend) {
                Text("Image Playground (Apple)").tag("")
                Text("Mi servidor").tag(ImageServer.backendServer)
            }
            if backend == ImageServer.backendServer {
                TextField("Modelo (opcional)", text: $profile.model, prompt: Text("Solo si el servidor lo pide"))
                ForEach(profile.addresses.indices, id: \.self) { index in
                    HStack {
                        TextField(index == 0 ? "Dirección" : "Dirección \(index + 1)", text: $profile.addresses[index], prompt: Text("http://192.168.1.20:8000"))
                        if profile.addresses.count > 1 {
                            Button { profile.addresses.remove(at: index) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    }
                }
                Button("Añadir otra dirección del mismo servidor") { profile.addresses.append("") }.buttonStyle(.link)
                SecureField("Clave de API (la misma para todas)", text: $key)
                    .onAppear { key = LocalModelKeychain.key(for: ImageServer.profileID) ?? "" }
                    .onChange(of: key) { _, value in LocalModelKeychain.setKey(value, for: ImageServer.profileID) }
                HStack {
                    Button("Probar") { test() }
                    if !status.isEmpty { Text(status).font(.system(size: 11)).textSelection(.enabled) }
                }
            }
        } header: {
            HStack(spacing: 6) { Text("Imágenes"); BetaBadge() }
        } footer: {
            Text("Con tu servidor, los agentes crean la imagen sin ventana de por medio: la herramienta termina cuando la imagen está lista, el agente lo sabe y Jack la muestra en el chat. El servidor debe aceptar POST /v1/images/generations (prompt, size) y responder data[0].b64_json; con una imagen de referencia la edita. Los lados van de 256 a 1536. Image Playground sigue siendo el predeterminado.")
                .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
        }
        .onChange(of: profile) { _, value in ImageServer.save(value) }
    }

    private func test() {
        status = "Probando…"
        Task {
            var results: [String] = []
            for url in profile.urls { results.append((await LocalModelEndpoint.reachable(url) ? "✓ " : "✗ ") + url) }
            status = results.isEmpty ? "Falta una dirección válida." : results.joined(separator: "   ")
        }
    }
}
