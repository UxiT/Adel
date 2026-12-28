import AppKit
import SwiftUI

private struct PanelDismissKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var dismissPanel: () -> Void {
        get { self[PanelDismissKey.self] }
        set { self[PanelDismissKey.self] = newValue }
    }
}

extension View {
    func adelSheet<Item: Identifiable, Content: View>(item: Binding<Item?>,
                                                     @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        background {
            if let value = item.wrappedValue {
                PanelAnchor(edge: nil, dismiss: {
                    if item.wrappedValue?.id == value.id { item.wrappedValue = nil }
                }, content: content(value))
                .id(value.id)
            }
        }
    }

    func adelSheet<Content: View>(isPresented: Binding<Bool>,
                                  @ViewBuilder content: @escaping () -> Content) -> some View {
        background {
            if isPresented.wrappedValue {
                PanelAnchor(edge: nil, dismiss: { isPresented.wrappedValue = false }, content: content())
            }
        }
    }

    func adelPopover<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .bottom,
                                    @ViewBuilder content: @escaping () -> Content) -> some View {
        background {
            if isPresented.wrappedValue {
                PanelAnchor(edge: arrowEdge, dismiss: { isPresented.wrappedValue = false }, content: content())
            }
        }
    }
}

private final class AdelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var isSheet: Bool { sheetParent != nil || super.isSheet }
    var closePopover: (() -> Void)?

    override func resignKey() {
        super.resignKey()
        closePopover?()
    }

    override func cancelOperation(_ sender: Any?) {
        if let closePopover { closePopover() }
        else { super.cancelOperation(sender) }
    }
}

private struct PanelAnchor<Content: View>: NSViewRepresentable {
    @Environment(AppModel.self) private var model: AppModel?
    let edge: Edge?
    let dismiss: () -> Void
    let content: Content

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.dismiss = dismiss
        view.edge = edge
        view.root = AnyView(content.windowControls().windowBorder(radius: edge == nil ? 12 : 10)
            .environment(model)
            .environment(\.dismissPanel, dismiss)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak view] size in
                view?.resize(to: size)
            })
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: ()) {
        view.root = nil
        view.dismiss = nil
        view.hide()
    }

    final class AnchorView: NSView {
        var dismiss: (() -> Void)?
        var edge: Edge?
        var root: AnyView? {
            didSet {
                if let root { host?.rootView = root }
            }
        }
        private var panel: AdelPanel?
        private var host: NSHostingView<AnyView>?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else {
                hide()
                return
            }
            DispatchQueue.main.async { [weak self] in self?.show() }
        }

        private func show() {
            guard panel == nil, let window, let root else { return }
            let host = NSHostingView(rootView: root)
            let panel = AdelPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.hasShadow = true
            panel.isMovable = false
            panel.contentView = host
            self.panel = panel
            self.host = host
            resize(to: host.fittingSize)
            if edge == nil {
                window.beginSheet(panel)
                panel.styleMask = .borderless
            }
            panel.isOpaque = false
            panel.backgroundColor = .clear
            guard edge != nil else { return }
            window.addChildWindow(panel, ordered: .above)
            panel.closePopover = { [weak self] in self?.dismiss?() }
            panel.makeKeyAndOrderFront(nil)
            let outsideEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            monitor = NSEvent.addLocalMonitorForEvents(matching: outsideEvents) { [weak self] event in
                guard let self, event.window !== self.panel else { return event }
                let onControl = event.type == .leftMouseDown && event.window === self.window
                    && self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                self.dismiss?()
                return onControl ? nil : event
            }
        }

        func resize(to size: CGSize) {
            guard let window, let panel, size.width > 0, size.height > 0 else { return }
            var frame = NSRect(origin: .zero, size: size)
            if let edge {
                let anchor = window.convertToScreen(convert(bounds, to: nil))
                let screen = window.screen?.visibleFrame ?? window.frame
                let spaceAbove = screen.maxY - anchor.maxY
                let spaceBelow = anchor.minY - screen.minY
                let above = edge == .top ? spaceAbove >= size.height + 4 || spaceAbove > spaceBelow
                                         : spaceBelow < size.height + 4 && spaceAbove > spaceBelow
                frame.origin.x = max(screen.minX, min(anchor.minX, screen.maxX - size.width))
                frame.origin.y = above ? anchor.maxY + 4 : anchor.minY - size.height - 4
                frame.origin.y = max(screen.minY, min(frame.minY, screen.maxY - size.height))
            } else {
                frame.origin.x = window.frame.midX - size.width / 2
                frame.origin.y = window.frame.midY - size.height / 2
            }
            frame.origin.x.round()
            frame.origin.y.round()
            if frame != panel.frame { panel.setFrame(frame, display: true) }
        }

        func hide() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let panel else { return }
            panel.closePopover = nil
            if let parent = panel.sheetParent {
                parent.endSheet(panel)
            } else {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
            self.panel = nil
            host = nil
        }
    }
}
