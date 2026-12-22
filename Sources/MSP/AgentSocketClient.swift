import Darwin
import Foundation

public struct Hello: Codable, Equatable, Sendable {
    public let appVersion: String?
    public let protocolVersion: String
    public let pid: Int32?
}

public enum AgentSocketClient {
    public enum ClientError: Error, Equatable {
        case notRunning
        case connectFailed(String)
        case timeout
        case refused(AgentFailure)
        case rpc(AgentFailure)
        case connectionClosed
        case blocked(Int32)
        case incompatibleProtocol(String)
        case silentListener
    }

    public static let pingTimeout: TimeInterval = 5

    private static let pingLine = Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8) + Data([0x0A])

    public static func send<Request: RPCRequestConvertible>(
        _ request: Request,
        socketURL: URL,
        timeout: TimeInterval = 60,
        launchTimeout: TimeInterval = 30,
        launchesApp: Bool = true
    ) throws -> Data {
        let descriptor = try connectToRunningApp(socketURL, launchTimeout: launchTimeout, launchesApp: launchesApp)
        defer { close(descriptor) }
        let isPing = request.methodName == Request.ping.methodName
        if !isPing {
            try verifyProtocol(on: descriptor)
        }
        return try perform(request, id: isPing ? 1 : 2, on: descriptor, timeout: timeout)
    }

    public static func ping(
        socketURL: URL,
        timeout: TimeInterval = pingTimeout,
        launchTimeout: TimeInterval = 30,
        launchesApp: Bool = true
    ) throws -> Hello {
        let descriptor = try connectToRunningApp(socketURL, launchTimeout: launchTimeout, launchesApp: launchesApp)
        defer { close(descriptor) }
        return try hello(on: descriptor, timeout: timeout)
    }

    static func verifyProtocol(on descriptor: Int32) throws {
        let reply: Hello
        do {
            reply = try hello(on: descriptor, timeout: pingTimeout)
        } catch ClientError.timeout {
            throw ClientError.silentListener
        }
        guard AgentProtocolVersion.major(of: reply.protocolVersion) == AgentProtocolVersion.major else {
            throw ClientError.incompatibleProtocol(reply.protocolVersion)
        }
    }

    /// The listener's answer to `ping`.
    private static func hello(on descriptor: Int32, timeout: TimeInterval) throws -> Hello {
        let payload = try perform(line: pingLine, id: 1, on: descriptor, timeout: timeout)
        guard let hello = JSONCoding.decode(Hello.self, from: payload) else {
            throw ClientError.incompatibleProtocol("unknown")
        }
        return hello
    }

    private static func perform<Request: RPCRequestConvertible>(
        _ request: Request,
        id: JSONRPCID,
        on descriptor: Int32,
        timeout: TimeInterval
    ) throws -> Data {
        guard let line = request.encoded(id: id) else { throw ClientError.connectionClosed }
        return try perform(line: line, id: id, on: descriptor, timeout: timeout)
    }

    private static func perform(line: Data, id: JSONRPCID, on descriptor: Int32, timeout: TimeInterval) throws -> Data {
        guard SocketFileDescriptor.writeAll(line, to: descriptor) else { throw ClientError.connectionClosed }

        var buffer = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw ClientError.timeout }
            guard let data = try SocketFileDescriptor.read(from: descriptor, timeout: remaining) else {
                throw ClientError.connectionClosed
            }
            buffer.append(data)
            for line in LineCodec.popLines(from: &buffer) {
                switch JSONRPCDecoder.outcome(from: line, id: id) {
                case .other:
                    continue
                case .result(let payload):
                    return payload
                case .failure(let failure):
                    throw failure.isRefusal ? ClientError.refused(failure) : ClientError.rpc(failure)
                }
            }
        }
    }

    static func connectToRunningApp(
        _ socketURL: URL,
        launchTimeout: TimeInterval,
        launchesApp: Bool = true
    ) throws -> Int32 {
        switch SocketFileDescriptor.probe(to: socketURL) {
        case .connected(let descriptor):
            return descriptor
        case .failed(let reason) where reason == ECONNREFUSED || reason == ENOENT:
            break
        case .failed(let reason):
            throw ClientError.blocked(reason)
        }
        guard launchesApp else { throw ClientError.notRunning }
        _ = AgentSocketPath.removeStale(at: socketURL)
        try launchApp()
        let deadline = Date().addingTimeInterval(launchTimeout)
        while Date() < deadline {
            usleep(250_000)
            if case .connected(let descriptor) = SocketFileDescriptor.probe(to: socketURL) {
                return descriptor
            }
        }
        throw ClientError.notRunning
    }

    static func launchApp() throws {
        let process = Process()
        if let bundle = AppBundle.current {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            // -g keeps the launched app in the background: an agent's call
            // must not pull the window over what the user is doing.
            process.arguments = ["-g", bundle.bundleURL.path]
        } else {
            process.executableURL = Bundle.main.executableURL
            process.arguments = []
            let discard = FileHandle(forWritingAtPath: "/dev/null")
            process.standardInput = discard
            process.standardOutput = discard
            process.standardError = discard
        }
        try process.run()
    }
}

