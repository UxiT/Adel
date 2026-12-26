<p align="center">
  <img src="docs/assets/icon.png" width="128" alt="Adel app icon">
</p>

<h1 align="center">Adel</h1>

<p align="center">
  <strong>The Agentic Development Environment (ADE) for macOS.</strong><br>
  Orchestrate parallel coding agents, approve decisions, manage file-backed tasks and docs, and drop into GPU-accelerated terminals — all in one native macOS app.
</p>

<p align="center">
  <a href="https://github.com/UxiT/Adel/releases/latest"><img src="https://img.shields.io/github/v/release/UxiT/Adel?style=flat-square&label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B%20%C2%B7%20Apple%20Silicon-black?style=flat-square&logo=apple" alt="macOS 26+, Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.2">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square&label=license" alt="License: GPL-3.0"></a>
</p>

---

## Why an ADE?

Traditional IDEs were designed around one developer editing one file at a time. When you work with coding agents, the loop shifts from typing code to **directing parallel streams of work** — launching tasks in isolated branches, monitoring what each agent is doing, answering questions, reviewing risky commands, and keeping project knowledge up to date.

**Adel** is built for that workflow from the ground up. Instead of wrapping agents in a chat box or scattering them across dozens of terminal tabs, Adel runs real CLI agents ([Claude Code](https://github.com/anthropics/claude-code), Kimi Code, [Codex CLI](https://developers.openai.com/codex/cli/), and custom `.toml` agents) inside a bundled `tmux` server rendered with `libghostty`. Your sessions stay interactive, survive quitting the app, and resume after a reboot — while Adel gives you the control plane of a full development environment.

## Core Capabilities

### Multi-Agent Workspace (`⌥⌘1`)
- **Tabs & resizable split trees:** organize parallel sessions across projects with horizontal/vertical splits (`⌘D`, `⇧⌘D`), pane zoom (`⌘↩`), keyboard navigation (`⌘1`–`9`, `⌥⌘←/→/↑/↓`), and instant cross-tab search (`⇧⌘K`).
- **Quick Terminal (`⇧⌘J`)** opens a shell by splitting the focused pane. Press the shortcut again to hide or restore the same shell in place. The `tmux` process keeps running while hidden.
- **Session durability:** every agent and shell lives in a private `tmux` server (`tmux -L artel`), surviving app restarts and reviving missing sessions with each agent's native resume command.

### Human-in-the-Loop Decision Inbox
- **Never miss a blocked agent:** hook events drive live session state (`working`, `waiting for permission`, `waiting for input`, `finished`, `error`) across every tab. Press `⌘J` to jump straight to the next session waiting on you, or open the **Decision Inbox** in the toolbar to triage everything in one place.
- **Risk-classified approvals & quick replies:** permission requests are tagged (`LOW RISK`, `APPROVAL`, `HIGH RISK`) with one-click **Allow / Deny**, and questions can be answered inline without breaking focus.
- **Live telemetry:** see active tool calls, recent tool traces, and real-time **context window usage** in the workspace footer.
- **Focused diff & feedback:** inspect uncommitted or branch changes for the focused session and send file-scoped feedback (`@path`) directly back to the running agent.

### Built-in & Custom Agent Fleet (`⌥⌘4`)
- **Built-in CLIs:** first-class support for **Claude Code** (`claude`), **Kimi Code** (`kimi`), and **Codex CLI** (`codex`), with per-agent defaults and live **subscription rate-limit tracking** in the sidebar and status bar (read-only from existing CLI logins; click to view reset windows).
- **Custom agents (`.toml`):** define specialized profiles extending built-in agents (custom system prompt, default model, permission mode, extra flags, environment variables) or integrate standalone CLI agents (such as Gemini CLI or Aider) using argument templates.
- **Global & project scopes:** store personal agents in `~/Library/Application Support/Artel/agents/*.toml` or share project-specific agents in `<project>/.artel/agents/*.toml` (with explicit trust confirmation before executing project-defined commands or env overrides).

### File-Backed Task Board & Isolated Worktrees (`⌥⌘3`)
- **Tasks are plain files, not proprietary state:** each task lives in `<project>/.artel/tasks/<ID>-<slug>/` (`task.md` with YAML frontmatter + Markdown prompt, `attachments/`, append-only `history.jsonl`, and `logs/`). Edit them in Adel, your editor, or git.
- **Lightweight flow (`New` → `In Progress` → `Done`):** drag a task onto `+` or an idle session to launch it, with `@path` autocompletion and dropped screenshots/files.
- **Optional git worktrees:** run parallel tasks on the same repository in isolated worktrees (`artel/<ID>-<slug>`) with `.artel/` excluded via sparse-checkout and a built-in diff view. Adel never auto-commits or auto-merges; git is optional for non-repo projects.
- **7-day No-Task archive:** ad-hoc sessions are automatically archived in `.artel/no-task/` (can be disabled) and promoted to numbered tasks with one click.

### Project Docs & Agent Context (`⌥⌘2`)
- **Living project knowledge:** browse and edit Docusaurus-compatible Markdown documentation (`docs/`) right beside your agent instruction files (`CLAUDE.md`, `AGENTS.md`, `.claude/rules/`).
- **Rich local rendering:** built-in offline support for Mermaid diagrams, KaTeX math, Docusaurus admonitions, syntax highlighting, and Excalidraw drawings (built-in rough.js preview + optional on-demand Excalidraw editor).
- **Ask Agent in context:** highlight any section or open any doc page and launch an agent with exact file and line references to keep specs, architecture notes, and code aligned.

### Native Ghostty Terminals & Profiles
- **GPU-accelerated rendering:** powered by `libghostty`, supporting the iTerm2 color theme catalog, optional `~/.config/ghostty/config` inheritance, clickable `file:line` links, copy-on-select, dim inactive panes, and visual bell.
- **Terminal profiles** let you choose a shell, color theme, font, and Option-as-Meta behavior in **Settings → Terminal**. `Graphite` and `Ocean` (default) follow the macOS appearance. `Paper` stays light. Switch profiles live from any terminal's header.

## Installation

1. Download `Adel-<version>.dmg` from the [latest release](https://github.com/UxiT/Adel/releases/latest) and drag `Adel.app` to `/Applications`.
2. Adel is not notarized. On first launch, either allow it in **System Settings → Privacy & Security → Open Anyway**, or run:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Adel.app
   ```
3. Install at least one supported CLI agent: [Claude Code](https://github.com/anthropics/claude-code) (`claude`), Kimi Code (`kimi`), or [Codex CLI](https://developers.openai.com/codex/cli/) (`codex`). `tmux` is bundled inside the app.

Updates are delivered automatically via [Sparkle](https://sparkle-project.org) (**Adel → Check for Updates…**).

> **Codex CLI:** run `codex login`, then approve `artel-hook` inside Codex (`/hooks`) on first session launch so Adel can track session state and resume conversations. If `codex` is not auto-detected, set its path in **Settings → Tools**.

## Quick Start

1. **Add a project** (`⇧⌘O` or drag a folder from Finder). Git and `CLAUDE.md` are optional.
2. **Launch work:** start a coding agent session (`⇧⌘T`), open a terminal (`⌘T` / `⇧⌘J`), or create a task (`⌘N`) and drop it into the workspace.
3. **Stay in flow:** press `⌘J` whenever the waiting badge lights up to approve a tool call or answer an agent's question, or open the **Decision Inbox** to handle multiple agents at once.
4. **Review & iterate:** open the focused session's diff from the toolbar, send file-scoped feedback, or edit project docs and agent rules directly in **Projects** (`⌥⌘2`).

## Architecture

```
Adel.app ──tmux new-session──▶ tmux -L artel ──▶ claude / kimi / codex / custom
   ▲                                               │ hooks
   │ unix socket (live updates)                    ▼
   └──────────────────────────────────────── artel-hook ──▶ events/<session>.jsonl (source of truth)
```

- **Execution & rendering:** agents and shells run inside a private `tmux -L artel` server and render via `libghostty`. Missing tmux sessions automatically revive with the agent's resume command.
- **Event-sourced status:** `artel-hook` appends structured hook events to `events/<session>.jsonl` (replayed on startup) and notifies the app over a Unix socket for real-time updates.
- **Local-first storage:** app state and global custom agents live in `~/Library/Application Support/Artel/`; per-project tasks, project agents, and archives live in `<project>/.artel/` (paths are retained from Artel for seamless upgrades and compatibility with existing sessions).

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌥⌘1`–`4` | Switch section: Workspace / Projects / Tasks / Agents |
| `⇧⌘O` | Add project |
| `⌘N` | New task |
| `⌘R` / `⌘O` | Launch / open selected task |
| `⌘T` | Repeat last pane (terminal or agent session) |
| `⇧⌘T` | New agent session or terminal (with options) |
| `⇧⌘K` | Find session across tabs |
| `⇧⌘J` | Open, hide or restore the tab's Quick Terminal |
| `⌘J` | Jump to next session waiting for you |
| `⌘1`–`9` | Focus pane 1–9 |
| `⌘D` / `⇧⌘D` | Split focused pane right / down with terminal |

<details>
<summary>More shortcuts</summary>

| Shortcut | Action |
|---|---|
| `⌃⌘S` | Show / hide sidebar |
| `⌥⌘←` / `→` / `↑` / `↓` | Focus adjacent pane |
| `⌘↩` | Expand / collapse focused pane |
| `` ⌃` `` | New terminal in focused pane's folder |
| `⌥⌘T` | New workspace tab |
| `⌘W` / `⌘.` | Close / stop focused session (in Task or Settings window: close window) |
| `⌘K` | Clear focused terminal |
| `⌘F` | Search focused terminal, tasks, or project documentation |
| `⌘E` / `⌘S` / `Esc` | Edit Markdown / save / save and exit edit mode |
| `⌥⌘S` | Commit `.artel/` |
| `⌥←` / `⌥→` | Move selected task between board columns |
| `⇧↩` | New line in agent prompt |

</details>

## Development

Requires macOS Command Line Tools only (no Xcode required).

| Command | Purpose |
|---|---|
| `scripts/build-app.sh` | Build the release app in `build/Adel.app` and install it in `/Applications` |
| `scripts/build-app.sh debug` | Build and install the debug app |
| `scripts/test.sh` | Check for comments and run the ArtelCore tests |
| `scripts/release.sh X.Y.Z` | Publish a GitHub release and Sparkle appcast |

Keep all files free of comments. Put explanations in the documentation, outside code examples.

See [CLAUDE.md](CLAUDE.md) (or [AGENTS.md](AGENTS.md)) for architecture, debug hooks, and contributor guidelines, and [docs/SPEC.md](docs/SPEC.md) for the full specification.

### Release setup

Install the GitHub CLI with `brew install gh`, run `gh auth login`, then run `scripts/build-app.sh` to fetch Sparkle's tools. For an existing release channel, use its original signing key from the login Keychain or set `SPARKLE_KEY_FILE` to an exported key file.

For a new channel, run `.build/artifacts/sparkle/Sparkle/bin/generate_keys` and commit the public key in `SUPublicEDKey` in `Resources/Info.plist`. Back up the private key outside the repository with `generate_keys -x <file>`. Losing the key can prevent installed copies from accepting updates.

By default, the release notes use commit subjects since the previous tag. Pass `--notes notes.md` to supply your own. The `--dry-run` option still installs the app and creates the signed archives in `build/release/`, but skips publication.

For the optional Excalidraw editor, run `scripts/build-excalidraw-editor.sh` with Bun. Bump `BUNDLE_REVISION` when only the entry script changes. Copy the printed version and SHA-256 digest into `ExcalidrawAddon.swift` and publish that zip under `excalidraw-<version>` with `--latest=false` before releasing Adel. Sparkle uses the latest Adel release for updates.

## License

[GNU GPL v3.0](LICENSE) © 2026 UxiT. All bundled dependencies use permissive licenses (MIT, BSD, ISC, Apache-2.0) included in `Adel.app/Contents/Resources/Licenses/`.
