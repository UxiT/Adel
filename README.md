<h1 align="center">
  <img src="docs/assets/adel.svg" width="56" valign="middle" alt=""> Adel
</h1>

<p align="center">
  <a href="https://github.com/UxiT/Adel/releases/latest"><img src="https://img.shields.io/github/v/release/UxiT/Adel?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B%20%C2%B7%20Apple%20Silicon-black?logo=apple" alt="macOS 26+ on Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="GPL-3.0"></a>
</p>

<h2 align="center">A native macOS workspace for coding agents</h2>

<p align="center">
  Run Claude Code, Codex CLI, and Kimi Code side by side, or add your own CLI.<br>
  Adel collects questions and approval requests from every project in one inbox.
</p>

<h3 align="center">
  <a href="https://github.com/UxiT/Adel/releases/latest">Download Adel</a> &nbsp;·&nbsp; <a href="#get-started">Get started</a>
</h3>

<p align="center">
  <img src="docs/assets/workspace.png" width="960" alt="Claude Code fixes a context meter while Codex waits for permission to run tests, with a terminal below both sessions.">
</p>

## Features

<table>
<tr>
<td width="50%" valign="middle">

### Decision Inbox

Approve commands or reply inline. Press `⌘J` to jump to the next agent waiting for you.

</td>
<td><img src="docs/assets/inbox.png" width="100%" alt="The Decision Inbox shows a test command for approval and a question with a quick reply field."></td>
</tr>
<tr>
<td valign="middle">

### Tasks and worktrees

Launch a Markdown task in its own Git worktree. Review the diff and send feedback directly to the agent.

</td>
<td><img src="docs/assets/tasks.png" width="100%" alt="The task board groups work from two projects into New, In Progress, and Done."></td>
</tr>
<tr>
<td valign="middle">

### Project docs

Select a passage and ask an agent to update it. Adel includes the file path and line numbers.

</td>
<td><img src="docs/assets/docs.png" width="100%" alt="A Markdown page with a Mermaid diagram alongside AGENTS.md and CLAUDE.md in the project sidebar."></td>
</tr>
<tr>
<td valign="middle">

### Subscription limits

Click the usage meters in the Workspace sidebar or status bar to see when Claude, Kimi, and Codex limits reset.

</td>
<td align="center"><a href="docs/assets/limits.png"><img src="docs/assets/limits.png" width="320" alt="AI Limits shows five-hour and weekly usage with reset times. Codex has used 78% of its five-hour limit."></a></td>
</tr>
</table>

## Get started

1. Open the [latest DMG](https://github.com/UxiT/Adel/releases/latest) and drag Adel to **Applications**. Adel isn't notarized. If macOS blocks the first launch, choose **System Settings → Privacy & Security → Open Anyway**.
2. Install and sign in to [Claude Code](https://github.com/anthropics/claude-code), [Codex CLI](https://developers.openai.com/codex/cli/), or Kimi Code. Add custom CLIs in **Agents** (`⌥⌘4`).
3. Drag a project folder into Adel. Press `⇧⌘T` to start a session or `⇧⌘J` for a terminal. The bundled `tmux` server keeps sessions running when you quit Adel.

> **Using Codex CLI?** Run `codex login`, then open `/hooks` in your first session and approve `artel-hook` so Adel can track session status.

<details>
<summary><strong>Keyboard shortcuts</strong></summary>

| Shortcut | Action |
|---|---|
| `⌥⌘1`–`4` | Switch between Workspace, Projects, Tasks, and Agents |
| `⇧⌘O` | Add a project |
| `⌘N` | Create a task |
| `⌘R` / `⌘O` | Launch / open the selected task |
| `⌥←` / `⌥→` | Move a task between columns |
| `⌥⌘S` | Commit `.artel/` |
| `⇧⌘T` | Start an agent session or terminal with options |
| `⌘T` | Repeat the last pane |
| `⇧⌘K` | Find a session across tabs |
| `⌘J` | Jump to the next waiting session |
| `⇧⌘J` | Show or hide Quick Terminal |
| `` ⌃` `` | Open a terminal in the focused pane's folder |
| `⌘D` / `⇧⌘D` | Split right / down with a terminal |
| `⌘1`–`9` | Focus a pane by number |
| `⌥⌘←` / `→` / `↑` / `↓` | Focus an adjacent pane |
| `⌘↩` | Expand or restore the focused pane |
| `⌥⌘T` | Open a workspace tab |
| `⌘W` / `⌘.` | Close / stop the focused session |
| `⌃⌘S` | Toggle the sidebar |
| `⌘K` | Clear the terminal |
| `⌘F` | Search the terminal, tasks, or project docs |
| `⌘E` / `⌘S` / `Esc` | Edit Markdown / save / save and exit |
| `⇧↩` | Insert a line break in a prompt |

</details>

<details>
<summary><strong>Development and releases</strong></summary>

## Development

Install the macOS Command Line Tools. Both build commands install Adel in `/Applications`.

| Command | Action |
|---|---|
| `scripts/build-app.sh` | Build and install the release app |
| `scripts/build-app.sh debug` | Build and install the debug app |
| `scripts/test.sh` | Check for comments and run the ArtelCore tests |
| `scripts/release.sh X.Y.Z` | Publish a GitHub release and Sparkle appcast |

See the [specification](docs/SPEC.md) and [contributor guide](AGENTS.md) for architecture, storage paths, and debugging.

### Release setup

Install the GitHub CLI with `brew install gh`, run `gh auth login`, then run `scripts/build-app.sh` to fetch Sparkle's tools. For an existing channel, use the original signing key from the login Keychain or set `SPARKLE_KEY_FILE` to an exported key file.

For a new channel, run `.build/artifacts/sparkle/Sparkle/bin/generate_keys` and commit the public key in `SUPublicEDKey` in `Resources/Info.plist`. Back up the private key outside the repository with `generate_keys -x <file>`. Losing the key can prevent installed copies from accepting updates.

Release notes default to commit subjects since the previous tag. Pass `--notes notes.md` to supply your own. The `--dry-run` option still installs the app and creates signed archives in `build/release/`, but skips publication.

For the optional Excalidraw editor, run `scripts/build-excalidraw-editor.sh` with Bun. Bump `BUNDLE_REVISION` when only the entry script changes. Copy the printed version and SHA-256 digest into `ExcalidrawAddon.swift` and publish the zip under `excalidraw-<version>` with `--latest=false` before releasing Adel. Sparkle uses the latest Adel release for updates.

</details>

## License

[GNU GPL v3.0](LICENSE) © 2026 UxiT. Bundled dependency licenses are in `Adel.app/Contents/Resources/Licenses/`.
