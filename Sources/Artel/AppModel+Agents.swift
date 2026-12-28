import ArtelCore
import AppKit
import Foundation

struct PendingAgentTrust: Identifiable {
    let id = UUID()
    let agent: CustomAgent
    let projectName: String
    let onApproved: @MainActor () -> Void
}

struct CustomAgentTestResult: Equatable {
    var executablePath: String?
    var version: String?
    var sampleCommand: [String]
    var error: String?
}

extension AppModel {

    static func builtInSelectionKey(_ id: String) -> String { "builtin:\(id)" }
    static func customSelectionKey(_ url: URL) -> String { "custom:\(url.path)" }
    static func errorSelectionKey(_ url: URL) -> String { "error:\(url.path)" }

    func customAgents(for projectID: UUID?) -> [CustomAgent] {
        let globals = customAgents.filter { $0.scope.isGlobal }
        guard let projectID else { return globals }
        let locals = customAgents.filter { $0.scope == .project(projectID) }
        let localIDs = Set(locals.map(\.id))
        return globals.filter { !localIDs.contains($0.id) } + locals
    }

    func enabledAgents(for projectID: UUID?) -> [any CodingAgent] {
        let customs = customAgents(for: projectID)
        let ids = Set(customs.map(\.id))
        return enabledAgents.filter { !ids.contains($0.agentID) }
            + customs.filter { $0.config.enabled && customAgentPath(for: $0) != nil }
    }

    func findAgent(id: String?, projectID: UUID? = nil) -> (any CodingAgent)? {
        guard let wanted = id, !wanted.isEmpty else { return CodingAgents.all.first }
        if !CodingAgents.legacyStandaloneIDs.contains(wanted), let builtIn = CodingAgents.all.first(where: { $0.agentID == wanted }) {
            return builtIn
        }
        return CodingAgents.find(id: wanted, custom: customAgents(for: projectID)) ?? customAgents.first { $0.agentID == wanted }
    }

    func isKnownAgent(_ id: String?, projectID: UUID? = nil) -> Bool {
        findAgent(id: id, projectID: projectID) != nil
    }

    func agent(forID id: String?, projectID: UUID? = nil) -> any CodingAgent {
        findAgent(id: id, projectID: projectID) ?? ClaudeCodeAgent()
    }

    func customAgent(forSelection key: String?) -> CustomAgent? {
        guard let key, key.hasPrefix("custom:") else { return nil }
        let path = String(key.dropFirst("custom:".count))
        return customAgents.first { $0.fileURL.path == path }
    }

    func customAgentError(forSelection key: String?) -> CustomAgentFileError? {
        guard let key, key.hasPrefix("error:") else { return nil }
        let path = String(key.dropFirst("error:".count))
        return customAgentErrors.first { $0.fileURL.path == path }
    }

    func builtInAgent(forSelection key: String?) -> (any CodingAgent)? {
        guard let key, key.hasPrefix("builtin:") else { return nil }
        let id = String(key.dropFirst("builtin:".count))
        return installedBuiltIns.first { $0.agentID == id }
    }

    func defaultModel(for agentID: String?, projectID: UUID? = nil) -> String? {
        let key = agentID ?? ClaudeCodeAgent.id
        return state.settings.defaultModels[key] ?? findAgent(id: key, projectID: projectID)?.defaultModelID
    }

    func customAgentPath(for agent: CustomAgent) -> String? {
        if let exe = agent.config.executable?.trimmingCharacters(in: .whitespacesAndNewlines), !exe.isEmpty {
            return customAgentPaths[agent.fileURL.path]
        }
        return builtInPath(for: agent.baseAgentID)
    }

    func reloadCustomAgents() {
        var loadedAgents: [CustomAgent] = []
        var loadedErrors: [CustomAgentFileError] = []
        let globalResult = CustomAgentStore.load(from: AppPaths.agentsDir, scope: .global)
        loadedAgents += globalResult.agents
        loadedErrors += globalResult.errors
        let globalFP = CustomAgentStore.fingerprint(in: AppPaths.agentsDir)

        var projectFPs: [UUID: [String: Date]] = [:]
        for project in state.projects {
            let dir = CustomAgentStore.projectAgentsDir(project)
            let result = CustomAgentStore.load(from: dir, scope: .project(project.id))
            loadedAgents += result.agents
            loadedErrors += result.errors
            projectFPs[project.id] = CustomAgentStore.fingerprint(in: dir)
        }
        applyLoadedCustomAgents(loadedAgents, errors: loadedErrors,
                                globalFingerprint: globalFP, projectFingerprints: projectFPs)
    }

