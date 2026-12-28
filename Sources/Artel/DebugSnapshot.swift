import ArtelCore
import AppKit
import WebKit

enum DebugSnapshot {
    static let enabled = !(ProcessInfo.processInfo.environment["ARTEL_SNAPSHOT"] ?? "").isEmpty

    @MainActor static func startIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["ARTEL_SNAPSHOT"], !path.isEmpty else { return }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { capture(to: URL(fileURLWithPath: path)) }
        }
    }

    @MainActor static func capture(to url: URL, window preferred: NSWindow? = nil) {
        let front = preferred ?? NSApp.orderedWindows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 && $0.sheetParent == nil })
        guard let window = front?.attachedSheet ?? front,
              let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext {
            drawTerminals(in: view, relativeTo: view, context: context)
        }
        let webs = webViews(in: view)
        guard !webs.isEmpty else {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        var images: [(NSRect, NSImage)] = []
        var left = webs.count
        for web in webs {
            let frame = web.convert(web.bounds, to: view)
            web.takeSnapshot(with: nil) { image, _ in
                MainActor.assumeIsolated {
                    if let image { images.append((frame, image)) }
                    left -= 1
                    guard left == 0 else { return }
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    for (frame, image) in images {
                        let y = view.isFlipped ? view.bounds.height - frame.maxY : frame.minY
                        image.draw(in: NSRect(x: frame.minX, y: y, width: frame.width, height: frame.height))
                    }
                    NSGraphicsContext.restoreGraphicsState()
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
    }

    @MainActor private static func drawTerminals(in view: NSView, relativeTo root: NSView, context: CGContext) {
        guard !view.isHidden else { return }
        if let terminal = view as? SessionTerminalView, let layer = terminal.layer {
            let frame = terminal.convert(terminal.bounds, to: root)
            context.saveGState()
            context.translateBy(x: frame.minX, y: root.isFlipped ? root.bounds.height - frame.maxY : frame.minY)
            context.clip(to: terminal.bounds)
            if let snapshot = terminal.snapshotImage(),
               let cgImage = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                context.draw(cgImage, in: terminal.bounds)
            } else {
                layer.render(in: context)
            }
            if let background = layer.backgroundColor {
                context.setBlendMode(.destinationOver)
                context.setFillColor(background)
                context.fill(terminal.bounds)
            }
            context.restoreGState()
        } else {
            for subview in view.subviews { drawTerminals(in: subview, relativeTo: root, context: context) }
        }
    }

    @MainActor static func webViews(in view: NSView) -> [WKWebView] {
        if let web = view as? WKWebView { return web.isHiddenOrHasHiddenAncestor ? [] : [web] }
        return view.subviews.flatMap(webViews)
    }
}

enum DebugScript {
    @MainActor static func run(_ model: AppModel) async {
        guard let json = ProcessInfo.processInfo.environment["ARTEL_DEBUG_SCRIPT"],
              let steps = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return }
        for step in steps {
            await perform(step, model)
        }
        log("script finished")
    }

    static func log(_ text: String) {
        guard let path = ProcessInfo.processInfo.environment["ARTEL_DEBUG_LOG"] else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    @MainActor static var menuObserver: Any?

    static func keyCode(_ key: String) -> UInt16 {
        let codes: [String: UInt16] = ["a": 0, "s": 1, "f": 3, "j": 38, "k": 40, "z": 6, "x": 7, "c": 8, "v": 9, "r": 15, "e": 14, "\r": 36, "\u{1b}": 53, "\u{7f}": 51,
                                      "1": 18, "2": 19, "3": 20, "4": 21,
                                      "t": 17, "w": 13, ".": 47, "[": 33, "\u{F700}": 126, "\u{F701}": 125]
        return codes[key.lowercased()] ?? 0
    }

    @MainActor static func task(_ model: AppModel, _ id: Any?) -> ArtelTask? {
        guard let id = id as? String else { return nil }
        return model.tasks.first { $0.taskID == id }
    }

    @MainActor static func poll(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return condition()
    }

    @MainActor static func perform(_ step: [String: Any], _ model: AppModel) async {
        let timeout = step["timeout"] as? Double ?? 180
        if let seconds = step["wait"] as? Double {
            try? await Task.sleep(for: .seconds(seconds))
        }
        if step["editors"] != nil {
            let apps = CodeEditors.installed()
            log("editors: " + apps.map { "\($0.name) \($0.version) [\($0.url.path)]" }.joined(separator: "; "))
            for p in model.state.projects {
                let auto = JetBrainsIDE.autoChoice(forProjectAt: p.url, installed: Set(apps.map(\.bundleID)))
                log("project \(p.name): auto = \(auto ?? "ask")")
            }
        }
        if let section = (step["section"] as? String).flatMap(AppSection.init(name:)) {
            model.section = section
            if let doc = step["doc"] as? String { model.docsPath = doc }
            log("section \(section.rawValue)")
        }
        if let index = step["builtInAgent"] as? Int, model.installedBuiltIns.indices.contains(index) {
            model.selectedAgentID = AppModel.builtInSelectionKey(model.installedBuiltIns[index].agentID)
        }
        if let index = step["customAgent"] as? Int, model.customAgents.indices.contains(index) {
            model.selectedAgentID = AppModel.customSelectionKey(model.customAgents[index].fileURL)
        }
        if let index = step["terminal"] as? Int, index >= 0, index < model.state.projects.count {
            let axis: SplitAxis? = switch step["split"] as? String {
            case "right": .horizontal
            case "down": .vertical
            default: nil
            }
            let id = model.startTerminal(project: model.state.projects[index], profileID: step["profile"] as? String,
                                         placement: PanePlacement(axis: axis))
            log("terminal \(id ?? "-") split \(axis?.rawValue ?? "auto")")
        }
        if let profile = step["terminalProfile"] as? String, let id = model.focusedSessionID {
            model.setTerminalProfile(profile, for: id)
            log("terminal \(id) profile \(profile)")
        }
        if let index = step["focusPane"] as? Int {
            model.focus(index: index)
            log("focusPane \(index) → \(model.focusedSessionID ?? "-")")
        }
        if let mode = step["appearance"] as? String {
            NSApp.appearance = NSAppearance(named: mode.lowercased() == "dark" ? .darkAqua : .aqua)
        }
        if let size = step["windowSize"] as? [Double], size.count == 2 {
            model.mainWindow?.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        if let index = step["tab"] as? Int, model.state.tabs.indices.contains(index) {
            model.selectTab(model.state.tabs[index].id)
        }
        if let expanded = step["inbox"] as? Bool { model.showDecisionInbox = expanded }
        if step["togglePanel"] as? Bool == true { model.toggleTerminalPanel() }
        if step["zoomPane"] as? Bool == true { model.toggleExpanded() }
        if step["dockTerminal"] as? Bool == true, let id = model.focusedSessionID, let record = model.record(id) {
            model.toggleQuickTerminalAssignment(record)
        }
        if step["layout"] as? Bool == true {
            let tab = model.selectedTabID
            log("layout \(model.paneIDs(inTab: tab)) \(model.layout(ofTab: tab).map { String(describing: $0) } ?? "nil")")
            log("focused \(model.focusedSessionID ?? "-") pending stop \(model.sessionToStop?.id ?? "-")")
        }
        if let dragging = step["draggingTask"] as? Bool {
            model.isDraggingTask = dragging
            log("draggingTask \(dragging)")
        }
        if let shot = step["snapshot"] as? String {
            let of = (step["of"] as? String).flatMap { which -> NSWindow? in
                switch which {
                case "task": return model.taskWindow
                case "main": return model.mainWindow
                case "settings": return NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true && $0.isVisible }
                default: return nil
                }
            }
            if let of {
                of.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1))
            }
            DebugSnapshot.capture(to: URL(fileURLWithPath: shot), window: of)
            let windows = NSApp.orderedWindows.filter(\.isVisible).map { "\($0.title)[\(Int($0.frame.width))]" }
            log("snapshot \((shot as NSString).lastPathComponent) · windows front→back: \(windows.joined(separator: ", "))")
        }
        if let t = task(model, step["open"]) {
            model.openTask(t.id)
            log("open \(t.taskID)")
        }
        if step["close"] != nil {
            model.openedTaskID = nil
            model.openedNoTaskID = nil
            model.newTaskDraft = nil
        }
        if step["closeTab"] != nil, let id = model.selectedTabID {
            model.requestCloseTab(id)
            log("closeTab \(id): confirmation = \(model.tabToClose != nil)")
        }
        if step["confirmCloseTab"] != nil, let tab = model.tabToClose {
            model.closeTab(tab.id)
            log("confirmCloseTab \(tab.id): tabs = \(model.state.tabs.count), sessions = \(model.state.sessions.count)")
        }
        if let id = step["openNoTask"] as? String, let archive = model.noTask(sessionID: id) {
            model.openNoTask(archive.id)
            log("openNoTask \(id)")
        }
        if let id = step["convertNoTask"] as? String {
            model.convertNoTask(sessionID: id)
            log("convertNoTask \(id)")
        }
        if let title = step["newTask"] as? String { model.requestNewTask(title: title) }
        if step["createTask"] != nil, let draft = model.newTaskDraft { model.createTask(draft) }
        if let edit = step["edit"] as? Bool, let id = model.docsProjectID, let project = model.project(id) {
            let key: DocumentKey
            if let t = task(model, step["task"]) { key = .task(t.id) } else if let path = model.docsPath { key = .projectFile(id, path) } else { return }
            if edit {
                let saved: String
                if case .task(let tid) = key { saved = model.task(tid)?.body ?? "" } else {
                    saved = (try? String(contentsOf: project.url.appendingPathComponent(model.docsPath ?? ""), encoding: .utf8)) ?? ""
                }
                model.beginEditing(key, saved: saved)
                if let text = step["text"] as? String { model.updateDraft(key, text: text) }
            } else {
                model.finishEditing(key)
            }
            log("edit \(edit) \(key.raw)")
        }
        if step["webText"] != nil {
            for window in NSApp.windows where window.isVisible {
                for web in DebugSnapshot.webViews(in: window.contentView?.superview ?? window.contentView ?? NSView()) {
                    let text = try? await web.evaluateJavaScript(
                        "document.body.innerText + ' | svg=' + document.querySelectorAll('svg').length + ' katex=' + document.querySelectorAll('.katex').length + ' excalidraw-official=' + document.querySelectorAll('.excalidraw-official').length + ' excalidraw-editor=' + document.querySelectorAll('.excalidraw').length") as? String
                    log("web text [\(window.title)] \(web.frame.size): \((text ?? "nil").replacingOccurrences(of: "\n", with: " ⏎ "))")
                }
            }
        }
        if let install = step["excalidraw"] as? Bool {
            let addon = ExcalidrawAddon.shared
            if install {
                addon.install()
                _ = await poll(timeout) { addon.state != .downloading }
            } else {
                addon.remove()
            }
            log("excalidraw addon: \(addon.state)")
        }
        if let key = step["key"] as? String, let window = NSApp.keyWindow ?? model.mainWindow {
            var flags: NSEvent.ModifierFlags = []
            for m in step["modifiers"] as? [String] ?? [] {
                switch m {
                case "cmd": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "option": flags.insert(.option)
                case "ctrl": flags.insert(.control)
                default: break
                }
            }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, characters: key,
                                                charactersIgnoringModifiers: key, isARepeat: false, keyCode: Self.keyCode(key)) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            let prefix = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
                + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
            log("key \(prefix)\(key) → first responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
        }
        if let point = step["stripClick"] as? [Double], point.count >= 2, let window = model.mainWindow {
            let types: [NSEvent.EventType] = point.count == 3 ? [.leftMouseDown, .leftMouseDragged, .leftMouseUp] : [.leftMouseDown, .leftMouseUp]
            for type in types {
                let x = type == .leftMouseDown || point.count == 2 ? point[0] : point[2]
                let location = NSPoint(x: x, y: window.frame.height - point[1])
                if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        if let point = step["rightClick"] as? [Double], point.count == 2, let window = model.mainWindow {
            if menuObserver == nil {
                menuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
                    guard let menu = note.object as? NSMenu else { return }
                    MainActor.assumeIsolated {
                        log("menu: " + menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { menu.cancelTracking() }
                    }
                }
            }
            let location = NSPoint(x: point[0], y: window.frame.height - point[1])
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            log("rightClick \(point) window \(window.frame) content \(window.contentView?.frame ?? .zero)")
        }
        if let script = step["webEval"] as? String {
            for window in NSApp.windows where window.isVisible {
                for web in DebugSnapshot.webViews(in: window.contentView?.superview ?? window.contentView ?? NSView()) {
                    let result = try? await web.evaluateJavaScript(script)
                    log("webEval [\(window.title)]: \(result.map { "\($0)" } ?? "nil")")
                }
            }
        }
        if let files = step["files"] as? Bool { model.showsProjectFiles = files }
        if let query = step["docsSearch"] as? String { model.docsSearch = query }
        if let i = step["project"] as? Int, i < model.state.projects.count {
            model.docsProjectID = model.state.projects[i].id
            model.docsPath = nil
        }
        if let which = step["front"] as? String {
            if let w = which == "task" ? model.taskWindow : model.mainWindow, w.isVisible { w.orderFrontRegardless() }
            log("front \(which)")
        }
        if step["settings"] != nil {
            model.debugOpenSettings += 1
            log("settings")
        }
        if let value = step["newSession"] {
            model.newSessionRequest = NewSessionRequest(projectID: model.state.projects.first?.id,
                                                        kind: value as? String == "terminal" ? .terminal : .agent)
        }
        if step["repeatLast"] != nil {
            model.repeatLastPane()
            log("repeatLast → \(model.state.sessions.map { "\($0.name) (\($0.kind.rawValue))" })")
        }
        if let path = step["addProject"] as? String {
            model.addProject(at: URL(fileURLWithPath: path, isDirectory: true))
            log("addProject \(path): \(model.pendingProject?.issues.map { "\($0)" } ?? ["added"])")
        }
        if step["completeProject"] != nil, let pending = model.pendingProject {
            model.completePendingProject(pending, claudeMD: nil, initGit: false)
            log("completeProject → \(model.state.projects.count) projects")
        }
        if let t = task(model, step["launchSheet"]) {
            model.requestLaunch(taskID: t.id, intoSession: nil)
            log("launchSheet \(t.taskID): \(model.taskLaunch != nil)")
        }
        if let i = step["projectSettings"] as? Int, i < model.state.projects.count {
            model.projectSettingsID = model.state.projects[i].id
        }
        if let i = step["commitSheet"] as? Int, model.state.projects.indices.contains(i) {
            let projectID = model.state.projects[i].id
            if step["repoChanges"] as? Bool == true {
                model.requestCommit(projectID: projectID)
            } else {
                let preview = TaskCommitPreview(taskDir: TaskStore.folderName, changes: [" M .artel/tasks/SHOP-1-demo/task.md"])
                model.commitRequest = CommitRequest(projectID: projectID, preview: preview, message: "artel: SHOP-1 → in-progress")
            }
        }
        if step["dismiss"] != nil {
            model.pendingProject = nil
            model.newSessionRequest = nil
            model.taskLaunch = nil
            model.projectSettingsID = nil
            model.commitRequest = nil
            model.doneRequest = nil
            model.errorMessage = nil
            for w in NSApp.windows where w.identifier?.rawValue.contains("Settings") == true { w.close() }
        }
        if let t = task(model, step["select"]) {
            model.selectedTaskID = t.id
        }
        if let t = task(model, step["launch"]) {
            let sessions = model.paneIDs(inTab: model.selectedTabID)
            let into = (step["into"] as? Int).flatMap { $0 < sessions.count ? sessions[$0] : nil }
            let worktree = step["worktree"] as? Bool ?? false
            model.launch(TaskLaunchRequest(taskID: t.id, sessionID: into), model: step["model"] as? String,
                         saveModel: true, clearContext: step["clear"] as? Bool ?? true, useWorktree: worktree)
            log("launch \(t.taskID)\(worktree ? " worktree" : "")")
            _ = await poll(30) { model.activeSession(for: t).map { model.status($0.id).activity == .working } ?? false }
        }
        if let id = step["waitStatus"] as? String, let target = (step["status"] as? String).flatMap(TaskStatus.init(stored:)) {
            let ok = await poll(timeout) { task(model, id)?.status == target }
            log("waitStatus \(id) \(target.rawValue): \(ok ? "ok" : "TIMEOUT, now \(task(model, id)?.status.rawValue ?? "?")")")
        }
        if let id = step["waitIdle"] as? String {
            try? await Task.sleep(for: .seconds(3))
            let ok = await poll(timeout) {
                guard let t = task(model, id), let s = model.sessions(for: t).first else { return false }
                return [.idle, .ready, .waitingInput, .exited].contains(model.status(s.id).activity)
            }
            log("waitIdle \(id): \(ok ? "ok" : "TIMEOUT")")
        }
        if let t = task(model, step["setStatus"]), let to = (step["to"] as? String).flatMap(TaskStatus.init(stored:)) {
            model.setStatus(t, to)
            log("status \(t.taskID) → \(task(model, t.taskID)?.status.rawValue ?? "?")")
        }
        if let t = task(model, step["done"]) {
            let remove = step["removeWorktree"] as? Bool ?? false
            model.closeTask(t, stopSessions: true, removeWorktree: remove, deleteBranch: remove && (step["deleteBranch"] as? Bool ?? false))
            log("done \(t.taskID) → \(task(model, t.taskID)?.status.rawValue ?? "?"), worktree \(task(model, t.taskID)?.worktree ?? "—")")
        }
    }
}
