import Foundation

public enum SessionActivity: String, Codable, Sendable, CaseIterable {
    case starting
    case working
    case waitingInput
    case waitingPermission
    case ready
    case idle
    case error
    case exited

    public var needsAttention: Bool {
        self == .waitingInput || self == .waitingPermission || self == .error
    }

    public var title: String {
        switch self {
        case .starting: "starting"
        case .working: "working"
        case .waitingInput: "waiting for input"
        case .waitingPermission: "waiting for permission"
        case .ready: "ready"
        case .idle: "finished"
        case .error: "error"
        case .exited: "stopped"
        }
    }
}

public enum DecisionRisk: String, Codable, Equatable, Sendable {
    case low
    case medium
    case high

    public var label: String {
        switch self {
        case .low: "LOW RISK"
        case .medium: "APPROVAL"
        case .high: "HIGH RISK"
        }
    }

    private static let highRiskPatterns: [String] = [
        "rm -", "rm ", "sudo ", "git push", "git reset --hard", "git clean",
        "chmod ", "chown ", "drop table", "delete from", "mkfs", "dd ", "kill -9",
    ]

    public static func classify(toolName: String?, summary: String?) -> DecisionRisk {
        if HookEvent.asksUser(toolName) { return .low }
        let normalizedTool = (toolName ?? "").lowercased()
        let normalizedSummary = (summary ?? "").lowercased()

        let shellTools: Set<String> = ["bash", "shell", "runcommand", "run_command", "terminal"]
        if shellTools.contains(normalizedTool) {
            if highRiskPatterns.contains(where: { normalizedSummary.contains($0) }) {
                return .high
            }
            if normalizedSummary.contains("curl ") &&
                (normalizedSummary.contains("| sh") || normalizedSummary.contains("|sh")
                 || normalizedSummary.contains("| bash") || normalizedSummary.contains("|bash")) {
                return .high
            }
            return .medium
        }

        let mutatingTools: Set<String> = [
            "write", "edit", "multiedit", "notebookedit", "strreplacefile", "writefile", "deletefile",
            "write_file", "edit_file", "replace_in_file", "delete_file",
        ]
        if mutatingTools.contains(normalizedTool) { return .medium }

        let readTools: Set<String> = [
            "read", "read_file", "glob", "grep", "webfetch", "websearch", "web_fetch", "web_search", "ls", "list",
        ]
        if readTools.contains(normalizedTool) { return .low }

        return toolName == nil ? .low : .medium
    }
}

public struct ToolTraceEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var toolName: String
    public var summary: String?
    public var timestamp: Date
    public var failed: Bool

    public init(id: String? = nil, toolName: String, summary: String? = nil, timestamp: Date, failed: Bool = false) {
        self.id = id ?? "\(Int(timestamp.timeIntervalSince1970 * 1000))-\(toolName)"
        self.toolName = toolName
        self.summary = summary
        self.timestamp = timestamp
        self.failed = failed
    }
}

public struct PendingPermissionKey: Equatable, Hashable, Sendable {
    public var timestamp: Date
    public var toolName: String?
    public var toolSummary: String?

    public init(timestamp: Date, toolName: String?, toolSummary: String?) {
        self.timestamp = timestamp
        self.toolName = toolName
        self.toolSummary = toolSummary
    }
}

public struct SessionStatus: Codable, Equatable, Sendable {
    public var activity: SessionActivity
    public var since: Date
    public var message: String?
    public var detail: String?
    public var claudeSessionID: String?
    public var transcriptPath: String?
    public var pendingToolName: String?
    public var pendingToolSummary: String?
    public var pendingPermissionAt: Date? = nil
    public var permissionResolved: Bool = false
    public var recentTools: [ToolTraceEntry]

    public init(activity: SessionActivity = .starting, since: Date = Date(), message: String? = nil,
                detail: String? = nil, claudeSessionID: String? = nil, transcriptPath: String? = nil,
                pendingToolName: String? = nil, pendingToolSummary: String? = nil,
                pendingPermissionAt: Date? = nil,
                permissionResolved: Bool = false, recentTools: [ToolTraceEntry] = []) {
        self.activity = activity
        self.since = since
        self.message = message
        self.detail = detail
        self.claudeSessionID = claudeSessionID
        self.transcriptPath = transcriptPath
        self.pendingToolName = pendingToolName
        self.pendingToolSummary = pendingToolSummary
        self.pendingPermissionAt = pendingPermissionAt
        self.permissionResolved = permissionResolved
        self.recentTools = recentTools
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activity = try c.decode(SessionActivity.self, forKey: .activity)
        since = try c.decode(Date.self, forKey: .since)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        claudeSessionID = try c.decodeIfPresent(String.self, forKey: .claudeSessionID)
        transcriptPath = try c.decodeIfPresent(String.self, forKey: .transcriptPath)
        pendingToolName = try c.decodeIfPresent(String.self, forKey: .pendingToolName)
        pendingToolSummary = try c.decodeIfPresent(String.self, forKey: .pendingToolSummary)
        pendingPermissionAt = try c.decodeIfPresent(Date.self, forKey: .pendingPermissionAt)
        permissionResolved = try c.decodeIfPresent(Bool.self, forKey: .permissionResolved) ?? false
        recentTools = try c.decodeIfPresent([ToolTraceEntry].self, forKey: .recentTools) ?? []
    }

