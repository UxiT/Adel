import Darwin
import Foundation
import os
import Security

public struct SSHKeyPair: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { privateKeyPath }
    public let name: String
    public let publicKeyName: String
    public let privateKeyPath: String
    public let publicKeyPath: String
    public let keyType: String?
    public let comment: String?
    public let isEncrypted: Bool

    public var displayTitle: String {
        var parts = [publicKeyName]
        if let keyType, !keyType.isEmpty {
            parts.append("(\(shortType(keyType)))")
        }
        if let comment, !comment.isEmpty {
            parts.append("· \(comment)")
        }
        return parts.joined(separator: " ")
    }

    private func shortType(_ raw: String) -> String {
        switch raw {
        case "ssh-ed25519": "ed25519"
        case "ssh-rsa": "rsa"
        case "ecdsa-sha2-nistp256": "ecdsa-256"
        case "ecdsa-sha2-nistp384": "ecdsa-384"
        case "ecdsa-sha2-nistp521": "ecdsa-521"
        case "sk-ssh-ed25519@openssh.com": "ed25519-sk"
        case "sk-ecdsa-sha2-nistp256@openssh.com": "ecdsa-sk"
        default: raw
        }
    }
}

public enum SSHKeyDiscovery {
    private static let preferredOrder = [
        "id_ed25519", "id_ecdsa", "id_rsa", "id_ed25519_sk", "id_ecdsa_sk"
    ]

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
    }

    public static func discover(in directory: URL = defaultDirectory) -> [SSHKeyPair] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: directory,
                                                          includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else {
            return []
        }
        var pairs: [SSHKeyPair] = []
        for url in entries where url.pathExtension == "pub" {
            let publicName = url.lastPathComponent
            let baseName = String(publicName.dropLast(4))
            guard !baseName.isEmpty else { continue }
            let privateURL = directory.appendingPathComponent(baseName)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: privateURL.path, isDirectory: &isDir),
                  !isDir.boolValue,
                  fm.isReadableFile(atPath: privateURL.path) else {
                continue
            }
            let (keyType, comment) = parsePublicKey(at: url)
            let encrypted = isPrivateKeyEncrypted(at: privateURL)
            pairs.append(SSHKeyPair(
                name: baseName,
                publicKeyName: publicName,
                privateKeyPath: tildeAbbreviated(privateURL.path),
                publicKeyPath: tildeAbbreviated(url.path),
                keyType: keyType,
                comment: comment,
                isEncrypted: encrypted
            ))
        }
        return pairs.sorted { lhs, rhs in
            let li = preferredOrder.firstIndex(of: lhs.name)
            let ri = preferredOrder.firstIndex(of: rhs.name)
            switch (li, ri) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    public static func resolveSelectedKeyPath(from url: URL) throws -> String {
        let fm = FileManager.default
        let candidate: URL
        if url.pathExtension == "pub" {
            candidate = url.deletingPathExtension()
        } else {
            candidate = url
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else {
            throw SeatbeltServerError.privateKeyNotFound(candidate.path)
        }
        return tildeAbbreviated(candidate.path)
    }

    public static func parsePublicKey(at url: URL) -> (keyType: String?, comment: String?) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return (nil, nil) }
        guard let line = text.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty && !$0.hasPrefix("#") }) else {
            return (nil, nil)
        }
        let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
        let keyType = parts.first.map(String.init)
        let comment = parts.count >= 3 ? String(parts[2]).trimmingCharacters(in: .whitespaces) : nil
        return (keyType, comment?.isEmpty == true ? nil : comment)
    }

    public static func isPrivateKeyEncrypted(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096),
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        if text.contains("BEGIN ENCRYPTED PRIVATE KEY") || text.contains("Proc-Type: 4,ENCRYPTED") {
            return true
        }
        guard text.contains("BEGIN OPENSSH PRIVATE KEY") else { return false }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let start = lines.firstIndex(where: { $0.contains("BEGIN OPENSSH PRIVATE KEY") }) else {
            return false
        }
        let end = lines[(start + 1)...].firstIndex(where: { $0.contains("END OPENSSH PRIVATE KEY") }) ?? lines.endIndex
        let base64 = lines[(start + 1)..<end].joined()
        guard let decoded = Data(base64Encoded: base64) else { return false }
        let magic = Data("openssh-key-v1\0".utf8)
        guard decoded.count >= magic.count + 4, decoded.starts(with: magic) else { return false }
        let lenOffset = magic.count
        let cipherLen = (Int(decoded[lenOffset]) << 24)
            | (Int(decoded[lenOffset + 1]) << 16)
            | (Int(decoded[lenOffset + 2]) << 8)
            | Int(decoded[lenOffset + 3])
        guard cipherLen > 0, cipherLen < 64, decoded.count >= lenOffset + 4 + cipherLen else { return false }
        let cipherData = decoded[(lenOffset + 4)..<(lenOffset + 4 + cipherLen)]
        let cipher = String(decoding: cipherData, as: UTF8.self)
        return cipher != "none"
    }

    public static func tildeAbbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~/" + path.dropFirst(home.count + 1)
        }
        return path
    }
}

