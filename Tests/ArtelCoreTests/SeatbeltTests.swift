import Darwin
import Foundation
import Testing
@testable import ArtelCore

@Suite struct SeatbeltTests {
    private let profile = SeatbeltProfile(port: "18765", exitIP: "203.0.113.1")

    @Test func unconfiguredAndDamagedSettingsNeverChooseDirectAccess() throws {
        for json in ["{}", #"{"network":null}"#, #"{"network":{"mode":"seatbelt"}}"#] {
            let settings = try JSONDecoder.artel.decode(AppSettings.self, from: Data(json.utf8))
            #expect(throws: SeatbeltError.notConfigured) { try settings.network.profile(for: "claude") }
        }
        var direct = AgentNetwork()
        direct.mode = .direct
        let result = try direct.prepare(["gemini", "hello"], environment: ["NO_PROXY": "*"], agentID: "gemini", base: nil)
        #expect(result.command == ["gemini", "hello"])
        #expect(result.environment == ["NO_PROXY": "*"])
    }

    @Test func profilesCoverSessionsAndProviders() throws {
        var settings = AppSettings()
        settings.network.mode = .seatbelt
        settings.network.defaultProfile = profile
        let claude = SeatbeltProfile(port: "8888", exitIP: "203.0.113.2")
        let gemini = SeatbeltProfile(port: "8889", exitIP: "203.0.113.3", allowLocalServices: true)
        settings.network.overrides = ["claude": claude, "gemini": gemini]
        let roundTrip = try JSONDecoder.artel.decode(AppSettings.self, from: JSONEncoder.artel.encode(settings))
        let network = roundTrip.network
        #expect(network == settings.network)
        #expect(try network.profile() == profile)
        #expect(try network.profile(for: "kimi") == profile)
        #expect(try network.profile(for: "codex") == profile)
        #expect(try network.profile(for: "another-cli") == profile)
        #expect(try network.profile(for: "gemini") == gemini)
        #expect(try network.profile(for: "claude") == claude)
        #expect(try network.profile(for: "code-review", base: "claude") == claude)
        settings.network.overrides["claude"]?.exitIP = ""
        #expect(throws: SeatbeltError.invalidIP) { try settings.network.profile(for: "code-review", base: "claude") }
    }

    @Test func individualChoicesWorkWithoutGlobalSetup() throws {
        var network = AgentNetwork()
        network.setOverride(.seatbelt, for: "gemini")
        network.overrides["gemini"] = profile
        network.setOverride(.direct, for: "claude")
        let saved = try JSONDecoder.artel.decode(AgentNetwork.self, from: JSONEncoder.artel.encode(network))
        #expect(saved == network)
        #expect(try saved.profile(for: "gemini") == profile)
        #expect(try saved.profile(for: "claude") == nil)
        #expect(try saved.profile(for: "review", base: "claude") == nil)
        #expect(throws: SeatbeltError.notConfigured) { try saved.profile(for: "kimi") }
        #expect(throws: SeatbeltError.notConfigured) { try saved.profile() }
        #expect(saved.needsOfflineProbes)
    }

    @Test func overridesTakePriorityInBothDirections() throws {
        var network = AgentNetwork()
        network.mode = .direct
        network.setOverride(.seatbelt, for: "claude")
        #expect(throws: SeatbeltError.invalidIP) { try network.profile(for: "claude") }
        network.overrides["claude"] = profile
        #expect(try network.profile(for: "claude") == profile)
        #expect(try network.profile(for: "review", base: "claude") == profile)
        #expect(try network.profile(for: "kimi") == nil)
        #expect(network.needsOfflineProbes)
        network.setOverride(.direct, for: "review", base: "claude")
        #expect(try network.profile(for: "review", base: "claude") == nil)
        network.setOverride(nil, for: "review")
        #expect(try network.profile(for: "review", base: "claude") == profile)
        network.defaultProfile = profile
        network.mode = .seatbelt
        network.setOverride(.direct, for: "codex")
        #expect(try network.profile(for: "codex") == nil)
        #expect(try network.profile(for: "kimi") == profile)
        #expect(try network.profile() == profile)
        network.setOverride(nil, for: "codex")
        #expect(try network.profile(for: "codex") == profile)
    }

