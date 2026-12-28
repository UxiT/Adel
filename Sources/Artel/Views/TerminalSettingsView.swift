import ArtelCore
import GhosttyTheme
import SwiftUI

struct TerminalSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var draft: TerminalProfile?
    @State private var confirmingRemoval = false
    @State private var showingAgentThemePicker = false
    @State private var configIssue: String?
    @State private var detectedConfigPath: String?
    @State private var detectedConfigChecked = false

    private var profiles: TerminalProfiles { model.state.settings.terminalProfiles }
    private var focusedTerminal: SessionRecord? {
        guard let record = model.focusedSessionID.flatMap(model.record), record.isTerminal else { return nil }
        return record
    }

    private var selected: TerminalProfile {
        if selection == nil, let focusedTerminal { return model.state.settings.terminalProfile(for: focusedTerminal) }
        return profiles.resolve(selection)
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            GhosttySettingsHeader(
                useUserConfig: $model.state.settings.ghosttyUseUserConfig,
                agentThemeName: $model.state.settings.agentThemeName,
                copyOnSelect: $model.state.settings.terminalCopyOnSelect,
                dimInactivePanes: $model.state.settings.terminalDimInactivePanes,
                visualBell: $model.state.settings.terminalVisualBell,
                detectedConfigPath: detectedConfigPath,
                detectedConfigChecked: detectedConfigChecked,
                configIssue: configIssue,
                showingAgentThemePicker: $showingAgentThemePicker
            )
            Divider()
            if let record = focusedTerminal {
                HStack(spacing: 10) {
                    Text("Focused terminal").foregroundStyle(.secondary)
                    Text(record.name).lineLimit(1).truncationMode(.middle).help(record.name)
                    Spacer(minLength: 0)
                    WindowPicker(title: "Profile", selection: Binding(
                        get: { model.state.settings.terminalProfile(for: record).id },
                        set: { id in
                            model.setTerminalProfile(id, for: record.id)
                            selection = id
                        }
                    ), options: profiles.items.map { .init(value: $0.id, title: $0.name) }, showsLabel: true)
                    .frame(width: 240)
                    .id(record.id)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(profiles.items, selection: Binding(
                        get: { selected.id as String? },
                        set: { if let id = $0 { selection = id } }
                    )) { profile in
                        let colors = resolvedColors(for: profile)
                        HStack(spacing: 8) {
                            Image(systemName: "terminal")
                                .font(WindowMetrics.label)
                                .foregroundStyle(colors.foreground)
                                .frame(width: 26, height: 22)
                                .background(colors.background)
                                .hairlineBorder()
                            Text(profile.name).lineLimit(1).help(profile.name)
                            Spacer(minLength: 0)
                            if profile.id == profiles.defaultID {
                                Image(systemName: "checkmark").font(.caption.bold())
                                    .accessibilityLabel("Default profile").help("Default profile")
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Terminal profiles")
                    Divider()
                    HStack(spacing: 2) {
                        Button { draft = TerminalProfile(name: "") } label: {
                            Label("Add Profile", systemImage: "plus")
                        }
                        .help("Add profile")
                        Button { confirmingRemoval = true } label: {
                            Label("Delete Profile", systemImage: "minus")
                        }
                        .disabled(profiles.items.count == 1)
                        .help("Delete profile")
                        Spacer()
                        Button {
                            draft = TerminalProfile(name: selected.name + " Copy", palette: selected.palette,
                                                    themeName: selected.themeName, shellPath: selected.shellPath,
                                                    font: selected.font, optionAsMeta: selected.optionAsMeta)
                        } label: {
                            Label("Duplicate Profile", systemImage: "plus.square.on.square")
                        }
                        .help("Duplicate profile")
                    }
                    .buttonStyle(IconButtonStyle())
                    .padding(6)
                }
                .frame(width: 185)
                .background(ArtelTheme.sidebar)
                Divider()
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text(selected.name).font(.headline).lineLimit(1).help(selected.name)
                        Button { draft = selected } label: { Label("Rename", systemImage: "pencil") }
                            .buttonStyle(IconButtonStyle()).help("Rename profile")
                        Spacer()
                        if selected.id == profiles.defaultID {
                            Text("Default").foregroundStyle(.secondary)
                        } else {
                            Button("Make Default") { model.state.settings.terminalProfiles.makeDefault(selected.id) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    TerminalProfileEditor(profile: Binding(
                        get: { selected },
                        set: { model.state.settings.terminalProfiles.save($0) }
                    ))
                    .id(selected.id)
                }
            }
        }
        .frame(height: 570)
        .task {
            configIssue = model.terminals.lastGhosttyConfigIssue
            await refreshDetectedConfigPath()
        }
        .onChange(of: model.state.settings.ghosttyUseUserConfig) { _, _ in
            Task { await refreshDetectedConfigPath() }
        }
        .onChange(of: model.state.settings) { _, settings in
            model.terminals.reapplyAll(sessions: model.state.sessions, settings: settings)
            configIssue = model.terminals.lastGhosttyConfigIssue
        }
        .alert(draft.map { d in profiles.items.contains { $0.id == d.id } } == true ? "Rename Profile" : "New Profile",
               isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } })) {
            TextField("Profile name", text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }))
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let draft else { return }
                model.state.settings.terminalProfiles.save(draft)
                selection = draft.id
            }
            .disabled(draft.map { !profiles.canSave($0) } ?? true)
        } message: {
            Text("Choose a unique name for this terminal profile.")
        }
        .confirmationDialog("Delete “\(selected.name)”?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Delete Profile", role: .destructive) {
                model.state.removeTerminalProfile(selected.id)
                selection = profiles.defaultID
            }
        } message: {
            Text("Panes using this profile will switch to the default profile. Running shells will stay open.")
        }
    }

    private func refreshDetectedConfigPath() async {
        let path = await Task.detached(priority: .userInitiated) {
            GhosttyConfigResolver.userConfigPath()
        }.value
        guard !Task.isCancelled else { return }
        detectedConfigPath = path
        detectedConfigChecked = true
    }
}

