import ArtelCore
import SwiftUI

struct NetworkSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var draft: AgentNetwork
    @State private var selectedID: String?
    @State private var activity: String?
    @State private var result: SeatbeltResult?
    @State private var confirmDirect = false
    @State private var serverSheet: SeatbeltServerSheetRequest?
    @State private var inlinePassword = ""

    init(settings: AgentNetwork) {
        _draft = State(initialValue: settings)
    }

    private struct Target: Identifiable {
        let id: String
        let title: String
        let base: String?
    }

    private enum ServerChoice: Equatable {
        case server(UUID)
        case addNew
        case none
    }

    private var targets: [Target] {
        var seen = Set<String>()
        var items: [Target] = []
        for agent in model.installedBuiltIns + model.customAgents.map({ $0 as any CodingAgent }) {
            if seen.insert(agent.agentID).inserted {
                items.append(Target(id: agent.agentID, title: agent.displayName, base: agent.baseAgentID))
            }
        }
        items.append(Target(id: AgentNetwork.terminalID, title: "Terminals", base: nil))
        seen.insert(AgentNetwork.terminalID)
        let stored = draft.directAgents.union(draft.overrides.keys)
        for id in stored.subtracting(seen).sorted() {
            items.append(Target(id: id, title: id, base: nil))
        }
        return items
    }

    private var profile: Binding<SeatbeltProfile> {
        guard let selectedID else { return $draft.defaultProfile }
        return Binding(get: { draft.overrides[selectedID] ?? draft.defaultProfile },
                       set: { draft.overrides[selectedID] = $0 })
    }

    private var selectedServer: SeatbeltServer? {
        if let selectedID { return draft.server(id: draft.overrides[selectedID]?.serverID) }
        return draft.mode == .seatbelt ? draft.server(id: draft.defaultProfile.serverID) : nil
    }

    private func validationError(for items: [Target]) -> String? {
        func issue(_ id: String?, _ profile: SeatbeltProfile) -> String? {
            var name: String { items.first { $0.id == id }?.title ?? id ?? "Default" }
            if profile.serverID == nil && profile.exitIP.isEmpty {
                return "\(name) · Choose an SSH server."
            }
            do { _ = try draft.profile(for: id) }
            catch SeatbeltServerError.exitIPNotVerified { return "\(name) · Run Set Up TinyProxy to verify the exit IP." }
            catch { return "\(name) · \(error.localizedDescription)" }
            return nil
        }
        if draft.mode == .seatbelt, let error = issue(nil, draft.defaultProfile) { return error }
        for id in draft.overrides.keys.sorted() {
            if let profile = draft.overrides[id], let error = issue(id, profile) { return error }
        }
        return nil
    }

    private var hasDraftChanges: Bool {
        var saved = model.state.settings.network
        saved.servers = draft.servers
        return draft != saved
    }

    private var isBusy: Bool { activity != nil }

    private func title(_ mode: AgentNetwork.Mode) -> String {
        switch mode {
        case .undecided: "Not configured"
        case .seatbelt: "Seatbelt"
        case .direct: "Direct"
        }
    }

    var body: some View {
        let items = targets
        let selected = items.first { $0.id == selectedID }
        let validationError = validationError(for: items)
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        row(nil, label: "Default", mode: draft.mode)
                        Divider().padding(.vertical, 5)
                        ForEach(items) { item in
                            row(item.id, label: item.title, mode: draft.mode(for: item.id, base: item.base))
                        }
                    }
                    .padding(6)
                }
                .frame(width: 188)
                .background(ArtelTheme.surface)
                .windowBorder()
                ScrollView {
                    editor(selected)
                        .padding(.leading, 18)
                        .padding(.trailing, 6)
                }
            }
            .disabled(isBusy)
            Divider().padding(.top, 12)
            HStack(spacing: 10) {
                if isBusy || result != nil || validationError != nil {
                    SeatbeltFeedback(activity: activity, result: result, validationError: validationError)
                } else if hasDraftChanges {
                    Text("Changes apply to new sessions and limit checks.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Revert") {
                    result = nil
                    draft = model.state.settings.network
                }
                .fixedSize()
                .disabled(isBusy || !hasDraftChanges)
                Button("Apply") {
                    let old = model.state.settings.network
                    if draft.mode == .direct && old.mode != .direct || items.contains(where: {
                        draft.mode(for: $0.id, base: $0.base) == .direct && old.mode(for: $0.id, base: $0.base) != .direct
                    }) {
                        confirmDirect = true
                    } else {
                        model.state.settings.network = draft
                    }
                }
                .buttonStyle(WindowButtonStyle(prominent: true))
                .fixedSize()
                .disabled(isBusy || validationError != nil || !hasDraftChanges)
            }
            .padding(.top, 12)
        }
        .task {
            await model.tunnels.refreshStatuses(for: draft.servers)
        }
        .onChange(of: model.networkSettingsRequest, initial: true) { _, _ in
            selectedID = model.networkAgentID
            model.networkAgentID = nil
        }
        .onChange(of: model.state.settings.network.servers) { _, updated in
            syncServersIntoDraft(updated)
        }
        .onChange(of: selectedServer) { previous, server in
            if result?.server != server { result = nil }
            if previous?.id != server?.id { inlinePassword = "" }
        }
        .onChange(of: selectedID) { _, _ in
            result = nil
            inlinePassword = ""
        }
        .adelSheet(item: $serverSheet) { request in
            SeatbeltServerSheet(request: request) { updatedServers, chosenID in
                result = nil
                syncServersIntoDraft(updatedServers)
                if let chosenID, let server = updatedServers.first(where: { $0.id == chosenID }) {
                    assignServer(server)
                } else if profile.wrappedValue.serverID == nil,
                          profile.wrappedValue.exitIP.isEmpty,
                          updatedServers.count == 1,
                          let only = updatedServers.first {
                    assignServer(only)
                }
            }
        }
        .confirmationDialog("Allow direct connections?", isPresented: $confirmDirect, titleVisibility: .visible) {
            Button("Allow Direct Access", role: .destructive) { model.state.settings.network = draft }
        } message: {
            Text("Sessions and limit checks set to Direct may expose your real IP immediately.")
        }
    }

    private func row(_ id: String?, label: String, mode: AgentNetwork.Mode) -> some View {
        let selected = id == selectedID
        let inherited = id.map { draft.overrideMode(for: $0) == nil } ?? false
        return Button { selectedID = id } label: {
            SidebarRow(selected: selected) { _ in
                Image(systemName: mode == .seatbelt ? "lock.shield" : mode == .direct ? "network" : "pause.circle")
                    .foregroundStyle(selected ? ArtelTheme.accent : ArtelTheme.workspaceSecondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).fontWeight(.medium).lineLimit(1)
                    Text(inherited && mode != .undecided ? "\(title(mode)) · Inherited" : title(mode))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .help(id ?? "Default for terminals and agents without a profile")
    }

    private func editor(_ target: Target?) -> some View {
        let mode = draft.mode(for: target?.id, base: target?.base)
        let inherited = target.map { draft.overrideMode(for: $0.id) == nil } ?? false
        let title = target?.title ?? "Default network access"
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Text(title)
                    .font(WindowMetrics.heading)
                    .lineLimit(1)
                    .help(title)
                Spacer(minLength: 0)
                if let target {
                    WindowSegments(selection: Binding(
                        get: { draft.overrideMode(for: target.id) },
                        set: { draft.setOverride($0, for: target.id, base: target.base) }
                    ), options: [(nil, "Inherit"), (.seatbelt, "Seatbelt"), (.direct, "Direct")])
                } else {
                    WindowSegments(selection: Binding(
                        get: { draft.mode },
                        set: { newMode in
                            draft.mode = newMode
                            if newMode == .seatbelt,
                               draft.defaultProfile.serverID == nil,
                               draft.defaultProfile.exitIP.isEmpty,
                               let first = draft.servers.first {
                                draft.defaultProfile.serverID = first.id
                                draft.defaultProfile.port = first.trimmedLocalPort
                                draft.defaultProfile.exitIP = first.trimmedExitIP
                            }
                        }
                    ), options: [
                        (.undecided, "Per agent"), (.seatbelt, "Seatbelt"), (.direct, "Direct")
                    ])
                }
            }
            if inherited {
                Text("Inherited from \(target?.base ?? "Default")")
                    .foregroundStyle(.secondary)
            }
            switch mode {
            case .undecided:
                Text(target == nil
                     ? "In Per agent mode, new sessions and limit checks wait until you choose a connection for each agent."
                     : "New sessions and limit checks are paused until you choose a connection.")
            case .direct:
                Label("Direct connections can reveal your public IP address.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(ArtelTheme.amber)
            case .seatbelt:
                if inherited {
                    inheritedSeatbeltSummary(target: target)
                } else {
                    profileEditor
                }
            }
            if model.state.sessions.contains(where: { !$0.exited && (target == nil || ($0.isTerminal ? AgentNetwork.terminalID : $0.agentID) == target?.id) }) {
                Text("Relaunch existing sessions to apply network changes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func inheritedSeatbeltSummary(target: Target?) -> some View {
        let resolvedServer = draft.server(for: target?.id, base: target?.base)
        if let profile = try? draft.profile(for: target?.id, base: target?.base) {
            if let resolvedServer {
                Text("\(resolvedServer.displayName) · 127.0.0.1:\(profile.port) → \(profile.exitIP)")
                    .monospacedDigit()
            } else {
                Text("127.0.0.1:\(profile.port) → \(profile.exitIP)").monospacedDigit()
            }
        } else if let resolvedServer {
            Text("\(resolvedServer.displayName) · Exit IP not verified yet")
                .foregroundStyle(.secondary)
        } else {
            Text("No Seatbelt server configured in the inherited profile.")
                .foregroundStyle(.secondary)
        }
    }

    private var profileEditor: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                if !draft.servers.isEmpty || profile.wrappedValue.exitIP.isEmpty {
                    serverSelectorSection
                }
                if let server = selectedServer {
                    serverCard(server)
                } else if !profile.wrappedValue.exitIP.isEmpty {
                    legacyProfileNotice
                }
            }
            if selectedID == AntigravityAgent.id {
                HStack(spacing: 12) {
                    Text("Home (optional)")
                    TextField("Antigravity home", text: Binding(
                        get: { profile.wrappedValue.agyHome ?? "" },
                        set: { profile.wrappedValue.agyHome = $0.isEmpty ? nil : $0 }
                    ), prompt: Text("Default home folder"))
                    .labelsHidden()
                    .help("Enter ~/.agy-seatbelt to reuse an agyx login for sessions and limit checks.")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Allow other local TCP services in sessions", isOn: profile.allowLocalServices)
                if profile.wrappedValue.allowLocalServices {
                    Text("Local services can forward traffic outside the proxy.")
                        .font(.callout).foregroundStyle(ArtelTheme.amber)
                }
            }
        }
    }

    @ViewBuilder
    private var serverSelectorSection: some View {
        if draft.servers.isEmpty {
            HStack(spacing: 12) {
                Text("No saved servers").foregroundStyle(.secondary)
                Spacer()
                Button("Add Server…") {
                    serverSheet = SeatbeltServerSheetRequest(mode: .create(prefillHost: nil, prefillLocalPort: nil))
                }
                .buttonStyle(WindowButtonStyle(prominent: true))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ArtelTheme.surface)
            .windowBorder()
        } else {
            HStack(spacing: 8) {
                Text("Server")
                    .font(WindowMetrics.label)
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                WindowPicker(title: "Seatbelt server", selection: Binding(
                    get: {
                        if let id = profile.wrappedValue.serverID,
                           draft.servers.contains(where: { $0.id == id }) {
                            return ServerChoice.server(id)
                        }
                        return .none
                    },
                    set: { choice in
                        switch choice {
                        case .server(let id):
                            if let server = draft.servers.first(where: { $0.id == id }) {
                                assignServer(server)
                            }
                        case .addNew:
                            serverSheet = SeatbeltServerSheetRequest(mode: .create(prefillHost: nil, prefillLocalPort: nil))
                        case .none:
                            break
                        }
                    }
                ), options: serverPickerOptions, icon: "server.rack", fallback: "Select a server…")
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("Manage…") {
                    serverSheet = SeatbeltServerSheetRequest(mode: .manage(selectedID: selectedServer?.id))
                }
                .fixedSize()
                .help("Manage SSH servers")
                .accessibilityLabel("Manage SSH servers")
            }
        }
    }

    private var serverPickerOptions: [WindowPicker<ServerChoice>.Option] {
        var opts: [WindowPicker<ServerChoice>.Option] = draft.servers.map { server in
            let name = server.trimmedName.isEmpty ? server.connectionSummary : "\(server.displayName) · \(server.connectionSummary)"
            return WindowPicker.Option(value: .server(server.id), title: "\(name) · Local port \(server.trimmedLocalPort)",
                                       shortTitle: server.displayName)
        }
        opts.append(WindowPicker.Option(value: .addNew, title: "Add New Server…", divider: true))
        return opts
    }

    private func serverCard(_ server: SeatbeltServer) -> some View {
        let status = model.tunnels.status(for: server.id)
        let needsPassword = server.authMethod == .password && !model.tunnels.hasPassword(for: server.id) && !status.isActive
        let configured = server.tinyProxyConfigured && !server.trimmedExitIP.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("SSH tunnel").font(.headline)
                Spacer()
                tunnelStatusLabel(status)
            }
            HStack {
                Text("Forwarding").foregroundStyle(.secondary)
                Spacer()
                Text("127.0.0.1:\(server.trimmedLocalPort) → 127.0.0.1:\(server.trimmedRemotePort)")
                    .monospacedDigit()
                    .textSelection(.enabled)
            }
            HStack {
                Text("Exit IPv4").foregroundStyle(.secondary)
                Spacer()
                if server.trimmedExitIP.isEmpty {
                    Text("Unverified").foregroundStyle(ArtelTheme.amber)
                } else {
                    Text(server.trimmedExitIP).monospacedDigit().textSelection(.enabled)
                }
            }
            .help("Adel verifies the exit IP through api.ipify.org before starting sessions and checking limits.")
            if needsPassword {
                SecureField("SSH password for this session", text: $inlinePassword)
            }
            Divider()
            HStack(spacing: 8) {
                Button(configured ? "Re-check TinyProxy" : "Set Up TinyProxy") {
                    quickSetup(server)
                }
                .buttonStyle(WindowButtonStyle(prominent: !configured))
                .disabled(needsPassword && inlinePassword.isEmpty)
                .help("Install or start TinyProxy if needed, open the SSH tunnel and verify the exit IP.")

                Button("Test Proxy") { connectTunnel(server, verifyProxy: true) }
                    .disabled(server.trimmedExitIP.isEmpty || (needsPassword && inlinePassword.isEmpty))
                Spacer(minLength: 0)
                if case .activeManaged = status {
                    Button("Disconnect") { disconnectTunnel(server) }
                } else if !status.isActive {
                    Button("Connect") { connectTunnel(server) }
                        .disabled(needsPassword && inlinePassword.isEmpty)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ArtelTheme.surface)
        .windowBorder()
    }

    private var legacyProfileNotice: some View {
        let legacy = profile.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            Text("Legacy proxy · 127.0.0.1:\(legacy.port) → \(legacy.exitIP)")
                .monospacedDigit()
            Button("Create Server from Profile…") {
                serverSheet = SeatbeltServerSheetRequest(mode: .create(
                    prefillHost: legacy.exitIP,
                    prefillLocalPort: legacy.port
                ))
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ArtelTheme.surface)
        .windowBorder()
    }

    private func tunnelStatusLabel(_ status: SeatbeltTunnelStatus) -> some View {
        HStack(spacing: 6) {
            switch status {
            case .activeManaged:
                Circle().fill(ArtelTheme.emerald).frame(width: 7, height: 7)
                Text("Managed by Adel")
            case .activeExternal:
                Circle().fill(ArtelTheme.emerald).frame(width: 7, height: 7)
                Text("Existing local tunnel")
            case .connecting:
                ProgressView().controlSize(.mini)
                Text("Connecting…").foregroundStyle(.secondary)
            case .stopped:
                Circle().fill(ArtelTheme.muted).frame(width: 7, height: 7)
                Text("Stopped").foregroundStyle(.secondary)
            case .error(let message):
                Circle().fill(ArtelTheme.crimson).frame(width: 7, height: 7)
                Text("Connection failed").foregroundStyle(ArtelTheme.crimson).help(message)
            }
        }
        .font(.callout)
    }

    private func assignServer(_ server: SeatbeltServer) {
        var current = profile.wrappedValue
        current.serverID = server.id
        current.port = server.trimmedLocalPort
        current.exitIP = server.trimmedExitIP
        profile.wrappedValue = current
    }

    private func syncServersIntoDraft(_ updated: [SeatbeltServer]) {
        draft.servers = updated
        if let id = draft.defaultProfile.serverID {
            if let s = updated.first(where: { $0.id == id }) {
                draft.defaultProfile.port = s.trimmedLocalPort
                draft.defaultProfile.exitIP = s.trimmedExitIP
            } else {
                draft.defaultProfile.serverID = nil
                draft.defaultProfile.exitIP = ""
            }
        }
        for key in draft.overrides.keys {
            if let id = draft.overrides[key]?.serverID {
                if let s = updated.first(where: { $0.id == id }) {
                    draft.overrides[key]?.port = s.trimmedLocalPort
                    draft.overrides[key]?.exitIP = s.trimmedExitIP
                } else {
                    draft.overrides[key]?.serverID = nil
                    draft.overrides[key]?.exitIP = ""
                }
            }
        }
    }

    private func disconnectTunnel(_ server: SeatbeltServer) {
        result = nil
        activity = "Disconnecting SSH tunnel…"
        Task {
            await model.tunnels.disconnect(serverID: server.id)
            activity = nil
            result = SeatbeltResult(server: server, message: "SSH tunnel disconnected.")
        }
    }

    private func connectTunnel(_ server: SeatbeltServer, verifyProxy: Bool = false) {
        let pw = inlinePassword.isEmpty ? nil : inlinePassword
        result = nil
        activity = verifyProxy ? "Testing proxy…" : "Connecting SSH tunnel…"
        var checkProfile = profile.wrappedValue
        checkProfile.port = server.trimmedLocalPort
        checkProfile.exitIP = server.trimmedExitIP
        Task {
            defer { activity = nil }
            do {
                try await model.tunnels.ensureTunnel(for: server, passwordOverride: pw)
                inlinePassword = ""
                if verifyProxy {
                    try await Task.detached(priority: .userInitiated) {
                        try checkProfile.verify()
                    }.value
                    result = SeatbeltResult(server: server, message: "Verified exit IP \(server.trimmedExitIP)")
                } else if model.tunnels.status(for: server.id) == .activeExternal {
                    result = SeatbeltResult(server: server, message: "Using the existing local tunnel.")
                } else {
                    result = SeatbeltResult(server: server, message: "SSH tunnel connected.")
                }
            } catch {
                result = SeatbeltResult(server: server, message: error.localizedDescription, isError: true)
            }
        }
    }

    private func quickSetup(_ server: SeatbeltServer) {
        let pw = inlinePassword.isEmpty ? model.tunnels.password(for: server.id) : inlinePassword
        let pp = model.tunnels.passphrase(for: server.id)
        let env = model.loginEnvironment
        if let pw, !pw.isEmpty { model.tunnels.setPassword(pw, for: server.id) }
        activity = "Setting up TinyProxy…"
        result = nil
        Task {
            defer { activity = nil }
            do {
                let remote = try await Task.detached(priority: .userInitiated) {
                    try TinyProxySetup.runSetup(server: server, password: pw, passphrase: pp, environment: env)
                }.value
                var updated = server
                updated.remotePort = remote.remotePort
                activity = "Opening SSH tunnel…"
                try await model.tunnels.ensureTunnel(for: updated, passwordOverride: pw, passphraseOverride: pp)
                inlinePassword = ""
                activity = "Verifying exit IP…"
                let localPort = updated.trimmedLocalPort
                let detectedIP = try await Task.detached(priority: .userInitiated) {
                    try SeatbeltProfile.detectExitIP(port: localPort)
                }.value
                updated.exitIP = detectedIP
                updated.tinyProxyConfigured = true
                model.state.settings.network.upsertServer(updated)
                draft.upsertServer(updated)
                result = .setup(remote, server: updated, log: remote.log)
            } catch {
                result = SeatbeltResult(server: server, message: error.localizedDescription, isError: true)
            }
        }
    }
}

struct AgentNetworkButton: View {
    @Environment(AppModel.self) private var model
    let agent: any CodingAgent

    var body: some View {
        let network = model.state.settings.network
        Button { model.openNetworkSettings(for: agent.agentID) } label: {
            if let server = network.server(for: agent.agentID, base: agent.baseAgentID),
               !server.trimmedExitIP.isEmpty {
                Label("Seatbelt · \(server.displayName)", systemImage: "lock.shield")
            } else if let profile = try? network.profile(for: agent.agentID, base: agent.baseAgentID) {
                Label("Seatbelt · \(profile.exitIP)", systemImage: "lock.shield")
            } else {
                let direct = network.mode(for: agent.agentID, base: agent.baseAgentID) == .direct
                Label(direct ? "Direct access" : "Configure network…", systemImage: "network")
            }
        }
        .help("Configure network access for \(agent.displayName)")
    }
}
