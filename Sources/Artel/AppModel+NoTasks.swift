import ArtelCore
import AppKit

extension AppModel {
    var liveNoTaskSessionIDs: Set<String> {
        Set(state.sessions.filter { $0.taskID == nil }.map(\.id))
    }

    func noTask(sessionID: String) -> ArtelTask? {
        noTasks.first { $0.sessions.contains(sessionID) }
    }

    func noTask(_ id: String) -> ArtelTask? {
        noTasks.first { $0.id == id }
    }

    func openNoTask(_ id: String) {
        openedTaskID = nil
        selectedTaskID = nil
        openedNoTaskID = id
        taskWindowRequest += 1
    }

    func reloadNoTasks(of project: Project) {
        applyLoadedNoTasks(NoTaskStore.load(project, preserving: liveNoTaskSessionIDs),
                           fingerprint: NoTaskStore.fingerprint(project, preserving: liveNoTaskSessionIDs, runCleanup: false),
                           of: project)
    }

    func applyLoadedNoTasks(_ loaded: [ArtelTask], fingerprint: [String: Date], of project: Project) {
        noTaskFingerprints[project.id] = fingerprint
        let existing = noTasks.filter { $0.projectID == project.id }
        guard existing != loaded else { return }
        noTasks.removeAll { $0.projectID == project.id }
        noTasks.append(contentsOf: loaded)
    }

    nonisolated private static func compactLogOnArchiveQueue(sessionID: String, eventsFile: URL) -> UInt64? {
        let before = ((try? FileManager.default.attributesOfItem(atPath: eventsFile.path))?[.size] as? UInt64) ?? 0
        guard before > 1_048_576 else { return nil }
        EventLog.compactIfNeeded(sessionID: sessionID)
        if let after = (try? FileManager.default.attributesOfItem(atPath: eventsFile.path))?[.size] as? UInt64,
           after < before {
            return after
        }
        return nil
    }

