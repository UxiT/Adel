import ArtelCore
import AppKit
import SwiftUI

struct ProjectTree: View {
    static let showTasksKey = "agentSessions.showTasks"
    static let showArchivesKey = "agentSessions.showArchives"
    static let collapsedKey = "sidebar.collapsedProjects"
    static let collapsedGroupsKey = "agentSessions.collapsedGroups"
    static let visibleRows = 5
    private static let levelIndent: CGFloat = 20

    @Environment(AppModel.self) private var model
    let searchFocused: FocusState<Bool>.Binding
    @State private var search = ""
    @AppStorage(showTasksKey) private var showTasks = true
    @AppStorage(showArchivesKey) private var showArchives = true
    @State private var showingAll: Set<String> = []
    @State private var selection: SidebarItem?
    @FocusState private var focused: Bool

    private struct TreeGroup {
        let key: String
        let title: String
        let items: [TreeItem]
    }

    private struct ProjectSection: Identifiable {
        let project: Project
        let isCollapsed: Bool
        let sessions: Int
        let archives: Int
        let tasks: Int
        let groups: [TreeGroup]
        var id: UUID { project.id }
        var isEmpty: Bool { sessions == 0 && archives == 0 && tasks == 0 }
    }

    private struct TreeIndex {
        var activeByTask: [String: SessionRecord] = [:]
        var sessionsByProject: [UUID: [SessionRecord]] = [:]
        var liveNoTaskIDs: Set<String> = []
        var tasksByProject: [UUID: [ArtelTask]] = [:]
        var taskByKey: [String: ArtelTask] = [:]
        var noTasksByProject: [UUID: [ArtelTask]] = [:]
        var tabsByID: [UUID: WorkspaceTab] = [:]
        var projectsByID: [UUID: Project] = [:]
    }

    private var searching: Bool { search.contains { !$0.isWhitespace } }

    private func buildIndex(searchActive: Bool) -> TreeIndex {
        var index = TreeIndex()
        for s in model.state.sessions {
            index.sessionsByProject[s.projectID, default: []].append(s)
            if s.taskID == nil {
                index.liveNoTaskIDs.insert(s.id)
            } else if let taskID = s.taskID, model.sessionActivitySnapshot(s.id).activity != .exited {
                let key = "\(s.projectID.uuidString)/\(taskID)"
                if index.activeByTask[key] == nil { index.activeByTask[key] = s }
            }
        }
        for t in model.tasks {
            index.tasksByProject[t.projectID, default: []].append(t)
            if index.taskByKey[t.id] == nil { index.taskByKey[t.id] = t }
        }
        if showArchives {
            for archive in model.noTasks {
                if archive.sessions.contains(where: { index.liveNoTaskIDs.contains($0) }) { continue }
                index.noTasksByProject[archive.projectID, default: []].append(archive)
            }
        }
        if searchActive {
            for tab in model.state.tabs { index.tabsByID[tab.id] = tab }
            for project in model.state.projects { index.projectsByID[project.id] = project }
        }
        return index
    }

