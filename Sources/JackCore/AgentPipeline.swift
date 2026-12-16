#if os(macOS)
import Foundation

/// A fixed chain of agents for one task (`!flujo`, Normal only). Jack runs the order, the retry limit and the
/// human approval itself, so no model can skip them.
public struct AgentPipeline: Codable, Equatable {
    public struct Step: Codable, Equatable {
        public var id: String
        public var provider: ChatProvider
        /// Nil uses the provider's default.
        public var model: String?
        public var effort: String?
        public var role: String
        /// Only these steps keep their changes.
        public var writes: Bool?
        /// Ends with a verdict; a rejection goes back to the last step that writes.
        public var gate: Bool?
        /// Sees only the task and the diff, never what the other agents said.
        public var independent: Bool?
    }
    public var maxRetries: Int?
    public var steps: [Step]

    public static let file = ".jack/flujo.json"

    public static let standard = AgentPipeline(maxRetries: 2, steps: [
        Step(id: "lider", provider: .claude, model: "opus", role: "Descompón la tarea en pasos concretos, con criterios de aceptación."),
        Step(id: "arquitectura", provider: .codex, role: "Diseña la solución y di qué archivos hay que tocar."),
        Step(id: "implementacion", provider: .claude, model: "haiku", role: "Escribe el código siguiendo el diseño.", writes: true),
        Step(id: "seguridad", provider: .codex, role: "Audita el diff en busca de vulnerabilidades. Solo lees código.", gate: true),
        Step(id: "qa", provider: .claude, model: "sonnet", role: "Ejecuta las pruebas, comprueba los casos límite y reporta fallos.", gate: true),
        Step(id: "revision", provider: .claude, model: "opus", role: "Revisa si el diff cumple la tarea y es correcto.", gate: true, independent: true),
    ])

    /// The project's own flow, or the standard one when it has none. A broken file is an error, never ignored.
    public static func load(project: String) throws -> AgentPipeline {
        let url = URL(fileURLWithPath: project).appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return standard }
        let flow = try JSONDecoder().decode(AgentPipeline.self, from: Data(contentsOf: url))
        try flow.validate()
        return flow
    }

    func validate() throws {
        guard !steps.isEmpty, Set(steps.map(\.id)).count == steps.count else { throw Failure("Los pasos necesitan un id único.") }
        guard (0...5).contains(maxRetries ?? 2) else { throw Failure("maxRetries va de 0 a 5.") }
        var written = false
        for step in steps {
            if step.writes == true { written = true }
            if step.gate == true && (step.writes == true || !written) { throw Failure("El paso «\(step.id)» revisa: va después de uno que escribe y no puede escribir.") }
        }
        guard written else { throw Failure("Ningún paso tiene \"writes\": true.") }
    }

    /// Anything but an explicit approval on the last line is a rejection.
    static func approved(_ reply: String) -> Bool {
        let last = reply.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return last.filter { !"*`_.#>".contains($0) }.trimmingCharacters(in: .whitespaces).uppercased() == "VEREDICTO: APROBADO"
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}

// shortcut: kept in memory; after a restart the branch is still there but must be merged by hand.
struct PipelineRun {
    var task: Task<Void, Never>?
    var agent: UUID?
    var worktree: GitWorktree?
    var source = ""
    /// The commit the user was shown; set while the flow waits for approval.
    var reviewedHead: String?
}

