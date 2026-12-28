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

public enum FileCompletion {
    public struct Query: Equatable, Sendable {
        public var text: String
        public var range: NSRange

        public init(text: String, range: NSRange) {
            self.text = text
            self.range = range
        }
    }

    static let atRE = try! NSRegularExpression(pattern: #"(?:^|[\s(\{"'`])@([\w./+\-\[\]@]*)$"#)

    public static func query(in text: String, caret: Int) -> Query? {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        let lineStart = ns.lineRange(for: NSRange(location: max(0, caret - 1), length: 0)).location
        let start = caret > 0 && ns.character(at: caret - 1) == 10 ? caret : lineStart
        let line = ns.substring(with: NSRange(location: start, length: caret - start))
        let lns = line as NSString
        let full = NSRange(location: 0, length: lns.length)
        guard let m = atRE.firstMatch(in: line, range: full) else { return nil }
        let argRange = m.range(at: 1)
        let atLocation = argRange.location - 1
        let replaceRange = NSRange(location: start + atLocation, length: argRange.length + 1)
        return Query(text: lns.substring(with: argRange), range: replaceRange)
    }

    public static func candidates(_ query: Query, files: [String], limit: Int = 30) -> [DocsCompletion.Candidate] {
        let q = query.text.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            var out: [DocsCompletion.Candidate] = []
            out.reserveCapacity(limit)
            for path in files {
                if path.hasPrefix(".artel/") || path.hasPrefix(".aide/") { continue }
                let name = (path as NSString).lastPathComponent
                out.append(DocsCompletion.Candidate(title: name, path: path, insertion: "@\(path)"))
                if out.count >= limit { break }
            }
            return out
        }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let bucketCap = limit * 4
        var rank0: [(path: String, name: String)] = []
        var rank1: [(path: String, name: String)] = []
        var rank2: [(path: String, name: String)] = []
        for path in files {
            if path.hasPrefix(".artel/") || path.hasPrefix(".aide/") { continue }
            let name = (path as NSString).lastPathComponent
            if name.range(of: q, options: [opts, .anchored]) != nil {
                if rank0.count < bucketCap { rank0.append((path, name)) }
            } else if rank0.count < limit, name.range(of: q, options: opts) != nil {
                if rank1.count < bucketCap { rank1.append((path, name)) }
            } else if rank0.count + rank1.count < limit, path.range(of: q, options: opts) != nil {
                if rank2.count < bucketCap { rank2.append((path, name)) }
            }
        }
        let order: ((path: String, name: String), (path: String, name: String)) -> Bool = { a, b in
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            return a.path.caseInsensitiveCompare(b.path) == .orderedAscending
        }
        rank0.sort(by: order)
        var picked = Array(rank0.prefix(limit))
        if picked.count < limit {
            rank1.sort(by: order)
            picked += rank1.prefix(limit - picked.count)
        }
        if picked.count < limit {
            rank2.sort(by: order)
            picked += rank2.prefix(limit - picked.count)
        }
        return picked.map { item in
            DocsCompletion.Candidate(title: item.name, path: item.path, insertion: "@\(item.path)")
        }
    }
}
