#if canImport(JackCore)
import JackCore
#endif
import SwiftUI
import simd

/// Lo que muestra el panel de abajo.
enum OfficePanelTarget: Equatable {
    /// La sesión de un agente: lo que respondió y el cuadro para seguir escribiéndole.
    case agent(UUID)
    /// Un agente nuevo, para el puesto indicado. `token` reinicia el formulario cada vez que se abre.
    case newAgent(slot: String?, token: UUID, provider: ChatProvider?, model: String?)
}

/// El panel que se abre abajo: el chat con la persona de un puesto.
private struct OfficeDock: Equatable {
    var slot: Int
    var mode = OfficeColleagueView.Mode.chat
}

/// El menú de acciones abierto sobre un personaje, y en qué paso va.
private struct OfficeActions: Hashable {
    enum Step: Hashable { case root, work, providers, models(ChatProvider), previous }

    var slot: Int
    var step = Step.root
}

/// La interfaz «Oficina 3D».
///
/// - Cada personaje es una persona (Gemma 4 31B Cloud) con un agente de programación a su cargo. Abajo se chatea con ella:
///   ella decide qué encargarle al agente, le escribe el prompt, cuenta cómo va y avisa al terminar.
/// - Cada personaje con un agente lleva sobre la cabeza una burbuja naranja, anclada a él, para elegir su modelo.
/// - Cuando el agente contesta, necesita algo o falla, su personaje muestra una burbuja verde, amarilla o roja; al pulsarla
///   se abre su chat. «Ver pantalla» acerca la cámara a su monitor, donde se ve el trabajo del agente tal cual.
struct OfficeInterfaceView<Host: OfficeHost, Content: View>: View {
    /// Los agentes: en la Mac, los chats de Jack; en el iPhone, los de la Mac por Jack Remote.
    @ObservedObject var store: Host
    var sidebarVisible: Bool
    var onShowSidebar: () -> Void
    /// El contenido del panel; lo construye quien tiene el chat completo de Jack.
    @ViewBuilder var dockContent: (OfficePanelTarget) -> Content

    @StateObject private var stage: OfficeStage = {
        #if os(macOS)
        // El fondo fuera de las paredes, del color de la barra lateral de Jack (en el modo de color en que esté la app).
        var color = NSColor.black
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { color = JackPalette.chromeColor.usingColorSpace(.sRGB) ?? .black }
        OfficeStage.backdropColor = color
        #else
        OfficeStage.backdropColor = JackPalette.chromeColor
        #endif
        return OfficeStage()
    }()
    @StateObject private var assignments = OfficeAssignments()
    /// Los ajustes gráficos (el engranaje de arriba a la derecha).
    @StateObject private var graphics = OfficeGraphics()
    /// El avatar (modelo 3D) que lleva cada persona.
    @StateObject private var avatars = OfficeAvatarChoices()
    /// Con qué modelo piensa cada personaje y cómo es (su personalidad), por avatar.
    @StateObject private var personas = OfficePersonaSettings()
    /// El puesto cuyo personaje se está ajustando (modelo y personalidad).
    @State private var editingPersona: Int?
    /// La partida de ajedrez en curso (si la hay) y el puesto cuyo personaje está preparando una.
    @StateObject private var chess = OfficeChessGame()
    @State private var settingUpChess: Int?
    /// La tarjeta de la partida es para jugar contra el personaje (el usuario se sienta a la mesa), no entre dos personajes.
    @State private var versusSetup = false
    /// Las partidas de cartas (Mentiroso, póker, blackjack) y el puesto cuyo personaje está preparando una.
    @StateObject private var cards = OfficeCardSession()
    @State private var settingUpCards: Int?
    /// Dos personajes del sofá charlando de un tema al azar.
    @StateObject private var talk = OfficeSofaTalk()
    /// Quien está dibujando en la pizarra (si alguien lo está).
    @StateObject private var sketch = OfficeSketchSession()
    @State private var camera = OfficeCamera(target: OfficePose.world(x: 3.2, y: -4.5, z: 2.4))
    @State private var dock: OfficeDock?
    @State private var actions: OfficeActions?
    /// El puesto cuyo personaje está eligiendo avatar.
    @State private var choosingAvatar: Int?
    /// Con qué modelo lleva cada puesto su personaje (id del avatar y archivo del mod); lo que no está lleva el suyo de serie.
    @State private var appliedAvatars: [String: String] = [:]
    @State private var sceneSize = CGSize(width: 1000, height: 700)
    /// El agente (proveedor y modelo) que usará cada persona en su próximo encargo nuevo, por puesto.
    @State private var workerChoice: [String: OfficeAssignments.ModelChoice] = [:]
    /// Las personas que están pensando qué contestar.
    @State private var thinking: Set<String> = []
    /// El puesto cuya pantalla se mira de cerca.
    @State private var viewing: Int?
    /// La cámara ya llegó al monitor: encima del cristal se ve el chat real.
    @State private var screenReady = false
    /// Lo que cuenta cada agente de lo que va haciendo (Gemma 4 31B Cloud), por chat.
    @State private var narrator = OfficeNarrator()
    /// Los monitores «En vivo»: el chat real de cada puesto, montado fuera de la pantalla para fotografiarlo.
    @State private var liveScreens: [String: OfficeLiveScreen] = [:]
    /// Lo último que dijo cada persona en su bocadillo, por puesto.
    @State private var narration: [String: String] = [:]

    private var slots: [OfficeLayout.Slot] { stage.layout?.slots ?? [] }

    /// La personalidad del avatar que lleva ahora el puesto (los tres personajes añadidos después tienen la suya).
    private func persona(of slot: OfficeLayout.Slot) -> OfficePersona? { personas.persona(forAvatar: avatars.avatar(for: slot), name: name(of: slot)) }

    /// El modelo con que piensa el personaje del puesto (el elegido para su avatar); `nil` es Gemma.
    private func brain(of slot: OfficeLayout.Slot) -> OfficeBrainChoice? { personas.brain(for: avatars.avatar(for: slot)) }

    /// Cómo se llama la persona del puesto: la de su avatar, si tiene personalidad propia; si no, la del puesto.
    private func name(of slot: OfficeLayout.Slot) -> String {
        let avatar = avatars.avatar(for: slot)
        return OfficePersonas.persona(forAvatar: avatar, mods: personas.mods)?.name ?? avatars.character(avatar).flatMap { $0.modelURL == nil ? nil : $0.name } ?? slot.name
    }

    var body: some View {
        OfficeSceneView(stage: stage, camera: camera, quality: graphics.quality, measuresFPS: graphics.showFPS, onFPS: { graphics.fps = $0 }, onPick: { tag, _ in if viewing == nil, !chess.humanSeated, !cards.humanSeated { pick(tag.index) } }, onPickNothing: { actions = nil; choosingAvatar = nil; settingUpChess = nil; settingUpCards = nil })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(JackPalette.chrome)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { sceneSize = $0 }
            .overlay { chessBoard }
            .overlay { anchoredOverlay }
            .overlay(alignment: .bottomTrailing) { chessPanel }
            .overlay(alignment: .top) { chessReturn }
            .overlay(alignment: .top) { cardHUD }
            .overlay(alignment: .bottom) { cardControls }
            .overlay(alignment: .bottomTrailing) { cardDock }
            .overlay(alignment: .top) { cardReturn }
            .overlay(alignment: .bottom) { dockOverlay }
            .overlay { personaEditor }
            .overlay { screenContent }
            .overlay(alignment: .top) { screenOverlay }
            .overlay(alignment: .topLeading) { if !sidebarVisible { sidebarButton } }
            .overlay(alignment: .topTrailing) { if viewing == nil { OfficeGraphicsMenu(graphics: graphics) } }
            .onChange(of: stage.state) { _, _ in sendCommands(); syncAvatars() }
            .onChange(of: store.officeMods, initial: true) { _, _ in applyMods() }
            .onChange(of: commands) { _, _ in sendCommands() }
            .onChange(of: store.selectedID) { _, id in
                // Lo que se elige en la barra lateral abre el chat con la persona que lo lleva.
                guard dock == nil, viewing == nil, let id, let slot = assignments.slot(of: id), let index = slots.firstIndex(where: { $0.id == slot }) else { return }
                dock = OfficeDock(slot: index)
            }
            .onChange(of: sceneSize) { _, _ in if let viewing { focusScreen(viewing) } }
            .onChange(of: assignments.working) { _, working in
                // Si su personaje deja de trabajar, su pantalla se apaga: la cámara vuelve a la sala.
                if let viewing, slots.indices.contains(viewing), !working.contains(slots[viewing].id) { leaveScreen() }
                // Quien se pone a trabajar deja la partida.
                if slots.indices.contains(where: { working.contains(slots[$0].id) && chess.involves($0) }) { chess.stop(stage: stage) }
                if slots.indices.contains(where: { working.contains(slots[$0].id) && cards.involves($0) }) { cards.stop() }
                if slots.indices.contains(where: { working.contains(slots[$0].id) && talk.involves($0) }) { talk.stop() }
                if slots.indices.contains(where: { working.contains(slots[$0].id) && sketch.involves($0) }) { sketch.stop(stage: stage) }
            }
            .onChange(of: store.lightModeEnabled) { _, light in if light { chess.stop(stage: stage); cards.stop(); talk.stop(); sketch.stop(stage: stage) } }
            .onDisappear { chess.stop(stage: stage); cards.stop(); talk.stop(); sketch.stop(stage: stage) }
            .onChange(of: chess.humanSeated) { _, seated in moveCameraToChessSeat(seated) }
            .onChange(of: cards.humanSeated) { _, seated in moveCameraToCardSeat(seated) }
            .onChange(of: talk.pair) { _, pair in updateTalkAnimations(pair) }
            .task(id: stage.state) { await refreshScreens() }
            .task(id: stage.state) { await runTV() }
            .task(id: stage.state) { await narrate() }
    }

