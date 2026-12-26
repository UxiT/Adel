import ArtelCore
import AppKit
import Observation
import os

@MainActor
@Observable
final class SessionStatusBox {
    var status: SessionStatus

    init(_ status: SessionStatus = SessionStatus()) {
        self.status = status
    }
}

struct CustomAgentVersionCacheEntry: Sendable {
    var mtime: Date?
    var version: String?
}

struct PendingProject: Identifiable {
    let id = UUID()
    var url: URL
    var issues: [ProjectValidator.Issue]
    var claudeMD: String
}

struct NewSessionRequest: Identifiable {
    let id = UUID()
    var projectID: UUID?
    var agentID: String?
    var placement = PanePlacement()
    var kind: SessionKind = .agent
}

struct InstallRequest: Identifiable {
    let id = UUID()
    var title: String
    var command: String
}

struct TerminalSearchState: Equatable {
    var isOpen = false
    var query = ""
    var total: Int? = nil
    var selected: Int? = nil
    var focusTrigger = 0
}

@MainActor
@Observable
final class AppModel {
    var state: AppState {
        didSet {
            scheduleSave()
            if AppFonts.shared.settings != state.settings.fonts {
                AppFonts.shared.settings = state.settings.fonts
            }
            let old = usage.settings
            let new = state.settings.limits
            let oldAgents = usage.enabledAgents
            let newAgents = Set(state.settings.enabledAgentIDs)
            guard old != new || oldAgents != newAgents else { return }
            usage.settings = new
            usage.enabledAgents = newAgents
            guard !isBootstrapping else { return }
            if old.enabled != new.enabled || old.intervalMinutes != new.intervalMinutes
                || old.visibleAgents != new.visibleAgents || oldAgents != newAgents {
                usage.start()
            }
        }
    }
    var statuses: [String: SessionStatus] {
        statusBoxes.mapValues(\.status)
    }
    var attentionSessionIDs: Set<String> = []
    var activityRevision = 0
    var gitRepoProjects: Set<UUID> = []
    var cachedBaseBranches: [UUID: String] = [:]
    @ObservationIgnored private var statusBoxes: [String: SessionStatusBox] = [:]
    @ObservationIgnored private var statusSnapshots: [String: SessionStatus] = [:]
    @ObservationIgnored var knownGitRepoChecks: Set<UUID> = []
    @ObservationIgnored var gitRepoRefreshing: Set<UUID> = []
    @ObservationIgnored var baseBranchRefreshing: Set<UUID> = []
    @ObservationIgnored var baseBranchChecked: Set<UUID> = []
    @ObservationIgnored var isRefreshingArtelDirty = false
    @ObservationIgnored var lastGitPollAt: Date = .distantPast

    private(set) var loginEnvironment: [String: String] = ProcessInfo.processInfo.environment
    private(set) var loginShell = "/bin/zsh"
    private(set) var claudePath: String?
    private(set) var claudeVersion: String?
    private(set) var kimiPath: String?
    private(set) var kimiVersion: String?
    private(set) var codexPath: String?
    private(set) var codexVersion: String?
    private(set) var tmuxPath: String?
    private(set) var tmuxVersion: String?
    private(set) var usingBundledTmux = false
    private(set) var brewPath: String?
    var isReady: Bool { tmux != nil && enabledAgents.contains { agentPath(for: $0.agentID) != nil } }

    var suggestedAgentID: String {
        let selected = state.settings.effectiveDefaultAgentID
        if agentPath(for: selected) != nil { return selected }
        return enabledAgents.first { agentPath(for: $0.agentID) != nil }?.agentID ?? selected
    }
    private(set) var isBootstrapping = true

    var section: AppSection = .workspace
    var docsProjectID: UUID?
    var docsPath: String?
    var showsProjectFiles = false
    var docsSearch = ""
    var markdownDrafts: [String: MarkdownDraft] = [:]
    var dirtyDocuments: Set<String> = []
    var docsAgentSessions: [String: String] = [:]
    var docsAgentRequest: DocsAgentRequest?
    var docsReturnPath: String?
    var docsVersion = 0
    var openedTaskID: String?
    var openedNoTaskID: String?
    var newTaskDraft: TaskDraft?
    var newTaskInTaskWindow = false
    weak var mainWindow: NSWindow?
    weak var taskWindow: NSWindow?
    var keyWindowIsMain = true
    var keyWindowIsTask = false
    var flowHostIsTask = false
    var openedHistoryModified: Date?
    var taskWindowRequest = 0
    var attachmentsVersion = 0
    var debugOpenSettings = 0
    var historyVersion = 0
    var focusedSessionID: String?
    var showDecisionInbox = false
    var contextUsage: [String: SessionContextUsage] = [:]
    @ObservationIgnored var transcriptSizes: [String: UInt64] = [:]
    var isDraggingTask = false
    var pendingProject: PendingProject?
    var newSessionRequest: NewSessionRequest?
    var installRequest: InstallRequest?
    var projectSettingsID: UUID?
    var errorMessage: String?
    var sessionToStop: SessionRecord?
    var sessionToStopCommand: String?
    var workspaceSize = CGSize(width: 1600, height: 900)
    var tabToClose: WorkspaceTab?

    var tasks: [ArtelTask] = []
    var customAgents: [CustomAgent] = []
    var customAgentErrors: [CustomAgentFileError] = []
    var selectedAgentID: String?
    var customAgentPaths: [String: String] = [:]
    var customAgentVersions: [String: String] = [:]
    var pendingAgentTrust: PendingAgentTrust?
    @ObservationIgnored var globalAgentsFingerprint: [String: Date] = [:]
    @ObservationIgnored var projectAgentsFingerprints: [UUID: [String: Date]] = [:]
    @ObservationIgnored var customAgentVersionTask: Task<Void, Never>?
    @ObservationIgnored var customAgentVersionCache: [String: CustomAgentVersionCacheEntry] = [:]
    var selectedTaskID: String?
    var taskFilter = TaskFilter()
    var taskLaunch: TaskLaunchRequest?
    var commitRequest: CommitRequest?
    @ObservationIgnored var committingRequestIDs: Set<UUID> = []
    var artelDirty: Set<UUID> = []
    var focusRequest: FocusRequest?
    @ObservationIgnored var taskFingerprints: [UUID: [String: Date]] = [:]
    @ObservationIgnored var pendingTaskSaves: [String: Task<Void, Never>] = [:]
    var launchingTasks: Set<String> = []
    @ObservationIgnored var taskBaselines: [String: ArtelTask] = [:]
    var noTasks: [ArtelTask] = []
    @ObservationIgnored var noTaskFingerprints: [UUID: [String: Date]] = [:]
    var collapsedProjectIDs: Set<UUID> = []
    var collapsedGroupKeys: Set<String> = []
    var editorRequest: EditorRequest?
    var doneRequest: DoneRequest?

    let agents = CodingAgents.all
    var enabledAgents: [any CodingAgent] {
        state.settings.enabledAgentIDs.map { CodingAgents.agent(forID: $0) }
    }
    let terminals = TerminalRegistry()
    let notifier = Notifier()
    let usage = UsageMonitor()
    private(set) var tmux: Tmux?
    private(set) var git: Git?
    var tmuxForTerminals: Tmux? { tmux }
    var terminalEpoch: [String: Int] = [:]
    var terminalSearch: [String: TerminalSearchState] = [:]
    var terminalBellPulse: [String: Int] = [:]
    @ObservationIgnored var codexPermissionChecks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var resolvedPermissions: [String: PendingPermissionKey] = [:]
    @ObservationIgnored var launchingSessions: Set<String> = []
    @ObservationIgnored var pendingReattach: Set<String> = []
    @ObservationIgnored private var pendingStopChecks: Set<String> = []
    @ObservationIgnored var pendingArchiveTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var titledNoTaskSessions: Set<String> = []
    @ObservationIgnored var lastArchivedTranscriptSizes: [String: UInt64] = [:]
    @ObservationIgnored private var handledSocketEvents: [String: [HookEvent]] = [:]
    let archiveQueue = DispatchQueue(label: "artel.archive", qos: .utility)
    let tmuxQueue = DispatchQueue(label: "artel.tmux", qos: .userInitiated)
    private let stateSaveQueue = DispatchQueue(label: "artel.state-save", qos: .utility)
    private let latestStateSaveID = OSAllocatedUnfairLock(initialState: UInt64(0))
    @ObservationIgnored private var hookServer: HookServer?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var sidebarCollapseSaveTask: Task<Void, Never>?
    @ObservationIgnored private var toolVersionGeneration = 0
    @ObservationIgnored private var isReconciling = false

