import Foundation

public struct ProjectDoc: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case description, spec, context
        public var title: String {
            switch self {
            case .description: "Description"
            case .spec: "Specs"
            case .context: "Context"
            }
        }
    }

    public var kind: Kind
    public var path: String
    public var linked: Bool
    public var exists: Bool

    public init(kind: Kind, path: String, linked: Bool, exists: Bool) {
        self.kind = kind
        self.path = path
        self.linked = linked
        self.exists = exists
    }

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
}

public enum ProjectDocs {
    public static let specFolders = ["docs", "specs", "spec"]
    public static let claudeMD = "CLAUDE.md"
    static let importRE = try! NSRegularExpression(pattern: #"(?<![\w/@.])@([\w./-]+)"#)
    static let linkRE = try! NSRegularExpression(pattern: #"(?<!!)\[[^\]\n]*\]\(([^)\s]+)\)"#)
    static let inlineCodeRE = try! NSRegularExpression(pattern: #"`[^`\n]+`"#)

    public static func linkImports(in text: String) -> String {
        let linked = Set(linkedPaths(in: text))
        guard !linked.isEmpty else { return text }
        var inFence = false
        let lines = text.components(separatedBy: "\n")
        var out: [String] = []
        out.reserveCapacity(lines.count)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                out.append(line)
                continue
            }
            if inFence {
                out.append(line)
                continue
            }
            out.append(rewriteLineImports(line, linked: linked))
        }
        return out.joined(separator: "\n")
    }

    private static func rewriteLineImports(_ line: String, linked: Set<String>) -> String {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        let codeRanges = inlineCodeRE.matches(in: line, range: full).map(\.range)
        func insideCode(_ range: NSRange) -> Bool {
            codeRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }
        var replacements: [(range: NSRange, value: String)] = []
        var linkSpans: [NSRange] = []
        for m in linkRE.matches(in: line, range: full) {
            guard !insideCode(m.range) else { continue }
            linkSpans.append(m.range)
            let destRange = m.range(at: 1)
            let raw = ns.substring(with: destRange)
            var normalized = raw
            if let hash = normalized.firstIndex(of: "#") { normalized = String(normalized[..<hash]) }
            if normalized.hasPrefix("./") { normalized.removeFirst(2) }
            normalized = (normalized as NSString).standardizingPath
            guard linked.contains(normalized) else { continue }
            let enc = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? normalized
            replacements.append((destRange, "artel-doc:\(enc)"))
        }
        for m in importRE.matches(in: line, range: full) {
            guard !insideCode(m.range) else { continue }
            if linkSpans.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) { continue }
            let pathRange = m.range(at: 1)
            var raw = ns.substring(with: pathRange)
            while raw.hasSuffix(".") || raw.hasSuffix(",") || raw.hasSuffix(":") { raw.removeLast() }
            let normalized = (raw as NSString).standardizingPath
            guard linked.contains(normalized) else { continue }
            let enc = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? normalized
            let fullAtRange = NSRange(location: m.range.location, length: 1 + (raw as NSString).length)
            replacements.append((fullAtRange, "[@\(raw)](artel-doc:\(enc))"))
        }
        guard !replacements.isEmpty else { return line }
        let mutable = NSMutableString(string: line)
        for item in replacements.sorted(by: { $0.range.location > $1.range.location }) {
            mutable.replaceCharacters(in: item.range, with: item.value)
        }
        return mutable as String
    }