public final class SSHAskpassServer: @unchecked Sendable {
    public let socketPath: String
    public let token: String

    private let dirURL: URL
    private let listenFD: Int32
    private let secret: String
    private let maxUses: Int
    private let queue = DispatchQueue(label: "artel.ssh.askpass")
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    private let finished = DispatchSemaphore(value: 0)

    public init(secret: String, maxUses: Int = 2, baseDirectory: URL? = nil) throws {
        self.secret = secret
        self.maxUses = max(1, maxUses)
        self.token = Self.randomHex(byteCount: 24)
        let dirName = "ap-\(Self.randomHex(byteCount: 6))"
        let preferredBase: URL
        if let baseDirectory {
            preferredBase = baseDirectory
        } else {
            let tmp = FileManager.default.temporaryDirectory.standardizedFileURL
            preferredBase = tmp.path.utf8.count < 80 ? tmp : URL(fileURLWithPath: "/tmp", isDirectory: true)
        }
        let dir = preferredBase.appendingPathComponent(dirName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        self.dirURL = dir
        let sock = dir.appendingPathComponent("s").path
        self.socketPath = sock

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            try? FileManager.default.removeItem(at: dir)
            throw POSIXError(.ENOTSOCK)
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = sock.utf8CString
        let limit = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count <= limit else {
            Darwin.close(fd)
            try? FileManager.default.removeItem(at: dir)
            throw POSIXError(.ENAMETOOLONG)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: limit) { dst in
                for i in 0..<bytes.count { dst[i] = bytes[i] }
            }
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.chmod(sock, 0o600) == 0, Darwin.listen(fd, 4) == 0 else {
            let err = errno
            Darwin.close(fd)
            try? FileManager.default.removeItem(at: dir)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EACCES)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        self.listenFD = fd
        startAcceptLoop()
    }

    deinit {
        stop()
    }

    public func stop() {
        let alreadyStopped = stopped.withLock { state -> Bool in
            if state { return true }
            state = true
            return false
        }
        guard !alreadyStopped else { return }
        _ = finished.wait(timeout: .now() + 1)
        Darwin.close(listenFD)
        try? FileManager.default.removeItem(at: dirURL)
    }

    private func startAcceptLoop() {
        let fd = listenFD
        let expectedToken = token
        let secretPayload = Data((secret + "\n").utf8)
        let limit = maxUses
        let expectedUID = geteuid()
        queue.async { [weak self] in
            defer { self?.finished.signal() }
            var uses = 0
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            while uses < limit {
                guard let self, !self.stopped.withLock({ $0 }) else { break }
                pfd.revents = 0
                let ready = Darwin.poll(&pfd, 1, 50)
                if ready == 0 { continue }
                if ready < 0 {
                    if errno == EINTR { continue }
                    break
                }
                let client = Darwin.accept(fd, nil, nil)
                if client < 0 {
                    if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { continue }
                    break
                }
                let served = Self.handleClient(client, expectedUID: expectedUID,
                                               expectedToken: expectedToken, payload: secretPayload)
                Darwin.close(client)
                if served { uses += 1 }
            }
        }
    }

    static func handleClient(_ fd: Int32, expectedUID: uid_t, expectedToken: String, payload: Data) -> Bool {
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(fd, &peerUID, &peerGID) == 0, peerUID == expectedUID else { return false }
        var received = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while received.count < 4096 {
            pfd.revents = 0
            let ready = Darwin.poll(&pfd, 1, 1500)
            if ready <= 0 { break }
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 {
                received.append(buf, count: n)
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        let text = String(decoding: received, as: UTF8.self)
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let incomingToken = lines.first.map(String.init) ?? ""
        guard constantTimeEqual(incomingToken, expectedToken) else { return false }
        let prompt = lines.count > 1 ? String(lines[1]).lowercased() : ""
        if prompt.contains("yes/no") || prompt.contains("fingerprint") || prompt.contains("continue connecting") {
            return false
        }
        return writeAll(fd, data: payload)
    }

    private static func writeAll(_ fd: Int32, data: Data) -> Bool {
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n > 0 {
                    offset += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count { diff |= ab[i] ^ bb[i] }
        return diff == 0
    }

    private static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

public enum SSHAskpassClient {
    public static func fetch(socketPath: String, token: String, prompt: String) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = socketPath.utf8CString
        let limit = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count <= limit else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: limit) { dst in
                for i in 0..<bytes.count { dst[i] = bytes[i] }
            }
        }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        let request = Data("\(token)\n\(prompt)\n".utf8)
        let sent = request.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n > 0 { offset += n }
                else if n < 0 && errno == EINTR { continue }
                else { return false }
            }
            return true
        }
        guard sent else { return nil }
        _ = Darwin.shutdown(fd, SHUT_WR)

        var out = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        while out.count < 8192 {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 { out.append(buf, count: n) }
            else if n < 0 && errno == EINTR { continue }
            else { break }
        }
        guard !out.isEmpty else { return nil }
        return String(decoding: out, as: UTF8.self)
    }

