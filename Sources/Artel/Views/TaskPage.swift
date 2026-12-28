import ArtelCore
import AppKit
import SwiftUI

enum TaskPageMetrics {
    static let gutter = WindowMetrics.documentInset

    static func shortDateTime(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
            : date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }

    static func shortDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today, \(date.formatted(date: .omitted, time: .shortened))" }
        if calendar.isDateInYesterday(date) { return "Yesterday, \(date.formatted(date: .omitted, time: .shortened))" }
        return shortDateTime(date)
    }
}

struct TaskSidebar: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask
    let project: Project

    var body: some View {
        VStack(spacing: 0) {
            StatusMenu(task: task)
                .padding(WindowMetrics.sectionSpacing)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LabeledContent("Session") { sessionValue(task) }
                    Divider()
                    AgentField(agentID: model.taskBinding(task, \.agent), model_: model.taskBinding(task, \.model),
                               projectID: task.projectID, showsLabel: true)
                    ModelField(model_: model.taskBinding(task, \.model),
                               agent: model.agent(forID: task.agent, projectID: task.projectID), showsLabel: true)
                    LabeledContent("Working Copy") { workingCopy(task) }
                    Divider()
                    VStack(spacing: 10) {
                        HStack {
                            Text("Created").foregroundStyle(ArtelTheme.workspaceMuted)
                            Spacer()
                            Text(TaskPageMetrics.shortDateTime(task.created))
                                .help(task.created.formatted(date: .complete, time: .shortened))
                        }
                        HStack {
                            Text("Modified").foregroundStyle(ArtelTheme.workspaceMuted)
                            Spacer()
                            RelativeDate(date: task.updated)
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    Button { NSWorkspace.shared.open(task.directory) } label: {
                        Label("Task Folder", systemImage: "folder")
                    }
                    .buttonStyle(WindowLinkStyle())
                    .help("Open the task folder: task.md, history, attachments and logs")
                }
                .padding(WindowMetrics.sectionSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .labeledContentStyle(TaskSidebarFieldStyle())
    }

    @ViewBuilder
    private func sessionValue(_ task: ArtelTask) -> some View {
        if let s = model.activeSession(for: task) {
            let activity = model.sessionActivitySnapshot(s.id).activity
            VStack(alignment: .leading, spacing: 6) {
                ActivityBadge(activity: activity)
                Button { model.focus(s.id) } label: {
                    Label(s.name, systemImage: "terminal")
                }
                .buttonStyle(WindowLinkStyle())
                .help("Go to the session")
            }
        } else if model.launchingTasks.contains(task.id) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Launching…")
            }
        } else if let blocker = model.launchBlocker(for: task) {
            Text(blocker).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Not launched")
                .help("Click Start Coding in the toolbar (⌘R) or drag the task to the workspace.")
        }
    }

    @ViewBuilder
    private func workingCopy(_ task: ArtelTask) -> some View {
        if let branch = task.branch {
            VStack(alignment: .leading, spacing: 6) {
                BranchChip(branch: branch)
                    .help(task.worktree ?? "")
                Text("from \(model.baseBranch(for: project))").font(.callout.monospaced())
            }
        } else {
            Text("Project folder")
        }
    }
}

private struct TaskSidebarFieldStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ArtelTheme.controlText)
            configuration.content
                .font(.system(size: 13))
                .foregroundStyle(ArtelTheme.workspaceSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

private struct StatusMenu: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask

    var body: some View {
        WindowPicker(title: "Status", selection: Binding(
            get: { task.status }, set: { model.setStatus(task, $0) }
        ), options: TaskStatus.allCases.map { .init(value: $0, title: $0.title) },
                     icon: task.status.symbol, showsLabel: true, tint: task.status.color)
        .help("Change the status")
    }
}

