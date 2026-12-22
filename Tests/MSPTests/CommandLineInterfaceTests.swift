import Foundation
import Testing
@testable import MSP

struct CommandLineInterfaceTests {
    private typealias CLI = CommandLineInterface

    private func guide() -> CLI.Guide {
        CLI.Guide(
            about: "Operate TestApp, a macOS file browser with a sidebar of folders.",
            sections: [
                .init(title: "Addressing a folder", body: "By absolute path, or by folder name when it is unique."),
                .init(title: "Loop", body: "1. list 2. add 3. verify"),
            ],
            refusals: [
                .init(.notPermitted, "refused: not permitted"),
                .init(
                    AgentFailure(code: -32002, reason: "unknown-folder", message: "No folder matches"),
                    "no folder matches"
                ),
                .init(
                    AgentFailure(code: -32004, reason: "invalid-path", message: "Path does not exist or is not a directory"),
                    { "path does not exist or is not a directory" + ($0.detail.map { ": \($0)" } ?? "") }
                ),
            ]
        )
    }

    private func makeCLI(socketURL: URL = makeSocketURL()) -> CLI {
        let cli = CLI(identity: testIdentity, guide: guide(), socketURL: socketURL)
        cli.register([
            CLI.Command(
                name: "list", usage: "list [--json]",
                summary: "Print every folder as name<TAB>path.",
                risk: .read, aliases: ["--list"], positionals: 0...0
            ) { _ in exit(0) },
            CLI.Command(
                name: "echo", usage: "echo <text> [-n N] [--mode M] [--json]",
                summary: "Echo the text.",
                risk: .read, acceptsLimit: true, options: [CLI.Option("mode")], positionals: 1...1
            ) { _ in exit(0) },
            CLI.Command(
                name: "add", usage: "add <path>",
                summary: "Add a folder.",
                risk: .local, positionals: 1...1
            ) { _ in exit(0) },
            CLI.Command(
                name: "write", usage: "write [--title T] [--body <text> | --body-file <path>]",
                summary: "Write with options.",
                risk: .local,
                options: [
                    CLI.Option("title", allowsEmpty: true, needs: "a title"),
                    CLI.Option("body", needs: "text", group: "body"),
                    CLI.Option("body-file", needs: "a path, or - for stdin", group: "body"),
                ],
                positionals: 0...2
            ) { _ in exit(0) },
        ])
        return cli
    }

    private func command(_ cli: CLI, _ name: String) -> CLI.Command {
        cli.commands.first { $0.name == name }!
    }

    @Test func registryIsWellFormed() {
        let cli = makeCLI()
        let names = cli.commands.map(\.name)
        #expect(Set(names).count == names.count)
        #expect(names == ["help", "skill", "version", "doctor", "list", "echo", "add", "write"])
        for command in cli.commands {
            #expect(command.usage.hasPrefix(command.name))
            #expect(command.summary.isEmpty == false)
        }
        #expect(cli.commands.contains { $0.risk == .read })
    }

    @Test func recognizesCommandsAndAliases() {
        let cli = makeCLI()
        guard case .run(let list) = cli.parse(["TestApp", "list"]) else {
            Issue.record("list should run")
            return
        }
        #expect(list.command.name == "list")
        #expect(list.arguments.isEmpty)
        #expect(list.json == false)
        #expect(list.limit == nil)
        #expect(list.options.isEmpty)

        for alias in ["-h", "--help"] {
            guard case .run(let help) = cli.parse(["TestApp", alias]) else {
                Issue.record("\(alias) should run help")
                return
            }
            #expect(help.command.name == "help")
        }
        guard case .run(let legacy) = cli.parse(["TestApp", "--list"]) else {
            Issue.record("--list should run list")
            return
        }
        #expect(legacy.command.name == "list")
        #expect(cli.command(named: "nope") == nil)
        #expect(cli.command(named: "--help")?.name == "help")
    }

    @Test func parsesPositionalsJsonLimitAndOptions() {
        let cli = makeCLI()
        guard case .run(let echo) = cli.parse(["TestApp", "echo", "hi", "--json", "-n", "5", "--mode", "dark"]) else {
            Issue.record("echo should run")
            return
        }
        #expect(echo.arguments == ["hi"])
        #expect(echo.json)
        #expect(echo.limit == 5)
        #expect(echo.option("mode") == "dark")
        #expect(echo.option("other") == nil)

        guard case .run(let limited) = cli.parse(["TestApp", "echo", "hi", "--limit", "2"]) else {
            Issue.record("--limit should run echo")
            return
        }
        #expect(limited.limit == 2)
    }

