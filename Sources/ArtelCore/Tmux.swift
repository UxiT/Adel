import Foundation

public struct Tmux: Sendable {
    public static let defaultSocketName = "artel"
    public static let sessionPrefix = "artel-"

    public let executable: String
    public let configFile: URL
    public let environment: [String: String]
    public let socketName: String

    public init(executable: String, configFile: URL = AppPaths.tmuxConf, environment: [String: String],
                socketName: String = Tmux.defaultSocketName) {
        self.executable = executable
        self.configFile = configFile
        self.environment = environment
        self.socketName = socketName
    }

    var baseArgs: [String] { ["-L", socketName, "-f", configFile.path] }

    @discardableResult
    func tmux(_ args: [String], path: String? = nil) throws -> ProcessResult {
        var client = environment
        if let path { client["PATH"] = path }
        return try Shell.run(executable, baseArgs + args, environment: client, timeout: 10)
    }

    public func version() -> String? {
        guard let r = try? Shell.run(executable, ["-V"], timeout: 5), r.ok else { return nil }
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func listSessions() -> Set<String> {
        guard let r = try? tmux(["list-sessions", "-F", "#{session_name}"]), r.ok else { return [] }
        return Set(r.stdout.split(whereSeparator: \.isNewline).map(String.init))
    }

    public func hasSession(_ name: String) -> Bool {
        (try? tmux(["has-session", "-t", "=\(name)"]))?.ok ?? false
    }

    public static func newSessionArgs(name: String, cwd: String, env: [String: String], command: [String]) -> [String] {
        var args = ["new-session", "-d", "-s", name, "-c", cwd, "-x", "200", "-y", "50"]
        for (k, v) in env.sorted(by: { $0.key < $1.key }) { args += ["-e", "\(k)=\(v)"] }
        return args + ["--"] + command
    }

    private static let waitForClientAndExec: String = {
        let checks = ["0.02", "0.04", "0.08", "0.16", "0.32"].map { delay in
            #"if-shell -F -t "$TMUX_PANE" '#{==:#{session_attached},0}' 'run-shell -d \#(delay)'"#
        }.joined(separator: #" \; "#)
        return """
        "$0" \(checks)
        exec "$@"
        """
    }()

    public func newSession(name: String, cwd: String, env: [String: String], command: [String],
                           waitForClient: Bool = false) throws {
        let launch = waitForClient ? ["/bin/sh", "-c", Self.waitForClientAndExec, executable] + command : command
        let r = try tmux(Self.newSessionArgs(name: name, cwd: cwd, env: env, command: launch), path: env["PATH"])
        guard r.ok else { throw ArtelError.tmux(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    public func paste(_ text: String, into name: String, submit: Bool) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("artel-paste-\(UUID().uuidString)")
        try text.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let buffer = "artel-\(UUID().uuidString.prefix(8))"
        var r = try tmux(["load-buffer", "-b", buffer, file.path])
        guard r.ok else { throw ArtelError.tmux(r.stderr) }
        r = try tmux(["paste-buffer", "-p", "-d", "-b", buffer, "-t", "=\(name):"])
        guard r.ok else { throw ArtelError.tmux(r.stderr) }
        if submit {
            usleep(300_000)
            try sendKeys(["Enter"], to: name)
        }
    }

    public func sendLine(_ line: String, to name: String) throws {
        let r = try tmux(["send-keys", "-t", "=\(name):", "-l", line])
        guard r.ok else { throw ArtelError.tmux(r.stderr) }
        usleep(150_000)
        try sendKeys(["Enter"], to: name)
    }

    public func pasteAsync(_ text: String, into name: String, submit: Bool) async throws {
        try await runOnBackground {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("artel-paste-\(UUID().uuidString)")
            try text.write(to: file, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: file) }
            let buffer = "artel-\(UUID().uuidString.prefix(8))"
            var r = try self.tmux(["load-buffer", "-b", buffer, file.path])
            guard r.ok else { throw ArtelError.tmux(r.stderr) }
            r = try self.tmux(["paste-buffer", "-p", "-d", "-b", buffer, "-t", "=\(name):"])
            guard r.ok else { throw ArtelError.tmux(r.stderr) }
        }
        if submit {
            try await Task.sleep(for: .milliseconds(300))
            try await runOnBackground {
                try self.sendKeys(["Enter"], to: name)
            }
        }
    }

    public func sendLineAsync(_ line: String, to name: String) async throws {
        try await runOnBackground {
            let r = try self.tmux(["send-keys", "-t", "=\(name):", "-l", line])
            guard r.ok else { throw ArtelError.tmux(r.stderr) }
        }
        try await Task.sleep(for: .milliseconds(150))
        try await runOnBackground {
            try self.sendKeys(["Enter"], to: name)
        }
    }

    private func runOnBackground<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func sendKeys(_ keys: [String], to name: String) throws {
        let r = try tmux(["send-keys", "-t", "=\(name):"] + keys)
        guard r.ok else { throw ArtelError.tmux(r.stderr) }
    }

    public func currentCommand(_ name: String) -> String? {
        guard let r = try? tmux(["display-message", "-p", "-t", "=\(name):", "#{pane_current_command}"]), r.ok else { return nil }
        let command = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return command.isEmpty ? nil : command
    }

    public func currentDirectory(_ name: String) -> String? {
        guard let r = try? tmux(["display-message", "-p", "-t", "=\(name):", "#{pane_current_path}"]), r.ok else { return nil }
        let directory = r.stdout.trimmingCharacters(in: .newlines)
        return directory.hasPrefix("/") ? directory : nil
    }

    public func currentDirectories() -> [String: String] {
        let format = "#{session_name}:#{pane_current_path}"
        guard let r = try? tmux(["-u", "list-sessions", "-F", format]), r.ok else { return [:] }
        var directories: [String: String] = [:]
        for line in r.stdout.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[1].hasPrefix("/") else { continue }
            directories[String(parts[0])] = String(parts[1])
        }
        return directories
    }

    public func captureVisiblePane(_ name: String) -> String? {
        guard let r = try? tmux(["capture-pane", "-p", "-t", "=\(name):"]), r.ok else { return nil }
        return r.stdout
    }

    public func kill(_ name: String) {
        _ = try? tmux(["kill-session", "-t", "=\(name)"])
    }

    public func rename(_ name: String, to newName: String) {
        _ = try? tmux(["rename-session", "-t", "=\(name)", newName])
    }

    public func clearHistory(_ name: String) {
        _ = try? tmux(["clear-history", "-t", "=\(name):"])
    }

    public func searchHistory(_ query: String, in name: String) {
        _ = try? tmux(["copy-mode", "-t", "=\(name):"])
        if !query.isEmpty {
            _ = try? tmux(["send-keys", "-t", "=\(name):", "-X", "search-backward", query])
        }
    }

    public func attachEnvironment(ghosttyTerminfo: URL?) -> [String: String] {
        var env = environment
        if let ghosttyTerminfo {
            env["TERM"] = "xterm-ghostty"
            env["TERMINFO"] = ghosttyTerminfo.path
        } else {
            env["TERM"] = "xterm-256color"
        }
        env["COLORTERM"] = "truecolor"
        return env
    }

    public func attachArgs(_ name: String) -> [String] {
        baseArgs + ["-T", "RGB,extkeys,clipboard,hyperlinks", "attach-session", "-t", "=\(name)"]
    }

    private static let imagePassthrough = ["set", "-g", "allow-passthrough", "all"]

    public static let config = """
    set -g status off
    set -g mouse on
    set -g escape-time 0
    set -g history-limit 50000
    set -g focus-events on
    set -g extended-keys on
    set -g extended-keys-format csi-u
    \(imagePassthrough.joined(separator: " "))
    set -g set-clipboard on
    set -g default-terminal "tmux-256color"
    set -as terminal-features ",xterm-256color:RGB:extkeys:clipboard"
    set -ga update-environment "COLORTERM"
    set -ga update-environment "TERM_PROGRAM"
    set -g window-size latest
    set -g aggressive-resize on
    set -g destroy-unattached off
    set -g exit-empty off
    """

    public static func writeConfig(to url: URL = AppPaths.tmuxConf, updating server: Tmux? = nil) throws {
        try config.write(to: url, atomically: true, encoding: .utf8)
        if let server { _ = try? server.tmux(imagePassthrough) }
    }
}

public enum ArtelError: LocalizedError, Equatable {
    case tmux(String)
    case toolMissing(String)
    case invalidProject(String)
    case git(String)

    public var errorDescription: String? {
        switch self {
        case .tmux(let msg): "tmux: \(msg)"
        case .toolMissing(let tool): "\(tool) not found"
        case .invalidProject(let msg): msg
        case .git(let msg): "git: \(msg)"
        }
    }
}