    func archiveSession(_ record: SessionRecord, prompt: String? = nil, captureTranscript: Bool = false,
                        synchronous: Bool = false, compactLog: Bool = false, forceModelUpdate: Bool = false) {
        guard !record.isTerminal else { return }
        let eventsFile = AppPaths.eventsFile(sessionID: record.id)
        let transcriptURL = captureTranscript ? status(record.id).transcriptPath.map(URL.init(fileURLWithPath:)) : nil
        let sessionID = record.id

        if record.taskID != nil {
            guard let task = task(for: record) else { return }
            let directory = task.directory
            let work = { () -> (error: String?, compactedSize: UInt64?, transcriptSize: UInt64?) in
                let compacted = compactLog ? Self.compactLogOnArchiveQueue(sessionID: sessionID, eventsFile: eventsFile) : nil
                do {
                    try TaskStore.captureLogs(
                        sessionID: sessionID, in: directory,
                        eventsFile: eventsFile, transcript: transcriptURL
                    )
                    let tSize = transcriptURL.flatMap {
                        (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? UInt64
                    }
                    return (nil, compacted, tSize)
                } catch {
                    return ("Couldn't save the session log: \(error.localizedDescription)", compacted, nil)
                }
            }
            let applyTaskResult: ((error: String?, compactedSize: UInt64?, transcriptSize: UInt64?)) -> Void = { [weak self] res in
                guard let self else { return }
                if let compacted = res.compactedSize { self.logOffsets[sessionID] = compacted }
                if let tSize = res.transcriptSize { self.lastArchivedTranscriptSizes[sessionID] = tSize }
                if let err = res.error {
                    self.errorMessage = err
                } else {
                    self.taskLogsVersion += 1
                }
            }
            if synchronous {
                applyTaskResult(archiveQueue.sync(execute: work))
            } else {
                archiveQueue.async {
                    let res = work()
                    Task { @MainActor in applyTaskResult(res) }
                }
            }
            return
        }

        guard let project = project(record.projectID) else { return }
        guard record.archivesNoTask else {
            if compactLog {
                let runCompact = { () -> UInt64? in
                    Self.compactLogOnArchiveQueue(sessionID: sessionID, eventsFile: eventsFile)
                }
                if synchronous {
                    if let compacted = archiveQueue.sync(execute: runCompact) { logOffsets[sessionID] = compacted }
                } else {
                    archiveQueue.async { [weak self] in
                        guard let compacted = runCompact() else { return }
                        Task { @MainActor [weak self] in self?.logOffsets[sessionID] = compacted }
                    }
                }
            }
            guard !titledNoTaskSessions.contains(sessionID) else { return }
            let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let trimmed, !trimmed.isEmpty else { return }
            titledNoTaskSessions.insert(sessionID)
            if let title = NoTaskStore.title(from: trimmed), var current = self.record(sessionID), current.name != title {
                current.name = title
                replace(current)
            }
            return
        }

        let existing = noTask(sessionID: sessionID)
        let alreadyHasPrompt = titledNoTaskSessions.contains(sessionID)
            || (existing.map { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false)
        let needsPrompt = !alreadyHasPrompt
        let preserving = liveNoTaskSessionIDs
        let work = { () -> (archived: ArtelTask?, fingerprint: [String: Date]?, title: String?, compactedSize: UInt64?, transcriptSize: UInt64?, error: String?) in
            let compacted = compactLog ? Self.compactLogOnArchiveQueue(sessionID: sessionID, eventsFile: eventsFile) : nil
            let trimmedPrompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
            let firstPrompt: String?
            if needsPrompt {
                if let trimmedPrompt, !trimmedPrompt.isEmpty {
                    firstPrompt = trimmedPrompt
                } else {
                    firstPrompt = EventLog.read(sessionID: sessionID).first {
                        $0.name == "UserPromptSubmit" && !($0.prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    }?.prompt
                }
            } else {
                firstPrompt = nil
            }
            do {
                let archived = try NoTaskStore.archive(
                    session: record, project: project, firstPrompt: firstPrompt,
                    eventsFile: eventsFile, transcript: transcriptURL,
                    preserving: preserving, runCleanup: false
                )
                let fp = NoTaskStore.fingerprint(project, preserving: preserving, runCleanup: false)
                let title = firstPrompt.flatMap { NoTaskStore.title(from: $0) }
                let tSize = transcriptURL.flatMap {
                    (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? UInt64
                }
                return (archived, fp, title, compacted, tSize, nil)
            } catch {
                return (nil, nil, nil, compacted, nil, "Couldn't save the session archive: \(error.localizedDescription)")
            }
        }
        let applyResult: ((archived: ArtelTask?, fingerprint: [String: Date]?, title: String?, compactedSize: UInt64?, transcriptSize: UInt64?, error: String?)) -> Void = { [weak self] result in
            guard let self else { return }
            if let compacted = result.compactedSize { self.logOffsets[sessionID] = compacted }
            if let tSize = result.transcriptSize { self.lastArchivedTranscriptSizes[sessionID] = tSize }
            if let err = result.error {
                self.errorMessage = err
                return
            }
            if let archived = result.archived {
                if !archived.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.titledNoTaskSessions.insert(sessionID)
                }
                if let i = self.noTasks.firstIndex(where: { $0.id == archived.id }) {
                    let current = self.noTasks[i]
                    let isLive = self.state.sessions.contains { $0.id == sessionID && $0.taskID == nil }
                    let changed = current.title != archived.title
                        || current.body != archived.body
                        || current.agent != archived.agent
                        || current.model != archived.model
                        || current.sessions != archived.sessions
                    if forceModelUpdate || !isLive || changed {
                        self.noTasks[i] = archived
                    }
                } else {
                    self.noTasks.append(archived)
                }
            }
            if let fp = result.fingerprint { self.noTaskFingerprints[project.id] = fp }
            if let title = result.title, var current = self.record(sessionID), current.name != title {
                current.name = title
                self.replace(current)
            }
        }
        if synchronous {
            applyResult(archiveQueue.sync(execute: work))
        } else {
            archiveQueue.async {
                let result = work()
                Task { @MainActor in applyResult(result) }
            }
        }
    }

    func setArchivesNoTask(_ enabled: Bool, sessionID: String) {
        guard var record = record(sessionID), record.archivesNoTask != enabled else { return }
        record.archivesNoTask = enabled
        replace(record)
        if enabled { archiveSession(record, captureTranscript: true) }
    }

    func convertNoTask(_ archive: ArtelTask) {
        guard let project = project(archive.projectID) else { return }
        for sessionID in archive.sessions {
            pendingArchiveTasks.removeValue(forKey: sessionID)?.cancel()
        }
        let existing = tasks.filter { $0.projectID == project.id }
        let liveIDs = liveNoTaskSessionIDs
        let archiveQueue = self.archiveQueue
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<(ArtelTask, [String: Date], [String: Date]), Error> = archiveQueue.sync {
                Result {
                    let task = try NoTaskStore.promote(archive, project: project, existing: existing)
                    let tfp = TaskStore.fingerprint(project)
                    let nfp = NoTaskStore.fingerprint(project, preserving: liveIDs)
                    return (task, tfp, nfp)
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success(let (task, tfp, nfp)):
                    self.noTasks.removeAll { $0.id == archive.id }
                    self.tasks.append(task)
                    self.syncTaskRuntime(task)
                    self.taskBaselines[task.id] = task
                    self.taskFingerprints[project.id] = tfp
                    self.noTaskFingerprints[project.id] = nfp
                    for sessionID in task.sessions {
                        guard var record = self.record(sessionID), record.taskID == nil else { continue }
                        record.taskID = task.taskID
                        self.replace(record)
                    }
                    self.historyVersion += 1
                    self.taskLogsVersion += 1
                    self.refreshArtelDirty()
                    self.openTask(task.id)
                case .failure(let error):
                    self.errorMessage = "Couldn't create a task from the archive: \(error.localizedDescription)"
                }
            }
        }
    }

    func convertNoTask(sessionID: String) {
        if let archive = noTask(sessionID: sessionID) { convertNoTask(archive) }
    }

    func visibleNoTasks(of project: Project) -> [ArtelTask] {
        let taskFilter = sidebarFilter
        guard taskFilter.projects.isEmpty || taskFilter.projects.contains(project.id) else { return [] }
        let query = taskFilter.search.trimmingCharacters(in: .whitespaces)
        return noTasks.filter { archive in
            guard archive.projectID == project.id else { return false }
            guard !state.sessions.contains(where: { $0.taskID == nil && archive.sessions.contains($0.id) }) else { return false }
            return query.isEmpty || archive.title.localizedCaseInsensitiveContains(query)
                || archive.body.localizedCaseInsensitiveContains(query)
        }
    }

    func revealNoTaskLog(_ archive: ArtelTask) {
        let logs = archive.directory.appendingPathComponent("logs", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil)) ?? []
        if let log = files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).last {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(archive.directory)
        }
    }
}
