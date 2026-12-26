import Foundation

public struct FileDiff: Equatable, Identifiable, Sendable {
    public var id: String { path }
    public var path: String
    public enum Kind: String, Sendable { case added, modified, deleted, renamed }
    public var kind: Kind
    public var additions: Int
    public var deletions: Int
    public var patch: String
}

public struct ChangeSummary: Equatable, Sendable {
    public var filesChanged: Int
    public var added: Int
    public var modified: Int
    public var deleted: Int
    public var renamed: Int
    public var additions: Int
    public var deletions: Int
    public var commitsAhead: Int

    public init(filesChanged: Int, added: Int, modified: Int, deleted: Int, renamed: Int,
                additions: Int, deletions: Int, commitsAhead: Int = 0) {
        self.filesChanged = filesChanged
        self.added = added
        self.modified = modified
        self.deleted = deleted
        self.renamed = renamed
        self.additions = additions
        self.deletions = deletions
        self.commitsAhead = commitsAhead
    }

    public static func from(_ files: [FileDiff], commitsAhead: Int = 0) -> ChangeSummary {
        var added = 0, modified = 0, deleted = 0, renamed = 0
        var additions = 0, deletions = 0
        for file in files {
            switch file.kind {
            case .added: added += 1
            case .modified: modified += 1
            case .deleted: deleted += 1
            case .renamed: renamed += 1
            }
            additions += file.additions
            deletions += file.deletions
        }
        return ChangeSummary(filesChanged: files.count, added: added, modified: modified,
                             deleted: deleted, renamed: renamed, additions: additions,
                             deletions: deletions, commitsAhead: max(0, commitsAhead))
    }
}

extension Git {

    public static let maxUntrackedFiles = 100
    public static let maxUntrackedFileBytes = 256 * 1024
    private static let binaryProbeBytes = 8 * 1024

    public func taskDiff(worktree: String, base: String) throws -> [FileDiff] {
        let mb = try git(["merge-base", "HEAD", base], in: worktree)
        try check(mb, "git merge-base")
        let baseCommit = mb.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let tracked = try git(["diff", "--no-color", "--no-ext-diff", "-M", baseCommit], in: worktree)
        try check(tracked, "git diff")
        var files = Self.parseUnifiedDiff(tracked.stdout)
        files += try untrackedDiffs(in: worktree)
        return files.sorted { $0.path < $1.path }
    }

    public func workingDiff(repo: String) throws -> [FileDiff] {
        var files: [FileDiff] = []
        if hasCommits(repo) {
            let tracked = try git(["diff", "--no-color", "--no-ext-diff", "-M", "HEAD"], in: repo)
            try check(tracked, "git diff")
            files = Self.parseUnifiedDiff(tracked.stdout)
        }
        files += try untrackedDiffs(in: repo)
        return files.sorted { $0.path < $1.path }
    }

    private func untrackedDiffs(in dir: String) throws -> [FileDiff] {
        let untracked = try git(["ls-files", "-z", "--others", "--exclude-standard"], in: dir)
        guard untracked.ok, !untracked.stdout.isEmpty else { return [] }
        let paths = untracked.stdout.split(separator: "\0").map(String.init)
        let root = URL(fileURLWithPath: dir, isDirectory: true)
        var out: [FileDiff] = []
        out.reserveCapacity(min(paths.count, Self.maxUntrackedFiles))
        for path in paths.prefix(Self.maxUntrackedFiles) {
            if let diff = Self.synthesizeUntrackedDiff(root: root, path: path) {
                out.append(diff)
            }
        }
        return out
    }

