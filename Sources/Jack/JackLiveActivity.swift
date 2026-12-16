import Foundation
import JackCore

extension JackActivityAttributes.ContentState {
    init(statuses: [ChatStatus]) {
        self.init()
        for status in statuses {
            switch status {
            case .running: running += 1
            case .waiting: waiting += 1
            case .queued: queued += 1
            case .idle, .failed: break
            }
        }
    }

    /// The counts, the three agents that most need a look (waiting first, then running, then queued)
    /// and the first permission that can be answered with a tap.
    @MainActor init(store: ChatStore) {
        self.init(conversations: store.conversations, statuses: store.statuses, approvals: store.approvals)
    }

    init(conversations: [ChatConversation], statuses: [UUID: ChatStatus], approvals: [UUID: [ChatApproval]]) {
        self.init(statuses: Array(statuses.values))
        func rank(_ status: ChatStatus) -> Int { status == .waiting ? 0 : status == .running ? 1 : 2 }
        let active = conversations.compactMap { chat -> (chat: ChatConversation, status: ChatStatus)? in
            guard let status = statuses[chat.id], status == .waiting || status == .running || status == .queued else { return nil }
            return (chat, status)
        }.sorted { rank($0.status) != rank($1.status) ? rank($0.status) < rank($1.status) : $0.chat.updatedAt > $1.chat.updatedAt }
        agents = active.prefix(3).map { chat, status in
            Agent(id: chat.id.uuidString, name: Self.name(of: chat), detail: Self.detail(of: chat, status: status, approval: approvals[chat.id]?.first),
                  status: status == .waiting ? .waiting : status == .running ? .running : .queued, provider: chat.provider.rawValue)
        }
        for (chat, status) in active where status == .waiting {
            // Questions and plans need the chat; a plain permission is answered here.
            guard let request = approvals[chat.id]?.first(where: { $0.questions.isEmpty && !$0.isPlan }) else { continue }
            approval = Approval(conversationID: chat.id.uuidString, approvalID: request.id, agent: chat.provider.title,
                                tool: String(request.title.prefix(40)), detail: Self.oneLine(request.detail, 110))
            break
        }
    }

    private static func name(of chat: ChatConversation) -> String {
        let title = oneLine(chat.title, 32)
        return title.isEmpty ? ProjectLocator.displayName(chat.projectPath) : title
    }

    private static func oneLine(_ text: String, _ limit: Int) -> String {
        String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(limit))
    }

    /// What the agent is doing now, as the line above its composer says it.
    private static func detail(of chat: ChatConversation, status: ChatStatus, approval: ChatApproval?) -> String {
        if status == .queued { return "En cola, esperando un espacio libre" }
        if status == .waiting { return approval.map { "Pide permiso: \(oneLine($0.title, 40))" } ?? "Espera tu respuesta" }
        guard let last = chat.messages.last, last.role != "user" else { return "Preparando respuesta" }
        switch last.role {
        case "reasoning": return "Pensando"
        case "assistant": return "Escribiendo respuesta"
        case "tool" where ["running", "inProgress", "pending"].contains(last.status):
            let tool = ToolPresentation(message: last, projectPath: chat.projectPath)
            return oneLine([tool.verb(running: true), tool.subject].filter { !$0.isEmpty }.joined(separator: " "), 60)
        default: return "Preparando el siguiente paso"
        }
    }
}

#if !SWIFT_PACKAGE
import ActivityKit
import Combine
import Foundation

@available(macOS 27.3, *)
@MainActor
final class JackLiveActivity {
    static let shared = JackLiveActivity()
    private typealias Session = Activity<JackActivityAttributes>
    private var subscription: AnyCancellable?
    private var session: Session?
    private var pending: Task<Void, Never>?
    /// The last permission shown, so a new one rings once and an updated card stays quiet.
    private var announcedApproval: String?

    func start(_ store: ChatStore) {
        guard subscription == nil else { return }
        for old in Session.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
        // The buttons on the activity answer through the same path as the ones in the chat.
        JackActivityActions.handler = { [weak store] conversation, approval, allow in
            guard let store, let id = UUID(uuidString: conversation) else { return }
            store.respond(conversationID: id, approvalID: approval, allow: allow)
        }
        // Transcripts change with every streamed word, so they are sampled instead of followed.
        subscription = Publishers.CombineLatest3(store.$statuses, store.$approvals,
                                                 store.$conversations.throttle(for: .seconds(1.5), scheduler: DispatchQueue.main, latest: true))
            .map { _ in JackActivityAttributes.ContentState(store: store) }
            .removeDuplicates()
            .sink { [weak self] state in self?.show(state) }
    }

    @discardableResult
    func stop() -> Task<Void, Never>? {
        subscription = nil
        JackActivityActions.handler = nil
        show(.init())
        return pending
    }

    private func show(_ state: JackActivityAttributes.ContentState) {
        guard state.total > 0 else {
            announcedApproval = nil
            guard let session else { return }
            self.session = nil
            pending = Task { [pending] in
                await pending?.value
                await session.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        let content = ActivityContent(state: state, staleDate: nil)
        if let session {
            let alert: AlertConfiguration? = {
                guard let approval = state.approval, approval.approvalID != announcedApproval else { return nil }
                announcedApproval = approval.approvalID
                return AlertConfiguration(title: LocalizedStringResource(stringLiteral: "\(approval.agent) pide permiso"),
                                          body: LocalizedStringResource(stringLiteral: approval.tool), sound: .default)
            }()
            if state.approval == nil { announcedApproval = nil }
            pending = Task { [pending] in
                await pending?.value
                if let alert { await session.update(content, alertConfiguration: alert) } else { await session.update(content) }
            }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                announcedApproval = state.approval?.approvalID
                session = try Session.request(attributes: .init(started: Date()), content: content)
            } catch {
                NSLog("Jack Live Activity: %@", error.localizedDescription)
            }
        }
    }
}
#endif
