import ArtelCore
import SwiftUI

struct AddProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let pending: PendingProject
    @State private var text = ""
    @State private var initGit = false

    private var notGit: Bool { pending.issues.contains(.notAGitRepository) }
    private var missingClaudeMD: Bool { pending.issues.contains(.missingClaudeMD) }
    private var offersClaudeMD: Bool { missingClaudeMD || pending.issues.contains(.emptyClaudeMD) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Project “\(pending.url.lastPathComponent)”").font(WindowMetrics.heading)
            Text(pending.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)

            if notGit {
                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Run `git init`", isOn: $initGit)
                        Text("The folder isn't a git repository. Without git, tasks run directly in the project folder: separate worktrees and change review are unavailable.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if offersClaudeMD {
                Text(missingClaudeMD
                     ? "The project has no CLAUDE.md — Claude Code reads it in every session. Fill in a description or add the project without it: you can create the file later in the Projects section."
                     : "CLAUDE.md is empty. Fill in a project description or add the project as is.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                MarkdownEditor(text: $text)
            }
            HStack {
                if offersClaudeMD && !ProjectValidator.hasDescription(text) {
                    Label("Add a description to save CLAUDE.md", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(ArtelTheme.amber)
                }
                Spacer()
                Button("Cancel") { model.pendingProject = nil; dismiss() }
                    .keyboardShortcut(.cancelAction)
                if offersClaudeMD {
                    Button(missingClaudeMD ? "Add Without CLAUDE.md" : "Add As Is") {
                        model.completePendingProject(pending, claudeMD: nil, initGit: initGit)
                    }
                    Button("Save and Add") {
                        model.completePendingProject(pending, claudeMD: text, initGit: initGit)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ProjectValidator.hasDescription(text))
                } else {
                    Button("Add") {
                        model.completePendingProject(pending, claudeMD: nil, initGit: initGit)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: offersClaudeMD ? 720 : 520, height: offersClaudeMD ? 620 : nil)
        .onAppear { text = pending.claudeMD }
    }
}

struct MarkdownEditor: View {
    @Binding var text: String

    var body: some View {
        MarkdownTextEditor(text: $text)
            .windowEditor()
    }
}

func permissionTitle(_ mode: String) -> String {
    switch mode {
    case "auto": "Auto permissions"
    case "manual": "Manual"
    case "plan": "Plan"
    case "read-only": "Read-only"
    case "workspace-write": "Workspace write"
    case "acceptEdits", "auto_edit", "accept-edits": "Accept edits"
    case "default": "Default"
    case "bypassPermissions": "Bypass permissions"
    case "dontAsk": "Don’t ask"
    case "yolo": "YOLO"
    default: mode
    }
}

struct NewSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: NewSessionRequest
    @State private var projectID: UUID?
    @State private var name = ""
    @State private var agentID = ClaudeCodeAgent.id
    @State private var model_: String?
    @State private var customModel = ""
    @State private var permissionMode = "auto"
    @State private var prompt = ""
    @State private var promptHeight: CGFloat = 82
    @State private var archivesNoTask = true
    @State private var splitAxis: SplitAxis?
    @State private var profileID: String?
    @State private var kind: SessionKind = .agent
    @State private var resolvedShell: String?
    @FocusState private var focus: Field?

    private enum Field { case name, prompt, customModel }

    init(request: NewSessionRequest) {
        self.request = request
        _kind = State(initialValue: request.kind)
    }

    private var isTerminal: Bool { kind == .terminal }
    private let customTag = LaunchPickers.customModel
    private var project: Project? { projectID.flatMap { model.project($0) } }
    private var agent: any CodingAgent { model.agent(forID: agentID, projectID: projectID) }
    private var canStart: Bool {
        project != nil && (isTerminal || model_ != customTag || !customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(isTerminal ? "New Terminal" : "New Session").font(WindowMetrics.heading)
                Spacer()
                modeButton(.agent, "Agent", "asterisk")
                modeButton(.terminal, "Terminal", "apple.terminal")
            }
            .sheetHeader()
            Divider()
            VStack(spacing: 10) {
                contextRow
                if isTerminal {
                    profileRow
                } else {
                    composer
                }
                actions.padding(.top, 5)
            }
            .padding(.horizontal, WindowMetrics.sheetInset)
            .padding(.top, 12)
            .padding(.bottom, 17)
        }
        .font(.system(size: 13))
        .frame(width: 624)
        .fixedSize(horizontal: false, vertical: true)
        .background(ArtelTheme.paneHeader)
        .onAppear {
            projectID = request.projectID ?? model.state.projects.first?.id
            agentID = request.agentID ?? model.suggestedAgentID
            archivesNoTask = model.state.settings.archiveNoTaskSessions
            splitAxis = request.placement.axis
            applyProjectDefaults()
            focus = isTerminal ? .name : .prompt
        }
        .onChange(of: projectID) { old, _ in applyProjectDefaults(previous: old.flatMap { model.project($0) }) }
        .onChange(of: agentID) { _, _ in applyAgentDefaults() }
        .onChange(of: kind) { old, _ in
            applyKindDefaults(old)
            focus = isTerminal ? .name : .prompt
        }
    }

    private func modeButton(_ mode: SessionKind, _ title: String, _ symbol: String) -> some View {
        Button { kind = mode } label: {
            Label(title, systemImage: symbol)
                .font(WindowMetrics.tab)
                .padding(.horizontal, 10)
        }
        .buttonStyle(WindowTabStyle(selected: kind == mode))
    }

    private var workingDirectory: String {
        if isTerminal, let target = request.placement.target, let anchor = model.record(target),
           anchor.projectID == projectID { return anchor.cwd }
        return project?.path ?? ""
    }

    private var contextRow: some View {
        HStack(spacing: 10) {
            WindowPicker(title: "Project", selection: $projectID, options: model.state.projects.map {
                .init(value: $0.id, title: $0.name, project: $0)
            }, inline: true)
            .frame(maxWidth: 250, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: workingDirectory, isDirectory: true))
            } label: {
                Text((workingDirectory as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 12))
                    .foregroundStyle(ArtelTheme.workspaceMuted)
                    .lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .help("Open in Finder · \(workingDirectory)")
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                TextField(isTerminal ? "Terminal name" : "Session name", text: $name)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .focused($focus, equals: .name)
                    .onSubmit {
                        if isTerminal { start() } else { focus = .prompt }
                    }
                Button { focus = .name } label: {
                    Label("Rename", systemImage: "pencil")
                        .foregroundStyle(ArtelTheme.workspaceMuted)
                }
                .buttonStyle(IconButtonStyle(size: 20))
            }
            .frame(width: 170)
        }
    }

    private var profileRow: some View {
        let profiles = model.state.settings.terminalProfiles
        let profile = profiles.resolve(profileID)
        return HStack(spacing: 10) {
            Text("Profile")
            WindowPicker(title: "Terminal profile", selection: Binding(
                get: { profile.id }, set: { profileID = $0 }
            ), options: profiles.items.map { .init(value: $0.id, title: $0.name) })
            Text(resolvedShell ?? model.loginShell)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .foregroundStyle(ArtelTheme.workspaceMuted)
        .padding(12)
        .background(ArtelTheme.surface)
        .windowBorder(ArtelTheme.hairline)
        .task(id: profile.shellPath) {
            let loginShell = model.loginShell
            resolvedShell = nil
            let shell = await Task.detached { profile.shell(loginShell: loginShell) }.value
            if !Task.isCancelled { resolvedShell = shell }
        }
    }

    private var composer: some View {
        VStack(spacing: 4) {
            MarkdownTextEditor(text: $prompt, onContentHeightChange: { height in
                let next = min(260, max(82, height))
                if promptHeight != next { promptHeight = next }
            }, onExit: { dismiss() }, onSubmit: start)
                .frame(height: promptHeight)
                .focused($focus, equals: .prompt)
                .accessibilityLabel("First message (optional)")
                .overlay(alignment: .topLeading) {
                    if prompt.isEmpty {
                        Text("First message (optional)")
                            .font(.system(size: 14))
                            .foregroundStyle(ArtelTheme.workspaceMuted)
                            .padding(.leading, 11)
                            .padding(.top, 6)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 7)
            LaunchPickers(projectID: projectID, agentID: $agentID, modelID: $model_, permissionMode: $permissionMode)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
            if model_ == customTag {
                TextField("Model ID", text: $customModel)
                    .textFieldStyle(WindowFieldStyle(focused: focus == .customModel))
                    .focused($focus, equals: .customModel)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
            }
        }
        .padding(.bottom, 10)
        .background(ArtelTheme.surface)
        .windowBorder(focus == .prompt ? ArtelTheme.accent.opacity(0.85) : ArtelTheme.hairlineStrong)
        .task(id: model_ == customTag) {
            focus = model_ == customTag ? .customModel : .prompt
        }
    }

    private var actions: some View {
        let network = model.state.settings.network
        let mode = network.mode(for: isTerminal ? AgentNetwork.terminalID : agent.agentID, base: isTerminal ? nil : agent.baseAgentID)
        return HStack(spacing: 9) {
            if model.layout(ofTab: model.selectedTabID) != nil {
                WindowPicker(title: "Split", selection: $splitAxis, options: [
                    .init(value: nil, title: "Auto split"),
                    .init(value: .horizontal, title: "Split right"),
                    .init(value: .vertical, title: "Split below")
                ], icon: splitAxis == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1")
            }
            if !isTerminal {
                Toggle("Archive for 7 days", isOn: $archivesNoTask)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .help("Keep a copy of the hook log and transcript in .artel/no-task/ to reopen this session or add it to the board.")
            }
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(action: start) {
                HStack(spacing: 10) {
                    Text(mode == .undecided ? "Set Up Network…" : isTerminal ? "Open" : "Launch").fontWeight(.semibold)
                    Text("⌘↩").font(WindowMetrics.label).opacity(0.7).accessibilityHidden(true)
                }
            }
            .buttonStyle(WindowButtonStyle(prominent: true))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canStart)
        }
    }

    private func applyAgentDefaults() {
        permissionMode = agent.permissionMode(for: agent.defaultPermissionMode ?? project?.permissionMode ?? "auto")
        applyPreset(project?.defaultModel(for: agentID) ?? model.defaultModel(for: agentID, projectID: projectID))
    }

    private func defaultName(_ kind: SessionKind, in project: Project) -> String {
        kind == .terminal ? model.nextTerminalName(for: project) : model.nextSessionName(for: project)
    }

    private func applyKindDefaults(_ old: SessionKind) {
        guard let p = projectID.flatMap({ model.project($0) }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == defaultName(old, in: p) { name = defaultName(kind, in: p) }
    }

    private func applyProjectDefaults(previous: Project? = nil) {
        guard let p = project else { return }
        if name.trimmingCharacters(in: .whitespaces).isEmpty || name == previous.map({ defaultName(kind, in: $0) }) {
            name = defaultName(kind, in: p)
        }
        if !model.enabledAgents(for: p.id).contains(where: { $0.agentID == agentID }) {
            agentID = model.suggestedAgentID
        }
        applyAgentDefaults()
    }

    private func applyPreset(_ preset: String?) {
        if let preset, !agent.models.contains(where: { $0.id == preset }) {
            model_ = customTag
            customModel = preset
        } else {
            model_ = preset
        }
    }

    private func start() {
        guard canStart, let p = project else { return }
        guard model.checkNetwork(for: isTerminal ? nil : agent) else { return }
        let chosen = model_ == customTag ? customModel.trimmingCharacters(in: .whitespaces) : model_
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if isTerminal {
            model.startTerminal(project: p, cwd: workingDirectory,
                              name: trimmedName.isEmpty || trimmedName == defaultName(kind, in: p) ? nil : trimmedName,
                              profileID: profileID,
                                placement: PanePlacement(axis: splitAxis, target: request.placement.target))
            dismiss()
            return
        }
        model.startSession(project: p, name: trimmedName.isEmpty ? model.nextSessionName(for: p) : trimmedName,
                           model: chosen, permissionMode: permissionMode,
                           prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), agentID: agentID,
                           archivesNoTask: archivesNoTask,
                           placement: PanePlacement(axis: splitAxis, target: request.placement.target))
        dismiss()
    }
}

struct ProjectSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    @State var project: Project

    var body: some View {
        let isGit = model.isGitRepository(project)
        VStack(alignment: .leading, spacing: 12) {
            Text("Project Settings").font(WindowMetrics.heading)
            Form {
                WindowField("Name", text: $project.name)
                LabeledContent("Folder") { Text(project.path).textSelection(.enabled).foregroundStyle(.secondary) }
                ProjectIconRow(project: $project)
                LabeledContent("Color") {
                    ColorSwatches(selection: $project.colorIndex)
                }
                WindowPicker(title: "Permission Mode", selection: Binding(
                    get: { model.agent.permissionMode(for: project.permissionMode) },
                    set: { project.permissionMode = $0 }
                ), options: model.agent.permissionModes.map {
                    .init(value: $0, title: permissionTitle($0))
                }, showsLabel: true)
                WindowPicker(title: "Default Model", selection: Binding(
                    get: { project.defaultModel(for: model.agent.agentID) },
                    set: { project.defaultModel = $0 }
                ), options: model.agent.models.map { .init(value: $0.id, title: $0.title) }, showsLabel: true)
                WindowField("Task Prefix", text: $project.taskPrefix)
                if isGit {
                    WindowField("Base Branch", text: Binding(get: { project.baseBranch ?? "" },
                                                             set: { project.baseBranch = $0.isEmpty ? nil : $0 }),
                              prompt: Text("current repository branch"))
                }
                EditorSettingRow(editorPath: $project.editorPath)
                DocsFolderRow(project: $project)
                if isGit {
                    Toggle("Keep .artel/ in git", isOn: $project.storeArtelInGit)
                        .help("When off, .artel/ ignores itself locally via .artel/.gitignore so the repository stays clean")
                } else {
                    LabeledContent("Git") {
                        Text("not a repository: tasks run in the project folder, without worktrees or diffs")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .windowForm()
            HStack {
                Button("Documentation…") {
                    dismiss()
                    model.openProjectDocs(project.id, path: nil)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    project.name = project.name.trimmingCharacters(in: .whitespaces)
                    project.taskPrefix = project.taskPrefix.trimmingCharacters(in: .whitespaces).uppercased()
                    if project.taskPrefix.isEmpty { project.taskPrefix = Project.defaultTaskPrefix }
                    if !project.name.isEmpty { model.updateProject(project) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 520)
    }
}

private struct ProjectIconRow: View {
    @Binding var project: Project
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent("Icon") {
            HStack(spacing: 8) {
                TextField("", text: $draft, prompt: Text("emoji"))
                    .frame(width: 60)
                    .focused($focused)
                    .onChange(of: draft) { _, text in
                        let icon = Project.normalizedIcon(text.last.map(String.init)) ?? Project.normalizedIcon(text)
                        project.icon = icon
                        if (icon ?? "") != text { draft = icon ?? "" }
                    }
                Button("Choose…") {
                    focused = true
                    DispatchQueue.main.async { NSApp.orderFrontCharacterPalette(nil) }
                }
                if project.icon != nil {
                    Button("Use Letter") { draft = "" }
                }
            }
        }
        .help("An emoji shown instead of the coloured letter badge")
        .onAppear { draft = project.icon ?? "" }
    }
}

struct InstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: InstallRequest
    @State private var launch: (command: [String], environment: [String: String])?
    @State private var failure: String?
    @State private var exitCode: Int32?
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.title).font(WindowMetrics.heading)
            Text(request.command).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Group {
                if let launch {
                    CommandTerminal(command: launch.command, environment: launch.environment) { code in
                        exitCode = code
                        finished = true
                    }
                } else if let failure {
                    Text(failure).foregroundStyle(ArtelTheme.crimson)
                } else {
                    ProgressView("Preparing installation…")
                        .task {
                            let network = model.state.settings.network
                            let env = model.loginEnvironment
                            let command = [model.loginShell, "-l", "-c", request.command]
                            let id = request.agentID ?? AgentNetwork.terminalID
                            do {
                                try await model.ensureSeatbeltTunnel(for: id, base: nil)
                                let result = try await Task.detached {
                                    try network.prepare(command, environment: env, agentID: id, base: nil)
                                }.value
                                try Task.checkCancellation()
                                guard try model.state.settings.network.profile(for: id) == result.profile else {
                                    throw SeatbeltError.notConfigured
                                }
                                launch = (result.command, result.environment)
                            } catch {
                                failure = error.localizedDescription
                                finished = true
                            }
                        }
                }
            }
            .frame(minHeight: 320)
            .clipped()
            HStack {
                if finished {
                    Label(failure != nil ? "Installation blocked" : exitCode == 0 ? "Done" : "Exited with code \(exitCode.map(String.init) ?? "?")",
                          systemImage: exitCode == 0 ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(exitCode == 0 ? ArtelTheme.emerald : ArtelTheme.crimson)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Running…").foregroundStyle(.secondary)
                }
                Spacer()
                Button(finished ? "Close" : "Stop") {
                    dismiss()
                    Task { await model.recheckTools() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 720, height: 480)
    }
}

struct TunnelPasswordSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: TunnelPasswordRequest
    @State private var password = ""
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SSH Password for “\(request.server.displayName)”").font(WindowMetrics.heading)
            Text("Enter the SSH password for \(request.server.connectionSummary). It is kept in memory for this session only and is never saved to Keychain or disk.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("SSH password", text: $password)
                .textFieldStyle(WindowFieldStyle())
                .disabled(connecting)
                .onSubmit { connect() }
            if let error {
                Text(error).font(.callout).foregroundStyle(ArtelTheme.crimson)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if connecting {
                    ProgressView().controlSize(.small)
                    Text("Connecting tunnel…").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    model.tunnelPasswordRequest = nil
                    dismiss()
                    request.onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("Connect") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(connecting || password.isEmpty)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 440)
    }

    private func connect() {
        guard !connecting, !password.isEmpty else { return }
        connecting = true
        error = nil
        let entered = password
        let server = request.server
        Task {
            do {
                try await model.tunnels.ensureTunnel(for: server, passwordOverride: entered)
                model.tunnelPasswordRequest = nil
                dismiss()
                request.onSubmit()
                model.usage.refreshNow()
            } catch {
                self.error = error.localizedDescription
                connecting = false
            }
        }
    }
}

struct ColorSwatches: View {
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<ProjectPalette.swatches.count, id: \.self) { i in
                let chosen = ProjectPalette.index(selection) == i
                Button { selection = i } label: {
                    Rectangle()
                        .fill(ProjectPalette.color(i).gradient)
                        .frame(width: 20, height: 20)
                        .padding(2)
                        .overlay {
                            Rectangle()
                                .strokeBorder(chosen ? Color.primary : .clear, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .help(ProjectPalette.name(i))
                .accessibilityLabel(ProjectPalette.name(i))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

private struct DocsFolderRow: View {
    @Binding var project: Project
    @State private var detectedFolder: String?

    var body: some View {
        LabeledContent("Documentation") {
            HStack {
                TextField("", text: Binding(get: { project.docsFolder ?? "" },
                                            set: { project.docsFolder = $0.isEmpty ? nil : DocsSite.normalizeFolder($0, root: project.url) ?? project.docsFolder }),
                          prompt: Text(detectedFolder.map { "\($0) (detected)" } ?? "docs"))
                    .font(.body.monospaced())
                Button("Choose…") { choose() }
            }
        }
        .help("The folder with documentation pages inside the project. Leave empty to detect it automatically (docs/, documentation/, website/docs). Stored only in Adel's settings on this Mac.")
        .task(id: project.id) {
            let root = project.url
            let detected = await Task.detached(priority: .userInitiated) {
                DocsSite.detect(root: root)
            }.value
            guard !Task.isCancelled else { return }
            detectedFolder = detected
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = project.url
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url, let folder = DocsSite.normalizeFolder(url.path, root: project.url) {
            project.docsFolder = folder
        }
    }
}
