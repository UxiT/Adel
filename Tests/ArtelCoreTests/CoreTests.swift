import Foundation
import Testing
@testable import ArtelCore

private func event(_ name: String, _ fields: [String: Any] = [:]) -> HookEvent {
    var raw: [String: Any] = ["hook_event_name": name, "session_id": "conv-1", "cwd": "/tmp/p"]
    raw.merge(fields) { $1 }
    let data = try! JSONSerialization.data(withJSONObject: raw)
    return HookEvent.fromRawHookInput(data, artelSessionID: "s1")!
}

private func fold(_ events: [HookEvent]) -> SessionStatus {
    events.reduce(SessionStatus()) { $0.applying($1) }
}

@Suite struct HookEventParsing {
    @Test func dropsLargeToolPayloadsAndSummarizes() {
        let e = event("PreToolUse", [
            "tool_name": "Write",
            "tool_input": ["file_path": "/src/a.swift", "content": String(repeating: "x", count: 100_000)],
            "tool_response": ["ok": true],
        ])
        #expect(e.toolSummary == "/src/a.swift")
        let encoded = try! JSONEncoder.artel.encode(e)
        #expect(encoded.count < 1000)
    }

    @Test func extractsAskUserQuestion() {
        let e = event("PreToolUse", [
            "tool_name": "AskUserQuestion",
            "tool_input": ["questions": [["question": "Какую БД использовать?", "options": []]]],
        ])
        #expect(e.toolSummary == "Какую БД использовать?")
    }

    @Test func rejectsGarbage() {
        #expect(HookEvent.fromRawHookInput(Data("nope".utf8), artelSessionID: "s") == nil)
        #expect(HookEvent.fromRawHookInput(Data("{}".utf8), artelSessionID: "s") == nil)
    }

    @Test func roundTripsThroughJSON() throws {
        let e = event("Stop", ["last_assistant_message": "Готово"])
        let back = try JSONDecoder.artel.decode(HookEvent.self, from: JSONEncoder.artel.encode(e))
        #expect(back.name == "Stop")
        #expect(back.lastAssistantMessage == "Готово")
        #expect(back.claudeSessionID == "conv-1")
    }

    @Test func truncatesLargeToolSummaryBeforeReplacingNewlines() {
        let exact = String(repeating: "a", count: 200)
        let exactEvent = event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": exact]])
        #expect(exactEvent.toolSummary == exact)

        let huge = "echo line1\nline2\n" + String(repeating: "x\n", count: 50_000)
        let hugeEvent = event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": huge]])
        #expect(hugeEvent.toolSummary?.count == 201)
        #expect(hugeEvent.toolSummary?.hasPrefix("echo line1 line2 ") == true)
        #expect(hugeEvent.toolSummary?.hasSuffix("…") == true)
        #expect(hugeEvent.toolSummary?.contains("\n") == false)
    }
}

