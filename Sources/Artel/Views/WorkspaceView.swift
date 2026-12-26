import ArtelCore
import SwiftUI

struct WorkspaceView: View {
    @Environment(AppModel.self) private var model

    @Binding var panelVisible: Bool
    let barHeight: CGFloat
    @State private var changes: SessionRecord?

    private var focused: SessionRecord? { model.focusedSessionID.flatMap(model.record) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            SetupBanner()
            DecisionInboxBar()
            PaneArea(tabID: model.selectedTabID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            WorkspaceFooter(record: focused)
        }
        .background(ArtelTheme.workspace)
        .sheet(item: $changes) { record in
            let task = model.task(for: record)
            VStack(spacing: 0) {
                HStack {
                    Text(task.map { "\($0.taskID) · \($0.title)" } ?? record.name)
                        .font(.headline).lineLimit(1)
                    Spacer()
                    Button("Done") { changes = nil }.keyboardShortcut(.cancelAction)
                }
                .padding(14)
                Divider()
                if let task {
                    TaskDiffView(task: task)
                } else {
                    TaskDiffView(projectID: record.projectID, directory: record.cwd)
                }
            }
            .frame(width: 800, height: 520)
        }
    }

    private var toolbar: some View {
        let project = focused.flatMap { model.project($0.projectID) } ?? model.currentProject
        let panel = model.selectedTab?.terminalPanel
        let expanded = model.state.expandedSessionID
        let shown = panel?.hidden == false && (expanded == nil || expanded == panel?.sessionID)
        return HStack(spacing: 6) {
            if !panelVisible {
                SidebarToggle(visible: $panelVisible).padding(.leading, trafficLightsWidth)
            }
            if let project {
                Menu {
                    ProjectMenu(project: project)
                } label: {
                    Text(project.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(ArtelTheme.muted)
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize()
                .help(project.path)
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
            }
            TabBar()
            DecisionInboxButton()
            Button { model.toggleTerminalPanel() } label: {
                Label("Quick Terminal", systemImage: "terminal")
                    .foregroundStyle(shown ? ArtelTheme.accent : .secondary)
            }
            .buttonStyle(IconButtonStyle(size: 28, on: shown))
            .disabled(panel == nil && !model.canOpenTerminal)
            .help(shown ? "Hide quick terminal (⇧⌘J)" : "Show quick terminal (⇧⌘J)")
            .accessibilityAddTraits(shown ? .isSelected : [])
            if let focused, project.map(model.isGitRepository) == true, model.git != nil {
                Button { changes = focused } label: {
                    Label("View Changes", systemImage: "rectangle.split.2x1")
                }
                .buttonStyle(IconButtonStyle(size: 28))
                .help("View changes for \(focused.name)")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: barHeight)
        .background(WindowDragArea())
    }
}

private struct WorkspaceFooter: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord?

    var body: some View {
        HStack(spacing: 9) {
            if let record {
                if let branch = model.task(for: record)?.branch, !branch.isEmpty {
                    Label(branch, systemImage: "arrow.triangle.branch")
                } else {
                    Label((record.cwd as NSString).abbreviatingWithTildeInPath, systemImage: "folder")
                        .truncationMode(.middle).help(record.cwd)
                }
            }
            Spacer(minLength: 4)
            if model.isBootstrapping {
                ProgressView().controlSize(.mini)
                Text("Preparing environment…")
            } else if let record {
                if record.isTerminal {
                    Text(model.state.settings.terminalProfile(for: record).name)
                } else {
                    Text(model.agent(for: record).displayName)
                    if let usage = model.contextUsage[record.id] {
                        Text("·")
                        ContextMeterBadge(usage: usage, modelName: record.model)
                    }
                }
                Text("·")
            }
            Text("Local Mac")
        }
        .font(.system(size: 11))
        .foregroundStyle(ArtelTheme.muted)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(ArtelTheme.paneHeader)
    }
}

struct TabBar: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: UUID?
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 2) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(model.state.tabs) { tab in
                            TabButton(tab: tab, renaming: $renaming, draft: $draft)
                        }
                    }
                }
                .frame(height: 30)
                .onChange(of: model.selectedTabID, initial: true) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
            Button { model.addTab() } label: { Label("New Tab", systemImage: "plus") }
                .buttonStyle(IconButtonStyle())
                .help("New tab (⌥⌘T)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace tabs")
    }
}

