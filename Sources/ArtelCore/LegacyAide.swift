import Foundation

public enum LegacyAide {
    public static let bundleID = "dev.aide.Aide"
    public static let projectDirName = ".aide"
    public static let sessionIDEnv = "AIDE_SESSION_ID"
    public static let socketEnv = "AIDE_SOCKET"
    public static let eventsDirEnv = "AIDE_EVENTS_DIR"

    static let dataDirName = "Aide"
    static let hookBinaryName = "aide-hook"
    static let tmuxSocketName = "aide"
    static let tmuxSessionPrefix = "aide-"
    static let kimiConfigBegin = "# >>> aide"
    static let kimiConfigEnd = "# <<< aide"
    static let historyActor = "aide"
    static let renamedKeys = ["aideSessionID": "artelSessionID", "storeAideInGit": "storeArtelInGit"]

    @discardableResult
    public static func migrateDataDirectory() -> Bool {
        guard !AppPaths.isOverridden else { return false }
        let new = AppPaths.root
        return migrateDataDirectory(from: new.deletingLastPathComponent().appendingPathComponent(dataDirName), to: new)
    }

    static func migrateDataDirectory(from old: URL, to new: URL) -> Bool {
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: new.path)) == nil,
              (try? fm.attributesOfItem(atPath: old.path))?[.type] as? FileAttributeType == .typeDirectory else { return false }
        do {
            try fm.moveItem(at: old, to: new)
        } catch {
            return false
        }
        try? fm.createSymbolicLink(atPath: old.path, withDestinationPath: new.lastPathComponent)
        return true
    }

    public static func adoptTmuxServer(_ tmux: Tmux, dataRoot: URL? = AppPaths.isOverridden ? nil : AppPaths.root) -> Tmux {
        guard let dataRoot, tmux.socketName == Tmux.defaultSocketName else { return tmux }
        let socket = tmuxSocketDirectory(environment: tmux.environment) + "/" + tmuxSocketName
        guard HookSocket.isListening(socket) else {
            removeLeftovers(dataRoot: dataRoot)
            return tmux
        }
        let legacy = Tmux(executable: tmux.executable, configFile: tmux.configFile, environment: tmux.environment,
                          socketName: tmuxSocketName)
        for name in legacy.listSessions() where name.hasPrefix(tmuxSessionPrefix) {
            legacy.rename(name, to: Tmux.sessionPrefix + name.dropFirst(tmuxSessionPrefix.count))
        }
        return legacy
    }

    private static func removeLeftovers(dataRoot: URL) {
        let fm = FileManager.default
        let oldData = dataRoot.deletingLastPathComponent().appendingPathComponent(dataDirName).path
        if (try? fm.destinationOfSymbolicLink(atPath: oldData)) == dataRoot.lastPathComponent {
            try? fm.removeItem(atPath: oldData)
        }
        try? fm.removeItem(at: dataRoot.appendingPathComponent("bin").appendingPathComponent(hookBinaryName))
    }

    static func tmuxSocketDirectory(environment: [String: String]) -> String {
        let base = environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        return (base as NSString).appendingPathComponent("tmux-\(getuid())")
    }

    static func keyDecodingStrategy() -> JSONDecoder.KeyDecodingStrategy {
        .custom { path in
            let key = path[path.count - 1]
            guard let renamed = renamedKeys[key.stringValue] else { return key }
            return RenamedKey(stringValue: renamed)
        }
    }

    private struct RenamedKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
