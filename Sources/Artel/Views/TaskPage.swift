import ArtelCore
import AppKit
import SwiftUI

enum TaskPageMetrics {
    static let gutter: CGFloat = 32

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
        ScrollView { fields }
    }

    private var fields: some View {
        let current = model.task(task.id) ?? task
        return VStack(alignment: .leading, spacing: 22) {
                SidebarField("Status") { StatusMenu(task: current) }
                SidebarField("Session") { sessionValue(current) }
                SidebarField("Agent") {
                    AgentMenu(agentID: model.taskBinding(task, \.agent), model_: model.taskBinding(task, \.model),
                              projectID: task.projectID)
                }
                SidebarField("Model") {
                    ModelMenu(model_: model.taskBinding(task, \.model),
                              agent: model.agent(forID: current.agent, projectID: task.projectID))
                }
                SidebarField("Working Copy") { workingCopy(current) }
                SidebarField("Project") {
                    HStack(spacing: 6) {
                        ProjectBadge(project: project, size: 14)
                        Text(project.name).lineLimit(1)
                    }
                }
                SidebarField("Created") {
                    Text(TaskPageMetrics.shortDateTime(current.created))
                        .help(current.created.formatted(date: .complete, time: .shortened))
                }
                SidebarField("Modified") { RelativeDate(date: current.updated) }
                Button { NSWorkspace.shared.open(current.directory) } label: {
                    Label("Task Folder", systemImage: "folder")
                }
                .buttonStyle(SidebarLinkStyle())
                .help("Open the task folder: task.md, history, attachments and logs")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sessionValue(_ task: ArtelTask) -> some View {
        if let s = model.activeSession(for: task) {
            let activity = model.status(s.id).activity
            VStack(alignment: .leading, spacing: 6) {
                ActivityCapsule(activity: activity)
                Button { model.focus(s.id) } label: {
                    Label(s.name, systemImage: "terminal")
                }
                .buttonStyle(SidebarLinkStyle())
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

struct SidebarField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 13, weight: .medium))
            content
                .font(.system(size: 13))
                .foregroundStyle(ArtelTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

struct SidebarLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { hover in
            configuration.label
                .font(.system(size: 13))
                .foregroundStyle(ArtelTheme.accent)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .underline(hover)
                .lineLimit(1)
        }
    }
}

private struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hover = false

    var body: some View {
        content(hover).onHover { hover = $0 }
    }
}

private struct MenuValueLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
    }
}

private extension View {
    func plainMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

private struct StatusMenu: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask

    var body: some View {
        Menu {
            ForEach(TaskStatus.allCases) { s in
                Button { model.setStatus(task, s) } label: {
                    if s == task.status { Label(s.title, systemImage: "checkmark") } else { Text(s.title) }
                }
            }
        } label: {
            StatusPill(status: task.status)
        }
        .plainMenu()
        .help("Change the status")
        .accessibilityLabel("Status: \(task.status.title)")
    }
}

struct StatusPill: View {
    let status: TaskStatus

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: status.symbol).font(.system(size: 10, weight: .bold))
            Text(status.title)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(ArtelTheme.onSolid)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(Capsule().fill(status.color))
    }
}

private struct AgentMenu: View {
    @Environment(AppModel.self) private var app
    @Binding var agentID: String
    @Binding var model_: String?
    var projectID: UUID? = nil

    var body: some View {
        let known = app.isKnownAgent(agentID, projectID: projectID)
        let title = known ? app.agent(forID: agentID, projectID: projectID).displayName : "\(agentID) (missing)"
        Menu {
            ForEach(app.enabledAgents(for: projectID), id: \.agentID) { agent in
                Button {
                    TaskSettingsFields.switchAgent(to: agent.agentID, agentID: $agentID, model: $model_,
                                                   resolvedAgent: agent)
                } label: {
                    if agent.agentID == agentID { Label(agent.displayName, systemImage: "checkmark") } else { Text(agent.displayName) }
                }
            }
        } label: {
            MenuValueLabel(text: title)
                .foregroundStyle(known ? Color.primary : Color.orange)
        }
        .plainMenu()
        .help(known ? "The coding agent the task is launched with" : "Custom agent '\(agentID)' was not found; choose another agent")
    }
}

private struct ModelMenu: View {
    @Binding var model_: String?
    let agent: any CodingAgent

