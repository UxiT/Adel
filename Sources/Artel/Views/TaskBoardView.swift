import ArtelCore
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case workspace, projects, tasks, agents
    var id: String { rawValue }
    var title: String {
        switch self {
        case .workspace: "Workspace"
        case .projects: "Projects"
        case .tasks: "Tasks"
        case .agents: "Agents"
        }
    }

    init?(name: String) {
        self.init(rawValue: name == "sessions" ? "workspace" : name)
    }

    static var shortcutsHelp: String {
        allCases.enumerated().map { "\($1.title) ⌥⌘\($0 + 1)" }.joined(separator: " · ")
    }
}

extension AppModel {
    func visibleBoardStatuses() -> [TaskStatus] {
        let filtered = TaskStatus.allCases.filter { taskFilter.statuses.contains($0) }
        return filtered.isEmpty ? TaskStatus.allCases : filtered
    }

    func boardColumns() -> [TaskStatus: [ArtelTask]] {
        var filter = taskFilter
        if filter.statuses.isEmpty { filter.statuses = Set(TaskStatus.allCases) }
        let projectIDs = Set(state.projects.map(\.id))
        let matching = tasks.filter { projectIDs.contains($0.projectID) && filter.matches($0) }
            .sorted { $0.updated > $1.updated }
        return Dictionary(grouping: matching, by: \.status)
    }
}

struct TaskBoardView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focusedCard: String?

    var body: some View {
        let statuses = model.visibleBoardStatuses()
        let columns = model.boardColumns()
        Group {
            if model.state.projects.isEmpty {
                WindowEmptyState(title: "No Projects", symbol: "folder.badge.plus",
                                 detail: "Add a project (⇧⌘O) to create tasks.") {
                    Button("Choose Folder…") { ProjectPicker.present(model) }
                }
            } else {
                BoardScrollView(statuses: statuses, columns: columns, focusedCard: $focusedCard)
            }
        }
        .background(ArtelTheme.canvas)
        .onChange(of: focusedCard) { _, id in
            if let id { model.selectedTaskID = id }
        }
        .onMoveCommand { direction in move(direction, statuses: statuses, columns: columns) }
    }

    private func move(_ direction: MoveCommandDirection, statuses: [TaskStatus], columns: [TaskStatus: [ArtelTask]]) {
        guard let id = model.selectedTaskID, let task = model.task(id),
              let col = statuses.firstIndex(of: task.status),
              let list = columns[task.status],
              let row = list.firstIndex(where: { $0.id == id }) else {
            focusedCard = statuses.lazy.compactMap { columns[$0]?.first?.id }.first
            return
        }
        let option = NSEvent.modifierFlags.contains(.option)
        switch direction {
        case .up:
            if row > 0 { focusedCard = list[row - 1].id }
        case .down:
            if row + 1 < list.count { focusedCard = list[row + 1].id }
        case .left, .right:
            let step = direction == .left ? -1 : 1
            if option {
                let target = col + step
                guard target >= 0, target < statuses.count else { return }
                model.setStatus(task, statuses[target])
            } else {
                var target = col + step
                while target >= 0 && target < statuses.count {
                    if let other = columns[statuses[target]], !other.isEmpty {
                        focusedCard = other[min(row, other.count - 1)].id
                        return
                    }
                    target += step
                }
            }
        @unknown default:
            break
        }
    }
}

private struct BoardScrollView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let statuses: [TaskStatus]
    let columns: [TaskStatus: [ArtelTask]]
    var focusedCard: FocusState<String?>.Binding
    @State private var position = ScrollPosition(edge: .leading)
    @State private var hiddenEdges: Edge.Set = []

    var body: some View {
        GeometryReader { geo in
            let spacing = WindowMetrics.sidebarInset
            let count = Double(max(1, statuses.count))
            let width = max(260, (geo.size.width - spacing * (count + 1)) / count)
            ScrollView(.horizontal) {
                BoardColumnsContent(
                    statuses: statuses,
                    columns: columns,
                    width: width,
                    spacing: spacing,
                    minHeight: geo.size.height,
                    focusedCard: focusedCard
                )
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollPosition($position)
            .onScrollGeometryChange(for: Edge.Set.self) { geometry in
                var edges: Edge.Set = []
                if geometry.visibleRect.minX > 1 { edges.insert(.leading) }
                if geometry.visibleRect.maxX < geometry.contentSize.width - 1 { edges.insert(.trailing) }
                return edges
            } action: { _, edges in
                if hiddenEdges != edges { hiddenEdges = edges }
            }
            .overlay(alignment: .leading) {
                if hiddenEdges.contains(.leading) { scrollCue(to: .leading) }
            }
            .overlay(alignment: .trailing) {
                if hiddenEdges.contains(.trailing) { scrollCue(to: .trailing) }
            }
        }
    }

    private func scrollCue(to edge: HorizontalEdge) -> some View {
        let leading = edge == .leading
        let title = leading ? "Show leading column" : "Show trailing column"
        return LinearGradient(colors: [ArtelTheme.canvas, ArtelTheme.canvas.opacity(0)],
                              startPoint: leading ? .leading : .trailing, endPoint: leading ? .trailing : .leading)
            .frame(width: 40)
            .allowsHitTesting(false)
            .overlay {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        position.scrollTo(edge: leading ? .leading : .trailing)
                    }
                } label: {
                    Label(title, systemImage: leading ? "chevron.left" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ArtelTheme.accent)
                }
                .buttonStyle(IconButtonStyle(size: 28))
                .background(ArtelTheme.surface)
                .hairlineBorder()
                .help(title)
            }
    }
}

