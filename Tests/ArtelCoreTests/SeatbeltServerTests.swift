import Darwin
import Foundation
import Testing
@testable import ArtelCore

@Suite struct SeatbeltServerTests {
    @Test func serverValidationRejectsInjectionAndInvalidPorts() throws {
        let server = SeatbeltServer(name: "EU VPS", host: "203.0.113.10", sshPort: "22",
                                    username: "root", authMethod: .sshKey,
                                    privateKeyPath: "~/.ssh/id_ed25519",
                                    localPort: "18765", remotePort: "8888", exitIP: "203.0.113.10")
        try server.validateConnection()
        try server.validateForSeatbelt()

        for badHost in ["", "-oProxyCommand=id", "user@host", "host/path", "bad host", "1.2.3.4\n"] {
            var copy = server
            copy.host = badHost
            #expect(throws: SeatbeltServerError.invalidHost) { try copy.validateConnection() }
        }

        for badUser in ["", "-root", "root@host", "a/b", "my user"] {
            var copy = server
            copy.username = badUser
            #expect(throws: SeatbeltServerError.invalidUsername) { try copy.validateConnection() }
        }

        for badPort in ["", "0", "65536", "0022", "22a"] {
            var copy = server
            copy.sshPort = badPort
            #expect(throws: SeatbeltServerError.invalidSSHPort) { try copy.validateConnection() }
            copy = server
            copy.localPort = badPort
            #expect(throws: SeatbeltServerError.invalidLocalPort) { try copy.validateConnection() }
            copy = server
            copy.remotePort = badPort
            #expect(throws: SeatbeltServerError.invalidRemotePort) { try copy.validateConnection() }
        }

        var missingKey = server
        missingKey.privateKeyPath = nil
        #expect(throws: SeatbeltServerError.missingPrivateKey) { try missingKey.validateConnection() }

        var badKey = server
        badKey.privateKeyPath = "-i/etc/passwd"
        #expect(throws: SeatbeltServerError.invalidPrivateKeyPath) { try badKey.validateConnection() }

        var passwordServer = server
        passwordServer.authMethod = .password
        passwordServer.privateKeyPath = nil
        try passwordServer.validateConnection()

        var unverified = server
        unverified.exitIP = ""
        #expect(throws: SeatbeltServerError.exitIPNotVerified) { try unverified.validateForSeatbelt() }

        var invalidExit = server
        invalidExit.exitIP = "999.0.0.1"
        #expect(throws: SeatbeltError.invalidIP) { try invalidExit.validateForSeatbelt() }
    }

    @Test func networkResolvesSavedServersAndKeepsPortsUnique() throws {
        var network = AgentNetwork()
        var first = SeatbeltServer(name: "Paris", host: "203.0.113.10", privateKeyPath: "~/.ssh/id_ed25519",
                                   localPort: "18765", remotePort: "8888", exitIP: "203.0.113.10",
                                   tinyProxyConfigured: true)
        network.upsertServer(first)
        #expect(network.nextAvailableLocalPort() == "18766")

        let second = SeatbeltServer(name: "Frankfurt", host: "198.51.100.20", privateKeyPath: "~/.ssh/id_ed25519",
                                    localPort: network.nextAvailableLocalPort(), remotePort: "8888",
                                    exitIP: "198.51.100.20", tinyProxyConfigured: true)
        network.upsertServer(second)
        #expect(network.nextAvailableLocalPort() == "18767")

        network.mode = .seatbelt
        network.defaultProfile.serverID = first.id
        network.setOverride(.seatbelt, for: "claude")
        network.overrides["claude"]?.serverID = second.id

        let roundTrip = try JSONDecoder.artel.decode(AgentNetwork.self, from: JSONEncoder.artel.encode(network))
        #expect(roundTrip == network)
        #expect(try roundTrip.profile(for: "kimi")?.port == "18765")
        #expect(try roundTrip.profile(for: "kimi")?.exitIP == "203.0.113.10")
        #expect(try roundTrip.profile(for: "claude")?.port == "18766")
        #expect(try roundTrip.profile(for: "claude")?.exitIP == "198.51.100.20")
        #expect(roundTrip.referencedServers().map(\.id) == [first.id, second.id])

        first.exitIP = "203.0.113.99"
        first.localPort = "19001"
        network.upsertServer(first)
        #expect(try network.profile(for: "kimi")?.exitIP == "203.0.113.99")
        #expect(try network.profile(for: "kimi")?.port == "19001")

        network.removeServer(id: second.id)
        #expect(throws: SeatbeltError.invalidIP) { try network.profile(for: "claude") }
    }

