import ArtelCore
import AppKit
import SwiftUI

struct TaskDiffView: View {
    @Environment(AppModel.self) private var model
    private let task: ArtelTask?
    private let projectID: UUID
    private let directory: String?

    init(task: ArtelTask) {
        self.task = task
        self.projectID = task.projectID
        self.directory = nil
    }

    init(projectID: UUID, directory: String) {
        self.task = nil
        self.projectID = projectID
        self.directory = directory
    }

    private struct LoadedFileDiff: Identifiable, Sendable {
        var id: String { diff.id }
        let diff: FileDiff
        let parsed: ParsedPatch
    }

    @State private var loadedFiles: [LoadedFileDiff] = []
    @State private var summary = ChangeSummary(filesChanged: 0, added: 0, modified: 0, deleted: 0, renamed: 0, additions: 0, deletions: 0)
    @State private var resolvedRootURL: URL?
    @State private var error: String?
    @State private var loading = true
    @State private var expanded: Set<String> = []
    @State private var loadGeneration = 0

    private var allExpanded: Bool {
        !loadedFiles.isEmpty && expanded.count == loadedFiles.count
    }

    private var scopeLabel: String {
        if let branch = task?.branch {
            return branch
        }
        return "Working Tree"
    }

    var body: some View {
        let rootURL = resolvedRootURL ?? directory.map { URL(fileURLWithPath: $0) } ?? model.project(projectID)?.url
        VStack(alignment: .leading, spacing: 10) {
            ChangeSummaryCard(
                summary: summary,
                loading: loading,
                scopeLabel: scopeLabel,
                allExpanded: allExpanded,
                onRefresh: { Task { await load() } },
                onToggleExpandAll: toggleExpandAll,
                onCopySummary: copySummary
            )
            if let error {
                Text(error).font(.caption).foregroundStyle(ArtelTheme.crimson).textSelection(.enabled)
            }
            if loadedFiles.isEmpty && !loading && error == nil {
                Text("No uncommitted or branch changes found.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(loadedFiles) { item in
                            fileSection(item, rootURL: rootURL)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(12)
        .task { await load() }
    }

    private func fileSection(_ item: LoadedFileDiff, rootURL: URL?) -> some View {
        let f = item.diff
        let isOpen = expanded.contains(f.path)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if isOpen { expanded.remove(f.path) } else { expanded.insert(f.path) }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 10)
                        Text(kindLetter(f.kind))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(kindColor(f.kind))
                            .frame(width: 16, height: 16)
                            .background(RoundedRectangle(cornerRadius: 4).fill(kindColor(f.kind).opacity(0.14)))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(kindColor(f.kind).opacity(0.32), lineWidth: 1))
                        Text(f.path)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(f.path)
                        Spacer(minLength: 6)
                        miniDiffBar(additions: f.additions, deletions: f.deletions)
                        Text("+\(f.additions)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ArtelTheme.emerald)
                            .fixedSize()
                        Text("−\(f.deletions)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ArtelTheme.crimson)
                            .fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let task {
                    DiffFileFeedbackButton(task: task, filePath: f.path)
                }

                if f.kind != .deleted, let root = rootURL {
                    Button {
                        model.openInEditor(projectID: projectID, root: root,
                                           files: [root.appendingPathComponent(f.path)])
                    } label: {
                        Label("Open in Code Editor", systemImage: "arrow.up.forward.square")
                    }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("Open in code editor")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(ArtelTheme.surfaceElevated)

            if isOpen {
                Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
                PatchText(parsed: item.parsed)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ArtelTheme.hairline, lineWidth: 1))
    }

    private func miniDiffBar(additions: Int, deletions: Int) -> some View {
        let total = additions + deletions
        let blocks = 5
        let addBlocks = total == 0 ? 0 : Int((Double(additions) / Double(total) * Double(blocks)).rounded())
        return HStack(spacing: 1.5) {
            ForEach(0..<blocks, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(total == 0 ? ArtelTheme.hairlineStrong
                          : index < addBlocks ? ArtelTheme.emerald : ArtelTheme.crimson)
                    .frame(width: 4, height: 6)
            }
        }
    }

    private func toggleExpandAll() {
        if allExpanded {
            expanded.removeAll()
        } else {
            expanded = Set(loadedFiles.map(\.diff.path))
        }
    }

    private func copySummary() {
        let s = summary
        var lines = ["\(scopeLabel): \(s.filesChanged) files (+\(s.additions) −\(s.deletions))"]
        for item in loadedFiles {
            let f = item.diff
            lines.append("  \(kindLetter(f.kind)) \(f.path) (+\(f.additions) −\(f.deletions))")
        }
        copyToPasteboard(lines.joined(separator: "\n"))
    }

    private func load() async {
        guard let git = model.git, let project = model.project(projectID) else {
            loading = false
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        loading = true
        let wt = task?.worktree
        let repoPath = directory ?? project.path
        let base = model.baseBranch(for: project)

        let result: Result<([LoadedFileDiff], ChangeSummary, URL), Error> = await Task.detached(priority: .userInitiated) {
            Result {
                let hasWorktree = wt.map { FileManager.default.fileExists(atPath: $0) } ?? false
                let diffs: [FileDiff]
                let ahead: Int
                let rootURL: URL
                if hasWorktree, let wt {
                    diffs = try git.taskDiff(worktree: wt, base: base)
                    ahead = git.commitsAhead(in: wt, base: base)
                    rootURL = URL(fileURLWithPath: wt)
                } else {
                    diffs = try git.workingDiff(repo: repoPath)
                    ahead = 0
                    rootURL = URL(fileURLWithPath: repoPath)
                }
                let parsed = diffs.map { LoadedFileDiff(diff: $0, parsed: ParsedPatch.parse($0.patch)) }
                let summary = ChangeSummary.from(diffs, commitsAhead: ahead)
                return (parsed, summary, rootURL)
            }
        }.value

        guard generation == loadGeneration else { return }
        loading = false
        switch result {
        case .success(let (items, computedSummary, rootURL)):
            loadedFiles = items
            summary = computedSummary
            resolvedRootURL = rootURL
            error = nil
            if expanded.isEmpty, items.count <= 3 { expanded = Set(items.map(\.diff.path)) }
        case .failure(let e):
            error = e.localizedDescription
        }
    }

    private func kindLetter(_ k: FileDiff.Kind) -> String {
        switch k { case .added: "A"; case .modified: "M"; case .deleted: "D"; case .renamed: "R" }
    }

    private func kindColor(_ k: FileDiff.Kind) -> Color {
        switch k {
        case .added: ArtelTheme.emerald
        case .modified: ArtelTheme.amber
        case .deleted: ArtelTheme.crimson
        case .renamed: ArtelTheme.sky
        }
    }
}

private struct DiffFileFeedbackButton: View {
    @Environment(AppModel.self) private var model
    let task: ArtelTask
    let filePath: String
    @State private var showingPopover = false
    @State private var feedbackText = ""

    var body: some View {
        if model.activeSession(for: task) != nil {
            Button {
                feedbackText = ""
                showingPopover = true
            } label: {
                Label("Ask Agent…", systemImage: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ArtelTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(ArtelTheme.accent.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(ArtelTheme.accent.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Send feedback about this file to the active agent session")
            .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Feedback on")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(filePath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    TextEditor(text: $feedbackText)
                        .font(.system(size: 12))
                        .frame(minHeight: 72, maxHeight: 120)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(ArtelTheme.surfaceSubtle))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ArtelTheme.hairlineStrong, lineWidth: 1))
                    HStack {
                        Spacer()
                        Button("Cancel") { showingPopover = false }
                            .keyboardShortcut(.cancelAction)
                        Button("Send to Agent") {
                            let comment = feedbackText
                            showingPopover = false
                            model.sendDiffFeedback(file: filePath, comment: comment, task: task)
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(12)
                .frame(width: 320)
                .background(ArtelTheme.surfaceElevated)
            }
        }
    }
}

struct ParsedPatch: Sendable {
    struct DiffLine: Identifiable, Sendable {
        let id: Int
        let oldLine: String
        let newLine: String
        let text: String
        let kind: Kind
        enum Kind: Sendable { case hunk, added, removed, context }
    }

    let lines: [DiffLine]
    let maxDigits: Int
    let longestLine: String

    private static let hunkRegex = try? NSRegularExpression(pattern: #"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@"#)

    static func parse(_ patch: String) -> ParsedPatch {
        let rawLines = patch.split(separator: "\n")
            .drop { !$0.hasPrefix("@@") }
        var out: [DiffLine] = []
        out.reserveCapacity(rawLines.count)
        var oldNum = 0
        var newNum = 0
        var maxDigits = 3
        var longestLine = ""
        var longestUTF16 = 0
        for (idx, sub) in rawLines.enumerated() {
            let line = String(sub)
            let utf16Count = line.utf16.count
            if utf16Count > longestUTF16 {
                longestUTF16 = utf16Count
                longestLine = line
            }
            if line.hasPrefix("@@") {
                if let re = Self.hunkRegex,
                   let match = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                   let oldRange = Range(match.range(at: 1), in: line),
                   let newRange = Range(match.range(at: 2), in: line) {
                    oldNum = Int(line[oldRange]) ?? 0
                    newNum = Int(line[newRange]) ?? 0
                }
                out.append(DiffLine(id: idx, oldLine: "··", newLine: "··", text: line, kind: .hunk))
            } else if line.hasPrefix("+") {
                let s = "\(newNum)"
                if s.count > maxDigits { maxDigits = s.count }
                out.append(DiffLine(id: idx, oldLine: "", newLine: s, text: line, kind: .added))
                newNum += 1
            } else if line.hasPrefix("-") {
                let s = "\(oldNum)"
                if s.count > maxDigits { maxDigits = s.count }
                out.append(DiffLine(id: idx, oldLine: s, newLine: "", text: line, kind: .removed))
                oldNum += 1
            } else if line.hasPrefix("\\") {
                out.append(DiffLine(id: idx, oldLine: "", newLine: "", text: line, kind: .context))
            } else {
                let oldStr = "\(oldNum)"
                let newStr = "\(newNum)"
                if oldStr.count > maxDigits { maxDigits = oldStr.count }
                if newStr.count > maxDigits { maxDigits = newStr.count }
                out.append(DiffLine(id: idx, oldLine: oldStr, newLine: newStr, text: line, kind: .context))
                oldNum += 1
                newNum += 1
            }
        }
        return ParsedPatch(lines: out, maxDigits: maxDigits, longestLine: longestLine)
    }
}

struct PatchText: View {
    private static let collapsedLineLimit = 600

    private let parsed: ParsedPatch
    @State private var viewportWidth: CGFloat = 0
    @State private var showAllLines = false

    init(patch: String) {
        self.parsed = ParsedPatch.parse(patch)
    }

    init(parsed: ParsedPatch) {
        self.parsed = parsed
    }

    var body: some View {
        let allLines = parsed.lines
        let isTruncated = !showAllLines && allLines.count > Self.collapsedLineLimit
        let visibleLines = isTruncated ? allLines.prefix(Self.collapsedLineLimit) : allLines[...]
        let font = AppFonts.shared.settings.code
        let codeFont = font.nsFont(monospaced: true)
        let sample = String(repeating: "0", count: parsed.maxDigits) as NSString
        let gutter = max(30, ceil(sample.size(withAttributes: [.font: codeFont]).width) + 6)
        let rowHeight = ceil(codeFont.ascender - codeFont.descender + codeFont.leading)
        let measuredWidth = ceil((parsed.longestLine as NSString).size(withAttributes: [.font: codeFont]).width) + 10
        let contentMinWidth = max(viewportWidth, measuredWidth)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                LazyVStack(spacing: 0) {
                    ForEach(visibleLines) { line in
                        HStack(spacing: 0) {
                            Text(line.oldLine)
                                .frame(width: gutter, alignment: .trailing)
                                .padding(.trailing, 6)
                            Text(line.newLine)
                                .frame(width: gutter, alignment: .trailing)
                                .padding(.trailing, 8)
                            Rectangle()
                                .fill(ArtelTheme.hairline)
                                .frame(width: 1)
                                .padding(.trailing, 8)
                        }
                        .frame(height: rowHeight)
                        .background(background(for: line.kind))
                    }
                }
                .foregroundStyle(ArtelTheme.muted)

                ScrollView(.horizontal) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visibleLines) { line in
                            Text(verbatim: line.text)
                                .foregroundStyle(line.kind == .hunk ? ArtelTheme.accent : .primary)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.trailing, 10)
                                .frame(minWidth: contentMinWidth, maxWidth: .infinity, alignment: .leading)
                                .frame(height: rowHeight)
                                .background(background(for: line.kind))
                        }
                    }
                    .textSelection(.enabled)
                }
                .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, width in
                    viewportWidth = width
                }
            }
            .font(font.font(monospaced: true))
            .lineLimit(1)
            .padding(.vertical, 4)
            .background(ArtelTheme.surface)

            if isTruncated {
                Rectangle().fill(ArtelTheme.hairline).frame(height: 1)
                HStack(spacing: 8) {
                    Text("Showing first \(Self.collapsedLineLimit) of \(allLines.count) lines.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Show all \(allLines.count) lines") {
                        showAllLines = true
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(ArtelTheme.surfaceSubtle)
            }
        }
    }

    private func background(for kind: ParsedPatch.DiffLine.Kind) -> Color {
        switch kind {
        case .hunk: ArtelTheme.accent.opacity(0.10)
        case .added: ArtelTheme.emerald.opacity(0.12)
        case .removed: ArtelTheme.crimson.opacity(0.12)
        case .context: .clear
        }
    }
}
