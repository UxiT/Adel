import Foundation

public struct AgentModel: Identifiable, Hashable, Sendable {
    public var id: String?
    public var title: String
    public init(id: String?, title: String) {
        self.id = id
        self.title = title
    }
}

public enum PromptDelivery: String, Codable, Equatable, Hashable, Sendable {
    case argv
    case paste
}

public struct LaunchSpec: Equatable, Sendable {
    public var executable: String
    public var name: String
    public var model: String?
    public var permissionMode: String
    public var settingsFile: String
    public var conversationID: String
    public var resume: Bool
    public var initialPrompt: String?
    public var addDirs: [String]
    public var cwd: String

    public init(executable: String, name: String, model: String?, permissionMode: String, settingsFile: String,
                conversationID: String, resume: Bool, initialPrompt: String? = nil, addDirs: [String] = [],
                cwd: String = "") {
        self.addDirs = addDirs
        self.executable = executable
        self.name = name
        self.model = model
        self.permissionMode = permissionMode
        self.settingsFile = settingsFile
        self.conversationID = conversationID
        self.resume = resume
        self.initialPrompt = initialPrompt
        self.cwd = cwd
    }
}

public protocol CodingAgent: Sendable {
    static var id: String { get }
    var agentID: String { get }
    var baseAgentID: String? { get }
    var displayName: String { get }
    var executableName: String { get }
    var models: [AgentModel] { get }
    var permissionModes: [String] { get }
    var supportsHooks: Bool { get }
    var promptDelivery: PromptDelivery { get }
    var isCustom: Bool { get }
    var iconSymbol: String? { get }
    var extraEnvironment: [String: String] { get }
    var defaultModelID: String? { get }
    var defaultPermissionMode: String? { get }
    func command(for spec: LaunchSpec) -> [String]
    func effectiveInitialPrompt(_ prompt: String?) -> String?
    func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool
}

public extension CodingAgent {
    var agentID: String { Self.id }
    var baseAgentID: String? { nil }
    var supportsHooks: Bool { true }
    var promptDelivery: PromptDelivery { .argv }
    var isCustom: Bool { false }
    var iconSymbol: String? { nil }
    var extraEnvironment: [String: String] { [:] }
    var defaultModelID: String? { nil }
    var defaultPermissionMode: String? { nil }

    func effectiveInitialPrompt(_ prompt: String?) -> String? { prompt }

    func permissionMode(for preference: String) -> String {
        permissionModes.contains(preference) ? preference : (permissionModes.first ?? "auto")
    }
}

public struct ClaudeCodeAgent: CodingAgent {
    public static let id = "claude"
    public let displayName = "Claude Code"
    public let executableName = "claude"
    public let models = [
        AgentModel(id: nil, title: "Default"),
        AgentModel(id: "opus", title: "Opus"),
        AgentModel(id: "sonnet", title: "Sonnet"),
        AgentModel(id: "haiku", title: "Haiku"),
    ]
    public let permissionModes = ["auto", "manual", "acceptEdits", "plan", "dontAsk", "bypassPermissions"]

    public init() {}

    public func command(for spec: LaunchSpec) -> [String] {
        var cmd = [spec.executable, "--settings", spec.settingsFile, "--permission-mode", spec.permissionMode,
                   "--name", spec.name]
        if let model = spec.model, !model.isEmpty { cmd += ["--model", model] }
        for dir in spec.addDirs { cmd += ["--add-dir", dir] }
        cmd += spec.resume ? ["--resume", spec.conversationID] : ["--session-id", spec.conversationID]
        if let prompt = spec.initialPrompt, !prompt.isEmpty, !spec.resume { cmd.append(prompt) }
        return cmd
    }

    public func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool {
        let fm = FileManager.default
        if let transcriptPath, fm.fileExists(atPath: transcriptPath) { return true }
        return fm.fileExists(atPath: Self.transcriptURL(conversationID: conversationID, cwd: cwd).path)
    }

    public static func transcriptURL(conversationID: String, cwd: String) -> URL {
        let env = ProcessInfo.processInfo.environment
        let configDir = env["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let encoded = cwd.map { ($0 == "/" || $0 == ".") ? "-" : String($0) }.joined()
        return configDir.appendingPathComponent("projects/\(encoded)/\(conversationID).jsonl")
    }

    public static func hookSettings(hookBinary: String) throws -> Data {
        let command = "'\(hookBinary.replacingOccurrences(of: "'", with: "'\\''"))'"
        let handler: [[String: Any]] = [["hooks": [["type": "command", "command": command, "timeout": 5]]]]
        let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                      "PermissionRequest", "PermissionDenied", "Notification", "Stop", "StopFailure", "SessionEnd"]
        var hooks: [String: Any] = [:]
        for e in events { hooks[e] = handler }
        let settings: [String: Any] = ["hooks": hooks]
        return try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
    }
}

public struct KimiCodeAgent: CodingAgent {
    public static let id = "kimi"
    public let displayName = "Kimi Code"
    public let executableName = "kimi"
    public let models = [
        AgentModel(id: nil, title: "Default"),
        AgentModel(id: "kimi-code/kimi-for-coding", title: "Kimi for Coding"),
        AgentModel(id: "kimi-code/kimi-for-coding-highspeed", title: "Kimi for Coding (highspeed)"),
        AgentModel(id: "kimi-code/k3", title: "K3"),
        AgentModel(id: "kimi-code/k3-256k", title: "K3 256K"),
        AgentModel(id: "kimi-code/k3.1-pro", title: "K3.1 Pro"),
        AgentModel(id: "kimi-code/k3.1-pro-highspeed", title: "K3.1 Pro (highspeed)"),
    ]
    public let permissionModes = ["auto", "yolo", "plan"]
    public var promptDelivery: PromptDelivery { .paste }

