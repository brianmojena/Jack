import Foundation
import JackCore

/// En la Mac, los agentes de la oficina son los chats de Jack.
extension ChatStore: OfficeHost {
    var officeUsage: ProviderUsage? { usage[.claude] }

    var officeMods: OfficeMods {
        guard !lightModeEnabled else { return .none }
        let center = customization
        return OfficeMods(characters: center.officeCharacters.map { OfficeCharacter(id: $0.id, name: $0.name, modelURL: $0.modelURL, thumbnailURL: $0.thumbnailURL) },
                          slotDefaults: center.officeSlotDefaults, personas: center.officePersonas)
    }

    func officeReport(_ message: String) {
        guard !lightModeEnabled else { return }
        customization.reportOfficeError(message)
    }

    func officeCreate(_ task: String, provider: ChatProvider, model: String?) async -> UUID? {
        createLocating(task, provider: provider, model: model, projects: ProjectIndex.shared.ordered(recent: recentProjects))
    }

    func officeSend(_ text: String, to id: UUID) {
        send(text, to: id)
    }

    /// Las carpetas de proyecto usadas hace poco, para que Jack sitúe los encargos nuevos.
    private var recentProjects: [String] {
        var seen = Set<String>()
        var paths = conversations.sorted { $0.updatedAt > $1.updatedAt }.map(\.projectPath)
        if let last = UserDefaults.standard.string(forKey: "lastProjectPath") { paths.append(last) }
        return paths.filter { $0 != ProjectLocator.unplacedFolder && FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }
    }
}
