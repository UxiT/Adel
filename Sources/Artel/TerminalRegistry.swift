import ArtelCore
import AppKit
import GhosttyTerminal
import GhosttyTheme
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum GhosttyConfigResolver {
    static let defaultFontFamily = NSFont(name: "SFMono-Regular", size: 12)?.familyName ?? "Menlo"

    struct ResolvedAppearance: Equatable {
        var configSource: TerminalController.ConfigSource
        var terminalConfiguration: TerminalConfiguration
        var theme: TerminalTheme
    }

    private struct UserConfigCache {
        var path: String?
        var timestamp: TimeInterval
    }

    private static let userConfigCacheLock = NSLock()
    private static var userConfigCache: UserConfigCache?
    private static let userConfigCacheTTL: TimeInterval = 5
    private static let userConfigCandidates: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            home + "/.config/ghostty/config",
            home + "/Library/Application Support/com.mitchellh.ghostty/config",
        ]
    }()

    private static let themesByName: [String: GhosttyThemeDefinition] = Dictionary(
        GhosttyThemeCatalog.allThemes.map { ($0.name, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    private static let hexColorCacheLock = NSLock()
    private static var hexColorCache: [String: NSColor] = [:]

    private static let builtIns: [TerminalProfile.Palette: (theme: TerminalTheme, background: NSColor)] = Dictionary(
        uniqueKeysWithValues: TerminalProfile.Palette.allCases.map { palette in
            let colors = palette.colors
            let theme = TerminalTheme(light: configuration(for: colors.light), dark: configuration(for: colors.dark))
            return (palette, (theme, palette.adaptiveColor(\.background)))
        }
    )

    static func theme(named name: String) -> GhosttyThemeDefinition? {
        themesByName[name]
    }

    static func invalidateUserConfigCache() {
        userConfigCacheLock.withLock {
            userConfigCache = nil
        }
    }

    static func userConfigPath() -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = userConfigCacheLock.withLock({ userConfigCache }),
           now - cached.timestamp < userConfigCacheTTL {
            return cached.path
        }
        let fm = FileManager.default
        var resolved: String?
        for path in userConfigCandidates {
            var isDir: ObjCBool = false
            if fm.isReadableFile(atPath: path), fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                resolved = path
                break
            }
        }
        userConfigCacheLock.withLock {
            userConfigCache = UserConfigCache(path: resolved, timestamp: now)
        }
        return resolved
    }

    static func color(fromHex hex: String) -> NSColor? {
        if let cached = hexColorCacheLock.withLock({ hexColorCache[hex] }) {
            return cached
        }
        let raw = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard raw.count >= 6, let value = UInt32(raw.prefix(6), radix: 16) else { return nil }
        let color = ArtelTheme.rgb(value)
        hexColorCacheLock.withLock { hexColorCache[hex] = color }
        return color
    }

    static var workspaceTheme: TerminalTheme { builtIns[.graphite]?.theme ?? .init() }

    private static func configuration(for colors: TerminalColors) -> TerminalConfiguration {
        func hex(_ value: UInt32) -> String { String(format: "#%06X", value) }
        return TerminalConfiguration { builder in
            builder.withBackground(hex(colors.background))
            builder.withForeground(hex(colors.foreground))
            builder.withCursorColor(hex(colors.foreground))
            builder.withCursorText(hex(colors.background))
            builder.withSelectionBackground(hex(colors.selection))
            builder.withMinimumContrast(3)
            for (index, color) in colors.ansi.enumerated() {
                builder.withPalette(index, color: hex(color))
            }
        }
    }

    static func resolveTheme(profile: TerminalProfile, isAgent: Bool, settings: AppSettings,
                             usingUserConfig: Bool) -> TerminalTheme {
        if isAgent {
            if let name = settings.agentThemeName, let def = theme(named: name) {
                return def.toTerminalTheme()
            }
            if usingUserConfig {
                return TerminalTheme(light: .init(), dark: .init())
            }
            return workspaceTheme
        }

        if let name = profile.themeName, let def = theme(named: name) {
            return def.toTerminalTheme()
        }
        if usingUserConfig && profile.id == TerminalProfile.standard.id && profile.palette == .graphite {
            return TerminalTheme(light: .init(), dark: .init())
        }
        return builtIns[profile.palette]?.theme ?? workspaceTheme
    }

    static func resolve(profile: TerminalProfile, isAgent: Bool, settings: AppSettings) -> ResolvedAppearance {
        let userPath = settings.ghosttyUseUserConfig ? userConfigPath() : nil
        let source: TerminalController.ConfigSource = userPath.map { .file($0) } ?? .none
        let usingUserConfig = (userPath != nil)

        let theme = resolveTheme(profile: profile, isAgent: isAgent, settings: settings, usingUserConfig: usingUserConfig)
        let fontChoice = profile.font ?? settings.fonts.terminal

        let termConfig = TerminalConfiguration { builder in
            builder.withWindowPaddingX(0)
            builder.withWindowPaddingY(0)
            builder.withCustom("confirm-close-surface", "false")
            builder.withCustom("clipboard-write", "allow")
            builder.withCustom("copy-on-select", settings.terminalCopyOnSelect ? "clipboard" : "false")
            builder.withCustom("macos-option-as-alt", profile.optionAsMeta ? "true" : "false")

            let shouldApplyFont = profile.font != nil || fontChoice.family != nil || !usingUserConfig
            if shouldApplyFont {
                if let family = fontChoice.family, !family.isEmpty {
                    builder.withFontFamily(family)
                } else if !usingUserConfig {
                    builder.withFontFamily(defaultFontFamily)
                    let workspaceGrid = isAgent || (profile.palette == .graphite && profile.themeName == nil)
                    builder.withCustom("adjust-cell-height", workspaceGrid ? "50%" : "40%")
                }
                builder.withFontSize(Float(fontChoice.size))
            } else if fontChoice.size != FontSettings.defaults.terminal.size {
                builder.withFontSize(Float(fontChoice.size))
            }
        }

        return ResolvedAppearance(configSource: source, terminalConfiguration: termConfig, theme: theme)
    }

    static func backgroundColor(for record: SessionRecord, settings: AppSettings,
                                liveColor: NSColor? = nil) -> NSColor {
        let profile = settings.terminalProfile(for: record)
        if record.isTerminal {
            if let name = profile.themeName, let def = theme(named: name),
               let color = color(fromHex: def.background) {
                return color
            }
            if settings.ghosttyUseUserConfig && profile.id == TerminalProfile.standard.id && profile.palette == .graphite,
               let liveColor {
                return liveColor
            }
            return builtIns[profile.palette]?.background ?? ArtelTheme.workspaceBackground
        }
        if let name = settings.agentThemeName, let def = theme(named: name),
           let color = color(fromHex: def.background) {
            return color
        }
        if settings.ghosttyUseUserConfig, let liveColor {
            return liveColor
        }
        return ArtelTheme.workspaceBackground
    }
}

