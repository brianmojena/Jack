import Foundation
import Combine
import Darwin

private final class CustomizationWatchers {
    private var sources: [DispatchSourceFileSystemObject] = []
    var isEmpty: Bool { sources.isEmpty }
    func append(_ source: DispatchSourceFileSystemObject) { sources.append(source) }
    func cancelAll() { sources.forEach { $0.cancel() }; sources.removeAll() }
    deinit { cancelAll() }
}

public struct CustomizationPack: Codable, Equatable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var author: String?
    public var theme: CustomizationTheme?
    public var layout: CustomizationLayout?
    public var commands: [CustomizationCommand]
    /// Personajes de la oficina 3D (solo modo Normal); ausente en los paquetes anteriores.
    public var office: CustomizationOffice?

    public init(schemaVersion: Int = 1, id: String, name: String, author: String? = nil, theme: CustomizationTheme? = nil, layout: CustomizationLayout? = nil, commands: [CustomizationCommand] = [], office: CustomizationOffice? = nil) {
        self.schemaVersion = schemaVersion; self.id = id; self.name = name; self.author = author
        self.theme = theme; self.layout = layout; self.commands = commands; self.office = office
    }
}

/// Los personajes que un mod pone en la oficina 3D. Los archivos (`model`, `thumbnail`) son rutas relativas dentro de `Packs/<id del paquete>/`.
public struct CustomizationOffice: Codable, Equatable {
    /// Un id igual al de un personaje de serie (REMY, CH31, GIRL…) lo sustituye; uno nuevo se añade al selector de avatares.
    public var characters: [CustomizationOfficeCharacter]
    /// Personaje por defecto de cada puesto (id del puesto → id del personaje), mientras el usuario no elija otro.
    public var slots: [String: String]?
    public init(characters: [CustomizationOfficeCharacter] = [], slots: [String: String]? = nil) { self.characters = characters; self.slots = slots }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        characters = try values.decodeIfPresent([CustomizationOfficeCharacter].self, forKey: .characters) ?? []
        slots = try values.decodeIfPresent([String: String].self, forKey: .slots)
    }
    private enum CodingKeys: String, CodingKey { case characters, slots }
}

public struct CustomizationOfficeCharacter: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// `.usdz` con el personaje de Mixamo y la misma línea de tiempo de animaciones que los de serie (clips de `OfficeLayout.json`).
    public var model: String
    /// `.png` o `.jpg` para el selector de avatares.
    public var thumbnail: String?
    public var persona: CustomizationOfficePersona?
    public init(id: String, name: String, model: String, thumbnail: String? = nil, persona: CustomizationOfficePersona? = nil) {
        self.id = id; self.name = name; self.model = model; self.thumbnail = thumbnail; self.persona = persona
    }
}

public struct CustomizationOfficePersona: Codable, Equatable {
    /// Una línea para que los demás sepan con quién hablan.
    public var about: String
    /// Quién es y cómo habla, en segunda persona, para el modelo.
    public var profile: String
    public init(about: String, profile: String) { self.about = about; self.profile = profile }
}

/// Un personaje de un mod ya comprobado: con las rutas de sus archivos resueltas dentro de la carpeta de su paquete.
public struct OfficeModCharacter: Equatable, Identifiable {
    public let id: String
    public let name: String
    public let modelURL: URL
    public let thumbnailURL: URL?
    public let persona: OfficePersona?
    public let packID: String
}

public struct CustomizationTheme: Codable, Equatable {
    public var appearance: Appearance?
    public var canvas, chrome, panel, selection, accent, text, muted, border: String?
    public var cornerRadius: Int?
    public var borderWidth: Int?
    public enum Appearance: String, Codable { case system, light, dark }
    public init(appearance: Appearance? = nil, canvas: String? = nil, chrome: String? = nil, panel: String? = nil, selection: String? = nil, accent: String? = nil, text: String? = nil, muted: String? = nil, border: String? = nil, cornerRadius: Int? = nil, borderWidth: Int? = nil) {
        self.appearance = appearance; self.canvas = canvas; self.chrome = chrome; self.panel = panel
        self.selection = selection; self.accent = accent; self.text = text; self.muted = muted
        self.border = border; self.cornerRadius = cornerRadius; self.borderWidth = borderWidth
    }
}

