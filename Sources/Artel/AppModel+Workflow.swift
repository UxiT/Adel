import ArtelCore
import AppKit

struct DoneRequest: Identifiable {
    let id = UUID()
    var taskID: String
}

extension AppModel {
    func baseBranch(for project: Project) -> String {
        if let explicit = project.baseBranch { return explicit }
        if let cached = cachedBaseBranches[project.id] { return cached }
        refreshBaseBranchIfNeeded(for: project)
        return "main"
    }

    func refreshBaseBranchIfNeeded(for project: Project) {
        guard project.baseBranch == nil, cachedBaseBranches[project.id] == nil else { return }
        guard !baseBranchChecked.contains(project.id) else { return }
        guard let git else { return }
        let projectID = project.id
        guard baseBranchRefreshing.insert(projectID).inserted else { return }
        let projectPath = project.path
        let projectURL = project.url
        Task.detached(priority: .utility) { [weak self] in
            let isGit = ProjectValidator.isGitRepository(projectURL)
            let branch = isGit ? git.currentBranch(projectPath) : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.baseBranchRefreshing.remove(projectID)
                guard self.project(projectID) != nil else { return }
                self.knownGitRepoChecks.insert(projectID)
                self.baseBranchChecked.insert(projectID)
                if isGit {
                    if !self.gitRepoProjects.contains(projectID) {
                        self.gitRepoProjects.insert(projectID)
                    }
                    if let branch, self.cachedBaseBranches[projectID] != branch {
                        self.cachedBaseBranches[projectID] = branch
                    }
                } else {
                    if self.gitRepoProjects.contains(projectID) {
                        self.gitRepoProjects.remove(projectID)
                    }
                    self.cachedBaseBranches.removeValue(forKey: projectID)
                }
            }
        }
    }

    func setStatus(_ task: ArtelTask, _ status: TaskStatus) {
        guard task.status != status else { return }
        if status == .done, task.worktree != nil {
            doneRequest = DoneRequest(taskID: task.id)
            return
        }
        var t = task
        t.status = status
        updateTask(t, debounce: false)
    }

    func closeTask(_ task: ArtelTask, stopSessions: Bool, removeWorktree: Bool, deleteBranch: Bool) {
        guard let project = project(task.projectID) else { return }
        var t = self.task(task.id) ?? task
        if stopSessions || removeWorktree {
            var stoppedAny = false
            for s in sessions(for: t) where stopSessions || s.cwd == t.worktree {
                stopSession(s.id, saveImmediately: false)
                stoppedAny = true
            }
            if stoppedAny { saveImmediatelyAsync() }
        }
        t.status = .done
        updateTask(t, debounce: false)

        guard removeWorktree, let git, let wt = t.worktree else { return }
        let taskID = t.id
        let repoPath = project.path
        let branchToDelete = deleteBranch ? t.branch : nil
        Task.detached(priority: .userInitiated) { [weak self] in
            var removedWorktree = false
            var deletedBranch: String?
            var gitError: Error?
            do {
                try git.removeWorktree(repo: repoPath, path: wt)
                removedWorktree = true
                if let branch = branchToDelete {
                    try git.deleteBranch(repo: repoPath, branch: branch, force: false)
                    deletedBranch = branch
                }
            } catch {
                gitError = error
            }
            let didRemoveWorktree = removedWorktree
            let removedBranch = deletedBranch
            let failure = gitError
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard var current = self.task(taskID) else {
                    if let failure {
                        self.errorMessage = "Git couldn't remove the worktree or branch: \(failure.localizedDescription)"
                    }
                    return
                }
                var changed = false
                if didRemoveWorktree {
                    self.record(current, TaskHistoryEntry(actor: .artel, kind: .note, text: "Worktree removed"))
                    current.worktree = nil
                    changed = true
                }
                if let branch = removedBranch {
                    self.record(current, TaskHistoryEntry(actor: .artel, kind: .note, text: "Branch \(branch) deleted"))
                    current.branch = nil
                    changed = true
                }
                if changed {
                    self.syncTaskRuntime(current)
                    self.updateTask(current, debounce: false)
                }
                if let failure {
                    self.errorMessage = "The task is closed, but git couldn't remove the worktree or branch: \(failure.localizedDescription)"
                }
            }
        }
    }
}