private final class PtySessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var session: InMemoryTerminalSession?
    private var pending: [Data] = []

    func receive(_ data: Data) {
        let target: InMemoryTerminalSession? = lock.withLock {
            if let session { return session }
            pending.append(data)
            return nil
        }
        target?.receive(data)
    }

    func attach(_ session: InMemoryTerminalSession) {
        let buffered: [Data] = lock.withLock {
            self.session = session
            let copy = pending
            pending.removeAll()
            return copy
        }
        for chunk in buffered { session.receive(chunk) }
    }
}

private enum TerminalPasteboardHelper {
    enum Payload: Sendable {
        case text(String)
        case image(data: Data, fileExtension: String)
        case rawImage(Data)
    }

    private static let directImageTypes: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "png"),
        (NSPasteboard.PasteboardType(UTType.jpeg.identifier), "jpg"),
        (NSPasteboard.PasteboardType(UTType.gif.identifier), "gif"),
        (NSPasteboard.PasteboardType(UTType.webP.identifier), "webp"),
    ]

    private static let convertibleImageTypes: [NSPasteboard.PasteboardType] = [
        .tiff,
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.heif.identifier),
    ]

    static func payload(from pb: NSPasteboard = .general) -> Payload? {
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let escaped = urls.map { TerminalClipboardStaging.escapeShellPath($0.path) }.joined(separator: " ")
            return .text(escaped)
        }
        if let string = pb.string(forType: .string), !string.isEmpty {
            return .text(string)
        }
        if let image = imagePayload(from: pb) {
            return image
        }
        return nil
    }

    private static func imagePayload(from pb: NSPasteboard) -> Payload? {
        for (type, ext) in directImageTypes {
            if let data = pb.data(forType: type), !data.isEmpty {
                return .image(data: data, fileExtension: ext)
            }
        }
        for type in convertibleImageTypes {
            if let data = pb.data(forType: type), !data.isEmpty {
                return .rawImage(data)
            }
        }
        for type in pb.types ?? [] {
            guard let utType = UTType(type.rawValue), utType.conforms(to: .image) else { continue }
            if let data = pb.data(forType: type), !data.isEmpty {
                return .rawImage(data)
            }
        }
        return nil
    }

    private static func encodePNG(from raw: Data) -> Data? {
        if let rep = NSBitmapImageRep(data: raw),
           let png = rep.representation(using: .png, properties: [:]),
           !png.isEmpty {
            return png
        }
        if let source = CGImageSourceCreateWithData(raw as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let output = NSMutableData()
            if let dest = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                if CGImageDestinationFinalize(dest), output.length > 0 {
                    return output as Data
                }
            }
        }
        if let image = NSImage(data: raw),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]),
           !png.isEmpty {
            return png
        }
        return nil
    }

    static func stageEscapedPath(data: Data, fileExtension: String?) -> String? {
        let finalData: Data
        let finalExt: String
        if let fileExtension {
            finalData = data
            finalExt = fileExtension
        } else {
            guard let png = encodePNG(from: data) else { return nil }
            finalData = png
            finalExt = "png"
        }
        guard let url = try? TerminalClipboardStaging.stage(data: finalData, fileExtension: finalExt) else {
            return nil
        }
        return TerminalClipboardStaging.escapeShellPath(url.path)
    }
}

