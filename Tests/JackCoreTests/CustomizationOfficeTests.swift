import XCTest
import Darwin
@testable import JackCore

@MainActor final class CustomizationOfficeTests: XCTestCase {
    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func character(_ id: String = "ROBOT", model: String = "robot.usdz", thumbnail: String? = "robot.png", persona: CustomizationOfficePersona? = nil) -> CustomizationOfficeCharacter {
        .init(id: id, name: id.capitalized, model: model, thumbnail: thumbnail, persona: persona)
    }
    private func pack(_ id: String, _ characters: [CustomizationOfficeCharacter], slots: [String: String]? = nil) -> CustomizationPack {
        .init(id: id, name: id, office: .init(characters: characters, slots: slots))
    }
    /// Escribe `Packs/<pack>/<name>` con `size` bytes.
    @discardableResult private func asset(_ directory: URL, _ pack: String, _ name: String, size: Int = 8) throws -> URL {
        let file = directory.appendingPathComponent("Packs/\(pack)/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: size).write(to: file)
        return file
    }
    private func enabledCenter(_ directory: URL, _ packs: [CustomizationPack]) throws -> CustomizationCenter {
        let center = CustomizationCenter(directory: directory, enabled: true)
        for pack in packs { try center.save(pack); try center.setPackEnabled(pack.id, true) }
        return center
    }

    func testPacksDecodeWithAndWithoutOffice() throws {
        let old = try CustomizationCenter.decodePack(Data(#"{"schemaVersion":1,"id":"old","name":"Old","commands":[]}"#.utf8))
        XCTAssertNil(old.office)
        let json = #"{"schemaVersion":1,"id":"robots","name":"Robots","commands":[],"office":{"characters":[{"id":"ROBOT","name":"Robot","model":"robot.usdz","thumbnail":"robot.png","persona":{"about":"a","profile":"p"}}],"slots":{"REMY":"ROBOT"}}}"#
        let decoded = try CustomizationCenter.decodePack(Data(json.utf8))
        XCTAssertEqual(decoded.office?.characters.first?.persona, .init(about: "a", profile: "p"))
        XCTAssertEqual(decoded.office?.slots, ["REMY": "ROBOT"])
        XCTAssertEqual(try CustomizationCenter.decodePack(Data(#"{"schemaVersion":1,"id":"slots","name":"S","commands":[],"office":{"slots":{"REMY":"GIRL"}}}"#.utf8)).office?.characters, [])
        let center = CustomizationCenter(directory: temporaryDirectory(), enabled: true)
        try center.save(decoded)
        XCTAssertEqual(try CustomizationCenter.decodePack(center.exportPack(id: "robots")), decoded)
    }

    func testInvalidOfficeSectionsAreRejected() throws {
        let center = CustomizationCenter(directory: temporaryDirectory(), enabled: true)
        for model in ["../robot.usdz", "/etc/robot.usdz", "~/robot.usdz", "a/../robot.usdz", ".hidden.usdz", "a//robot.usdz", "a\\robot.usdz", "robot.obj", "robot", "robot.usdz/", "a/b/c/d/e.usdz"] {
            XCTAssertThrowsError(try center.save(pack("bad", [character(model: model)])), model)
        }
        for thumbnail in ["robot.usdz", "../r.png", "r.gif", "/r.png"] {
            XCTAssertThrowsError(try center.save(pack("bad", [character(thumbnail: thumbnail)])), thumbnail)
        }
        for id in ["", "robot", "1ROBOT", "RO BOT", "RÖBOT", String(repeating: "A", count: 33), "A-B"] {
            XCTAssertThrowsError(try center.save(pack("bad", [character(id)])), id)
        }
        XCTAssertThrowsError(try center.save(pack("dup", [character(), character()])))
        XCTAssertThrowsError(try center.save(pack("name", [.init(id: "ROBOT", name: String(repeating: "n", count: 41), model: "r.usdz")])))
        XCTAssertThrowsError(try center.save(pack("persona", [character(persona: .init(about: String(repeating: "a", count: 301), profile: "p"))])))
        XCTAssertThrowsError(try center.save(pack("persona2", [character(persona: .init(about: "a", profile: String(repeating: "p", count: 4_001)))])))
        XCTAssertThrowsError(try center.save(pack("slots", [], slots: ["remy": "ROBOT"])))
        XCTAssertThrowsError(try center.save(pack("slots2", [], slots: ["REMY": "no valido"])))
        XCTAssertNoThrow(try center.save(pack("ok", [character("ROBOT_2", model: "models/robot-2.v1.USDZ", thumbnail: "t/r.JPG")], slots: ["REMY": "ROBOT_2"])))
    }

    func testAssetsMustLiveInsideThePackFolder() throws {
        let directory = temporaryDirectory(); let packs = directory.appendingPathComponent("Packs")
        try asset(directory, "robots", "robot.usdz"); try asset(directory, "robots", "sub/robot.png")
        func resolve(_ path: String, _ ext: [String] = ["usdz"], max: Int = 100) throws -> URL { try CustomizationCenter.assetURL(path, pack: "robots", in: packs, extensions: ext, maxBytes: max) }
        XCTAssertEqual(try resolve("robot.usdz").lastPathComponent, "robot.usdz")
        XCTAssertEqual(try resolve("sub/robot.png", ["png"]).lastPathComponent, "robot.png")
        XCTAssertThrowsError(try resolve("../robot.usdz"))
        XCTAssertThrowsError(try resolve("/etc/hosts.usdz"))
        XCTAssertThrowsError(try resolve("robot.png"))            // extensión no permitida
        XCTAssertThrowsError(try resolve("missing.usdz"))
        XCTAssertThrowsError(try resolve("sub.usdz"))
        XCTAssertThrowsError(try resolve("robot.usdz", max: 4))   // demasiado grande
        try asset(directory, "robots", "empty.usdz", size: 0)
        XCTAssertThrowsError(try resolve("empty.usdz"))
    }

    func testSymlinkedAssetsAndFoldersAreRejected() throws {
        let directory = temporaryDirectory(); let packs = directory.appendingPathComponent("Packs")
        let outside = temporaryDirectory(); try Data(repeating: 1, count: 8).write(to: outside.appendingPathComponent("secret.usdz"))
        try FileManager.default.createDirectory(at: packs.appendingPathComponent("robots"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: packs.appendingPathComponent("robots/link.usdz"), withDestinationURL: outside.appendingPathComponent("secret.usdz"))
        try FileManager.default.createSymbolicLink(at: packs.appendingPathComponent("robots/dir"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: packs.appendingPathComponent("evil"), withDestinationURL: outside)
        func resolve(_ path: String, pack: String = "robots") throws -> URL { try CustomizationCenter.assetURL(path, pack: pack, in: packs, extensions: ["usdz"], maxBytes: 100) }
        XCTAssertThrowsError(try resolve("link.usdz"))
        XCTAssertThrowsError(try resolve("dir/secret.usdz"))
        XCTAssertThrowsError(try resolve("secret.usdz", pack: "evil"))
    }

    func testCharactersAreResolvedOnlyWhileTheirPackIsEnabledAndOnlyInNormalMode() throws {
        let directory = temporaryDirectory()
        try asset(directory, "robots", "robot.usdz"); try asset(directory, "robots", "robot.png")
        let center = try enabledCenter(directory, [pack("robots", [character(persona: .init(about: "Robot, androide.", profile: "Eres Robot."))], slots: ["REMY": "ROBOT"])])
        let robot = try XCTUnwrap(center.officeCharacters.first)
        XCTAssertEqual(robot.id, "ROBOT"); XCTAssertEqual(robot.packID, "robots")
        XCTAssertEqual(robot.modelURL.lastPathComponent, "robot.usdz"); XCTAssertEqual(robot.thumbnailURL?.lastPathComponent, "robot.png")
        XCTAssertEqual(center.officeSlotDefaults, ["REMY": "ROBOT"])
        XCTAssertEqual(OfficePersonas.persona(forAvatar: "ROBOT", mods: center.officePersonas)?.profile, "Eres Robot.")
        XCTAssertEqual(OfficePersonas.persona(forAvatar: "ROBOT", mods: center.officePersonas)?.name, "Robot")
        try center.setPackEnabled("robots", false)
        XCTAssertTrue(center.officeCharacters.isEmpty); XCTAssertTrue(center.officeSlotDefaults.isEmpty); XCTAssertTrue(center.officePersonas.isEmpty)
        try center.setPackEnabled("robots", true)
        center.setEnabled(false)   // modo Light: el centro está apagado
        XCTAssertTrue(center.officeCharacters.isEmpty); XCTAssertTrue(center.officeSlotDefaults.isEmpty); XCTAssertTrue(center.officePersonas.isEmpty)
    }

    func testLaterPackWinsAndBuiltInIdsAreOverridden() throws {
        let directory = temporaryDirectory()
        for name in ["one", "two"] { try asset(directory, name, "m.usdz") }
        let center = try enabledCenter(directory, [
            pack("one", [character("REMY", model: "m.usdz", thumbnail: nil), character("ROBOT", model: "m.usdz", thumbnail: nil)], slots: ["REMY": "ROBOT", "GIRL": "ROBOT"]),
            pack("two", [.init(id: "ROBOT", name: "Robot 2", model: "m.usdz")], slots: ["REMY": "GIRL"]),
        ])
        XCTAssertEqual(center.officeCharacters.map(\.id), ["REMY", "ROBOT"])   // REMY sustituye al de serie; el id se conserva
        XCTAssertEqual(center.officeCharacters.first { $0.id == "ROBOT" }?.name, "Robot 2")
        XCTAssertEqual(center.officeCharacters.first { $0.id == "ROBOT" }?.packID, "two")
        XCTAssertEqual(center.officeSlotDefaults, ["REMY": "GIRL", "GIRL": "ROBOT"])
        try center.setPackEnabled("one", false); try center.setPackEnabled("one", true)   // el orden de activación manda
        XCTAssertEqual(center.officeCharacters.first { $0.id == "ROBOT" }?.packID, "one")
    }

    func testCharacterWithMissingAssetIsSkippedAndReported() throws {
        let directory = temporaryDirectory()
        try asset(directory, "robots", "robot.usdz")
        let center = try enabledCenter(directory, [pack("robots", [character("ROBOT", thumbnail: nil), character("GHOST", model: "ghost.usdz", thumbnail: nil)])])
        XCTAssertEqual(center.officeCharacters.map(\.id), ["ROBOT"])
        XCTAssertTrue(center.error?.contains("GHOST") == true)
    }
}