private struct BoardColumnsContent: View {
    @Environment(AppModel.self) private var model
    let statuses: [TaskStatus]
    let columns: [TaskStatus: [ArtelTask]]
    let width: Double
    let spacing: Double
    let minHeight: CGFloat
    var focusedCard: FocusState<String?>.Binding

    var body: some View {
        let activeByTask = Self.activeSessionsByTask(model: model)
        let projectsByID = Dictionary(model.state.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let showProjectName = model.state.projects.count > 1 && model.taskFilter.projects.count != 1
        HStack(alignment: .top, spacing: spacing) {
            ForEach(statuses) { status in
                BoardColumn(
                    status: status,
                    tasks: columns[status] ?? [],
                    activeByTask: activeByTask,
                    projectsByID: projectsByID,
                    showProjectName: showProjectName,
                    focusedCard: focusedCard
                )
                .frame(width: width)
            }
        }
        .padding(spacing)
        .frame(minHeight: minHeight, alignment: .top)
    }

    private static func activeSessionsByTask(model: AppModel) -> [String: SessionRecord] {
        var byTask: [String: SessionRecord] = [:]
        for session in model.state.sessions {
            guard !session.isTerminal, let taskID = session.taskID else { continue }
            let key = "\(session.projectID.uuidString)/\(taskID)"
            if byTask[key] == nil, model.sessionActivitySnapshot(session.id).activity != .exited {
                byTask[key] = session
            }
        }
        return byTask
    }
}

private struct BoardColumn: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    let status: TaskStatus
    let tasks: [ArtelTask]
    let activeByTask: [String: SessionRecord]
    let projectsByID: [UUID: Project]
    let showProjectName: Bool
    var focusedCard: FocusState<String?>.Binding
    @State private var targeted = false

