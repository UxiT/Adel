import ArtelCore
import AppKit
import SwiftUI

enum Islands {
    static let hover = ArtelTheme.hover
    static let selection = ArtelTheme.selection
    static let control = ArtelTheme.hairlineStrong
}

struct CompactableLabel: View {
    let title: String
    let systemImage: String
    let compact: Bool

    var body: some View {
        if compact {
            Label(title, systemImage: systemImage).labelStyle(.iconOnly)
        } else {
            Label(title, systemImage: systemImage).labelStyle(.titleAndIcon)
        }
    }
}

struct OutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OutlineButton(configuration: configuration)
    }

    private struct OutlineButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? Islands.control : hovering ? Islands.hover : .clear))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Islands.control))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 26
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        IconButton(configuration: configuration, size: size, on: on)
    }

    private struct IconButton: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        let on: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .frame(minWidth: size, minHeight: size)
                .background(RoundedRectangle(cornerRadius: 6).fill(
                    configuration.isPressed ? Islands.control : on ? Islands.selection : hovering ? Islands.hover : .clear))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.4)
                .onHover { hovering = $0 }
        }
    }
}

let trafficLightsWidth: CGFloat = 78

struct WindowDragArea: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .onTapGesture(count: 2) { model.mainWindow?.performZoom(nil) }
    }
}

struct PanelHeader: View {
    @Environment(AppModel.self) private var model
    @Binding var visible: Bool

    var body: some View {
        HStack(spacing: 4) {
            if model.section != .workspace {
                Text(model.section.title).font(.headline).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.section == .workspace {
                WorkspaceLaunchMenu()
                AgentSessionsOptionsMenu()
            }
            SidebarToggle(visible: $visible)
        }
        .padding(.leading, trafficLightsWidth)
        .padding(.trailing, 10)
        .frame(maxHeight: .infinity)
        .background(WindowDragArea())
    }
}

struct SidebarToggle: View {
    @Binding var visible: Bool

    var body: some View {
        Button { visible.toggle() } label: {
            Label(visible ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left")
        }
        .buttonStyle(IconButtonStyle())
        .help("Toggle sidebar (⌃⌘S)")
    }
}

private struct SectionSwitcher: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                let selected = model.section == section
                Button { model.section = section } label: {
                    Label(section.title, systemImage: section.symbol)
                        .foregroundStyle(selected ? Color.primary : ArtelTheme.muted)
                }
                .buttonStyle(IconButtonStyle(size: 30, on: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("\(section.title) (⌥⌘\(index + 1))")
            }
            Spacer(minLength: 0)
            if model.section != .workspace {
                WorkspaceLaunchMenu()
            }
            Button { openSettings() } label: { Label("Settings", systemImage: "gearshape") }
                .buttonStyle(IconButtonStyle(size: 30))
                .help("Settings (⌘,)")
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
    }
}

struct ToolPanel: View {
    @Environment(AppModel.self) private var model
    var searchFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.section {
            case .workspace:
                ProjectTree(mode: .agentSessions, searchFocused: searchFocused)
                if model.state.settings.limits.enabled {
                    SidebarLimits()
                }
            case .tasks:
                TasksPanelActions(searchFocused: searchFocused)
                    .padding(12)
                ProjectTree(mode: .tasks)
            case .projects:
                ViewThatFits(in: .horizontal) {
                    ProjectsPanelActions(compact: false)
                    ProjectsPanelActions(compact: true)
                }
                .lineLimit(1)
                .padding(12)
                ProjectsList()
            case .agents:
                AgentsPanel()
            }
            SectionSwitcher()
        }
        .focusEffectDisabled()
    }
}

private struct ProjectsPanelActions: View {
    @Environment(AppModel.self) private var model
    let compact: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 2) {
            Button { ProjectPicker.present(model) } label: {
                CompactableLabel(title: "Add Folder", systemImage: "folder.badge.plus", compact: compact).fixedSize()
            }
            .buttonStyle(OutlineButtonStyle())
            .help("Add a project (⇧⌘O), or drag a folder from Finder")
            Spacer(minLength: 8)
            if let id = model.docsProjectID, let project = model.project(id) {
                Button { model.showsProjectFiles.toggle() } label: {
                    Label("Files", systemImage: "list.bullet.indent")
                }
                .buttonStyle(IconButtonStyle(on: model.showsProjectFiles))
                .help(model.showsProjectFiles ? "Back to documentation" : "Show project files")
                .accessibilityAddTraits(model.showsProjectFiles ? .isSelected : [])
                Button { model.openInEditor(projectID: project.id, root: project.url) } label: {
                    Label("Open Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(IconButtonStyle())
                .help("Open the project in a code editor")
                Button { NSWorkspace.shared.activateFileViewerSelecting([project.url]) } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                .buttonStyle(IconButtonStyle())
                .help("Show the project folder in Finder")
                Button { model.projectSettingsID = project.id } label: { Label("Project Settings", systemImage: "gearshape") }
                    .buttonStyle(IconButtonStyle())
                    .help("Project settings")
            }
        }
    }
}