@Suite struct SessionStateMachine {
    @Test func normalTurn() {
        let s = fold([
            event("SessionStart", ["source": "startup"]),
            event("UserPromptSubmit", ["prompt": "Сделай форму"]),
            event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "npm test"]]),
        ])
        #expect(s.activity == .working)
        #expect(s.detail == "Bash: npm test")
        #expect(s.message == "Сделай форму")
        #expect(s.claudeSessionID == "conv-1")

        let done = s.applying(event("Stop", ["last_assistant_message": "Форма готова, тесты зелёные."]))
        #expect(done.activity == .idle)
        #expect(done.message == "Форма готова, тесты зелёные.")
        #expect(done.detail == nil)
    }

    @Test func stopWithQuestionWaitsForInput() {
        let s = fold([event("UserPromptSubmit"), event("Stop", ["last_assistant_message": "План готов.\n\nПродолжать?"])])
        #expect(s.activity == .waitingInput)
        #expect(s.activity.needsAttention)
    }

    @Test func askUserQuestionThenAnswer() {
        var s = fold([
            event("UserPromptSubmit"),
            event("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "React или Vue?"]]]]),
        ])
        #expect(s.activity == .waitingInput)
        #expect(s.message == "React или Vue?")
        s = s.applying(event("PostToolUse", ["tool_name": "AskUserQuestion"]))
        #expect(s.activity == .working)
        #expect(s.message == nil)
    }

    @Test func askUserQuestionPermissionStaysQuestion() {
        let s = fold([
            event("UserPromptSubmit"),
            event("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Swift или Go?"]]]]),
            event("PermissionRequest", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Swift или Go?"]]]]),
            event("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"]),
        ])
        #expect(s.activity == .waitingInput)
        #expect(s.message == "Swift или Go?")
    }

    @Test func permissionFlow() {
        var s = fold([
            event("UserPromptSubmit"),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "rm -rf build"]]),
            event("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"]),
        ])
        #expect(s.activity == .waitingPermission)
        #expect(s.message == "Bash: rm -rf build")
        s = s.applying(event("PostToolUse", ["tool_name": "Bash"]))
        #expect(s.activity == .working)
    }

    @Test func autoModePermissionRequestWaitsForPromptNotification() {
        var s = fold([
            event("UserPromptSubmit"),
            event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "swift test"], "permission_mode": "auto"]),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "swift test"], "permission_mode": "auto"]),
        ])
        #expect(s.activity == .working)
        #expect(s.pendingToolName == "Bash")
        #expect(s.pendingToolSummary == "swift test")

        s = s.applying(event("PostToolUse", ["tool_name": "Bash", "permission_mode": "auto"]))
        #expect(s.activity == .working)
        #expect(s.pendingToolName == nil)

        var escalated = fold([
            event("UserPromptSubmit"),
            event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "rm -rf build"], "permission_mode": "auto"]),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "rm -rf build"], "permission_mode": "auto"]),
            event("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission", "permission_mode": "auto"]),
        ])
        #expect(escalated.activity == .waitingPermission)
        #expect(escalated.pendingToolName == "Bash")
        #expect(escalated.pendingToolSummary == "rm -rf build")
        #expect(escalated.message == "Bash: rm -rf build")

        escalated = escalated.applying(event("PermissionDenied", ["tool_name": "Bash"]))
        #expect(escalated.activity == .working)
        #expect(escalated.pendingToolName == nil)
    }

    @Test func subagentAndLatePermissionNotificationDoNotShowStaleApproval() {
        let subagent = fold([
            event("UserPromptSubmit"),
            event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "ls"]]),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "ls"], "agent_id": "sub-1"]),
        ])
        #expect(subagent.activity == .working)

        let afterPostTool = fold([
            event("UserPromptSubmit"),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "ls"]]),
            event("PostToolUse", ["tool_name": "Bash"]),
            event("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"]),
        ])
        #expect(afterPostTool.activity == .working)
        #expect(afterPostTool.pendingToolName == nil)

        let afterStop = fold([
            event("UserPromptSubmit"),
            event("Stop", ["last_assistant_message": "Done."]),
            event("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"]),
        ])
        #expect(afterStop.activity == .idle)

        let activeWithSubagent = fold([
            event("SessionStart", ["source": "startup", "session_id": "main-conv"]),
            event("UserPromptSubmit", ["session_id": "main-conv"]),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "git push"], "session_id": "main-conv"]),
            event("PreToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/a"], "agent_id": "sub-1", "session_id": "sub-conv"]),
            event("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "ls"], "agent_id": "sub-1", "session_id": "sub-conv"]),
            event("PostToolUse", ["tool_name": "Read", "agent_id": "sub-1", "session_id": "sub-conv"]),
            event("Stop", ["last_assistant_message": "Sub done", "agent_id": "sub-1", "session_id": "sub-conv"]),
        ])
        #expect(activeWithSubagent.activity == .waitingPermission)
        #expect(activeWithSubagent.pendingToolSummary == "git push")
        #expect(activeWithSubagent.claudeSessionID == "main-conv")
    }

    @Test func idleNotificationDoesNotChangeState() {
        let s = fold([event("Stop", ["last_assistant_message": "Готово."]),
                      event("Notification", ["notification_type": "idle_prompt", "message": "waiting"])])
        #expect(s.activity == .idle)
        #expect(s.message == "Готово.")
    }

    @Test func clearKeepsProcessAliveAndUpdatesConversation() {
        var s = fold([event("Stop"), event("SessionEnd", ["reason": "clear"])])
        #expect(s.activity == .idle)
        #expect(s.applying(event("SessionStart", ["source": "clear"])).activity == .ready)
        var raw = event("SessionStart", ["source": "clear"])
        raw.claudeSessionID = "conv-2"
        s = s.applying(raw)
        #expect(s.claudeSessionID == "conv-2")
        #expect(s.applying(event("SessionEnd", ["reason": "prompt_input_exit", "session_id": "conv-2"])).activity == .exited)
    }

    @Test func kimiClearIgnoresPreviousSessionEnd() {
        let s = fold([
            event("SessionStart", ["source": "startup"]),
            event("UserPromptSubmit"),
            event("Stop"),
            event("SessionStart", ["source": "startup", "session_id": "conv-2"]),
            event("SessionEnd", ["reason": "exit", "session_id": "conv-1"]),
        ])
        #expect(s.activity == .ready)
        #expect(s.claudeSessionID == "conv-2")
    }

    @Test func stopFailureIsError() {
        let s = fold([event("UserPromptSubmit"), event("StopFailure", ["message": "overloaded"])])
        #expect(s.activity == .error)
        #expect(s.message == "overloaded")
    }

    @Test func sinceChangesOnlyOnTransition() {
        var a = event("UserPromptSubmit"); a.timestamp = Date(timeIntervalSince1970: 100)
        var b = event("PreToolUse", ["tool_name": "Read"]); b.timestamp = Date(timeIntervalSince1970: 200)
        let s = fold([a, b])
        #expect(s.since == Date(timeIntervalSince1970: 100))
    }

    @Test(arguments: [
        ("Продолжать?", true), ("Что скажешь? **", true), ("Сделано.", false), ("", false),
        ("Вопрос? Нет, всё готово.", false),
    ])
    func questionHeuristic(text: String, expected: Bool) {
        #expect(SessionStatus.looksLikeQuestion(text) == expected)
    }
}