    var body: some View {
        let choices = agent.models.filter { $0.id != nil }
        let known = model_ == nil || choices.contains { $0.id == model_ }
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                Button { model_ = nil } label: { item("Ask at Launch", model_ == nil) }
                Divider()
                ForEach(choices) { m in
                    Button { model_ = m.id } label: { item(m.title, m.id == model_) }
                }
                Divider()
                Button { if known { model_ = "" } } label: { item("Other…", !known) }
            } label: {
                MenuValueLabel(text: title(known: known, choices: choices))
            }
            .plainMenu()
            .help("The model passed to the agent; Ask at Launch chooses it in the launch dialog")
            if !known {
                TextField("Model ID", text: Binding(get: { model_ ?? "" }, set: { model_ = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(maxWidth: 200)
            }
        }
    }

    @ViewBuilder
    private func item(_ title: String, _ selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func title(known: Bool, choices: [AgentModel]) -> String {
        guard let id = model_ else { return "Ask at Launch" }
        if known { return choices.first { $0.id == id }?.title ?? id }
        return "Other"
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
        .foregroundStyle(.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.14)))
        .textSelection(.enabled)
        .onChange(of: branch) { _, _ in copied = false }
    }
}

struct TaskActivityPane: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask
    @State private var tab = "history"
    @State private var entries: [TaskHistoryEntry] = []
    @State private var loadGeneration = 0
    @State private var activeTaskID = ""

    var body: some View {
        let current = model.task(task.id) ?? task
        let hasGit = current.worktree != nil || (model.project(current.projectID).map(model.isGitRepository) ?? false)
        let showDiff = tab == "diff" && hasGit
        VStack(alignment: .leading, spacing: 0) {
            UnderlineTabs(tabs: tabs(current, hasGit: hasGit), selection: $tab)
                .padding(.horizontal, TaskPageMetrics.gutter)
                .padding(.top, 10)
            if showDiff {
                TaskDiffView(task: current).id(task.id)
                    .padding(.horizontal, TaskPageMetrics.gutter - 12)
            } else {
                HistoryFeed(task: current, entries: entries)
            }
        }
        .onAppear {
            activeTaskID = task.id
            load()
        }
        .onChange(of: task.id) { _, newID in
            tab = "history"
            entries = []
            activeTaskID = newID
            load()
        }
        .onChange(of: model.historyVersion) { _, _ in load() }
        .onDisappear {
            loadGeneration += 1
            activeTaskID = ""
        }
    }

    private func tabs(_ task: ArtelTask, hasGit: Bool) -> [UnderlineTabs.Tab] {
        var tabs = [UnderlineTabs.Tab(id: "history", title: "History", count: entries.count)]
        if hasGit { tabs.append(.init(id: "diff", title: "Code Changes", count: nil)) }
        return tabs
    }

    private func load() {
        let target = model.task(task.id) ?? task
        let targetID = target.id
        loadGeneration += 1
        let generation = loadGeneration
        Task {
            let fresh = await Task.detached(priority: .userInitiated) {
                TaskHistory.timeline(for: target)
            }.value
            guard generation == loadGeneration, activeTaskID == targetID else { return }
            if fresh != entries { entries = fresh }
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
        HStack(spacing: 26) {
            ForEach(tabs) { tab in
                let selected = tab.id == selection || (tabs.count == 1)
                Button { selection = tab.id } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                        if let count = tab.count { Text("\(count)").monospacedDigit() }
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .padding(.vertical, 9)
                    .overlay(alignment: .bottom) {
                        if selected { Rectangle().fill(Color.primary.opacity(0.85)).frame(height: 2) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .background(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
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
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.045) : .clear))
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
    private let size: CGFloat = 30

    var body: some View {
        Group {
            switch actor {
            case .artel:
                Circle().fill(Color.gray.gradient)
                    .overlay(Text("A").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.white))
            case .operator:
                Circle().fill(Color.accentColor.gradient)
                    .overlay(Image(systemName: "person.fill").font(.system(size: 14)).foregroundStyle(.white))
            case .agent:
                Circle().fill(Color.orange.gradient)
                    .overlay(Image(systemName: "sparkle").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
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
                    .foregroundStyle(entry.kind == .conflict ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .frame(width: 15)
                Text(headline).fixedSize(horizontal: false, vertical: true)
                if entry.kind == .artifact, let file = entry.file {
                    Button("Open") { openFile(file) }.buttonStyle(.link)
                }
            }
            .font(.system(size: 13))
            if let detail = detail {
                detail
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.35)).frame(width: 3)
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
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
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