private struct GhosttySettingsHeader: View {
    @Binding var useUserConfig: Bool
    @Binding var agentThemeName: String?
    @Binding var copyOnSelect: Bool
    @Binding var dimInactivePanes: Bool
    @Binding var visualBell: Bool
    let detectedConfigPath: String?
    let detectedConfigChecked: Bool
    let configIssue: String?
    @Binding var showingAgentThemePicker: Bool

    var body: some View {
        let defaultTheme = useUserConfig && detectedConfigPath != nil ? "Ghostty" : "Workspace"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle("Use ~/.config/ghostty/config", isOn: $useUserConfig)
                    .help("Load your Ghostty configuration file as the base configuration for terminals and agent sessions.")
                Spacer()
                HStack(spacing: 6) {
                    Text("Agent theme:")
                        .foregroundStyle(.secondary)
                    Button {
                        showingAgentThemePicker = true
                    } label: {
                        ThemeButtonLabel(
                            title: agentThemeName ?? defaultTheme,
                            colors: agentThemeColors
                        )
                    }
                    .adelPopover(isPresented: $showingAgentThemePicker, arrowEdge: .bottom) {
                        TerminalThemePickerPopover(
                            selectedPalette: .graphite,
                            selectedThemeName: agentThemeName,
                            defaultTitle: defaultTheme,
                            allowsBuiltInPalettes: false,
                            onSelectBuiltIn: { _ in
                                agentThemeName = nil
                                showingAgentThemePicker = false
                            },
                            onSelectTheme: { name in
                                agentThemeName = name
                                showingAgentThemePicker = false
                            }
                        )
                    }
                }
            }
            HStack(spacing: 16) {
                Toggle("Copy on select", isOn: $copyOnSelect)
                    .help("Automatically copy selected terminal text to the clipboard.")
                Toggle("Dim inactive panes", isOn: $dimInactivePanes)
                    .help("Slightly dim unfocused panes when a tab has multiple splits.")
                Toggle("Visual bell", isOn: $visualBell)
                    .help("Briefly flash a pane's border when the terminal rings the bell.")
                Spacer()
            }
            .font(.callout)
            if useUserConfig {
                if let path = detectedConfigPath {
                    let abbreviated = (path as NSString).abbreviatingWithTildeInPath
                    Text("Loaded from \(abbreviated). Explicit profile themes and custom fonts override matching keys.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if detectedConfigChecked {
                    Text("Config file not found (~/.config/ghostty/config or ~/Library/Application Support/com.mitchellh.ghostty/config).")
                        .font(.caption)
                        .foregroundStyle(ArtelTheme.amber)
                }
                if let configIssue, !configIssue.isEmpty {
                    Text(configIssue)
                        .font(.caption)
                        .foregroundStyle(ArtelTheme.amber)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(ArtelTheme.surfaceElevated)
    }

    private var agentThemeColors: ThemeSwatchColors {
        if let name = agentThemeName, let def = GhosttyThemeCatalog.theme(named: name) {
            return colors(from: def)
        }
        return colors(for: .graphite)
    }
}

private struct TerminalProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var profile: TerminalProfile
    @State private var showingThemePicker = false
    @State private var cachedLoginShell = "/bin/zsh"
    @State private var isShellUnavailable = false

    private static let shells: [String] = {
        let registered = (try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) ?? ""
        let paths = registered.split(whereSeparator: \.isNewline).map(String.init)
            + ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish", "/usr/local/bin/fish"]
        return Set(paths.filter { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }).sorted()
    }()

    var body: some View {
        let baseFont = model.state.settings.fonts.terminal
        let font = profile.font ?? baseFont
        let colors = resolvedColors(for: profile)
        VStack(spacing: 0) {
            TerminalSample(colors: colors, font: font, useGreenPrompt: profile.themeName == nil && profile.palette == .ocean)
                .padding(.horizontal, 20)
            Form {
                Section {
                    LabeledContent("Theme") {
                        Button {
                            showingThemePicker = true
                        } label: {
                            ThemeButtonLabel(
                                title: profile.themeName ?? profile.palette.rawValue.capitalized,
                                colors: colors
                            )
                        }
                        .adelPopover(isPresented: $showingThemePicker, arrowEdge: .bottom) {
                            TerminalThemePickerPopover(
                                selectedPalette: profile.palette,
                                selectedThemeName: profile.themeName,
                                defaultTitle: nil,
                                allowsBuiltInPalettes: true,
                                onSelectBuiltIn: { palette in
                                    profile.palette = palette
                                    profile.themeName = nil
                                    showingThemePicker = false
                                },
                                onSelectTheme: { name in
                                    profile.themeName = name
                                    showingThemePicker = false
                                }
                            )
                        }
                    }
                    Toggle("Custom font", isOn: Binding(
                        get: { profile.font != nil },
                        set: { profile.font = $0 ? baseFont : nil }
                    ))
                    if profile.font != nil {
                        FontControls(choice: Binding(get: { profile.font ?? baseFont }, set: { profile.font = $0 }),
                                     monospaced: true)
                    }
                }
                Section {
                    let extra = profile.shellPath.flatMap { Self.shells.contains($0) ? nil : [$0] } ?? []
                    WindowPicker(title: "Shell", selection: $profile.shellPath, options:
                        [.init(value: nil, title: "Login shell (\(cachedLoginShell))")] +
                        (extra + Self.shells).map { .init(value: $0, title: $0) }, showsLabel: true)
                    if isShellUnavailable {
                        Text("Shell unavailable. Adel will use your login shell.").foregroundStyle(ArtelTheme.amber)
                    }
                    Toggle("Use Option as Meta", isOn: $profile.optionAsMeta)
                        .help("Turn off to type special characters with the Option key.")
                } footer: {
                    Text("Appearance and keyboard changes apply to open terminals. Shell changes take effect when a new shell starts. Agent sessions use their own settings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .windowForm()
            .padding(16)
        }
        .task(id: shellCheckKey) {
            await refreshShellStatus()
        }
    }

    private var shellCheckKey: String {
        "\(profile.shellPath ?? "")|\(model.loginEnvironment["SHELL"] ?? "")"
    }

    private func refreshShellStatus() async {
        let envShell = model.loginEnvironment["SHELL"] ?? ProcessInfo.processInfo.environment["SHELL"] ?? ""
        let currentProfile = profile
        let result = await Task.detached(priority: .userInitiated) { () -> (String, Bool) in
            let login = FileManager.default.isExecutableFile(atPath: envShell) ? envShell : "/bin/zsh"
            let unavailable = currentProfile.shellPath.map { currentProfile.shell(loginShell: login) != $0 } ?? false
            return (login, unavailable)
        }.value
        guard !Task.isCancelled else { return }
        cachedLoginShell = result.0
        isShellUnavailable = result.1
    }
}

private struct ThemeSwatchColors {
    let background: Color
    let foreground: Color
    let accent: Color
    let green: Color
}

@MainActor
private enum ThemeSwatchCache {
    private static var byName: [String: ThemeSwatchColors] = [:]
    private static let byPalette: [TerminalProfile.Palette: ThemeSwatchColors] = Dictionary(
        uniqueKeysWithValues: TerminalProfile.Palette.allCases.map { ($0, makeSwatch($0)) }
    )

    static func colors(for palette: TerminalProfile.Palette) -> ThemeSwatchColors {
        byPalette[palette] ?? makeSwatch(palette)
    }

    static func colors(from def: GhosttyThemeDefinition) -> ThemeSwatchColors {
        if let cached = byName[def.name] { return cached }
        let fallback = colors(for: .graphite)
        let bg = GhosttyConfigResolver.color(fromHex: def.background).map(Color.init(nsColor:)) ?? fallback.background
        let fg = GhosttyConfigResolver.color(fromHex: def.foreground).map(Color.init(nsColor:)) ?? fallback.foreground
        let accent = def.palette[4].flatMap(GhosttyConfigResolver.color(fromHex:)).map(Color.init(nsColor:)) ?? fallback.accent
        let green = def.palette[2].flatMap(GhosttyConfigResolver.color(fromHex:)).map(Color.init(nsColor:)) ?? fallback.green
        let resolved = ThemeSwatchColors(background: bg, foreground: fg, accent: accent, green: green)
        byName[def.name] = resolved
        return resolved
    }

    private static func makeSwatch(_ palette: TerminalProfile.Palette) -> ThemeSwatchColors {
        ThemeSwatchColors(
            background: Color(nsColor: palette.adaptiveColor(\.background)),
            foreground: Color(nsColor: palette.adaptiveColor(\.foreground)),
            accent: Color(nsColor: palette.adaptiveColor { $0.ansi[4] }),
            green: Color(nsColor: palette.adaptiveColor { $0.ansi[2] })
        )
    }
}

@MainActor
private func colors(for palette: TerminalProfile.Palette) -> ThemeSwatchColors {
    ThemeSwatchCache.colors(for: palette)
}

@MainActor
private func colors(from def: GhosttyThemeDefinition) -> ThemeSwatchColors {
    ThemeSwatchCache.colors(from: def)
}

@MainActor
private func resolvedColors(for profile: TerminalProfile) -> ThemeSwatchColors {
    if let name = profile.themeName, let def = GhosttyThemeCatalog.theme(named: name) {
        return colors(from: def)
    }
    return colors(for: profile.palette)
}

private struct ThemeButtonLabel: View {
    let title: String
    let colors: ThemeSwatchColors

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                Rectangle().fill(colors.background).frame(width: 10, height: 12)
                Rectangle().fill(colors.accent).frame(width: 6, height: 12)
                Rectangle().fill(colors.foreground).frame(width: 4, height: 12)
            }
            .clipped()
            .hairlineBorder()
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ArtelTheme.workspaceSecondary).fixedSize()
        }
    }
}

