import ArtelCore
import SwiftUI

struct TaskLaunchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: TaskLaunchRequest

    @State private var chosenAgentID = ClaudeCodeAgent.id
    @State private var chosenModel: String?
    @State private var customModel = ""
    @State private var permissionMode = "auto"
    @State private var saveSettings = true
    @State private var clearContext = true
    @State private var splitAxis: SplitAxis?
    @State private var initialized = false
    @AppStorage("launch.useWorktree") private var useWorktree = false

    private let customTag = LaunchPickers.customModel

    var body: some View {
        if let task = model.task(request.taskID) {
            let project = model.project(task.projectID)
            let agent = model.agent(forID: chosenAgentID, projectID: task.projectID)
            let target = request.sessionID.flatMap { model.record($0) }
            let otherTask = target.map {
                $0.taskID != task.taskID || $0.projectID != task.projectID || $0.agentID != chosenAgentID
            } ?? false
            let isGit = project.map(model.isGitRepository) ?? false
            let resolvedModel: String? = chosenModel == customTag
                ? customModel.trimmingCharacters(in: .whitespaces)
                : chosenModel
            let changedFromTask = chosenAgentID != task.agent || resolvedModel != task.model
            let canLaunch = (chosenModel != customTag || !customModel.trimmingCharacters(in: .whitespaces).isEmpty)
                && model.agentPath(for: chosenAgentID, projectID: task.projectID) != nil
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Launch \(task.taskID)").font(WindowMetrics.heading)
                    Text(task.title).foregroundStyle(.secondary).lineLimit(2)
                    Text(target.map { "Into session “\($0.name)”" } ?? "Into a new session")
                        .font(.callout)
                }

                Form {
                    WindowPicker(title: "Agent", selection: $chosenAgentID,
                                 options: model.enabledAgents(for: task.projectID).map {
                                     .init(value: $0.agentID, title: $0.displayName)
                                 }, showsLabel: true)
                    WindowPicker(title: "Model", selection: $chosenModel, options: agent.models.map {
                        .init(value: $0.id, title: $0.title)
                    } + [.init(value: customTag, title: "Other…", divider: true)], showsLabel: true)
                    if chosenModel == customTag {
                        WindowField("Model ID", text: $customModel)
                    }
                    WindowPicker(title: "Permissions", selection: $permissionMode, options: agent.permissionModes.map {
                        .init(value: $0, title: permissionTitle($0))
                    }, showsLabel: true)
                    if changedFromTask {
                        Toggle("Save Agent and Model in Task", isOn: $saveSettings)
                    }

                    if let worktree = task.worktree {
                        LabeledContent("Worktree") {
                            Text(worktree).font(.caption.monospaced()).lineLimit(2).truncationMode(.middle)
                        }
                    } else if isGit {
                        Toggle("Separate Git Worktree", isOn: $useWorktree)
                        Text(useWorktree
                             ? "The agent works in a copy of the project on branch \(WorktreeLayout.branch(for: task)). You merge it yourself."
                             : "The agent works directly in the project's working copy.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Working Folder", value: "Project folder")
                        Text("The project isn't a git repository, so a separate worktree isn't available.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    if target == nil && model.layout(ofTab: model.selectedTabID) != nil {
                        WindowPicker(title: "Split", selection: $splitAxis, options: [
                            .init(value: nil, title: "Auto split"),
                            .init(value: .horizontal, title: "Split right"),
                            .init(value: .vertical, title: "Split below")
                        ], showsLabel: true)
                    }

                    if let target {
                        Toggle("Clear Previous Session Context", isOn: otherTask ? .constant(true) : $clearContext)
                            .disabled(otherTask)
                        if otherTask {
                            Label(
                                "The session is currently attached to \(target.taskID.map { "task \($0)" } ?? "work without a task") (\(model.project(target.projectID)?.name ?? "")). Its context will be cleared and the agent will restart in the working directory of task \(task.taskID).",
                                systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(ArtelTheme.amber)
                        }
                    }
                }
                .windowForm()

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    let needsNetwork = model.state.settings.network.mode(for: agent.agentID, base: agent.baseAgentID) == .undecided
                    Button(needsNetwork ? "Set Up Network…" : "Launch") {
                        guard model.checkNetwork(for: agent) else { return }
                        model.launch(request, agentID: chosenAgentID, model: resolvedModel,
                                     hasExplicitModel: true,
                                     permissionMode: permissionMode,
                                     saveModel: saveSettings,
                                     clearContext: otherTask || clearContext,
                                     useWorktree: isGit && useWorktree,
                                     placement: PanePlacement(axis: splitAxis))
                        dismiss()
                    }
                    .buttonStyle(WindowButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canLaunch)
                }
            }
            .padding(WindowMetrics.sheetInset)
            .frame(width: 520)
            .onAppear {
                if model.isKnownAgent(task.agent, projectID: task.projectID),
                   model.agentPath(for: task.agent, projectID: task.projectID) != nil {
                    chosenAgentID = task.agent
                } else {
                    chosenAgentID = model.suggestedAgentID
                }
                applyAgentDefaults(for: task, preserveTaskModel: true)
                DispatchQueue.main.async { initialized = true }
            }
            .onChange(of: chosenAgentID) { _, _ in
                guard initialized else { return }
                applyAgentDefaults(for: task, preserveTaskModel: false)
            }
        } else {
            Text("Task not found").padding(40)
        }
    }

    private func applyAgentDefaults(for task: ArtelTask, preserveTaskModel: Bool) {
        let project = model.project(task.projectID)
        let agent = model.agent(forID: chosenAgentID, projectID: task.projectID)
        permissionMode = agent.permissionMode(for: agent.defaultPermissionMode ?? project?.permissionMode ?? "auto")
        let preset: String? = (preserveTaskModel && chosenAgentID == task.agent && !(task.model ?? "").isEmpty)
            ? task.model
            : (project?.defaultModel(for: chosenAgentID) ?? model.defaultModel(for: chosenAgentID, projectID: task.projectID))
        if let preset, !agent.models.contains(where: { $0.id == preset }) {
            chosenModel = customTag
            customModel = preset
        } else {
            chosenModel = preset
            customModel = ""
        }
    }
}

