import Foundation

public struct AppIdentity: Hashable, Sendable {
    public let displayName: String
    public let bundleID: String
    public let version: String
    public let build: String
    public let commandName: String
    public let skillName: String

    public init(
        displayName: String,
        bundleID: String,
        version: String,
        build: String,
        commandName: String,
        skillName: String
    ) {
        self.displayName = displayName
        self.bundleID = bundleID
        self.version = version
        self.build = build
        self.commandName = commandName
        self.skillName = skillName
    }
}

