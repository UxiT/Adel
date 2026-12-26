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
    @State private var archivesNoTask = true
    @State private var splitAxis: SplitAxis?
    @State private var profileID: String?
    @State private var kind: SessionKind = .agent
    @State private var cachedLoginShell = "/bin/zsh"

    private var isTerminal: Bool { kind == .terminal }

    private let customTag = "__custom__"
    private static let pickerWidth: CGFloat = 190

    private var agent: any CodingAgent { model.agent(forID: agentID, projectID: projectID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isTerminal ? "New Terminal" : "New Session").font(.headline)
                Spacer()
                Picker("Kind", selection: $kind) {
                    Label("Agent Session", systemImage: "asterisk").tag(SessionKind.agent)
                    Label("Terminal", systemImage: "apple.terminal").tag(SessionKind.terminal)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .help("An agent session, or a login shell in the project folder")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 14)

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow {
                    fieldLabel("Project")
                    Picker("Project", selection: $projectID) {
                        ForEach(model.state.projects) { p in
                            Label { Text(p.name) } icon: { Image(nsImage: ProjectPalette.menuImage(for: p)) }
                                .tag(Optional(p.id))
                        }
                    }
                    .labelsHidden()
                    .buttonSizing(.flexible)
                    .frame(width: Self.pickerWidth)
                    fieldLabel("Name").padding(.leading, 14)
                    TextField("Name", text: $name, prompt: Text(isTerminal ? "Terminal name" : "Session name"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
                if isTerminal {
                    let profiles = model.state.settings.terminalProfiles
                    let profile = profiles.resolve(profileID)
                    GridRow {
                        fieldLabel("Profile")
                        Picker("Profile", selection: Binding(get: { profile.id }, set: { profileID = $0 })) {
                            ForEach(profiles.items) { item in Text(item.name).tag(item.id) }
                        }
                        .labelsHidden()
                        .buttonSizing(.flexible)
                        .frame(width: Self.pickerWidth)
                        fieldLabel("Shell").padding(.leading, 14)
                        Text(profile.shell(loginShell: cachedLoginShell))
                            .font(.callout.monospaced()).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                } else {
                    agentRows
                }
                if model.layout(ofTab: model.selectedTabID) != nil {
                    GridRow {
                        fieldLabel("Split")
                        Picker("Split", selection: $splitAxis) {
                            Text("Auto").tag(SplitAxis?.none)
                            Text("Right").tag(SplitAxis?.some(.horizontal))
                            Text("Below").tag(SplitAxis?.some(.vertical))
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: Self.pickerWidth)
                        .help("Where the new pane goes: next to the focused pane (Auto splits its longer side)")
                    }
                }
            }
            .padding(.horizontal, 20)
            .onChange(of: agentID) { _, _ in applyAgentDefaults() }
            .onChange(of: kind) { old, _ in applyKindDefaults(old) }

            if !isTerminal {
                HStack(spacing: 4) {
                    Text("First prompt:")
                    Text("optional, sent as the first message").foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 6)
                MarkdownEditor(text: $prompt)
                    .frame(minHeight: 140)
                    .padding(.horizontal, 20)
            }

            Divider().padding(.top, 16)
            HStack(spacing: 8) {
                Text(projectPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(isTerminal ? "The terminal opens in this folder" : "The session starts in this folder")
                Spacer(minLength: 12)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isTerminal ? "Open" : "Launch") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(projectID == nil || (!isTerminal && model_ == customTag
                        && customModel.trimmingCharacters(in: .whitespaces).isEmpty))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .controlSize(.regular)
        .frame(width: 640)
        .onAppear {
            cachedLoginShell = model.loginShell
            projectID = request.projectID ?? model.state.projects.first?.id
            kind = request.kind
            agentID = request.agentID ?? model.suggestedAgentID
            archivesNoTask = model.state.settings.archiveNoTaskSessions
            splitAxis = request.placement.axis
            applyProjectDefaults()
        }
        .onChange(of: projectID) { _, _ in applyProjectDefaults() }
    }

    @ViewBuilder private var agentRows: some View {
        GridRow {
            fieldLabel("Agent")
            Picker("Agent", selection: $agentID) {
                ForEach(model.enabledAgents(for: projectID), id: \.agentID) { agent in
                    Text(agent.displayName).tag(agent.agentID)
                }
            }
            .labelsHidden()
            .buttonSizing(.flexible)
            .frame(width: Self.pickerWidth)
            fieldLabel("Model").padding(.leading, 14)
            HStack(spacing: 6) {
                Picker("Model", selection: $model_) {
                    ForEach(agent.models) { m in Text(m.title).tag(m.id) }
                    Divider()
                    Text("Other…").tag(Optional(customTag))
                }
                .labelsHidden()
                .buttonSizing(.flexible)
                .frame(maxWidth: model_ == customTag ? 110 : .infinity)
                if model_ == customTag {
                    TextField("Model ID", text: $customModel, prompt: Text(agent.models.compactMap(\.id).first ?? ""))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        GridRow {
            fieldLabel("Permissions")
            Picker("Permissions", selection: $permissionMode) {
                ForEach(agent.permissionModes, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .buttonSizing(.flexible)
            .frame(width: Self.pickerWidth)
            Toggle("Save to the no-task archive", isOn: $archivesNoTask)
                .toggleStyle(.checkbox)
                .padding(.leading, 14)
                .gridCellColumns(2)
                .help("Copies of the hook log and the agent transcript in .artel/no-task/, so you can review the session later or add it to the board. Kept for 7 days.")
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text("\(title):").gridColumnAlignment(.leading).fixedSize()
    }

    private var projectPath: String {
        guard let p = projectID.flatMap({ model.project($0) }) else { return "" }
        return (p.path as NSString).abbreviatingWithTildeInPath
    }

    private func applyAgentDefaults() {
        let project = projectID.flatMap { model.project($0) }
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

    private func applyProjectDefaults() {
        guard let p = projectID.flatMap({ model.project($0) }) else { return }
        name = defaultName(kind, in: p)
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
        guard let p = projectID.flatMap({ model.project($0) }) else { return }
        let chosen = model_ == customTag ? customModel.trimmingCharacters(in: .whitespaces) : model_
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if isTerminal {
            let anchor = request.placement.target.flatMap { model.record($0) }
            model.startTerminal(project: p, cwd: anchor?.projectID == p.id ? anchor?.cwd : nil,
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
