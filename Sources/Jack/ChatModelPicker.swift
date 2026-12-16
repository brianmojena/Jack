import JackCore
import SwiftUI

struct ChatModelPicker: View {
    /// The Normal window offers Claude Code's bypass mode; Light does not.
    var allowsBypass = false
    /// The cloud-linking control appears only on Normal surfaces.
    var allowsCloud = false
    /// Normal's chat: effort as a slider and the mode as a pill.
    var modern = false
    @State private var confirmingBypass = false
    @ObservedObject var store: ChatStore
    let conversation: ChatConversation
    let busy: Bool
    @State private var custom = false
    @State private var customModel = ""
    @State private var linkingCloud = false
    @State private var cloudLinkLoading = false
    @State private var cloudLinkRequestID = UUID()
    @State private var providers: [OpenCodeProviderModels] = []
    @State private var openCodeModes: [ChatRunMode] = []
    @State private var loadingModels = false
    @State private var modelsError: String?
    @State private var modelsRequestID = UUID()

    private var choices: [ChatModelChoice] { store.modelChoices(for: conversation.provider) }
    private var selected: ChatModelChoice? {
        (providers.flatMap(\.models) + choices).first { $0.id == conversation.model }
    }
    private var efforts: [String] {
        if conversation.provider == .opencode {
            return providers.flatMap(\.models).first { $0.id == conversation.model }?.efforts ?? []
        }
        return selected?.efforts ?? store.supportedEfforts(provider: conversation.provider, model: conversation.model)
    }
    private var modes: [ChatRunMode] {
        let base = conversation.provider == .opencode ? openCodeModes : ChatRunMode.choices(for: conversation.provider)
        if conversation.provider == .codex, !store.lightModeEnabled { return base + [ChatRunMode.codexUnrestricted] }
        return allowsBypass && (conversation.provider == .claude || conversation.provider == .antigravity) ? base + [ChatRunMode.bypass] : base
    }
    private var modeTitle: String {
        modes.first { $0.id == conversation.mode }?.title ?? ((store.lightModeEnabled && conversation.provider == .codex && conversation.mode == ChatRunMode.codexUnrestricted.id ? nil : conversation.mode) ?? (conversation.provider == .opencode ? "Predeterminado" : conversation.provider == .claude || conversation.provider == .qoder ? "Manual" : "Normal"))
    }

