import Foundation

public enum AntigravityUsage {
    public enum Failure: Error {
        case signInRequired, unavailable
    }

    public static func read(executable: String, environment: [String: String], profile: SeatbeltProfile) throws -> [LimitWindow] {
        try profile.verify()
        try Task.checkCancellation()
        let command = try profile.restricted([executable, "usage", "--json"], agentID: AntigravityAgent.id)
        let result = try Shell.run(command[0], Array(command.dropFirst()), environment: profile.environment(environment),
                                   cwd: "/", timeout: 20, maxOutputBytes: 524_288)
        try Task.checkCancellation()
        guard result.ok else {
            if result.stderr.localizedCaseInsensitiveContains("please sign in") { throw Failure.signInRequired }
            throw Failure.unavailable
        }
        return try parse(Data(result.stdout.utf8))
    }

    private struct Report: Decodable {
        let command: Command
        struct Command: Decodable {
            let name: String
            let data: Payload
        }
        struct Payload: Decodable { let groups: [Group] }
        struct Group: Decodable { let buckets: [Bucket] }
        struct Bucket: Decodable {
            let id: String?
            let remainingFraction: Double?
            let resetTime: String?
            let disabled: Bool?
        }
    }

    static func parse(_ data: Data) throws -> [LimitWindow] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let report = try? decoder.decode(Report.self, from: data), report.command.name == "usage" else {
            throw Failure.unavailable
        }
        let buckets = report.command.data.groups.flatMap(\.buckets)
        let kinds = [
            ("gemini-5h", "session", "Gemini · 5 hours", "5h"),
            ("gemini-weekly", "weekly", "Gemini · Week", "7d"),
            ("3p-5h", "3p-5h", "Claude and GPT · 5 hours", "5h"),
            ("3p-weekly", "3p-weekly", "Claude and GPT · Week", "7d")
        ]
        let windows = kinds.compactMap { key, id, label, short -> LimitWindow? in
            guard let bucket = buckets.first(where: { $0.id == key && $0.disabled != true }),
                  let fraction = bucket.remainingFraction, (0...1).contains(fraction) else { return nil }
            let reset = bucket.resetTime.flatMap(ClaudeUsage.parseDate)
            return LimitWindow(id: id, label: label, shortLabel: short, usedPercent: (1 - fraction) * 100,
                               resetsAt: reset.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil })
        }
        guard !windows.isEmpty else { throw Failure.unavailable }
        return windows
    }
}
