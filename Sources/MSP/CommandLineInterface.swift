import Darwin
import Foundation

public final class CommandLineInterface: @unchecked Sendable {
    public struct Risk: Hashable, Sendable {
        public let label: String

        public init(_ label: String) {
            self.label = label
        }

        public static let read = Risk("read")
        public static let local = Risk("local")
    }

    public struct Option: Hashable, Sendable {
        public let name: String
        public var aliases: [String]
        public var allowsEmpty: Bool
        public var needs: String
        public var group: String?

        public init(
            _ name: String,
            aliases: [String] = [],
            allowsEmpty: Bool = false,
            needs: String = "a value",
            group: String? = nil
        ) {
            self.name = name
            self.aliases = aliases
            self.allowsEmpty = allowsEmpty
            self.needs = needs
            self.group = group
        }

        public var flag: String { "--\(name)" }
    }

    public struct Command: Identifiable {
        public let name: String
        public let usage: String
        public let summary: String
        public let risk: Risk
        public var acceptsLimit: Bool
        public var options: [Option]
        public var aliases: [String]
        public let positionals: ClosedRange<Int>
        public let run: (Invocation) -> Never

        public init(
            name: String,
            usage: String,
            summary: String,
            risk: Risk,
            acceptsLimit: Bool = false,
            options: [Option] = [],
            aliases: [String] = [],
            positionals: ClosedRange<Int> = 0...Int.max,
            run: @escaping (Invocation) -> Never
        ) {
            self.name = name
            self.usage = usage
            self.summary = summary
            self.risk = risk
            self.acceptsLimit = acceptsLimit
            self.options = options
            self.aliases = aliases
            self.positionals = positionals
            self.run = run
        }

        public var id: String { name }

        func option(named token: String) -> Option? {
            options.first { token == $0.flag || $0.aliases.contains(token) }
        }
    }

    public struct Invocation: Equatable {
        public let command: Command
        public let arguments: [String]
        public let json: Bool
        public let limit: Int?
        public let options: [String: String]

        public func option(_ name: String) -> String? {
            options[name]
        }

        public static func == (lhs: Invocation, rhs: Invocation) -> Bool {
            lhs.command.name == rhs.command.name
                && lhs.arguments == rhs.arguments
                && lhs.json == rhs.json
                && lhs.limit == rhs.limit
                && lhs.options == rhs.options
        }
    }

    public enum Parsing: Equatable {
        case gui
        case invalid(String)
        case run(Invocation)
    }

    public enum ExitCode {
        public static let failure: Int32 = 1
        public static let unreachable: Int32 = 2
        public static let refused: Int32 = 3
        public static let usage: Int32 = 64
    }

    public struct Guide: Sendable {
        public struct Section: Sendable {
            public let title: String
            public let body: String

            public init(title: String, body: String) {
                self.title = title
                self.body = body
            }
        }

        public struct Refusal: Sendable {
            public let failure: AgentFailure
            public let message: @Sendable (AgentFailure) -> String

            public init(_ failure: AgentFailure, _ message: @escaping @Sendable (AgentFailure) -> String) {
                self.failure = failure
                self.message = message
            }

            public init(_ failure: AgentFailure, _ text: String) {
                self.init(failure) { _ in text }
            }
        }

        public var about: String
        public var sections: [Section]
        public var refusals: [Refusal]

        public init(about: String, sections: [Section] = [], refusals: [Refusal] = []) {
            self.about = about
            self.sections = sections
            self.refusals = refusals
        }
    }

    public enum AddValidationError: Equatable {
        case pathNotFound
        case notADirectory
    }

    public let identity: AppIdentity
    public let socketURL: URL
    public let guide: Guide
    public private(set) var commands: [Command] = []

    public init(identity: AppIdentity, guide: Guide, socketURL: URL? = nil) {
        self.identity = identity
        self.guide = guide
        self.socketURL = socketURL ?? AgentSocketPath.defaultURL(for: identity)
        commands = builtIns()
    }

