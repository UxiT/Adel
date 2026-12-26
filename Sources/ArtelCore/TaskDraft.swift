import Foundation

public struct TaskDraft: Equatable, Sendable {
    public var projectID: UUID
    public var title: String
    public var body: String
    public var model: String?
    public var agent: String

    public init(project: Project, title: String = "", body: String = ArtelTask.bodyTemplate(),
                agent: String = ClaudeCodeAgent.id) {
        projectID = project.id
        self.title = title
        self.body = body
        model = project.defaultModel(for: agent)
        self.agent = agent
    }

    public var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var canCreate: Bool { !trimmedTitle.isEmpty }

    public mutating func switchProject(to new: Project, from old: Project?) {
        guard new.id != projectID else { return }
        projectID = new.id
        if model == old?.defaultModel(for: agent) { model = new.defaultModel(for: agent) }
    }
}

extension TaskStore {
    public static func create(_ draft: TaskDraft, project: Project, existing: [ArtelTask],
                              now: Date = Date()) throws -> ArtelTask {
        try create(project: project, title: draft.trimmedTitle, existing: existing, body: draft.body,
                   model: draft.model, agent: draft.agent, now: now)
    }
}