    /// Claude Code's colors for the modes that change what it may do without asking.
    private var modeColor: Color { modeColor(for: conversation.mode) }
    private func modeColor(for mode: String?) -> Color {
        guard conversation.provider == .claude || conversation.provider == .stellar || conversation.provider == .antigravity || conversation.provider == .qoder else { return JackPalette.muted }
        switch mode {
        case "plan": return JackPalette.blue
        case "acceptEdits", "accept-edits": return JackPalette.purple
        case "auto", "dontAsk": return JackPalette.amber
        case ChatRunMode.bypass.id: return JackPalette.red
        default: return JackPalette.muted
        }
    }
    private var modeSymbol: String { modeSymbol(for: conversation.mode) }
    private func modeSymbol(for mode: String?) -> String {
        switch mode {
        case "plan": "list.bullet.clipboard"
        case "acceptEdits", "accept-edits": "pencil.line"
        case "auto", "dontAsk": "bolt.fill"
        case ChatRunMode.bypass.id, ChatRunMode.codexUnrestricted.id: "exclamationmark.shield.fill"
        default: "hand.raised"
        }
    }
    private func modeSubtitle(_ id: String?) -> String? {
        switch id {
        case nil: "El modo que trae el agente."
        case "manual": "Pide permiso para editar y ejecutar."
        case "default": "Pide permiso cuando hace falta."
        case "plan": "Propone un plan antes de tocar nada."
        case "auto": "Trabaja sin preguntar dentro del proyecto."
        case "acceptEdits", "accept-edits": "Edita archivos sin preguntar; pide para comandos."
        case "dontAsk": "No pregunta: solo hace lo ya permitido."
        case ChatRunMode.bypass.id, ChatRunMode.codexUnrestricted.id: "Sin ninguna confirmación. Solo en proyectos de confianza."
        default: nil
        }
    }
    private func modeOption(id: String?, title: String) -> ModePopupButton.Option {
        .init(id: id, title: title, subtitle: modeSubtitle(id), symbol: modeSymbol(for: id), color: modeColor(for: id))
    }
    private var unrestrictedMode: ChatRunMode {
        conversation.provider == .codex ? .codexUnrestricted : .bypass
    }
    private func chooseMode(_ id: String?) {
        if id == unrestrictedMode.id, conversation.mode != id { confirmingBypass = true }
        else { store.updateMode(id: conversation.id, mode: id, supported: modes) }
    }
    private var modePopup: some View {
        let options = (conversation.provider == .opencode ? [modeOption(id: nil, title: "Predeterminado")] : []) + modes.map { modeOption(id: $0.id, title: $0.title) }
        return ModePopupButton(options: options, selected: conversation.mode, current: modeOption(id: conversation.mode, title: modeTitle), disabled: busy && !store.changesModeLive(conversation.id),
                               footer: conversation.provider == .claude ? "⇧⇥ cambia de modo, también mientras trabaja." : nil) { chooseMode($0.id) }
            .help(modeHelp)
    }
    private var effortSlider: some View {
        let isOpenCode = conversation.provider == .opencode
        let stops = (isOpenCode ? [EffortSlider.Stop(id: nil, title: "Auto")] : [])
            + efforts.map { EffortSlider.Stop(id: $0, title: isOpenCode ? $0 : ChatModelChoice.effortTitle($0)) }
        let saved = isOpenCode ? conversation.variant : conversation.effort
        return EffortPopupButton(stops: stops, selected: stops.firstIndex { $0.id == saved } ?? 0, disabled: busy) { stop in
            if isOpenCode { store.updateVariant(id: conversation.id, variant: stop.id, supported: efforts) }
            else if let id = stop.id { store.updateSettings(id: conversation.id, model: conversation.model, effort: id) }
        }
    }
    private var modeHelp: String {
        switch conversation.provider {
        case .claude: return "Modo de permisos · ⇧⇥ para cambiar, también mientras trabaja. Bypass no pide ningún permiso"
        case .stellar: return "Manual pide permiso para editar y ejecutar; Aceptar ediciones solo para comandos; Auto no pregunta dentro del proyecto"
        case .antigravity: return "Los permisos se piden en el chat; Aceptar ediciones aprueba las ediciones y Auto también los comandos seguros"
        case .codex where conversation.mode == ChatRunMode.codexUnrestricted.id && !store.lightModeEnabled:
            return "Codex puede ejecutar fuera del proyecto sin pedir permisos"
        case .codex where conversation.mode == "auto": return "Auto ejecuta dentro del proyecto; las acciones que requieren permiso se deniegan"
        default: return "Modo de trabajo para el próximo mensaje"
        }
    }
    private var modelDisplayTitle: String {
        if let selected = selected {
            return selected.title
        } else if conversation.model.isEmpty {
            return "Predeterminado"
        } else if conversation.provider == .claude {
            return ChatModelChoice.claudeTitle(for: conversation.model)
        } else {
            return conversation.model
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                if conversation.provider == .opencode {
                    modelButton(ChatModelChoice(id: "", efforts: []))
                    ForEach(providers) { provider in
                        Menu(provider.title) {
                            ForEach(provider.models) { choice in modelButton(choice) }
                        }
                    }
                    Divider()
                    if loadingModels { Text("Cargando modelos…") }
                    if let modelsError { Text(modelsError) }
                    if !loadingModels && modelsError == nil && providers.isEmpty {
                        Text("No hay proveedores conectados")
                    }
                    Button("Actualizar modelos") { Task { await refreshModels() } }
                        .disabled(loadingModels)
                } else if conversation.provider == .stellar {
                    ForEach(choices) { choice in modelButton(choice) }
                    Divider()
                    if store.loadingLocalModels { Text("Buscando modelos de Ollama y locales…") }
                    else if choices.isEmpty { Text("Sin modelos: inicia Ollama, MLX o LM Studio") }
                    if allowsCloud { Button("Vincular modelo de nube…") { linkingCloud = true; customModel = ""; custom = true } }
                    Button(allowsCloud ? "Actualizar modelos" : "Actualizar modelos locales") { Task { await store.refreshLocalModels() } }
                        .disabled(store.loadingLocalModels)
                } else if conversation.provider == .antigravity {
                    if let standard = choices.first { modelButton(standard) }
                    ForEach(Array(choices.dropFirst())) { choice in modelButton(choice) }
                    Divider()
                    if store.loadingAntigravityModels { Text("Cargando modelos de Antigravity…") }
                    if let error = store.antigravityModelsError { Text(error) }
                    if !store.loadingAntigravityModels, store.antigravityModelsError == nil, store.antigravityModels.isEmpty {
                        Text("Aún no hay modelos: actualiza el catálogo")
                    }
                    Button("Actualizar modelos de Antigravity") { Task { await store.refreshAntigravityModels() } }
                        .disabled(store.loadingAntigravityModels)
                } else if conversation.provider == .qoder {
                    ForEach(choices) { choice in modelButton(choice) }
                    Divider()
                    if store.loadingQoderModels { Text("Cargando modelos de Qoder…") }
                    if let error = store.qoderModelsError { Text(error) }
                    if !store.loadingQoderModels, store.qoderModelsError == nil, store.qoderModels.isEmpty {
                        Text("Aún no hay modelos: actualiza el catálogo")
                    }
                    Button("Actualizar modelos de Qoder") { Task { await store.refreshQoderModels() } }
                        .disabled(store.loadingQoderModels)
                } else if conversation.provider == .claude, allowsCloud {
                    // Normal: the exact model, not only the family.
                    ClaudeModelMenuItems(choices: choices, selected: conversation.model) { id in
                        store.updateSettings(id: conversation.id, model: id, effort: conversation.effort)
                    }
                } else {
                    ForEach(choices) { choice in modelButton(choice) }
                }
                Divider()
                Button("Otro modelo…") { linkingCloud = false; customModel = conversation.model; custom = true }
            } label: {
                Text(modelDisplayTitle).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 150, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(busy ? "Detén el agente para cambiar de modelo" : "Cambiar modelo para el próximo mensaje")
            .disabled(busy)
            .popover(isPresented: $custom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(linkingCloud ? "Vincular modelo de Ollama Cloud" : "Otro modelo · \(conversation.provider.title)").font(.headline)
                    TextField(linkingCloud ? "Nombre de Ollama, p. ej. gemma4:cloud" : conversation.provider == .opencode ? "proveedor/modelo" : conversation.provider == .stellar ? "servidor/modelo, p. ej. ollama/qwen3:8b" : "Identificador del modelo", text: $customModel)
                        .textFieldStyle(.roundedBorder)
                        .disabled(cloudLinkLoading)
                        .onSubmit { applyCustom() }
                    if linkingCloud {
                        Text("Usa la cuenta ya conectada en Ollama (`ollama signin`). La conversación y los archivos leídos se enviarán a Ollama Cloud.")
                            .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
                    }
                    HStack {
                        Button("Cancelar") { cloudLinkRequestID = UUID(); cloudLinkLoading = false; custom = false; linkingCloud = false }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button(cloudLinkLoading ? "Validando…" : linkingCloud ? "Validar y vincular" : "Usar modelo") { applyCustom() }
                            .disabled(cloudLinkLoading).keyboardShortcut(.defaultAction)
                    }
                }
                .padding(18).frame(width: 330)
            }
            .onChange(of: custom) { _, shown in
                if !shown { cloudLinkRequestID = UUID(); cloudLinkLoading = false }
            }
            if modern, conversation.provider == .opencode || !efforts.isEmpty { effortSlider }
            else if conversation.provider == .opencode || !efforts.isEmpty { Menu {
                if conversation.provider == .opencode {
                    Button {
                        store.updateVariant(id: conversation.id, variant: nil, supported: efforts)
                    } label: {
                        if conversation.variant == nil { Label("Automático", systemImage: "checkmark") }
                        else { Text("Automático") }
                    }
                    if efforts.isEmpty {
                        Text(loadingModels ? "Cargando opciones…" : conversation.model.isEmpty ? "Selecciona un modelo para configurar el esfuerzo" : "Este modelo no ofrece variantes de esfuerzo")
                    }
                }
                    ForEach(efforts, id: \.self) { effort in
                        Button {
                            if conversation.provider == .opencode {
                                store.updateVariant(id: conversation.id, variant: effort, supported: efforts)
                            } else {
                                store.updateSettings(id: conversation.id, model: conversation.model, effort: effort)
                            }
                        } label: {
                            let title = conversation.provider == .opencode ? effort : ChatModelChoice.effortTitle(effort)
                            if effort == (conversation.provider == .opencode ? conversation.variant : conversation.effort) { Label(title, systemImage: "checkmark") }
                            else { Text(title) }
                        }
                    }
                } label: {
                    Text(conversation.provider == .opencode ? (conversation.variant ?? "Automático") : ChatModelChoice.effortTitle(conversation.effort)).foregroundStyle(JackPalette.muted)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Esfuerzo de razonamiento")
                .disabled(busy) }
            Group {
                if modern { modePopup } else {
                Menu {
                    if conversation.provider == .opencode {
                        Button("Predeterminado") { store.updateMode(id: conversation.id, mode: nil, supported: modes) }
                    }
                    ForEach(modes) { mode in
                        Button {
                            chooseMode(mode.id)
                        } label: {
                            if mode.id == conversation.mode { Label(mode.title, systemImage: "checkmark") }
                            else { Text(mode.title) }
                        }
                    }
                    if conversation.provider == .opencode && modes.isEmpty {
                        Text(loadingModels ? "Cargando modos…" : "Actualiza el catálogo para cargar los modos")
                    }
                } label: {
                    if modern {
                        Label(modeTitle, systemImage: modeSymbol).foregroundStyle(modeColor)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(modeColor.opacity(0.12), in: Capsule())
                    } else { Text(modeTitle).foregroundStyle(modeColor) }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help(modeHelp)
                .disabled(busy && !store.changesModeLive(conversation.id))
                }
            }
            .confirmationDialog("¿Activar \(unrestrictedMode.title)?", isPresented: $confirmingBypass, titleVisibility: .visible) {
                Button("Activar \(unrestrictedMode.title)", role: .destructive) {
                    store.updateMode(id: conversation.id, mode: unrestrictedMode.id, supported: modes)
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("\(conversation.provider.title) ejecutará comandos y editará archivos fuera del proyecto sin pedir confirmación.")
            }
        }
        .foregroundStyle(JackPalette.accent)
        .onChange(of: conversation.id) { _, _ in custom = false; linkingCloud = false }
        .task(id: conversation.id) {
            providers = []; openCodeModes = []; modelsError = nil
            if conversation.provider == .opencode { await refreshModels() }
            if conversation.provider == .antigravity, store.antigravityModels.isEmpty, !store.loadingAntigravityModels {
                await store.refreshAntigravityModels()
            }
            if conversation.provider == .qoder, store.qoderModels.isEmpty, !store.loadingQoderModels {
                await store.refreshQoderModels()
            }
        }
    }

    private func modelButton(_ choice: ChatModelChoice) -> some View {
        Button {
            store.updateSettings(id: conversation.id, model: choice.id, effort: conversation.effort)
        } label: {
            if choice.id == conversation.model {
                if let subtitle = choice.subtitle {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.title)
                            Text(subtitle).font(.system(size: 11)).foregroundStyle(JackPalette.muted)
                        }
                    } icon: {
                        Image(systemName: "checkmark")
                    }
                } else {
                    Label(choice.title, systemImage: "checkmark")
                }
            } else {
                if let subtitle = choice.subtitle {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.title)
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(JackPalette.muted)
                    }
                } else {
                    Text(choice.title)
                }
            }
        }
    }

    private func refreshModels() async {
        let requestID = UUID()
        modelsRequestID = requestID
        loadingModels = true
        modelsError = nil
        defer { if modelsRequestID == requestID { loadingModels = false } }
        do {
            let available = try await OpenCodeModelService.load(directory: conversation.projectPath)
            try Task.checkCancellation()
            guard modelsRequestID == requestID else { return }
            providers = available.providers
            openCodeModes = available.modes
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, modelsRequestID == requestID else { return }
            modelsError = "No se pudieron cargar los modelos"
        }
    }

    private func applyCustom() {
        if linkingCloud, conversation.provider == .stellar, allowsCloud {
            guard !cloudLinkLoading else { return }
            cloudLinkLoading = true
            let requestID = UUID()
            cloudLinkRequestID = requestID
            Task {
                do {
                    let model = try await store.linkOllamaCloudModel(customModel)
                    guard cloudLinkRequestID == requestID, custom, linkingCloud, allowsCloud else { return }
                    store.updateSettings(id: conversation.id, model: model.id, effort: conversation.effort)
                    custom = false; linkingCloud = false
                } catch {
                    guard cloudLinkRequestID == requestID else { return }
                    store.errorMessage = error.localizedDescription
                }
                if cloudLinkRequestID == requestID { cloudLinkLoading = false }
            }
            return
        }
        store.updateSettings(id: conversation.id, model: customModel, effort: conversation.effort)
        custom = false
    }
}
