import Darwin
import Foundation

public struct AgentNetwork: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case undecided, direct, seatbelt
    }

    public static let terminalID = ":terminal"

    public var mode: Mode = .undecided
    public var defaultProfile = SeatbeltProfile()
    public var overrides: [String: SeatbeltProfile] = [:]
    public var directAgents: Set<String> = []
    public var servers: [SeatbeltServer] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decode(Mode.self, forKey: .mode)
        defaultProfile = try c.decode(SeatbeltProfile.self, forKey: .defaultProfile)
        overrides = try c.decode([String: SeatbeltProfile].self, forKey: .overrides)
        directAgents = try c.decodeIfPresent(Set<String>.self, forKey: .directAgents) ?? []
        servers = try c.decodeIfPresent([SeatbeltServer].self, forKey: .servers) ?? []
    }

    public func server(id: UUID?) -> SeatbeltServer? {
        guard let id else { return nil }
        return servers.first { $0.id == id }
    }

    public func server(for agentID: String? = nil, base: String? = nil) -> SeatbeltServer? {
        guard mode(for: agentID, base: base) == .seatbelt else { return nil }
        let raw = agentID.flatMap { overrides[$0] } ?? base.flatMap { overrides[$0] } ?? defaultProfile
        return server(id: raw.serverID)
    }

    public func referencedServers() -> [SeatbeltServer] {
        var ids = Set<UUID>()
        if mode == .seatbelt, let id = defaultProfile.serverID { ids.insert(id) }
        for profile in overrides.values {
            if let id = profile.serverID { ids.insert(id) }
        }
        return servers.filter { ids.contains($0.id) }
    }

    public mutating func upsertServer(_ server: SeatbeltServer) {
        var normalized = server
        normalized.normalize()
        if let index = servers.firstIndex(where: { $0.id == normalized.id }) {
            servers[index] = normalized
        } else {
            servers.append(normalized)
        }
        if defaultProfile.serverID == normalized.id {
            defaultProfile.port = normalized.localPort
            defaultProfile.exitIP = normalized.exitIP
        }
        for key in overrides.keys where overrides[key]?.serverID == normalized.id {
            overrides[key]?.port = normalized.localPort
            overrides[key]?.exitIP = normalized.exitIP
        }
    }

    public mutating func removeServer(id: UUID) {
        servers.removeAll { $0.id == id }
        if defaultProfile.serverID == id {
            defaultProfile.serverID = nil
            defaultProfile.exitIP = ""
        }
        for key in overrides.keys where overrides[key]?.serverID == id {
            overrides[key]?.serverID = nil
            overrides[key]?.exitIP = ""
        }
    }

    public func nextAvailableLocalPort(startingAt start: UInt16 = 18765) -> String {
        var used = Set<UInt16>()
        for server in servers {
            if let p = server.localPortNumber { used.insert(p) }
        }
        if defaultProfile.serverID == nil, !defaultProfile.exitIP.isEmpty,
           let p = SeatbeltServer.parsePort(defaultProfile.port) {
            used.insert(p)
        }
        for profile in overrides.values where profile.serverID == nil && !profile.exitIP.isEmpty {
            if let p = SeatbeltServer.parsePort(profile.port) { used.insert(p) }
        }
        for port in start...UInt16.max where !used.contains(port) {
            return String(port)
        }
        for port in UInt16(1024)..<start where !used.contains(port) {
            return String(port)
        }
        return String(start)
    }

    public var needsOfflineProbes: Bool { mode != .direct || !overrides.isEmpty }

    public func overrideMode(for id: String) -> Mode? {
        if overrides[id] != nil { return .seatbelt }
        return directAgents.contains(id) ? .direct : nil
    }

    public func mode(for agentID: String?, base: String? = nil) -> Mode {
        agentID.flatMap(overrideMode) ?? base.flatMap(overrideMode) ?? mode
    }

    public mutating func setOverride(_ choice: Mode?, for id: String, base: String? = nil) {
        if choice == .seatbelt {
            var resolved = overrides[id] ?? base.flatMap { overrides[$0] } ?? defaultProfile
            if resolved.serverID == nil, resolved.exitIP.isEmpty, let first = servers.first {
                resolved.serverID = first.id
                resolved.port = first.localPort
                resolved.exitIP = first.exitIP
            }
            overrides[id] = resolved
        } else {
            overrides[id] = nil
        }
        if choice == .direct { directAgents.insert(id) }
        else { directAgents.remove(id) }
    }

    public func profile(for agentID: String? = nil, base: String? = nil) throws -> SeatbeltProfile? {
        let resolved = mode(for: agentID, base: base)
        guard resolved != .undecided else { throw SeatbeltError.notConfigured }
        guard resolved == .seatbelt else { return nil }
        var profile = agentID.flatMap { overrides[$0] } ?? base.flatMap { overrides[$0] } ?? defaultProfile
        if let serverID = profile.serverID {
            guard let server = server(id: serverID) else { throw SeatbeltServerError.serverNotFound }
            try server.validateForSeatbelt()
            profile.port = server.trimmedLocalPort
            profile.exitIP = server.trimmedExitIP
        }
        try profile.validate()
        return profile
    }

    public func version(_ executable: String, environment: [String: String], timeout: TimeInterval) throws -> ProcessResult {
        let command = [executable, "--version"]
        let args = SeatbeltProfile.sandbox(command, network: "")
        return try Shell.run(args[0], Array(args.dropFirst()), environment: environment, timeout: timeout,
                             maxOutputBytes: 16_384)
    }

    public func prepare(_ command: [String], environment: [String: String], agentID: String?, base: String?) throws
        -> (command: [String], environment: [String: String], profile: SeatbeltProfile?) {
        guard let profile = try profile(for: agentID, base: base) else { return (command, environment, nil) }
        try profile.verify()
        let hook = AppPaths.socket.resolvingSymlinksInPath().path
        let launch = try profile.restricted(command, hook: hook, agentID: base ?? agentID)
        return (launch, profile.environment(environment, session: true), profile)
    }
}

