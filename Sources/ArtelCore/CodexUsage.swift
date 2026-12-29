import Darwin
import Foundation

public struct CodexUsage: Sendable {
    public let windows: [LimitWindow]
    public let plan: String?

    public enum Failure: Error {
        case signInRequired
        case unavailable
        case timedOut
    }

    static func parseUsage(_ result: [String: Any]) throws -> CodexUsage {
        let buckets = result["rateLimitsByLimitId"] as? [String: [String: Any]]
        let legacy = result["rateLimits"] as? [String: Any]
        guard let codex = buckets?["codex"] ?? legacy else { throw Failure.unavailable }
        let plan = codex["planType"] as? String ?? legacy?["planType"] as? String
        var windows = Self.windows(in: codex)
        if let buckets {
            let mainID = codex["limitId"] as? String ?? "codex"
            for id in buckets.keys.sorted() where id != "codex" && id != mainID {
                guard let bucket = buckets[id] else { continue }
                windows += Self.windows(in: bucket, additionalID: id)
            }
        }
        return CodexUsage(windows: windows, plan: plan)
    }

    private static func windows(in bucket: [String: Any], additionalID: String? = nil) -> [LimitWindow] {
        ["primary", "secondary"].compactMap { key in
            guard let window = bucket[key] as? [String: Any],
                  let used = (window["usedPercent"] as? NSNumber)?.doubleValue, used.isFinite else { return nil }
            let minutes = (window["windowDurationMins"] as? NSNumber)?.intValue ?? 0
            let label: String
            let short: String
            switch minutes {
            case 300: (label, short) = ("5 hours", "5h")
            case 10_080: (label, short) = ("Week", "7d")
            case let m where m > 0:
                if m.isMultiple(of: 1440) { short = "\(m / 1440)d" }
                else if m.isMultiple(of: 60) { short = "\(m / 60)h" }
                else { short = "\(m)m" }
                label = short
            default:
                (label, short) = key == "primary" ? ("Primary", "1st") : ("Secondary", "2nd")
            }
            let id = key == "primary" ? "session" : "weekly"
            let name = bucket["limitName"] as? String
            let reset = ((window["resetsAt"] as? NSNumber)?.doubleValue).flatMap {
                $0 > 0 && $0 < Date.distantFuture.timeIntervalSince1970 ? Date(timeIntervalSince1970: $0) : nil
            }
            return LimitWindow(id: additionalID.map { "\($0):\(id)" } ?? id,
                               label: additionalID.map { "\(name ?? $0) · \(label)" } ?? label,
                               shortLabel: short, usedPercent: min(100, max(0, used)), resetsAt: reset)
        }
    }

    public static func read(executable: String, environment: [String: String],
                            timeout: TimeInterval = 20, profile: SeatbeltProfile? = nil) throws -> CodexUsage {
        try profile?.verify()
        try Task.checkCancellation()
        let command = [executable, "app-server"]
        let launch = try profile?.restricted(command, agentID: CodexAgent.id) ?? command
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch[0])
        process.arguments = Array(launch.dropFirst())
        process.environment = profile?.environment(environment) ?? environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        defer {
            try? writer.close()
            try? reader.close()
            if exited.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                process.terminate()
                if exited.wait(timeout: .now() + 0.2) == .timedOut, process.isRunning {
                    let pid = process.processIdentifier
                    if pid > 0 { kill(pid, SIGKILL) }
                }
            }
        }

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        func reply(to id: Int) throws -> [String: Any] {
            while true {
                try Task.checkCancellation()
                while let end = buffer.firstIndex(of: 0x0a) {
                    let line = buffer[..<end]
                    buffer.removeSubrange(...end)
                    guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          message["id"] as? Int == id else { continue }
                    if let result = message["result"] as? [String: Any] { return result }
                    if let error = message["error"] as? [String: Any],
                       let text = error["message"] as? String,
                       text.localizedCaseInsensitiveContains("authentication required") {
                        throw Failure.signInRequired
                    }
                    throw Failure.unavailable
                }
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { throw Failure.timedOut }
                var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&fd, 1, Int32(min(remaining * 1000, 200)))
                if ready < 0 && errno == EINTR { continue }
                if ready == 0 { continue }
                guard ready > 0 else { throw Failure.unavailable }
                let count = Darwin.read(fd.fd, &chunk, chunk.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0, buffer.count + count <= 1_048_576 else { throw Failure.unavailable }
                buffer.append(contentsOf: chunk.prefix(count))
            }
        }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        var initialize = try JSONSerialization.data(withJSONObject: [
            "id": 1, "method": "initialize", "params": ["clientInfo": ["name": "Artel", "version": version]]
        ])
        initialize.append(0x0a)
        try writer.write(contentsOf: initialize)
        _ = try reply(to: 1)
        let initialized = #"{"method":"initialized"}"#
        let request = #"{"id":2,"method":"account/rateLimits/read"}"#
        try Task.checkCancellation()
        try writer.write(contentsOf: Data((initialized + "\n" + request + "\n").utf8))
        return try parseUsage(reply(to: 2))
    }
}
