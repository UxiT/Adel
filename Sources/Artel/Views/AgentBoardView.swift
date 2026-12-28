import ArtelCore
import SwiftUI

struct AgentBoardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let board = AgentBoard(projects: model.state.projects, sessions: model.state.sessions,
                               customAgents: model.customAgents, snapshot: model.sessionActivitySnapshot)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Agent Board").font(.headline)
                    Text(summary(board)).font(WindowMetrics.metadata).foregroundStyle(ArtelTheme.muted)
                }
                Spacer(minLength: 0)
                if model.state.projects.isEmpty {
                    Button("Add Project…") { ProjectPicker.present(model) }
                } else {
                    Button { model.requestNewSession() } label: {
                        Label("New Session…", systemImage: "plus")
                    }
                    .help("New session (⇧⌘T)")
                }
            }
            .buttonStyle(WindowButtonStyle())
            .background(WindowDragArea())
            .windowToolbar()
            Divider()
            if board.sessionCount == 0 {
                WindowEmptyState(title: "No Open Agent Sessions", symbol: "point.3.connected.trianglepath.dotted",
                                 detail: model.state.projects.isEmpty
                                     ? "Add a project to start your first agent session."
                                     : "Start a session to see which agents are working on each project.") {}
            } else {
                BoardDiagram(board: board)
            }
        }
        .background(ArtelTheme.canvas)
    }

    private func summary(_ board: AgentBoard) -> String {
        guard board.sessionCount > 0 else { return "Across all workspace tabs" }
        let agents = board.agents.count
        let projects = board.projects.count
        return "\(agents) \(agents == 1 ? "agent" : "agents") · \(projects) \(projects == 1 ? "project" : "projects") · \(sessionCount(board.sessionCount))"
    }
}

private func sessionCount(_ count: Int) -> String {
    "\(count) \(count == 1 ? "session" : "sessions")"
}

extension AgentBoard.Session {
    var tint: Color {
        switch record.agentID {
        case ClaudeCodeAgent.id: ArtelTheme.coral
        case CodexAgent.id: ArtelTheme.sky
        case KimiCodeAgent.id: ArtelTheme.accent
        case AntigravityAgent.id: ArtelTheme.emerald
        case GeminiAgent.id: ArtelTheme.violet
        default: ProjectPalette.color(record.agentID.utf8.reduce(0) { $0 + Int($1) })
        }
    }

    var symbol: String {
        if let agentIcon { return agentIcon }
        switch record.agentID {
        case ClaudeCodeAgent.id: return "sun.max.fill"
        case CodexAgent.id: return "chevron.left.forwardslash.chevron.right"
        case KimiCodeAgent.id: return "moon.stars.fill"
        case AntigravityAgent.id: return "triangle"
        case GeminiAgent.id: return "sparkle"
        default: return "cpu"
        }
    }
}

private extension AgentBoard.State {
    var title: String {
        switch self {
        case .inProgress: "In progress"
        case .needsYou: "Needs you"
        case .ready: "Ready"
        case .finished: "Finished"
        }
    }

    var symbol: String {
        switch self {
        case .inProgress: "bolt.fill"
        case .needsYou: "tray.full.fill"
        case .ready: "circle.dashed"
        case .finished: "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .inProgress: ArtelTheme.accent
        case .needsYou: ArtelTheme.crimson
        case .ready: ArtelTheme.sky
        case .finished: ArtelTheme.emerald
        }
    }
}

private struct BoardDiagram: View {
    let board: AgentBoard
    @State private var hovered: AgentBoard.Node?
    @FocusState private var focused: AgentBoard.Node?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var highlight: AgentBoard.Node? { hovered ?? focused }
    private let spacing = BoardConnections.spacing