    var agent: any CodingAgent { agent(forID: suggestedAgentID) }
    func agent(for record: SessionRecord) -> any CodingAgent { agent(forID: record.agentID, projectID: record.projectID) }
    func agent(for task: ArtelTask) -> any CodingAgent { agent(forID: task.agent, projectID: task.projectID) }

    func hookDriver(for record: SessionRecord) -> String? {
        guard !record.isTerminal else { return nil }
        let sessionAgent = agent(for: record)
        return (sessionAgent as? CustomAgent)?.effectiveHookDriver
            ?? (sessionAgent.supportsHooks ? sessionAgent.agentID : nil)
    }

    func usesCodexHooks(_ record: SessionRecord) -> Bool {
        hookDriver(for: record) == CodexAgent.id
    }

    func agentPath(for agentID: String?, projectID: UUID? = nil) -> String? {
        guard let found = findAgent(id: agentID, projectID: projectID) else { return nil }
        if let custom = found as? CustomAgent {
            return customAgentPath(for: custom)
        }
        switch found.agentID {
        case KimiCodeAgent.id: return kimiPath
        case CodexAgent.id: return codexPath
        default: return claudePath
        }
    }

    func needsAgent(_ agentID: String) -> Bool {
        state.settings.effectiveDefaultAgentID == agentID
            || state.sessions.contains { !$0.isTerminal && (agent(for: $0).baseAgentID ?? $0.agentID) == agentID }
    }

    init() {
        LegacyMigration.run()
        try? AppPaths.ensureDirectories()
        state = AppState.load()
        if state.selectedTabID == nil || !state.tabs.contains(where: { $0.id == state.selectedTabID }) {
            state.selectedTabID = state.tabs.first?.id
        }
        terminals.model = self
        collapsedProjectIDs = Self.loadCollapsedProjects()
        collapsedGroupKeys = Self.loadCollapsedGroups()
        normalizeLayouts()
        notifier.onOpen = { [weak self] id in self?.focus(id, activate: true) }
    }

    func bootstrap() async {
        isBootstrapping = true
        defer { isBootstrapping = false }
        refreshGitRepoFlagsAsync()
        await terminals.loadTerminfo()
        let (env, shell) = await Task.detached {
            let env = Self.sessionEnvironment(ShellEnvironment.loadLoginEnvironment())
            let shell = env["SHELL"] ?? ""
            return (env, FileManager.default.isExecutableFile(atPath: shell) ? shell : "/bin/zsh")
        }.value
        loginEnvironment = env
        loginShell = shell
        detectTools()
        await reloadCustomAgentsAsync()
        let hasKimi = kimiPath != nil
        let bundleExecutable = Bundle.main.executableURL
        let prepResult = await Task.detached(priority: .userInitiated) { [tmux] () -> Error? in
            do {
                try Tmux.writeConfig(updating: tmux)
                if let bundleExecutable {
                    try Self.installHelperBinary("artel-hook", bundleExecutable: bundleExecutable, to: AppPaths.hookBinary)
                    for url in AppPaths.obsolete { try? FileManager.default.removeItem(at: url) }
                }
                try ClaudeCodeAgent.hookSettings(hookBinary: AppPaths.hookBinary.path)
                    .write(to: AppPaths.claudeSettings, options: .atomic)
                if hasKimi { try KimiCodeAgent.installConfig(hookBinary: AppPaths.hookBinary.path) }
                return nil
            } catch {
                return error
            }
        }.value
        if let prepResult {
            errorMessage = "Couldn't prepare the environment: \(prepResult.localizedDescription)"
        } else if hookServer == nil {
            do {
                let server = HookServer { [weak self] event in
                    MainActor.assumeIsolated { self?.handle(event) }
                }
                try server.start()
                hookServer = server
            } catch {
                errorMessage = "Couldn't prepare the environment: \(error.localizedDescription)"
            }
        }
        notifier.setUp()
        await restoreSessionsAsync()
        await reloadAllTasksAsync()
        for record in state.sessions where record.taskID == nil && !record.isTerminal {
            archiveSession(record, captureTranscript: true)
        }
        startReconciling()
        usage.environment = loginEnvironment
        AppFonts.shared.settings = state.settings.fonts
        usage.settings = state.settings.limits
        usage.enabledAgents = Set(state.settings.enabledAgentIDs)
        usage.onAlert = { [weak self] agentID, w in self?.notifier.postLimit(agentID: agentID, w) }
        usage.start()
        updateBadge()
    }

    nonisolated static func sessionEnvironment(_ env: [String: String]) -> [String: String] {
        var env = env
        for key in ["CODEX_THREAD_ID", "CODEX_SHELL", "CODEX_MANAGED_BY_NPM",
                    "TMUX", "TMUX_PANE", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT",
                    ArtelEnv.sessionID, ArtelEnv.socket, ArtelEnv.eventsDir,
                    LegacyAide.sessionIDEnv, LegacyAide.socketEnv, LegacyAide.eventsDirEnv] {
            env.removeValue(forKey: key)
        }
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["COLORTERM"] = "truecolor"
        return env
    }