@Suite struct EventLogTests {
    @Test func appendReplayCompact() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<5 { try EventLog.append(event("UserPromptSubmit"), dir: dir) }
        try EventLog.append(event("Stop", ["last_assistant_message": "ok"]), dir: dir)
        #expect(EventLog.read(sessionID: "s1", dir: dir).count == 6)
        #expect(EventLog.replay(sessionID: "s1", dir: dir)?.activity == .idle)
        EventLog.compact(sessionID: "s1", maxLines: 2, dir: dir)
        #expect(EventLog.read(sessionID: "s1", dir: dir).count == 2)
        #expect(EventLog.replay(sessionID: "missing", dir: dir) == nil)
    }

    @Test func appendEncodedCreatesMissingDirLazily() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ev-\(UUID().uuidString.prefix(8))")
        let nested = root.appendingPathComponent("a/b", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let encoded = try JSONEncoder.artel.encode(event("Stop", ["last_assistant_message": "done"]))
        try EventLog.appendEncoded(encoded, sessionID: "s1", dir: nested)
        #expect(EventLog.read(sessionID: "s1", dir: nested).map(\.lastAssistantMessage) == ["done"])
    }

    @Test func incrementalReadHandlesPartialWritesAndCompaction() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ev-inc-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: dir) }
        try EventLog.append(event("SessionStart", ["source": "startup"]), dir: dir)
        try EventLog.append(event("UserPromptSubmit", ["prompt": "one"]), dir: dir)

        let r1 = EventLog.read(sessionID: "s1", fromOffset: 0, dir: dir)
        #expect(r1.events.map(\.name) == ["SessionStart", "UserPromptSubmit"])
        #expect(r1.nextOffset > 0)

        let rEmpty = EventLog.read(sessionID: "s1", fromOffset: r1.nextOffset, dir: dir)
        #expect(rEmpty.events.isEmpty)
        #expect(rEmpty.nextOffset == r1.nextOffset)

        let third = try JSONEncoder.artel.encode(event("Stop", ["last_assistant_message": "finished"]))
        let split = third.count / 2
        let url = dir.appendingPathComponent("s1.jsonl")
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: third.prefix(split))

        let rPartial = EventLog.read(sessionID: "s1", fromOffset: r1.nextOffset, dir: dir)
        #expect(rPartial.events.isEmpty)
        #expect(rPartial.nextOffset == r1.nextOffset)

        var rest = Data(third.dropFirst(split))
        rest.append(0x0A)
        try handle.write(contentsOf: rest)

        let r2 = EventLog.read(sessionID: "s1", fromOffset: rPartial.nextOffset, dir: dir)
        #expect(r2.events.map(\.name) == ["Stop"])
        #expect(r2.events.first?.lastAssistantMessage == "finished")
        #expect(r2.nextOffset > r1.nextOffset)

        EventLog.compact(sessionID: "s1", maxLines: 1, dir: dir)
        let rCompacted = EventLog.read(sessionID: "s1", fromOffset: r2.nextOffset, dir: dir)
        #expect(rCompacted.events.map(\.name) == ["Stop"])
        #expect(rCompacted.nextOffset < r2.nextOffset)
    }

    @Test func compactIfNeededChecksSizeThreshold() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ev-cmp-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<5 { try EventLog.append(event("UserPromptSubmit"), dir: dir) }
        EventLog.compactIfNeeded(sessionID: "s1", maxLines: 2, maxBytes: 1_048_576, dir: dir)
        #expect(EventLog.read(sessionID: "s1", dir: dir).count == 5)
        EventLog.compactIfNeeded(sessionID: "s1", maxLines: 2, maxBytes: 10, dir: dir)
        #expect(EventLog.read(sessionID: "s1", dir: dir).count == 2)
    }
}