@MainActor
final class SessionTerminalView: AppTerminalView,
                                 TerminalSurfaceOpenURLHandlingDelegate,
                                 TerminalSurfaceFocusDelegate,
                                 TerminalSurfaceClipboardConfirmationDelegate,
                                 TerminalSurfaceBellDelegate,
                                 TerminalSurfaceSearchDelegate {
    let sessionID: String
    var onFocus: (() -> Void)?
    var onRequestClose: (() -> Void)?
    var onOpenFile: ((ResolvedTerminalFile) -> Void)?
    var onOpenFind: (() -> Void)?
    var onClearHistory: (() -> Void)?
    var onBell: (() -> Void)?
    var onSearchEvent: ((TerminalSearchEvent) -> Void)?
    var onEscapeKey: (() -> Void)?
    var onReturnKey: (() -> Void)?
    var cwd: String = ""
    var projectRoot: String?
    var currentDirectory: (@Sendable () -> String?)?
    private var commandClick: TerminalViewportCell?

    private let terminalController: TerminalController
    private var pty: PtyProcess?
    private var inMemorySession: InMemoryTerminalSession?
    private var appliedAppearance: GhosttyConfigResolver.ResolvedAppearance?

    var lastConfigIssue: String? { terminalController.lastConfigurationIssue }

    var onConfigBackgroundChange: ((NSColor?) -> Void)? {
        didSet { publishConfigBackground() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        publishConfigBackground()
    }

    private func publishConfigBackground() {
        guard onConfigBackgroundChange != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let publish = self.onConfigBackgroundChange else { return }
            guard case .file = self.appliedAppearance?.configSource else {
                publish(nil)
                return
            }
            let c = self.terminalController.backgroundColor
            publish(NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255,
                            blue: CGFloat(c.blue) / 255, alpha: 1))
        }
    }

    init(sessionID: String, initialAppearance: GhosttyConfigResolver.ResolvedAppearance) {
        self.sessionID = sessionID
        self.terminalController = TerminalController(
            configSource: initialAppearance.configSource,
            theme: initialAppearance.theme,
            terminalConfiguration: initialAppearance.terminalConfiguration
        )
        self.appliedAppearance = initialAppearance
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        self.controller = terminalController
        self.delegate = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func apply(profile: TerminalProfile, isAgent: Bool, settings: AppSettings, refreshUserConfig: Bool = true) {
        if refreshUserConfig {
            GhosttyConfigResolver.invalidateUserConfigCache()
        }
        let next = GhosttyConfigResolver.resolve(profile: profile, isAgent: isAgent, settings: settings)
        guard next != appliedAppearance else { return }
        if next.configSource != appliedAppearance?.configSource {
            _ = terminalController.updateConfigSource(next.configSource)
        }
        _ = terminalController.setTerminalConfiguration(next.terminalConfiguration)
        _ = terminalController.setTheme(next.theme)
        appliedAppearance = next
        publishConfigBackground()
        terminalController.tick()
        needsLayout = true
    }

    func startProcess(executable: String, args: [String], environment: [String: String],
                      currentDirectory: String, onExit: @escaping @MainActor (Int32?) -> Void) {
        let box = PtySessionBox()
        let process = PtyProcess(
            executable: executable,
            args: args,
            environment: environment,
            currentDirectory: currentDirectory,
            onData: { data in
                box.receive(data)
            },
            onExit: { code in
                Task { @MainActor in onExit(code) }
            }
        )
        guard let process else {
            Task { @MainActor in onExit(-1) }
            return
        }
        let session = InMemoryTerminalSession(
            write: { [weak process] data in
                process?.write(data)
            },
            resize: { [weak process] viewport in
                process?.resize(
                    cols: viewport.columns,
                    rows: viewport.rows,
                    widthPixels: UInt16(clamping: viewport.widthPixels),
                    heightPixels: UInt16(clamping: viewport.heightPixels)
                )
            }
        )
        box.attach(session)
        self.pty = process
        self.inMemorySession = session
        self.configuration = TerminalSurfaceOptions(
            backend: .inMemory(session),
            context: .split,
            resizeThrottleMilliseconds: 16
        )
    }

    func terminate() {
        delegate = nil
        pty?.terminate()
        pty = nil
        inMemorySession = nil
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        commandClick = isCommandClick(event) && event.clickCount == 1
            ? viewportCell(at: convert(event.locationInWindow, from: nil)) : nil
        super.mouseDown(with: linkEvent(event))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: linkEvent(event))
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: linkEvent(event))
        defer { commandClick = nil }
        guard let cell = commandClick, isCommandClick(event),
              cell == viewportCell(at: convert(event.locationInWindow, from: nil)),
              let session = inMemorySession else { return }
        resolveFile {
            guard let text = session.readViewportText() else { return nil }
            return TerminalLinkResolver.path(in: text, row: cell.row, column: cell.column)
        }
    }

    private func isCommandClick(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command
    }

    private func linkEvent(_ event: NSEvent) -> NSEvent {
        guard isCommandClick(event), isMouseCaptured else { return event }
        return NSEvent.mouseEvent(with: event.type, location: event.locationInWindow,
                                 modifierFlags: event.modifierFlags.union(.shift), timestamp: event.timestamp,
                                 windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
                                 clickCount: event.clickCount, pressure: event.pressure) ?? event
    }

    private func isTaskDrag(_ pasteboard: NSPasteboard) -> Bool {
        if let string = pasteboard.string(forType: .string), DragPayload.taskID(from: string) != nil {
            return true
        }
        return false
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isTaskDrag(sender.draggingPasteboard) { return [] }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isTaskDrag(sender.draggingPasteboard) { return [] }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if isTaskDrag(sender.draggingPasteboard) { return false }
        return super.performDragOperation(sender)
    }

    override func selectionMenuPoint(at point: CGPoint) -> CGPoint? {
        if !isMouseCaptured || NSEvent.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.shift) {
            return point
        }
        return super.selectionMenuPoint(at: point)
    }

    override func selectionContextMenu() -> NSMenu {
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = super.selectionMenuPoint(at: .zero) != nil
        menu.addItem(copyItem)

        let pasteItem = NSMenuItem(title: "Paste", action: #selector(paste(_:)), keyEquivalent: "")
        pasteItem.target = self
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        let selectAllItem = NSMenuItem(title: "Select All", action: #selector(selectAll(_:)), keyEquivalent: "")
        selectAllItem.target = self
        menu.addItem(selectAllItem)

        let clearItem = NSMenuItem(title: "Clear", action: #selector(clearTerminalAction(_:)), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
        return menu
    }

    @objc private func clearTerminalAction(_ sender: Any?) {
        clearTerminal()
    }

    func clearTerminal() {
        pty?.write(Data([0x0C]))
        _ = performBindingAction("clear_screen")
        onClearHistory?()
    }

    func setSearchQuery(_ query: String) {
        _ = performBindingAction("search:\(query)")
    }

    func navigateSearch(next: Bool) {
        _ = performBindingAction(next ? "navigate_search:next" : "navigate_search:previous")
    }

    func endSearch() {
        _ = performBindingAction("end_search")
    }

    @IBAction override func paste(_ sender: Any?) {
        switch TerminalPasteboardHelper.payload() {
        case .text(let text):
            _ = self.paste(text: text)
        case .image(let data, let ext):
            stageAndPasteImage(data: data, fileExtension: ext)
        case .rawImage(let rawData):
            stageAndPasteImage(data: rawData, fileExtension: nil)
        case nil:
            super.paste(sender)
        }
    }

    private func stageAndPasteImage(data: Data, fileExtension: String?) {
        Task { @MainActor [weak self] in
            let escaped = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: TerminalPasteboardHelper.stageEscapedPath(data: data, fileExtension: fileExtension))
                }
            }
            if let escaped {
                _ = self?.paste(text: escaped)
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if mods.isEmpty {
            if event.keyCode == 53 {
                onEscapeKey?()
            } else if event.keyCode == 36 || event.keyCode == 76 {
                onReturnKey?()
            }
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, handleLocalKeyEvent(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    func handleLocalKeyEvent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if mods == .command, event.keyCode == 13 || event.keyCode == 47 {
            guard let onRequestClose else { return false }
            if !event.isARepeat { onRequestClose() }
            return true
        }
        if (event.keyCode == 36 || event.keyCode == 76) && mods == .shift {
            pty?.write(Data([0x0A]))
            return true
        }
        if mods == .option {
            switch event.keyCode {
            case 123:
                pty?.write(Data([0x1B, 0x62]))
                return true
            case 124:
                pty?.write(Data([0x1B, 0x66]))
                return true
            case 51:
                pty?.write(Data([0x17]))
                return true
            default:
                return false
            }
        }
        if mods == [.command, .shift], event.keyCode == 24 {
            _ = performBindingAction("increase_font_size:1")
            return true
        }
        guard mods == .command else { return false }
        switch event.keyCode {
        case 123:
            pty?.write(Data([0x01]))
            return true
        case 124:
            pty?.write(Data([0x05]))
            return true
        case 51:
            pty?.write(Data([0x15]))
            return true
        case 40:
            clearTerminal()
            return true
        case 3:
            onOpenFind?()
            return true
        case 9:
            paste(nil)
            return true
        case 8:
            _ = copySelectedTextToPasteboard()
            return true
        case 0:
            selectAll(nil)
            return true
        case 24:
            _ = performBindingAction("increase_font_size:1")
            return true
        case 27:
            _ = performBindingAction("decrease_font_size:1")
            return true
        case 29:
            _ = performBindingAction("reset_font_size")
            return true
        default:
            return false
        }
    }

    func terminalShouldHandleOpenURL(_ url: String, kind: TerminalOpenURLKind) -> Bool {
        commandClick = nil
        if let parsed = URL(string: url),
           let scheme = parsed.scheme?.lowercased(),
           ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(parsed)
            return true
        }
        guard !url.contains("://") || url.lowercased().hasPrefix("file://") else { return false }
        resolveFile { url }
        return true
    }

    private func resolveFile(_ path: @escaping @Sendable () -> String?) {
        let lookup = Task.detached(priority: .userInitiated) { [cwd, projectRoot, currentDirectory] in
            path().flatMap { TerminalLinkResolver.resolve($0, cwd: cwd, projectRoot: projectRoot,
                                                         currentDirectory: { currentDirectory?() }) }
        }
        Task { [weak self] in
            guard let file = await lookup.value, let self, inMemorySession != nil else { return }
            onOpenFile?(file)
        }
    }

    func terminalDidChangeFocus(_ focused: Bool) {}

    func terminalDidRequestClipboardConfirmation(_ request: TerminalClipboardConfirmationRequest) {
        request.respond(allow: request.kind == .paste || request.kind == .osc52Write)
    }

    func terminalDidRingBell() {
        onBell?()
    }

    func terminalDidStartSearch(needle: String?) {
        onSearchEvent?(.started(needle: needle))
    }

    func terminalDidEndSearch() {
        onSearchEvent?(.ended)
    }

    func terminalDidUpdateSearchTotal(_ total: Int?) {
        onSearchEvent?(.total(total))
    }

    func terminalDidUpdateSearchSelected(_ selected: Int?) {
        onSearchEvent?(.selected(selected))
    }
}

@MainActor
final class TerminalRegistry {
    weak var model: AppModel?
    private var views: [String: SessionTerminalView] = [:]
    private var ghosttyTerminfo: URL?
    private var keyMonitor: Any?
    private(set) var lastGhosttyConfigIssue: String?

    init() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 17, let model = self?.model, let window = event.window, window === model.mainWindow {
                switch event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) {
                case [.command, .shift]:
                    if !event.isARepeat { model.requestNewSession() }
                    return nil
                case .command:
                    if !event.isARepeat { model.repeatLastPane() }
                    return nil
                default: break
                }
            }
            if event.window?.firstResponder is SessionTerminalView, let model = self?.model,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .shift] {
                switch event.keyCode {
                case 40:
                    model.focusRequest = .sessionSearch
                    return nil
                case 38:
                    if model.selectedTab?.terminalPanel != nil || model.canOpenTerminal {
                        model.toggleTerminalPanel()
                    }
                    return nil
                default: break
                }
            }
            if let tv = event.window?.firstResponder as? SessionTerminalView,
               tv.handleLocalKeyEvent(event) {
                return nil
            }
            if let tv = event.window?.firstResponder as? InstallTerminalView,
               tv.handleLocalKeyEvent(event) {
                return nil
            }
            return event
        }
    }

    func loadTerminfo() async {
        ghosttyTerminfo = await Task.detached { GhosttyRuntimeResources.terminfoDirectoryURL }.value
    }

    func view(for record: SessionRecord, tmux: Tmux, settings: AppSettings) -> SessionTerminalView {
        let profile = settings.terminalProfile(for: record)
        let isAgent = !record.isTerminal
        if let v = views[record.id] {
            v.cwd = record.cwd
            v.projectRoot = model?.project(record.projectID)?.path
            v.apply(profile: profile, isAgent: isAgent, settings: settings)
            lastGhosttyConfigIssue = v.lastConfigIssue
            return v
        }
        let appearance = GhosttyConfigResolver.resolve(profile: profile, isAgent: isAgent, settings: settings)
        let v = SessionTerminalView(sessionID: record.id, initialAppearance: appearance)
        let sessionID = record.id
        v.cwd = record.cwd
        v.projectRoot = model?.project(record.projectID)?.path
        v.currentDirectory = { [name = record.tmuxName] in tmux.currentDirectory(name) }
        v.onFocus = { [weak self] in self?.model?.focusedSessionID = sessionID }
        v.onRequestClose = { [weak self] in self?.model?.requestStopSession(sessionID) }
        v.onOpenFile = { [weak self] file in self?.model?.openTerminalFile(file, in: sessionID) }
        v.onOpenFind = { [weak self] in self?.model?.openTerminalSearch(for: sessionID) }
        v.onClearHistory = { [weak self] in self?.model?.clearTerminalHistory(for: sessionID) }
        v.onBell = { [weak self] in self?.model?.triggerTerminalBell(for: sessionID) }
        v.onEscapeKey = { [weak self] in self?.model?.handleTerminalEscape(sessionID) }
        v.onReturnKey = { [weak self] in self?.model?.handleTerminalReturn(sessionID) }
        v.onSearchEvent = { [weak self] event in
            guard let model = self?.model else { return }
            var state = model.terminalSearch[sessionID] ?? TerminalSearchState()
            switch event {
            case .started(let needle):
                state.isOpen = true
                if let needle, !needle.isEmpty { state.query = needle }
                state.focusTrigger += 1
                model.terminalSearch[sessionID] = state
            case .ended:
                model.terminalSearch[sessionID] = nil
            case .total(let count):
                guard state.isOpen else { return }
                state.total = count
                model.terminalSearch[sessionID] = state
            case .selected(let index):
                guard state.isOpen else { return }
                state.selected = index
                model.terminalSearch[sessionID] = state
            }
        }
        v.startProcess(
            executable: tmux.executable,
            args: tmux.attachArgs(record.tmuxName),
            environment: tmux.attachEnvironment(ghosttyTerminfo: ghosttyTerminfo),
            currentDirectory: record.cwd
        ) { [weak self] _ in
            guard let self, let existing = self.views[sessionID], existing === v else { return }
            self.views.removeValue(forKey: sessionID)
            self.model?.attachEnded(sessionID)
        }
        views[record.id] = v
        lastGhosttyConfigIssue = v.lastConfigIssue
        return v
    }

    func reapplyAll(sessions: [SessionRecord], settings: AppSettings) {
        GhosttyConfigResolver.invalidateUserConfigCache()
        var issue: String?
        for record in sessions {
            guard let v = views[record.id] else { continue }
            let profile = settings.terminalProfile(for: record)
            v.apply(profile: profile, isAgent: !record.isTerminal, settings: settings, refreshUserConfig: false)
            if let currentIssue = v.lastConfigIssue { issue = currentIssue }
        }
        lastGhosttyConfigIssue = issue
    }

    func existing(_ id: String) -> SessionTerminalView? { views[id] }

    func discard(_ id: String) {
        guard let v = views.removeValue(forKey: id) else { return }
        v.terminate()
        v.removeFromSuperview()
    }

    func focus(_ id: String) {
        _ = views[id]?.acquireProgrammaticFocus()
    }
}

