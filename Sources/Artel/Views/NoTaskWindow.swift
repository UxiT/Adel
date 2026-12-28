import ArtelCore
import AppKit
import SwiftUI

struct NoTaskWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    let archiveID: String
    @State private var events: [HookEvent] = []
    @State private var files: [URL] = []
    @State private var selectedFile: URL?
    @State private var loadGeneration = 0
    @State private var refreshID = 0

    var body: some View {
        Group {
            if let archive = model.noTask(archiveID), let project = model.project(archive.projectID) {
                HSplitView {
                    overview(archive)
                        .frame(minWidth: 430, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)
                    filesPane(archive)
                        .frame(minWidth: 360, idealWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
                }
                .onAppear { load(archive) }
                .navigationTitle(archive.title)
                .toolbar {
                    TaskWindowHeader(project: project, title: "Session Archive", subtitle: "Kept for 7 days") {
                        Button {
                            refreshID += 1
                            load(archive)
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                        .help("Reload archive events and files")
                        Button { NSWorkspace.shared.open(archive.directory) } label: {
                            Label("Archive Folder", systemImage: "folder").labelStyle(.iconOnly)
                        }
                        .help("Open the archive folder in Finder")
                        Button { model.convertNoTask(archive) } label: {
                            Label("Add to Board", systemImage: "plus.square.on.square").labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(WindowButtonStyle(prominent: true))
                        .help("Create a numbered task, keeping the history and files")
                    }
                }
            } else {
                WindowEmptyState(title: "Session Archive Not Found", symbol: "archivebox",
                                 detail: "Archives of sessions without a task are kept for 7 days.") {
                    Button("Close Window") { dismissWindow(id: TaskWindowScene.id) }
                }
            }
        }
    }

    private func overview(_ archive: ArtelTask) -> some View {
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(archive.title).font(WindowMetrics.documentTitle)
                    Text("Updated \(archive.updated.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }

                section("First Prompt") {
                    if archive.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("The first prompt wasn't saved.").font(.callout).foregroundStyle(.secondary)
                    } else {
                        MarkdownPreview(text: archive.body.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }

                SessionOutputSummary(events: events, showRawLogsHint: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func filesPane(_ archive: ArtelTask) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Session Files · \(files.count)").font(.headline)
                Spacer()
            }
            .padding(12)
            Divider()
            List(selection: $selectedFile) {
                ForEach(files, id: \.self) { url in
                    Label(relativePath(url, archive: archive), systemImage: "doc.text")
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tag(url)
                        .contextMenu {
                            Button("Open") { NSWorkspace.shared.open(url) }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 150, idealHeight: 220, maxHeight: 280)
            Divider()
            SessionFilePreview(url: selectedFile, refreshID: refreshID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(ArtelTheme.sidebar)
    }

    private func load(_ archive: ArtelTask) {
        loadGeneration += 1
        let generation = loadGeneration
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> ([HookEvent], [URL]) in
                let loadedEvents = NoTaskStore.events(for: archive)
                let loadedFiles = NoTaskStore.files(for: archive)
                return (loadedEvents, loadedFiles)
            }.value
            guard generation == loadGeneration else { return }
            events = loaded.0
            files = loaded.1
            if selectedFile == nil || !loaded.1.contains(where: { $0 == selectedFile }) {
                selectedFile = loaded.1.first { $0.lastPathComponent == "task.md" } ?? loaded.1.first
            }
        }
    }

    private func relativePath(_ url: URL, archive: ArtelTask) -> String {
        url.path.replacingOccurrences(of: archive.directory.path + "/", with: "")
    }
}

struct SessionOutputSummary: View {
    let events: [HookEvent]
    var showRawLogsHint = false
    var onOpenLogs: (() -> Void)? = nil

    var body: some View {
        let replies = events.filter { $0.name == "Stop" }.compactMap { event in
            event.lastAssistantMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        let tools = events.filter { $0.name == "PreToolUse" }
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What Was Done").font(.headline)
                if let reply = replies.last {
                    if replies.count > 1 {
                        Text("Agent's last reply · replies in total: \(replies.count)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    MarkdownPreview(text: reply)
                } else {
                    Text(showRawLogsHint
                         ? "The text of the final reply wasn't saved in the agent's events. The available actions are listed below, and the full session files are on the right."
                         : "No final reply captured yet. Captured tool actions and logs appear as the session runs.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            if !tools.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Agent Actions · \(tools.count)").font(.headline)
                    ForEach(Array(tools.suffix(8).enumerated()), id: \.offset) { _, event in
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.caption).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.toolName ?? "Tool").font(.callout.weight(.medium))
                                if let summary = event.toolSummary {
                                    Text(summary).font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(3).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    if tools.count > 8 {
                        HStack(spacing: 8) {
                            Text("Showing the last 8 actions.")
                                .font(.caption).foregroundStyle(.tertiary)
                            if let onOpenLogs {
                                Button("View full logs") { onOpenLogs() }
                                    .buttonStyle(WindowLinkStyle())
                                    .font(.caption)
                            } else if showRawLogsHint {
                                Text("All events are in the JSONL file on the right.")
                                    .font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct SessionLogsBrowser: View {
    let files: [URL]
    let baseDirectory: URL
    var refreshID: Int = 0
    @State private var selectedFile: URL?

    var body: some View {
        HSplitView {
            List(selection: $selectedFile) {
                ForEach(files, id: \.self) { url in
                    Label(relativePath(url), systemImage: "doc.text")
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tag(url)
                        .contextMenu {
                            Button("Open") { NSWorkspace.shared.open(url) }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(minWidth: 180, idealWidth: 230, maxWidth: 320, maxHeight: .infinity)
            SessionFilePreview(url: selectedFile, refreshID: refreshID)
                .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { selectDefaultIfNeeded() }
        .onChange(of: files) { _, _ in selectDefaultIfNeeded() }
    }

    private func selectDefaultIfNeeded() {
        if let selected = selectedFile, files.contains(selected) { return }
        selectedFile = files.first { $0.lastPathComponent.hasSuffix("-events.jsonl") } ?? files.first
    }

    private func relativePath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: baseDirectory.path + "/", with: "")
    }
}

struct SessionFilePreview: View {
    let url: URL?
    var refreshID: Int = 0
    @State private var content = ""
    @State private var truncated = false
    @State private var loadGeneration = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(url?.lastPathComponent ?? "No file selected").font(.callout.weight(.medium)).lineLimit(1)
                Spacer()
                if let url {
                    Button { NSWorkspace.shared.open(url) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                        Label("Show in Finder", systemImage: "folder").labelStyle(.iconOnly)
                    }
                    .help("Show in Finder")
                }
            }
            .controlSize(.small)
            .padding(10)
            Divider()
            if url == nil {
                Text("Select a file above").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if truncated {
                        Text("Showing the first 1 MB of the file. Open it in another app to see all of it.")
                            .font(.caption)
                            .foregroundStyle(ArtelTheme.amber)
                            .padding(.horizontal, 12)
                            .padding(.top, 8)
                            .padding(.bottom, 4)
                    }
                    ReadOnlyLogTextView(text: content, font: AppFonts.shared.settings.code)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: url) { _, _ in load() }
        .onChange(of: refreshID) { _, _ in load() }
    }

    nonisolated private static func decodeUTF8Prefix(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        for drop in 1...min(3, data.count) {
            if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
        }
        return nil
    }

    private func load() {
        loadGeneration += 1
        let generation = loadGeneration
        guard let url else {
            content = ""
            truncated = false
            return
        }
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (String, Bool) in
                let limit = 1_000_000
                let handle = try? FileHandle(forReadingFrom: url)
                let data = handle?.readData(ofLength: limit) ?? Data()
                try? handle?.close()
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
                let isTruncated = size > UInt64(limit)
                var text = Self.decodeUTF8Prefix(data)
                    ?? "Text preview isn't available. Open the file in another app."
                if url.lastPathComponent == "task.md" {
                    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
                    if normalized.hasPrefix("---\n") {
                        let rest = normalized.dropFirst(4)
                        if let end = rest.range(of: "\n---\n")
                            ?? (rest.hasSuffix("\n---") ? rest.range(of: "\n---", options: .backwards) : nil) {
                            text = String(rest[end.upperBound...]).trimmingCharacters(in: .newlines)
                        }
                    }
                }
                return (text, isTruncated)
            }.value
            guard generation == loadGeneration else { return }
            content = result.0
            truncated = result.1
        }
    }
}

private struct ReadOnlyLogTextView: NSViewRepresentable {
    let text: String
    let font: FontChoice

    final class Coordinator {
        var lastText: String?
        var lastFont: FontChoice?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 160))
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        if let tv = scroll.documentView as? NSTextView {
            tv.drawsBackground = false
            tv.isEditable = false
            tv.isSelectable = true
            tv.isRichText = false
            tv.importsGraphics = false
            tv.usesFindBar = true
            tv.isIncrementalSearchingEnabled = true
            tv.isAutomaticLinkDetectionEnabled = false
            tv.isAutomaticDataDetectionEnabled = false
            tv.isAutomaticTextReplacementEnabled = false
            tv.isAutomaticQuoteSubstitutionEnabled = false
            tv.isAutomaticDashSubstitutionEnabled = false
            tv.isContinuousSpellCheckingEnabled = false
            tv.isGrammarCheckingEnabled = false
            tv.layoutManager?.allowsNonContiguousLayout = true
            tv.textContainerInset = NSSize(width: 12, height: 12)
            tv.textContainer?.lineFragmentPadding = 0
            tv.textColor = .textColor
            tv.font = font.nsFont(monospaced: true)
            tv.string = text
        }
        context.coordinator.lastText = text
        context.coordinator.lastFont = font
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        if context.coordinator.lastFont != font {
            tv.font = font.nsFont(monospaced: true)
            context.coordinator.lastFont = font
        }
        if context.coordinator.lastText != text {
            tv.string = text
            tv.scrollToBeginningOfDocument(nil)
            context.coordinator.lastText = text
        }
    }
}
