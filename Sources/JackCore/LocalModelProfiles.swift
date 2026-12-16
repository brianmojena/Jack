import Foundation
import Security

/// A model served by your own machine (oMLX, LM Studio, vLLM…) that Claude Code talks to through the Anthropic API.
/// One profile has one or more addresses that reach the same server (LAN, VPN, the internet…), tried in order,
/// and a single API key shared by all of them. Normal mode only.
public struct LocalModelProfile: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var name: String
    /// The model name the server expects.
    public var model: String
    /// Addresses of the same server, in the order they are tried.
    public var addresses: [String]

    public init(id: String = UUID().uuidString, name: String = "", model: String = "", addresses: [String] = [""]) {
        self.id = id; self.name = name; self.model = model; self.addresses = addresses
    }

    /// Prefix of the conversation model ids that point at a profile.
    public static let idPrefix = "local:"
    public static let storageKey = "claude.localModelProfiles"

    public var modelID: String { Self.idPrefix + id }
    public var title: String { (name.isEmpty ? model : name) + " · local" }

    public static func profileID(from modelID: String) -> String? {
        modelID.hasPrefix(idPrefix) ? String(modelID.dropFirst(idPrefix.count)) : nil
    }

    public static func load(defaults: UserDefaults = .standard) -> [LocalModelProfile] {
        guard let data = defaults.data(forKey: storageKey), let list = try? JSONDecoder().decode([LocalModelProfile].self, from: data) else { return [] }
        return list
    }

    public static func save(_ list: [LocalModelProfile], defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(list), forKey: storageKey)
    }

    public static func profile(forModelID modelID: String, defaults: UserDefaults = .standard) -> LocalModelProfile? {
        guard let id = profileID(from: modelID) else { return nil }
        return load(defaults: defaults).first { $0.id == id }
    }

    /// The server root Claude Code needs: it appends `/v1/messages` itself.
    public static func baseURL(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/v1") { text.removeLast(3) }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme), url.host?.isEmpty == false else { return nil }
        return text
    }

    public var urls: [String] { addresses.compactMap(Self.baseURL) }
}

public enum LocalModelKeychain {
    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.jack.local-model", kSecAttrAccount as String: id]
    }
    public static func key(for id: String) -> String? {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    /// An empty key removes it.
    public static func setKey(_ key: String, for id: String) {
        SecItemDelete(query(id) as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var item = query(id)
        item[kSecValueData as String] = Data(trimmed.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// What Claude Code needs to talk to a profile: the URL that answered and the environment to launch with.
public struct LocalModelEndpoint: Equatable {
    public var baseURL: String
    public var model: String
    public var apiKey: String

    /// The environment that points Claude Code at the server. Every model alias is mapped to the local model, so the
    /// helper requests Claude Code makes on its own (titles, summaries) do not ask the server for a Claude model.
    public var environment: [String: String] {
        ["ANTHROPIC_BASE_URL": baseURL,
         "ANTHROPIC_AUTH_TOKEN": apiKey.isEmpty ? "local" : apiKey,
         "ANTHROPIC_DEFAULT_OPUS_MODEL": model, "ANTHROPIC_DEFAULT_SONNET_MODEL": model, "ANTHROPIC_DEFAULT_HAIKU_MODEL": model,
         "ANTHROPIC_SMALL_FAST_MODEL": model,
         "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"]
    }

    public enum ResolveError: LocalizedError {
        case missing, noURL(String), unreachable(String, [String])
        public var errorDescription: String? {
            switch self {
            case .missing: "El modelo local ya no existe en Ajustes."
            case .noURL(let name): "«\(name)» no tiene una URL válida. Revísala en Ajustes."
            case .unreachable(let name, let urls): "«\(name)» no responde en \(urls.joined(separator: " ni en ")). Comprueba que el servidor está encendido y que estás en esa red."
            }
        }
    }

    private static var cache: [String: (url: String, date: Date)] = [:]

    /// The first URL of the profile that answers, trying the one that worked last first. Any HTTP reply counts
    /// (a 401 still proves the server is there). The choice is kept for 30 seconds so each message does not probe.
    public static func resolve(_ profile: LocalModelProfile, probe: (String) async -> Bool = Self.reachable) async throws -> LocalModelEndpoint {
        let urls = profile.urls
        guard !urls.isEmpty else { throw ResolveError.noURL(profile.title) }
        let key = LocalModelKeychain.key(for: profile.id) ?? ""
        if let hit = cache[profile.id], urls.contains(hit.url), Date().timeIntervalSince(hit.date) < 30 {
            return LocalModelEndpoint(baseURL: hit.url, model: profile.model, apiKey: key)
        }
        for url in urls where await probe(url) {
            cache[profile.id] = (url, Date())
            return LocalModelEndpoint(baseURL: url, model: profile.model, apiKey: key)
        }
        cache[profile.id] = nil
        throw ResolveError.unreachable(profile.title, urls)
    }

    public static func reachable(_ base: String) async -> Bool {
        guard let url = URL(string: base + "/v1/models") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return response is HTTPURLResponse
        } catch { return false }
    }
}
