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
        .background(WindowReader { window in
            if model.taskWindow !== window { model.taskWindow = window }
        })
        .onAppear {
            DispatchQueue.main.async { model.taskWindow?.makeKeyAndOrderFront(nil) }
        }
        .onChange(of: model.taskWindowRequest) { _, _ in
            DispatchQueue.main.async {
                if let w = model.taskWindow, w.isVisible { w.makeKeyAndOrderFront(nil) }
            }
        }
        .sheet(isPresented: Binding(get: { model.newTaskInTaskWindow && model.newTaskDraft != nil },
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
                    .background(ArtelTheme.surfaceElevated)
            }
            .navigationTitle(task.taskID)
            .navigationSubtitle(project.name)
            .toolbar { TaskToolbar(task: task) }
        } else {
            ContentUnavailableView {
                Label("Task Not Found", systemImage: "questionmark.folder")
            } description: {
                Text("The task folder was deleted or renamed.")
            } actions: {
                Button("Close Window") { dismissWindow(id: TaskWindowScene.id) }
            }
            .navigationTitle("Task")
        }
    }
}

private struct TaskToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model
    let task: ArtelTask

    var body: some ToolbarContent {
        let current = model.task(task.id) ?? task
        let blocker = model.launchBlocker(for: current)
        let session = model.activeSession(for: current)
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Show Task Folder") { NSWorkspace.shared.open(current.directory) }
                Button("Open task.md") { NSWorkspace.shared.open(current.file) }
                Divider()
                Button("Copy Task ID") { copyToPasteboard(current.taskID) }
                Button("Copy Task Folder Path") { copyToPasteboard(current.directory.path) }
                if let branch = current.branch {
                    Button("Copy Branch Name") { copyToPasteboard(branch) }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .help("More actions")
            Button { model.openInEditor(projectID: current.projectID, root: model.codeRoot(for: current)) } label: {
                Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            .help(current.worktree != nil ? "Open the task's worktree in the code editor" : "Open the project in the code editor")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            if let session {
                Button { model.focus(session.id) } label: {
                    Label("Go to Session", systemImage: model.status(session.id).activity.symbol)
                        .labelStyle(.titleAndIcon)
                }
                .help("Go to session “\(session.name)” — \(model.status(session.id).activity.title)")
            } else {
                Button { model.requestLaunch(taskID: current.id, intoSession: nil) } label: {
                    Label("Start Coding", systemImage: "play.fill").labelStyle(.titleAndIcon)
                }
                .buttonStyle(.glassProminent)
                .disabled(blocker != nil)
                .help(blocker ?? "Launch the agent in a new session (⌘R), or drag the task to the workspace.")
            }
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
    @State private var confirmDiscard = false
    @State private var editingBody = true
    @FocusState private var titleFocused: Bool
    private let initial: TaskDraft

    init(draft: TaskDraft) {
        _draft = State(initialValue: draft)
        initial = draft
    }

    var body: some View {
        let project = model.project(draft.projectID)
        VStack(alignment: .leading, spacing: 0) {
            TextField("Task Title", text: $draft.title)
                .font(.title2.weight(.semibold))
                .textFieldStyle(.plain)
                .focused($titleFocused)
                .onSubmit(create)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 10)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                MetaRow("Project") {
                    Picker("Project", selection: Binding(get: { draft.projectID }, set: { id in
                        guard let new = model.project(id) else { return }
                        draft.switchProject(to: new, from: model.project(draft.projectID))
                    })) {
                        ForEach(model.state.projects) { p in
                            Label { Text(p.name) } icon: { Image(nsImage: ProjectPalette.menuImage(for: p)) }
                                .tag(p.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                TaskSettingsFields(model_: $draft.model, agentID: $draft.agent, projectID: draft.projectID)
            }
            .controlSize(.small)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            Divider()
            HStack(spacing: 10) {
                Text("The task text is the prompt for the agent").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { editingBody.toggle() } label: {
                    Label(editingBody ? "Preview" : "Edit", systemImage: editingBody ? "eye" : "pencil")
                }
                .help(editingBody ? "Show the rendered text" : "Edit the source text")
            }
            .controlSize(.small)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            MarkdownPane(text: $draft.body, editing: editingBody,
                         source: MarkdownPreviewSource(root: model.project(draft.projectID)?.url, documentID: "new-task",
                                                       emptyText: "No text", openLink: { link in
                                                           if let url = URL(string: link), url.scheme != nil { NSWorkspace.shared.open(url) }
                                                       }))
                .frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Text("Files, attachments and history become available after the task is created.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.glassProminent)
                    .disabled(!draft.canCreate || project == nil)
                    .help(draft.canCreate ? "Create the task (⌘⏎)" : "Enter a title")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 640, idealWidth: 760, maxWidth: .infinity, minHeight: 460, idealHeight: 600, maxHeight: .infinity)
        .presentationSizing(.fitted)
        .interactiveDismissDisabled()
        .modifier(TaskFlowSheets(host: .newTask))
        .onAppear { titleFocused = true }
        .confirmationDialog("Discard the new task?", isPresented: $confirmDiscard) {
            Button("Discard Task", role: .destructive) { model.newTaskDraft = nil }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The title, text and settings won't be saved.")
        }
    }

    private func create() {
        guard draft.canCreate else { return }
        model.createTask(draft)
    }

    private func cancel() {
        if draft != initial { confirmDiscard = true } else { model.newTaskDraft = nil }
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
        if openedTaskID != id { openedHistoryModified = nil }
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
    @FocusState private var titleFocused: Bool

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
            TaskByline(task: current, project: project)
                .padding(.top, 18)
            TextField("Title", text: titleBinding, axis: .vertical)
                .font(.system(size: 26, weight: .regular))
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .focused($titleFocused)
                .onSubmit { flushPendingTitleCommit() }
                .padding(.top, 8)
            HStack(spacing: 10) {
                Text("Prompt for the agent").font(.caption).foregroundStyle(ArtelTheme.muted)
                if model.isDirty(key) { UnsavedDot() }
                Spacer()
                if editing {
                    Group {
                        Button { insertProjectFile() } label: { Label("Project File", systemImage: "at") }
                            .help("Insert an @path reference to a project file")
                        Button { attachFile() } label: { Label("Attach", systemImage: "paperclip") }
                            .help("Copy a file or screenshot into the task and insert a reference")
                    }
                    .buttonStyle(.borderless)
                }
                MarkdownEditButton(editing: editing, dirty: model.isDirty(key),
                                   edit: { model.beginEditing(key, saved: current.body) },
                                   done: { model.finishEditing(key) },
                                   save: { model.saveDraft(key) },
                                   discard: { model.discardDraft(key) })
            }
            .controlSize(.small)
            .padding(.top, 12)
            MarkdownPane(text: Binding(get: { model.draftText(key) ?? current.body },
                                       set: { model.updateDraft(key, text: $0) }),
                         editing: editing,
                         source: MarkdownPreviewSource(root: project.url, baseDir: taskFolder(current), documentID: task.id,
                                                       linkReferences: true,
                                                       emptyText: "The task has no text. Click Edit (⌘E)",
                                                       openLink: { open($0, current) }),
                         insertion: $insertion,
                         referencesForDrop: { urls in references(urls, current) },
                         onExit: { model.finishEditing(key) })
                .padding(.horizontal, editing ? -5 : -28)
                .padding(.top, editing ? 6 : -10)
                .frame(minHeight: 80, maxHeight: .infinity)
            TaskFilesSection(task: current, project: project) { refs in
                if !model.isEditing(key) { model.beginEditing(key, saved: current.body) }
                insertion = "\n" + refs.joined(separator: "\n")
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, TaskPageMetrics.gutter)
        .onAppear {
            titleDraftTaskID = task.id
            titleDraft = current.title
        }
        .onChange(of: task.id) { oldID, newID in
            if titleDebounceTask != nil, titleDraftTaskID == oldID {
                commitTitle(titleDraft, for: oldID, immediate: false)
            } else {
                titleDebounceTask?.cancel()
                titleDebounceTask = nil
            }
            insertion = nil
            titleDraftTaskID = newID
            titleDraft = (model.task(newID) ?? task).title
        }
        .onChange(of: current.title) { _, externalTitle in
            if titleDebounceTask == nil, titleDraftTaskID == task.id, titleDraft != externalTitle {
                titleDraft = externalTitle
            }
        }
        .onChange(of: titleFocused) { _, focused in
            if !focused { flushPendingTitleCommit() }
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
        urls.compactMap { url in
            url.isFileURL ? try? TaskStore.reference(for: url, project: project, task: task) : url.absoluteString
        }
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
        insertion = "\n" + panel.urls.compactMap { try? TaskStore.attach($0, to: task) }.joined(separator: "\n")
        model.attachmentsVersion += 1
    }
}

private struct TaskByline: View {
    let task: ArtelTask
    let project: Project

    var body: some View {
        HStack(spacing: 5) {
            Text("Created \(TaskPageMetrics.shortDateTime(task.created)) in")
                .help(task.created.formatted(date: .complete, time: .shortened))
            ProjectBadge(project: project, size: 13)
            Text(project.name).foregroundStyle(.tint)
            if task.updated.timeIntervalSince(task.created) > 60 {
                Text("·")
                Text("modified \(task.updated, format: .relative(presentation: .named))")
                    .help(task.updated.formatted(date: .complete, time: .shortened))
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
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
                                    try? FileManager.default.removeItem(at: url)
                                    localReload += 1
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
                .background(RoundedRectangle(cornerRadius: 6).fill(targeted ? Color.accentColor.opacity(0.08)
                                                                   : hovering ? Color.primary.opacity(0.04) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.45),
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
                    Image(systemName: "questionmark.square.dashed").foregroundStyle(.red)
                }
                Text(name).lineLimit(1).truncationMode(.middle)
            }
            .font(.callout)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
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
            .sheet(item: gate(\.taskLaunch, active)) { TaskLaunchSheet(request: $0) }
            .sheet(item: gate(\.doneRequest, active)) { DoneSheet(request: $0) }
            .sheet(item: gate(\.editorRequest, active)) { EditorChoiceSheet(request: $0) }
            .alert("Adel", isPresented: Binding(get: { active && model.errorMessage != nil },
                                                set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            .onChange(of: model.hasFlowDialog) { _, open in
                if !open { model.syncFlowHost() }
            }
    }

    private func gate<T>(_ keyPath: ReferenceWritableKeyPath<AppModel, T?>, _ active: Bool) -> Binding<T?> {
        Binding(get: { active ? model[keyPath: keyPath] : nil },
                set: { model[keyPath: keyPath] = $0 })
    }
}
