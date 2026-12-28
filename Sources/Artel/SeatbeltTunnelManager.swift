import ArtelCore
import Foundation
import Observation
import os

@MainActor
@Observable
final class SeatbeltTunnelManager {
    private struct ManagedTunnel {
        let serverID: UUID
        let process: Process?
        let pid: Int32
        let localPort: String
        let remotePort: String
        let fingerprint: String
    }

    var statuses: [UUID: SeatbeltTunnelStatus] = [:]

    @ObservationIgnored var baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    @ObservationIgnored private var managed: [UUID: ManagedTunnel] = [:]
    @ObservationIgnored private var passwords: [UUID: String] = [:]
    @ObservationIgnored private var passphrases: [UUID: String] = [:]
    @ObservationIgnored private var inFlightStarts: [UUID: Task<Void, Error>] = [:]

    func status(for serverID: UUID) -> SeatbeltTunnelStatus {
        statuses[serverID] ?? .stopped
    }

    func setPassword(_ password: String?, for serverID: UUID) {
        if let password, !password.isEmpty {
            passwords[serverID] = password
        } else {
            passwords.removeValue(forKey: serverID)
        }
    }

    func password(for serverID: UUID) -> String? {
        passwords[serverID]
    }

    func hasPassword(for serverID: UUID) -> Bool {
        passwords[serverID] != nil
    }

    func setPassphrase(_ passphrase: String?, for serverID: UUID) {
        if let passphrase, !passphrase.isEmpty {
            passphrases[serverID] = passphrase
        } else {
            passphrases.removeValue(forKey: serverID)
        }
    }

    func passphrase(for serverID: UUID) -> String? {
        passphrases[serverID]
    }

    func clearCredentials(for serverID: UUID) {
        passwords.removeValue(forKey: serverID)
        passphrases.removeValue(forKey: serverID)
    }

    func adoptPersistedTunnels(servers: [SeatbeltServer]) async {
        let byID = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        let evaluation = await Task.detached(priority: .utility) { () -> ([(UUID, PersistedTunnelRecord)], [UUID]) in
            let persisted = SeatbeltTunnel.loadPersisted()
            var adopted: [(UUID, PersistedTunnelRecord)] = []
            var remaining: [PersistedTunnelRecord] = []
            for record in persisted {
                let alive = SeatbeltTunnel.isSSHProcess(record.pid)
                guard alive else { continue }
                if let server = byID[record.serverID],
                   server.tunnelFingerprint == record.fingerprint,
                   SeatbeltTunnel.isLocalPortOpen(record.localPort) {
                    adopted.append((record.serverID, record))
                    remaining.append(record)
                } else {
                    SeatbeltTunnel.terminateSSHProcess(record.pid)
                }
            }
            SeatbeltTunnel.savePersisted(remaining)
            let adoptedIDs = Set(adopted.map(\.0))
            var externalIDs: [UUID] = []
            for server in servers where !adoptedIDs.contains(server.id) {
                if SeatbeltTunnel.isLocalPortOpen(server.trimmedLocalPort) {
                    externalIDs.append(server.id)
                }
            }
            return (adopted, externalIDs)
        }.value

        for (id, record) in evaluation.0 {
            managed[id] = ManagedTunnel(serverID: id,
                                        process: nil,
                                        pid: record.pid,
                                        localPort: record.localPort,
                                        remotePort: record.remotePort,
                                        fingerprint: record.fingerprint)
            statuses[id] = .activeManaged(pid: record.pid)
        }
        for id in evaluation.1 {
            statuses[id] = .activeExternal
        }
    }

    func refreshStatuses(for servers: [SeatbeltServer]) async {
        let currentManaged = managed.mapValues { ($0.pid, $0.localPort, $0.fingerprint) }
        let results = await Task.detached(priority: .utility) { () -> [(UUID, SeatbeltTunnelStatus, Bool)] in
            var out: [(UUID, SeatbeltTunnelStatus, Bool)] = []
            for server in servers {
                if let entry = currentManaged[server.id] {
                    if SeatbeltTunnel.isSSHProcess(entry.0) && SeatbeltTunnel.isLocalPortOpen(entry.1) {
                        out.append((server.id, .activeManaged(pid: entry.0), false))
                    } else {
                        let status: SeatbeltTunnelStatus = SeatbeltTunnel.isLocalPortOpen(server.trimmedLocalPort)
                            ? .activeExternal
                            : .stopped
                        out.append((server.id, status, true))
                    }
                } else {
                    let status: SeatbeltTunnelStatus = SeatbeltTunnel.isLocalPortOpen(server.trimmedLocalPort)
                        ? .activeExternal
                        : .stopped
                    out.append((server.id, status, false))
                }
            }
            return out
        }.value

        var changedManaged = false
        for (id, status, dropManaged) in results {
            if dropManaged {
                managed.removeValue(forKey: id)
                changedManaged = true
            }
            if inFlightStarts[id] == nil {
                statuses[id] = status
            }
        }
        if changedManaged {
            persistManagedAsync()
        }
    }

