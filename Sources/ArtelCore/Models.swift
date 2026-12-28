import Foundation

public struct Project: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String
    public var colorIndex: Int
    public var permissionMode: String
    public var defaultModel: String?
    public static let defaultTaskPrefix = "ADEL"
    public var taskPrefix: String
    public var baseBranch: String?
    public var storeArtelInGit: Bool
    public var editorPath: String?
    public var docsFolder: String?
    public var icon: String?

    public init(id: UUID = UUID(), name: String, path: String, colorIndex: Int = 0,
                permissionMode: String = "auto", defaultModel: String? = nil, taskPrefix: String = Project.defaultTaskPrefix,
                baseBranch: String? = nil, storeArtelInGit: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.colorIndex = colorIndex
        self.permissionMode = permissionMode
        self.defaultModel = defaultModel
        self.taskPrefix = taskPrefix
        self.baseBranch = baseBranch
        self.storeArtelInGit = storeArtelInGit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        permissionMode = try c.decodeIfPresent(String.self, forKey: .permissionMode) ?? "auto"
        defaultModel = try c.decodeIfPresent(String.self, forKey: .defaultModel)
        taskPrefix = try c.decodeIfPresent(String.self, forKey: .taskPrefix) ?? "ARTEL"
        baseBranch = try c.decodeIfPresent(String.self, forKey: .baseBranch)
        storeArtelInGit = try c.decodeIfPresent(Bool.self, forKey: .storeArtelInGit) ?? true
        editorPath = try c.decodeIfPresent(String.self, forKey: .editorPath)
        docsFolder = try c.decodeIfPresent(String.self, forKey: .docsFolder)
        icon = Self.normalizedIcon(try c.decodeIfPresent(String.self, forKey: .icon))
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    public func defaultModel(for agentID: String) -> String? {
        guard let defaultModel else { return nil }
        let owners = CodingAgents.all.filter { agent in agent.models.contains { $0.id == defaultModel } }
        return owners.isEmpty || owners.contains { $0.agentID == agentID } ? defaultModel : nil
    }

    public static func normalizedIcon(_ text: String?) -> String? {
        guard let first = text?.trimmingCharacters(in: .whitespacesAndNewlines).first else { return nil }
        let scalars = first.unicodeScalars
        let isEmoji = scalars.contains { $0.properties.isEmojiPresentation }
            || (scalars.first?.properties.isEmoji == true && scalars.count > 1)
        return isEmoji ? String(first) : nil
    }
}

public enum SessionKind: String, Codable, Sendable {
    case agent
    case terminal
}