private struct TerminalThemePickerPopover: View {
    let selectedPalette: TerminalProfile.Palette
    let selectedThemeName: String?
    let defaultTitle: String?
    let allowsBuiltInPalettes: Bool
    let onSelectBuiltIn: (TerminalProfile.Palette) -> Void
    let onSelectTheme: (String) -> Void

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private static let indexedThemes: [(theme: GhosttyThemeDefinition, lowerName: String)] =
        GhosttyThemeCatalog.allThemes.map { ($0, $0.name.lowercased()) }

    private func filteredThemes(for trimmedQuery: String) -> [GhosttyThemeDefinition] {
        guard !trimmedQuery.isEmpty else { return GhosttyThemeCatalog.allThemes }
        let lowered = trimmedQuery.lowercased()
        return Self.indexedThemes.compactMap { $0.lowerName.contains(lowered) ? $0.theme : nil }
    }

    var body: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let isQueryEmpty = trimmedQuery.isEmpty
        let themes = filteredThemes(for: trimmedQuery)
        VStack(spacing: 0) {
            SidebarSearchField(placeholder: "Search \(GhosttyThemeCatalog.allThemes.count) themes…",
                               text: $query, focus: $searchFocused)
                .padding(WindowMetrics.controlSpacing)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let defaultTitle, isQueryEmpty {
                        themeRow(
                            title: defaultTitle,
                            colors: colors(for: .graphite),
                            tag: nil,
                            selected: selectedThemeName == nil
                        ) { onSelectBuiltIn(.graphite) }
                        Divider().padding(.vertical, 4)
                    }
                    if allowsBuiltInPalettes && isQueryEmpty {
                        sectionHeader("Built-in")
                        ForEach(TerminalProfile.Palette.allCases, id: \.self) { palette in
                            themeRow(
                                title: palette.rawValue.capitalized,
                                colors: colors(for: palette),
                                tag: palette == .paper ? "Light" : "Auto",
                                selected: selectedThemeName == nil && selectedPalette == palette
                            ) { onSelectBuiltIn(palette) }
                        }
                        Divider().padding(.vertical, 4)
                    }
                    sectionHeader("iTerm2 Themes (\(themes.count))")
                    ForEach(themes) { theme in
                        themeRow(
                            title: theme.name,
                            colors: colors(from: theme),
                            tag: theme.isDark ? "Dark" : "Light",
                            selected: selectedThemeName == theme.name
                        ) { onSelectTheme(theme.name) }
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 300, height: 360)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    private func themeRow(title: String, colors: ThemeSwatchColors, tag: String?,
                          selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    Rectangle().fill(colors.background).frame(width: 14, height: 14)
                    Rectangle().fill(colors.accent).frame(width: 5, height: 14)
                    Rectangle().fill(colors.green).frame(width: 5, height: 14)
                    Rectangle().fill(colors.foreground).frame(width: 4, height: 14)
                }
                .clipped()
                .hairlineBorder()
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                if let tag {
                    Text(tag).font(.caption2).foregroundStyle(.secondary)
                }
                if selected {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(ArtelTheme.accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? ArtelTheme.selection : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct TerminalSample: View {
    let colors: ThemeSwatchColors
    let font: FontChoice
    let useGreenPrompt: Bool

    var body: some View {
        let prompt = useGreenPrompt ? colors.green : colors.accent
        VStack(alignment: .leading, spacing: 6) {
            Text("\(Text("project ❯").foregroundStyle(prompt)) git status --short")
            Text("\(Text(" M").foregroundStyle(prompt)) Sources/App.swift")
            HStack(spacing: 0) {
                Text("project ❯ ").foregroundStyle(prompt)
                Rectangle().frame(width: font.size * 0.6, height: font.size + 2)
            }
        }
        .font(font.family == nil ? .custom(GhosttyConfigResolver.defaultFontFamily, fixedSize: font.size)
              : Font(font.nsFont(monospaced: true)))
        .lineLimit(1)
        .foregroundStyle(colors.foreground)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 105, alignment: .leading)
        .background(colors.background)
        .hairlineBorder(ArtelTheme.hairline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Terminal preview")
    }
}

struct TerminalProfilePicker: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord

    var body: some View {
        Picker("Terminal Profile", selection: Binding(
            get: { model.state.settings.terminalProfile(for: record).id },
            set: { model.setTerminalProfile($0, for: record.id) }
        )) {
            ForEach(model.state.settings.terminalProfiles.items) { profile in Text(profile.name).tag(profile.id) }
        }
        .pickerStyle(.inline)
        Divider()
        ManageTerminalProfiles()
    }
}

struct ManageTerminalProfiles: View {
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settings.tab") private var tab = "general"

    var body: some View {
        Button("Manage Profiles…") {
            tab = "terminal"
            openSettings()
        }
    }
}