public struct CustomizationLayout: Codable, Equatable {
    public enum Interface: String, Codable { case basic, ice, terminal, office, office2D }
    public enum SidebarPosition: String, Codable { case left, right }
    public enum WorkspacePosition: String, Codable { case right, bottom }
    public var interface: Interface?
    public var sidebarPosition: SidebarPosition?
    public var sidebarWidth: Int?
    public var sidebarVisible: Bool?
    public var statusBarVisible: Bool?
    public var workspacePosition: WorkspacePosition?
    public var workspaceWidth: Int?
    public var workspaceHeight: Int?
    public var explorerVisible: Bool?
    public init(interface: Interface? = nil, sidebarPosition: SidebarPosition? = nil, sidebarWidth: Int? = nil, sidebarVisible: Bool? = nil, statusBarVisible: Bool? = nil, workspacePosition: WorkspacePosition? = nil, workspaceWidth: Int? = nil, workspaceHeight: Int? = nil, explorerVisible: Bool? = nil) {
        self.interface = interface; self.sidebarPosition = sidebarPosition; self.sidebarWidth = sidebarWidth
        self.sidebarVisible = sidebarVisible; self.statusBarVisible = statusBarVisible; self.workspacePosition = workspacePosition
        self.workspaceWidth = workspaceWidth; self.workspaceHeight = workspaceHeight; self.explorerVisible = explorerVisible
    }
}

public struct CustomizationCommand: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable { case prompt, terminal }
    public var name: String
    public var title: String
    public var kind: Kind
    public var content: String
    public var id: String { name }
    public init(name: String, title: String, kind: Kind, content: String) { self.name = name; self.title = title; self.kind = kind; self.content = content }
    public func expanded(arguments: String) -> String { kind == .prompt ? content.replacingOccurrences(of: "{{args}}", with: arguments) : content }
}

@MainActor public final class CustomizationCenter: ObservableObject {
    public let directory: URL
    @Published public private(set) var packs: [CustomizationPack] = []
    @Published public private(set) var enabledIDs: [String] = []
    @Published public private(set) var error: String?
    @Published public private(set) var revision = 0
    @Published public private(set) var isEnabled = false
    private var office = OfficeResolution()
    private struct OfficeResolution { var characters: [OfficeModCharacter] = []; var slots: [String: String] = [:]; var errors: [String] = [] }
    /// Los personajes de los mods activos (el de un paquete posterior sustituye al de igual id); vacío si el centro está apagado.
    public var officeCharacters: [OfficeModCharacter] { isEnabled ? office.characters : [] }
    /// Personaje por defecto de cada puesto según los mods activos (el paquete posterior manda).
    public var officeSlotDefaults: [String: String] { isEnabled ? office.slots : [:] }
    /// Las personas de los personajes de mods, por id, para `OfficePersonas.persona(forAvatar:mods:)`.
    public var officePersonas: [String: OfficePersona] { Dictionary(officeCharacters.compactMap { c in c.persona.map { (c.id, $0) } }, uniquingKeysWith: { _, new in new }) }
    /// Para que la oficina avise de un modelo de mod que no cargó (se muestra como cualquier otro error de personalización).
    public func reportOfficeError(_ message: String) { error = message }
    public var effectiveTheme: CustomizationTheme? {
        guard isEnabled else { return nil }
        let values = activePacks.compactMap(\.theme); guard !values.isEmpty else { return nil }
        return .init(appearance: pick(\.appearance, values), canvas: pick(\.canvas, values), chrome: pick(\.chrome, values), panel: pick(\.panel, values), selection: pick(\.selection, values), accent: pick(\.accent, values), text: pick(\.text, values), muted: pick(\.muted, values), border: pick(\.border, values), cornerRadius: pick(\.cornerRadius, values), borderWidth: pick(\.borderWidth, values))
    }
    public var effectiveLayout: CustomizationLayout? {
        guard isEnabled else { return nil }
        let values = activePacks.compactMap(\.layout); guard !values.isEmpty else { return nil }
        return .init(interface: pick(\.interface, values), sidebarPosition: pick(\.sidebarPosition, values), sidebarWidth: pick(\.sidebarWidth, values), sidebarVisible: pick(\.sidebarVisible, values), statusBarVisible: pick(\.statusBarVisible, values), workspacePosition: pick(\.workspacePosition, values), workspaceWidth: pick(\.workspaceWidth, values), workspaceHeight: pick(\.workspaceHeight, values), explorerVisible: pick(\.explorerVisible, values))
    }
    public var commands: [CustomizationCommand] {
        guard isEnabled else { return [] }
        var result: [CustomizationCommand] = []
        for pack in activePacks { for command in pack.commands { if let index = result.firstIndex(where: { $0.name.lowercased() == command.name.lowercased() }) { result[index] = command } else { result.append(command) } } }
        return result
    }