public enum SeatbeltError: LocalizedError {
    case notConfigured, invalidPort, invalidIP, invalidHome, unavailable, wrongIP, invalidRequest, requestFailed

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Choose a network mode in Settings → Network."
        case .invalidPort: "Enter a local HTTP proxy port from 1 to 65535."
        case .invalidIP: "Enter the expected public IPv4 address of your proxy."
        case .invalidHome: "Use an absolute path or a path starting with ~/ for the Antigravity home."
        case .unavailable: "Seatbelt could not verify the local proxy through api.ipify.org. Check the proxy and its port."
        case .wrongIP: "The proxy returned a different exit IP. Adel blocked the connection."
        case .invalidRequest: "Protected limit requests require a valid HTTPS URL and headers."
        case .requestFailed: "The protected limits request failed. Check the local proxy."
        }
    }
}

public struct SeatbeltProfile: Codable, Equatable, Hashable, Sendable {
    public var port: String
    public var exitIP: String
    public var allowLocalServices: Bool
    public var agyHome: String?
    public var serverID: UUID?

    public init(port: String = "18765", exitIP: String = "", allowLocalServices: Bool = false,
                agyHome: String? = nil, serverID: UUID? = nil) {
        self.port = port
        self.exitIP = exitIP
        self.allowLocalServices = allowLocalServices
        self.agyHome = agyHome
        self.serverID = serverID
    }

    public func validate() throws {
        guard let number = UInt16(port), number > 0, String(number) == port else { throw SeatbeltError.invalidPort }
        var address = in_addr()
        guard !exitIP.utf8.contains(0), inet_pton(AF_INET, exitIP, &address) == 1 else { throw SeatbeltError.invalidIP }
        if let agyHome, !(agyHome.hasPrefix("/") || agyHome.hasPrefix("~/")) || agyHome.rangeOfCharacter(from: .controlCharacters) != nil {
            throw SeatbeltError.invalidHome
        }
    }

    private var proxy: String { "http://127.0.0.1:\(port)" }

