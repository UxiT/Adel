import SwiftUI

enum WindowMetrics {
    static let documentInset: CGFloat = 18
    static let sheetInset: CGFloat = 18
    static let sheetHeaderHeight: CGFloat = 50
    static let toolbarHeight: CGFloat = 46
    static let toolbarInset: CGFloat = 14
    static let toolSpacing: CGFloat = 6
    static let sidebarInset: CGFloat = 12
    static let collapsedSidebarWidth: CGFloat = 36
    static let controlSpacing: CGFloat = 8
    static let sectionSpacing: CGFloat = 16
    static let controlHeight: CGFloat = 28
    static let compactHeight: CGFloat = 23
    static let iconSize: CGFloat = 26
    static let pickerHeight: CGFloat = 32
    static let radius: CGFloat = 6
    static let documentTitle = Font.system(size: 18, weight: .semibold)
    static let heading = Font.system(size: 15, weight: .semibold)
    static let tab = Font.system(size: 13, weight: .medium)
    static let label = Font.system(size: 12, weight: .medium)
    static let metadata = Font.system(size: 11)
}

private struct WindowBorder: ViewModifier {
    @Environment(\.pixelLength) private var pixel
    let color: Color
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.clipShape(shape)
            .overlay { shape.strokeBorder(color, lineWidth: pixel).allowsHitTesting(false) }
    }
}

extension View {
    func windowBorder(_ color: Color = ArtelTheme.hairlineStrong, radius: CGFloat = WindowMetrics.radius) -> some View {
        modifier(WindowBorder(color: color, radius: radius))
    }

    func hairlineBorder(_ color: Color = ArtelTheme.hairlineStrong) -> some View {
        overlay { Rectangle().strokeBorder(color, lineWidth: 1).allowsHitTesting(false) }
    }

    func sheetHeader() -> some View {
        padding(.horizontal, WindowMetrics.sheetInset)
            .frame(minHeight: WindowMetrics.sheetHeaderHeight)
            .background(ArtelTheme.paneHeader)
    }

    func windowToolbar() -> some View {
        padding(.horizontal, WindowMetrics.toolbarInset)
            .frame(minHeight: WindowMetrics.toolbarHeight)
            .background(ArtelTheme.paneHeader)
    }

    func windowFooter() -> some View {
        font(WindowMetrics.metadata)
            .foregroundStyle(ArtelTheme.muted)
            .lineLimit(1)
            .padding(.horizontal, WindowMetrics.toolbarInset)
            .frame(height: WindowMetrics.controlHeight)
            .background(ArtelTheme.paneHeader)
    }

    func windowEditor() -> some View {
        scrollContentBackground(.hidden)
            .padding(.vertical, 4)
            .background(ArtelTheme.surface)
            .windowBorder()
    }

    func windowControls() -> some View {
        buttonStyle(WindowButtonStyle())
            .textFieldStyle(WindowFieldStyle())
            .groupBoxStyle(WindowGroupStyle())
            .toggleStyle(WindowCheckboxStyle())
            .tint(ArtelTheme.accent)
            .background(ArtelTheme.paneHeader, ignoresSafeAreaEdges: [])
    }

    func windowForm() -> some View {
        formStyle(WindowFormStyle())
            .labeledContentStyle(WindowLabelStyle())
            .buttonStyle(WindowButtonStyle())
            .textFieldStyle(WindowFieldStyle())
            .toggleStyle(WindowCheckboxStyle())
    }
}

struct WindowButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.keyboardShortcut) private var shortcut

    func makeBody(configuration: Configuration) -> some View {
        WindowButton(configuration: configuration, prominent: prominent || shortcut == .defaultAction)
    }

    private struct WindowButton: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size

        var body: some View {
            let compact = size == .small || size == .mini
            let hover = configuration.isPressed ? ArtelTheme.selection : hovering ? ArtelTheme.hover : .clear
            configuration.label
                .foregroundStyle(prominent ? ArtelTheme.onSolid : configuration.role == .destructive ? ArtelTheme.crimson : .primary)
                .fontWeight(prominent ? .semibold : .medium)
                .padding(.horizontal, compact ? 8 : 11)
                .frame(minHeight: compact ? WindowMetrics.compactHeight : WindowMetrics.controlHeight)
                .background(prominent ? ArtelTheme.accent : hover)
                .windowBorder(prominent ? .clear : ArtelTheme.hairlineStrong)
                .contentShape(Rectangle())
                .opacity(!enabled ? 0.4 : prominent && (configuration.isPressed || hovering) ? 0.85 : 1)
                .onHover { hovering = $0 }
        }
    }
}