    private func sections(index: TreeIndex, searchTerms: [String]) -> [ProjectSection] {
        let collapsedProjects = model.collapsedProjectIDs
        let forceExpand = !searchTerms.isEmpty
        let firstTabID = model.state.tabs.first?.id
        return model.state.projects.map { project in
            let isCollapsed = !forceExpand && collapsedProjects.contains(project.id)
            let projectSessions = index.sessionsByProject[project.id] ?? []
            let projectArchives = showArchives ? (index.noTasksByProject[project.id] ?? []) : []
            let projectTasks = showTasks ? (index.tasksByProject[project.id] ?? []) : []

            if isCollapsed {
                let openTaskCount = showTasks
                    ? projectTasks.reduce(0) { $0 + (!$1.status.isClosed && index.activeByTask[$1.id] == nil ? 1 : 0) }
                    : 0
                return ProjectSection(
                    project: project,
                    isCollapsed: true,
                    sessions: projectSessions.count, archives: projectArchives.count, tasks: openTaskCount,
                    groups: []
                )
            }

            let live = projectSessions
                .sorted { model.sessionActivitySnapshot($0.id).since > model.sessionActivitySnapshot($1.id).since }
                .map { record in
                    let task = record.taskID.flatMap { index.taskByKey["\(record.projectID.uuidString)/\($0)"] }
                    return TreeItem.session(record, task)
                }
            let sessionItems = filtered(live, terms: searchTerms, index: index, firstTabID: firstTabID)
            let archiveItems = showArchives
                ? filtered(projectArchives.sorted { $0.updated > $1.updated }.map(TreeItem.archive),
                           terms: searchTerms, index: index, firstTabID: firstTabID)
                : []
            let taskItems = showTasks
                ? filtered(projectTasks
                    .filter { !$0.status.isClosed && index.activeByTask[$0.id] == nil }
                    .sorted { $0.updated > $1.updated }
                    .map(TreeItem.task),
                           terms: searchTerms, index: index, firstTabID: firstTabID)
                : []
            let groups = [
                TreeGroup(key: "\(project.id)/sessions", title: "Sessions", items: sessionItems),
                TreeGroup(key: "\(project.id)/archives", title: "Archived", items: archiveItems),
                TreeGroup(key: "\(project.id)/tasks", title: "Tasks", items: taskItems),
            ]
            return ProjectSection(
                project: project,
                isCollapsed: false,
                sessions: sessionItems.count, archives: archiveItems.count, tasks: taskItems.count,
                groups: groups
            )
        }
    }

    private func filtered(_ items: [TreeItem], terms: [String], index: TreeIndex, firstTabID: UUID?) -> [TreeItem] {
        guard !terms.isEmpty else { return items }
        return items.filter { item in
            var searchable = item.title
            if case .session(let record, _) = item {
                let tab = (record.tabID ?? firstTabID).flatMap { index.tabsByID[$0] }
                let agent = record.isTerminal ? model.state.settings.terminalProfile(for: record).name
                    : model.agent(for: record).displayName
                searchable += " " + [record.name, index.projectsByID[record.projectID]?.name, tab?.title, agent]
                    .compactMap { $0 }.joined(separator: " ")
            }
            return terms.allSatisfy { searchable.localizedCaseInsensitiveContains($0) }
        }
    }

    private func isCollapsed(_ group: TreeGroup) -> Bool {
        !isLiveGroup(group) && model.collapsedGroupKeys.contains(group.key) && !searching
    }

    private func isLiveGroup(_ group: TreeGroup) -> Bool {
        group.key.hasSuffix("/sessions")
    }

    private func shownItems(_ group: TreeGroup) -> [TreeItem] {
        if isCollapsed(group) { return [] }
        let all = isLiveGroup(group) || showingAll.contains(group.key) || searching
        return all ? group.items : Array(group.items.prefix(Self.visibleRows))
    }

    private func visibleKeys(_ sections: [ProjectSection]) -> [SidebarItem] {
        var keys: [SidebarItem] = []
        for section in sections where !section.isCollapsed {
            for group in section.groups { keys += shownItems(group).map(\.key) }
        }
        return keys
    }

    private var selectedProjectID: UUID? {
        switch selection {
        case nil:
            return model.currentProject?.id
        case .session(let id):
            guard !searching, let projectID = model.record(id)?.projectID,
                  model.collapsedProjectIDs.contains(projectID) else { return nil }
            return projectID
        default:
            return nil
        }
    }

