import ArtelCore
import AppKit
import MarkdownUI
import SwiftUI

struct LinkCompletionSource {
    var page: String
    var pages: [(path: String, title: String)]
}

struct MarkdownTextEditor: NSViewRepresentable {
    @Binding var text: String
    var onContentHeightChange: ((CGFloat) -> Void)?
    var documentID: String = ""
    var insertion: Binding<String?> = .constant(nil)
    var referencesForDrop: (([URL]) -> [String])?
    var pasteImage: ((Data) -> String?)?
    var completion: LinkCompletionSource?
    var fileCompletion: [String]?
    var onExit: (() -> Void)?
    var onSubmit: (() -> Void)?
    var onSelection: ((NSRange) -> Void)?
    var autoFocus = true
    var font: FontChoice = AppFonts.shared.settings.editor
    var codeFont: FontChoice = AppFonts.shared.settings.code

    final class EditorView: NSTextView {
        var documentID = ""
        var referencesForDrop: (([URL]) -> [String])?
        var pasteImage: ((Data) -> String?)?
        var onExit: (() -> Void)?
        var onSubmit: (() -> Void)?
        let completionPopup = CompletionPopup()

        var contentHeight: CGFloat {
            guard let layout = layoutManager, let container = textContainer else { return bounds.height }
            let bottom = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
            return ceil(bottom + textContainerInset.height * 2)
        }

        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
            super.readablePasteboardTypes + [.fileURL, .URL]
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let pb = sender.draggingPasteboard
            let urls = (pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []
            guard !urls.isEmpty, let refs = referencesForDrop?(urls), !refs.isEmpty else {
                return super.performDragOperation(sender)
            }
            let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            let at = NSRange(location: min(index, (string as NSString).length), length: 0)
            window?.makeFirstResponder(self)
            insertText(refs.joined(separator: "\n"), replacementRange: at)
            return true
        }

