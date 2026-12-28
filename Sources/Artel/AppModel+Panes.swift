import ArtelCore
import AppKit

struct PanePlacement: Equatable {
    var axis: SplitAxis?
    var target: String?
}

extension AppModel {
    static let paneGap = 1.0

    private var paneRect: PaneRect {
        PaneRect(x: 0, y: 0, width: max(1, workspaceSize.width), height: max(1, workspaceSize.height))
    }

    private func tabIndex(_ tabID: UUID?) -> Int? {
        state.tabs.firstIndex { $0.id == (tabID ?? state.tabs.first?.id) }
    }

    var selectedTab: WorkspaceTab? { state.tabs.first { $0.id == selectedTabID } }

    func layout(ofTab tabID: UUID?) -> PaneLayout? {
        tabIndex(tabID).flatMap { state.tabs[$0].visibleLayout }
    }

    func paneIDs(inTab tabID: UUID?) -> [String] { layout(ofTab: tabID)?.paneIDs ?? [] }

    func addPane(_ id: String, placement: PanePlacement = PanePlacement()) {
        guard let record = record(id), let i = tabIndex(record.tabID) else { return }
        var tab = state.tabs[i]
        if tab.id == selectedTabID { state.expandedSessionID = nil }
        let target = [placement.target, focusedSessionID].compactMap { $0 }.first { tab.layout?.contains($0) == true }
        tab.insertPane(id, nextTo: target, axis: placement.axis, in: paneRect)
        state.tabs[i] = tab
    }

    func removePane(_ id: String, fromTab tabID: UUID?) {
        guard let i = tabIndex(tabID) else { return }
        state.tabs[i].removePane(id)
    }

    func setSplitRatio(_ ratio: Double, at path: [Int], inTab tabID: UUID) {
        guard let i = tabIndex(tabID) else { return }
        state.tabs[i].resizeSplit(ratio, at: path)
    }

    func equalizePanes(inTab tabID: UUID? = nil) {
        guard let i = tabIndex(tabID ?? selectedTabID) else { return }
        state.tabs[i].equalizePanes()
    }

    func focusPane(_ direction: PaneDirection) {
        guard let layout = layout(ofTab: selectedTabID) else { return }
        guard let current = focusedSessionID, layout.contains(current) else {
            if let first = layout.paneIDs.first { focus(first) }
            return
        }
        if let next = layout.neighbor(of: current, direction, in: paneRect) { focus(next) }
    }

    func normalizeLayouts() {
        for i in state.tabs.indices {
            let sessions = sessions(inTab: state.tabs[i].id)
            var tab = state.tabs[i]
            tab.reconcilePanes(with: sessions)
            if tab != state.tabs[i] { state.tabs[i] = tab }
        }
        let visible = paneIDs(inTab: selectedTabID)
        if let expanded = state.expandedSessionID, !visible.contains(expanded) { state.expandedSessionID = nil }
        focusedSessionID = state.expandedSessionID ?? visible.first
    }

    func isPanel(_ record: SessionRecord) -> Bool {
        guard let i = tabIndex(record.tabID) else { return false }
        return state.tabs[i].terminalPanel?.sessionID == record.id
    }

    func toggleQuickTerminalAssignment(_ record: SessionRecord) {
        guard record.isTerminal, let i = tabIndex(record.tabID) else { return }
        state.tabs[i].terminalPanel = isPanel(record) ? nil : TerminalPanel(sessionID: record.id)
        state.expandedSessionID = nil
        focus(record.id)
    }

    func revealPanelIfNeeded(_ id: String) {
        guard let i = tabIndex(selectedTabID), let panel = state.tabs[i].terminalPanel,
              panel.sessionID == id, panel.hidden else { return }
        state.tabs[i].terminalPanel?.hidden = false
        state.expandedSessionID = nil
    }

    func toggleTerminalPanel() {
        guard let i = tabIndex(selectedTabID) else { return }
        guard let panel = state.tabs[i].terminalPanel else {
            splitWithTerminal(nil, asQuickTerminal: true)
            return
        }
        if panel.hidden || (state.expandedSessionID != nil && state.expandedSessionID != panel.sessionID) {
            state.expandedSessionID = nil
            focus(panel.sessionID)
        } else {
            state.tabs[i].terminalPanel?.hidden = true
            state.expandedSessionID = nil
            if focusedSessionID == panel.sessionID { focusFirstVisiblePane() }
        }
    }

    func focusFirstVisiblePane() {
        if let id = paneIDs(inTab: selectedTabID).first {
            focusedSessionID = id
            if section == .workspace { terminals.focus(id) }
        } else {
            focusedSessionID = nil
        }
    }

    var canOpenTerminal: Bool { tmux != nil && !state.projects.isEmpty }

    func setTerminalProfile(_ profileID: String, for sessionID: String) {
        guard var current = record(sessionID), current.isTerminal else { return }
        current.terminalProfileID = state.settings.terminalProfiles.resolve(profileID).id
        replace(current)
    }

