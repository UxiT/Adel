import ArtelCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum DocsRendererResources {
    static let bundled: URL? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("DocsRenderer", isDirectory: true),
              FileManager.default.fileExists(atPath: dir.appendingPathComponent("index.html").path) else { return nil }
        return dir
    }()

    static let repository: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func file(_ path: String) -> URL? {
        if let bundled { return contained(path, in: bundled) }
        if path.hasPrefix("vendor/") {
            return contained(String(path.dropFirst("vendor/".count)), in: repository.appendingPathComponent("build/vendor/docs-web"))
        }
        return contained(path, in: repository.appendingPathComponent("Resources/DocsRenderer"))
    }

    static var isAvailable: Bool { file("vendor/markdown-it.min.js").map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    static func contained(_ path: String, in dir: URL) -> URL? {
        let url = dir.appendingPathComponent(path).standardizedFileURL
        return url.path.hasPrefix(dir.standardizedFileURL.path + "/") ? url : nil
    }
}

final class ArtelResourceHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "artel-res"
    var root: URL?
    var fallbackRoot: URL?

    private let lock = NSLock()
    private var activeTasks: Set<ObjectIdentifier> = []

    private func isActive(_ taskID: ObjectIdentifier) -> Bool {
        lock.withLock { activeTasks.contains(taskID) }
    }

    private func takeActive(_ taskID: ObjectIdentifier) -> Bool {
        lock.withLock { activeTasks.remove(taskID) != nil }
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = (url.path.removingPercentEncoding ?? url.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var candidates: [URL] = []
        if path.hasPrefix("app/") {
            if let f = DocsRendererResources.file(String(path.dropFirst(4))) { candidates.append(f) }
        } else if path.hasPrefix("ext/excalidraw/") {
            if let f = DocsRendererResources.contained(String(path.dropFirst("ext/excalidraw/".count)), in: ExcalidrawAddon.directory) {
                candidates.append(f)
            }
        } else if path.hasPrefix("root/") {
            let rel = String(path.dropFirst(5))
            if let root, let f = DocsRendererResources.contained(rel, in: root) { candidates.append(f) }
            if let fallbackRoot, let f = DocsRendererResources.contained(rel, in: fallbackRoot) { candidates.append(f) }
        }
        guard !candidates.isEmpty else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!
            task.didReceive(response)
            task.didFinish()
            return
        }

        let taskID = ObjectIdentifier(task as AnyObject)
        lock.withLock { _ = activeTasks.insert(taskID) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, self.isActive(taskID) else { return }
            let resolved = candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? candidates[0]
            let data = try? Data(contentsOf: resolved)
            guard self.isActive(taskID) else { return }
            let mimeType: String?
            if data != nil {
                let ext = resolved.pathExtension
                mimeType = ext == "js" ? "text/javascript" : ext == "css" ? "text/css"
                    : UTType(filenameExtension: ext)?.preferredMIMEType
                    ?? (ext == "excalidraw" ? "application/json" : "application/octet-stream")
            } else {
                mimeType = nil
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.takeActive(taskID) else { return }
                guard let data, let mimeType else {
                    let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!
                    task.didReceive(response)
                    task.didFinish()
                    return
                }
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": mimeType, "Content-Length": "\(data.count)",
                                                              "Cache-Control": "no-cache"])!
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(task as AnyObject)
        lock.withLock { _ = activeTasks.remove(taskID) }
    }
}

struct PreviewSelection: Equatable {
    var text: String
    var firstLine: Int?
    var lastLine: Int?
}

struct MarkdownRenderOptions: Equatable {
    var markdown: String
    var lineOffset = 0
    var title: String?
    var mdx = false
    var highlight: String?
    var anchor: String?
    var emptyText = "Empty"
    var baseDir = ""
}

struct MarkdownWebView: NSViewRepresentable {
    var options: MarkdownRenderOptions
    var root: URL?
    var fallbackRoot: URL? = nil
    var documentID: String
    var onLink: (String) -> Void
    var onSelection: ((PreviewSelection?) -> Void)?
    var askAgent: ((PreviewSelection) -> Void)?

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: MarkdownWebView
        let handler = ArtelResourceHandler()
        var ready = false
        var rendered: (MarkdownRenderOptions, String)?
        var pending: (MarkdownRenderOptions, String)?
        var selection: PreviewSelection?
        var fontsKey = ""

