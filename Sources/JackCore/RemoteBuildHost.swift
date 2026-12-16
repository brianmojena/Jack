import Foundation

/// A Mac reached over SSH that only compiles (beta, Xcode). Jack keeps its details and tells Normal-mode agents about it;
/// the agent chooses the commands. It is never used to develop on, and builds do not run on this Mac.
public enum RemoteBuildHost {
    public static let enabledKey = "remoteBuild.enabled"
    public static let destinationKey = "remoteBuild.destination"
    public static let portKey = "remoteBuild.port"
    public static let folderKey = "remoteBuild.folder"
    public static let resultsKey = "remoteBuild.results"
    public static let defaultFolder = "~/remote compilations"
    public static let defaultResults = "~/RemoteBuilds"

    public struct Config: Equatable {
        public var destination: String
        public var port: Int?
        public var folder: String
        public var results: String
    }

    /// The saved machine when the feature is on and has a destination.
    public static func config(defaults: UserDefaults = .standard) -> Config? {
        guard defaults.bool(forKey: enabledKey) else { return nil }
        let destination = (defaults.string(forKey: destinationKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !destination.isEmpty else { return nil }
        let port = defaults.integer(forKey: portKey)
        func value(_ key: String, _ fallback: String) -> String {
            let text = (defaults.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? fallback : text
        }
        return Config(destination: destination, port: port > 0 ? port : nil, folder: value(folderKey, defaultFolder), results: value(resultsKey, defaultResults))
    }

    /// What the agent is told. Empty when the feature is off.
    public static func instructions(defaults: UserDefaults = .standard) -> String? {
        guard let config = config(defaults: defaults) else { return nil }
        let ssh = "ssh -o BatchMode=yes" + (config.port.map { " -p \($0)" } ?? "") + " " + config.destination
        return """
        Remote build Mac (Xcode builds only). You have SSH access to another Mac that exists to compile Xcode projects: `\(ssh) '<command>'`. \
        Use it whenever the user asks to compile, archive or test an Xcode project, and run the build commands yourself, as you see fit.
        - Compile only there: never build on this Mac, and never use the remote Mac to develop, edit code or run anything unrelated to building.
        - Work inside `\(config.folder)` on the remote Mac (create it if missing), one folder per project, kept between builds so downloaded \
        dependencies and DerivedData are reused. Copy the project there (for example with rsync over ssh), resolve dependencies there \
        (Swift Package Manager, CocoaPods…) and run xcodebuild there.
        - Keep a short `NOTES.md` in each project's remote folder with what you learned (scheme, configuration, team, flags that worked, \
        problems and fixes), read it before building and update it after.
        - Bring back to `\(config.results)` on this Mac only the files the user needs (the .app, .ipa or .xcarchive), only if they are needed here.
        - Over ssh the login keychain may be locked and signing can fail; say so and ask the user instead of storing or guessing passwords.
        - Long builds: log to a file on the remote Mac and follow it, so a dropped connection does not lose the build.
        """
    }
}