struct BranchChip: View {
    let branch: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 5) {
            Text(branch).lineLimit(1).truncationMode(.middle)
            Button {
                copyToPasteboard(branch)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .help("Copy the branch name")
        }
        .font(.callout.monospaced())
        .foregroundStyle(ArtelTheme.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(ArtelTheme.accent.opacity(0.14))
        .textSelection(.enabled)
        .onChange(of: branch) { _, _ in copied = false }
    }
}

struct TaskActivityPane: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask
    @State private var tab = "history"
    @State private var userSelectedTab = false
    @State private var entries: [TaskHistoryEntry] = []
    @State private var events: [HookEvent] = []
    @State private var logFiles: [URL] = []
    @State private var loadGeneration = 0
    @State private var refreshID = 0
    @State private var activeTaskID = ""

    var body: some View {
        let current = model.task(task.id) ?? task
        let isGit = model.project(current.projectID).map(model.isGitRepository) ?? false
        let showChangesTab = current.worktree != nil
            || (isGit && current.status == .inProgress && model.activeSession(for: current) != nil)
        let hasOutput = !events.isEmpty || !logFiles.isEmpty
        let availableTabs = tabs(hasOutput: hasOutput, hasLogs: !logFiles.isEmpty, hasChanges: showChangesTab)
        let effectiveTab = availableTabs.contains(where: { $0.id == tab })
            ? tab
            : (hasOutput ? "output" : "history")
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                UnderlineTabs(tabs: availableTabs, selection: Binding(
                    get: { effectiveTab },
                    set: {
                        userSelectedTab = true
                        tab = $0
                    }
                ))
                if effectiveTab == "output" || effectiveTab == "logs" {
                    Button {
                        refreshID += 1
                        load()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("Reload captured output and logs")
                    .padding(.trailing, TaskPageMetrics.gutter)
                }
            }
            .padding(.leading, TaskPageMetrics.gutter)
            .padding(.trailing, effectiveTab == "output" || effectiveTab == "logs" ? 0 : TaskPageMetrics.gutter)
            .padding(.top, 10)
            switch effectiveTab {
            case "output":
                ScrollView {
                    SessionOutputSummary(events: events, onOpenLogs: logFiles.isEmpty ? nil : {
                        userSelectedTab = true
                        tab = "logs"
                    })
                    .padding(.horizontal, TaskPageMetrics.gutter)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            case "diff":
                TaskDiffView(task: current).id(task.id)
                    .padding(.horizontal, TaskPageMetrics.gutter - 12)
            case "logs":
                SessionLogsBrowser(files: logFiles, baseDirectory: current.directory, refreshID: refreshID)
            default:
                HistoryFeed(task: current, entries: entries)
            }
        }
        .onAppear {
            activeTaskID = task.id
            userSelectedTab = false
            load()
        }
        .onChange(of: task.id) { _, newID in
            tab = "history"
            userSelectedTab = false
            entries = []
            events = []
            logFiles = []
            activeTaskID = newID
            load()
        }
        .onChange(of: showChangesTab) { _, shown in
            if !shown && tab == "diff" {
                tab = !events.isEmpty || !logFiles.isEmpty ? "output" : "history"
            }
        }
        .onChange(of: model.historyVersion) { _, _ in load() }
        .onChange(of: model.taskLogsVersion) { _, _ in
            refreshID += 1
            load()
        }
        .onDisappear {
            loadGeneration += 1
            activeTaskID = ""
        }
    }

    private func tabs(hasOutput: Bool, hasLogs: Bool, hasChanges: Bool) -> [UnderlineTabs.Tab] {
        var list: [UnderlineTabs.Tab] = []
        if hasOutput { list.append(.init(id: "output", title: "Output", count: nil)) }
        if hasChanges { list.append(.init(id: "diff", title: "Code Changes", count: nil)) }
        if hasLogs { list.append(.init(id: "logs", title: "Logs", count: logFiles.count)) }
        list.append(.init(id: "history", title: "History", count: entries.count))
        return list
    }

    private func load() {
        let target = model.task(task.id) ?? task
        let targetID = target.id
        loadGeneration += 1
        let generation = loadGeneration
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> ([TaskHistoryEntry], [HookEvent], [URL]) in
                let timeline = TaskHistory.timeline(for: target)
                let capturedEvents = TaskStore.events(for: target)
                let logs = TaskStore.logFiles(for: target)
                return (timeline, capturedEvents, logs)
            }.value
            guard generation == loadGeneration, activeTaskID == targetID else { return }
            if loaded.0 != entries { entries = loaded.0 }
            if loaded.1 != events { events = loaded.1 }
            if loaded.2 != logFiles { logFiles = loaded.2 }
            if !userSelectedTab {
                if !loaded.1.isEmpty {
                    tab = "output"
                } else if target.worktree != nil {
                    tab = "diff"
                } else {
                    tab = "history"
                }
            }
        }
    }
}