        init(_ parent: MarkdownWebView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                ready = true
                if let (options, id) = pending ?? rendered { render(options, id: id, in: message.webView) }
            case "link":
                if let href = body["href"] as? String { parent.onLink(href) }
            case "selection":
                let text = body["text"] as? String ?? ""
                selection = text.isEmpty ? nil
                    : PreviewSelection(text: text, firstLine: (body["firstLine"] as? NSNumber)?.intValue,
                                       lastLine: (body["lastLine"] as? NSNumber)?.intValue)
                parent.onSelection?(selection)
            case "log":
                DebugScript.log("preview: \(body["text"] as? String ?? "")")
            default: break
            }
        }

        func render(_ options: MarkdownRenderOptions, id: String, in webView: WKWebView?) {
            guard let webView else { return }
            let previousID = pending?.1 ?? rendered?.1
            if previousID != id, selection != nil {
                selection = nil
                parent.onSelection?(nil)
            }
            guard ready else { pending = (options, id); return }
            let fonts = AppFonts.shared.settings
            let sameDocument = rendered?.1 == id
            var payload: [String: Any] = [
                "markdown": options.markdown,
                "lineOffset": options.lineOffset,
                "title": options.title as Any,
                "mdx": options.mdx,
                "highlight": options.highlight as Any,
                "anchor": options.anchor as Any,
                "emptyText": options.emptyText,
                "base": "artel-res://local/root/" + (options.baseDir.isEmpty ? "" : Self.encodePath(options.baseDir) + "/"),
                "font": fonts.preview.family.map { "\"\($0)\", -apple-system, sans-serif" } ?? "-apple-system, BlinkMacSystemFont, sans-serif",
                "fontSize": fonts.preview.size,
                "codeFont": fonts.code.family.map { "\"\($0)\", ui-monospace, Menlo, monospace" } ?? "ui-monospace, \"SF Mono\", Menlo, monospace",
                "keepScroll": sameDocument && options.highlight == nil && options.anchor == nil,
                "excalidrawModule": ExcalidrawAddon.shared.isInstalled ? "artel-res://local/ext/excalidraw/entry.js" : NSNull(),
            ]
            if rendered == nil { payload["theme"] = MarkdownWebView.previewStyle }
            pending = nil
            rendered = (options, id)
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("window.artel && window.artel.render(\(json))")
        }

        static func encodePath(_ path: String) -> String {
            path.split(separator: "/").map {
                String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? String($0)
            }.joined(separator: "/")
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let scheme = action.request.url?.scheme
            if (scheme == ArtelResourceHandler.scheme || scheme == "about") && action.navigationType == .other {
                decisionHandler(.allow)
            } else {
                if let url = action.request.url { parent.onLink(url.absoluteString) }
                decisionHandler(.cancel)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            pending = rendered
            rendered = nil
            webView.load(URLRequest(url: MarkdownWebView.pageURL))
        }
    }

    final class PreviewWebView: WKWebView {
        weak var coordinator: Coordinator?

        override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
            super.willOpenMenu(menu, with: event)
            menu.items.removeAll { $0.identifier?.rawValue == "WKMenuItemIdentifierReload" }
            guard let coordinator, coordinator.parent.askAgent != nil, coordinator.selection != nil else { return }
            let item = NSMenuItem(title: "Ask Agent to Change Selection…", action: #selector(askAgent(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }

        @objc private func askAgent(_ sender: Any?) {
            guard let coordinator, let selection = coordinator.selection else { return }
            coordinator.parent.askAgent?(selection)
        }
    }

    static let pageURL = URL(string: "artel-res://local/app/index.html")!

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WKWebView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 160))
    }

    private static let previewStyle: [String: String] = {
        func css(_ color: Color, _ scheme: ColorScheme) -> String {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let value = color.resolve(in: environment)
            let channels = [value.red, value.green, value.blue].map { String(Int(($0 * 255).rounded())) }
            return "rgb(\(channels.joined(separator: " ")) / \(value.opacity))"
        }
        let colors = [
            "fg": ArtelTheme.controlText, "fg-muted": ArtelTheme.muted, "border": ArtelTheme.hairlineStrong,
            "code-bg": ArtelTheme.selection, "link": ArtelTheme.accent, "tip": ArtelTheme.emerald,
            "info": ArtelTheme.sky, "warning": ArtelTheme.amber, "danger": ArtelTheme.crimson, "important": ArtelTheme.violet
        ]
        var variables = colors.mapValues { "light-dark(\(css($0, .light)), \(css($0, .dark)))" }
        variables["gutter"] = "\(WindowMetrics.documentInset)px"
        variables["radius"] = "\(WindowMetrics.radius)px"
        return variables
    }()

    static func currentFontsKey() -> String {
        let fonts = AppFonts.shared.settings
        return "\(fonts.preview.family ?? "")\(fonts.preview.size)\(fonts.code.family ?? "")|\(ExcalidrawAddon.shared.revision)"
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator.handler, forURLScheme: ArtelResourceHandler.scheme)
        config.userContentController.add(WeakMessageHandler(context.coordinator), name: "artel")
        config.websiteDataStore = .nonPersistent()
        let web = PreviewWebView(frame: .zero, configuration: config)
        web.coordinator = context.coordinator
        web.navigationDelegate = context.coordinator
        web.setValue(false, forKey: "drawsBackground")
        web.allowsMagnification = true
        context.coordinator.handler.root = root
        context.coordinator.handler.fallbackRoot = fallbackRoot
        context.coordinator.fontsKey = Self.currentFontsKey()
        if DocsRendererResources.isAvailable {
            web.load(URLRequest(url: Self.pageURL))
        } else {
            web.loadHTMLString("<p style='font:13px -apple-system;color:gray;padding:16px'>Preview unavailable: renderer files are missing. Run scripts/fetch-docs-web.sh and rebuild the app.</p>", baseURL: nil)
        }
        context.coordinator.render(options, id: documentID, in: web)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.handler.root = root
        c.handler.fallbackRoot = fallbackRoot
        let fontsKey = Self.currentFontsKey()
        let last = c.pending ?? c.rendered
        if last?.0 != options || last?.1 != documentID || c.fontsKey != fontsKey {
            c.fontsKey = fontsKey
            c.render(options, id: documentID, in: web)
        }
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "artel")
    }
}

private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
