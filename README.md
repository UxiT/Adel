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
  Run Claude Code, Codex CLI, Kimi Code, Antigravity and Gemini CLI side by side, or add your own CLI.<br>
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

### Seatbelt network profiles

Give each agent a fixed exit IP through an SSH server you control. Adel checks the proxy before starting a session or fetching usage limits. If the check fails or the IP changes, Adel blocks that operation.

[Set up a shared profile and per-agent overrides](#use-a-fixed-exit-ip-with-seatbelt)

</td>
<td align="center"><a href="docs/assets/seatbelt.png"><img src="docs/assets/seatbelt.png" width="100%" alt="Network settings with a shared Frankfurt server, a separate Seatbelt profile for Codex and direct access for terminals."></a></td>
</tr>
<tr>
<td valign="middle">

### Decision Inbox

Approve commands or reply inline. Press `⌘J` to jump to the next agent waiting for you.

Open **Agents → Agent Board** (`⌥⌘4`) to see which agents are working on each project across all tabs. Click **Review** to jump to a session that needs you.

</td>
<td align="center"><a href="docs/assets/inbox.png"><img src="docs/assets/inbox.png" width="100%" alt="The Decision Inbox shows a test command for approval and a question with a quick reply field."></a></td>
</tr>
<tr>
<td valign="middle">

### Tasks and worktrees

Launch a Markdown task in its own Git worktree. Review the diff and send feedback directly to the agent.

</td>
<td align="center"><a href="docs/assets/tasks.png"><img src="docs/assets/tasks.png" width="100%" alt="The task board groups work from two projects into New, In Progress, and Done. Two tasks in progress have their own Git worktrees."></a></td>
</tr>
<tr>
<td valign="middle">

### Project docs

Select a passage and ask an agent to update it. Adel includes the file path and line numbers.

</td>
<td align="center"><a href="docs/assets/docs.png"><img src="docs/assets/docs.png" width="100%" alt="A Markdown page with a Mermaid diagram alongside AGENTS.md and CLAUDE.md in the project sidebar."></a></td>
</tr>
<tr>
<td valign="middle">

### Subscription limits

Click the usage meters in the Workspace sidebar or status bar to see when Claude, Kimi, Codex and Antigravity limits reset.

</td>
<td align="center"><a href="docs/assets/limits.png"><img src="docs/assets/limits.png" width="320" alt="AI Limits shows five-hour and weekly usage with reset times. Codex has used 78% of its five-hour limit."></a></td>
</tr>
</table>

## Get started

1. Open the [latest DMG](https://github.com/UxiT/Adel/releases/latest) and drag Adel to **Applications**. Adel isn't notarized. If macOS blocks the first launch, choose **System Settings → Privacy & Security → Open Anyway**.
2. Install and sign in to [Claude Code](https://github.com/anthropics/claude-code), [Codex CLI](https://developers.openai.com/codex/cli/), Kimi Code, [Antigravity](https://antigravity.google/docs/cli/) or [Gemini CLI](https://geminicli.com/docs/get-started/). Add custom CLIs in **Agents** (`⌥⌘4`).
3. Drag a project folder into Adel. Press `⇧⌘T` to start a session or `⇧⌘J` for a terminal. The bundled `tmux` server keeps sessions running when you quit Adel.

> **Using Codex CLI?** Run `codex login`, then open `/hooks` in your first session and approve `artel-hook` so Adel can track session status.

### Use a fixed exit IP with Seatbelt

Suppose your team allows most agents through a server in Frankfurt, but Codex needs a London IP. Open **Settings → Network** and configure these three entries.

| Entry | Choice | Result |
|---|---|---|
| Default | Seatbelt → Frankfurt | Claude Code and other agents set to Inherit use Frankfurt. |
| Codex CLI | Seatbelt → London | Codex sessions launched by Adel and Codex limit checks use London across projects. |
| Terminals | Direct | Shell commands, including a manually started `codex`, use your normal connection and can expose your public IP. |

Leave **Terminals** on **Inherit** if you want shells to use Frankfurt too. To choose a connection for every agent individually, keep **Default → Per agent**. Adel waits for your choice before starting a new process or reading limits for an unconfigured agent.

#### Add a server

1. Select **Default** or an agent on the left. Choose **Antigravity** for Gemini in `agy` or **Gemini CLI** for the separate `gemini` executable. Both are built in. If the executable is missing, set its path under **Settings → General → Tools** and click **Check Again**.
2. Choose **Seatbelt** and pick a saved server, or click **Add Server…** to create one. Use **Manage…** to edit servers. Enter the host, SSH port and username. Choose **SSH Key** to pick a key from `~/.ssh` or browse for one. **Password** keeps the password in memory for the current app session only. Click **Test Connection** to see the result in the footer.
3. Click **Set Up TinyProxy** for one-click server setup. Adel connects over SSH, detects the Linux distribution (Debian/Ubuntu, Fedora/RHEL/CentOS/Rocky/AlmaLinux, Arch/Manjaro, Alpine, openSUSE), preserves TinyProxy if it is already installed and running, or installs and configures TinyProxy on `127.0.0.1` with restricted `CONNECT` ports (`443` and `80`). Adel then starts a managed SSH tunnel (`127.0.0.1:<localPort> → 127.0.0.1:<remotePort>`) unless a local tunnel is already listening on that port, verifies the proxy via [ipify](https://www.ipify.org/) and stores the detected exit IPv4 automatically.
4. Click **Apply**. Adel checks the exit address over HTTPS through [ipify](https://www.ipify.org/) before each launch and limit request. A mismatch or failed check blocks that operation.

You can give another agent its own proxy or explicitly allow **Direct** access, which may expose your public IP. **Inherit** uses the base agent’s choice for a custom agent, then **Default**. Set **Default → Seatbelt** to share one profile across all agents and terminals without an override. The same agent ID shares its choice across projects. Commands typed in a terminal use **Terminals**, including agents started manually.

The agent’s choice covers new and resumed sessions, tasks and its installer. Claude, Kimi and Codex limit checks use the respective built-in agent’s choice. For Antigravity, Adel runs [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/) only through Seatbelt. The separate Gemini CLI reports quota inside the session via [`/stats model`](https://geminicli.com/docs/get-started/).

If you already use `agyx`, point Adel at the native `agy` executable and enter `~/.agy-seatbelt` in **Antigravity → Seatbelt → Home (optional)** to reuse that login. Leave the field blank for the normal home folder. The built-in Antigravity agent uses `--no-server` and can listen locally without enabling other outbound connections. Existing standalone profiles named `agy` or `gemini` keep their commands and share the corresponding network setting.

Keep **Allow other local TCP services** off unless an agent needs a local server. Other services on the Mac can forward traffic. Seatbelt restricts connections to the configured local proxy port by default. The proxy controls the public exit throughout the session. This setting leaves filesystem access and CLI home directories unchanged. Existing tmux processes retain their original network access until stopped. Relaunch the sessions after changing profiles.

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
