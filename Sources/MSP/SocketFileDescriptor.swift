import Darwin
import Foundation

enum SocketFileDescriptor {
    struct Failure: Error {
        let number: Int32
    }

    enum ConnectOutcome: Equatable {
        case connected(Int32)
        case failed(Int32)
    }

    static func probe(to url: URL) -> ConnectOutcome {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .failed(errno) }
        guard var address = sockaddrUn(path: url.path) else {
            close(descriptor)
            return .failed(ENAMETOOLONG)
        }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let reason = errno
            close(descriptor)
            return .failed(reason)
        }
        return .connected(descriptor)
    }

    // bind, chmod 0600, then listen: nothing connects before listen, and no
    // process-wide umask change races with other threads.
    static func bindAndListen(_ descriptor: Int32, path: String, backlog: Int32) -> Bool {
        guard var address = sockaddrUn(path: path) else { return false }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else { return false }
        _ = chmod(path, 0o600)
        guard listen(descriptor, backlog) == 0 else { return false }
        // The listener stays non-blocking so the accept loop drains until EAGAIN.
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        return true
    }

    static func read(from descriptor: Int32, timeout: TimeInterval) throws -> Data? {
        var pollFD = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&pollFD, 1, Int32(timeout * 1000))
        if ready == 0 { return Data() }
        guard ready > 0 else { throw Failure(number: errno) }
        var chunk = [UInt8](repeating: 0, count: 256 * 1024)
        let count = chunk.withUnsafeMutableBytes { buffer in
            Darwin.read(descriptor, buffer.baseAddress, buffer.count)
        }
        if count > 0 { return Data(chunk.prefix(count)) }
        if count == 0 { return nil }
        if errno == EAGAIN || errno == EWOULDBLOCK { return Data() }
        throw Failure(number: errno)
    }

    static func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        var offset = 0
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            while offset < raw.count {
                let written = Darwin.write(descriptor, raw.baseAddress! + offset, raw.count - offset)
                if written > 0 {
                    offset += written
                    continue
                }
                if written < 0 && errno == EINTR {
                    guard Date() < deadline else { return false }
                    continue
                }
                guard written < 0, errno == EAGAIN || errno == EWOULDBLOCK, Date() < deadline else {
                    return false
                }
                var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                _ = poll(&pollFD, 1, 1000)
            }
            return true
        }
    }

    static func sockaddrUn(path: String) -> sockaddr_un? {
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count < AgentSocketPath.maxPathBytes else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in bytes.enumerated() {
                buffer[index] = byte
            }
            buffer[bytes.count] = 0
        }
        return address
    }
}

