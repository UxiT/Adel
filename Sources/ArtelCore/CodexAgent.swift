import Foundation

public struct CodexAgent: CodingAgent {
    public static let id = "codex"
    public let displayName = "Codex CLI"
    public let executableName = "codex"
    public let models = [
        AgentModel(id: nil, title: "Default"),
        AgentModel(id: "gpt-6.3-astra", title: "GPT-6.3 Astra"),
        AgentModel(id: "gpt-6.2-sol", title: "GPT-6.2 Sol"),
        AgentModel(id: "gpt-6.2-astra", title: "GPT-6.2 Astra"),
        AgentModel(id: "gpt-6.1-sol", title: "GPT-6.1 Sol"),
        AgentModel(id: "gpt-5.5", title: "GPT-5.5"),
    ]
    public let permissionModes = ["auto", "read-only", "workspace-write"]

    public init() {}

    public static func nvmExecutable(in root: URL) -> String? {
        let fm = FileManager.default
        let versions = root.appendingPathComponent("versions/node")
        let preferred = (try? String(contentsOf: root.appendingPathComponent("alias/default"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "v" })
        let names = (try? fm.contentsOfDirectory(atPath: versions.path)) ?? []
        let sorted = names.filter { $0.hasPrefix("v") }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        let defaults = sorted.filter { name in
            guard let preferred, !preferred.isEmpty else { return false }
            return name == "v\(preferred)" || name.hasPrefix("v\(preferred).")
        }
        for name in defaults + sorted {
            let bin = versions.appendingPathComponent("\(name)/bin")
            let codex = bin.appendingPathComponent("codex").path
            if fm.isExecutableFile(atPath: codex), fm.isExecutableFile(atPath: bin.appendingPathComponent("node").path) {
                return codex
            }
        }
        return nil
    }

    public func command(for spec: LaunchSpec) -> [String] {
        var cmd = [spec.executable, "--no-daemon"] + Self.hookArguments(binary: AppPaths.hookBinary.path)
        if let model = spec.model, !model.isEmpty { cmd += ["--model", model] }
        if spec.permissionMode == "read-only" || spec.permissionMode == "workspace-write" {
            cmd += ["--sandbox", spec.permissionMode]
        }
        if spec.resume {
            cmd += ["resume", spec.conversationID]
        } else if spec.permissionMode != "read-only" {
            for dir in spec.addDirs { cmd += ["--add-dir", dir] }
        }
        if let prompt = spec.initialPrompt, !prompt.isEmpty { cmd += ["--", prompt] }
        return cmd
    }

    static func hookArguments(binary: String) -> [String] {
        let command = tomlHookCommand(binary)
        let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                      "PostToolUse", "Stop", "Interrupt", "SessionEnd"]
        return events.flatMap { event in
            ["-c", "hooks.\(event)=[{hooks=[{type=\"command\",command=\(command),timeout=3}]}]"]
        }
    }

    public func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool {
        guard !conversationID.isEmpty, let transcriptPath, !transcriptPath.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: transcriptPath)
    }

    public static func hasVisibleApprovalPrompt(in visiblePane: String) -> Bool {
        let lines = visiblePane
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return false }

        let bottomFooter = lines.suffix(3).joined(separator: " ")
        if bottomFooter.contains("? for shortcuts") || bottomFooter.contains("esc to interrupt") {
            return false
        }

        let tail = lines.suffix(16)
        let tailText = tail.joined(separator: " ")
        let hasApprovalCue = tailText.contains("yes, proceed")
            || tailText.contains("allow and proceed")
            || tailText.contains("no, and tell codex")
            || tailText.contains("don't ask again")
            || tailText.contains("would you like to ")
            || tailText.contains("approve app tool call")
            || tailText.contains("allow —")
            || tailText.contains("allow -")
            || tail.contains(where: { $0.contains("allow ") && $0.hasSuffix("?") })
            || (tailText.contains("allow") && tailText.contains("deny"))

        let hintText = lines.suffix(4).joined(separator: " ")
        if hintText.contains("enter to confirm") && hasApprovalCue {
            return true
        }

        let hasPromptHeader = tailText.contains("would you like to ")
            || tailText.contains("approve app tool call")
            || tail.contains(where: { $0.contains("allow ") && $0.hasSuffix("?") })
        let hasChoice = tailText.contains("yes, proceed")
            || tailText.contains("allow and proceed")
            || tailText.contains("no, and tell codex")
            || tailText.contains("esc to cancel")
        return hasPromptHeader && hasChoice
    }
}
