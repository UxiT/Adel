import ArtelCore
import SwiftUI

extension LimitWindow {
    var tint: Color {
        remainingPercent < 15 ? ArtelTheme.crimson : remainingPercent < 35 ? ArtelTheme.amber : ArtelTheme.emerald
    }

    var workspaceTint: Color {
        remainingPercent < 35 ? tint : ArtelTheme.workspaceMuted
    }
}

private struct LimitMeter: View {
    let window: LimitWindow
    let tint: Color
    var segments = 12
    var compact = false

    var body: some View {
        let filled = window.usedSegments(outOf: segments)
        HStack(spacing: compact ? 1 : 2) {
            ForEach(0..<segments, id: \.self) { index in
                Rectangle()
                    .fill(index < filled ? tint : ArtelTheme.hairline)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .frame(height: compact ? 6 : 8)
        .accessibilityHidden(true)
    }
}

struct SidebarLimits: View {
    @Environment(AppModel.self) private var model
    @State private var showDetails = false
    @State private var hovering = false

    var body: some View {
        let states = model.usage.visibleStates
        Button { showDetails = true } label: {
            VStack(spacing: 0) {
                if states.isEmpty { Label("Limits", systemImage: "gauge.with.dots.needle.50percent") }
                ForEach(states, id: \.id) { state in
                    HStack(spacing: 9) {
                        Text(state.compactTitle)
                        Spacer(minLength: 0)
                        if let window = state.headline.first {
                            Text(window.shortLabel).font(.caption)
                            LimitMeter(window: window, tint: window.workspaceTint).frame(width: 68)
                            Text("\(Int(window.usedPercent.rounded()))%").frame(width: 34, alignment: .trailing)
                                .foregroundStyle(window.workspaceTint)
                        } else {
                            switch state.status {
                            case .paused: Text("Paused")
                            case .noCredentials: Text("Not signed in")
                            case .needsLogin: Text("Sign in to the CLI")
                            case .error: Text("Unavailable")
                            default: Text("Limits")
                            }
                        }
                    }
                    .frame(minHeight: 21)
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(ArtelTheme.workspaceMuted)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(showDetails ? Islands.selection : hovering ? Islands.hover : .clear)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(alignment: .top) { Divider() }
        .padding(.horizontal, 12)
        .help("Subscription usage and reset times")
        .adelPopover(isPresented: $showDetails) { LimitsDetails().environment(model) }
    }
}

struct LimitsIndicator: View {
    @Environment(AppModel.self) private var model
    @State private var showDetails = false

    var body: some View {
        let usage = model.usage
        Button { showDetails.toggle() } label: {
            ViewThatFits(in: .horizontal) {
                if !usage.visibleStates.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(Array(usage.visibleStates.enumerated()), id: \.element.id) { index, state in
                            if index > 0 { Divider().padding(.horizontal, 9) }
                            LimitsHeadline(state: state)
                        }
                    }
                    .fixedSize()
                    HStack(spacing: 12) {
                        ForEach(usage.visibleStates, id: \.id) { state in
                            if let window = state.headline.first {
                                Text("\(state.compactTitle) \(window.shortLabel) \(Int(window.usedPercent.rounded()))%")
                                    .foregroundStyle(window.remainingPercent < 35 ? window.tint : .primary)
                            } else {
                                Text("\(state.compactTitle) —").foregroundStyle(ArtelTheme.muted)
                            }
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .fixedSize()
                }
                Label("Limits", systemImage: "gauge.with.dots.needle.50percent")
                    .font(.caption)
                    .labelStyle(.titleAndIcon)
                    .padding(.vertical, 2)
            }
        }
        .buttonStyle(.plain)
        .help("AI subscription limits")
        .adelPopover(isPresented: $showDetails, arrowEdge: .top) { LimitsDetails().environment(model) }
    }
}

private struct LimitsHeadline: View {
    let state: UsageMonitor.ProviderState

    var body: some View {
        HStack(spacing: 6) {
            Label(state.compactTitle, systemImage: state.systemImage)
                .font(.caption.bold())
                .labelStyle(.titleAndIcon)
            switch state.status {
            case .paused:
                Text("Paused").font(.caption).foregroundStyle(.secondary)
            case .noCredentials:
                Text("Not signed in").font(.caption).foregroundStyle(.secondary)
            case .needsLogin:
                Text("Sign in to the CLI").font(.caption).foregroundStyle(ArtelTheme.amber)
            default:
                if state.headline.isEmpty {
                    HStack(spacing: 4) {
                        if state.status == .loading { ProgressView().controlSize(.mini) }
                        Text("Limits").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 10) {
                        ForEach(state.headline) { w in
                            HStack(spacing: 5) {
                                Text(w.shortLabel)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(ArtelTheme.muted)
                                LimitMeter(window: w, tint: w.tint, compact: true)
                                    .frame(width: 34)
                                Text("\(Int(w.usedPercent.rounded()))%")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(w.remainingPercent < 35 ? w.tint : .primary)
                                    .monospacedDigit()
                                    .fixedSize()
                                    .frame(minWidth: 26, alignment: .trailing)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(w.label): \(Int(w.usedPercent.rounded()))% used")
                        }
                    }
                }
            }
            if case .error = state.status {
                Image(systemName: "exclamationmark.circle").font(.caption).foregroundStyle(ArtelTheme.amber)
            }
        }
        .padding(.vertical, 2)
    }
}

struct LimitsDetails: View {
    @Environment(AppModel.self) private var model
    private enum Control { case agents, refresh }
    @FocusState private var focused: Control?

    var body: some View {
        let usage = model.usage
        let states = usage.visibleStates
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if states.count == 1, let state = states.first {
                    providerTitle(state)
                } else {
                    Text("AI Limits")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Spacer()
                }
                Button { usage.refreshNow() } label: {
                    Label("Refresh limits", systemImage: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .foregroundStyle(focused == .refresh ? Color.primary : ArtelTheme.workspaceSecondary)
                .focused($focused, equals: .refresh)
                .disabled(states.isEmpty)
                .help("Refresh limits")
                Menu {
                    Section("Show limits for") {
                        ForEach(usage.availableAgentIDs, id: \.self) { id in
                            Toggle(usage.state(for: id).title, isOn: visibilityBinding(id))
                        }
                    }
                } label: {
                    Label("Visible agents", systemImage: "slider.horizontal.3")
                }
                .toggleStyle(.automatic)
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(IconButtonStyle(size: 24))
                .foregroundStyle(focused == .agents ? Color.primary : ArtelTheme.workspaceSecondary)
                .focused($focused, equals: .agents)
                .fixedSize()
                .help("Choose which agents to show")
            }
            .focusEffectDisabled()
            .font(.system(size: 12))
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            Divider()
            if states.isEmpty {
                Text("Choose an agent to see its limits.")
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            } else {
                let content = providers(states)
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }.frame(height: 450)
                }
                .frame(maxHeight: 450)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .frame(width: 320)
        .background(ArtelTheme.sidebar)
        .onAppear { usage.refreshNow() }
    }

    private func providerTitle(_ state: UsageMonitor.ProviderState) -> some View {
        HStack(spacing: 7) {
            Image(systemName: state.systemImage)
                .foregroundStyle(ArtelTheme.workspaceMuted)
                .accessibilityHidden(true)
            Text(state.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.primary)
                .fixedSize()
            if let plan = state.plan, !plan.isEmpty {
                Text(plan.lowercased() == "prolite" ? "Pro Lite" : plan.prefix(1).uppercased() + plan.dropFirst())
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let updated = state.updatedAt {
                Text(updated, style: .time)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(ArtelTheme.workspaceMuted)
                    .fixedSize()
                    .help("Last updated at \(updated.formatted(date: .omitted, time: .shortened))")
            }
        }
    }

    private func providers(_ states: [UsageMonitor.ProviderState]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(states, id: \.id) { state in
                if state.id != states.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 12) {
                    if states.count > 1 { providerTitle(state) }
                    ForEach(state.windows) { window in
                        LimitWindowRow(window: window)
                    }
                    if state.windows.isEmpty {
                        if state.status == .ok {
                            Text("No subscription limits were reported.")
                        } else if state.status == .loading || state.status == .idle {
                            Text("Checking limits…")
                        }
                    }
                    LimitStatusMessage(state: state)
                }
                .foregroundStyle(ArtelTheme.workspaceSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            }
        }
        .padding(.horizontal, 16)
    }

    private func visibilityBinding(_ agentID: String) -> Binding<Bool> {
        Binding(
            get: { model.state.settings.limits.shows(agentID) },
            set: { model.state.settings.limits.setVisible(agentID, $0) }
        )
    }
}

private struct LimitWindowRow: View {
    let window: LimitWindow

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label)
                Spacer(minLength: 12)
                Text("\(Int(window.usedPercent.rounded()))% used")
                    .foregroundStyle(window.remainingPercent < 35 ? window.tint : Color.primary)
                    .fixedSize()
            }
            LimitMeter(window: window, tint: window.workspaceTint, segments: 32)
            if let reset = window.resetsAt {
                HStack {
                    Text("Resets in \(formatDuration(reset.timeIntervalSinceNow))")
                    Spacer(minLength: 4)
                    Text(reset, format: .dateTime.month(.abbreviated).day().hour().minute())
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(ArtelTheme.workspaceMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LimitStatusMessage: View {
    let state: UsageMonitor.ProviderState

    var body: some View {
        switch state.status {
        case .paused where state.id == AntigravityAgent.id:
            Text("Choose Seatbelt for Antigravity in Settings → Network to check Gemini quotas through your proxy.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.workspaceSecondary)
        case .paused:
            Text("Choose network access for \(state.title) in Settings → Network to check limits.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.workspaceSecondary)
        case .noCredentials where state.id == AntigravityAgent.id:
            Text("Sign in to Antigravity with a Google account, then click Refresh.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.workspaceSecondary)
        case .noCredentials where state.id == CodexAgent.id:
            Text("Run `codex login` and sign in with ChatGPT, then click Refresh. API keys don't include subscription limits.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.workspaceSecondary)
        case .noCredentials:
            Text(state.id == KimiCodeAgent.id
                 ? "No Kimi Code login found. Run `kimi` and sign in (/login)."
                 : "No Claude Code login found. Run `claude` and sign in (/login). If macOS asked for Keychain access, click Refresh and allow it.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.workspaceSecondary)
        case .needsLogin:
            Text(state.id == KimiCodeAgent.id
                 ? "Kimi Code rejected the token. Sign in again: `kimi` → /login."
                 : "Claude Code rejected the token. Sign in again: `claude` → /login.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.amber)
        case .error(let message):
            Text(state.windows.isEmpty ? "\(message)." : "\(message). Showing the last data.")
                .font(.system(size: 11)).foregroundStyle(ArtelTheme.amber)
        default:
            EmptyView()
        }
    }
}

struct LimitsSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Toggle("Show subscription limits", isOn: $model.state.settings.limits.enabled)
            Section("Agents in the Shared Segment") {
                ForEach(model.usage.availableAgentIDs, id: \.self) { id in
                    Toggle(model.usage.state(for: id).title, isOn: visibilityBinding(id))
                        .disabled(!model.state.settings.limits.enabled)
                }
            }
            Text("Only enabled agents are listed here; the list is set in General settings.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Adel reads the existing Claude Code and Kimi Code logins. macOS may ask for Keychain access for Claude. Codex CLI reports limits when signed in with ChatGPT.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Antigravity reports Gemini quotas through agy usage --json only with Seatbelt enabled. The separate Gemini CLI shows its quota in /stats model.")
                .font(.caption).foregroundStyle(.secondary)
            WindowPicker(title: "Refresh every", selection: $model.state.settings.limits.intervalMinutes,
                         options: [1, 2, 5, 10, 15, 30].map { .init(value: $0, title: "\($0) min") }, showsLabel: true)
            .disabled(!model.state.settings.limits.enabled)
            Toggle("Notify when a limit is nearly used up", isOn: $model.state.settings.limits.alerts)
                .disabled(!model.state.settings.limits.enabled)
            WindowPicker(title: "Threshold (remaining below)", selection: $model.state.settings.limits.thresholdRemaining,
                         options: [5, 10, 15, 20, 25, 30, 50].map { .init(value: $0, title: "\($0)%") }, showsLabel: true)
            .disabled(!model.state.settings.limits.enabled || !model.state.settings.limits.alerts)
        }
        .windowForm()
    }

    private func visibilityBinding(_ agentID: String) -> Binding<Bool> {
        Binding(
            get: { model.state.settings.limits.shows(agentID) },
            set: { model.state.settings.limits.setVisible(agentID, $0) }
        )
    }
}