    func detectTools() {
        let path = loginEnvironment["PATH"]
        let fm = FileManager.default
        func resolve(_ override: String?, _ name: String) -> String? {
            if let override, !override.isEmpty { return fm.isExecutableFile(atPath: override) ? override : nil }
            return ShellEnvironment.which(name, path: path)
        }
        claudePath = resolve(state.settings.claudePath, "claude")
        kimiPath = resolve(state.settings.kimiPath, "kimi")
        codexPath = resolve(state.settings.codexPath, "codex")
        if codexPath == nil, (state.settings.codexPath ?? "").isEmpty {
            let nvm = loginEnvironment["NVM_DIR"].map { URL(fileURLWithPath: $0) }
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".nvm")
            codexPath = CodexAgent.nvmExecutable(in: nvm)
        }
        usage.codexCLI = codexPath.map { ($0, codexEnvironment) }
        let systemTmux = state.settings.preferBundledTmux ? nil : resolve(state.settings.tmuxPath, "tmux")
        if let systemTmux {
            tmuxPath = systemTmux
            usingBundledTmux = false
        } else if (try? installHelper("tmux", to: AppPaths.bundledTmux)) != nil,
                  fm.isExecutableFile(atPath: AppPaths.bundledTmux.path) {
            tmuxPath = AppPaths.bundledTmux.path
            usingBundledTmux = true
        } else {
            tmuxPath = nil
            usingBundledTmux = false
        }
        brewPath = ShellEnvironment.which("brew", path: path)
        git = Git(executable: ShellEnvironment.which("git", path: path) ?? "/usr/bin/git", environment: loginEnvironment)
        if let tmuxPath {
            tmux = LegacyAide.adoptTmuxServer(Tmux(executable: tmuxPath, environment: loginEnvironment))
        } else {
            tmux = nil
            tmuxVersion = nil
        }
        refreshToolVersions()
    }

    private func refreshToolVersions() {
        toolVersionGeneration += 1
        let generation = toolVersionGeneration
        let claude = claudePath
        let kimi = kimiPath
        let codex = codexPath
        let tmuxBin = tmux
        let env = loginEnvironment
        let codexEnv = codexEnvironment
        Task.detached(priority: .utility) { [weak self] in
            async let cVer: String? = claude.flatMap { path in
                try? Shell.run(path, ["--version"], environment: env, timeout: 10)
            }.flatMap { $0.ok ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            async let kVer: String? = kimi.flatMap { path in
                try? Shell.run(path, ["--version"], environment: env, timeout: 10)
            }.flatMap { $0.ok ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            async let xVer: String? = codex.flatMap { path in
                try? Shell.run(path, ["--version"], environment: codexEnv, timeout: 10)
            }.flatMap { $0.ok ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            async let tVer: String? = tmuxBin?.version()
            let (cv, kv, xv, tv) = await (cVer, kVer, xVer, tVer)
            await MainActor.run { [weak self] in
                guard let self, self.toolVersionGeneration == generation else { return }
                self.claudeVersion = cv
                self.kimiVersion = kv
                self.codexVersion = xv
                self.tmuxVersion = tv
            }
        }
    }

    private var codexEnvironment: [String: String] {
        var env = loginEnvironment
        if let codexPath {
            let bin = URL(fileURLWithPath: codexPath).deletingLastPathComponent()
            if FileManager.default.isExecutableFile(atPath: bin.appendingPathComponent("node").path) {
                env["PATH"] = bin.path + ":" + (env["PATH"] ?? "")
            }
        }
        return env
    }

    func recheckTools() async {
        let wasReady = isReady
        detectTools()
        usage.refreshNow(CodexAgent.id)
        if kimiPath != nil {
            await Task.detached(priority: .utility) {
                try? KimiCodeAgent.installConfig(hookBinary: AppPaths.hookBinary.path)
            }.value
        }
        if isReady && !wasReady { await restoreSessionsAsync() }
    }

    func installHelper(_ name: String, to target: URL) throws {
        guard let exe = Bundle.main.executableURL else { return }
        try Self.installHelperBinary(name, bundleExecutable: exe, to: target)
    }

    nonisolated private static func installHelperBinary(_ name: String, bundleExecutable: URL, to target: URL) throws {
        let source = bundleExecutable.deletingLastPathComponent().appendingPathComponent(name)
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: source.path])
        }
        if fm.contentsEqual(atPath: source.path, andPath: target.path) { return }
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".\(name).\(UUID().uuidString)")
        try fm.copyItem(at: source, to: tmp)
        _ = try fm.replaceItemAt(target, withItemAt: tmp)
        chmod(target.path, 0o755)
    }

    private struct RestoredSessionPlan: Sendable {
        let id: String
        let isTerminal: Bool
        let isAlive: Bool
        let deferPermission: Bool
        let status: SessionStatus
        let nextOffset: UInt64
        let hasUserPrompt: Bool
        let canResume: Bool
    }

    private func restoreSessionsAsync() async {
        guard let tmux else { return }
        struct SessionRestoreInput: Sendable {
            let record: SessionRecord
            let deferPermission: Bool
            let sessionAgent: (any CodingAgent)?
            let hasAgentPath: Bool
        }
        let inputs: [SessionRestoreInput] = state.sessions.map { record in
            if record.isTerminal {
                return SessionRestoreInput(record: record, deferPermission: false, sessionAgent: nil, hasAgentPath: true)
            }
            return SessionRestoreInput(
                record: record,
                deferPermission: usesCodexHooks(record),
                sessionAgent: agent(for: record),
                hasAgentPath: agentPath(for: record.agentID, projectID: record.projectID) != nil
            )
        }
        let plans = await Task.detached(priority: .userInitiated) { () -> [RestoredSessionPlan] in
            let alive = tmux.listSessions()
            var out: [RestoredSessionPlan] = []
            out.reserveCapacity(inputs.count)
            for item in inputs {
                let record = item.record
                let isAlive = alive.contains(record.tmuxName)
                if record.isTerminal {
                    out.append(RestoredSessionPlan(
                        id: record.id, isTerminal: true, isAlive: isAlive, deferPermission: false,
                        status: SessionStatus(activity: .idle), nextOffset: 0,
                        hasUserPrompt: false, canResume: false
                    ))
                    continue
                }
                EventLog.compact(sessionID: record.id)
                let read = EventLog.read(sessionID: record.id, fromOffset: 0)
                let status: SessionStatus = read.events.isEmpty
                    ? SessionStatus()
                    : read.events.reduce(SessionStatus(since: read.events[0].timestamp)) {
                        $0.applying($1, deferPermissionRequest: item.deferPermission)
                    }
                let hasUserPrompt = read.events.contains {
                    $0.name == "UserPromptSubmit" && !($0.prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                }
                let canResume: Bool
                if !isAlive && !record.exited && item.hasAgentPath {
                    let conversation = (item.deferPermission ? status.claudeSessionID : nil)
                        ?? record.conversationID ?? status.claudeSessionID
                    canResume = conversation.flatMap {
                        item.sessionAgent?.canResume(conversationID: $0, transcriptPath: status.transcriptPath, cwd: record.cwd)
                    } ?? false
                } else {
                    canResume = false
                }
                out.append(RestoredSessionPlan(
                    id: record.id, isTerminal: false, isAlive: isAlive, deferPermission: item.deferPermission,
                    status: status, nextOffset: read.nextOffset,
                    hasUserPrompt: hasUserPrompt, canResume: canResume
                ))
            }
            return out
        }.value

        for plan in plans {
            guard var record = self.record(plan.id) else { continue }
            if plan.isTerminal {
                setStatus(SessionStatus(activity: .idle), for: record.id)
                if !plan.isAlive { relaunch(record) }
                continue
            }
            logOffsets[record.id] = plan.nextOffset
            if plan.hasUserPrompt { titledNoTaskSessions.insert(record.id) }
            var status = plan.status
            if plan.deferPermission, let id = status.claudeSessionID, record.conversationID != id {
                record.conversationID = id
                replace(record)
            }
            if plan.isAlive {
                if plan.deferPermission && status.activity == .starting { status.activity = .ready }
                setStatus(status, for: record.id)
                refreshContextUsage(for: record)
                if plan.deferPermission && status.hasDeferredPermission {
                    scheduleCodexPermissionCheck(for: record.id, delays: [.milliseconds(100)])
                }
            } else if record.exited || agentPath(for: record.agentID, projectID: record.projectID) == nil {
                status.activity = .exited
                setStatus(status, for: record.id)
                refreshContextUsage(for: record)
            } else {
                setStatus(status, for: record.id)
                relaunch(record, precomputedCanResume: plan.canResume)
            }
        }
    }

    func isGitRepository(_ project: Project) -> Bool {
        let cached = gitRepoProjects.contains(project.id)
        if !knownGitRepoChecks.contains(project.id) {
            refreshGitState(for: project)
        }
        return cached
    }

    private func refreshGitRepoFlagsAsync() {
        let projects = state.projects
        guard !projects.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            var repos: Set<UUID> = []
            for p in projects where ProjectValidator.isGitRepository(p.url) {
                repos.insert(p.id)
            }
            let checkedIDs = Set(projects.map(\.id))
            let reposSnap = repos
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.knownGitRepoChecks.formUnion(checkedIDs)
                let liveIDs = Set(self.state.projects.map(\.id))
                var next = self.gitRepoProjects.intersection(liveIDs)
                for id in checkedIDs where liveIDs.contains(id) {
                    if reposSnap.contains(id) { next.insert(id) } else { next.remove(id) }
                }
                if self.gitRepoProjects != next {
                    self.gitRepoProjects = next
                }
            }
        }
    }

    func refreshGitState(for project: Project) {
        let projectID = project.id
        guard gitRepoRefreshing.insert(projectID).inserted else { return }
        let projectURL = project.url
        let projectPath = project.path
        let wantsBranch = project.baseBranch == nil
        let git = self.git
        Task.detached(priority: .utility) { [weak self] in
            let isGit = ProjectValidator.isGitRepository(projectURL)
            let branch = (isGit && wantsBranch) ? git?.currentBranch(projectPath) : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.gitRepoRefreshing.remove(projectID)
                guard self.project(projectID) != nil else { return }
                self.knownGitRepoChecks.insert(projectID)
                if isGit {
                    if !self.gitRepoProjects.contains(projectID) {
                        self.gitRepoProjects.insert(projectID)
                    }
                    if git != nil { self.baseBranchChecked.insert(projectID) }
                    if let branch, self.cachedBaseBranches[projectID] != branch {
                        self.cachedBaseBranches[projectID] = branch
                    }
                } else {
                    if self.gitRepoProjects.contains(projectID) {
                        self.gitRepoProjects.remove(projectID)
                    }
                    self.cachedBaseBranches.removeValue(forKey: projectID)
                }
            }
        }
    }

    func addProject(at url: URL) {
        let url = url.standardizedFileURL
        if let existing = state.projects.first(where: { $0.path == url.path }) {
            errorMessage = "Project “\(existing.name)” is already added."
            return
        }
        let issues = ProjectValidator.issues(at: url)
        if issues.isEmpty {
            insertProject(url: url, knownIsGit: true)
            return
        }
        if issues.contains(.notADirectory) {
            errorMessage = "\(url.path) is not a folder."
            return
        }
        let claudeMDURL = url.appendingPathComponent("CLAUDE.md")
        let existing = (try? String(contentsOf: claudeMDURL, encoding: .utf8)) ?? ""
        let text = existing.isEmpty ? ProjectValidator.claudeMDTemplate(projectName: url.lastPathComponent) : existing
        pendingProject = PendingProject(url: url, issues: issues, claudeMD: text)
    }

    func completePendingProject(_ pending: PendingProject, claudeMD: String?, initGit: Bool) {
        let needsGitInit = initGit && pending.issues.contains(.notAGitRepository)
        let isGitAfter = !pending.issues.contains(.notAGitRepository) || initGit
        if !needsGitInit {
            do {
                if let claudeMD {
                    try claudeMD.write(to: pending.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
                }
                pendingProject = nil
                insertProject(url: pending.url, knownIsGit: isGitAfter)
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }
        let env = loginEnvironment
        let url = pending.url
        pendingProject = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result<Void, Error> {
                let git = ShellEnvironment.which("git", path: env["PATH"]) ?? "/usr/bin/git"
                let r = try Shell.run(git, ["init"], environment: env, cwd: url.path)
                guard r.ok else { throw ArtelError.invalidProject("git init: \(r.stderr)") }
                if let claudeMD {
                    try claudeMD.write(to: url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.insertProject(url: url, knownIsGit: true)
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func insertProject(url: URL, knownIsGit: Bool? = nil) {
        let used = Set(state.projects.map { ProjectPalette.index($0.colorIndex) })
        let color = (0..<ProjectPalette.colors.count).first { !used.contains($0) } ?? state.projects.count
        let project = Project(name: url.lastPathComponent, path: url.path, colorIndex: color,
                              defaultModel: state.settings.defaultModel(for: suggestedAgentID))
        state.projects.append(project)
        if let knownIsGit {
            knownGitRepoChecks.insert(project.id)
            if knownIsGit { gitRepoProjects.insert(project.id) }
        }
        refreshGitState(for: project)
        reloadTasks(of: project)
        reloadCustomAgents()
        refreshArtelDirty()
    }

    func removeProject(_ project: Project) {
        if state.sessions.contains(where: { $0.projectID == project.id }) {
            errorMessage = "Stop the sessions of project “\(project.name)” first."
            return
        }
        state.projects.removeAll { $0.id == project.id }
        tasks.removeAll { $0.projectID == project.id }
        noTasks.removeAll { $0.projectID == project.id }
        gitRepoProjects.remove(project.id)
        knownGitRepoChecks.remove(project.id)
        gitRepoRefreshing.remove(project.id)
        cachedBaseBranches.removeValue(forKey: project.id)
        baseBranchRefreshing.remove(project.id)
        baseBranchChecked.remove(project.id)
        artelDirty.remove(project.id)
        taskFingerprints.removeValue(forKey: project.id)
        noTaskFingerprints.removeValue(forKey: project.id)
        projectAgentsFingerprints.removeValue(forKey: project.id)
        reloadCustomAgents()
    }

    func updateProject(_ project: Project) {
        guard let i = state.projects.firstIndex(where: { $0.id == project.id }) else { return }
        let old = state.projects[i]
        state.projects[i] = project
        if old.storeArtelInGit != project.storeArtelInGit {
            do { try ArtelGitignore.apply(storeInGit: project.storeArtelInGit, project: project) } catch {
                errorMessage = "Couldn't update .gitignore: \(error.localizedDescription)"
            }
        }
        if old.name != project.name { reloadTasks(of: project) }
    }

    func project(_ id: UUID) -> Project? { state.projects.first { $0.id == id } }

    var selectedTabID: UUID? { state.selectedTabID ?? state.tabs.first?.id }

    func sessions(inTab tabID: UUID?) -> [SessionRecord] {
        let firstTab = state.tabs.first?.id
        return state.sessions.filter { ($0.tabID ?? firstTab) == tabID }
    }

    func sessions(of project: Project) -> [SessionRecord] {
        state.sessions.filter { $0.projectID == project.id }
    }

    var attentionSessions: [SessionRecord] {
        guard !attentionSessionIDs.isEmpty else { return [] }
        return state.sessions.filter { attentionSessionIDs.contains($0.id) }
    }

    private func statusBox(for id: String) -> SessionStatusBox {
        if let existing = statusBoxes[id] { return existing }
        let box = SessionStatusBox()
        statusBoxes[id] = box
        statusSnapshots[id] = box.status
        return box
    }

    func status(_ id: String) -> SessionStatus {
        statusBox(for: id).status
    }

    func sessionActivitySnapshot(_ id: String) -> (activity: SessionActivity, since: Date) {
        _ = activityRevision
        if let snapshot = statusSnapshots[id] {
            return (snapshot.activity, snapshot.since)
        }
        return (.starting, .distantPast)
    }

    func setStatus(_ new: SessionStatus, for id: String) {
        let isNew = statusBoxes[id] == nil
        let box = statusBox(for: id)
        let old = box.status
        guard isNew || old != new else { return }
        statusSnapshots[id] = new
        box.status = new
        if isNew ? new.activity.needsAttention : (old.activity.needsAttention != new.activity.needsAttention) {
            if new.activity.needsAttention {
                attentionSessionIDs.insert(id)
            } else {
                attentionSessionIDs.remove(id)
            }
        }
        if isNew || old.activity != new.activity || old.since != new.since {
            activityRevision &+= 1
        }
    }

    func removeStatus(for id: String) {
        let removed = statusBoxes.removeValue(forKey: id)
        statusSnapshots.removeValue(forKey: id)
        if attentionSessionIDs.contains(id) {
            attentionSessionIDs.remove(id)
        }
        if removed != nil {
            activityRevision &+= 1
        }
    }

    func record(_ id: String) -> SessionRecord? { state.sessions.first { $0.id == id } }

    func nextSessionName(for project: Project) -> String {
        let n = state.sessions.filter { $0.projectID == project.id && !$0.isTerminal }.count + 1
        return "\(project.name) #\(n)"
    }

    private var canUsePaneShortcuts: Bool {
        mainWindow?.attachedSheet == nil && newSessionRequest == nil && sessionToStop == nil
    }

    func requestNewSession() {
        guard canUsePaneShortcuts, !state.projects.isEmpty else { return }
        newSessionRequest = NewSessionRequest(projectID: focusedProjectID)
    }

    var lastSessionSettings: SessionLaunchSettings? {
        if let settings = state.lastSessionSettings { return settings }
        return state.sessions.max(by: { $0.createdAt < $1.createdAt }).map(SessionLaunchSettings.init)
    }

    var repeatLastPaneTitle: String {
        let last = lastSessionSettings
        if last?.isTerminal == false { return "New Session with Same Settings" }
        return "New Terminal (\(state.settings.terminalProfiles.resolve(last?.terminalProfileID).name))"
    }

    var canRepeatLastPane: Bool {
        lastSessionSettings?.isTerminal == false ? !state.projects.isEmpty && isReady : canOpenTerminal
    }

    func repeatLastPane() {
        guard canUsePaneShortcuts, canRepeatLastPane else { return }
        let settings = lastSessionSettings
        guard let settings, !settings.isTerminal else {
            splitWithTerminal(nil, projectID: settings?.projectID, profileID: settings?.terminalProfileID)
            return
        }
        guard let project = project(settings.projectID),
              isKnownAgent(settings.agentID, projectID: project.id),
              (state.settings.isAgentEnabled(settings.agentID) || (findAgent(id: settings.agentID, projectID: project.id) as? CustomAgent)?.config.enabled == true) else {
            requestNewSession()
            return
        }
        section = .workspace
        startSession(project: project, name: nextSessionName(for: project), model: settings.model,
                     permissionMode: settings.permissionMode, prompt: nil, agentID: settings.agentID)
    }

    func requestStopSession(_ sessionID: String? = nil) {
        guard canUsePaneShortcuts,
              let id = sessionID ?? focusedSessionID ?? state.expandedSessionID,
              let record = record(id) else { return }
        requestStop(record)
    }

    func requestStop(_ record: SessionRecord) {
        sessionToStopCommand = nil
        if record.isTerminal {
            guard let tmux else {
                stopSession(record.id)
                return
            }
            let id = record.id
            guard pendingStopChecks.insert(id).inserted else { return }
            let tmuxName = record.tmuxName
            Task.detached(priority: .userInitiated) { [weak self] in
                let command = tmux.currentCommand(tmuxName)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.pendingStopChecks.remove(id)
                    guard let current = self.record(id) else { return }
                    guard let command, !Self.isShell(command) else {
                        self.stopSession(id)
                        return
                    }
                    self.sessionToStopCommand = command
                    self.sessionToStop = current
                }
            }
            return
        }
        sessionToStop = record
    }

    @discardableResult
    func startSession(project: Project, name: String, model: String?, permissionMode: String, prompt: String?,
                      agentID: String? = nil, archivesNoTask: Bool? = nil,
                      placement: PanePlacement = PanePlacement()) -> String? {
        let agentID = agentID ?? suggestedAgentID
        let resolvedAgent = findAgent(id: agentID, projectID: project.id)
        guard let resolvedAgent else {
            errorMessage = "Agent “\(agentID)” was not found. Recreate its .toml file or choose another agent."
            return nil
        }
        guard tmux != nil, agentPath(for: agentID, projectID: project.id) != nil else {
            errorMessage = "Install tmux and \(resolvedAgent.displayName) (\(resolvedAgent.executableName)) first."
            return nil
        }
        guard ensureAgentTrusted(agentID: agentID, projectID: project.id, proceed: { [weak self] in
            self?.startSession(project: project, name: name, model: model, permissionMode: permissionMode,
                               prompt: prompt, agentID: agentID, archivesNoTask: archivesNoTask, placement: placement)
        }) else {
            return nil
        }
        state.lastSessionSettings = SessionLaunchSettings(projectID: project.id, agentID: agentID,
                                                          model: model, permissionMode: permissionMode)
        var record = SessionRecord(name: name, projectID: project.id, cwd: project.path, agentID: agentID,
                                   model: model, permissionMode: permissionMode, tabID: selectedTabID)
        record.conversationID = UUID().uuidString.lowercased()
        record.archivesNoTask = archivesNoTask ?? state.settings.archiveNoTaskSessions
        logOffsets[record.id] = 0
        state.sessions.append(record)
        addPane(record.id, placement: placement)
        archiveSession(record, prompt: prompt)
        saveImmediatelyAsync()
        setStatus(SessionStatus(activity: resolvedAgent.supportsHooks ? .starting : .ready), for: record.id)
        launch(self.record(record.id) ?? record, resume: false, prompt: prompt)
        focusedSessionID = record.id
        return record.id
    }

    func relaunch(_ record: SessionRecord, precomputedCanResume: Bool? = nil) {
        var record = record
        if record.isTerminal {
            record.exited = false
            replace(record)
            setStatus(SessionStatus(activity: .idle), for: record.id)
            terminals.discard(record.id)
            terminalEpoch[record.id, default: 0] += 1
            launchTerminal(record)
            return
        }
        let sessionAgent = agent(for: record)
        guard isKnownAgent(record.agentID, projectID: record.projectID),
              agentPath(for: record.agentID, projectID: record.projectID) != nil else {
            errorMessage = "Install \(sessionAgent.displayName) or check the agent configuration."
            return
        }
        guard ensureAgentTrusted(agentID: record.agentID, projectID: record.projectID, proceed: { [weak self] in
            self?.relaunch(record)
        }) else {
            return
        }
        let currentStatus = status(record.id)
        let conversation = record.conversationID ?? currentStatus.claudeSessionID
        let transcriptPath = currentStatus.transcriptPath
        record.exited = false
        replace(record)
        var s = currentStatus
        s.activity = sessionAgent.supportsHooks ? .starting : .ready
        s.since = Date()
        s.pendingToolName = nil
        s.pendingToolSummary = nil
        s.pendingPermissionAt = nil
        s.permissionResolved = false
        setStatus(s, for: record.id)
        cancelCodexPermissionCheck(for: record.id)
        resolvedPermissions.removeValue(forKey: record.id)
        terminals.discard(record.id)
        terminalEpoch[record.id, default: 0] += 1

        if let canResume = precomputedCanResume {
            var launchRecord = self.record(record.id) ?? record
            if !canResume {
                launchRecord.conversationID = UUID().uuidString.lowercased()
                replace(launchRecord)
            }
            launch(launchRecord, resume: canResume, prompt: nil)
            return
        }

        let sessionID = record.id
        let cwd = record.cwd
        launchingSessions.insert(sessionID)
        Task.detached(priority: .userInitiated) { [weak self] in
            let canResume = conversation.map {
                sessionAgent.canResume(conversationID: $0, transcriptPath: transcriptPath, cwd: cwd)
            } ?? false
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard var current = self.record(sessionID) else {
                    self.launchingSessions.remove(sessionID)
                    return
                }
                if !canResume {
                    current.conversationID = UUID().uuidString.lowercased()
                    self.replace(current)
                }
                self.launch(current, resume: canResume, prompt: nil)
            }
        }
    }

    func launch(_ record: SessionRecord, resume: Bool, prompt: String?, killExisting: Bool = false) {
        if record.isTerminal { return launchTerminal(record, killExisting: killExisting) }
        let sessionAgent = agent(for: record)
        guard let tmux, let executable = agentPath(for: record.agentID, projectID: record.projectID),
              let conversationID = record.conversationID else {
            launchingSessions.remove(record.id)
            return
        }
        let addDirs = task(for: record).map { [$0.directory.path] } ?? []
        let effectivePrompt = sessionAgent.effectiveInitialPrompt(prompt)
        let effectiveModel = (record.model?.isEmpty == false) ? record.model : sessionAgent.defaultModelID
        let spec = LaunchSpec(executable: executable, name: record.name, model: effectiveModel,
                              permissionMode: record.permissionMode, settingsFile: AppPaths.claudeSettings.path,
                              conversationID: conversationID, resume: resume, initialPrompt: effectivePrompt,
                              addDirs: addDirs, cwd: record.cwd)
        let hookDriver = hookDriver(for: record)
        var env = sessionAgent.extraEnvironment
        if hookDriver == CodexAgent.id {
            if env["PATH"] == nil { env["PATH"] = codexEnvironment["PATH"] }
            if env["CODEX_HOME"] == nil { env["CODEX_HOME"] = loginEnvironment["CODEX_HOME"] }
        }
        env[ArtelEnv.sessionID] = record.id
        env[ArtelEnv.socket] = AppPaths.socket.path
        env[ArtelEnv.eventsDir] = AppPaths.eventsDir.path
        if env["COLORTERM"] == nil { env["COLORTERM"] = "truecolor" }
        if env["TERM_PROGRAM"] == nil { env["TERM_PROGRAM"] = "Adel" }
        let command = sessionAgent.command(for: spec)
        let supportsHooks = sessionAgent.supportsHooks
        let promptDelivery = sessionAgent.promptDelivery
        let sessionID = record.id
        let tmuxName = record.tmuxName
        let cwd = record.cwd
        let priorTranscriptPath = status(sessionID).transcriptPath

        launchingSessions.insert(sessionID)
        tmuxQueue.async { [weak self] in
            if killExisting { tmux.kill(tmuxName) }
            let result = Result {
                try tmux.newSession(name: tmuxName, cwd: cwd, env: env, command: command,
                                    waitForClient: hookDriver == CodexAgent.id)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.launchingSessions.remove(sessionID)
                let needsReattach = self.pendingReattach.remove(sessionID) != nil
                guard self.record(sessionID) != nil else { return }
                switch result {
                case .success:
                    if !supportsHooks {
                        self.setStatus(SessionStatus(activity: .ready), for: sessionID)
                    } else if hookDriver == CodexAgent.id, (effectivePrompt ?? "").isEmpty {
                        if self.status(sessionID).activity == .starting {
                            self.setStatus(SessionStatus(activity: .ready,
                                                         claudeSessionID: resume ? conversationID : nil,
                                                         transcriptPath: resume ? priorTranscriptPath : nil),
                                           for: sessionID)
                        }
                    }
                    if needsReattach {
                        self.terminals.discard(sessionID)
                        self.terminalEpoch[sessionID, default: 0] += 1
                    }
                    if promptDelivery == .paste, let effectivePrompt, !effectivePrompt.isEmpty, !resume {
                        self.deliverPrompt(effectivePrompt, to: sessionID, waitForReady: supportsHooks)
                    }
                case .failure(let error):
                    var s = self.status(sessionID)
                    s.activity = .error
                    s.message = error.localizedDescription
                    self.setStatus(s, for: sessionID)
                    self.updateBadge()
                }
            }
        }
    }

    private func deliverPrompt(_ prompt: String, to sessionID: String, waitForReady: Bool) {
        Task { [weak self] in
            if waitForReady {
                var waited = 0
                while waited < 100 {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self else { return }
                    if self.status(sessionID).activity == .ready { break }
                    waited += 1
                }
            } else {
                try? await Task.sleep(for: .milliseconds(1500))
            }
            guard let self, let record = self.record(sessionID), let tmux = self.tmux else { return }
            try? await tmux.pasteAsync(prompt, into: record.tmuxName, submit: true)
        }
    }

    func stopSession(_ id: String, saveImmediately: Bool = true) {
        guard let record = record(id) else { return }
        let tmux = self.tmux
        let tmuxName = record.tmuxName
        pendingArchiveTasks.removeValue(forKey: id)?.cancel()
        archiveSession(record, captureTranscript: true, forceModelUpdate: true)
        terminals.discard(id)
        removePane(id, fromTab: record.tabID)
        state.sessions.removeAll { $0.id == id }
        removeStatus(for: id)
        launchingSessions.remove(id)
        pendingReattach.remove(id)
        pendingStopChecks.remove(id)
        cancelCodexPermissionCheck(for: id)
        resolvedPermissions.removeValue(forKey: id)
        handledSocketEvents.removeValue(forKey: id)
        logOffsets.removeValue(forKey: id)
        titledNoTaskSessions.remove(id)
        lastArchivedTranscriptSizes.removeValue(forKey: id)
        terminalSearch.removeValue(forKey: id)
        terminalBellPulse.removeValue(forKey: id)
        contextUsage.removeValue(forKey: id)
        transcriptSizes.removeValue(forKey: id)
        if state.expandedSessionID == id { state.expandedSessionID = nil }
        if focusedSessionID == id { focusFirstVisiblePane() }
        tmuxQueue.async {
            tmux?.kill(tmuxName)
        }
        archiveQueue.async {
            EventLog.remove(sessionID: id)
        }
        if saveImmediately {
            saveImmediatelyAsync()
        } else {
            scheduleSave()
        }
        updateBadge()
    }

    func attachEnded(_ id: String) {
        guard let record = record(id) else { return }
        if launchingSessions.contains(id) {
            pendingReattach.insert(id)
            return
        }
        guard let tmux else {
            handleSessionProcessExited(id)
            return
        }
        let tmuxName = record.tmuxName
        let epoch = terminalEpoch[id, default: 0]
        tmuxQueue.async { [weak self] in
            let alive = tmux.hasSession(tmuxName)
            Task { @MainActor [weak self] in
                guard let self, self.record(id) != nil else { return }
                guard self.terminalEpoch[id, default: 0] == epoch, !self.launchingSessions.contains(id) else { return }
                if alive {
                    self.terminals.discard(id)
                    self.terminalEpoch[id, default: 0] += 1
                } else {
                    self.handleSessionProcessExited(id)
                }
            }
        }
    }

    private func handleSessionProcessExited(_ id: String) {
        guard var record = record(id) else { return }
        if record.isTerminal { return stopSession(id) }
        record.exited = true
        replace(record)
        var s = status(id)
        if s.activity != .exited {
            s.activity = .exited
            s.since = Date()
            s.detail = nil
        }
        setStatus(s, for: id)
        updateBadge()
    }

    func replace(_ record: SessionRecord) {
        guard let i = state.sessions.firstIndex(where: { $0.id == record.id }) else { return }
        state.sessions[i] = record
    }

    func rename(_ id: String, to name: String) {
        guard var r = record(id), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        r.name = name
        replace(r)
    }

    func handle(_ event: HookEvent) {
        guard let record = record(event.artelSessionID), !record.isTerminal else { return }
        var queue = handledSocketEvents[record.id] ?? []
        queue.append(event)
        if queue.count > 256 {
            queue.removeFirst(queue.count - 256)
        }
        handledSocketEvents[record.id] = queue
        if event.name == "PermissionRequest" {
            resolvedPermissions.removeValue(forKey: record.id)
        }
        let deferPermission = usesCodexHooks(record)
        let next = status(record.id).applying(event, deferPermissionRequest: deferPermission)
        apply(next, to: record)
        if deferPermission {
            if next.hasDeferredPermission {
                scheduleCodexPermissionCheck(for: record.id)
            } else if next.activity != .waitingPermission {
                cancelCodexPermissionCheck(for: record.id)
            }
        }
        let isTurnBoundary = ["UserPromptSubmit", "Stop", "StopFailure", "SessionEnd"].contains(event.name)
        let shouldCompact = event.name == "Stop" || event.name == "SessionEnd"
        let currentRecord = self.record(record.id) ?? record
        if isTurnBoundary {
            pendingArchiveTasks.removeValue(forKey: record.id)?.cancel()
            archiveSession(currentRecord,
                           prompt: event.name == "UserPromptSubmit" ? event.prompt : nil,
                           captureTranscript: true,
                           compactLog: shouldCompact)
            refreshContextUsage(for: currentRecord)
        } else {
            scheduleDebouncedArchive(for: record.id)
        }
    }

    private func scheduleDebouncedArchive(for sessionID: String) {
        guard pendingArchiveTasks[sessionID] == nil else { return }
        pendingArchiveTasks[sessionID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            self.pendingArchiveTasks.removeValue(forKey: sessionID)
            guard let record = self.record(sessionID), !record.isTerminal else { return }
            self.archiveSession(record, captureTranscript: false)
        }
    }

    func apply(_ new: SessionStatus, to record: SessionRecord) {
        var record = record
        let old = status(record.id)
        setStatus(new, for: record.id)
        if let conversation = new.claudeSessionID, conversation != record.conversationID {
            record.conversationID = conversation
            replace(record)
        }
        if old.activity != new.activity {
            let notable = new.activity.needsAttention || (new.activity == .idle && old.activity == .working)
            if notable && state.settings.notifications.allows(new.activity) {
                notifier.post(session: record, project: project(record.projectID), status: new,
                              settings: state.settings.notifications)
            }
            updateBadge()
        }
    }

    @ObservationIgnored var logOffsets: [String: UInt64] = [:]
    @ObservationIgnored private var reconcileTimer: Timer?

    private func startReconciling() {
        reconcileTimer?.invalidate()
        reconcileTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileLogs() }
        }
    }

    @ObservationIgnored private var pollTick = 0

    private static func statusDiffers(_ a: SessionStatus, _ b: SessionStatus) -> Bool {
        a.activity != b.activity || a.message != b.message || a.detail != b.detail
            || a.claudeSessionID != b.claudeSessionID || a.transcriptPath != b.transcriptPath
            || a.pendingToolName != b.pendingToolName || a.pendingToolSummary != b.pendingToolSummary
            || a.pendingPermissionAt != b.pendingPermissionAt || a.recentTools != b.recentTools
    }

    private func consumeHandledSocketEvents(_ events: [HookEvent], for sessionID: String) -> [HookEvent] {
        guard var queue = handledSocketEvents[sessionID], !queue.isEmpty else {
            return events
        }
        var firstMissedIndex: Int?
        for (i, event) in events.enumerated() {
            if let idx = queue.firstIndex(of: event) {
                queue.removeSubrange(0...idx)
            } else if firstMissedIndex == nil {
                firstMissedIndex = i
            }
        }
        if queue.isEmpty {
            handledSocketEvents.removeValue(forKey: sessionID)
        } else {
            handledSocketEvents[sessionID] = queue
        }
        guard let firstMissedIndex else { return [] }
        return Array(events[firstMissedIndex...])
    }

    private func reconcileLogs() {
        pollTick += 1
        let gitInterval: TimeInterval = (NSApp?.isActive ?? true) ? 10 : 60
        if Date().timeIntervalSince(lastGitPollAt) >= gitInterval {
            refreshArtelDirty()
        }
        guard !isReconciling else { return }
        isReconciling = true

        let projects = state.projects
        let prevTaskFP = taskFingerprints
        let prevNoTaskFP = noTaskFingerprints
        let prevGlobalAgentsFP = globalAgentsFingerprint
        let prevProjectAgentsFP = projectAgentsFingerprints
        let liveIDs = liveNoTaskSessionIDs
        let runCleanup = pollTick == 1 || pollTick % 900 == 0
        let openedHistoryURL = task(openedTaskID)?.directory.appendingPathComponent(TaskHistory.fileName)
        let prevHistoryModified = openedHistoryModified
        let tmuxRef = tmux
        let sessionsToCheck: [(id: String, tmuxName: String, prevOffset: UInt64, deferPermission: Bool, checkCodexPane: Bool)] = state.sessions
            .filter { !$0.isTerminal }
            .map { record in
                let deferPerm = usesCodexHooks(record)
                let st = status(record.id)
                let checkPane = deferPerm && !record.exited
                    && (st.activity == .waitingPermission || st.hasDeferredPermission)
                return (record.id, record.tmuxName, logOffsets[record.id] ?? 0, deferPerm, checkPane)
            }

        struct LogDelta: Sendable {
            let id: String
            let prevOffset: UInt64
            let nextOffset: UInt64
            let events: [HookEvent]
            let didReset: Bool
        }

        Task.detached(priority: .utility) { [weak self] in
            var tasksOut: [(Project, [String: Date], [ArtelTask])] = []
            var noTasksOut: [(Project, [String: Date], [ArtelTask])] = []
            var agentsChanged = false
            let currentGlobalAgentsFP = CustomAgentStore.fingerprint(in: AppPaths.agentsDir)
            if currentGlobalAgentsFP != prevGlobalAgentsFP { agentsChanged = true }
            var currentProjectAgentsFPs: [UUID: [String: Date]] = [:]
            for p in projects {
                let tfp = TaskStore.fingerprint(p)
                if tfp != prevTaskFP[p.id] {
                    tasksOut.append((p, tfp, TaskStore.load(p)))
                }
                let nfp = NoTaskStore.fingerprint(p, preserving: liveIDs, runCleanup: runCleanup)
                if nfp != prevNoTaskFP[p.id] {
                    noTasksOut.append((p, nfp, NoTaskStore.load(p, preserving: liveIDs)))
                }
                let afp = CustomAgentStore.fingerprint(in: CustomAgentStore.projectAgentsDir(p))
                currentProjectAgentsFPs[p.id] = afp
                if afp != prevProjectAgentsFP[p.id] { agentsChanged = true }
            }
            var loadedCustomAgents: [CustomAgent] = []
            var loadedCustomErrors: [CustomAgentFileError] = []
            if agentsChanged {
                let g = CustomAgentStore.load(from: AppPaths.agentsDir, scope: .global)
                loadedCustomAgents += g.agents
                loadedCustomErrors += g.errors
                for p in projects {
                    let r = CustomAgentStore.load(from: CustomAgentStore.projectAgentsDir(p), scope: .project(p.id))
                    loadedCustomAgents += r.agents
                    loadedCustomErrors += r.errors
                }
            }
            var histMod: Date?
            var histChanged = false
            if let openedHistoryURL {
                let m = (try? FileManager.default.attributesOfItem(atPath: openedHistoryURL.path))?[.modificationDate] as? Date
                if m != prevHistoryModified {
                    histMod = m
                    histChanged = true
                }
            }
            var logsOut: [LogDelta] = []
            var codexPaneOut: [(id: String, visiblePane: String)] = []
            for item in sessionsToCheck {
                let url = AppPaths.eventsFile(sessionID: item.id)
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
                var hasDeferredFromDelta = false
                if size != item.prevOffset {
                    let didReset = size < item.prevOffset
                    let read = EventLog.read(sessionID: item.id, fromOffset: item.prevOffset)
                    if read.nextOffset != item.prevOffset || didReset {
                        logsOut.append(LogDelta(
                            id: item.id,
                            prevOffset: item.prevOffset,
                            nextOffset: read.nextOffset,
                            events: read.events,
                            didReset: didReset
                        ))
                        if item.deferPermission, read.events.contains(where: { $0.name == "PermissionRequest" }) {
                            hasDeferredFromDelta = true
                        }
                    }
                }
                let shouldCapturePane = item.checkCodexPane || hasDeferredFromDelta
                if shouldCapturePane, let pane = tmuxRef?.captureVisiblePane(item.tmuxName) {
                    codexPaneOut.append((item.id, pane))
                }
            }
            let changedTasks = tasksOut
            let changedNoTasks = noTasksOut
            let changedLogs = logsOut
            let codexPaneChecks = codexPaneOut
            let historyChanged = histChanged
            let historyModified = histMod
            let didChangeAgents = agentsChanged
            let newCustomAgents = loadedCustomAgents
            let newCustomErrors = loadedCustomErrors
            let newProjectAgentsFPs = currentProjectAgentsFPs
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isReconciling = false
                for (p, fp, loaded) in changedTasks {
                    self.applyLoadedTasks(loaded, fingerprint: fp, of: p)
                }
                for (p, fp, loaded) in changedNoTasks {
                    self.applyLoadedNoTasks(loaded, fingerprint: fp, of: p)
                }
                if didChangeAgents {
                    self.applyLoadedCustomAgents(newCustomAgents, errors: newCustomErrors,
                                                 globalFingerprint: currentGlobalAgentsFP,
                                                 projectFingerprints: newProjectAgentsFPs)
                }
                if historyChanged, let openedHistoryURL,
                   self.task(self.openedTaskID)?.directory.appendingPathComponent(TaskHistory.fileName) == openedHistoryURL {
                    self.openedHistoryModified = historyModified
                    self.historyVersion += 1
                }
                let capturedPanes = Dictionary(uniqueKeysWithValues: codexPaneChecks.map { ($0.id, $0.visiblePane) })
                for entry in changedLogs {
                    guard (self.logOffsets[entry.id] ?? 0) == entry.prevOffset else { continue }
                    self.logOffsets[entry.id] = entry.nextOffset
                    guard !entry.events.isEmpty, let record = self.record(entry.id) else { continue }
                    let deferPerm = self.usesCodexHooks(record)
                    if entry.didReset {
                        self.handledSocketEvents.removeValue(forKey: entry.id)
                        var replayed = entry.events.reduce(SessionStatus(since: entry.events[0].timestamp)) {
                            $0.applying($1, deferPermissionRequest: deferPerm)
                        }
                        let current = self.status(record.id)
                        if let key = replayed.pendingPermissionKey, self.resolvedPermissions[record.id] == key {
                            replayed = replayed.clearingPendingPermission(
                                nextActivity: current.activity == .ready ? .ready : .working,
                                at: current.since
                            )
                        } else if deferPerm, replayed.hasDeferredPermission,
                                  let pane = capturedPanes[record.id], CodexAgent.hasVisibleApprovalPrompt(in: pane) {
                            replayed = replayed.confirmingPendingPermission(
                                at: current.activity == .waitingPermission ? current.since : Date()
                            )
                        }
                        if current.activity != .exited && Self.statusDiffers(replayed, current) {
                            if replayed.activity == current.activity { replayed.since = current.since }
                            self.apply(replayed, to: record)
                        }
                        continue
                    }

                    let missed = self.consumeHandledSocketEvents(entry.events, for: entry.id)
                    guard !missed.isEmpty else { continue }
                    let current = self.status(record.id)
                    var folded = current
                    for event in missed {
                        if event.name == "PermissionRequest" {
                            self.resolvedPermissions.removeValue(forKey: record.id)
                        }
                        folded = folded.applying(event, deferPermissionRequest: deferPerm)
                    }
                    if let key = folded.pendingPermissionKey, self.resolvedPermissions[record.id] == key {
                        folded = folded.clearingPendingPermission(
                            nextActivity: current.activity == .ready ? .ready : .working,
                            at: current.since
                        )
                    } else if deferPerm, folded.hasDeferredPermission,
                              let pane = capturedPanes[record.id], CodexAgent.hasVisibleApprovalPrompt(in: pane) {
                        folded = folded.confirmingPendingPermission(
                            at: current.activity == .waitingPermission ? current.since : Date()
                        )
                    }
                    if current.activity != .exited && Self.statusDiffers(folded, current) {
                        if folded.activity == current.activity { folded.since = current.since }
                        self.apply(folded, to: record)
                    }
                    let updatedRecord = self.record(record.id) ?? record
                    let hasTurnBoundary = missed.contains {
                        ["UserPromptSubmit", "Stop", "StopFailure", "SessionEnd"].contains($0.name)
                    }
                    let shouldCompact = missed.contains { $0.name == "Stop" || $0.name == "SessionEnd" }
                    if hasTurnBoundary {
                        self.pendingArchiveTasks.removeValue(forKey: record.id)?.cancel()
                        let firstPrompt = missed.first { $0.name == "UserPromptSubmit" }?.prompt
                        self.archiveSession(updatedRecord, prompt: firstPrompt,
                                            captureTranscript: true, compactLog: shouldCompact)
                        self.refreshContextUsage(for: updatedRecord)
                    } else {
                        self.scheduleDebouncedArchive(for: record.id)
                    }
                }
                for check in codexPaneChecks {
                    self.reconcileCodexPermission(sessionID: check.id, visiblePane: check.visiblePane)
                }
            }
        }
    }

    func updateBadge() {
        let n = attentionSessions.count
        NSApp?.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
    }

    func focus(_ id: String, activate: Bool = false, takeKeyboard: Bool = true) {
        guard let record = record(id) else { return }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        section = .workspace
        if let mainWindow, !mainWindow.isKeyWindow { mainWindow.makeKeyAndOrderFront(nil) }
        if let tab = record.tabID ?? state.tabs.first?.id, tab != selectedTabID {
            state.selectedTabID = tab
            state.expandedSessionID = nil
        }
        revealPanelIfNeeded(id)
        if let expanded = state.expandedSessionID, expanded != id { state.expandedSessionID = id }
        focusedSessionID = id
        if takeKeyboard { terminals.focus(id) }
    }

    func focusNextAttention() {
        let list = attentionSessions
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == focusedSessionID } ?? -1
        focus(list[(current + 1) % list.count].id)
    }

    func focus(index: Int) {
        let list = paneIDs(inTab: selectedTabID)
        guard list.indices.contains(index) else { return }
        focus(list[index])
    }

    func toggleExpanded(_ id: String? = nil) {
        guard let id = id ?? focusedSessionID ?? state.expandedSessionID else { return }
        let collapsing = state.expandedSessionID == id
        focus(id, takeKeyboard: false)
        state.expandedSessionID = collapsing ? nil : id
        DispatchQueue.main.async { self.terminals.focus(id) }
    }

    func addTab() {
        let tab = WorkspaceTab(title: "Tab \(state.tabs.count + 1)")
        state.tabs.append(tab)
        selectTab(tab.id)
    }

    func selectTab(_ id: UUID) {
        guard selectedTabID != id else { return }
        state.selectedTabID = id
        state.expandedSessionID = nil
        focusFirstVisiblePane()
    }

    func renameTab(_ id: UUID, to title: String) {
        guard let i = state.tabs.firstIndex(where: { $0.id == id }), !title.isEmpty else { return }
        state.tabs[i].title = title
    }

    func activeSessions(inTab tabID: UUID) -> [SessionRecord] {
        sessions(inTab: tabID).filter { !$0.exited && status($0.id).activity != .exited }
    }

    func requestCloseTab(_ id: UUID) {
        guard state.tabs.count > 1, let tab = state.tabs.first(where: { $0.id == id }) else { return }
        if activeSessions(inTab: id).isEmpty {
            closeTab(id)
        } else {
            tabToClose = tab
        }
    }

    func closeTab(_ id: UUID) {
        guard state.tabs.count > 1, let i = state.tabs.firstIndex(where: { $0.id == id }) else { return }
        for record in sessions(inTab: id) { stopSession(record.id, saveImmediately: false) }
        state.tabs.remove(at: i)
        if state.selectedTabID == id { selectTab(state.tabs[max(0, i - 1)].id) }
        tabToClose = nil
        saveImmediatelyAsync()
    }

    func move(session id: String, toTab tabID: UUID) {
        guard var r = record(id), (r.tabID ?? state.tabs.first?.id) != tabID else { return }
        removePane(id, fromTab: r.tabID)
        r.tabID = tabID
        replace(r)
        addPane(id)
        if focusedSessionID == id { focusFirstVisiblePane() }
        if state.expandedSessionID == id { state.expandedSessionID = nil }
    }

    private static func loadCollapsedProjects() -> Set<UUID> {
        let raw = UserDefaults.standard.string(forKey: ProjectTree.collapsedKey) ?? ""
        return Set(raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    private static func loadCollapsedGroups() -> Set<String> {
        let raw = UserDefaults.standard.string(forKey: ProjectTree.collapsedGroupsKey) ?? ""
        return Set(raw.split(separator: "\n").map(String.init))
    }

    func toggleProjectCollapsed(_ id: UUID) {
        if collapsedProjectIDs.contains(id) {
            collapsedProjectIDs.remove(id)
        } else {
            collapsedProjectIDs.insert(id)
        }
        scheduleSidebarCollapseSave()
    }

    func toggleGroupCollapsed(_ key: String) {
        if collapsedGroupKeys.contains(key) {
            collapsedGroupKeys.remove(key)
        } else {
            collapsedGroupKeys.insert(key)
        }
        scheduleSidebarCollapseSave()
    }

    func expandAllSidebar() {
        guard !collapsedProjectIDs.isEmpty || !collapsedGroupKeys.isEmpty else { return }
        collapsedProjectIDs.removeAll()
        collapsedGroupKeys.removeAll()
        scheduleSidebarCollapseSave()
    }

    func collapseAllSidebar() {
        let all = Set(state.projects.map(\.id))
        guard collapsedProjectIDs != all else { return }
        collapsedProjectIDs = all
        scheduleSidebarCollapseSave()
    }

    private func scheduleSidebarCollapseSave() {
        sidebarCollapseSaveTask?.cancel()
        sidebarCollapseSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveSidebarCollapseNow()
        }
    }

    func saveSidebarCollapseNow() {
        sidebarCollapseSaveTask?.cancel()
        sidebarCollapseSaveTask = nil
        let projectsRaw = collapsedProjectIDs.map(\.uuidString).sorted().joined(separator: ",")
        let groupsRaw = collapsedGroupKeys.sorted().joined(separator: "\n")
        let defaults = UserDefaults.standard
        if defaults.string(forKey: ProjectTree.collapsedKey) != projectsRaw {
            defaults.set(projectsRaw, forKey: ProjectTree.collapsedKey)
        }
        if defaults.string(forKey: ProjectTree.collapsedGroupsKey) != groupsRaw {
            defaults.set(groupsRaw, forKey: ProjectTree.collapsedGroupsKey)
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveImmediatelyAsync()
        }
    }

    func saveImmediatelyAsync() {
        saveTask?.cancel()
        saveTask = nil
        let snapshot = state
        let saveID = latestStateSaveID.withLock { id -> UInt64 in
            id &+= 1
            return id
        }
        let lock = latestStateSaveID
        stateSaveQueue.async { [weak self] in
            guard lock.withLock({ $0 }) == saveID else { return }
            do {
                try snapshot.save()
            } catch {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "Couldn't save state: \(error.localizedDescription)"
                }
            }
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        let snapshot = state
        _ = latestStateSaveID.withLock { id -> UInt64 in
            id &+= 1
            return id
        }
        var saveError: Error?
        stateSaveQueue.sync {
            do { try snapshot.save() } catch { saveError = error }
        }
        if let saveError {
            errorMessage = "Couldn't save state: \(saveError.localizedDescription)"
        }
    }

    func shutdown() {
        reconcileTimer?.invalidate()
        reconcileTimer = nil
        usage.stop()
        flushTaskSaves()
        saveSidebarCollapseNow()
        saveTask?.cancel()
        customAgentVersionTask?.cancel()
        customAgentVersionTask = nil
        for task in codexPermissionChecks.values { task.cancel() }
        codexPermissionChecks.removeAll()
        for task in pendingArchiveTasks.values { task.cancel() }
        pendingArchiveTasks.removeAll()
        for record in state.sessions where record.taskID == nil && !record.isTerminal && record.archivesNoTask {
            let transcriptPath = status(record.id).transcriptPath
            let currentSize = transcriptPath.flatMap {
                (try? FileManager.default.attributesOfItem(atPath: $0))?[.size] as? UInt64
            }
            let captureTranscript = currentSize != nil && currentSize != lastArchivedTranscriptSizes[record.id]
            archiveSession(record, captureTranscript: captureTranscript, synchronous: true, forceModelUpdate: true)
        }
        saveNow()
        hookServer?.stop()
    }
}
