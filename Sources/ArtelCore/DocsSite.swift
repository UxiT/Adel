import Foundation

public struct DocsNode: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case page, diagram, category }

    public var kind: Kind
    public var path: String
    public var title: String
    public var position: Double?
    public var indexPath: String?
    public var children: [DocsNode]?

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var isCategory: Bool { kind == .category }

    public init(kind: Kind, path: String, title: String, position: Double? = nil, indexPath: String? = nil,
                children: [DocsNode]? = nil) {
        self.kind = kind
        self.path = path
        self.title = title
        self.position = position
        self.indexPath = indexPath
        self.children = children
    }
}

public enum DocsSite {
    public static let pageExtensions: Set<String> = ["md", "mdx", "markdown"]
    public static let diagramExtension = "excalidraw"
    public static let candidates = ["docs", "documentation", "website/docs", "doc"]
    public static let defaultFolder = "docs"

    public static func isPage(_ path: String) -> Bool {
        pageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    public static func isDiagram(_ path: String) -> Bool {
        (path as NSString).pathExtension.lowercased() == diagramExtension
    }

    public static func detect(root: URL) -> String? {
        let fm = FileManager.default
        func isDir(_ p: String) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: root.appendingPathComponent(p).path, isDirectory: &d) && d.boolValue
        }
        for site in ["", "website/"] {
            let configs = ["js", "ts", "mjs", "cjs"].map { "\(site)docusaurus.config.\($0)" }
            if configs.contains(where: { fm.fileExists(atPath: root.appendingPathComponent($0).path) }), isDir(site + "docs") {
                return site + "docs"
            }
        }
        return candidates.first(where: isDir)
    }

    public static func normalizeFolder(_ raw: String, root: URL) -> String? {
        var p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let rootPath = root.standardizedFileURL.path
        if p.hasPrefix("/") {
            let std = URL(fileURLWithPath: p).standardizedFileURL.path
            guard std == rootPath || std.hasPrefix(rootPath + "/") else { return nil }
            p = String(std.dropFirst(rootPath.count))
        }
        p = (p as NSString).standardizingPath
        while p.hasPrefix("/") { p.removeFirst() }
        while p.hasSuffix("/") { p.removeLast() }
        if p == "." { p = "" }
        guard !p.hasPrefix(".."), !p.contains("/../") else { return nil }
        return p
    }

    public static func tree(root: URL, folder: String) -> [DocsNode] {
        var cache: [String: (mtime: Date?, text: String)] = [:]
        return tree(root: root, folder: folder, textCache: &cache)
    }

    public static func tree(root: URL, folder: String,
                            textCache: inout [String: (mtime: Date?, text: String)]) -> [DocsNode] {
        let base = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
        let existingCache = textCache
        var nextCache: [String: (mtime: Date?, text: String)] = [:]
        let result = children(of: base, rel: folder, depth: 0, folderName: nil,
                              existingCache: existingCache, nextCache: &nextCache)
        textCache = nextCache
        return result.nodes
    }

    private struct IndexMeta {
        var path: String
        var sidebarLabel: String?
        var position: Double?
    }

    private static func readPageText(at url: URL, path: String,
                                     existingCache: [String: (mtime: Date?, text: String)],
                                     nextCache: inout [String: (mtime: Date?, text: String)]) -> String {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let mtime, let cached = existingCache[path], cached.mtime == mtime {
            nextCache[path] = cached
            return cached.text
        }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        nextCache[path] = (mtime, text)
        return text
    }

    private static func children(of dir: URL, rel: String, depth: Int, folderName: String?,
                                 existingCache: [String: (mtime: Date?, text: String)],
                                 nextCache: inout [String: (mtime: Date?, text: String)]) -> (nodes: [DocsNode], indexMeta: IndexMeta?) {
        guard depth < 8 else { return ([], nil) }
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return ([], nil) }

        var indexFileName: String?
        if let folderName {
            let nameSet = Set(names)
            outer: for base in ["index", "README", "readme", folderName] {
                for ext in ["md", "mdx"] {
                    let candidate = "\(base).\(ext)"
                    if nameSet.contains(candidate) {
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: dir.appendingPathComponent(candidate).path, isDirectory: &isDir), !isDir.boolValue {
                            indexFileName = candidate
                            break outer
                        }
                    }
                }
            }
        }

        var nodes: [DocsNode] = []
        var indexMeta: IndexMeta?
        for name in names where !name.hasPrefix(".") && !name.hasPrefix("_") {
            let url = dir.appendingPathComponent(name)
            let path = rel.isEmpty ? name : rel + "/" + name
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if name == "node_modules" || name == "assets" { continue }
                let sub = children(of: url, rel: path, depth: depth + 1, folderName: name,
                                   existingCache: existingCache, nextCache: &nextCache)
                let category = Category.read(dir: url)
                let pages = sub.nodes
                guard !pages.isEmpty || sub.indexMeta != nil else { continue }
                nodes.append(DocsNode(kind: .category, path: path,
                                      title: category.label ?? sub.indexMeta?.sidebarLabel ?? prettify(name),
                                      position: category.position ?? sub.indexMeta?.position,
                                      indexPath: sub.indexMeta?.path, children: pages))
            } else if name == indexFileName {
                let text = readPageText(at: url, path: path, existingCache: existingCache, nextCache: &nextCache)
                let header = FrontMatter.parseHeader(text)
                indexMeta = IndexMeta(path: path,
                                      sidebarLabel: header.fields["sidebar_label"],
                                      position: Double(header.fields["sidebar_position"] ?? ""))
            } else if isPage(name) {
                let text = readPageText(at: url, path: path, existingCache: existingCache, nextCache: &nextCache)
                let header = FrontMatter.parseHeader(text)
                nodes.append(DocsNode(kind: .page, path: path,
                                      title: pageTitle(fields: header.fields, bodyUTF8: text.utf8[header.bodyRange], fileName: name),
                                      position: Double(header.fields["sidebar_position"] ?? "")))
            } else if isDiagram(name) {
                nodes.append(DocsNode(kind: .diagram, path: path, title: prettify((name as NSString).deletingPathExtension)))
            }
        }
        return (nodes.sorted(by: order), indexMeta)
    }

    static func indexPage(in dir: URL, rel: String, folderName: String) -> String? {
        let fm = FileManager.default
        for base in ["index", "README", "readme", folderName] {
            for ext in ["md", "mdx"] where fm.fileExists(atPath: dir.appendingPathComponent("\(base).\(ext)").path) {
                return rel + "/\(base).\(ext)"
            }
        }
        return nil
    }

    static func order(_ a: DocsNode, _ b: DocsNode) -> Bool {
        switch (a.position, b.position) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    public static func pageTitle(front: FrontMatter, fileName: String) -> String {
        pageTitle(fields: front.fields, bodyUTF8: front.body.utf8[...], fileName: fileName)
    }

    private static func pageTitle(fields: [String: String], bodyUTF8: Substring.UTF8View, fileName: String) -> String {
        if let l = fields["sidebar_label"], !l.isEmpty { return l }
        if let t = fields["title"], !t.isEmpty { return t }
        if let h = firstHeading(in: bodyUTF8) { return h }
        return prettify((fileName as NSString).deletingPathExtension)
    }

    public static func firstHeading(_ text: String) -> String? {
        firstHeading(in: text.utf8[...])
    }

    static func firstHeading(in utf8: Substring.UTF8View) -> String? {
        var inFence = false
        var pos = utf8.startIndex
        let end = utf8.endIndex
        while pos <= end {
            let nl = utf8[pos..<end].firstIndex(of: 0x0A) ?? end
            var lineStart = pos
            while lineStart < nl && (utf8[lineStart] == 0x20 || utf8[lineStart] == 0x09) {
                lineStart = utf8.index(after: lineStart)
            }
            if lineStart < nl {
                let firstByte = utf8[lineStart]
                if firstByte >= 0x80 {
                    let t = String(decoding: utf8[lineStart..<nl], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("```") || t.hasPrefix("~~~") {
                        inFence.toggle()
                    } else if !inFence, t.hasPrefix("# ") {
                        let h = t.dropFirst(2).trimmingCharacters(in: .whitespaces)
                        return h.isEmpty ? nil : h
                    }
                } else if (firstByte == 0x60 || firstByte == 0x7E),
                          startsWithThree(utf8, from: lineStart, end: nl, byte: firstByte) {
                    inFence.toggle()
                } else if !inFence && firstByte == 0x23 {
                    let next = utf8.index(after: lineStart)
                    if next < nl && utf8[next] == 0x20 {
                        let rest = utf8.index(after: next)
                        let h = String(decoding: utf8[rest..<nl], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                        return h.isEmpty ? nil : h
                    }
                }
            }
            if nl == end { break }
            pos = utf8.index(after: nl)
        }
        return nil
    }

    private static func startsWithThree(_ utf8: Substring.UTF8View, from start: String.Index,
                                        end: String.Index, byte: UInt8) -> Bool {
        let i1 = utf8.index(after: start)
        guard i1 < end, utf8[i1] == byte else { return false }
        let i2 = utf8.index(after: i1)
        return i2 < end && utf8[i2] == byte
    }

    public static func prettify(_ name: String) -> String {
        var s = name
        if let r = s.range(of: #"^\d+[-_. ]+"#, options: .regularExpression), r.upperBound < s.endIndex { s.removeSubrange(r) }
        s = s.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        guard let first = s.first else { return name }
        return first.uppercased() + s.dropFirst()
    }

    public static func allPages(_ nodes: [DocsNode]) -> [DocsNode] {
        nodes.flatMap { node -> [DocsNode] in
            guard node.isCategory else { return [node] }
            let index = node.indexPath.map { DocsNode(kind: .page, path: $0, title: node.title) }
            return (index.map { [$0] } ?? []) + allPages(node.children ?? [])
        }
    }

    public static func allCategories(_ nodes: [DocsNode]) -> [DocsNode] {
        nodes.filter(\.isCategory).flatMap { [$0] + allCategories($0.children ?? []) }
    }

    public static func homePage(root: URL, folder: String, tree: [DocsNode]) -> String? {
        let dir = folder.isEmpty ? root : root.appendingPathComponent(folder)
        if let index = indexPage(in: dir, rel: folder, folderName: (folder as NSString).lastPathComponent) {
            return folder.isEmpty ? String(index.dropFirst()) : index
        }
        return allPages(tree).first { $0.kind == .page }?.path ?? allPages(tree).first?.path
    }

    public static func slug(_ title: String) -> String {
        let latin = TaskStore.transliterateToLatin(title)
        var out = ""
        var dash = false
        for ch in latin.lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                out.append(ch)
                dash = false
            } else if !dash && !out.isEmpty {
                out.append("-")
                dash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "page" : out
    }

    public static func newPagePath(title: String, folder: String, root: URL, fileName: String? = nil) -> String {
        var base = fileName.map { ($0 as NSString).deletingPathExtension }.flatMap { $0.isEmpty ? nil : $0 } ?? slug(title)
        if base.contains("/") || base.hasPrefix(".") { base = slug(base) }
        let ext = fileName.map { ($0 as NSString).pathExtension.lowercased() }.flatMap { pageExtensions.contains($0) ? $0 : nil } ?? "md"
        return unique(folder: folder, base: base, ext: ext, root: root)
    }

    public static func newFolderPath(title: String, folder: String, root: URL) -> String {
        unique(folder: folder, base: slug(title), ext: nil, root: root)
    }

    static func unique(folder: String, base: String, ext: String?, root: URL) -> String {
        let fm = FileManager.default
        var n = 1
        while true {
            let name = (n == 1 ? base : "\(base)-\(n)") + (ext.map { ".\($0)" } ?? "")
            let path = folder.isEmpty ? name : folder + "/" + name
            if !fm.fileExists(atPath: root.appendingPathComponent(path).path) { return path }
            n += 1
        }
    }

    public static func newPageText(title: String) -> String { "# \(title)\n\n" }

    public static let emptyDrawing = """
    {
      "type": "excalidraw",
      "version": 2,
      "source": "artel",
      "elements": [],
      "appState": {
        "gridSize": null,
        "viewBackgroundColor": "#ffffff"
      },
      "files": {}
    }

    """

    public static func newDrawingPath(title: String, folder: String, root: URL) -> String {
        unique(folder: folder, base: slug(title), ext: diagramExtension, root: root)
    }

    public static func welcomePage(projectName: String) -> String {
        """
        ---
        sidebar_position: 1
        ---

        # \(projectName)

        Project documentation. Pages are the markdown files of this folder, sections are subfolders.
        The sidebar order comes from `sidebar_position` at the top of a page, a section's label from `_category_.json`.

        ```mermaid
        flowchart LR
          You -->|write| Docs
          Agent -->|extends| Docs
        ```

        """
    }

    public static func createCategory(at path: String, label: String, root: URL) throws {
        let dir = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = try JSONSerialization.data(withJSONObject: ["label": label], options: [.prettyPrinted, .sortedKeys])
        try json.write(to: dir.appendingPathComponent("_category_.json"))
    }

    public struct Category: Equatable, Sendable {
        public var label: String?
        public var position: Double?

        static func read(dir: URL) -> Category {
            if let data = try? Data(contentsOf: dir.appendingPathComponent("_category_.json")),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return Category(label: obj["label"] as? String, position: (obj["position"] as? NSNumber)?.doubleValue)
            }
            for name in ["_category_.yml", "_category_.yaml"] {
                if let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) {
                    let f = FrontMatter.parseYAML(text)
                    return Category(label: f["label"], position: f["position"].flatMap(Double.init))
                }
            }
            return Category()
        }
    }
}

public struct FrontMatter: Equatable, Sendable {
    public var fields: [String: String]
    public var body: String
    public var bodyLine: Int

    struct Header {
        var fields: [String: String]
        var bodyRange: Range<String.Index>
        var bodyLine: Int
    }

    public static func parse(_ text: String) -> FrontMatter {
        let header = parseHeader(text)
        guard header.bodyLine > 0 else {
            return FrontMatter(fields: [:], body: text, bodyLine: 0)
        }
        let body = String(decoding: text.utf8[header.bodyRange], as: UTF8.self)
        return FrontMatter(fields: header.fields, body: body, bodyLine: header.bodyLine)
    }

    static func parseHeader(_ text: String) -> Header {
        let utf8 = text.utf8
        let end = utf8.endIndex
        let firstNL = utf8.firstIndex(of: 0x0A) ?? end
        guard isDelimiterLine(utf8[utf8.startIndex..<firstNL]), firstNL < end else {
            return Header(fields: [:], bodyRange: utf8.startIndex..<end, bodyLine: 0)
        }
        let yamlStart = utf8.index(after: firstNL)
        var pos = yamlStart
        var lineIndex = 1
        while pos <= end {
            let nl = utf8[pos..<end].firstIndex(of: 0x0A) ?? end
            if isDelimiterLine(utf8[pos..<nl]) {
                let fields = parseYAML(utf8[yamlStart..<pos])
                let bodyStart = nl < end ? utf8.index(after: nl) : end
                return Header(fields: fields, bodyRange: bodyStart..<end, bodyLine: lineIndex + 1)
            }
            if nl == end { break }
            pos = utf8.index(after: nl)
            lineIndex += 1
        }
        return Header(fields: [:], bodyRange: utf8.startIndex..<end, bodyLine: 0)
    }

    private static func isDelimiterLine(_ line: Substring.UTF8View) -> Bool {
        var start = line.startIndex
        var end = line.endIndex
        while start < end && (line[start] == 0x20 || line[start] == 0x09) { start = line.index(after: start) }
        while end > start {
            let prev = line.index(before: end)
            if line[prev] == 0x20 || line[prev] == 0x09 { end = prev } else { break }
        }
        if start < end && (line[start] >= 0x80 || line[line.index(before: end)] >= 0x80) {
            return String(decoding: line[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces) == "---"
        }
        guard start < end, line[start] == 0x2D else { return false }
        let i1 = line.index(after: start)
        guard i1 < end, line[i1] == 0x2D else { return false }
        let i2 = line.index(after: i1)
        guard i2 < end, line[i2] == 0x2D else { return false }
        return line.index(after: i2) == end
    }

    static func parseYAML(_ text: String) -> [String: String] {
        parseYAML(text.utf8[...])
    }

    private static func parseYAML(_ utf8: Substring.UTF8View) -> [String: String] {
        var out: [String: String] = [:]
        var pos = utf8.startIndex
        let end = utf8.endIndex
        while pos < end {
            let nl = utf8[pos..<end].firstIndex(of: 0x0A) ?? end
            if pos < nl {
                let line = String(decoding: utf8[pos..<nl], as: UTF8.self)
                if let first = line.first, !first.isWhitespace, first != "#", first != "-",
                   let colon = line.firstIndex(of: ":") {
                    let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                    var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if let hash = value.range(of: " #") { value = value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces) }
                    if value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q {
                        value = String(value.dropFirst().dropLast())
                    }
                    if !key.isEmpty && !value.isEmpty { out[key] = value }
                }
            }
            if nl == end { break }
            pos = utf8.index(after: nl)
        }
        return out
    }
}
