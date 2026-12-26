import ArtelCore
import AppKit
import SwiftUI

struct ProjectTree: View {
    enum Mode { case agentSessions, tasks }

    static let showTasksKey = "agentSessions.showTasks"
    static let showArchivesKey = "agentSessions.showArchives"
    static let collapsedKey = "sidebar.collapsedProjects"
    static let collapsedGroupsKey = "agentSessions.collapsedGroups"
    static let visibleRows = 5

    @Environment(AppModel.self) private var model
    var mode: Mode
    var searchFocused: FocusState<Bool>.Binding?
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
        let counts: [Int]
        let sessionCount: Int
        let summaryText: String
        let groups: [TreeGroup]
        var id: UUID { project.id }
        var isEmpty: Bool { counts.allSatisfy { $0 == 0 } }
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

    private var searching: Bool {
        switch mode {
        case .agentSessions: !search.trimmingCharacters(in: .whitespaces).isEmpty
        case .tasks: !model.taskFilter.isDefault
        }
    }

    private func groupKey(_ project: Project, _ name: String) -> String {
        mode == .tasks ? "tasks:\(project.id)/\(name)" : "\(project.id)/\(name)"
    }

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
        if mode == .tasks || showArchives {
            let filter = mode == .tasks ? model.sidebarFilter : nil
            let query = filter?.search.trimmingCharacters(in: .whitespaces) ?? ""
            for archive in model.noTasks {
                if let filter, !filter.projects.isEmpty && !filter.projects.contains(archive.projectID) { continue }
                if archive.sessions.contains(where: { index.liveNoTaskIDs.contains($0) }) { continue }
                if !query.isEmpty,
                   !archive.title.localizedCaseInsensitiveContains(query),
                   !archive.body.localizedCaseInsensitiveContains(query) {
                    continue
                }
                index.noTasksByProject[archive.projectID, default: []].append(archive)
            }
        }
        if searchActive && mode == .agentSessions {
            for tab in model.state.tabs { index.tabsByID[tab.id] = tab }
            for project in model.state.projects { index.projectsByID[project.id] = project }
        }
        return index
    }

    private func topGroup(index: TreeIndex) -> TreeGroup? {
        guard mode == .tasks else { return nil }
        let waiting = model.attentionSessions.map { record in
            let task = record.taskID.flatMap { index.taskByKey["\(record.projectID.uuidString)/\($0)"] }
            return TreeItem.session(record, task)
        }
        return TreeGroup(key: "tasks:waiting", title: "Waiting for You", items: waiting)
    }

    private func sections(index: TreeIndex, searchTerms: [String]) -> [ProjectSection] {
        let collapsedProjects = model.collapsedProjectIDs
        switch mode {
        case .agentSessions:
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
                        counts: [projectSessions.count, projectArchives.count, openTaskCount],
                        sessionCount: projectSessions.count,
                        summaryText: "",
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
                    TreeGroup(key: groupKey(project, "sessions"), title: "Sessions", items: sessionItems),
                    TreeGroup(key: groupKey(project, "archives"), title: "Archived", items: archiveItems),
                    TreeGroup(key: groupKey(project, "tasks"), title: "Tasks", items: taskItems),
                ]
                return ProjectSection(
                    project: project,
                    isCollapsed: false,
                    counts: [sessionItems.count, archiveItems.count, taskItems.count],
                    sessionCount: sessionItems.count,
                    summaryText: "",
                    groups: groups
                )
            }
        case .tasks:
            let filter = model.sidebarFilter
            let only = filter.projects
            return model.state.projects.filter { only.isEmpty || only.contains($0.id) }.map { project in
                let isCollapsed = collapsedProjects.contains(project.id)
                let matchingTasks = (index.tasksByProject[project.id] ?? []).filter { filter.matches($0) }
                let looseSessions = (index.sessionsByProject[project.id] ?? []).filter { $0.taskID == nil && !$0.isTerminal }
                let archives = index.noTasksByProject[project.id] ?? []

                if isCollapsed {
                    return ProjectSection(
                        project: project,
                        isCollapsed: true,
                        counts: [matchingTasks.count, looseSessions.count + archives.count],
                        sessionCount: looseSessions.count,
                        summaryText: Self.collapsedSummary(tasks: matchingTasks.count, sessions: looseSessions.count),
                        groups: []
                    )
                }

                let tasks = matchingTasks.sorted { a, b in
                    if a.status.sortRank != b.status.sortRank { return a.status.sortRank < b.status.sortRank }
                    return a.updated > b.updated
                }.map(TreeItem.task)
                let loose = looseSessions
                    .sorted { model.sessionActivitySnapshot($0.id).since > model.sessionActivitySnapshot($1.id).since }
                    .map { TreeItem.session($0, nil) }
                let archiveItems = archives.map(TreeItem.archive)
                let groups = [
                    TreeGroup(key: groupKey(project, "tasks"), title: "Tasks", items: tasks),
                    TreeGroup(key: groupKey(project, "sessions"), title: "Sessions", items: loose + archiveItems),
                ]
                return ProjectSection(
                    project: project,
                    isCollapsed: false,
                    counts: [tasks.count, loose.count + archiveItems.count],
                    sessionCount: loose.count,
                    summaryText: "",
                    groups: groups
                )
            }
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
        mode == .agentSessions && group.key.hasSuffix("/sessions")
    }

    private func shownItems(_ group: TreeGroup) -> [TreeItem] {
        if isCollapsed(group) { return [] }
        let all = isLiveGroup(group) || showingAll.contains(group.key) || searching
        return all ? group.items : Array(group.items.prefix(Self.visibleRows))
    }

    private func visibleKeys(top: TreeGroup?, sections: [ProjectSection]) -> [SidebarItem] {
        var keys = top.map(shownItems)?.map(\.key) ?? []
        for section in sections where !section.isCollapsed {
            for group in section.groups { keys += shownItems(group).map(\.key) }
        }
        return keys
    }

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let searchTerms = mode == .agentSessions && !query.isEmpty
            ? query.split(whereSeparator: \.isWhitespace).map(String.init)
            : []
        let index = buildIndex(searchActive: !searchTerms.isEmpty)
        let top = topGroup(index: index)
        let sections = sections(index: index, searchTerms: searchTerms)
            .filter { mode != .agentSessions || searchTerms.isEmpty || !$0.isEmpty }
        let currentProjectID = mode == .tasks ? model.currentProject?.id : nil
        if let searchFocused {
            sessionSearch(searchFocused, sections: sections)
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if let top, !top.items.isEmpty {
                    group(top, indent: 0, activeByTask: index.activeByTask)
                }
                ForEach(sections) { section in
                    let project = section.project
                    let isCollapsed = section.isCollapsed
                    ProjectTreeRow(project: project, collapsed: isCollapsed,
                                   summary: section.summaryText,
                                   sessionCount: mode == .agentSessions ? section.sessionCount : nil,
                                   current: currentProjectID == project.id,
                                   toggle: { model.toggleProjectCollapsed(project.id) })
                        .padding(.top, mode == .agentSessions ? 12 : 0)
                        .accessibilityValue(section.counts.map(String.init).joined(separator: ", "))
                    if !isCollapsed {
                        if section.isEmpty {
                            Text(emptyText)
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 30)
                                .frame(height: 26)
                        }
                        ForEach(section.groups, id: \.key) { group($0, indent: 1, activeByTask: index.activeByTask) }
                    }
                }
                if sections.isEmpty && mode == .agentSessions && searching {
                    Text("No matching sessions or tasks").foregroundStyle(.secondary).padding(12)
                } else if model.state.projects.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No Projects").font(.headline)
                        Text("Add a project folder or drag one here from Finder.").font(.callout).foregroundStyle(.secondary)
                        Button("Add Project…") { ProjectPicker.present(model) }
                    }
                    .padding(12)
                }
            }
            .padding(.horizontal, mode == .agentSessions ? 12 : 8)
            .padding(.bottom, 8)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1, in: visibleKeys(top: top, sections: sections)) }
        .onKeyPress(.upArrow) { move(-1, in: visibleKeys(top: top, sections: sections)) }
        .onKeyPress(.return) {
            guard let selection else { return .ignored }
            open(selection)
            return .handled
        }
        .modifier(FolderDropModifier())
        .onAppear {
            if mode == .agentSessions, let id = model.focusedSessionID { selection = .session(id) }
            if mode == .tasks, let id = model.selectedTaskID { selection = .task(id) }
        }
        .onChange(of: model.selectedTaskID) { _, id in
            if mode == .tasks, let id, selection != .task(id) { selection = .task(id) }
        }
        .onChange(of: model.focusedSessionID) { _, id in
            guard let id else {
                if mode == .agentSessions { selection = nil }
                return
            }
            guard selection != .session(id) else { return }
            if mode == .tasks, let record = model.record(id), let task = model.task(for: record),
               !model.attentionSessions.contains(where: { $0.id == id }) {
                selection = .task(task.id)
            } else {
                selection = .session(id)
            }
        }
    }

    private func sessionSearch(_ focus: FocusState<Bool>.Binding, sections: [ProjectSection]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find session", text: $search)
                .textFieldStyle(.plain)
                .focused(focus)
                .onSubmit {
                    let keys = visibleKeys(top: nil, sections: sections)
                    if let key = keys.first(where: { if case .session = $0 { true } else { false } }) ?? keys.first {
                        search = ""
                        focus.wrappedValue = false
                        open(key)
                    }
                }
                .onKeyPress(.downArrow) {
                    guard let key = visibleKeys(top: nil, sections: sections).first else { return .ignored }
                    focused = true
                    select(key, byMouse: false)
                    return .handled
                }
                .onExitCommand {
                    search = ""
                    focus.wrappedValue = false
                    if let id = model.focusedSessionID { model.focus(id) }
                }
            if search.isEmpty {
                Text(AppShortcuts.findSession.display).font(.caption).foregroundStyle(ArtelTheme.muted)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(ArtelTheme.hairlineStrong))
            } else {
                Button { search = "" } label: { Label("Clear Search", systemImage: "xmark.circle.fill") }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 7).fill(focus.wrappedValue ? ArtelTheme.selection : ArtelTheme.hover))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(focus.wrappedValue ? ArtelTheme.accent : .clear))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var emptyText: String {
        switch mode {
        case .agentSessions: searching ? "Nothing matches" : "No sessions or tasks"
        case .tasks: searching ? "No tasks match the filters" : "No tasks"
        }
    }

    private static func collapsedSummary(tasks: Int, sessions: Int) -> String {
        var parts: [String] = []
        if tasks > 0 { parts.append("\(tasks) \(tasks == 1 ? "task" : "tasks")") }
        if sessions > 0 { parts.append("\(sessions) \(sessions == 1 ? "session" : "sessions")") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func group(_ group: TreeGroup, indent: Int, activeByTask: [String: SessionRecord]) -> some View {
        if !group.items.isEmpty {
            let collapsedNow = isCollapsed(group)
            let live = isLiveGroup(group)
            if !live {
                GroupHeader(title: group.title, count: group.items.count, collapsed: collapsedNow,
                            leading: mode == .agentSessions || indent == 0 ? 0 : 12,
                            toggle: { model.toggleGroupCollapsed(group.key) })
            }
            if !collapsedNow {
                ForEach(shownItems(group)) { item in
                    TreeItemRow(item: item, selected: selection == item.key,
                                leading: mode == .agentSessions ? 10 : (indent == 0 ? 28 : 40), compactSidebar: mode == .agentSessions,
                                activeByTask: activeByTask,
                                select: { select(item.key, byMouse: true) }, open: { open(item.key) })
                }
                if !live && group.items.count > Self.visibleRows && !searching {
                    let all = showingAll.contains(group.key)
                    Button(all ? "Show less" : "Show more…") {
                        if all { showingAll.remove(group.key) } else { showingAll.insert(group.key) }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.leading, indent == 0 ? 52 : 64)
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

struct ProjectFolderIcon: View {
    let project: Project
    var filled = true

    var body: some View {
        Group {
            if let icon = project.icon {
                Text(icon).font(.system(size: 14))
            } else {
                Image(systemName: filled ? "folder.fill" : "folder")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(ProjectPalette.color(project.colorIndex))
            }
        }
        .frame(width: 18)
    }
}

private struct ProjectTreeRow: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let collapsed: Bool
    let summary: String
    let sessionCount: Int?
    let current: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            if sessionCount != nil {
                Button {
                    model.selectCurrentProject(project.id)
                    toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: !hovering ? (collapsed ? "folder.fill" : "folder")
                              : (collapsed ? "chevron.right" : "chevron.down"))
                            .font(.system(size: !hovering ? 13 : 10))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 24)
                        Text(project.name).lineLimit(1).fontWeight(.semibold)
                        Spacer(minLength: 4)
                    }
                    .padding(.leading, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed ? "Expand" : "Collapse")
                trailingActions
            } else {
                Button(action: toggle) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed ? "Expand" : "Collapse")
                HStack(spacing: 6) {
                    ProjectFolderIcon(project: project, filled: !collapsed)
                    Text(project.name).lineLimit(1)
                    if collapsed && !summary.isEmpty {
                        Text(summary).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { model.selectCurrentProject(project.id) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { toggle() })
                trailingActions
            }
        }
        .padding(.leading, sessionCount == nil ? 6 : 0)
        .padding(.trailing, sessionCount == nil ? 6 : 9)
        .frame(height: sessionCount == nil ? 30 : 34)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(current && sessionCount == nil ? Islands.selection : hovering ? Islands.hover : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(project.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: collapsed ? "Expand" : "Collapse", toggle)
        .contextMenu {
            Button(collapsed ? "Expand" : "Collapse", action: toggle)
            Divider()
            ProjectMenu(project: project)
        }
    }

    @ViewBuilder private var trailingActions: some View {
        if model.artelDirty.contains(project.id) {
            Button { model.requestCommit(projectID: project.id) } label: {
                Label("Commit .artel", systemImage: "arrow.up.doc").foregroundStyle(.orange)
            }
            .buttonStyle(IconButtonStyle(size: 22))
            .help("There are uncommitted changes in .artel/. Commit them (⌥⌘S)")
        }
        Button { model.newSessionRequest = NewSessionRequest(projectID: project.id) } label: {
            Label("New Session", systemImage: "plus")
        }
        .buttonStyle(IconButtonStyle(size: 22))
        .help("New session in \(project.name)")
        .opacity(hovering ? 1 : 0)
        .overlay {
            if !hovering, let sessionCount {
                Text(String(sessionCount)).font(.caption.monospacedDigit()).foregroundStyle(ArtelTheme.muted)
                    .allowsHitTesting(false)
            }
        }
        .disabled(!model.isReady)
    }
}

struct ProjectMenu: View {
    @Environment(AppModel.self) private var model
    let project: Project

    var body: some View {
        Button("New Session…") { model.newSessionRequest = NewSessionRequest(projectID: project.id) }
        Button("New Terminal") { model.startTerminal(project: project) }
        Button("Commit Tasks (.artel)…") { model.requestCommit(projectID: project.id) }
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
    var leading: CGFloat = 40
    var compactSidebar = false
    let activeByTask: [String: SessionRecord]
    let select: () -> Void
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 16)
            title
                .fontWeight(compactSidebar && selected ? .semibold : .regular)
                .foregroundStyle(compactSidebar && !selected ? Color.primary.opacity(0.78) : .primary)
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
        .padding(.leading, leading)
        .padding(.trailing, compactSidebar ? 10 : 6)
        .frame(height: compactSidebar ? 33 : 28)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? Islands.selection : hovering ? Islands.hover : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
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
        case .session(_, let t?) where compactSidebar:
            Text(t.title)
        case .task(let t), .session(_, let t?):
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

struct ProjectsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(model.state.projects) { project in
                    ProjectListRow(project: project, selected: model.docsProjectID == project.id)
                }
                if model.state.projects.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No Projects").font(.headline)
                        Text("Add a project folder or drag one here from Finder.").font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(12)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .modifier(FolderDropModifier())
    }
}

private struct ProjectListRow: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        let open = model.tasks.filter { $0.projectID == project.id && !$0.status.isClosed }.count
        let sessions = model.sessions(of: project).count
        HStack(spacing: 6) {
            ProjectFolderIcon(project: project, filled: selected)
            Text(project.name).lineLimit(1)
            Spacer(minLength: 6)
            if model.artelDirty.contains(project.id) {
                Image(systemName: "arrow.up.doc").foregroundStyle(.orange)
                    .help("There are uncommitted changes in .artel/")
            }
            Text(summary(tasks: open, sessions: sessions))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? Islands.selection : hovering ? Islands.hover : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.selectCurrentProject(project.id) }
        .help(project.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel("\(project.name), open tasks: \(open), sessions: \(sessions)")
        .contextMenu { ProjectMenu(project: project) }
    }

    private func summary(tasks: Int, sessions: Int) -> String {
        var parts: [String] = []
        if tasks > 0 { parts.append("\(tasks) \(tasks == 1 ? "task" : "tasks")") }
        if sessions > 0 { parts.append("\(sessions) \(sessions == 1 ? "session" : "sessions")") }
        return parts.joined(separator: " · ")
    }
}
