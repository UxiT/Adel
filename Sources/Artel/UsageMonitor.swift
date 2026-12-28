import ArtelCore
import AppKit
import Observation

@MainActor
@Observable
final class UsageMonitor {
    enum Status: Equatable {
        case idle
        case paused
        case loading
        case ok
        case noCredentials
        case needsLogin
        case error(String)
    }

    struct ProviderState: Equatable {
        let id: String
        let title: String
        let compactTitle: String
        let systemImage: String
        var windows: [LimitWindow] = []
        var plan: String?
        var status = Status.idle
        var updatedAt: Date?

        var headline: [LimitWindow] {
            windows.filter { $0.id == "session" || $0.id == "weekly" }
        }
    }

    static let agentIDs = LimitSettings.agentIDs
    private static let cliMinimumAutoPollInterval: TimeInterval = 300

    private(set) var states: [String: ProviderState] = [
        ClaudeCodeAgent.id: ProviderState(id: ClaudeCodeAgent.id, title: "Claude", compactTitle: "Claude",
                                          systemImage: "sparkles"),
        KimiCodeAgent.id: ProviderState(id: KimiCodeAgent.id, title: "Kimi", compactTitle: "Kimi",
                                        systemImage: "moon.stars"),
        CodexAgent.id: ProviderState(id: CodexAgent.id, title: "Codex", compactTitle: "Codex",
                                     systemImage: "chevron.left.forwardslash.chevron.right"),
        AntigravityAgent.id: ProviderState(id: AntigravityAgent.id, title: "Antigravity", compactTitle: "Agy",
                                           systemImage: "sparkles"),
    ]

    var settings = LimitSettings()
    var network = AgentNetwork() {
        didSet {
            guard network != oldValue else { return }
            stop()
            lastCodexRefreshAt = nil
            planFetchedAt = nil
            failures.removeAll()
            retryAfter.removeAll()
            for id in Self.agentIDs {
                states[id]?.status = .idle
                states[id]?.windows = []
                states[id]?.updatedAt = nil
                states[id]?.plan = nil
            }
        }
    }
    var enabledAgents: Set<String> = []
    @ObservationIgnored var environment: [String: String] = [:]
    @ObservationIgnored var codexCLI: (path: String, environment: [String: String])?
    var agyPath: String?
    @ObservationIgnored var ensureTunnel: (@MainActor (SeatbeltProfile) async throws -> Void)?
    @ObservationIgnored var onAlert: ((String, LimitWindow) -> Void)?

    @ObservationIgnored private var loops: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var failures: [String: Int] = [:]
    @ObservationIgnored private var retryAfter: [String: TimeInterval] = [:]
    @ObservationIgnored private var claudeCredentials: ClaudeCredentials?
    @ObservationIgnored private var kimiCredentials: KimiCredentials?
    @ObservationIgnored private var kimiConfiguration: KimiConfiguration?
    @ObservationIgnored private var inFlight: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var directSession: URLSession?
    @ObservationIgnored private var planFetchedAt: Date?
    @ObservationIgnored private var alerted: Set<String> = []
    @ObservationIgnored private var credentialsUnavailable: Set<String> = []
    @ObservationIgnored private var lastCodexRefreshAt: Date?
    @ObservationIgnored private var codexSkippedWhileInactive = false
    @ObservationIgnored private var activationObserver: Any?

    var availableAgentIDs: [String] { Self.agentIDs.filter { enabledAgents.contains($0) } }

    func isShown(_ agentID: String) -> Bool {
        enabledAgents.contains(agentID) && settings.shows(agentID)
    }

    var visibleStates: [ProviderState] {
        Self.agentIDs.filter(isShown).filter { $0 != AntigravityAgent.id || agyPath != nil }.compactMap { states[$0] }
    }

    func state(for agentID: String) -> ProviderState {
        states[agentID] ?? ProviderState(id: agentID, title: agentID, compactTitle: agentID, systemImage: "gauge")
    }

    func start() {
        cancelRequests()
        if settings.enabled && isShown(CodexAgent.id) && network.mode(for: CodexAgent.id) != .undecided {
            installActivationObserver()
        } else {
            removeActivationObserver()
            codexSkippedWhileInactive = false
        }
        for id in Self.agentIDs {
            guard settings.enabled, isShown(id) else {
                states[id]?.status = .idle
                if !settings.enabled {
                    states[id]?.windows = []
                    states[id]?.plan = nil
                    states[id]?.updatedAt = nil
                }
                continue
            }
            guard canPoll(id) else {
                states[id]?.status = .paused
                continue
            }
            credentialsUnavailable.remove(id)
            loops[id] = Task { [weak self] in
                guard let self else { return }
                await self.poll(id)
            }
        }
    }

