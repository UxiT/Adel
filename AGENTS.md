# AGENTS.md

This file provides guidance to coding agents (Kimi Code, Claude Code, Codex CLI, and others) working in this repository. Keep it in sync with `CLAUDE.md`.

Adel is a native macOS 26+ (arm64) SwiftUI Agentic Development Environment (ADE) for running several coding-agent sessions (Claude Code, Kimi Code, Codex CLI, and custom agents) in parallel, with a Decision Inbox, project docs, and a lightweight file-backed task board: a task is a prompt with attachments that can be dropped into a session, optionally in its own git worktree. Product spec: `docs/SPEC.md`; user-facing overview and hotkeys: `README.md`. All UI strings, error messages, docs, prompts and scripts are strictly English-only (no localization tables).

**Do not add comments to any file.** This includes documentation comments, section markers, commented-out code, generated templates and code examples. Put explanations in Markdown prose. Preserve required tool directives, shebangs, managed configuration delimiters and literal test data.

## Build & test

Only Command Line Tools are installed — no Xcode. Everything goes through SwiftPM and the scripts:

| Command | Purpose |
|---|---|
| `scripts/build-app.sh` | Build the release app in `build/Adel.app` and install it in `/Applications` |
| `scripts/build-app.sh debug` | Build and install the debug app |
| `scripts/test.sh` | Check for comments and run the unit tests |
| `scripts/test.sh --filter HistoryTests` | Run one suite |
| `scripts/test.sh --filter "TaskFileFormat/roundTrip"` | Run one test |
| `scripts/release.sh 0.2.0 [--notes notes.md] [--dry-run]` | Publish a GitHub release and Sparkle appcast after [release setup](README.md#release-setup) |
| `scripts/build-excalidraw-editor.sh` | Use Bun to build the optional Excalidraw zip in `build/excalidraw/` and print its SHA-256 digest |

Every call to `scripts/build-app.sh` installs the app, including from `scripts/release.sh --dry-run`. The `--install` flag is kept for compatibility.

Use `scripts/test.sh`, not bare `swift test` — under CLT the latter cannot find the Testing framework. Tests cover `ArtelCore` only; the app target has no tests.

CLT constraints that matter when adding code or dependencies:
- SwiftUI/Observation macros that need Xcode's plugin are unavailable: no `@Entry`, no `#Preview`. Dependencies that use them (e.g. Textual) won't build — that is why short read-only markdown (history entries, archive prompts) uses MarkdownUI; documents use the WKWebView preview.
- The `Adel` target compiles in Swift 5 language mode; `ArtelCore`/`ArtelHook` use Swift 6. In Swift 5 mode prefer `NSRegularExpression` over Swift `Regex` literals (lookbehind / bare `/.../` literals don't work).

## Architecture

Three SwiftPM targets:
- `ArtelCore` — all testable logic: models (`Models.swift`, `TaskModel.swift`), tmux control, agent launch commands (`CodingAgent.swift`, `CodexAgent.swift`, `CustomAgent.swift`, `Toml.swift`), hook event log and the session status state machine (`SessionActivity`/`SessionStatus.applying`), decision risk classification, context window usage (`ContextUsage.swift`), task storage, git worktrees and diff (`Git.swift`, `GitDiff.swift`), prompt templates, project docs discovery, documentation site (`DocsSite.swift`, `DocsLinks.swift`), usage limits.
- `ArtelHook` (`artel-hook`) — hook handler for Claude Code, Kimi Code and Codex CLI sessions. Must always exit 0 and print nothing; appends to `events/<session>.jsonl` and pings the app over a unix socket.
- `Adel` — the SwiftUI app. `AppModel` (`@Observable`, split into `AppModel.swift`, `+Tasks`, `+NoTasks`, `+Workflow`, `+Docs`, `+Panes`, `+Decisions`, `+Agents`) owns all state; views in `Sources/Artel/Views` (including the `Agents` section, `⌥⌘4`, for built-in and `.toml` custom agents).

The main window uses a shared sidebar and integrated title bar (`ContentView.swift`, `IslandsLayout.swift`). The section switcher at the bottom opens Workspace, Projects, Tasks and Agents. Workspace search (`⇧⌘K`) filters the `ProjectTree` across tabs. Each `WorkspaceTab` stores one `PaneLayout` for agents and terminals. Quick Terminal (`⇧⌘J`) splits the focused pane like any other launch. `TerminalPanel` only tracks its session ID and visibility. Use `visibleLayout` for geometry, zoom and keyboard navigation. Hiding the terminal preserves its split and pauses Metal rendering while keeping the tmux client attached. `⌘K` remains the terminal's clear command.

Session flow: the app starts an agent (`claude --settings <hooks> --session-id <id>` for Claude Code, `kimi` with hooks from `~/.kimi-code/config.toml` for Kimi Code, `codex --no-daemon` with per-process `-c hooks.<event>=…` for Codex CLI) inside a private tmux server (`tmux -L artel`) and shows it via Ghostty (`libghostty`). For Codex CLI, the operator approves trust for `artel-hook` inside Codex (`/hooks`). In an empty conversation, `SessionStart` may arrive with the first prompt. Hooks → `artel-hook` → `events/*.jsonl` is the source of truth for session status (replayed on launch); the socket is only for live updates. A terminal is a `SessionRecord` with `kind: .terminal` and a `terminalProfileID` from `AppSettings.terminalProfiles`. It runs a login shell in the same tmux server without hooks, status, task or archive. Profile appearance and Option handling update live. Only a fresh shell uses a changed shell path. A dead terminal restarts with its profile, and `exit` closes its pane. Sessions survive app quit; a missing tmux session is revived with the agent's resume command (`claude --resume` / `kimi --session <id>` / `codex resume <id>`). Agents implement `CodingAgent` (`ClaudeCodeAgent`, `KimiCodeAgent`, `CodexAgent`, registry `CodingAgents`); per-agent default models live in `AppSettings.defaultModels`, the default agent in `defaultAgentID`.

Tasks are files, not app state: `<project>/.artel/tasks/<ID>-<slug>/` holds `task.md` (frontmatter + body = prompt), `history.jsonl` (append-only timeline), `attachments/` and `logs/`. Statuses are `new` → `in-progress` (set on launch) → `done` (operator only); there is no plan/review/testing workflow, no comments and no MCP server — the prompt is the first message and the rest happens in the terminal. Old `task.md` files are tolerated: `TaskStatus(stored:)` maps legacy stages to `in-progress` and `cancelled` to `done`, obsolete frontmatter keys are dropped on rewrite. The app reloads tasks by fingerprint, so external edits are expected. A task runs in the project checkout unless the launch dialog asks for a worktree: then it gets `~/.artel/worktrees/<project>/<ID>` on branch `artel/<ID>-<slug>`, with `.artel/` excluded via sparse-checkout, and keeps it for later launches. Adel never merges: closing a task can remove the worktree and an already merged branch. The agent reaches the task folder through `--add-dir`. A project doesn't have to be a git repository or have `CLAUDE.md`: `ProjectValidator` only makes the add-project sheet offer `git init` and a `CLAUDE.md` template. Without git (`Project.isGitRepository`, checked live) the worktree option, base branch and committing `.artel/` are hidden and tasks run in the project folder.

Sessions without a task are archived by `NoTaskStore` in `<project>/.artel/no-task/<session-id>/`, titled from the first prompt and expired seven days after their last update on every read/write. Promotion moves the whole archive into `tasks/` as a numbered `done` task with its history and logs. `no-task/` and `tasks/*/logs/` are never committed.

App data: `~/Library/Application Support/Artel/` (`state.json`, `events/`, `agents/*.toml`, generated `claude-settings.json`, `tmux.conf`, `bin/artel-hook`). Project-scoped custom agents live in `<project>/.artel/agents/*.toml` and require trust confirmation before launching custom executables, args, or env vars.

Self-update: Sparkle (SwiftPM binary framework, copied into `Contents/Frameworks` by `build-app.sh`). `SUFeedURL` is `appcast.xml` of the latest GitHub release of `UxiT/Adel`. The updater checks at every launch and daily while running; a found update opens Sparkle's own dialog (English). The updater stays off while `SUPublicEDKey` is empty, outside an `.app` bundle and with `ARTEL_HOME` (unless `ARTEL_UPDATE_FEED` is set).

Adel keeps the Artel bundle identifier, data directory, .artel folders, tmux server, hook paths and ARTEL_* variables for compatibility with existing sessions. Before Artel the app was called Aide. `LegacyAide` (core) and `LegacyMigration` (app) upgrade an Aide install in place. Keep the old names inside that layer; don't rename them elsewhere.

## Running / verifying the UI

There is no way to drive the UI by gestures from outside, so verification uses built-in debug hooks (see `Sources/Artel/DebugSnapshot.swift` for the step list):
- `ARTEL_HOME=<tmp dir>` — isolated data dir (use this for a second/dev instance; don't touch the user's real state). Also set `KIMI_CODE_HOME=<tmp dir>`: otherwise the instance rewrites the hooks block in the real `~/.kimi-code/config.toml` to point at its own hook binary. For Codex testing use a separate `CODEX_HOME`, and for tmux isolation use `TMUX_TMPDIR`.
- `ARTEL_WORKTREES=<dir>` — worktree root override.
- `ARTEL_UPDATE_FEED=<appcast URL>` — turns the updater on in an `ARTEL_HOME` instance and points it at that feed.
- `ARTEL_SNAPSHOT=/path.png` — renders the main window (or the open sheet) to PNG every 3 s.
- `ARTEL_DEBUG_SCRIPT='[...]'` — scripted actions after start-up; progress goes to `$ARTEL_DEBUG_LOG`.

## Performance

- **Never block `@MainActor`, `View.body`, or `View.init`**: do not run synchronous `Shell.run`, `git`, `tmux`, `FileManager` scans/stats, `Data(contentsOf:)`, `String(contentsOf:)`, or `CodeEditors.installed()` on the main actor or inside SwiftUI `body`/`init`. Use cached or async APIs (`model.isGitRepository(_:)`, `model.baseBranch(for:)`, `CodeEditors.installedAsync()`, `Tmux.pasteAsync`/`sendLineAsync`), run I/O and subprocesses in `Task.detached` with generation/cancellation guards, keep `PtyProcess.terminate()` reaping off the main thread, and convert pasted images off the main thread.
- **Fine-grained `@Observable` and `@AppStorage` discipline**: never write `@AppStorage` or `UserDefaults` during 60–120 Hz drag gestures or hot interactions — any `UserDefaults.standard` write broadcasts `UserDefaults.didChangeNotification` and invalidates every mounted `@AppStorage` view (including `ContentView`). Keep transient drag state in local `@State` and commit on `.onEnded`, and debounce persisted UI state (such as sidebar collapse state). Keep per-session high-frequency status isolated in `SessionStatusBox`; coarse views (`ProjectTree`, `StatusBar`, `TaskBoardView`, `TabButton`) must read `sessionActivitySnapshot(_:)` or `attentionSessionIDs` instead of observing per-session tool-trace updates, and terminal panes must not observe agent status.
- **Zero-delay SwiftUI interactions**: never attach `.onTapGesture(count: 2)` to a container wrapping child `Button`s or `Menu`s (macOS SwiftUI delays every single click on children by the ~360–500 ms double-click interval); keep buttons as siblings outside double-tap areas. Avoid `withAnimation` on conditional `ForEach` insertions inside `LazyVStack`, and avoid O(N²) scans in `ForEach`/`View.body` by pre-indexing once per pass and skipping collapsed subtrees.
- **Hooks, polling, and archiving**: keep `artel-hook` minimal and fast (single JSON encode via `EventLog.appendEncoded`, truncate before string transforms, lazy directory creation, concurrent client handling in `HookServer`). Never copy full event logs or rewrite session archives on every `PreToolUse`/`PostToolUse` — flush immediately only on turn/lifecycle boundaries, debounce intermediate updates, use APFS `clonefile` for transcript copies, and compact logs periodically with `EventLog.compactIfNeeded`. Reconcile event logs incrementally (`EventLog.read(sessionID:fromOffset:)`), guard periodic background refreshes with in-flight flags, equality checks, and inactive-app throttling, and hoist invariant lookups (such as `TaskStore.dirName`) out of loops.
- **Heavy views, parsing, and large repositories**: reuse `WKWebView` across page/task switches via `documentID` rather than `.id(...)` (explicitly resetting editor, selection, and anchor state on document switch), keep `ArtelResourceHandler` reads async, and pre-parse or virtualize large diffs and logs (`LazyVStack` with line caps, or `NSTextView` with `allowsNonContiguousLayout` instead of large `Text`). Debounce typing-driven full-document highlighting, search (`DocsSearch.search` and WebView highlighting), title/template writes, and attachment resolution; cache expensive lookups (`ThemeSwatchCache`, `FileIconCache`, `DocsSite.tree(..., textCache:)`, fonts, compiled regexes, `ISO8601FormatStyle`). Avoid N+1 subprocess spawns (`GitDiff` reads untracked files directly) and per-file `stat` loops (`ProjectFiles` subtracts `git ls-files --deleted`), and keep `Shell.run` output bounded (`maxOutputBytes`).

## Constraints

- Subscription limits use the existing Claude Code (Keychain) and Kimi Code (`~/.kimi-code/credentials/`) logins read-only. For Codex, use `account/rateLimits/read` via `codex app-server` and leave credentials to the CLI. Never write credentials or print or log OAuth tokens. Keep the User-Agent generic (`Artel/<version>`) and never put the user's email in requests.
- Committing `.artel/` in user projects happens only on explicit operator action.
- Every dependency stays permissive (MIT, BSD, ISC, Apache-2.0): no GPL, LGPL or AGPL code statically linked or bundled. `build-app.sh` copies the license of every package pinned in `Package.resolved` into `Contents/Resources/Licenses/`; for binaries not from SwiftPM, place their license in `build/vendor/licenses/`.
- Date dependencies: dates in task frontmatter are UTC ISO 8601.