    public var pendingRisk: DecisionRisk {
        DecisionRisk.classify(toolName: pendingToolName, summary: pendingToolSummary ?? message)
    }

    public var pendingPermissionKey: PendingPermissionKey? {
        pendingPermissionAt.map {
            PendingPermissionKey(timestamp: $0, toolName: pendingToolName, toolSummary: pendingToolSummary)
        }
    }

    public var hasDeferredPermission: Bool {
        activity != .waitingPermission && activity != .waitingInput && activity != .exited
            && !permissionResolved && (pendingToolName != nil || pendingPermissionAt != nil)
    }

    public func confirmingPendingPermission(at timestamp: Date = Date()) -> SessionStatus {
        guard hasDeferredPermission else { return self }
        var next = self
        next.activity = .waitingPermission
        next.since = timestamp
        next.message = Self.toolLine(tool: next.pendingToolName, summary: next.pendingToolSummary)
            ?? "Permission required"
        return next
    }

    public func clearingPendingPermission(nextActivity: SessionActivity = .working,
                                          at timestamp: Date = Date()) -> SessionStatus {
        guard activity == .waitingPermission || hasDeferredPermission else { return self }
        var next = self
        if next.activity == .waitingPermission {
            next.activity = nextActivity
            next.since = timestamp
            next.message = nil
            if nextActivity == .working {
                next.detail = Self.toolLine(tool: next.pendingToolName, summary: next.pendingToolSummary) ?? next.detail
            } else {
                next.detail = nil
            }
        }
        next.pendingToolName = nil
        next.pendingToolSummary = nil
        next.pendingPermissionAt = nil
        next.permissionResolved = true
        return next
    }

