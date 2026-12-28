import Foundation

public struct TaskDraft: Equatable, Sendable {
    public var projectID: UUID
    public var title: String
    public var body: String
    public var model: String?
    public var agent: String
    public var stagedAttachmentsDir: URL?

    public init(project: Project, title: String = "", body: String = ArtelTask.bodyTemplate(),
                agent: String = ClaudeCodeAgent.id, stagedAttachmentsDir: URL? = nil) {
        projectID = project.id
        self.title = title
        self.body = body
        model = project.defaultModel(for: agent)
        self.agent = agent
        self.stagedAttachmentsDir = stagedAttachmentsDir
    }

    public var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedBody: String { body.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var effectiveTitle: String {
        if !trimmedTitle.isEmpty { return trimmedTitle }
        return NoTaskStore.title(from: trimmedBody) ?? ""
    }
    public var canCreate: Bool { !effectiveTitle.isEmpty }

    public mutating func switchProject(to new: Project, from old: Project?) {
        guard new.id != projectID else { return }
        projectID = new.id
        if model == old?.defaultModel(for: agent) { model = new.defaultModel(for: agent) }
    }
}

extension TaskStore {
    public static func create(_ draft: TaskDraft, project: Project, existing: [ArtelTask],
                              now: Date = Date()) throws -> ArtelTask {
        let task = try create(project: project, title: draft.effectiveTitle, existing: existing, body: draft.body,
                              model: draft.model, agent: draft.agent, now: now)
        if let stagedDir = draft.stagedAttachmentsDir {
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: stagedDir, includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles])) ?? []
            if !files.isEmpty {
                try fm.createDirectory(at: task.attachmentsDir, withIntermediateDirectories: true)
                for file in files {
                    let target = task.attachmentsDir.appendingPathComponent(file.lastPathComponent)
                    if !fm.fileExists(atPath: target.path) {
                        try fm.copyItem(at: file, to: target)
                    }
                }
            }
        }
        return task
    }
}