    @Test func previousSettingsRetainProtectedRoutes() throws {
        let json = """
        {"mode":"seatbelt","defaultProfile":{"port":"18765","exitIP":"203.0.113.1","allowLocalServices":false},
         "overrides":{"gemini":{"port":"8080","exitIP":"203.0.113.2","allowLocalServices":false}}}
        """
        let saved = try JSONDecoder.artel.decode(AgentNetwork.self, from: Data(json.utf8))
        #expect(try saved.profile(for: "claude") == profile)
        #expect(try saved.profile(for: "gemini")?.port == "8080")
        #expect(saved.directAgents.isEmpty)
        let direct = json.replacingOccurrences(of: "seatbelt", with: "direct")
        let mixed = try JSONDecoder.artel.decode(AgentNetwork.self, from: Data(direct.utf8))
        #expect(try mixed.profile(for: "claude") == nil)
        #expect(try mixed.profile(for: "gemini")?.port == "8080")
    }

    @Test func terminalChoiceIsIndependentFromAgentAndDefault() throws {
        var network = AgentNetwork()
        network.setOverride(.direct, for: "gemini")
        #expect(throws: SeatbeltError.notConfigured) { try network.profile(for: AgentNetwork.terminalID) }
        network.overrides[AgentNetwork.terminalID] = profile
        #expect(try network.profile(for: AgentNetwork.terminalID) == profile)
        #expect(try network.profile(for: "gemini") == nil)
        #expect(throws: SeatbeltError.notConfigured) { try network.profile(for: "claude") }
        network.mode = .seatbelt
        network.defaultProfile = profile
        network.setOverride(.direct, for: AgentNetwork.terminalID)
        #expect(try network.profile(for: AgentNetwork.terminalID) == nil)
        #expect(try network.profile(for: "claude") == profile)
    }

    @Test func invalidInputsCannotAlterRulesOrBypassProtection() throws {
        var p = profile
        for ip in ["", "203.0.113.256", "127.1", "localhost", "203.0.113.1\u{0}x", "https://203.0.113.1"] {
            p.exitIP = ip
            #expect(throws: SeatbeltError.invalidIP) { try p.validate() }
        }
        p.exitIP = profile.exitIP
        for port in ["", "0", "65536", "001", "80 ", "-1", "*", "80\")) (allow default)"] {
            p.port = port
            #expect(throws: SeatbeltError.invalidPort) { try p.restricted(["/usr/bin/true"]) }
        }
        try profile.checkExit(Data("203.0.113.1\n".utf8))
        for value in ["", "203.0.113.10", "203.0.113.1\n203.0.113.2"] {
            #expect(throws: SeatbeltError.wrongIP) { try profile.checkExit(Data(value.utf8)) }
        }
    }

    @Test func commandAndEnvironmentAreScoped() throws {
        let args = ["gemini", "--prompt", "test; $HOME \"\n", "--model", "custom"]
        let hook = "/tmp/path with spaces/\".sock"
        var p = profile
        let launch = try p.restricted(args, hook: hook)
        #expect(launch[0] == "/usr/bin/sandbox-exec")
        #expect(launch[2].contains(#"(remote tcp "localhost:18765")"#))
        #expect(!launch[2].contains("localhost:*"))
        #expect(!launch[2].contains(hook))
        #expect(launch[3] == "-DHOOK=\(hook)")
        #expect(launch.suffix(args.count + 1) == ["--"] + args)
        let env = p.environment(["no_proxy": "*", "HTTP_PROXY": "other", "PATH": "/bin"], session: true)
        for key in ["HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"] {
            #expect(env[key] == "http://127.0.0.1:18765")
        }
        #expect(env["no_proxy"] == "" && env["NO_PROXY"] == "")
        #expect(env["PATH"] == "/bin")
        p.allowLocalServices = true
        #expect(try p.restricted(args, hook: hook)[2].contains("localhost:*"))
        #expect(try !p.restricted(args)[2].contains("localhost:*"))
        #expect(p.environment([:])["NO_PROXY"] == "")
        #expect(p.environment([:], session: true)["no_proxy"] == "localhost,127.0.0.1,::1")
    }