        override func paste(_ sender: Any?) {
            let pb = NSPasteboard.general
            if let pasteImage, pb.string(forType: .string) == nil {
                if let png = pb.data(forType: .png) {
                    if let markdown = pasteImage(png) {
                        insertText(markdown, replacementRange: selectedRange())
                        return
                    }
                } else if let tiff = pb.data(forType: .tiff) {
                    let targetDocID = documentID
                    let targetRange = selectedRange()
                    let handler = pasteImage
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        let png = Self.encodePNG(fromTIFF: tiff)
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.window != nil, self.documentID == targetDocID,
                                  let png, let markdown = handler(png) else { return }
                            let maxLen = (self.string as NSString).length
                            let loc = min(targetRange.location, maxLen)
                            let len = min(targetRange.length, maxLen - loc)
                            self.insertText(markdown, replacementRange: NSRange(location: loc, length: len))
                        }
                    }
                    return
                }
            }
            if let referencesForDrop, pb.string(forType: .string) == nil,
               let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
                let refs = referencesForDrop(urls)
                if !refs.isEmpty { insertText(refs.joined(separator: "\n"), replacementRange: selectedRange()); return }
            }
            super.paste(sender)
        }

        nonisolated static func encodePNG(fromTIFF tiff: Data) -> Data? {
            guard let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        }

        static func pngData(_ pb: NSPasteboard) -> Data? {
            if let png = pb.data(forType: .png) { return png }
            guard let tiff = pb.data(forType: .tiff) else { return nil }
            return encodePNG(fromTIFF: tiff)
        }

        override func doCommand(by selector: Selector) {
            if completionPopup.isVisible {
                switch selector {
                case #selector(moveUp(_:)): completionPopup.move(-1); return
                case #selector(moveDown(_:)): completionPopup.move(1); return
                case #selector(insertNewline(_:)), #selector(insertTab(_:)):
                    completionPopup.accept(); return
                case #selector(cancelOperation(_:)): completionPopup.hide(); return
                default: break
                }
            }
            super.doCommand(by: selector)
        }

        override func cancelOperation(_ sender: Any?) {
            if completionPopup.isVisible { completionPopup.hide() } else { onExit?() }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if window?.firstResponder === self {
                if completionPopup.isVisible && event.keyCode == 53 && flags.isEmpty {
                    completionPopup.hide()
                    return true
                }
                if !completionPopup.isVisible, let submit = onSubmit ?? onExit, flags == .command,
                   event.keyCode == 36 || event.keyCode == 76 {
                    submit()
                    return true
                }
            }
            return super.performKeyEquivalent(with: event)
        }

        override func resignFirstResponder() -> Bool {
            completionPopup.hide()
            return super.resignFirstResponder()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { completionPopup.hide() }
            super.viewWillMove(toWindow: newWindow)
        }

        func showCompletions(_ items: [DocsCompletion.Candidate], below range: NSRange) {
            guard !items.isEmpty, let window else { completionPopup.hide(); return }
            let anchor = firstRect(forCharacterRange: range, actualRange: nil)
            completionPopup.show(items, under: anchor, in: window)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextEditor
        var isUpdating = false
        var lastDocumentID: String?
        var appliedFonts: MarkdownHighlighter.FontPair?
        var lastHighlightedText: String?
        private var multilineSpans: [MarkdownHighlighter.MultilineSpan] = []
        private var pendingEditRange: NSRange?
        private var pendingEditNeedsFullHighlight = false
        private var fullHighlightWorkItem: DispatchWorkItem?
        private var lastReportedSelection: NSRange?
        private var selectionDispatchScheduled = false

        init(_ parent: MarkdownTextEditor) { self.parent = parent }

        func cancelPendingWork() {
            fullHighlightWorkItem?.cancel()
            fullHighlightWorkItem = nil
        }

        func resetDocumentState(on tv: EditorView, text: String, documentID: String, font: FontChoice, code: FontChoice) {
            lastDocumentID = documentID
            cancelPendingWork()
            pendingEditRange = nil
            pendingEditNeedsFullHighlight = false
            multilineSpans = []
            lastReportedSelection = nil
            tv.completionPopup.hide()
            if tv.hasMarkedText() { tv.unmarkText() }
            isUpdating = true
            tv.string = text
            isUpdating = false
            tv.undoManager?.removeAllActions()
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            tv.scrollToBeginningOfDocument(nil)
            lastHighlightedText = nil
            applyFullOrInitialHighlight(to: tv, font: font, code: code)
        }

        func applyFullOrInitialHighlight(to tv: EditorView, font: FontChoice, code: FontChoice) {
            let fontPair = MarkdownHighlighter.FontPair(editor: font, code: code)
            if lastHighlightedText == tv.string, appliedFonts == fontPair, fullHighlightWorkItem == nil {
                return
            }
            cancelPendingWork()
            pendingEditRange = nil
            pendingEditNeedsFullHighlight = false
            let ns = tv.string as NSString
            if ns.length == 0 {
                multilineSpans = []
                MarkdownHighlighter.resetTypingAttributes(on: tv, font: font, code: code)
            } else if ns.length <= MarkdownHighlighter.immediateFullHighlightLimit {
                multilineSpans = MarkdownHighlighter.apply(to: tv, font: font, code: code)
            } else {
                multilineSpans = []
                let initial = ns.paragraphRange(for: NSRange(location: 0, length: min(ns.length, MarkdownHighlighter.initialChunkLimit)))
                _ = MarkdownHighlighter.apply(to: tv, font: font, code: code, in: initial, multilineSpans: [])
                scheduleFullHighlight(for: tv)
            }
            lastHighlightedText = tv.string
            appliedFonts = fontPair
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            guard !isUpdating, let replacement = replacementString else { return true }
            let ns = textView.string as NSString
            let safeLoc = max(0, min(affectedCharRange.location, ns.length))
            let safeLen = max(0, min(affectedCharRange.length, ns.length - safeLoc))
            let safeAffected = NSRange(location: safeLoc, length: safeLen)
            let oldParagraph = ns.paragraphRange(for: safeAffected)
            let oldChunk = ns.substring(with: oldParagraph)
            let replacementLen = (replacement as NSString).length

            if MarkdownHighlighter.containsMultilineDelimiter(oldChunk)
                || MarkdownHighlighter.containsMultilineDelimiter(replacement) {
                pendingEditNeedsFullHighlight = true
            }

            let nextRange = NSRange(location: safeLoc, length: replacementLen)
            if let existing = pendingEditRange {
                pendingEditNeedsFullHighlight = true
                pendingEditRange = NSUnionRange(existing, nextRange)
            } else {
                let delta = replacementLen - safeLen
                if !adjustMultilineSpans(for: safeAffected, delta: delta) {
                    pendingEditNeedsFullHighlight = true
                }
                pendingEditRange = nextRange
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let tv = notification.object as? EditorView else { return }
            let s = tv.string
            if !tv.hasMarkedText() {
                highlightAfterEdit(tv, text: s)
            }
            if parent.text != s { parent.text = s }
            updateCompletions(tv)
            if let report = parent.onContentHeightChange {
                DispatchQueue.main.async { [weak tv] in
                    guard let tv else { return }
                    report(tv.contentHeight)
                }
            }
        }

        private func highlightAfterEdit(_ tv: EditorView, text: String) {
            let fonts = MarkdownHighlighter.FontPair(editor: parent.font, code: parent.codeFont)
            guard text != lastHighlightedText || appliedFonts != fonts else {
                pendingEditRange = nil
                pendingEditNeedsFullHighlight = false
                return
            }

            let ns = text as NSString
            if ns.length == 0 {
                cancelPendingWork()
                multilineSpans = []
                pendingEditRange = nil
                pendingEditNeedsFullHighlight = false
                MarkdownHighlighter.resetTypingAttributes(on: tv, font: parent.font, code: parent.codeFont)
                lastHighlightedText = text
                appliedFonts = fonts
                return
            }

            let editedRange = pendingEditRange
            var needsFull = pendingEditNeedsFullHighlight || appliedFonts != fonts
            pendingEditRange = nil
            pendingEditNeedsFullHighlight = false

            if let editedRange {
                let loc = max(0, min(editedRange.location, ns.length))
                let len = max(0, min(editedRange.length, ns.length - loc))
                let newParagraph = ns.paragraphRange(for: NSRange(location: loc, length: len))
                if !needsFull {
                    let newChunk = ns.substring(with: newParagraph)
                    if MarkdownHighlighter.containsMultilineDelimiter(newChunk) {
                        needsFull = true
                    }
                }
                _ = MarkdownHighlighter.apply(
                    to: tv,
                    font: parent.font,
                    code: parent.codeFont,
                    in: newParagraph,
                    multilineSpans: multilineSpans
                )
                if needsFull || fullHighlightWorkItem != nil {
                    scheduleFullHighlight(for: tv)
                }
            } else if ns.length <= MarkdownHighlighter.immediateFullHighlightLimit {
                cancelPendingWork()
                multilineSpans = MarkdownHighlighter.apply(to: tv, font: parent.font, code: parent.codeFont)
            } else {
                let sel = tv.selectedRange()
                let loc = max(0, min(sel.location, ns.length))
                let len = max(0, min(sel.length, ns.length - loc))
                let para = ns.paragraphRange(for: NSRange(location: loc, length: len))
                _ = MarkdownHighlighter.apply(
                    to: tv,
                    font: parent.font,
                    code: parent.codeFont,
                    in: para,
                    multilineSpans: multilineSpans
                )
                scheduleFullHighlight(for: tv)
            }

            lastHighlightedText = text
            appliedFonts = fonts
        }

        private func adjustMultilineSpans(for oldRange: NSRange, delta: Int) -> Bool {
            var clean = true
            for i in multilineSpans.indices {
                var span = multilineSpans[i]
                if span.range.upperBound <= oldRange.location {
                    continue
                } else if span.range.location >= oldRange.upperBound {
                    span.range.location += delta
                    multilineSpans[i] = span
                } else if oldRange.location > span.range.location && oldRange.upperBound < span.range.upperBound {
                    span.range.length = max(0, span.range.length + delta)
                    multilineSpans[i] = span
                } else {
                    clean = false
                }
            }
            return clean
        }

        private func scheduleFullHighlight(for tv: EditorView) {
            fullHighlightWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self, weak tv] in
                guard let self, let tv else { return }
                self.fullHighlightWorkItem = nil
                guard !tv.hasMarkedText() else { return }
                self.multilineSpans = MarkdownHighlighter.apply(
                    to: tv,
                    font: self.parent.font,
                    code: self.parent.codeFont
                )
                self.lastHighlightedText = tv.string
                self.appliedFonts = MarkdownHighlighter.FontPair(editor: self.parent.font, code: self.parent.codeFont)
            }
            fullHighlightWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80), execute: item)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? EditorView else { return }
            if tv.completionPopup.isVisible {
                updateCompletions(tv)
            }
            guard parent.onSelection != nil else { return }
            let range = tv.selectedRange()
            guard range != lastReportedSelection else { return }
            lastReportedSelection = range
            guard !selectionDispatchScheduled else { return }
            selectionDispatchScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.selectionDispatchScheduled = false
                guard let reported = self.lastReportedSelection else { return }
                self.parent.onSelection?(reported)
            }
        }

        private func updateCompletions(_ tv: EditorView) {
            guard tv.selectedRange().length == 0 else {
                tv.completionPopup.hide()
                return
            }
            let caret = tv.selectedRange().location
            if let source = parent.completion,
               let query = DocsCompletion.query(in: tv.string, caret: caret) {
                tv.completionPopup.onPick = { [weak tv] candidate in
                    guard let tv, let query = DocsCompletion.query(in: tv.string, caret: tv.selectedRange().location) else { return }
                    tv.completionPopup.hide()
                    tv.insertText(candidate.insertion, replacementRange: query.range)
                }
                tv.showCompletions(DocsCompletion.candidates(query, pages: source.pages, fromPage: source.page), below: query.range)
                return
            }
            if let files = parent.fileCompletion, !files.isEmpty,
               let query = FileCompletion.query(in: tv.string, caret: caret) {
                tv.completionPopup.onPick = { [weak tv] candidate in
                    guard let tv, let query = FileCompletion.query(in: tv.string, caret: tv.selectedRange().location) else { return }
                    tv.completionPopup.hide()
                    tv.insertText(candidate.insertion, replacementRange: query.range)
                }
                tv.showCompletions(FileCompletion.candidates(query, files: files), below: query.range)
                return
            }
            tv.completionPopup.hide()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 160))
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EditorView.scrollableTextView()
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        let tv = scroll.documentView as! EditorView
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.font = MarkdownHighlighter.baseFont(font)
        tv.textColor = .textColor
        tv.insertionPointColor = .textColor
        tv.textContainerInset = NSSize(width: 0, height: 6)
        tv.textContainer?.lineFragmentPadding = 10
        tv.delegate = context.coordinator
        configure(tv)
        context.coordinator.lastDocumentID = documentID
        tv.string = text
        if let value = insertion.wrappedValue, !value.isEmpty {
            let end = NSRange(location: (tv.string as NSString).length, length: 0)
            tv.insertText(value, replacementRange: end)
            DispatchQueue.main.async { insertion.wrappedValue = nil }
        }
        context.coordinator.applyFullOrInitialHighlight(to: tv, font: font, code: codeFont)
        if autoFocus && onExit != nil {
            DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        }
        return scroll
    }

    private func configure(_ tv: EditorView) {
        tv.documentID = documentID
        tv.referencesForDrop = referencesForDrop
        tv.pasteImage = pasteImage
        tv.onExit = onExit
        tv.onSubmit = onSubmit
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? EditorView else { return }
        context.coordinator.parent = self
        configure(tv)
        let documentChanged = context.coordinator.lastDocumentID != documentID
        if documentChanged {
            context.coordinator.resetDocumentState(on: tv, text: text, documentID: documentID, font: font, code: codeFont)
        } else if tv.string != text && !tv.hasMarkedText() {
            let selection = tv.selectedRange()
            context.coordinator.isUpdating = true
            tv.string = text
            context.coordinator.isUpdating = false
            context.coordinator.applyFullOrInitialHighlight(to: tv, font: font, code: codeFont)
            if selection.upperBound <= (text as NSString).length { tv.setSelectedRange(selection) }
        }
        let currentFonts = MarkdownHighlighter.FontPair(editor: font, code: codeFont)
        if context.coordinator.appliedFonts != currentFonts {
            tv.font = MarkdownHighlighter.baseFont(font)
            context.coordinator.applyFullOrInitialHighlight(to: tv, font: font, code: codeFont)
        }
        if !documentChanged, let value = insertion.wrappedValue, !value.isEmpty {
            tv.insertText(value, replacementRange: tv.selectedRange())
            DispatchQueue.main.async { insertion.wrappedValue = nil }
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.cancelPendingWork()
    }
}

