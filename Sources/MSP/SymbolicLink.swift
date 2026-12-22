import Darwin
import Foundation

/// Symlink bookkeeping shared by the command link, the skill link and the
/// bundle lookup: a target is read as an absolute URL, a link is unlinked
/// with unlink(2) and never followed, and a regular file owns its name.
enum SymbolicLink {
    /// The destination string stored in the link; nil when nothing is
    /// linked there.
    static func destination(of link: URL, fileManager: FileManager = .default) -> String? {
        try? fileManager.destinationOfSymbolicLink(atPath: link.path)
    }

    /// The link's target as an absolute, standardized URL.
    static func target(of link: URL, fileManager: FileManager = .default) -> URL? {
        destination(of: link, fileManager: fileManager).map {
            URL(fileURLWithPath: $0, relativeTo: link.deletingLastPathComponent()).standardizedFileURL
        }
    }

    /// True when a symlink sits at `link`, even a dangling one.
    static func exists(at link: URL, fileManager: FileManager = .default) -> Bool {
        destination(of: link, fileManager: fileManager) != nil
    }

    /// Points `link` at `target`. An existing symlink is replaced even
    /// when its target is gone (`fileExists` follows the link and misses a
    /// dangling one); a regular file or directory owns the name and is left
    /// alone, so the result is false and `doctor` reports it.
    @discardableResult
    static func replace(_ link: URL, with target: URL, fileManager: FileManager = .default) throws -> Bool {
        if self.target(of: link, fileManager: fileManager) == target.standardizedFileURL { return true }
        if exists(at: link, fileManager: fileManager) {
            try remove(link, fileManager: fileManager)
        } else if fileManager.fileExists(atPath: link.path) {
            return false
        }
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target)
        return true
    }

    /// Deletes whatever sits at `link` without following it into the
    /// target: a symlink is unlinked, anything else removed. No error when
    /// nothing is there.
    static func remove(_ link: URL, fileManager: FileManager = .default) throws {
        if exists(at: link, fileManager: fileManager) {
            guard unlink(link.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else if fileManager.fileExists(atPath: link.path) {
            try fileManager.removeItem(at: link)
        }
    }
}