    private let watchers = CustomizationWatchers()
    private var debounce: Task<Void, Never>?
    private var known: [String: CustomizationPack] = [:]
    private var activePacks: [CustomizationPack] { enabledIDs.compactMap { known[$0] } }
    private var packsURL: URL { directory.appendingPathComponent("Packs", isDirectory: true) }
    private var stateURL: URL { directory.appendingPathComponent("enabled.json") }

    public init(directory: URL, enabled: Bool = false) {
        self.directory = directory
        if enabled { setEnabled(true) }
    }

    public func setEnabled(_ value: Bool) {
        guard value != isEnabled else { return }
        isEnabled = value
        if value { reload(); startWatcher() }
        else { debounce?.cancel(); debounce = nil; watchers.cancelAll() }
    }

    public func reload() {
        guard isEnabled else { return }
        do {
            try ensurePacksDirectory()
            if FileManager.default.fileExists(atPath: stateURL.path) {
                guard try stateURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw ValidationError.invalid("ruta simbólica enabled.json") }
                let data = try Self.readBounded(stateURL)
                let ids = try JSONDecoder().decode([String].self, from: data)
                guard ids.allSatisfy(Self.validID), Set(ids).count == ids.count else { throw ValidationError.invalid("enabled.json") }
                enabledIDs = ids
            } else { enabledIDs = [] }
            let files = try FileManager.default.contentsOfDirectory(at: packsURL, includingPropertiesForKeys: nil).filter { $0.pathExtension.lowercased() == "json" }
            var seen = Set<String>(); var failure: String?
            for file in files {
                let stem = file.deletingPathExtension().lastPathComponent
                guard Self.validID(stem), !seen.contains(stem) else { failure = "Ruta de paquete inválida: \(file.lastPathComponent)"; continue }
                seen.insert(stem)
                do {
                    guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw ValidationError.invalid("ruta simbólica") }
                    let pack = try Self.decodePackUnchecked(Self.readBounded(file)); guard pack.id == stem else { throw ValidationError.invalid("id no coincide con archivo") }; known[stem] = pack
                }
                catch { failure = "No se pudo cargar \(file.lastPathComponent): \(error.localizedDescription)" }
            }
            for id in Array(known.keys) where !seen.contains(id) { known.removeValue(forKey: id) }
            error = failure; publish()
        } catch { self.error = error.localizedDescription }
    }

    public func save(_ pack: CustomizationPack) throws {
        try requireEnabled()
        try Self.validate(pack)
        let data = try Self.encoder.encode(pack); guard data.count <= 1_048_576 else { throw ValidationError.invalid("paquete supera 1 MiB") }
        try ensurePacksDirectory()
        try data.write(to: packsURL.appendingPathComponent("\(pack.id).json"), options: .atomic)
        known[pack.id] = pack; error = nil; publish()
    }

    @discardableResult public func importPack(data: Data) throws -> String {
        try requireEnabled()
        let pack = try Self.decodePack(data); try save(pack); return pack.id
    }
    public func exportPack(id: String) throws -> Data {
        try requireEnabled()
        guard Self.validID(id), let pack = known[id] else { throw ValidationError.invalid("paquete no encontrado") }
        return try Self.encoder.encode(pack)
    }
    public func setPackEnabled(_ id: String, _ value: Bool) throws {
        try requireEnabled()
        guard Self.validID(id), known[id] != nil || !value else { throw ValidationError.invalid("paquete no encontrado") }
        var ids = enabledIDs
        if value { if !ids.contains(id) { ids.append(id) } } else { ids.removeAll { $0 == id } }
        try persistEnabled(ids); enabledIDs = ids; publish()
    }
    public func removePack(_ id: String) throws {
        try requireEnabled()
        guard Self.validID(id) else { throw ValidationError.invalid("id inválido") }
        try ensurePacksDirectory()
        let file = packsURL.appendingPathComponent("\(id).json")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        known.removeValue(forKey: id)
        let ids = enabledIDs.filter { $0 != id }; try persistEnabled(ids); enabledIDs = ids; error = nil; publish()
    }

    private func persistEnabled(_ ids: [String]) throws {
        try ensurePacksDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder.encode(ids).write(to: stateURL, options: .atomic)
    }
    private func ensurePacksDirectory() throws {
        var metadata = stat()
        if lstat(packsURL.path, &metadata) != 0 {
            guard errno == ENOENT else { throw ValidationError.invalid("ruta Packs no accesible") }
            try FileManager.default.createDirectory(at: packsURL, withIntermediateDirectories: true)
            guard lstat(packsURL.path, &metadata) == 0 else { throw ValidationError.invalid("ruta Packs no accesible") }
        }
        guard (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { throw ValidationError.invalid("ruta Packs no segura") }
    }
    private func publish() {
        packs = known.values.sorted { $0.id < $1.id }
        office = resolveOffice()
        if let first = office.errors.first { error = first }
        revision &+= 1
    }
    /// Junta los personajes de los paquetes activos; los que tienen archivos inválidos se descartan y se avisa del primer error.
    private func resolveOffice() -> OfficeResolution {
        var result = OfficeResolution()
        for pack in activePacks {
            guard let section = pack.office else { continue }
            for character in section.characters {
                do {
                    let model = try Self.assetURL(character.model, pack: pack.id, in: packsURL, extensions: ["usdz"], maxBytes: 100_000_000)
                    let thumbnail = try character.thumbnail.map { try Self.assetURL($0, pack: pack.id, in: packsURL, extensions: ["png", "jpg"], maxBytes: 5_000_000) }
                    let persona = character.persona.map { OfficePersona(name: character.name, profile: $0.profile, about: $0.about) }
                    let resolved = OfficeModCharacter(id: character.id, name: character.name, modelURL: model, thumbnailURL: thumbnail, persona: persona, packID: pack.id)
                    if let index = result.characters.firstIndex(where: { $0.id == character.id }) { result.characters[index] = resolved } else { result.characters.append(resolved) }
                } catch { result.errors.append("Mod «\(pack.id)», personaje \(character.id): \(error.localizedDescription)") }
            }
            result.slots.merge(section.slots ?? [:]) { _, new in new }
        }
        return result
    }
    private func requireEnabled() throws { guard isEnabled else { throw ValidationError.invalid("centro deshabilitado") } }
    private func pick<T>(_ keyPath: KeyPath<CustomizationTheme, T?>, _ values: [CustomizationTheme]) -> T? { values.reversed().compactMap { $0[keyPath: keyPath] }.first }
    private func pick<T>(_ keyPath: KeyPath<CustomizationLayout, T?>, _ values: [CustomizationLayout]) -> T? { values.reversed().compactMap { $0[keyPath: keyPath] }.first }
    private func startWatcher() {
        guard (try? ensurePacksDirectory()) != nil else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: packsURL, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])) ?? []
        var paths = [directory, packsURL]
        if FileManager.default.fileExists(atPath: stateURL.path),
           let state = try? stateURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
           state.isRegularFile == true, state.isSymbolicLink != true { paths.append(stateURL) }
        paths.append(contentsOf: files.filter {
            $0.pathExtension.lowercased() == "json"
                && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]).isSymbolicLink) != true
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        })
        // Las carpetas de recursos de los paquetes (`Packs/<id>/`): añadir o quitar un .usdz recarga la oficina.
        paths.append(contentsOf: files.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]))
            .map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false })
        for url in Set(paths.map(\.standardizedFileURL)) {
            let fd = open(url.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in
                guard let self, self.isEnabled else { return }
                self.debounce?.cancel()
                self.debounce = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(180)); guard !Task.isCancelled, let self, self.isEnabled else { return }
                    self.reload()
                    if !self.watchers.isEmpty { self.watchers.cancelAll(); self.startWatcher() }
                }
            }
            source.setCancelHandler { close(fd) }; watchers.append(source); source.resume()
        }
    }

    private enum ValidationError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            switch self { case .invalid(let value): "Paquete de personalización inválido: \(value)" }
        }
    }
    private static let encoder: JSONEncoder = { let value = JSONEncoder(); value.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return value }()
    private static func decodePackUnchecked(_ data: Data) throws -> CustomizationPack {
        guard data.count <= 1_048_576 else { throw ValidationError.invalid("paquete supera 1 MiB") }
        let pack = try JSONDecoder().decode(CustomizationPack.self, from: data); try validate(pack); return pack
    }
    public static func decodePack(_ data: Data) throws -> CustomizationPack {
        try decodePackUnchecked(data)
    }
    public static func packData(at url: URL) throws -> Data { try readBounded(url) }
    private static func readBounded(_ url: URL) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw ValidationError.invalid("no se puede abrir el archivo") }
        defer { close(fd) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), metadata.st_size >= 0,
              metadata.st_size <= 1_048_576 else { throw ValidationError.invalid("el archivo debe ser regular y no superar 1 MiB") }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= 1_048_576 {
            let amount = min(buffer.count, 1_048_577 - data.count)
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, amount) }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw ValidationError.invalid("no se pudo leer el archivo")
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard data.count <= 1_048_576 else { throw ValidationError.invalid("archivo supera 1 MiB") }
        return data
    }
    private static func validID(_ id: String) -> Bool { validIdentifier(id) && id == id.lowercased() }
    private static func validCommandName(_ name: String) -> Bool { validIdentifier(name) }
    private static func validIdentifier(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 } }
    /// Ids de personaje: de 1 a 32 bytes ASCII, mayúsculas, dígitos y `_`, empezando por letra (como REMY, CH31, GIRL).
    private static func validCharacterID(_ id: String) -> Bool {
        id.utf8.count <= 32 && id.utf8.first.map { $0 >= 65 && $0 <= 90 } == true && id.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || $0 == 95 }
    }
    /// Ruta relativa limpia: hasta 4 tramos de `[A-Za-z0-9._-]` sin empezar por punto (así no hay `..`, rutas absolutas ni `~`) y con la extensión pedida.
    private static func validAssetPath(_ path: String, extensions: [String]) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.utf8.count <= 128, (1...4).contains(parts.count), let last = parts.last else { return false }
        for part in parts {
            guard !part.isEmpty, part.utf8.first != 46, part.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 || $0 == 46 }) else { return false }
        }
        return extensions.contains(URL(fileURLWithPath: String(last)).pathExtension.lowercased())
    }
    /// El archivo de un recurso del paquete: dentro de `Packs/<pack>/`, sin enlaces simbólicos en ningún tramo, regular y de tamaño razonable.
    static func assetURL(_ relative: String, pack: String, in packsURL: URL, extensions: [String], maxBytes: Int) throws -> URL {
        guard validID(pack), validAssetPath(relative, extensions: extensions) else { throw ValidationError.invalid("ruta de recurso «\(relative)»") }
        func mode(_ url: URL) -> mode_t? { var metadata = stat(); return lstat(url.path, &metadata) == 0 ? metadata.st_mode & mode_t(S_IFMT) : nil }
        var url = packsURL.appendingPathComponent(pack, isDirectory: true)
        let root = url.standardizedFileURL.path
        guard mode(url) == mode_t(S_IFDIR) else { throw ValidationError.invalid("no existe la carpeta Packs/\(pack) o no es segura") }
        let parts = relative.split(separator: "/").map(String.init)
        for part in parts.dropLast() {
            url.appendPathComponent(part, isDirectory: true)
            guard mode(url) == mode_t(S_IFDIR) else { throw ValidationError.invalid("«\(relative)»: carpeta inexistente o enlace simbólico") }
        }
        url.appendPathComponent(parts[parts.count - 1])
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0, (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { throw ValidationError.invalid("«\(relative)» no existe, no es un archivo regular o es un enlace simbólico") }
        guard metadata.st_size > 0, metadata.st_size <= maxBytes else { throw ValidationError.invalid("«\(relative)» está vacío o supera \(maxBytes / 1_000_000) MB") }
        guard url.standardizedFileURL.path.hasPrefix(root + "/") else { throw ValidationError.invalid("«\(relative)» sale de la carpeta del paquete") }
        return url
    }
    private static func validate(_ pack: CustomizationPack) throws {
        guard pack.schemaVersion == 1 else { throw ValidationError.invalid("schemaVersion") }
        guard validID(pack.id), bounded(pack.name, 120), pack.author.map({ bounded($0, 120) }) ?? true else { throw ValidationError.invalid("id/name/author") }
        if let theme = pack.theme {
            for color in [theme.canvas, theme.chrome, theme.panel, theme.selection, theme.accent, theme.text, theme.muted, theme.border].compactMap({ $0 }) {
                guard color.range(of: "^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$", options: .regularExpression) != nil else { throw ValidationError.invalid("color HEX") }
            }
            if let v = theme.cornerRadius, !(0...24).contains(v) { throw ValidationError.invalid("cornerRadius") }
            if let v = theme.borderWidth, !(0...4).contains(v) { throw ValidationError.invalid("borderWidth") }
        }
        if let layout = pack.layout {
            if let v = layout.sidebarWidth, !(210...400).contains(v) { throw ValidationError.invalid("sidebarWidth") }
            if let v = layout.workspaceWidth, !(300...1200).contains(v) { throw ValidationError.invalid("workspaceWidth") }
            if let v = layout.workspaceHeight, !(180...700).contains(v) { throw ValidationError.invalid("workspaceHeight") }
        }
        if let office = pack.office {
            let slots = office.slots ?? [:]
            guard office.characters.count <= 32, slots.count <= 32 else { throw ValidationError.invalid("office: máximo 32 personajes y 32 puestos") }
            var ids = Set<String>()
            for character in office.characters {
                guard validCharacterID(character.id), ids.insert(character.id).inserted, bounded(character.name, 40),
                      validAssetPath(character.model, extensions: ["usdz"]), character.thumbnail.map({ validAssetPath($0, extensions: ["png", "jpg"]) }) ?? true,
                      character.persona.map({ bounded($0.about, 300) && bounded($0.profile, 4_000) }) ?? true else { throw ValidationError.invalid("office.characters id/name/model/thumbnail/persona") }
            }
            guard slots.allSatisfy({ validCharacterID($0.key) && validCharacterID($0.value) }) else { throw ValidationError.invalid("office.slots") }
        }
        guard pack.commands.count <= 100 else { throw ValidationError.invalid("máximo 100 comandos") }
        var names = Set<String>()
        for command in pack.commands {
            let normalizedName = command.name.lowercased()
            guard validCommandName(command.name), !JackCommandCatalog.builtins.contains(where: { $0.name == normalizedName }), names.insert(normalizedName).inserted,
                  bounded(command.title, 120), bounded(command.content, command.kind == .prompt ? 20_000 : 8_000) else { throw ValidationError.invalid("command name/title/content") }
        }
    }
    private static func bounded(_ value: String, _ max: Int) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= max }
}