    private var defaultProjectID: UUID? {
        model.taskFilter.projects.count == 1 ? model.taskFilter.projects.first : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                StatusDot(status: status)
                Text(status.title).font(.headline)
                Text("\(tasks.count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if status == .new && !model.state.projects.isEmpty {
                    Button { model.requestNewTask(projectID: defaultProjectID) } label: {
                        Label("New Task", systemImage: "plus")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("New task (⌘N)")
                } else if status == .done && tasks.contains(where: { activeByTask[$0.id] == nil && $0.worktree == nil }) {
                    Button { model.requestClearDone() } label: {
                        Label("Clear Done", systemImage: "trash")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Move completed tasks without active sessions or worktrees to Trash")
                }
            }
            .windowToolbar()
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
            Divider()
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    ForEach(tasks) { task in
                        let session = activeByTask[task.id]
                        let activity = session.map { model.sessionActivitySnapshot($0.id).activity }
                        let needsAttention = session.map { model.attentionSessionIDs.contains($0.id) } ?? false
                        BoardCard(
                            task: task,
                            project: projectsByID[task.projectID],
                            activeSession: session,
                            activity: activity,
                            needsAttention: needsAttention,
                            selected: model.selectedTaskID == task.id,
                            showProjectName: showProjectName,
                            focusedCard: focusedCard
                        )
                    }
                    if tasks.isEmpty {
                        VStack(spacing: 8) {
                            Text(targeted ? "Release to move" : "Empty")
                                .font(.callout).foregroundStyle(.tertiary)
                            if status == .new && !targeted && !model.state.projects.isEmpty {
                                Button("New Task…") { model.requestNewTask(projectID: defaultProjectID) }
                                    .buttonStyle(WindowButtonStyle())
                                    .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                    }
                }
                .padding(WindowMetrics.controlSpacing)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(ArtelTheme.surface)
        .overlay {
            Rectangle()
                .strokeBorder(targeted ? ArtelTheme.accent : HairlineColor.border(contrast), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(status.title), tasks: \(tasks.count)")
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.compactMap(DragPayload.taskID(from:)).first, let task = model.task(id),
                  task.status != status else { return false }
            model.setStatus(task, status)
            return true
        } isTargeted: { targeted = $0 }
    }
}

private struct BoardCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    let task: ArtelTask
    let project: Project?
    let activeSession: SessionRecord?
    let activity: SessionActivity?
    let needsAttention: Bool
    let selected: Bool
    let showProjectName: Bool
    var focusedCard: FocusState<String?>.Binding
    @State private var hovering = false

    private var promptSnippet: String? {
        let lines = task.body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && $0 != "- [ ]" }
        guard let first = lines.first else { return nil }
        return first == task.title ? nil : first
    }

    var body: some View {
        let attention: Color? = needsAttention ? (activity?.color ?? ArtelTheme.amber) : nil
        let canQuickLaunch = activeSession == nil && model.launchBlocker(for: task) == nil && model.isReady
        let shape = Rectangle()
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ProjectBadge(project: project, size: 14)
                Text(task.taskID)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ArtelTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if task.worktree != nil {
                    Image(systemName: "arrow.triangle.branch").font(.caption).foregroundStyle(.secondary)
                        .help("Own branch: \(task.branch ?? "")")
                }
                if model.launchingTasks.contains(task.id) {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.trailing, hovering && (activeSession != nil || canQuickLaunch) ? 24 : 0)
            Text(task.title)
                .font(WindowMetrics.tab)
                .lineLimit(2)
                .help(task.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let snippet = promptSnippet {
                Text(snippet)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                if let activity {
                    ActivityBadge(activity: activity)
                } else {
                    Text(model.agent(for: task).displayName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                if showProjectName, let project {
                    Text(project.name).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
                CompactSince(date: task.updated)
                    .font(.caption)
                    .foregroundStyle(ArtelTheme.muted)
                    .monospacedDigit()
            }
        }
        .padding(10)
        .background(shape.fill(selected ? ArtelTheme.accent.opacity(0.06) : hovering ? ArtelTheme.hover : .clear))
        .background(shape.fill(ArtelTheme.surfaceElevated))
        .overlay {
            shape.strokeBorder(
                selected ? ArtelTheme.accent.opacity(0.85)
                    : attention?.opacity(0.7) ?? (hovering ? ArtelTheme.hairlineStrong : HairlineColor.border(contrast)),
                lineWidth: 1
            )
        }
        .contentShape(shape)
        .focusable()
        .focused(focusedCard, equals: task.id)
        .focusEffectDisabled()
        .simultaneousGesture(TapGesture().onEnded { select() })
        .onTapGesture(count: 2) { model.openTask(task.id) }
        .onKeyPress(.return) { model.openTask(task.id); return .handled }
        .onKeyPress(.space) { model.openTask(task.id); return .handled }
        .overlay(alignment: .topTrailing) {
            if hovering {
                if let session = activeSession {
                    Button { model.focus(session.id) } label: {
                        Label("Go to Session", systemImage: "terminal")
                            .foregroundStyle(ArtelTheme.accent)
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Go to session “\(session.name)”")
                    .padding(6)
                } else if canQuickLaunch {
                    Button { model.requestLaunch(taskID: task.id, intoSession: nil) } label: {
                        Label("Start Coding", systemImage: "play.fill")
                            .foregroundStyle(ArtelTheme.accent)
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Launch agent (⌘R)")
                    .padding(6)
                }
            }
        }
        .onHover { hovering = $0 }
        .taskDragSource(task)
        .contextMenu {
            Button("Open Task") { model.openTask(task.id) }
            Divider()
            TaskMenu(task: task)
        }
        .help("Double-click or press ⏎ to open")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel("\(task.taskID), \(task.title)")
        .accessibilityValue([project?.name, activity.map { "session: \($0.title)" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAction { model.openTask(task.id) }
        .accessibilityAction(named: activeSession != nil ? "Go to Session" : "Launch") {
            if let session = activeSession {
                model.focus(session.id)
            } else if canQuickLaunch {
                model.requestLaunch(taskID: task.id, intoSession: nil)
            }
        }
    }

    private func select() {
        model.selectedTaskID = task.id
        focusedCard.wrappedValue = task.id
    }
}