    // MARK: - Lo que cuenta cada agente

    /// Mientras un personaje trabaja, cada poco (si hubo novedades) y al terminar, su agente cuenta en una frase lo que ha
    /// ido haciendo; se ve en un bocadillo sobre su cabeza.
    private func narrate() async {
        guard stage.state == .ready else { return }
        var summarized: [UUID: String] = [:]
        var lastAt: [UUID: Date] = [:]
        var active: Set<UUID> = []
        var busy: Set<UUID> = []
        var working: Set<UUID> = []
        while !Task.isCancelled {
            for slot in slots where assignments.working.contains(slot.id) && !store.lightModeEnabled {
                guard let conversation = conversation(in: slot) else { continue }
                let id = conversation.id
                let status = store.statuses[id] ?? .idle
                let finished = active.contains(id) && !status.isActive
                if status.isActive { active.insert(id) } else { active.remove(id) }
                // Cuando el agente deja de trabajar (terminó, falló o pide permiso), la persona se lo cuenta al usuario.
                let busyNow = status == .running || status == .queued
                if working.contains(id), !busyNow {
                    working.remove(id)
                    report(slot: slot, conversation: conversation, status: status)
                } else if busyNow {
                    working.insert(id)
                }
                let key = "\(conversation.messages.count)|\(conversation.messages.last?.text.count ?? 0)"
                guard summarized[id] != key, !busy.contains(id) else { continue }
                let due = finished || (status.isActive && Date().timeIntervalSince(lastAt[id] ?? .distantPast) > 20)
                guard due else { continue }
                summarized[id] = key
                lastAt[id] = Date()
                busy.insert(id)
                let messages = conversation.messages
                let previous = narration[slot.id]
                let name = name(of: slot), persona = persona(of: slot)?.profile, tool = tool(for: slot), slotID = slot.id, brain = brain(of: slot)
                Task {
                    defer { busy.remove(id) }
                    guard let text = try? await narrator.summary(as: name, persona: persona, tool: tool, of: messages, previous: previous,
                                                                 brain: brain, lightMode: store.lightModeEnabled) else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { narration[slotID] = text }
                }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// La persona le cuenta al usuario cómo acabó el encargo, en su chat y en el bocadillo.
    private func report(slot: OfficeLayout.Slot, conversation: ChatConversation, status: ChatStatus) {
        guard !assignments.chat(in: slot.id).isEmpty else { return }
        let worker = OfficeWorker(tool: tool(for: slot), status: status, messages: conversation.messages)
        let history = assignments.chat(in: slot.id)
        Task {
            guard let text = try? await narrator.report(as: name(of: slot), persona: persona(of: slot)?.profile, history: history, worker: worker, brain: brain(of: slot), lightMode: store.lightModeEnabled) else { return }
            assignments.append(OfficeLine(role: .person, text: text), slot: slot.id)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { narration[slot.id] = text }
            // Quien pidió ayuda se entera de cómo acabó la parte de su compañero.
            if let leader = assignments.leaders[slot.id] {
                assignments.append(OfficeLine(role: .note, text: "\(name(of: slot)): \(text)"), slot: leader)
            }
        }
    }

    // MARK: - Hablar con la persona

    /// El usuario le dice algo a la persona (Enter): el diálogo se cierra y ella se levanta y va a su escritorio. Contesta en su
    /// bocadillo y, si hace falta, le pasa el encargo a su agente y pide ayuda a compañeros libres.
    private func talk(_ text: String, slot index: Int) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        assignments.append(OfficeLine(role: .user, text: text), slot: slot.id)
        assignments.setWorking(true, slot: slot.id)
        dock = nil
        let conversation = conversation(in: slot)
        let worker = OfficeWorker(tool: tool(for: slot), status: conversation.map { store.statuses[$0.id] ?? .idle },
                                  messages: conversation?.messages ?? [])
        let history = assignments.chat(in: slot.id)
        let team = teamDescription(for: slot), catalog = modelCatalog
        thinking.insert(slot.id)
        Task {
            defer { thinking.remove(slot.id) }
            do {
                let decision = try await narrator.reply(as: name(of: slot), persona: persona(of: slot)?.profile, history: history, worker: worker, team: team, catalog: catalog,
                                                        brain: brain(of: slot), lightMode: store.lightModeEnabled)
                assignments.append(OfficeLine(role: .person, text: decision.reply), slot: slot.id)
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { narration[slot.id] = decision.reply }
                if let task = decision.task { delegate(task, slot: index) }
                if !decision.helpers.isEmpty { recruit(decision.helpers, leader: index) }
            } catch is CancellationError {
            } catch {
                assignments.append(OfficeLine(role: .note, text: "\(name(of: slot)) no pudo contestar: \(error.localizedDescription)"), slot: slot.id)
                withAnimation { narration[slot.id] = "Perdona, ahora mismo no puedo pensar (no responde \(brain(of: slot)?.title ?? OfficeNarrator.modelName))." }
            }
        }
    }

    /// La persona pide ayuda: cada compañero libre (el que nombró o, si no está libre, otro) se levanta, va a su escritorio y
    /// le pasa su parte a un agente nuevo con el proveedor y el modelo que ella eligió.
    private func recruit(_ helpers: [OfficeHelper], leader index: Int) {
        guard slots.indices.contains(index) else { return }
        let leader = slots[index]
        for helper in helpers {
            let named = slots.firstIndex { $0.id != leader.id && isFree($0)
                && name(of: $0).compare(helper.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            guard let target = named ?? slots.firstIndex(where: { $0.id != leader.id && isFree($0) }) else {
                assignments.append(OfficeLine(role: .note, text: "No hay compañeros libres para ayudar a \(name(of: leader))."), slot: leader.id)
                return
            }
            let slot = slots[target]
            let choice = modelChoice(provider: helper.provider, model: helper.model) ?? lastChoice
            workerChoice[slot.id] = choice
            // El ayudante deja lo que tuviera: empieza de cero con su parte.
            if assignments.conversation(in: slot.id) != nil { assignments.clear(slot: slot.id) }
            assignments.clearChat(slot: slot.id)
            assignments.setLeader(leader.id, for: slot.id)
            let tool = "\(choice.provider.title) · \(modelTitle(choice))"
            assignments.append(OfficeLine(role: .note, text: "\(name(of: leader)) le pidió ayuda a \(name(of: slot)), que trabaja con \(tool)."), slot: leader.id)
            assignments.append(OfficeLine(role: .note, text: "\(name(of: slot)) ayuda a \(name(of: leader)) con \(tool)."), slot: slot.id)
            delegate(helper.task, slot: target)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { narration[slot.id] = "Voy, \(name(of: leader)) me pidió una mano." }
        }
    }

    /// Libre: ni en su escritorio, ni con un agente trabajando, ni pensando una respuesta.
    private func isFree(_ slot: OfficeLayout.Slot) -> Bool {
        !assignments.working.contains(slot.id) && !thinking.contains(slot.id)
            && conversation(in: slot).map { store.statuses[$0.id]?.isActive == true } != true
            && !chess.involves(slots.firstIndex { $0.id == slot.id } ?? -1)
            && !talk.involves(slots.firstIndex { $0.id == slot.id } ?? -1)
            && stage.showering != slots.firstIndex { $0.id == slot.id }
            && stage.drinking != slots.firstIndex { $0.id == slot.id }
            && stage.drawing != slots.firstIndex { $0.id == slot.id }
    }

    /// Los compañeros de una persona, para que decida a quién pedir ayuda y sepa cómo van los que ya la ayudan.
    private func teamDescription(for leader: OfficeLayout.Slot) -> String {
        slots.filter { $0.id != leader.id }.map { slot in
            guard !isFree(slot) else { return "- \(name(of: slot)): libre" }
            let conversation = conversation(in: slot)
            let status = conversation.map { (store.statuses[$0.id] ?? .idle).title } ?? "en su escritorio"
            var line = "- \(name(of: slot)): ocupado (\(tool(for: slot)), \(status))"
            if assignments.leaders[slot.id] == leader.id {
                line += ", te está ayudando"
                if let said = conversation?.messages.last(where: { $0.role == "assistant" && !$0.text.isEmpty })?.text {
                    line += ". Lo último de su agente: " + String(said.prefix(300)).replacingOccurrences(of: "\n", with: " ")
                }
            }
            return line
        }.joined(separator: "\n")
    }

    /// Los modelos que hay por proveedor, para que la persona elija con cuál trabaja cada ayudante.
    private var modelCatalog: String {
        ChatProvider.allCases.compactMap { provider in
            let choices = store.modelChoices(for: provider).filter { !$0.id.isEmpty }.prefix(8)
            guard !choices.isEmpty else { return nil }
            return "\(provider.rawValue): " + choices.map { "\($0.id) — \($0.title)" }.joined(separator: "; ")
        }.joined(separator: "\n")
    }

    /// El proveedor y el modelo que pidió la persona, solo si existen; si no, `nil`.
    private func modelChoice(provider name: String, model: String) -> OfficeAssignments.ModelChoice? {
        let wanted = name.lowercased()
        guard let provider = ChatProvider.allCases.first(where: { $0.rawValue == wanted || $0.title.lowercased() == wanted }) else { return nil }
        let choices = store.modelChoices(for: provider)
        let id = choices.first { $0.id == model || $0.title.lowercased() == model.lowercased() }?.id ?? ""
        return OfficeAssignments.ModelChoice(provider: provider, model: id)
    }

    /// La persona le pasa el encargo a su agente: al que ya tiene, o a uno nuevo con el modelo elegido, en el proyecto que
    /// Jack encuentre a partir del encargo.
    private func delegate(_ task: String, slot index: Int) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        assignments.append(OfficeLine(role: .task, text: task), slot: slot.id)
        assignments.setWorking(true, slot: slot.id)
        if let conversation = conversation(in: slot) {
            store.officeSend(task, to: conversation.id)
            return
        }
        let choice = workerChoice[slot.id] ?? lastChoice
        Task {
            guard let id = await store.officeCreate(task, provider: choice.provider, model: choice.model.isEmpty ? nil : choice.model) else {
                assignments.append(OfficeLine(role: .note, text: "No se pudo crear el agente: \(store.errorMessage ?? "revisa la configuración de \(choice.provider.title).")"), slot: slot.id)
                return
            }
            assignments.assign(id, to: slot.id)
        }
    }

    /// El agente que tiene (o tendrá) a su cargo la persona de un puesto, como «Claude Code · Haiku».
    private func tool(for slot: OfficeLayout.Slot) -> String {
        if let conversation = conversation(in: slot) {
            return "\(conversation.provider.title) · \(modelTitle(OfficeAssignments.ModelChoice(provider: conversation.provider, model: conversation.model)))"
        }
        let choice = workerChoice[slot.id] ?? lastChoice
        return "\(choice.provider.title) · \(modelTitle(choice))"
    }

    // MARK: - Monitores

    /// Mientras su personaje trabaja, el monitor enseña su chat: el real, igual que «Ver pantalla» («En vivo»), o un resumen
    /// ligero («Ahorro»). Sigue encendido aunque el agente ya haya contestado, hasta «Terminar de trabajar»; si no, apagado.
    private func refreshScreens() async {
        guard stage.state == .ready else { return }
        var shown: [String: String] = [:]
        var labeled: [String: String] = [:]
        var tick = 0
        while !Task.isCancelled {
            for (index, slot) in slots.enumerated() {
                // El letrero de la pared: el nombre del chat del puesto, en cuanto lo tiene.
                let title = conversation(in: slot)?.title ?? ""
                if labeled[slot.id] != title, stage.setLabel(slot: index, image: title.isEmpty ? nil : OfficeLabelView.image(title: title)) {
                    labeled[slot.id] = title
                }
            }
            let live = graphics.quality.liveScreens && OfficeLiveScreen.isAvailable
            tick += 1
            for (index, slot) in slots.enumerated() {
                var key = "off"
                var image: CGImage?
                let conversation = conversation(in: slot)
                if let conversation {
                    let status = store.statuses[conversation.id] ?? .idle
                    // Una vez que el agente trabaja, el personaje se queda en su puesto.
                    if status.isActive, !assignments.working.contains(slot.id) { assignments.setWorking(true, slot: slot.id) }
                }
                if let conversation, assignments.working.contains(slot.id) {
                    let status = store.statuses[conversation.id] ?? .idle
                    let last = conversation.messages.last
                    let ultrawide = (slot.monitor ?? "").contains("ultrawide")
                    key = "\(live)|\(conversation.id)|\(conversation.messages.count)|\(last?.text.count ?? 0)|\(last?.status ?? "")|\(status)|\(conversation.model)"
                    if live {
                        // En vivo: mientras el agente trabaja se fotografía en cada vuelta (el texto llega a trozos); la que se
                        // está mirando de cerca no hace falta, porque encima ya está el chat de verdad.
                        if status.isActive { key += "|\(tick)" }
                        if viewing == index { continue }
                        // Al tamaño exacto de la vista real de «Ver pantalla»: al acercarse se ve lo mismo, sin saltos.
                        let size = closeUpSize(index) ?? (ultrawide ? CGSize(width: 1260, height: 540) : CGSize(width: 960, height: 540))
                        key += "|\(Int(size.width))x\(Int(size.height))"
                        if shown[slot.id] != key {
                            let screen = liveScreens[slot.id] ?? OfficeLiveScreen(size: size)
                            screen.resize(to: size)
                            liveScreens[slot.id] = screen
                            screen.show(conversation.id, AnyView(dockContent(.agent(conversation.id)).background(JackPalette.canvas)))
                            image = screen.snapshot()
                        }
                    } else if shown[slot.id] != key {
                        image = OfficeMonitorView.image(conversation: conversation, status: status, model: conversation.model,
                                                        size: ultrawide ? CGSize(width: 1260, height: 540) : CGSize(width: 960, height: 540))
                    }
                }
                // Sin trabajo en vivo, su ventana invisible sobra.
                if !live || key == "off" { liveScreens[slot.id] = nil }
                guard shown[slot.id] != key else { continue }
                shown[slot.id] = key
                stage.setScreen(slot: slot.id, image: image)
            }
            try? await Task.sleep(for: .milliseconds(Int(graphics.quality.screenInterval * 1000)))
        }
    }

    // MARK: - Tele

    /// Segundos que la tele enseña cada cosa antes de pasar a la otra.
    private static var tvPhase: Double { 10 }

    /// La tele alterna el uso de Claude con el logo de Jack en ASCII animado. Con la calidad baja (personajes quietos) el
    /// logo queda fijo; si no, se anima a 15 fotogramas por segundo, u 8 si la escena va limitada a menos de 60.
    private func runTV() async {
        guard stage.state == .ready else { return }
        let logo = OfficeTVLogo()
        while !Task.isCancelled {
            if let image = OfficeTVView.image(usage: store.officeUsage, now: Date()) { await stage.setTV(image: image) }
            try? await Task.sleep(for: .seconds(Self.tvPhase))

            let quality = graphics.quality
            let animated = quality.idleAnimation
            let fps = quality.frameRate == 0 || quality.frameRate >= 60 ? 15.0 : 8.0
            let start = Date()
            repeat {
                let t = animated ? Date().timeIntervalSince(start) : 3
                if let image = await Task.detached(priority: .utility, operation: { logo.frame(at: t) }).value {
                    await stage.setTV(image: image)
                }
                try? await Task.sleep(for: .seconds(animated ? 1 / fps : Self.tvPhase))
            } while !Task.isCancelled && Date().timeIntervalSince(start) < Self.tvPhase
        }
    }

    // MARK: - Puestos y estado

    private func conversation(in slot: OfficeLayout.Slot) -> ChatConversation? {
        assignments.conversation(in: slot.id).flatMap { found in store.conversations.first { $0.id == found } }
    }

    private func freeSlot() -> String? {
        slots.first { conversation(in: $0) == nil }?.id
    }

    /// Qué hace cada personaje según lo que hace su agente: ejecutando se sienta a teclear; esperando
    /// una respuesta o mandado a trabajar teclea despacio; con error se queda en el sofá negando con la cabeza.
    private var commands: [OfficeCommand] {
        slots.enumerated().map { index, slot in
            // Duchándose: acaba y vuelve a su sofá antes de hacer otra cosa.
            if stage.showering == index { return .shower }
            // Tomando café: igual, acaba y vuelve a su sofá.
            if stage.drinking == index { return .coffee }
            // Dibujando en la pizarra: igual, acaba y vuelve a su sofá.
            if stage.drawing == index { return .draw }
            let atDesk = assignments.working.contains(slot.id)
            // Jugando a las cartas, sentado a la mesa (también si su agente se pone a trabajar: entonces se acaba la partida).
            if !atDesk, let id = cards.seat(of: index), let seat = stage.chess?.seats[id],
               conversation(in: slot).map({ store.statuses[$0.id]?.isActive == true }) != true {
                return .chess(seat)
            }
            // Jugando al ajedrez, sentado a la mesa (salvo que su agente se ponga a trabajar).
            if !atDesk, let color = chess.seat(of: index), let seat = stage.chess?.seats[color.rawValue],
               conversation(in: slot).map({ store.statuses[$0.id]?.isActive == true }) != true {
                return .chess(seat)
            }
            guard let conversation = conversation(in: slot) else { return atDesk ? .desk(waiting: true) : .sofa(failed: false) }
            switch store.statuses[conversation.id] ?? .idle {
            case .running: return .desk(waiting: false)
            case .waiting, .queued: return .desk(waiting: true)
            case .failed: return atDesk ? .desk(waiting: true) : .sofa(failed: true)
            case .idle: return atDesk ? .desk(waiting: true) : .sofa(failed: false)
            }
        }
    }

    private func sendCommands() {
        for (index, command) in commands.enumerated() { stage.command(command, forSlot: index) }
    }

    // MARK: - Acciones

    /// Pulsar a un personaje (o su escritorio) solo abre sus acciones; no hace nada más.
    private func pick(_ index: Int) {
        guard slots.indices.contains(index) else { return }
        OfficeSound.open.play()
        actions = OfficeActions(slot: index)
    }

    /// Las acciones que salen alrededor de un personaje, según el paso en que va.
    private func pills(for menu: OfficeActions) -> [OfficePill] {
        guard slots.indices.contains(menu.slot) else { return [] }
        let index = menu.slot
        let slot = slots[index]
        let conversation = conversation(in: slot)
        let working = assignments.working.contains(slot.id) || conversation.map { store.statuses[$0.id]?.isActive == true } == true
        func go(_ step: OfficeActions.Step) -> () -> Void { { actions?.step = step } }
        let parent: OfficeActions.Step = switch menu.step {
        case .root, .work: .root
        case .providers, .previous: .work
        case .models: .providers
        }
        let back = OfficePill(title: "Volver", symbol: "chevron.left", tint: .gray, back: true, action: go(parent))
        switch menu.step {
        case .root:
            let changeAvatar = OfficePill(title: "Cambiar avatar", symbol: "person.crop.circle", tint: .purple) { actions = nil; choosingAvatar = index }
            let close = OfficePill(title: "Cerrar", symbol: "xmark", tint: .gray, back: true) { actions = nil }
            if chess.involves(index) {
                return [OfficePill(title: "Terminar partida", symbol: "flag.checkered", tint: .purple) { actions = nil; chess.stop(stage: stage) }, changeAvatar, close]
            }
            if cards.involves(index) {
                return [OfficePill(title: "Terminar partida", symbol: "flag.checkered", tint: .purple) { actions = nil; cards.stop() }, changeAvatar, close]
            }
            if talk.involves(index) {
                return [OfficePill(title: "Dejar de charlar", symbol: "bubble.left.and.bubble.right", tint: .purple) { actions = nil; talk.stop() }, changeAvatar, close]
            }
            if sketch.involves(index) {
                return [OfficePill(title: "Dejar de dibujar", symbol: "pencil.slash", tint: .purple) { actions = nil; sketch.stop(stage: stage) }, changeAvatar, close]
            }
            guard working else {
                var items = [OfficePill(title: "Trabajar", symbol: "keyboard", tint: .orange, action: go(.work))]
                // El ajedrez necesita la mesa, un compañero libre y que no se esté ahorrando (lo juega Gemma, en la nube).
                if canPlayChess(index) {
                    items.append(OfficePill(title: "Jugar ajedrez", symbol: "checkerboard.rectangle", tint: .teal) { actions = nil; versusSetup = false; settingUpChess = index })
                }
                // Contra el usuario: se sienta a la mesa frente al personaje (con la cámara en su silla) y chatean mientras juegan.
                if canPlayCards(index) {
                    items.append(OfficePill(title: "Jugar a las cartas", symbol: "suit.spade.fill", tint: .teal) { actions = nil; settingUpChess = nil; settingUpCards = index })
                }
                if canPlayChessAgainstMe {
                    items.append(OfficePill(title: "Jugar contra mí", symbol: "person.2.fill", tint: .teal) { actions = nil; versusSetup = true; settingUpChess = index })
                }
                // Charlar: con cada compañero libre, de un tema curioso al azar (habla Gemma por los dos).
                if !store.lightModeEnabled, !talk.isActive, !chess.isActive, !cards.isActive, onSofa(index) {
                    for other in slots.indices where other != index && isFree(slots[other]) && onSofa(other) {
                        items.append(OfficePill(title: "Charlar con \(name(of: slots[other]))", symbol: "bubble.left.and.bubble.right", tint: .blue) {
                            actions = nil
                            talk.start(index, other, people: Dictionary(uniqueKeysWithValues: slots.enumerated().map { entry in
                                (entry.offset, OfficeSofaTalk.Person(name: name(of: entry.element), profile: persona(of: entry.element)?.profile, about: persona(of: entry.element)?.about,
                                                          brain: brain(of: entry.element)))
                            }),
                                       lightMode: { store.lightModeEnabled })
                        })
                    }
                }
                // Bañarse, como en Los Sims: va a la ducha, se ducha unos segundos y vuelve a su sofá.
                if stage.shower != nil, stage.showering == nil, onSofa(index) {
                    items.append(OfficePill(title: "Bañarse", symbol: "shower", tint: .blue) { actions = nil; stage.startShower(slot: index) })
                }
                // Tomar café: va a la mesita, coge una taza, se la bebe y vuelve a su sofá.
                if stage.coffeeBar != nil, stage.drinking == nil, onSofa(index) {
                    items.append(OfficePill(title: "Tomar café", symbol: "cup.and.saucer", tint: .orange) { actions = nil; stage.startCoffee(slot: index) })
                }
                // Dibujar: va a la pizarra y garabatea algo que se le ocurre al azar (lo inventa Gemma, en la nube).
                if canDraw(index) {
                    items.append(OfficePill(title: "Dibujar en la pizarra", symbol: "pencil.and.scribble", tint: .purple) {
                        actions = nil
                        sketch.start(slot: index, person: OfficeSketchSession.Person(name: name(of: slot), profile: persona(of: slot)?.profile, brain: brain(of: slot)), stage: stage,
                                     lightMode: { store.lightModeEnabled })
                    })
                }
                items += personaPills(index)
                items.append(changeAvatar)
                items.append(close)
                return items
            }
            var items: [OfficePill] = []
            items.append(OfficePill(title: "Hablar con \(name(of: slot))", symbol: "text.bubble", tint: .blue) { actions = nil; openChat(slot: index) })
            // Su monitor solo está encendido mientras trabaja con un agente.
            if conversation != nil, assignments.working.contains(slot.id) {
                items.append(OfficePill(title: "Ver pantalla", symbol: "display", tint: .teal) { actions = nil; viewScreen(index) })
            }
            items.append(OfficePill(title: "Terminar de trabajar", symbol: "moon.zzz", tint: .purple) { actions = nil; stopWorking(slot: index) })
            items += personaPills(index)
            items.append(changeAvatar)
            items.append(close)
            return items
        case .work:
            // Lo primero, un encargo nuevo con el último modelo elegido; «Otro modelo» deja escoger otro.
            let last = lastChoice
            var items = [OfficePill(title: "Encargo nuevo · \(modelTitle(last))", symbol: "sparkles", tint: .orange) {
                actions = nil
                startNew(slot: index, provider: last.provider, model: last.model)
            }]
            if let conversation {
                items.append(OfficePill(title: "Seguir con «\(Self.short(conversation.title))»", symbol: "arrow.uturn.forward", tint: .blue) {
                    actions = nil
                    openChat(slot: index)
                })
            }
            items.append(OfficePill(title: "Otro modelo", symbol: "cpu", tint: .orange, action: go(.providers)))
            items.append(OfficePill(title: "Trabajo previo", symbol: "clock.arrow.circlepath", tint: .teal, action: go(.previous)))
            items.append(back)
            return items
        case .providers:
            var items = ChatProvider.allCases.map { provider in
                OfficePill(title: provider.title, symbol: provider == lastChoice.provider ? "checkmark" : "sparkles", tint: .orange,
                           action: go(.models(provider)))
            }
            items.append(back)
            return items
        case .models(let provider):
            let chosen = lastChoice
            var choices = store.modelChoices(for: provider).map { (id: $0.id, title: $0.title) }
            if choices.isEmpty { choices = [(id: "", title: "Modelo predeterminado")] }
            var items = choices.map { choice in
                let current = chosen.provider == provider && chosen.model == choice.id
                return OfficePill(title: choice.title.isEmpty ? "Modelo predeterminado" : choice.title,
                                  symbol: current ? "checkmark" : "cpu", tint: .orange) {
                    actions = nil
                    startNew(slot: index, provider: provider, model: choice.id)
                }
            }
            items.append(back)
            return items
        case .previous:
            var items = store.conversations.filter { $0.parentID == nil }.sorted { $0.updatedAt > $1.updatedAt }.prefix(8).map { chat in
                OfficePill(title: Self.short(chat.title), symbol: "bubble.left", tint: .teal) { actions = nil; choose(chat.id, slot: index) }
            }
            if items.isEmpty { items.append(OfficePill(title: "Aún no hay trabajos", symbol: "bubble.left", tint: .gray, action: {})) }
            items.append(back)
            return items
        }
    }

    /// Quien charla se pone a hablar (con la cabeza hacia su compañero); al acabar la charla, vuelve a su postura de siempre.
    private func updateTalkAnimations(_ pair: [Int]) {
        for (index, actor) in stage.actors.enumerated() {
            guard pair.contains(index), let partner = pair.first(where: { $0 != index }), slots.indices.contains(index), slots.indices.contains(partner) else {
                actor.talkClip = nil
                continue
            }
            let mine = OfficePose(slots[index].sofa), theirs = OfficePose(slots[partner].sofa)
            let forward = SIMD2(sin(mine.yaw), cos(mine.yaw))
            let right = SIMD2(-forward.y, forward.x)
            let toward = SIMD2(theirs.position.x - mine.position.x, theirs.position.z - mine.position.z)
            actor.talkClip = simd_dot(toward, right) >= 0 ? "talk_right" : "talk_left"
        }
    }

    /// Solo charla quien está sentado en su sofá.
    private func onSofa(_ index: Int) -> Bool { stage.actors[safe: index]?.isOnSofa == true }

    /// Las acciones del cerebro del personaje: ajustar su modelo y su personalidad, y apagar o encender esta.
    private func personaPills(_ index: Int) -> [OfficePill] {
        guard slots.indices.contains(index), !store.lightModeEnabled else { return [] }
        let avatar = avatars.avatar(for: slots[index])
        var items = [OfficePill(title: "Modelo y personalidad", symbol: "brain.head.profile", tint: .teal) { actions = nil; editingPersona = index }]
        if personas.hasPersonality(avatar) {
            let off = personas.isOff(avatar)
            items.append(OfficePill(title: off ? "Encender personalidad" : "Apagar personalidad", symbol: off ? "theatermasks.fill" : "theatermasks", tint: .purple) {
                actions = nil
                personas.setOff(!off, for: avatar)
            })
        }
        return items
    }

    /// La tarjeta para ajustar el modelo y la personalidad del personaje de `editingPersona`.
    @ViewBuilder private var personaEditor: some View {
        if let index = editingPersona, slots.indices.contains(index) {
            let slot = slots[index], avatar = avatars.avatar(for: slot)
            OfficePersonaEditor(
                name: name(of: slot),
                thumbnail: avatars.character(avatar)?.thumbnail,
                originalProfile: personas.defaultProfile(for: avatar),
                brain: personas.brain(for: avatar),
                profile: personas.storedProfile(for: avatar) ?? "",
                personalityOff: personas.isOff(avatar),
                store: store,
                onSave: { brain, profile, off in
                    personas.setBrain(brain, for: avatar)
                    personas.setProfile(profile, for: avatar)
                    personas.setOff(off, for: avatar)
                    editingPersona = nil
                },
                onClose: { editingPersona = nil }
            )
            .id(avatar)
        }
    }

    /// Dibujar necesita la pizarra libre y a este personaje en su sofá (lo inventa Gemma, en la nube).
    private func canDraw(_ index: Int) -> Bool {
        OfficeSketchSession.isAvailable && stage.whiteboard != nil && stage.drawing == nil && !sketch.isActive && !store.lightModeEnabled && onSofa(index)
    }

    private var canPlayChessAgainstMe: Bool {
        stage.chess != nil && !chess.isActive && !cards.isActive && !store.lightModeEnabled
    }

    /// Las cartas necesitan la mesa y, al menos, a este personaje libre (para el blackjack; el Mentiroso y el póker piden otro más).
    private func canPlayCards(_ index: Int) -> Bool {
        stage.chess != nil && !chess.isActive && !cards.isActive && !talk.isActive && !store.lightModeEnabled && slots.indices.contains(index) && isFree(slots[index])
    }

    private func canPlayChess(_ index: Int) -> Bool {
        stage.chess != nil && !chess.isActive && !cards.isActive && !store.lightModeEnabled && slots.indices.contains(where: { $0 != index && isFree(slots[$0]) })
    }

    /// El último proveedor y modelo elegidos; si nunca se eligió ninguno, el proveedor del último agente nuevo con su modelo por defecto.
    private var lastChoice: OfficeAssignments.ModelChoice {
        if let last = assignments.lastModel { return last }
        let provider = UserDefaults.standard.string(forKey: "lastNewAgentProvider").flatMap(ChatProvider.init(rawValue:)) ?? .codex
        return OfficeAssignments.ModelChoice(provider: provider, model: "")
    }

    private func modelTitle(_ choice: OfficeAssignments.ModelChoice) -> String {
        let id = choice.model.isEmpty ? choice.provider.defaultModel : choice.model
        let title = store.modelChoices(for: choice.provider).first { $0.id == id }?.title ?? id
        return Self.short(title.isEmpty ? choice.provider.title : title)
    }

    private static func short(_ title: String) -> String {
        title.count > 26 ? String(title.prefix(25)) + "…" : title
    }

    /// Abre el chat con la persona de un puesto.
    private func openChat(slot index: Int) {
        guard slots.indices.contains(index) else { return }
        if let conversation = conversation(in: slots[index]) { store.setUnread(conversation.id, false) }
        dock = OfficeDock(slot: index)
    }

    /// La persona retoma un trabajo previo: ese chat pasa a ser el de su agente.
    private func choose(_ id: UUID, slot index: Int) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        if assignments.conversation(in: slot.id) != id, let chat = store.conversations.first(where: { $0.id == id }) {
            assignments.append(OfficeLine(role: .note, text: "\(name(of: slot)) retoma «\(chat.title)» con \(chat.provider.title)."), slot: slot.id)
        }
        assignments.assign(id, to: slot.id)
        openChat(slot: index)
    }

    /// Un encargo nuevo con el proveedor y el modelo elegidos (por defecto, los últimos): se abre el chat con la persona, que
    /// deja el trabajo anterior; se levanta al recibir el primer mensaje, y el agente se crea con su primer encargo.
    private func startNew(slot index: Int, provider: ChatProvider? = nil, model: String? = nil) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        let choice = provider.map { OfficeAssignments.ModelChoice(provider: $0, model: model ?? "") } ?? lastChoice
        assignments.remember(provider: choice.provider, model: choice.model)
        workerChoice[slot.id] = choice
        if assignments.conversation(in: slot.id) != nil || !assignments.chat(in: slot.id).isEmpty {
            assignments.clear(slot: slot.id)
            assignments.clearChat(slot: slot.id)
        }
        assignments.setLeader(nil, for: slot.id)
        narration[slot.id] = nil
        openChat(slot: index)
    }

    // MARK: - Avatares

    /// Los personajes y personas de los mods activos (en Light y en el iPhone no hay: solo los de serie).
    private func applyMods() {
        let mods = store.officeMods
        avatars.configure(characters: OfficeCharacter.available(mods: mods.characters), defaults: mods.slotDefaults)
        personas.mods = mods.personas
        syncAvatars()
    }

    /// Pone a cada puesto el modelo que le toca (el elegido, el que da un mod o el de siempre) si no lo lleva ya. Si el modelo de
    /// un mod no carga, el puesto se queda con el de serie y el error sale con los de personalización.
    private func syncAvatars() {
        guard stage.state == .ready else { return }
        for (index, slot) in slots.enumerated() {
            let avatar = avatars.avatar(for: slot), modelURL = avatars.character(avatar)?.modelURL
            let wanted = avatar + "|" + (modelURL?.path ?? ""), original = slot.file + "|"
            guard appliedAvatars[slot.id, default: original] != wanted else { continue }
            appliedAvatars[slot.id] = wanted
            Task {
                guard let message = await stage.setAvatar(avatar, forSlot: index, modelURL: modelURL) else { return }
                appliedAvatars[slot.id] = original
                store.officeReport(message)
            }
        }
    }

    private func chooseAvatar(_ avatar: String, slot index: Int) {
        guard slots.indices.contains(index) else { return }
        choosingAvatar = nil
        avatars.choose(avatar, for: slots[index])
        syncAvatars()
    }

    // MARK: - Ver pantalla

    /// La cámara se pone justo delante del monitor del personaje, que se aparta para no taparlo; al llegar, en el monitor
    /// aparece el chat tal cual se ve en el modo Normal, para leerlo y seguir escribiendo.
    private func viewScreen(_ index: Int) {
        guard slots.indices.contains(index), stage.screenFrame(slot: index) != nil else { return }
        closeDock()
        if let conversation = conversation(in: slots[index]) {
            if store.selectedID != conversation.id { store.select(conversation.id) }
            store.setUnread(conversation.id, false)
        }
        screenReady = false
        withAnimation(.easeOut(duration: 0.3)) { viewing = index }
        focusScreen(index)
        for (other, actor) in stage.actors.enumerated() { actor.concealed = other == index }
        // La vista real se pone encima cuando la cámara se detiene. En vivo, el monitor ya muestra lo mismo al mismo tamaño,
        // así que aparece sin fundido: solo pasa a poder tocarse. Con el resumen ligero sí se funde.
        let live = graphics.quality.liveScreens && OfficeLiveScreen.isAvailable
        Task {
            for _ in 0..<60 where !camera.isSettled {
                try? await Task.sleep(for: .milliseconds(50))
                guard viewing == index else { return }
            }
            guard viewing == index else { return }
            if live { screenReady = true } else { withAnimation(.easeOut(duration: 0.3)) { screenReady = true } }
        }
    }

    /// El tamaño en puntos que tendrá el cristal de un monitor al mirarlo de cerca (el mismo cálculo que el encuadre de la
    /// cámara: la pantalla llena el ancho o el alto de la vista, con su margen).
    private func closeUpSize(_ index: Int) -> CGSize? {
        guard let frame = stage.screenFrame(slot: index), frame.size.y > 0, sceneSize.width > 0, sceneSize.height > 0 else { return nil }
        let aspect = CGFloat(frame.size.x / frame.size.y)
        let width = min(sceneSize.width, sceneSize.height * aspect) / CGFloat(OfficeCamera.closeUpMargin)
        return CGSize(width: width.rounded(), height: (width / aspect).rounded())
    }

    /// El cristal del monitor en la vista, ya con la cámara delante.
    private func screenRect(_ index: Int) -> CGRect? {
        guard let frame = stage.screenFrame(slot: index) else { return nil }
        let up = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(frame.facing, up))
        let corners = [(-1, -1), (-1, 1), (1, -1), (1, 1)].compactMap { x, y in
            camera.projectGoal(frame.center + right * frame.size.x / 2 * Float(x) + up * frame.size.y / 2 * Float(y), in: sceneSize)
        }
        guard corners.count == 4, let minX = corners.map(\.x).min(), let maxX = corners.map(\.x).max(),
              let minY = corners.map(\.y).min(), let maxY = corners.map(\.y).max(), maxX - minX > 200, maxY - minY > 120 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func focusScreen(_ index: Int) {
        guard let frame = stage.screenFrame(slot: index) else { return }
        camera.focus(screen: frame.center, facing: frame.facing, size: frame.size, view: sceneSize)
    }

    private func leaveScreen() {
        screenReady = false
        camera.leaveFocus()
        for actor in stage.actors { actor.concealed = false }
        withAnimation(.easeOut(duration: 0.25)) { viewing = nil }
    }

    /// Se cierra el panel sin enviar nada: la persona sigue donde estaba.
    private func closeDock() {
        dock = nil
    }

    /// El agente deja de trabajar: se detiene si estaba ejecutando y su personaje vuelve al sofá.
    private func stopWorking(slot index: Int) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        if let conversation = conversation(in: slot), store.statuses[conversation.id]?.isActive == true { store.stop(conversation.id) }
        assignments.setWorking(false, slot: slot.id)
        assignments.setLeader(nil, for: slot.id)
        narration[slot.id] = nil
        dock = nil
    }

