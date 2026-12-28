import ArtelCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AgentIconView: View {
    let icon: String
    var size: CGFloat = 14

    var body: some View {
        if NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil {
            Image(systemName: icon)
                .font(.system(size: size))
                .frame(width: size + 2, height: size + 2)
        } else {
            Text(String(icon.prefix(2)))
                .font(.system(size: size))
                .frame(width: size + 2, height: size + 2)
        }
    }
}

struct AgentsPanel: View {
    @Environment(AppModel.self) private var model
    let searchFocused: FocusState<Bool>.Binding
    @State private var search = ""

    private func matches(_ query: String, _ text: String...) -> Bool {
        query.isEmpty || text.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let builtIns = model.installedBuiltIns.filter { matches(query, $0.displayName, $0.agentID, $0.executableName) }
        let agents = Dictionary(grouping: model.customAgents.filter {
            matches(query, $0.displayName, $0.id, $0.config.description ?? "", $0.executableName)
        }, by: \.scope)
        let globalAgents = agents[.global] ?? []
        SidebarContent {
            actionsBar
            SidebarSearchField(placeholder: "Filter Agents", text: $search, focus: searchFocused)
        } rows: {
            Button { model.selectedAgentID = nil } label: {
                SidebarRow(selected: model.selectedAgentID == nil) { _ in
                    Image(systemName: "point.3.connected.trianglepath.dotted").frame(width: 18)
                    Text("Agent Board")
                    Spacer(minLength: 4)
                    if !model.attentionSessionIDs.isEmpty {
                        Text("\(model.attentionSessionIDs.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ArtelTheme.crimson)
                            .accessibilityLabel("Sessions needing attention, \(model.attentionSessionIDs.count)")
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.selectedAgentID == nil ? .isSelected : [])

            if !builtIns.isEmpty {
                SidebarSectionHeader(title: "Built-in", count: builtIns.count)
                ForEach(builtIns, id: \.agentID) { builtIn in
                    builtInRow(builtIn)
                }
            }

            SidebarSectionHeader(title: "Global Custom", count: globalAgents.count)
            if globalAgents.isEmpty {
                Text(query.isEmpty ? "No global custom agents yet" : "No matches")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            } else {
                ForEach(globalAgents, id: \.fileURL) { agent in
                    customRow(agent)
                }
            }

            ForEach(model.state.projects) { project in
                if let items = agents[.project(project.id)] {
                    SidebarSectionHeader(title: project.name, count: items.count, project: project)
                    ForEach(items, id: \.fileURL) { agent in
                        customRow(agent)
                    }
                }
            }

            if !model.customAgentErrors.isEmpty {
                SidebarSectionHeader(title: "Invalid Files", count: model.customAgentErrors.count)
                ForEach(model.customAgentErrors) { err in
                    errorRow(err)
                }
            }
        }
    }

    private var actionsBar: some View {
        SidebarActions {
            Menu {
                Section("Global (~/.artel / App Support)") {
                    ForEach(CustomAgentTemplates.all) { template in
                        Button(template.title) {
                            model.createCustomAgent(from: template.config, scope: .global)
                        }
                    }
                    Divider()
                    Button("Import .toml…") { importToml(scope: .global) }
                }
                if let project = model.currentProject ?? model.state.projects.first {
                    Divider()
                    Section("Project: \(project.name)") {
                        ForEach(CustomAgentTemplates.all) { template in
                            Button(template.title) {
                                model.createCustomAgent(from: template.config, scope: .project(project.id))
                            }
                        }
                        Divider()
                        Button("Import .toml…") { importToml(scope: .project(project.id)) }
                    }
                }
            } label: {
                SidebarNewLabel(title: "New Agent")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .help("Create a custom agent .toml file from a template or import one")
        } actions: {
            Button { model.reloadCustomAgents() } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .help("Reload custom agents from disk")
        }
    }

    private func builtInRow(_ agent: any CodingAgent) -> some View {
        let key = AppModel.builtInSelectionKey(agent.agentID)
        let selected = model.selectedAgentID == key
        let enabled = model.state.settings.isAgentEnabled(agent.agentID)
        return SidebarRow(selected: selected) { _ in
            Circle()
                .fill(enabled ? ArtelTheme.emerald : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(agent.displayName).lineLimit(1)
                    .foregroundStyle(enabled ? Color.primary : Color.secondary)
                Text(agent.executableName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            Spacer(minLength: 4)
            if !enabled {
                Text("off").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onTapGesture { model.selectedAgentID = key }
    }

    private func customRow(_ agent: CustomAgent) -> some View {
        let key = AppModel.customSelectionKey(agent.fileURL)
        let selected = model.selectedAgentID == key
        let installed = model.customAgentPath(for: agent) != nil
        let subtitle: String = {
            if let base = agent.baseAgentID {
                let modelTag = agent.config.defaultModel.map { " · \($0)" } ?? ""
                return "\(CodingAgents.agent(forID: base).displayName)\(modelTag)"
            }
            return agent.executableName
        }()
        return SidebarRow(selected: selected) { _ in
            AgentIconView(icon: agent.config.icon ?? "cpu", size: 13)
                .frame(width: 18)
                .foregroundStyle(agent.config.enabled ? Color.primary : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(agent.displayName).lineLimit(1)
                        .foregroundStyle(agent.config.enabled ? Color.primary : Color.secondary)
                    if !installed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(ArtelTheme.amber)
                            .help("Executable '\(agent.executableName)' was not found")
                    } else if model.needsTrustConfirmation(agent) {
                        Image(systemName: "lock.shield")
                            .font(.caption2)
                            .foregroundStyle(ArtelTheme.amber)
                            .help("Project agent requires trust confirmation before launch")
                    }
                }
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 6)
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { agent.config.enabled },
                set: { model.setCustomAgentEnabled(agent, $0) }
            ))
            .toggleStyle(WindowCheckboxStyle())
            .controlSize(.mini)
            .labelsHidden()
            .accessibilityLabel("Enable \(agent.displayName)")
            .help(agent.config.enabled ? "Disable agent" : "Enable agent")
        }
        .onTapGesture { model.selectedAgentID = key }
        .contextMenu {
            Button("Start Session…") {
                model.newSessionRequest = NewSessionRequest(
                    projectID: agent.scope.projectID ?? model.currentProject?.id,
                    agentID: agent.id
                )
            }
            .disabled(!installed || !agent.config.enabled)
            Button("Duplicate") { model.duplicateCustomAgent(agent) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([agent.fileURL]) }
            Divider()
            Button("Delete", role: .destructive) { model.deleteCustomAgent(agent) }
        }
    }

    private func errorRow(_ err: CustomAgentFileError) -> some View {
        let key = AppModel.errorSelectionKey(err.fileURL)
        let selected = model.selectedAgentID == key
        return SidebarRow(selected: selected) { _ in
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ArtelTheme.amber).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(err.fileURL.lastPathComponent).lineLimit(1)
                Text(err.message).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 6)
            Spacer(minLength: 0)
        }
        .onTapGesture { model.selectedAgentID = key }
    }

    private func importToml(scope: CustomAgentScope) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toml")].compactMap { $0 } + [.plainText]
        panel.prompt = "Import"
        panel.message = "Choose a custom agent .toml file"
        if panel.runModal() == .OK, let url = panel.url {
            model.importCustomAgent(from: url, scope: scope)
        }
    }
}

struct AgentsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.selectedAgentID == nil {
                AgentBoardView()
            } else if let custom = model.customAgent(forSelection: model.selectedAgentID) {
                CustomAgentDetailView(agent: custom).id(custom.fileURL.path)
            } else if let err = model.customAgentError(forSelection: model.selectedAgentID) {
                InvalidAgentFileView(error: err).id(err.fileURL.path)
            } else if let builtIn = model.builtInAgent(forSelection: model.selectedAgentID) {
                BuiltInAgentDetailView(agent: builtIn).id(builtIn.agentID)
            } else {
                WindowEmptyState(title: "Select an Agent", symbol: "cpu",
                                 detail: "Configure built-in CLIs or create custom .toml agent profiles and standalone CLI agents.") {
                    Button("New Claude Profile") {
                        model.createCustomAgent(from: CustomAgentTemplates.codeReviewer, scope: .global)
                    }
                    Button("Open Agents Folder") {
                        try? AppPaths.ensureDirectories()
                        NSWorkspace.shared.open(AppPaths.agentsDir)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BuiltInAgentDetailView: View {
    @Environment(AppModel.self) private var model
    let agent: any CodingAgent

    private var path: String? { model.builtInPath(for: agent.agentID) }
    private var version: String? {
        switch agent.agentID {
        case ClaudeCodeAgent.id: return model.claudeVersion
        case KimiCodeAgent.id: return model.kimiVersion
        case CodexAgent.id: return model.codexVersion
        case AntigravityAgent.id: return model.agyVersion
        case GeminiAgent.id: return model.geminiVersion
        default: return nil
        }
    }

    var body: some View {
        let enabled = model.state.settings.isAgentEnabled(agent.agentID)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "cpu").foregroundStyle(ArtelTheme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.displayName).font(.headline).lineLimit(1).help(agent.displayName)
                    Text("Built-in coding agent · \(agent.executableName)")
                        .font(WindowMetrics.metadata).foregroundStyle(ArtelTheme.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                HStack(spacing: WindowMetrics.controlSpacing) {
                    Button("Create Custom Profile") {
                        let template = CustomAgentConfig(
                            id: "\(agent.agentID)-profile",
                            name: "\(agent.displayName) Profile",
                            description: "Custom profile extending \(agent.displayName).",
                            icon: "sparkles",
                            enabled: true,
                            extends: agent.agentID,
                            defaultPermissionMode: agent.permissionModes.first,
                            systemPrompt: ""
                        )
                        model.createCustomAgent(from: template, scope: .global)
                    }
                    .buttonStyle(WindowButtonStyle())
                    Button("Start Session…") {
                        model.newSessionRequest = NewSessionRequest(projectID: model.currentProject?.id, agentID: agent.agentID)
                    }
                    .buttonStyle(WindowButtonStyle(prominent: true))
                    .disabled(!enabled || path == nil || model.state.projects.isEmpty)
                }
                .fixedSize()
            }
            .windowToolbar()
            Divider()
            Form {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Image(systemName: path == nil ? "xmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(path == nil ? ArtelTheme.crimson : ArtelTheme.emerald)
                        Text(path ?? "not found").font(.callout.monospaced()).textSelection(.enabled)
                            .lineLimit(1).truncationMode(.middle).help(path ?? "not found")
                    }
                }
                if let version, !version.isEmpty {
                    LabeledContent("Version") {
                        Text(version).font(.body.monospaced()).textSelection(.enabled)
                    }
                }
                Toggle("Enabled", isOn: Binding(
                    get: { enabled },
                    set: { model.state.settings.setAgentEnabled(agent.agentID, $0) }
                ))
                .disabled(enabled && model.enabledAgents.count == 1)

                WindowPicker(title: "Default Model", selection: Binding(
                    get: { model.state.settings.defaultModels[agent.agentID] },
                    set: { model.state.settings.defaultModels[agent.agentID] = $0 }
                ), options: agent.models.map { .init(value: $0.id, title: $0.title) }, showsLabel: true)
                .disabled(!enabled)

                LabeledContent("Network") { AgentNetworkButton(agent: agent) }
                LabeledContent("Prompt Delivery") {
                    Text(agent.promptDelivery == .paste ? "Paste into terminal" : "CLI argument")
                }
                LabeledContent("Hooks") {
                    Text(agent.supportsHooks ? "Enabled (artel-hook)" : "None")
                }
                if !agent.supportsHooks {
                    Text("If the tmux process ends, relaunching starts a new conversation.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Permission Modes") {
                    Text(agent.permissionModes.joined(separator: ", "))
                        .font(.caption.monospaced())
                }
            }
            .windowForm()
            .padding(WindowMetrics.sectionSpacing)
        }
    }
}

private struct EnvEntry: Identifiable, Equatable {
    let id = UUID()
    var key: String
    var value: String
}

private struct CustomAgentDetailView: View {
    enum EditorMode: String, CaseIterable, Identifiable {
        case form, toml
        var id: String { rawValue }
        var title: String { self == .form ? "Form" : "TOML" }
    }

    @Environment(AppModel.self) private var model
    let agent: CustomAgent

    @State private var mode: EditorMode = .form
    @State private var draft: CustomAgentConfig
    @State private var isStandalone: Bool
    @State private var modelsText: String
    @State private var permissionModesText: String
    @State private var argsText: String
    @State private var resumeArgsText: String
    @State private var extraArgsText: String
    @State private var envEntries: [EnvEntry]

    @State private var rawToml: String
    @State private var tomlDirty = false
    @State private var formDirty = false
    @State private var saveError: String?
    @State private var testResult: CustomAgentTestResult?
    @State private var isTesting = false
    @State private var confirmDelete = false
    @State private var diskLoadGeneration = 0

    private struct EditorEvaluation {
        let previewConfig: CustomAgentConfig
        let formValidationIssues: [String]
        let tomlValidationError: String?
    }

    init(agent: CustomAgent) {
        self.agent = agent
        _draft = State(initialValue: agent.config)
        _isStandalone = State(initialValue: agent.config.extends == nil)
        _modelsText = State(initialValue: agent.config.models.joined(separator: ", "))
        _permissionModesText = State(initialValue: agent.config.permissionModes.joined(separator: ", "))
        _argsText = State(initialValue: agent.config.args.joined(separator: "\n"))
        _resumeArgsText = State(initialValue: agent.config.resumeArgs.joined(separator: "\n"))
        _extraArgsText = State(initialValue: agent.config.extraArgs.joined(separator: "\n"))
        _envEntries = State(initialValue: agent.config.env.keys.sorted().map { EnvEntry(key: $0, value: agent.config.env[$0] ?? "") })
        _rawToml = State(initialValue: agent.config.toToml())
    }

    private var scopeLabel: String {
        switch agent.scope {
        case .global: return "Global"
        case .project(let id): return model.project(id)?.name ?? "Project"
        }
    }

    private func evaluateEditor() -> EditorEvaluation {
        switch mode {
        case .form:
            let config = buildConfigFromForm()
            return EditorEvaluation(
                previewConfig: config,
                formValidationIssues: config.validate(),
                tomlValidationError: nil
            )
        case .toml:
            let fallback = agent.fileURL.deletingPathExtension().lastPathComponent
            do {
                let parsed = try CustomAgentConfig.parse(toml: rawToml, fallbackID: fallback)
                return EditorEvaluation(
                    previewConfig: parsed,
                    formValidationIssues: [],
                    tomlValidationError: nil
                )
            } catch {
                return EditorEvaluation(
                    previewConfig: agent.config,
                    formValidationIssues: [],
                    tomlValidationError: error.localizedDescription
                )
            }
        }
    }

    private var isDirty: Bool { mode == .toml ? tomlDirty : formDirty }

    var body: some View {
        let evaluation = evaluateEditor()
        VStack(spacing: 0) {
            header
            Divider()
            if let saveError {
                banner(saveError, color: ArtelTheme.crimson)
            } else if mode == .toml, let err = evaluation.tomlValidationError {
                banner(err, color: ArtelTheme.amber)
            } else if mode == .form, !evaluation.formValidationIssues.isEmpty {
                banner(evaluation.formValidationIssues.joined(separator: "; "), color: ArtelTheme.amber)
            }
            if mode == .form {
                formEditor(validationIssues: evaluation.formValidationIssues)
            } else {
                tomlEditor(validationError: evaluation.tomlValidationError)
            }
            Divider()
            previewBar(previewConfig: evaluation.previewConfig)
        }
        .task(id: agent.fileURL) {
            await loadRawTomlAsync(from: agent.fileURL)
        }
        .onChange(of: agent) { _, updated in
            if !formDirty && !tomlDirty {
                loadFromDisk(updated)
            }
        }
        .confirmationDialog("Delete agent “\(agent.displayName)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.deleteCustomAgent(agent) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The file \(agent.fileURL.lastPathComponent) will be removed. Existing sessions and tasks referencing '\(agent.id)' will show it as missing.")
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                identity.frame(idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                headerActions.fixedSize()
            }
            VStack(alignment: .leading, spacing: WindowMetrics.controlSpacing) {
                identity
                headerActions
            }
            .padding(.vertical, WindowMetrics.controlSpacing)
        }
        .windowToolbar()
    }

    private var identity: some View {
        HStack(spacing: 10) {
            AgentIconView(icon: draft.icon ?? "cpu", size: 18)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agent.displayName).font(.headline).lineLimit(1).help(agent.displayName)
                    if isDirty { UnsavedDot() }
                    Text(scopeLabel)
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(scopeLabel)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(ArtelTheme.selection)
                }
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([agent.fileURL])
                } label: {
                    Text((agent.fileURL.path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("Show .toml file in Finder")
            }
        }
    }

