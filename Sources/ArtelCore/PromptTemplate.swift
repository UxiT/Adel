import Foundation

public enum PromptTemplate {
    public static func render(_ template: String, _ values: [String: String]) -> String {
        var text = template
        while let open = text.range(of: #"\{\{#([a-z_]+)\}\}"#, options: .regularExpression) {
            let key = String(text[open].dropFirst(3).dropLast(2))
            guard let close = text.range(of: "{{/\(key)}}", range: open.upperBound..<text.endIndex) else {
                text.removeSubrange(open)
                continue
            }
            let inner = String(text[open.upperBound..<close.lowerBound])
            let keep = !(values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            text.replaceSubrange(open.lowerBound..<close.upperBound, with: keep ? inner : "")
        }
        var out = ""
        var rest = text[...]
        while let start = rest.range(of: "{{") {
            out += rest[..<start.lowerBound]
            guard let end = rest.range(of: "}}", range: start.upperBound..<rest.endIndex) else {
                out += rest[start.lowerBound...]
                rest = ""
                break
            }
            let key = rest[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces)
            out += values[key] ?? ""
            rest = rest[end.upperBound...]
        }
        out += rest
        while out.contains("\n\n\n") { out = out.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static let frameKeys: [(key: String, description: String)] = [
        ("task_id", "task id, e.g. ADEL-12"),
        ("title", "task title"),
        ("project", "project name"),
        ("worktree", "path to the task's worktree (empty when the task runs in the project)"),
        ("branch", "branch of the task's worktree"),
        ("task_dir", "task folder (task.md, attachments/)"),
        ("task_body", "task text"),
    ]

    public static let defaultFrame = """
    Task {{task_id}} "{{title}}" of project {{project}}.
    {{#worktree}}The working directory is the task's git worktree ({{worktree}}, branch {{branch}}). Change code only here.{{/worktree}}
    The task's files (attachments/...) are in {{task_dir}}; don't edit task.md.

    {{task_body}}
    """

    public static let obsoleteKeys = ["base", "iteration", "stage", "reason", "stage_instructions"]

    public static func isObsolete(_ frame: String) -> Bool {
        obsoleteKeys.contains { frame.contains("{{\($0)}}") || frame.contains("{{#\($0)}}") } || frame.contains("mcp__aide")
    }
}