public struct SessionRecord: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var projectID: UUID
    public var cwd: String
    public var agentID: String
    public var model: String?
    public var permissionMode: String
    public var createdAt: Date
    public var tabID: UUID?
    public var kind: SessionKind = .agent
    public var terminalProfileID: String?
    public var awaitsTerminalPrompt: Bool
    public var seatbeltProfile: SeatbeltProfile?
    public var exited: Bool
    public var conversationID: String?
    public var taskID: String?
    public var archivesNoTask: Bool = true

    public init(id: String = SessionRecord.newID(), name: String, projectID: UUID, cwd: String,
                agentID: String = ClaudeCodeAgent.id, model: String?, permissionMode: String,
                createdAt: Date = Date(), tabID: UUID? = nil, kind: SessionKind = .agent,
                exited: Bool = false, conversationID: String? = nil, terminalProfileID: String? = nil) {
        self.id = id
        self.name = name
        self.projectID = projectID
        self.cwd = cwd
        self.agentID = agentID
        self.model = model
        self.permissionMode = permissionMode
        self.createdAt = createdAt
        self.tabID = tabID
        self.kind = kind
        self.terminalProfileID = terminalProfileID
        self.awaitsTerminalPrompt = kind == .terminal && Self.isDefaultTerminalName(name)
        self.exited = exited
        self.conversationID = conversationID
    }

    public var tmuxName: String { Tmux.sessionPrefix + id }
    public var isTerminal: Bool { kind == .terminal }

    private static func isDefaultTerminalName(_ name: String) -> Bool {
        if name == "Terminal" { return true }
        guard name.hasPrefix("Terminal "), let number = Int(name.dropFirst("Terminal ".count)) else { return false }
        return number > 0 && name == "Terminal \(number)"
    }

    public mutating func applyTerminalPrompt(_ prompt: String) -> Bool {
        guard isTerminal, !exited, awaitsTerminalPrompt, taskID == nil,
              let title = NoTaskStore.title(from: prompt) else { return false }
        name = title
        awaitsTerminalPrompt = false
        return true
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        cwd = try c.decode(String.self, forKey: .cwd)
        agentID = try c.decodeIfPresent(String.self, forKey: .agentID) ?? ClaudeCodeAgent.id
        model = try c.decodeIfPresent(String.self, forKey: .model)
        permissionMode = try c.decodeIfPresent(String.self, forKey: .permissionMode) ?? "auto"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        tabID = try c.decodeIfPresent(UUID.self, forKey: .tabID)
        kind = try c.decodeIfPresent(SessionKind.self, forKey: .kind) ?? .agent
        terminalProfileID = try c.decodeIfPresent(String.self, forKey: .terminalProfileID)
        awaitsTerminalPrompt = try c.decodeIfPresent(Bool.self, forKey: .awaitsTerminalPrompt)
            ?? (kind == .terminal && Self.isDefaultTerminalName(name))
        seatbeltProfile = try? c.decode(SeatbeltProfile.self, forKey: .seatbeltProfile)
        exited = try c.decodeIfPresent(Bool.self, forKey: .exited) ?? false
        conversationID = try c.decodeIfPresent(String.self, forKey: .conversationID)
        taskID = try c.decodeIfPresent(String.self, forKey: .taskID)
        archivesNoTask = try c.decodeIfPresent(Bool.self, forKey: .archivesNoTask) ?? true
    }

    public static func newID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }
}

public struct WorkspaceTab: Codable, Identifiable, Equatable, Hashable, Sendable {
    static let legacyDefaultTitle = "\u{0421}\u{0435}\u{0441}\u{0441}\u{0438}\u{0438}"

    public var id: UUID
    public var title: String
    public var layout: PaneLayout?
    public var terminalPanel: TerminalPanel?

    public init(id: UUID = UUID(), title: String, layout: PaneLayout? = nil) {
        self.id = id
        self.title = title
        self.layout = layout
    }
}

