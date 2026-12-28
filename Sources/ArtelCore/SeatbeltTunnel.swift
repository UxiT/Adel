import Darwin
import Foundation

public enum SeatbeltTunnelStatus: Equatable, Sendable {
    case stopped
    case connecting
    case activeManaged(pid: Int32)
    case activeExternal
    case error(String)

    public var isActive: Bool {
        switch self {
        case .activeManaged, .activeExternal: true
        case .stopped, .connecting, .error: false
        }
    }
}

public struct PersistedTunnelRecord: Codable, Equatable, Sendable {
    public var serverID: UUID
    public var pid: Int32
    public var localPort: String
    public var remotePort: String
    public var fingerprint: String

    public init(serverID: UUID, pid: Int32, localPort: String, remotePort: String, fingerprint: String) {
        self.serverID = serverID
        self.pid = pid
        self.localPort = localPort
        self.remotePort = remotePort
        self.fingerprint = fingerprint
    }
}

public enum SeatbeltTunnel {
    public static func isLocalPortOpen(_ port: UInt16, timeoutMs: Int32 = 250) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return false }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = Darwin.poll(&pfd, 1, timeoutMs)
        guard ready > 0 else { return false }

        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 else { return false }
        return soError == 0
    }

    public static func isLocalPortOpen(_ portString: String, timeoutMs: Int32 = 250) -> Bool {
        guard let port = SeatbeltServer.parsePort(portString) else { return false }
        return isLocalPortOpen(port, timeoutMs: timeoutMs)
    }

    public static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    public static func isSSHProcess(_ pid: Int32) -> Bool {
        guard isProcessAlive(pid) else { return false }
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard length > 0 else { return false }
        let path = pathBuffer.withUnsafeBufferPointer { ptr -> String in
            let bytes = ptr.prefix(Int(length)).map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self)
        }
        return URL(fileURLWithPath: path).lastPathComponent == "ssh"
    }

    public static func terminateSSHProcess(_ pid: Int32) {
        guard isSSHProcess(pid) else { return }
        _ = Darwin.kill(pid, SIGTERM)
        for _ in 0..<10 {
            if !isProcessAlive(pid) { return }
            usleep(30_000)
        }
        if isSSHProcess(pid) {
            _ = Darwin.kill(pid, SIGKILL)
        }
    }

    public static func buildTunnelArgs(for server: SeatbeltServer, usingAskpass: Bool) throws -> [String] {
        let forward = "127.0.0.1:\(server.trimmedLocalPort):127.0.0.1:\(server.trimmedRemotePort)"
        return try SeatbeltSSH.buildSSHArgs(for: server,
                                            usingAskpass: usingAskpass,
                                            extra: ["-N", "-o", "ExitOnForwardFailure=yes", "-L", forward])
    }

    public static func loadPersisted(from url: URL = AppPaths.tunnelsFile) -> [PersistedTunnelRecord] {
        guard let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder.artel.decode([PersistedTunnelRecord].self, from: data) else {
            return []
        }
        return records
    }

    public static func savePersisted(_ records: [PersistedTunnelRecord], to url: URL = AppPaths.tunnelsFile) {
        if records.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONEncoder.artel.encode(records) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