    private func cancelRequests() {
        generation += 1
        loops.values.forEach { $0.cancel() }
        loops.removeAll()
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        directSession?.invalidateAndCancel()
        directSession = nil
    }

    func stop() {
        cancelRequests()
        removeActivationObserver()
        codexSkippedWhileInactive = false
    }

    func refreshNow(_ agentID: String? = nil) {
        for id in Self.agentIDs where settings.enabled && isShown(id) && (agentID == nil || agentID == id) {
            credentialsUnavailable.remove(id)
            if id == CodexAgent.id { codexSkippedWhileInactive = false }
            Task { await refresh(id) }
        }
    }

    private func autoPollInterval(for agentID: String) -> TimeInterval {
        let configured = TimeInterval(max(1, settings.intervalMinutes) * 60)
        if agentID == CodexAgent.id || agentID == AntigravityAgent.id {
            return max(Self.cliMinimumAutoPollInterval, configured)
        }
        return configured
    }

    private func installActivationObserver() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationDidBecomeActive()
            }
        }
    }

    private func removeActivationObserver() {
        if let observer = activationObserver {
            NotificationCenter.default.removeObserver(observer)
            activationObserver = nil
        }
    }

    private func handleApplicationDidBecomeActive() {
        guard settings.enabled, isShown(CodexAgent.id),
              !credentialsUnavailable.contains(CodexAgent.id) else { return }
        let minInterval = autoPollInterval(for: CodexAgent.id)
        let elapsed = lastCodexRefreshAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard codexSkippedWhileInactive || elapsed >= minInterval else { return }
        codexSkippedWhileInactive = false
        Task { [weak self] in
            await self?.refresh(CodexAgent.id)
        }
    }

    private func poll(_ agentID: String) async {
        while !Task.isCancelled {
            if agentID == CodexAgent.id {
                let isActive = NSApp?.isActive ?? true
                if !isActive {
                    codexSkippedWhileInactive = true
                    try? await Task.sleep(for: .seconds(autoPollInterval(for: agentID)))
                    continue
                }
                if let last = lastCodexRefreshAt, (failures[agentID] ?? 0) == 0 {
                    let remaining = autoPollInterval(for: agentID) - Date().timeIntervalSince(last)
                    if remaining > 5 {
                        try? await Task.sleep(for: .seconds(remaining))
                        continue
                    }
                }
                codexSkippedWhileInactive = false
            }
            await refresh(agentID)
            let failCount = failures[agentID] ?? 0
            let wait = failCount > 0
                ? Backoff.delay(failures: failCount, retryAfter: retryAfter[agentID])
                : autoPollInterval(for: agentID)
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    private func canPoll(_ id: String) -> Bool {
        let mode = network.mode(for: id)
        return id == AntigravityAgent.id ? mode == .seatbelt : mode != .undecided
    }

    private func refresh(_ agentID: String) async {
        guard !Task.isCancelled, settings.enabled, isShown(agentID), canPoll(agentID),
              !credentialsUnavailable.contains(agentID) else { return }
        if let pending = inFlight[agentID] { return await pending.value }
        let current = generation
        let request = Task {
            guard !Task.isCancelled else { return }
            if state(for: agentID).status != .ok { states[agentID]?.status = .loading }
            do {
                let profile = try network.profile(for: agentID)
                if let profile {
                    try await ensureTunnel?(profile)
                }
                switch agentID {
                case ClaudeCodeAgent.id: await refreshClaude(profile)
                case KimiCodeAgent.id: await refreshKimi(profile)
                case CodexAgent.id: await refreshCodex(profile)
                case AntigravityAgent.id:
                    if let profile { await refreshAntigravity(profile) }
                default: break
                }
            } catch {
                recordFailure(agentID, message: error.localizedDescription, retryAfter: nil)
            }
        }
        inFlight[agentID] = request
        await request.value
        if current == generation { inFlight[agentID] = nil }
    }

    private func refreshAntigravity(_ profile: SeatbeltProfile) async {
        let id = AntigravityAgent.id
        guard let path = agyPath else {
            states[id]?.status = .error("Antigravity CLI not found")
            return
        }
        let env = environment
        let worker = Task.detached(priority: .utility) {
            try AntigravityUsage.read(executable: path, environment: env, profile: profile)
        }
        let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
        guard !Task.isCancelled, settings.enabled, isShown(id), path == agyPath else { return }
        switch result {
        case .success(let windows):
            states[id]?.windows = windows
            recordSuccess(id)
        case .failure(AntigravityUsage.Failure.signInRequired):
            states[id]?.windows = []
            states[id]?.updatedAt = nil
            states[id]?.status = .noCredentials
            credentialsUnavailable.insert(id)
        case .failure(let error as SeatbeltError):
            recordFailure(id, message: error.localizedDescription, retryAfter: nil)
        case .failure:
            recordFailure(id, message: "Antigravity could not read account quotas using agy usage --json", retryAfter: nil)
        }
    }

    private func refreshCodex(_ profile: SeatbeltProfile?) async {
        let id = CodexAgent.id
        guard let cli = codexCLI else {
            states[id]?.status = .error("Codex CLI not found")
            return
        }
        lastCodexRefreshAt = Date()
        codexSkippedWhileInactive = false
        let worker = Task.detached(priority: .utility) {
            try CodexUsage.read(executable: cli.path, environment: cli.environment, profile: profile)
        }
        let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
        guard !Task.isCancelled, settings.enabled, isShown(id), cli.path == codexCLI?.path else { return }
        switch result {
        case .success(let usage):
            states[id]?.windows = usage.windows
            states[id]?.plan = usage.plan
            recordSuccess(id)
        case .failure(CodexUsage.Failure.signInRequired):
            states[id]?.windows = []
            states[id]?.plan = nil
            states[id]?.updatedAt = nil
            states[id]?.status = .noCredentials
            credentialsUnavailable.insert(id)
        case .failure(let error as SeatbeltError):
            recordFailure(id, message: error.localizedDescription, retryAfter: nil)
        case .failure(CodexUsage.Failure.timedOut):
            recordFailure(id, message: "Codex CLI timed out", retryAfter: nil)
        case .failure:
            recordFailure(id, message: "Codex CLI couldn't read the account limits", retryAfter: nil)
        }
    }

    private func refreshClaude(_ profile: SeatbeltProfile?) async {
        let id = ClaudeCodeAgent.id
        if claudeCredentials == nil {
            let login = await readClaudeCredentials()
            guard !Task.isCancelled else { return }
            claudeCredentials = login
        }
        guard var creds = claudeCredentials else {
            states[id]?.status = .noCredentials
            credentialsUnavailable.insert(id)
            return
        }
        var result = await fetch(ClaudeUsage.request(ClaudeUsage.usageURL, token: creds.accessToken), agentID: id, profile: profile)
        if case .unauthorized = result {
            if let fresh = await readClaudeCredentials(), fresh.accessToken != creds.accessToken, !Task.isCancelled {
                creds = fresh
                claudeCredentials = fresh
                result = await fetch(ClaudeUsage.request(ClaudeUsage.usageURL, token: creds.accessToken), agentID: id, profile: profile)
            }
        }
        guard !Task.isCancelled else { return }
        switch result {
        case .ok(let data):
            do {
                states[id]?.windows = try ClaudeUsage.parseUsage(data)
                recordSuccess(id)
                if planFetchedAt.map({ Date().timeIntervalSince($0) > 3600 }) ?? true {
                    planFetchedAt = Date()
                    let plan = await fetch(ClaudeUsage.request(ClaudeUsage.profileURL, token: creds.accessToken), agentID: id, profile: profile)
                    guard !Task.isCancelled else { return }
                    if case .ok(let p) = plan {
                        states[id]?.plan = ClaudeUsage.parsePlan(p) ?? ClaudeUsage.planName(creds.subscriptionType)
                    } else {
                        states[id]?.plan = ClaudeUsage.planName(creds.subscriptionType)
                    }
                }
            } catch {
                recordFailure(id, message: "Unexpected response from the limits API", retryAfter: nil)
            }
        case .unauthorized:
            claudeCredentials = nil
            states[id]?.status = .needsLogin
            credentialsUnavailable.insert(id)
        case .failed(let message, let after):
            recordFailure(id, message: message, retryAfter: after)
        }
    }

    private func refreshKimi(_ profile: SeatbeltProfile?) async {
        let id = KimiCodeAgent.id
        if kimiCredentials == nil {
            let login = await readKimiCredentials()
            guard !Task.isCancelled else { return }
            kimiCredentials = login?.0
            kimiConfiguration = login?.1
        }
        guard var creds = kimiCredentials, let configuration = kimiConfiguration else {
            states[id]?.status = .noCredentials
            credentialsUnavailable.insert(id)
            return
        }
        let url = KimiUsage.usageURL(baseURL: configuration.baseURL)
        var result = await fetch(KimiUsage.request(url, token: creds.accessToken), agentID: id, profile: profile)
        if case .unauthorized = result {
            if let fresh = await readKimiCredentials(), fresh.0.accessToken != creds.accessToken, !Task.isCancelled {
                creds = fresh.0
                kimiCredentials = fresh.0
                kimiConfiguration = fresh.1
                let freshURL = KimiUsage.usageURL(baseURL: fresh.1.baseURL)
                result = await fetch(KimiUsage.request(freshURL, token: creds.accessToken), agentID: id, profile: profile)
            }
        }
        guard !Task.isCancelled else { return }
        switch result {
        case .ok(let data):
            do {
                states[id]?.windows = try KimiUsage.parseUsage(data)
                recordSuccess(id)
            } catch {
                recordFailure(id, message: "Unexpected response from the limits API", retryAfter: nil)
            }
        case .unauthorized:
            kimiCredentials = nil
            states[id]?.status = .needsLogin
            credentialsUnavailable.insert(id)
        case .failed(let message, let after):
            recordFailure(id, message: message, retryAfter: after)
        }
    }

    private func recordSuccess(_ agentID: String) {
        states[agentID]?.status = .ok
        states[agentID]?.updatedAt = Date()
        failures[agentID] = 0
        retryAfter[agentID] = nil
        checkAlerts(agentID)
    }

    private func recordFailure(_ agentID: String, message: String, retryAfter: TimeInterval?) {
        states[agentID]?.status = .error(message)
        failures[agentID] = (failures[agentID] ?? 0) + 1
        self.retryAfter[agentID] = retryAfter
    }

    private enum FetchResult {
        case ok(Data)
        case unauthorized
        case failed(String, retryAfter: TimeInterval?)
    }

    private func fetch(_ request: URLRequest, agentID: String, profile: SeatbeltProfile?) async -> FetchResult {
        do {
            try Task.checkCancellation()
            let data: Data
            let code: Int
            let after: TimeInterval?
            if let profile {
                let worker = Task.detached(priority: .utility) { try profile.fetch(request) }
                let response = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                data = response.body
                code = response.status
                after = response.retryAfter
            } else {
                guard network.mode(for: agentID) == .direct else { throw SeatbeltError.notConfigured }
                let session = directSession ?? URLSession(configuration: .ephemeral)
                directSession = session
                let (body, response) = try await session.data(for: request)
                let http = response as? HTTPURLResponse
                data = body
                code = http?.statusCode ?? 0
                after = http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            }
            switch code {
            case 200..<300: return .ok(data)
            case 401, 403: return .unauthorized
            default:
                return .failed(code == 429 ? "Too many requests (429)" : "HTTP \(code)", retryAfter: after)
            }
        } catch {
            return .failed("Network: \(error.localizedDescription)", retryAfter: nil)
        }
    }

    private func readClaudeCredentials() async -> ClaudeCredentials? {
        let env = environment
        return await Task.detached { ClaudeUsage.readCredentials(environment: env) }.value
    }

    private func readKimiCredentials() async -> (KimiCredentials, KimiConfiguration)? {
        let env = environment
        return await Task.detached { KimiUsage.readCredentials(environment: env) }.value
    }

    private func checkAlerts(_ agentID: String) {
        guard settings.alerts, isShown(agentID) else { return }
        let prefix = "\(agentID):"
        let ownAlerted = Set(alerted.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil })
        let windows = state(for: agentID).windows
        for w in LimitAlerts.due(windows, thresholdRemaining: Double(settings.thresholdRemaining), alreadyAlerted: ownAlerted) {
            alerted.insert(LimitAlerts.key(w, agentID: agentID))
            onAlert?(agentID, w)
        }
    }
}
