import Darwin
import Foundation

public enum AgentSocketPath {
    public static let maxPathBytes = 104
    public static let bundledName = "agent.sock"
    public static let bareName = "agent-bare.sock"

    public static func defaultURL(for identity: AppIdentity, fileManager: FileManager = .default) -> URL {
        let name = AppBundle.isBundled ? bundledName : bareName
        return supportDirectory(for: identity, fileManager: fileManager).appendingPathComponent(name)
    }

    public static func supportDirectory(for identity: AppIdentity, fileManager: FileManager = .default) -> URL {
        let folder = AppBundle.current?.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? identity.displayName
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(folder, isDirectory: true)
    }

    public static func fitsKernelLimit(_ url: URL) -> Bool {
        url.path.utf8.count < maxPathBytes
    }

    public enum Probe: Equatable, Sendable {
        case listening
        case stale
        case blocked(Int32)
    }

    public static func probe(at url: URL) -> Probe {
        switch SocketFileDescriptor.probe(to: url) {
        case .connected(let descriptor):
            close(descriptor)
            return .listening
        case .failed(let reason):
            return staleReasons.contains(reason) ? .stale : .blocked(reason)
        }
    }

    public static func isReachable(at url: URL) -> Bool {
        probe(at: url) == .listening
    }

    @discardableResult
    public static func removeStale(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard probe(at: url) == .stale else { return false }
        unlink(url.path)
        return true
    }

    private static let staleReasons: Set<Int32> = [ENOENT, ECONNREFUSED, ENOTSOCK, EPROTOTYPE]
}

