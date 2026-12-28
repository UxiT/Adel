import Darwin
import Foundation

public enum SeatbeltServerError: LocalizedError, Equatable, Sendable {
    case invalidHost
    case invalidUsername
    case invalidSSHPort
    case invalidLocalPort
    case invalidRemotePort
    case missingPrivateKey
    case invalidPrivateKeyPath
    case privateKeyNotFound(String)
    case passwordRequired(String)
    case exitIPNotVerified
    case serverNotFound
    case duplicateLocalPort(String)
    case sshFailed(String)
    case setupFailed(String)
    case tunnelFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidHost:
            "Enter a valid server IP address or hostname."
        case .invalidUsername:
            "Enter a valid SSH username."
        case .invalidSSHPort:
            "Enter an SSH port from 1 to 65535."
        case .invalidLocalPort:
            "Enter a local proxy port from 1 to 65535."
        case .invalidRemotePort:
            "Enter a remote TinyProxy port from 1 to 65535."
        case .missingPrivateKey:
            "Select an SSH key pair or switch to password authentication."
        case .invalidPrivateKeyPath:
            "Choose a valid path to an SSH private key file."
        case .privateKeyNotFound(let path):
            "SSH private key not found at \(path)."
        case .passwordRequired(let server):
            "Enter the SSH password for “\(server)” to connect."
        case .exitIPNotVerified:
            "Run Set Up TinyProxy or verify the proxy to detect this server's exit IPv4."
        case .serverNotFound:
            "The selected Seatbelt server no longer exists. Choose another server in Settings → Network."
        case .duplicateLocalPort(let port):
            "Local proxy port \(port) is already used by another saved server."
        case .sshFailed(let message):
            message
        case .setupFailed(let message):
            message
        case .tunnelFailed(let message):
            message
        }
    }
}

public struct SeatbeltServer: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum AuthMethod: String, Codable, Hashable, Sendable {
        case sshKey
        case password
    }

    public var id: UUID
    public var name: String
    public var host: String
    public var sshPort: String
    public var username: String
    public var authMethod: AuthMethod
    public var privateKeyPath: String?
    public var localPort: String
    public var remotePort: String
    public var exitIP: String
    public var tinyProxyConfigured: Bool

    public init(id: UUID = UUID(),
                name: String = "",
                host: String = "",
                sshPort: String = "22",
                username: String = "root",
                authMethod: AuthMethod = .sshKey,
                privateKeyPath: String? = nil,
                localPort: String = "18765",
                remotePort: String = "8888",
                exitIP: String = "",
                tinyProxyConfigured: Bool = false) {
        self.id = id
        self.name = name
        self.host = host
        self.sshPort = sshPort
        self.username = username
        self.authMethod = authMethod
        self.privateKeyPath = privateKeyPath
        self.localPort = localPort
        self.remotePort = remotePort
        self.exitIP = exitIP
        self.tinyProxyConfigured = tinyProxyConfigured
    }

    public var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedSSHPort: String { sshPort.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedLocalPort: String { localPort.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedRemotePort: String { remotePort.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedExitIP: String { exitIP.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var displayName: String {
        if !trimmedName.isEmpty { return trimmedName }
        if !trimmedHost.isEmpty {
            return trimmedUsername.isEmpty ? trimmedHost : "\(trimmedUsername)@\(trimmedHost)"
        }
        return "New Server"
    }

    public var connectionSummary: String {
        let target = trimmedUsername.isEmpty ? trimmedHost : "\(trimmedUsername)@\(trimmedHost)"
        return trimmedSSHPort == "22" || trimmedSSHPort.isEmpty ? target : "\(target):\(trimmedSSHPort)"
    }

    public var expandedPrivateKeyPath: String? {
        guard let raw = privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return (raw as NSString).expandingTildeInPath
    }

    public var publicKeyDisplayName: String? {
        guard let path = expandedPrivateKeyPath else { return nil }
        let base = URL(fileURLWithPath: path).lastPathComponent
        return base.hasSuffix(".pub") ? base : "\(base).pub"
    }

    public var localPortNumber: UInt16? { Self.parsePort(trimmedLocalPort) }
    public var remotePortNumber: UInt16? { Self.parsePort(trimmedRemotePort) }
    public var sshPortNumber: UInt16? { Self.parsePort(trimmedSSHPort) }

    public var tunnelFingerprint: String {
        [trimmedHost, trimmedSSHPort, trimmedUsername, authMethod.rawValue,
         expandedPrivateKeyPath ?? "", trimmedLocalPort, trimmedRemotePort].joined(separator: "|")
    }

    public mutating func normalize() {
        name = trimmedName
        host = trimmedHost
        username = trimmedUsername
        sshPort = trimmedSSHPort.isEmpty ? "22" : trimmedSSHPort
        localPort = trimmedLocalPort
        remotePort = trimmedRemotePort.isEmpty ? "8888" : trimmedRemotePort
        exitIP = trimmedExitIP
        if let raw = privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            privateKeyPath = raw
        } else {
            privateKeyPath = nil
        }
    }

    public func validateConnection(checkKeyExists: Bool = false) throws {
        guard host.rangeOfCharacter(from: .controlCharacters) == nil, !host.utf8.contains(0) else {
            throw SeatbeltServerError.invalidHost
        }
        let h = trimmedHost
        guard !h.isEmpty, h.count <= 253, !h.hasPrefix("-"),
              h.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !h.contains("@"), !h.contains("/") else {
            throw SeatbeltServerError.invalidHost
        }
        guard username.rangeOfCharacter(from: .controlCharacters) == nil, !username.utf8.contains(0) else {
            throw SeatbeltServerError.invalidUsername
        }
        let u = trimmedUsername
        guard !u.isEmpty, u.count <= 64, !u.hasPrefix("-"),
              u.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !u.contains("@"), !u.contains("/") else {
            throw SeatbeltServerError.invalidUsername
        }
        guard Self.parsePort(trimmedSSHPort) != nil else { throw SeatbeltServerError.invalidSSHPort }
        guard Self.parsePort(trimmedLocalPort) != nil else { throw SeatbeltServerError.invalidLocalPort }
        guard Self.parsePort(trimmedRemotePort) != nil else { throw SeatbeltServerError.invalidRemotePort }
        if authMethod == .sshKey {
            guard let keyPath = expandedPrivateKeyPath else { throw SeatbeltServerError.missingPrivateKey }
            guard !keyPath.hasPrefix("-"),
                  keyPath.rangeOfCharacter(from: .controlCharacters) == nil,
                  !keyPath.utf8.contains(0) else {
                throw SeatbeltServerError.invalidPrivateKeyPath
            }
            if checkKeyExists {
                var isDir: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: keyPath, isDirectory: &isDir)
                guard exists && !isDir.boolValue else {
                    throw SeatbeltServerError.privateKeyNotFound(keyPath)
                }
            }
        }
    }

    public func validateForSeatbelt() throws {
        try validateConnection()
        let ip = trimmedExitIP
        guard !ip.isEmpty else { throw SeatbeltServerError.exitIPNotVerified }
        var address = in_addr()
        guard !ip.utf8.contains(0), inet_pton(AF_INET, ip, &address) == 1 else {
            throw SeatbeltError.invalidIP
        }
    }

    public static func parsePort(_ value: String) -> UInt16? {
        guard let number = UInt16(value), number > 0, String(number) == value else { return nil }
        return number
    }

    public static func isValidIPv4(_ value: String) -> Bool {
        var address = in_addr()
        return !value.isEmpty && !value.utf8.contains(0) && inet_pton(AF_INET, value, &address) == 1
    }
}
