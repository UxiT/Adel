import ArtelCore
import SwiftUI

struct AddProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pending: PendingProject
    @State private var text = ""
    @State private var initGit = false

    private var notGit: Bool { pending.issues.contains(.notAGitRepository) }
    private var missingClaudeMD: Bool { pending.issues.contains(.missingClaudeMD) }
    private var offersClaudeMD: Bool { missingClaudeMD || pending.issues.contains(.emptyClaudeMD) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Project “\(pending.url.lastPathComponent)”").font(.title3.bold())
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
                        .font(.caption).foregroundStyle(.orange)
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
        .padding(20)
        .frame(width: offersClaudeMD ? 720 : 520, height: offersClaudeMD ? 620 : nil)
        .onAppear { text = pending.claudeMD }
    }
}

struct MarkdownEditor: View {
    @Binding var text: String

    var body: some View {
        MarkdownTextEditor(text: $text)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
    }
}

struct NewSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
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
    @State private var hoveringLaunch = false

    private enum Field { case name, prompt, customModel }

    init(request: NewSessionRequest) {
        self.request = request
        _kind = State(initialValue: request.kind)
    }

    private var isTerminal: Bool { kind == .terminal }
    private let customTag = "__custom__"
    private var project: Project? { projectID.flatMap { model.project($0) } }
    private var agent: any CodingAgent { model.agent(forID: agentID, projectID: projectID) }
    private var canStart: Bool {
        project != nil && (isTerminal || model_ != customTag || !customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(isTerminal ? "New Terminal" : "New Session").font(.system(size: 15, weight: .semibold))
                Spacer()
                modeButton(.agent, "Agent", "asterisk")
                modeButton(.terminal, "Terminal", "apple.terminal")
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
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
            .padding(.horizontal, 18)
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
                .fontWeight(kind == mode ? .semibold : .medium)
                .foregroundStyle(kind == mode ? Color.primary : ArtelTheme.workspaceMuted)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(kind == mode ? ArtelTheme.selection : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(kind == mode ? .isSelected : [])
    }

    private var workingDirectory: String {
        if isTerminal, let target = request.placement.target, let anchor = model.record(target),
           anchor.projectID == projectID { return anchor.cwd }
        return project?.path ?? ""
    }

    private var contextRow: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Project", selection: $projectID) {
                    ForEach(model.state.projects) { p in
                        Label { Text(p.name) } icon: { Image(nsImage: ProjectPalette.menuImage(for: p)) }
                            .tag(Optional(p.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 7) {
                    ProjectBadge(project: project, size: 17)
                    Text(project?.name ?? "Project").fontWeight(.semibold).lineLimit(1)
                    chevron
                }
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            .accessibilityLabel("Project")
            .accessibilityValue(project?.name ?? "")
            .layoutPriority(1)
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
            sessionMenu("Terminal profile", value: profile.name, selection: Binding(
                get: { profile.id }, set: { profileID = $0 }
            )) {
                ForEach(profiles.items) { item in Text(item.name).tag(item.id) }
            }
            Text(resolvedShell ?? model.loginShell)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .foregroundStyle(ArtelTheme.workspaceMuted)
        .padding(12)
        .background(ArtelTheme.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ArtelTheme.hairline))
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
            HStack(spacing: 5) {
                sessionMenu("Agent", value: agent.displayName, icon: "chevron.left.forwardslash.chevron.right",
                            selection: $agentID) {
                    ForEach(model.enabledAgents(for: projectID), id: \.agentID) { agent in
                        Text(agent.displayName).tag(agent.agentID)
                    }
                }
                sessionMenu("Model", value: modelTitle, icon: "cube", selection: $model_) {
                    ForEach(agent.models) { m in Text(m.title).tag(m.id) }
                    Divider()
                    Text("Other…").tag(Optional(customTag))
                }
                Spacer(minLength: 0)
                sessionMenu("Permissions", value: permissionTitle, icon: "shield", filled: false,
                            selection: $permissionMode) {
                    ForEach(agent.permissionModes, id: \.self) { Text($0).tag($0) }
                }
                .layoutPriority(1)
            }
            .padding(.horizontal, 9)
            if model_ == customTag {
                TextField("Model ID", text: $customModel)
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .customModel)
                    .padding(.horizontal, 9)
                    .padding(.top, 3)
            }
        }
        .padding(.bottom, 9)
        .background(ArtelTheme.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(focus == .prompt ? ArtelTheme.accent.opacity(0.65) : ArtelTheme.hairlineStrong)
                .allowsHitTesting(false)
        }
        .onChange(of: model_) { _, value in
            if value == customTag { focus = .customModel }
        }
    }

    private var modelTitle: String {
        guard let model_ else { return "Default model" }
        return agent.models.first { $0.id == model_ }?.title ?? "Other…"
    }

    private var permissionTitle: String {
        switch permissionMode {
        case "auto": "Auto permissions"
        case "read-only": "Read-only"
        case "workspace-write": "Workspace write"
        case "acceptEdits": "Accept edits"
        case "bypassPermissions": "Bypass permissions"
        case "dontAsk": "Don’t ask"
        case "yolo": "YOLO"
        default: permissionMode
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(ArtelTheme.workspaceMuted)
    }

    private func sessionMenu<Value: Hashable, Items: View>(_ title: String, value: String, icon: String? = nil,
                                                           filled: Bool = true, selection: Binding<Value>,
                                                           @ViewBuilder items: () -> Items) -> some View {
        Menu {
            Picker(title, selection: selection, content: items).pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).foregroundStyle(ArtelTheme.workspaceMuted) }
                Text(value).lineLimit(1).truncationMode(.middle)
                chevron
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(filled ? Color.primary : ArtelTheme.workspaceSecondary)
            .padding(.horizontal, filled ? 9 : 3)
            .frame(height: 26)
            .background(filled ? ArtelTheme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .help("\(title) · \(value)")
    }

    private var actions: some View {
        HStack(spacing: 9) {
            if model.layout(ofTab: model.selectedTabID) != nil {
                sessionMenu("Split", value: splitAxis == .horizontal ? "Split right" : splitAxis == .vertical ? "Split below" : "Auto split",
                            icon: splitAxis == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1",
                            filled: false, selection: $splitAxis) {
                    Text("Auto split").tag(SplitAxis?.none)
                    Text("Split right").tag(SplitAxis?.some(.horizontal))
                    Text("Split below").tag(SplitAxis?.some(.vertical))
                }
            }
            if !isTerminal {
                Toggle("Archive for 7 days", isOn: $archivesNoTask)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .tint(ArtelTheme.workspaceMuted)
                    .help("Keep a copy of the hook log and transcript in .artel/no-task/ to reopen this session or add it to the board.")
            }
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .buttonStyle(OutlineButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(action: start) {
                HStack(spacing: 10) {
                    Text(isTerminal ? "Open" : "Launch").fontWeight(.semibold)
                    Text("⌘↩").font(.system(size: 12, weight: .medium)).opacity(0.7).accessibilityHidden(true)
                }
                .padding(.horizontal, 13)
                .frame(height: 29)
                .foregroundStyle(ArtelTheme.onSolid)
                .background(ArtelTheme.accent, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canStart)
            .opacity(canStart ? (hoveringLaunch ? 0.86 : 1) : 0.4)
            .onHover { hoveringLaunch = $0 }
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
        let chosen = model_ == customTag ? customModel.trimmingCharacters(in: .whitespaces) : model_
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if isTerminal {
            model.startTerminal(project: p, cwd: workingDirectory,
                                name: trimmedName.isEmpty ? nil : trimmedName, profileID: profileID,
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
    @Environment(\.dismiss) private var dismiss
    @State var project: Project

    var body: some View {
        let isGit = model.isGitRepository(project)
        VStack(alignment: .leading, spacing: 12) {
            Text("Project Settings").font(.title3.bold())
            Form {
                TextField("Name", text: $project.name)
                LabeledContent("Folder") { Text(project.path).textSelection(.enabled).foregroundStyle(.secondary) }
                ProjectIconRow(project: $project)
                LabeledContent("Color") {
                    ColorSwatches(selection: $project.colorIndex)
                }
                Picker("Permission Mode", selection: Binding(
                    get: { model.agent.permissionMode(for: project.permissionMode) },
                    set: { project.permissionMode = $0 })) {
                    ForEach(model.agent.permissionModes, id: \.self) { Text($0).tag($0) }
                }
                Picker("Default Model", selection: Binding(
                    get: { project.defaultModel(for: model.agent.agentID) },
                    set: { project.defaultModel = $0 })) {
                    ForEach(model.agent.models) { m in Text(m.title).tag(m.id) }
                }
                TextField("Task Prefix", text: $project.taskPrefix)
                if isGit {
                    TextField("Base Branch", text: Binding(get: { project.baseBranch ?? "" },
                                                             set: { project.baseBranch = $0.isEmpty ? nil : $0 }),
                              prompt: Text("current repository branch"))
                }
                EditorSettingRow(editorPath: $project.editorPath)
                DocsFolderRow(project: $project)
                if isGit {
                    Toggle("Keep .artel/ in git", isOn: $project.storeArtelInGit)
                        .help("When off, .artel/ is added to the project's .gitignore")
                } else {
                    LabeledContent("Git") {
                        Text("not a repository: tasks run in the project folder, without worktrees or diffs")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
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
        .padding(20)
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
    @Environment(\.dismiss) private var dismiss
    let request: InstallRequest
    @State private var exitCode: Int32?
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.title).font(.title3.bold())
            Text(request.command).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            CommandTerminal(command: request.command, environment: model.loginEnvironment) { code in
                exitCode = code
                finished = true
            }
            .frame(minHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack {
                if finished {
                    Label(exitCode == 0 ? "Done" : "Exited with code \(exitCode.map(String.init) ?? "?")",
                          systemImage: exitCode == 0 ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(exitCode == 0 ? .green : .red)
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
        .padding(20)
        .frame(width: 720, height: 480)
    }
}

struct ColorSwatches: View {
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<ProjectPalette.swatches.count, id: \.self) { i in
                let chosen = ProjectPalette.index(selection) == i
                Button { selection = i } label: {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ProjectPalette.color(i).gradient)
                        .frame(width: 20, height: 20)
                        .padding(2)
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(chosen ? Color.primary : .clear, lineWidth: 2)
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
