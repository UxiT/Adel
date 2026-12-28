import Foundation

public struct AntigravityAgent: CodingAgent {
    public static let id = "agy"
    public let displayName = "Antigravity"
    public let executableName = "agy"
    public let models = [AgentModel(id: nil, title: "Default")]
    public let permissionModes = ["default", "plan", "accept-edits", "auto"]
    public let supportsHooks = false

    public init() {}

    public func command(for spec: LaunchSpec) -> [String] {
        var command = [spec.executable, "--no-server"]
        if permissionModes.contains(spec.permissionMode), spec.permissionMode != "default" {
            command += ["--mode", spec.permissionMode]
        }
        if let model = spec.model, !model.isEmpty { command += ["--model", model] }
        for dir in spec.addDirs { command += ["--add-dir", dir] }
        if spec.resume {
            command += ["--conversation", spec.conversationID]
        } else if let prompt = spec.initialPrompt, !prompt.isEmpty {
            command.append("--prompt-interactive=\(prompt)")
        }
        return command
    }

    public func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool { false }
}

public struct GeminiAgent: CodingAgent {
    public static let id = "gemini"
    public let displayName = "Gemini CLI"
    public let executableName = "gemini"
    public let models = [
        AgentModel(id: nil, title: "Default"),
        AgentModel(id: "pro", title: "Pro"),
        AgentModel(id: "flash", title: "Flash")
    ]
    public let permissionModes = ["default", "plan", "auto_edit"]
    public let supportsHooks = false

    public init() {}

    public func command(for spec: LaunchSpec) -> [String] {
        var command = [spec.executable]
        if permissionModes.contains(spec.permissionMode), spec.permissionMode != "default" {
            command += ["--approval-mode", spec.permissionMode]
        }
        if let model = spec.model, !model.isEmpty { command += ["--model", model] }
        for dir in spec.addDirs { command += ["--include-directories", dir] }
        if spec.resume {
            command += ["--resume", spec.conversationID]
        } else if let prompt = spec.initialPrompt, !prompt.isEmpty {
            command.append("--prompt-interactive=\(prompt)")
        }
        return command
    }

    public func canResume(conversationID: String, transcriptPath: String?, cwd: String) -> Bool { false }
}
