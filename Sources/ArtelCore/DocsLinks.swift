import Foundation

public enum DocsLinks {
    static let inlineRE = try! NSRegularExpression(pattern: #"\]\(\s*(<[^>\n]+>|[^)\s]+)(\s+"[^"\n]*")?\s*\)"#)
    static let referenceRE = try! NSRegularExpression(pattern: #"(?m)^ {0,3}\[[^\]\n]+\]:\s*(<[^>\n]+>|\S+)"#)
    static let importRE = try! NSRegularExpression(pattern: #"(?<![\w/@.])@([\w./-]+)"#)

    public static func directory(of path: String) -> String {
        let d = (path as NSString).deletingLastPathComponent
        return d == "." ? "" : d
    }

    public static func relative(from fromDir: String, to target: String) -> String {
        let a = fromDir.split(separator: "/").map(String.init)
        let b = target.split(separator: "/").map(String.init)
        var i = 0
        while i < a.count && i < b.count - 1 && a[i] == b[i] { i += 1 }
        let up = Array(repeating: "..", count: a.count - i)
        return (up + b[i...]).joined(separator: "/")
    }

    public static func resolve(_ target: String, fromPage page: String) -> String? {
        var t = target
        if t.hasPrefix("<") && t.hasSuffix(">") { t = String(t.dropFirst().dropLast()) }
        if let hash = t.firstIndex(of: "#") { t = String(t[..<hash]) }
        if let q = t.firstIndex(of: "?") { t = String(t[..<q]) }
        guard !t.isEmpty, !t.hasPrefix("/"), !t.hasPrefix("~"), !t.contains(":") else { return nil }
        t = t.removingPercentEncoding ?? t
        let dir = directory(of: page)
        var parts = dir.split(separator: "/").map(String.init)
        for comp in t.split(separator: "/", omittingEmptySubsequences: true) {
            switch comp {
            case ".": continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default: parts.append(String(comp))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    public static func target(_ target: String, fromPage page: String) -> String {
        let rel = relative(from: directory(of: page), to: target)
        return rel.contains(" ") ? "<\(rel)>" : rel
    }

    public static func moved(_ path: String, from: String, to: String) -> String? {
        if path == from { return to }
        if path.hasPrefix(from + "/") { return to + path.dropFirst(from.count) }
        return nil
    }

    public static func rewrite(_ text: String, oldPage: String, newPage: String, imports: Bool = false,
                               map: (String) -> String?) -> String {
        var out = ""
        var inFence = false
        let lines = text.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle() }
            var l = line
            if !inFence && !(trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")) {
                l = rewriteLine(line, oldPage: oldPage, newPage: newPage, map: map)
                if imports { l = rewriteImports(l, map: map) }
            }
            out += l
            if i < lines.count - 1 { out += "\n" }
        }
        return out
    }

    static func rewriteLine(_ line: String, oldPage: String, newPage: String, map: (String) -> String?) -> String {
        var result = line
        for re in [inlineRE, referenceRE] {
            let ns = result as NSString
            let matches = re.matches(in: result, range: NSRange(location: 0, length: ns.length))
            var s = result
            for m in matches.reversed() {
                let r = m.range(at: 1)
                let raw = ns.substring(with: r)
                guard let resolved = resolve(raw, fromPage: oldPage) else { continue }
                let newTarget = map(resolved) ?? resolved
                if newTarget == resolved && directory(of: oldPage) == directory(of: newPage) { continue }
                var bare = raw
                if bare.hasPrefix("<") && bare.hasSuffix(">") { bare = String(bare.dropFirst().dropLast()) }
                let anchor = bare.firstIndex(of: "#").map { String(bare[$0...]) } ?? ""
                var written = relative(from: directory(of: newPage), to: newTarget)
                if bare.contains("%20") { written = written.replacingOccurrences(of: " ", with: "%20") }
                written += anchor
                if written.contains(" ") { written = "<\(written)>" }
                guard written != raw else { continue }
                let range = Range(r, in: s)!
                s.replaceSubrange(range, with: written)
            }
            result = s
        }
        return result
    }

    static func rewriteImports(_ line: String, map: (String) -> String?) -> String {
        let ns = line as NSString
        var s = line
        for m in importRE.matches(in: line, range: NSRange(location: 0, length: ns.length)).reversed() {
            var p = ns.substring(with: m.range(at: 1))
            while p.hasSuffix(".") || p.hasSuffix(",") || p.hasSuffix(":") { p.removeLast() }
            guard let to = map(p) else { continue }
            let r = NSRange(location: m.range(at: 1).location, length: (p as NSString).length)
            s.replaceSubrange(Range(r, in: s)!, with: to)
        }
        return s
    }

    @discardableResult
    public static func move(_ from: String, to: String, root: URL, files: [String], importFiles: Set<String> = []) throws -> [String] {
        guard from != to else { return [] }
        let fm = FileManager.default
        let src = root.appendingPathComponent(from)
        let dst = root.appendingPathComponent(to)
        guard !fm.fileExists(atPath: dst.path) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: to])
        }
        guard !to.hasPrefix(from + "/") else { throw CocoaError(.fileWriteInvalidFileName) }
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: src, to: dst)
        let map: (String) -> String? = { moved($0, from: from, to: to) }
        var changed: [String] = []
        for old in files {
            let now = map(old) ?? old
            let url = root.appendingPathComponent(now)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let new = rewrite(text, oldPage: old, newPage: now, imports: importFiles.contains(old), map: map)
            if new != text {
                try new.write(to: url, atomically: true, encoding: .utf8)
                changed.append(now)
            }
        }
        return changed
    }
}

