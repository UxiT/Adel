# Adel — Specification v0.1

A native macOS app (Apple Silicon, macOS 26+): a single environment for working with coding agents on several projects in parallel, with a lightweight task board.

The main goal is to see, in one window, all running agent sessions, which of them are waiting for the operator's reply, and what questions the agent has asked.

---

## 1. Terms

| Term | Meaning |
|---|---|
| Operator | The user of the app (a developer) |
| Project | A folder on disk; usually a git repository with `CLAUDE.md`, but neither is required |
| Task | A prompt with attachments: an `.md` file plus a task folder |
| Session | A pane in the workspace: a terminal running an agent (`claude`, `kimi`, `codex`) inside tmux |
| Terminal | A pane running the operator's login shell inside tmux: no agent, status, task or archive |
| Agent | Claude Code, Kimi Code, Codex CLI, Antigravity, Gemini CLI or a custom CLI |

---

## 2. Project

### 2.1. Contents
- **Directory path** (required). A git repository is not required, but without one task worktrees, diff, the base branch and committing `.artel/` are unavailable; tasks run directly in the project folder.
- **Description and specs** live in `CLAUDE.md` at the project root (recommended, not required). Stack/architecture specs go into separate files (`docs/stack.md`, `docs/arch.md` …) referenced from `CLAUDE.md`. The app does not duplicate this data; it reads and edits the files.
- **Tasks**: see section 3.
- **Project settings** (stored in the app):
  - name, color/icon;
  - **task ID prefix**: `ADEL` by default, changed in Project Settings (numbering is continuous within a project; changing the prefix does not rename existing tasks);
  - base branch for task worktrees and diff (defaults to the repository's current branch);
  - agent permission mode (`auto` by default);
  - default model (optional);
  - **keep `.artel/` in git**: off by default for new projects (`.artel/.gitignore` contains `*` so `.artel/` ignores itself locally without modifying the project's `.gitignore`); existing projects with tracked `.artel/` files enable it automatically and can toggle it in Project Settings.

### 2.2. Adding a project
1. The operator picks a folder (or drags a folder into the window).
2. Checks: it is a git repository; it has a `CLAUDE.md` with a filled-in description. Both checks are recommendations: the project can be added without them.
3. If the folder is not a git repository, the dialog offers to run `git init` (off by default) and explains what is unavailable without git.
4. If `CLAUDE.md` is missing or empty, the dialog offers to fill it in from a template (description, stack, architecture, links to spec files). The file can be saved only with a filled-in description; the "Add Without CLAUDE.md" button adds the project without creating the file (it can be created later in the Projects section).

### 2.3. Code editor
Code (the project, a task worktree, a file from the diff) opens in the editor chosen for the project:
- if nothing has been chosen yet, an installed JetBrains IDE is picked automatically from the project stack (`go.mod` → GoLand, `Cargo.toml` → RustRover, `composer.json` → PhpStorm, `package.json` → WebStorm, Python → PyCharm, `Gemfile` → RubyMine, Java/Kotlin → IntelliJ IDEA; IntelliJ IDEA Ultimate is the universal fallback);
- if no suitable JetBrains IDE is installed, the app asks what to open it in (a list of installed editors or any application);
- the choice is remembered per project and changed in Project Settings.

### 2.4. Editing
Markdown (task text, documentation pages, `CLAUDE.md`, context rules) is always shown rendered. "Edit" (`⌘E`) opens the source text; `⌘S` saves, "Done", `Esc` and `⌘↩` save and return to the rendered view, "Discard Changes" reloads the text from disk. Saving is explicit only: a document with unsaved edits shows a dot (in the title and in the tree), and quitting the app asks "Save?". While there are no edits, changes to the file on disk (by an agent or another editor) are picked up automatically. Unsaved task text is saved before the task is launched. Links like `@docs/arch.md` / `[..](docs/arch.md)` are clickable. Project documentation: §4.9.

---

## 3. Task

A task is a prompt with attachments that the operator hands to an agent in a session. Adel does not lead the agent through stages: after the first message, work continues in the terminal like in a regular session. (The plan → review → testing → acceptance cycle with an MCP server, review comments and automatic merge existed in v0.1 and was removed: it caused more problems than it solved.)

### 3.1. Storage
Each task is a folder `<project>/.artel/tasks/<ID>-<slug>/`:

```
.artel/tasks/ADEL-12-login-form/
├── task.md
├── history.jsonl
├── attachments/
└── logs/
```

`task.md` holds the frontmatter and prompt. `history.jsonl` records creation, status changes and launches. Dropped files and screenshots go in `attachments/`. Session events and transcripts go in `logs/`.

`.artel/` is stored in the project's **main working copy** (not in a worktree); the agent gets the absolute path to the task folder (`--add-dir`). This way task data is immediately visible to the app and to other sessions.

Files of old tasks (`plan.md`, `progress.md`, `comments.md`, `review.md`, `testing.md`, `summary.md`) stay in the folder, but the app no longer shows them; they can be opened with the "Folder" button.

**Sessions without a task:** on launch, an archive `.artel/no-task/<session-id>/` is created with the same `task.md`, `history.jsonl` and `logs/`. The first non-empty line of the first prompt (up to 80 characters) becomes the title of the session and the archive; later prompts don't change it. The events JSONL is copied on every hook, the agent's native transcript at turn boundaries and on close. Archives live for 7 days after their last update; cleanup runs on every read and write of `no-task/`, and active sessions are never removed. The operator can add an archive to the board: the folder moves to `.artel/tasks/<ID>-<slug>/`, gets the project's next number and status `done`, the first prompt stays as the `task.md` body, and history and logs are kept. If the session is still running, further logs go to the new task's folder. The archive can be turned off: the "Archive for 7 days" checkbox in the New Session window (its default comes from the "Sessions Without a Task" section of Settings; ⌘T takes the value from Settings) and the "Save to Archive" item in the card menu. Without the archive nothing is written to `no-task/`, the title from the first prompt is still set, and an archive already written lives out its 7 days. The archive costs no agent tokens: the app does the copying, and the folder is not passed to the agent.

**`.artel/` and git:**
- By default new projects keep `.artel/` out of git (`storeArtelInGit = false`): `.artel/.gitignore` contains `*`, so `.artel/` ignores itself locally without touching the repository's `.gitignore`. If an added repository already tracks `.artel/`, the setting turns on automatically; it can be toggled in Project Settings.
- When `Keep .artel/ in git` is enabled, `.artel/.gitignore` lists `tasks/*/logs/` and `no-task/` so logs and temporary archives are never committed.
- **The operator decides when to commit `.artel/`.** There are no automatic commits. The app has a "Commit Tasks" action (in the project menu and sidebar indicator, shortcut `⌥⌘S`) with an indicator "uncommitted changes in `.artel/`". The commit is made in the main working copy and only for `.artel/` paths (`git commit --only -- .artel/`), leaving the operator's other changes untouched; the message is prefilled with a list of changes (`artel: ADEL-12 → in-progress, ADEL-14 created`) and can be edited before committing.
- In task worktrees `.artel/` is excluded via `git sparse-checkout`, so the agent doesn't edit a stale copy of the task files.

### 3.2. `task.md` format

```markdown
---
id: ADEL-12
title: Login form
project: artel
status: in-progress
agent: claude
model: opus
created: 2026-11-05T10:12:00Z
updated: 2026-11-05T14:40:00Z
---

Implement the login form with email/password validation.
- @src/auth/session.ts
- https://example.com/design
- ![mockup](attachments/login.png)
```

Leave `model` empty to choose it at launch. Local runtime metadata (`branch`, `worktree`, `sessions`) is stored in `state.json` (`AppState.taskRuntime`) rather than written into `task.md` so task files stay portable and free of machine-local paths; legacy `task.md` files that still contain those keys are read and migrated on load.

**The task text is the prompt.** New tasks start with a blank prompt by default (a structured Markdown template can be inserted on demand or configured in Settings → Templates). All links and references go directly into the text:
- project files: `@path` (autocompletion over project files);
- URLs: as is;
- images/files: drag-and-drop or paste (`⌘V` for screenshots) into the editor → saved into `attachments/` → a relative link (`![name](attachments/name)`) is inserted.

Unknown frontmatter keys are kept as is. Keys of the former cycle (`priority`, `depends_on`, `review`, `testing`, `iteration`, `awaiting_agent`, `merge_conflict`) are read without errors and dropped on the next write.

### 3.3. Statuses

`new` → `in-progress` → `done`.

| Transition | Who | When |
|---|---|---|
| `new → in-progress` | the app | the task is launched in a session for the first time |
| any → any | the operator | status menu, dragging the card on the board |
| `* → done` for a task with a worktree | the operator | dialog: stop sessions, remove the worktree, delete the branch (only if already merged: `git branch -d`) |

Statuses of the former cycle are read as follows: `plan`, `plan-review`, `review`, `testing` → `in-progress`; `cancelled` → `done`. Tasks can be moved to the Trash individually (task menu or Task window `…` menu), and completed tasks without active sessions or worktrees can be cleared in bulk from the `Done` column header.

### 3.4. Launch
A new task can be created and launched in one step from the New Task composer (`⌘N`): write the prompt (title is optional and derived from the first non-empty line if left blank), attach files or paste screenshots (`⌘V`), pick agent/model/permissions/worktree/split, and press **Create & Launch** (`⌘↩`) or **Add to Queue** (`⇧⌘↩`).

An existing queued task can be launched via `⌘R`, the card's hover play button, the Task window's "Start Coding" button, or by dragging it into the workspace (if it is not closed and is not currently running). The launch dialog lets the operator pick or override agent, model, permissions, **"Separate git worktree"** (remembered; tasks that already have a worktree always reuse it), split placement for new sessions, and context clearing for existing sessions. Launching a task in a new session switches directly to `Workspace` and focuses the new pane.

The first message to the agent is the prompt wrapper from Settings (§6) plus the text of `task.md`. Relaunching a task (in the same or a new session) sends it again.

### 3.5. Git worktree
- If a worktree is chosen at launch, a branch `artel/<ID>-<slug>` is created from the base branch along with a worktree in `~/.artel/worktrees/<project>/<ID>/`; the agent works in it, and parallel tasks of the same project don't interfere with each other. Without a worktree the agent works directly in the project's working copy.
- The "Code Changes" tab in the task window shows the branch diff against the base: commits, uncommitted edits, new files.
- **Adel does not merge the branch.** The operator merges it (or asks the agent to); when closing a task, the worktree and an already merged branch can be removed.

---

## 4. Interface

Use the text tabs at the top of the sidebar to switch between Workspace, Projects, Tasks and Agents (`⌥⌘1…4`). The active tab is underlined. The sidebar keeps its width as you switch tabs. Each tab shows its own controls and list below the tabs. In Workspace, the tabs sit directly above the session search field. Click the sidebar button or press `⌃⌘S` to collapse the sidebar to a narrow strip on the left. Click the button on the strip or press `⌃⌘S` again to restore the previous width.

### 4.1. Overall layout

- Workspace groups live sessions by project. The sidebar can also show archived sessions and tasks without a session. The project rows are collapsible. Search across tabs with `⇧⌘K` and press Return to open a matching session.
- The toolbar contains the project, tabs, waiting count, Decision Inbox disclosure, Quick Terminal toggle and a Git changes button where available.
- The main area contains resizable agent and terminal panes in a single split tree per tab. The footer shows the branch or folder, agent and context usage for the focused pane. Subscription limits appear at the bottom of the sidebar.
- Agent Board in Agents connects open agent sessions across tabs by agent, project and status. Hover over a card or focus it with the keyboard to trace its connections. Select a card to open its session or choose from several sessions. Review opens the project's oldest pending question, permission request or error. Narrow layouts wrap the cards and hide the lines.

### 4.2. Tasks section
- The sidebar has a "New Task" button (`⌘N`), a search field and a status/project filter menu. It lists sessions waiting for you, projects, unassigned live sessions and a collapsible seven-day session archive. Click a project to filter the board, `⌘`-click to select multiple projects or hover and click `+` to create a task in that project.
- **Board (center):** Kanban columns matching the active status filter (`New`, `In Progress`, `Done` by default), with `+` in the `New` column header and a bulk "Clear Done" trash action in the `Done` column header. Cards show project badge, task ID, worktree badge, title, prompt snippet, agent/session activity, and a hover quick-launch / go-to-session button.
- New task: "New Task" (or `⌘N`) opens the 1-step composer supporting optional title, prompt with `@path` completion, drag-and-drop files and `⌘V` pasted screenshots, agent/model/permissions/worktree/split selection, **Create & Launch** (`⌘↩`), and **Add to Queue** (`⇧⌘↩`).
- A single click selects a card; a double-click or ⏎ opens it in a separate (non-modal) task window.

### 4.3. Workspace (center)
- Each tab is a **tree of splits**: every pane is an agent session or a terminal. A new pane splits the focused one: to the right, below, or along its longer side ("Auto": side by side while the pane is at least 1.6 times wider than tall). The choice is in the New Session window ("Auto split", "Split right" or "Split below"), in the pane’s actions menu, and in the commands `⌘D` (terminal on the right) / `⇧⌘D` (terminal below). Without a focused pane in the tab, the whole tab is split.
- **Resize** by dragging the gap between two panes (each side keeps a minimum size); a double click on the gap splits it evenly; "Equalize Pane Sizes" evens the whole tab. Closing a pane gives its room to its sibling. The tree is saved with the tab; tabs saved before splits existed become an even grid (one row up to three panes, then rows of ⌈√n⌉).
- **Quick Terminal** (`⇧⌘J` or the toolbar button) opens a shell using the same automatic split as any new pane. Each tab remembers one such shell. The shortcut toggles its visibility, and × hides it. Its sibling takes the available space while the shell is hidden. Restoring it keeps its split position, size ratio, Ghostty surface and tmux process. Choose “Use as Quick Terminal” in a terminal's menu to assign the shortcut to that pane in place. Older tabs restore their bottom terminal as a regular split.
- **Terminals** opened from the sidebar, the project menu or `` ⌃` `` start the selected profile’s shell in the focused pane's folder (a task's worktree) or the project folder. A terminal lives in tmux like an agent: it survives quitting the app; if its tmux session is gone, a fresh shell starts in the same folder. `exit` closes the pane; `⌘W` closes it at once while only the shell runs, and asks when a program is still running in it. Terminals don't take tasks, don't count in the session counters and are not archived. `⌘T` repeats the last pane opened: a terminal by default and after a terminal, a session with the same project, agent, model and permissions after an agent session. `⇧⌘T` opens the New Session window, where you can choose Agent or Terminal. Click the working folder to open it in Finder. In Agent mode, type an optional first message and choose the agent, model and permissions below it. In Terminal mode, choose the profile and check its shell. Press `⌘↩` to launch or `Esc` to cancel.
- **Terminal folders** in pane headers and the workspace footer follow the current working directory of each running terminal. A fresh shell still starts in the original launch folder.
- **Terminal names** start as `Terminal`, `Terminal 2` and so on. When you run an agent inside a terminal, Adel uses the first non-empty line of its first detected prompt, up to 80 characters. It accepts a prompt hook or a submitted message visible in Claude Code, Codex CLI or Kimi Code after Return. A custom name or a title already assigned to the terminal survives later prompts and app restarts.
- **File links** in terminals and agent output open in the project editor with `⌘`-click. Directories are revealed in Finder. Relative paths resolve first in the current tmux pane directory, then in the session’s starting folder and the project root.
- **Terminal profiles** live in Settings → Terminal. Graphite matches the Workspace background. Ocean switches between pale blue and navy with the macOS appearance. Paper stays warm white in both modes. New installations use Ocean by default. Each profile has a name, shell, color scheme, optional monospaced font override and Option-as-Meta setting. A missing shell falls back to the login shell. The New Terminal with Profile menu in the sidebar opens a chosen profile directly. Quick splits and the Terminal button use the default profile, while `⌘T` repeats the last launch profile. Changing the default leaves existing panes alone. To switch an open terminal’s profile, focus its pane and choose a profile under Focused terminal in Settings → Terminal. The terminal’s sidebar menu also offers this choice. A running shell keeps its process until it exits. Colors, font and keyboard settings update in place. Deleting a profile reassigns its panes and repeat shortcut to the remaining default. Agent sessions follow the macOS appearance with the Workspace theme unless a custom agent theme or Ghostty configuration overrides it.
- Keyboard: `⌘1…⌘9` go to the panes in reading order, `⌥⌘←/→/↑/↓` to the neighbouring pane.
- **Tabs**: the operator creates tabs and moves sessions between them by dragging (onto the tab title). Closing a tab force-terminates all its sessions; if any of them are active, the app asks for confirmation first.
- **Expand a session** to fill the whole workspace and collapse it back.
- While a task is being dragged, a **"+"** area appears on the right: dropping the task there → a new session. Normally it is hidden, and a new session is created with a compact toolbar button; its tooltip uses the same shortcut definition as the menu command.

**Session panes** show the task ID, title and status in the header. The bottom of each pane shows a tool summary, the latest message or the pending decision and its controls. The waiting count covers all tabs. `⌘J` focuses the next session that needs attention.

### 4.4. Drag-and-drop scenarios
**Task → "+" (new session):**
1. If the task doesn't specify a model: model selection (with an option to save it to the task).
2. The "Separate git worktree" choice (if the task doesn't have one yet).
3. Confirmation → (the worktree is created/reused) → the session starts, and a `new` task moves to `in-progress`.

**Task → existing session (only if the session is idle):**
- **The same task** (continuation): a modal "Clear the previous session's context?", **"Yes" by default**, confirmation required.
- **A different task** (including one from another project): clearing the context is **mandatory**. The modal shows a warning: "The session is currently bound to task ADEL-9 (project X). The context will be cleared and the session will restart in the working directory of task ADEL-12 (project Y)". The clear checkbox is shown checked and disabled.
- Then model selection, if not set.
- The session is renamed for the task/project and switches to the new task's working directory.

If the session is busy, the drop is refused (with a hint).

### 4.5. Task window
Laid out like an issue page. The toolbar holds the task ID and project, a "…" menu (task folder, task.md, copy ID/path/branch, duplicate, delete to Trash), "Code" and "Start Coding" (launch; "Go to Session" while a session runs). The page column: the title, the prompt text (rendered; "Edit" opens the editor with `@path` project-file completion, drag-and-drop of files, and `⌘V` screenshot paste), the task's files above a dashed drop zone (click to pick files), and under a split the activity tabs: **Output** (latest agent reply and recent tool actions from captured hook events), **Code Changes** (branch diff when the task has a worktree, or labeled shared working tree while running in-progress in a git repo), **Logs** (built-in viewer for captured JSONL/transcript files), and **History** (lifecycle timeline from `history.jsonl`). The right column lists fields one under another: status (a colour-coded selector), session, agent, model, working copy (branch and base), created, modified and a link to the task folder.

### 4.6. Notifications
macOS system notifications: the agent is waiting for a reply, waiting for permission, finished its turn, error. Clicking a notification focuses the session. The Dock icon badge = the number of sessions waiting for a reply. Everything can be turned off in Settings (per event type).

### 4.7. Subscription limits
The Workspace sidebar shows the first available limit for each selected agent (**Claude**, **Kimi**, **Codex** and **Antigravity**) with a 12-segment meter and the percentage used. The other sections show both main windows in the status bar when space allows. Click the limits to see every window, reset times and available plan names. Additional windows can include Claude's Opus and Sonnet weeks, Kimi's monthly total and model-specific Codex limits.

The popover's Visible Agents menu and Settings → Limits share the same selection. Newly supported agents appear by default. If no agent is selected, the "Limits" button still opens the popover. Agents disabled in Settings → General → AI Agents are excluded from polling and display.

Each provider follows its built-in agent’s network setting. An unconfigured provider shows **Paused** and skips polling, manual refreshes and credential reads. A Direct provider may use the normal connection. With Seatbelt, the IP check, Claude usage and plan requests, Kimi requests and Codex app-server process can only connect to the selected proxy port. This includes manual refreshes and retries after a credential change. Adel sends HTTP authorization headers to the sandboxed system curl over stdin, requires HTTPS and refuses redirects. Changing the network configuration cancels existing polls and clears previous readings.

Antigravity limits use the built-in `agy` path and [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/) with a verified Seatbelt profile. Direct and unconfigured routes pause these checks. Adel reads Gemini and third-party five-hour and weekly percentage buckets, ignoring unavailable and disabled buckets. The separate Gemini CLI has no background meter. Run `/stats model` in that session.

**Data sources** (Claude modeled on [aiusagebar](https://github.com/alxrepin/aiusagebar)):
- Tokens come from **existing CLI logins, read-only**. Claude: Keychain item `Claude Code-credentials` (field `claudeAiOauth.accessToken`); fallback: `~/.claude/.credentials.json` (or `$CLAUDE_CONFIG_DIR`). Kimi: `$KIMI_CODE_HOME/credentials/<oauth-key>.json` (by default `~/.kimi-code/credentials/kimi-code.json`); the key and the regional `baseUrl` are read from `[providers."managed:kimi-code"]` in `config.toml`. The app **never refreshes or writes** these tokens, so as not to break the CLI; on 401/403 it re-reads them (the CLI refreshes them itself).
- Claude: `GET https://api.anthropic.com/api/oauth/usage` with headers `Authorization: Bearer <token>`, `anthropic-beta: oauth-2025-04-20`. Response: `five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`, each with `utilization` (%) and `resets_at`. Plan: `GET https://api.anthropic.com/api/oauth/profile` (`has_claude_max` / `has_claude_pro`).
- Kimi: `GET <baseUrl>/usages` (by default `https://api.kimi.com/coding/v1/usages`) with a Bearer token. Response: `usages.limit_5h`, `limit_7d`, `limit_month_total`, each with `used_ratio` (0…1) and `reset_time`.
- Codex uses [`account/rateLimits/read`](https://learn.chatgpt.com/docs/app-server) over `codex app-server` stdio with the detected CLI and its login environment. Adel reads `primary` and `secondary` from `rateLimitsByLimitId.codex` or `rateLimits` and shows additional buckets separately. Codex manages its own credentials. Subscription limits require a ChatGPT login.
- Refresh once a minute (configurable, 1–30 min) and immediately when the popover opens; each agent has its own request and exponential backoff on 429/5xx/network errors (honoring `Retry-After`), and the last data stays on screen.
- On 401/403, re-read the token; if that doesn't help, show "Sign in to Claude Code / Kimi Code again" (`claude` / `kimi` → `/login`).
- A notification when the remaining share drops below a threshold (15% by default), one per agent window until it resets; can be turned off in Settings.
- The endpoints are not public and may change: URLs and headers are kept in one configuration.
- On the first Keychain read macOS asks for access permission; onboarding should explain why.

### 4.9. Project documentation
The Projects section opens the selected project's documentation: a Confluence/Docusaurus equivalent inside the app.
- **Where it lives.** The documentation folder is stored in the app's `state.json` (`Project.docsFolder`); nothing is written to the project. If none is chosen, it is detected: the `docs/` of a Docusaurus site (`docusaurus.config.*` at the root or in `website/`), then `docs/`, `documentation/`, `website/docs/`, `doc/`. If there is no folder, the app offers "Create Documentation…" (`docs/` by default, another project folder can be chosen) with a starter `index.md`, or "Choose Existing Folder…". A colleague with the same repository points their own Adel at the folder (the "Documentation" header menu or Project Settings).
- **Structure, as in Docusaurus.** A page is `.md`/`.mdx`, a section is a folder; a section's page is `index.md`, `README.md` or `<folder>.md`. Page label: `sidebar_label` → `title` in frontmatter → the first `# heading` → the file name; order: `sidebar_position`, then name. Section: `label`/`position` from `_category_.json` or `_category_.yml`. Files and folders starting with `_` or `.` are skipped; folders without pages (images) are not shown. `.excalidraw` files are separate diagram pages (view only; edit them in Excalidraw). `sidebars.js` is not read.
- **Section sidebar:** search across all pages (all words, case-insensitive; matches are highlighted on the page), the "Agent Context" group (`CLAUDE.md`, `CLAUDE.local.md`, `AGENTS.md`, `.claude/rules/`, specs from `CLAUDE.md` outside the documentation folder; a new rule via "+"), and the documentation tree. Right-clicking anywhere in the sidebar opens a menu: on a page, drawing or section — New Page / New Excalidraw / New Section there, "Ask Agent…", rename, "Move To" a section, Show in Finder, delete (to the Trash); on an Agent Context file — its own actions; on empty space and the group headers — New Page / New Excalidraw / New Section at the docs root, New Context Rule, Show in Finder, another docs folder. Dragging a page onto a section or onto the "Documentation" header moves it. On move and rename, relative links to the page and the page's own links are rewritten in all pages and in the `@` imports of context files.
- **A new page** opens straight in the editor; the file name is a transliteration of the title (can be changed). A new section is a folder with `_category_.json` and `index.md`.
- **Rendering** (WKWebView, `Resources/DocsRenderer`, no network): markdown-it, Docusaurus admonitions `:::note|tip|info|warning|caution|danger|important` (title after the type or in `[ ]`), ```` ```mermaid ```` diagrams (Mermaid), formulas `$…$`, `$$…$$` and ```` ```math ```` (KaTeX), Excalidraw: ```` ```excalidraw ```` with scene JSON or `![](diagram.excalidraw)` (a built-in simplified renderer on rough.js, or Excalidraw's own export once the Excalidraw download is installed, see below); a click on an embedded drawing opens it, code highlighting (highlight.js), tables, task lists, heading anchors. In `.mdx`, `import`/`export` lines are hidden and JSX tags are rendered as HTML. Images and links resolve relative to the page; a link to another page (including one without an extension, as in Docusaurus, and with a `#anchor`) opens it here, other files open in the code editor or their own app.
- **Editor:** source text (§2.4). `](` and `[[` suggest pages (`[[` inserts the whole link); the "Link" button does the same from a menu. An image from the clipboard is saved to `assets/` next to the page; a dropped project file becomes a relative link, an external one is copied to `assets/`.
- **Agent.** "Agent" on a page, "Ask Agent…" in the tree or in the context menu of selected text (rendered view) / a button on selection (editor) open a sheet for an instruction. A session without a task is started in the project folder (not in a worktree) with a prompt: the page, the fragment with the file's line numbers (a selection in the rendered view is mapped to source lines), the instruction and the documentation style rules. Unsaved page edits are saved before launch. While the session is alive, its status and "Open Session" are shown under the page title; the agent's edits appear on the page by themselves.
- **Drawing with Excalidraw** (like the Excalidraw plugin of Obsidian). An optional download, not part of the installer: Excalidraw's editor and exporter (`@excalidraw/excalidraw`, MIT, with React and Excalidraw's fonts), ~15 MB. Built by `scripts/build-excalidraw-editor.sh` (Bun) and published as a separate GitHub release of Adel (`excalidraw-<version>`); the app downloads it via a button in Settings (General → Documentation) or on an `.excalidraw` page, verifies the pinned sha256 and unpacks it into `Application Support/Artel/renderers/`. Without it, drawings are rendered by the built-in renderer and can't be edited in Adel. With it:
  - an `.excalidraw` page has "Edit": Excalidraw's own editor in place of the page (English UI, the app's theme); saving is explicit as for pages (⌘S, "Done" or ⌘↩, the unsaved dot); Excalidraw's ⌘-shortcuts (undo/redo, select all, duplicate, group…) go to the drawing, copy/paste go through the clipboard;
  - "New Excalidraw…" in the documentation menus creates an empty `<name>.excalidraw` and opens it for editing;
  - "Draw" in a page's editor creates `assets/<page>-drawing.excalidraw`, embeds it at the cursor and opens it; "Done" returns to the page. A click on an embedded drawing in the preview opens it the same way;
  - previews use Excalidraw's own SVG export.
  `assets/` folders are not shown in the documentation tree.
- **Project files**: the "Files" toolbar button shows a file tree (excluding `.gitignore`d files); markdown opens the same way, everything else in Quick Look.

### 4.8. Keyboard shortcuts (proposal)
| Action | Keys |
|---|---|
| New task (task window) | `⌘N` |
| Search the focused terminal, tasks or documentation | `⌘F` |
| Find a session across tabs | `⇧⌘K` |
| Open, hide or restore the tab's Quick Terminal | `⇧⌘J` |
| Edit a document / task text | `⌘E`; leave with saving: `Esc` / `⌘↩` |
| Next session waiting for a reply | `⌘J` |
| Go to pane 1–9 | `⌘1` … `⌘9` |
| Go to the neighbouring pane | `⌥⌘←` / `⌥⌘→` / `⌥⌘↑` / `⌥⌘↓` |
| New terminal | `` ⌃` `` |
| Split with a terminal: right / down | `⌘D` / `⇧⌘D` |
| Expand / collapse a session | `⌘↩` |
| Switch workspace tab | `⌃Tab` / `⌃⇧Tab` |
| Repeat the last pane opened: a terminal (the default) or a session with the last session's settings | `⌘T` |
| New session without a task or a terminal, choosing its settings | `⌘⇧T` |
| New workspace tab | `⌥⌘T` |
| Show / hide the task list | `⌘0` |
| Show / hide the inspector | `⌥⌘0` |
| Commit `.artel/` changes | `⌥⌘S` |
| Launch the selected task in a new session | `⌘R` |
| Close / stop a session | `⌘W` / `⌘.` (with confirmation) |
| Settings | `⌘,` |

---

## 5. Sessions and the agent

### 5.1. Launch
Adel launches the selected agent CLI (`claude`, `kimi`, or `codex`) in a dedicated `tmux -L artel` session. The embedded Ghostty surface connects to a tmux client through a PTY.

- The working directory is the project folder or the task worktree.
- If a model is selected, Adel passes `--model <model>`. The permission mode comes from project settings if the agent supports it.
- Claude receives hooks via `--settings`, Kimi via `config.toml`, and Codex via `-c`.
- `--add-dir <task folder>` grants access to attachments.
- `ARTEL_SESSION_ID` binds the process to its pane in the app.

The first message includes the task ID and title, project, worktree and branch, task folder path, and the body of `task.md`.

#### Network access

The workspace opens without a mandatory setup dialog. **Settings → Network** lists built-in and custom agents and a separate **Terminals** entry. Each can use **Seatbelt** by selecting a saved SSH server from a dropdown (or creating one when none exist), **Direct** after confirmation, or **Inherit**. The most specific choice wins, starting with the agent ID across projects, then its base agent and finally **Default**. Terminals and the tmux installer inherit from **Default** unless **Terminals** has a separate choice. Commands started inside a terminal retain the terminal’s policy.

Saved Seatbelt servers store display name, host/IP, SSH port, username, authentication mode (**SSH Key** auto-discovered from public + private key pairs in `~/.ssh` or browsed manually, or **Password** kept only in memory for the current session and never saved to Keychain or disk), local proxy port, remote TinyProxy port and verified exit IPv4. The server manager supports **Test Connection** and one-click **Set Up TinyProxy**: Adel connects over SSH, detects the Linux distribution (Debian/Ubuntu, Fedora/RHEL/CentOS/Rocky/AlmaLinux, Arch/Manjaro, Alpine, openSUSE), preserves TinyProxy if it is already installed and running, or installs and configures TinyProxy on `127.0.0.1` with `DisableViaHeader Yes` and `ConnectPort` restricted to `443` and `80`. Adel manages the local SSH port-forward tunnel (`127.0.0.1:<localPort> → 127.0.0.1:<remotePort>`), skips launching its own tunnel when `127.0.0.1:<localPort>` already has an active local tunnel, and automatically detects the expected exit IPv4 through `https://api.ipify.org/`.

**Default** starts in **Per agent** mode, also used for missing or unreadable settings. Unconfigured sessions wait for a choice. A manual launch opens the corresponding settings entry. Missing tmux processes resume when their agent has a configuration. **Default** can also supply a shared Seatbelt profile or allow direct access. An individual Seatbelt profile still applies with a Direct default.

Adel checks the exit IP through `https://api.ipify.org/` under Seatbelt. A failed check blocks launch. Adel passes the actual command and arguments to `/usr/bin/sandbox-exec` inside tmux. The generated policy permits the selected local TCP port and Adel’s hook socket. An optional session setting permits other local TCP services. CLI version checks run without network access. Existing tmux processes retain their launch policy. The workspace warns about older profiles, and Adel refuses to send new tasks to those sessions.

The built-in Antigravity (`agy --no-server`) and Gemini CLI (`gemini`) sessions use interactive prompts without Adel hooks. If the tmux process has stopped, Adel starts a fresh CLI because it has no verified conversation ID. Antigravity can bind and listen locally. Its outgoing TCP remains restricted to the proxy unless the operator enables additional local services for sessions. An optional Antigravity home applies to both protected sessions and quota checks. Existing standalone TOML agents with IDs `agy` and `gemini` retain their commands in their own scope and use the network choice for that ID.

The operator supplies a trusted proxy that keeps a fixed exit for all destinations and fails closed. The check measures the proxy route at the time of the request. The network profile preserves CLI filesystem access. It does not cover other applications, web browsers, software update checks or documentation downloads.

### 5.2. Session status
The `artel-hook` handler appends events to the log and notifies the app over a Unix socket.

- `SessionStart` reports `session_id` for resuming the conversation.
- `UserPromptSubmit` and `PreToolUse` move the session into working. Asking the operator for input moves it into waiting for input.
- `PermissionRequest` means waiting for permission. In Claude this state can also arrive through `Notification`.
- `Stop` ends the turn. If the reply ends with a question, Adel shows waiting for input.
- `Interrupt` returns the session to ready.

The operator answers questions and permission prompts in the terminal or via the Decision Inbox / Approval Cards.

### 5.3. Integration: the agent working on a task
There is no separate channel: the agent gets the task as its first message and the task folder via `--add-dir`. The task status is changed only by the app (on launch) and by the operator. Manual edits to `task.md` are picked up on file change.

### 5.4. Clearing the context and switching tasks in a session
- Same task, no clearing: continue in the current context.
- Clearing the context, or a task from another worktree/project: the agent process in the slot restarts in the new working directory; the session slot (pane, tab) is kept and renamed.
- In Claude, switching models uses `/model`. In Codex, changing models while keeping context runs `codex resume <id>` with the new model and next prompt. Clearing context or switching agents starts a new conversation.

### 5.5. Saving and restoring
- The workspace state (tabs and their splits, session-to-task bindings, `session_id`) is saved continuously.
- Quitting the app **does not stop** sessions: tmux keeps running; on launch the app reattaches and everything is where it was.
- If a tmux session is gone (Mac reboot), the session is restored via `claude --resume <id>`, `kimi --session <id>` or `codex resume <id>` in the same directory.
- A session is stopped only by an explicit action in the app.

### 5.6. Agent abstraction
The `CodingAgent` protocol defines the launch command, model list, permission modes, and resume check. `CodingAgents` registers `ClaudeCodeAgent`, `KimiCodeAgent`, and `CodexAgent`.

Codex CLI runs with `--no-daemon` so each pane passes its own environment to hooks. Adel passes hooks only for that launch. The operator approves trust for `artel-hook` inside Codex. In an empty conversation `SessionStart` may arrive with the first prompt. Resume uses `session_id` and checks that `transcript_path` exists. On `resume`, Codex restores working directories itself. In `auto` mode, Codex's own settings apply; in `read-only`, Adel does not pass writable `--add-dir` paths.

---

## 6. App settings
- Network access, default Seatbelt profile and per-agent overrides.
- Path to `claude`, `kimi`, `codex` and `tmux` (auto-detection, version check).
- Whether to keep `.artel/` in git by default for new projects.
- Limits: refresh interval, notification threshold.
- Worktree root (`~/.artel/worktrees` by default).
- Notifications: on/off per event type, sound.
- New task template and the system prompt wrapper.
- List of models and the default model.

---

## 7. Technology
- Swift 6, SwiftUI (+ AppKit where needed: terminal, file drag-and-drop), macOS 26+, arm64.
- Embedded terminal powered by Ghostty (libghostty).
- Markdown rendering: WKWebView with a custom `artel-res://` scheme and the markdown-it, markdown-it-container, KaTeX, Mermaid, highlight.js and rough.js libraries (MIT/BSD); `scripts/fetch-docs-web.sh` downloads pinned versions with sha256 verification, `build-app.sh` puts them into `Contents/Resources/DocsRenderer/vendor`. By default Excalidraw is drawn by a custom renderer on rough.js; Excalidraw's editor and exporter (~15 MB, built with Bun by `scripts/build-excalidraw-editor.sh`, published as a GitHub release) are downloaded at the operator's request (§4.9).
- Sessions: tmux. On first launch the app looks for an installed `tmux` (`PATH`, `/opt/homebrew/bin`, `/usr/local/bin`). If there is none, it uses the **tmux bundled with the app** (tmux 3.5a with static libevent and the system ncurses, arm64, signed together with the app): it copies it to `~/Library/Application Support/Artel/bin/` and works with that. Homebrew is not needed; the operator installs nothing by hand. The bundled one can be selected explicitly in Settings.
- `claude` is checked the same way: if it is not found, onboarding shows the install command and an "Install" button (the official Claude Code installer), then asks to sign in (`claude` → `/login`).
- Git: the system `git` CLI.
- App state (project registry, layout, settings): JSON/SQLite in `~/Library/Application Support/Artel/`; task data lives only in the projects' `.md` files.

### Modules
- `AdelApp`: UI.
- `ArtelCore`: models, parsing/writing `task.md`, the session status state machine, file watching.
- `AgentKit`: the `CodingAgent` protocol, `ClaudeCodeAgent`, `KimiCodeAgent`, `CodexAgent`.
- `SessionKit`: tmux, session lifecycle, restoring.
- `GitKit`: worktree, diff.
- `IntegrationServer`: the unix socket; the `artel-hook` binary.

---

## 8. Milestones
1. **MVP-0: sessions.** Projects, manual `claude` launch in a grid with tmux, state hooks, "waiting for reply" cards, notifications, restoring after a restart.
2. **MVP-1: tasks.** `.artel/tasks`, a task editor with drag-and-drop of references, a list with grouping/filters/search, quick entry, dragging a task into a session, worktree.
3. **MVP-2: cycle** (removed). MCP server, statuses and transitions by the agent, plan/review comments/progress, review and testing, merge on `done`. The diff tab is what remains of it.
4. **v1.** Tabs, subscription limits, keyboard shortcuts, polish.

---

## 9. Decisions made (history)
- `.artel/` is kept in git by default, with a `.gitignore` option in settings; the operator chooses when to commit `.artel/` (an action in the app); there are no automatic commits.
- The task ID prefix is `ADEL` by default, configurable per project.
- Moving a task into a session of another task: clearing the context is mandatory, with a warning.
- Limits use the existing Claude Code and Kimi Code OAuth logins (read-only) and Codex CLI's account limits. Each agent has its own visibility checkbox.
- tmux: the system one if present; otherwise the one bundled with the app.
- The task cycle (plan → review → testing → acceptance, review comments, `aide-mcp`, automatic merge) was removed: a task is a prompt with attachments, the worktree is optional at launch, and merging the branch is up to the operator. Task priorities and dependencies were removed along with it.

## 10. Open questions
None. Next step: implementing MVP-0.
