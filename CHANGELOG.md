# Changelog

One entry per tag. The protocol major in `AgentProtocolVersion` moves only
when the wire changes, so a new tag never requires more than a relaunch.

## Unreleased

- Internal cleanup, no API change: one `SymbolicLink` helper replaces the
  symlink code copied into the skill link, the command link and `AppBundle`;
  `JSONCoding` owns the wire's JSON object coding instead of three private
  copies; the client's two ping paths share one `hello`.

## 0.1.2 — 2026-12-22

- The client launches a missing app with `open -g`: it comes up in the
  background, so an agent's call never pulls the window over what the user is
  doing. A `show` method stays the app's way to the front.
- Guide prose may write `{cli}` for the command name the user types;
  `skillText()` and `message(for:)` expand it in the about line, section
  bodies and refusal messages.
- README: the handler example follows the focus convention (`select` only
  selects, `show` raises), replies to `ping` with the library's `Hello`, and
  documents both changes above.

## 0.1.1 — 2026-12-22

- `Command.Option` carries aliases (`-l` for `--language`), may allow an empty
  value (`--title ""` clears a title) and can join a mutually exclusive group
  (`--body` / `--body-file`).
- A command bounds its positional count (`positionals: 1...1`) with one shared
  wording: `get needs an argument`, `list takes no arguments`.
- Found while moving post-i18n's `postctl` onto the package.

## 0.1.0 — 2026-12-22

- First release, extracted from dev-controller and swiftui-starter.
- JSON-RPC 2.0 envelope with line framing, protocol version and error codes;
  Unix domain socket at `~/Library/Application Support/<App>/agent.sock`
  created 0600, with the probe and stale rules that tell "nothing listens"
  from "not allowed to look"; a non-blocking listener; a `@MainActor`
  `AgentSocketServer`; a one-shot `AgentSocketClient` that pings first and
  launches the app when nothing listens.
- `AppIdentity` and `AppBundle` (the real bundle behind a symlink);
  `AgentSkillLink` for the `~/.agents/skills` link: state, install, remove.
- `CommandLineInterface`: the command registry, parsing, `help`, `skill`,
  `version`, `doctor`, the `~/.local/bin` link, refusals to messages and
  exit codes.