@Suite struct SocketTests {
    @Test func deliversEventOverUnixSocket() async throws {
        let path = "/tmp/artel-test-\(UUID().uuidString.prefix(8)).sock"
        let received = AsyncStream<HookEvent>.makeStream()
        let server = HookServer(path: path) { received.continuation.yield($0) }
        try server.start()
        defer { server.stop() }
        let payload = try JSONEncoder.artel.encode(event("Stop", ["last_assistant_message": "hi"]))
        #expect(HookSocket.send(payload, to: path))
        var it = received.stream.makeAsyncIterator()
        let got = await it.next()
        #expect(got?.lastAssistantMessage == "hi")
        #expect(!HookSocket.send(payload, to: "/tmp/nobody-\(UUID().uuidString.prefix(6)).sock"))
    }

    @Test func stalledClientDoesNotBlockOtherClients() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("as-\(UUID().uuidString.prefix(8)).sock").path
        let received = AsyncStream<HookEvent>.makeStream()
        let server = HookServer(path: path) { received.continuation.yield($0) }
        try server.start()
        defer { server.stop() }

        let stalledFD = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(stalledFD >= 0)
        defer { if stalledFD >= 0 { close(stalledFD) } }
        var addr = try #require(HookSocket.makeAddress(path))
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(stalledFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(connected == 0)

        let start = ContinuousClock.now
        let payload = try JSONEncoder.artel.encode(event("Stop", ["last_assistant_message": "fast"]))
        #expect(HookSocket.send(payload, to: path))
        var it = received.stream.makeAsyncIterator()
        let got = await it.next()
        let elapsed = ContinuousClock.now - start
        #expect(got?.lastAssistantMessage == "fast")
        #expect(elapsed < .seconds(1))
    }
}

@Suite struct ShellTests {
    @Test func capsOutputWithoutDeadlockingChild() throws {
        let r = try Shell.run("/usr/bin/awk", ["BEGIN { for (i = 0; i < 20000; i++) printf \"0123456789\" }"],
                              timeout: 10, maxOutputBytes: 1024)
        #expect(r.ok)
        #expect(r.stdout.utf8.count == 1024)
    }

    @Test func escalatesToSigkillWhenChildIgnoresSigterm() throws {
        let start = ContinuousClock.now
        let r = try Shell.run("/bin/sh", ["-c", "trap '' TERM; sleep 30"], timeout: 0.15)
        let elapsed = ContinuousClock.now - start
        #expect(!r.ok)
        #expect(elapsed < .seconds(3))
    }
}

@Suite struct ClaudeCommand {
    let agent = ClaudeCodeAgent()

