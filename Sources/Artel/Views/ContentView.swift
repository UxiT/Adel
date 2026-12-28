import ArtelCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settings.tab") private var settingsTab = "general"
    @AppStorage("islands.panelVisible") private var panelVisible = true
    @AppStorage("islands.panelWidth") private var panelWidth = 360.0
    @State private var dragWidth: Double?
    @FocusState private var searchFocused: Bool

    var body: some View {
        GeometryReader { geo in
            layout(titleBarHeight: max(28, geo.safeAreaInsets.top), width: geo.size.width)
                .ignoresSafeArea(.container, edges: .top)
        }
        .navigationTitle(model.section.title)
        .background(WindowReader { window in
            guard model.mainWindow !== window else { return }
            model.mainWindow = window
            if window.isKeyWindow { model.noteKeyWindow(window) }
        })
        .modifier(MainWindowDialogs())
        .onChange(of: model.taskWindowRequest) { _, _ in
            if model.isTaskWindowOpen { openWindow(id: TaskWindowScene.id) }
        }
        .onChange(of: model.isTaskWindowOpen) { _, open in
            if !open { dismissWindow(id: TaskWindowScene.id) }
        }
        .onChange(of: model.networkSettingsRequest) { _, _ in
            settingsTab = "network"
            openSettings()
        }
        .onChange(of: model.debugOpenSettings) { _, _ in openSettings() }
        .onChange(of: model.focusRequest) { _, request in
            guard request == .search || request == .sessionSearch else { return }
            panelVisible = true
            DispatchQueue.main.async {
                searchFocused = true
                model.focusRequest = nil
            }
        }
    }

    private func layout(titleBarHeight: CGFloat, width: CGFloat) -> some View {
        let workspace = model.section == .workspace
        let range = 234.0...max(234, Double(width) - 540)
        let shown = min(max(dragWidth ?? panelWidth, range.lowerBound), range.upperBound)
        let barHeight = max(titleBarHeight, WindowMetrics.toolbarHeight)
        let titleInset = panelVisible ? 0 : trafficLightsWidth - WindowMetrics.collapsedSidebarWidth
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                if panelVisible {
                    PanelHeader(visible: $panelVisible)
                        .frame(height: barHeight)
                    ToolPanel(searchFocused: $searchFocused)
                } else {
                    SidebarToggle(visible: $panelVisible)
                        .frame(height: WindowMetrics.collapsedSidebarWidth)
                    Spacer(minLength: 0)
                }
            }
            .frame(width: panelVisible ? shown : WindowMetrics.collapsedSidebarWidth)
            .background(ArtelTheme.sidebar)
            .clipped()
            .overlay(alignment: .trailing) {
                Rectangle().fill(ArtelTheme.hairline).frame(width: 1)
                    .overlay {
                        if panelVisible {
                            PanelResizeHandle(width: $panelWidth, liveWidth: $dragWidth, current: shown, range: range)
                        }
                    }
            }
            .padding(.top, panelVisible ? 0 : barHeight)
            .background(workspace ? ArtelTheme.workspace : ArtelTheme.surface)
            .zIndex(1)
            VStack(spacing: 0) {
                if workspace {
                    WorkspaceView(barHeight: barHeight, titleInset: titleInset)
                } else {
                    if !panelVisible {
                        Text(model.section.title).font(.headline).lineLimit(1)
                            .padding(.leading, titleInset)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: barHeight)
                            .background(WindowDragArea())
                    }
                    SetupBanner().buttonStyle(WindowButtonStyle())
                    Group {
                        switch model.section {
                        case .tasks: TaskBoardView()
                        case .projects: ProjectsView()
                        case .agents: AgentsView()
                        case .workspace: EmptyView()
                        }
                    }
                    .buttonStyle(WindowButtonStyle())
                    .tint(ArtelTheme.accent)
                    StatusBar()
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(ArtelTheme.surface)
            .clipped()
        }
        .frame(width: width, alignment: .leading)
        .background(ArtelTheme.surface)
    }
}

