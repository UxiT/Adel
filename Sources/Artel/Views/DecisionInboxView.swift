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
                            .background(ArtelTheme.hover, in: RoundedRectangle(cornerRadius: 4))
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
        let topRadius: CGFloat = inPane ? 0 : 8
        let bottomRadius: CGFloat = inset ? 9 : topRadius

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
                        .fixedSize()
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(ArtelTheme.accent)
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
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: topRadius,
                                          bottomLeadingRadius: bottomRadius,
                                          bottomTrailingRadius: bottomRadius,
                                          topTrailingRadius: topRadius))
        .overlay {
            if !inPane {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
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
                    Button { model.dismissAttention(record.id) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss without sending a key to the terminal")
                }
                Text(command)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(3)
                    .help(command)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Allow") { model.approvePermission(record.id) }
                        .fontWeight(.semibold)
                        .foregroundStyle(ArtelTheme.workspace)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary))
                        .help("Allow (Return)")
                    Button("Deny") { model.denyPermission(record.id) }
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.hairlineStrong))
                        .help("Deny (Esc)")
                }
                .buttonStyle(OutlineButtonStyle())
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
            .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.surfaceSubtle))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.hairline, lineWidth: 1))

            HStack(spacing: 6) {
                Button { model.approvePermission(record.id) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                        Text("Allow ⏎")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ArtelTheme.emerald)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.emerald.opacity(0.14)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.emerald.opacity(0.38), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .fixedSize()

                Button { model.denyPermission(record.id) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        Text("Deny ⎋")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ArtelTheme.muted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.surfaceSubtle))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.hairlineStrong, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .fixedSize()

                if !inPane {
                    Button("Open Terminal") { model.focus(record.id) }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .padding(.horizontal, 6)
                }
                Spacer(minLength: 0)
                Button { model.dismissAttention(record.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Dismiss without sending a key to the terminal")
            }
        }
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
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Mark as seen (dismiss attention indicator)")
            }

            HStack(spacing: 6) {
                TextField("Quick reply…", text: $replyText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.surfaceSubtle))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(replying ? ArtelTheme.accent : ArtelTheme.hairlineStrong, lineWidth: 1))
                    .focused($replying)
                    .onSubmit(submitReply)

                Button(action: submitReply) {
                    Text("Send")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .secondary : ArtelTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.accent.opacity(0.14)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.accent.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ArtelTheme.crimson)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.crimson.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.crimson.opacity(0.35), lineWidth: 1))
                .buttonStyle(.plain)
        }
    }

    private func submitReply() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.sendQuickReply(text, to: record.id)
        replyText = ""
    }
}
