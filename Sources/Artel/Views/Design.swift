import ArtelCore
import AppKit
import SwiftUI

enum ArtelTheme {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: dynamicNS(light: light, dark: dark))
    }

    fileprivate static func dynamicNS(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static let canvas = dynamic(light: rgb(0xF3F4F6), dark: rgb(0x0B0C0E))
    static let surface = dynamic(light: rgb(0xFFFFFF), dark: rgb(0x111215))
    static let surfaceElevated = dynamic(light: rgb(0xFAFAFB), dark: rgb(0x16181D))
    static let surfaceSubtle = dynamic(light: rgb(0xF1F2F5), dark: rgb(0x1A1D24))

    static let sidebar = dynamic(light: rgb(0xF3F4F6), dark: rgb(0x1D1E22))
    static let workspaceBackground = TerminalProfile.Palette.graphite.adaptiveColor(\.background)
    static let workspace = Color(nsColor: workspaceBackground)
    static let workspaceSecondary = Color(nsColor: TerminalProfile.Palette.graphite.adaptiveColor(\.foreground))
    static let controlText = dynamic(light: rgb(0x191B22), dark: rgb(0xF2F3F7))
    static let workspaceMuted = dynamic(light: rgb(0x656979), dark: rgb(0x989AA5))
    static let paneHeader = dynamic(light: rgb(0xFAFAFB), dark: rgb(0x1B1C20))

    static let hairline = dynamic(light: NSColor.black.withAlphaComponent(0.08),
                                  dark: NSColor.white.withAlphaComponent(0.08))
    static let hairlineStrong = dynamic(light: NSColor.black.withAlphaComponent(0.15),
                                        dark: NSColor.white.withAlphaComponent(0.14))
    static let hairlineHighContrast = dynamic(light: NSColor.black.withAlphaComponent(0.55),
                                              dark: NSColor.white.withAlphaComponent(0.28))
    static let hover = dynamic(light: NSColor.black.withAlphaComponent(0.035),
                               dark: NSColor.white.withAlphaComponent(0.045))
    static let selection = dynamic(light: NSColor.black.withAlphaComponent(0.065),
                                   dark: NSColor.white.withAlphaComponent(0.085))

    static let accent = dynamic(light: rgb(0x474CC6), dark: rgb(0x95A2FF))
    static let emerald = dynamic(light: rgb(0x116637), dark: rgb(0x22C55E))
    static let amber = dynamic(light: rgb(0x874B05), dark: rgb(0xF59E0B))
    static let coral = dynamic(light: rgb(0x9D3D09), dark: rgb(0xFB923C))
    static let crimson = dynamic(light: rgb(0xB01F3E), dark: rgb(0xFF6B7F))
    static let violet = dynamic(light: rgb(0x7432B8), dark: rgb(0xC29BFF))
    static let sky = dynamic(light: rgb(0x08628C), dark: rgb(0x38BDF8))
    static let muted = dynamic(light: rgb(0x555D6B), dark: rgb(0x9DA5B3))
    static let onSolid = dynamic(light: .white, dark: rgb(0x0B0C0E))
}

struct TerminalColors {
    let background: UInt32
    let foreground: UInt32
    let selection: UInt32
    let ansi: [UInt32]