private struct MainWindowDialogs: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .adelSheet(item: $model.pendingProject) { AddProjectSheet(pending: $0).id($0.id) }
            .adelSheet(item: $model.newSessionRequest) { NewSessionSheet(request: $0) }
            .adelSheet(item: $model.installRequest) { InstallSheet(request: $0) }
            .adelSheet(item: $model.tunnelPasswordRequest) { TunnelPasswordSheet(request: $0) }
            .adelSheet(item: $model.commitRequest) { CommitSheet(request: $0) }
            .adelSheet(item: Binding(
            get: { model.projectSettingsID.flatMap { model.project($0) } },
            set: { model.projectSettingsID = $0?.id }
        )) { ProjectSettingsSheet(project: $0) }
            .adelSheet(isPresented: Binding(get: { model.newTaskDraft != nil && !(model.newTaskInTaskWindow && model.isTaskWindowOpen) },
                                    set: { if !$0 { model.newTaskDraft = nil } })) {
            if let draft = model.newTaskDraft { NewTaskSheet(draft: draft) }
        }
            .modifier(TaskFlowSheets(host: .main))
            .confirmationDialog(
            model.sessionToStop?.isTerminal == true
                ? "Close Terminal “\(model.sessionToStop?.name ?? "")”?"
                : "Stop Session “\(model.sessionToStop?.name ?? "")”?",
            isPresented: Binding(get: { model.sessionToStop != nil }, set: { if !$0 { model.sessionToStop = nil } }),
            titleVisibility: .visible
        ) {
            Button(model.sessionToStop?.isTerminal == true ? "Close" : "Stop", role: .destructive) {
                if let s = model.sessionToStop { model.stopSession(s.id) }
                model.sessionToStop = nil
            }
        } message: {
            if model.sessionToStop?.isTerminal == true {
                Text("“\(model.sessionToStopCommand ?? "A program")” is still running in it and will be terminated with the shell.")
            } else if model.sessionToStop?.taskID == nil {
                Text("The agent process will be terminated and the session removed from the workspace. Its log stays in the No Task archive for 7 days.")
            } else {
                Text("The agent process will be terminated and the session removed from the workspace. The conversation stays in the agent's history.")
            }
        }
            .confirmationDialog(
            "Close Tab “\(model.tabToClose?.title ?? "")”?",
            isPresented: Binding(get: { model.tabToClose != nil }, set: { if !$0 { model.tabToClose = nil } }),
            titleVisibility: .visible
        ) {
            Button("Close and Stop", role: .destructive) {
                if let tab = model.tabToClose { model.closeTab(tab.id) }
                model.tabToClose = nil
            }
        } message: {
            if let tab = model.tabToClose {
                let active = model.activeSessions(inTab: tab.id).count
                Text("Active sessions: \(active). All sessions in this tab will be force-stopped and removed from the workspace.")
            }
        }
    }
}