    static func isShell(_ command: String) -> Bool {
        let name = command.hasPrefix("-") ? String(command.dropFirst()) : command
        return ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "csh", "nu", "xonsh", "elvish"].contains(name)
            || name == (ProcessInfo.processInfo.environment["SHELL"].map { ($0 as NSString).lastPathComponent })
    }

    func nextTerminalName(for project: Project) -> String {
        let n = state.sessions.filter { $0.projectID == project.id && $0.isTerminal }.count + 1
        return n == 1 ? "Terminal" : "Terminal \(n)"
    }

    @discardableResult
    func startTerminal(project: Project, cwd: String? = nil, name: String? = nil,
                       profileID: String? = nil, placement: PanePlacement = PanePlacement(),
                       asQuickTerminal: Bool = false) -> String? {
        guard tmux != nil else {
            errorMessage = "Install tmux first."
            return nil
        }
        guard checkNetwork(for: nil) else { return nil }
        section = .workspace
        var dir = cwd ?? project.path
        if !FileManager.default.fileExists(atPath: dir) { dir = project.path }
        let profile = state.settings.terminalProfiles.resolve(profileID)
        var record = SessionRecord(name: name ?? nextTerminalName(for: project), projectID: project.id, cwd: dir,
                                   model: nil, permissionMode: "", tabID: selectedTabID, kind: .terminal,
                                   terminalProfileID: profile.id)
        record.awaitsTerminalPrompt = name == nil
        state.lastSessionSettings = .terminal(projectID: project.id, profileID: profile.id)
        state.sessions.append(record)
        addPane(record.id, placement: placement)
        if asQuickTerminal, let i = tabIndex(record.tabID) {
            state.tabs[i].terminalPanel = TerminalPanel(sessionID: record.id)
        }
        saveImmediatelyAsync()
        setStatus(SessionStatus(activity: .idle), for: record.id)
        launchTerminal(record)
        focus(record.id)
        return record.id
    }

    func splitWithTerminal(_ axis: SplitAxis?, nextTo id: String? = nil, projectID: UUID? = nil,
                           profileID: String? = nil, asQuickTerminal: Bool = false) {
        let anchor = (id ?? focusedSessionID).flatMap(record)
        guard let project = (anchor?.projectID ?? currentProject?.id ?? projectID ?? focusedProjectID)
            .flatMap(project) else {
            errorMessage = "Add a project first."
            return
        }
        startTerminal(project: project, cwd: anchor?.cwd, profileID: profileID,
                      placement: PanePlacement(axis: axis, target: anchor?.id), asQuickTerminal: asQuickTerminal)
    }

    func launchTerminal(_ record: SessionRecord, killExisting: Bool = false) {
        let profile = state.settings.terminalProfile(for: record)
        let loginShell = self.loginShell
        launchProcess(record, killExisting: killExisting, build: {
            let shell = profile.shell(loginShell: loginShell)
            var environment = ["SHELL": shell, "COLORTERM": "truecolor", "TERM_PROGRAM": "Adel"]
            if record.awaitsTerminalPrompt {
                environment[ArtelEnv.terminalID] = record.id
                environment[ArtelEnv.socket] = AppPaths.socket.path
            }
            return ([shell, "-l"], environment)
        })
    }

    func refreshTerminalHeaderAfterReturn(_ record: SessionRecord) {
        guard record.isTerminal, !record.exited, let tmux else { return }
        let id = record.id
        let epoch = terminalEpoch[id, default: 0]
        terminalTitleChecks[id]?.cancel()
        terminalTitleChecks[id] = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.terminalTitleChecks.removeValue(forKey: id) }
            }
            for (attempt, delay) in [200, 1200].enumerated() {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, self?.terminalEpoch[id, default: 0] == epoch else { return }
                if attempt == 0 { self?.refreshTerminalDirectories() }
                guard record.awaitsTerminalPrompt else { return }
                let result = await Task.detached(priority: .utility) {
                    tmux.terminalAgentPrompt(record.tmuxName)
                }.value
                guard !Task.isCancelled, result.recognized, let self,
                      self.terminalEpoch[id, default: 0] == epoch else { return }
                guard let prompt = result.prompt else { continue }
                if var current = self.record(id), current.applyTerminalPrompt(prompt) { self.replace(current) }
                return
            }
        }
    }

    func openTerminalSearch(for sessionID: String) {
        var search = terminalSearch[sessionID] ?? TerminalSearchState()
        search.isOpen = true
        search.focusTrigger += 1
        terminalSearch[sessionID] = search
    }

    func updateTerminalSearchQuery(_ query: String, for sessionID: String) {
        var search = terminalSearch[sessionID] ?? TerminalSearchState()
        search.isOpen = true
        search.query = query
        if query.isEmpty {
            search.total = nil
            search.selected = nil
        }
        terminalSearch[sessionID] = search
        terminals.existing(sessionID)?.setSearchQuery(query)
    }

    func navigateTerminalSearch(next: Bool, for sessionID: String) {
        terminals.existing(sessionID)?.navigateSearch(next: next)
    }

    func searchTmuxHistory(for sessionID: String) {
        let query = terminalSearch[sessionID]?.query ?? ""
        closeTerminalSearch(for: sessionID)
        guard let tmux, let record = record(sessionID) else { return }
        let tmuxName = record.tmuxName
        Task.detached(priority: .userInitiated) {
            tmux.searchHistory(query, in: tmuxName)
        }
    }

    func closeTerminalSearch(for sessionID: String) {
        terminalSearch[sessionID] = nil
        terminals.existing(sessionID)?.endSearch()
        terminals.focus(sessionID)
    }

    func triggerTerminalBell(for sessionID: String) {
        guard state.settings.terminalVisualBell else { return }
        terminalBellPulse[sessionID, default: 0] += 1
    }

    func clearTerminalHistory(for sessionID: String) {
        guard let tmux, let record = record(sessionID) else { return }
        let tmuxName = record.tmuxName
        Task.detached(priority: .userInitiated) {
            tmux.clearHistory(tmuxName)
        }
    }

    func openTerminalFile(_ file: ResolvedTerminalFile, in sessionID: String) {
        if file.isDirectory {
            NSWorkspace.shared.activateFileViewerSelecting([file.url])
            return
        }
        guard let record = record(sessionID) else { return }
        openInEditor(projectID: record.projectID, root: URL(fileURLWithPath: record.cwd, isDirectory: true), files: [file.url])
    }
}
