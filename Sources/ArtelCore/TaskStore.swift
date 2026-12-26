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
        let names = existing.map(\.taskID) + ((try? FileManager.default.contentsOfDirectory(atPath: tasksDir(project).path)) ?? [])
        for name in names {
            let parts = name.split(separator: "-")
            if parts.count >= 2, let n = Int(parts[1]) { maxN = max(maxN, n) }
        }
        return "\(project.taskPrefix)-\(maxN + 1)"
    }

    private static let transliterateLock = OSAllocatedUnfairLock()

    static func transliterateToLatin(_ text: String) -> String {
        transliterateLock.withLock {
            text.applyingTransform(.toLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false) ?? text
        }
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

    public static func save(_ task: ArtelTask, project: Project) throws {
        try TaskFile.serialize(task, projectName: project.name).write(to: task.file, atomically: true, encoding: .utf8)
    }

    public static func ensureArtelDir(_ project: Project) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: tasksDir(project), withIntermediateDirectories: true)
        let ignore = artelDir(project).appendingPathComponent(".gitignore")
        var text = (try? String(contentsOf: ignore, encoding: .utf8)) ?? ""
        let original = text
        for pattern in ["tasks/*/logs/", "no-task/"] where !text.split(whereSeparator: \.isNewline).contains(where: { $0 == pattern }) {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += pattern + "\n"
        }
        if text != original { try text.write(to: ignore, atomically: true, encoding: .utf8) }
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

    public static func attach(_ source: URL, to task: ArtelTask) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: task.attachmentsDir, withIntermediateDirectories: true)
        var target = task.attachmentsDir.appendingPathComponent(source.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            let base = source.deletingPathExtension().lastPathComponent
            let ext = source.pathExtension
            target = task.attachmentsDir.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
            n += 1
        }
        try fm.copyItem(at: source, to: target)
        let rel = "attachments/\(target.lastPathComponent)"
        let isImage = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"].contains(target.pathExtension.lowercased())
        return isImage ? "![\(target.lastPathComponent)](\(rel)) @\(target.path)" : "[\(target.lastPathComponent)](\(rel)) @\(target.path)"
    }

    public static func reference(for url: URL, project: Project, task: ArtelTask) throws -> String {
        let root = project.url.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        if path.hasPrefix(root), !path.hasPrefix(artelDir(project).path) {
            return "@" + String(path.dropFirst(root.count))
        }
        return try attach(url, to: task)
    }
}