struct SetupBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let network = model.state.settings.network
        if !model.isBootstrapping && network.mode == .undecided
            && network.overrides.isEmpty && network.directAgents.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "network")
                Text("Choose network access for each agent before launching new sessions or checking limits.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Network Settings…") { model.openNetworkSettings() }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(ArtelTheme.selection)
        }
        if !model.isBootstrapping && !model.isReady {
            VStack(alignment: .leading, spacing: 8) {
                if model.tmuxPath == nil {
                    row(icon: "terminal", text: "tmux not found. It keeps agent sessions alive between Adel launches.") {
                        if model.brewPath != nil {
                            Button("Install tmux") {
                                guard model.checkNetwork(for: nil) else { return }
                                model.installRequest = InstallRequest(title: "Installing tmux", command: "brew install tmux")
                            }
                        } else {
                            Text("Install Homebrew (brew.sh), then run `brew install tmux`").font(.caption)
                        }
                    }
                }
                if model.claudePath == nil && model.needsAgent(ClaudeCodeAgent.id) {
                    row(icon: "sparkles", text: "Claude Code (claude) not found.") {
                        Button("Install Claude Code") {
                            guard model.checkNetwork(for: ClaudeCodeAgent()) else { return }
                            model.installRequest = InstallRequest(
                                title: "Installing Claude Code",
                                command: "curl -fsSL https://claude.ai/install.sh | bash && ~/.local/bin/claude --version",
                                agentID: ClaudeCodeAgent.id)
                        }
                    }
                }
                if model.kimiPath == nil && model.needsAgent(KimiCodeAgent.id) {
                    row(icon: "moon.stars", text: "Kimi Code (kimi) not found.") {
                        Button("Install Kimi Code") {
                            guard model.checkNetwork(for: KimiCodeAgent()) else { return }
                            model.installRequest = InstallRequest(
                                title: "Installing Kimi Code",
                                command: "curl -fsSL https://code.kimi.com/kimi-code/install.sh | bash && kimi --version",
                                agentID: KimiCodeAgent.id)
                        }
                    }
                }
                if model.codexPath == nil && model.state.settings.isAgentEnabled(CodexAgent.id) {
                    row(icon: "terminal", text: "Codex CLI (codex) not found.") {
                        Button("Install Codex CLI") {
                            guard model.checkNetwork(for: CodexAgent()) else { return }
                            model.installRequest = InstallRequest(
                                title: "Installing Codex CLI",
                                command: model.brewPath != nil ? "brew install --cask codex && codex --version"
                                    : "npm install -g @openai/codex && codex --version",
                                agentID: CodexAgent.id)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Check Again") { Task { await model.recheckTools() } }
                }
            }
            .padding(12)
            .background(Color.orange.opacity(0.12))
        }
    }

    private func row<A: View>(icon: String, text: String, @ViewBuilder action: () -> A) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(.orange)
            Text(text)
            Spacer()
            action()
        }
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let all = model.state.sessions.filter { !$0.isTerminal }.map { model.sessionActivitySnapshot($0.id).activity }
        let working = all.filter { $0 == .working }.count
        let waiting = all.filter { $0.needsAttention }.count
        let idle = all.filter { $0 == .idle }.count
        VStack(spacing: 0) {
            Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
            HStack(spacing: 14) {
                label(.working, working)
                Button {
                    guard waiting > 0 || model.showDecisionInbox else { return }
                    model.section = .workspace
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.showDecisionInbox.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(waiting > 0 ? ArtelTheme.amber : ArtelTheme.muted.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text("waiting: \(waiting)")
                            .foregroundStyle(waiting > 0 ? ArtelTheme.amber : ArtelTheme.muted)
                    }
                }
                .buttonStyle(.plain)
                .help(waiting > 0 ? "Toggle Decision Inbox" : "No sessions waiting")
                label(.idle, idle)
                Text("total \(all.count)").foregroundStyle(ArtelTheme.muted)
                Spacer()
                if model.isBootstrapping {
                    ProgressView().controlSize(.small)
                    Text("Preparing environment…")
                } else if model.state.settings.limits.enabled {
                    LimitsIndicator().layoutPriority(-1)
                }
            }
            .monospacedDigit()
            .windowFooter()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Status bar")
        }
    }

    private func label(_ activity: SessionActivity, _ n: Int, title: String? = nil) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(n > 0 ? activity.color : ArtelTheme.muted.opacity(0.5))
                .frame(width: 6, height: 6)
            Text("\(title ?? activity.title): \(n)")
                .foregroundStyle(n > 0 ? ArtelTheme.controlText : ArtelTheme.muted)
        }
    }
}

extension AppModel {
    var focusedProjectID: UUID? {
        focusedSessionID.flatMap { record($0)?.projectID } ?? state.projects.first?.id
    }
}

struct FolderDropModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                let folders = urls.filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                guard let first = folders.first else { return false }
                model.addProject(at: first)
                return true
            } isTargeted: { targeted = $0 }
            .overlay {
                if targeted {
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 2).padding(4)
                }
            }
    }
}