private struct TabButton: View {
    @Environment(AppModel.self) private var model
    let tab: WorkspaceTab
    @Binding var renaming: UUID?
    @Binding var draft: String
    @State private var hovering = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let selected = tab.id == model.selectedTabID
        let sessions = model.sessions(inTab: tab.id)
        let waiting = sessions.filter { model.attentionSessionIDs.contains($0.id) }.count
        let closable = model.state.tabs.count > 1
        HStack(spacing: 6) {
            if renaming == tab.id {
                TextField("Tab Name", text: $draft)
                    .textFieldStyle(.plain)
                    .frame(width: 120)
                    .focused($fieldFocused)
                    .onSubmit(commit)
                    .onExitCommand { renaming = nil }
                    .onAppear { fieldFocused = true }
            } else {
                Button { model.selectTab(tab.id) } label: {
                    HStack(spacing: 6) {
                        Text(tab.title)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 172)
                            .help(tab.title)
                        if !selected && waiting > 0 {
                            Circle().fill(ArtelTheme.amber).frame(width: 5, height: 5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture(count: 2).onEnded { startRenaming() })
                .accessibilityLabel(tab.title)
                .accessibilityValue("sessions: \(sessions.count)\(waiting > 0 ? ", waiting for you: \(waiting)" : "")")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityAction(named: "Rename") { startRenaming() }
            }
            if closable {
                Button { model.requestCloseTab(tab.id) } label: {
                    Label("Close Tab", systemImage: "xmark").labelStyle(.iconOnly).font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Close tab")
                .focusable(false)
                .opacity(hovering || selected ? 1 : 0)
                .allowsHitTesting(hovering || selected)
                .accessibilityHidden(!(hovering || selected))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6)
            .fill(selected && closable ? ArtelTheme.selection : hovering ? ArtelTheme.hover : .clear))
        .onHover { hovering = $0 }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, model.record(id) != nil else { return false }
            model.move(session: id, toTab: tab.id)
            return true
        }
        .contextMenu {
            Button("Rename") { startRenaming() }
            Button("Close Tab", role: .destructive) { model.requestCloseTab(tab.id) }
                .disabled(!closable)
        }
    }

    private func startRenaming() {
        draft = tab.title
        renaming = tab.id
    }

    private func commit() {
        model.renameTab(tab.id, to: draft)
        renaming = nil
    }
}

struct PaneArea: View {
    private struct ActiveSplitDrag {
        var tabID: UUID
        var path: [Int]
        var ratio: Double
    }

    @Environment(AppModel.self) private var model
    let tabID: UUID?
    private let plusWidth = 110.0
    @State private var activeSplitDrag: ActiveSplitDrag?