public enum DocsSearch {
    public struct Hit: Identifiable, Hashable, Sendable {
        public var path: String
        public var title: String
        public var line: Int
        public var snippet: String
        public var matches: Int
        public var id: String { path }
    }

    public static func search(_ query: String, pages: [(path: String, title: String, text: String)]) -> [Hit] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var hits: [(Hit, Int)] = []
        for page in pages {
            let firstWord = words[0]
            let firstInTitle = page.title.range(of: firstWord, options: opts) != nil
            let firstInText = firstInTitle ? nil : page.text.range(of: firstWord, options: opts)
            guard firstInTitle || firstInText != nil else { continue }

            var titleWords = firstInTitle ? 1 : 0
            var firstTextMatches = [Range<String.Index>?](repeating: nil, count: words.count)
            var searchedText = [Bool](repeating: false, count: words.count)
            if !firstInTitle {
                searchedText[0] = true
                firstTextMatches[0] = firstInText
            }

            var allMatched = true
            for i in 1..<words.count {
                let w = words[i]
                if page.title.range(of: w, options: opts) != nil {
                    titleWords += 1
                } else if let r = page.text.range(of: w, options: opts) {
                    searchedText[i] = true
                    firstTextMatches[i] = r
                } else {
                    allMatched = false
                    break
                }
            }
            guard allMatched else { continue }

            var earliestMatch: String.Index?
            var count = 0
            for i in 0..<words.count {
                let w = words[i]
                let firstRange = searchedText[i] ? firstTextMatches[i] : page.text.range(of: w, options: opts)
                if let r = firstRange {
                    if let current = earliestMatch {
                        if r.lowerBound < current { earliestMatch = r.lowerBound }
                    } else {
                        earliestMatch = r.lowerBound
                    }
                    count += 1 + occurrences(of: w, in: page.text, from: r.upperBound, options: opts)
                }
            }

            var lineIndex = 0
            var snippet = ""
            if let matchPos = earliestMatch {
                let utf8 = page.text.utf8
                let matchUTF8 = matchPos.samePosition(in: utf8) ?? utf8.startIndex
                let lineStart: String.Index
                if let prevNL = utf8[..<matchUTF8].lastIndex(of: 0x0A) {
                    lineStart = utf8.index(after: prevNL)
                    var lines = 1
                    var scan = utf8.startIndex
                    while scan < prevNL {
                        if utf8[scan] == 0x0A { lines += 1 }
                        scan = utf8.index(after: scan)
                    }
                    lineIndex = lines
                } else {
                    lineStart = utf8.startIndex
                }
                let lineEnd = utf8[matchUTF8...].firstIndex(of: 0x0A) ?? utf8.endIndex
                snippet = String(decoding: utf8[lineStart..<lineEnd], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                if let limit = snippet.index(snippet.startIndex, offsetBy: 140, limitedBy: snippet.endIndex),
                   limit < snippet.endIndex,
                   let w = words.first, let r = snippet.range(of: w, options: opts) {
                    let start = snippet.index(r.lowerBound, offsetBy: -50, limitedBy: snippet.startIndex) ?? snippet.startIndex
                    snippet = (start == snippet.startIndex ? "" : "…") + String(snippet[start...].prefix(140))
                }
            }
            hits.append((Hit(path: page.path, title: page.title, line: lineIndex, snippet: snippet, matches: count), titleWords))
        }
        return hits.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if a.0.matches != b.0.matches { return a.0.matches > b.0.matches }
            return a.0.title.localizedStandardCompare(b.0.title) == .orderedAscending
        }.map(\.0)
    }

    static func occurrences(of word: String, in text: String, from start: String.Index? = nil, options: String.CompareOptions) -> Int {
        var n = 0
        var range = (start ?? text.startIndex)..<text.endIndex
        while let r = text.range(of: word, options: options, range: range) {
            n += 1
            range = r.upperBound..<text.endIndex
        }
        return n
    }
}