public struct NotificationSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var waitingInput = true
    public var waitingPermission = true
    public var finished = true
    public var error = true
    public var whenActive = false
    public var sound = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        waitingInput = try c.decodeIfPresent(Bool.self, forKey: .waitingInput) ?? d.waitingInput
        waitingPermission = try c.decodeIfPresent(Bool.self, forKey: .waitingPermission) ?? d.waitingPermission
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? d.finished
        error = try c.decodeIfPresent(Bool.self, forKey: .error) ?? d.error
        whenActive = try c.decodeIfPresent(Bool.self, forKey: .whenActive) ?? d.whenActive
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? d.sound
    }

    public func allows(_ activity: SessionActivity) -> Bool {
        guard enabled else { return false }
        switch activity {
        case .waitingInput: return waitingInput
        case .waitingPermission: return waitingPermission
        case .idle: return finished
        case .error: return error
        default: return false
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var claudePath: String?
    public var kimiPath: String?
    public var codexPath: String?
    public var agyPath: String?
    public var geminiPath: String?
    public var tmuxPath: String?
    public var preferBundledTmux = false
    public var defaultAgentID: String?
    public var disabledAgents: Set<String> = []
    public var defaultModels: [String: String] = [:]
    public var notifications = NotificationSettings()
    public var archiveNoTaskSessions = true
    public var limits = LimitSettings()
    public var network = AgentNetwork()
    public var fonts = FontSettings()
    public var terminalProfiles = TerminalProfiles()
    public var ghosttyUseUserConfig = false
    public var agentThemeName: String?
    public var terminalCopyOnSelect = false
    public var terminalDimInactivePanes = true
    public var terminalVisualBell = true
    public var taskTemplate: String?
    public var promptFrame: String?
    public var trustedProjectAgents: Set<String> = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        claudePath = try c.decodeIfPresent(String.self, forKey: .claudePath)
        kimiPath = try c.decodeIfPresent(String.self, forKey: .kimiPath)
        codexPath = try c.decodeIfPresent(String.self, forKey: .codexPath)
        agyPath = try c.decodeIfPresent(String.self, forKey: .agyPath)
        geminiPath = try c.decodeIfPresent(String.self, forKey: .geminiPath)
        tmuxPath = try c.decodeIfPresent(String.self, forKey: .tmuxPath)
        preferBundledTmux = try c.decodeIfPresent(Bool.self, forKey: .preferBundledTmux) ?? false
        defaultAgentID = try c.decodeIfPresent(String.self, forKey: .defaultAgentID)
        disabledAgents = try c.decodeIfPresent(Set<String>.self, forKey: .disabledAgents) ?? []
        defaultModels = try c.decodeIfPresent([String: String].self, forKey: .defaultModels) ?? [:]
        notifications = try c.decodeIfPresent(NotificationSettings.self, forKey: .notifications) ?? NotificationSettings()
        archiveNoTaskSessions = try c.decodeIfPresent(Bool.self, forKey: .archiveNoTaskSessions) ?? true
        limits = try c.decodeIfPresent(LimitSettings.self, forKey: .limits) ?? LimitSettings()
        network = (try? c.decode(AgentNetwork.self, forKey: .network)) ?? AgentNetwork()
        fonts = try c.decodeIfPresent(FontSettings.self, forKey: .fonts) ?? FontSettings()
        terminalProfiles = try c.decodeIfPresent(TerminalProfiles.self, forKey: .terminalProfiles) ?? TerminalProfiles()
        ghosttyUseUserConfig = try c.decodeIfPresent(Bool.self, forKey: .ghosttyUseUserConfig) ?? false
        agentThemeName = try c.decodeIfPresent(String.self, forKey: .agentThemeName)
        terminalCopyOnSelect = try c.decodeIfPresent(Bool.self, forKey: .terminalCopyOnSelect) ?? false
        terminalDimInactivePanes = try c.decodeIfPresent(Bool.self, forKey: .terminalDimInactivePanes) ?? true
        terminalVisualBell = try c.decodeIfPresent(Bool.self, forKey: .terminalVisualBell) ?? true
        taskTemplate = try c.decodeIfPresent(String.self, forKey: .taskTemplate)
        promptFrame = try c.decodeIfPresent(String.self, forKey: .promptFrame)
        trustedProjectAgents = try c.decodeIfPresent(Set<String>.self, forKey: .trustedProjectAgents) ?? []
        if let frame = promptFrame, PromptTemplate.isObsolete(frame) { promptFrame = nil }
        if defaultModels.isEmpty, let legacy = try c.decodeIfPresent(String.self, forKey: .defaultModel) {
            defaultModels[ClaudeCodeAgent.id] = legacy
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(claudePath, forKey: .claudePath)
        try c.encodeIfPresent(kimiPath, forKey: .kimiPath)
        try c.encodeIfPresent(codexPath, forKey: .codexPath)
        try c.encodeIfPresent(agyPath, forKey: .agyPath)
        try c.encodeIfPresent(geminiPath, forKey: .geminiPath)
        try c.encodeIfPresent(tmuxPath, forKey: .tmuxPath)
        try c.encode(preferBundledTmux, forKey: .preferBundledTmux)
        try c.encodeIfPresent(defaultAgentID, forKey: .defaultAgentID)
        try c.encode(disabledAgents, forKey: .disabledAgents)
        try c.encode(defaultModels, forKey: .defaultModels)
        try c.encode(notifications, forKey: .notifications)
        try c.encode(archiveNoTaskSessions, forKey: .archiveNoTaskSessions)
        try c.encode(limits, forKey: .limits)
        try c.encode(network, forKey: .network)
        try c.encode(fonts, forKey: .fonts)
        try c.encode(terminalProfiles, forKey: .terminalProfiles)
        try c.encode(ghosttyUseUserConfig, forKey: .ghosttyUseUserConfig)
        try c.encodeIfPresent(agentThemeName, forKey: .agentThemeName)
        try c.encode(terminalCopyOnSelect, forKey: .terminalCopyOnSelect)
        try c.encode(terminalDimInactivePanes, forKey: .terminalDimInactivePanes)
        try c.encode(terminalVisualBell, forKey: .terminalVisualBell)
        try c.encodeIfPresent(taskTemplate, forKey: .taskTemplate)
        try c.encodeIfPresent(promptFrame, forKey: .promptFrame)
        try c.encode(trustedProjectAgents, forKey: .trustedProjectAgents)
    }

    enum CodingKeys: String, CodingKey {
        case claudePath, kimiPath, codexPath, agyPath, geminiPath, tmuxPath, preferBundledTmux, defaultAgentID, disabledAgents, defaultModels
        case notifications, archiveNoTaskSessions, limits, network, fonts, terminalProfiles, ghosttyUseUserConfig, agentThemeName
        case terminalCopyOnSelect, terminalDimInactivePanes, terminalVisualBell
        case taskTemplate, promptFrame, trustedProjectAgents
        case defaultModel
    }

    public func isAgentEnabled(_ agentID: String) -> Bool {
        enabledAgentIDs.contains(agentID)
    }

    public var enabledAgentIDs: [String] {
        let ids = CodingAgents.all.map(\.agentID).filter { !disabledAgents.contains($0) }
        return ids.isEmpty ? [ClaudeCodeAgent.id] : ids
    }

    public var effectiveDefaultAgentID: String {
        let chosen = defaultAgentID ?? ClaudeCodeAgent.id
        return enabledAgentIDs.contains(chosen) ? chosen : enabledAgentIDs[0]
    }

    public mutating func setAgentEnabled(_ agentID: String, _ enabled: Bool) {
        if enabled {
            disabledAgents.remove(agentID)
        } else if enabledAgentIDs.contains(where: { $0 != agentID }) {
            disabledAgents.insert(agentID)
        }
    }

    public func defaultModel(for agentID: String?) -> String? {
        defaultModels[agentID ?? ClaudeCodeAgent.id]
    }
}

public struct FontChoice: Codable, Equatable, Sendable {
    public static let sizeRange: ClosedRange<Double> = 8...32

    public var family: String?
    public var size: Double

    public init(family: String? = nil, size: Double) {
        self.family = family
        self.size = size
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        family = try c.decodeIfPresent(String.self, forKey: .family)
        let size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 13
        self.size = min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
    }

    enum CodingKeys: String, CodingKey { case family, size }
}

public struct FontSettings: Codable, Equatable, Sendable {
    public static let defaults = FontSettings()

    public var terminal = FontChoice(size: 12)
    public var editor = FontChoice(size: 13)
    public var preview = FontChoice(size: 13)
    public var code = FontChoice(size: 12)

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FontSettings.defaults
        terminal = try c.decodeIfPresent(FontChoice.self, forKey: .terminal) ?? d.terminal
        editor = try c.decodeIfPresent(FontChoice.self, forKey: .editor) ?? d.editor
        preview = try c.decodeIfPresent(FontChoice.self, forKey: .preview) ?? d.preview
        code = try c.decodeIfPresent(FontChoice.self, forKey: .code) ?? d.code
    }

    enum CodingKeys: String, CodingKey { case terminal, editor, preview, code }
}

