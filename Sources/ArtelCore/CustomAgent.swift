import CryptoKit
import Foundation

public enum CustomAgentScope: Equatable, Hashable, Sendable {
    case global
    case project(UUID)

    public var isGlobal: Bool {
        if case .global = self { return true }
        return false
    }

    public var projectID: UUID? {
        if case .project(let id) = self { return id }
        return nil
    }
}

public enum CustomPromptMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case auto
    case argv
    case paste

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .argv: "CLI Argument"
        case .paste: "Paste into Terminal"
        }
    }
}

public enum CustomHooksMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case inherit
    case none
    case claude
    case kimi
    case codex

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inherit: "Inherit"
        case .none: "None"
        case .claude: "Claude"
        case .kimi: "Kimi"
        case .codex: "Codex"
        }
    }
}

public struct CustomAgentValidationError: LocalizedError, Equatable, Sendable {
    public let issues: [String]

    public init(issues: [String]) {
        self.issues = issues
    }

    public var errorDescription: String? {
        issues.joined(separator: "; ")
    }
}

public struct CustomAgentConfig: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public var icon: String?
    public var enabled: Bool
    public var extends: String?
    public var executable: String?
    public var models: [String]
    public var defaultModel: String?
    public var permissionModes: [String]
    public var defaultPermissionMode: String?
    public var args: [String]
    public var resumeArgs: [String]
    public var extraArgs: [String]
    public var systemPrompt: String?
    public var promptMode: CustomPromptMode
    public var hooks: CustomHooksMode
    public var env: [String: String]

    public init(
        id: String,
        name: String,
        description: String? = nil,
        icon: String? = nil,
        enabled: Bool = true,
        extends: String? = nil,
        executable: String? = nil,
        models: [String] = [],
        defaultModel: String? = nil,
        permissionModes: [String] = [],
        defaultPermissionMode: String? = nil,
        args: [String] = [],
        resumeArgs: [String] = [],
        extraArgs: [String] = [],
        systemPrompt: String? = nil,
        promptMode: CustomPromptMode = .auto,
        hooks: CustomHooksMode = .inherit,
        env: [String: String] = [:]
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.icon = icon
        self.enabled = enabled
        self.extends = extends
        self.executable = executable
        self.models = models
        self.defaultModel = defaultModel
        self.permissionModes = permissionModes
        self.defaultPermissionMode = defaultPermissionMode
        self.args = args
        self.resumeArgs = resumeArgs
        self.extraArgs = extraArgs
        self.systemPrompt = systemPrompt
        self.promptMode = promptMode
        self.hooks = hooks
        self.env = env
    }

    public func validate() -> [String] {
        var issues: [String] = []
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty {
            issues.append("Agent id is required")
        } else {
            let validChars = trimmedID.unicodeScalars.allSatisfy { scalar in
                (scalar >= "a" && scalar <= "z")
                    || (scalar >= "0" && scalar <= "9")
                    || scalar == "_" || scalar == "-"
            }
            let startsValid = trimmedID.unicodeScalars.first.map {
                ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9")
            } ?? false
            if !validChars || !startsValid {
                issues.append("Agent id must use lowercase letters, digits, '-' or '_' and start with a letter or digit")
            }
            let standalone = CodingAgents.legacyStandaloneIDs.contains(trimmedID) && normalizedOptional(extends) == nil
            if CodingAgents.builtInIDs.contains(trimmedID) && !standalone {
                issues.append("Agent id '\(trimmedID)' is reserved for a built-in agent")
            }
        }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("Agent name is required")
        }
        if let ext = normalizedOptional(extends) {
            if !CodingAgents.builtInIDs.contains(ext) {
                issues.append("Unknown base agent '\(ext)' (expected claude, kimi, codex, agy, or gemini)")
            }
        } else if normalizedOptional(executable) == nil {
            issues.append("Specify either 'extends' or 'executable'")
        }
        return issues
    }

    public static func parse(toml text: String, fallbackID: String? = nil) throws -> CustomAgentConfig {
        let root = try Toml.parse(text)
        let id = root["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? fallbackID?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        let name = root["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let description = normalizedOptional(root["description"]?.stringValue)
        let icon = normalizedOptional(root["icon"]?.stringValue)
        let enabled = root["enabled"]?.boolValue ?? true
        let extends = normalizedOptional(root["extends"]?.stringValue)
        let executable = normalizedOptional(root["executable"]?.stringValue)
        let models = (root["models"]?.stringArrayValue ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let defaultModel = normalizedOptional(root["default_model"]?.stringValue)
        let permissionModes = (root["permission_modes"]?.stringArrayValue ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let defaultPermissionMode = normalizedOptional(root["permission_mode"]?.stringValue)
        let args = root["args"]?.stringArrayValue ?? []
        let resumeArgs = root["resume_args"]?.stringArrayValue ?? []
        let extraArgs = root["extra_args"]?.stringArrayValue ?? []
        let systemPrompt = normalizedMultiline(root["system_prompt"]?.stringValue)

        let promptMode: CustomPromptMode
        if let raw = root["prompt_mode"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            guard let parsed = CustomPromptMode(rawValue: raw) else {
                throw TomlError(line: 1, message: "Invalid prompt_mode '\(raw)' (expected auto, argv, or paste)")
            }
            promptMode = parsed
        } else {
            promptMode = .auto
        }

        let hooks: CustomHooksMode
        if let raw = root["hooks"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            guard let parsed = CustomHooksMode(rawValue: raw) else {
                throw TomlError(line: 1, message: "Invalid hooks '\(raw)' (expected inherit, none, claude, kimi, or codex)")
            }
            hooks = parsed
        } else {
            hooks = .inherit
        }

        var env: [String: String] = [:]
        if let table = root["env"]?.tableValue {
            for (k, v) in table {
                switch v {
                case .string(let s): env[k] = s
                case .int(let i): env[k] = String(i)
                case .bool(let b): env[k] = b ? "true" : "false"
                default: throw TomlError(line: 1, message: "Environment variable '\(k)' must be a string, int, or bool")
                }
            }
        }

        let config = CustomAgentConfig(
            id: id,
            name: name,
            description: description,
            icon: icon,
            enabled: enabled,
            extends: extends,
            executable: executable,
            models: models,
            defaultModel: defaultModel,
            permissionModes: permissionModes,
            defaultPermissionMode: defaultPermissionMode,
            args: args,
            resumeArgs: resumeArgs,
            extraArgs: extraArgs,
            systemPrompt: systemPrompt,
            promptMode: promptMode,
            hooks: hooks,
            env: env
        )
        let issues = config.validate()
        if !issues.isEmpty {
            throw CustomAgentValidationError(issues: issues)
        }
        return config
    }

    public func toToml() -> String {
        var lines: [String] = []
        lines.append("id = \(Toml.quoteString(id))")
        lines.append("name = \(Toml.quoteString(name))")
        if let description = normalizedOptional(description) {
            lines.append("description = \(Toml.quoteString(description))")
        }
        if let icon = normalizedOptional(icon) {
            lines.append("icon = \(Toml.quoteString(icon))")
        }
        lines.append("enabled = \(enabled ? "true" : "false")")
        lines.append("")

        if let extends = normalizedOptional(extends) {
            lines.append("extends = \(Toml.quoteString(extends))")
        }
        if let executable = normalizedOptional(executable) {
            lines.append("executable = \(Toml.quoteString(executable))")
        }
        if !models.isEmpty {
            lines.append("models = \(Toml.stringArray(models))")
        }
        if let defaultModel = normalizedOptional(defaultModel) {
            lines.append("default_model = \(Toml.quoteString(defaultModel))")
        }
        if !permissionModes.isEmpty {
            lines.append("permission_modes = \(Toml.stringArray(permissionModes))")
        }
        if let defaultPermissionMode = normalizedOptional(defaultPermissionMode) {
            lines.append("permission_mode = \(Toml.quoteString(defaultPermissionMode))")
        }
        if !args.isEmpty {
            lines.append("args = \(Toml.stringArray(args))")
        }
        if !resumeArgs.isEmpty {
            lines.append("resume_args = \(Toml.stringArray(resumeArgs))")
        }
        if !extraArgs.isEmpty {
            lines.append("extra_args = \(Toml.stringArray(extraArgs))")
        }
        if promptMode != .auto {
            lines.append("prompt_mode = \(Toml.quoteString(promptMode.rawValue))")
        }
        if hooks != .inherit {
            lines.append("hooks = \(Toml.quoteString(hooks.rawValue))")
        }
        if let systemPrompt = normalizedMultiline(systemPrompt) {
            lines.append("")
            lines.append("system_prompt = \(Toml.multilineString(systemPrompt))")
        }
        if !env.isEmpty {
            lines.append("")
            lines.append("[env]")
            for key in env.keys.sorted() {
                lines.append("\(Toml.formatKey(key)) = \(Toml.quoteString(env[key] ?? ""))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func normalizedOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func normalizedMultiline(_ value: String?) -> String? {
        guard let value else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    private func normalizedOptional(_ value: String?) -> String? {
        Self.normalizedOptional(value)
    }

    private func normalizedMultiline(_ value: String?) -> String? {
        Self.normalizedMultiline(value)
    }
}

public struct CustomAgent: CodingAgent, Identifiable, Equatable, Hashable, Sendable {
    public static let id = "custom"

    public var config: CustomAgentConfig
    public var scope: CustomAgentScope
    public var fileURL: URL

    public init(config: CustomAgentConfig, scope: CustomAgentScope, fileURL: URL) {
        self.config = config
        self.scope = scope
        self.fileURL = fileURL
    }

    public var id: String { config.id }
    public var agentID: String { config.id }
    public var baseAgentID: String? {
        guard let ext = config.extends?.trimmingCharacters(in: .whitespacesAndNewlines), !ext.isEmpty else { return nil }
        return ext
    }
    public var displayName: String { config.name }
    public var isCustom: Bool { true }
    public var iconSymbol: String? { config.icon }
    public var extraEnvironment: [String: String] { config.env }
    public var defaultModelID: String? { config.defaultModel }
    public var defaultPermissionMode: String? { config.defaultPermissionMode }

    private var baseAgent: (any CodingAgent)? {
        baseAgentID.map { CodingAgents.agent(forID: $0) }
    }

    public var executableName: String {
        if let exe = config.executable?.trimmingCharacters(in: .whitespacesAndNewlines), !exe.isEmpty {
            return exe
        }
        return baseAgent?.executableName ?? config.id
    }

    public var models: [AgentModel] {
        if !config.models.isEmpty {
            return [AgentModel(id: nil, title: "Default")] + config.models.map { AgentModel(id: $0, title: $0) }
        }
        return baseAgent?.models ?? [AgentModel(id: nil, title: "Default")]
    }

    public var permissionModes: [String] {
        if !config.permissionModes.isEmpty { return config.permissionModes }
        return baseAgent?.permissionModes ?? ["auto"]
    }

    public var effectiveHookDriver: String? {
        switch config.hooks {
        case .inherit: return baseAgent?.supportsHooks == true ? baseAgentID : nil
        case .none: return nil
        case .claude: return ClaudeCodeAgent.id
        case .kimi: return KimiCodeAgent.id
        case .codex: return CodexAgent.id
        }
    }

    public var supportsHooks: Bool {
        effectiveHookDriver != nil
    }

    public var promptDelivery: PromptDelivery {
        switch config.promptMode {
        case .auto: return baseAgent?.promptDelivery ?? .argv
        case .argv: return .argv
        case .paste: return .paste
        }
    }

    public func effectiveInitialPrompt(_ prompt: String?) -> String? {
        let trimmedPrompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrompt = !(trimmedPrompt ?? "").isEmpty

        if baseAgentID == ClaudeCodeAgent.id {
            return prompt
        }
        if baseAgentID == nil && config.args.contains(where: { $0.contains("{{system_prompt}}") }) {
            return prompt
        }
        guard let sp = config.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !sp.isEmpty else {
            return prompt
        }
        if hasPrompt, let trimmedPrompt {
            return sp + "\n\n" + trimmedPrompt
        }
        return sp
    }

    public func command(for spec: LaunchSpec) -> [String] {
        var effectiveSpec = spec
        if effectiveSpec.model == nil || effectiveSpec.model == "" {
            effectiveSpec.model = config.defaultModel
        }
        if let base = baseAgent {
            return profileCommand(base: base, spec: effectiveSpec)
        }
        return standaloneCommand(spec: effectiveSpec)
    }

    private func profileCommand(base: any CodingAgent, spec: LaunchSpec) -> [String] {
        var launch = spec
        if promptDelivery == .paste { launch.initialPrompt = nil }
        var cmd = base.command(for: launch)
        var injected: [String] = []
        if base.agentID == ClaudeCodeAgent.id,
           let sp = config.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !sp.isEmpty {
            injected += ["--append-system-prompt", sp]
        }
        injected += config.extraArgs
        guard !injected.isEmpty else { return cmd }

        let insertMarkers: Set<String>
        switch base.agentID {
        case ClaudeCodeAgent.id:
            insertMarkers = ["--add-dir", "--session-id", "--resume"]
        case KimiCodeAgent.id:
            insertMarkers = ["--add-dir", "--session"]
        case CodexAgent.id:
            insertMarkers = ["--", "resume"]
        case AntigravityAgent.id, GeminiAgent.id:
            insertMarkers = ["--add-dir", "--include-directories", "--conversation", "--resume"]
        default:
            insertMarkers = []
        }
        if let idx = cmd.firstIndex(where: { insertMarkers.contains($0) || $0.hasPrefix("--prompt-interactive=") }) {
            cmd.insert(contentsOf: injected, at: idx)
        } else {
            cmd.append(contentsOf: injected)
        }
        return cmd
    }

    private func standaloneCommand(spec: LaunchSpec) -> [String] {
        let template = (spec.resume && !config.resumeArgs.isEmpty) ? config.resumeArgs : config.args
        let prompt = spec.resume ? nil : effectiveInitialPrompt(spec.initialPrompt)
        let model = spec.model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let systemPrompt = config.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [String] = [spec.executable]
        var sawPromptPlaceholder = false

        var i = 0
        while i < template.count {
            let token = template[i]
            if token == "{{add_dirs}}" {
                if spec.addDirs.isEmpty {
                    dropPrecedingFlag(in: &result)
                } else if result.count > 1, isStandaloneFlag(result[result.count - 1]) {
                    let flag = result.removeLast()
                    for dir in spec.addDirs {
                        result.append(flag)
                        result.append(dir)
                    }
                } else {
                    result.append(contentsOf: spec.addDirs)
                }
                i += 1
                continue
            }
            if token.contains("{{model}}") && (model == nil || model == "") {
                dropPrecedingFlag(in: &result)
                i += 1
                continue
            }
            if token.contains("{{prompt}}") {
                sawPromptPlaceholder = true
                if prompt == nil || prompt == "" {
                    dropPrecedingFlag(in: &result)
                    i += 1
                    continue
                }
            }
            if token.contains("{{system_prompt}}") && (systemPrompt == nil || systemPrompt == "") {
                dropPrecedingFlag(in: &result)
                i += 1
                continue
            }

            let expanded = token
                .replacingOccurrences(of: "{{model}}", with: model ?? "")
                .replacingOccurrences(of: "{{permission_mode}}", with: spec.permissionMode)
                .replacingOccurrences(of: "{{prompt}}", with: prompt ?? "")
                .replacingOccurrences(of: "{{cwd}}", with: spec.cwd)
                .replacingOccurrences(of: "{{session_id}}", with: spec.conversationID)
                .replacingOccurrences(of: "{{name}}", with: spec.name)
                .replacingOccurrences(of: "{{system_prompt}}", with: systemPrompt ?? "")
            result.append(expanded)
            i += 1
        }

        result.append(contentsOf: config.extraArgs)
        if !spec.resume && !sawPromptPlaceholder && promptDelivery == .argv, let prompt, !prompt.isEmpty {
            result.append(prompt)
        }
        return result
    }

    private func isStandaloneFlag(_ token: String) -> Bool {
        token.hasPrefix("-") && token != "-" && token != "--" && !token.contains("=")
    }

    private func dropPrecedingFlag(in args: inout [String]) {
        if args.count > 1, isStandaloneFlag(args[args.count - 1]) {
            args.removeLast()
        }
    }

    public func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool {
        if let base = baseAgent {
            return base.canResume(conversationID: conversationID, transcriptPath: transcriptPath, cwd: cwd)
        }
        return !config.resumeArgs.isEmpty && !conversationID.isEmpty
    }

    public var requiresTrustConfirmation: Bool {
        guard !scope.isGlobal else { return false }
        if baseAgentID == nil { return true }
        if let exe = config.executable?.trimmingCharacters(in: .whitespacesAndNewlines), !exe.isEmpty { return true }
        if !config.extraArgs.isEmpty || !config.env.isEmpty { return true }
        return false
    }

    public var trustFingerprint: String {
        var parts = [
            fileURL.path,
            executableName,
            config.extends ?? "",
            config.args.joined(separator: "\u{1F}"),
            config.resumeArgs.joined(separator: "\u{1F}"),
            config.extraArgs.joined(separator: "\u{1F}"),
        ]
        for key in config.env.keys.sorted() {
            parts.append("\(key)=\(config.env[key] ?? "")")
        }
        let data = Data(parts.joined(separator: "\u{1E}").utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct CustomAgentFileError: Identifiable, Equatable, Sendable {
    public var id: String { fileURL.path }
    public var fileURL: URL
    public var scope: CustomAgentScope
    public var message: String

    public init(fileURL: URL, scope: CustomAgentScope, message: String) {
        self.fileURL = fileURL
        self.scope = scope
        self.message = message
    }
}

public enum CustomAgentStore {
    public static func projectAgentsDir(_ project: Project) -> URL {
        TaskStore.artelDir(project).appendingPathComponent("agents", isDirectory: true)
    }

    public static func load(from dir: URL, scope: CustomAgentScope) -> (agents: [CustomAgent], errors: [CustomAgentFileError]) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else {
            return ([], [])
        }
        let tomlURLs = urls
            .filter { $0.pathExtension.lowercased() == "toml" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        var agents: [CustomAgent] = []
        var errors: [CustomAgentFileError] = []
        var seenIDs: Set<String> = []

        for url in tomlURLs {
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let fallback = url.deletingPathExtension().lastPathComponent
                let config = try CustomAgentConfig.parse(toml: text, fallbackID: fallback)
                if seenIDs.contains(config.id) {
                    errors.append(CustomAgentFileError(
                        fileURL: url, scope: scope,
                        message: "Duplicate agent id '\(config.id)' in the same directory"
                    ))
                    continue
                }
                seenIDs.insert(config.id)
                agents.append(CustomAgent(config: config, scope: scope, fileURL: url))
            } catch {
                errors.append(CustomAgentFileError(
                    fileURL: url, scope: scope,
                    message: error.localizedDescription
                ))
            }
        }
        return (agents, errors)
    }

    public static func fingerprint(in dir: URL) -> [String: Date] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [:] }
        var out: [String: Date] = [:]
        for name in names where name.lowercased().hasSuffix(".toml") && !name.hasPrefix(".") {
            let path = dir.appendingPathComponent(name).path
            if let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date {
                out[name] = date
            }
        }
        return out
    }

    public static func save(_ config: CustomAgentConfig, to url: URL) throws {
        let issues = config.validate()
        if !issues.isEmpty {
            throw CustomAgentValidationError(issues: issues)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try config.toToml().write(to: url, atomically: true, encoding: .utf8)
    }

    public static func delete(at url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    public static func uniqueFileURL(id: String, in dir: URL) -> URL {
        let fm = FileManager.default
        let base = sanitizedFileStem(id)
        var candidate = dir.appendingPathComponent("\(base).toml")
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-\(n).toml")
            n += 1
        }
        return candidate
    }

    public static func sanitizedFileStem(_ raw: String) -> String {
        let lower = raw.lowercased()
        var out = ""
        for scalar in lower.unicodeScalars {
            if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "-" || scalar == "_" {
                out.append(Character(scalar))
            } else if !out.isEmpty && !out.hasSuffix("-") {
                out.append("-")
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "agent" : out
    }
}

public enum CustomAgentTemplates {
    public struct Template: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let config: CustomAgentConfig
    }

    public static let codeReviewer = CustomAgentConfig(
        id: "code-reviewer",
        name: "Code Reviewer",
        description: "Strict read-only reviewer focused on bugs, races, and edge cases.",
        icon: "magnifyingglass",
        enabled: true,
        extends: ClaudeCodeAgent.id,
        defaultModel: "opus",
        defaultPermissionMode: "plan",
        systemPrompt: "You are a strict code reviewer. Focus on bugs, race conditions, missing edge cases, and regressions. Do not modify files."
    )

    public static let architect = CustomAgentConfig(
        id: "architect",
        name: "Architect",
        description: "Plans architecture, module boundaries, and migrations before coding.",
        icon: "building.columns",
        enabled: true,
        extends: ClaudeCodeAgent.id,
        defaultModel: "opus",
        defaultPermissionMode: "plan",
        systemPrompt: "You are a software architect. Analyze trade-offs, module boundaries, and failure modes, then propose a minimal, actionable plan."
    )

    public static let codexFixer = CustomAgentConfig(
        id: "codex-fixer",
        name: "Codex Fixer",
        description: "Focused bug-fixing agent running on Codex CLI.",
        icon: "wrench.and.screwdriver",
        enabled: true,
        extends: CodexAgent.id,
        defaultPermissionMode: "workspace-write",
        systemPrompt: "Find the root cause, apply the smallest clean fix, and run the relevant tests."
    )

    public static let customCLI = CustomAgentConfig(
        id: "gemini-custom",
        name: "Custom Gemini CLI",
        description: "Standalone terminal CLI agent configured via argument template.",
        icon: "sparkles",
        enabled: true,
        executable: "gemini",
        models: ["gemini-2.5-pro", "gemini-2.5-flash"],
        defaultModel: "gemini-2.5-pro",
        permissionModes: ["auto", "plan"],
        defaultPermissionMode: "auto",
        args: ["-m", "{{model}}"],
        promptMode: .paste,
        hooks: .none
    )

    public static let antigravity = CustomAgentConfig(
        id: "agy-custom",
        name: "Custom Antigravity",
        description: "Run the native agy CLI. Configure its Seatbelt profile in Settings → Network.",
        icon: "sparkles",
        executable: "agy",
        args: ["--no-server"],
        promptMode: .paste,
        hooks: .none
    )

    public static let all: [Template] = [
        Template(id: "code-reviewer", title: "Code Reviewer (Claude)", subtitle: "Read-only review profile", config: codeReviewer),
        Template(id: "architect", title: "Architect (Claude)", subtitle: "Design & planning profile", config: architect),
        Template(id: "codex-fixer", title: "Bug Fixer (Codex)", subtitle: "Focused workspace-write profile", config: codexFixer),
        Template(id: "custom-cli", title: "Standalone CLI (Gemini)", subtitle: "External CLI without hooks", config: customCLI),
        Template(id: "agy", title: "Antigravity (agy)", subtitle: "Native CLI without hooks", config: antigravity),
    ]
}