@MainActor final class CompletionPopup: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private var items: [DocsCompletion.Candidate] = []
    var onPick: ((DocsCompletion.Candidate) -> Void)?
    private lazy var table: NSTableView = {
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("item")))
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        return table
    }()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        effect.layer?.masksToBounds = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: effect.topAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -4),
        ])
        panel.contentView = effect
        return panel
    }()

    var isVisible: Bool { panel.isVisible }

    func show(_ items: [DocsCompletion.Candidate], under anchor: NSRect, in window: NSWindow) {
        let previous = table.selectedRow >= 0 && table.selectedRow < self.items.count ? self.items[table.selectedRow] : nil
        self.items = items
        table.reloadData()
        let row = previous.flatMap { items.firstIndex(of: $0) } ?? 0
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        let height = CGFloat(min(items.count, 8)) * table.rowHeight + 8
        var frame = NSRect(x: anchor.minX, y: anchor.minY - height - 4, width: 380, height: height)
        if let screen = window.screen?.visibleFrame {
            if frame.minY < screen.minY { frame.origin.y = anchor.maxY + 4 }
            frame.origin.x = min(frame.minX, screen.maxX - frame.width)
        }
        panel.setFrame(frame, display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        let row = max(0, min(items.count - 1, table.selectedRow + delta))
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func accept() {
        let row = table.selectedRow
        guard row >= 0, row < items.count else { hide(); return }
        onPick?(items[row])
    }

    @objc private func clicked() {
        if table.clickedRow >= 0 { table.selectRowIndexes([table.clickedRow], byExtendingSelection: false); accept() }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let candidate = items[row]
        let title = NSTextField(labelWithString: candidate.title)
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingTail
        let path = NSTextField(labelWithString: candidate.path)
        path.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        path.textColor = .secondaryLabelColor
        path.lineBreakMode = .byTruncatingMiddle
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [title, path])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        return stack
    }
}

