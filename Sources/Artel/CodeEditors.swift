import ArtelCore
import AppKit
import SwiftUI

struct EditorApp: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    var bundleID: String
    var name: String
    var url: URL
    var version: String
    var isJetBrains: Bool { JetBrainsIDE.isCodeEditor(bundleID) }
}

enum CodeEditors {
    static let knownOthers: [String: String] = [
        "com.microsoft.VSCode": "Visual Studio Code",
        "com.todesktop.230313mzl4w4u92": "Cursor",
        "dev.zed.Zed": "Zed",
        "com.apple.dt.Xcode": "Xcode",
        "com.sublimetext.4": "Sublime Text",
        "com.panic.Nova": "Nova",
        "com.exafunction.windsurf": "Windsurf",
    ]

    private struct CacheEntry {
        var apps: [EditorApp]
        var timestamp: TimeInterval
    }

    private static let cacheLock = NSLock()
    private static var cache: CacheEntry?
    private static var inFlightScan: Task<[EditorApp], Never>?
    private static var inFlightID: UInt64 = 0
    private static let cacheTTL: TimeInterval = 60

    static var cachedInstalled: [EditorApp]? {
        cacheLock.withLock { cache?.apps }
    }

    private static func freshCached(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [EditorApp]? {
        cacheLock.withLock {
            guard let entry = cache, now - entry.timestamp < cacheTTL else { return nil }
            return entry.apps
        }
    }

    private static func storeCache(_ apps: [EditorApp]) {
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.withLock {
            cache = CacheEntry(apps: apps, timestamp: now)
        }
    }

    static func installed(forceRefresh: Bool = false) -> [EditorApp] {
        if !forceRefresh, let fresh = freshCached() {
            return fresh
        }
        let result = scanInstalled()
        storeCache(result)
        return result
    }

    static func installedAsync(forceRefresh: Bool = false) async -> [EditorApp] {
        if !forceRefresh, let fresh = freshCached() {
            return fresh
        }
        let task: Task<[EditorApp], Never> = cacheLock.withLock {
            if !forceRefresh, let existing = inFlightScan {
                return existing
            }
            inFlightID &+= 1
            let scanID = inFlightID
            let t = Task.detached(priority: .userInitiated) {
                let result = scanInstalled()
                let now = ProcessInfo.processInfo.systemUptime
                cacheLock.withLock {
                    cache = CacheEntry(apps: result, timestamp: now)
                    if inFlightID == scanID {
                        inFlightScan = nil
                    }
                }
                return result
            }
            inFlightScan = t
            return t
        }
        return await task.value
    }

    private static func scanInstalled() -> [EditorApp] {
        var byID: [String: EditorApp] = [:]
        let fm = FileManager()
        let home = fm.homeDirectoryForCurrentUser
        let dirs = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"),
                    URL(fileURLWithPath: "/Applications/JetBrains Toolbox"), home.appendingPathComponent("Applications/JetBrains Toolbox")]
        var candidates: [URL] = []
        var seenPaths = Set<String>()
        func appendCandidate(_ url: URL) {
            let path = url.standardizedFileURL.path
            if seenPaths.insert(path).inserted {
                candidates.append(url)
            }
        }
        for d in dirs {
            let entries = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
            for url in entries where url.pathExtension == "app" {
                appendCandidate(url)
            }
        }
        for id in knownOthers.keys {
            for url in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id) {
                appendCandidate(url)
            }
        }
        for url in candidates {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
            guard JetBrainsIDE.isCodeEditor(id) || knownOthers[id] != nil else { continue }
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let name = JetBrainsIDE.codeEditors[id] ?? knownOthers[id] ?? url.deletingPathExtension().lastPathComponent
            let app = EditorApp(bundleID: id, name: name, url: url, version: version)
            if let existing = byID[id] {
                let order = existing.version.compare(version, options: .numeric)
                if order == .orderedDescending { continue }
                if order == .orderedSame && existing.url.lastPathComponent.count <= url.lastPathComponent.count { continue }
            }
            byID[id] = app
        }
        return byID.values.sorted { a, b in
            a.isJetBrains != b.isJetBrains ? a.isJetBrains : a.name < b.name
        }
    }

    static func open(_ urls: [URL], with app: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: config) { _, error in
            if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
        }
    }
}