    func reloadCustomAgentsAsync() async {
        let projects = state.projects
        let loaded = await Task.detached(priority: .userInitiated) { () -> ([CustomAgent], [CustomAgentFileError], [String: Date], [UUID: [String: Date]]) in
            var loadedAgents: [CustomAgent] = []
            var loadedErrors: [CustomAgentFileError] = []
            let globalResult = CustomAgentStore.load(from: AppPaths.agentsDir, scope: .global)
            loadedAgents += globalResult.agents
            loadedErrors += globalResult.errors
            let globalFP = CustomAgentStore.fingerprint(in: AppPaths.agentsDir)

            var projectFPs: [UUID: [String: Date]] = [:]
            for project in projects {
                let dir = CustomAgentStore.projectAgentsDir(project)
                let result = CustomAgentStore.load(from: dir, scope: .project(project.id))
                loadedAgents += result.agents
                loadedErrors += result.errors
                projectFPs[project.id] = CustomAgentStore.fingerprint(in: dir)
            }
            return (loadedAgents, loadedErrors, globalFP, projectFPs)
        }.value
        applyLoadedCustomAgents(loaded.0, errors: loaded.1,
                                globalFingerprint: loaded.2, projectFingerprints: loaded.3)
    }

    func applyLoadedCustomAgents(_ agents: [CustomAgent], errors: [CustomAgentFileError],
                                 globalFingerprint: [String: Date], projectFingerprints: [UUID: [String: Date]]) {
        if customAgents != agents { customAgents = agents }
        if customAgentErrors != errors { customAgentErrors = errors }
        globalAgentsFingerprint = globalFingerprint
        projectAgentsFingerprints = projectFingerprints
        resolveCustomAgentTools()
    }

    func resolveCustomAgentTools() {
        let pathEnv = loginEnvironment["PATH"]
        let fm = FileManager.default
        var paths: [String: String] = [:]
        for agent in customAgents {
            guard let rawExe = agent.config.executable?.trimmingCharacters(in: .whitespacesAndNewlines), !rawExe.isEmpty else {
                continue
            }
            let expanded = (rawExe as NSString).expandingTildeInPath
            if expanded.contains("/") {
                if fm.isExecutableFile(atPath: expanded) { paths[agent.fileURL.path] = expanded }
            } else if let found = ShellEnvironment.which(expanded, path: pathEnv) {
                paths[agent.fileURL.path] = found
            }
        }
        if customAgentPaths != paths {
            customAgentPaths = paths
        }
        refreshCustomAgentVersions()
    }

