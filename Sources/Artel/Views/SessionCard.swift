import ArtelCore
import SwiftUI

struct SessionCard: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    let expanded: Bool
    let multiplePanes: Bool
    @State private var dropTargeted = false
    @State private var hovering = false
    @State private var bellFlashing = false
    @State private var bellTask: Task<Void, Never>?
    @State private var configBackground: NSColor?

    var body: some View {
        let status = record.isTerminal ? SessionStatus(activity: .idle) : model.status(record.id)
        let focused = model.focusedSessionID == record.id
        let panel = record.isTerminal && model.isPanel(record)
        let shouldDim = model.state.settings.terminalDimInactivePanes
            && multiplePanes && !focused && !status.activity.needsAttention && !expanded
        let searchState = model.terminalSearch[record.id]
        let background = status.activity == .exited ? ArtelTheme.workspace
            : Color(nsColor: GhosttyConfigResolver.backgroundColor(
                for: record, settings: model.state.settings, liveColor: configBackground
            ))
        GeometryReader { proxy in
            let size = proxy.size
            let roomy = size.width >= 460 && size.height >= 360
            let insets = terminalInsets(size, roomy: roomy)
            if size.width < 110 || size.height < 50 {
                collapsedPane(status, size: size)
            } else {
                VStack(spacing: 0) {
                    header(status, width: size.width, panel: panel, focused: focused)
                    ZStack {
                        if model.pendingNetworkSessions.contains(record.id) {
                            VStack(spacing: 12) {
                                Text("Choose network access to resume this session.")
                                Button("Network Settings…") {
                                    model.openNetworkSettings(for: record.isTerminal ? AgentNetwork.terminalID : record.agentID)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if status.activity == .exited {
                            ExitedOverlay(record: record)
                        } else {
                            TerminalHost(record: record, epoch: model.terminalEpoch[record.id, default: 0],
                                         configBackground: $configBackground)
                                .padding(insets)
                            background
                                .opacity(shouldDim ? 0.16 : 0)
                                .allowsHitTesting(false)
                                .animation(.easeOut(duration: 0.15), value: shouldDim)
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    if !record.isTerminal && size.height >= 65 {
                        Group {
                            if status.activity.needsAttention {
                                let badge = size.width < 240 || size.height < 190
                                ApprovalCard(record: record, presentation: badge ? .badge : (roomy ? .inset : .compact))
                            } else if size.width >= 180 && size.height >= 90 {
                                statusContent(status, roomy: roomy)
                            }
                        }
                        .padding(.horizontal, roomy ? 30 : 0)
                        .padding(.bottom, roomy ? 20 : 0)
                    }
                    if let searchState, searchState.isOpen {
                        TerminalFindBar(sessionID: record.id, state: searchState)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
        }
        .background(background)
        .clipped()
        .overlay {
            if bellFlashing {
                Rectangle().strokeBorder(ArtelTheme.accent, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .onChange(of: model.terminalBellPulse[record.id]) { _, pulse in
            guard pulse != nil else { return }
            bellTask?.cancel()
            bellFlashing = true
            bellTask = Task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { bellFlashing = false }
            }
        }
        .onDisappear { bellTask?.cancel() }
        .overlay {
            if dropTargeted {
                DropHint(accepts: !record.isTerminal && AppModel.canReceiveTask(status.activity),
                         refusal: record.isTerminal ? "A terminal can't run a task. Drop onto “+” instead" : nil)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.compactMap(DragPayload.taskID(from:)).first else { return false }
            model.requestLaunch(taskID: id, intoSession: record.id)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private func terminalInsets(_ size: CGSize, roomy: Bool) -> EdgeInsets {
        let margins: (side: CGFloat, top: CGFloat)
        if roomy { margins = (size.width >= 900 ? 30 : 26, 22) }
        else { margins = (17, 14) }
        let horizontal = size.width < 340 ? 6 : margins.side
        let vertical = size.height < 140 ? 4 : margins.top
        return EdgeInsets(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
    }

    private func collapsedPane(_ status: SessionStatus, size: CGSize) -> some View {
        let name = model.task(for: record)?.title ?? record.name
        let action = expanded ? "Collapse" : "Expand"
        let title = "\(action) \(name)"
        return Button { model.toggleExpanded(record.id) } label: {
            VStack(spacing: 10) {
                if size.height >= 72 {
                    Image(systemName: record.isTerminal ? "terminal" : status.activity.symbol)
                        .foregroundStyle(record.isTerminal ? ArtelTheme.muted : status.attentionColor)
                }
                Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .foregroundStyle(ArtelTheme.accent)
            }
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(hovering ? ArtelTheme.surfaceSubtle : ArtelTheme.surfaceElevated)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(record.isTerminal ? "Terminal" : status.activity.title)
        .help(title)
        .contextMenu { paneMenu }
    }

    @ViewBuilder private func statusContent(_ status: SessionStatus, roomy: Bool) -> some View {
        if status.activity == .working {
            ThinkingStatusStrip(detail: status.detail, recentTools: status.recentTools, since: status.since,
                                inset: roomy)
        } else if status.activity == .starting {
            TimelineView(.periodic(from: .now, by: 2)) { ctx in
                if let line = messageLine(status, now: ctx.date) {
                    MessageLine(text: line, activity: status.activity)
                }
            }
        } else if let line = messageLine(status, now: Date()) {
            MessageLine(text: line, activity: status.activity)
        }
    }

    private func header(_ status: SessionStatus, width: CGFloat, panel: Bool, focused: Bool) -> some View {
        let task = model.task(for: record)
        let title = task?.title ?? record.name
        let details = record.isTerminal ? model.displayedDirectory(for: record)
            : [model.project(record.projectID)?.name, model.agent(for: record).displayName, record.model]
                .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: width >= 460 ? 9 : 7) {
            if record.isTerminal {
                if width >= 180 {
                    headerTapSurface {
                        Image(systemName: "terminal")
                            .foregroundStyle(focused ? ArtelTheme.accent : ArtelTheme.workspaceMuted)
                    }
                }
            } else if let task, width >= 300 {
                Button { model.openTask(task.id) } label: {
                    Text(task.taskID).font(.system(size: 12, design: .monospaced))
                        .truncationMode(.middle).foregroundStyle(ArtelTheme.muted)
                        .frame(maxWidth: 84).fixedSize()
                }
                .buttonStyle(.plain)
                .help("Open \(task.taskID) · \(task.title)")
            }
            headerTapSurface {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .help("\(title)\n\(details)")
            }
            .layoutPriority(1)
            if !record.exited, !model.pendingNetworkSessions.contains(record.id),
               let profile = record.seatbeltProfile, !model.usesPreviousNetwork(record) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(ArtelTheme.workspaceSecondary)
                    .help("Seatbelt · Expected exit IP \(profile.exitIP)")
            } else if model.usesPreviousNetwork(record) && !model.launchingSessions.contains(record.id) {
                Label("Previous network", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ArtelTheme.amber)
                    .help("This session still uses its original network access and may expose your real IP. Choose a network setting, then stop and relaunch the session.")
            }
            if record.isTerminal && width > 400 {
                headerTapSurface {
                    Text((details as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 12)).foregroundStyle(ArtelTheme.workspaceMuted)
                        .truncationMode(.middle).help(details)
                }
            }
            Spacer(minLength: 0)
            if width >= 210 {
                Menu { paneMenu } label: { Label("Pane Actions", systemImage: "ellipsis") }
                    .menuStyle(.button).menuIndicator(.hidden)
                    .buttonStyle(IconButtonStyle(size: 22))
                    .fixedSize()
                    .opacity(hovering ? 1 : 0)
                    .help("Pane actions")
            }
            if !record.isTerminal && width >= 180 {
                headerTapSurface {
                    activity(status, showTitle: width > 350)
                }
            }
            Button { model.toggleExpanded(record.id) } label: {
                Label(expanded ? "Collapse" : "Expand",
                      systemImage: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help(expanded ? "Collapse (⌘↩)" : "Expand (⌘↩)")
            .opacity(record.isTerminal && !expanded && !hovering ? 0 : 1)
            if record.isTerminal && width >= 240 {
                Button {
                    if panel { model.toggleTerminalPanel() }
                    else { model.requestStop(record) }
                } label: { Label(panel ? "Hide Quick Terminal" : "Close Terminal", systemImage: "xmark") }
                .font(.system(size: 10, weight: .light))
                .help(panel ? "Hide quick terminal (⇧⌘J)" : "Close terminal (⌘.)")
            }
        }
        .buttonStyle(IconButtonStyle(size: 22))
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, width >= 460 ? 16 : width >= 300 ? 11 : 6)
        .frame(maxWidth: .infinity)
        .frame(height: record.isTerminal ? 36 : 43)
        .background {
            ZStack {
                ArtelTheme.paneHeader
                if focused && !record.isTerminal { ArtelTheme.hover }
            }
            .contentShape(Rectangle())
            .onTapGesture { focusFromHeader() }
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.toggleExpanded(record.id) })
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
        }
        .onHover { hovering = $0 }
        .draggable(record.id) {
            Label(record.name, systemImage: record.isTerminal ? "terminal" : "rectangle.on.rectangle").padding(6)
        }
        .contextMenu { paneMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(record.isTerminal ? "Terminal \(title), \(details)" : "\(title), \(status.activity.title), \(details)")
        .accessibilityAction(named: expanded ? "Collapse" : "Expand") { model.toggleExpanded(record.id) }
        .accessibilityAction(named: record.isTerminal ? "Close Terminal" : "Stop Session") { model.requestStop(record) }
    }

    private func headerTapSurface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { focusFromHeader() }
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.toggleExpanded(record.id) })
    }

    private func focusFromHeader() {
        if model.record(record.id) != nil && model.selectedTab?.visibleLayout?.contains(record.id) == true {
            model.focus(record.id)
        }
    }

    private func activity(_ status: SessionStatus, showTitle: Bool) -> some View {
        let title: String = switch status.activity {
        case .waitingPermission: "Permission"
        case .waitingInput: "Input"
        default: status.activity.title.capitalized
        }
        return HStack(spacing: 5) {
            Image(systemName: status.activity.workspaceSymbol)
            if showTitle { Text(title) }
        }
        .fixedSize()
        .foregroundStyle(status.attentionColor)
        .accessibilityLabel(status.activity.title)
        .help(status.activity.title.capitalized)
    }

    @ViewBuilder private var paneMenu: some View {
        if let task = model.task(for: record) {
            Button("Open Task \(task.taskID)") { model.openTask(task.id) }
        }
        Button("Find in Terminal…") { model.openTerminalSearch(for: record.id) }
            .disabled(!record.isTerminal && model.status(record.id).activity == .exited)
        SessionMenu(record: record)
    }

    private func messageLine(_ status: SessionStatus, now: Date) -> String? {
        switch status.activity {
        case .starting:
            let sessionAgent = model.agent(for: record)
            guard sessionAgent.supportsHooks else { return nil }
            if now.timeIntervalSince(status.since) > 8 {
                if (sessionAgent.baseAgentID ?? record.agentID) == CodexAgent.id {
                    return "Check prompts in the Codex terminal. To enable session statuses and resume, approve artel-hook via /hooks."
                }
                return "The agent hasn't responded yet. It may be waiting for confirmation in the terminal (for example, trusting the folder)."
            }
            return nil
        case .working:
            return nil
        default:
            return status.message
        }
    }
}

struct MessageLine: View {
    let text: String
    let activity: SessionActivity

    static func compact(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        t = t.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasPrefix("#") ? String($0.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces) : $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return t
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: activity.needsAttention ? activity.symbol : "text.bubble")
                .font(.system(size: 11))
                .foregroundStyle(activity.needsAttention ? activity.color : .secondary)
            Text(Self.compact(text))
                .lineLimit(activity.needsAttention ? 3 : 2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(ArtelTheme.muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(activity.needsAttention ? activity.color.opacity(0.10) : ArtelTheme.surfaceSubtle)
        .overlay(alignment: .top) { Divider() }
        .help(text)
    }
}

struct ExitedOverlay: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "stop.circle").font(.largeTitle).foregroundStyle(.secondary)
            Text("Agent process exited").font(.headline)
            HStack {
                Button("Relaunch") { model.relaunch(record) }
                    .buttonStyle(WindowButtonStyle(prominent: true))
                Button("Close Session") { model.stopSession(record.id) }
                    .buttonStyle(WindowButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DropHint: View {
    let accepts: Bool
    var refusal: String?
    var body: some View {
        ZStack {
            Rectangle().fill((accepts ? Color.accentColor : Color.red).opacity(0.18))
            Rectangle().strokeBorder(accepts ? Color.accentColor : Color.red, lineWidth: 1)
            Label(accepts ? "Launch the task in this session" : refusal ?? "Session is busy. Drop onto “+” instead",
                  systemImage: accepts ? "arrow.down.doc" : "nosign")
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(ArtelTheme.paneHeader)
                .hairlineBorder()
        }
        .allowsHitTesting(false)
    }
}

struct SplitMenuItems: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord

    var body: some View {
        Button("Terminal on the Right") { model.splitWithTerminal(.horizontal, nextTo: record.id) }
        Button("Terminal Below") { model.splitWithTerminal(.vertical, nextTo: record.id) }
        Divider()
        Button("New Session on the Right…") { newSession(.horizontal) }
        Button("New Session Below…") { newSession(.vertical) }
    }

    private func newSession(_ axis: SplitAxis) {
        model.newSessionRequest = NewSessionRequest(projectID: record.projectID,
                                                    placement: PanePlacement(axis: axis, target: record.id))
    }
}

private struct TerminalFindBar: View {
    @Environment(AppModel.self) private var model
    let sessionID: String
    let state: TerminalSearchState
    @FocusState private var fieldFocused: Bool

    private var matchSummary: String? {
        guard !state.query.isEmpty, let total = state.total else { return nil }
        if total == 0 { return "0/0" }
        let idx = (state.selected ?? 0) + 1
        return "\(idx)/\(total)"
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Find in terminal…", text: Binding(
                get: { state.query },
                set: { model.updateTerminalSearchQuery($0, for: sessionID) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .focused($fieldFocused)
            .onSubmit { model.navigateTerminalSearch(next: true, for: sessionID) }
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.contains(.shift) else { return .ignored }
                model.navigateTerminalSearch(next: false, for: sessionID)
                return .handled
            }
            .onExitCommand { model.closeTerminalSearch(for: sessionID) }

            if let matchSummary {
                Text(matchSummary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Button { model.navigateTerminalSearch(next: false, for: sessionID) } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(state.query.isEmpty)
            .help("Previous match (Shift+Return)")

            Button { model.navigateTerminalSearch(next: true, for: sessionID) } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(state.query.isEmpty)
            .help("Next match (Return)")

            Button("tmux") { model.searchTmuxHistory(for: sessionID) }
                .buttonStyle(WindowButtonStyle())
                .controlSize(.mini)
                .help("Search full tmux history")

            Button { model.closeTerminalSearch(for: sessionID) } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Close search (Esc)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(ArtelTheme.surfaceElevated)
        .overlay(alignment: .bottom) {
            Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
        }
        .onChange(of: state.focusTrigger, initial: true) { _, _ in
            fieldFocused = true
        }
    }
}
