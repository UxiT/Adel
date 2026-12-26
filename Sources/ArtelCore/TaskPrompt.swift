import Foundation

public enum TaskPrompt {
    public static func build(task: ArtelTask, project: Project, worktree: String?,
                             frame: String = PromptTemplate.defaultFrame) -> String {
        let values: [String: String] = [
            "task_id": task.taskID,
            "title": task.title,
            "project": project.name,
            "worktree": worktree ?? "",
            "branch": worktree == nil ? "" : (task.branch ?? ""),
            "task_dir": task.directory.path,
            "task_body": task.body.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        return PromptTemplate.render(frame, values)
    }
}