struct TerminalSettingsSnapshot: Equatable {
    var terminalFont: FontChoice
    var terminalProfiles: TerminalProfiles
    var ghosttyUseUserConfig: Bool
    var agentThemeName: String?
    var terminalCopyOnSelect: Bool

    init(_ settings: AppSettings) {
        self.terminalFont = settings.fonts.terminal
        self.terminalProfiles = settings.terminalProfiles
        self.ghosttyUseUserConfig = settings.ghosttyUseUserConfig
        self.agentThemeName = settings.agentThemeName
        self.terminalCopyOnSelect = settings.terminalCopyOnSelect
    }
}

struct TerminalHost: NSViewRepresentable {
    let record: SessionRecord
    let epoch: Int
    @Binding var configBackground: NSColor?
    @Environment(AppModel.self) private var model

    final class Coordinator {
        var record: SessionRecord?
        var epoch: Int?
        var settingsSnapshot: TerminalSettingsSnapshot?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let tmux = model.tmuxForTerminals else { return }
        let last = context.coordinator
        let settings = model.state.settings
        let snapshot = TerminalSettingsSnapshot(settings)
        if last.epoch == epoch, last.record == record, last.settingsSnapshot == snapshot,
           model.terminals.existing(record.id)?.superview === container { return }
        last.record = record
        last.epoch = epoch
        last.settingsSnapshot = snapshot
        let tv = model.terminals.view(for: record, tmux: tmux, settings: settings)
        if settings.ghosttyUseUserConfig {
            tv.onConfigBackgroundChange = { [background = $configBackground] color in
                if background.wrappedValue != color { background.wrappedValue = color }
            }
        } else {
            tv.onConfigBackgroundChange = nil
        }
        if tv.superview !== container {
            tv.removeFromSuperview()
            tv.frame = container.bounds
            tv.autoresizingMask = [.width, .height]
            container.addSubview(tv)
            tv.setSurfaceVisible(true)
            if model.focusedSessionID == record.id {
                DispatchQueue.main.async {
                    guard model.focusedSessionID == record.id, tv.superview === container,
                          model.focusRequest != .sessionSearch else { return }
                    _ = tv.acquireProgrammaticFocus()
                }
            }
        }
    }

