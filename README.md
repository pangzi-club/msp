# MSP

A Swift package that lets a coding agent operate a macOS app. The app binary
also answers a CLI, every CLI command talks to the running app over a Unix
domain socket carrying JSON-RPC 2.0, and the skill that teaches agents about
it ships inside the bundle. Extracted from dev-controller and swiftui-starter
so an app can depend on it instead of copying the transport, the protocol,
the CLI and the skill link.

## Install

```swift
.package(url: "https://github.com/pangzi-club/msp.git", from: "0.1.2")
```

or, while developing side by side, `.package(path: "../msp")`. Add
`.product(name: "MSP", package: "msp")` to the target that holds the app
code. macOS 12+, Swift tools 5.9. [CHANGELOG.md](CHANGELOG.md) lists what
each tag changed.

## Migrating an app that carries its own copy

The package was extracted from apps that shipped these files, so an app with
`AgentSocket.swift`, `AgentSkillLink.swift`, `AgentProtocol.swift`,
`AppBundle.swift` and `CommandLineInterface.swift` moves onto it in one
pass. The five files and the tests that covered them (`AgentProtocolTests`,
`AgentSkillLinkTests`) go: they are the same code as the package's, and two
copies of `AgentSocketServer` / `AgentFailure` cannot be imported together.

1. `Package.swift`: add the package above and
   `.product(name: "MSP", package: "msp")` to the library, the executable
   and the test target.
2. `AppInfo.swift`: add `build`, `commandName` and `skillName` next to
   `displayName`, `bundleID` and `version` — plain single-line string
   literals, scripts read them.
3. Write `Agent/AgentProtocol.swift` from the skeleton below. It is the old
   `AgentProtocol.swift` minus the transport: only the methods, params and
   refusal codes remain, declared on the package's types.