    static let dark = TerminalColors(
        background: 0x18191C, foreground: 0xB3B5BE, selection: 0x34394B,
        ansi: [0x18191C, 0xF59993, 0x73D4A9, 0xF6BF7D, 0xADBBFF, 0xD7A7FF, 0x80D4DE, 0xB3B5BE,
               0x989AA5, 0xFFABA5, 0x91EBC6, 0xFFE09F, 0xC4CEFF, 0xE4C0FF, 0x94F1FB, 0xE9EAED]
    )
    static let light = TerminalColors(
        background: 0xFFFFFF, foreground: 0x505462, selection: 0xDCE3EF,
        ansi: [0x22242B, 0xB63438, 0x147654, 0x95540A, 0x4053B2, 0x7B388F, 0x00636C, 0xE2E3E7,
               0x656979, 0xBE3346, 0x187551, 0x946110, 0x2366C2, 0x904EA7, 0x0D717B, 0xFFFFFF]
    )
    static let oceanLight = TerminalColors(
        background: 0xF2F8FC, foreground: 0x29465B, selection: 0xC9E2F3,
        ansi: [0x16283B, 0xAF3447, 0x08715C, 0x875508, 0x215B9B, 0x78458D, 0x036779, 0xD9E7F0,
               0x576F81, 0xC02C42, 0x08795E, 0x91600F, 0x1B65B2, 0x8744A2, 0x007185, 0xFFFFFF]
    )
    static let oceanDark = TerminalColors(
        background: 0x102032, foreground: 0xDCEAF5, selection: 0x1D3550,
        ansi: [0x16283B, 0xFF818D, 0x63D6B0, 0xF5C77C, 0x80B9FF, 0xD7A7FF, 0x5DD9EB, 0xCEDDE9,
               0x879FB4, 0xFFA0A8, 0x91EBC6, 0xFFE09F, 0xAFD4FF, 0xE4C0FF, 0x94F1FB, 0xF3FAFF]
    )
    static let paper = TerminalColors(
        background: 0xFCFAF5, foreground: 0x242B36, selection: 0xDCE3EF,
        ansi: [0x242B36, 0xA72A38, 0x176246, 0x805800, 0x2755AA, 0x7B388F, 0x00636C, 0xD7D6D1,
               0x686865, 0xBE3346, 0x187551, 0x946110, 0x2366C2, 0x904EA7, 0x0D717B, 0xFFFFFF]
    )
}

extension TerminalProfile.Palette {
    var colors: (light: TerminalColors, dark: TerminalColors) {
        switch self {
        case .graphite: (.light, .dark)
        case .ocean: (.oceanLight, .oceanDark)
        case .paper: (.paper, .paper)
        }
    }

    func adaptiveColor(_ component: (TerminalColors) -> UInt32) -> NSColor {
        let variants = colors
        return ArtelTheme.dynamicNS(light: ArtelTheme.rgb(component(variants.light)),
                                    dark: ArtelTheme.rgb(component(variants.dark)))
    }
}

enum ProjectPalette {
    struct Swatch {
        let name: String
        let color: Color
    }

    static let swatches: [Swatch] = [
        Swatch(name: "Purple", color: .purple),
        Swatch(name: "Lilac", color: Color(red: 0.62, green: 0.52, blue: 0.84)),
        Swatch(name: "Indigo", color: .indigo),
        Swatch(name: "Brown", color: .brown),
        Swatch(name: "Plum", color: Color(red: 0.56, green: 0.27, blue: 0.52)),
        Swatch(name: "Olive", color: Color(red: 0.47, green: 0.50, blue: 0.22)),
        Swatch(name: "Graphite", color: Color(red: 0.36, green: 0.40, blue: 0.47)),
        Swatch(name: "Sand", color: Color(red: 0.66, green: 0.58, blue: 0.42)),
    ]

    static var colors: [Color] { swatches.map(\.color) }
    static func index(_ i: Int) -> Int { ((i % swatches.count) + swatches.count) % swatches.count }
    static func color(_ i: Int) -> Color { swatches[index(i)].color }
    static func name(_ i: Int) -> String { swatches[index(i)].name }

