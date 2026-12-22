import Foundation

public enum AppBundle {
    public static let current: Bundle? = resolve()

    public static var isBundled: Bool { current != nil }

    public static var identifier: String? { current?.bundleIdentifier }

    private static func resolve() -> Bundle? {
        let main = Bundle.main
        if main.bundleURL.pathExtension == "app" { return main }
        guard let executable = main.executableURL else { return nil }
        var resolved = executable.resolvingSymlinksInPath()
        if resolved.path == executable.standardizedFileURL.path,
           let target = try? FileManager.default.destinationOfSymbolicLink(atPath: executable.path) {
            resolved = URL(fileURLWithPath: target, relativeTo: executable.deletingLastPathComponent())
                .standardizedFileURL
                .resolvingSymlinksInPath()
        }
        let candidate = resolved
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard candidate.pathExtension == "app", let bundle = Bundle(url: candidate) else { return nil }
        return bundle
    }
}