public struct LimitSettings: Codable, Equatable, Sendable {
    public static let agentIDs = [ClaudeCodeAgent.id, KimiCodeAgent.id, CodexAgent.id, AntigravityAgent.id]
    public static let defaultVisibleAgents = Set(agentIDs)

    public var enabled = true
    public var intervalMinutes = 1
    public var alerts = true
    public var thresholdRemaining = 15
    public var visibleAgents = defaultVisibleAgents
    private var knownAgents = defaultVisibleAgents

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 1
        alerts = try c.decodeIfPresent(Bool.self, forKey: .alerts) ?? true
        thresholdRemaining = try c.decodeIfPresent(Int.self, forKey: .thresholdRemaining) ?? 15
        if let visible = try c.decodeIfPresent(Set<String>.self, forKey: .visibleAgents) {
            let known = try c.decodeIfPresent(Set<String>.self, forKey: .knownAgents) ?? [ClaudeCodeAgent.id, KimiCodeAgent.id]
            visibleAgents = visible.union(Self.defaultVisibleAgents.subtracting(known))
        }
    }

    public func shows(_ agentID: String) -> Bool {
        visibleAgents.contains(agentID)
    }

    public mutating func setVisible(_ agentID: String, _ visible: Bool) {
        if visible {
            visibleAgents.insert(agentID)
        } else {
            visibleAgents.remove(agentID)
        }
    }
}

