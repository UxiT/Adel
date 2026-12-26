import Foundation
import Testing
@testable import ArtelCore

@Suite struct CustomAgentTests {
    func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("artel-agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func tomlRoundTripPreservesAllFields() throws {
        let original = CustomAgentConfig(
            id: "security-auditor",
            name: "Security Auditor",
            description: "Checks auth and input handling.",
            icon: "shield",
            enabled: true,
            extends: ClaudeCodeAgent.id,
            models: ["opus", "sonnet"],
            defaultModel: "opus",
            permissionModes: ["plan", "manual"],
            defaultPermissionMode: "plan",
            extraArgs: ["--max-turns", "12"],
            systemPrompt: "Audit for injection and auth bypass.\nReport findings clearly.",
            promptMode: .auto,
            hooks: .inherit,
            env: ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"]
        )

        let toml = original.toToml()
        let parsed = try CustomAgentConfig.parse(toml: toml)
        #expect(parsed.id == original.id)
        #expect(parsed.name == original.name)
        #expect(parsed.description == original.description)
        #expect(parsed.icon == original.icon)
        #expect(parsed.enabled == original.enabled)
        #expect(parsed.extends == original.extends)
        #expect(parsed.models == original.models)
        #expect(parsed.defaultModel == original.defaultModel)
        #expect(parsed.permissionModes == original.permissionModes)
        #expect(parsed.defaultPermissionMode == original.defaultPermissionMode)
        #expect(parsed.extraArgs == original.extraArgs)
        #expect(parsed.promptMode == original.promptMode)
        #expect(parsed.hooks == original.hooks)
        #expect(parsed.env == original.env)
        #expect(parsed.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
            == original.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func validationRejectsBuiltInIDsAndMissingEngine() {
        let reserved = CustomAgentConfig(id: "claude", name: "My Claude", extends: "claude")
        #expect(!reserved.validate().isEmpty)

        let missing = CustomAgentConfig(id: "my-agent", name: "No Engine")
        #expect(!missing.validate().isEmpty)

        let badID = CustomAgentConfig(id: "Bad ID", name: "Bad", executable: "mycli")
        #expect(!badID.validate().isEmpty)

        let badBase = CustomAgentConfig(id: "custom-x", name: "X", extends: "unknown")
        #expect(!badBase.validate().isEmpty)
    }

    @Test func claudeProfileInjectsSystemPromptAndExtraArgsBeforeAddDir() {
        let config = CustomAgentConfig(
            id: "reviewer",
            name: "Reviewer",
            extends: ClaudeCodeAgent.id,
            defaultModel: "opus",
            extraArgs: ["--max-turns", "5"],
            systemPrompt: "Review carefully."
        )
        let agent = CustomAgent(config: config, scope: .global, fileURL: URL(fileURLWithPath: "/tmp/reviewer.toml"))
        let spec = LaunchSpec(
            executable: "/usr/bin/claude",
            name: "Review",
            model: nil,
            permissionMode: "plan",
            settingsFile: "/tmp/settings.json",
            conversationID: "abc",
            resume: false,
            initialPrompt: "Check diff",
            addDirs: ["/tmp/task"]
        )
        let cmd = agent.command(for: spec)
        #expect(cmd.contains("--model"))
        #expect(cmd.contains("opus"))
        let sysIdx = cmd.firstIndex(of: "--append-system-prompt")
        let addDirIdx = cmd.firstIndex(of: "--add-dir")
        #expect(sysIdx != nil && addDirIdx != nil && sysIdx! < addDirIdx!)
        #expect(cmd.last == "Check diff")
        #expect(agent.effectiveInitialPrompt("Check diff") == "Check diff")
        #expect(agent.supportsHooks)
    }

    @Test func codexAndKimiProfilesPrependSystemPromptAndKeepArgsOrder() {
        let codex = CustomAgent(
            config: CustomAgentConfig(
                id: "codex-fix",
                name: "Codex Fix",
                extends: CodexAgent.id,
                extraArgs: ["--full-auto"],
                systemPrompt: "Keep fixes minimal."
            ),
            scope: .global,
            fileURL: URL(fileURLWithPath: "/tmp/codex-fix.toml")
        )
        let cmd = codex.command(for: LaunchSpec(
            executable: "/usr/bin/codex",
            name: "Fix",
            model: "gpt-5.5",
            permissionMode: "workspace-write",
            settingsFile: "",
            conversationID: "cid",
            resume: false,
            initialPrompt: "Fix bug",
            addDirs: ["/tmp/task"]
        ))
        let extraIdx = cmd.firstIndex(of: "--full-auto")
        let sepIdx = cmd.firstIndex(of: "--")
        #expect(extraIdx != nil && sepIdx != nil && extraIdx! < sepIdx!)
        #expect(codex.effectiveInitialPrompt("Fix bug") == "Keep fixes minimal.\n\nFix bug")

        let kimi = CustomAgent(
            config: CustomAgentConfig(id: "kimi-arch", name: "Kimi Arch", extends: KimiCodeAgent.id, systemPrompt: "Design first."),
            scope: .global,
            fileURL: URL(fileURLWithPath: "/tmp/kimi-arch.toml")
        )
        #expect(kimi.promptDelivery == .paste)
        #expect(kimi.effectiveInitialPrompt("Map modules") == "Design first.\n\nMap modules")
    }

    @Test func standaloneAgentExpandsTemplateAndDropsEmptyFlags() {
        let agent = CustomAgent(
            config: CustomAgentConfig(
                id: "gemini",
                name: "Gemini",
                executable: "gemini",
                models: ["gemini-2.5-pro"],
                args: ["-m", "{{model}}", "--add-dir", "{{add_dirs}}", "--cwd", "{{cwd}}"],
                resumeArgs: ["--resume", "{{session_id}}"],
                promptMode: .argv,
                hooks: .none
            ),
            scope: .project(UUID()),
            fileURL: URL(fileURLWithPath: "/tmp/gemini.toml")
        )
        #expect(!agent.supportsHooks)
        #expect(agent.requiresTrustConfirmation)
        #expect(agent.canResume(conversationID: "s1", transcriptPath: nil, cwd: "/repo"))

        let cmdEmptyModel = agent.command(for: LaunchSpec(
            executable: "/opt/bin/gemini",
            name: "G",
            model: nil,
            permissionMode: "auto",
            settingsFile: "",
            conversationID: "s1",
            resume: false,
            initialPrompt: "Hello",
            addDirs: ["/a", "/b"],
            cwd: "/repo"
        ))
        #expect(cmdEmptyModel == ["/opt/bin/gemini", "--add-dir", "/a", "--add-dir", "/b", "--cwd", "/repo", "Hello"])

        let cmdResume = agent.command(for: LaunchSpec(
            executable: "/opt/bin/gemini",
            name: "G",
            model: "gemini-2.5-pro",
            permissionMode: "auto",
            settingsFile: "",
            conversationID: "s1",
            resume: true,
            initialPrompt: "Ignored",
            cwd: "/repo"
        ))
        #expect(cmdResume == ["/opt/bin/gemini", "--resume", "s1"])
    }

    @Test func storeLoadsSavesReportsErrorsAndFingerprints() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let valid = CustomAgentTemplates.codeReviewer
        let url = CustomAgentStore.uniqueFileURL(id: valid.id, in: dir)
        try CustomAgentStore.save(valid, to: url)
        try "id = \"broken\"\nname = ".write(to: dir.appendingPathComponent("bad.toml"), atomically: true, encoding: .utf8)

        let loaded = CustomAgentStore.load(from: dir, scope: .global)
        #expect(loaded.agents.count == 1)
        #expect(loaded.agents[0].id == "code-reviewer")
        #expect(loaded.errors.count == 1)
        #expect(loaded.errors[0].fileURL.lastPathComponent == "bad.toml")

        let fp = CustomAgentStore.fingerprint(in: dir)
        #expect(fp.count == 2)
        try CustomAgentStore.delete(at: url)
        #expect(CustomAgentStore.load(from: dir, scope: .global).agents.isEmpty)
    }
}