    @Test func sshKeyDiscoveryFindsPairsAndDetectsEncryption() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("adel-ssh-keys-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plainOpenSSH = makeOpenSSHKey(cipher: "none")
        let encryptedOpenSSH = makeOpenSSHKey(cipher: "aes256-ctr")
        let encryptedPEM = "-----BEGIN ENCRYPTED PRIVATE KEY-----\nMIIF\n-----END ENCRYPTED PRIVATE KEY-----\n"

        try plainOpenSSH.write(to: dir.appendingPathComponent("id_ed25519"), atomically: true, encoding: .utf8)
        try "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest user@mac\n"
            .write(to: dir.appendingPathComponent("id_ed25519.pub"), atomically: true, encoding: .utf8)

        try encryptedOpenSSH.write(to: dir.appendingPathComponent("id_rsa"), atomically: true, encoding: .utf8)
        try "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAAB work@laptop\n"
            .write(to: dir.appendingPathComponent("id_rsa.pub"), atomically: true, encoding: .utf8)

        try encryptedPEM.write(to: dir.appendingPathComponent("custom_vps"), atomically: true, encoding: .utf8)
        try "ecdsa-sha2-nistp256 AAAAE2VjZHNh\n"
            .write(to: dir.appendingPathComponent("custom_vps.pub"), atomically: true, encoding: .utf8)

        try "ssh-ed25519 AAAAC3Nza orphan@host\n"
            .write(to: dir.appendingPathComponent("orphan_only.pub"), atomically: true, encoding: .utf8)
        try "Host *\n".write(to: dir.appendingPathComponent("config"), atomically: true, encoding: .utf8)

        let pairs = SSHKeyDiscovery.discover(in: dir)
        #expect(pairs.map(\.name) == ["id_ed25519", "id_rsa", "custom_vps"])
        #expect(pairs[0].publicKeyName == "id_ed25519.pub")
        #expect(pairs[0].keyType == "ssh-ed25519")
        #expect(pairs[0].comment == "user@mac")
        #expect(!pairs[0].isEncrypted)
        #expect(pairs[1].isEncrypted)
        #expect(pairs[2].isEncrypted)

        let resolvedFromPub = try SSHKeyDiscovery.resolveSelectedKeyPath(from: dir.appendingPathComponent("id_ed25519.pub"))
        let resolvedFromPriv = try SSHKeyDiscovery.resolveSelectedKeyPath(from: dir.appendingPathComponent("id_ed25519"))
        #expect(resolvedFromPub == resolvedFromPriv)
        #expect(throws: SeatbeltServerError.self) {
            _ = try SSHKeyDiscovery.resolveSelectedKeyPath(from: dir.appendingPathComponent("orphan_only.pub"))
        }
    }

    @Test func askpassProtocolEnforcesTokenAndPromptFiltering() throws {
        func exchange(token: String, expectedToken: String, prompt: String, secret: String) -> (served: Bool, received: String) {
            var fds: [Int32] = [-1, -1]
            let created = socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)
            #expect(created == 0)
            defer {
                if fds[0] >= 0 { Darwin.close(fds[0]) }
                if fds[1] >= 0 { Darwin.close(fds[1]) }
            }
            let req = Data("\(token)\n\(prompt)\n".utf8)
            _ = req.withUnsafeBytes { Darwin.write(fds[0], $0.baseAddress!, req.count) }
            _ = Darwin.shutdown(fds[0], SHUT_WR)
            let served = SSHAskpassServer.handleClient(fds[1],
                                                       expectedUID: geteuid(),
                                                       expectedToken: expectedToken,
                                                       payload: Data((secret + "\n").utf8))
            _ = Darwin.shutdown(fds[1], SHUT_WR)
            var out = Data()
            var buf = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = Darwin.read(fds[0], &buf, buf.count)
                if n > 0 { out.append(buf, count: n) } else { break }
            }
            return (served, String(decoding: out, as: UTF8.self))
        }

        let badToken = exchange(token: "wrong", expectedToken: "tok123", prompt: "root@host's password:", secret: "s3cr3t!")
        #expect(!badToken.served && badToken.received.isEmpty)

        let hostPrompt = exchange(token: "tok123", expectedToken: "tok123",
                                  prompt: "Are you sure you want to continue connecting (yes/no/[fingerprint])?",
                                  secret: "s3cr3t!")
        #expect(!hostPrompt.served && hostPrompt.received.isEmpty)

        let valid = exchange(token: "tok123", expectedToken: "tok123",
                             prompt: "root@host's password:",
                             secret: "s3cr3t!")
        #expect(valid.served && valid.received == "s3cr3t!\n")
    }

    @Test func askpassServerSocketRoundTrip() throws {
        let server: SSHAskpassServer
        do {
            server = try SSHAskpassServer(secret: "s3cr3t-pass!", maxUses: 2)
        } catch let error as POSIXError where error.code == .EPERM || error.code == .EACCES {
            return
        }
        let sock = server.socketPath
        let dir = URL(fileURLWithPath: sock).deletingLastPathComponent().path
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir)
        let sockAttrs = try FileManager.default.attributesOfItem(atPath: sock)
        #expect((dirAttrs[.posixPermissions] as? Int) == 0o700)
        #expect((sockAttrs[.posixPermissions] as? Int) == 0o600)

        #expect(SSHAskpassClient.fetch(socketPath: sock, token: "wrong-token", prompt: "root@host's password:") == nil)
        #expect(SSHAskpassClient.fetch(socketPath: sock, token: server.token,
                                       prompt: "Are you sure you want to continue connecting (yes/no/[fingerprint])?") == nil)

        let first = SSHAskpassClient.fetch(socketPath: sock, token: server.token, prompt: "root@host's password:")
        #expect(first == "s3cr3t-pass!\n")
        let second = SSHAskpassClient.fetch(socketPath: sock, token: server.token, prompt: "Password:")
        #expect(second == "s3cr3t-pass!\n")

        server.stop()
        #expect(!FileManager.default.fileExists(atPath: sock))
        #expect(!FileManager.default.fileExists(atPath: dir))
    }

    @Test func sshArgumentsAndTunnelArgsAreSafe() throws {
        let keyServer = SeatbeltServer(host: "203.0.113.10", sshPort: "2222", username: "ubuntu",
                                       authMethod: .sshKey, privateKeyPath: "/tmp/id_ed25519",
                                       localPort: "18765", remotePort: "8888")
        let keyArgs = try SeatbeltSSH.buildSSHArgs(for: keyServer, usingAskpass: false, remoteCommand: "true")
        #expect(keyArgs.contains("-p") && keyArgs.contains("2222"))
        #expect(keyArgs.contains("BatchMode=yes"))
        #expect(keyArgs.contains("IdentitiesOnly=yes"))
        #expect(keyArgs.contains("StrictHostKeyChecking=accept-new"))
        #expect(keyArgs.contains("-i") && keyArgs.contains("/tmp/id_ed25519"))
        #expect(keyArgs.suffix(3) == ["--", "ubuntu@203.0.113.10", "true"])

        let tunnelArgs = try SeatbeltTunnel.buildTunnelArgs(for: keyServer, usingAskpass: false)
        #expect(tunnelArgs.contains("-N"))
        #expect(tunnelArgs.contains("ExitOnForwardFailure=yes"))
        #expect(tunnelArgs.contains("127.0.0.1:18765:127.0.0.1:8888"))

        let passServer = SeatbeltServer(host: "203.0.113.10", sshPort: "22", username: "root",
                                        authMethod: .password, localPort: "18765", remotePort: "8888")
        let passArgs = try SeatbeltSSH.buildSSHArgs(for: passServer, usingAskpass: true)
        #expect(passArgs.contains("PubkeyAuthentication=no"))
        #expect(passArgs.contains("NumberOfPasswordPrompts=1"))
        #expect(!passArgs.contains("-i"))

        let env = SeatbeltSSH.buildEnvironment(base: ["SSH_AUTH_SOCK": "/tmp/agent.sock"],
                                               askpassSocket: "/tmp/ap-test/s",
                                               askpassToken: "nonce-123",
                                               askpassHelper: "/tmp/artel-hook")
        #expect(env["SSH_ASKPASS"] == "/tmp/artel-hook")
        #expect(env["SSH_ASKPASS_REQUIRE"] == "force")
        #expect(env[ArtelEnv.askpassSocket] == "/tmp/ap-test/s")
        #expect(env[ArtelEnv.askpassToken] == "nonce-123")
        #expect(env["SSH_AUTH_SOCK"] == "/tmp/agent.sock")
    }

    @Test func tinyProxyScriptsHaveValidSyntaxAndCoverDistros() throws {
        let inspect = TinyProxySetup.inspectScript()
        let inspectCheck = try Shell.run("/bin/sh", ["-n"], timeout: 5, input: Data(inspect.utf8))
        #expect(inspectCheck.ok, "\(inspectCheck.stderr)")

        let setup = try TinyProxySetup.setupScript(remotePort: "8888")
        let setupCheck = try Shell.run("/bin/sh", ["-n"], timeout: 5, input: Data(setup.utf8))
        #expect(setupCheck.ok, "\(setupCheck.stderr)")

        for expected in ["apt-get", "dnf", "epel-release", "yum", "pacman", "apk", "zypper",
                         "Listen 127.0.0.1", "Allow 127.0.0.1", "DisableViaHeader Yes",
                         "ConnectPort 443", "ConnectPort 80", "already_running", "started_existing"] {
            #expect(setup.contains(expected), "Missing \(expected)")
        }

        #expect(throws: SeatbeltServerError.invalidRemotePort) {
            _ = try TinyProxySetup.setupScript(remotePort: "0")
        }
    }

    @Test func tinyProxyOutputParsersHandleAllStates() throws {
        let running = TinyProxySetup.parseInspectOutput("""
        ADEL_OS:Ubuntu 24.04.1 LTS|ubuntu
        ADEL_PRIV:root
        ADEL_TP:running|8899|/etc/tinyproxy/tinyproxy.conf
        """)
        #expect(running == RemoteConnectionReport(osName: "Ubuntu 24.04.1 LTS", osID: "ubuntu", privilege: "root",
                                                  tinyProxy: .running(port: "8899", configPath: "/etc/tinyproxy/tinyproxy.conf")))

        let notInstalled = TinyProxySetup.parseInspectOutput("""
        ADEL_OS:Debian GNU/Linux 12|debian
        ADEL_PRIV:sudo-nopass
        ADEL_TP:not_installed||
        """)
        #expect(notInstalled?.tinyProxy == .notInstalled)

        let existing = try TinyProxySetup.parseSetupOutput("""
        ADEL_OS:Rocky Linux 9.4|rocky
        ADEL_STEP:Detected OS: Rocky Linux 9.4
        ADEL_STEP:TinyProxy is already running on port 8899. Preserving existing configuration.
        ADEL_RESULT:already_running|8899
        """).get()
        #expect(existing.action == .alreadyRunning)
        #expect(existing.remotePort == "8899")
        #expect(existing.osName == "Rocky Linux 9.4")

        let installed = try TinyProxySetup.parseSetupOutput("""
        ADEL_OS:Alpine Linux v3.20|alpine
        ADEL_STEP:Installing TinyProxy…
        ADEL_RESULT:installed_and_configured|8888
        """).get()
        #expect(installed.action == .installedAndConfigured)
        #expect(installed.remotePort == "8888")

        let failed = TinyProxySetup.parseSetupOutput("ADEL_ERROR:Root or sudo privileges are required.")
        #expect(failed == .failure(.setupFailed("Root or sudo privileges are required.")))
    }

    @Test func localPortProbeAndPersistedTunnelsWork() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #expect(fd >= 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, len) == 0 && listen(fd, 5) == 0 && getsockname(fd, $0, &len) == 0
            }
        }
        #expect(ok)
        let port = UInt16(bigEndian: addr.sin_port)
        #expect(SeatbeltTunnel.isLocalPortOpen(port))
        Darwin.close(fd)
        #expect(!SeatbeltTunnel.isLocalPortOpen(port))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("adel-tunnels-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let record = PersistedTunnelRecord(serverID: UUID(), pid: 4242, localPort: "18765",
                                           remotePort: "8888", fingerprint: "fp")
        SeatbeltTunnel.savePersisted([record], to: file)
        #expect(SeatbeltTunnel.loadPersisted(from: file) == [record])
        SeatbeltTunnel.savePersisted([], to: file)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    private func makeOpenSSHKey(cipher: String) -> String {
        var payload = Data("openssh-key-v1\0".utf8)
        let cipherBytes = Data(cipher.utf8)
        var len = UInt32(cipherBytes.count).bigEndian
        payload.append(Data(bytes: &len, count: 4))
        payload.append(cipherBytes)
        payload.append(Data(repeating: 0, count: 16))
        return "-----BEGIN OPENSSH PRIVATE KEY-----\n\(payload.base64EncodedString())\n-----END OPENSSH PRIVATE KEY-----\n"
    }
}