    @Test func codexCanSynchronizeManagedPreferences() throws {
        let session = try profile.restricted(["/custom/cli", "--no-daemon"], hook: "/tmp/hook.sock", agentID: CodexAgent.id)
        let standalone = try profile.restricted(["/opt/bin/codex"], hook: "/tmp/hook.sock")
        let usage = try profile.restricted(["/custom/cli", "app-server"], agentID: CodexAgent.id)
        for policy in [session[2], standalone[2], usage[2]] {
            #expect(policy.contains(#"(global-name "com.apple.cfprefsd.agent")"#))
            #expect(policy.contains(#"(global-name "com.apple.cfprefsd.daemon")"#))
            #expect(policy.contains(#"(allow ipc-posix-shm-read* (ipc-posix-name-prefix "apple.cfprefs."))"#))
            #expect(!policy.contains("localhost:*"))
            #expect(!policy.contains("user-preference-write"))
        }
        #expect(!usage[2].contains("unix-socket"))
        #expect(try !profile.restricted(["/bin/zsh"], hook: "/tmp/hook.sock")[2].contains("cfprefs"))
    }

    @Test func limitCredentialsTravelOnlyOnStdin() throws {
        for request in [ClaudeUsage.request(ClaudeUsage.usageURL, token: "fake-private-value"),
                        ClaudeUsage.request(ClaudeUsage.profileURL, token: "fake-private-value"),
                        KimiUsage.request(KimiUsage.defaultBaseURL, token: "fake-private-value")] {
            let (command, headers) = try profile.curlRequest(request, limit: 1024)
            #expect(command[0] == "/usr/bin/sandbox-exec")
            #expect(!command.joined().contains("fake-private-value"))
            #expect(command.contains("http://127.0.0.1:18765"))
            #expect(command.contains("--disable") && command.contains("@-") && command.contains("--noproxy"))
            #expect(!command.contains("--location"))
            #expect(String(decoding: headers, as: UTF8.self).contains("Authorization: Bearer fake-private-value\n"))
        }
        let http = URLRequest(url: URL(string: "http://example.org/")!)
        #expect(throws: SeatbeltError.invalidRequest) { try profile.curlRequest(http, limit: 1024) }
        let response = try #require(SeatbeltProfile.parse("{\n}\n429\n60", limit: 1024))
        #expect(response.status == 429 && response.retryAfter == 60)
        #expect(response.body == Data("{\n}".utf8))
        #expect(SeatbeltProfile.parse("too long\n200\n", limit: 1) == nil)
        #expect(SeatbeltProfile.parse("truncated", limit: 100) == nil)
    }

