import ArtelCore
import AppKit
import SwiftUI

struct TaskWindowScene: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        @Bindable var model = model
        Group {
            if let id = model.openedTaskID {
                TaskWindow(taskID: id)
            } else if let id = model.openedNoTaskID {
                NoTaskWindow(archiveID: id).id(id)
            } else {
                Color.clear.onAppear {
                    DispatchQueue.main.async {
                        if !model.isTaskWindowOpen { dismissWindow(id: TaskWindowScene.id) }
                    }
                }
            }
        }
        .frame(minWidth: 900, idealWidth: 1200, maxWidth: .infinity, minHeight: 600, idealHeight: 820, maxHeight: .infinity)
        .overlay(alignment: .top) { Divider() }
        .toolbarBackground(ArtelTheme.paneHeader, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .background(WindowReader { window in
            guard model.taskWindow !== window else { return }
            model.taskWindow = window
            if window.isKeyWindow { model.noteKeyWindow(window) }
        })
        .onAppear {
            DispatchQueue.main.async { model.taskWindow?.makeKeyAndOrderFront(nil) }
        }
        .onChange(of: model.taskWindowRequest) { _, _ in
            DispatchQueue.main.async {
                if let w = model.taskWindow, w.isVisible { w.makeKeyAndOrderFront(nil) }
            }
        }
        .adelSheet(isPresented: Binding(get: { model.newTaskInTaskWindow && model.newTaskDraft != nil },
                                    set: { if !$0 { model.newTaskDraft = nil } })) {
            if let draft = model.newTaskDraft { NewTaskSheet(draft: draft) }
        }
        .modifier(TaskFlowSheets(host: .task))
    }

    static let id = "task"
}

struct TaskWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    let taskID: String

    var body: some View {
        if let task = model.task(taskID), let project = model.project(task.projectID) {
            HStack(spacing: 0) {
                VSplitView {
                    TaskOverviewPane(task: task, project: project)
                        .frame(minHeight: 260, idealHeight: 440, maxHeight: .infinity)
                    TaskActivityPane(task: task)
                        .frame(minHeight: 170, idealHeight: 340, maxHeight: .infinity)
                        .background(ArtelTheme.surface)
                }
                .frame(minWidth: 520, maxWidth: .infinity)
                .layoutPriority(1)
                Divider()
                TaskSidebar(task: task, project: project)
                    .frame(width: 290)
                    .background(ArtelTheme.sidebar)
            }
            .navigationTitle(task.taskID)
            .toolbar {
                TaskWindowHeader(project: project, title: task.taskID) {
                    TaskActions(task: task)
                }
            }
        } else {
            WindowEmptyState(title: "Task Not Found", symbol: "questionmark.folder",
                             detail: "The task folder was deleted or renamed.") {
                Button("Close Window") { dismissWindow(id: TaskWindowScene.id) }
            }
            .navigationTitle("Task")
        }
    }
}

struct TaskWindowHeader<Actions: View>: ToolbarContent {
    let project: Project
    let title: String
    var subtitle: String?
    @ViewBuilder let actions: Actions

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                ProjectBadge(project: project, size: 16)
                Text(project.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .truncationMode(.middle)
                    .frame(maxWidth: 240, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ArtelTheme.workspaceMuted)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ArtelTheme.controlText)
                    .layoutPriority(1)
                if let subtitle { Text(subtitle).foregroundStyle(ArtelTheme.workspaceMuted) }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 8) { actions }
                .buttonStyle(IconButtonStyle(size: WindowMetrics.controlHeight))
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