    static func synthesizeUntrackedDiff(root: URL, path: String) -> FileDiff? {
        let fm = FileManager.default
        let url = root.appendingPathComponent(path)
        guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return nil }
        let fileType = attrs[.type] as? FileAttributeType
        if fileType == .typeSymbolicLink {
            guard let target = try? fm.destinationOfSymbolicLink(atPath: url.path) else { return nil }
            let patch = """
            diff --git a/\(path) b/\(path)
            new file mode 120000
            --- /dev/null
            +++ b/\(path)
            @@ -0,0 +1,1 @@
            +\(target)
            \\ No newline at end of file
            """
            return FileDiff(path: path, kind: .added, additions: 1, deletions: 0, patch: patch)
        }
        guard fileType == .typeRegular else { return nil }
        let perms = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
        let mode = (perms & 0o111) != 0 ? "100755" : "100644"
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        if size == 0 {
            let patch = """
            diff --git a/\(path) b/\(path)
            new file mode \(mode)
            --- /dev/null
            +++ b/\(path)
            """
            return FileDiff(path: path, kind: .added, additions: 0, deletions: 0, patch: patch)
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let probe = try? handle.read(upToCount: binaryProbeBytes) else { return nil }
        if probe.contains(0x00) {
            let patch = """
            diff --git a/\(path) b/\(path)
            new file mode \(mode)
            Binary files /dev/null and b/\(path) differ
            """
            return FileDiff(path: path, kind: .added, additions: 0, deletions: 0, patch: patch)
        }
        if size > Int64(maxUntrackedFileBytes) {
            let kb = max(1, (size + 1023) / 1024)
            let patch = """
            diff --git a/\(path) b/\(path)
            new file mode \(mode)
            --- /dev/null
            +++ b/\(path)
            @@ -0,0 +1,0 @@
            \\ File too large to preview (\(kb) KB)
            """
            return FileDiff(path: path, kind: .added, additions: 0, deletions: 0, patch: patch)
        }
        var data = probe
        if Int64(probe.count) < size {
            let remaining = Int(size) - probe.count
            if let rest = try? handle.read(upToCount: remaining), !rest.isEmpty {
                data.append(rest)
            }
        }
        guard !data.isEmpty else {
            let patch = """
            diff --git a/\(path) b/\(path)
            new file mode \(mode)
            --- /dev/null
            +++ b/\(path)
            """
            return FileDiff(path: path, kind: .added, additions: 0, deletions: 0, patch: patch)
        }
        let endsWithNewline = data.last == 0x0A
        let body = endsWithNewline ? data.dropLast() : data[...]
        let rawLines = body.split(separator: 0x0A, omittingEmptySubsequences: false)
        let count = rawLines.count
        var patch = ""
        patch.reserveCapacity(data.count + count + 128 + path.count * 3)
        patch += "diff --git a/\(path) b/\(path)\nnew file mode \(mode)\n--- /dev/null\n+++ b/\(path)\n@@ -0,0 +1,\(count) @@\n"
        for (i, line) in rawLines.enumerated() {
            patch.append("+")
            patch.append(String(decoding: line, as: UTF8.self))
            if i + 1 < count { patch.append("\n") }
        }
        if !endsWithNewline {
            patch += "\n\\ No newline at end of file"
        }
        return FileDiff(path: path, kind: .added, additions: count, deletions: 0, patch: patch)
    }

    public func commitsAhead(in dir: String, base: String) -> Int {
        guard let r = try? git(["rev-list", "--count", "\(base)..HEAD"], in: dir), r.ok else { return 0 }
        return Int(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    public func quickChangeCount(in dir: String) -> Int {
        guard let r = try? git(["status", "--porcelain"], in: dir), r.ok else { return 0 }
        return r.stdout.split(whereSeparator: \.isNewline).count
    }

    public static func parseUnifiedDiff(_ text: String) -> [FileDiff] {
        var out: [FileDiff] = []
        var current: [Substring] = []
        func flush() {
            guard let header = current.first else { return }
            var path = ""
            var kind = FileDiff.Kind.modified
            var add = 0, del = 0
            if let range = header.range(of: " b/", options: .backwards) { path = String(header[range.upperBound...]) }
            for line in current.dropFirst() {
                if line.hasPrefix("new file mode") { kind = .added }
                else if line.hasPrefix("deleted file mode") { kind = .deleted }
                else if line.hasPrefix("rename to ") { kind = .renamed; path = String(line.dropFirst("rename to ".count)) }
                else if line.hasPrefix("+++ b/") { path = String(line.dropFirst(6)) }
                else if line.hasPrefix("+") && !line.hasPrefix("+++") { add += 1 }
                else if line.hasPrefix("-") && !line.hasPrefix("---") { del += 1 }
            }
            out.append(FileDiff(path: path, kind: kind, additions: add, deletions: del,
                                patch: current.joined(separator: "\n")))
            current = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") { flush() }
            if !current.isEmpty || line.hasPrefix("diff --git ") { current.append(line) }
        }
        flush()
        return out
    }

    public func removeWorktree(repo: String, path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else {
            _ = try? git(["worktree", "prune"], in: repo)
            return
        }
        try check(git(["worktree", "remove", "--force", path], in: repo), "git worktree remove")
    }

    public func deleteBranch(repo: String, branch: String, force: Bool) throws {
        try check(git(["branch", force ? "-D" : "-d", branch], in: repo), "git branch -d")
    }
}