    static func dismantleNSView(_ container: NSView, coordinator: Coordinator) {
        for sub in container.subviews {
            if let tv = sub as? SessionTerminalView {
                tv.onConfigBackgroundChange = nil
                tv.setSurfaceVisible(false)
            }
            sub.removeFromSuperview()
        }
    }
}

@MainActor
final class InstallTerminalView: AppTerminalView, TerminalSurfaceClipboardConfirmationDelegate {
    @IBAction override func paste(_ sender: Any?) {
        switch TerminalPasteboardHelper.payload() {
        case .text(let text):
            _ = self.paste(text: text)
        case .image(let data, let ext):
            stageAndPasteImage(data: data, fileExtension: ext)
        case .rawImage(let rawData):
            stageAndPasteImage(data: rawData, fileExtension: nil)
        case nil:
            super.paste(sender)
        }
    }

    private func stageAndPasteImage(data: Data, fileExtension: String?) {
        Task { @MainActor [weak self] in
            let escaped = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: TerminalPasteboardHelper.stageEscapedPath(data: data, fileExtension: fileExtension))
                }
            }
            if let escaped {
                _ = self?.paste(text: escaped)
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, handleLocalKeyEvent(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    func handleLocalKeyEvent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if mods == [.command, .shift], event.keyCode == 24 {
            _ = performBindingAction("increase_font_size:1")
            return true
        }
        guard mods == .command else { return false }
        switch event.keyCode {
        case 9:
            paste(nil)
            return true
        case 8:
            _ = copySelectedTextToPasteboard()
            return true
        case 0:
            selectAll(nil)
            return true
        case 24:
            _ = performBindingAction("increase_font_size:1")
            return true
        case 27:
            _ = performBindingAction("decrease_font_size:1")
            return true
        case 29:
            _ = performBindingAction("reset_font_size")
            return true
        default:
            return false
        }
    }

    func terminalDidRequestClipboardConfirmation(_ request: TerminalClipboardConfirmationRequest) {
        request.respond(allow: request.kind == .paste || request.kind == .osc52Write)
    }
}