struct UnderlineTabs: View {
    struct Tab: Identifiable {
        let id: String
        let title: String
        let count: Int?
    }

    let tabs: [Tab]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: WindowMetrics.controlSpacing) {
            ForEach(tabs) { tab in
                let selected = tab.id == selection || (tabs.count == 1)
                Button { selection = tab.id } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                        if let count = tab.count {
                            Text("\(count)").monospacedDigit().foregroundStyle(ArtelTheme.workspaceMuted)
                        }
                    }
                    .font(WindowMetrics.tab)
                    .padding(.horizontal, 6)
                }
                .buttonStyle(WindowTabStyle(selected: selected))
            }
            Spacer(minLength: 0)
        }
        .background(alignment: .bottom) {
            Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
        }
    }
}

private struct HistoryFeed: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask
    let entries: [TaskHistoryEntry]

    struct Group: Identifiable {
        let id: Int
        let actor: TaskHistoryEntry.Actor
        var entries: [TaskHistoryEntry]
    }

    var body: some View {
        let groups = Self.groups(entries)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups) { group in
                        HistoryGroupRow(group: group, agentID: task.agent, projectID: task.projectID) { model.openTaskFile($0, task: task) }
                            .id(group.id)
                    }
                }
                .padding(.horizontal, TaskPageMetrics.gutter - 10)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: entries.count) { _, _ in proxy.scrollTo(groups.last?.id, anchor: .bottom) }
            .onChange(of: task.id) { _, _ in proxy.scrollTo(groups.last?.id, anchor: .bottom) }
            .onAppear { proxy.scrollTo(groups.last?.id, anchor: .bottom) }
        }
    }

    static func groups(_ entries: [TaskHistoryEntry]) -> [Group] {
        var groups: [Group] = []
        for (i, entry) in entries.enumerated() {
            if let last = groups.last, last.actor == entry.actor, let prev = last.entries.last,
               entry.date.timeIntervalSince(prev.date) < 600 {
                groups[groups.count - 1].entries.append(entry)
            } else {
                groups.append(Group(id: i, actor: entry.actor, entries: [entry]))
            }
        }
        return groups
    }
}

private struct HistoryGroupRow: View {
    @Environment(AppModel.self) private var model
    let group: HistoryFeed.Group
    let agentID: String
    var projectID: UUID? = nil
    let openFile: (String) -> Void
    @State private var hover = false

    var body: some View {
        let first = group.entries[0]
        HStack(alignment: .top, spacing: 12) {
            ActorAvatar(actor: group.actor)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    Text(TaskPageMetrics.shortDate(first.date))
                        .font(.callout).foregroundStyle(.secondary)
                        .help(first.date.formatted(date: .complete, time: .standard))
                }
                ForEach(Array(group.entries.enumerated()), id: \.offset) { _, entry in
                    HistoryItem(entry: entry, openFile: openFile)
                }
            }
            .padding(.top, 1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(hover ? Color.primary.opacity(0.045) : .clear)
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        switch group.actor {
        case .agent: model.agent(forID: agentID, projectID: projectID).displayName
        case .operator, .artel: group.actor.title
        }
    }
}