struct EditorRequest: Identifiable {
    let id = UUID()
    var projectID: UUID
    var urls: [URL]
}

extension AppModel {
    func openInEditor(projectID: UUID, root: URL, files: [URL] = []) {
        guard let project = project(projectID) else { return }
        let urls = [root] + files
        let projectURL = project.url
        let configured = project.editorPath
        Task { @MainActor [weak self] in
            if let path = configured {
                let app = await Task.detached(priority: .userInitiated) {
                    FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path, isDirectory: true) : nil
                }.value
                if let app, self?.project(projectID)?.editorPath == configured {
                    CodeEditors.open(urls, with: app)
                    return
                }
            }
            let installed = await CodeEditors.installedAsync()
            let installedIDs = Set(installed.map(\.bundleID))
            let autoID = await Task.detached(priority: .userInitiated) {
                JetBrainsIDE.autoChoice(forProjectAt: projectURL, installed: installedIDs)
            }.value
            guard let self, var current = self.project(projectID) else { return }
            if current.editorPath != configured {
                self.openInEditor(projectID: projectID, root: root, files: files)
                return
            }
            if let autoID, let app = installed.first(where: { $0.bundleID == autoID }) {
                current.editorPath = app.url.path
                self.updateProject(current)
                CodeEditors.open(urls, with: app.url)
                return
            }
            self.editorRequest = EditorRequest(projectID: projectID, urls: urls)
        }
    }

    func chooseEditor(_ app: URL, for request: EditorRequest) {
        guard var project = project(request.projectID) else { return }
        project.editorPath = app.path
        updateProject(project)
        editorRequest = nil
        CodeEditors.open(request.urls, with: app)
    }

    func codeRoot(for task: ArtelTask) -> URL {
        if let wt = task.worktree, FileManager.default.fileExists(atPath: wt) { return URL(fileURLWithPath: wt) }
        return project(task.projectID)?.url ?? task.directory
    }
}

struct EditorChoiceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let request: EditorRequest
    @State private var apps: [EditorApp]
    @State private var selection: EditorApp?
    @State private var isLoading: Bool

    init(request: EditorRequest) {
        self.request = request
        let cached = CodeEditors.cachedInstalled
        _apps = State(initialValue: cached ?? [])
        _selection = State(initialValue: cached?.first)
        _isLoading = State(initialValue: cached == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Open Code With").font(.title3.bold())
            Text("Project “\(model.project(request.projectID)?.name ?? "")”. Your choice is remembered for this project; you can change it in Project Settings.")
                .font(.callout).foregroundStyle(.secondary)
            List(apps, selection: $selection) { app in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                        .resizable().frame(width: 24, height: 24)
                    Text(app.name)
                    Text(app.version).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if app.isJetBrains { Text("JetBrains").font(.caption2).foregroundStyle(.secondary) }
                }
                .tag(app)
            }
            .frame(height: 220)
            .overlay {
                if isLoading && apps.isEmpty {
                    ProgressView()
                } else if apps.isEmpty {
                    Text("No code editors found").foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Other App…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.application]
                    panel.prompt = "Choose"
                    if panel.runModal() == .OK, let url = panel.url { model.chooseEditor(url, for: request); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open") {
                    if let selection { model.chooseEditor(selection.url, for: request); dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task {
            let loaded = await CodeEditors.installedAsync()
            apps = loaded
            isLoading = false
            if selection == nil || !loaded.contains(where: { $0 == selection }) {
                selection = loaded.first
            }
        }
    }
}

struct EditorSettingRow: View {
    @Binding var editorPath: String?
    @State private var apps: [EditorApp] = CodeEditors.cachedInstalled ?? []

    var body: some View {
        var options = [WindowPicker<String?>.Option(value: nil, title: "Ask on First Open")]
        options += apps.map { .init(value: $0.url.path, title: $0.name + ($0.isJetBrains ? " · JetBrains" : "")) }
        if let editorPath, !apps.contains(where: { $0.url.path == editorPath }) {
            options.append(.init(value: editorPath, title: URL(fileURLWithPath: editorPath).deletingPathExtension().lastPathComponent))
        }
        return WindowPicker(title: "Code Editor", selection: $editorPath, options: options, showsLabel: true)
        .task {
            apps = await CodeEditors.installedAsync()
        }
    }
}
