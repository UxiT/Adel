import ArtelCore
import AppKit
import SwiftUI

struct AppShortcut {
    let key: KeyEquivalent
    let modifiers: EventModifiers

    var display: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + String(key.character).uppercased()
    }
}

enum AppShortcuts {
    static let findSession = AppShortcut(key: "k", modifiers: [.command, .shift])
    static let newSessionWithoutTask = AppShortcut(key: "t", modifiers: [.command, .shift])
}

@main
struct AdelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @StateObject private var updater = Updater()

    var body: some Scene {
        Window("Adel", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1000, minHeight: 600)
                .task {
                    appDelegate.model = model
                    await model.bootstrap()
                    await DebugScript.run(model)
                }
        }
        .defaultSize(width: 1500, height: 900)
        .windowStyle(.hiddenTitleBar)
        .commands { AdelCommands(model: model, updater: updater) }

        Window("Task", id: TaskWindowScene.id) {
            TaskWindowScene()
                .windowControls()
                .environment(model)
        }
        .defaultSize(width: 1200, height: 820)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView()
                .windowControls()
                .environment(model)
                .frame(width: 680)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DebugSnapshot.startIfRequested()
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.model?.noteKeyWindow(window) }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.model?.taskWindowWillClose(window) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.shutdown() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, !model.dirtyDocuments.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(model.dirtyDocuments.count) \(model.dirtyDocuments.count == 1 ? "document" : "documents")?"
        alert.informativeText = "You have unsaved edits in task texts or documentation pages."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return model.saveAllDrafts() ? .terminateNow : .terminateCancel
        case .alertSecondButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }
}

struct AdelCommands: Commands {
    let model: AppModel
    let updater: Updater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if updater.isEnabled { CheckForUpdatesButton(updater: updater) }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Task…") { model.requestNewTask() }
                .keyboardShortcut("n")
                .disabled(model.state.projects.isEmpty)
            Button(model.repeatLastPaneTitle) { model.repeatLastPane() }
                .keyboardShortcut("t")
                .disabled(!model.canRepeatLastPane)
            Button("New Session or Terminal…") { model.requestNewSession() }
                .keyboardShortcut(AppShortcuts.newSessionWithoutTask.key, modifiers: AppShortcuts.newSessionWithoutTask.modifiers)
                .disabled(model.state.projects.isEmpty)
            Button("Add Project…") { ProjectPicker.present(model) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("New Tab") { model.addTab() }
                .keyboardShortcut("t", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .saveItem) {
            Button(model.closeCommandTitle) { model.closeCommand() }
                .keyboardShortcut("w")
                .disabled(model.closeCommandDisabled)
        }
        CommandGroup(replacing: .sidebar) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { i, section in
                Button(section.title) { model.section = section }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .option])
            }
            Divider()
            Button("Collapse / Expand Sidebar") {
                let key = "islands.panelVisible"
                UserDefaults.standard.set(!(UserDefaults.standard.object(forKey: key) as? Bool ?? true), forKey: key)
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
        CommandMenu("Tasks") {
            let validSelectedTask = model.selectedTask.flatMap { task in
                model.section != .tasks || model.taskFilter.matches(task) ? task : nil
            }
            let commitProject = model.focusedOrSelectedProjectID.flatMap(model.project)
            let canCommit = commitProject.map { model.isGitRepository($0) && $0.storeArtelInGit } ?? false
            Button("Search") { model.request(focus: .search) }
                .keyboardShortcut("f")
            Button("Launch Selected Task…") {
                if let task = validSelectedTask { model.requestLaunch(taskID: task.id, intoSession: nil) }
            }
            .keyboardShortcut("r")
            .disabled(validSelectedTask == nil)
            Button("Open Task") { if let task = validSelectedTask { model.openTask(task.id) } }
                .keyboardShortcut("o")
                .disabled(validSelectedTask == nil)
            Divider()
            Button("Commit Tasks (.artel)…") {
                if let project = commitProject { model.requestCommit(projectID: project.id) }
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(!canCommit)
        }
        CommandMenu("Workspace") {
            Button("Find Session…") {
                model.section = .workspace
                model.focusRequest = .sessionSearch
            }
            .keyboardShortcut(AppShortcuts.findSession.key, modifiers: AppShortcuts.findSession.modifiers)
            Button("Toggle Quick Terminal") { model.toggleTerminalPanel() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(model.section != .workspace || (model.selectedTab?.terminalPanel == nil && !model.canOpenTerminal))
            Button("Next Session Waiting for You") { model.focusNextAttention() }
                .keyboardShortcut("j")
                .disabled(model.attentionSessions.isEmpty)
            Button("Expand / Collapse") { model.toggleExpanded() }
                .keyboardShortcut(.return)
                .disabled(model.section != .workspace || (model.focusedSessionID == nil && model.state.expandedSessionID == nil) || model.mainWindow?.attachedSheet != nil || model.newTaskDraft != nil)
            Divider()
            Button("New Terminal") { model.splitWithTerminal(nil) }
                .keyboardShortcut("`", modifiers: .control)
                .disabled(!model.canOpenTerminal)
            Button("Split Right with Terminal") { model.splitWithTerminal(.horizontal) }
                .keyboardShortcut("d")
                .disabled(model.section != .workspace || !model.canOpenTerminal)
            Button("Split Down with Terminal") { model.splitWithTerminal(.vertical) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(model.section != .workspace || !model.canOpenTerminal)
            Button("Equalize Pane Sizes") { model.equalizePanes() }
                .disabled(model.section != .workspace)
            Menu("Focus Pane") {
                Button("Left") { model.focusPane(.left) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Right") { model.focusPane(.right) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Up") { model.focusPane(.up) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("Down") { model.focusPane(.down) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            }
            .disabled(model.section != .workspace)
            Divider()
            ForEach(0..<9) { i in
                Button("Session \(i + 1)") { model.focus(index: i) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button("Stop Session…") { model.requestStopSession() }
                .keyboardShortcut(".")
                .disabled(model.focusedSessionID == nil && model.state.expandedSessionID == nil)
        }
    }
}

enum ProjectPicker {
    @MainActor static func present(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        panel.message = "Choose a project folder"
        if panel.runModal() == .OK, let url = panel.url { model.addProject(at: url) }
    }
}