private struct TasksPanelActions: View {
    @Environment(AppModel.self) private var model
    var searchFocused: FocusState<Bool>.Binding

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Tasks", text: $model.taskFilter.search)
                    .textFieldStyle(.plain)
                    .focused(searchFocused)
                if !model.taskFilter.search.isEmpty {
                    Button { model.taskFilter.search = "" } label: {
                        Label("Clear", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Islands.control))
            FilterMenu()
                .menuStyle(.button)
                .buttonStyle(IconButtonStyle(size: 28))
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.state.projects.isEmpty)
        }
    }
}

private struct WorkspaceLaunchMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Button("New Session…") {
                model.newSessionRequest = NewSessionRequest(projectID: model.currentProject?.id)
            }
            .disabled(model.state.projects.isEmpty || !model.isReady)
            Button("New Terminal") { model.splitWithTerminal(nil) }
                .disabled(!model.canOpenTerminal)
            Menu("New Terminal with Profile") {
                ForEach(model.state.settings.terminalProfiles.items) { profile in
                    Button(profile.name) { model.splitWithTerminal(nil, profileID: profile.id) }
                        .disabled(!model.canOpenTerminal)
                }
                Divider()
                ManageTerminalProfiles()
            }
            Divider()
            Button("New Task…") { model.requestNewTask() }.disabled(model.state.projects.isEmpty)
            Button("Add Project…") { ProjectPicker.present(model) }
            if !model.state.projects.isEmpty {
                Divider()
                ForEach(model.state.projects) { project in
                    Menu(project.name) {
                        Button("New Session…") { model.newSessionRequest = NewSessionRequest(projectID: project.id) }
                            .disabled(!model.isReady)
                        Button("New Terminal") { model.startTerminal(project: project) }
                            .disabled(!model.canOpenTerminal)
                    }
                }
            }
        } label: {
            Label("New", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(IconButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("New session, terminal, task or project")
    }
}

private struct AgentSessionsOptionsMenu: View {
    @AppStorage(ProjectTree.showTasksKey) private var showTasks = true
    @AppStorage(ProjectTree.showArchivesKey) private var showArchives = true
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Toggle("Show Tasks Without a Session", isOn: $showTasks)
            Toggle("Show Archived Sessions", isOn: $showArchives)
            Divider()
            Button("Expand All") { model.expandAllSidebar() }
            Button("Collapse All") { model.collapseAllSidebar() }
        } label: {
            Label("Options", systemImage: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(IconButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Panel options")
    }
}

struct PanelResizeHandle: View {
    @Binding var width: Double
    @Binding var liveWidth: Double?
    var current: Double
    var range: ClosedRange<Double>
    @State private var start: Double?
    @State private var hovering = false

    var body: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { inside in
                guard hovering != inside else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovering {
                    hovering = false
                    NSCursor.pop()
                }
                if let finalWidth = liveWidth {
                    width = finalWidth
                    liveWidth = nil
                }
                start = nil
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let base = start ?? current
                    start = base
                    liveWidth = min(range.upperBound, max(range.lowerBound, base + value.translation.width))
                }
                .onEnded { value in
                    if let base = start {
                        width = min(range.upperBound, max(range.lowerBound, base + value.translation.width))
                    } else if let finalWidth = liveWidth {
                        width = finalWidth
                    }
                    liveWidth = nil
                    start = nil
                })
    }
}

extension AppModel {
    var currentProject: Project? {
        if let id = docsProjectID, let p = project(id) { return p }
        return focusedProjectID.flatMap(project)
    }

    func selectCurrentProject(_ id: UUID) {
        guard id != docsProjectID else { return }
        docsProjectID = id
        docsPath = nil
        docsSearch = ""
    }

    func noTasks(of project: Project) -> [ArtelTask] {
        visibleNoTasks(of: project).sorted { $0.updated > $1.updated }
    }
}
