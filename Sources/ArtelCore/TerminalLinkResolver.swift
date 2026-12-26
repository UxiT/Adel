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

    public static func resolve(_ raw: String, cwd: String, projectRoot: String? = nil) -> ResolvedTerminalFile? {
        var text = raw.trimmingCharacters(in: trimCharacters)
        guard !text.isEmpty else { return nil }

        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
            return nil
        }

        if lower.hasPrefix("file://") {
            guard let url = URL(string: text), url.isFileURL else { return nil }
            text = url.path
        }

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
            if !cwd.isEmpty {
                candidates.append(URL(fileURLWithPath: cwd, isDirectory: true)
                    .appendingPathComponent(expanded)
                    .standardizedFileURL)
            }
            if let projectRoot, !projectRoot.isEmpty, projectRoot != cwd {
                candidates.append(URL(fileURLWithPath: projectRoot, isDirectory: true)
                    .appendingPathComponent(expanded)
                    .standardizedFileURL)
            }
        }

        let fm = FileManager.default
        for url in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
                return ResolvedTerminalFile(url: url, line: line, isDirectory: isDir.boolValue)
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