public enum DocsPrompt {
    public struct Fragment: Equatable, Sendable {
        public var firstLine: Int
        public var lastLine: Int
        public var text: String

        public init(firstLine: Int, lastLine: Int, text: String) {
            self.firstLine = firstLine
            self.lastLine = lastLine
            self.text = text
        }
    }

    public static func make(instruction: String, docsFolder: String, page: String?, fragment: Fragment?) -> String {
        let folder = docsFolder.isEmpty ? "the project root" : "`\(docsFolder)/`"
        var out = "We are working on the project documentation in \(folder).\n"
        if let page { out += "Page: `\(page)`.\n" }
        if let fragment, let page {
            let lines = fragment.firstLine == fragment.lastLine ? "line \(fragment.firstLine)"
                : "lines \(fragment.firstLine)–\(fragment.lastLine)"
            out += "\nChange only this fragment of the page (\(lines) of `\(page)`), leave the rest as is:\n\n"
            let fence = fragment.text.contains("```") ? "~~~~" : "```"
            out += "\(fence)markdown\n\(fragment.text.trimmingCharacters(in: .newlines))\n\(fence)\n"
        }
        out += "\nTask: \(instruction.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        out += """

        Documentation rules:
        - Docusaurus-compatible Markdown. Pages are `.md` files in \(folder), sections are subfolders; a section's label goes in `_category_.json` (`{"label": "…", "position": 2}`), page order in `sidebar_position` in the frontmatter.
        - Diagrams as ```mermaid blocks; math as `$…$` and `$$…$$`; admonitions as `:::note`, `:::tip`, `:::info`, `:::warning`, `:::danger` … `:::`.
        - Links between pages are relative paths to `.md` files; put images in `assets/` next to the page.
        - Change only documentation files unless the task explicitly requires otherwise. Don't commit anything.
        """
        return out
    }

    public static func sessionName(page: String?, fragment: Bool) -> String {
        guard let page else { return "Docs" }
        let name = ((page as NSString).lastPathComponent as NSString).deletingPathExtension
        return (fragment ? "Edit: " : "Docs: ") + name
    }
}

extension DocsPrompt {
    public static func fragment(source: String, firstLine: Int?, lastLine: Int?, selectedText: String) -> Fragment {
        let lines = source.components(separatedBy: "\n")
        if let first = firstLine, first >= 0, first < lines.count {
            let end = min(max(lastLine ?? first + 1, first + 1), lines.count)
            var slice = Array(lines[first..<end])
            while slice.count > 1, slice.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { slice.removeLast() }
            return Fragment(firstLine: first + 1, lastLine: first + slice.count, text: slice.joined(separator: "\n"))
        }
        let selected = selectedText.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let probe = selected.first { !$0.isEmpty } ?? ""
        if let start = lines.firstIndex(where: { !probe.isEmpty && $0.contains(probe) }) {
            let end = min(start + max(selected.count, 1), lines.count)
            return Fragment(firstLine: start + 1, lastLine: end, text: lines[start..<end].joined(separator: "\n"))
        }
        return Fragment(firstLine: 1, lastLine: max(lines.count, 1), text: selectedText)
    }

    public static func fragment(source: String, range: NSRange) -> Fragment? {
        let ns = source as NSString
        guard range.length > 0, range.location + range.length <= ns.length else { return nil }
        let lineRange = ns.lineRange(for: range)
        let before = ns.substring(to: lineRange.location)
        let first = before.components(separatedBy: "\n").count
        var text = ns.substring(with: lineRange)
        if text.hasSuffix("\n") { text.removeLast() }
        return Fragment(firstLine: first, lastLine: first + text.components(separatedBy: "\n").count - 1, text: text)
    }
}

public enum DocsCompletion {
    public enum Mode: Sendable { case path, wiki }

    public struct Query: Equatable, Sendable {
        public var mode: Mode
        public var text: String
        public var range: NSRange
    }

    public struct Candidate: Equatable, Sendable {
        public var title: String
        public var path: String
        public var insertion: String
    }

    static let pathRE = try! NSRegularExpression(pattern: #"\]\(([^)\s]*)$"#)
    static let wikiRE = try! NSRegularExpression(pattern: #"\[\[([^\]\n]*)$"#)

    public static func query(in text: String, caret: Int) -> Query? {
        let ns = text as NSString
        guard caret <= ns.length else { return nil }
        let lineStart = ns.lineRange(for: NSRange(location: max(0, caret - 1), length: 0)).location
        let start = caret > 0 && ns.character(at: caret - 1) == 10 ? caret : lineStart
        let line = ns.substring(with: NSRange(location: start, length: caret - start))
        let lns = line as NSString
        let full = NSRange(location: 0, length: lns.length)
        if let m = wikiRE.firstMatch(in: line, range: full) {
            return Query(mode: .wiki, text: lns.substring(with: m.range(at: 1)),
                         range: NSRange(location: start + m.range.location, length: m.range.length))
        }
        if let m = pathRE.firstMatch(in: line, range: full) {
            let r = m.range(at: 1)
            return Query(mode: .path, text: lns.substring(with: r), range: NSRange(location: start + r.location, length: r.length))
        }
        return nil
    }

    public static func candidates(_ query: Query, pages: [(path: String, title: String)], fromPage page: String,
                                  limit: Int = 30) -> [Candidate] {
        let q = query.text.trimmingCharacters(in: .whitespaces)
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return pages.filter { p in
            p.path != page && (q.isEmpty || p.title.range(of: q, options: opts) != nil || p.path.range(of: q, options: opts) != nil
                || DocsLinks.relative(from: DocsLinks.directory(of: page), to: p.path).hasPrefix(q))
        }.prefix(limit).map { p in
            let target = DocsLinks.target(p.path, fromPage: page)
            switch query.mode {
            case .path: return Candidate(title: p.title, path: p.path, insertion: target + ")")
            case .wiki: return Candidate(title: p.title, path: p.path, insertion: "[\(p.title)](\(target))")
            }
        }
    }
}
