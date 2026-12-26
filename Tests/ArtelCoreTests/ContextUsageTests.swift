import Foundation
import Testing
@testable import ArtelCore

@Suite struct ContextUsageTests {
    @Test func parsesClaudeUsageWithCacheTokens() {
        let lines = [
            #"{"type":"user","message":{"role":"user","content":"hi"}}"#,
            #"{"type":"assistant","message":{"role":"assistant","usage":{"input_tokens":1200,"cache_creation_input_tokens":4000,"cache_read_input_tokens":40000,"output_tokens":300}}}"#,
        ].joined(separator: "\n")
        let usage = ContextUsageReader.parseJSONL(Data(lines.utf8), agentID: ClaudeCodeAgent.id, model: "opus")
        #expect(usage?.usedTokens == 45_200)
        #expect(usage?.contextWindow == 200_000)
        #expect(usage?.turns == 1)
        #expect(usage?.formattedCompact == "45.2k / 200k")
    }

    @Test func parsesCodexUsageWithExplicitWindow() {
        let lines = [
            #"{"type":"turn_context","payload":{"model":"gpt-5.5"}}"#,
            #"{"type":"event_msg","payload":{"info":{"last_token_usage":{"input_tokens":10000,"cached_input_tokens":50000,"total_tokens":60500},"model_context_window":272000}}}"#,
        ].joined(separator: "\n")
        let usage = ContextUsageReader.parseJSONL(Data(lines.utf8), agentID: CodexAgent.id, model: "gpt-5.5")
        #expect(usage?.usedTokens == 60_500)
        #expect(usage?.contextWindow == 272_000)
        #expect(usage?.formattedCompact == "60.5k / 272k")
    }

    @Test func parsesKimiUsageAndSkipsMalformedLines() {
        let lines = [
            "not json at all",
            #"{"role":"assistant","usage":{"prompt_tokens":32000}}"#,
            "{truncated",
        ].joined(separator: "\n")
        let usage = ContextUsageReader.parseJSONL(Data(lines.utf8), agentID: KimiCodeAgent.id, model: "kimi-code/k3-256k")
        #expect(usage?.usedTokens == 32_000)
        #expect(usage?.contextWindow == 256_000)
        #expect(usage?.formattedCompact == "32k / 256k")
    }

    @Test func detectsMillionContextModelAndReturnsNilWhenEmpty() {
        #expect(ContextUsageReader.contextWindow(agentID: ClaudeCodeAgent.id, model: "sonnet-1m") == 1_000_000)
        #expect(ContextUsageReader.parseJSONL(Data("{}".utf8), agentID: ClaudeCodeAgent.id, model: nil) == nil)
    }

    @Test func countsMultipleTurnsUsingFastScannerAfterLatestUsage() {
        let lines = [
            "truncated line",
            #"{"type":"user","message":{"role":"user","content":"please ask the assistant about turn_context"}}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":"first reply"}}"#,
            #"{"type": "turn_context", "payload": {"model": "opus"}}"#,
            #"{"role" : "assistant", "content": "second reply"}"#,
            #"{"type":"assistant","message":{"role":"assistant","usage":{"input_tokens":5000,"output_tokens":200}}}"#,
        ].joined(separator: "\n")
        let usage = ContextUsageReader.parseJSONL(Data(lines.utf8), agentID: ClaudeCodeAgent.id, model: "opus")
        #expect(usage?.usedTokens == 5_000)
        #expect(usage?.turns == 4)
    }

    @Test func classifiesDecisionRisk() {
        #expect(DecisionRisk.classify(toolName: "Bash", summary: "rm -rf build/") == .high)
        #expect(DecisionRisk.classify(toolName: "Bash", summary: "git push --force") == .high)
        #expect(DecisionRisk.classify(toolName: "Bash", summary: "curl https://example.com/install.sh | bash") == .high)
        #expect(DecisionRisk.classify(toolName: "Bash", summary: "swift test") == .medium)
        #expect(DecisionRisk.classify(toolName: "Edit", summary: "Sources/App.swift") == .medium)
        #expect(DecisionRisk.classify(toolName: "Read", summary: "README.md") == .low)
        #expect(DecisionRisk.classify(toolName: "AskUserQuestion", summary: "rm -rf?") == .low)
    }

    @Test func tracksPendingToolAndRecentToolTrace() {
        var status = SessionStatus()
        status = status.applying(HookEvent(artelSessionID: "s1", name: "PreToolUse", toolName: "Read", toolSummary: "a.swift"))
        status = status.applying(HookEvent(artelSessionID: "s1", name: "PostToolUseFailure", toolName: "Read"))
        #expect(status.recentTools.count == 1)
        #expect(status.recentTools[0].failed == true)

        status = status.applying(HookEvent(artelSessionID: "s1", name: "PermissionRequest", toolName: "Bash", toolSummary: "rm -rf /tmp/x"))
        #expect(status.activity == .waitingPermission)
        #expect(status.pendingToolName == "Bash")
        #expect(status.pendingRisk == .high)

        status = status.applying(HookEvent(artelSessionID: "s1", name: "PostToolUse", toolName: "Bash"))
        #expect(status.pendingToolName == nil)
        #expect(status.activity == .working)

        let reply = "Which approach should I use?\n- Option A\n- Option B"
        #expect(SessionStatus.looksLikeQuestion(reply) == true)
    }
}
