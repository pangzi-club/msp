import Foundation

public enum AgentSkillLink {
    public static let resourceRoot = "AgentSkill"

    public static func skillDirectory(for identity: AppIdentity, in bundle: Bundle) -> URL? {
        let url = bundle.resourceURL?
            .appendingPathComponent(resourceRoot, isDirectory: true)
            .appendingPathComponent(identity.skillName, isDirectory: true)
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    public static func linkURL(
        for identity: AppIdentity,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home.appendingPathComponent(".agents/skills", isDirectory: true)
            .appendingPathComponent(identity.skillName, isDirectory: true)
    }

    public enum State: Equatable, Sendable {
        case notInstalled
        case installed
        case needsUpdate
        case unavailable
    }

    public struct NoBundledSkillError: LocalizedError, Equatable {
        public let skillName: String

        public var errorDescription: String? {
            "The \(skillName) skill can only be installed from the .app, not from a bare binary"
        }
    }

    public static func state(
        for identity: AppIdentity,
        in bundle: Bundle,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> State {
        guard let skill = installableSkillDirectory(for: identity, in: bundle) else { return .unavailable }
        return state(skill: skill, at: linkURL(for: identity, home: home))
    }

    @discardableResult
    public static func install(
        for identity: AppIdentity,
        in bundle: Bundle,
        fileManager: FileManager = .default,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> URL {
        guard let skill = installableSkillDirectory(for: identity, in: bundle) else {
            throw NoBundledSkillError(skillName: identity.skillName)
        }
        return try link(skill: skill, at: linkURL(for: identity, home: home), fileManager: fileManager)
    }

    public static func remove(
        for identity: AppIdentity,
        fileManager: FileManager = .default,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws {
        try deleteItem(at: linkURL(for: identity, home: home), fileManager: fileManager)
    }

    private static func installableSkillDirectory(for identity: AppIdentity, in bundle: Bundle) -> URL? {
        guard AppBundle.isBundled else { return nil }
        return skillDirectory(for: identity, in: bundle)
    }

    @discardableResult
    static func link(skill: URL, at link: URL, fileManager: FileManager = .default) throws -> URL {
        try fileManager.createDirectory(
            at: link.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if state(skill: skill, at: link, fileManager: fileManager) == .installed { return link }
        try deleteItem(at: link, fileManager: fileManager)
        try fileManager.createSymbolicLink(at: link, withDestinationURL: skill)
        return link
    }

    // A symlink is unlinked with unlink(2) and never followed: the target
    // lives inside the app bundle and must survive.
    static func deleteItem(at url: URL, fileManager: FileManager = .default) throws {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            guard unlink(url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    static func state(skill: URL, at link: URL, fileManager: FileManager = .default) -> State {
        if let target = try? fileManager.destinationOfSymbolicLink(atPath: link.path) {
            let resolved = URL(fileURLWithPath: target, relativeTo: link.deletingLastPathComponent())
                .standardizedFileURL
            return resolved.path == skill.standardizedFileURL.path ? .installed : .needsUpdate
        }
        return fileManager.fileExists(atPath: link.path) ? .needsUpdate : .notInstalled
    }
}