enum MarkdownHighlighter {
    static let immediateFullHighlightLimit = 20_000
    static let initialChunkLimit = 16_000

    static func baseFont(_ font: FontChoice) -> NSFont { font.nsFont(monospaced: false) }
    static func codeFont(_ code: FontChoice, editor: FontChoice) -> NSFont {
        FontChoice(family: code.family, size: editor.size - 0.5).nsFont(monospaced: true)
    }

    struct FontPair: Equatable {
        let editor: FontChoice
        let code: FontChoice
    }

    struct MultilineSpan {
        var range: NSRange
        var style: Style
    }

    private struct FontPalette {
        let font: FontChoice
        let codeChoice: FontChoice
        let baseAttributes: [NSAttributedString.Key: Any]
        let headingAttributes: [NSAttributedString.Key: Any]
        let boldAttributes: [NSAttributedString.Key: Any]
        let codeAttributes: [NSAttributedString.Key: Any]
        let markerAttributes: [NSAttributedString.Key: Any]
        let quoteAttributes: [NSAttributedString.Key: Any]
        let linkAttributes: [NSAttributedString.Key: Any]
        let referenceAttributes: [NSAttributedString.Key: Any]
        let commentAttributes: [NSAttributedString.Key: Any]
        let codeBlockAttributes: [NSAttributedString.Key: Any]