    public func environment(_ original: [String: String], session: Bool = false) -> [String: String] {
        var env = original
        if let agyHome { env["HOME"] = (agyHome as NSString).expandingTildeInPath }
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY"] {
            env[key] = proxy
            env[key.lowercased()] = proxy
        }
        let bypass = session && allowLocalServices ? "localhost,127.0.0.1,::1" : ""
        env["NO_PROXY"] = bypass
        env["no_proxy"] = bypass
        env["NODE_USE_ENV_PROXY"] = "1"
        return env
    }

    static func sandbox(_ command: [String], network: String, hook: String? = nil) -> [String] {
        let rules = """
        (version 1)
        (deny default)
        (allow process-exec process-fork)
        (allow process-info* signal (target same-sandbox))
        (allow file-read* file-test-existence file-write* file-map-executable file-ioctl pseudo-tty)
        (deny file-ioctl (ioctl-command 2147578994) (with no-report))
        (allow sysctl-read)
        (deny sysctl-read (sysctl-name-prefix "net."))
        (allow mach-lookup
            (global-name "com.apple.bsd.dirhelper")
            (global-name "com.apple.system.opendirectoryd.membership")
            (global-name "com.apple.SecurityServer")
            (global-name "com.apple.securityd")
            (global-name "com.apple.securityd.xpc")
            (global-name "com.apple.trustd")
            (global-name "com.apple.trustd.agent")
            (global-name "com.apple.TrustEvaluationAgent"))
        \(network)
        """
        var args = ["/usr/bin/sandbox-exec", "-p", rules]
        if let hook { args.append("-DHOOK=\(hook)") }
        return args + ["--"] + command
    }

    func restricted(_ command: [String], hook: String? = nil, agentID: String? = nil) throws -> [String] {
        try validate()
        let sessionExecutable = hook == nil ? nil : command.first.map { ($0 as NSString).lastPathComponent }
        var rules = #"(allow network-outbound (remote tcp "localhost:\#(port)"))"#
        if agentID == CodexAgent.id || sessionExecutable == "codex" {
            rules += """

            (allow mach-lookup
                (global-name "com.apple.cfprefsd.agent")
                (global-name "com.apple.cfprefsd.daemon"))
            (allow ipc-posix-shm-read* (ipc-posix-name-prefix "apple.cfprefs."))
            """
        }
        if agentID == AntigravityAgent.id || sessionExecutable == "agy" || (hook != nil && allowLocalServices) {
            rules += """

            (allow network-bind network-inbound (local tcp "localhost:*"))
            """
        }
        if hook != nil {
            rules += """

            (allow network-outbound (remote unix-socket (literal (param "HOOK"))))
            """
            if allowLocalServices {
                rules += """

                (allow network-outbound (remote tcp "localhost:*"))
                """
            }
        }
        return Self.sandbox(command, network: rules, hook: hook)
    }

    public func verify() throws {
        try validate()
        let detected = try Self.detectExitIP(port: port)
        guard detected == exitIP else { throw SeatbeltError.wrongIP }
    }

    public static func detectExitIP(port: String) throws -> String {
        guard let number = UInt16(port), number > 0, String(number) == port else { throw SeatbeltError.invalidPort }
        try Task.checkCancellation()
        let probe = SeatbeltProfile(port: port, exitIP: "0.0.0.0")
        var request = URLRequest(url: URL(string: "https://api.ipify.org/")!)
        request.setValue("Artel/0.3", forHTTPHeaderField: "User-Agent")
        let response: Response
        do {
            response = try probe.get(request, limit: 64)
        } catch {
            throw SeatbeltError.unavailable
        }
        guard response.status == 200 else { throw SeatbeltError.unavailable }
        let ip = String(data: response.body, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard SeatbeltServer.isValidIPv4(ip) else { throw SeatbeltError.wrongIP }
        return ip
    }

    func checkExit(_ body: Data) throws {
        guard String(data: body, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines) == exitIP else {
            throw SeatbeltError.wrongIP
        }
    }

    public struct Response: Sendable {
        public let status: Int
        public let body: Data
        public let retryAfter: TimeInterval?
    }

    public func fetch(_ request: URLRequest) throws -> Response {
        try verify()
        try Task.checkCancellation()
        return try get(request, limit: 1_048_576)
    }

    func curlRequest(_ request: URLRequest, limit: Int) throws -> (command: [String], headers: Data) {
        guard let url = request.url, url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, request.httpMethod == "GET" else {
            throw SeatbeltError.invalidRequest
        }
        var headers = Data()
        for (key, value) in request.allHTTPHeaderFields ?? [:] {
            let line = "\(key): \(value)"
            guard line.rangeOfCharacter(from: .controlCharacters) == nil else { throw SeatbeltError.invalidRequest }
            headers.append(contentsOf: (line + "\n").utf8)
        }
        guard headers.count <= 32_768 else { throw SeatbeltError.invalidRequest }
        let command = try restricted([
            "/usr/bin/curl", "--disable", "--silent", "--globoff", "--proto", "=https",
            "--proxy", proxy, "--noproxy", "", "--connect-timeout", "6", "--max-time", "15",
            "--max-filesize", String(limit), "--header", "@-", "--write-out", "\n%{response_code}\n%header{retry-after}",
            "--url", url.absoluteString
        ])
        return (command, headers)
    }

    private func get(_ request: URLRequest, limit: Int) throws -> Response {
        let (command, headers) = try curlRequest(request, limit: limit)
        let result = try Shell.run(command[0], Array(command.dropFirst()), environment: ["PATH": "/usr/bin:/bin"],
                                   timeout: 17, maxOutputBytes: limit + 256, input: headers)
        guard result.ok, let response = Self.parse(result.stdout, limit: limit) else { throw SeatbeltError.requestFailed }
        return response
    }

    static func parse(_ output: String, limit: Int) -> Response? {
        guard let last = output.lastIndex(of: "\n"), let first = output[..<last].lastIndex(of: "\n"),
              let code = Int(output[output.index(after: first)..<last]), (100...599).contains(code),
              output[..<first].utf8.count <= limit else { return nil }
        return Response(status: code, body: Data(output[..<first].utf8),
                        retryAfter: TimeInterval(output[output.index(after: last)...]))
    }
}