    private var headerActions: some View {
        HStack(spacing: WindowMetrics.controlSpacing) {
            WindowSegments(selection: $mode, options: EditorMode.allCases.map { ($0, $0.title) }, inline: true)
            .onChange(of: mode) { old, next in
                if old == .form && next == .toml && formDirty {
                    rawToml = buildConfigFromForm().toToml()
                    tomlDirty = true
                } else if old == .toml && next == .form && tomlDirty,
                          let parsed = try? CustomAgentConfig.parse(toml: rawToml, fallbackID: agent.id) {
                    applyConfigToForm(parsed)
                    formDirty = true
                }
            }
            Spacer(minLength: 0)
            Toggle("Enabled", isOn: Binding(
                get: { agent.config.enabled },
                set: { model.setCustomAgentEnabled(agent, $0) }
            ))
            .toggleStyle(WindowCheckboxStyle())
            .controlSize(.small)
            .fixedSize()
            Button("Start Session…") {
                model.newSessionRequest = NewSessionRequest(
                    projectID: agent.scope.projectID ?? model.currentProject?.id,
                    agentID: agent.id
                )
            }
            .buttonStyle(WindowButtonStyle(prominent: true))
            .fixedSize()
            .disabled(!agent.config.enabled || model.customAgentPath(for: agent) == nil || model.state.projects.isEmpty)
            Menu {
                Button("Duplicate") { model.duplicateCustomAgent(agent) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([agent.fileURL]) }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = true }
            } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IconButtonStyle())
            .fixedSize()
            .help("More actions")
        }
    }

    private func banner(_ message: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
            Text(message).font(.caption).lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(color.opacity(0.12))
    }

    private func formEditor(validationIssues: [String]) -> some View {
        VStack(alignment: .leading, spacing: WindowMetrics.controlSpacing) {
            Form {
                Section("Identity") {
                    WindowField("Name", text: binding(\.name))
                    WindowField("ID", text: binding(\.id))
                        .font(.body.monospaced())
                    WindowField("Description", text: optionalBinding(\.description), prompt: Text("Optional summary"))
                    WindowField("Icon", text: optionalBinding(\.icon), prompt: Text("SF Symbol name (e.g. sparkles) or emoji"))
                }

                Section("Engine") {
                    LabeledContent("Type") {
                        WindowSegments(selection: $isStandalone, options: [(false, "Extend Built-in"), (true, "Standalone CLI")])
                    }
                    .onChange(of: isStandalone) { _, standalone in
                        if standalone {
                            draft.extends = nil
                            if (draft.executable ?? "").isEmpty { draft.executable = "" }
                        } else {
                            draft.extends = ClaudeCodeAgent.id
                        }
                        formDirty = true
                    }

                    if !isStandalone {
                        WindowPicker(title: "Base Agent", selection: Binding(
                            get: { draft.extends ?? ClaudeCodeAgent.id },
                            set: { draft.extends = $0; formDirty = true }
                        ), options: CodingAgents.all.map { .init(value: $0.agentID, title: $0.displayName) }, showsLabel: true)
                    }

                    WindowField("Executable", text: optionalBinding(\.executable),
                              prompt: Text(isStandalone ? "e.g. gemini or /opt/homebrew/bin/aider" : "optional override"))
                        .font(.body.monospaced())

                    WindowField("Models", text: $modelsText, prompt: Text("comma-separated, empty to inherit"))
                        .onChange(of: modelsText) { _, _ in formDirty = true }
                    WindowField("Default Model", text: optionalBinding(\.defaultModel), prompt: Text("optional"))
                    WindowField("Permission Modes", text: $permissionModesText, prompt: Text("comma-separated, empty to inherit"))
                        .onChange(of: permissionModesText) { _, _ in formDirty = true }
                    WindowField("Default Permission Mode", text: optionalBinding(\.defaultPermissionMode), prompt: Text("optional"))
                }

                Section("Arguments & Behavior") {
                    if isStandalone {
                        labeledEditor("Args (one token per line)", text: $argsText,
                                      hint: "Placeholders: {{model}}, {{permission_mode}}, {{prompt}}, {{cwd}}, {{session_id}}, {{name}}, {{add_dirs}}, {{system_prompt}}")
                        labeledEditor("Resume Args (one token per line)", text: $resumeArgsText,
                                      hint: "Optional template when resuming a session (e.g. --resume, {{session_id}})")
                    }
                    labeledEditor("Extra Args (one token per line)", text: $extraArgsText,
                                  hint: isStandalone ? "Appended after args" : "Passed to the base CLI before --add-dir / prompt")

                    WindowPicker(title: "Prompt Delivery", selection: Binding(
                        get: { draft.promptMode },
                        set: { draft.promptMode = $0; formDirty = true }
                    ), options: CustomPromptMode.allCases.map { .init(value: $0, title: $0.title) }, showsLabel: true)

                    WindowPicker(title: "Hooks", selection: Binding(
                        get: { draft.hooks },
                        set: { draft.hooks = $0; formDirty = true }
                    ), options: CustomHooksMode.allCases.map { .init(value: $0, title: $0.title) }, showsLabel: true)
                }

                Section("System Prompt") {
                    TextEditor(text: optionalBinding(\.systemPrompt))
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 90)
                        .windowEditor()
                    Text("For Claude profiles, injected via --append-system-prompt. For Kimi/Codex profiles and standalone CLIs without {{system_prompt}} in args, prepended to the first prompt.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Environment Variables") {
                    ForEach($envEntries) { $entry in
                        HStack(spacing: 8) {
                            TextField("KEY", text: $entry.key)
                                .font(.body.monospaced())
                                .frame(maxWidth: 220)
                                .onChange(of: entry.key) { _, _ in formDirty = true }
                            Text("=").foregroundStyle(.secondary)
                            TextField("value", text: $entry.value)
                                .font(.body.monospaced())
                                .onChange(of: entry.value) { _, _ in formDirty = true }
                            Button {
                                envEntries.removeAll { $0.id == entry.id }
                                formDirty = true
                            } label: {
                                Label("Remove Variable", systemImage: "trash")
                            }
                            .buttonStyle(IconButtonStyle())
                            .help("Remove variable")
                        }
                    }
                    Button {
                        envEntries.append(EnvEntry(key: "", value: ""))
                        formDirty = true
                    } label: {
                        Label("Add Variable", systemImage: "plus")
                    }
                }
            }
            .windowForm()

            if formDirty {
                HStack {
                    Spacer()
                    Button("Revert") { loadFromDisk(agent) }
                    Button("Save") { saveForm() }
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(WindowButtonStyle(prominent: true))
                        .disabled(!validationIssues.isEmpty)
                }
            }
        }
        .padding(WindowMetrics.sectionSpacing)
    }

    private func labeledEditor(_ title: String, text: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout)
            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 54, maxHeight: 110)
                .windowEditor()
                .onChange(of: text.wrappedValue) { _, _ in formDirty = true }
            Text(hint).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func tomlEditor(validationError: String?) -> some View {
        VStack(spacing: 0) {
            TextEditor(text: Binding(
                get: { rawToml },
                set: {
                    if rawToml != $0 {
                        rawToml = $0
                        tomlDirty = true
                    }
                }
            ))
            .font(.system(size: 12.5, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(ArtelTheme.surface)
            Divider()
            HStack(spacing: 10) {
                if let err = validationError {
                    Label(err, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(ArtelTheme.crimson)
                        .lineLimit(1)
                } else {
                    Label("Valid TOML", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(ArtelTheme.emerald)
                }
                Spacer()
                if tomlDirty {
                    Button("Revert") { loadFromDisk(agent) }
                    Button("Save") { saveToml() }
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(WindowButtonStyle(prominent: true))
                        .disabled(validationError != nil)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func previewBar(previewConfig: CustomAgentConfig) -> some View {
        let previewAgent = CustomAgent(
            config: previewConfig,
            scope: agent.scope,
            fileURL: agent.fileURL
        )
        let cmd = model.sampleCommand(for: previewAgent)
        let resolvedPath = model.customAgentPath(for: agent)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(resolvedPath == nil ? ArtelTheme.amber : ArtelTheme.emerald)
                    .frame(width: 7, height: 7)
                Text(resolvedPath ?? "Executable '\(previewAgent.executableName)' not found")
                    .font(.caption.monospaced())
                    .foregroundStyle(resolvedPath == nil ? ArtelTheme.amber : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let version = model.customAgentVersions[agent.fileURL.path], !version.isEmpty {
                    Text("· \(version)").font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer()
                if isTesting {
                    ProgressView().controlSize(.small)
                } else if let result = testResult {
                    if let err = result.error {
                        Text(err).font(.caption).foregroundStyle(ArtelTheme.amber).lineLimit(1)
                    } else if let v = result.version {
                        Text("OK: \(v)").font(.caption).foregroundStyle(ArtelTheme.emerald).lineLimit(1)
                    } else {
                        Text("Found").font(.caption).foregroundStyle(ArtelTheme.emerald)
                    }
                }
                AgentNetworkButton(agent: agent).controlSize(.small)
                Button("Test CLI") {
                    isTesting = true
                    testResult = nil
                    Task {
                        testResult = await model.testCustomAgent(agent)
                        isTesting = false
                    }
                }
                .controlSize(.small)
            }
            Text(cmd.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " "))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(ArtelTheme.surfaceSubtle)
    }

    private func binding<T>(_ kp: WritableKeyPath<CustomAgentConfig, T>) -> Binding<T> {
        Binding(
            get: { draft[keyPath: kp] },
            set: { draft[keyPath: kp] = $0; formDirty = true }
        )
    }

    private func optionalBinding(_ kp: WritableKeyPath<CustomAgentConfig, String?>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: kp] ?? "" },
            set: { draft[keyPath: kp] = $0.isEmpty ? nil : $0; formDirty = true }
        )
    }

    private func splitComma(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func splitLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
    }

    private func buildConfigFromForm() -> CustomAgentConfig {
        var c = draft
        c.extends = isStandalone ? nil : (c.extends ?? ClaudeCodeAgent.id)
        c.models = splitComma(modelsText)
        c.permissionModes = splitComma(permissionModesText)
        c.args = isStandalone ? splitLines(argsText) : []
        c.resumeArgs = isStandalone ? splitLines(resumeArgsText) : []
        c.extraArgs = splitLines(extraArgsText)
        var env: [String: String] = [:]
        for entry in envEntries {
            let k = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty { env[k] = entry.value }
        }
        c.env = env
        return c
    }

    private func applyConfigToForm(_ c: CustomAgentConfig) {
        draft = c
        isStandalone = c.extends == nil
        modelsText = c.models.joined(separator: ", ")
        permissionModesText = c.permissionModes.joined(separator: ", ")
        argsText = c.args.joined(separator: "\n")
        resumeArgsText = c.resumeArgs.joined(separator: "\n")
        extraArgsText = c.extraArgs.joined(separator: "\n")
        envEntries = c.env.keys.sorted().map { EnvEntry(key: $0, value: c.env[$0] ?? "") }
    }

    private func loadFromDisk(_ a: CustomAgent) {
        applyConfigToForm(a.config)
        rawToml = a.config.toToml()
        formDirty = false
        tomlDirty = false
        saveError = nil
        let url = a.fileURL
        Task { await loadRawTomlAsync(from: url) }
    }

    private func loadRawTomlAsync(from url: URL) async {
        diskLoadGeneration += 1
        let generation = diskLoadGeneration
        let disk = await Task.detached(priority: .userInitiated) {
            try? String(contentsOf: url, encoding: .utf8)
        }.value
        guard !Task.isCancelled, generation == diskLoadGeneration,
              agent.fileURL == url, !formDirty, !tomlDirty, let disk else { return }
        rawToml = disk
    }

    private func saveForm() {
        let updated = buildConfigFromForm()
        if let err = model.saveCustomAgent(agent, config: updated) {
            saveError = err
            return
        }
        rawToml = updated.toToml()
        formDirty = false
        tomlDirty = false
        saveError = nil
    }

    private func saveToml() {
        if let err = model.saveCustomAgentRawToml(at: agent.fileURL, scope: agent.scope, toml: rawToml) {
            saveError = err
            return
        }
        if let parsed = try? CustomAgentConfig.parse(toml: rawToml, fallbackID: agent.id) {
            applyConfigToForm(parsed)
        }
        formDirty = false
        tomlDirty = false
        saveError = nil
    }
}

private struct InvalidAgentFileView: View {
    @Environment(AppModel.self) private var model
    let error: CustomAgentFileError
    @State private var text = ""
    @State private var saveError: String?

    init(error: CustomAgentFileError) {
        self.error = error
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(error.fileURL.lastPathComponent).font(.headline)
                    Text((error.fileURL.path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([error.fileURL]) }
                Button("Delete", role: .destructive) { model.deleteCustomAgentFile(at: error.fileURL) }
            }
            .windowToolbar()
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ArtelTheme.amber)
                Text(saveError ?? error.message).font(.caption)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(ArtelTheme.amber.opacity(0.12))
            TextEditor(text: $text)
                .font(.system(size: 12.5, design: .monospaced))
                .padding(8)
            Divider()
            HStack {
                Spacer()
                Button("Save and Reload") {
                    saveError = model.saveCustomAgentRawToml(at: error.fileURL, scope: error.scope, toml: text)
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(WindowButtonStyle(prominent: true))
            }
            .padding(12)
        }
        .task(id: error.fileURL) {
            let url = error.fileURL
            let loaded = await Task.detached(priority: .userInitiated) {
                (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            }.value
            guard !Task.isCancelled else { return }
            text = loaded
        }
    }
}

struct AgentTrustSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: PendingAgentTrust

    var body: some View {
        let a = request.agent
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill").font(.title2).foregroundStyle(ArtelTheme.amber)
                Text("Trust Project Agent “\(a.displayName)”?")
                    .font(WindowMetrics.heading)
            }
            Text("This agent is defined inside project “\(request.projectName)” and specifies custom command settings. Only trust it if you reviewed the file.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            Form {
                LabeledContent("File") {
                    Text(a.fileURL.path).font(.caption.monospaced()).textSelection(.enabled)
                }
                LabeledContent("Executable") {
                    Text(a.executableName).font(.body.monospaced())
                }
                if let ext = a.baseAgentID {
                    LabeledContent("Extends", value: ext)
                }
                if !a.config.args.isEmpty {
                    LabeledContent("Args") {
                        Text(a.config.args.joined(separator: " ")).font(.caption.monospaced())
                    }
                }
                if !a.config.extraArgs.isEmpty {
                    LabeledContent("Extra Args") {
                        Text(a.config.extraArgs.joined(separator: " ")).font(.caption.monospaced())
                    }
                }
                if !a.config.env.isEmpty {
                    LabeledContent("Env Keys") {
                        Text(a.config.env.keys.sorted().joined(separator: ", ")).font(.caption.monospaced())
                    }
                }
            }
            .windowForm()

            HStack {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([a.fileURL])
                }
                Spacer()
                Button("Cancel") {
                    model.pendingAgentTrust = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Trust and Launch") {
                    let proceed = request.onApproved
                    model.trustCustomAgent(a)
                    model.pendingAgentTrust = nil
                    dismiss()
                    proceed()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(WindowButtonStyle(prominent: true))
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 560)
    }
}
