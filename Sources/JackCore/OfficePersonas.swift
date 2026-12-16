import Foundation

/// Quién es cada avatar de la oficina 3D que tiene personalidad propia (los de serie no la tienen; sí los que traen los mods):
/// cómo se llama y cómo es, para que hable, escriba sus encargos y charle a su manera. Se identifica por el id del avatar.
public struct OfficePersona: Equatable, Sendable {
    /// Cómo se le llama en la oficina.
    public let name: String
    /// Quién es y cómo habla, en segunda persona, para el modelo.
    public let profile: String
    /// Una línea para que los demás sepan con quién hablan.
    public let about: String

    public init(name: String, profile: String, about: String) {
        self.name = name
        self.profile = profile
        self.about = about
    }
}

public enum OfficePersonas {
    /// `mods` son las personas que traen los mods activos (`CustomizationCenter.officePersonas`); mandan sobre las de la app.
    public static func persona(forAvatar id: String, mods: [String: OfficePersona] = [:]) -> OfficePersona? { mods[id] ?? all[id] }

    /// Los personajes de serie no tienen personalidad propia; añade aquí la de los que la tengan.
    static let all: [String: OfficePersona] = [:]
}