private struct ActorAvatar: View {
    let actor: TaskHistoryEntry.Actor

    private var tint: Color {
        switch actor {
        case .artel: ArtelTheme.workspaceSecondary
        case .operator: ArtelTheme.accent
        case .agent: ArtelTheme.amber
        }
    }

    var body: some View {
        Group {
            switch actor {
            case .artel: Text("A")
            case .operator: Image(systemName: "person.fill")
            case .agent: Image(systemName: "sparkle")
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 28, height: 28)
        .background(tint.opacity(0.09))
        .windowBorder(tint.opacity(0.18))
        .accessibilityHidden(true)
    }
}

private struct HistoryItem: View {
    let entry: TaskHistoryEntry
    let openFile: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(entry.kind == .conflict ? AnyShapeStyle(ArtelTheme.crimson) : AnyShapeStyle(.secondary))
                    .frame(width: 15)
                Text(headline).fixedSize(horizontal: false, vertical: true)
                if entry.kind == .artifact, let file = entry.file {
                    Button("Open") { openFile(file) }.buttonStyle(WindowLinkStyle())
                }
            }
            .font(.system(size: 13))
            if let detail = detail {
                detail
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 3)
                    }
                    .padding(.leading, 6)
            }
        }
    }

    private var headline: String {
        switch entry.kind {
        case .created:
            return entry.text.isEmpty || entry.text == "Task created" ? "created the task" : Self.lowercasedFirst(entry.text)
        case .status: return "updated the status"
        case .launch: return launch.headline
        case .comment: return "commented"
        default: return Self.lowercasedFirst(entry.text)
        }
    }

    private var detail: AnyView? {
        switch entry.kind {
        case .status:
            return AnyView(VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let from = entry.from {
                        Text(from.title).foregroundStyle(from.color)
                        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if let to = entry.to { Text(to.title).foregroundStyle(to.color) }
                }
                if !entry.text.isEmpty { Text(entry.text).foregroundStyle(.secondary) }
            }
            .font(.system(size: 13)))
        case .launch:
            let parts = launch
            guard parts.branch != nil || parts.model != nil else { return nil }
            return AnyView(HStack(spacing: 6) {
                if let branch = parts.branch { BranchChip(branch: branch) }
                if let model = parts.model {
                    Label(model, systemImage: "cpu")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(ArtelTheme.selection)
                }
            })
        case .comment:
            return AnyView(MarkdownPreview(text: entry.text).frame(maxWidth: .infinity, alignment: .leading))
        default:
            return nil
        }
    }

    private var launch: (headline: String, branch: String?, model: String?) {
        var parts = entry.text.components(separatedBy: ", ")
        var head = parts.isEmpty ? entry.text : parts.removeFirst()
        while head.contains("“"), !head.contains("”"), !parts.isEmpty { head += ", " + parts.removeFirst() }
        if head.hasPrefix("Agent launched") {
            head = "launched the agent" + head.dropFirst("Agent launched".count)
        } else {
            head = Self.lowercasedFirst(head)
        }
        var branch: String?
        var model: String?
        for part in parts {
            if part.hasPrefix("worktree ") { branch = String(part.dropFirst("worktree ".count)) }
            else if part.hasPrefix("model ") { model = String(part.dropFirst("model ".count)) }
            else { head += ", " + part }
        }
        return (head, branch, model)
    }

    private var symbol: String {
        switch entry.kind {
        case .created: "asterisk"
        case .status: "arrow.triangle.swap"
        case .comment: "text.bubble"
        case .launch: "play"
        case .artifact: "doc.text"
        case .merge: "arrow.triangle.merge"
        case .conflict: "exclamationmark.triangle"
        case .note: "info.circle"
        }
    }

    static func lowercasedFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        if s.count > 1, s[s.index(after: s.startIndex)].isUppercase { return s }
        return first.lowercased() + s.dropFirst()
    }
}