enum ModCommand {
    /// Lo que `!mod crear` le encarga al agente: Jack redacta el esquema, el agente escribe el archivo y `!mod instalar` lo valida.
    static func creationPrompt(description: String) -> String {
        let reserved = JackCommandCatalog.builtins.map(\.name).joined(separator: ", ")
        return """
        Crea un mod (paquete de personalización) de Jack para esta descripción: «\(description)».
        Escribe el JSON en mods/<id>.json dentro del proyecto actual. No toques la carpeta de datos de Jack ni enabled.json. Al terminar, indica exactamente !mod instalar mods/<id>.json.
        Reglas; incumplirlas hace que Jack rechace el archivo:
        - Raíz: schemaVersion (entero 1), id, name y commands (array, admitido vacío). author, theme, layout y office son opcionales.
        - id: de 1 a 64 bytes ASCII en minúsculas (a-z, 0-9, - y _) e igual al nombre del archivo. name y author: hasta 120 bytes. Archivo: hasta 1 MiB y hasta 100 comandos.
        - theme: appearance es system, light o dark; canvas, chrome, panel, selection, accent, text, muted y border son #RRGGBB o #RRGGBBAA; cornerRadius es entero 0-24 y borderWidth entero 0-4. Todo opcional: lo que se omita conserva el valor actual de Jack.
        - layout: interface es basic, ice, terminal, office u office2D; sidebarPosition left o right; workspacePosition right o bottom; sidebarWidth 210-400; workspaceWidth 300-1200; workspaceHeight 180-700; sidebarVisible, statusBarVisible y explorerVisible booleanas. Todo opcional: lo que se omita conserva el valor actual de Jack.
        - office (opcional, solo modo Normal): {"characters": [{"id", "name", "model", "thumbnail", "persona": {"about", "profile"}}], "slots": {"<puesto>": "<id de personaje>"}}. Cambia los personajes de la oficina 3D. id: de 1 a 32 bytes ASCII en mayúsculas, dígitos y _, empezando por letra; un id de serie (REMY, CH31, GIRL) sustituye a ese personaje y uno nuevo se añade al selector de avatares. name hasta 40 bytes; persona (opcional): about hasta 300 bytes y profile hasta 4000. model y thumbnail son rutas relativas (sin .., sin / inicial, sin enlaces simbólicos, hasta 4 tramos de a-z A-Z 0-9 . _ -) dentro de la carpeta Packs/<id del paquete>/ de la carpeta de datos de Jack: model es un .usdz (hasta 100 MB) y thumbnail un .png o .jpg opcional (hasta 5 MB). slots (opcional) da el personaje por defecto de cada puesto de OfficeLayout.json (REMY, CH31, GIRL…) mientras el usuario no elija otro. Requisito del modelo: debe ser un personaje de Mixamo exportado con la misma línea de tiempo de animaciones que los de serie (clips de OfficeLayout.json), por ejemplo con scripts/office_add_character.py + scripts/office_export_blender.py + scripts/office-assets.sh; si no carga, Jack usa el modelo de serie del puesto y muestra el error. Tú solo escribes el JSON: los archivos los copia el usuario a Packs/<id>/.
        - Cada comando de commands: name (ASCII de 1 a 64, único sin distinguir mayúsculas, y distinto de los reservados: \(reserved)), title de hasta 120 bytes, kind prompt o terminal y content de hasta 20000 bytes si es prompt o 8000 si es terminal. Un prompt sustituye {{args}} por los argumentos del usuario; un comando de terminal es literal y no admite {{args}}.
        - Devuelve solo JSON válido, sin comentarios.
        """
    }
}