    var body: some View {
        GeometryReader { geo in
            let longest = max(board.agents.count, board.projects.count, board.states.count)
            let width = min(max(1120, CGFloat(longest) * 200), max(1, geo.size.width - 48))
            let columns = max(1, Int((width + spacing) / (170 + spacing)))
            let compact = width < 570 || longest > columns
            ScrollView {
                VStack(spacing: compact ? 24 : 0) {
                    row("Agents", board.agents, columns, compact)
                    if !compact {
                        BoardConnections(from: board.agents, to: board.projects, highlight: highlight)
                    }
                    row("Projects", board.projects, columns, compact)
                    if !compact {
                        BoardConnections(from: board.projects, to: board.states, highlight: highlight)
                    }
                    row("Session status", board.states, columns, compact)
                }
                .frame(width: width)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func row(_ title: String, _ cards: [AgentBoard.Card], _ columns: Int, _ compact: Bool) -> some View {
        let rows = max(1, (cards.count + columns - 1) / columns)
        let count = (cards.count + rows - 1) / rows
        return VStack(alignment: .leading, spacing: 8) {
            if compact {
                Text(title).font(.headline).foregroundStyle(ArtelTheme.muted)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: count), spacing: spacing) {
                ForEach(cards) { card in
                    let related = highlight.map { node in card.sessions.contains { $0.touches(node) } } ?? true
                    BoardCard(card: card, highlighted: highlight == card.id)
                        .focused($focused, equals: card.id)
                        .onHover { inside in
                            if inside { hovered = card.id }
                            else if hovered == card.id { hovered = nil }
                        }
                        .onDisappear { if hovered == card.id { hovered = nil } }
                        .opacity(related ? 1 : contrast == .increased ? 0.75 : 0.4)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: related)
                }
            }
        }
        .frame(maxWidth: compact ? .infinity : CGFloat(count) * (BoardConnections.maxCardWidth + spacing) - spacing)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct BoardCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showSessions = false
    let card: AgentBoard.Card
    let highlighted: Bool

    private var session: AgentBoard.Session { card.featured }
    private var needsReview: Bool { session.activity.needsAttention }
    private var title: String {
        switch card.id {
        case .agent: session.agentName
        case .project: session.project.name
        case .state(let state): state.title
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                if card.sessions.count == 1 {
                    model.focus(session.id)
                } else {
                    showSessions.toggle()
                }
            } label: {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(card.sessions.count == 1 ? "Open session" : "Show sessions")
            .adelPopover(isPresented: $showSessions) {
                BoardSessionList(card: card, title: title)
            }
            if case .project = card.id, needsReview {
                Button("Review") { model.focus(session.id) }
                    .buttonStyle(WindowButtonStyle(prominent: true))
                    .controlSize(.small)
                    .accessibilityLabel("Review \(session.agentName) in \(title)")
                    .help("Open \(session.record.name)")
                    .padding(9)
            }
        }
        .lineLimit(1)
        .background(ArtelTheme.surface)
        .windowBorder(border)
    }

    private var border: Color {
        if highlighted || showSessions { return session.tint }
        if case .project = card.id, needsReview { return ArtelTheme.crimson.opacity(0.6) }
        return contrast == .increased ? ArtelTheme.hairlineHighContrast : ArtelTheme.hairlineStrong
    }

    @ViewBuilder private var content: some View {
        switch card.id {
        case .agent:
            HStack(spacing: 10) {
                AgentIconView(icon: session.symbol, size: 18)
                    .foregroundStyle(session.tint)
                    .accessibilityHidden(true)
                heading(sessionCount(card.sessions.count))
                Circle()
                    .fill(needsReview ? ArtelTheme.crimson : session.state == .inProgress ? ArtelTheme.emerald : ArtelTheme.muted.opacity(0.45))
                    .frame(width: 7, height: 7)
                    .accessibilityLabel(session.activity.title)
            }
        case .project:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    ProjectBadge(project: session.project, size: 21)
                    heading(needsReview ? "Needs you" : session.activity.title.capitalized, alert: needsReview)
                    if needsReview {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(ArtelTheme.crimson)
                            .accessibilityHidden(true)
                    }
                }
                BoardActivity(session: session)
                sessionStrip
                Text(sessionCount(card.sessions.count))
                    .font(.callout)
                    .foregroundStyle(ArtelTheme.muted)
                    .frame(height: 17)
                    .padding(.trailing, needsReview ? 60 : 0)
            }
        case .state(let state):
            HStack(spacing: 10) {
                Image(systemName: state.symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(state.tint)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                heading(sessionCount(card.sessions.count))
            }
        }
    }

    private func heading(_ subtitle: String, alert: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).fontWeight(.semibold).help(title)
            Text(subtitle).font(.callout).foregroundStyle(alert ? ArtelTheme.crimson : ArtelTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionStrip: some View {
        HStack(spacing: 3) {
            ForEach((0..<14).reversed(), id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < card.sessions.count ? card.sessions[index].tint.opacity(0.8) : ArtelTheme.hairline)
            }
        }
        .frame(height: 13)
        .help("Recent sessions by agent, newest on the right")
        .accessibilityHidden(true)
    }
}

private struct BoardActivity: View {
    @Environment(AppModel.self) private var model
    let session: AgentBoard.Session

    var body: some View {
        let status = model.status(session.id)
        let alert = status.activity.needsAttention
        let update = alert ? status.pendingToolSummary ?? status.message
            : status.activity == .working ? status.detail : status.message
        let text = update.flatMap { $0.isEmpty ? nil : $0 } ?? session.record.name
        VStack(alignment: .leading, spacing: 5) {
            Text(session.agentName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(alert ? ArtelTheme.crimson : session.tint)
            Text(text)
                .font(.callout)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .help(text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(alert ? ArtelTheme.crimson.opacity(0.07) : ArtelTheme.surfaceElevated)
        .windowBorder(alert ? ArtelTheme.crimson.opacity(0.28) : ArtelTheme.hairline, radius: 7)
    }
}

private struct BoardSessionList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let card: AgentBoard.Card
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).lineLimit(1)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(card.sessions) { session in
                        Button {
                            dismiss()
                            model.focus(session.id)
                        } label: {
                            HStack(spacing: 8) {
                                ProjectBadge(project: session.project, size: 16)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.record.name).fontWeight(.medium)
                                    Text("\(session.project.name) · \(session.agentName)")
                                        .font(.caption).foregroundStyle(ArtelTheme.muted)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: session.activity.symbol)
                                    .foregroundStyle(session.activity.color)
                                    .accessibilityLabel(session.activity.title)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .lineLimit(1)
                        }
                        .buttonStyle(WindowButtonStyle())
                        .help("\(session.record.name) · \(session.activity.title)")
                    }
                }
                .padding(4)
            }
            .frame(height: CGFloat(min(6, card.sessions.count)) * 48 + 4)
        }
        .padding(12)
        .frame(width: 340)
    }
}