    var body: some View {
        let searchTerms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let index = buildIndex(searchActive: !searchTerms.isEmpty)
        let sections = sections(index: index, searchTerms: searchTerms)
            .filter { searchTerms.isEmpty || !$0.isEmpty }
        let currentProjectID = selectedProjectID
        SidebarContent(listFocus: $focused) {
            sessionSearch(sections: sections)
        } rows: {
            ForEach(sections) { section in
                let project = section.project
                SidebarProjectRow(project: project, selected: currentProjectID == project.id,
                                  mode: .workspace(collapsed: section.isCollapsed), sessions: section.sessions)
                    .accessibilityValue("\(section.sessions) sessions, \(section.archives) archives, \(section.tasks) tasks")
                if !section.isCollapsed {
                    if section.isEmpty {
                        Text(searching ? "Nothing matches" : "No sessions or tasks")
                            .foregroundStyle(.tertiary)
                            .padding(.leading, Self.levelIndent + 10)
                            .frame(height: 26)
                    }
                    ForEach(section.groups, id: \.key) { group($0, activeByTask: index.activeByTask) }
                }
            }
            if sections.isEmpty && searching {
                Text("No matching sessions or tasks").foregroundStyle(.secondary).padding(12)
            } else if model.state.projects.isEmpty {
                EmptyProjects()
            }
        }
        .onKeyPress(.downArrow) { focused ? move(1, in: visibleKeys(sections)) : .ignored }
        .onKeyPress(.upArrow) { focused ? move(-1, in: visibleKeys(sections)) : .ignored }
        .onKeyPress(.return) {
            guard focused, let selection else { return .ignored }
            open(selection)
            return .handled
        }
        .modifier(FolderDropModifier())
        .onChange(of: model.focusedSessionID, initial: true) { _, id in
            selection = id.map(SidebarItem.session)
        }
    }

    private func sessionSearch(sections: [ProjectSection]) -> some View {
        SidebarSearchField(placeholder: "Find session", text: $search, focus: searchFocused,
                           shortcut: AppShortcuts.findSession.display) {
            searchFocused.wrappedValue = false
            if let id = model.focusedSessionID { model.focus(id) }
        }
        .onSubmit {
            let keys = visibleKeys(sections)
            if let key = keys.first(where: { if case .session = $0 { true } else { false } }) ?? keys.first {
                search = ""
                searchFocused.wrappedValue = false
                open(key)
            }
        }
        .onKeyPress(.downArrow) {
            guard let key = visibleKeys(sections).first else { return .ignored }
            focused = true
            select(key, byMouse: false)
            return .handled
        }
    }

    @ViewBuilder private func group(_ group: TreeGroup, activeByTask: [String: SessionRecord]) -> some View {
        if !group.items.isEmpty {
            let collapsedNow = isCollapsed(group)
            let live = isLiveGroup(group)
            let inset = Self.levelIndent * (live ? 1 : 2)
            if !live {
                GroupHeader(title: group.title, count: group.items.count, collapsed: collapsedNow,
                            leading: Self.levelIndent + 12,
                            toggle: { model.toggleGroupCollapsed(group.key) })
            }
            if !collapsedNow {
                ForEach(shownItems(group)) { item in
                    TreeItemRow(item: item, selected: selection == item.key,
                                activeByTask: activeByTask,
                                select: { select(item.key, byMouse: true) }, open: { open(item.key) })
                        .padding(.leading, inset)
                }
                if !live && group.items.count > Self.visibleRows && !searching {
                    let all = showingAll.contains(group.key)
                    Button(all ? "Show less" : "Show more…") {
                        if all { showingAll.remove(group.key) } else { showingAll.insert(group.key) }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.leading, inset + 34)
                    .frame(height: 26)
                }
            }
        }
    }

    private func move(_ delta: Int, in keys: [SidebarItem]) -> KeyPress.Result {
        guard !keys.isEmpty else { return .ignored }
        let index = selection.flatMap { keys.firstIndex(of: $0) }.map { $0 + delta } ?? (delta > 0 ? 0 : keys.count - 1)
        select(keys[min(max(index, 0), keys.count - 1)], byMouse: false)
        return .handled
    }

    private func select(_ key: SidebarItem, byMouse: Bool) {
        selection = key
        switch key {
        case .session(let id):
            model.focus(id, takeKeyboard: byMouse)
        case .task(let id):
            model.selectedTaskID = id
            focused = true
        case .archive:
            focused = true
        }
    }

    private func open(_ key: SidebarItem) {
        switch key {
        case .session(let id): model.focus(id)
        case .task(let id): model.openTask(id)
        case .archive(let id): model.openNoTask(id)
        }
    }
}

enum TreeItem: Identifiable {
    case session(SessionRecord, ArtelTask?)
    case task(ArtelTask)
    case archive(ArtelTask)