    @Test func newSession() {
        let spec = LaunchSpec(executable: "/bin/claude", name: "artel #1", model: "opus", permissionMode: "auto",
                              settingsFile: "/s.json", conversationID: "c1", resume: false, initialPrompt: "hello")
        #expect(agent.command(for: spec) == [
            "/bin/claude", "--settings", "/s.json", "--permission-mode", "auto", "--name", "artel #1",
            "--model", "opus", "--session-id", "c1", "hello",
        ])
    }

    @Test func resumeIgnoresPromptAndDefaultModel() {
        let spec = LaunchSpec(executable: "/bin/claude", name: "n", model: nil, permissionMode: "manual",
                              settingsFile: "/s.json", conversationID: "c1", resume: true, initialPrompt: "x")
        #expect(agent.command(for: spec) == [
            "/bin/claude", "--settings", "/s.json", "--permission-mode", "manual", "--name", "n", "--resume", "c1",
        ])
    }

    @Test func transcriptPathEncoding() {
        let url = ClaudeCodeAgent.transcriptURL(conversationID: "abc", cwd: "/Users/me/work/my.app")
        #expect(url.path.hasSuffix(".claude/projects/-Users-me-work-my-app/abc.jsonl"))
    }

    @Test func hookSettingsQuotePath() throws {
        let data = try ClaudeCodeAgent.hookSettings(hookBinary: "/Users/me/Library/Application Support/Artel/bin/artel-hook")
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let hooks = obj["hooks"] as! [String: Any]
        #expect(hooks["Stop"] != nil && hooks["PermissionRequest"] != nil && hooks["PermissionDenied"] != nil)
        let cmd = (((hooks["Stop"] as! [[String: Any]])[0]["hooks"] as! [[String: Any]])[0]["command"] as! String)
        #expect(cmd == "'/Users/me/Library/Application Support/Artel/bin/artel-hook'")
        #expect(obj["permissions"] == nil)
    }

    @Test func tmuxArgsUseArgvForm() {
        let args = Tmux.newSessionArgs(name: "artel-x", cwd: "/p", env: ["B": "2", "A": "1"], command: ["claude", "a b"])
        #expect(args == ["new-session", "-d", "-s", "artel-x", "-c", "/p", "-x", "200", "-y", "50",
                         "-e", "A=1", "-e", "B=2", "--", "claude", "a b"])
    }

    @Test func tmuxConfigUsesCsiUExtendedKeys() {
        #expect(Tmux.config.contains("set -g extended-keys on"))
        #expect(Tmux.config.contains("set -g extended-keys-format csi-u"))
    }
}

@Suite struct ProjectChecks {
    @Test func descriptionDetection() {
        #expect(!ProjectValidator.hasDescription(ProjectValidator.claudeMDTemplate(projectName: "X")))
        #expect(ProjectValidator.hasDescription("# X\n\n## Описание\nПриложение для заметок."))
        #expect(!ProjectValidator.hasDescription("# X\n<!--\nмного\nстрок\n-->\n"))
        #expect(ProjectValidator.hasDescription("# X\n<!-- hint --> Реальный текст"))
    }

    @Test func detectsIssues() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(ProjectValidator.issues(at: dir) == [.notAGitRepository, .missingClaudeMD])
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try ProjectValidator.claudeMDTemplate(projectName: "X").write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        #expect(ProjectValidator.issues(at: dir) == [.emptyClaudeMD])
        try "# X\nОписание".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        #expect(ProjectValidator.issues(at: dir).isEmpty)
        #expect(ProjectValidator.issues(at: dir.appendingPathComponent("nope")) == [.notADirectory])
    }

    @Test func gitRepositoryIsDetectedLive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = Project(name: "p", path: dir.path)
        #expect(!project.isGitRepository)
        try "gitdir: /elsewhere\n".write(to: dir.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        #expect(project.isGitRepository)
        #expect(!ProjectValidator.issues(at: dir).contains(.notAGitRepository))
    }

    @Test func iconIsOneEmoji() throws {
        #expect(Project.normalizedIcon("🚀") == "🚀")
        #expect(Project.normalizedIcon(" 🚀🐸 ") == "🚀")
        #expect(Project.normalizedIcon("🇷🇺") == "🇷🇺")
        #expect(Project.normalizedIcon("👩🏽‍💻") == "👩🏽‍💻")
        #expect(Project.normalizedIcon("❤️") == "❤️")
        #expect(Project.normalizedIcon("A") == nil)
        #expect(Project.normalizedIcon("7") == nil)
        #expect(Project.normalizedIcon("#") == nil)
        #expect(Project.normalizedIcon("") == nil)
        #expect(Project.normalizedIcon(nil) == nil)
        var project = Project(name: "p", path: "/tmp/p")
        project.icon = "🐸"
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(decoded.icon == "🐸")
        let old = #"{"id":"\#(UUID().uuidString)","name":"p","path":"/tmp/p"}"#
        #expect(try JSONDecoder().decode(Project.self, from: Data(old.utf8)).icon == nil)
    }
}

