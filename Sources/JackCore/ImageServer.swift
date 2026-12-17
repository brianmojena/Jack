import Foundation
import ImageIO

/// Your own image server (`POST /v1/images/generations` with `prompt`, `size` and optional `images`, answering `data[0].b64_json`)
/// as an alternative to Image Playground for the `generate_image` tool. One profile: addresses tried in order, one shared API key,
/// and an optional model name. Normal mode only.
public enum ImageServer {
    public static let backendKey = "imageServer.backend"
    public static let profileKey = "imageServer.profile"
    public static let profileID = "image-server"
    public static let backendServer = "server"

    public static func profile(defaults: UserDefaults = .standard) -> LocalModelProfile {
        if let data = defaults.data(forKey: profileKey), var saved = try? JSONDecoder().decode(LocalModelProfile.self, from: data) {
            saved.id = profileID
            return saved
        }
        return LocalModelProfile(id: profileID, name: "Imágenes", model: "", addresses: [""])
    }

    public static func save(_ profile: LocalModelProfile, defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(profile), forKey: profileKey)
    }

    /// The profile when the user chose their server and it has an address.
    public static func selected(defaults: UserDefaults = .standard) -> LocalModelProfile? {
        guard defaults.string(forKey: backendKey) == backendServer else { return nil }
        let profile = profile(defaults: defaults)
        return profile.urls.isEmpty ? nil : profile
    }

    public struct Generated { public var path: String; public var width: Int; public var height: Int }

    public enum Failure: LocalizedError {
        case http(Int, String), noImage
        public var errorDescription: String? {
            switch self {
            case .http(let status, let detail): "El servidor de imágenes respondió \(status)\(detail.isEmpty ? "" : ": " + detail)"
            case .noImage: "El servidor no devolvió ninguna imagen."
            }
        }
    }

    /// Asks the server for one image and writes it to `destination`. Returns where it ended up and its real size.
    /// The server takes sides that are multiples of 16 between 256 and 1536.
    public static func side(_ value: Int) -> Int { min(1536, max(256, (value + 8) / 16 * 16)) }

    /// `references` are image files (up to 3) the server edits according to the prompt.
    public static func generate(_ profile: LocalModelProfile, prompt: String, width: Int, height: Int, references: [String] = [], destination: URL) async throws -> Generated {
        let endpoint = try await LocalModelEndpoint.resolve(profile)
        guard let url = URL(string: endpoint.baseURL + "/v1/images/generations") else { throw Failure.noImage }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !endpoint.apiKey.isEmpty { request.setValue("Bearer " + endpoint.apiKey, forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = ["prompt": prompt, "size": "\(side(width))x\(side(height))"]
        if !endpoint.model.isEmpty { body["model"] = endpoint.model }
        let encoded = references.prefix(3).compactMap { FileManager.default.contents(atPath: $0)?.base64EncodedString() }
        if !encoded.isEmpty { body["images"] = encoded }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let detail = ((object?["error"] as? [String: Any])?["message"] as? String) ?? (object?["error"] as? String) ?? (object?["detail"] as? String) ?? ""
            throw Failure.http(status, String(detail.prefix(300)))
        }
        guard let first = (object?["data"] as? [[String: Any]])?.first else { throw Failure.noImage }
        var bytes: Data?
        if let encoded = first["b64_json"] as? String { bytes = Data(base64Encoded: encoded) }
        else if let link = (first["url"] as? String).flatMap(URL.init(string:)) {
            var download = URLRequest(url: link.host == nil ? URL(string: endpoint.baseURL + link.path)! : link)
            if !endpoint.apiKey.isEmpty { download.setValue("Bearer " + endpoint.apiKey, forHTTPHeaderField: "Authorization") }
            bytes = try await URLSession.shared.data(for: download).0
        }
        guard let bytes, !bytes.isEmpty, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { throw Failure.noImage }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: destination, options: .withoutOverwriting)
        return Generated(path: destination.path, width: properties[kCGImagePropertyPixelWidth] as? Int ?? width, height: properties[kCGImagePropertyPixelHeight] as? Int ?? height)
    }
}