    public func register(_ commands: [Command]) {
        self.commands += commands
    }

    private func builtIns() -> [Command] {
        [
            Command(
                name: "help", usage: "help [command]",
                summary: "Show usage for every command, or for one.",
                risk: .read, aliases: ["-h", "--help"], positionals: 0...1
            ) { [unowned self] in help($0) },
            Command(
                name: "skill", usage: "skill",
                summary: "Print the agent usage guide for this version.",
                risk: .read, positionals: 0...0
            ) { [unowned self] _ in print(skillText()); exit(0) },
            Command(
                name: "version", usage: "version",
                summary: "Print the app and protocol versions.",
                risk: .read, positionals: 0...0
            ) { [unowned self] _ in print(versionLine()); exit(0) },
            Command(
                name: "doctor", usage: "doctor",
                summary: "Diagnose the link to the running app: socket, listener, \(identity.commandName) command.",
                risk: .read, positionals: 0...0
            ) { [unowned self] _ in doctor() },
        ]
    }

    public func command(named raw: String) -> Command? {
        commands.first { $0.name == raw || $0.aliases.contains(raw) }
    }

    public func parse(_ arguments: [String]) -> Parsing {
        let rest = arguments.dropFirst()
        guard let raw = rest.first, let command = command(named: raw) else { return .gui }

        var json = false
        var limit: Int?
        var options: [String: String] = [:]
        var positionals: [String] = []
        var iterator = rest.dropFirst().makeIterator()
        while let token = iterator.next() {
            switch token {
            case "--json":
                json = true
            case "-n", "--limit":
                guard command.acceptsLimit, let value = iterator.next(),
                      let number = Int(value), number > 0
                else {
                    return .invalid(command.acceptsLimit
                        ? "\(token) needs a positive number"
                        : "\(command.name) does not take \(token)")
                }
                limit = number
            default:
                if let option = command.option(named: token) {
                    if let group = option.group,
                       command.options.contains(where: { options[$0.name] != nil && $0.group == group }) {
                        return .invalid(exclusionMessage(group: group, on: command))
                    }
                    guard let value = iterator.next(), !value.isEmpty || option.allowsEmpty else {
                        return .invalid("\(token) needs \(option.needs)")
                    }
                    options[option.name] = value
                } else if commands.contains(where: { $0.option(named: token) != nil }) {
                    return .invalid("\(command.name) does not take \(token)")
                } else if token.hasPrefix("-"), token.count > 1 {
                    return .invalid("unknown option \(token) for \(command.name)")
                } else {
                    positionals.append(token)
                }
            }
        }
        if let issue = positionalIssue(command, count: positionals.count) {
            return .invalid(issue)
        }
        return .run(Invocation(command: command, arguments: positionals, json: json, limit: limit, options: options))
    }

    private func positionalIssue(_ command: Command, count: Int) -> String? {
        if count < command.positionals.lowerBound {
            return command.positionals == 1...1
                ? "\(command.name) needs an argument"
                : "\(command.name) needs at least \(command.positionals.lowerBound) arguments"
        }
        if count > command.positionals.upperBound {
            switch command.positionals.upperBound {
            case 0: return "\(command.name) takes no arguments"
            case 1: return "\(command.name) takes only one argument"
            default: return "\(command.name) takes at most \(command.positionals.upperBound) arguments"
            }
        }
        return nil
    }

    private func exclusionMessage(group: String, on command: Command) -> String {
        let flags = command.options.filter { $0.group == group }.map(\.flag)
        let names = flags.dropLast().joined(separator: ", ") + " and " + (flags.last ?? group)
        return "\(names) can only be given once"
    }

    public func handleIfNeeded(_ arguments: [String] = CommandLine.arguments) {
        switch parse(arguments) {
        case .gui:
            break
        case .invalid(let reason):
            printError(reason)
            printError("Run \(binaryName()) help for usage.")
            exit(ExitCode.usage)
        case .run(let invocation):
            invocation.command.run(invocation)
        }
    }

