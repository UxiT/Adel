import Foundation

public struct FileNode: Identifiable, Hashable, Sendable {
    public var path: String
    public var name: String
    public var children: [FileNode]?

    public var id: String { path }
    public var isDirectory: Bool { children != nil }

    public init(path: String, name: String, children: [FileNode]?) {
        self.path = path
        self.name = name
        self.children = children
    }
}

public enum ProjectFiles {
    public static let maxFiles = 50_000
    static let skippedFolders: Set<String> = [".git", "node_modules", ".build", "build", "DerivedData", ".venv", "venv",
                                              "__pycache__", "target", "dist", ".gradle", ".idea"]

    public static func list(root: URL, git: String?) -> [String] {
        if let git, let r = try? Shell.run(git, ["-C", root.path, "ls-files", "-z", "--cached", "--others",
                                                 "--exclude-standard", "--deduplicate"], timeout: 30), r.ok {
            var excluded: Set<String> = []
            if let deleted = try? Shell.run(git, ["-C", root.path, "ls-files", "-z", "--deleted"], timeout: 30),
               deleted.ok, !deleted.stdout.isEmpty {
                for p in deleted.stdout.split(separator: "\0") {
                    excluded.insert(String(p))
                }
            }
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(".gitmodules").path),
               let staged = try? Shell.run(git, ["-C", root.path, "ls-files", "-z", "--stage"], timeout: 30),
               staged.ok, !staged.stdout.isEmpty {
                for entry in staged.stdout.split(separator: "\0") where entry.hasPrefix("160000 ") {
                    if let tab = entry.firstIndex(of: "\t") {
                        excluded.insert(String(entry[entry.index(after: tab)...]))
                    }
                }
            }
            var out: [String] = []
            for p in r.stdout.split(separator: "\0") {
                if out.count >= maxFiles { break }
                if p.hasSuffix("/") { continue }
                let path = String(p)
                if excluded.contains(path) { continue }
                out.append(path)
            }
            if !out.isEmpty { return out }
        }
        return scan(root: root)
    }

    static func scan(root: URL) -> [String] {
        let fm = FileManager.default
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var out: [String] = []
        for case let url as URL in e {
            if out.count >= maxFiles { break }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                if skippedFolders.contains(url.lastPathComponent) { e.skipDescendants() }
                continue
            }
            if url.lastPathComponent == ".DS_Store" { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            out.append(String(path.dropFirst(prefix.count)))
        }
        return out
    }

    public static func tree(_ paths: [String]) -> [FileNode] {
        final class Dir {
            var dirs: [String: Dir] = [:]
            var files: Set<String> = []
        }
        let root = Dir()
        for path in paths {
            let parts = path.split(separator: "/").map(String.init)
            guard let file = parts.last, !parts.contains(".."), !parts.contains(".") else { continue }
            var dir = root
            for part in parts.dropLast() {
                if let d = dir.dirs[part] { dir = d } else { let d = Dir(); dir.dirs[part] = d; dir = d }
            }
            if dir.dirs[file] == nil { dir.files.insert(file) }
        }
        func order(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        func nodes(_ dir: Dir, prefix: String) -> [FileNode] {
            let folders = dir.dirs.keys.sorted(by: order).map { name -> FileNode in
                let path = prefix + name
                return FileNode(path: path, name: name, children: nodes(dir.dirs[name]!, prefix: path + "/"))
            }
            let files = dir.files.subtracting(dir.dirs.keys).sorted(by: order).map {
                FileNode(path: prefix + $0, name: $0, children: nil)
            }
            return folders + files
        }
        return nodes(root, prefix: "")
    }

    public static func ancestors(of path: String) -> [String] {
        let parts = path.split(separator: "/").dropLast()
        return parts.indices.map { parts[...$0].joined(separator: "/") }
    }
}
