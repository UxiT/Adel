import ArtelCore
import AppKit
import SwiftUI

struct TaskFilter: Equatable {
    var projects: Set<UUID> = []
    var statuses: Set<TaskStatus> = Set(TaskStatus.allCases)
    var search = ""

    var isDefault: Bool { self == TaskFilter(search: search) }

    func matches(_ t: ArtelTask) -> Bool {
        if !projects.isEmpty && !projects.contains(t.projectID) { return false }
        if !statuses.contains(t.status) { return false }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            return t.taskID.localizedCaseInsensitiveContains(q) || t.title.localizedCaseInsensitiveContains(q)
                || t.body.localizedCaseInsensitiveContains(q)
        }
        return true
    }
}

struct TaskLaunchRequest: Identifiable {
    let id = UUID()
    var taskID: String
    var sessionID: String?
}

struct CommitRequest: Identifiable {
    let id = UUID()
    var projectID: UUID
    var preview: TaskCommitPreview
    var message: String
}

enum FocusRequest: Equatable {
    case search, docsSearch, sessionSearch
}

enum DragPayload {
    static let taskPrefix = "task:"
    static func task(_ t: ArtelTask) -> String { taskPrefix + t.id }
    static func taskID(from payload: String) -> String? {
        payload.hasPrefix(taskPrefix) ? String(payload.dropFirst(taskPrefix.count)) : nil
    }
}

private struct TaskDragSource: ViewModifier {
    @Environment(AppModel.self) private var model
    let task: ArtelTask

    func body(content: Content) -> some View {
        content.onDrag {
            model.beginTaskDrag()
            return NSItemProvider(object: DragPayload.task(task) as NSString)
        }
    }
}

extension View {
    func taskDragSource(_ task: ArtelTask) -> some View {
        modifier(TaskDragSource(task: task))
    }
}

extension AppModel {
    func beginTaskDrag() {
        isDraggingTask = true
        Task { @MainActor [weak self] in
            while NSEvent.pressedMouseButtons != 0 && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.isDraggingTask = false
        }
    }

    func reloadAllTasks() {
        for p in state.projects {
            reloadTasks(of: p)
            reloadNoTasks(of: p)
        }
        refreshArtelDirty()
    }

    func reloadAllTasksAsync() async {
        let projects = state.projects
        let liveIDs = liveNoTaskSessionIDs
        let git = self.git
        struct ProjectLoadBatch: Sendable {
            let project: Project
            let tasks: [ArtelTask]
            let taskFP: [String: Date]
            let noTasks: [ArtelTask]
            let noTaskFP: [String: Date]
            let isGit: Bool
            let branch: String?
            let isDirty: Bool
        }
        let batches = await Task.detached(priority: .userInitiated) { () -> [ProjectLoadBatch] in
            projects.map { p in
                let loadedTasks = TaskStore.load(p)
                let tfp = TaskStore.fingerprint(p)
                let loadedNoTasks = NoTaskStore.load(p, preserving: liveIDs)
                let nfp = NoTaskStore.fingerprint(p, preserving: liveIDs, runCleanup: false)
                let isGit = ProjectValidator.isGitRepository(p.url)
                let branch = (isGit && p.baseBranch == nil) ? git?.currentBranch(p.path) : nil
                let isDirty = (isGit && p.storeArtelInGit)
                    ? !(git?.artelChanges(repo: p.path, taskDir: TaskStore.dirName(p)).isEmpty ?? true)
                    : false
                return ProjectLoadBatch(
                    project: p, tasks: loadedTasks, taskFP: tfp,
                    noTasks: loadedNoTasks, noTaskFP: nfp,
                    isGit: isGit, branch: branch, isDirty: isDirty
                )
            }
        }.value

        let liveProjectIDs = Set(state.projects.map(\.id))
        var nextGitRepos = gitRepoProjects.intersection(liveProjectIDs)
        var nextDirty = artelDirty.intersection(liveProjectIDs)
        var nextBranches = cachedBaseBranches.filter { liveProjectIDs.contains($0.key) }
        for batch in batches where liveProjectIDs.contains(batch.project.id) {
            applyLoadedTasks(batch.tasks, fingerprint: batch.taskFP, of: batch.project)
            applyLoadedNoTasks(batch.noTasks, fingerprint: batch.noTaskFP, of: batch.project)
            knownGitRepoChecks.insert(batch.project.id)
            if git != nil { baseBranchChecked.insert(batch.project.id) }
            if batch.isGit {
                nextGitRepos.insert(batch.project.id)
                if let branch = batch.branch { nextBranches[batch.project.id] = branch }
            } else {
                nextGitRepos.remove(batch.project.id)
                nextBranches.removeValue(forKey: batch.project.id)
            }
            if batch.isDirty {
                nextDirty.insert(batch.project.id)
            } else {
                nextDirty.remove(batch.project.id)
            }
        }
        if gitRepoProjects != nextGitRepos { gitRepoProjects = nextGitRepos }
        if artelDirty != nextDirty { artelDirty = nextDirty }
        if cachedBaseBranches != nextBranches { cachedBaseBranches = nextBranches }
        lastGitPollAt = Date()
    }