    // MARK: - Capas

    private var sidebarButton: some View {
        Button(action: onShowSidebar) { Image(systemName: "sidebar.left").font(.system(size: 13, weight: .medium)) }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
            .frame(width: 30, height: 30)
            .background(.black.opacity(0.45), in: Circle())
            .padding(.top, 10).padding(.leading, 80)
            .help("Mostrar la barra lateral")
    }

    /// Las burbujas de los personajes, ancladas a su cabeza: se mueven con la cámara.
    @ViewBuilder private var anchoredOverlay: some View {
        if stage.state == .ready, viewing == nil {
            TimelineView(.animation(minimumInterval: graphics.quality.hudInterval)) { _ in
                ZStack {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                        let conversation = conversation(in: slot)
                        let said = chess.involves(index) ? chess.said[index] : cards.involves(index) ? cards.said[index] : talk.involves(index) ? talk.said[index] : sketch.involves(index) ? sketch.said[index] : (assignments.working.contains(slot.id) ? narration[slot.id] : nil)
                        if conversation != nil || said != nil, stage.actors.indices.contains(index),
                           let point = camera.projectCurrent(stage.actors[index].headPosition, in: sceneSize) {
                            VStack(spacing: 6) {
                                if let said { OfficeSpeechBubble(text: said).transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity)) }
                                if let conversation {
                                    let status = store.statuses[conversation.id] ?? .idle
                                    OfficeModelBubble(store: store, conversation: conversation, status: status,
                                                      badge: badge(for: conversation, status: status, slot: index),
                                                      onBadge: { openChat(slot: index) })
                                }
                            }
                            .modifier(OfficeAnchor(point: point, lift: 12,
                                                   size: CGSize(width: said == nil ? 190 : 260, height: (said == nil ? 0 : 104) + (conversation == nil ? 0 : 34)),
                                                   bounds: sceneSize))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if let actions, stage.actors.indices.contains(actions.slot),
                       let chest = camera.projectCurrent(stage.actors[actions.slot].chestPosition, in: sceneSize) {
                        OfficePillMenu(items: pills(for: actions), anchor: chest, bounds: sceneSize)
                            .id(actions)
                    }
                    if let index = choosingAvatar, slots.indices.contains(index), stage.actors.indices.contains(index),
                       let chest = camera.projectCurrent(stage.actors[index].chestPosition, in: sceneSize) {
                        OfficeAvatarPicker(
                            characters: avatars.characters,
                            current: avatars.avatar(for: slots[index]),
                            taken: Set(slots.indices.filter { $0 != index }.map { avatars.avatar(for: slots[$0]) }),
                            anchor: chest, bounds: sceneSize,
                            onPick: { chooseAvatar($0, slot: index) }, onClose: { choosingAvatar = nil }
                        )
                    }
                    if let index = settingUpCards, slots.indices.contains(index), stage.actors.indices.contains(index),
                       let chest = camera.projectCurrent(stage.actors[index].chestPosition, in: sceneSize) {
                        OfficeCardSetupCard(
                            me: name(of: slots[index]), anchor: chest, bounds: sceneSize,
                            free: slots.indices.filter { isFree(slots[$0]) }.count,
                            onStart: { startCards($0, with: index) },
                            onClose: { settingUpCards = nil }
                        )
                    }
                    if let index = settingUpChess, slots.indices.contains(index), stage.actors.indices.contains(index),
                       let chest = camera.projectCurrent(stage.actors[index].chestPosition, in: sceneSize) {
                        OfficeChessSetupCard(
                            me: .init(id: index, name: name(of: slots[index])),
                            rivals: slots.indices.filter { $0 != index && isFree(slots[$0]) }.map { .init(id: $0, name: name(of: slots[$0])) },
                            anchor: chest, bounds: sceneSize,
                            versusMe: versusSetup,
                            onStart: { white, black in
                                settingUpChess = nil
                                let names = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($0.offset, name(of: $0.element)) })
                                chess.brains = Dictionary(uniqueKeysWithValues: slots.enumerated().compactMap { entry in brain(of: entry.element).map { (entry.offset, $0) } })
                                if versusSetup {
                                    // El lado con puesto -1 es el usuario.
                                    let (character, color) = white.slot >= 0 ? (white, ChessColor.white) : (black, ChessColor.black)
                                    chess.start(against: .init(slot: character.slot, master: character.master, color: color), as: Self.playerName,
                                                stage: stage, names: names, lightMode: { store.lightModeEnabled })
                                    return
                                }
                                chess.start(white: .init(slot: white.slot, master: white.master, color: .white),
                                            black: .init(slot: black.slot, master: black.master, color: .black),
                                            stage: stage, names: Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($0.offset, name(of: $0.element)) }),
                                            lightMode: { store.lightModeEnabled })
                            },
                            onClose: { settingUpChess = nil }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Cartas

    /// Sienta a la mesa al personaje pulsado y, si el juego lo pide, a otro libre; el usuario se les une cuando están sentados.
    private func startCards(_ game: OfficeCardSession.Game, with index: Int) {
        settingUpCards = nil
        let others = slots.indices.filter { $0 != index && isFree(slots[$0]) }
        let chosen = [index] + others.prefix(game.opponents - 1)
        guard chosen.count == game.opponents else { return }
        let people = chosen.map { OfficeCardSession.Person(slot: $0, name: name(of: slots[$0]), profile: persona(of: slots[$0])?.profile, brain: brain(of: slots[$0])) }
        cards.start(game, with: people, as: Self.playerName, stage: stage, lightMode: { store.lightModeEnabled })
    }

    /// Sentado a la mesa de cartas, la cámara pasa a su silla (puede girar y acercarse); al levantarse, vuelve a la sala.
    private func moveCameraToCardSeat(_ seated: Bool) {
        guard seated else {
            camera.leaveFocus()
            return
        }
        actions = nil
        choosingAvatar = nil
        closeDock()
        if viewing != nil { leaveScreen() }
        if let pose = stage.chess?.tablePose(for: "white") { camera.seat(pose) }
    }

    @ViewBuilder private var cardHUD: some View {
        if cards.humanSeated, cards.phase != .idle, viewing == nil { OfficeCardHUD(session: cards) }
    }

    /// La mano (en el Mentiroso) y las decisiones del usuario.
    @ViewBuilder private var cardControls: some View {
        if cards.humanSeated, cards.phase != .idle, viewing == nil {
            VStack(spacing: 10) {
                if cards.game == .liar { OfficeCardHand(session: cards) }
                OfficeCardActions(session: cards)
            }
            .padding(.bottom, 18)
        }
    }

    @ViewBuilder private var cardDock: some View {
        if cards.humanSeated, cards.phase != .idle, viewing == nil {
            OfficeCardDock(session: cards,
                           onStandUp: { OfficeSound.back.play(); cards.standUp() },
                           onResetView: {
                               OfficeSound.select.play()
                               if let pose = stage.chess?.tablePose(for: "white") { camera.seat(pose) }
                           },
                           onQuit: { OfficeSound.back.play(); cards.stop() })
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    /// Levantado de la mesa de cartas con la partida en marcha: un botón para volver (avisa si le toca decidir).
    @ViewBuilder private var cardReturn: some View {
        if cards.game != nil, !cards.humanSeated, cards.phase == .playing || cards.phase == .finished, viewing == nil {
            OfficeTableReturnButton(title: "Volver a la mesa", subtitle: cards.prompt != nil ? "Te toca decidir" : (cards.hud.first ?? "La partida sigue"),
                                    hot: cards.prompt != nil) {
                OfficeSound.select.play()
                cards.sit()
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - Ajedrez contra el usuario

    /// Cómo se llama quien juega: el nombre de su cuenta del Mac.
    private static var playerName: String {
        #if os(macOS)
        NSFullUserName().split(separator: " ").first.map(String.init) ?? "Tú"
        #else
        "Tú"
        #endif
    }

    /// Sentado a la mesa, la cámara pasa a su silla; al levantarse, vuelve a la sala donde estuviera.
    private func moveCameraToChessSeat(_ seated: Bool) {
        guard seated else {
            camera.leaveFocus()
            return
        }
        actions = nil
        choosingAvatar = nil
        closeDock()
        if viewing != nil { leaveScreen() }
        if let color = chess.human, let pose = stage.chess?.cameraPose(for: color) { camera.seat(pose) }
    }

    private var chessOpponent: String {
        chess.players.first.flatMap { slots.indices.contains($0.slot) ? name(of: slots[$0.slot]) : nil } ?? "Tu rival"
    }

    /// Las casillas del tablero, para mover las piezas con el ratón.
    @ViewBuilder private var chessBoard: some View {
        if chess.humanSeated, viewing == nil, let set = stage.chess {
            OfficeChessBoardOverlay(game: chess, set: set, camera: camera, size: sceneSize, interval: graphics.quality.hudInterval)
        }
    }

    /// Los controles de la partida (botón de la charla, levantarse, recolocar la vista y abandonar), mientras el usuario está sentado.
    @ViewBuilder private var chessPanel: some View {
        if chess.humanSeated, chess.phase != .idle, viewing == nil {
            OfficeChessDock(game: chess, opponent: chessOpponent,
                            onStandUp: { OfficeSound.back.play(); chess.standUp(stage: stage) },
                            onResetView: {
                                OfficeSound.select.play()
                                if let color = chess.human, let pose = stage.chess?.cameraPose(for: color) { camera.seat(pose) }
                            },
                            onQuit: { OfficeSound.back.play(); chess.stop(stage: stage) },
                            onSend: { chess.send($0, lightMode: { store.lightModeEnabled }) })
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    /// Levantado de la mesa con la partida en marcha: un botón para volver a sentarse (avisa si le toca mover).
    @ViewBuilder private var chessReturn: some View {
        if chess.human != nil, !chess.humanSeated, chess.phase == .playing || chess.phase == .finishing, viewing == nil {
            OfficeChessReturnButton(game: chess, opponent: chessOpponent) {
                OfficeSound.select.play()
                chess.sit(stage: stage)
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// El chat real (el mismo del modo Normal) encajado en el cristal del monitor que se mira.
    @ViewBuilder private var screenContent: some View {
        if let viewing, screenReady, slots.indices.contains(viewing), let conversation = conversation(in: slots[viewing]),
           let rect = screenRect(viewing) {
            // Igual que se dibuja en el monitor (mismo tamaño y fondo), para que al aparecer no cambie nada.
            let size = closeUpSize(viewing) ?? rect.size
            dockContent(.agent(conversation.id))
                .frame(width: size.width, height: size.height)
                .background(JackPalette.canvas)
                .clipped()
                .position(x: rect.midX, y: rect.midY)
                .transition(graphics.quality.liveScreens && OfficeLiveScreen.isAvailable ? .identity : .opacity)
        }
    }

    /// Mientras se mira una pantalla: quién la usa y volver a la sala. Esc se deja al chat, como en el modo Normal.
    @ViewBuilder private var screenOverlay: some View {
        if let viewing, slots.indices.contains(viewing) {
            let slot = slots[viewing]
            HStack(spacing: 6) {
                Button(action: leaveScreen) {
                    Label("Volver a la oficina", systemImage: "chevron.left")
                }
                .help("Volver a la oficina")
                Text(name(of: slot)).font(.office(12.5, .bold)).foregroundStyle(.white.opacity(0.6)).padding(.trailing, 8)
            }
            .buttonStyle(OfficeGlassButtonStyle())
            .padding(5)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            .padding(.top, 14)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// El aviso sobre un personaje: verde si contestó, amarillo si necesita algo del usuario, rojo si falló.
    private func badge(for conversation: ChatConversation, status: ChatStatus, slot index: Int) -> OfficeBadge? {
        switch status {
        case .waiting: return .needsYou
        case .failed: return .failed
        case .idle where conversation.hasUnread == true && dock?.slot != index: return .replied
        default: return nil
        }
    }

    @ViewBuilder private var dockOverlay: some View {
        if let dock, slots.indices.contains(dock.slot) {
            let slot = slots[dock.slot]
            let conversation = conversation(in: slot)
            let status = conversation.map { store.statuses[$0.id] ?? .idle }
            OfficeColleagueView(
                name: name(of: slot),
                tool: tool(for: slot),
                status: status,
                lines: assignments.chat(in: slot.id),
                thinking: thinking.contains(slot.id),
                canViewScreen: conversation != nil && assignments.working.contains(slot.id),
                working: assignments.working.contains(slot.id) || status?.isActive == true,
                previous: store.conversations.filter { $0.parentID == nil }.sorted { $0.updatedAt > $1.updatedAt }
                    .map { OfficeChat(id: $0.id, title: $0.title, project: URL(fileURLWithPath: $0.projectPath).lastPathComponent,
                                      status: store.statuses[$0.id] ?? .idle, current: $0.id == conversation?.id) },
                mode: Binding(get: { dock.mode }, set: { self.dock?.mode = $0 }),
                onSend: { talk($0, slot: dock.slot) },
                onViewScreen: { viewScreen(dock.slot) },
                onChoose: { choose($0, slot: dock.slot) },
                onNewJob: { startNew(slot: dock.slot) },
                onStopWork: { stopWorking(slot: dock.slot) },
                onClose: closeDock
            )
            .id(slot.id)
            .padding(.bottom, 14).padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: dock.mode)
        }
    }
}

// MARK: - Botones

private struct OfficeGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.office(12.5, .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.white.opacity(configuration.isPressed ? 0.22 : 0.1), in: Capsule())
            .contentShape(Capsule())
    }
}

// MARK: - Burbujas

/// La tipografía de la oficina: redondeada, como los menús del juego.
extension Font {
    static func office(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// El naranja de las burbujas.
private enum OfficeOrange {
    static let top = Color(red: 1.0, green: 0.66, blue: 0.27)
    static let bottom = Color(red: 0.96, green: 0.45, blue: 0.09)
    static var gradient: LinearGradient { LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom) }
}

/// Coloca una burbuja con su pico justo encima de un punto de la vista.
private struct OfficeAnchor: ViewModifier {
    let point: CGPoint
    let lift: CGFloat
    /// Tamaño aproximado de la burbuja y de la vista: la burbuja se desplaza lo justo para verse siempre entera.
    var size = CGSize(width: 180, height: 40)
    var bounds = CGSize(width: 1000, height: 700)

    func body(content: Content) -> some View {
        let x = min(max(point.x, size.width / 2 + 10), max(size.width / 2 + 10, bounds.width - size.width / 2 - 10))
        let y = min(max(point.y, size.height + lift + 10), max(size.height + lift + 10, bounds.height - 10))
        content
            .fixedSize()
            .alignmentGuide(.leading) { $0.width / 2 }
            .alignmentGuide(.top) { $0.height + lift }
            .offset(x: x, y: y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// El aviso de un personaje.
enum OfficeBadge {
    case replied, needsYou, failed

    var color: Color {
        switch self {
        case .replied: Color(red: 0.2, green: 0.8, blue: 0.4)
        case .needsYou: Color(red: 1, green: 0.78, blue: 0.1)
        case .failed: Color(red: 0.95, green: 0.25, blue: 0.22)
        }
    }

    var symbol: String {
        switch self {
        case .replied: "checkmark"
        case .needsYou: "questionmark"
        case .failed: "exclamationmark"
        }
    }

    var help: String {
        switch self {
        case .replied: "Contestó: pulsa para ver la respuesta"
        case .needsYou: "Necesita algo de ti: pulsa para verlo"
        case .failed: "Falló: pulsa para ver qué pasó"
        }
    }
}

/// Una burbuja de diálogo naranja con su pico hacia abajo.
private struct OfficeBubble<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(spacing: -1) {
            content
                .background(OfficeOrange.gradient, in: RoundedRectangle(cornerRadius: JackPalette.radius(17), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: JackPalette.radius(17), style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 1.6))
            OfficeTail()
                .fill(OfficeOrange.bottom)
                .overlay(OfficeTail().stroke(.white.opacity(0.7), lineWidth: 1.6))
                .frame(width: 16, height: 9)
        }
        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
    }
}

private struct OfficeTail: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// Sobre un personaje con agente: el modelo con el que trabaja, que se cambia con un toque,
/// y su aviso (verde, amarillo o rojo) cuando hay algo que ver.
private struct OfficeModelBubble<Host: OfficeHost>: View {
    @ObservedObject var store: Host
    let conversation: ChatConversation
    let status: ChatStatus
    let badge: OfficeBadge?
    let onBadge: () -> Void

    private var choices: [ChatModelChoice] { store.modelChoices(for: conversation.provider) }
    private var title: String { choices.first { $0.id == conversation.model }?.title ?? (conversation.model.isEmpty ? "Modelo" : conversation.model) }

    var body: some View {
        OfficeBubble {
            Menu {
                ForEach(choices) { choice in
                    Button {
                        store.updateSettings(id: conversation.id, model: choice.id, effort: conversation.effort)
                    } label: {
                        if choice.id == conversation.model { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(title).font(.office(12.5, .bold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .heavy)).opacity(0.85)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(status.isActive)
            .help(status.isActive ? "Detén el agente para cambiar de modelo" : "Cambiar el modelo de \(conversation.title)")
        }
        .overlay(alignment: .topTrailing) {
            if let badge {
                Button(action: onBadge) {
                    Image(systemName: badge.symbol).font(.system(size: 9, weight: .black)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(badge.color, in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                }
                .buttonStyle(.plain).help(badge.help)
                .offset(x: 9, y: -9)
            }
        }
    }
}

/// Lo que cuenta el agente, en un bocadillo blanco sobre su personaje. Si no cabe en cuatro líneas, «Ver completo» lo abre entero.
private struct OfficeSpeechBubble: View {
    let text: String
    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    @State private var showingAll = false

    private static let ink = Color(red: 0.13, green: 0.12, blue: 0.16)
    private var truncated: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(spacing: -1) {
            VStack(alignment: .leading, spacing: 5) {
                label
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                    // El mismo texto sin límite de líneas, invisible, para saber si se ha cortado.
                    .background(alignment: .topLeading) {
                        label
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                    }
                if truncated {
                    Button { showingAll = true } label: {
                        Text("Ver completo")
                            .font(.office(11, .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(OfficeOrange.gradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showingAll, arrowEdge: .top) {
                        ScrollView {
                            Text(text)
                                .font(.office(13, .medium))
                                .multilineTextAlignment(.leading)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                        .frame(width: 380)
                        .frame(maxHeight: 420)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.white, in: RoundedRectangle(cornerRadius: JackPalette.radius(14), style: .continuous))
            OfficeTail().fill(.white).frame(width: 14, height: 8)
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .help(truncated ? "" : text)
    }

    private var label: some View {
        Text(text)
            .font(.office(12, .medium))
            .foregroundStyle(Self.ink)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 240, alignment: .leading)
    }
}

// MARK: - Estado

struct OfficeStatusPill: View {
    let status: ChatStatus

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var title: String {
        switch status {
        case .idle: "Libre"
        case .queued: "En cola"
        case .running: "Trabajando"
        case .waiting: "Te espera"
        case .failed: "Error"
        }
    }

    private var color: Color {
        switch status {
        case .idle: JackPalette.muted
        case .queued: JackPalette.amber
        case .running: JackPalette.green
        case .waiting: JackPalette.blue
        case .failed: JackPalette.red
        }
    }
}

// MARK: - Acciones al estilo de Los Sims

/// Una acción de las que salen alrededor de un personaje.
struct OfficePill {
    enum Tint { case orange, blue, purple, teal, gray }

    var title: String
    var symbol: String
    var tint: Tint
    var back = false
    var action: () -> Void

    init(title: String, symbol: String, tint: Tint, back: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.back = back
        self.action = action
    }
}

/// Las acciones de un personaje: píldoras blancas con letra azul oscura repartidas a los lados del pecho y una arriba, como el
/// menú de interacción de Los Sims. Cada una suena al abrirse, al pasar el ratón y al elegirla.
private struct OfficePillMenu: View {
    let items: [OfficePill]
    let anchor: CGPoint
    let bounds: CGSize

    @State private var shown = false
    @State private var hovered: Int?

    var body: some View {
        // Las píldoras salen a ambos lados del pecho: se deja sitio para las más anchas.
        let margin = min(320, bounds.width / 2)
        let cx = min(max(anchor.x, margin), max(margin, bounds.width - margin))
        let cy = min(max(anchor.y, 120), max(120, bounds.height - 90 - CGFloat((items.count / 2) * 44)))
        ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                pill(item, index: index)
                    .modifier(OfficePillPlace(index: index, center: CGPoint(x: cx, y: cy)))
                    .scaleEffect(shown ? (hovered == index ? 1.05 : 1) : 0.5)
                    .opacity(shown ? 1 : 0)
                    .animation(.spring(response: 0.3, dampingFraction: 0.72).delay(Double(index) * 0.035), value: shown)
                    .animation(.spring(response: 0.22, dampingFraction: 0.75), value: hovered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { shown = true }
    }

    private func pill(_ item: OfficePill, index: Int) -> some View {
        Button {
            (item.back ? OfficeSound.back : OfficeSound.select).play()
            item.action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: item.symbol)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 21, height: 21)
                    .background(color(item.tint), in: Circle())
                Text(item.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.11, green: 0.25, blue: 0.46))
                    .lineLimit(1)
            }
            .padding(.leading, 5).padding(.trailing, 14).padding(.vertical, 4)
            .background(Capsule().fill(hovered == index ? Color(red: 0.88, green: 0.95, blue: 1) : .white))
            .overlay(Capsule().strokeBorder(Color(red: 0.74, green: 0.8, blue: 0.88), lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { if hovered != index { OfficeSound.hover.play() }; hovered = index } else if hovered == index { hovered = nil }
        }
    }

    private func color(_ tint: OfficePill.Tint) -> Color {
        switch tint {
        case .orange: Color(red: 0.98, green: 0.55, blue: 0.14)
        case .blue: Color(red: 0.22, green: 0.55, blue: 0.95)
        case .purple: Color(red: 0.55, green: 0.38, blue: 0.9)
        case .teal: Color(red: 0.14, green: 0.7, blue: 0.7)
        case .gray: Color(red: 0.55, green: 0.6, blue: 0.68)
        }
    }
}

/// Coloca una píldora respecto al pecho del personaje: la primera arriba, las demás a los lados en filas.
private struct OfficePillPlace: ViewModifier {
    let index: Int
    let center: CGPoint

    func body(content: Content) -> some View {
        let stagger: [CGFloat] = [0, -14, 26]
        if index == 0 {
            content.fixedSize()
                .alignmentGuide(.leading) { $0.width / 2 }.alignmentGuide(.top) { $0.height / 2 }
                .offset(x: center.x, y: center.y - 78)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let side = (index - 1) % 2 == 0 ? -1.0 : 1.0
            let row = (index - 1) / 2
            let offset = stagger[row % 3]
            content.fixedSize()
                // Las de la izquierda quedan con su borde derecho junto al personaje; las de la derecha, con el izquierdo.
                .alignmentGuide(.leading) { side < 0 ? $0.width : 0 }
                .alignmentGuide(.top) { $0.height / 2 }
                .offset(x: center.x + CGFloat(side) * (62 + (side < 0 ? -offset : offset)), y: center.y - 22 + CGFloat(row) * 42)
                // Cada píldora en su propio marco: si no, las de la izquierda ensanchan el grupo y lo desplazan.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
