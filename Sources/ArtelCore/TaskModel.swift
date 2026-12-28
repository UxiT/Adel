import Foundation

public enum TaskStatus: String, Codable, CaseIterable, Sendable, Identifiable {
    case new
    case inProgress = "in-progress"
    case done

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .new: "New"
        case .inProgress: "In Progress"
        case .done: "Done"
        }
    }

    public var isClosed: Bool { self == .done }

    public var sortRank: Int {
        switch self {
        case .inProgress: 0
        case .new: 1
        case .done: 2
        }
    }

    public init?(stored raw: String) {
        switch raw {
        case "new": self = .new
        case "done", "cancelled": self = .done
        case "plan", "plan-review", "in-progress", "review", "testing": self = .inProgress
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let status = TaskStatus(stored: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown status \(raw)"))
        }
        self = status
    }
}

public struct ArtelTask: Equatable, Identifiable, Sendable {
    public var id: String { "\(projectID.uuidString)/\(taskID)" }

    public var projectID: UUID
    public var directory: URL

    public var taskID: String
    public var title: String
    public var status: TaskStatus
    public var agent: String
    public var model: String?
    public var branch: String?
    public var worktree: String?
    public var sessions: [String]
    public var created: Date
    public var updated: Date
    public var body: String
    public var extraFrontmatter: [String]

    public init(projectID: UUID, directory: URL, taskID: String, title: String, status: TaskStatus = .new,
                agent: String = ClaudeCodeAgent.id, model: String? = nil,
                branch: String? = nil, worktree: String? = nil, sessions: [String] = [],
                created: Date = Date(), updated: Date = Date(), body: String = "", extraFrontmatter: [String] = []) {
        self.projectID = projectID
        self.directory = directory
        self.taskID = taskID
        self.title = title
        self.status = status
        self.agent = agent
        self.model = model
        self.branch = branch
        self.worktree = worktree
        self.sessions = sessions
        self.created = created
        self.updated = updated
        self.body = body
        self.extraFrontmatter = extraFrontmatter
    }

    public var file: URL { directory.appendingPathComponent("task.md") }
    public var attachmentsDir: URL { directory.appendingPathComponent("attachments", isDirectory: true) }

    public static func bodyTemplate() -> String { "" }

    public static let structuredBodyTemplate = """
        ## What to do


        ## Context


        ## References


        ## Acceptance criteria
        - [ ]

        ## Constraints

        """
}