    func ensureTunnel(for server: SeatbeltServer,
                      passwordOverride: String? = nil,
                      passphraseOverride: String? = nil) async throws {
        if let passwordOverride, !passwordOverride.isEmpty {
            passwords[server.id] = passwordOverride
        }
        if let passphraseOverride, !passphraseOverride.isEmpty {
            passphrases[server.id] = passphraseOverride
        }
        if let pending = inFlightStarts[server.id] {
            return try await pending.value
        }

        let task = Task<Void, Error> { @MainActor in
            try await self.performEnsureTunnel(for: server)
        }
        inFlightStarts[server.id] = task
        defer { inFlightStarts.removeValue(forKey: server.id) }
        try await task.value
    }

    private func performEnsureTunnel(for server: SeatbeltServer) async throws {
        try server.validateConnection(checkKeyExists: true)
        let serverID = server.id
        let localPort = server.trimmedLocalPort
        let fingerprint = server.tunnelFingerprint

        if let existing = managed[serverID] {
            if existing.fingerprint == fingerprint {
                let alive = await Task.detached(priority: .userInitiated) {
                    SeatbeltTunnel.isSSHProcess(existing.pid) && SeatbeltTunnel.isLocalPortOpen(existing.localPort)
                }.value
                if alive {
                    statuses[serverID] = .activeManaged(pid: existing.pid)
                    return
                }
                managed.removeValue(forKey: serverID)
                persistManagedAsync()
            } else {
                await disconnect(serverID: serverID)
            }
        }

        let alreadyOpen = await Task.detached(priority: .userInitiated) {
            SeatbeltTunnel.isLocalPortOpen(localPort)
        }.value
        if alreadyOpen {
            statuses[serverID] = .activeExternal
            return
        }

        let secret: String?
        switch server.authMethod {
        case .password:
            guard let pw = passwords[serverID], !pw.isEmpty else {
                statuses[serverID] = .stopped
                throw SeatbeltServerError.passwordRequired(server.displayName)
            }
            secret = pw
        case .sshKey:
            secret = passphrases[serverID]
        }

        statuses[serverID] = .connecting
        let env = baseEnvironment
        do {
            let launched = try await Task.detached(priority: .userInitiated) {
                try Self.startTunnelProcess(server: server, secret: secret, baseEnvironment: env)
            }.value
            let pid = launched.processIdentifier
            launched.terminationHandler = { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.managed[serverID]?.pid == pid else { return }
                    self.managed.removeValue(forKey: serverID)
                    self.statuses[serverID] = .stopped
                    self.persistManagedAsync()
                }
            }
            managed[serverID] = ManagedTunnel(serverID: serverID,
                                              process: launched,
                                              pid: pid,
                                              localPort: localPort,
                                              remotePort: server.trimmedRemotePort,
                                              fingerprint: fingerprint)
            statuses[serverID] = .activeManaged(pid: pid)
            persistManagedAsync()
        } catch {
            statuses[serverID] = .error(error.localizedDescription)
            throw error
        }
    }

    func disconnect(serverID: UUID) async {
        inFlightStarts[serverID]?.cancel()
        inFlightStarts.removeValue(forKey: serverID)
        guard let existing = managed.removeValue(forKey: serverID) else {
            statuses[serverID] = .stopped
            return
        }
        persistManagedAsync()
        let pid = existing.pid
        let process = existing.process
        let localPort = existing.localPort
        let stillExternal = await Task.detached(priority: .userInitiated) { () -> Bool in
            if let process, process.isRunning {
                process.terminate()
            }
            SeatbeltTunnel.terminateSSHProcess(pid)
            return SeatbeltTunnel.isLocalPortOpen(localPort)
        }.value
        statuses[serverID] = stillExternal ? .activeExternal : .stopped
    }

    func sync(network: AgentNetwork) async {
        let referenced = network.referencedServers()
        let referencedByID = Dictionary(uniqueKeysWithValues: referenced.map { ($0.id, $0) })

        for (id, entry) in managed {
            guard let server = referencedByID[id], server.tunnelFingerprint == entry.fingerprint else {
                await disconnect(serverID: id)
                continue
            }
        }

        for server in referenced {
            if server.authMethod == .sshKey || hasPassword(for: server.id) {
                do {
                    try await ensureTunnel(for: server)
                } catch {
                    statuses[server.id] = .error(error.localizedDescription)
                }
            } else {
                let open = await Task.detached(priority: .utility) {
                    SeatbeltTunnel.isLocalPortOpen(server.trimmedLocalPort)
                }.value
                if open {
                    statuses[server.id] = .activeExternal
                } else if managed[server.id] == nil {
                    statuses[server.id] = .stopped
                }
            }
        }
    }

    func shutdown(keepPorts: Set<String>) {
        for task in inFlightStarts.values { task.cancel() }
        inFlightStarts.removeAll()
        var persisted: [PersistedTunnelRecord] = []
        for entry in managed.values {
            if keepPorts.contains(entry.localPort) {
                persisted.append(PersistedTunnelRecord(serverID: entry.serverID,
                                                       pid: entry.pid,
                                                       localPort: entry.localPort,
                                                       remotePort: entry.remotePort,
                                                       fingerprint: entry.fingerprint))
            } else {
                if let process = entry.process, process.isRunning {
                    process.terminate()
                }
                SeatbeltTunnel.terminateSSHProcess(entry.pid)
            }
        }
        SeatbeltTunnel.savePersisted(persisted)
        managed.removeAll()
        passwords.removeAll()
        passphrases.removeAll()
    }

    private func persistManagedAsync() {
        let records = managed.values.map {
            PersistedTunnelRecord(serverID: $0.serverID,
                                  pid: $0.pid,
                                  localPort: $0.localPort,
                                  remotePort: $0.remotePort,
                                  fingerprint: $0.fingerprint)
        }
        Task.detached(priority: .utility) {
            SeatbeltTunnel.savePersisted(records)
        }
    }

    private nonisolated static func startTunnelProcess(server: SeatbeltServer,
                                                       secret: String?,
                                                       baseEnvironment: [String: String]) throws -> Process {
        let askpass: SSHAskpassServer?
        let helperPath: String?
        if let secret, !secret.isEmpty {
            guard let helper = SeatbeltSSH.resolveAskpassHelper() else {
                throw SeatbeltServerError.tunnelFailed("Internal SSH helper (artel-hook) is missing. Rebuild or reinstall Adel.")
            }
            askpass = try SSHAskpassServer(secret: secret, maxUses: 2)
            helperPath = helper
        } else {
            askpass = nil
            helperPath = nil
        }
        defer { askpass?.stop() }

        let args = try SeatbeltTunnel.buildTunnelArgs(for: server, usingAskpass: askpass != nil)
        let env = SeatbeltSSH.buildEnvironment(base: baseEnvironment, askpass: askpass, askpassHelper: helperPath)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: SeatbeltSSH.sshExecutable)
        process.arguments = args
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        process.standardError = errPipe

        let stderrBuffer = OSAllocatedUnfairLock(initialState: Data())
        let errHandle = errPipe.fileHandleForReading
        errHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            stderrBuffer.withLock { data in
                if data.count < 16_384 {
                    data.append(chunk.prefix(16_384 - data.count))
                }
            }
        }

        try process.run()
        let localPort = server.trimmedLocalPort
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if Task.isCancelled {
                process.terminate()
                errHandle.readabilityHandler = nil
                throw CancellationError()
            }
            if !process.isRunning {
                errHandle.readabilityHandler = nil
                let rest = (try? errHandle.readToEnd()) ?? Data()
                let errText = stderrBuffer.withLock { data -> String in
                    if data.count < 16_384 { data.append(rest.prefix(16_384 - data.count)) }
                    return String(decoding: data, as: UTF8.self)
                }
                throw SeatbeltServerError.tunnelFailed(SeatbeltSSH.describeFailure(stderr: errText, authMethod: server.authMethod))
            }
            if SeatbeltTunnel.isLocalPortOpen(localPort, timeoutMs: 150) {
                errHandle.readabilityHandler = nil
                try? errHandle.close()
                return process
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        process.terminate()
        errHandle.readabilityHandler = nil
        let errText = stderrBuffer.withLock { String(decoding: $0, as: UTF8.self) }
        if !errText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SeatbeltServerError.tunnelFailed(SeatbeltSSH.describeFailure(stderr: errText, authMethod: server.authMethod))
        }
        throw SeatbeltServerError.tunnelFailed("Timed out waiting for SSH tunnel on 127.0.0.1:\(localPort).")
    }
}