extension ChatStore {
    /// `!flujo <tarea>` | `aplicar` | `descartar` | `parar` | `plantilla`.
    func pipelineCommand(_ argument: String, in id: UUID) {
        guard !lightModeEnabled else { errorMessage = "!flujo solo está disponible en el modo Normal."; return }
        guard let chat = conversations.first(where: { $0.id == id }), chat.parentID == nil, chat.botAgentID == nil, chat.remote == nil else {
            errorMessage = "!flujo se usa en un chat principal de un proyecto local."; return
        }
        let run = pipelineRuns[id]
        switch argument {
        case "":
            jackNotice("!flujo <tarea> — ejecuta los agentes de \(AgentPipeline.file) (o el flujo estándar).\n!flujo plantilla — crea ese archivo para editarlo.\n!flujo aplicar | descartar | parar", to: id)
        case "plantilla":
            let url = URL(fileURLWithPath: chat.projectPath).appendingPathComponent(AgentPipeline.file)
            guard !FileManager.default.fileExists(atPath: url.path) else { errorMessage = "\(AgentPipeline.file) ya existe."; return }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                try encoder.encode(AgentPipeline.standard).write(to: url)
                jackNotice("Creado \(AgentPipeline.file). Haz commit o ignóralo: para aplicar un flujo, la carpeta debe estar limpia.", to: id)
            } catch { errorMessage = error.localizedDescription }
        case "parar":
            guard let run, run.task != nil else { errorMessage = "No hay un flujo en marcha."; return }
            run.task?.cancel()
            if let agent = run.agent { stop(agent) }
        case "aplicar", "descartar":
            guard let run, run.task == nil, let worktree = run.worktree, let head = run.reviewedHead else {
                errorMessage = "No hay un flujo esperando tu aprobación."; return
            }
            let apply = argument == "aplicar"
            pipelineRuns[id]?.task = Task { [weak self] in await self?.finishPipeline(id, apply: apply, worktree: worktree, source: run.source, head: head) }
        default:
            guard run?.task == nil, run?.reviewedHead == nil else { errorMessage = "Este chat ya tiene un flujo: termínalo con !flujo aplicar, descartar o parar."; return }
            let flow: AgentPipeline
            do { flow = try AgentPipeline.load(project: chat.projectPath) }
            catch { errorMessage = "\(AgentPipeline.file): \(error.localizedDescription)"; return }
            pipelineRuns[id] = PipelineRun()
            pipelineRuns[id]?.task = Task { [weak self] in await self?.runPipeline(flow, task: argument, in: id, project: chat.projectPath) }
        }
    }

    private func finishPipeline(_ id: UUID, apply: Bool, worktree: GitWorktree, source: String, head: String) async {
        do {
            if apply {
                try await WorktreeService.integrate(worktreePath: worktree.path, reviewedHead: head) { [weak self] in self?.lightModeEnabled == false }
                do { try await WorktreeService.rollbackCreated(worktree, sourcePath: source); jackNotice("Flujo aplicado a tu rama.", to: id) }
                catch { jackNotice("Flujo aplicado a tu rama. No se pudo borrar el worktree: \(error.localizedDescription)", to: id) }
            } else {
                let removed = await Git.run(["worktree", "remove", worktree.path], in: source)
                guard removed.succeeded else { throw AgentPipeline.Failure(removed.message) }
                jackNotice("Flujo descartado. La rama \(worktree.branch ?? "") se conserva por si la quieres.", to: id)
            }
            pipelineRuns[id] = nil
        } catch {
            pipelineRuns[id]?.task = nil
            jackNotice("No se pudo \(apply ? "aplicar" : "descartar"): \(error.localizedDescription)", to: id)
        }
    }

    private func runPipeline(_ flow: AgentPipeline, task: String, in id: UUID, project: String) async {
        var location = ""
        do {
            let source = try await pipelineGit(["rev-parse", "--show-toplevel"], in: project)
            let dirty = try await !pipelineGit(["status", "--porcelain"], in: source).isEmpty
            let name = "flujo-" + UUID().uuidString.prefix(8).lowercased()
            let worktree = try await WorktreeService.create(from: source, branch: "jack/\(name)", at: source + "-" + name) { [weak self] in self?.lightModeEnabled == false }
            pipelineRuns[id]?.worktree = worktree
            pipelineRuns[id]?.source = source
            location = "\nEl trabajo queda en \(worktree.path), rama \(worktree.branch ?? "")."
            jackNotice("Flujo para: \(task)\nPasos: \(flow.steps.map(\.id).joined(separator: " → ")) → tu aprobación.\(location)"
                       + (dirty ? "\nOjo: tienes cambios sin commit. Los agentes no los ven y no podrás aplicar hasta guardarlos." : ""), to: id)

            let base = worktree.head ?? ""
            var outputs: [String: String] = [:]
            var agents: [String: UUID] = [:]
            var feedback: String?
            var retries = 0
            var index = 0
            while index < flow.steps.count {
                try Task.checkCancellation()
                guard conversations.contains(where: { $0.id == id }) else { throw CancellationError() }
                let step = flow.steps[index]
                let writes = step.writes == true
                var parts = ["Tu rol (\(step.id)): \(step.role)"]
                if let feedback, writes, agents[step.id] != nil {
                    parts.append("Rechazaron tu trabajo. Corrige esto:\n\(feedback)")
                } else {
                    parts.append("Tarea original:\n\(task)")
                    if step.independent != true {
                        parts += flow.steps[..<index].compactMap { previous in outputs[previous.id].map { "Salida de «\(previous.id)»:\n\($0)" } }
                    }
                }
                if step.gate == true {
                    let diff = try await pipelineGit(["diff", "--no-ext-diff", base, "HEAD"], in: worktree.path)
                    parts.append("Diff a revisar (completo con `git diff \(base) HEAD`):\n\(diff.prefix(60_000))")
                    parts.append("Termina con una última línea exacta: «VEREDICTO: APROBADO» o «VEREDICTO: RECHAZADO». Si rechazas, explica antes qué corregir.")
                }
                if !writes { parts.append("No modifiques archivos ni hagas commits: cualquier cambio tuyo se descartará.") }

                // Writers keep their conversation to fix their own work; every other attempt starts clean.
                let agent: UUID
                if writes, let existing = agents[step.id] { agent = existing }
                else {
                    guard let created = create(projectPath: worktree.path, provider: step.provider, model: step.model, effort: step.effort,
                                               parentID: id, title: "\(name) · \(step.id)", select: false) else {
                        throw AgentPipeline.Failure("No se pudo crear el agente «\(step.id)».")
                    }
                    agent = created
                    agents[step.id] = created
                }
                let before = try await pipelineGit(["rev-parse", "HEAD"], in: worktree.path)
                pipelineRuns[id]?.agent = agent
                jackNotice("▸ \(step.id) (\(step.provider.title)\(step.model.map { " · " + $0 } ?? ""))", to: id)
                try Task.checkCancellation()
                send(parts.joined(separator: "\n\n") + "\n\n" + ChatDelegation.subAgentGuidance, to: agent)
                while isBusy(agent) {
                    try await Task.sleep(for: .milliseconds(200))
                    if lightModeEnabled { stop(agent); throw AgentPipeline.Failure("Jack cambió a Light.") }
                }
                guard statuses[agent] != .failed, let reply = lastReply(of: agent) else {
                    throw AgentPipeline.Failure("El paso «\(step.id)» no terminó: \(lastError(of: agent) ?? "sin respuesta").")
                }
                // Never commit or reset on a branch other than the one Jack created.
                guard try await pipelineGit(["symbolic-ref", "--short", "HEAD"], in: worktree.path) == worktree.branch else {
                    throw AgentPipeline.Failure("El paso «\(step.id)» cambió de rama.")
                }
                if writes {
                    _ = try await pipelineGit(["add", "-A"], in: worktree.path)
                    if try await !pipelineGit(["status", "--porcelain"], in: worktree.path).isEmpty {
                        _ = try await pipelineGit(["commit", "-m", "\(name): \(step.id)"], in: worktree.path)
                    }
                } else {
                    // shortcut: only undoes changes inside the worktree; a real sandbox needs per-provider tool limits.
                    let changed = try await !pipelineGit(["status", "--porcelain"], in: worktree.path).isEmpty
                    let moved = try await pipelineGit(["rev-parse", "HEAD"], in: worktree.path) != before
                    if changed || moved {
                        _ = try await pipelineGit(["reset", "--hard", before], in: worktree.path)
                        _ = try await pipelineGit(["clean", "-fd"], in: worktree.path)
                        jackNotice("«\(step.id)» es de solo lectura: se descartaron sus cambios.", to: id)
                    }
                }
                outputs[step.id] = reply
                if step.gate == true, !AgentPipeline.approved(reply) {
                    guard retries < flow.maxRetries ?? 2, let writer = flow.steps[..<index].lastIndex(where: { $0.writes == true }) else {
                        throw AgentPipeline.Failure("«\(step.id)» sigue rechazando tras \(retries) reintentos:\n\(reply.suffix(4_000))")
                    }
                    retries += 1
                    feedback = "De «\(step.id)»:\n\(reply)"
                    jackNotice("✗ \(step.id) rechazó. Reintento \(retries) de \(flow.maxRetries ?? 2).", to: id)
                    index = writer
                    continue
                }
                index += 1
            }

            let review = try await WorktreeService.review(worktreePath: worktree.path) { [weak self] in self?.lightModeEnabled == false }
            guard review.hasReviewedCommits else { throw AgentPipeline.Failure("El flujo terminó sin cambios.") }
            let stat = try await pipelineGit(["diff", "--stat", review.baseCommit, review.head], in: worktree.path)
            pipelineRuns[id]?.reviewedHead = review.head
            pipelineRuns[id]?.task = nil
            jackNotice("✓ Todos aprobaron. Falta tu aprobación.\n\(stat)\n\nMira el diff:\ngit -C '\(worktree.path)' diff \(review.baseCommit.prefix(10)) HEAD\n\nDespués: !flujo aplicar o !flujo descartar", to: id)
        } catch {
            pipelineRuns[id] = nil
            jackNotice((error is CancellationError ? "Flujo parado." : "Flujo detenido: \(error.localizedDescription)") + location, to: id)
        }
    }

    private func pipelineGit(_ arguments: [String], in directory: String) async throws -> String {
        let result = await Git.run(arguments, in: directory)
        guard result.succeeded else { throw AgentPipeline.Failure(result.message) }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
