import Foundation
import Testing
@testable import MSP

struct AgentSkillLinkTests {
    private typealias Link = AgentSkillLink

    private func makeFixture() throws -> (
        root: URL, skill: URL, home: URL, neighbour: URL, fileManager: FileManager
    ) {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("skilllink-\(UUID().uuidString)", isDirectory: true)
        let skill = root.appendingPathComponent(
            "App.app/Contents/Resources/\(Link.resourceRoot)/\(testIdentity.skillName)", isDirectory: true
        )
        try fileManager.createDirectory(at: skill, withIntermediateDirectories: true)
        try Data("skill".utf8).write(to: skill.appendingPathComponent("SKILL.md"))
        let home = root.appendingPathComponent("home", isDirectory: true)
        let neighbour = home.appendingPathComponent(".agents/skills/other-skill/SKILL.md")
        try fileManager.createDirectory(
            at: neighbour.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("keep".utf8).write(to: neighbour)
        return (root, skill, home, neighbour, fileManager)
    }

    private func inode(_ url: URL, _ fileManager: FileManager) throws -> UInt64 {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        return (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }

    @Test func linkURLFollowsTheSkillName() {
        let home = URL(fileURLWithPath: "/Users/someone")
        #expect(Link.linkURL(for: testIdentity, home: home).path == "/Users/someone/.agents/skills/test-app")
    }

    @Test func aBareBinaryOffersNoInstall() {
        #expect(Link.state(for: testIdentity, in: .main, home: URL(fileURLWithPath: "/nonexistent")) == .unavailable)
        #expect(throws: Link.NoBundledSkillError(skillName: "test-app")) {
            try Link.install(for: testIdentity, in: .main, home: URL(fileURLWithPath: "/nonexistent"))
        }
    }

    @Test func linkCreatesThePathAndLeavesACorrectLinkAlone() throws {
        let fixture = try makeFixture()
        defer { try? fixture.fileManager.removeItem(at: fixture.root) }
        let link = Link.linkURL(for: testIdentity, home: fixture.home)

        #expect(Link.state(skill: fixture.skill, at: link) == .notInstalled)

        try Link.link(skill: fixture.skill, at: link, fileManager: fixture.fileManager)
        let created = try inode(link, fixture.fileManager)
        #expect(created != 0)
        #expect(try fixture.fileManager.destinationOfSymbolicLink(atPath: link.path) == fixture.skill.path)
        #expect(Link.state(skill: fixture.skill, at: link) == .installed)

        try Link.link(skill: fixture.skill, at: link, fileManager: fixture.fileManager)
        #expect(try inode(link, fixture.fileManager) == created)
    }

    @Test(arguments: ["dangling link", "link to another copy", "copied directory", "plain file"])
    func linkReplacesWhateverSitsAtThePath(intruder: String) throws {
        let fixture = try makeFixture()
        defer { try? fixture.fileManager.removeItem(at: fixture.root) }
        let manager = fixture.fileManager
        let link = Link.linkURL(for: testIdentity, home: fixture.home)
        var oldCopy: URL?
        switch intruder {
        case "dangling link":
            try manager.createSymbolicLink(
                at: link,
                withDestinationURL: fixture.root.appendingPathComponent("moved-away")
            )
        case "link to another copy":
            let other = fixture.root.appendingPathComponent(
                "Old.app/Contents/Resources/\(Link.resourceRoot)/\(testIdentity.skillName)", isDirectory: true
            )
            oldCopy = other
            try manager.createDirectory(at: other, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: other.appendingPathComponent("SKILL.md"))
            try manager.createSymbolicLink(at: link, withDestinationURL: other)
        case "copied directory":
            try manager.createDirectory(at: link, withIntermediateDirectories: true)
            try Data("copy".utf8).write(to: link.appendingPathComponent("SKILL.md"))
        default:
            try Data("keep".utf8).write(to: link)
        }
        #expect(Link.state(skill: fixture.skill, at: link) == .needsUpdate)

        try Link.link(skill: fixture.skill, at: link, fileManager: manager)

        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == fixture.skill.path)
        #expect(Link.state(skill: fixture.skill, at: link) == .installed)
        #expect(try String(contentsOf: fixture.neighbour, encoding: .utf8) == "keep")
        if let oldCopy {
            #expect(FileManager.default.fileExists(atPath: oldCopy.appendingPathComponent("SKILL.md").path))
        }
    }

    @Test func removeUnlinksTheSkillAndLeavesItsTargetAlone() throws {
        let fixture = try makeFixture()
        defer { try? fixture.fileManager.removeItem(at: fixture.root) }
        let link = Link.linkURL(for: testIdentity, home: fixture.home)
        try Link.link(skill: fixture.skill, at: link, fileManager: fixture.fileManager)

        try SymbolicLink.remove(link, fileManager: fixture.fileManager)

        #expect(Link.state(skill: fixture.skill, at: link) == .notInstalled)
        #expect(fixture.fileManager.fileExists(atPath: fixture.skill.appendingPathComponent("SKILL.md").path))
        #expect(try String(contentsOf: fixture.neighbour, encoding: .utf8) == "keep")
    }

    @Test func removeOfNothingIsNotAnError() throws {
        let fixture = try makeFixture()
        defer { try? fixture.fileManager.removeItem(at: fixture.root) }
        try Link.remove(for: testIdentity, fileManager: fixture.fileManager, home: fixture.home)
        #expect(Link.state(skill: fixture.skill, at: Link.linkURL(for: testIdentity, home: fixture.home)) == .notInstalled)
    }

    @Test func aRelativeLinkCountsAsInstalled() throws {
        let fixture = try makeFixture()
        defer { try? fixture.fileManager.removeItem(at: fixture.root) }
        let link = Link.linkURL(for: testIdentity, home: fixture.home)
        try fixture.fileManager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        let relative = URL(fileURLWithPath: fixture.skill.path, relativeTo: link.deletingLastPathComponent())
        try fixture.fileManager.createSymbolicLink(
            at: link,
            withDestinationURL: URL(fileURLWithPath: relative.path)
        )
        #expect(Link.state(skill: fixture.skill, at: link, fileManager: fixture.fileManager) == .installed)
    }
}