struct WindowFieldStyle: TextFieldStyle {
    var focused = false
    var compact = false

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 2 : 4)
            .frame(minHeight: compact ? WindowMetrics.compactHeight : WindowMetrics.controlHeight)
            .background(ArtelTheme.surface)
            .windowBorder(focused ? ArtelTheme.accent : ArtelTheme.hairlineStrong)
    }
}

private struct WindowGroupStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            configuration.label.font(.headline)
            configuration.content
        }
        .padding(12)
        .background(ArtelTheme.surface)
        .windowBorder()
    }
}

private struct WindowFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WindowMetrics.sectionSpacing) {
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        section.header.font(.headline)
                        VStack(spacing: 0) {
                            ForEach(section.content) { row in
                                row.frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                if row.id != section.content.last?.id { Divider() }
                            }
                        }
                        .background(ArtelTheme.surface)
                        .windowBorder()
                        section.footer.font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct WindowLabelStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
                .font(WindowMetrics.label)
                .foregroundStyle(ArtelTheme.workspaceSecondary)
                .frame(width: 128, alignment: .leading)
            configuration.content
        }
    }
}

struct WindowField: View {
    let title: String
    @Binding var text: String
    let prompt: Text?

    init(_ title: String, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text, prompt: prompt).labelsHidden()
        }
    }
}

struct WindowCheckboxStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ArtelTheme.onSolid)
                    .opacity(configuration.isOn ? 1 : 0)
                    .frame(width: 14, height: 14)
                    .background(configuration.isOn ? ArtelTheme.accent : ArtelTheme.surface)
                    .windowBorder(configuration.isOn ? .clear : ArtelTheme.workspaceMuted, radius: 3)
                    .accessibilityHidden(true)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
        }
    }
}

struct WindowSegments<Value: Equatable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    var inline = false
    @State private var hovered: Int?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.0 == selection
                if index > 0 { Divider() }
                Button { selection = option.0 } label: {
                    Text(option.1)
                        .font(WindowMetrics.tab)
                        .padding(.horizontal, 12)
                        .frame(height: inline ? WindowMetrics.controlHeight : WindowMetrics.pickerHeight)
                        .foregroundStyle(selected ? ArtelTheme.accent : ArtelTheme.workspaceSecondary)
                        .background(selected ? ArtelTheme.selection : hovered == index ? ArtelTheme.hover : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hovered = index }
                    else if hovered == index { hovered = nil }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize()
        .windowBorder()
    }
}

struct WindowEmptyState<Actions: View>: View {
    let title: String
    let symbol: String
    var detail: String?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: WindowMetrics.sectionSpacing) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(ArtelTheme.muted)
                .accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            if let detail {
                Text(detail)
                    .multilineTextAlignment(.center)
                    .font(.callout)
                    .foregroundStyle(ArtelTheme.muted)
                    .frame(maxWidth: 380)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10, content: actions).fixedSize()
                VStack(spacing: WindowMetrics.controlSpacing, content: actions)
            }
            .buttonStyle(WindowButtonStyle())
        }
        .padding(WindowMetrics.sectionSpacing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WindowTabStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        TabLabel(configuration: configuration, selected: selected)
    }

    private struct TabLabel: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(selected ? ArtelTheme.controlText : ArtelTheme.muted)
                .frame(height: WindowMetrics.pickerHeight)
                .background(configuration.isPressed ? ArtelTheme.selection : hovering ? ArtelTheme.hover : .clear)
                .overlay(alignment: .bottom) {
                    if selected { Rectangle().fill(ArtelTheme.accent).frame(height: 2) }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

struct WindowLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { hover in
            configuration.label
                .foregroundStyle(ArtelTheme.accent)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .underline(hover)
                .lineLimit(1)
        }
    }
}

private struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hover = false

    var body: some View {
        content(hover).onHover { hover = $0 }
    }
}