    @Test func rejectsBadOptions() {
        let cli = makeCLI()
        #expect(cli.parse(["TestApp", "list", "--bogus"]) == .invalid("unknown option --bogus for list"))
        #expect(cli.parse(["TestApp", "list", "-x"]) == .invalid("unknown option -x for list"))
        #expect(cli.parse(["TestApp", "list", "-n", "3"]) == .invalid("list does not take -n"))
        #expect(cli.parse(["TestApp", "echo", "-n"]) == .invalid("-n needs a positive number"))
        #expect(cli.parse(["TestApp", "echo", "-n", "0"]) == .invalid("-n needs a positive number"))
        #expect(cli.parse(["TestApp", "echo", "-n", "x"]) == .invalid("-n needs a positive number"))
        #expect(cli.parse(["TestApp", "list", "--mode", "x"]) == .invalid("list does not take --mode"))
        #expect(cli.parse(["TestApp", "list", "--body", "x"]) == .invalid("list does not take --body"))
        #expect(cli.parse(["TestApp", "echo", "--mode"]) == .invalid("--mode needs a value"))
        #expect(cli.parse(["TestApp", "echo", "--mode", ""]) == .invalid("--mode needs a value"))
    }

    @Test func positionalCountsAreUsageErrors() {
        let cli = makeCLI()
        #expect(cli.parse(["TestApp", "echo"]) == .invalid("echo needs an argument"))
        #expect(cli.parse(["TestApp", "echo", "a", "b"]) == .invalid("echo takes only one argument"))
        #expect(cli.parse(["TestApp", "list", "x"]) == .invalid("list takes no arguments"))
        #expect(cli.parse(["TestApp", "write", "a", "b", "c"]) == .invalid("write takes at most 2 arguments"))
        #expect(cli.parse(["TestApp", "help", "a", "b"]) == .invalid("help takes only one argument"))
        guard case .run(let write) = cli.parse(["TestApp", "write", "a", "b"]) else {
            Issue.record("two positionals are fine for write")
            return
        }
        #expect(write.arguments == ["a", "b"])
    }

    @Test func optionsWithAliasesEmptyValuesAndGroups() {
        let cli = makeCLI()
        guard case .run(let write) = cli.parse(["TestApp", "write", "--title", "", "--body-file", "-"]) else {
            Issue.record("write should run")
            return
        }
        #expect(write.option("title") == "")
        #expect(write.option("body-file") == "-")
        #expect(write.option("body") == nil)
        #expect(cli.parse(["TestApp", "write", "--body", "x", "--body-file", "y"]) == .invalid("--body and --body-file can only be given once"))
        #expect(cli.parse(["TestApp", "write", "--body-file", "y", "--body", "x"]) == .invalid("--body and --body-file can only be given once"))
        #expect(cli.parse(["TestApp", "write", "--title"]) == .invalid("--title needs a title"))
        #expect(cli.parse(["TestApp", "write", "--body-file"]) == .invalid("--body-file needs a path, or - for stdin"))
    }

    @Test func unknownArgumentsFallThroughToTheGui() {
        let cli = makeCLI()
        #expect(cli.parse([]) == .gui)
        #expect(cli.parse(["TestApp"]) == .gui)
        #expect(cli.parse(["TestApp", "-psn_0_123456"]) == .gui)
        #expect(cli.parse(["TestApp", "/tmp/some-folder", "--flag"]) == .gui)
        #expect(cli.parse(["TestApp", "list"]) != .gui)
    }

    @Test func caseSensitiveLikeUnixTools() {
        let cli = makeCLI()
        #expect(cli.parse(["TestApp", "List"]) == .gui)
        #expect(cli.parse(["TestApp", "LIST"]) == .gui)
        #expect(cli.parse(["TestApp", "ADD", "/tmp/x"]) == .gui)
    }

    @Test func helpListsEveryCommand() {
        let cli = makeCLI()
        let help = cli.helpText(for: nil)
        #expect(help.hasPrefix("TestApp — command line"))
        for command in cli.commands {
            #expect(help.contains(command.usage))
        }
        #expect(help.contains("Any other argument starts the GUI."))
        let one = cli.helpText(for: command(cli, "add"))
        #expect(one.contains("add <path>"))
        #expect(one.contains("risk: local"))
    }

