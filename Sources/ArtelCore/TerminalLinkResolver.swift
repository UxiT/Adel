import Foundation

public struct ResolvedTerminalFile: Equatable, Sendable {
    public let url: URL
    public let line: Int?
    public let isDirectory: Bool

    public init(url: URL, line: Int? = nil, isDirectory: Bool = false) {
        self.url = url
        self.line = line
        self.isDirectory = isDirectory
    }
}

public enum TerminalLinkResolver {
    private static let trimCharacters = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\"'`(),;"))
    private static let token = try! NSRegularExpression(pattern: #""[^"\n]+"|'[^'\n]+'|`[^`\n]+`|[^\s"'`<>()\[\],;]+"#)

    public static func path(in viewport: String, row: Int, column: Int) -> String? {
        guard row >= 0, column >= 0,
              let line = viewport.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(row).first else { return nil }
        var cell = 0
        var offset = 0
        for character in line {
            let width = character.unicodeScalars.map { wcwidth(wchar_t($0.value)) }.max() ?? 1
            cell += max(1, Int(width))
            if cell > column { break }
            offset += character.utf16.count
        }
        guard cell > column else { return nil }
        let text = String(line)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = token.matches(in: text, range: range).first(where: { NSLocationInRange(offset, $0.range) }),
              let indices = Range(match.range, in: text) else { return nil }
        let candidate = text[indices].trimmingCharacters(in: trimCharacters)
        guard candidate.contains("/") || candidate.contains("."), candidate != ".", candidate != ".." else { return nil }
        return candidate
    }

    public static func resolve(_ raw: String, cwd: String, projectRoot: String? = nil,
                               currentDirectory: () -> String? = { nil }) -> ResolvedTerminalFile? {
        var text = raw.trimmingCharacters(in: trimCharacters)
        guard !text.isEmpty else { return nil }

        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
            return nil
        }

        var fragmentLine: Int?
        if let hash = text.lastIndex(of: "#"), text[hash...].hasPrefix("#L"),
           let line = Int(text[hash...].dropFirst(2).prefix(while: \.isNumber)), line > 0 {
            fragmentLine = line
            text = String(text[..<hash])
        }
        if lower.hasPrefix("file://") {
            guard let url = URL(string: text), url.isFileURL else { return nil }
            text = url.path
        } else if text.contains("://") {
            return nil
        }

        if text.last == ":", text.dropLast().last?.isNumber == true { text.removeLast() }
        let (pathWithoutLocation, line) = splitLocation(text)
        guard !pathWithoutLocation.isEmpty else { return nil }

        let expanded: String
        if pathWithoutLocation.hasPrefix("~/") || pathWithoutLocation == "~" {
            expanded = (pathWithoutLocation as NSString).expandingTildeInPath
        } else {
            expanded = pathWithoutLocation
        }

        var candidates: [URL] = []
        if expanded.hasPrefix("/") {
            candidates.append(URL(fileURLWithPath: expanded).standardizedFileURL)
        } else {
            var seen = Set<String>()
            for directory in [currentDirectory(), cwd, projectRoot].compactMap({ $0 })
            where !directory.isEmpty && seen.insert(directory).inserted {
                candidates.append(URL(fileURLWithPath: directory, isDirectory: true)
                    .appendingPathComponent(expanded)
                    .standardizedFileURL)
            }
        }

        let fm = FileManager.default
        for url in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
                return ResolvedTerminalFile(url: url, line: line ?? fragmentLine, isDirectory: isDir.boolValue)
            }
        }
        return nil
    }

    private static func splitLocation(_ path: String) -> (String, Int?) {
        let parts = path.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return (path, nil) }

        if parts.count >= 3,
           let line = Int(parts[parts.count - 2]), line > 0,
           let col = Int(parts[parts.count - 1]), col >= 0 {
            let prefix = parts.dropLast(2).joined(separator: ":")
            if !prefix.isEmpty { return (prefix, line) }
        }
        if let line = Int(parts[parts.count - 1]), line > 0 {
            let prefix = parts.dropLast(1).joined(separator: ":")
            if !prefix.isEmpty { return (prefix, line) }
        }
        return (path, nil)
    }
}