    var key: SidebarItem {
        switch self {
        case .session(let r, _): .session(r.id)
        case .task(let t): .task(t.id)
        case .archive(let t): .archive(t.id)
        }
    }

    var id: SidebarItem { key }

    var title: String {
        switch self {
        case .session(let r, let task): task.map { "\($0.taskID) \($0.title)" } ?? r.name
        case .task(let t): "\(t.taskID) \(t.title)"
        case .archive(let t): t.title
        }
    }
}

private struct GroupHeader: View {
    let title: String
    let count: Int
    let collapsed: Bool
    var leading: CGFloat = 12
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .frame(width: 12)
                Text(title)
                Text("\(count)").monospacedDigit()
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, leading)
            .padding(.top, 6)
            .frame(height: 24, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(collapsed ? "Show \(title.lowercased())" : "Hide \(title.lowercased())")
        .accessibilityLabel("\(title), \(count)")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
    }
}

private struct EmptyProjects: View {
    @Environment(AppModel.self) private var model
    var showAddButton = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No Projects").font(.headline)
            Text("Add a project folder or drag one here from Finder.").font(.callout).foregroundStyle(.secondary)
            if showAddButton {
                Button("Add Project…") { ProjectPicker.present(model) }
            }
        }
        .padding(12)
    }
}

private struct SidebarProjectRow: View {
    enum Mode: Equatable {
        case workspace(collapsed: Bool)
        case projects
        case tasks
    }

    @Environment(AppModel.self) private var model
    let project: Project
    let selected: Bool
    let mode: Mode
    var tasks = 0
    var sessions = 0

