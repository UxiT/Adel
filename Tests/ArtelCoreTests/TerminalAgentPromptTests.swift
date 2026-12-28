import Foundation
import Testing
@testable import ArtelCore

@Suite struct TerminalAgentPromptTests {
    private func terminal(_ name: String = "Terminal 3") -> SessionRecord {
        SessionRecord(name: name, projectID: UUID(), cwd: "/tmp", model: nil,
                      permissionMode: "", kind: .terminal, terminalProfileID: "ocean")
    }

    @Test func firstPromptWinsEvenIfItLooksLikeAnAutomaticName() throws {
        var record = terminal()
        let empty = record.applyTerminalPrompt(" \n ")
        let first = record.applyTerminalPrompt("\n Terminal   5 \nMore details")
        #expect(!empty)
        #expect(first)
        var restored = try JSONDecoder.artel.decode(SessionRecord.self, from: JSONEncoder.artel.encode(record))
        let second = restored.applyTerminalPrompt("A follow-up")
        #expect(!second)
        #expect(restored.name == "Terminal 5")
        #expect(restored.isTerminal)
        #expect(restored.terminalProfileID == "ocean")
        #expect(restored.conversationID == nil)
    }

    @Test func existingTerminalsUseTheSameTitleRulesAsAgents() throws {
        for name in ["Terminal", "Terminal 5", "Build", "Terminal output"] {
            let json = #"{"id":"test","name":"\#(name)","kind":"terminal","projectID":"\#(UUID())","cwd":"/tmp"}"#
            var record = try JSONDecoder.artel.decode(SessionRecord.self, from: Data(json.utf8))
            let expected = name == "Terminal" || name == "Terminal 5"
            let prompt = "Check  " + String(repeating: "a", count: 100)
            let applied = record.applyTerminalPrompt(prompt)
            #expect(applied == expected)
            #expect(record.name == (expected ? NoTaskStore.title(from: prompt) : name))
        }
    }

    @Test func respectsCustomNamesAndInactiveSessions() {
        let renamed = terminal("Release logs")
        var exited = terminal()
        exited.exited = true
        var agent = terminal()
        agent.kind = .agent
        for original in [renamed, exited, agent] {
            var record = original
            let applied = record.applyTerminalPrompt("New prompt")
            #expect(!applied)
            #expect(record == original)
        }
    }

    @Test func acceptsOnlyTopLevelPromptHooks() {
        var event = HookEvent(artelSessionID: "test", name: "SessionStart", prompt: "Check tests")
        #expect(event.terminalPrompt == nil)
        event.name = "UserPromptSubmit"
        #expect(event.terminalPrompt == "Check tests")
        event.isSubagent = true
        #expect(event.terminalPrompt == nil)
    }

    @Test func codexUsesSubmittedTextAndIgnoresComposer() {
        let screen = """
        ❯ codex
          >_ OpenAI Codex (v0.180.0)
        › Fix the layout
        • Working (0s • esc to interrupt)
        ────────────
        › Ask Codex to do anything
        ────────────
        """
        #expect(TerminalAgentPrompt.codex.submitted(in: screen) == "Fix the layout")
        #expect(TerminalAgentPrompt.codex.submitted(in: ">_ OpenAI Codex\n› Codex ignores my settings\n› ") == "Codex ignores my settings")
        #expect(TerminalAgentPrompt.codex.submitted(in: "› codex --no-daemon\n› ") == nil)
        #expect(TerminalAgentPrompt.codex.submitted(in: "› Unsent text\n? for shortcuts") == nil)
        #expect(TerminalAgentPrompt.codex.submitted(in: "› 1. Yes, proceed\n  2. No\nEnter to confirm") == nil)
        #expect(TerminalAgentPrompt.codex.submitted(in: "› /model\n› 1. Model\n› Next") == nil)
    }

    @Test func recognizesAgentHistoryButNotShellCommands() {
        #expect(TerminalAgentPrompt(command: "/opt/bin/claude") == .claude)
        #expect(TerminalAgentPrompt(command: "codex") == .codex)
        #expect(TerminalAgentPrompt(command: "kimi") == .kimi)
        for other in ["zsh", "bash", "git", "codex-helper", "python3", "node"] {
            #expect(TerminalAgentPrompt(command: other) == nil)
        }
        let claude = "❯ claude\nClaude Code v2.1\n❯ Review the patch\n⏺ Done\n❯ "
        #expect(TerminalAgentPrompt.claude.submitted(in: claude) == "Review the patch")
        #expect(TerminalAgentPrompt.kimi.submitted(in: "> First message\nResponse\n> ") == "First message")
    }
}