    public func binaryName() -> String {
        let link = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/\(identity.commandName)")
        return FileManager.default.fileExists(atPath: link.path)
            ? identity.commandName
            : CommandLine.arguments.first ?? identity.commandName
    }

    public func installCommandLinkIfNeeded(fileManager: FileManager = .default) {
        guard let executable = AppBundle.current?.executableURL else { return }
        let bin = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        guard fileManager.fileExists(atPath: bin.path) else { return }
        installCommandLink(executable: executable, in: bin, fileManager: fileManager)
    }

    // A symlink is replaced even when its target is gone; a regular file or
    // directory owns the name and is left alone for doctor to report.
    public func installCommandLink(executable: URL, in bin: URL, fileManager: FileManager = .default) {
        let link = bin.appendingPathComponent(identity.commandName)
        if let target = try? fileManager.destinationOfSymbolicLink(atPath: link.path),
           target == executable.path {
            return
        }
        if (try? fileManager.destinationOfSymbolicLink(atPath: link.path)) != nil {
            try? fileManager.removeItem(at: link)
        } else if fileManager.fileExists(atPath: link.path) {
            return
        }
        try? fileManager.createSymbolicLink(at: link, withDestinationURL: executable)
    }

    private func help(_ invocation: Invocation) -> Never {
        if let name = invocation.arguments.first {
            guard let command = command(named: name) else {
                printError("unknown command: \(name)")
                exit(ExitCode.usage)
            }
            print(helpText(for: command))
        } else {
            print(helpText(for: nil))
        }
        exit(0)
    }

    private func row(_ command: Command, suffix: String = "") -> String {
        let usage = command.usage
        let gap = usage.count >= 42 ? "  " : String(repeating: " ", count: 42 - usage.count)
        return "  \(usage)\(gap)\(command.summary)\(suffix)"
    }

    public func helpText(for command: Command?) -> String {
        guard let command else {
            let rows = commands.map { row($0) }
            return """
            \(identity.displayName) — command line

            \(rows.joined(separator: "\n"))

            Every command except help, skill, version and doctor talks to the running app
            over its local socket and launches the app first when it is not running.
            Run \(binaryName()) skill for the agent guide. Any other argument starts the GUI.
            """
        }
        return """
        \(command.usage)
          \(command.summary)
          risk: \(command.risk.label)
        """
    }

    public func skillText() -> String {
        let command = identity.commandName
        let binary = binaryName()
        let rows = commands.map { row($0, suffix: "  [\($0.risk.label)]") }
        let refusals = guide.refusals.map(\.failure.reason).joined(separator: ", ")
        var blocks = [
            "[\(command):skill] \(command) usage guide v\(identity.version) (macos)",
            "# \(command)",
            "\(expandingCLI(guide.about)) \(binary) is the same binary in CLI mode: every command except help, skill, version and doctor connects to the running app over a Unix socket in the user's Application Support directory and the app does the work. If the app is not running, the first command launches it in the background (allow a few seconds). Each call is one process; state lives in the app, never between calls.",
            "Run \(binary) <command>. Pass --json to read a command's reply as pretty JSON instead of the text layout.",
            "Every command that talks to the app must run outside the agent sandbox: the sandbox blocks the local socket. If a command reports that the socket is blocked, retry it with Full Access — the note in its output says so.",
        ]
        blocks += guide.sections.map { "## \($0.title)\n\(expandingCLI($0.body))" }
        blocks.append("## Commands\n\(rows.joined(separator: "\n"))")
        blocks.append("## Exit codes\n0 ok · 1 bad input or failed operation · 2 app unreachable or timed out · 3 refused by the app (\(refusals)) · 64 usage error.")
        blocks.append("[\(command):skill] end of guide v\(identity.version)")
        return blocks.joined(separator: "\n\n")
    }

    /// `{cli}` in guide prose becomes the name the user types.
    func expandingCLI(_ text: String) -> String {
        text.replacingOccurrences(of: "{cli}", with: binaryName())
    }

