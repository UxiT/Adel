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
    var symbol: String {
        switch self {
        case .workspace: "rectangle.grid.2x2"
        case .projects: "folder"
        case .tasks: "rectangle.split.3x1"
        case .agents: "cpu"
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
    func boardColumns() -> [TaskStatus: [ArtelTask]] {
        var filter = taskFilter
        filter.statuses = Set(TaskStatus.allCases)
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
        let columns = model.boardColumns()
        BoardScrollView(columns: columns, focusedCard: $focusedCard)
            .background(ArtelTheme.canvas)
            .overlay {
                if model.state.projects.isEmpty {
                    ContentUnavailableView("No Projects", systemImage: "folder.badge.plus",
                                           description: Text("Add a project (⇧⌘O) to create tasks."))
                }
            }
            .onChange(of: focusedCard) { _, id in
                if let id { model.selectedTaskID = id }
            }
            .onMoveCommand { direction in move(direction, columns: columns) }
    }

    private func move(_ direction: MoveCommandDirection, columns: [TaskStatus: [ArtelTask]]) {
        let statuses = TaskStatus.allCases
        guard let id = model.selectedTaskID, let task = model.task(id),
              let col = statuses.firstIndex(of: task.status) else {
            focusedCard = statuses.lazy.compactMap { columns[$0]?.first?.id }.first
            return
        }
        let list = columns[task.status] ?? []
        let row = list.firstIndex { $0.id == id } ?? 0
        let option = NSEvent.modifierFlags.contains(.option)
        switch direction {
        case .up:
            if row > 0 { focusedCard = list[row - 1].id }
        case .down:
            if row + 1 < list.count { focusedCard = list[row + 1].id }
        case .left, .right:
            let step = direction == .left ? -1 : 1
            let target = col + step
            guard target >= 0, target < statuses.count else { return }
            if option {
                model.setStatus(task, statuses[target])
            } else if let other = columns[statuses[target]], !other.isEmpty {
                focusedCard = other[min(row, other.count - 1)].id
            }
        @unknown default:
            break
        }
    }
}

private struct BoardScrollView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let columns: [TaskStatus: [ArtelTask]]
    var focusedCard: FocusState<String?>.Binding
    @State private var position = ScrollPosition(edge: .leading)
    @State private var hiddenEdges: Edge.Set = []

    var body: some View {
        GeometryReader { geo in
            let spacing = 12.0
            let count = Double(TaskStatus.allCases.count)
            let width = max(260, (geo.size.width - spacing * (count + 1)) / count)
            ScrollView(.horizontal) {
                BoardColumnsContent(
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
        let title = leading ? "Show New column" : "Show Done column"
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
                .background(ArtelTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.hairlineStrong))
                .help(title)
            }
    }
}

private struct BoardColumnsContent: View {
    @Environment(AppModel.self) private var model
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
            ForEach(TaskStatus.allCases) { status in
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                StatusDot(status: status)
                Text(status.title).font(.headline)
                Text("\(tasks.count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    ForEach(tasks) { task in
                        BoardCard(
                            task: task,
                            project: projectsByID[task.projectID],
                            activeSession: activeByTask[task.id],
                            showProjectName: showProjectName,
                            focusedCard: focusedCard
                        )
                    }
                    if tasks.isEmpty {
                        Text(targeted ? "Release to move" : "Empty")
                            .font(.callout).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 60)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ArtelTheme.surface))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(targeted ? ArtelTheme.accent : HairlineColor.border(contrast), lineWidth: targeted ? 1.5 : 1)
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
    let showProjectName: Bool
    var focusedCard: FocusState<String?>.Binding
    @State private var hovering = false

    var body: some View {
        let selected = model.selectedTaskID == task.id
        let status = activeSession.map { model.status($0.id) }
        let activity = status?.activity
        let attention = status.flatMap { $0.activity.needsAttention ? $0.attentionColor : nil }
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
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
            Text(task.title).font(.system(size: 13)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            if activity != nil || showProjectName {
                HStack(spacing: 6) {
                    if let activity { ActivityCapsule(activity: activity) }
                    Spacer(minLength: 0)
                    if showProjectName, let project {
                        Text(project.name).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .background(shape.fill(selected ? ArtelTheme.accent.opacity(0.06) : hovering ? ArtelTheme.hover : .clear))
        .background(shape.fill(ArtelTheme.surfaceElevated))
        .overlay {
            shape.strokeBorder(
                selected ? ArtelTheme.accent.opacity(0.85)
                    : attention?.opacity(0.7) ?? (hovering ? ArtelTheme.hairlineStrong : HairlineColor.border(contrast)),
                lineWidth: selected || attention != nil ? 1.5 : 1
            )
        }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .focusable()
        .focused(focusedCard, equals: task.id)
        .focusEffectDisabled()
        .simultaneousGesture(TapGesture().onEnded { select() })
        .onTapGesture(count: 2) { model.openTask(task.id) }
        .onKeyPress(.return) { model.openTask(task.id); return .handled }
        .onKeyPress(.space) { model.openTask(task.id); return .handled }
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
        .accessibilityAction(named: "Launch") { model.requestLaunch(taskID: task.id, intoSession: nil) }
    }

    private func select() {
        model.selectedTaskID = task.id
        focusedCard.wrappedValue = task.id
    }
}