    public static func run(socketPath: String, token: String, prompt: String) -> Int32 {
        guard let secret = fetch(socketPath: socketPath, token: token, prompt: prompt) else { return 1 }
        let data = Data(secret.utf8)
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(STDOUT_FILENO, base.advanced(by: offset), raw.count - offset)
                if n > 0 { offset += n }
                else if n < 0 && errno == EINTR { continue }
                else { return false }
            }
            return true
        }
        return ok ? 0 : 1
    }
}

public enum SeatbeltSSH {
    public static let sshExecutable = "/usr/bin/ssh"

    public static func resolveAskpassHelper(preferred: String? = nil) -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let preferred, !preferred.isEmpty { candidates.append(preferred) }
        candidates.append(AppPaths.hookBinary.path)
        if let execURL = Bundle.main.executableURL {
            candidates.append(execURL.deletingLastPathComponent().appendingPathComponent("artel-hook").path)
        }
        if let arg0 = ProcessInfo.processInfo.arguments.first, !arg0.isEmpty {
            candidates.append(URL(fileURLWithPath: arg0).deletingLastPathComponent().appendingPathComponent("artel-hook").path)
        }
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    public static func buildSSHArgs(for server: SeatbeltServer,
                                    usingAskpass: Bool,
                                    extra: [String] = [],
                                    remoteCommand: String? = nil) throws -> [String] {
        try server.validateConnection(checkKeyExists: false)
        var args: [String] = [
            "-p", server.trimmedSSHPort,
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
        ]
        switch server.authMethod {
        case .sshKey:
            guard let keyPath = server.expandedPrivateKeyPath else {
                throw SeatbeltServerError.missingPrivateKey
            }
            args += [
                "-o", usingAskpass ? "BatchMode=no" : "BatchMode=yes",
                "-o", "IdentitiesOnly=yes",
                "-o", "PreferredAuthentications=publickey",
                "-i", keyPath,
            ]
        case .password:
            args += [
                "-o", "BatchMode=no",
                "-o", "PubkeyAuthentication=no",
                "-o", "PreferredAuthentications=password,keyboard-interactive",
                "-o", "NumberOfPasswordPrompts=1",
            ]
        }
        args += extra
        args += ["--", "\(server.trimmedUsername)@\(server.trimmedHost)"]
        if let remoteCommand {
            args.append(remoteCommand)
        }
        return args
    }

