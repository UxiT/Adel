import ArtelCore
import AppKit
import SwiftUI

struct UsageMeterBar: View {
    let percent: Double
    var tint: Color?
    var height: CGFloat = 4

    private var clamped: Double { min(100, max(0, percent)) }

    private var resolvedTint: Color {
        if let tint { return tint }
        if clamped >= 85 { return ArtelTheme.crimson }
        if clamped >= 65 { return ArtelTheme.amber }
        return ArtelTheme.emerald
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ArtelTheme.hairlineStrong.opacity(0.6))
                Capsule()
                    .fill(resolvedTint)
                    .frame(width: max(clamped > 0 ? height : 0, geo.size.width * clamped / 100))
            }
        }
        .frame(height: height)
    }
}

struct ThinkingStatusStrip: View {
    let detail: String?
    let recentTools: [ToolTraceEntry]
    let since: Date
    let inset: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.dotted").foregroundStyle(ArtelTheme.accent)
            Text(detail ?? "Thinking…")
                .lineLimit(1).truncationMode(.middle)
                .help(detail ?? "Thinking…")
            Spacer(minLength: 4)
            ForEach(recentTools.suffix(4)) { entry in
                Circle()
                    .fill(entry.failed ? ArtelTheme.crimson : ArtelTheme.muted.opacity(0.55))
                    .frame(width: 4, height: 4)
                    .help("\(entry.toolName)\(entry.summary.map { ": \($0)" } ?? "")")
            }
            SinceText(date: since).font(.caption).monospacedDigit().fixedSize()
        }
        .font(.system(size: inset ? 13 : 12, design: .monospaced))
        .foregroundStyle(inset ? ArtelTheme.workspaceSecondary : ArtelTheme.muted)
        .padding(.horizontal, inset ? 0 : 14)
        .frame(height: inset ? 46 : 34)
        .background(inset ? ArtelTheme.workspace : ArtelTheme.paneHeader)
        .overlay(alignment: .top) { Divider() }
    }
}

struct ContextMeterBadge: View {
    let usage: SessionContextUsage
    let modelName: String?
    @State private var showPopover = false

    private var tint: Color {
        if usage.usedPercent >= 85 { return ArtelTheme.crimson }
        if usage.usedPercent >= 65 { return ArtelTheme.amber }
        return ArtelTheme.muted
    }

    var body: some View {
        Button { showPopover.toggle() } label: {
            Text("\(Int(usage.usedPercent.rounded()))% context")
                .monospacedDigit().foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Context window: \(usage.formattedCompact)")
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Context Window")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text("\(Int(usage.usedPercent.rounded()))%")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(usage.usedPercent >= 65 ? tint : .primary)
                }
                UsageMeterBar(percent: usage.usedPercent, height: 6)
                VStack(alignment: .leading, spacing: 5) {
                    telemetryRow("Tokens", usage.formattedCompact)
                    telemetryRow("Turns", "\(usage.turns)")
                    if let modelName, !modelName.isEmpty {
                        telemetryRow("Model", modelName)
                    }
                }
                if usage.usedPercent >= 80 {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(ArtelTheme.amber)
                        Text("Consider running /compact or starting a fresh session.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.amber.opacity(0.10)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.amber.opacity(0.28), lineWidth: 1))
                }
            }
            .padding(12)
            .frame(width: 240)
            .background(ArtelTheme.surfaceElevated)
        }
    }

    private func telemetryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 11, design: .monospaced)).foregroundStyle(.primary)
        }
    }
}

struct RiskBadge: View {
    let text: String
    let color: Color

    static func forStatus(_ status: SessionStatus) -> RiskBadge {
        switch status.activity {
        case .waitingPermission:
            let risk = status.pendingRisk
            let color: Color = risk == .high ? ArtelTheme.crimson : risk == .medium ? ArtelTheme.amber : ArtelTheme.sky
            return RiskBadge(text: risk.label, color: color)
        case .waitingInput:
            return RiskBadge(text: "INPUT", color: ArtelTheme.coral)
        case .error:
            return RiskBadge(text: "ERROR", color: ArtelTheme.crimson)
        default:
            return RiskBadge(text: status.activity.title.uppercased(), color: status.activity.color)
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.32), lineWidth: 1))
            .fixedSize()
    }
}

struct ChangeSummaryCard: View {
    let summary: ChangeSummary
    let loading: Bool
    let scopeLabel: String
    let allExpanded: Bool
    let onRefresh: () -> Void
    let onToggleExpandAll: () -> Void
    let onCopySummary: () -> Void

    private var addFraction: CGFloat {
        let total = summary.additions + summary.deletions
        guard total > 0 else { return 0 }
        return CGFloat(summary.additions) / CGFloat(total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(ArtelTheme.accent)
                }
                Text(scopeLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(scopeLabel)
                if summary.commitsAhead > 0 {
                    Text("+\(summary.commitsAhead) \(summary.commitsAhead == 1 ? "commit" : "commits")")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ArtelTheme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(ArtelTheme.accent.opacity(0.12)))
                        .fixedSize()
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    Button(action: onToggleExpandAll) {
                        Label(allExpanded ? "Collapse All" : "Expand All",
                              systemImage: allExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .help(allExpanded ? "Collapse all files" : "Expand all files")
                    .disabled(summary.filesChanged == 0)

                    Button(action: onCopySummary) {
                        Label("Copy Summary", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .help("Copy diff summary")
                    .disabled(summary.filesChanged == 0)

                    Button(action: onRefresh) {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .help("Refresh changes")
                }
            }

            HStack(spacing: 10) {
                Text("\(summary.filesChanged) \(summary.filesChanged == 1 ? "file" : "files")")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    Text("+\(summary.additions)")
                        .foregroundStyle(ArtelTheme.emerald)
                    Text("−\(summary.deletions)")
                        .foregroundStyle(ArtelTheme.crimson)
                }
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()

                GeometryReader { geo in
                    if summary.additions > 0 && summary.deletions > 0 {
                        let width = max(0, geo.size.width - 1)
                        let minimum = min(4, width / 2)
                        HStack(spacing: 1) {
                            Capsule().fill(ArtelTheme.emerald)
                                .frame(width: min(width - minimum, max(minimum, width * addFraction)))
                            Capsule().fill(ArtelTheme.crimson)
                        }
                    } else {
                        Capsule().fill(summary.additions > 0 ? ArtelTheme.emerald
                                       : summary.deletions > 0 ? ArtelTheme.crimson : ArtelTheme.hairlineStrong)
                    }
                }
                .frame(maxWidth: 110, maxHeight: 5)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    if summary.added > 0 { kindChip("+\(summary.added) A", ArtelTheme.emerald) }
                    if summary.modified > 0 { kindChip("~\(summary.modified) M", ArtelTheme.amber) }
                    if summary.deleted > 0 { kindChip("−\(summary.deleted) D", ArtelTheme.crimson) }
                    if summary.renamed > 0 { kindChip("→\(summary.renamed) R", ArtelTheme.sky) }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ArtelTheme.surfaceElevated))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ArtelTheme.hairline, lineWidth: 1))
    }

    private func kindChip(_ label: String, _ color: Color) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.25), lineWidth: 1))
            .fixedSize()
    }
}