        func attributes(for style: Style) -> [NSAttributedString.Key: Any] {
            switch style {
            case .heading: headingAttributes
            case .bold: boldAttributes
            case .code: codeAttributes
            case .marker: markerAttributes
            case .quote: quoteAttributes
            case .link: linkAttributes
            case .reference: referenceAttributes
            case .comment: commentAttributes
            case .codeBlock: codeBlockAttributes
            }
        }
    }

    @MainActor private static var cachedPalette: FontPalette?

    @MainActor private static func palette(font: FontChoice, code codeChoice: FontChoice) -> FontPalette {
        if let cached = cachedPalette, cached.font == font, cached.codeChoice == codeChoice {
            return cached
        }
        let base = baseFont(font)
        let bold = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
        let code = codeFont(codeChoice, editor: font)
        let heading = NSFontManager.shared.convert(
            FontChoice(family: font.family, size: font.size + 2).nsFont(monospaced: false), toHaveTrait: .boldFontMask)
        let created = FontPalette(
            font: font,
            codeChoice: codeChoice,
            baseAttributes: [.font: base, .foregroundColor: NSColor.textColor],
            headingAttributes: [.font: heading, .foregroundColor: NSColor.labelColor],
            boldAttributes: [.font: bold],
            codeAttributes: [.font: code, .foregroundColor: NSColor.systemPink],
            markerAttributes: [.foregroundColor: NSColor.secondaryLabelColor],
            quoteAttributes: [.foregroundColor: NSColor.secondaryLabelColor],
            linkAttributes: [.foregroundColor: NSColor.linkColor],
            referenceAttributes: [.font: code, .foregroundColor: NSColor.linkColor],
            commentAttributes: [.foregroundColor: NSColor.tertiaryLabelColor],
            codeBlockAttributes: [
                .font: code,
                .foregroundColor: NSColor.systemPink,
                .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.08),
            ]
        )
        cachedPalette = created
        return created
    }

    static let lineRules: [(NSRegularExpression, Style)] = ([
        (#"(?m)^#{1,6} .*$"#, .heading),
        (#"\*\*[^*\n]+\*\*"#, .bold),
        (#"`[^`\n]+`"#, .code),
        (#"(?m)^\s*([-*+]|\d+[.)]) "#, .marker),
        (#"(?m)^>.*$"#, .quote),
        (#"\[[^\]\n]*\]\([^)\n]*\)"#, .link),
        (#"(?<![\w/@.])@[\w./-]+"#, .reference),
        (#"https?://[^\s)]+"#, .link),
        (#"(?m)^- \[[ xX]\]"#, .marker),
    ] as [(String, Style)]).map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static let multilineRules: [(NSRegularExpression, Style)] = ([
        (#"(?s)<!--.*?-->"#, .comment),
        (#"(?ms)^```.*?^```\s*$"#, .codeBlock),
    ] as [(String, Style)]).map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static let rules: [(NSRegularExpression, Style)] = lineRules + multilineRules

    enum Style { case heading, bold, code, marker, quote, link, reference, comment, codeBlock }

    static func containsMultilineDelimiter(_ text: String) -> Bool {
        text.contains("```") || text.contains("<!--") || text.contains("-->")
    }

    @MainActor static func resetTypingAttributes(on tv: NSTextView, font: FontChoice, code codeChoice: FontChoice) {
        tv.typingAttributes = palette(font: font, code: codeChoice).baseAttributes
    }

    @MainActor
    @discardableResult
    static func apply(
        to tv: NSTextView,
        font: FontChoice,
        code codeChoice: FontChoice,
        in targetRange: NSRange? = nil,
        multilineSpans: [MultilineSpan]? = nil
    ) -> [MultilineSpan] {
        guard let storage = tv.textStorage else { return [] }
        let text = storage.string
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        let styles = palette(font: font, code: codeChoice)
        guard full.length > 0 else {
            tv.typingAttributes = styles.baseAttributes
            return []
        }

        let isFull: Bool
        let range: NSRange
        if let targetRange {
            let loc = max(0, min(targetRange.location, full.length))
            let len = max(0, min(targetRange.length, full.length - loc))
            let expanded = ns.paragraphRange(for: NSRange(location: loc, length: len))
            range = expanded
            isFull = expanded.location == 0 && expanded.length >= full.length
        } else {
            range = full
            isFull = true
        }
        guard range.length > 0 else { return multilineSpans ?? [] }

        storage.beginEditing()
        defer { storage.endEditing() }
        storage.setAttributes(styles.baseAttributes, range: range)
        tv.typingAttributes = styles.baseAttributes

        for (re, style) in lineRules {
            let attrs = styles.attributes(for: style)
            for m in re.matches(in: text, range: range) {
                storage.addAttributes(attrs, range: m.range)
            }
        }

        if isFull {
            var spans: [MultilineSpan] = []
            for (re, style) in multilineRules {
                let attrs = styles.attributes(for: style)
                for m in re.matches(in: text, range: range) {
                    storage.addAttributes(attrs, range: m.range)
                    spans.append(MultilineSpan(range: m.range, style: style))
                }
            }
            return spans
        } else {
            if let spans = multilineSpans {
                for span in spans {
                    let overlap = NSIntersectionRange(span.range, range)
                    if overlap.length > 0 {
                        storage.addAttributes(styles.attributes(for: span.style), range: overlap)
                    }
                }
            }
            return multilineSpans ?? []
        }
    }
}

struct MarkdownPreview: View {
    let text: String

    var body: some View {
        let fonts = AppFonts.shared.settings
        Markdown(Self.linkImports(text))
            .markdownTheme(.gitHub.text {
                BackgroundColor(nil)
                if let family = fonts.preview.family { FontFamily(.custom(family)) }
                FontSize(fonts.preview.size)
            })
            .markdownTextStyle(\.code) {
                if let family = fonts.code.family { FontFamily(.custom(family)) } else { FontFamilyVariant(.monospaced) }
                FontSize(.em(0.85))
                BackgroundColor(Color.secondary.opacity(0.15))
            }
            .textSelection(.enabled)
    }

    static func linkImports(_ s: String) -> String {
        ProjectDocs.linkImports(in: s)
    }

    static func docPath(_ url: URL) -> String? {
        guard url.scheme == "artel-doc" else { return nil }
        let raw = url.absoluteString.dropFirst("artel-doc:".count)
        return String(raw).removingPercentEncoding ?? String(raw)
    }
}

struct MarkdownPreviewSource {
    var root: URL?
    var fallbackRoot: URL? = nil
    var baseDir = ""
    var documentID: String
    var linkReferences = false
    var mdx = false
    var highlight: String?
    var anchor: String?
    var emptyText = "Empty"
    var openLink: (String) -> Void
    var askAgent: ((DocsPrompt.Fragment) -> Void)?
}

struct MarkdownPane: View {
    @Binding var text: String
    var editing: Bool
    var source: MarkdownPreviewSource
    var insertion: Binding<String?> = .constant(nil)
    var referencesForDrop: (([URL]) -> [String])?
    var pasteImage: ((Data) -> String?)?
    var completion: LinkCompletionSource?
    var fileCompletion: [String]?
    var onExit: (() -> Void)?
    var onSubmit: (() -> Void)?
    var onSelection: ((NSRange) -> Void)?
    var autoFocus = true

    var body: some View {
        if editing {
            MarkdownTextEditor(text: $text, documentID: source.documentID, insertion: insertion, referencesForDrop: referencesForDrop,
                               pasteImage: pasteImage, completion: completion, fileCompletion: fileCompletion,
                               onExit: onExit, onSubmit: onSubmit, onSelection: onSelection, autoFocus: autoFocus)
        } else {
            let front = FrontMatter.parse(text)
            let body = source.linkReferences ? MarkdownPreview.linkImports(front.body) : front.body
            MarkdownWebView(
                options: MarkdownRenderOptions(markdown: body, lineOffset: front.bodyLine, title: front.fields["title"],
                                               mdx: source.mdx, highlight: source.highlight, anchor: source.anchor,
                                               emptyText: source.emptyText,
                                               baseDir: source.baseDir),
                root: source.root, fallbackRoot: source.fallbackRoot, documentID: source.documentID,
                onLink: source.openLink, onSelection: nil,
                askAgent: source.askAgent.map { ask in
                    { selection in
                        ask(DocsPrompt.fragment(source: text, firstLine: selection.firstLine, lastLine: selection.lastLine,
                                                selectedText: selection.text))
                    }
                })
        }
    }
}

struct MarkdownEditButton: View {
    var editing: Bool
    var dirty: Bool
    var canSave = true
    var doneShortcut = false
    var edit: () -> Void
    var done: () -> Void
    var save: () -> Void
    var discard: () -> Void

    var body: some View {
        if editing {
            if dirty {
                Button("Discard Changes", systemImage: "arrow.uturn.backward", action: discard)
                    .help("Revert to the text on disk and stop editing")
            }
            Button("Save", systemImage: "square.and.arrow.down", action: save)
                .keyboardShortcut("s")
                .disabled(!dirty || !canSave)
                .help("Save (⌘S)")
            Button(action: done) { Label("Done", systemImage: "checkmark") }
                .buttonStyle(WindowButtonStyle(prominent: true))
                .disabled(!canSave)
                .keyboardShortcut(doneShortcut ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .help(doneShortcut ? "Save and return (⌘⏎)" : "Save and return to the preview (⌘⏎ or Esc)")
        } else {
            Button(action: edit) { Label("Edit", systemImage: "pencil") }
                .keyboardShortcut("e")
                .help("Edit the source text (⌘E)")
        }
    }
}

struct UnsavedDot: View {
    var body: some View {
        Circle().fill(Color.primary.opacity(0.75)).frame(width: 7, height: 7)
            .help("There are unsaved changes")
            .accessibilityLabel("Unsaved")
    }
}
