import AppKit
import ArtelCore
import SwiftUI

struct SeatbeltServerSheetRequest: Identifiable {
    enum Mode {
        case manage(selectedID: UUID?)
        case create(prefillHost: String?, prefillLocalPort: String?)
    }

    let id = UUID()
    let mode: Mode
}

struct SeatbeltServerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss

    let request: SeatbeltServerSheetRequest
    let onSavedServersChanged: ([SeatbeltServer], UUID?) -> Void

    @State private var servers: [SeatbeltServer] = []
    @State private var selectedID: UUID?
    @State private var draft = SeatbeltServer()
    @State private var isNewDraft = false
    @State private var discoveredKeys: [SSHKeyPair] = []
    @State private var customKeyEncrypted = false
    @State private var loadingKeys = false
    @State private var password = ""
    @State private var passphrase = ""
    @State private var activity: String?
    @State private var result: SeatbeltResult?
    @State private var confirmingDelete = false
    @State private var activeTask: Task<Void, Never>?

    private var busy: Bool { activity != nil }

    private enum KeyOption: Equatable {
        case pair(String)
        case custom(String)
        case none
    }

    private var currentKeySelection: KeyOption {
        guard let path = draft.privateKeyPath, !path.isEmpty else { return .none }
        if discoveredKeys.contains(where: { $0.privateKeyPath == path }) {
            return .pair(path)
        }
        return .custom(path)
    }

    private var selectedKeyPair: SSHKeyPair? {
        guard let path = draft.privateKeyPath else { return nil }
        return discoveredKeys.first { $0.privateKeyPath == path }
    }

    private var selectedKeyEncrypted: Bool {
        if let pair = selectedKeyPair { return pair.isEncrypted }
        return customKeyEncrypted
    }

    private var keyPickerOptions: [WindowPicker<KeyOption>.Option] {
        var opts: [WindowPicker<KeyOption>.Option] = discoveredKeys.map { pair in
            WindowPicker.Option(value: .pair(pair.privateKeyPath), title: pair.publicKeyName)
        }
        if case .custom(let customPath) = currentKeySelection, let name = draft.publicKeyDisplayName {
            opts.append(WindowPicker.Option(value: .custom(customPath), title: name))
        }
        return opts
    }

    private var validationError: String? {
        do {
            try draft.validateConnection(checkKeyExists: false)
            if let port = draft.localPortNumber,
               servers.contains(where: { $0.id != draft.id && $0.localPortNumber == port }) {
                throw SeatbeltServerError.duplicateLocalPort(String(port))
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var canRunSSHAction: Bool {
        guard !busy, validationError == nil else { return false }
        if draft.authMethod == .password {
            return !effectivePassword.isEmpty
        }
        return true
    }

    private var effectivePassword: String {
        if !password.isEmpty { return password }
        return model.tunnels.password(for: draft.id) ?? ""
    }

    private var effectivePassphrase: String? {
        if !passphrase.isEmpty { return passphrase }
        return model.tunnels.passphrase(for: draft.id)
    }

    private var hasUnsavedChanges: Bool {
        if isNewDraft { return true }
        guard let existing = servers.first(where: { $0.id == draft.id }) else { return false }
        var normalized = draft
        normalized.normalize()
        return normalized != existing
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("SSH Servers")
                .font(WindowMetrics.heading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, WindowMetrics.sheetInset)
                .padding(.vertical, 14)
            Divider()

            HStack(spacing: 0) {
                sidebar
                Divider()
                detailPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            footer
        }
        .frame(width: 660, height: 568)
        .onAppear { initializeState() }
        .onDisappear { activeTask?.cancel() }
        .onChange(of: draft) { _, updated in
            if result?.server != updated { result = nil }
        }
        .onChange(of: password) { result = nil }
        .onChange(of: passphrase) { result = nil }
        .task { await loadSSHKeys() }
        .task(id: draft.privateKeyPath) { await updateCustomKeyEncrypted() }
        .confirmationDialog("Delete Server “\(draft.displayName)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteCurrentServer() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Agents or defaults using this server will require selecting another Seatbelt server.")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if servers.isEmpty && !isNewDraft {
                        Text("No saved servers")
                            .font(.callout).foregroundStyle(.secondary)
                            .padding(10)
                    }
                    ForEach(servers) { server in
                        serverRow(server, selected: selectedID == server.id && !isNewDraft)
                    }
                    if isNewDraft {
                        serverRow(draft, selected: true, unsaved: true)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 4) {
                Button { beginNewServer() } label: {
                    Label("Add Server", systemImage: "plus")
                }
                .disabled(busy)
                .help("Add new SSH server")
                Button { confirmingDelete = true } label: {
                    Label("Delete Server", systemImage: "minus")
                }
                .disabled(busy || selectedID == nil || isNewDraft)
                .help("Delete selected server")
                Spacer()
            }
            .buttonStyle(IconButtonStyle())
            .padding(6)
        }
        .frame(width: 184)
        .background(ArtelTheme.surface)
    }

    private func serverRow(_ server: SeatbeltServer, selected: Bool, unsaved: Bool = false) -> some View {
        let status = model.tunnels.status(for: server.id)
        let dotColor: Color = {
            if unsaved { return ArtelTheme.accent }
            if status.isActive { return ArtelTheme.emerald }
            if !server.trimmedExitIP.isEmpty { return ArtelTheme.sky }
            return ArtelTheme.amber
        }()
        return Button {
            guard !busy, !selected else { return }
            selectServer(server)
        } label: {
            SidebarRow(selected: selected) { _ in
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.displayName)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text(unsaved ? "Unsaved" : server.trimmedName.isEmpty ? "Local port \(server.trimmedLocalPort)" : server.connectionSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .help(unsaved ? "Unsaved server" : server.connectionSummary)
        .disabled(busy)
    }

    @ViewBuilder
    private var detailPane: some View {
        if selectedID == nil && !isNewDraft {
            WindowEmptyState(title: "No server selected", symbol: "server.rack") {
                Button("Add Server") { beginNewServer() }
                    .buttonStyle(WindowButtonStyle(prominent: true))
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    connectionFields
                    Divider()
                    authFields
                    Divider()
                    proxyFields
                    Divider()
                    actionsSection
                }
                .padding(WindowMetrics.sheetInset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .disabled(busy)
        }
    }

    private var connectionFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                fieldLabel("Name")
                TextField("Name", text: $draft.name, prompt: Text("Optional")).labelsHidden()
                    .help("Defaults to username@host")
            }
            GridRow {
                fieldLabel("Host")
                HStack(spacing: 12) {
                    TextField("Host", text: $draft.host, prompt: Text("Hostname or IP address")).labelsHidden()
                    Text("Port").font(.callout).foregroundStyle(ArtelTheme.workspaceSecondary)
                    TextField("SSH port", text: $draft.sshPort, prompt: Text("22"))
                        .labelsHidden()
                        .frame(width: 76)
                }
            }
            GridRow {
                fieldLabel("Username")
                TextField("Username", text: $draft.username, prompt: Text("root")).labelsHidden()
            }
        }
    }

    private var authFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                fieldLabel("Authentication")
                WindowSegments(selection: $draft.authMethod, options: [
                    (.sshKey, "SSH Key"),
                    (.password, "Password"),
                ])
            }
            if draft.authMethod == .sshKey {
                GridRow {
                    fieldLabel("Key file")
                    HStack(spacing: 8) {
                        WindowPicker(title: "SSH key", selection: Binding(
                            get: { currentKeySelection },
                            set: { option in
                                switch option {
                                case .pair(let path), .custom(let path):
                                    draft.privateKeyPath = path
                                case .none:
                                    draft.privateKeyPath = nil
                                }
                            }
                        ), options: keyPickerOptions, singleLineRowLimit: 10,
                           fallback: loadingKeys ? "Scanning…" : discoveredKeys.isEmpty ? "No keys found" : "Choose SSH key")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Browse…") { browseSSHKey() }
                        Button { Task { await loadSSHKeys() } } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Rescan ~/.ssh for key pairs")
                        .accessibilityLabel("Rescan SSH keys")
                        .disabled(loadingKeys)
                    }
                }
                if selectedKeyEncrypted {
                    GridRow {
                        fieldLabel("Passphrase")
                        SecureField("Optional with ssh-agent", text: $passphrase)
                            .help("Used only for this session if ssh-agent has not unlocked the key.")
                    }
                }
            } else {
                GridRow {
                    fieldLabel("Password")
                    SecureField("Session only", text: $password)
                        .help("Never saved. Also used for sudo during setup if required.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var proxyFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                fieldLabel("Local port")
                HStack(spacing: 12) {
                    TextField("Local proxy port", text: $draft.localPort, prompt: Text("18765"))
                        .labelsHidden()
                        .frame(width: 76)
                    Spacer(minLength: 0)
                    Text("TinyProxy port").font(.callout).foregroundStyle(ArtelTheme.workspaceSecondary)
                    TextField("Remote TinyProxy port", text: $draft.remotePort, prompt: Text("8888"))
                        .labelsHidden()
                        .frame(width: 76)
                }
            }
            GridRow {
                fieldLabel("Exit IPv4")
                if draft.trimmedExitIP.isEmpty {
                    Text("Unverified").foregroundStyle(.secondary)
                } else {
                    Text(draft.trimmedExitIP)
                        .monospacedDigit()
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var actionsSection: some View {
        let configured = draft.tinyProxyConfigured && !draft.trimmedExitIP.isEmpty
        return HStack(spacing: 10) {
            Button("Test Connection") { runConnectionTest() }
            Button(configured ? "Re-check TinyProxy" : "Set Up TinyProxy") { runOneClickSetup() }
                .buttonStyle(WindowButtonStyle(prominent: !configured))
                .help("Install or start TinyProxy if needed, open the SSH tunnel and verify the exit IP.")
        }
        .disabled(!canRunSSHAction)
    }

    private var footer: some View {
        let hasSelection = selectedID != nil || isNewDraft
        let error = hasSelection ? validationError : nil
        return HStack(spacing: 10) {
            SeatbeltFeedback(activity: activity, result: result, validationError: error)
            Spacer(minLength: 0)
            Button("Close") {
                activeTask?.cancel()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .fixedSize()
            if hasSelection {
                Button(hasUnsavedChanges ? "Save" : "Use Selected") {
                    saveCurrentAndClose()
                }
                .buttonStyle(WindowButtonStyle(prominent: true))
                .fixedSize()
                .disabled(busy || error != nil)
            }
        }
        .padding(.horizontal, WindowMetrics.sheetInset)
        .padding(.vertical, 12)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(WindowMetrics.label)
            .foregroundStyle(ArtelTheme.workspaceSecondary)
            .frame(width: 96, alignment: .leading)
    }

    private func initializeState() {
        servers = model.state.settings.network.servers
        switch request.mode {
        case .manage(let initialID):
            if let initialID, let found = servers.first(where: { $0.id == initialID }) {
                selectServer(found)
            } else if let first = servers.first {
                selectServer(first)
            } else {
                beginNewServer()
            }
        case .create(let prefillHost, let prefillLocalPort):
            beginNewServer(prefillHost: prefillHost, prefillLocalPort: prefillLocalPort)
        }
    }

    private func selectServer(_ server: SeatbeltServer) {
        selectedID = server.id
        draft = server
        isNewDraft = false
        password = model.tunnels.password(for: server.id) ?? ""
        passphrase = model.tunnels.passphrase(for: server.id) ?? ""
        result = nil
    }

    private func beginNewServer(prefillHost: String? = nil, prefillLocalPort: String? = nil) {
        var network = model.state.settings.network
        network.servers = servers
        let port = prefillLocalPort.flatMap { SeatbeltServer.parsePort($0).map(String.init) }
            ?? network.nextAvailableLocalPort()
        let fresh = SeatbeltServer(
            host: prefillHost ?? "",
            sshPort: "22",
            username: "root",
            authMethod: .sshKey,
            privateKeyPath: discoveredKeys.first?.privateKeyPath,
            localPort: port,
            remotePort: "8888",
            exitIP: "",
            tinyProxyConfigured: false
        )
        draft = fresh
        selectedID = fresh.id
        isNewDraft = true
        password = ""
        passphrase = ""
        result = nil
    }

    private func updateCustomKeyEncrypted() async {
        guard selectedKeyPair == nil, let path = draft.expandedPrivateKeyPath else {
            customKeyEncrypted = false
            return
        }
        let encrypted = await Task.detached(priority: .utility) {
            SSHKeyDiscovery.isPrivateKeyEncrypted(at: URL(fileURLWithPath: path))
        }.value
        guard !Task.isCancelled, draft.expandedPrivateKeyPath == path else { return }
        customKeyEncrypted = encrypted
    }

    private func loadSSHKeys() async {
        loadingKeys = true
        let found = await Task.detached(priority: .userInitiated) {
            SSHKeyDiscovery.discover()
        }.value
        loadingKeys = false
        discoveredKeys = found
        if draft.authMethod == .sshKey, draft.privateKeyPath == nil, let first = found.first {
            draft.privateKeyPath = first.privateKeyPath
        }
    }

    private func browseSSHKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = SSHKeyDiscovery.defaultDirectory
        panel.prompt = "Select Key"
        panel.message = "Choose an SSH private key (or its .pub companion file)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            draft.privateKeyPath = try SSHKeyDiscovery.resolveSelectedKeyPath(from: url)
            result = nil
        } catch {
            result = SeatbeltResult(server: draft, message: error.localizedDescription, isError: true)
        }
    }

    private func persistDraft(selectAfter: Bool = false) -> SeatbeltServer {
        var normalized = draft
        normalized.normalize()
        if let index = servers.firstIndex(where: { $0.id == normalized.id }) {
            servers[index] = normalized
        } else {
            servers.append(normalized)
        }
        draft = normalized
        selectedID = normalized.id
        isNewDraft = false
        if normalized.authMethod == .password {
            model.tunnels.setPassword(effectivePassword, for: normalized.id)
        } else {
            model.tunnels.setPassword(nil, for: normalized.id)
            model.tunnels.setPassphrase(effectivePassphrase, for: normalized.id)
        }
        model.state.settings.network.upsertServer(normalized)
        onSavedServersChanged(model.state.settings.network.servers, selectAfter ? normalized.id : nil)
        return normalized
    }

    private func saveCurrentAndClose() {
        guard validationError == nil else { return }
        let saved = persistDraft(selectAfter: true)
        let network = model.state.settings.network
        Task { await model.tunnels.sync(network: network) }
        onSavedServersChanged(network.servers, saved.id)
        dismiss()
    }

    private func deleteCurrentServer() {
        guard let id = selectedID else { return }
        servers.removeAll { $0.id == id }
        model.state.settings.network.removeServer(id: id)
        model.tunnels.clearCredentials(for: id)
        Task { await model.tunnels.disconnect(serverID: id) }
        onSavedServersChanged(model.state.settings.network.servers, nil)
        if let first = servers.first {
            selectServer(first)
        } else {
            selectedID = nil
            isNewDraft = false
            draft = SeatbeltServer()
            result = nil
        }
    }

    private func runConnectionTest() {
        guard canRunSSHAction else { return }
        var candidate = draft
        candidate.normalize()
        let pw = candidate.authMethod == .password ? effectivePassword : nil
        let pp = candidate.authMethod == .sshKey ? effectivePassphrase : nil
        let env = model.loginEnvironment
        if let pw, !pw.isEmpty { model.tunnels.setPassword(pw, for: candidate.id) }
        if let pp, !pp.isEmpty { model.tunnels.setPassphrase(pp, for: candidate.id) }

        activity = "Testing SSH connection…"
        result = nil

        activeTask?.cancel()
        activeTask = Task {
            let response = await Task.detached(priority: .userInitiated) {
                try TinyProxySetup.testConnection(server: candidate, password: pw, passphrase: pp, environment: env)
            }.result
            guard !Task.isCancelled else { return }
            activity = nil
            switch response {
            case .success(let report):
                if case .running(let activePort, _) = report.tinyProxy, activePort != candidate.trimmedRemotePort {
                    draft.remotePort = activePort
                }
                result = SeatbeltResult(server: draft, message: report.summary)
            case .failure(let error):
                result = SeatbeltResult(server: draft, message: error.localizedDescription, isError: true)
            }
        }
    }

    private func runOneClickSetup() {
        guard canRunSSHAction else { return }
        var candidate = draft
        candidate.normalize()
        let pw = candidate.authMethod == .password ? effectivePassword : nil
        let pp = candidate.authMethod == .sshKey ? effectivePassphrase : nil
        let env = model.loginEnvironment
        if let pw, !pw.isEmpty { model.tunnels.setPassword(pw, for: candidate.id) }
        if let pp, !pp.isEmpty { model.tunnels.setPassphrase(pp, for: candidate.id) }

        activity = "Setting up TinyProxy…"
        result = nil

        activeTask?.cancel()
        activeTask = Task {
            defer { activity = nil }
            var setupLog = ["Connecting to \(candidate.connectionSummary)…"]
            do {
                let remoteResult = try await Task.detached(priority: .userInitiated) {
                    try TinyProxySetup.runSetup(server: candidate, password: pw, passphrase: pp, environment: env)
                }.value
                try Task.checkCancellation()

                setupLog.append(contentsOf: remoteResult.log)
                candidate.remotePort = remoteResult.remotePort
                draft.remotePort = remoteResult.remotePort

                activity = "Opening SSH tunnel…"
                setupLog.append("Checking local SSH tunnel on 127.0.0.1:\(candidate.trimmedLocalPort)…")
                try await model.tunnels.ensureTunnel(for: candidate, passwordOverride: pw, passphraseOverride: pp)
                try Task.checkCancellation()

                let tunnelStatus = model.tunnels.status(for: candidate.id)
                if tunnelStatus == .activeExternal {
                    setupLog.append("Using existing local SSH tunnel on 127.0.0.1:\(candidate.trimmedLocalPort).")
                } else {
                    setupLog.append("SSH tunnel active: 127.0.0.1:\(candidate.trimmedLocalPort) → 127.0.0.1:\(candidate.trimmedRemotePort).")
                }

                activity = "Verifying exit IP…"
                let localPort = candidate.trimmedLocalPort
                let detectedIP = try await Task.detached(priority: .userInitiated) {
                    try SeatbeltProfile.detectExitIP(port: localPort)
                }.value
                try Task.checkCancellation()

                setupLog.append("Verified exit IPv4 via api.ipify.org: \(detectedIP).")
                draft.exitIP = detectedIP
                draft.tinyProxyConfigured = true
                let saved = persistDraft(selectAfter: false)
                result = .setup(remoteResult, server: saved, log: setupLog)
            } catch is CancellationError {
                return
            } catch {
                result = SeatbeltResult(server: draft, message: error.localizedDescription, isError: true, details: setupLog)
            }
        }
    }
}
