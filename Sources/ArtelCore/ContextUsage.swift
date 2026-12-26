import Foundation

public struct SessionContextUsage: Equatable, Sendable {
    public var usedTokens: Int
    public var contextWindow: Int
    public var turns: Int

    public init(usedTokens: Int, contextWindow: Int, turns: Int) {
        self.usedTokens = max(0, usedTokens)
        self.contextWindow = max(1, contextWindow)
        self.turns = max(1, turns)
    }

    public var usedPercent: Double {
        min(100, Double(usedTokens) / Double(max(1, contextWindow)) * 100)
    }

    public var formattedCompact: String {
        "\(Self.formatTokens(usedTokens)) / \(Self.formatTokens(contextWindow))"
    }

    public static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            let value = Double(count) / 1_000_000.0
            return value.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(value))M"
                : String(format: "%.1fM", value)
        }
        if count >= 1_000 {
            let value = Double(count) / 1_000.0
            return value >= 100 || value.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(value.rounded()))k"
                : String(format: "%.1fk", value)
        }
        return "\(count)"
    }
}

public enum ContextUsageReader {
    private static let tailByteLimit: UInt64 = 65_536

    public static func contextWindow(agentID: String, model: String?) -> Int {
        let lowerModel = (model ?? "").lowercased()
        if lowerModel.contains("1m") { return 1_000_000 }
        switch agentID {
        case KimiCodeAgent.id:
            return 256_000
        case CodexAgent.id:
            if lowerModel.contains("gpt-5") || lowerModel.contains("gpt-6") {
                return 272_000
            }
            return 200_000
        default:
            return 200_000
        }
    }

    public static func read(transcriptPath: String?, agentID: String, model: String?) -> SessionContextUsage? {
        guard let transcriptPath, !transcriptPath.isEmpty,
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: transcriptPath)) else {
            return nil
        }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return nil }
        let startOffset = fileSize > tailByteLimit ? fileSize - tailByteLimit : 0
        try? handle.seek(toOffset: startOffset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        return parseJSONL(data, agentID: agentID, model: model)
    }

    private static let typeKey = Data("\"type\"".utf8)
    private static let roleKey = Data("\"role\"".utf8)
    private static let typeTurnValues = [
        Data("\"assistant\"".utf8),
        Data("\"message\"".utf8),
        Data("\"turn_context\"".utf8),
    ]
    private static let roleTurnValues = [Data("\"assistant\"".utf8)]

    public static func parseJSONL(_ data: Data, agentID: String, model: String?) -> SessionContextUsage? {
        let lines = data.split(separator: 0x0A)
        guard !lines.isEmpty else { return nil }

        var latestUsed: Int?
        var explicitWindow: Int?
        var turnCount = 0

        for line in lines.reversed() {
            guard isPlausibleJSONObject(line) else { continue }
            if latestUsed != nil {
                if looksLikeTurnMarker(line) { turnCount += 1 }
                continue
            }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                continue
            }
            if isTurnMarker(obj) { turnCount += 1 }
            if let parsed = extractUsage(from: obj) {
                latestUsed = parsed.usedTokens
                explicitWindow = parsed.contextWindow
            }
        }

        guard let used = latestUsed, used > 0 else { return nil }
        let window = explicitWindow ?? contextWindow(agentID: agentID, model: model)
        return SessionContextUsage(usedTokens: used, contextWindow: window, turns: max(1, turnCount))
    }

    private static func isPlausibleJSONObject(_ line: Data) -> Bool {
        var start = line.startIndex
        var end = line.endIndex
        while start < end && (line[start] == 0x20 || line[start] == 0x09 || line[start] == 0x0D) {
            start = line.index(after: start)
        }
        while end > start {
            let prev = line.index(before: end)
            if line[prev] == 0x20 || line[prev] == 0x09 || line[prev] == 0x0D {
                end = prev
            } else {
                break
            }
        }
        guard start < end else { return false }
        return line[start] == 0x7B && line[line.index(before: end)] == 0x7D
    }

    private static func looksLikeTurnMarker(_ line: Data) -> Bool {
        matchesJSONField(in: line, key: typeKey, values: typeTurnValues)
            || matchesJSONField(in: line, key: roleKey, values: roleTurnValues)
    }

    private static func matchesJSONField(in line: Data, key: Data, values: [Data]) -> Bool {
        var searchStart = line.startIndex
        let end = line.endIndex
        while let r = line.range(of: key, in: searchStart..<end) {
            var idx = r.upperBound
            while idx < end && (line[idx] == 0x20 || line[idx] == 0x09) { idx = line.index(after: idx) }
            if idx < end && line[idx] == 0x3A {
                idx = line.index(after: idx)
                while idx < end && (line[idx] == 0x20 || line[idx] == 0x09) { idx = line.index(after: idx) }
                let rest = line[idx..<end]
                for value in values where rest.starts(with: value) {
                    return true
                }
            }
            searchStart = r.upperBound
        }
        return false
    }

    private static func isTurnMarker(_ obj: [String: Any]) -> Bool {
        if let type = obj["type"] as? String {
            if type == "assistant" || type == "message" || type == "turn_context" { return true }
        }
        if let role = obj["role"] as? String, role == "assistant" { return true }
        if let message = obj["message"] as? [String: Any], (message["role"] as? String) == "assistant" { return true }
        return false
    }

    private static func extractUsage(from obj: [String: Any]) -> (usedTokens: Int, contextWindow: Int?)? {
        if let payload = obj["payload"] as? [String: Any],
           let info = payload["info"] as? [String: Any],
           let last = info["last_token_usage"] as? [String: Any] {
            let input = intValue(last["input_tokens"])
            let cached = intValue(last["cached_input_tokens"])
            let total = intValue(last["total_tokens"])
            let used = max(input + cached, total)
            if used > 0 {
                let win = intValue(info["model_context_window"])
                return (used, win > 0 ? win : nil)
            }
        }

        if let message = obj["message"] as? [String: Any],
           let usage = message["usage"] as? [String: Any] {
            let input = intValue(usage["input_tokens"])
            let cacheCreate = intValue(usage["cache_creation_input_tokens"])
            let cacheRead = intValue(usage["cache_read_input_tokens"])
            let output = intValue(usage["output_tokens"])
            let used = input + cacheCreate + cacheRead + (input + cacheCreate + cacheRead == 0 ? output : 0)
            if used > 0 {
                return (used, nil)
            }
        }

        let usage = (obj["usage"] as? [String: Any]) ?? (obj["token_usage"] as? [String: Any])
        if let usage {
            let contextTokens = intValue(usage["context_tokens"])
            let promptTokens = intValue(usage["prompt_tokens"])
            let input = intValue(usage["input_tokens"])
            let cacheCreate = intValue(usage["cache_creation_input_tokens"])
            let cacheRead = intValue(usage["cache_read_input_tokens"])
            let used = contextTokens > 0
                ? contextTokens
                : (promptTokens > 0 ? promptTokens : input + cacheCreate + cacheRead)
            if used > 0 {
                let win = intValue(usage["context_window"])
                return (used, win > 0 ? win : nil)
            }
        }

        return nil
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let number = raw as? NSNumber { return number.intValue }
        if let string = raw as? String, let parsed = Int(string) { return parsed }
        return 0
    }
}
