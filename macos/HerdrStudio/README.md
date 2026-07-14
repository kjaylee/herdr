# Herdr Studio macOS MVP

Herdr Studio is a Swift 6 SwiftPM macOS app for creating Herdr
project workspaces, launching guarded coding agents, and observing or messaging
agents managed by a local Herdr server. It is a native control room for
developers who run multiple projects or coding agents at the same time.
It uses the MIT-licensed SwiftTerm 1.13.x package to render terminal snapshots
and collect keyboard input.

## Requirements

- macOS 14 or newer
- Swift 6 / Xcode 16 or newer
- Herdr and at least one supported agent CLI (`codex` or `claude`)

Herdr Studio resolves each executable from the app's `PATH`, then checks
`/opt/homebrew/bin`, `/usr/local/bin`, and the current user's `~/.local/bin`.
If an executable cannot be found, the UI reports the executable name and every
path that was checked.

## Run

```bash
swift run HerdrStudio
```

Use **Add Project** to choose a folder and create a focused Herdr workspace.
Enter a main goal, then start Codex, Claude, or a planner/executor/verifier goal
orchestrator in the selected project. Codex is launched with
`-s workspace-write -a on-request <goal>`; Claude uses
`--permission-mode auto <goal>`. Executables and arguments are always passed as
an argv array. Herdr Studio does not construct shell command strings or add
permission-bypass flags.

Status and agents refresh automatically once per second. While a terminal is
open, Studio polls `herdr pane read <pane> --source visible --format ansi` about
every 350 ms and renders changed revisions with SwiftTerm. Keyboard bytes are
sent only to the currently selected pane with `herdr pane send-text`; malformed
UTF-8 and NUL bytes are rejected before launching Herdr. **Interrupt** remains
an explicit `ctrl+c` through `herdr pane send-keys`. Snapshot pane cwd values
restore project paths after relaunch, so an existing workspace can start its
first agent. A blocked agent or workspace displays a manual-confirmation banner
and cannot receive an automatic execution-profile approval.

## Approval boundary

Studio makes low-risk, project-local decisions automatically: reads, searches,
tests, guarded agent starts, and writes that normalize inside the selected
project root. It does not silently approve destructive commands, writes outside
the project, credential access, privilege escalation, publication, deployment,
pushes, or external messages. A blocked Herdr agent always requires human
confirmation in its terminal.

This boundary is intentional. Herdr currently reports an agent-level blocked
state, not a complete machine-readable description of the requested action.
Treating that state as enough evidence for automatic approval would be unsafe.

## Build the app bundle

```bash
sh scripts/build-app.sh
```

The script performs a release build and creates both `dist/HerdrStudio` and a
validated `dist/Herdr Studio.app` containing `Info.plist`, the Mach-O
executable, the source notice, and the complete Herdr license. It intentionally
does not apply a Developer ID signature or notarize either artifact. The build
script applies a local ad-hoc signature after assembling the resources and
verifies the completed bundle. The current script produces a binary for the
host architecture; a public release pipeline must build and test every
advertised architecture.

## Verify

```bash
swift test
swift build
sh scripts/build-app.sh
```

The approval policy is deny-first and selects only the guarded profiles above.
It automatically permits only reads, searches, tests, guarded starts, and edits
whose normalized path remains inside the configured project root. Destructive
actions, writes outside the project, push/deploy, external messages, secret
access, privilege escalation, unknown actions, and all actions proposed while
an agent is blocked require confirmation. Terminal and CLI error output masks
common API keys, bearer tokens, passwords, tokens, and secrets before display.

## License and source

Herdr Studio is part of Herdr and is available under the GNU Affero General
Public License v3.0 or later (AGPL-3.0-or-later), or under a commercial license.
The complete AGPL text from the repository is included in every app bundle.
The upstream Herdr source is available at
<https://github.com/ogulcancelik/herdr>. A distributor of Herdr Studio must
publish the exact corresponding source for its modified build and replace this
repository-local wording with the public fork URL before release. See
[NOTICE](NOTICE) for the source obligation and upstream commercial-license
contact.

## Known integration constraints

- Existing Terminal, Codex, or Claude processes are not imported; agents must
  be created in a Herdr workspace.
- Codex may stop on its first-run local-hook trust review. Studio deliberately
  does not trust hooks on the user's behalf.
- Agent hooks inherit the launch environment. A minimal graphical-app `PATH`
  can make hook programs such as `node` unavailable even when the agent CLI is
  found; configure Herdr's clean-shell wrapper or use absolute hook paths.
- Herdr 0.x can occasionally report a native hook relay outage while several
  agents are starting. Studio preserves the session and exposes the error; it
  never retries an approval or destructive action automatically.
- The terminal bridge is not a direct PTY attachment or raw byte stream. Herdr
  remains the PTY owner; Studio repeatedly replaces SwiftTerm's screen from a
  visible ANSI snapshot and sends user input back through Herdr's pane API.
- Studio does not resize Herdr's PTY when its window changes size. SwiftTerm's
  local display geometry can therefore differ from the server-owned pane until
  Herdr exposes a supported resize contract. No row or column control is shown.
- Direct terminal input is manual intervention and can execute arbitrary
  commands in the selected pane. It is never forwarded to a pane that is no
  longer selected, but it is not an automatic approval decision.