    public func applying(_ e: HookEvent, deferPermissionRequest: Bool = false) -> SessionStatus {
        var next = self
        if e.name == "SessionEnd", let currentID = claudeSessionID,
           let endedID = e.claudeSessionID, currentID != endedID {
            return next
        }
        if e.isSubagent != true {
            if let id = e.claudeSessionID {
                if id != next.claudeSessionID { next.transcriptPath = nil }
                next.claudeSessionID = id
            }
            if let path = e.transcriptPath { next.transcriptPath = path }
        }

        func set(_ activity: SessionActivity, message: String?? = .none, detail: String?? = .none) {
            if next.activity != activity { next.since = e.timestamp }
            next.activity = activity
            if case .some(let m) = message { next.message = m }
            if case .some(let d) = detail { next.detail = d }
        }

        func clearPending() {
            next.pendingToolName = nil
            next.pendingToolSummary = nil
            next.pendingPermissionAt = nil
        }

        switch e.name {
        case "SessionStart":
            if e.source == "compact" || e.isSubagent == true { break }
            clearPending()
            next.permissionResolved = false
            set(.ready, message: .some(nil), detail: .some(nil))
        case "TurnStarted":
            clearPending()
            next.permissionResolved = false
            if next.activity != .working { set(.working, detail: .some(nil)) }
        case "UserPromptSubmit":
            clearPending()
            next.permissionResolved = false
            set(.working, message: .some(e.prompt), detail: .some(nil))
        case "PreToolUse":
            if HookEvent.asksUser(e.toolName) {
                next.pendingToolName = e.toolName
                next.pendingToolSummary = e.toolSummary
                next.pendingPermissionAt = nil
                next.permissionResolved = false
                set(.waitingInput, message: .some(e.toolSummary ?? "The agent asked a question"), detail: .some(nil))
            } else {
                if e.isSubagent == true && next.activity == .waitingPermission { break }
                clearPending()
                next.permissionResolved = false
                if let toolName = e.toolName, !toolName.isEmpty {
                    let entry = ToolTraceEntry(toolName: toolName, summary: e.toolSummary, timestamp: e.timestamp)
                    next.recentTools.append(entry)
                    if next.recentTools.count > 8 {
                        next.recentTools.removeFirst(next.recentTools.count - 8)
                    }
                }
                set(.working, detail: .some(Self.toolLine(e)))
            }
        case "PostToolUse":
            if e.isSubagent == true && next.activity == .waitingPermission { break }
            if next.pendingToolName != nil || next.pendingPermissionAt != nil || next.activity == .waitingPermission {
                next.permissionResolved = true
            }
            clearPending()
            if next.activity == .waitingInput || next.activity == .waitingPermission {
                set(.working, message: .some(nil), detail: .some(nil))
            } else {
                set(.working)
            }
        case "PostToolUseFailure":
            if e.isSubagent == true && next.activity == .waitingPermission { break }
            if next.pendingToolName != nil || next.pendingPermissionAt != nil || next.activity == .waitingPermission {
                next.permissionResolved = true
            }
            clearPending()
            if let name = e.toolName,
               let idx = next.recentTools.lastIndex(where: { $0.toolName == name }) {
                next.recentTools[idx].failed = true
            } else if !next.recentTools.isEmpty {
                next.recentTools[next.recentTools.count - 1].failed = true
            }
            if next.activity == .waitingInput || next.activity == .waitingPermission {
                set(.working, message: .some(nil), detail: .some(nil))
            } else {
                set(.working)
            }
        case "PreModelRequest":
            if e.isSubagent != true && (next.activity == .waitingPermission || next.hasDeferredPermission) {
                next = next.clearingPendingPermission(nextActivity: .working, at: e.timestamp)
            }
        case "PermissionDenied":
            next.permissionResolved = true
            clearPending()
            if next.activity == .waitingPermission {
                set(.working, message: .some(nil), detail: .some(nil))
            }
        case "PermissionRequest":
            if HookEvent.asksUser(e.toolName) { break }
            if e.isSubagent == true && next.activity == .waitingPermission { break }
            next.permissionResolved = false
            next.pendingToolName = e.toolName
            next.pendingToolSummary = e.toolSummary
            next.pendingPermissionAt = e.timestamp
            if deferPermissionRequest || Self.requiresPromptConfirmation(e) {
                break
            }
            set(.waitingPermission, message: .some(Self.toolLine(e) ?? "Permission required"))
        case "Notification":
            guard e.clientType != "kimi_code_cli" else { break }
            switch e.notificationType {
            case "permission_prompt":
                guard (next.activity == .working || next.activity == .starting), !next.permissionResolved else { break }
                if next.pendingToolName == nil {
                    next.pendingToolName = e.toolName
                    next.pendingToolSummary = e.toolSummary ?? e.message
                }
                if next.pendingPermissionAt == nil {
                    next.pendingPermissionAt = e.timestamp
                }
                let detail = Self.toolLine(tool: next.pendingToolName, summary: next.pendingToolSummary)
                    ?? e.message ?? "Permission required"
                set(.waitingPermission, message: .some(detail))
            case "elicitation_dialog":
                next.pendingToolName = e.toolName
                next.pendingToolSummary = e.toolSummary ?? e.message
                next.pendingPermissionAt = nil
                set(.waitingInput, message: .some(e.message ?? "The agent is waiting for input"))
            default:
                break
            }
        case "Stop":
            if e.isSubagent == true { break }
            clearPending()
            next.permissionResolved = false
            let reply = e.lastAssistantMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
            let asks = reply.map(Self.looksLikeQuestion) ?? false
            set(asks ? .waitingInput : .idle, message: .some(reply), detail: .some(nil))
        case "StopFailure":
            if e.isSubagent == true { break }
            clearPending()
            next.permissionResolved = false
            set(.error, message: .some(e.message ?? e.lastAssistantMessage ?? "API error"), detail: .some(nil))
        case "Interrupt":
            clearPending()
            next.permissionResolved = false
            set(.ready, message: .some(nil), detail: .some(nil))
        case "SessionEnd":
            if e.isSubagent == true { break }
            if e.source != "clear" && e.source != "resume" {
                clearPending()
                next.permissionResolved = false
                set(.exited, detail: .some(nil))
            }
        default:
            break
        }
        return next
    }

    private static func requiresPromptConfirmation(_ e: HookEvent) -> Bool {
        if e.isSubagent == true { return true }
        switch e.permissionMode {
        case "auto", "dontAsk", "bypassPermissions":
            return true
        default:
            return false
        }
    }

    static func toolLine(_ e: HookEvent) -> String? {
        toolLine(tool: e.toolName, summary: e.toolSummary)
    }

    static func toolLine(tool: String?, summary: String?) -> String? {
        guard let tool else { return nil }
        guard let summary else { return tool }
        return "\(tool): \(summary)"
    }

    static func looksLikeQuestion(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let lastLine = lines.last else { return false }
        let noise = CharacterSet(charactersIn: " *_`)\"'»")
        if lastLine.trimmingCharacters(in: noise).hasSuffix("?") { return true }
        if Self.looksLikeOptionLine(lastLine) {
            let lookback = lines.dropLast().suffix(4)
            for line in lookback.reversed() {
                if line.trimmingCharacters(in: noise).hasSuffix("?") { return true }
                if !Self.looksLikeOptionLine(line) { break }
            }
        }
        return false
    }

    private static func looksLikeOptionLine(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") { return true }
        let digits = line.prefix(while: { $0.isNumber })
        guard !digits.isEmpty else { return false }
        let rest = line.dropFirst(digits.count)
        return rest.hasPrefix(". ") || rest.hasPrefix(") ")
    }
}