    public static func buildEnvironment(base: [String: String],
                                        askpass: SSHAskpassServer?,
                                        askpassHelper: String?) -> [String: String] {
        buildEnvironment(base: base,
                         askpassSocket: askpass?.socketPath,
                         askpassToken: askpass?.token,
                         askpassHelper: askpassHelper)
    }

    public static func buildEnvironment(base: [String: String],
                                        askpassSocket: String?,
                                        askpassToken: String?,
                                        askpassHelper: String?) -> [String: String] {
        var env: [String: String] = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": base["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path,
            "USER": base["USER"] ?? NSUserName(),
            "LANG": "en_US.UTF-8",
        ]
        if let authSock = base["SSH_AUTH_SOCK"], !authSock.isEmpty {
            env["SSH_AUTH_SOCK"] = authSock
        }
        if let askpassSocket, let askpassToken, let askpassHelper {
            env["SSH_ASKPASS"] = askpassHelper
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = ":0"
            env[ArtelEnv.askpassSocket] = askpassSocket
            env[ArtelEnv.askpassToken] = askpassToken
        }
        return env
    }

    public static func runScript(_ script: String,
                                 on server: SeatbeltServer,
                                 password: String? = nil,
                                 passphrase: String? = nil,
                                 baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
                                 askpassHelper: String? = nil,
                                 timeout: TimeInterval = 180) throws -> ProcessResult {
        try server.validateConnection(checkKeyExists: true)
        let secret: String?
        switch server.authMethod {
        case .password:
            guard let password, !password.isEmpty else {
                throw SeatbeltServerError.passwordRequired(server.displayName)
            }
            secret = password
        case .sshKey:
            secret = (passphrase?.isEmpty == false) ? passphrase : nil
        }

        let askpass: SSHAskpassServer?
        let helperPath: String?
        if let secret {
            guard let helper = resolveAskpassHelper(preferred: askpassHelper) else {
                throw SeatbeltServerError.sshFailed("Internal SSH helper (artel-hook) is missing. Rebuild or reinstall Adel.")
            }
            askpass = try SSHAskpassServer(secret: secret, maxUses: 2)
            helperPath = helper
        } else {
            askpass = nil
            helperPath = nil
        }
        defer { askpass?.stop() }

        let encoded = Data(script.utf8).base64EncodedString()
        let remoteCommand = "S=$(printf '%s' '\(encoded)' | base64 -d); exec sh -c \"$S\""
        let args = try buildSSHArgs(for: server, usingAskpass: askpass != nil, remoteCommand: remoteCommand)
        let env = buildEnvironment(base: baseEnvironment, askpass: askpass, askpassHelper: helperPath)
        let stdinData: Data? = (server.authMethod == .password && password != nil)
            ? Data((password! + "\n").utf8)
            : nil
        return try Shell.run(sshExecutable, args, environment: env, timeout: timeout,
                             maxOutputBytes: 1_048_576, input: stdinData)
    }

    public static func describeFailure(stderr: String, authMethod: SeatbeltServer.AuthMethod) -> String {
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("remote host identification has changed") {
            return "The remote host key changed. Verify the server fingerprint and update ~/.ssh/known_hosts."
        }
        if lower.contains("permission denied") {
            switch authMethod {
            case .sshKey:
                return "SSH authentication failed. Check the username, selected SSH key, or add its passphrase to ssh-agent."
            case .password:
                return "SSH authentication failed. Check the username and password."
            }
        }
        if lower.contains("connection refused") {
            return "Connection refused. Check the server IP and SSH port."
        }
        if lower.contains("operation timed out") || lower.contains("connection timed out") {
            return "Connection timed out. Check the server IP, SSH port, and firewall."
        }
        if lower.contains("could not resolve hostname") {
            return "Could not resolve the server hostname."
        }
        if lower.contains("no route to host") || lower.contains("network is unreachable") {
            return "Server is unreachable from this network."
        }
        if lower.contains("unprotected private key file") {
            return "Private key permissions are too open. Run chmod 600 on the private key file."
        }
        if let lastLine = trimmed.split(whereSeparator: \.isNewline).last {
            return String(lastLine)
        }
        return "SSH connection failed."
    }
}
