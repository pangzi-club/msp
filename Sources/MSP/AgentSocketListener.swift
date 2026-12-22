import Darwin
import Dispatch
import Foundation
import os

final class AgentSocketListener<Request: RPCRequestConvertible> {
    typealias Reply = (Result<Data, AgentFailure>) -> Void
    typealias RequestHandler = (Request, @escaping Reply) -> Void

    var onRequest: RequestHandler?
    var onConnectionCountChange: ((Int) -> Void)?

    private final class Connection {
        let source: DispatchSourceRead
        var buffer = Data()

        init(source: DispatchSourceRead) {
            self.source = source
        }
    }

    private var listenDescriptor: Int32 = -1
    private var socketPath: String?
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int32: Connection] = [:]
    private let queue: DispatchQueue
    private let logger: Logger

    init(label: String, logger: Logger) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        self.logger = logger
    }

    func start(at url: URL) -> Bool {
        queue.sync {
            guard listenDescriptor < 0 else { return true }
            guard AgentSocketPath.fitsKernelLimit(url) else {
                logger.error("Agent socket path is \(url.path.utf8.count) bytes; sockaddr_un.sun_path holds \(AgentSocketPath.maxPathBytes). The CLI will not find this app.")
                return false
            }
            guard AgentSocketPath.removeStale(at: url) else { return false }
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            } catch {
                logger.error("Agent socket directory not created: \(error.localizedDescription)")
                return false
            }
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            guard SocketFileDescriptor.bindAndListen(descriptor, path: url.path, backlog: 16) else {
                close(descriptor)
                return false
            }
            listenDescriptor = descriptor
            socketPath = url.path
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptConnections() }
            source.setCancelHandler { close(descriptor) }
            acceptSource = source
            source.resume()
            logger.info("Agent socket listening at \(url.path)")
            return true
        }
    }

    func stop() {
        queue.sync {
            acceptSource?.cancel()
            acceptSource = nil
            for connection in connections.values {
                connection.source.cancel()
            }
            connections.removeAll()
            notifyConnectionCount()
            listenDescriptor = -1
            if let socketPath {
                unlink(socketPath)
                self.socketPath = nil
            }
        }
    }

    private func acceptConnections() {
        while true {
            let descriptor = accept(listenDescriptor, nil, nil)
            guard descriptor >= 0 else { return }
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
            var noSigPipe: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            let connection = Connection(source: source)
            connections[descriptor] = connection
            source.setEventHandler { [weak self, weak connection] in
                self?.read(descriptor, connection: connection)
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            notifyConnectionCount()
        }
    }

    private func read(_ descriptor: Int32, connection: Connection?) {
        guard let connection else { return }
        do {
            guard let data = try SocketFileDescriptor.read(from: descriptor, timeout: 0) else {
                drop(descriptor)
                return
            }
            connection.buffer.append(data)
            for line in LineCodec.popLines(from: &connection.buffer) {
                switch Request.decode(line: line) {
                case .failure(let refused):
                    write(JSONRPCResponse.error(refused.failure, id: refused.id), to: descriptor)
                case .success(let decoded):
                    guard let id = decoded.id else { continue }
                    onRequest?(decoded.request) { [weak self] result in
                        self?.reply(result, to: descriptor, id: id)
                    }
                }
            }
        } catch {
            drop(descriptor)
        }
    }

    private func write(_ body: Data?, to descriptor: Int32) {
        queue.async {
            guard self.connections[descriptor] != nil else { return }
            guard let body, let line = LineCodec.framed(body),
                  SocketFileDescriptor.writeAll(line, to: descriptor)
            else {
                self.drop(descriptor)
                return
            }
        }
    }

    private func reply(_ result: Result<Data, AgentFailure>, to descriptor: Int32, id: JSONRPCID?) {
        switch result {
        case .success(let payload):
            write(JSONRPCResponse.result(payload, id: id), to: descriptor)
        case .failure(let failure):
            write(JSONRPCResponse.error(failure, id: id), to: descriptor)
        }
    }

    private func drop(_ descriptor: Int32) {
        guard let connection = connections.removeValue(forKey: descriptor) else { return }
        connection.source.cancel()
        notifyConnectionCount()
    }

    private func notifyConnectionCount() {
        onConnectionCountChange?(connections.count)
    }
}

