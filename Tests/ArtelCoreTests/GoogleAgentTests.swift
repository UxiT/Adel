import Foundation
import Testing
@testable import ArtelCore

@Suite struct GoogleAgentTests {
    private let spec = LaunchSpec(executable: "/opt/bin/agy", name: "Test", model: "custom", permissionMode: "plan",
                                  settingsFile: "unused", conversationID: "test", resume: false,
                                  initialPrompt: "--flag\nhello $HOME", addDirs: ["/a b", "/repo"])

    @Test func interactiveCommands() {
        let agy = CodingAgents.agent(forID: "agy")
        #expect(agy is AntigravityAgent)
        #expect(!agy.supportsHooks && !agy.isCustom)
        #expect(agy.command(for: spec) == ["/opt/bin/agy", "--no-server", "--mode", "plan", "--model", "custom",
            "--add-dir", "/a b", "--add-dir", "/repo", "--prompt-interactive=--flag\nhello $HOME"])
        var geminiSpec = spec
        geminiSpec.executable = "/opt/bin/gemini"
        let gemini = CodingAgents.agent(forID: "gemini")
        #expect(gemini is GeminiAgent)
        #expect(!gemini.supportsHooks && !gemini.isCustom)
        #expect(gemini.command(for: geminiSpec) == ["/opt/bin/gemini", "--approval-mode", "plan", "--model", "custom",
            "--include-directories", "/a b", "--include-directories", "/repo", "--prompt-interactive=--flag\nhello $HOME"])
    }

    @Test func settingsAndProfileInheritance() throws {
        var settings = AppSettings()
        settings.agyPath = "/test/agy"
        settings.geminiPath = "/test/gemini"
        settings.network.mode = .direct
        let first = SeatbeltProfile(port: "8123", exitIP: "203.0.113.1")
        let second = SeatbeltProfile(port: "8124", exitIP: "203.0.113.2")
        settings.network.overrides = ["agy": first, "gemini": second]
        settings.defaultAgentID = "agy"
        let decoded = try JSONDecoder.artel.decode(AppSettings.self, from: JSONEncoder.artel.encode(settings))
        #expect(decoded.effectiveDefaultAgentID == "agy")
        #expect(decoded.agyPath == settings.agyPath && decoded.geminiPath == settings.geminiPath)
        for id in ["agy", "gemini"] {
            let config = CustomAgentConfig(id: "mine", name: "Test", extends: id)
            #expect(config.validate().isEmpty)
            let agent = CustomAgent(config: config, scope: .global, fileURL: URL(fileURLWithPath: "/tmp/test.toml"))
            #expect(agent.effectiveHookDriver == nil)
            #expect(try decoded.network.profile(for: agent.agentID, base: agent.baseAgentID) == (id == "agy" ? first : second))
            let legacy = CustomAgentConfig(id: id, name: "Legacy", executable: id)
            #expect(legacy.validate().isEmpty)
            let custom = CustomAgent(config: legacy, scope: .global, fileURL: agent.fileURL)
            #expect(CodingAgents.find(id: id, custom: [custom])?.displayName == "Legacy")
        }
    }

    @Test func quotaWindows() throws {
        let json = """
        {"command":{"name":"usage","data":{"groups":[
          {"buckets":[{"id":"3p-weekly","remaining_fraction":0.55},{"id":"3p-5h","remaining_fraction":0.5,"disabled":true}]},
          {"buckets":[{"id":"gemini-weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},
                      {"id":"gemini-5h","remaining_fraction":0.75,"reset_time":"2027-01-01T00:00:00Z"}]}
        ]}}}
        """
        let windows = try AntigravityUsage.parse(Data(json.utf8))
        #expect(windows.map(\.id) == ["session", "weekly", "3p-weekly"])
        #expect(windows[0].usedPercent == 25)
        #expect(windows[0].resetsAt != nil)
        #expect(windows[1].resetsAt == nil)
        #expect(throws: AntigravityUsage.Failure.unavailable) { try AntigravityUsage.parse(Data("{}".utf8)) }
    }

    @Test func quotaSandboxOnlyAllowsProxyOutbound() throws {
        let profile = SeatbeltProfile(port: "8178", exitIP: "203.0.113.2", allowLocalServices: true)
        let policy = try profile.restricted(["agy", "usage", "--json"], agentID: AntigravityAgent.id)[2]
        #expect(policy.contains(#"(local tcp "localhost:*")"#))
        #expect(policy.contains(#"(remote tcp "localhost:8178")"#))
        #expect(!policy.contains(#"(remote tcp "localhost:*")"#))
        #expect(!policy.contains("unix-socket"))
    }

    @Test func protectedAgyHomeIsSharedWithItsUsageCommand() throws {
        var profile = SeatbeltProfile(exitIP: "203.0.113.12")
        profile.agyHome = "/tmp/isolated CLI"
        var network = AgentNetwork()
        network.overrides[AntigravityAgent.id] = profile
        let saved = try JSONDecoder.artel.decode(AgentNetwork.self, from: JSONEncoder.artel.encode(network))
        let selected = try #require(try saved.profile(for: "agy"))
        for session in [true, false] {
            let env = selected.environment(["HOME": "/tmp/default"], session: session)
            #expect(env["HOME"] == profile.agyHome)
        }
        #expect(saved.defaultProfile.agyHome == nil)
        profile.agyHome = "../other"
        #expect(throws: SeatbeltError.invalidHome) { try profile.validate() }
    }
}