@Suite struct PersistedStateTests {
    @Test func sessionKindPersistsAndDefaultsToAgent() throws {
        let record = SessionRecord(name: "Terminal 1", projectID: UUID(), cwd: "/tmp", model: nil,
                                   permissionMode: "auto", kind: .terminal)
        var state = AppState()
        state.sessions = [record]
        state.tabs[0].layout = .split(.horizontal, ratio: 0.3, .pane("a"), .pane(record.id))
        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(decoded.sessions[0].isTerminal)
        #expect(decoded.tabs[0].layout == state.tabs[0].layout)

        let legacy = try JSONDecoder.artel.decode(AppState.self, from: Data(#"{"tabs":[{"id":"\#(UUID().uuidString)","title":"Sessions"}],"sessions":[{"id":"s","name":"Test","projectID":"\#(record.projectID.uuidString)","cwd":"/tmp","permissionMode":"auto","columnSpan":2,"rowSpan":1}]}"#.utf8))
        #expect(legacy.sessions[0].kind == .agent)
        #expect(legacy.tabs[0].layout == nil)
    }

    @Test func noTaskArchiveSwitchPersistsAndDefaultsOn() throws {
        var record = SessionRecord(name: "Test", projectID: UUID(), cwd: "/tmp", model: nil, permissionMode: "auto")
        #expect(record.archivesNoTask)
        record.archivesNoTask = false
        var state = AppState()
        state.sessions = [record]
        state.settings.archiveNoTaskSessions = false
        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(!decoded.sessions[0].archivesNoTask)
        #expect(!decoded.settings.archiveNoTaskSessions)

        let legacy = try JSONDecoder.artel.decode(AppState.self, from: Data(#"{"settings":{},"sessions":[{"id":"s","name":"Test","projectID":"\#(record.projectID.uuidString)","cwd":"/tmp"}]}"#.utf8))
        #expect(legacy.settings.archiveNoTaskSessions)
        #expect(legacy.sessions[0].archivesNoTask)
    }

    @Test func persistedStateToleratesMissingKeys() throws {
        let state = try JSONDecoder.artel.decode(AppState.self, from: Data(#"{"settings":{"waitingFirst":true}}"#.utf8))
        #expect(state.settings.notifications.enabled)
        #expect(state.tabs.count == 1)
        #expect(state.lastSessionSettings == nil)
    }

    @Test func lastSessionSettingsRoundTrip() throws {
        var state = AppState()
        let settings = SessionLaunchSettings(projectID: UUID(), agentID: KimiCodeAgent.id,
                                             model: "kimi-code/k3", permissionMode: "auto")
        state.lastSessionSettings = settings
        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(decoded.lastSessionSettings == settings)
    }

    @Test func lastTerminalSettingsRoundTrip() throws {
        var state = AppState()
        state.lastSessionSettings = .terminal(projectID: UUID())
        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(decoded.lastSessionSettings == state.lastSessionSettings)
        #expect(decoded.lastSessionSettings?.isTerminal == true)
    }

    @Test func lastSessionSettingsWithoutKindAreAgent() throws {
        let id = UUID()
        let json = #"{"lastSessionSettings":{"projectID":"\#(id.uuidString)","agentID":"claude","permissionMode":"auto"}}"#
        let state = try JSONDecoder.artel.decode(AppState.self, from: Data(json.utf8))
        #expect(state.lastSessionSettings?.kind == .agent)
        #expect(state.lastSessionSettings?.projectID == id)
    }

    @Test func taskRuntimeStateRoundTrips() throws {
        var state = AppState()
        let runtime = TaskRuntimeState(branch: "artel/ADEL-1-fix", worktree: "/tmp/wt/ADEL-1", sessions: ["s1"])
        state.taskRuntime["proj/ADEL-1"] = runtime
        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(decoded.taskRuntime["proj/ADEL-1"] == runtime)
    }
}
