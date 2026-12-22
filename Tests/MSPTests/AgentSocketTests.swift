import Darwin
import Foundation
import Testing
@testable import MSP

@MainActor
struct AgentSocketTests {
    private func send(_ request: TestRequest, socketURL: URL, timeout: TimeInterval = 10) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try AgentSocketClient.send(request, socketURL: socketURL, timeout: timeout, launchesApp: false)
                })
            }
        }
    }

    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool,
        timeout: TimeInterval = 5
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw TimeoutError()
    }

    private func makeServer(socketURL: URL, handler: AgentSocketServer<TestRequest>.Handler? = nil) -> AgentSocketServer<TestRequest> {
        let server = AgentSocketServer<TestRequest>(socketURL: socketURL)
        if let handler { server.provide(handler) }
        return server
    }

    @Test func roundTripOverARealSocket() async throws {
        let socketURL = makeSocketURL()
        let server = makeServer(socketURL: socketURL, handler: makeHandler())
        server.start()
        #expect(server.isListening)
        defer { server.stop() }

        let attributes = try FileManager.default.attributesOfItem(atPath: socketURL.path)
        let permissions = (attributes[.posixPermissions] as? Int) ?? 0
        #expect(permissions & 0o777 == 0o600)
        #expect(AgentSocketPath.isReachable(at: socketURL))
        #expect(AgentSocketPath.removeStale(at: socketURL) == false)

        let hello = try #require(JSONCoding.decode(HelloReply.self, from: try await send(.ping, socketURL: socketURL)))
        #expect(hello.appVersion == testIdentity.version)
        #expect(hello.protocolVersion == AgentProtocolVersion.description)
        #expect(hello.pid == ProcessInfo.processInfo.processIdentifier)

        let echo = try #require(JSONCoding.decode(
            EchoReply.self,
            from: try await send(TestRequest(method: .echo, params: TestParams(text: "Design", limit: 3)), socketURL: socketURL)
        ))
        #expect(echo == EchoReply(text: "Design", limit: 3))

        do {
            _ = try await send(TestRequest(method: .fail), socketURL: socketURL)
            Issue.record("a refusal should throw")
        } catch {
            #expect(error as? AgentSocketClient.ClientError == .refused(
                AgentFailure(code: -32002, reason: "unknown-folder", message: "No folder matches").with(candidates: ["/a", "/b"])
            ))
        }
        let afterRefusal = try #require(JSONCoding.decode(HelloReply.self, from: try await send(.ping, socketURL: socketURL)))
        #expect(afterRefusal.pid == ProcessInfo.processInfo.processIdentifier)

        try await waitUntil { server.connectionCount == 0 }

        server.stop()
        #expect(FileManager.default.fileExists(atPath: socketURL.path) == false)
    }

    @Test func secondListenerYieldsToALiveOne() async throws {
        let socketURL = makeSocketURL()
        let first = makeServer(socketURL: socketURL, handler: makeHandler())
        first.start()
        defer { first.stop() }
        #expect(first.isListening)

        let second = AgentSocketServer<TestRequest>(socketURL: socketURL)
        second.start()
        #expect(second.isListening == false)
        #expect(AgentSocketPath.isReachable(at: socketURL))
        _ = try await send(.ping, socketURL: socketURL)

        first.stop()
        #expect(FileManager.default.fileExists(atPath: socketURL.path) == false)
    }

    @Test func protocolErrorsAreAnsweredOnTheListenerQueue() async throws {
        let socketURL = makeSocketURL()
        let server = makeServer(socketURL: socketURL, handler: makeHandler())
        server.start()
        defer { server.stop() }

        let replies: [String?] = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    guard case .connected(let descriptor) = SocketFileDescriptor.probe(to: socketURL) else {
                        throw TimeoutError()
                    }
                    defer { close(descriptor) }
                    func exchange(_ text: String, timeout: TimeInterval = 2) throws -> String? {
                        guard SocketFileDescriptor.writeAll(Data((text + "\n").utf8), to: descriptor) else {
                            throw TimeoutError()
                        }
                        var buffer = Data()
                        let deadline = Date().addingTimeInterval(timeout)
                        while Date() < deadline {
                            guard let chunk = try SocketFileDescriptor.read(from: descriptor, timeout: 0.25) else {
                                return nil
                            }
                            buffer.append(chunk)
                            if let first = LineCodec.popLines(from: &buffer).first {
                                return String(data: first, encoding: .utf8)
                            }
                        }
                        return nil
                    }
                    var replies: [String?] = []
                    replies.append(try exchange("not json"))
                    replies.append(try exchange(#"{"jsonrpc":"2.0","id":7,"method":"no-such-method"}"#))
                    replies.append(try exchange(#"{"jsonrpc":"2.0","method":"ping"}"#, timeout: 0.4))
                    replies.append(try exchange(#"{"jsonrpc":"2.0","id":8,"method":"echo","params":"nope"}"#))
                    return replies
                })
            }
        }

        let parseReply = try #require(replies[0])
        let parseObject = try #require(JSONSerialization.jsonObject(with: Data(parseReply.utf8)) as? [String: Any])
        #expect(parseObject["id"] is NSNull)
        #expect((parseObject["error"] as? [String: Any])?["code"] as? Int == JSONRPCCode.parseError)

        let unknownReply = try #require(replies[1])
        let unknownObject = try #require(JSONSerialization.jsonObject(with: Data(unknownReply.utf8)) as? [String: Any])
        #expect(unknownObject["id"] as? Int == 7)
        let unknownError = try #require(unknownObject["error"] as? [String: Any])
        #expect(unknownError["code"] as? Int == JSONRPCCode.methodNotFound)
        #expect((unknownError["data"] as? [String: Any])?["detail"] as? String == "no-such-method")

        #expect(replies[2] == nil)

        let paramsReply = try #require(replies[3])
        let paramsObject = try #require(JSONSerialization.jsonObject(with: Data(paramsReply.utf8)) as? [String: Any])
        #expect(paramsObject["id"] as? Int == 8)
        #expect((paramsObject["error"] as? [String: Any])?["code"] as? Int == JSONRPCCode.invalidParams)
    }

    @Test func aServerWithoutHandlersAnswersHandlerUnavailable() async throws {
        let socketURL = makeSocketURL()
        let server = makeServer(socketURL: socketURL)
        server.start()
        defer { server.stop() }

        do {
            _ = try await send(TestRequest(method: .echo), socketURL: socketURL)
            Issue.record("expected handler-unavailable")
        } catch {
            #expect(error as? AgentSocketClient.ClientError == .rpc(.handlerUnavailable))
        }
    }

    @Test func aListenerThatNeverAnswersIsReportedAsThePreviousProtocol() async throws {
        let socketURL = makeSocketURL()
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        try #require(SocketFileDescriptor.bindAndListen(listener, path: socketURL.path, backlog: 1))
        let release = DispatchSemaphore(value: 0)
        let accepted = Signal()
        DispatchQueue.global(qos: .userInitiated).async {
            let client = accept(listener, nil, nil)
            accepted.set()
            _ = release.wait(timeout: .now() + 30)
            if client >= 0 { close(client) }
        }
        defer {
            release.signal()
            close(listener)
            unlink(socketURL.path)
        }

        let started = Date()
        do {
            _ = try await send(TestRequest(method: .echo), socketURL: socketURL, timeout: 60)
            Issue.record("expected the silent listener to be reported")
        } catch {
            #expect(error as? AgentSocketClient.ClientError == .silentListener)
        }
        #expect(accepted.isSet)
        #expect(Date().timeIntervalSince(started) < AgentSocketClient.pingTimeout + 5)
    }

    @Test func anotherProtocolMajorIsRefusedBeforeTheRequest() async throws {
        let socketURL = makeSocketURL()
        let server = makeServer(socketURL: socketURL, handler: makeHandler(protocolVersion: "9.9"))
        server.start()
        defer { server.stop() }

        do {
            _ = try await send(TestRequest(method: .echo), socketURL: socketURL)
            Issue.record("expected the other protocol major to be refused")
        } catch {
            #expect(error as? AgentSocketClient.ClientError == .incompatibleProtocol("9.9"))
        }
    }

    @Test func largeReplyArrivesWhole() async throws {
        let socketURL = makeSocketURL()
        let server = makeServer(socketURL: socketURL, handler: makeHandler())
        server.start()
        defer { server.stop() }

        let big = try #require(JSONCoding.decode(EchoReply.self, from: try await send(TestRequest(method: .big), socketURL: socketURL, timeout: 30)))
        #expect(big.text.count == 400_000)
    }

    @Test func staleSocketFilesAreClearedButLiveOnesKept() throws {
        let socketURL = makeSocketURL()
        #expect(AgentSocketPath.removeStale(at: socketURL))

        try Data().write(to: socketURL)
        #expect(AgentSocketPath.removeStale(at: socketURL))
        #expect(FileManager.default.fileExists(atPath: socketURL.path) == false)

        let server = makeServer(socketURL: socketURL, handler: makeHandler())
        server.start()
        defer { server.stop() }
        #expect(AgentSocketPath.removeStale(at: socketURL) == false)
        #expect(FileManager.default.fileExists(atPath: socketURL.path))
        #expect(AgentSocketPath.probe(at: socketURL) == .listening)
    }

    @Test func aMissingSocketStaleAndABlockedProbeAreToldApart() {
        #expect(AgentSocketPath.probe(at: makeSocketURL()) == .stale)
        let denied = FileManager.default.temporaryDirectory
            .appendingPathComponent("msp-denied-\(UUID().uuidString.prefix(8))/agent.sock")
        try? FileManager.default.createDirectory(at: denied.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: denied.deletingLastPathComponent()) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: denied.deletingLastPathComponent().path)
        guard case .blocked = AgentSocketPath.probe(at: denied) else {
            Issue.record("a denied connect must read as blocked, never as stale")
            return
        }
        #expect(AgentSocketPath.removeStale(at: denied))
    }

    private func doctorReport(offMain cli: CommandLineInterface) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: .success(cli.doctorReport()))
            }
        }
    }
}

