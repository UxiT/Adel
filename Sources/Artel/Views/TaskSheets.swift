import ArtelCore
import SwiftUI

struct TaskLaunchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: TaskLaunchRequest

    @State private var chosenModel: String?
    @State private var customModel = ""
    @State private var saveModel = true
    @State private var clearContext = true
    @AppStorage("launch.useWorktree") private var useWorktree = false

    private let customTag = "__custom__"

    var body: some View {
        if let task = model.task(request.taskID) {
            let agent = model.agent(for: task)
            let target = request.sessionID.flatMap { model.record($0) }
            let otherTask = target.map {
                $0.taskID != task.taskID || $0.projectID != task.projectID || $0.agentID != task.agent
            } ?? false
            let needsModel = task.model == nil || task.model == ""
            let isGit = model.project(task.projectID).map(model.isGitRepository) ?? false
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Launch \(task.taskID)").font(.title3.bold())
                    Text(task.title).foregroundStyle(.secondary)
                    Text(target.map { "Into session “\($0.name)”" } ?? "Into a new session")
                        .font(.callout)
                }

                Form {
                    if needsModel {
                        Picker("Model", selection: $chosenModel) {
                            ForEach(agent.models) { m in Text(m.title).tag(m.id) }
                            Text("Other…").tag(Optional(customTag))
                        }
                        if chosenModel == customTag {
                            TextField("Model ID", text: $customModel)
                        }
                        Toggle("Save Model in Task", isOn: $saveModel)
                    } else {
                        LabeledContent("Model", value: task.model ?? "")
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

                    if let target {
                        Toggle("Clear Previous Session Context", isOn: otherTask ? .constant(true) : $clearContext)
                            .disabled(otherTask)
                        if otherTask {
                            Label(
                                "The session is currently attached to \(target.taskID.map { "task \($0)" } ?? "work without a task") (\(model.project(target.projectID)?.name ?? "")). Its context will be cleared and the agent will restart in the working directory of task \(task.taskID).",
                                systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .formStyle(.grouped)

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Launch") {
                        let m: String? = needsModel ? (chosenModel == customTag ? customModel.trimmingCharacters(in: .whitespaces) : chosenModel) : task.model
                        model.launch(request, model: m, saveModel: needsModel && saveModel,
                                     clearContext: otherTask || clearContext, useWorktree: isGit && useWorktree)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(needsModel && chosenModel == customTag && customModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 520)
            .onAppear {
                chosenModel = model.project(task.projectID)?.defaultModel(for: task.agent)
                    ?? model.defaultModel(for: task.agent, projectID: task.projectID)
            }
        } else {
            Text("Task not found").padding(40)
        }
    }
}

struct DoneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: DoneRequest
    @State private var stopSessions = true
    @State private var removeWorktree = false
    @State private var deleteBranch = false

    var body: some View {
        if let task = model.task(request.taskID) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Close \(task.taskID)?").font(.title3.bold())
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
                        .font(.caption).foregroundStyle(.orange)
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
            .padding(20)
            .frame(width: 460)
        }
    }
}

struct CommitSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: CommitRequest
    @State private var message: String
    @FocusState private var editing: Bool
    @State private var hoveringCommit = false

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
                    .font(.system(size: 14, weight: .semibold))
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
            .padding(.horizontal, 20)
            .frame(height: 48)
            .background(ArtelTheme.paneHeader)
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                CommitFileList(preview: request.preview)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Commit message")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ArtelTheme.workspaceSecondary)
                    TextField("Commit message", text: $message, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...4)
                        .focused($editing)
                        .focusEffectDisabled()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(ArtelTheme.paneHeader, in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(editing ? ArtelTheme.accent.opacity(0.75) : ArtelTheme.hairlineStrong)
                                .allowsHitTesting(false)
                        }
                }
            }
            .padding(.horizontal, 20)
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
                .buttonStyle(OutlineButtonStyle())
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
                .padding(.horizontal, 12)
                .frame(height: 28)
                .foregroundStyle(ArtelTheme.workspace)
                .background(Color.primary, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .disabled(empty)
            .opacity(empty ? 0.4 : hoveringCommit ? 0.86 : 1)
            .onHover { hoveringCommit = $0 }
        }
        .padding(.horizontal, 20)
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
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(ArtelTheme.hairlineStrong)
                .allowsHitTesting(false)
        }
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
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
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
