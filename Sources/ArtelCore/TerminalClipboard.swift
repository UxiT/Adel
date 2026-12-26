import Foundation

public enum TerminalClipboardStaging {
    public static let defaultDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("artel-clipboard", isDirectory: true)

    public static let defaultStaleAge: TimeInterval = 24 * 60 * 60

    private static let lock = NSLock()

    private static let shellEscapedCharacters: Set<Unicode.Scalar> = [
        "\\", " ", "(", ")", "[", "]", "{", "}", "<", ">", "\"", "'", "`",
        "!", "#", "$", "&", ";", "|", "*", "?", "\t",
    ]

    public static func escapeShellPath(_ path: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in path.unicodeScalars {
            if shellEscapedCharacters.contains(scalar) {
                result.append("\\")
            }
            result.append(scalar)
        }
        return String(result)
    }

    public static func stage(
        data: Data,
        fileExtension: String = "png",
        in directory: URL = defaultDirectory,
        staleAge: TimeInterval = defaultStaleAge,
        now: Date = Date()
    ) throws -> URL {
        guard !data.isEmpty else {
            throw CocoaError(.fileWriteUnknown)
        }
        let ext = sanitizedExtension(fileExtension)
        return try lock.withLock {
            let fm = FileManager.default
            try fm.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o755]
            )
            sweep(directory, olderThan: staleAge, now: now)

            let stamp = Int(now.timeIntervalSince1970)
            let token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6)).lowercased()
            let url = directory.appendingPathComponent("image-\(stamp)-\(token).\(ext)")
            try data.write(to: url, options: .atomic)
            try? fm.setAttributes(
                [.posixPermissions: 0o644, .modificationDate: now],
                ofItemAtPath: url.path
            )
            return url
        }
    }

    public static func sweep(_ directory: URL, olderThan age: TimeInterval, now: Date = Date()) {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-age)
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for url in urls {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    private static func sanitizedExtension(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n\r")).lowercased()
        let allowed = lower.unicodeScalars.filter {
            ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9")
        }
        let cleaned = String(String.UnicodeScalarView(allowed))
        return cleaned.isEmpty ? "png" : cleaned
    }
}