    public static func linkedPaths(in text: String) -> [String] {
        var found: [String] = []
        var seen: Set<String> = []
        func add(_ raw: Substring) {
            var p = String(raw)
            if let hash = p.firstIndex(of: "#") { p = String(p[..<hash]) }
            if p.hasPrefix("./") { p.removeFirst(2) }
            while p.hasSuffix(".") || p.hasSuffix(",") || p.hasSuffix(":") { p.removeLast() }
            guard !p.isEmpty, !p.hasPrefix("/"), !p.hasPrefix("~"), !p.contains("://"), !p.hasPrefix("mailto:"),
                  (p as NSString).pathExtension.isEmpty == false else { return }
            let normalized = (p as NSString).standardizingPath
            guard !normalized.hasPrefix(".."), seen.insert(normalized).inserted else { return }
            found.append(normalized)
        }
        var inFence = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); continue }
            if inFence { continue }
            let ns = line as NSString
            for re in [importRE, linkRE] {
                for m in re.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    add(Substring(ns.substring(with: m.range(at: 1))))
                }
            }
        }
        return found
    }

    public static func discover(root: URL) -> [ProjectDoc] {
        let fm = FileManager.default
        func exists(_ p: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(p).path) }
        let linked = importClosure(root: root)
        let linkedSet = Set(linked)

        var docs = [ProjectDoc(kind: .description, path: claudeMD, linked: true, exists: exists(claudeMD))]
        let contextPaths = contextFiles(root: root)
        let contextSet = Set(contextPaths)
        for p in linked where p != claudeMD && !contextSet.contains(p) {
            docs.append(ProjectDoc(kind: .spec, path: p, linked: true, exists: exists(p)))
        }
        for p in markdownFiles(root: root, in: specFolders, depth: 3) where !linkedSet.contains(p) {
            docs.append(ProjectDoc(kind: .spec, path: p, linked: false, exists: true))
        }
        for p in contextPaths {
            docs.append(ProjectDoc(kind: .context, path: p, linked: linkedSet.contains(p), exists: true))
        }
        return docs
    }

    static func importClosure(root: URL, maxDepth: Int = 5) -> [String] {
        var ordered: [String] = []
        var seen: Set<String> = [claudeMD]
        var frontier = [claudeMD]
        for _ in 0..<maxDepth where !frontier.isEmpty {
            var next: [String] = []
            for file in frontier {
                guard let url = url(file, root: root) ?? (file == claudeMD ? root.appendingPathComponent(file) : nil),
                      let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                for p in linkedPaths(in: text) where seen.insert(p).inserted {
                    ordered.append(p)
                    if (p as NSString).pathExtension.lowercased() == "md" { next.append(p) }
                }
            }
            frontier = next
        }
        return ordered
    }

    static func contextFiles(root: URL) -> [String] {
        let fm = FileManager.default
        var out = ["CLAUDE.local.md", ".claude/CLAUDE.md", "AGENTS.md"]
            .filter { fm.fileExists(atPath: root.appendingPathComponent($0).path) }
        out += markdownFiles(root: root, in: [".claude/rules"], depth: 4)
        return out
    }

    static func markdownFiles(root: URL, in folders: [String], depth: Int) -> [String] {
        let fm = FileManager.default
        let resolvedRoot = root.resolvingSymlinksInPath()
        var out: [String] = []
        for folder in folders {
            let base = resolvedRoot.appendingPathComponent(folder).resolvingSymlinksInPath().standardizedFileURL
            let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
            guard let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey],
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in e {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    if e.level >= depth { e.skipDescendants() }
                    continue
                }
                if e.level > depth { continue }
                guard url.pathExtension.lowercased() == "md" else { continue }
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(prefix) else { continue }
                out.append(folder + "/" + String(path.dropFirst(prefix.count)))
            }
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public static func link(_ path: String, into text: String) -> String {
        if linkedPaths(in: text).contains(path) { return text }
        var lines = text.components(separatedBy: "\n")
        let isSpecHeading: (String) -> Bool = { l in
            let t = l.trimmingCharacters(in: .whitespaces).lowercased()
            return t.hasPrefix("#") && (t.contains("spec") || t.contains("documentation"))
        }
        if let h = lines.firstIndex(where: isSpecHeading) {
            var end = h + 1
            while end < lines.count && !lines[end].trimmingCharacters(in: .whitespaces).hasPrefix("#") { end += 1 }
            var insert = end
            while insert > h + 1 && lines[insert - 1].trimmingCharacters(in: .whitespaces).isEmpty { insert -= 1 }
            lines.insert("- @\(path)", at: insert)
            return lines.joined(separator: "\n")
        }
        var t = text
        while t.hasSuffix("\n") { t.removeLast() }
        return t + "\n\n## Specs\n- @\(path)\n"
    }

    public static func newPath(kind: ProjectDoc.Kind, name: String) -> String? {
        var n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !n.contains(".."), !n.hasPrefix("/") else { return nil }
        if (n as NSString).pathExtension.lowercased() != "md" { n += ".md" }
        switch kind {
        case .description: return claudeMD
        case .spec: return n.contains("/") ? n : "docs/" + n
        case .context: return n.contains("/") ? n : ".claude/rules/" + n
        }
    }

    public static func url(_ path: String, root: URL) -> URL? {
        let url = root.appendingPathComponent(path).standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        return url.path.hasPrefix(rootPath + "/") ? url : nil
    }
}
