# AGENTS.md

Guidance for AI coding agents working in this repository.

## What this is

`MSP` is a Swift package (SwiftPM only, no `.xcodeproj`; Swift tools 5.9,
macOS 12+) that lets a coding agent operate a macOS app: a Unix domain socket
carrying JSON-RPC 2.0, a CLI registry that drives `help` / `skill` / `doctor`,
and the `~/.agents/skills` link. It is extracted from dev-controller and
swiftui-starter; those apps copy the same code and this package is the version
they should depend on. `README.md` is the integration guide.

## Commands

- `swift build` — build the library
- `swift test` — the whole suite; run it **outside the sandbox** (see below)
- `swift test --filter JSONRPCTests` — one suite

## Rules

- English only: code, comments, docs, commit messages. No language mirrors.
- No code comments unless a line hides a trap the next reader would break
  (the non-blocking listener, the bind → chmod → listen order, the symlink
  that must never be followed). Everything else reads from the names.
- Public API lives in `Sources/MSP`; nothing there may touch `Bundle.module`,
  `L10n` or the app's `AppInfo`. The app passes its `AppIdentity` and its
  `Bundle.module` explicitly.
- Wire compatibility is `AgentProtocolVersion.major`. Changing the framing or
  the envelope bumps it; adding a method does not.
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`). Sockets are
  bound under `FileManager.temporaryDirectory` with unique names; never touch
  the real `~/Library/Application Support` or `~/.agents`.

## Gotchas

- The sandbox denies `bind` and `connect` on Unix sockets (`EPERM`), so the
  real-socket suite only passes outside it. Inside the sandbox, a denied
  connect must read as *blocked*, never as *stale*: never unlink a live
  socket or launch a second app on a denied probe.
- The server routes every request through the main actor, so a test must send
  from a background queue — a synchronous send on the main actor deadlocks
  into per-request timeouts.
- The listener fd stays non-blocking and its accept loop drains until `accept`
  returns -1; a blocking listener parks the queue after the first connection.
- `sockaddr_un.sun_path` holds 104 bytes, terminator included; the socket file
  name stays short and fixed.
- `.process` flattens resource subdirectories in a consuming app; a bundled
  skill needs its own `.copy` root.