    public init() {}

    public func command(for spec: LaunchSpec) -> [String] {
        var cmd = [spec.executable]
        switch spec.permissionMode {
        case "auto": cmd.append("--auto")
        case "yolo", "dontAsk": cmd.append("--yolo")
        case "plan": cmd.append("--plan")
        default: break
        }
        if let model = spec.model, !model.isEmpty { cmd += ["--model", model] }
        for dir in spec.addDirs { cmd += ["--add-dir", dir] }
        if spec.resume { cmd += ["--session", spec.conversationID] }
        return cmd
    }

    public func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool {
        Self.hasSession(conversationID, indexURL: Self.sessionIndexURL())
    }

    public static func hasSession(_ conversationID: String, indexURL: URL?) -> Bool {
        guard let indexURL, !conversationID.isEmpty,
              let text = try? String(contentsOf: indexURL, encoding: .utf8) else { return false }
        for line in text.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["sessionId"] as? String == conversationID else { continue }
            return true
        }
        return false
    }

    public static func home() -> URL {
        if let override = ProcessInfo.processInfo.environment["KIMI_CODE_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kimi-code", isDirectory: true)
    }

    public static func configURL() -> URL { home().appendingPathComponent("config.toml") }
    public static func sessionIndexURL() -> URL { home().appendingPathComponent("session_index.jsonl") }

    static let configBegin = "# >>> artel"
    static let configEnd = "# <<< artel"

    static let hookEvents = ["SessionStart", "TurnStarted", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                             "PostToolUseFailure", "PermissionRequest", "Notification", "Stop", "StopFailure",
                             "Interrupt", "SessionEnd"]

    public static func configBlock(hookBinary: String) -> String {
        let command = tomlHookCommand(hookBinary)
        var lines = [configBegin]
        for event in hookEvents {
            lines += ["", "[[hooks]]", "event = \"\(event)\"", "command = \(command)", "timeout = 5"]
        }
        lines += ["", configEnd]
        return lines.joined(separator: "\n")
    }

    public static func installConfig(hookBinary: String, to url: URL = configURL()) throws {
        let original = try? String(contentsOf: url, encoding: .utf8)
        var existing = original ?? ""
        let block = configBlock(hookBinary: hookBinary)
        if let legacy = managedBlockRange(in: existing, begin: LegacyAide.kimiConfigBegin, end: LegacyAide.kimiConfigEnd) {
            if managedBlockRange(in: existing) == nil {
                existing.replaceSubrange(legacy, with: configBegin + configEnd)
            } else {
                existing.removeSubrange(legacy)
            }
        }
        let result: String
        if let range = managedBlockRange(in: existing) {
            let replaced = existing.replacingCharacters(in: range, with: block)
            result = replaced.hasSuffix("\n") ? replaced : replaced + "\n"
        } else {
            var base = existing
            while base.hasSuffix("\n") { base.removeLast() }
            result = base.isEmpty ? block + "\n" : base + "\n\n" + block + "\n"
        }
        if let original, result == original { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        try result.write(to: tmp, atomically: true, encoding: .utf8)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    }

    static func managedBlockRange(in text: String, begin beginMarker: String = configBegin,
                                  end endMarker: String = configEnd) -> Range<String.Index>? {
        guard let begin = text.range(of: beginMarker), let end = text.range(of: endMarker),
              begin.lowerBound <= end.lowerBound else { return nil }
        return begin.lowerBound..<end.upperBound
    }
}

func tomlHookCommand(_ binary: String) -> String {
    let s = "'\(binary.replacingOccurrences(of: "'", with: "'\\''"))'"
    var out = "\""
    for ch in s {
        if ch == "\\" { out += "\\\\" }
        else if ch == "\"" { out += "\\\"" }
        else if ch == "\n" { out += "\\n" }
        else if ch == "\r" { out += "\\r" }
        else { out.append(ch) }
    }
    return out + "\""
}

public enum CodingAgents {
    public static let all: [any CodingAgent] = [ClaudeCodeAgent(), KimiCodeAgent(), CodexAgent(), AntigravityAgent(), GeminiAgent()]
    public static let builtInIDs: Set<String> = Set(all.map(\.agentID))
    public static let legacyStandaloneIDs: Set<String> = [AntigravityAgent.id, GeminiAgent.id]

    public static func agent(forID id: String?) -> any CodingAgent {
        let wanted = id ?? ClaudeCodeAgent.id
        return all.first { $0.agentID == wanted } ?? ClaudeCodeAgent()
    }

    public static func find(id: String?, custom: [CustomAgent]) -> (any CodingAgent)? {
        guard let wanted = id, !wanted.isEmpty else { return all.first }
        if legacyStandaloneIDs.contains(wanted), let existing = custom.first(where: { $0.agentID == wanted }) {
            return existing
        }
        if let builtIn = all.first(where: { $0.agentID == wanted }) { return builtIn }
        return custom.first { $0.agentID == wanted }
    }

    public static func agent(forID id: String?, custom: [CustomAgent]) -> any CodingAgent {
        find(id: id, custom: custom) ?? ClaudeCodeAgent()
    }
}