    func reloadTasks(of project: Project) {
        let loaded = TaskStore.load(project)
        let fp = TaskStore.fingerprint(project)
        applyLoadedTasks(loaded, fingerprint: fp, of: project)
    }

    func applyLoadedTasks(_ loaded: [ArtelTask], fingerprint: [String: Date], of project: Project) {
        taskFingerprints[project.id] = fingerprint
        let pending = Set(pendingTaskSaves.keys)
        var hydrated: [ArtelTask] = []
        hydrated.reserveCapacity(loaded.count)
        for var t in loaded {
            if let stored = state.taskRuntime[t.id] {
                t.applyRuntime(stored)
            } else if !t.runtimeState.isEmpty {
                state.taskRuntime[t.id] = t.runtimeState
            }
            hydrated.append(t)
        }
        var merged = hydrated.filter { !pending.contains($0.id) }
        merged += tasks.filter { $0.projectID == project.id && pending.contains($0.id) }
        for t in hydrated where !pending.contains(t.id) { taskBaselines[t.id] = t }
        let existing = tasks.filter { $0.projectID == project.id }
        guard existing != merged else { return }
        tasks.removeAll { $0.projectID == project.id }
        tasks.append(contentsOf: merged)
    }

    func syncTaskRuntime(_ task: ArtelTask) {
        let runtime = task.runtimeState
        if runtime.isEmpty {
            if state.taskRuntime[task.id] != nil { state.taskRuntime.removeValue(forKey: task.id) }
        } else if state.taskRuntime[task.id] != runtime {
            state.taskRuntime[task.id] = runtime
        }
    }

    func projectFilePaths(for projectID: UUID) -> [String] {
        projectFilesCache[projectID] ?? []
    }

    func ensureProjectFilesLoaded(for projectID: UUID, force: Bool = false) {
        if !force, let loadedAt = projectFilesLoadedAt[projectID],
           projectFilesCache[projectID] != nil,
           Date().timeIntervalSince(loadedAt) < 15 {
            return
        }
        guard let project = project(projectID) else { return }
        guard projectFilesLoading.insert(projectID).inserted else { return }
        let root = project.url
        let gitPath = git?.executable
        Task.detached(priority: .utility) { [weak self] in
            let files = ProjectFiles.list(root: root, git: gitPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.projectFilesLoading.remove(projectID)
                guard self.project(projectID) != nil else { return }
                self.projectFilesLoadedAt[projectID] = Date()
                if self.projectFilesCache[projectID] != files {
                    self.projectFilesCache[projectID] = files
                }
            }
        }
    }

    func pollTasks(checkGit: Bool) {
        for p in state.projects {
            if TaskStore.fingerprint(p) != taskFingerprints[p.id] { reloadTasks(of: p) }
            if NoTaskStore.fingerprint(p, preserving: liveNoTaskSessionIDs) != noTaskFingerprints[p.id] {
                reloadNoTasks(of: p)
            }
        }
        if checkGit { refreshArtelDirty() }
        if let t = task(openedTaskID) {
            let url = t.directory.appendingPathComponent(TaskHistory.fileName)
            let m = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            if m != openedHistoryModified {
                openedHistoryModified = m
                historyVersion += 1
            }
        }
    }

