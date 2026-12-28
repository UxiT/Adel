import ArtelCore
import SwiftUI

struct TemplateSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var which = Which.prompt
    @State private var preview = false
    @State private var frameDraft = PromptTemplate.defaultFrame
    @State private var taskDraft = ArtelTask.bodyTemplate()
    @State private var frameSaveTask: Task<Void, Never>?
    @State private var taskSaveTask: Task<Void, Never>?

    enum Which: String, CaseIterable, Identifiable {
        case prompt = "Agent Prompt"
        case task = "New Task"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WindowSegments(selection: $which, options: Which.allCases.map { ($0, $0.rawValue) })

            switch which {
            case .prompt: promptEditor
            case .task: taskEditor
            }
        }
        .frame(minHeight: 520)
        .onAppear {
            frameDraft = model.state.settings.promptFrame ?? PromptTemplate.defaultFrame
            taskDraft = model.state.settings.taskTemplate ?? ArtelTask.bodyTemplate()
        }
        .onChange(of: model.state.settings.promptFrame) { _, updated in
            guard frameSaveTask == nil else { return }
            let next = updated ?? PromptTemplate.defaultFrame
            if frameDraft != next { frameDraft = next }
        }
        .onChange(of: model.state.settings.taskTemplate) { _, updated in
            guard taskSaveTask == nil else { return }
            let next = updated ?? ArtelTask.bodyTemplate()
            if taskDraft != next { taskDraft = next }
        }
        .onDisappear {
            flushPendingSaves()
        }
        .adelSheet(isPresented: $preview) { PromptPreview(frame: frameDraft) }
    }

    private var frameBinding: Binding<String> {
        Binding(
            get: { frameDraft },
            set: { newValue in
                guard frameDraft != newValue else { return }
                frameDraft = newValue
                scheduleFrameCommit(newValue)
            }
        )
    }

    private var taskBinding: Binding<String> {
        Binding(
            get: { taskDraft },
            set: { newValue in
                guard taskDraft != newValue else { return }
                taskDraft = newValue
                scheduleTaskCommit(newValue)
            }
        )
    }

    private func scheduleFrameCommit(_ value: String) {
        frameSaveTask?.cancel()
        frameSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            commitFrame(value)
        }
    }

    private func scheduleTaskCommit(_ value: String) {
        taskSaveTask?.cancel()
        taskSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            commitTask(value)
        }
    }

    private func commitFrame(_ value: String) {
        frameSaveTask?.cancel()
        frameSaveTask = nil
        let stored = value == PromptTemplate.defaultFrame ? nil : value
        if model.state.settings.promptFrame != stored {
            model.state.settings.promptFrame = stored
        }
    }

    private func commitTask(_ value: String) {
        taskSaveTask?.cancel()
        taskSaveTask = nil
        let stored = value == ArtelTask.bodyTemplate() ? nil : value
        if model.state.settings.taskTemplate != stored {
            model.state.settings.taskTemplate = stored
        }
    }

    private func flushPendingSaves() {
        if frameSaveTask != nil { commitFrame(frameDraft) }
        if taskSaveTask != nil { commitTask(taskDraft) }
    }

    private var promptEditor: some View {
        let missing = ["task_body"].filter { !frameDraft.contains("{{\($0)}}") }
        return VStack(alignment: .leading, spacing: 8) {
            Text("The first message sent to the agent when a task launches.")
                .font(.caption).foregroundStyle(.secondary)
            MarkdownEditor(text: frameBinding).frame(minHeight: 260)
            if !missing.isEmpty {
                Label("\(missing.map { "{{\($0)}}" }.joined(separator: ", ")) is missing — the agent won't get the task text.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(ArtelTheme.amber)
            }
            DisclosureGroup("Placeholders") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(PromptTemplate.frameKeys, id: \.key) { item in
                        HStack(alignment: .firstTextBaseline) {
                            Text("{{\(item.key)}}").font(.caption.monospaced()).textSelection(.enabled)
                                .frame(width: 170, alignment: .leading)
                            Text(item.description).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("{{#key}}…{{/key}} — the block is included in the prompt only if the value isn't empty (e.g. {{#worktree}}).")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
                .padding(.top, 4)
            }
            .font(.callout)
            HStack {
                Button("Preview…") { preview = true }
                Spacer()
                Button("Reset to Default") {
                    frameDraft = PromptTemplate.defaultFrame
                    commitFrame(frameDraft)
                }
                .disabled(frameDraft == PromptTemplate.defaultFrame)
            }
        }
    }

    private var taskEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Optional text every new task starts with. Leave empty for a blank prompt.")
                .font(.caption).foregroundStyle(.secondary)
            MarkdownEditor(text: taskBinding).frame(minHeight: 320)
            HStack {
                Button("Insert Structured Template") {
                    taskDraft = ArtelTask.structuredBodyTemplate
                    commitTask(taskDraft)
                }
                .disabled(taskDraft == ArtelTask.structuredBodyTemplate)
                Spacer()
                Button("Reset to Blank") {
                    taskDraft = ArtelTask.bodyTemplate()
                    commitTask(taskDraft)
                }
                .disabled(taskDraft == ArtelTask.bodyTemplate())
            }
        }
    }
}

struct PromptPreview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let frame: String
    @State private var withWorktree = false

    var body: some View {
        let (task, project) = sample
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Preview — \(task.taskID)").font(.headline)
                Spacer()
                Toggle("With worktree", isOn: $withWorktree)
            }
            ScrollView {
                Text(TaskPrompt.build(task: task, project: project,
                                      worktree: withWorktree ? (task.worktree ?? "/…/worktrees/\(task.taskID)") : nil,
                                      frame: frame))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(ArtelTheme.surface)
            .windowBorder()
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
        .frame(width: 640, height: 560)
    }

    private var sample: (ArtelTask, Project) {
        if let t = model.selectedTask, let p = model.project(t.projectID) {
            var task = t
            if task.branch == nil { task.branch = WorktreeLayout.branch(for: t) }
            return (task, p)
        }
        let p = model.state.projects.first ?? Project(name: "example", path: "/tmp/example")
        var t = ArtelTask(projectID: p.id, directory: p.url.appendingPathComponent(".artel/tasks/\(p.taskPrefix)-1-primer"),
                         taskID: "\(p.taskPrefix)-1", title: "Example task", body: ArtelTask.bodyTemplate())
        t.branch = WorktreeLayout.branch(for: t)
        return (t, p)
    }
}
