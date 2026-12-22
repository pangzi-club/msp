import Foundation
import Testing
@testable import MSP

struct AppIdentityTests {
    @Test func defaultSocketPathFollowsTheRunningForm() {
        let url = AgentSocketPath.defaultURL(for: testIdentity)
        #expect(url.lastPathComponent == AgentSocketPath.bareName)
        #expect(url.path == AgentSocketPath.supportDirectory(for: testIdentity).appendingPathComponent("agent-bare.sock").path)
        #expect(url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/TestApp/"))
        #expect(AgentSocketPath.fitsKernelLimit(url))
        #expect(AgentSocketPath.maxPathBytes == 104)
        #expect(AgentSocketPath.bundledName == "agent.sock")
    }

    @Test func theKernelLimitIsExclusive() {
        let short = URL(fileURLWithPath: "/" + String(repeating: "a", count: 102))
        let exact = URL(fileURLWithPath: "/" + String(repeating: "a", count: 103))
        #expect(AgentSocketPath.fitsKernelLimit(short))
        #expect(AgentSocketPath.fitsKernelLimit(exact) == false)
        #expect(SocketFileDescriptor.sockaddrUn(path: exact.path) == nil)
        #expect(SocketFileDescriptor.sockaddrUn(path: short.path) != nil)
    }

    @Test func bundleIdentityIsResolvedOnce() {
        #expect(AppBundle.current == nil || AppBundle.current?.bundleURL.pathExtension == "app")
        #expect(AppBundle.isBundled == (AppBundle.current != nil))
        #expect(AppBundle.identifier == AppBundle.current?.bundleIdentifier)
    }

    @Test func identityCarriesEveryField() {
        #expect(testIdentity.displayName == "TestApp")
        #expect(testIdentity.bundleID == "org.example.TestApp")
        #expect(testIdentity.commandName == "testctl")
        #expect(testIdentity.skillName == "test-app")
        #expect(testIdentity == AppIdentity(
            displayName: "TestApp", bundleID: "org.example.TestApp",
            version: "0.3", build: "7", commandName: "testctl", skillName: "test-app"
        ))
    }
}