struct CommandTerminal: NSViewRepresentable {
    let command: String
    let environment: [String: String]
    let onExit: (Int32?) -> Void

    final class Coordinator {
        let onExit: (Int32?) -> Void
        var pty: PtyProcess?
        var session: InMemoryTerminalSession?
        var controller: TerminalController?

        init(onExit: @escaping (Int32?) -> Void) {
            self.onExit = onExit
        }

        func stop() {
            pty?.terminate()
            pty = nil
            session = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onExit: onExit) }

    func makeNSView(context: Context) -> InstallTerminalView {
        let fontChoice = AppFonts.shared.settings.terminal
        let config = TerminalConfiguration { builder in
            builder.withWindowPaddingX(4)
            builder.withWindowPaddingY(4)
            builder.withCustom("confirm-close-surface", "false")
            builder.withCustom("clipboard-write", "allow")
            if let family = fontChoice.family, !family.isEmpty {
                builder.withFontFamily(family)
            }
            builder.withFontSize(Float(fontChoice.size))
        }
        let controller = TerminalController(
            configSource: .none,
            theme: GhosttyConfigResolver.workspaceTheme,
            terminalConfiguration: config
        )
        let view = InstallTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        view.controller = controller
        view.delegate = view

        var env = environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        let shell = environment["SHELL"] ?? "/bin/zsh"

        let onExit = context.coordinator.onExit
        let box = PtySessionBox()
        let process = PtyProcess(
            executable: shell,
            args: ["-l", "-c", command],
            environment: env,
            currentDirectory: nil,
            onData: { data in box.receive(data) },
            onExit: { code in
                DispatchQueue.main.async { onExit(code) }
            }
        )
        guard let process else {
            DispatchQueue.main.async { onExit(-1) }
            return view
        }
        let session = InMemoryTerminalSession(
            write: { [weak process] data in process?.write(data) },
            resize: { [weak process] viewport in
                process?.resize(
                    cols: viewport.columns,
                    rows: viewport.rows,
                    widthPixels: UInt16(clamping: viewport.widthPixels),
                    heightPixels: UInt16(clamping: viewport.heightPixels)
                )
            }
        )
        box.attach(session)
        context.coordinator.controller = controller
        context.coordinator.pty = process
        context.coordinator.session = session
        view.configuration = TerminalSurfaceOptions(
            backend: .inMemory(session),
            context: .window,
            resizeThrottleMilliseconds: 16
        )
        return view
    }

    func updateNSView(_ nsView: InstallTerminalView, context: Context) {}

    static func dismantleNSView(_ nsView: InstallTerminalView, coordinator: Coordinator) {
        nsView.setSurfaceVisible(false)
        coordinator.stop()
    }
}
