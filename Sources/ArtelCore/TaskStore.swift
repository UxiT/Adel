import Foundation
import os
#if canImport(Darwin)
import Darwin
#endif

public enum TaskStore {
    public static let folderName = ".artel"

    public static func dirName(_ project: Project) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: project.url.appendingPathComponent(folderName).path),
           fm.fileExists(atPath: project.url.appendingPathComponent(LegacyAide.projectDirName).path) {
            return LegacyAide.projectDirName
        }
        return folderName
    }

    public static func artelDir(_ project: Project) -> URL { project.url.appendingPathComponent(dirName(project), isDirectory: true) }
    public static func tasksDir(_ project: Project) -> URL { artelDir(project).appendingPathComponent("tasks", isDirectory: true) }

    public static func load(_ project: Project) -> [ArtelTask] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: tasksDir(project), includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        return dirs.compactMap { dir in
            guard let text = try? String(contentsOf: dir.appendingPathComponent("task.md"), encoding: .utf8) else { return nil }
            return TaskFile.parse(text, projectID: project.id, directory: dir)
        }
    }

    public static func fingerprint(_ project: Project) -> [String: Date] {
        let fm = FileManager.default
        let base = tasksDir(project)
        guard let dirs = try? fm.contentsOfDirectory(atPath: base.path) else { return [:] }
        var out: [String: Date] = [:]
        for d in dirs {
            let path = base.appendingPathComponent(d).appendingPathComponent("task.md").path
            if let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date { out[d] = date }
        }
        return out
    }

    public static func nextTaskID(_ project: Project, existing: [ArtelTask]) -> String {
        var maxN = 0
        let prefixDash = "\(project.taskPrefix)-"
        let names = existing.map(\.taskID) + ((try? FileManager.default.contentsOfDirectory(atPath: tasksDir(project).path)) ?? [])
        for name in names {
            if name.hasPrefix(prefixDash) {
                let rest = name.dropFirst(prefixDash.count)
                let numPart = rest.prefix(while: { $0 != "-" })
                if let n = Int(numPart) {
                    maxN = max(maxN, n)
                    continue
                }
            }
            let parts = name.split(separator: "-")
            if parts.count >= 2, let n = parts.dropFirst().compactMap({ Int($0) }).first {
                maxN = max(maxN, n)
            }
        }
        return "\(project.taskPrefix)-\(maxN + 1)"
    }

    private static let transliterateLock = OSAllocatedUnfairLock()
    private static let cyrillicFallback: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
        "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
        "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
        "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
    ]

    static func transliterateToLatin(_ text: String) -> String {
        if let latin = transliterateLock.withLock({
            text.applyingTransform(.toLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false)
        }) {
            return latin
        }
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text.lowercased() {
            if let mapped = cyrillicFallback[ch] {
                out += mapped
            } else {
                out.append(ch)
            }
        }
        return out
    }

    public static func slug(_ title: String, maxLength: Int = 40) -> String {
        let latin = transliterateToLatin(title)
        var out = ""
        var lastDash = false
        for ch in latin.lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                out.append(ch)
                lastDash = false
            } else if !lastDash && !out.isEmpty {
                out.append("-")
                lastDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        if out.count > maxLength {
            out = String(out.prefix(maxLength))
            while out.hasSuffix("-") { out.removeLast() }
        }
        return out.isEmpty ? "task" : out
    }

    public static func create(project: Project, title: String, existing: [ArtelTask], body: String = ArtelTask.bodyTemplate(),
                              model: String? = nil, agent: String = ClaudeCodeAgent.id,
                              now: Date = Date()) throws -> ArtelTask {
        let fm = FileManager.default
        try ensureArtelDir(project)
        let id = nextTaskID(project, existing: existing)
        let dir = tasksDir(project).appendingPathComponent("\(id)-\(slug(title))", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let task = ArtelTask(projectID: project.id, directory: dir, taskID: id, title: title,
                            agent: agent, model: model, created: now, updated: now, body: body)
        try save(task, project: project)
        return task
    }

    public static func save(_ task: ArtelTask, project: Project, includeRuntime: Bool = false) throws {
        try TaskFile.serialize(task, projectName: project.name, includeRuntime: includeRuntime)
            .write(to: task.file, atomically: true, encoding: .utf8)
    }

    public static func ensureArtelDir(_ project: Project) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: tasksDir(project), withIntermediateDirectories: true)
        try syncArtelGitignore(project)
    }

    public static func syncArtelGitignore(_ project: Project) throws {
        let fm = FileManager.default
        let dir = artelDir(project)
        guard fm.fileExists(atPath: dir.path) else { return }
        let ignore = dir.appendingPathComponent(".gitignore")
        let original = (try? String(contentsOf: ignore, encoding: .utf8)) ?? ""
        let normalized = original.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while lines.last == "" { lines.removeLast() }
        let managed: Set<String> = ["*", "tasks/*/logs/", "no-task/"]
        let customLines = lines.filter { !$0.isEmpty && !managed.contains($0) }
        let target: String
        if !project.storeArtelInGit {
            target = (["*"] + customLines).joined(separator: "\n") + "\n"
        } else {
            var next = lines.filter { $0 != "*" }
            for pattern in ["tasks/*/logs/", "no-task/"] where !next.contains(pattern) {
                next.append(pattern)
            }
            target = next.joined(separator: "\n") + "\n"
        }
        if target != original {
            try target.write(to: ignore, atomically: true, encoding: .utf8)
        }
    }

    public static func trash(_ task: ArtelTask) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: task.directory.path) else { return }
        let tempRoot = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let targetPath = task.directory.resolvingSymlinksInPath().standardizedFileURL.path
        if targetPath.hasPrefix(tempRoot + "/") {
            try fm.removeItem(at: task.directory)
            return
        }
        do {
            try fm.trashItem(at: task.directory, resultingItemURL: nil)
        } catch {
            try fm.removeItem(at: task.directory)
        }
    }

    public static func events(for task: ArtelTask) -> [HookEvent] {
        let fm = FileManager.default
        let logsDir = task.directory.appendingPathComponent("logs", isDirectory: true)
        let files = ((try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix("-events.jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let decoder = JSONDecoder.artel
        let collected = files.flatMap { url -> [HookEvent] in
            guard let data = try? Data(contentsOf: url) else { return [] }
            return data.split(separator: 0x0A).compactMap { try? decoder.decode(HookEvent.self, from: Data($0)) }
        }
        return collected.enumerated().sorted { a, b in
            a.element.timestamp != b.element.timestamp ? a.element.timestamp < b.element.timestamp : a.offset < b.offset
        }.map(\.element)
    }

    public static func logFiles(for task: ArtelTask) -> [URL] {
        let fm = FileManager.default
        let logsDir = task.directory.appendingPathComponent("logs", isDirectory: true)
        guard let urls = try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        return urls.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public static func captureLogs(sessionID: String, in directory: URL, eventsFile: URL? = nil,
                                   transcript: URL? = nil) throws {
        let fm = FileManager.default
        let logs = directory.appendingPathComponent("logs", isDirectory: true)
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        if let eventsFile {
            try copyIfPresent(eventsFile, to: logs.appendingPathComponent("\(sessionID)-events.jsonl"))
        }
        if let transcript {
            let name = transcript.deletingPathExtension().lastPathComponent
            try copyIfPresent(transcript, to: logs.appendingPathComponent("\(sessionID)-\(name).log"))
        }
    }

    private static func copyIfPresent(_ source: URL, to target: URL) throws {
        let fm = FileManager.default
        guard let sourceAttrs = try? fm.attributesOfItem(atPath: source.path) else { return }
        if let targetAttrs = try? fm.attributesOfItem(atPath: target.path),
           let sSize = sourceAttrs[.size] as? NSNumber,
           let tSize = targetAttrs[.size] as? NSNumber,
           sSize == tSize,
           let sDate = sourceAttrs[.modificationDate] as? Date,
           let tDate = targetAttrs[.modificationDate] as? Date,
           sDate == tDate {
            return
        }
        let dir = target.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString)")
        do {
            #if canImport(Darwin)
            if Darwin.clonefile(source.path, tmp.path, 0) != 0 {
                try fm.copyItem(at: source, to: tmp)
            }
            #else
            try fm.copyItem(at: source, to: tmp)
            #endif
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: target)
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"]

    private static func uniqueAttachmentURL(named filename: String, in attachmentsDir: URL) -> URL {
        let fm = FileManager.default
        let source = URL(fileURLWithPath: filename)
        var target = attachmentsDir.appendingPathComponent(source.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            let base = source.deletingPathExtension().lastPathComponent
            let ext = source.pathExtension
            target = attachmentsDir.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
            n += 1
        }
        return target
    }

    public static func encodedAttachmentPath(_ filename: String) -> String {
        let raw = "attachments/\(filename)"
        let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
        return encoded
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    public static func attachmentLink(for target: URL) -> String {
        let name = target.lastPathComponent
        let rel = encodedAttachmentPath(name)
        let isImage = imageExtensions.contains(target.pathExtension.lowercased())
        return isImage ? "![\(name)](\(rel))" : "[\(name)](\(rel))"
    }

    public static func attach(_ source: URL, into attachmentsDir: URL) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        let target = uniqueAttachmentURL(named: source.lastPathComponent, in: attachmentsDir)
        try fm.copyItem(at: source, to: target)
        return attachmentLink(for: target)
    }

    public static func attach(_ source: URL, to task: ArtelTask) throws -> String {
        try attach(source, into: task.attachmentsDir)
    }

    private static func screenshotTimestamp(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02d-%02d%02d%02d",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    public static func attachImage(_ pngData: Data, name: String? = nil, into attachmentsDir: URL,
                                   now: Date = Date()) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        let filename = name ?? "screenshot-\(screenshotTimestamp(now)).png"
        let target = uniqueAttachmentURL(named: filename, in: attachmentsDir)
        try pngData.write(to: target, options: .atomic)
        return attachmentLink(for: target)
    }

    public static func attachImage(_ pngData: Data, name: String? = nil, to task: ArtelTask,
                                   now: Date = Date()) throws -> String {
        try attachImage(pngData, name: name, into: task.attachmentsDir, now: now)
    }

    public static func reference(for url: URL, project: Project, attachmentsDir: URL) throws -> String {
        let rootPath = project.url.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = rootPath == "/" ? "/" : rootPath + "/"
        let artelPath = artelDir(project).resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let insideArtel = path == artelPath || path.hasPrefix(artelPath + "/")
        if path.hasPrefix(rootPrefix), !insideArtel {
            return "@" + String(path.dropFirst(rootPrefix.count))
        }
        return try attach(url, into: attachmentsDir)
    }

    public static func removeAttachmentLinks(named filename: String, in text: String) -> String {
        let candidates = Set(["attachments/\(filename)", encodedAttachmentPath(filename)])
        var lines = text.components(separatedBy: "\n")
        for i in lines.indices {
            var line = lines[i]
            for target in candidates {
                line = line.replacingOccurrences(of: "![\(filename)](\(target))", with: "")
                line = line.replacingOccurrences(of: "[\(filename)](\(target))", with: "")
            }
            lines[i] = line
        }
        var out = lines.joined(separator: "\n")
        while out.contains("\n\n\n") { out = out.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return out
    }

    public static func reference(for url: URL, project: Project, task: ArtelTask) throws -> String {
        try reference(for: url, project: project, attachmentsDir: task.attachmentsDir)
    }
}
