import Combine
import Foundation
import os

@MainActor
public final class AgentSocketServer<Request: RPCRequestConvertible>: ObservableObject {
    public typealias Handler = @MainActor (Request) async -> Result<Data, AgentFailure>

    @Published public private(set) var isListening = false
    @Published public private(set) var socketURL: URL
    @Published public private(set) var connectionCount = 0

    public var handler: Handler?

    public let logger: Logger
    private let listener: AgentSocketListener<Request>

    public init(socketURL: URL, subsystem: String = Bundle.main.bundleIdentifier ?? "MSP") {
        self.socketURL = socketURL
        logger = Logger(subsystem: subsystem, category: "agent-socket")
        listener = AgentSocketListener(label: "\(subsystem).agent-server", logger: logger)
        listener.onConnectionCountChange = { [weak self] count in
            DispatchQueue.main.async { self?.connectionCount = count }
        }
        listener.onRequest = { [weak self] request, reply in
            DispatchQueue.main.async { self?.route(request, reply: reply) }
        }
    }

    public convenience init(
        for identity: AppIdentity,
        fileManager: FileManager = .default
    ) {
        self.init(
            socketURL: AgentSocketPath.defaultURL(for: identity, fileManager: fileManager),
            subsystem: identity.bundleID
        )
    }

    public func start() {
        isListening = listener.start(at: socketURL)
    }

    public func stop() {
        listener.stop()
        isListening = false
        connectionCount = 0
    }

    public func provide(_ handler: @escaping Handler) {
        self.handler = handler
    }

    private func route(_ request: Request, reply: @escaping (Result<Data, AgentFailure>) -> Void) {
        guard let handler else {
            reply(.failure(.handlerUnavailable))
            return
        }
        Task { @MainActor in
            reply(await handler(request))
        }
    }
}