    @Test func skillGuideIsGeneratedFromTheRegistryAndTerminated() {
        let cli = makeCLI()
        let guide = cli.skillText()
        #expect(guide.hasPrefix("[testctl:skill] testctl usage guide v0.3 (macos)"))
        #expect(guide.hasSuffix("[testctl:skill] end of guide v0.3"))
        for command in cli.commands {
            #expect(guide.contains(command.usage))
        }
        #expect(guide.contains("# testctl"))
        #expect(guide.contains("Operate TestApp, a macOS file browser with a sidebar of folders."))
        #expect(guide.contains("## Addressing a folder\nBy absolute path, or by folder name when it is unique."))
        #expect(guide.contains("## Loop\n1. list 2. add 3. verify"))
        #expect(guide.contains("retry it with Full Access"))
        #expect(guide.contains("3 refused by the app (not-permitted, unknown-folder, invalid-path) · 64 usage error."))
        #expect(guide.contains("  list [--json]"))
        #expect(guide.contains("  [read]"))
    }

    @Test func versionLineNamesBothVersions() {
        let cli = makeCLI()
        #expect(cli.versionLine() == "TestApp 0.3 (agent protocol \(AgentProtocolVersion.description), JSON-RPC 2.0)")
    }

    @Test func guideProseNamesTheCommandThroughThePlaceholder() {
        let cli = CLI(
            identity: testIdentity,
            guide: CLI.Guide(
                about: "Operate TestApp. Run {cli} list first.",
                sections: [.init(title: "Addressing a folder", body: "By name when unique ({cli} status demo).")],
                refusals: [.init(.notPermitted, "{cli} refuses: not permitted")]
            ),
            socketURL: makeSocketURL()
        )
        let binary = cli.binaryName()
        let guide = cli.skillText()
        #expect(guide.contains("Run \(binary) list first."))
        #expect(guide.contains("By name when unique (\(binary) status demo)."))
        #expect(guide.contains("{cli}") == false)
        #expect(cli.message(for: .notPermitted) == "\(binary) refuses: not permitted")
    }

    @Test func refusalMessages() {
        let cli = makeCLI()
        let unknown = AgentFailure(code: -32002, reason: "unknown-folder", message: "No folder matches")
        #expect(cli.message(for: unknown) == "no folder matches")
        #expect(cli.message(for: unknown.with(candidates: ["/a", "/b"])) == "no folder matches\n  /a\n  /b")
        let invalidPath = AgentFailure(code: -32004, reason: "invalid-path", message: "Path does not exist or is not a directory")
        #expect(cli.message(for: invalidPath.with(detail: "/tmp/nope")) == "path does not exist or is not a directory: /tmp/nope")
        #expect(cli.message(for: .notPermitted) == "refused: not permitted")
        #expect(cli.message(for: AgentFailure(code: -32009, reason: "other", message: "Something else")) == "refused: Something else")
    }

    @Test func protocolErrorsAndExitCodes() {
        let cli = makeCLI()
        let unknown = AgentFailure.methodNotFound.with(detail: "theme")
        #expect(cli.rpcMessage(for: unknown).contains("does not know theme"))
        #expect(cli.exitCode(for: unknown) == CLI.ExitCode.unreachable)
        #expect(cli.rpcMessage(for: .invalidParams.with(detail: "folder")) == "bad request: folder")
        #expect(cli.exitCode(for: .invalidParams) == CLI.ExitCode.failure)
        #expect(cli.exitCode(for: .handlerUnavailable) == CLI.ExitCode.failure)
        #expect(cli.rpcMessage(for: AgentFailure(code: -32005, reason: "x", message: "Boom").with(detail: "why")).contains("(why)"))
    }

    @Test func sandboxNoteNamesTheCommandAndTheApp() {
        let cli = makeCLI()
        #expect(cli.sandboxNote() == "Agent note: if testctl runs in the default agent sandbox, retry with Full Access. Otherwise launch TestApp manually.")
    }

    @Test func prettyPrinting() {
        let pretty = JSONCoding.prettyPrinted(Data(#"{"b":1,"a":[1,2]}"#.utf8))
        #expect(pretty == "{\n  \"a\" : [\n    1,\n    2\n  ],\n  \"b\" : 1\n}")
        #expect(JSONCoding.prettyPrinted(Data("not json".utf8)) == "not json")
    }

    // MARK: Links

    @Test func linkStateDescribesEveryShape() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = makeCLI()

        let skill = root.appendingPathComponent("test-app", isDirectory: true)
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("linked-skill")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: skill)

        #expect(cli.linkState(link, requiredFile: "SKILL.md").contains("missing SKILL.md"))
        try Data("---".utf8).write(to: skill.appendingPathComponent("SKILL.md"))
        #expect(cli.linkState(link, requiredFile: "SKILL.md") == "\(link.path) -> \(skill.path)")

        let dangling = root.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("missing"))
        #expect(cli.linkState(dangling).contains("missing target"))

        let regular = root.appendingPathComponent("regular")
        try Data("keep".utf8).write(to: regular)
        #expect(cli.linkState(regular).contains("not a symlink"))

