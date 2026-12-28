import ArtelCore
import Foundation

extension AppModel {

    func approvePermission(_ sessionID: String) {
        guard let tmux, let record = record(sessionID) else { return }
        let name = record.tmuxName
        clearPendingPermission(sessionID, nextActivity: .working)
        Task.detached {
            try? tmux.sendKeys(["Enter"], to: name)
        }
    }

    func denyPermission(_ sessionID: String) {
        guard let tmux, let record = record(sessionID) else { return }
        let name = record.tmuxName
        clearPendingPermission(sessionID, nextActivity: .ready)
        Task.detached {
            try? tmux.sendKeys(["Escape"], to: name)
        }
    }

    func handleTerminalEscape(_ sessionID: String) {
        clearPendingPermission(sessionID, nextActivity: .ready)
    }

    func handleTerminalReturn(_ sessionID: String) {
        guard let record = record(sessionID) else { return }
        if record.isTerminal {
            refreshTerminalHeaderAfterReturn(record)
            return
        }
        guard status(sessionID).activity == .waitingPermission else { return }
        if usesCodexHooks(record) {
            scheduleCodexPermissionCheck(for: sessionID, delays: [.milliseconds(150), .milliseconds(450)])
        } else {
            clearPendingPermission(sessionID, nextActivity: .working)
        }
    }

    func scheduleCodexPermissionCheck(for sessionID: String,
                                      delays: [Duration] = [.milliseconds(200), .milliseconds(450), .milliseconds(900)]) {
        cancelCodexPermissionCheck(for: sessionID)
        codexPermissionChecks[sessionID] = Task { [weak self] in
            for delay in delays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self,
                      let tmux = self.tmux,
                      let record = self.record(sessionID),
                      self.usesCodexHooks(record), !record.exited else { return }
                let current = self.status(sessionID)
                guard current.activity == .waitingPermission || current.hasDeferredPermission else { return }
                let tmuxName = record.tmuxName
                let pane = await Task.detached(priority: .utility) {
                    tmux.captureVisiblePane(tmuxName)
                }.value
                guard !Task.isCancelled else { return }
                if let pane {
                    let wasWaiting = current.activity == .waitingPermission
                    self.reconcileCodexPermission(sessionID: sessionID, visiblePane: pane)
                    let updated = self.status(sessionID)
                    if (!wasWaiting && updated.activity == .waitingPermission)
                        || (wasWaiting && updated.activity != .waitingPermission) {
                        break
                    }
                }
            }
            if !Task.isCancelled {
                self?.codexPermissionChecks.removeValue(forKey: sessionID)
            }
        }
    }

    func cancelCodexPermissionCheck(for sessionID: String) {
        codexPermissionChecks.removeValue(forKey: sessionID)?.cancel()
    }

    func reconcileCodexPermission(sessionID: String, visiblePane: String) {
        guard let record = record(sessionID), usesCodexHooks(record), !record.exited else { return }
        let current = status(sessionID)
        let promptVisible = CodexAgent.hasVisibleApprovalPrompt(in: visiblePane)
        if promptVisible {
            if current.hasDeferredPermission,
               current.pendingPermissionKey != resolvedPermissions[sessionID] {
                apply(current.confirmingPendingPermission(), to: record)
            }
        } else if current.activity == .waitingPermission {
            if let key = current.pendingPermissionKey {
                resolvedPermissions[sessionID] = key
            }
            apply(current.clearingPendingPermission(nextActivity: .working), to: record)
        }
    }

    private func clearPendingPermission(_ sessionID: String, nextActivity: SessionActivity) {
        let current = status(sessionID)
        guard current.activity == .waitingPermission else { return }
        cancelCodexPermissionCheck(for: sessionID)
        if let key = current.pendingPermissionKey {
            resolvedPermissions[sessionID] = key
        }
        setStatus(current.clearingPendingPermission(nextActivity: nextActivity), for: sessionID)
        updateBadge()
    }

    func sendQuickReply(_ text: String, to sessionID: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let tmux, let record = record(sessionID) else { return }
        let name = record.tmuxName
        Task {
            try? await tmux.pasteAsync(trimmed, into: name, submit: true)
        }
    }

    func dismissAttention(_ sessionID: String) {
        var current = status(sessionID)
        guard current.activity == .waitingInput || current.activity == .waitingPermission else { return }
        if current.activity == .waitingPermission {
            clearPendingPermission(sessionID, nextActivity: .ready)
            return
        }
        current.activity = .idle
        current.since = Date()
        current.pendingToolName = nil
        current.pendingToolSummary = nil
        current.pendingPermissionAt = nil
        setStatus(current, for: sessionID)
        updateBadge()
    }

    func diffFeedbackBlocker(for session: SessionRecord) -> String? {
        if pendingNetworkSessions.contains(session.id) || usesPreviousNetwork(session) {
            return "Session “\(session.name)” is waiting for network setup."
        }
        let activity = sessionActivitySnapshot(session.id).activity
        switch activity {
        case .ready, .idle, .waitingInput:
            return nil
        case .waitingPermission:
            return "Session “\(session.name)” is waiting for permission. Resolve the prompt in the session first."
        case .working, .starting:
            return "Session “\(session.name)” is currently busy (\(activity.title)). Wait for it to finish before sending feedback."
        case .exited, .error:
            return "Session “\(session.name)” is not ready (\(activity.title))."
        }
    }

    func sendDiffFeedback(file: String, comment: String, task: ArtelTask) {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let session = activeSession(for: task) else {
            errorMessage = "No active session is running for \(task.taskID)."
            return
        }
        if let blocker = diffFeedbackBlocker(for: session) {
            errorMessage = blocker
            return
        }
        guard let tmux else {
            errorMessage = "tmux is not available."
            return
        }
        let message = "Regarding @\(file):\n\(trimmed)"
        let name = session.tmuxName
        let sessionID = session.id
        Task { [weak self] in
            do {
                try await tmux.pasteAsync(message, into: name, submit: true)
                self?.focus(sessionID)
            } catch {
                self?.errorMessage = "Couldn't send feedback to the session: \(error.localizedDescription)"
            }
        }
    }

    func refreshContextUsage(for record: SessionRecord) {
        guard !record.isTerminal else { return }
        let status = self.status(record.id)
        let candidatePath: String? = {
            if let path = status.transcriptPath, !path.isEmpty { return path }
            if record.agentID == ClaudeCodeAgent.id,
               let cid = status.claudeSessionID ?? record.conversationID {
                return ClaudeCodeAgent.transcriptURL(conversationID: cid, cwd: record.cwd).path
            }
            return nil
        }()
        guard let path = candidatePath, !path.isEmpty else { return }

        let sessionID = record.id
        let agentID = record.agentID
        let modelName = record.model
        let previousSize = transcriptSizes[sessionID]
        let hasCachedUsage = contextUsage[sessionID] != nil
        Task.detached(priority: .utility) { [weak self] in
            guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? UInt64 else {
                return
            }
            if previousSize == size, hasCachedUsage { return }
            let parsed = ContextUsageReader.read(transcriptPath: path, agentID: agentID, model: modelName)
            await MainActor.run { [weak self] in
                guard let self, self.record(sessionID) != nil else { return }
                self.transcriptSizes[sessionID] = size
                if let parsed, self.contextUsage[sessionID] != parsed {
                    self.contextUsage[sessionID] = parsed
                }
            }
        }
    }
}