4. Write `Agent/AgentCLI.swift`: the old command table and guide prose on
   the registry (see [The CLI](#the-cli)). `{cli}` stands for the command
   name in prose.
5. Wire it as in [Wiring](#wiring): `AgentServer(for: .app)` in the app,
   `AgentCLI.shared.handleIfNeeded()` and `installCommandLinkIfNeeded()` in
   `init`, `provide { await handler.handle($0) }` where the stores live,
   `AgentSkillLink.state / install / remove(for: .app, in: .module)` in
   Settings. `select` only selects; `show` raises.
6. Keep the tests that exercise app logic (the handler, CLI parsing and
   rendering, the real-socket round trip) and drop the ones that only
   exercised the deleted files. Add a bundled-skill test that reads
   `SKILL.md` through `AgentSkillLink.skillDirectory(for: .app, in: .module)`.
7. Add a "Where it connects" section to `SKILL.md` naming the socket path,
   and point `README.md` and `AGENTS.md` at the package instead of the
   deleted files.

Then `swift test` outside the sandbox, `make install`, and a run of the real
CLI against the installed app. If the app's own protocol major differed from
the package's, a still-running old copy answers with a relaunch hint once.

### Skeleton for `Agent/AgentProtocol.swift`

```swift
import Foundation
import MSP

public extension AppIdentity {
    static var app: AppIdentity {
        AppIdentity(
            displayName: AppInfo.displayName,
            bundleID: AppInfo.bundleID,
            version: AppInfo.version,
            build: AppInfo.build,
            commandName: AppInfo.commandName,
            skillName: AppInfo.skillName
        )
    }
}

public enum AgentCode {
    public static let unknownThing = -32002
}

public extension AgentFailure {
    static let unknownThing = AgentFailure(code: AgentCode.unknownThing, reason: "unknown-thing", message: "No thing matches")
}

public enum AgentMethod: String, RPCMethod {
    case ping, snapshot, select, show
}

public struct AgentParams: RPCParams {
    public var thing: String?

    public init() {}

    public init(thing: String? = nil) {
        self.thing = thing
    }
}

public typealias AgentRequest = RPCRequest<AgentMethod, AgentParams>

public typealias AgentServer = AgentSocketServer<AgentRequest>

public extension AgentRequest {
    init(method: AgentMethod, thing: String? = nil) {
        self.init(method: method, params: AgentParams(thing: thing))
    }
}
```

The glue is about 25 lines: `AppIdentity.app` hands the app's constants to
the package (the library never reads `AppInfo` itself), the two typealiases
name the request and the server bound to it (`init(for:)` cannot infer a
generic), `init()` lets the package decode a request without `params`, and
the convenience inits keep call sites short. Everything else in the file is
the app's own surface.

## How it fits together

- One binary, two faces. `CommandLineInterface.handleIfNeeded()` runs in the
  `@main` initializer before any GUI setup; an argument that names no command
  falls through to the regular launch.
- The wire is JSON-RPC 2.0, one message per line. `method` is the CLI command
  name, `params` its arguments. Errors use the spec's codes plus
  `-32000…-32099` for the app's own refusals, with `data.reason` and optional
  `data.detail` / `data.candidates`.
- Every call pings first (5 s) and refuses a listener on another protocol
  major, or one that stays silent: a new CLI against a still-running old app
  fails in seconds with a relaunch hint instead of at the request timeout.
- The socket lives at `~/Library/Application Support/<App>/agent.sock`, created
  0600 by the listener. The file permission is the whole authentication: the
  trust boundary is the same user. A bare `swift run` binary gets
  `agent-bare.sock` beside it, so the two forms keep separate state.
- "Nothing listens" is decided by errno. Only `ENOENT` / `ECONNREFUSED` (and
  the not-a-socket variants) may clear a stale file or launch the app; any
  other errno, such as `EPERM` under a sandbox, fails fast as *blocked*.
- A missing app is launched with `open -g`: it comes up in the background,
  window and all, without pulling focus from what the user is doing. The app
  side follows the same convention — `select` changes the selection and at
  most reopens a closed window; a separate `show` method is the explicit
  request to bring the app to the front.
- Exit codes: 0 ok · 1 bad input or failed operation · 2 app unreachable or
  timed out · 3 refused by the app · 64 usage error.

## What the library covers, what the app writes

| Library | App |
| --- | --- |
| JSON-RPC envelope, line framing, protocol version, error codes | the method enum and params struct |
| socket path, POSIX transport, listener, `@MainActor` server, one-shot client | the request handler with its business logic |
| `AppIdentity`, `AppBundle`, `AgentSkillLink` | `AppInfo` (scripts parse it) and the bundled `SKILL.md` |
| `CommandLineInterface`: registry, parsing, `help`, `skill`, `version`, `doctor`, `~/.local/bin` link, error → message / exit code | the command list, the guide prose and the text layout of each reply |
| the skill link state, install and remove | the Settings › Agent card that calls them |

## App side

### Identity

Keep `AppInfo.swift` as the single source of truth (the bundle scripts parse
it) and derive the library's identity from it:

```swift
enum AppInfo {
    static let displayName = "DemoExplorer"
    static let bundleID = "org.bhwang.DemoExplorer"
    static let version = "0.1"
    static let build = "1"
    static let commandName = "democtl"
    static let skillName = "demo-explorer"
}

extension AppIdentity {
    static var app: AppIdentity {
        AppIdentity(
            displayName: AppInfo.displayName, bundleID: AppInfo.bundleID,
            version: AppInfo.version, build: AppInfo.build,
            commandName: AppInfo.commandName, skillName: AppInfo.skillName
        )
    }
}
```

### Methods and params

The method names are the CLI command names. `ping` is mandatory: the client
uses it for the protocol check. Every field of the params struct is optional
and the struct provides `init()`, so an older peer decodes a newer request
unchanged and a method reads only what it needs.

```swift
enum AgentMethod: String, RPCMethod {
    case ping, snapshot, files, select, show, add, remove
}

struct AgentParams: RPCParams {
    var folder: String?
    var path: String?

    init() {}
    init(folder: String? = nil, path: String? = nil) {
        self.folder = folder
        self.path = path
    }
}

typealias AgentRequest = RPCRequest<AgentMethod, AgentParams>

extension AgentRequest {
    init(method: AgentMethod, folder: String? = nil, path: String? = nil) {
        self.init(method: method, params: AgentParams(folder: folder, path: path))
    }
}
```

Replies are plain `Codable` types; dates travel as ISO 8601 through
`JSONCoding`. The handler returns `.encoded(value)` or `.failure(...)`.
`ping` replies with the library's own `Hello`:

```swift
@MainActor
struct AgentRequestHandler {
    var folders: () -> [Folder] = { [] }
    /// Opens a folder in the window without pulling focus.
    var selectFolder: (Folder) -> Void = { _ in }
    /// Brings the main window to the front.
    var showWindow: () -> Void = {}

    func handle(_ request: AgentRequest) async -> Result<Data, AgentFailure> {
        switch request.method {
        case .ping:
            return .encoded(Hello(
                appVersion: AppInfo.version,
                protocolVersion: AgentProtocolVersion.description,
                pid: ProcessInfo.processInfo.processIdentifier
            ))
        case .select:
            guard let folder = resolve(request.folder) else {
                return .failure(.unknownFolder)
            }
            selectFolder(folder)
            return .encoded(SelectResult(ok: true, detail: "selected", path: folder.path))
        case .show:
            showWindow()
            return .encoded(SelectResult(ok: true, detail: "shown", path: nil))
        default:
            return .failure(.unknownRequest)
        }
    }
}

extension AgentFailure {
    static let unknownFolder = AgentFailure(code: -32002, reason: "unknown-folder", message: "No folder matches")
}
```

Handlers run on the main actor, where the stores live. Blocking work (git, a
slow directory) hops off with `await Task.detached { ... }.value` inside the
handler; the reply is written when the handler returns.

**Focus.** An agent's call must never pull the user out of what they are
doing, so `select` only changes the selection and at most reopens a window
the user closed; `show` is what brings the app forward when the user should
look. Wire the two closures from the scene that owns the selection:

```swift
handler.selectFolder = { folder in
    selection = folder.id
    reopenMainWindowIfNeeded()
}
handler.showWindow = {
    reopenMainWindowIfNeeded()
    NSApplication.shared.activate(ignoringOtherApps: true)
    NSApplication.shared.windows.first(where: \.canBecomeMain)?.makeKeyAndOrderFront(nil)
}

func reopenMainWindowIfNeeded() {
    let visible = NSApplication.shared.windows.contains { $0.isVisible && $0.canBecomeMain }
    if !visible { openWindow(id: "main") }
}
```

### Wiring

```swift
public typealias AgentServer = AgentSocketServer<AgentRequest>

@main
struct DemoExplorerApp: App {
    @StateObject private var agentServer = AgentServer(for: .app)

    init() {
        AgentCLI.shared.handleIfNeeded()
        AgentCLI.shared.installCommandLinkIfNeeded()
    }

    var body: some Scene {
        Window("", id: "main") {
            ContentView()
                .onAppear {
                    agentServer.provide { request in await makeHandler().handle(request) }
                    agentServer.start()
                }
        }
    }
}
```

Install the handler from the scene that owns the stores, so requests still
work while the main window is closed. `AgentSocketServer` is an
`ObservableObject` that publishes `isListening`, `socketURL` and
`connectionCount` for the UI. The typealias pins the request type, so
`AgentServer(for: .app)` and `AgentServer(socketURL:)` need no generic
argument; `init(for:)` alone cannot infer one.

### The CLI

The registry drives parsing, `help` and the `skill` guide, so a command added
to the table is everywhere at once. `--json` is universal; `-n N` and the
`--<option> <value>` flags only when the command declares them. An `Option`
may carry aliases (`-l` for `--language`), allow an empty value
(`--title ""` clears a title) and belong to a group whose members are
mutually exclusive (`--body` / `--body-file`). `positionals` bounds the
argument count with the same wording everywhere (`get needs an argument`,
`list takes no arguments`).

```swift
enum AgentCLI {
    static let shared: CommandLineInterface = {
        let cli = CommandLineInterface(identity: .app, guide: guide)
        cli.register([
            CommandLineInterface.Command(
                name: "list", usage: "list [--json]",
                summary: "Print every folder as name<TAB>path, in sidebar order.",
                risk: .read, aliases: ["--list"], positionals: 0...0
            ) { invocation in list(invocation) },
            CommandLineInterface.Command(
                name: "update", usage: "update <article> [--language <lang>] [--title <title>]",
                summary: "Edit a version's title.",
                risk: .local,
                options: [
                    .init("language", aliases: ["-l"], needs: "a language code"),
                    .init("title", allowsEmpty: true, needs: "a title"),
                ],
                positionals: 1...1
            ) { invocation in update(invocation) },
            CommandLineInterface.Command(
                name: "select", usage: "select <folder>",
                summary: "Open the folder in the app without pulling focus; reopens a closed window.",
                risk: .local, positionals: 1...1
            ) { invocation in select(invocation) },
            CommandLineInterface.Command(
                name: "show", usage: "show",
                summary: "Bring the main window to the front.",
                risk: .local, positionals: 0...0
            ) { _ in show() },
        ])
        return cli
    }()

    private static func list(_ invocation: CommandLineInterface.Invocation) -> Never {
        let snapshot = shared.decode(Snapshot.self, shared.call(.init(method: .snapshot)))
        if invocation.json {
            shared.printJSON(JSONCoding.encode(snapshot) ?? Data())
            exit(0)
        }
        for folder in snapshot.folders {
            print("\(folder.name)\t\(folder.path)")
        }
        exit(0)
    }

    private static let guide = CommandLineInterface.Guide(
        about: "Operate DemoExplorer, a macOS file browser with a sidebar of folders.",
        sections: [
            .init(title: "Addressing a folder", body: "By absolute path, or by folder name when it is unique."),
            .init(title: "Loop", body: "1. snapshot to see the state. 2. Act: select, add, remove. 3. Verify with snapshot."),
        ],
        refusals: [
            .init(.notPermitted, "refused: not permitted"),
            .init(.unknownFolder, "no folder matches"),
        ]
    )
}
```

`{cli}` in the about line, a section body or a refusal message becomes the
name the user types (`{cli} status demo` → `democtl status demo`), so the
prose never hardcodes the command.

`call` connects (launching the app when nothing listens), checks the protocol,
sends the request and prints and exits on every failure; `decode` turns the
payload into a reply type; `invocation.option("language")` reads a declared
option. The `skill` guide ends with a sentinel line so a reader can detect
truncation.

### The skill

Bundle the skill under `Sources/<App>/AgentSkill/<skill-name>/` and declare
the root with `.copy("AgentSkill")` — `.process` flattens subdirectories and
drops `SKILL.md` at the bundle root. The skill is a thin shell: frontmatter
(`name`, a `description` that names the app, the command and the triggers)
and "before any task run `<cli> skill` and follow its output".

The link is the user's call, from the .app only. A Settings row reads
`AgentSkillLink.state(for: .app, in: .module)` every time (never a stored
flag) and offers install / remove:

```swift
try AgentSkillLink.install(for: .app, in: .module)   // ~/.agents/skills/<skill-name> → the bundle
try AgentSkillLink.remove(for: .app)                 // unlinks, never follows into the bundle
```

Pass the module's `Bundle.module` explicitly and only from the settings UI:
through the `~/.local/bin/<cli>` symlink no candidate path holds the resource
bundle, and SwiftPM's accessor traps. A bare binary offers no install.

## Sandbox

Assume the agent's default sandbox denies the socket connect. Every blocked
command prints the same note — `Agent note: if <cli> runs in the default agent
sandbox, retry with Full Access. Otherwise launch <App> manually.` — and the
generated guide and the `SKILL.md` both say so up front, so the agent asks for
the approval itself instead of reporting the app as down.

## Tests

`swift test` outside the sandbox: the real-socket suite binds and connects,
which the sandbox refuses with `EPERM`. The test client sends from a background
queue because the server routes every request through the main actor.

## Layout

| File | What it holds |
| --- | --- |
| `Sources/MSP/AppIdentity.swift` | display name, bundle id, versions, CLI command and skill name every other piece reads |
| `Sources/MSP/AppBundle.swift` | the real bundle behind a symlinked binary |
| `Sources/MSP/SymbolicLink.swift` | read, replace and remove symlinks without following them; shared by the command link, the skill link and `AppBundle` |
| `Sources/MSP/AgentProtocol.swift` | protocol version, error codes, `AgentFailure` |
| `Sources/MSP/JSONRPC.swift` | request ids, envelope decoding, responses, line framing |
| `Sources/MSP/JSONCoding.swift` | ISO 8601 encode / decode, pretty printing, and the JSON object coding the wire uses |
| `Sources/MSP/RPCRequest.swift` | `RPCMethod`, `RPCParams`, the generic `RPCRequest<Method, Params>` |
| `Sources/MSP/AgentSocketPath.swift` | socket path, kernel limit, probe / stale rules |
| `Sources/MSP/SocketFileDescriptor.swift` | POSIX connect, bind, read and write |
| `Sources/MSP/AgentSocketListener.swift` | accept loop, line reassembly, protocol errors answered on its own queue |
| `Sources/MSP/AgentSocketServer.swift` | `@MainActor` observable server that routes to the handler |
| `Sources/MSP/AgentSocketClient.swift` | one-shot client: ping check, request, background launch when nothing listens |
| `Sources/MSP/AgentSkillLink.swift` | `~/.agents/skills` link: state, install, remove |
| `Sources/MSP/CommandLineInterface.swift` | command registry, parsing, `help`, `skill`, `version`, `doctor`, links, exit codes |