private struct TaskActions: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask

    var body: some View {
        Menu {
            Button("Show Task Folder") { NSWorkspace.shared.open(task.directory) }
            Button("Open task.md") { NSWorkspace.shared.open(task.file) }
            Divider()
            Button("Copy Task ID") { copyToPasteboard(task.taskID) }
            Button("Copy Task Folder Path") { copyToPasteboard(task.directory.path) }
            if let branch = task.branch {
                Button("Copy Branch Name") { copyToPasteboard(branch) }
            }
            Divider()
            Button("Duplicate Task") { model.duplicateTask(task) }
            Button("Delete Task…", role: .destructive) { model.requestDeleteTask(task, fromTaskWindow: true) }
        } label: {
            Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .help("More actions")
        Button { model.openInEditor(projectID: task.projectID, root: model.codeRoot(for: task)) } label: {
            Label("Code", systemImage: "chevron.left.forwardslash.chevron.right").labelStyle(.iconOnly)
        }
        .help(task.worktree != nil ? "Open the task's worktree in the code editor" : "Open the project in the code editor")
        if let session = model.activeSession(for: task) {
            let activity = model.sessionActivitySnapshot(session.id).activity
            Button { model.focus(session.id) } label: {
                Label("Go to Session", systemImage: activity.symbol)
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(WindowButtonStyle(prominent: true))
            .help("Go to session “\(session.name)” — \(activity.title)")
        } else {
            let blocker = model.launchBlocker(for: task)
            Button { model.requestLaunch(taskID: task.id, intoSession: nil) } label: {
                Label("Start Coding", systemImage: "play.fill").labelStyle(.titleAndIcon)
            }
            .buttonStyle(WindowButtonStyle(prominent: true))
            .disabled(blocker != nil)
            .help(blocker ?? "Launch the agent in a new session (⌘R), or drag the task to the workspace.")
        }
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

struct NewTaskSheet: View {
    @Environment(AppModel.self) private var model
    @State private var draft: TaskDraft
    @State private var baselineDraft: TaskDraft?
    @State private var didCreate = false
    @State private var confirmDiscard = false
    @State private var editingBody = true
    @State private var customModel = ""
    @State private var permissionMode = "auto"
    @State private var splitAxis: SplitAxis?
    @State private var insertion: String?
    @State private var stagedFiles: [URL] = []
    @State private var dropTargeted = false
    @AppStorage("launch.useWorktree") private var useWorktree = false
    @FocusState private var focus: Field?
    private let stagedRoot: URL
    private let stagedDir: URL
    private let customTag = LaunchPickers.customModel

    private enum Field { case title, customModel }

    init(draft: TaskDraft) {
        let root: URL
        let dir: URL
        if let existing = draft.stagedAttachmentsDir {
            root = existing.deletingLastPathComponent()
            dir = existing
        } else {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("adel-draft-\(UUID().uuidString.prefix(8))", isDirectory: true)
            dir = root.appendingPathComponent("attachments", isDirectory: true)
        }
        var d = draft
        d.stagedAttachmentsDir = dir
        _draft = State(initialValue: d)
        stagedRoot = root
        stagedDir = dir
    }

    private var project: Project? { model.project(draft.projectID) }
    private var agent: any CodingAgent { model.agent(forID: draft.agent, projectID: draft.projectID) }
    private var isGit: Bool { project.map(model.isGitRepository) ?? false }
    private var resolvedModel: String? {
        draft.model == customTag ? customModel.trimmingCharacters(in: .whitespaces) : draft.model
    }
    private var canCreate: Bool {
        draft.canCreate && project != nil
            && (draft.model != customTag || !customModel.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    private var canLaunch: Bool {
        canCreate && model.tmux != nil && model.agentPath(for: draft.agent, projectID: draft.projectID) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                titleField
                composer
                if !stagedFiles.isEmpty {
                    stagedStrip
                }
                actions.padding(.top, 4)
            }
            .padding(.horizontal, WindowMetrics.sheetInset)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .font(.system(size: 13))
        .frame(minWidth: 640, idealWidth: 720, maxWidth: .infinity, minHeight: 420, idealHeight: 540, maxHeight: .infinity)
        .background(ArtelTheme.paneHeader)
        .presentationSizing(.fitted)
        .interactiveDismissDisabled()
        .modifier(TaskFlowSheets(host: .newTask))
        .onAppear {
            applyAgentDefaults(preserveModel: true)
            baselineDraft = draft
            refreshStagedFiles()
        }
        .task(id: draft.projectID) {
            model.ensureProjectFilesLoaded(for: draft.projectID)
        }
        .onChange(of: draft.agent) { _, _ in
            guard baselineDraft != nil else { return }
            applyAgentDefaults(preserveModel: false)
        }
        .onChange(of: draft.model) { _, value in
            if value == customTag { focus = .customModel }
        }
        .onDisappear {
            if !didCreate { cleanupStagedDir() }
        }
        .confirmationDialog("Discard the new task?", isPresented: $confirmDiscard) {
            Button("Discard Task", role: .destructive) {
                model.pendingAgentTrust = nil
                cleanupStagedDir()
                model.newTaskDraft = nil
            }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The prompt, title, and attached files won't be saved.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("New Task").font(WindowMetrics.heading)
            WindowPicker(title: "Project", selection: Binding(get: { draft.projectID }, set: { id in
                guard let new = model.project(id) else { return }
                draft.switchProject(to: new, from: model.project(draft.projectID))
                if !model.enabledAgents(for: new.id).contains(where: { $0.agentID == draft.agent }) {
                    draft.agent = model.suggestedAgentID
                }
                applyAgentDefaults(preserveModel: true)
            }), options: model.state.projects.map { .init(value: $0.id, title: $0.name, project: $0) }, inline: true)
            Spacer(minLength: 0)
            Button {
                if draft.trimmedBody.isEmpty {
                    draft.body = ArtelTask.structuredBodyTemplate
                } else {
                    insertion = "\n\n" + ArtelTask.structuredBodyTemplate
                }
                editingBody = true
            } label: {
                Label("Template", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(WindowButtonStyle())
            .fixedSize()
            .help("Insert the structured prompt sections")
            Button { editingBody.toggle() } label: {
                Label(editingBody ? "Preview" : "Edit", systemImage: editingBody ? "eye" : "pencil")
            }
            .buttonStyle(WindowButtonStyle())
            .fixedSize()
            .help(editingBody ? "Show the rendered prompt" : "Edit the prompt")
        }
        .sheetHeader()
    }

    private var titleField: some View {
        TextField("Title (optional — derived from first prompt line)", text: $draft.title)
            .font(WindowMetrics.documentTitle)
            .textFieldStyle(.plain)
            .focused($focus, equals: .title)
            .onSubmit { focus = nil }
            .padding(.horizontal, 2)
    }

    private var composer: some View {
        let previewRoot = stagedFiles.isEmpty ? project?.url : stagedRoot
        let previewFallback = stagedFiles.isEmpty ? nil : project?.url
        return VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                MarkdownPane(
                    text: $draft.body,
                    editing: editingBody,
                    source: MarkdownPreviewSource(
                        root: previewRoot,
                        fallbackRoot: previewFallback,
                        baseDir: "",
                        documentID: "new-task",
                        linkReferences: true,
                        emptyText: "No prompt text yet",
                        openLink: { openPreviewLink($0) }),
                    insertion: $insertion,
                    referencesForDrop: { urls in stageReferences(urls) },
                    pasteImage: { data in stageImage(data) },
                    fileCompletion: model.projectFilePaths(for: draft.projectID),
                    onExit: cancel,
                    onSubmit: {
                        if canLaunch { createAndLaunch() }
                    })
                    .frame(minHeight: 160, maxHeight: .infinity)
                    .padding(.horizontal, 4)
                    .padding(.top, 6)
                if editingBody && draft.body.isEmpty {
                    Text("Write the prompt for the agent… Type @ for project files, paste screenshots (⌘V), or drop files here.")
                        .font(.system(size: 13))
                        .foregroundStyle(ArtelTheme.workspaceMuted)
                        .padding(.leading, 15)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            Divider()
            HStack(spacing: 8) {
                LaunchPickers(projectID: draft.projectID, agentID: $draft.agent, modelID: $draft.model,
                              permissionMode: $permissionMode)
                Spacer(minLength: 4)
                Button(action: insertProjectFile) {
                    Label("Project File", systemImage: "at").labelStyle(.iconOnly)
                }
                .buttonStyle(IconButtonStyle(size: 26))
                .help("Insert an @path reference to a project file")
                Button(action: attachFile) {
                    Label("Attach File", systemImage: "paperclip").labelStyle(.iconOnly)
                }
                .buttonStyle(IconButtonStyle(size: 26))
                .help("Attach a file or screenshot to this task")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            if draft.model == customTag {
                TextField("Model ID", text: $customModel)
                    .textFieldStyle(WindowFieldStyle(focused: focus == .customModel))
                    .focused($focus, equals: .customModel)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
        .background(ArtelTheme.surface)
        .windowBorder(dropTargeted ? ArtelTheme.accent : ArtelTheme.hairlineStrong)
        .dropDestination(for: URL.self) { urls, _ in
            let refs = stageReferences(urls)
            guard !refs.isEmpty else { return false }
            insertion = (draft.body.isEmpty || draft.body.hasSuffix("\n") ? "" : "\n") + refs.joined(separator: "\n")
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private var stagedStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(stagedFiles, id: \.self) { url in
                    HStack(spacing: 5) {
                        Image(systemName: "paperclip").font(.caption).foregroundStyle(.secondary)
                        Text(url.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
                        Button {
                            let name = url.lastPathComponent
                            try? FileManager.default.removeItem(at: url)
                            draft.body = TaskStore.removeAttachmentLinks(named: name, in: draft.body)
                            refreshStagedFiles()
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Remove attachment")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(ArtelTheme.surface)
                    .hairlineBorder()
                }
            }
        }
    }

    private var actions: some View {
        let network = model.state.settings.network
        let needsNetwork = network.mode(for: agent.agentID, base: agent.baseAgentID) == .undecided
        return HStack(spacing: 10) {
            if isGit {
                Toggle("Git worktree", isOn: $useWorktree)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .help("Run the agent on a separate git branch and worktree")
            }
            if model.layout(ofTab: model.selectedTabID) != nil {
                WindowPicker(title: "Split", selection: $splitAxis, options: [
                    .init(value: nil, title: "Auto split"),
                    .init(value: .horizontal, title: "Split right"),
                    .init(value: .vertical, title: "Split below")
                ], icon: splitAxis == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1")
            }
            Spacer(minLength: 0)
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
            Button(action: addToQueue) {
                HStack(spacing: 6) {
                    Text("Add to Queue")
                    Text("⇧⌘↩").font(.system(size: 11)).opacity(0.65).accessibilityHidden(true)
                }
            }
            .buttonStyle(WindowButtonStyle())
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(!canCreate)
            .help("Save to the New column without launching yet (⇧⌘↩)")
            Button(action: createAndLaunch) {
                HStack(spacing: 8) {
                    Text(needsNetwork ? "Set Up Network…" : "Create & Launch").fontWeight(.semibold)
                    Text("⌘↩").font(.system(size: 11, weight: .medium)).opacity(0.7).accessibilityHidden(true)
                }
            }
            .buttonStyle(WindowButtonStyle(prominent: true))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canLaunch)
            .help(canLaunch ? "Create the task and start the agent immediately (⌘↩)" : "Enter a title or prompt")
        }
    }

    private func applyAgentDefaults(preserveModel: Bool) {
        permissionMode = agent.permissionMode(for: agent.defaultPermissionMode ?? project?.permissionMode ?? "auto")
        let preset = (preserveModel ? draft.model : nil)
            ?? project?.defaultModel(for: draft.agent)
            ?? model.defaultModel(for: draft.agent, projectID: draft.projectID)
        if let preset, preset != customTag, !agent.models.contains(where: { $0.id == preset }) {
            draft.model = customTag
            customModel = preset
        } else if preset != customTag {
            draft.model = preset
            customModel = ""
        }
    }

    private func stageReferences(_ urls: [URL]) -> [String] {
        guard let project else { return [] }
        let refs = urls.compactMap { url -> String? in
            url.isFileURL ? try? TaskStore.reference(for: url, project: project, attachmentsDir: stagedDir) : url.absoluteString
        }
        refreshStagedFiles()
        return refs
    }

    private func stageImage(_ data: Data) -> String? {
        guard let ref = try? TaskStore.attachImage(data, into: stagedDir) else { return nil }
        refreshStagedFiles()
        return ref
    }

    private func insertProjectFile() {
        guard let project else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = project.url
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Insert"
        guard panel.runModal() == .OK else { return }
        let refs = stageReferences(panel.urls)
        if !refs.isEmpty { insertion = refs.joined(separator: " ") }
    }

    private func attachFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        let refs = panel.urls.compactMap { try? TaskStore.attach($0, into: stagedDir) }
        refreshStagedFiles()
        if !refs.isEmpty {
            insertion = (draft.body.isEmpty || draft.body.hasSuffix("\n") ? "" : "\n") + refs.joined(separator: "\n")
        }
    }

    private func refreshStagedFiles() {
        let fm = FileManager.default
        stagedFiles = ((try? fm.contentsOfDirectory(at: stagedDir, includingPropertiesForKeys: nil,
                                                    options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func cleanupStagedDir() {
        try? FileManager.default.removeItem(at: stagedRoot)
    }

    private func preparedDraft() -> TaskDraft {
        var prepared = draft
        prepared.model = resolvedModel
        prepared.stagedAttachmentsDir = stagedFiles.isEmpty ? nil : stagedDir
        return prepared
    }

    private func openPreviewLink(_ link: String) {
        if let url = URL(string: link), let docPath = MarkdownPreview.docPath(url) {
            openDraftPath(docPath)
        } else if let url = URL(string: link), let scheme = url.scheme, scheme != ArtelResourceHandler.scheme {
            NSWorkspace.shared.open(url)
        } else {
            let path = link.split(separator: "#").first.map(String.init) ?? link
            openDraftPath(path.removingPercentEncoding ?? path)
        }
    }

    private func openDraftPath(_ path: String) {
        let stagedCandidate = stagedRoot.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: stagedCandidate.path) {
            NSWorkspace.shared.open(stagedCandidate)
            return
        }
        guard let project else { return }
        let projectCandidate = project.url.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: projectCandidate.path) else { return }
        model.openInEditor(projectID: project.id, root: project.url, files: [projectCandidate])
    }

    private func addToQueue() {
        guard canCreate else { return }
        model.pendingAgentTrust = nil
        if model.createTask(preparedDraft(), openWindow: false) != nil {
            didCreate = true
        }
    }

    private func createAndLaunch() {
        guard canLaunch else { return }
        if model.createAndLaunch(preparedDraft(), model: resolvedModel, permissionMode: permissionMode,
                                 useWorktree: isGit && useWorktree, placement: PanePlacement(axis: splitAxis)) != nil {
            didCreate = true
        }
    }

    private func cancel() {
        let base = baselineDraft ?? draft
        if draft != base || !stagedFiles.isEmpty {
            confirmDiscard = true
        } else {
            model.pendingAgentTrust = nil
            cleanupStagedDir()
            model.newTaskDraft = nil
        }
    }
}

extension AppModel {
    func taskBinding<T>(_ task: ArtelTask, _ keyPath: WritableKeyPath<ArtelTask, T>) -> Binding<T> {
        Binding(get: { (self.task(task.id) ?? task)[keyPath: keyPath] },
                set: { value in
                    guard var t = self.task(task.id) else { return }
                    t[keyPath: keyPath] = value
                    self.updateTask(t)
                })
    }

    func openTask(_ id: String) {
        selectedTaskID = id
        openedNoTaskID = nil
        if openedTaskID != id {
            openedHistoryModified = nil
            openedLogsSignature = ""
        }
        openedTaskID = id
        taskWindowRequest += 1
    }
}

private struct TaskOverviewPane: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask
    let project: Project
    @State private var insertion: String?
    @State private var titleDraft = ""
    @State private var titleDraftTaskID: String?
    @State private var titleDebounceTask: Task<Void, Never>?
    private enum Focus { case overview, title }
    @FocusState private var focus: Focus?

    private var key: DocumentKey { .task(task.id) }

    private var titleBinding: Binding<String> {
        let currentID = task.id
        return Binding(
            get: { titleDraftTaskID == currentID ? titleDraft : (model.task(currentID) ?? task).title },
            set: { newValue in
                titleDraftTaskID = currentID
                titleDraft = newValue
                scheduleTitleCommit(newValue, for: currentID)
            }
        )
    }

    var body: some View {
        let current = model.task(task.id) ?? task
        let editing = model.isEditing(key)
        VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: titleBinding, axis: .vertical)
                .font(WindowMetrics.documentTitle)
                .foregroundStyle(ArtelTheme.controlText)
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .focused($focus, equals: .title)
                .onSubmit { focus = .overview }
                .padding(.top, 20)
            HStack(spacing: 8) {
                Text("Prompt for the agent")
                    .font(WindowMetrics.label)
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                if model.isDirty(key) { UnsavedDot() }
                Spacer(minLength: 0)
                if editing {
                    ViewThatFits(in: .horizontal) {
                        attachmentButtons.fixedSize()
                        attachmentButtons.labelStyle(.iconOnly)
                    }
                }
                MarkdownEditButton(editing: editing, dirty: model.isDirty(key),
                                   edit: { model.beginEditing(key, saved: current.body) },
                                   done: { model.finishEditing(key) },
                                   save: { model.saveDraft(key) },
                                   discard: { model.discardDraft(key) })
                    .fixedSize()
            }
            .controlSize(.small)
            .padding(.top, 16)
            MarkdownPane(text: Binding(get: { model.draftText(key) ?? current.body },
                                       set: { model.updateDraft(key, text: $0) }),
                         editing: editing,
                         source: MarkdownPreviewSource(root: project.url, baseDir: taskFolder(current), documentID: task.id,
                                                       linkReferences: true,
                                                       emptyText: "The task has no prompt text yet. Click Edit (⌘E)",
                                                       openLink: { open($0, current) }),
                         insertion: $insertion,
                         referencesForDrop: { urls in references(urls, current) },
                         pasteImage: { data in pasteImage(data, current) },
                         fileCompletion: model.projectFilePaths(for: project.id),
                         onExit: { model.finishEditing(key) })
                .padding(.vertical, editing ? 3 : 0)
                .background {
                    if editing { ArtelTheme.surface.windowBorder(radius: 7) }
                }
                .padding(.horizontal, editing ? 0 : -TaskPageMetrics.gutter)
                .padding(.top, editing ? 8 : -6)
                .frame(minHeight: 80, maxHeight: .infinity)
            TaskFilesSection(task: current, project: project) { refs in
                if model.isEditing(key) {
                    insertion = "\n" + refs.joined(separator: "\n")
                } else {
                    var updated = model.task(current.id) ?? current
                    let separator = updated.body.isEmpty || updated.body.hasSuffix("\n") ? "" : "\n"
                    updated.body += separator + refs.joined(separator: "\n") + "\n"
                    model.updateTask(updated, debounce: false)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, TaskPageMetrics.gutter)
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .overview)
        .defaultFocus($focus, .overview)
        .onAppear {
            titleDraftTaskID = task.id
            titleDraft = current.title
        }
        .task(id: project.id) {
            model.ensureProjectFilesLoaded(for: project.id)
        }
        .onChange(of: task.id) { oldID, newID in
            if titleDebounceTask != nil, titleDraftTaskID == oldID {
                commitTitle(titleDraft, for: oldID, immediate: false)
            } else {
                titleDebounceTask?.cancel()
                titleDebounceTask = nil
            }
            insertion = nil
            focus = .overview
            titleDraftTaskID = newID
            titleDraft = (model.task(newID) ?? task).title
        }
        .onChange(of: current.title) { _, externalTitle in
            if titleDebounceTask == nil, titleDraftTaskID == task.id, titleDraft != externalTitle {
                titleDraft = externalTitle
            }
        }
        .onChange(of: focus) { oldFocus, _ in
            if oldFocus == .title { flushPendingTitleCommit() }
        }
        .onDisappear {
            flushPendingTitleCommit(immediate: true)
        }
    }

    private func scheduleTitleCommit(_ title: String, for id: String) {
        titleDebounceTask?.cancel()
        titleDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            commitTitle(title, for: id, immediate: false)
        }
    }

    private func commitTitle(_ title: String, for id: String, immediate: Bool) {
        titleDebounceTask?.cancel()
        titleDebounceTask = nil
        guard var t = model.task(id), t.title != title else { return }
        t.title = title
        model.updateTask(t, debounce: !immediate)
    }

    private func flushPendingTitleCommit(immediate: Bool = false) {
        guard titleDebounceTask != nil, let id = titleDraftTaskID else { return }
        commitTitle(titleDraft, for: id, immediate: immediate)
    }

    private func taskFolder(_ task: ArtelTask) -> String {
        let root = project.url.standardizedFileURL.path + "/"
        let dir = task.directory.standardizedFileURL.path
        return dir.hasPrefix(root) ? String(dir.dropFirst(root.count)) : ""
    }

    private func references(_ urls: [URL], _ task: ArtelTask) -> [String] {
        let refs = urls.compactMap { url in
            url.isFileURL ? try? TaskStore.reference(for: url, project: project, task: task) : url.absoluteString
        }
        if !refs.isEmpty { model.attachmentsVersion += 1 }
        return refs
    }

    private func pasteImage(_ data: Data, _ task: ArtelTask) -> String? {
        guard let ref = try? TaskStore.attachImage(data, to: task) else { return nil }
        model.attachmentsVersion += 1
        return ref
    }

    private func open(_ link: String, _ task: ArtelTask) {
        if let url = URL(string: link), let path = MarkdownPreview.docPath(url) {
            model.openTaskFile(path, task: task)
        } else if let url = URL(string: link), let scheme = url.scheme, scheme != ArtelResourceHandler.scheme {
            NSWorkspace.shared.open(url)
        } else {
            let path = link.split(separator: "#").first.map(String.init) ?? link
            model.openTaskFile(path.removingPercentEncoding ?? path, task: task)
        }
    }

    private var attachmentButtons: some View {
        HStack(spacing: 8) {
            Button(action: insertProjectFile) { Label("Project File", systemImage: "at") }
                .help("Insert an @path reference to a project file")
            Button(action: attachFile) { Label("Attach", systemImage: "paperclip") }
                .help("Copy a file or screenshot into the task and insert a reference")
        }
    }

    private func insertProjectFile() {
        let panel = NSOpenPanel()
        panel.directoryURL = project.url
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Insert"
        guard panel.runModal() == .OK else { return }
        insertion = panel.urls.compactMap { try? TaskStore.reference(for: $0, project: project, task: task) }.joined(separator: " ")
    }

    private func attachFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        let refs = panel.urls.compactMap { try? TaskStore.attach($0, to: task) }
        guard !refs.isEmpty else { return }
        insertion = "\n" + refs.joined(separator: "\n")
        model.attachmentsVersion += 1
    }
}

extension AppModel {
    func resolveTaskFile(_ path: String, task: ArtelTask) -> URL? {
        if path.hasPrefix("/") { return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil }
        var roots = [task.directory]
        if let wt = task.worktree { roots.append(URL(fileURLWithPath: wt)) }
        if let p = project(task.projectID) { roots.append(p.url) }
        return roots.lazy.map { $0.appendingPathComponent(path) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func openTaskFile(_ path: String, task: ArtelTask) {
        guard let url = resolveTaskFile(path, task: task) else {
            errorMessage = "File \(path) not found"
            return
        }
        let textLike = ["md", "txt", "swift", "go", "py", "ts", "js", "json", "yaml", "yml", "toml", "rs", "kt", "java"]
        if textLike.contains(url.pathExtension.lowercased()) || url.hasDirectoryPath {
            openInEditor(projectID: task.projectID, root: codeRoot(for: task), files: [url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
private enum FileIconCache {
    private static var byExtension: [String: NSImage] = [:]
    private static var byPath: [String: NSImage] = [:]

    static func icon(for url: URL, isDirectory: Bool) -> NSImage {
        let ext = url.pathExtension.lowercased()
        if !isDirectory, !ext.isEmpty {
            if let cached = byExtension[ext] { return cached }
            let image = NSWorkspace.shared.icon(forFile: url.path)
            byExtension[ext] = image
            return image
        }
        let path = url.path
        if let cached = byPath[path] { return cached }
        if byPath.count > 256 { byPath.removeAll(keepingCapacity: true) }
        let image = NSWorkspace.shared.icon(forFile: path)
        byPath[path] = image
        return image
    }
}

private struct ResolvedFileChip: Identifiable {
    let id: String
    let name: String
    let url: URL?
    let isProjectFile: Bool
    let icon: NSImage?
}

private struct TaskFilesSection: View {
    private struct ReloadKey: Equatable {
        var taskID: String
        var body: String
        var worktree: String?
        var attachmentsVersion: Int
        var localReload: Int
    }

    @Environment(AppModel.self) private var model
    let task: ArtelTask
    let project: Project
    let insert: ([String]) -> Void
    @State private var targeted = false
    @State private var hovering = false
    @State private var chips: [ResolvedFileChip] = []
    @State private var localReload = 0
    @State private var loadedTaskID: String?
    @State private var loadedBody: String?
    @State private var loadedAttachmentsVersion = -1
    @State private var loadedLocalReload = -1

    var body: some View {
        let reloadKey = ReloadKey(
            taskID: task.id,
            body: task.body,
            worktree: task.worktree,
            attachmentsVersion: model.attachmentsVersion,
            localReload: localReload
        )
        VStack(alignment: .leading, spacing: 8) {
            if !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chips) { chip in
                            FileChip(
                                name: chip.name,
                                url: chip.url,
                                icon: chip.icon,
                                open: {
                                    if chip.isProjectFile {
                                        model.openTaskFile(chip.name, task: task)
                                    } else if let url = chip.url {
                                        NSWorkspace.shared.open(url)
                                    }
                                },
                                onDelete: chip.isProjectFile ? nil : {
                                    guard let url = chip.url else { return }
                                    let filename = url.lastPathComponent
                                    let taskID = task.id
                                    Task.detached(priority: .userInitiated) {
                                        let removed = Result { try FileManager.default.removeItem(at: url) }
                                        await MainActor.run {
                                            if case .failure(let error) = removed {
                                                model.errorMessage = "Couldn't delete \(filename): \(error.localizedDescription)"
                                                return
                                            }
                                            let key = DocumentKey.task(taskID)
                                            if let draft = model.draftText(key) {
                                                let cleaned = TaskStore.removeAttachmentLinks(named: filename, in: draft)
                                                if cleaned != draft { model.updateDraft(key, text: cleaned) }
                                            } else if var current = model.task(taskID) {
                                                let cleaned = TaskStore.removeAttachmentLinks(named: filename, in: current.body)
                                                if cleaned != current.body {
                                                    current.body = cleaned
                                                    model.updateTask(current, debounce: false)
                                                }
                                            }
                                            model.attachmentsVersion += 1
                                            localReload += 1
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            }
            Button(action: browse) {
                HStack(spacing: 7) {
                    Image(systemName: "paperclip")
                    Text(targeted ? "Release to add the files" : "Click to browse or drag files here")
                    Spacer(minLength: 0)
                    if !chips.isEmpty {
                        Text("\(chips.count) files").foregroundStyle(.tertiary)
                    }
                }
                .font(.callout)
                .foregroundStyle(targeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .contentShape(Rectangle())
                .background(targeted ? ArtelTheme.accent.opacity(0.08) : hovering ? ArtelTheme.hover : .clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(targeted ? ArtelTheme.accent : ArtelTheme.hairlineStrong,
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Project files are added as @path references; other files are copied to attachments/")
        }
        .dropDestination(for: URL.self) { urls, _ in add(urls) } isTargeted: { targeted = $0 }
        .task(id: reloadKey) {
            let isBodyOnlyEdit = loadedTaskID == task.id
                && loadedAttachmentsVersion == model.attachmentsVersion
                && loadedLocalReload == localReload
                && loadedBody != task.body
            if loadedTaskID != task.id {
                chips = []
            }
            if isBodyOnlyEdit {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            let taskID = task.id
            let body = task.body
            let taskDir = task.directory
            let attachmentsDir = task.attachmentsDir
            let worktree = task.worktree
            let projectURL = project.url
            let resolved = await Task.detached(priority: .userInitiated) { () -> [(id: String, name: String, url: URL?, isDirectory: Bool, isProjectFile: Bool)] in
                let fm = FileManager.default
                var roots = [taskDir]
                if let worktree { roots.append(URL(fileURLWithPath: worktree)) }
                roots.append(projectURL)

                func resolve(_ path: String) -> (URL, Bool)? {
                    if path.hasPrefix("/") {
                        var isDir: ObjCBool = false
                        return fm.fileExists(atPath: path, isDirectory: &isDir)
                            ? (URL(fileURLWithPath: path), isDir.boolValue)
                            : nil
                    }
                    for root in roots {
                        let candidate = root.appendingPathComponent(path)
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: candidate.path, isDirectory: &isDir) {
                            return (candidate, isDir.boolValue)
                        }
                    }
                    return nil
                }

                var items: [(id: String, name: String, url: URL?, isDirectory: Bool, isProjectFile: Bool)] = []
                let refs = ProjectDocs.linkedPaths(in: body).filter { !$0.hasPrefix("attachments/") }
                for path in refs {
                    let match = resolve(path)
                    items.append((id: "ref:\(path)", name: path, url: match?.0, isDirectory: match?.1 ?? false, isProjectFile: true))
                }
                let attachments = ((try? fm.contentsOfDirectory(at: attachmentsDir, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                    .filter { !$0.lastPathComponent.hasPrefix(".") }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                for url in attachments {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    items.append((id: "att:\(url.path)", name: url.lastPathComponent, url: url, isDirectory: isDir, isProjectFile: false))
                }
                return items
            }.value
            guard !Task.isCancelled else { return }
            loadedTaskID = taskID
            loadedBody = body
            loadedAttachmentsVersion = model.attachmentsVersion
            loadedLocalReload = localReload
            chips = resolved.map { item in
                ResolvedFileChip(
                    id: item.id,
                    name: item.name,
                    url: item.url,
                    isProjectFile: item.isProjectFile,
                    icon: item.url.map { FileIconCache.icon(for: $0, isDirectory: item.isDirectory) }
                )
            }
        }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.directoryURL = project.url
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Project files are referenced as @path; other files are copied into the task."
        guard panel.runModal() == .OK else { return }
        _ = add(panel.urls)
    }

    private func add(_ urls: [URL]) -> Bool {
        let refs = urls.compactMap { url in
            url.isFileURL ? try? TaskStore.reference(for: url, project: project, task: task) : url.absoluteString
        }
        guard !refs.isEmpty else { return false }
        insert(refs)
        localReload += 1
        return true
    }
}

private struct FileChip: View {
    let name: String
    let url: URL?
    let icon: NSImage?
    let open: () -> Void
    var onDelete: (() -> Void)? = nil

    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: "questionmark.square.dashed").foregroundStyle(ArtelTheme.crimson)
                }
                Text(name).lineLimit(1).truncationMode(.middle)
            }
            .font(.callout)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(ArtelTheme.selection)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 280)
        .help(url?.path ?? "File not found")
        .contextMenu {
            if let url { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            if let onDelete { Button("Delete Attachment", role: .destructive, action: onDelete) }
        }
    }
}

struct RelativeDate: View {
    let date: Date

    var body: some View {
        Text(date, format: .relative(presentation: .named))
            .help(date.formatted(date: .long, time: .shortened))
    }
}

struct TaskFlowSheets: ViewModifier {
    enum Host { case main, task, newTask }

    @Environment(AppModel.self) private var model
    let host: Host

    func body(content: Content) -> some View {
        let active: Bool = {
            if model.newTaskDraft != nil { return host == .newTask }
            return host == (model.flowHostIsTask ? .task : .main)
        }()
        content
            .adelSheet(item: gate(\.taskLaunch, active)) { TaskLaunchSheet(request: $0) }
            .adelSheet(item: gate(\.doneRequest, active)) { DoneSheet(request: $0) }
            .adelSheet(item: gate(\.editorRequest, active)) { EditorChoiceSheet(request: $0) }
            .adelSheet(item: gate(\.pendingAgentTrust, active)) { AgentTrustSheet(request: $0) }
            .alert("Adel", isPresented: Binding(get: { active && model.errorMessage != nil },
                                                set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            .confirmationDialog(
                model.taskToDelete.map { "Delete \($0.taskID)?" } ?? "Delete Task?",
                isPresented: Binding(get: { active && model.taskToDelete != nil },
                                     set: { if !$0 { model.taskToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Move to Trash", role: .destructive) {
                    if let task = model.taskToDelete { model.deleteTask(task) }
                    model.taskToDelete = nil
                }
            } message: {
                if let task = model.taskToDelete {
                    let hasSessions = !model.sessions(for: task).isEmpty
                    let hasWorktree = task.worktree != nil
                    Text(
                        "“\(task.title)” will be moved to the Trash."
                            + (hasSessions ? " Its running sessions will be stopped." : "")
                            + (hasWorktree ? " Its git worktree will be removed." : "")
                    )
                }
            }
            .confirmationDialog(
                clearDoneTitle,
                isPresented: Binding(get: { active && model.confirmClearDone },
                                     set: {
                                         if !$0 {
                                             model.confirmClearDone = false
                                             model.clearDoneCandidateIDs = []
                                         }
                                     }),
                titleVisibility: .visible
            ) {
                Button("Move to Trash", role: .destructive) {
                    model.clearDoneTasks()
                    model.confirmClearDone = false
                }
            } message: {
                Text("Done tasks without active sessions or git worktrees will be moved to the Trash.")
            }
            .onChange(of: model.hasFlowDialog) { _, open in
                if !open { model.syncFlowHost() }
            }
    }

    private var clearDoneTitle: String {
        let count = model.clearDoneCandidateIDs.count
        return count == 1 ? "Move 1 done task to Trash?" : "Move \(count) done tasks to Trash?"
    }

    private func gate<T>(_ keyPath: ReferenceWritableKeyPath<AppModel, T?>, _ active: Bool) -> Binding<T?> {
        Binding(get: { active ? model[keyPath: keyPath] : nil },
                set: { model[keyPath: keyPath] = $0 })
    }
}
