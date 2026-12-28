import Foundation

public enum AppPaths {
    public static var root: URL {
        if let override = homeOverride { return URL(fileURLWithPath: override, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Artel", isDirectory: true)
    }

    public static var isOverridden: Bool { homeOverride != nil }

    private static var homeOverride: String? {
        ProcessInfo.processInfo.environment["ARTEL_HOME"].flatMap { $0.isEmpty ? nil : $0 }
    }

    public static var stateFile: URL { root.appendingPathComponent("state.json") }
    public static var eventsDir: URL { root.appendingPathComponent("events", isDirectory: true) }
    public static var socket: URL {
        let preferred = root.appendingPathComponent("hook.sock")
        if preferred.path.utf8.count < 100 { return preferred }
        var hash: UInt64 = 5381
        for b in root.path.utf8 { hash = (hash &* 33) &+ UInt64(b) }
        return URL(fileURLWithPath: "/tmp/artel-\(getuid())-\(String(hash, radix: 36)).sock")
    }
    public static var tmuxConf: URL { root.appendingPathComponent("tmux.conf") }
    public static var claudeSettings: URL { root.appendingPathComponent("claude-settings.json") }
    public static var binDir: URL { root.appendingPathComponent("bin", isDirectory: true) }
    public static var agentsDir: URL { root.appendingPathComponent("agents", isDirectory: true) }
    public static var hookBinary: URL { binDir.appendingPathComponent("artel-hook") }
    public static var bundledTmux: URL { binDir.appendingPathComponent("tmux") }
    public static var tunnelsFile: URL { root.appendingPathComponent("tunnels.json") }
    public static var obsolete: [URL] { [binDir.appendingPathComponent("aide-mcp"), root.appendingPathComponent("mcp", isDirectory: true)] }

    public static func eventsFile(sessionID: String) -> URL {
        eventsDir.appendingPathComponent("\(sessionID).jsonl")
    }

    public static func ensureDirectories() throws {
        let fm = FileManager.default
        for dir in [root, eventsDir, binDir, agentsDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}

public enum ArtelEnv {
    public static let sessionID = "ARTEL_SESSION_ID"
    public static let terminalID = "ARTEL_TERMINAL_ID"
    public static let socket = "ARTEL_SOCKET"
    public static let eventsDir = "ARTEL_EVENTS_DIR"
    public static let askpassSocket = "ARTEL_ASKPASS_SOCKET"
    public static let askpassToken = "ARTEL_ASKPASS_TOKEN"
}