struct DoneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: DoneRequest
    @State private var stopSessions = true
    @State private var removeWorktree = false
    @State private var deleteBranch = false

    var body: some View {
        if let task = model.task(request.taskID) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Close \(task.taskID)?").font(WindowMetrics.heading)
                Text(task.title).foregroundStyle(.secondary)
                Toggle("Stop Task Sessions", isOn: $stopSessions)
                    .disabled(model.sessions(for: task).isEmpty)
                if task.worktree != nil {
                    Toggle("Delete Worktree", isOn: $removeWorktree)
                    Toggle("Delete Branch \(task.branch ?? "")", isOn: $deleteBranch)
                        .disabled(!removeWorktree || task.branch == nil)
                        .padding(.leading, 18)
                        .help("Only if the branch is already merged: git won't delete an unmerged branch")
                    Text("Adel doesn't merge the branch for you. Uncommitted changes in the worktree will be lost.")
                        .font(.caption).foregroundStyle(ArtelTheme.amber)
                        .opacity(removeWorktree ? 1 : 0)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Close Task") {
                        model.closeTask(task, stopSessions: stopSessions, removeWorktree: removeWorktree,
                                        deleteBranch: removeWorktree && deleteBranch)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(WindowMetrics.sheetInset)
            .frame(width: 460)
        }
    }
}

struct CommitSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: CommitRequest
    @State private var message: String
    @FocusState private var editing: Bool

    init(request: CommitRequest) {
        self.request = request
        _message = State(initialValue: request.message)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.doc")
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .accessibilityHidden(true)
                Text("Commit changes")
                    .font(WindowMetrics.heading)
                    .fixedSize()
                Spacer(minLength: 12)
                if let project = model.project(request.projectID) {
                    Text(project.name)
                        .foregroundStyle(ArtelTheme.workspaceSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(project.path)
                }
            }
            .sheetHeader()
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                CommitFileList(preview: request.preview)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Commit message")
                        .font(WindowMetrics.label)
                        .foregroundStyle(ArtelTheme.workspaceSecondary)
                    TextField("Commit message", text: $message, axis: .vertical)
                        .textFieldStyle(WindowFieldStyle(focused: editing))
                        .lineLimit(1...4)
                        .focused($editing)
                        .focusEffectDisabled()
                }
            }
            .padding(.horizontal, WindowMetrics.sheetInset)
            .padding(.vertical, 16)
            Divider()
            actions
        }
        .font(.system(size: 13))
        .frame(width: 560)
        .background(ArtelTheme.workspace)
        .onAppear { editing = true }
    }

    private var actions: some View {
        let empty = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Text("Only changes in \(request.preview.taskDir)/ will be committed.")
                .font(.system(size: 12))
                .foregroundStyle(ArtelTheme.workspaceMuted)
            Spacer(minLength: 8)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button {
                model.performCommit(request, message: message)
            } label: {
                HStack(spacing: 7) {
                    Text("Commit").fontWeight(.medium)
                    Image(systemName: "return")
                        .font(.system(size: 10, weight: .medium))
                        .opacity(0.7)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(WindowButtonStyle(prominent: true))
            .keyboardShortcut(.defaultAction)
            .disabled(empty)
        }
        .padding(.horizontal, WindowMetrics.sheetInset)
        .padding(.vertical, 13)
        .background(ArtelTheme.paneHeader)
    }
}

private struct CommitFileList: View {
    let preview: TaskCommitPreview
    private let rowHeight: CGFloat = 28

    var body: some View {
        let count = preview.files.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "folder").accessibilityHidden(true)
                Text(preview.directory)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(preview.directory)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                Text(count == 1 ? "1 file" : "\(count) files")
                    .foregroundStyle(ArtelTheme.workspaceMuted)
                    .fixedSize()
            }
            .foregroundStyle(ArtelTheme.workspaceSecondary)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(ArtelTheme.paneHeader)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(preview.files.indices, id: \.self) { index in
                        row(preview.files[index])
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: rowHeight * CGFloat(min(count, 7)))
            .padding(.vertical, 4)
        }
        .font(.system(size: 12))
        .windowBorder()
    }

    private func row(_ file: TaskCommitPreview.File) -> some View {
        let tint: Color = switch file.status.first {
        case "A", "?": ArtelTheme.emerald
        case "D", "U": ArtelTheme.crimson
        case "R", "C": ArtelTheme.sky
        default: ArtelTheme.amber
        }
        return HStack(spacing: 9) {
            Text(file.status)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .frame(width: 18, height: 17)
                .background(tint.opacity(0.12))
            if let previous = file.previousPath {
                pathLabel(previous)
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 10))
                    .foregroundStyle(ArtelTheme.workspaceMuted)
            }
            pathLabel(file.path)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
        .contentShape(Rectangle())
        .help(file.line)
        .contextMenu {
            Button("Copy Path") { copyToPasteboard(file.path) }
            Button("Copy All Changes") { copyToPasteboard(preview.files.map(\.line).joined(separator: "\n")) }
        }
    }

    private func pathLabel(_ path: String) -> some View {
        Text(preview.displayPath(path))
            .font(.system(size: 12, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }
}
