import Foundation
import Testing
@testable import ArtelCore

struct CodexAgentTests {
    private let agent = CodexAgent()
    private let conversation = "01a2acb6-a1ba-74f3-ae62-f2a2d92388b5"

    private func command(mode: String = "auto", model: String? = nil, resume: Bool = false,
                         prompt: String? = nil) -> [String] {
        agent.command(for: LaunchSpec(executable: "/opt/bin/codex", name: "Pane", model: model,
                                      permissionMode: mode, settingsFile: "/claude-settings.json",
                                      conversationID: conversation, resume: resume, initialPrompt: prompt,
                                      addDirs: ["/tmp/Task files"]))
    }

    @Test func freshSession() {
        let prompt = "--help\nCheck 'module' and $PATH"
        let cmd = command(model: "custom-model", prompt: prompt)
        #expect(cmd.starts(with: ["/opt/bin/codex", "--no-daemon"]))
        #expect(cmd.contains(["--model", "custom-model", "--add-dir", "/tmp/Task files"]))
        #expect(cmd.suffix(2) == ["--", prompt])
        #expect(!cmd.contains(conversation))
        #expect(!cmd.contains("--settings"))
        #expect(!cmd.contains("--sandbox"))
        #expect(!cmd.contains { $0.contains("dangerously") })
        #expect(!command(prompt: "").contains("--"))
        #expect(!command().contains("--model"))
    }