    var body: some View {
        let gap = AppModel.paneGap
        let baseTree = model.layout(ofTab: tabID)
        let effectiveTabID = tabID ?? model.selectedTabID
        let tree: PaneLayout? = {
            guard let baseTree else { return nil }
            if let drag = activeSplitDrag, drag.tabID == effectiveTabID {
                return baseTree.settingRatio(drag.ratio, at: drag.path)
            }
            return baseTree
        }()
        let expanded = model.state.expandedSessionID.flatMap { tree?.contains($0) == true ? $0 : nil }
        HStack(spacing: gap) {
            if let layout = expanded.map(PaneLayout.pane) ?? tree {
                GeometryReader { geo in
                    let rect = PaneRect(x: 0, y: 0, width: geo.size.width, height: geo.size.height)
                    let frames = layout.frames(in: rect, gap: gap)
                    ZStack(alignment: .topLeading) {
                        ForEach(layout.paneIDs, id: \.self) { id in
                            if let record = model.record(id), let frame = frames[id] {
                                SessionCard(record: record, expanded: expanded == id, multiplePanes: layout.isSplit)
                                    .frame(width: frame.width, height: frame.height)
                                    .offset(x: frame.x, y: frame.y)
                            }
                        }
                        ForEach(layout.dividers(in: rect, gap: gap), id: \.path) { divider in
                            SplitHandle(
                                divider: divider,
                                tabID: effectiveTabID,
                                onDragChanged: { ratio in
                                    guard let id = effectiveTabID else { return }
                                    activeSplitDrag = ActiveSplitDrag(tabID: id, path: divider.path, ratio: ratio)
                                },
                                onDragEnded: { finalRatio in
                                    defer { activeSplitDrag = nil }
                                    guard let id = effectiveTabID else { return }
                                    model.setSplitRatio(finalRatio, at: divider.path, inTab: id)
                                },
                                onDragCancelled: {
                                    if activeSplitDrag?.path == divider.path {
                                        activeSplitDrag = nil
                                    }
                                }
                            )
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .coordinateSpace(.named(SplitHandle.space))
                    .onChange(of: geo.size, initial: true) { _, size in model.workspaceSize = size }
                }
            } else if !model.isDraggingTask {
                EmptyWorkspace()
            }
            if model.isDraggingTask {
                NewSessionTile()
                    .frame(width: tree == nil ? nil : plusWidth)
            }
        }
        .background(ArtelTheme.workspace)
        .onChange(of: tabID) { _, _ in activeSplitDrag = nil }
    }
}

private struct EmptyWorkspace: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let hidden = model.selectedTab?.terminalPanel?.hidden == true
        let noProjects = model.state.projects.isEmpty
        VStack(spacing: 16) {
            Image(systemName: noProjects ? "folder.badge.plus" : "rectangle.split.2x1")
                .font(.system(size: 30, weight: .light)).foregroundStyle(ArtelTheme.muted)
            if noProjects {
                Text("Add a project to get started").font(.title3.weight(.semibold))
                Button("Choose Folder…") { ProjectPicker.present(model) }
            } else {
                Text(hidden ? "Quick terminal hidden" : "Start a session or drop a task here")
                    .font(.title3.weight(.semibold))
                HStack(spacing: 10) {
                    Button("New Session…") {
                        model.newSessionRequest = NewSessionRequest(projectID: model.currentProject?.id ?? model.focusedProjectID)
                    }
                    .disabled(!model.isReady)
                    Button(hidden ? "Show Terminal" : "New Terminal") {
                        if hidden { model.toggleTerminalPanel() }
                        else { model.splitWithTerminal(nil) }
                    }
                    .disabled(!hidden && !model.canOpenTerminal)
                }
            }
        }
        .buttonStyle(OutlineButtonStyle())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(FolderDropModifier())
    }
}

private struct SplitHandle: View {
    static let space = "panes"
    @Environment(AppModel.self) private var model
    let divider: PaneDivider
    let tabID: UUID?
    let onDragChanged: (Double) -> Void
    let onDragEnded: (Double) -> Void
    let onDragCancelled: () -> Void
    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        let r = divider.rect
        let horizontal = divider.axis == .horizontal
        let slop = 3.0
        Rectangle()
            .fill(hovering || dragging ? ArtelTheme.accent : ArtelTheme.hairlineStrong)
            .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            .frame(width: horizontal ? r.width + slop * 2 : r.width, height: horizontal ? r.height : r.height + slop * 2)
            .contentShape(Rectangle())
            .offset(x: horizontal ? r.x - slop : r.x, y: horizontal ? r.y : r.y - slop)
            .onHover { inside in
                guard hovering != inside else { return }
                hovering = inside
                let cursor: NSCursor = horizontal ? .resizeLeftRight : .resizeUpDown
                if inside { cursor.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovering {
                    hovering = false
                    NSCursor.pop()
                }
                if dragging {
                    dragging = false
                    onDragCancelled()
                }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    dragging = true
                    let position = horizontal ? value.location.x : value.location.y
                    let ratio = PaneLayout.ratio(for: position, in: divider.container, axis: divider.axis,
                                                 gap: AppModel.paneGap, minimum: horizontal ? 220 : 120)
                    onDragChanged(ratio)
                }
                .onEnded { value in
                    dragging = false
                    let position = horizontal ? value.location.x : value.location.y
                    let ratio = PaneLayout.ratio(for: position, in: divider.container, axis: divider.axis,
                                                 gap: AppModel.paneGap, minimum: horizontal ? 220 : 120)
                    onDragEnded(ratio)
                })
            .onTapGesture(count: 2) {
                guard let tabID = tabID ?? model.selectedTabID else { return }
                onDragCancelled()
                model.setSplitRatio(0.5, at: divider.path, inTab: tabID)
            }
            .help("Drag to resize; double-click to split evenly")
            .accessibilityHidden(true)
    }
}

struct NewSessionTile: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        Button {
            model.newSessionRequest = NewSessionRequest(projectID: model.focusedProjectID)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.largeTitle.weight(.light))
                Text(model.state.projects.isEmpty ? "Add a project first"
                     : targeted ? "Launch the task in a new session" : "Drop a task\ninto a new session")
                    .font(.callout)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(hovering || targeted ? .primary : .secondary)
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(targeted ? .regular.tint(Color.accentColor.opacity(0.35)).interactive() : .regular.interactive(),
                         in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(style: StrokeStyle(lineWidth: targeted ? 2.5 : 1.5, dash: [6, 4]))
                    .foregroundStyle(hovering || targeted ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.state.projects.isEmpty || !model.isReady)
        .onHover { hovering = $0 }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.compactMap(DragPayload.taskID(from:)).first else { return false }
            model.requestLaunch(taskID: id, intoSession: nil)
            return true
        } isTargeted: { targeted = $0 }
    }
}