    func refreshArtelDirty() {
        guard let git, !isRefreshingArtelDirty else { return }
        isRefreshingArtelDirty = true
        lastGitPollAt = Date()
        let projects = state.projects
        Task.detached(priority: .utility) { [weak self] in
            var dirty: Set<UUID> = []
            var gitRepos: Set<UUID> = []
            var branches: [UUID: String] = [:]
            for p in projects {
                guard ProjectValidator.isGitRepository(p.url) else { continue }
                gitRepos.insert(p.id)
                if p.baseBranch == nil, let branch = git.currentBranch(p.path) {
                    branches[p.id] = branch
                }
                if p.storeArtelInGit,
                   !git.artelChanges(repo: p.path, taskDir: TaskStore.dirName(p)).isEmpty {
                    dirty.insert(p.id)
                }
            }
            let dirtySnap = dirty
            let gitReposSnap = gitRepos
            let branchesSnap = branches
            let checkedIDs = Set(projects.map(\.id))
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRefreshingArtelDirty = false
                self.knownGitRepoChecks.formUnion(checkedIDs)
                self.baseBranchChecked.formUnion(checkedIDs)
                let liveProjectIDs = Set(self.state.projects.map(\.id))

                var nextGitRepos = self.gitRepoProjects.intersection(liveProjectIDs)
                for id in checkedIDs where liveProjectIDs.contains(id) {
                    if gitReposSnap.contains(id) { nextGitRepos.insert(id) } else { nextGitRepos.remove(id) }
                }
                if self.gitRepoProjects != nextGitRepos {
                    self.gitRepoProjects = nextGitRepos
                }

                var nextDirty = self.artelDirty.intersection(liveProjectIDs)
                for id in checkedIDs where liveProjectIDs.contains(id) {
                    if dirtySnap.contains(id) { nextDirty.insert(id) } else { nextDirty.remove(id) }
                }
                if self.artelDirty != nextDirty {
                    self.artelDirty = nextDirty
                }

                var nextBranches = self.cachedBaseBranches.filter {
                    liveProjectIDs.contains($0.key) && nextGitRepos.contains($0.key)
                }
                for id in checkedIDs where liveProjectIDs.contains(id) {
                    if let branch = branchesSnap[id] {
                        nextBranches[id] = branch
                    } else if !gitReposSnap.contains(id) {
                        nextBranches.removeValue(forKey: id)
                    }
                }
                if self.cachedBaseBranches != nextBranches {
                    self.cachedBaseBranches = nextBranches
                }
            }
        }
    }

    func task(_ id: String?) -> ArtelTask? {
        guard let id else { return nil }
        return tasks.first { $0.id == id }
    }

    func task(for record: SessionRecord) -> ArtelTask? {
        guard let taskID = record.taskID else { return nil }
        return tasks.first { $0.projectID == record.projectID && $0.taskID == taskID }
    }

    var selectedTask: ArtelTask? { task(selectedTaskID) }

    func record(_ task: ArtelTask, _ entry: TaskHistoryEntry) {
        try? TaskHistory.append(entry, in: task.directory)
        historyVersion += 1
    }

    func request(focus: FocusRequest) {
        if section == .projects && !showsProjectFiles {
            focusRequest = .docsSearch
            return
        }
        if section != .tasks { section = .tasks }
        focusRequest = focus
    }

    func openProjectDocs(_ projectID: UUID, path: String? = ProjectDocs.claudeMD) {
        docsProjectID = projectID
        docsPath = path
        section = .projects
    }

    func sessions(for task: ArtelTask) -> [SessionRecord] {
        state.sessions.filter { $0.projectID == task.projectID && $0.taskID == task.taskID }
    }

    func activeSession(for task: ArtelTask) -> SessionRecord? {
        sessions(for: task).first { status($0.id).activity != .exited }
    }

    var sidebarFilter: TaskFilter { section == .workspace ? TaskFilter() : taskFilter }

    func visibleTasks(of project: Project) -> [ArtelTask] {
        let taskFilter = sidebarFilter
        guard taskFilter.projects.isEmpty || taskFilter.projects.contains(project.id) else { return [] }
        return tasks.filter { $0.projectID == project.id && taskFilter.matches($0) }.sorted { a, b in
            if a.status.sortRank != b.status.sortRank { return a.status.sortRank < b.status.sortRank }
            return a.updated > b.updated
        }
    }

    func launchBlocker(for task: ArtelTask) -> String? {
        if task.status.isClosed { return "The task is closed" }
        if launchingTasks.contains(task.id) { return "The task is launching" }
        if let s = activeSession(for: task), status(s.id).activity == .working || status(s.id).activity == .starting {
            return "The task is already running in session “\(s.name)”"
        }
        return nil
    }

    func requestNewTask(projectID: UUID? = nil, title: String = "") {
        guard newTaskDraft == nil else { return }
        let filteredProjectID = (section == .tasks && taskFilter.projects.count == 1) ? taskFilter.projects.first : nil
        guard let project = (projectID ?? filteredProjectID ?? focusedOrSelectedProjectID).flatMap(project) ?? state.projects.first
        else { return }
        newTaskInTaskWindow = keyWindowIsTask && isTaskWindowOpen
        newTaskDraft = TaskDraft(project: project, title: title,
                                 body: state.settings.taskTemplate ?? ArtelTask.bodyTemplate(),
                                 agent: suggestedAgentID)
    }

    var isTaskWindowOpen: Bool { openedTaskID != nil || openedNoTaskID != nil }

    var hasFlowDialog: Bool {
        taskLaunch != nil || doneRequest != nil || editorRequest != nil || errorMessage != nil
            || taskToDelete != nil || confirmClearDone || pendingAgentTrust != nil
    }

    func syncFlowHost() {
        guard !hasFlowDialog else { return }
        flowHostIsTask = keyWindowIsTask && isTaskWindowOpen
    }

    func noteKeyWindow(_ window: NSWindow) {
        let w = window.sheetParent ?? window
        guard w.styleMask.contains(.titled) else { return }
        keyWindowIsMain = w === mainWindow
        keyWindowIsTask = w === taskWindow
        syncFlowHost()
    }

    func taskWindowWillClose(_ window: NSWindow) {
        guard window === taskWindow else { return }
        flushTaskSaves()
        taskWindow = nil
        openedTaskID = nil
        openedNoTaskID = nil
        keyWindowIsTask = false
        flowHostIsTask = false
        newTaskInTaskWindow = false
    }

    func closeCommand() {
        if keyWindowIsMain {
            if section == .workspace { requestStopSession() }
        } else if let w = NSApp.keyWindow, w.sheetParent == nil {
            w.performClose(nil)
        }
    }

    var closeCommandTitle: String { keyWindowIsMain && section == .workspace ? "Close Session…" : "Close Window" }
    var closeCommandDisabled: Bool {
        keyWindowIsMain && (section != .workspace || (focusedSessionID == nil && state.expandedSessionID == nil))
    }

    func cleanupStagedDraft(_ stagedDir: URL?) {
        guard let stagedDir else { return }
        let parent = stagedDir.deletingLastPathComponent()
        let target = parent.lastPathComponent.hasPrefix("adel-draft-") || parent.lastPathComponent.hasPrefix("adel-dup-")
            ? parent : stagedDir
        try? FileManager.default.removeItem(at: target)
    }

    @discardableResult
    func createTask(_ draft: TaskDraft, openWindow: Bool = true) -> ArtelTask? {
        guard let project = project(draft.projectID) else {
            errorMessage = "The task's project wasn't found"
            return nil
        }
        guard draft.canCreate else { return nil }
        do {
            let existing = tasks.filter { $0.projectID == project.id }
            let task = try TaskStore.create(draft, project: project, existing: existing)
            cleanupStagedDraft(draft.stagedAttachmentsDir)
            tasks.append(task)
            record(task, TaskHistoryEntry(actor: .operator, kind: .created, text: "Task created"))
            taskFingerprints[project.id] = TaskStore.fingerprint(project)
            taskBaselines[task.id] = task
            newTaskDraft = nil
            selectedTaskID = task.id
            if openWindow { openTask(task.id) }
            refreshArtelDirty()
            return task
        } catch {
            errorMessage = "Couldn't create the task: \(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func createAndLaunch(_ draft: TaskDraft, model: String?, permissionMode: String?, useWorktree: Bool,
                         placement: PanePlacement = PanePlacement()) -> ArtelTask? {
        guard let project = project(draft.projectID) else {
            errorMessage = "The task's project wasn't found"
            return nil
        }
        guard draft.canCreate else { return nil }
        let resolvedAgent = agent(forID: draft.agent, projectID: project.id)
        guard checkNetwork(for: resolvedAgent) else { return nil }
        guard tmux != nil, isKnownAgent(draft.agent, projectID: project.id),
              agentPath(for: draft.agent, projectID: project.id) != nil else {
            errorMessage = isKnownAgent(draft.agent, projectID: project.id)
                ? "Install tmux and \(resolvedAgent.displayName) first."
                : "Agent “\(draft.agent)” was not found. Choose another agent."
            return nil
        }
        if useWorktree && git == nil {
            errorMessage = "A worktree requires git."
            return nil
        }
        guard ensureAgentTrusted(agentID: draft.agent, projectID: project.id, proceed: { [weak self] in
            self?.createAndLaunch(draft, model: model, permissionMode: permissionMode,
                                  useWorktree: useWorktree, placement: placement)
        }) else {
            return nil
        }
        var updatedDraft = draft
        updatedDraft.model = model
        guard let task = createTask(updatedDraft, openWindow: false) else { return nil }
        let request = TaskLaunchRequest(taskID: task.id, sessionID: nil)
        launch(request, agentID: draft.agent, model: model, hasExplicitModel: true,
               permissionMode: permissionMode, saveModel: false, clearContext: true,
               useWorktree: useWorktree, placement: placement)
        return task
    }

    func requestDeleteTask(_ task: ArtelTask, fromTaskWindow: Bool? = nil) {
        if let fromTaskWindow { flowHostIsTask = fromTaskWindow && isTaskWindowOpen }
        taskToDelete = task
    }

    func deleteTask(_ task: ArtelTask, removeWorktree: Bool = true) {
        guard let project = project(task.projectID) else { return }
        let current = self.task(task.id) ?? task
        let taskID = current.id
        let taskSessions = sessions(for: current)
        for s in taskSessions {
            pendingArchiveTasks.removeValue(forKey: s.id)?.cancel()
        }
        let archiveQueue = self.archiveQueue
        let git = self.git
        let repoPath = project.path
        let wt = removeWorktree ? current.worktree : nil
        let branchToDelete = removeWorktree ? current.branch : nil

        Task.detached(priority: .userInitiated) { [weak self] in
            archiveQueue.sync {}
            let trashResult = Result<Void, Error> {
                try TaskStore.trash(current)
            }
            let nextFP = TaskStore.fingerprint(project)
            var worktreeError: Error?
            if case .success = trashResult, let git, let wt {
                do {
                    try git.removeWorktree(repo: repoPath, path: wt)
                    if let branch = branchToDelete {
                        _ = try? git.deleteBranch(repo: repoPath, branch: branch, force: false)
                    }
                } catch {
                    worktreeError = error
                }
            }
            let wtFailure = worktreeError
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch trashResult {
                case .failure(let error):
                    self.errorMessage = "Couldn't delete \(current.taskID): \(error.localizedDescription)"
                    return
                case .success:
                    self.pendingTaskSaves.removeValue(forKey: taskID)?.cancel()
                    self.discardDraft(.task(taskID))
                    var stoppedAny = false
                    for s in self.sessions(for: current) {
                        self.stopSession(s.id, saveImmediately: false, archive: false)
                        stoppedAny = true
                    }
                    if stoppedAny { self.saveImmediatelyAsync() }
                    self.tasks.removeAll { $0.id == taskID }
                    self.taskBaselines.removeValue(forKey: taskID)
                    self.state.taskRuntime.removeValue(forKey: taskID)
                    if self.openedTaskID == taskID { self.openedTaskID = nil }
                    if self.selectedTaskID == taskID { self.selectedTaskID = nil }
                    if self.taskToDelete?.id == taskID { self.taskToDelete = nil }
                    self.taskFingerprints[project.id] = nextFP
                    self.refreshArtelDirty()
                    if let wtFailure {
                        self.errorMessage = "The task was deleted, but git couldn't remove its worktree: \(wtFailure.localizedDescription)"
                    }
                }
            }
        }
    }

    @discardableResult
    func duplicateTask(_ task: ArtelTask) -> ArtelTask? {
        guard let project = project(task.projectID) else { return nil }
        let fm = FileManager.default
        let staged = fm.temporaryDirectory.appendingPathComponent("adel-dup-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let files = (try? fm.contentsOfDirectory(at: task.attachmentsDir, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])) ?? []
        var hasStaged = false
        if !files.isEmpty {
            do {
                try fm.createDirectory(at: staged, withIntermediateDirectories: true)
                for file in files {
                    try fm.copyItem(at: file, to: staged.appendingPathComponent(file.lastPathComponent))
                }
                hasStaged = true
            } catch {
                try? fm.removeItem(at: staged)
                errorMessage = "Couldn't copy task attachments: \(error.localizedDescription)"
                return nil
            }
        }
        var draft = TaskDraft(project: project, title: task.title, body: task.body,
                              agent: task.agent, stagedAttachmentsDir: hasStaged ? staged : nil)
        draft.model = task.model
        let created = createTask(draft, openWindow: true)
        if created == nil, hasStaged { try? fm.removeItem(at: staged) }
        return created
    }

    func clearableDoneTasks() -> [ArtelTask] {
        var filter = taskFilter
        filter.statuses = [.done]
        let projectIDs = Set(state.projects.map(\.id))
        return tasks.filter { task in
            projectIDs.contains(task.projectID)
                && filter.matches(task)
                && activeSession(for: task) == nil
                && task.worktree == nil
        }
    }

    func requestClearDone() {
        let candidates = clearableDoneTasks().map(\.id)
        guard !candidates.isEmpty else { return }
        flowHostIsTask = false
        clearDoneCandidateIDs = candidates
        confirmClearDone = true
    }

    func clearDoneTasks() {
        let candidateIDs = clearDoneCandidateIDs.isEmpty ? clearableDoneTasks().map(\.id) : clearDoneCandidateIDs
        clearDoneCandidateIDs = []
        let targets = candidateIDs.compactMap { id -> (ArtelTask, Project)? in
            guard let t = task(id), t.status == .done, activeSession(for: t) == nil, t.worktree == nil,
                  let p = project(t.projectID) else { return nil }
            return (t, p)
        }
        guard !targets.isEmpty else { return }
        for (t, _) in targets {
            for s in sessions(for: t) {
                pendingArchiveTasks.removeValue(forKey: s.id)?.cancel()
            }
        }
        let archiveQueue = self.archiveQueue
        let uniqueProjects = Dictionary(targets.map { ($0.1.id, $0.1) }, uniquingKeysWith: { first, _ in first })
        Task.detached(priority: .userInitiated) { [weak self] in
            archiveQueue.sync {}
            var deletedIDs: [String] = []
            var firstError: String?
            for (t, _) in targets {
                do {
                    try TaskStore.trash(t)
                    deletedIDs.append(t.id)
                } catch {
                    if firstError == nil { firstError = "Couldn't delete \(t.taskID): \(error.localizedDescription)" }
                }
            }
            var fingerprints: [UUID: [String: Date]] = [:]
            for (pid, p) in uniqueProjects {
                fingerprints[pid] = TaskStore.fingerprint(p)
            }
            let deletedSet = Set(deletedIDs)
            let fps = fingerprints
            let failure = firstError
            await MainActor.run { [weak self] in
                guard let self else { return }
                var stoppedAny = false
                for id in deletedSet {
                    if let current = self.task(id) {
                        for s in self.sessions(for: current) {
                            self.stopSession(s.id, saveImmediately: false, archive: false)
                            stoppedAny = true
                        }
                    }
                    self.pendingTaskSaves.removeValue(forKey: id)?.cancel()
                    self.discardDraft(.task(id))
                    self.taskBaselines.removeValue(forKey: id)
                    self.state.taskRuntime.removeValue(forKey: id)
                    if self.openedTaskID == id { self.openedTaskID = nil }
                    if self.selectedTaskID == id { self.selectedTaskID = nil }
                    if self.taskToDelete?.id == id { self.taskToDelete = nil }
                }
                if stoppedAny { self.saveImmediatelyAsync() }
                self.tasks.removeAll { deletedSet.contains($0.id) }
                for (pid, fp) in fps { self.taskFingerprints[pid] = fp }
                self.refreshArtelDirty()
                if let failure { self.errorMessage = failure }
            }
        }
    }

    func updateTask(_ task: ArtelTask, debounce: Bool = true, statusActor: TaskHistoryEntry.Actor = .operator) {
        guard let i = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var t = task
        if tasks[i].status != t.status {
            record(t, TaskHistoryEntry(actor: statusActor, kind: .status, from: tasks[i].status, to: t.status))
        }
        t.updated = Date()
        tasks[i] = t
        syncTaskRuntime(t)
        pendingTaskSaves[t.id]?.cancel()
        let id = t.id
        pendingTaskSaves[id] = Task { [weak self] in
            if debounce { try? await Task.sleep(for: .milliseconds(600)) }
            guard !Task.isCancelled, let self else { return }
            self.writeTask(id)
        }
    }

    func flushTaskSaves() {
        for id in Array(pendingTaskSaves.keys) { writeTask(id) }
    }

    private func writeTask(_ id: String) {
        pendingTaskSaves[id]?.cancel()
        pendingTaskSaves.removeValue(forKey: id)
        guard var t = task(id), let project = project(t.projectID) else { return }
        if let base = taskBaselines[id], let text = try? String(contentsOf: t.file, encoding: .utf8),
           let disk = TaskFile.parse(text, projectID: t.projectID, directory: t.directory),
           !disk.portableEqual(to: base) {
            t = ArtelTask.merged(local: t, base: base, disk: disk)
            if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i] = t }
        }
        syncTaskRuntime(t)
        do {
            try TaskStore.save(t, project: project)
            taskBaselines[id] = t
            taskFingerprints[project.id] = TaskStore.fingerprint(project)
            if project.storeArtelInGit { artelDirty.insert(project.id) }
        } catch {
            errorMessage = "Couldn't save \(t.taskID): \(error.localizedDescription)"
        }
    }

    func requestLaunch(taskID: String, intoSession sessionID: String?) {
        guard let task = task(taskID) else { return }
        if let blocker = launchBlocker(for: task) {
            errorMessage = blocker
            return
        }
        if let sessionID {
            guard let record = record(sessionID) else { return }
            guard !record.isTerminal else {
                errorMessage = "“\(record.name)” is a terminal. Drop the task onto an agent session or onto “+”."
                return
            }
            let activity = status(sessionID).activity
            guard Self.canReceiveTask(activity) else {
                errorMessage = "Session “\(record.name)” is busy (\(activity.title)). Drag the task onto “+” to open a new one."
                return
            }
        }
        guard tmux != nil, isReady else {
            let resolved = agent(for: task)
            errorMessage = "Install tmux and \(resolved.displayName) first."
            return
        }
        taskLaunch = TaskLaunchRequest(taskID: taskID, sessionID: sessionID)
    }

    static func canReceiveTask(_ activity: SessionActivity) -> Bool {
        [.ready, .idle, .exited, .error].contains(activity)
    }

    var promptFrame: String { state.settings.promptFrame ?? PromptTemplate.defaultFrame }

    func launch(_ request: TaskLaunchRequest, agentID: String? = nil, model: String?,
                hasExplicitModel: Bool = false, permissionMode: String? = nil, saveModel: Bool,
                clearContext: Bool, useWorktree: Bool, placement: PanePlacement = PanePlacement()) {
        guard saveDraft(.task(request.taskID)) else { return }
        guard var task = task(request.taskID), let project = project(task.projectID) else { return }
        let chosenAgentID = agentID ?? task.agent
        let resolvedAgent = agent(forID: chosenAgentID, projectID: project.id)
        guard checkNetwork(for: resolvedAgent) else { return }
        guard tmux != nil, isKnownAgent(chosenAgentID, projectID: project.id),
              agentPath(for: chosenAgentID, projectID: project.id) != nil else {
            errorMessage = isKnownAgent(chosenAgentID, projectID: project.id)
                ? "Install tmux and \(resolvedAgent.displayName) first."
                : "Agent “\(chosenAgentID)” was not found. Choose another agent for \(task.taskID)."
            return
        }
        let wantsWorktree = useWorktree || task.worktree != nil
        if wantsWorktree && git == nil {
            errorMessage = "A worktree requires git."
            return
        }
        guard ensureAgentTrusted(agentID: chosenAgentID, projectID: project.id, proceed: { [weak self] in
            self?.launch(request, agentID: agentID, model: model, hasExplicitModel: hasExplicitModel,
                         permissionMode: permissionMode, saveModel: saveModel, clearContext: clearContext,
                         useWorktree: useWorktree, placement: placement)
        }) else {
            return
        }
        let branch = task.branch ?? WorktreeLayout.branch(for: task)
        let worktree = task.worktree ?? WorktreeLayout.path(project: project, taskID: task.taskID)
        let fallbackBase = baseBranch(for: project)
        let explicitBase = project.baseBranch
        let needsRepoCheck = task.worktree == nil
        let git = self.git
        launchingTasks.insert(task.id)

        Task {
            if wantsWorktree, let git {
                let result: Result<(isGit: Bool, branch: String?), Error> = await Task.detached(priority: .userInitiated) {
                    let isGit = ProjectValidator.isGitRepository(project.url)
                    if needsRepoCheck && !isGit {
                        return .success((isGit: false, branch: nil))
                    }
                    let liveBranch = explicitBase ?? git.currentBranch(project.path)
                    let base = liveBranch ?? fallbackBase
                    return Result {
                        try git.ensureWorktree(repo: project.path, path: worktree, branch: branch, base: base,
                                               taskDir: TaskStore.dirName(project))
                        return (isGit: isGit, branch: explicitBase == nil ? liveBranch : nil)
                    }
                }.value
                switch result {
                case .failure(let error):
                    launchingTasks.remove(task.id)
                    errorMessage = "Couldn't prepare the worktree for \(task.taskID): \(error.localizedDescription)"
                    return
                case .success(let info):
                    knownGitRepoChecks.insert(project.id)
                    if info.isGit {
                        if !gitRepoProjects.contains(project.id) { gitRepoProjects.insert(project.id) }
                        if let liveBranch = info.branch, cachedBaseBranches[project.id] != liveBranch {
                            cachedBaseBranches[project.id] = liveBranch
                        }
                    } else if needsRepoCheck {
                        gitRepoProjects.remove(project.id)
                        launchingTasks.remove(task.id)
                        errorMessage = "Project “\(project.name)” isn't a git repository, so a separate worktree isn't available."
                        return
                    }
                }
            }
            launchingTasks.remove(task.id)
            task = self.task(request.taskID) ?? task
            let targetAgent = self.agent(forID: chosenAgentID, projectID: project.id)
            guard checkNetwork(for: targetAgent) else { return }
            if let id = request.sessionID, let session = record(id), usesPreviousNetwork(session) || pendingNetworkSessions.contains(id) {
                errorMessage = "This session is waiting for network setup or uses an earlier network configuration. Launch the task in a new session."
                return
            }
            let sessionModel: String? = hasExplicitModel ? model : (model ?? (chosenAgentID == task.agent ? task.model : nil))
            let cwd = wantsWorktree ? worktree : project.path
            if wantsWorktree {
                task.branch = branch
                task.worktree = worktree
            }
            if task.status == .new { task.status = .inProgress }
            if saveModel {
                task.agent = chosenAgentID
                task.model = sessionModel
            }
            record(task, TaskHistoryEntry(actor: .artel, kind: .launch,
                                          text: "Agent launched"
                                              + (request.sessionID == nil ? " in a new session" : " in session “\(self.record(request.sessionID!)?.name ?? "")”")
                                              + (wantsWorktree ? ", worktree \(branch)" : ", in the project")
                                              + (sessionModel.map { ", model \($0)" } ?? "")))
            let prompt = TaskPrompt.build(task: task, project: project, worktree: wantsWorktree ? worktree : nil,
                                          frame: promptFrame)
            let permission = targetAgent.permissionMode(for: permissionMode ?? targetAgent.defaultPermissionMode ?? project.permissionMode)

            if let sessionID = request.sessionID, var record = record(sessionID) {
                let sameTask = record.taskID == task.taskID && record.projectID == task.projectID
                    && record.cwd == cwd && record.agentID == chosenAgentID
                if sameTask && status(sessionID).activity != .exited {
                    continueInSession(record, prompt: prompt, clearContext: clearContext, model: sessionModel)
                } else {
                    terminals.discard(record.id)
                    record.name = Self.sessionName(for: task)
                    record.projectID = task.projectID
                    record.taskID = task.taskID
                    record.agentID = chosenAgentID
                    record.cwd = cwd
                    record.model = sessionModel
                    record.permissionMode = permission
                    record.conversationID = UUID().uuidString.lowercased()
                    record.exited = false
                    replace(record)
                    setStatus(SessionStatus(activity: .starting), for: record.id)
                    terminalEpoch[record.id, default: 0] += 1
                    launch(record, resume: false, prompt: prompt, killExisting: true)
                    saveImmediatelyAsync()
                }
                if !task.sessions.contains(record.id) { task.sessions.append(record.id) }
                updateTask(task, debounce: false, statusActor: .artel)
                focus(record.id)
            } else {
                var record = SessionRecord(name: Self.sessionName(for: task), projectID: project.id, cwd: cwd,
                                           agentID: chosenAgentID, model: sessionModel,
                                           permissionMode: permission, tabID: selectedTabID)
                record.taskID = task.taskID
                record.conversationID = UUID().uuidString.lowercased()
                logOffsets[record.id] = 0
                state.lastSessionSettings = SessionLaunchSettings(record)
                state.sessions.append(record)
                addPane(record.id, placement: placement)
                saveImmediatelyAsync()
                setStatus(SessionStatus(activity: .starting), for: record.id)
                task.sessions.append(record.id)
                updateTask(task, debounce: false, statusActor: .artel)
                launch(record, resume: false, prompt: prompt)
                focus(record.id)
            }
        }
    }

    func continueInSession(_ record: SessionRecord, prompt: String, clearContext: Bool, model: String?) {
        guard let tmux else { return }
        var record = record
        let name = record.tmuxName
        let id = record.id
        let codex = (agent(for: record).baseAgentID ?? record.agentID) == CodexAgent.id
        let kimi = (agent(for: record).baseAgentID ?? record.agentID) == KimiCodeAgent.id
        let changeModel = model != nil && model != record.model
        if (codex && (clearContext || changeModel)) || (kimi && changeModel) {
            let resume = codex && !clearContext
            if resume {
                let currentStatus = status(id)
                guard let conversation = currentStatus.claudeSessionID else {
                    errorMessage = "Changing the model requires a saved Codex conversation. Check /hooks or choose to clear context."
                    return
                }
                let sessionAgent = agent(for: record)
                let transcriptPath = currentStatus.transcriptPath
                let cwd = record.cwd
                Task { [weak self] in
                    let canResume = await Task.detached(priority: .userInitiated) {
                        sessionAgent.canResume(conversationID: conversation, transcriptPath: transcriptPath, cwd: cwd)
                    }.value
                    guard let self else { return }
                    guard canResume else {
                        self.errorMessage = "Changing the model requires a saved Codex conversation. Check /hooks or choose to clear context."
                        return
                    }
                    guard var current = self.record(id) else { return }
                    current.conversationID = conversation
                    current.model = model ?? current.model
                    current.exited = false
                    self.replace(current)
                    self.terminals.discard(id)
                    self.setStatus(SessionStatus(activity: .starting), for: id)
                    self.terminalEpoch[id, default: 0] += 1
                    self.launch(current, resume: true, prompt: prompt, killExisting: true)
                }
                return
            }
            record.conversationID = UUID().uuidString.lowercased()
            terminals.discard(id)
            record.model = model ?? record.model
            record.exited = false
            replace(record)
            setStatus(SessionStatus(activity: .starting), for: id)
            terminalEpoch[id, default: 0] += 1
            launch(record, resume: false, prompt: prompt, killExisting: true)
            return
        }
        let supportsHooks = agent(for: record).supportsHooks
        Task { [weak self] in
            do {
                if clearContext && supportsHooks {
                    try await tmux.sendLineAsync("/clear", to: name)
                    for _ in 0..<30 {
                        try? await Task.sleep(for: .milliseconds(200))
                        guard let self else { return }
                        if self.status(id).activity == .ready { break }
                    }
                }
                if let model, model != record.model, supportsHooks {
                    try await tmux.sendLineAsync("/model \(model)", to: name)
                    try? await Task.sleep(for: .milliseconds(800))
                    guard let self else { return }
                    var updated = self.record(id) ?? record
                    updated.model = model
                    self.replace(updated)
                }
                try await tmux.pasteAsync(prompt, into: name, submit: true)
            } catch {
                self?.errorMessage = "Couldn't send the task to the session: \(error.localizedDescription)"
            }
        }
    }

    static func sessionName(for task: ArtelTask) -> String { "\(task.taskID) · \(task.title)" }

    func requestCommit(projectID: UUID) {
        guard let git, let project = project(projectID) else { return }
        guard isGitRepository(project) else {
            errorMessage = "Project “\(project.name)” isn't a git repository."
            return
        }
        guard project.storeArtelInGit else {
            errorMessage = "Keeping .artel/ in git is turned off for “\(project.name)”. Enable it in Project Settings to commit tasks."
            return
        }
        flushTaskSaves()
        let repoPath = project.path
        let projectName = project.name
        Task.detached(priority: .userInitiated) { [weak self] in
            let taskDir = TaskStore.dirName(project)
            let changes = git.artelChanges(repo: repoPath, taskDir: taskDir)
            let preview = TaskCommitPreview(taskDir: taskDir, changes: changes)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !changes.isEmpty else {
                    self.errorMessage = "There are no changes in \(taskDir)/ of project “\(projectName)”."
                    self.artelDirty.remove(projectID)
                    return
                }
                let projectTasks = self.tasks.filter { $0.projectID == projectID }
                self.commitRequest = CommitRequest(
                    projectID: projectID,
                    preview: preview,
                    message: Self.commitMessage(changes: changes, taskDir: taskDir, tasks: projectTasks)
                )
            }
        }
    }

    func performCommit(_ request: CommitRequest, message: String) {
        guard let git, let project = project(request.projectID) else { return }
        let requestID = request.id
        guard committingRequestIDs.insert(requestID).inserted else { return }
        let repoPath = project.path
        let projectID = project.id
        Task.detached(priority: .userInitiated) { [weak self] in
            let taskDir = TaskStore.dirName(project)
            let result = Result { try git.commitArtel(repo: repoPath, taskDir: taskDir, message: message) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.committingRequestIDs.remove(requestID)
                switch result {
                case .success:
                    self.artelDirty.remove(projectID)
                    if self.commitRequest?.id == requestID {
                        self.commitRequest = nil
                    }
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    static func commitMessage(changes: [String], taskDir: String = TaskStore.folderName, tasks: [ArtelTask]) -> String {
        var parts: [String] = []
        var seen = Set<String>()
        for line in changes {
            let path = String(line.dropFirst(3))
            let comps = path.split(separator: "/")
            guard comps.count >= 3, comps[0] == taskDir, comps[1] == "tasks" else { continue }
            let folder = String(comps[2])
            guard let task = tasks.first(where: { $0.directory.lastPathComponent == folder }), seen.insert(task.taskID).inserted else { continue }
            let added = line.hasPrefix("??") || line.hasPrefix("A")
            parts.append(added ? "\(task.taskID) created" : "\(task.taskID) → \(task.status.rawValue)")
        }
        return parts.isEmpty ? "artel: update tasks" : "artel: " + parts.joined(separator: ", ")
    }

    var focusedOrSelectedProjectID: UUID? {
        if section == .tasks && taskFilter.projects.count == 1 {
            return taskFilter.projects.first
        }
        return selectedTask?.projectID ?? focusedProjectID
    }
}
