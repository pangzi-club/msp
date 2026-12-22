import Foundation
@testable import MSP

enum TestMethod: String, RPCMethod {
    case ping, echo, fail, big
}

struct TestParams: RPCParams {
    var text: String?
    var limit: Int?

    init() {}

    init(text: String? = nil, limit: Int? = nil) {
        self.text = text
        self.limit = limit
    }
}

typealias TestRequest = RPCRequest<TestMethod, TestParams>

struct HelloReply: Codable, Equatable {
    let appVersion: String
    let protocolVersion: String
    let pid: Int32
}

struct EchoReply: Codable, Equatable {
    let text: String
    let limit: Int?
}

let testIdentity = AppIdentity(
    displayName: "TestApp",
    bundleID: "org.example.TestApp",
    version: "0.3",
    build: "7",
    commandName: "testctl",
    skillName: "test-app"
)

@MainActor
func makeHandler(protocolVersion: String = AgentProtocolVersion.description) -> AgentSocketServer<TestRequest>.Handler {
    { request in
        switch request.method {
        case .ping:
            return .encoded(HelloReply(
                appVersion: testIdentity.version,
                protocolVersion: protocolVersion,
                pid: ProcessInfo.processInfo.processIdentifier
            ))
        case .echo:
            return .encoded(EchoReply(text: request.params.text ?? "", limit: request.params.limit))
        case .fail:
            return .failure(AgentFailure(code: -32002, reason: "unknown-folder", message: "No folder matches")
                .with(candidates: ["/a", "/b"]))
        case .big:
            return .encoded(EchoReply(text: String(repeating: "x", count: 400_000), limit: nil))
        }
    }
}

func makeSocketURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("msp-agent-\(UUID().uuidString.prefix(8)).sock")
}

struct TimeoutError: Error {}

final class Signal: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