    @Test func localProxyAndOtherPortAreIsolated() throws {
        let proxy = try Listener()
        let other = try Listener()
        defer { proxy.close(); other.close() }
        let p = SeatbeltProfile(port: proxy.port, exitIP: profile.exitIP)
        func connect(_ port: String, agentID: String? = nil) throws -> ProcessResult {
            let command = try p.restricted(["/bin/sh", "-c", #"exec /usr/bin/nc -nz -w 1 127.0.0.1 "$1""#, "probe", port],
                                           hook: "/private/tmp/adel-test.sock", agentID: agentID)
            return try Shell.run(command[0], Array(command.dropFirst()), timeout: 3)
        }
        let allowed = try connect(proxy.port)
        #expect(allowed.ok, "\(allowed.stderr)")
        let denied = try connect(other.port)
        #expect(!denied.ok)
        let agyDenied = try connect(other.port, agentID: AntigravityAgent.id)
        #expect(!agyDenied.ok)
        #expect(try connect(proxy.port, agentID: CodexAgent.id).ok)
        #expect(try !connect(other.port, agentID: CodexAgent.id).ok)
        #expect(!other.hasClient)
    }

    @Test func proxyConnectReceivesNoBearerToken() async throws {
        let proxy = try Listener()
        defer { proxy.close() }
        let p = SeatbeltProfile(port: proxy.port, exitIP: profile.exitIP, allowLocalServices: true)
        let request = ClaudeUsage.request(URL(string: "https://provider.invalid/usage")!, token: "fake-private-value")
        let (command, headers) = try p.curlRequest(request, limit: 1024)
        let checker = Task.detached { try proxy.rejectConnect() }
        let result = try Shell.run(command[0], Array(command.dropFirst()), environment: ["NO_PROXY": "*"],
                                   timeout: 5, input: headers)
        let connect = try await checker.value
        #expect(!result.ok)
        #expect(connect.hasPrefix("CONNECT provider.invalid:443 "))
        #expect(!connect.contains("fake-private-value"))
        #expect(!result.stdout.contains("fake-private-value"))
        #expect(!result.stderr.contains("fake-private-value"))
    }

    @Test func shellInputIsBoundedByTheOutputLimit() throws {
        let input = Data(repeating: 65, count: 100_000)
        let result = try Shell.run("/bin/cat", [], timeout: 3, maxOutputBytes: 500, input: input)
        #expect(result.ok)
        #expect(result.stdout == String(repeating: "A", count: 500))
    }

    @Test func failedProxyStopsLimitsAndLaunches() async throws {
        let proxy = try Listener()
        defer { proxy.close() }
        var network = AgentNetwork()
        network.mode = .direct
        let protected = SeatbeltProfile(port: proxy.port, exitIP: profile.exitIP)
        network.overrides = ["claude": protected, "gemini": protected, "codex": protected, "agy": protected]
        let p = try #require(try network.profile(for: ClaudeCodeAgent.id))
        let checker = Task.detached {
            try proxy.rejectConnect()
        }
        let request = ClaudeUsage.request(ClaudeUsage.usageURL, token: "fake-private-value")
        #expect(throws: SeatbeltError.unavailable) { try p.fetch(request) }
        let connect = try await checker.value
        #expect(connect.hasPrefix("CONNECT api.ipify.org:443 "))
        #expect(!connect.contains("fake-private-value"))
        let second = Task.detached { try proxy.rejectConnect() }
        #expect(throws: SeatbeltError.unavailable) {
            try network.prepare(["gemini"], environment: [:], agentID: "gemini", base: nil)
        }
        _ = try await second.value
        let third = Task.detached { try proxy.rejectConnect() }
        #expect(throws: SeatbeltError.unavailable) {
            try CodexUsage.read(executable: "/missing", environment: [:], profile: network.profile(for: CodexAgent.id))
        }
        _ = try await third.value
        let fourth = Task.detached { try proxy.rejectConnect() }
        #expect(throws: SeatbeltError.unavailable) {
            try AntigravityUsage.read(executable: "/missing", environment: [:], profile: protected)
        }
        #expect(try await fourth.value.hasPrefix("CONNECT api.ipify.org:443 "))
        let fifth = Task.detached { try proxy.rejectConnect() }
        #expect(throws: SeatbeltError.unavailable) {
            try network.prepare(["agy", "--no-server"], environment: [:], agentID: AntigravityAgent.id, base: nil)
        }
        _ = try await fifth.value
    }

    private struct Listener: Sendable {
        let fd: Int32
        let port: String

        init() throws {
            let socketFD = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ready = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(socketFD, $0, length) == 0 && listen(socketFD, 5) == 0 && getsockname(socketFD, $0, &length) == 0
                }
            }
            guard ready else {
                Darwin.close(socketFD)
                throw POSIXError(.EADDRNOTAVAIL)
            }
            fd = socketFD
            port = String(UInt16(bigEndian: address.sin_port))
        }

        func close() { Darwin.close(fd) }

        var hasClient: Bool {
            var watch = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            return poll(&watch, 1, 0) > 0
        }

        func rejectConnect() throws -> String {
            var watch = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&watch, 1, 3000) > 0 else { throw POSIXError(.ETIMEDOUT) }
            let client = accept(fd, nil, nil)
            guard client >= 0 else { throw POSIXError(.ECONNABORTED) }
            defer { Darwin.close(client) }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { throw POSIXError(.EIO) }
            let response = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n"
            _ = write(client, response, response.utf8.count)
            return String(decoding: buffer.prefix(count), as: UTF8.self)
        }
    }
}