    @MainActor static func menuImage(for project: Project, size: CGFloat = 14) -> NSImage {
        guard let icon = project.icon else { return swatchImage(project.colorIndex, size: size - 2) }
        let text = NSAttributedString(string: icon, attributes: [.font: NSFont.systemFont(ofSize: size - 2)])
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let s = text.size()
            text.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2))
            return true
        }
        image.isTemplate = false
        return image
    }

    @MainActor static func swatchImage(_ i: Int, size: CGFloat = 12) -> NSImage {
        let color = NSColor(color(i))
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: size * 0.25, yRadius: size * 0.25).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct ProjectBadge: View {
    let project: Project?
    var size: CGFloat = 16

    var body: some View {
        if let icon = project?.icon {
            Text(icon)
                .font(.system(size: size * 0.85))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
                .help(project.map { "Project \($0.name)" } ?? "")
        } else {
            letterBadge
        }
    }

    private var letterBadge: some View {
        let name = project?.name ?? "?"
        return Rectangle()
            .fill(ProjectPalette.color(project?.colorIndex ?? 0).gradient)
            .frame(width: size, height: size)
            .overlay {
                if size >= 13 {
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
            .help(project.map { "Project \($0.name)" } ?? "")
    }
}

extension TaskStatus {
    var color: Color {
        switch self {
        case .new: ArtelTheme.muted
        case .inProgress: ArtelTheme.accent
        case .done: ArtelTheme.emerald
        }
    }

    var symbol: String {
        switch self {
        case .new: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .done: "checkmark.circle.fill"
        }
    }
}

struct StatusDot: View {
    let status: TaskStatus

    var body: some View {
        Image(systemName: status.symbol)
            .font(.caption)
            .foregroundStyle(status.color)
            .accessibilityLabel(status.title)
    }
}

extension SessionStatus {
    var attentionColor: Color {
        activity == .waitingPermission && pendingRisk == .high ? ArtelTheme.crimson : activity.color
    }
}

extension SessionActivity {
    var workspaceSymbol: String {
        switch self {
        case .working: "circle.dotted"
        case .waitingPermission: "exclamationmark.shield"
        case .waitingInput: "questionmark.bubble"
        case .idle: "checkmark.circle"
        default: symbol
        }
    }

    var color: Color {
        switch self {
        case .starting: ArtelTheme.muted
        case .working: ArtelTheme.accent
        case .waitingInput: ArtelTheme.coral
        case .waitingPermission: ArtelTheme.amber
        case .ready: ArtelTheme.sky
        case .idle: ArtelTheme.emerald
        case .error: ArtelTheme.crimson
        case .exited: ArtelTheme.muted.opacity(0.7)
        }
    }

    var symbol: String {
        switch self {
        case .starting: "hourglass"
        case .working: "bolt.fill"
        case .waitingInput: "questionmark.bubble.fill"
        case .waitingPermission: "hand.raised.fill"
        case .ready: "circle.dashed"
        case .idle: "checkmark.circle.fill"
        case .error: "exclamationmark.triangle.fill"
        case .exited: "stop.circle"
        }
    }
}

struct ActivityBadge: View {
    let activity: SessionActivity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            if activity == .working {
                Circle()
                    .fill(activity.color)
                    .frame(width: 6, height: 6)
                    .modifier(PulseModifier(active: !reduceMotion))
            } else {
                Image(systemName: activity.symbol)
                    .font(.system(size: 9, weight: .semibold))
            }
            Text(activity.title)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
        }
        .foregroundStyle(activity.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(activity.color.opacity(0.10))
        .hairlineBorder(activity.color.opacity(0.25))
        .fixedSize()
    }
}

private struct PulseModifier: ViewModifier {
    let active: Bool
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(active && dimmed ? 0.35 : 1)
            .onAppear {
                guard active else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    dimmed = true
                }
            }
    }
}

struct HairlineColor {
    @MainActor static func border(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? ArtelTheme.hairlineHighContrast : ArtelTheme.hairline
    }
}

struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class Probe: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.onWindow = onWindow
        if let window = nsView.window { DispatchQueue.main.async { onWindow(window) } }
    }
}

@MainActor final class FileWatcher {
    private var source: DispatchSourceFileSystemObject?
    private let url: URL
    private let onChange: () -> Void

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        arm()
    }

    deinit { source?.cancel() }

    private func arm() {
        source?.cancel()
        source = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.arm() }
            return
        }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete],
                                                          queue: .main)
        s.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.source else { return }
                let replaced = !source.data.intersection([.rename, .delete]).isEmpty
                self.onChange()
                if replaced {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.arm() }
                }
            }
        }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
    }
}
