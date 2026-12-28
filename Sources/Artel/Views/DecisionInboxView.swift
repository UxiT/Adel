import ArtelCore
import SwiftUI

struct DecisionInboxButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let waiting = model.attentionSessions
        if !waiting.isEmpty {
            HStack(spacing: 2) {
                Button { model.focusNextAttention() } label: {
                    HStack(spacing: 6) {
                        Label("\(waiting.count) waiting", systemImage: "tray")
                            .foregroundStyle(ArtelTheme.amber)
                        Text("⌘J").font(.caption).foregroundStyle(ArtelTheme.muted)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(ArtelTheme.hover)
                    }
                }
                .buttonStyle(.plain)
                .help("Next waiting session (⌘J)")
                Button { model.showDecisionInbox.toggle() } label: {
                    Label("Decision Inbox", systemImage: model.showDecisionInbox ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 22, on: model.showDecisionInbox))
                .help(model.showDecisionInbox ? "Hide Decision Inbox" : "Show Decision Inbox")
            }
            .font(.system(size: 12))
            .fixedSize()
        }
    }
}

struct DecisionInboxBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.showDecisionInbox, !model.attentionSessions.isEmpty {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.attentionSessions) { record in
                        ApprovalCard(record: record, presentation: .inbox)
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 230)
            .background(ArtelTheme.sidebar)
            Divider()
        }
    }
}

struct ApprovalCard: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    enum Presentation { case inbox, inset, compact, badge }
    let presentation: Presentation
    private var inPane: Bool { presentation != .inbox }
    private var inset: Bool { presentation == .inset }
    @FocusState private var replying: Bool
    @State private var replyText = ""

    var body: some View {
        let status = model.status(record.id)
        if presentation == .badge {
            Button { model.toggleExpanded(record.id) } label: {
                HStack(spacing: 6) {
                    RiskBadge.forStatus(status)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(ArtelTheme.surfaceSubtle)
            }
            .buttonStyle(.plain)
            .help("Expand to review")
        } else {
            card(status)
        }
    }

    private func card(_ status: SessionStatus) -> some View {
        let project = model.project(record.projectID)
        let color = status.attentionColor

        return VStack(alignment: .leading, spacing: inPane ? 6 : 8) {
            if !inPane {
                HStack(spacing: 6) {
                    ProjectBadge(project: project, size: 13)
                    Text(model.task(for: record).map { "\($0.taskID) · \($0.title)" } ?? record.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    RiskBadge.forStatus(status)
                    SinceText(date: status.since)
                        .fixedSize()
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Focus") { model.focus(record.id) }
                        .buttonStyle(WindowButtonStyle())
                        .controlSize(.small)
                        .fixedSize()
                }
            }

            switch status.activity {
            case .waitingPermission:
                permissionBody(status: status)
            case .waitingInput:
                inputBody(status: status)
            case .error:
                errorBody(status: status)
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, inset ? 17 : 10)
        .padding(.vertical, inset ? 15 : (inPane ? 7 : 9))
        .background(color.opacity(inPane ? 0.045 : 0))
        .background(inset ? ArtelTheme.workspace : ArtelTheme.paneHeader)
        .overlay(alignment: .top) {
            if inPane { Rectangle().fill(color.opacity(0.45)).frame(height: 1) }
        }
        .clipped()
        .overlay {
            if !inPane {
                Rectangle()
                    .strokeBorder(color.opacity(0.38), lineWidth: 1)
            }
        }
        .overlay(alignment: .bottom) {
            if presentation == .compact {
                Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
            }
        }
    }

    @ViewBuilder private func permissionBody(status: SessionStatus) -> some View {
        let command = status.pendingToolSummary ?? status.message ?? "Permission required"
        if inset {
            VStack(alignment: .leading, spacing: 12) {
                let agent = model.agent(for: record).displayName
                let tool = status.pendingToolName ?? "this tool"
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.shield").foregroundStyle(status.attentionColor)
                    Text("Allow \(agent) to use \(tool)?")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    if status.pendingRisk != .medium { RiskBadge.forStatus(status) }
                    Spacer(minLength: 4)
                    dismissButton
                }
                Text(command)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(3)
                    .help(command)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Allow") { model.approvePermission(record.id) }
                        .buttonStyle(WindowButtonStyle(prominent: true))
                        .help("Allow (Return)")
                    Button("Deny") { model.denyPermission(record.id) }
                        .help("Deny (Esc)")
                }
                .buttonStyle(WindowButtonStyle())
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            compactPermission(status: status, command: command)
        }
    }

    private func compactPermission(status: SessionStatus, command: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if inPane { RiskBadge.forStatus(status) }
                if let tool = status.pendingToolName, !tool.isEmpty {
                    Text(tool)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(tool)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                }
                Text(command)
                    .help(command)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ArtelTheme.muted)
                    .lineLimit(inPane ? 2 : nil)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(ArtelTheme.surfaceSubtle)
            .hairlineBorder(ArtelTheme.hairline)

            HStack(spacing: WindowMetrics.toolSpacing) {
                Button { model.approvePermission(record.id) } label: {
                    Label("Allow ⏎", systemImage: "checkmark")
                }
                .buttonStyle(WindowButtonStyle(prominent: true))
                .help("Allow (Return)")
                Button { model.denyPermission(record.id) } label: {
                    Label("Deny ⎋", systemImage: "xmark")
                }
                .help("Deny (Esc)")
                if !inPane {
                    Button("Open Terminal") { model.focus(record.id) }
                }
                Spacer(minLength: 0)
                dismissButton
            }
            .font(WindowMetrics.metadata)
            .controlSize(.small)
            .buttonStyle(WindowButtonStyle())
        }
    }

    private var dismissButton: some View {
        Button { model.dismissAttention(record.id) } label: {
            Label("Dismiss", systemImage: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ArtelTheme.muted)
        }
        .buttonStyle(IconButtonStyle(size: WindowMetrics.compactHeight))
        .help("Dismiss without sending a key to the terminal")
    }

    private func inputBody(status: SessionStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                if inPane { RiskBadge.forStatus(status) }
                Text(MessageLine.compact(status.message ?? "The agent is waiting for input"))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(inPane ? 3 : nil)
                    .help(status.message ?? "")
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.dismissAttention(record.id) } label: {
                    Label("Mark as seen", systemImage: "checkmark.circle")
                        .foregroundStyle(ArtelTheme.muted)
                }
                .buttonStyle(IconButtonStyle(size: WindowMetrics.compactHeight))
                .help("Mark as seen (dismiss attention indicator)")
            }

            HStack(spacing: 6) {
                TextField("Quick reply…", text: $replyText)
                    .textFieldStyle(WindowFieldStyle(focused: replying, compact: true))
                    .font(.callout)
                    .focused($replying)
                    .onSubmit(submitReply)
                Button("Send", action: submitReply)
                    .buttonStyle(WindowButtonStyle(prominent: true))
                    .controlSize(.small)
                .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func errorBody(status: SessionStatus) -> some View {
        HStack(spacing: 8) {
            if inPane { RiskBadge.forStatus(status) }
            Text(MessageLine.compact(status.message ?? "API error"))
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Relaunch") { model.relaunch(record) }
                .buttonStyle(WindowButtonStyle())
                .controlSize(.small)
        }
    }

    private func submitReply() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.sendQuickReply(text, to: record.id)
        replyText = ""
    }
}