    @Test func resumeByIDWithOptionalFollowUp() {
        let cmd = command(resume: true)
        #expect(cmd.suffix(2) == ["resume", conversation])
        #expect(!cmd.contains("--add-dir"))
        #expect(command(model: "custom", resume: true, prompt: "Continue").suffix(4)
                == ["resume", conversation, "--", "Continue"])
    }

    @Test func sandboxModes() {
        #expect(command(mode: "workspace-write").contains(["--sandbox", "workspace-write"]))
        let readOnly = command(mode: "read-only")
        #expect(readOnly.contains(["--sandbox", "read-only"]))
        #expect(!readOnly.contains("--add-dir"))
        #expect(agent.permissionMode(for: "bypassPermissions") == "auto")
        #expect(!command(mode: "bypassPermissions").contains("--sandbox"))
    }

    @Test func perSessionHooks() {
        let args = CodexAgent.hookArguments(binary: "/tmp/Artel's test/artel-hook")
        let names = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                     "PostToolUse", "Stop", "Interrupt", "SessionEnd"]
        #expect(args.count == 2 * names.count)
        for (index, event) in names.enumerated() {
            #expect(args[2 * index] == "-c")
            let value = args[2 * index + 1]
            #expect(value.hasPrefix("hooks.\(event)="))
            #expect(value.contains(#"command="'/tmp/Artel'\\''s test/artel-hook'""#))
        }
    }

    @Test func codexStatusAndReplay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("rollout-\(conversation).jsonl").path
        func send(_ event: String, _ fields: [String: Any] = [:]) throws -> SessionStatus {
            var raw = fields
            raw["hook_event_name"] = event
            raw["session_id"] = conversation
            raw["transcript_path"] = path
            raw["model"] = "custom"
            let data = try JSONSerialization.data(withJSONObject: raw)
            let hook = try #require(HookEvent.fromRawHookInput(data, artelSessionID: "test"))
            try EventLog.append(hook, dir: dir)
            return try #require(EventLog.replay(sessionID: "test", dir: dir))
        }
        let start = try send("SessionStart", ["source": "startup"])
        #expect(start.claudeSessionID == conversation && start.activity == .ready)
        #expect(!agent.canResume(conversationID: conversation, transcriptPath: path, cwd: dir.path))
        try "history".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(agent.canResume(conversationID: conversation, transcriptPath: start.transcriptPath, cwd: dir.path))
        #expect(!agent.canResume(conversationID: "", transcriptPath: path, cwd: dir.path))
        #expect(try send("UserPromptSubmit", ["prompt": "Hello"]).activity == .working)
        let tool = ["tool_name": "Bash", "tool_input": ["command": "ls"]] as [String: Any]
        #expect(try send("PreToolUse", tool).detail == "Bash: ls")
        #expect(try send("PermissionRequest", tool).activity == .waitingPermission)
        #expect(try send("PostToolUse", tool).activity == .working)
        let question = try send("PreToolUse", ["tool_name": "request_user_input",
            "tool_input": ["questions": [["question": "Continue?"]]]])
        #expect(question.activity == .waitingInput && question.message == "Continue?")
        #expect(try send("Interrupt").activity == .ready)
        #expect(try send("Stop", ["last_assistant_message": "Done"]).activity == .idle)
        #expect(try send("SessionEnd", ["reason": "other"]).activity == .exited)
        #expect(try send("SessionStart", ["source": "resume"]).activity == .ready)
    }

    @Test func settingsAndTaskDefaults() throws {
        var settings = AppSettings()
        settings.codexPath = "/opt/bin/codex"
        settings.defaultAgentID = CodexAgent.id
        settings.defaultModels[CodexAgent.id] = "gpt-5.5"
        let decoded = try JSONDecoder.artel.decode(AppSettings.self, from: JSONEncoder.artel.encode(settings))
        #expect(decoded == settings)
        #expect(CodingAgents.agent(forID: decoded.effectiveDefaultAgentID).executableName == "codex")
        var project = Project(name: "P", path: "/p", defaultModel: "opus")
        let draft = TaskDraft(project: project, agent: CodexAgent.id)
        #expect(draft.agent == "codex" && draft.model == nil)
        project.defaultModel = "gpt-5.5"
        #expect(project.defaultModel(for: ClaudeCodeAgent.id) == nil)
        #expect(project.defaultModel(for: CodexAgent.id) == "gpt-5.5")
    }

    @Test(.enabled(if: LegacyAideTests.tmuxBinary != nil))
    func tmuxUsesSessionPathForFirstPane() throws {
        let tmuxPath = try #require(LegacyAideTests.tmuxBinary)
        let dir = URL(fileURLWithPath: "/tmp/artel-cdx-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let env = ["TMUX_TMPDIR": dir.path, "HOME": dir.path, "PATH": "/usr/bin:/bin"]
        let tmux = Tmux(executable: tmuxPath, configFile: URL(fileURLWithPath: "/dev/null"),
                        environment: env, socketName: "codex-test")
        try tmux.newSession(name: "first", cwd: dir.path, env: [:], command: ["/bin/sleep", "20"])
        defer { _ = try? tmux.tmux(["kill-server"]) }
        let result = dir.appendingPathComponent("result")
        let path = "\(dir.path)/node/bin:/usr/bin:/bin"
        try tmux.newSession(name: "second", cwd: dir.path, env: ["PATH": path, ArtelEnv.sessionID: "second"],
                            command: ["/bin/sh", "-c", #"echo "$ARTEL_SESSION_ID $PATH" > result"#])
        for _ in 0..<100 {
            if let line = try? String(contentsOf: result, encoding: .utf8), !line.isEmpty { break }
            usleep(10_000)
        }
        #expect(try String(contentsOf: result, encoding: .utf8) == "second \(path)\n")
    }

    @Test func nvmDetection() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        for version in ["v22.1.0", "v22.10.0", "v24.0.1"] {
            let bin = dir.appendingPathComponent("versions/node/\(version)/bin")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            for name in ["node", "codex"] {
                try fm.createSymbolicLink(atPath: bin.appendingPathComponent(name).path, withDestinationPath: "/bin/sh")
            }
        }
        #expect(CodexAgent.nvmExecutable(in: dir)?.hasSuffix("v24.0.1/bin/codex") == true)
        try fm.createDirectory(at: dir.appendingPathComponent("alias"), withIntermediateDirectories: true)
        try "22\n".write(to: dir.appendingPathComponent("alias/default"), atomically: true, encoding: .utf8)
        #expect(CodexAgent.nvmExecutable(in: dir)?.hasSuffix("v22.10.0/bin/codex") == true)
    }

    @Test func detectsVisibleApprovalOverlayOnlyWhenPromptIsOpen() {
        let idle = """
        Done building Adel.

        ›
          GPT-6.3 Astra xhigh · ~/work/AI/aide · Сверь терминал с концептом
          ← for agents · ? for shortcuts
        """
        #expect(!CodexAgent.hasVisibleApprovalPrompt(in: idle))

        let running = """
        • Running swift build -c release --arch arm64 --product Adel (18s • esc to interrupt)

        ›
          GPT-6.3 Astra xhigh · ~/work/AI/aide · Сверь терминал с концептом
          ← for agents · ? for shortcuts
        """
        #expect(!CodexAgent.hasVisibleApprovalPrompt(in: running))

        let replyMentioningConfirm = """
        Press enter to confirm or esc to cancel
        ›
          GPT-6.3 Astra xhigh · ~/work/AI/aide
          ? for shortcuts
        """
        #expect(!CodexAgent.hasVisibleApprovalPrompt(in: replyMentioningConfirm))

        let modelPicker = """
        Select Model and Effort
        › 1. gpt-6.3-astra
          2. gpt-6.2-sol
          Press enter to confirm or esc to go back
        """
        #expect(!CodexAgent.hasVisibleApprovalPrompt(in: modelPicker))

        let bashOverlay = """
        Would you like to run the following command?

          $ swift build -c release --arch arm64 --product Adel

        › 1. Yes, proceed (y)
          2. Yes, and don't ask again for commands that start with `swift build` (p)
          3. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel
        """
        #expect(CodexAgent.hasVisibleApprovalPrompt(in: bashOverlay))

        let patchOverlay = """
        Would you like to make the following edits?

          M Sources/Artel/Views/SessionCard.swift

        › 1. Yes, proceed (y)
          2. Yes, and don't ask again for these files (a)
          3. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel · ctrl+a view full diff
        """
        #expect(CodexAgent.hasVisibleApprovalPrompt(in: patchOverlay))

        let allowDenyOverlay = """
        Would you like to run the following command?
        › 1. Allow and proceed
          2. Deny
          Press enter to confirm or esc to cancel
        """
        #expect(CodexAgent.hasVisibleApprovalPrompt(in: allowDenyOverlay))

        let mcpOverlay = """
        Approve app tool call?
        › 1. Allow — Run the tool and continue.
          2. Cancel — Cancel this tool call
          Press enter to confirm or esc to cancel
        """
        #expect(CodexAgent.hasVisibleApprovalPrompt(in: mcpOverlay))

        let narrowWrapped = """
        Would you like to run
        the following command?
        › 1. Yes, proceed
        Press enter to
        confirm or esc to
        cancel
        """
        #expect(CodexAgent.hasVisibleApprovalPrompt(in: narrowWrapped))
    }

    @Test func deferredCodexPermissionLifecycleAndReplay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func append(_ event: String, _ fields: [String: Any] = [:], at time: Date = Date(timeIntervalSince1970: 1000)) throws -> SessionStatus {
            var raw = fields
            raw["hook_event_name"] = event
            raw["session_id"] = conversation
            let data = try JSONSerialization.data(withJSONObject: raw)
            let hook = try #require(HookEvent.fromRawHookInput(data, artelSessionID: "cdx", now: time))
            try EventLog.append(hook, dir: dir)
            return try #require(EventLog.replay(sessionID: "cdx", dir: dir, deferPermissionRequest: true))
        }

        let buildTool = [
            "tool_name": "Bash",
            "tool_input": ["command": "swift build -c release --arch arm64 --product Adel"],
            "permission_mode": "default",
        ] as [String: Any]

        _ = try append("SessionStart", ["source": "startup"], at: Date(timeIntervalSince1970: 1000))
        _ = try append("UserPromptSubmit", ["prompt": "Build Adel"], at: Date(timeIntervalSince1970: 1001))
        _ = try append("PreToolUse", buildTool, at: Date(timeIntervalSince1970: 1002))

        let deferred = try append("PermissionRequest", buildTool, at: Date(timeIntervalSince1970: 1003))
        #expect(deferred.activity == .working)
        #expect(deferred.hasDeferredPermission)
        #expect(deferred.pendingToolName == "Bash")
        #expect(deferred.pendingToolSummary == "swift build -c release --arch arm64 --product Adel")
        #expect(deferred.pendingPermissionKey != nil)

        let confirmed = deferred.confirmingPendingPermission(at: Date(timeIntervalSince1970: 1004))
        #expect(confirmed.activity == .waitingPermission)
        #expect(confirmed.message == "Bash: swift build -c release --arch arm64 --product Adel")
        #expect(!confirmed.hasDeferredPermission)

        let running = confirmed.clearingPendingPermission(nextActivity: .working, at: Date(timeIntervalSince1970: 1005))
        #expect(running.activity == .working)
        #expect(running.detail == "Bash: swift build -c release --arch arm64 --product Adel")
        #expect(running.pendingToolName == nil)
        #expect(running.permissionResolved)
        #expect(!running.hasDeferredPermission)
        #expect(running.confirmingPendingPermission().activity == .working)

        let done = try append("Stop", ["last_assistant_message": "Built."], at: Date(timeIntervalSince1970: 1010))
        #expect(done.activity == .idle)
        #expect(!done.hasDeferredPermission)
        #expect(done.pendingToolName == nil)
    }
}
