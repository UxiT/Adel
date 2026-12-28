import Foundation

public enum NoTaskStore {
    public static let directoryName = "no-task"
    public static let retentionInterval: TimeInterval = 7 * 24 * 60 * 60

    public static func root(_ project: Project) -> URL {
        TaskStore.artelDir(project).appendingPathComponent(directoryName, isDirectory: true)
    }

    public static func directory(_ project: Project, sessionID: String) -> URL {
        root(project).appendingPathComponent(sessionID, isDirectory: true)
    }

    public static func archiveID(sessionID: String) -> String { "NO-\(sessionID)" }

    public static func title(from prompt: String, maxLength: Int = 80) -> String? {
        guard let line = prompt.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        let title = line.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard title.count > maxLength else { return title }
        return String(title.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    public static func load(_ project: Project, now: Date = Date(), preserving sessionIDs: Set<String> = []) -> [ArtelTask] {
        let fm = FileManager.default
        let base = root(project)
        guard let dirs = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]) else {
            return []
        }
        var tasks: [ArtelTask] = []
        for dir in dirs {
            let preservedByDir = sessionIDs.contains(dir.lastPathComponent)
            let file = dir.appendingPathComponent("task.md")
            let task = (try? String(contentsOf: file, encoding: .utf8))
                .flatMap { TaskFile.parse($0, projectID: project.id, directory: dir) }
            let preserved = preservedByDir || (task.map { !Set($0.sessions).isDisjoint(with: sessionIDs) } ?? false)
            if !preserved {
                let modified = task?.updated
                    ?? (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    ?? .distantPast
                if now.timeIntervalSince(modified) > retentionInterval {
                    try? fm.removeItem(at: dir)
                    continue
                }
            }
            if let task { tasks.append(task) }
        }
        return tasks.sorted { $0.updated > $1.updated }
    }

    public static func events(for archive: ArtelTask) -> [HookEvent] {
        let decoder = JSONDecoder.artel
        let collected = archive.sessions.flatMap { sessionID -> [HookEvent] in
            let url = archive.directory.appendingPathComponent("logs/\(sessionID)-events.jsonl")
            guard let data = try? Data(contentsOf: url) else { return [] }
            return data.split(separator: 0x0A).compactMap { try? decoder.decode(HookEvent.self, from: Data($0)) }
        }
        return collected.enumerated().sorted { a, b in
            a.element.timestamp != b.element.timestamp ? a.element.timestamp < b.element.timestamp : a.offset < b.offset
        }.map(\.element)
    }

    public static func files(for archive: ArtelTask) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: archive.directory, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(url) }
        }
        let prefix = archive.directory.path + "/"
        return files.sorted {
            $0.path.replacingOccurrences(of: prefix, with: "") < $1.path.replacingOccurrences(of: prefix, with: "")
        }
    }

    public static func fingerprint(_ project: Project, now: Date = Date(), preserving sessionIDs: Set<String> = [],
                                   runCleanup: Bool = true) -> [String: Date] {
        let base = root(project)
        if runCleanup { cleanup(project, root: base, now: now, preserving: sessionIDs) }
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(atPath: base.path) else { return [:] }
        var out: [String: Date] = [:]
        for dir in dirs {
            let path = base.appendingPathComponent(dir).appendingPathComponent("task.md").path
            if let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date { out[dir] = date }
        }
        return out
    }

    @discardableResult
    public static func archive(session: SessionRecord, project: Project, firstPrompt: String? = nil,
                               eventsFile: URL? = nil, transcript: URL? = nil, now: Date = Date(),
                               preserving sessionIDs: Set<String> = [], runCleanup: Bool = true) throws -> ArtelTask {
        try TaskStore.ensureArtelDir(project)
        if runCleanup { cleanup(project, now: now, preserving: sessionIDs.union([session.id])) }
        let fm = FileManager.default
        let dir = directory(project, sessionID: session.id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let file = dir.appendingPathComponent("task.md")
        let existing = (try? String(contentsOf: file, encoding: .utf8))
            .flatMap { TaskFile.parse($0, projectID: project.id, directory: dir) }
        let prompt = firstPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrompt = existing.map { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        let title = existing?.title ?? session.name
        var task = existing ?? ArtelTask(
            projectID: project.id, directory: dir, taskID: archiveID(sessionID: session.id),
            title: title, status: .done, agent: session.agentID, model: session.model,
            sessions: [session.id], created: session.createdAt, updated: now
        )
        if let prompt, !prompt.isEmpty, !hasPrompt {
            task.title = Self.title(from: prompt) ?? task.title
            task.body = "\n" + prompt + "\n"
        }
        task.updated = now
        task.agent = session.agentID
        task.model = session.model
        if !task.sessions.contains(session.id) { task.sessions.append(session.id) }
        try TaskStore.save(task, project: project, includeRuntime: true)
        if existing == nil {
            try TaskHistory.append(TaskHistoryEntry(date: session.createdAt, actor: .artel, kind: .created,
                                                    text: "Session without a task archived"), in: dir)
        }

        try TaskStore.captureLogs(sessionID: session.id, in: dir, eventsFile: eventsFile, transcript: transcript)
        return task
    }

    public static func promote(_ archive: ArtelTask, project: Project, existing: [ArtelTask],
                               now: Date = Date()) throws -> ArtelTask {
        try TaskStore.ensureArtelDir(project)
        let id = TaskStore.nextTaskID(project, existing: existing)
        let target = TaskStore.tasksDir(project).appendingPathComponent("\(id)-\(TaskStore.slug(archive.title))", isDirectory: true)
        try FileManager.default.moveItem(at: archive.directory, to: target)
        var task = archive
        task.directory = target
        task.taskID = id
        task.status = .done
        task.branch = nil
        task.worktree = nil
        task.updated = now
        do {
            try TaskStore.save(task, project: project)
            try TaskHistory.append(TaskHistoryEntry(date: now, actor: .operator, kind: .note,
                                                    text: "Added to the board from the no-task archive"), in: target)
        } catch {
            try? FileManager.default.moveItem(at: target, to: archive.directory)
            throw error
        }
        return task
    }

    public static func cleanup(_ project: Project, now: Date = Date(), preserving sessionIDs: Set<String> = []) {
        cleanup(project, root: root(project), now: now, preserving: sessionIDs)
    }

    private static func cleanup(_ project: Project, root base: URL, now: Date, preserving sessionIDs: Set<String>) {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]) else {
            return
        }
        for dir in dirs {
            if sessionIDs.contains(dir.lastPathComponent) { continue }
            let file = dir.appendingPathComponent("task.md")
            let fileMtime = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            let mtime = fileMtime
                ?? (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            if now.timeIntervalSince(mtime) <= retentionInterval { continue }

            let task = (try? String(contentsOf: file, encoding: .utf8))
                .flatMap { TaskFile.parse($0, projectID: project.id, directory: dir) }
            if let task, !Set(task.sessions).isDisjoint(with: sessionIDs) { continue }
            let modified = task?.updated ?? mtime
            if now.timeIntervalSince(modified) > retentionInterval {
                try? fm.removeItem(at: dir)
            }
        }
    }
}
