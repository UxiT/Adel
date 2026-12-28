import Foundation

public struct HookEvent: Codable, Equatable, Sendable {
    public var artelSessionID: String
    public var timestamp: Date
    public var name: String
    public var claudeSessionID: String?
    public var transcriptPath: String?
    public var cwd: String?
    public var notificationType: String?
    public var message: String?
    public var toolName: String?
    public var toolSummary: String?
    public var prompt: String?
    public var lastAssistantMessage: String?
    public var source: String?
    public var clientType: String?
    public var permissionMode: String?
    public var isSubagent: Bool?

    public init(
        artelSessionID: String, timestamp: Date = Date(), name: String,
        claudeSessionID: String? = nil, transcriptPath: String? = nil, cwd: String? = nil,
        notificationType: String? = nil, message: String? = nil, toolName: String? = nil,
        toolSummary: String? = nil, prompt: String? = nil, lastAssistantMessage: String? = nil,
        source: String? = nil, clientType: String? = nil,
        permissionMode: String? = nil, isSubagent: Bool? = nil
    ) {
        self.artelSessionID = artelSessionID
        self.timestamp = timestamp
        self.name = name
        self.claudeSessionID = claudeSessionID
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.notificationType = notificationType
        self.message = message
        self.toolName = toolName
        self.toolSummary = toolSummary
        self.prompt = prompt
        self.lastAssistantMessage = lastAssistantMessage
        self.source = source
        self.clientType = clientType
        self.permissionMode = permissionMode
        self.isSubagent = isSubagent
    }

    public static func fromRawHookInput(_ data: Data, artelSessionID: String, now: Date = Date()) -> HookEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["hook_event_name"] as? String else { return nil }
        let toolName = obj["tool_name"] as? String
        let toolInput = obj["tool_input"] as? [String: Any]
        return HookEvent(
            artelSessionID: artelSessionID,
            timestamp: now,
            name: name,
            claudeSessionID: obj["session_id"] as? String,
            transcriptPath: obj["transcript_path"] as? String,
            cwd: obj["cwd"] as? String,
            notificationType: obj["notification_type"] as? String,
            message: (obj["message"] as? String).map { truncate($0, 500) },
            toolName: toolName,
            toolSummary: toolName.flatMap { summarizeTool($0, input: toolInput) },
            prompt: (obj["prompt"] as? String).map { truncate($0, 500) },
            lastAssistantMessage: (obj["last_assistant_message"] as? String).map { truncate($0, 2000) },
            source: (obj["source"] as? String) ?? (obj["reason"] as? String),
            clientType: obj["client_type"] as? String,
            permissionMode: obj["permission_mode"] as? String,
            isSubagent: (obj["agent_id"] as? String).flatMap { $0.isEmpty ? nil : true }
        )
    }

    public var terminalPrompt: String? {
        guard name == "UserPromptSubmit", isSubagent != true else { return nil }
        return prompt
    }

    static func asksUser(_ tool: String?) -> Bool {
        tool == "AskUserQuestion" || tool == "request_user_input"
    }

    static func summarizeTool(_ tool: String, input: [String: Any]?) -> String? {
        guard let input else { return nil }
        if asksUser(tool) {
            if let questions = input["questions"] as? [[String: Any]] {
                var joined = ""
                var hasAny = false
                for item in questions {
                    guard let q = item["question"] as? String else { continue }
                    if hasAny { joined.append("\n") }
                    hasAny = true
                    let remaining = 501 - joined.count
                    if remaining <= 0 { break }
                    if let cut = q.index(q.startIndex, offsetBy: remaining, limitedBy: q.endIndex) {
                        joined.append(contentsOf: q[..<cut])
                        break
                    } else {
                        joined.append(q)
                    }
                }
                if hasAny { return truncate(joined, 500) }
            }
            if let q = input["question"] as? String { return truncate(q, 500) }
            return nil
        }
        for key in ["command", "cmd", "file_path", "path", "pattern", "url", "description", "prompt"] {
            if let value = input[key] as? String, !value.isEmpty {
                return truncate(value, 200).replacingOccurrences(of: "\n", with: " ")
            }
        }
        return nil
    }

    static func truncate(_ s: String, _ max: Int) -> String {
        guard max >= 0 else { return "…" }
        guard let cutoff = s.index(s.startIndex, offsetBy: max, limitedBy: s.endIndex),
              cutoff < s.endIndex else {
            return s
        }
        return String(s[..<cutoff]) + "…"
    }
}

public extension JSONEncoder {
    static var artel: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }
}

public extension JSONDecoder {
    static var artel: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.keyDecodingStrategy = LegacyAide.keyDecodingStrategy()
        return d
    }
}