    public func versionLine() -> String {
        "\(identity.displayName) \(identity.version) (agent protocol \(AgentProtocolVersion.description), JSON-RPC 2.0)"
    }

    public func doctor() -> Never {
        print(doctorReport())
        exit(0)
    }

    public func doctorReport() -> String {
        var lines: [String] = []
        lines.append("\(field("binary"))\(AppBundle.current?.bundleURL.path ?? Bundle.main.executableURL?.path ?? "?")")
        lines.append("\(field("invoked"))\(Bundle.main.executableURL?.path ?? "?")")
        lines.append("\(field("socket"))\(socketURL.path)")
        if !AgentSocketPath.fitsKernelLimit(socketURL) {
            lines.append("\(field("length"))\(socketURL.path.utf8.count) bytes; the kernel limit is \(AgentSocketPath.maxPathBytes)")
        }
        switch AgentSocketPath.probe(at: socketURL) {
        case .listening:
            do {
                let hello = try AgentSocketClient.ping(socketURL: socketURL, launchesApp: false)
                lines.append("\(field("listener"))\(identity.displayName) \(hello.appVersion ?? "?"), protocol \(hello.protocolVersion), pid \(hello.pid.map(String.init) ?? "?")")
                if AgentProtocolVersion.major(of: hello.protocolVersion) != AgentProtocolVersion.major {
                    lines.append("\(field("protocol"))this \(binaryName()) speaks \(AgentProtocolVersion.description); relaunch \(identity.displayName) to upgrade the running copy")
                }
            } catch AgentSocketClient.ClientError.rpc(let failure) where failure.code == JSONRPCCode.methodNotFound {
                lines.append("\(field("listener"))the running \(identity.displayName) does not know ping; relaunch it after upgrading")
            } catch {
                lines.append("\(field("listener"))accepting connections but not answering — if the app was just upgraded, relaunch it; it may still be the previous protocol")
            }
        case .stale:
            lines.append("\(field("listener"))not running — the next command launches the app")
        case .blocked(let reason):
            lines.append("\(field("listener"))cannot tell — connect failed with \(reasonString(reason)); a sandbox is blocking the socket for this process.")
            lines.append(sandboxNote())
        }
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        if FileManager.default.fileExists(atPath: bin.path) {
            lines.append("\(field(identity.commandName))\(linkState(bin.appendingPathComponent(identity.commandName), missingHint: "launch the .app once to link it"))")
        } else {
            lines.append("\(field(identity.commandName))not linked — create ~/.local/bin, then launch the .app once")
        }
        lines.append("\(field("skill"))\(linkState(AgentSkillLink.linkURL(for: identity), requiredFile: "SKILL.md", missingHint: "install it from Settings › Agent in the app"))")
        return lines.joined(separator: "\n")
    }

    public func sandboxNote() -> String {
        "Agent note: if \(identity.commandName) runs in the default agent sandbox, retry with Full Access. Otherwise launch \(identity.displayName) manually."
    }

    public func linkState(_ link: URL, requiredFile: String? = nil, missingHint: String? = nil) -> String {
        let manager = FileManager.default
        if let target = try? manager.destinationOfSymbolicLink(atPath: link.path) {
            let targetURL = URL(fileURLWithPath: target, relativeTo: link.deletingLastPathComponent())
                .standardizedFileURL
            guard manager.fileExists(atPath: targetURL.path) else {
                return "\(link.path) -> \(target) (missing target)"
            }
            if let requiredFile,
               !manager.fileExists(atPath: targetURL.appendingPathComponent(requiredFile).path) {
                return "\(link.path) -> \(target) (missing \(requiredFile))"
            }
            return "\(link.path) -> \(target)"
        }
        if manager.fileExists(atPath: link.path) {
            return "\(link.path) (not a symlink)"
        }
        return ["not linked", missingHint].compactMap { $0 }.joined(separator: " — ")
    }