    func refreshCustomAgentVersions() {
        let paths = customAgentPaths
        customAgentVersionTask?.cancel()
        guard !paths.isEmpty else {
            customAgentVersionTask = nil
            if !customAgentVersions.isEmpty { customAgentVersions = [:] }
            return
        }
        let env = loginEnvironment
        let network = state.settings.network
        let untrusted = Set(customAgents.filter(needsTrustConfirmation).map { $0.fileURL.path })
        let toProbe = paths.filter { !untrusted.contains($0.key) }
        let cacheSnapshot = customAgentVersionCache
        customAgentVersionTask = Task.detached(priority: .utility) { [weak self] in
            let fm = FileManager.default
            var versions: [String: String] = [:]
            var updatedCache = cacheSnapshot
            var probedThisRun: [String: String?] = [:]
            for (key, exe) in toProbe {
                if Task.isCancelled { return }
                let mtime = (try? fm.attributesOfItem(atPath: exe))?[.modificationDate] as? Date
                if let cached = updatedCache[exe], cached.mtime == mtime {
                    if let v = cached.version { versions[key] = v }
                    continue
                }
                if let already = probedThisRun[exe] {
                    if let v = already { versions[key] = v }
                    continue
                }
                var probed: String?
                if let r = try? network.version(exe, environment: env, timeout: 5), r.ok {
                    let v = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { probed = v }
                }
                probedThisRun[exe] = probed
                updatedCache[exe] = CustomAgentVersionCacheEntry(mtime: mtime, version: probed)
                if let probed { versions[key] = probed }
            }
            guard !Task.isCancelled else { return }
            let snapshot = versions
            let finalCache = updatedCache
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.customAgentVersionCache = finalCache
                if self.customAgentVersions != snapshot {
                    self.customAgentVersions = snapshot
                }
            }
        }
    }

    func needsTrustConfirmation(_ agent: CustomAgent) -> Bool {
        guard agent.requiresTrustConfirmation else { return false }
        return !state.settings.trustedProjectAgents.contains(agent.trustFingerprint)
    }

    func trustCustomAgent(_ agent: CustomAgent) {
        state.settings.trustedProjectAgents.insert(agent.trustFingerprint)
    }

    func ensureAgentTrusted(agentID: String, projectID: UUID, proceed: @escaping @MainActor () -> Void) -> Bool {
        guard let custom = findAgent(id: agentID, projectID: projectID) as? CustomAgent,
              needsTrustConfirmation(custom) else {
            return true
        }
        let projectName = custom.scope.projectID.flatMap { project($0)?.name } ?? "Project"
        pendingAgentTrust = PendingAgentTrust(agent: custom, projectName: projectName, onApproved: proceed)
        return false
    }

    func agentsDirectory(for scope: CustomAgentScope) -> URL? {
        switch scope {
        case .global:
            return AppPaths.agentsDir
        case .project(let id):
            return project(id).map { CustomAgentStore.projectAgentsDir($0) }
        }
    }

    private func uniqueAgentID(base: String, in scope: CustomAgentScope) -> String {
        let stem = CustomAgentStore.sanitizedFileStem(base)
        let reserved = CodingAgents.builtInIDs.union(
            customAgents.filter { $0.scope == scope }.map(\.id)
        )
        let candidate = stem.isEmpty || CodingAgents.builtInIDs.contains(stem) ? "custom-agent" : stem
        if !reserved.contains(candidate) { return candidate }
        var n = 2
        while reserved.contains("\(candidate)-\(n)") { n += 1 }
        return "\(candidate)-\(n)"
    }

    @discardableResult
    func createCustomAgent(from template: CustomAgentConfig, scope: CustomAgentScope) -> CustomAgent? {
        guard let dir = agentsDirectory(for: scope) else {
            errorMessage = "Couldn't locate the agents folder."
            return nil
        }
        var config = template
        config.id = uniqueAgentID(base: config.id, in: scope)
        let url = CustomAgentStore.uniqueFileURL(id: config.id, in: dir)
        do {
            try CustomAgentStore.save(config, to: url)
            reloadCustomAgents()
            selectedAgentID = Self.customSelectionKey(url)
            return customAgents.first { $0.fileURL == url }
        } catch {
            errorMessage = "Couldn't create custom agent: \(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func saveCustomAgent(_ agent: CustomAgent, config: CustomAgentConfig) -> String? {
        let others = customAgents.filter { $0.scope == agent.scope && $0.fileURL != agent.fileURL }
        if others.contains(where: { $0.id == config.id }) {
            return "Another agent in this scope already uses id '\(config.id)'."
        }
        do {
            try CustomAgentStore.save(config, to: agent.fileURL)
            reloadCustomAgents()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func saveCustomAgentRawToml(at url: URL, scope: CustomAgentScope, toml: String) -> String? {
        let fallback = url.deletingPathExtension().lastPathComponent
        let config: CustomAgentConfig
        do {
            config = try CustomAgentConfig.parse(toml: toml, fallbackID: fallback)
        } catch {
            return error.localizedDescription
        }
        let others = customAgents.filter { $0.scope == scope && $0.fileURL != url }
        if others.contains(where: { $0.id == config.id }) {
            return "Another agent in this scope already uses id '\(config.id)'."
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try toml.write(to: url, atomically: true, encoding: .utf8)
            reloadCustomAgents()
            selectedAgentID = Self.customSelectionKey(url)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func setCustomAgentEnabled(_ agent: CustomAgent, _ enabled: Bool) {
        var config = agent.config
        guard config.enabled != enabled else { return }
        config.enabled = enabled
        if let err = saveCustomAgent(agent, config: config) {
            errorMessage = "Couldn't update agent: \(err)"
        }
    }

    func duplicateCustomAgent(_ agent: CustomAgent) {
        var copy = agent.config
        copy.name = "\(agent.config.name) Copy"
        copy.id = "\(agent.config.id)-copy"
        createCustomAgent(from: copy, scope: agent.scope)
    }

    func deleteCustomAgent(_ agent: CustomAgent) {
        do {
            try CustomAgentStore.delete(at: agent.fileURL)
            reloadCustomAgents()
            if selectedAgentID == Self.customSelectionKey(agent.fileURL) {
                selectedAgentID = installedBuiltIns.first.map { Self.builtInSelectionKey($0.agentID) }
            }
        } catch {
            errorMessage = "Couldn't delete agent: \(error.localizedDescription)"
        }
    }

    func deleteCustomAgentFile(at url: URL) {
        do {
            try CustomAgentStore.delete(at: url)
            reloadCustomAgents()
            if selectedAgentID == Self.errorSelectionKey(url) {
                selectedAgentID = installedBuiltIns.first.map { Self.builtInSelectionKey($0.agentID) }
            }
        } catch {
            errorMessage = "Couldn't delete file: \(error.localizedDescription)"
        }
    }

    func importCustomAgent(from sourceURL: URL, scope: CustomAgentScope) {
        guard let dir = agentsDirectory(for: scope) else { return }
        do {
            let text = try String(contentsOf: sourceURL, encoding: .utf8)
            let fallback = sourceURL.deletingPathExtension().lastPathComponent
            var config = try CustomAgentConfig.parse(toml: text, fallbackID: fallback)
            config.id = uniqueAgentID(base: config.id, in: scope)
            let target = CustomAgentStore.uniqueFileURL(id: config.id, in: dir)
            try CustomAgentStore.save(config, to: target)
            reloadCustomAgents()
            selectedAgentID = Self.customSelectionKey(target)
        } catch {
            errorMessage = "Couldn't import agent: \(error.localizedDescription)"
        }
    }

    func sampleCommand(for agent: CustomAgent) -> [String] {
        let exe = customAgentPath(for: agent) ?? agent.executableName
        let model = agent.defaultModelID ?? agent.models.compactMap(\.id).first
        let perm = agent.defaultPermissionMode ?? agent.permissionModes.first ?? "auto"
        let spec = LaunchSpec(
            executable: exe,
            name: "Sample Session",
            model: model,
            permissionMode: perm,
            settingsFile: AppPaths.claudeSettings.path,
            conversationID: "<session-id>",
            resume: false,
            initialPrompt: "<prompt>",
            addDirs: [],
            cwd: "<project-dir>"
        )
        return agent.command(for: spec)
    }

    func testCustomAgent(_ agent: CustomAgent) async -> CustomAgentTestResult {
        let sample = sampleCommand(for: agent)
        guard !needsTrustConfirmation(agent) else {
            return CustomAgentTestResult(sampleCommand: sample, error: "Approve this project agent at launch before testing it.")
        }
        guard let exe = customAgentPath(for: agent) else {
            return CustomAgentTestResult(
                executablePath: nil,
                version: nil,
                sampleCommand: sample,
                error: "Executable '\(agent.executableName)' was not found in PATH."
            )
        }
        let env = loginEnvironment
        let network = state.settings.network
        let (probe, mtime) = await Task.detached(priority: .userInitiated) { () -> (ProcessResult?, Date?) in
            let m = (try? FileManager.default.attributesOfItem(atPath: exe))?[.modificationDate] as? Date
            let r = try? network.version(exe, environment: env, timeout: 5)
            return (r, m)
        }.value
        if let probe, probe.ok {
            let version = probe.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            customAgentVersionCache[exe] = CustomAgentVersionCacheEntry(mtime: mtime, version: version.isEmpty ? nil : version)
            customAgentVersions[agent.fileURL.path] = version
            return CustomAgentTestResult(executablePath: exe, version: version, sampleCommand: sample, error: nil)
        }
        return CustomAgentTestResult(
            executablePath: exe,
            version: nil,
            sampleCommand: sample,
            error: probe.map { "Exited with status \($0.status) on --version" } ?? "Timed out running --version"
        )
    }
}