public struct SessionLaunchSettings: Codable, Equatable, Sendable {
    public var projectID: UUID
    public var agentID: String
    public var model: String?
    public var permissionMode: String
    public var kind: SessionKind
    public var terminalProfileID: String?

    public init(projectID: UUID, agentID: String, model: String?, permissionMode: String,
                kind: SessionKind = .agent, terminalProfileID: String? = nil) {
        self.projectID = projectID
        self.agentID = agentID
        self.model = model
        self.permissionMode = permissionMode
        self.kind = kind
        self.terminalProfileID = terminalProfileID
    }

    public init(_ record: SessionRecord) {
        self.init(projectID: record.projectID, agentID: record.agentID,
                  model: record.model, permissionMode: record.permissionMode, kind: record.kind,
                  terminalProfileID: record.terminalProfileID)
    }

    public static func terminal(projectID: UUID, profileID: String? = nil) -> SessionLaunchSettings {
        SessionLaunchSettings(projectID: projectID, agentID: ClaudeCodeAgent.id, model: nil, permissionMode: "",
                              kind: .terminal, terminalProfileID: profileID)
    }

    public var isTerminal: Bool { kind == .terminal }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        agentID = try c.decode(String.self, forKey: .agentID)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        permissionMode = try c.decode(String.self, forKey: .permissionMode)
        kind = try c.decodeIfPresent(SessionKind.self, forKey: .kind) ?? .agent
        terminalProfileID = try c.decodeIfPresent(String.self, forKey: .terminalProfileID)
    }
}

public struct TaskRuntimeState: Codable, Equatable, Sendable {
    public var branch: String?
    public var worktree: String?
    public var sessions: [String]

    public init(branch: String? = nil, worktree: String? = nil, sessions: [String] = []) {
        self.branch = branch
        self.worktree = worktree
        self.sessions = sessions
    }

    public var isEmpty: Bool {
        branch == nil && worktree == nil && sessions.isEmpty
    }
}

public struct AppState: Codable, Equatable, Sendable {
    public var projects: [Project] = []
    public var sessions: [SessionRecord] = []
    public var tabs: [WorkspaceTab] = [WorkspaceTab(title: "Sessions")]
    public var selectedTabID: UUID?
    public var expandedSessionID: String?
    public var lastSessionSettings: SessionLaunchSettings?
    public var taskRuntime: [String: TaskRuntimeState] = [:]
    public var settings = AppSettings()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
        sessions = try c.decodeIfPresent([SessionRecord].self, forKey: .sessions) ?? []
        tabs = try c.decodeIfPresent([WorkspaceTab].self, forKey: .tabs) ?? [WorkspaceTab(title: "Sessions")]
        if tabs.isEmpty { tabs = [WorkspaceTab(title: "Sessions")] }
        for i in tabs.indices where tabs[i].title == WorkspaceTab.legacyDefaultTitle { tabs[i].title = "Sessions" }
        selectedTabID = try c.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        expandedSessionID = try c.decodeIfPresent(String.self, forKey: .expandedSessionID)
        lastSessionSettings = try c.decodeIfPresent(SessionLaunchSettings.self, forKey: .lastSessionSettings)
        taskRuntime = try c.decodeIfPresent([String: TaskRuntimeState].self, forKey: .taskRuntime) ?? [:]
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
    }

    public static func load(from url: URL = AppPaths.stateFile) -> AppState {
        guard let data = try? Data(contentsOf: url) else { return AppState() }
        do {
            return try JSONDecoder.artel.decode(AppState.self, from: data)
        } catch {
            let backup = url.deletingPathExtension()
                .appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            return AppState()
        }
    }

    public func save(to url: URL = AppPaths.stateFile) throws {
        let enc = JSONEncoder.artel
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}