        let absent = root.appendingPathComponent("absent")
        #expect(cli.linkState(absent) == "not linked")
        #expect(cli.linkState(absent, missingHint: "install it from Settings") == "not linked — install it from Settings")
    }

    @Test func installCommandLinkReplacesLinksAndSparesRegularFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-bin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = makeCLI()
        let manager = FileManager.default
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        let link = bin.appendingPathComponent("testctl")
        let executable = root.appendingPathComponent("TestApp.app/Contents/MacOS/TestApp", isDirectory: true)
        try manager.createDirectory(at: executable, withIntermediateDirectories: true)

        try manager.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("moved-away"))
        cli.installCommandLink(executable: executable, in: bin)
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == executable.path)

        cli.installCommandLink(executable: executable, in: bin)
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == executable.path)

        try manager.removeItem(at: link)
        try Data("own".utf8).write(to: link)
        cli.installCommandLink(executable: executable, in: bin)
        #expect(try String(contentsOf: link, encoding: .utf8) == "own")
    }

    // MARK: Paths

    @Test func resolveInputPathExpandsTildeAndRelative() {
        let cli = makeCLI()
        let home = URL(fileURLWithPath: FileManager.default.homeDirectoryForCurrentUser.path)
            .standardizedFileURL.path
        #expect(cli.resolveInputPath("~").path == home)
        #expect(cli.resolveInputPath("~/a/b").path == home + "/a/b")

        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .standardizedFileURL.path
        #expect(cli.resolveInputPath("a/b").path == cwd + "/a/b")
        #expect(cli.resolveInputPath("a/./b/../c").path == cwd + "/a/c")
        #expect(cli.resolveInputPath("/tmp/./x/../y").path == "/tmp/y")
    }

    @Test func validationIssueClassifiesPaths() throws {
        let cli = makeCLI()
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-validation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        #expect(cli.validationIssue(for: temp) == nil)

        let file = temp.appendingPathComponent("file.txt")
        try Data("x".utf8).write(to: file)
        #expect(cli.validationIssue(for: file) == .notADirectory)

        let missing = temp.appendingPathComponent("missing-folder")
        #expect(cli.validationIssue(for: missing) == .pathNotFound)
    }

    // MARK: Doctor

    @Test func doctorReportsAMissingListenerAndTheLinks() throws {
        let socketURL = makeSocketURL()
        let cli = makeCLI(socketURL: socketURL)
        let report = cli.doctorReport()
        #expect(report.contains("socket:   \(socketURL.path)"))
        #expect(report.contains("listener: not running — the next command launches the app"))
        #expect(report.contains("skill:    "))
        #expect(report.hasSuffix("skill:    not linked — install it from Settings › Agent in the app"))
    }

    @Test func doctorNamesAPathTooLongForTheKernel() {
        let long = FileManager.default.temporaryDirectory
            .appendingPathComponent(String(repeating: "l", count: 120), isDirectory: true)
            .appendingPathComponent("agent.sock")
        let cli = makeCLI(socketURL: long)
        #expect(cli.doctorReport().contains("bytes; the kernel limit is \(AgentSocketPath.maxPathBytes)"))
    }

    @Test @MainActor func doctorReportsTheRunningListener() async throws {
        let socketURL = makeSocketURL()
        let server = AgentSocketServer<TestRequest>(socketURL: socketURL)
        server.provide(makeHandler())
        server.start()
        #expect(server.isListening)
        defer { server.stop() }

        let cli = makeCLI(socketURL: socketURL)
        let report = try await doctorReport(offMain: cli)
        #expect(report.contains("listener: TestApp 0.3, protocol \(AgentProtocolVersion.description), pid \(ProcessInfo.processInfo.processIdentifier)"))
        #expect(report.contains("length:") == false)
        #expect(report.contains("testctl:  not linked — launch the .app once to link it"))
    }

    @Test @MainActor func doctorFlagsAListenerOnAnotherProtocolMajor() async throws {
        let socketURL = makeSocketURL()
        let server = AgentSocketServer<TestRequest>(socketURL: socketURL)
        server.provide(makeHandler(protocolVersion: "9.9"))
        server.start()
        defer { server.stop() }

        let report = try await doctorReport(offMain: makeCLI(socketURL: socketURL))
        #expect(report.contains("protocol 9.9"))
        #expect(report.contains("protocol: this ") && report.contains(" speaks \(AgentProtocolVersion.description); relaunch TestApp to upgrade the running copy"))
    }

    private func doctorReport(offMain cli: CommandLineInterface) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: .success(cli.doctorReport()))
            }
        }
    }
}