    public func call<Request: RPCRequestConvertible>(_ request: Request, timeout: TimeInterval = 60) -> Data {
        do {
            return try AgentSocketClient.send(request, socketURL: socketURL, timeout: timeout)
        } catch AgentSocketClient.ClientError.blocked(let reason) {
            fail("\(identity.displayName)'s socket is blocked for this process (\(reasonString(reason))). \(sandboxNote())", code: ExitCode.unreachable)
        } catch AgentSocketClient.ClientError.refused(let failure) {
            fail(message(for: failure), code: ExitCode.refused)
        } catch AgentSocketClient.ClientError.rpc(let failure) {
            fail(rpcMessage(for: failure), code: exitCode(for: failure))
        } catch AgentSocketClient.ClientError.incompatibleProtocol(let version) {
            fail("the running \(identity.displayName) speaks agent protocol \(version); this \(binaryName()) needs \(AgentProtocolVersion.major).x — relaunch \(identity.displayName) after upgrading", code: ExitCode.unreachable)
        } catch AgentSocketClient.ClientError.silentListener {
            fail("\(identity.displayName) accepted the connection but did not answer; it is probably still the previous version — relaunch it", code: ExitCode.unreachable)
        } catch AgentSocketClient.ClientError.notRunning {
            fail("\(identity.displayName) did not come up; launch it once by hand, then run \(binaryName()) doctor.", code: ExitCode.unreachable)
        } catch {
            fail("could not reach \(identity.displayName): \(error)", code: ExitCode.unreachable)
        }
    }

    public func message(for failure: AgentFailure) -> String {
        let text = expandingCLI(
            guide.refusals.first { $0.failure.reason == failure.reason }?.message(failure)
                ?? "refused: \(failure.message)"
        )
        if let candidates = failure.candidates, !candidates.isEmpty {
            return text + "\n" + candidates.map { "  \($0)" }.joined(separator: "\n")
        }
        return text
    }

    public func rpcMessage(for failure: AgentFailure) -> String {
        switch failure.code {
        case JSONRPCCode.methodNotFound:
            return "the running \(identity.displayName) does not know \(failure.detail ?? "this method"); relaunch it after upgrading"
        case JSONRPCCode.invalidParams:
            return "bad request: \(failure.detail ?? failure.message)"
        default:
            let detail = failure.detail.map { " (\($0))" } ?? ""
            return "\(identity.displayName) could not handle the request: \(failure.message)\(detail)"
        }
    }

    public func exitCode(for failure: AgentFailure) -> Int32 {
        switch failure.code {
        case JSONRPCCode.invalidParams, JSONRPCCode.internalError:
            return ExitCode.failure
        default:
            return ExitCode.unreachable
        }
    }

    public func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T {
        guard let value = JSONCoding.decode(type, from: data) else {
            fail("unreadable reply from \(identity.displayName)", code: ExitCode.unreachable)
        }
        return value
    }

    public func printJSON(_ data: Data) {
        print(JSONCoding.prettyPrinted(data))
    }

    public func fail(_ message: String, code: Int32) -> Never {
        printError(message)
        exit(code)
    }

    public func failUsage(_ message: String) -> Never {
        printError(message)
        printError("Run \(binaryName()) help for usage.")
        exit(ExitCode.usage)
    }

    public func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    public func reasonString(_ reason: Int32) -> String {
        "errno \(reason), \(String(cString: strerror(reason)))"
    }

    public func pad(_ text: String, to width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    private func field(_ label: String) -> String {
        pad("\(label):", to: 9) + " "
    }

    public func resolveInputPath(_ raw: String) -> URL {
        var expanded = raw
        if expanded == "~" || expanded.hasPrefix("~/") {
            expanded = FileManager.default.homeDirectoryForCurrentUser.path + expanded.dropFirst()
        }
        let url = URL(fileURLWithPath: expanded)
        let absolute = expanded.hasPrefix("/")
            ? url
            : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(expanded)
        return absolute.standardizedFileURL
    }

    public func validationIssue(
        for url: URL,
        fileManager: FileManager = .default
    ) -> AddValidationError? {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .pathNotFound
        }
        return isDirectory.boolValue ? nil : .notADirectory
    }
}