public enum TaskFile {
    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    private static func daysInMonth(_ year: Int, _ month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: 31
        case 4, 6, 9, 11: 30
        case 2: isLeapYear(year) ? 29 : 28
        default: 0
        }
    }

    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civilFromDays(_ z: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = z + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let doe = shifted - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (y + (m <= 2 ? 1 : 0), m, d)
    }

    private static func pad(_ value: Int, width: Int) -> String {
        let s = String(value)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }

    static func parseDate(_ s: String) -> Date? {
        let bytes = Array(s.utf8)
        guard bytes.count >= 20 else { return nil }
        func readDigits(_ start: Int, _ count: Int) -> Int? {
            guard start + count <= bytes.count else { return nil }
            var acc = 0
            for i in start..<(start + count) {
                let b = bytes[i]
                guard b >= 48 && b <= 57 else { return nil }
                acc = acc * 10 + Int(b - 48)
            }
            return acc
        }
        guard bytes[4] == 45, bytes[7] == 45,
              bytes[10] == 84 || bytes[10] == 116 || bytes[10] == 32,
              bytes[13] == 58, bytes[16] == 58,
              let year = readDigits(0, 4),
              let month = readDigits(5, 2), (1...12).contains(month),
              let day = readDigits(8, 2), (1...daysInMonth(year, month)).contains(day),
              let hour = readDigits(11, 2), (0...23).contains(hour),
              let minute = readDigits(14, 2), (0...59).contains(minute),
              let second = readDigits(17, 2), (0...59).contains(second) else { return nil }

        var idx = 19
        var fraction = 0.0
        if idx < bytes.count && (bytes[idx] == 46 || bytes[idx] == 44) {
            idx += 1
            var scale = 0.1
            var count = 0
            while idx < bytes.count && bytes[idx] >= 48 && bytes[idx] <= 57 {
                if count < 9 {
                    fraction += Double(bytes[idx] - 48) * scale
                    scale *= 0.1
                }
                count += 1
                idx += 1
            }
            guard count > 0 else { return nil }
        }

        guard idx < bytes.count else { return nil }
        let tzOffset: Int
        let tzByte = bytes[idx]
        if tzByte == 90 || tzByte == 122 {
            idx += 1
            tzOffset = 0
        } else if tzByte == 43 || tzByte == 45 {
            let sign = tzByte == 43 ? 1 : -1
            idx += 1
            guard let tzHour = readDigits(idx, 2), (0...23).contains(tzHour) else { return nil }
            idx += 2
            if idx < bytes.count && bytes[idx] == 58 { idx += 1 }
            guard let tzMinute = readDigits(idx, 2), (0...59).contains(tzMinute) else { return nil }
            idx += 2
            tzOffset = sign * (tzHour * 3600 + tzMinute * 60)
        } else {
            return nil
        }
        guard idx == bytes.count else { return nil }

        let days = daysFromCivil(year: year, month: month, day: day)
        let seconds = Double(days * 86_400 + hour * 3600 + minute * 60 + second - tzOffset) + fraction
        return Date(timeIntervalSince1970: seconds)
    }

    static func formatDate(_ date: Date) -> String {
        let total = Int(floor(date.timeIntervalSince1970))
        let day = total >= 0 ? total / 86_400 : (total - 86_399) / 86_400
        let rem = total - day * 86_400
        let (year, month, dom) = civilFromDays(day)
        let hour = rem / 3600
        let minute = (rem % 3600) / 60
        let second = rem % 60
        return "\(pad(year, width: 4))-\(pad(month, width: 2))-\(pad(dom, width: 2))T\(pad(hour, width: 2)):\(pad(minute, width: 2)):\(pad(second, width: 2))Z"
    }

    public static func parse(_ text: String, projectID: UUID, directory: URL) -> ArtelTask? {
        guard let (front, body) = splitFrontmatter(text) else { return nil }
        var fields: [String: String] = [:]
        var order: [String] = []
        var extra: [String] = []
        for line in front {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("#") else {
                if !line.trimmingCharacters(in: .whitespaces).isEmpty { extra.append(line) }
                continue
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if knownKeys.contains(key) {
                fields[key] = stripComment(value)
                order.append(key)
            } else if obsoleteKeys.contains(key) {
                continue
            } else {
                extra.append(line)
            }
        }
        guard let id = fields["id"].map(unquote), !id.isEmpty else { return nil }
        let now = Date()
        return ArtelTask(
            projectID: projectID, directory: directory, taskID: id,
            title: fields["title"].map(unquote) ?? id,
            status: fields["status"].flatMap { TaskStatus(stored: unquote($0)) } ?? .new,
            agent: fields["agent"].map(unquote).flatMap { $0.isEmpty ? nil : $0 } ?? ClaudeCodeAgent.id,
            model: fields["model"].map(unquote).flatMap { $0.isEmpty ? nil : $0 },
            branch: fields["branch"].map(unquote).flatMap { $0.isEmpty ? nil : $0 },
            worktree: fields["worktree"].map(unquote).flatMap { $0.isEmpty ? nil : $0 },
            sessions: fields["sessions"].map(parseList) ?? [],
            created: fields["created"].flatMap { parseDate(unquote($0)) } ?? now,
            updated: fields["updated"].flatMap { parseDate(unquote($0)) } ?? now,
            body: body,
            extraFrontmatter: extra
        )
    }

    public static func serialize(_ t: ArtelTask, projectName: String, includeRuntime: Bool = false) -> String {
        var lines = ["---"]
        lines.append("id: \(t.taskID)")
        lines.append("title: \(quote(t.title))")
        lines.append("project: \(quote(projectName))")
        lines.append("status: \(t.status.rawValue)")
        lines.append("agent: \(t.agent)")
        lines.append("model: \(t.model.map(quote) ?? "")")
        if includeRuntime {
            lines.append("branch: \(t.branch ?? "")")
            lines.append("worktree: \(t.worktree.map(quote) ?? "")")
            lines.append("sessions: \(list(t.sessions))")
        }
        lines.append("created: \(formatDate(t.created))")
        lines.append("updated: \(formatDate(t.updated))")
        lines.append(contentsOf: t.extraFrontmatter)
        lines.append("---")
        var body = t.body
        if !body.hasPrefix("\n") { body = "\n" + body }
        if !body.hasSuffix("\n") { body += "\n" }
        return lines.joined(separator: "\n") + "\n" + body
    }

    static let knownKeys: Set<String> = ["id", "title", "project", "status", "agent", "model", "branch", "worktree",
                                         "sessions", "created", "updated"]
    static let obsoleteKeys: Set<String> = ["priority", "depends_on", "review", "testing", "iteration",
                                            "awaiting_agent", "merge_conflict"]

    static func splitFrontmatter(_ text: String) -> ([String], String)? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return nil }
        let rest = normalized.dropFirst(4)
        guard let end = rest.range(of: "\n---\n") ?? (rest.hasSuffix("\n---") ? rest.range(of: "\n---", options: .backwards) : nil)
        else { return nil }
        let front = rest[..<end.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let body = String(rest[end.upperBound...])
        return (front, body)
    }

    static func stripComment(_ value: String) -> String {
        guard !value.hasPrefix("\""), !value.hasPrefix("'"), let hash = value.range(of: " #") else { return value }
        return value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces)
    }

    static func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, let first = t.first, let last = t.last, first == last, first == "\"" || first == "'" else { return t }
        let inner = String(t.dropFirst().dropLast())
        return first == "\"" ? inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") : inner
    }

    static func quote(_ s: String) -> String {
        let needs = s.isEmpty || s.contains(where: { ":#[]{},&*!|>'\"%@`".contains($0) }) || s.hasPrefix(" ") || s.hasSuffix(" ")
        guard needs else { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func parseList(_ s: String) -> [String] {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("[") && t.hasSuffix("]") { t = String(t.dropFirst().dropLast()) }
        return t.split(separator: ",").map { unquote(String($0)) }.filter { !$0.isEmpty }
    }

    static func list(_ items: [String]) -> String { "[" + items.map(quote).joined(separator: ", ") + "]" }
}

extension ArtelTask {
    public var runtimeState: TaskRuntimeState {
        TaskRuntimeState(branch: branch, worktree: worktree, sessions: sessions)
    }

    public func portableEqual(to other: ArtelTask) -> Bool {
        taskID == other.taskID && title == other.title && status == other.status
            && agent == other.agent && model == other.model && body == other.body
            && extraFrontmatter == other.extraFrontmatter
            && created == other.created && updated == other.updated
    }

    public mutating func applyRuntime(_ runtime: TaskRuntimeState) {
        if let branch = runtime.branch { self.branch = branch }
        if let worktree = runtime.worktree { self.worktree = worktree }
        if !runtime.sessions.isEmpty {
            var merged = sessions
            for id in runtime.sessions where !merged.contains(id) { merged.append(id) }
            sessions = merged
        }
    }

    public static func merged(local: ArtelTask, base: ArtelTask, disk: ArtelTask) -> ArtelTask {
        var out = disk
        func pick<T: Equatable>(_ kp: WritableKeyPath<ArtelTask, T>) {
            if local[keyPath: kp] != base[keyPath: kp] { out[keyPath: kp] = local[keyPath: kp] }
        }
        pick(\.title); pick(\.status); pick(\.agent); pick(\.model)
        pick(\.body); pick(\.extraFrontmatter)
        if local.branch != base.branch { out.branch = local.branch } else if out.branch == nil { out.branch = local.branch }
        if local.worktree != base.worktree { out.worktree = local.worktree } else if out.worktree == nil { out.worktree = local.worktree }
        if local.sessions != base.sessions { out.sessions = local.sessions } else if out.sessions.isEmpty { out.sessions = local.sessions }
        out.updated = max(local.updated, disk.updated)
        return out
    }
}