    var body: some View {
        SidebarRow(selected: selected) { hovering in
            Button(action: select) {
                HStack(spacing: 6) {
                    folderIcon(hovering: hovering)
                    Text(project.name).lineLimit(1)
                    Spacer(minLength: 4)
                    if mode == .projects {
                        if model.artelDirty.contains(project.id) {
                            Image(systemName: "arrow.up.doc").foregroundStyle(.orange)
                                .help("There are uncommitted changes in .artel/")
                        }
                        summary
                    }
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel(accessibilityTitle)
            if mode != .projects {
                if model.artelDirty.contains(project.id) {
                    Button { model.requestCommit(projectID: project.id) } label: {
                        Label("Commit .artel", systemImage: "arrow.up.doc").foregroundStyle(.orange)
                    }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("Uncommitted changes in .artel/. Commit them (⌥⌘S)")
                }
                ZStack(alignment: .trailing) {
                    summary.opacity(hovering ? 0 : 1)
                    newItemButton
                        .buttonStyle(IconButtonStyle(size: 22))
                        .opacity(hovering ? 1 : 0)
                        .allowsHitTesting(hovering)
                }
            }
        }
        .help(mode == .tasks ? "\(project.path) · Click to filter board (⌘-click to multi-select)" : project.path)
        .contextMenu {
            if case .workspace(let collapsed) = mode {
                Button(collapsed ? "Expand" : "Collapse") { model.toggleProjectCollapsed(project.id) }
                Divider()
            }
            ProjectMenu(project: project)
        }
    }

    private func folderIcon(hovering: Bool) -> some View {
        let filled: Bool
        let showChevron: Bool
        switch mode {
        case .workspace(let collapsed):
            filled = collapsed
            showChevron = hovering
        case .projects, .tasks:
            filled = selected
            showChevron = false
        }
        return Image(systemName: showChevron ? (filled ? "chevron.right" : "chevron.down")
                                             : (filled ? "folder.fill" : "folder"))
            .font(.system(size: showChevron ? 10 : 13))
            .foregroundStyle(.secondary)
            .frame(width: 16, height: 24)
    }

    @ViewBuilder private var newItemButton: some View {
        switch mode {
        case .workspace:
            Button { model.newSessionRequest = NewSessionRequest(projectID: project.id) } label: {
                Label("New Session", systemImage: "plus")
            }
            .disabled(!model.isReady)
            .help("New session in \(project.name)")
        case .tasks:
            Button { model.requestNewTask(projectID: project.id) } label: {
                Label("New Task", systemImage: "plus")
            }
            .help("New task in \(project.name)")
        case .projects:
            EmptyView()
        }
    }

    private var accessibilityTitle: String {
        switch mode {
        case .workspace(let collapsed): "\(collapsed ? "Expand" : "Collapse") \(project.name)"
        case .projects: "\(project.name), open tasks: \(tasks), sessions: \(sessions)"
        case .tasks: "\(project.name), open tasks: \(tasks)"
        }
    }

    private func select() {
        switch mode {
        case .workspace:
            model.selectCurrentProject(project.id)
            model.toggleProjectCollapsed(project.id)
        case .projects:
            model.selectCurrentProject(project.id)
        case .tasks:
            if NSEvent.modifierFlags.contains(.command) {
                model.taskFilter.projects.formSymmetricDifference([project.id])
            } else if model.taskFilter.projects == [project.id] {
                model.taskFilter.projects.removeAll()
            } else {
                model.taskFilter.projects = [project.id]
            }
        }
    }

    private var summary: some View {
        var parts: [String] = []
        if tasks > 0 { parts.append("\(tasks) \(tasks == 1 ? "task" : "tasks")") }
        if sessions > 0 { parts.append("\(sessions) \(sessions == 1 ? "session" : "sessions")") }
        return Text(parts.joined(separator: " · ")).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
    }
}

struct ProjectMenu: View {
    @Environment(AppModel.self) private var model
    let project: Project

    var body: some View {
        Button("New Task…") { model.requestNewTask(projectID: project.id) }
        Button("New Session…") { model.newSessionRequest = NewSessionRequest(projectID: project.id) }
        Button("New Terminal") { model.startTerminal(project: project) }
        if model.isGitRepository(project) && project.storeArtelInGit {
            Button("Commit Tasks (.artel)…") { model.requestCommit(projectID: project.id) }
        }
        Button("Project Settings…") { model.projectSettingsID = project.id }
        Button("Documentation…") { model.openProjectDocs(project.id, path: nil) }
        Button("Open in Code Editor") { model.openInEditor(projectID: project.id, root: project.url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
        Divider()
        Button("Remove Project from Adel", role: .destructive) { model.removeProject(project) }
    }
}

private struct TreeItemRow: View {
    @Environment(AppModel.self) private var model
    let item: TreeItem
    let selected: Bool
    let activeByTask: [String: SessionRecord]
    let select: () -> Void
    let open: () -> Void

    var body: some View {
        SidebarRow(selected: selected) { hovering in
            icon.frame(width: 18)
            title
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? .primary : Color.primary.opacity(0.78))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            if hovering {
                Menu { SidebarItemMenu(item: item.key) } label: {
                    Label("More", systemImage: "ellipsis").rotationEffect(.degrees(90))
                }
                .menuStyle(.button)
                .buttonStyle(IconButtonStyle(size: 20))
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                badges
                if let date {
                    CompactSince(date: date).font(.caption).foregroundStyle(ArtelTheme.muted).monospacedDigit()
                }
            }
        }
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
        .contextMenu { SidebarItemMenu(item: item.key) }
        .modifier(TaskDragModifier(task: draggableTask))
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Open", open)
    }

    private var title: Text {
        switch item {
        case .session(_, let t?):
            Text(t.title)
        case .task(let t):
            Text("\(Text(t.taskID).foregroundStyle(.secondary)) \(t.title)")
        case .session(let r, nil):
            Text(r.name)
        case .archive(let t):
            Text(t.title).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var badges: some View {
        if case .task(let task) = item {
            if task.worktree != nil {
                Image(systemName: "arrow.triangle.branch").font(.caption).foregroundStyle(.secondary)
                    .help("Own branch: \(task.branch ?? "")")
                    .accessibilityHidden(true)
            }
            if let session = activeByTask[task.id] {
                let activity = model.status(session.id).activity
                Image(systemName: activity.symbol).foregroundStyle(activity.color)
                    .help("Session: \(activity.title)")
            } else if model.launchingTasks.contains(task.id) {
                ProgressView().controlSize(.mini)
            }
        }
    }

    private var draggableTask: ArtelTask? {
        if case .task(let t) = item { return t }
        return nil
    }

    @ViewBuilder private var icon: some View {
        switch item {
        case .session(let r, _) where r.isTerminal:
            Image(systemName: "terminal").foregroundStyle(.secondary)
        case .session(let r, _):
            let activity = model.status(r.id).activity
            Image(systemName: activity.workspaceSymbol)
                .font(.system(size: 12))
                .foregroundStyle(model.status(r.id).attentionColor)
        case .task(let t):
            StatusDot(status: t.status)
        case .archive:
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.tertiary)
        }
    }

    private var date: Date? {
        switch item {
        case .session(let r, _): model.status(r.id).since
        case .task(let t), .archive(let t): t.updated
        }
    }

    private func launchBlocker(for task: ArtelTask) -> String? {
        if task.status.isClosed { return "The task is closed" }
        if model.launchingTasks.contains(task.id) { return "The task is launching" }
        if let s = activeByTask[task.id] {
            let activity = model.status(s.id).activity
            if activity == .working || activity == .starting {
                return "The task is already running in session “\(s.name)”"
            }
        }
        return nil
    }

    private var help: String {
        switch item {
        case .session(let r, _): "\(r.name) · \(model.status(r.id).activity.title). Click to go to the terminal"
        case .task(let t):
            launchBlocker(for: t).map { "\($0). Double-click or press ⏎ to open" }
                ?? "Double-click or press ⏎ to open. Drag to the workspace to launch"
        case .archive: "Archived session. Double-click or press ⏎ to see its overview and files"
        }
    }
}

private struct TaskDragModifier: ViewModifier {
    let task: ArtelTask?

    func body(content: Content) -> some View {
        if let task { content.taskDragSource(task) } else { content }
    }
}

struct CompactSince: View {
    let date: Date

    var body: some View {
        Text(Self.format(RelativeClock.shared.now.timeIntervalSince(date)))
    }

    static func format(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h" }
        return "\(s / 86400)d"
    }
}

private extension AppModel {
    var openTaskCountsByProject: [UUID: Int] {
        tasks.reduce(into: [UUID: Int]()) { counts, task in
            if !task.status.isClosed { counts[task.projectID, default: 0] += 1 }
        }
    }
}

struct TasksSidebar: View {
    @Environment(AppModel.self) private var model
    @State private var showingAllArchives = false

    private static let archivePreviewLimit = 6

    var body: some View {
        let projects = model.state.projects
        let projectsByID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let taskByKey = Dictionary(model.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let openByProject = model.openTaskCountsByProject
        let waiting = model.attentionSessions
        let liveNoTaskIDs = model.liveNoTaskSessionIDs
        let filter = model.taskFilter
        let query = filter.search.trimmingCharacters(in: .whitespaces)
        let looseSessions = model.state.sessions.filter { session in
            !session.isTerminal
                && session.taskID == nil
                && (filter.projects.isEmpty || filter.projects.contains(session.projectID))
                && (query.isEmpty || session.name.localizedCaseInsensitiveContains(query))
        }.sorted { $0.createdAt > $1.createdAt }
        let archives = model.noTasks.filter { archive in
            projectsByID[archive.projectID] != nil
                && (filter.projects.isEmpty || filter.projects.contains(archive.projectID))
                && !archive.sessions.contains(where: { liveNoTaskIDs.contains($0) })
                && (query.isEmpty
                    || archive.title.localizedCaseInsensitiveContains(query)
                    || archive.body.localizedCaseInsensitiveContains(query))
        }.sorted { $0.updated > $1.updated }

        if !waiting.isEmpty {
            SidebarSectionHeader(title: "Waiting for You", count: waiting.count)
            ForEach(waiting) { record in
                let task = record.taskID.flatMap { taskByKey["\(record.projectID.uuidString)/\($0)"] }
                TasksSidebarSessionRow(
                    record: record,
                    task: task,
                    project: projectsByID[record.projectID]
                )
            }
        }

        if !projects.isEmpty {
            SidebarSectionHeader(title: "Projects", count: projects.count)
            AllProjectsFilterRow(
                selected: filter.projects.isEmpty,
                openCount: projects.reduce(0) { $0 + openByProject[$1.id, default: 0] },
                select: { model.taskFilter.projects.removeAll() }
            )
            ForEach(projects) { project in
                SidebarProjectRow(project: project, selected: filter.projects.contains(project.id),
                                  mode: .tasks, tasks: openByProject[project.id, default: 0])
            }
        } else {
            EmptyProjects().buttonStyle(WindowButtonStyle())
        }

        if !looseSessions.isEmpty {
            SidebarSectionHeader(title: "Unassigned Sessions", count: looseSessions.count)
            ForEach(looseSessions) { record in
                TasksSidebarSessionRow(
                    record: record,
                    task: nil,
                    project: projectsByID[record.projectID]
                )
            }
        }

        if !archives.isEmpty {
            let collapsed = model.collapsedGroupKeys.contains("tasks:archives") && query.isEmpty
            GroupHeader(
                title: "Archived Sessions",
                count: archives.count,
                collapsed: collapsed,
                leading: 8,
                toggle: { model.toggleGroupCollapsed("tasks:archives") }
            )
            .padding(.top, 6)
            if !collapsed {
                let shown = showingAllArchives || !query.isEmpty
                    ? archives
                    : Array(archives.prefix(Self.archivePreviewLimit))
                ForEach(shown) { archive in
                    TasksSidebarArchiveRow(
                        archive: archive,
                        project: projectsByID[archive.projectID]
                    )
                }
                if archives.count > Self.archivePreviewLimit && query.isEmpty {
                    Button(showingAllArchives ? "Show less" : "Show all \(archives.count)…") {
                        showingAllArchives.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 30)
                    .frame(height: 24)
                }
            }
        }
    }
}

private struct AllProjectsFilterRow: View {
    let selected: Bool
    let openCount: Int
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            SidebarRow(selected: selected) { _ in
                Image(systemName: "tray.2")
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? ArtelTheme.accent : .secondary)
                    .frame(width: 18)
                Text("All Projects").lineLimit(1)
                Spacer(minLength: 6)
                if openCount > 0 {
                    Text("\(openCount)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TasksSidebarSessionRow: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    let task: ArtelTask?
    let project: Project?

    var body: some View {
        let snap = model.sessionActivitySnapshot(record.id)
        let title = task.map { "\($0.taskID) \($0.title)" } ?? record.name
        Button { model.focus(record.id) } label: {
            SidebarRow(selected: false) { _ in
                Image(systemName: snap.activity.workspaceSymbol)
                    .font(.system(size: 12))
                    .foregroundStyle(snap.activity.color)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1).truncationMode(.tail)
                    if let project {
                        Text(project.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.vertical, 5)
                Spacer(minLength: 4)
                CompactSince(date: snap.since).font(.caption).foregroundStyle(ArtelTheme.muted).monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .help("\(title) · \(snap.activity.title). Click to open in Workspace")
        .contextMenu { SessionMenu(record: record) }
    }
}

private struct TasksSidebarArchiveRow: View {
    @Environment(AppModel.self) private var model
    let archive: ArtelTask
    let project: Project?

    var body: some View {
        Button { model.openNoTask(archive.id) } label: {
            SidebarRow(selected: false) { _ in
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(archive.title).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    if let project {
                        Text(project.name).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                .padding(.vertical, 5)
                Spacer(minLength: 4)
                CompactSince(date: archive.updated).font(.caption).foregroundStyle(ArtelTheme.muted).monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .help("Archived session · Click to view summary and logs, or add to board")
        .contextMenu { SidebarItemMenu(item: .archive(archive.id)) }
    }
}

struct ProjectsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let open = model.openTaskCountsByProject
        let sessions = model.state.sessions.reduce(into: [UUID: Int]()) { counts, session in
            counts[session.projectID, default: 0] += 1
        }
        ForEach(model.state.projects) { project in
            SidebarProjectRow(project: project, selected: model.docsProjectID == project.id,
                              mode: .projects, tasks: open[project.id, default: 0],
                              sessions: sessions[project.id, default: 0])
        }
        if model.state.projects.isEmpty {
            EmptyProjects(showAddButton: false)
        }
    }
}
