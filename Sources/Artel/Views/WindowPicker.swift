import ArtelCore
import SwiftUI

struct WindowPicker<Value: Equatable>: View {
    struct Option {
        let value: Value
        let title: String
        var project: Project?
        var divider = false
        var shortTitle: String?
    }

    let title: String
    @Binding var selection: Value
    let options: [Option]
    var singleLineRowLimit: Int?
    var icon: String?
    var showsLabel = false
    var grouped = false
    var fallback: String?
    var tint: Color?
    var inline = false
    private let rowHeight = WindowMetrics.pickerHeight
    private let rowSpacing: CGFloat = 2
    @State private var presented = false
    @State private var hovering = false
    @State private var highlighted: Int?
    @State private var search = ""
    @State private var lastKey = ContinuousClock.now
    @FocusState private var focused: Bool

    private var selectedIndex: Int? {
        let current = selection
        return options.firstIndex { $0.value == current }
    }

    var body: some View {
        if showsLabel {
            LabeledContent(title) { control }
        } else {
            control
        }
    }

    private var control: some View {
        let selected = selectedIndex.map { options[$0] }
        let project = selected?.project
        let value = selected?.title ?? fallback ?? title
        let singleLine = singleLineRowLimit != nil || selected?.shortTitle != nil
        let color = tint ?? ArtelTheme.controlText
        return Button { presented.toggle() } label: {
            HStack(spacing: 10) {
                if let project {
                    ProjectBadge(project: project, size: 17)
                } else if let icon {
                    Image(systemName: icon).foregroundStyle(ArtelTheme.workspaceSecondary).fixedSize()
                }
                Text(selected?.shortTitle ?? value)
                    .lineLimit(singleLine || inline ? 1 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .truncationMode(.middle)
                    .frame(maxWidth: showsLabel || singleLine ? .infinity : nil, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(presented ? ArtelTheme.accent : ArtelTheme.workspaceSecondary)
                    .frame(width: 12)
            }
            .font(.system(size: 13, weight: project == nil ? .medium : .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, inline ? 4 : 7)
            .frame(minHeight: inline ? WindowMetrics.controlHeight : WindowMetrics.pickerHeight, maxHeight: grouped ? .infinity : nil)
            .background(presented || hovering ? ArtelTheme.selection : ArtelTheme.hover)
            .windowBorder(presented ? ArtelTheme.accent : grouped ? .clear : ArtelTheme.hairlineStrong,
                          radius: grouped ? 0 : WindowMetrics.radius)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(options.isEmpty)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .help("\(title) · \(value)")
        .adelPopover(isPresented: $presented, arrowEdge: .bottom) {
            optionList
        }
    }

    private var rows: some View {
        ForEach(options.indices, id: \.self) { index in
            let option = options[index]
            if option.divider {
                Divider().padding(.horizontal, 7).padding(.vertical, 2)
            }
            row(option, at: index).id(index)
        }
    }

    @ViewBuilder private var listContent: some View {
        let limit = singleLineRowLimit ?? 9
        if options.count <= limit {
            PickerListLayout {
                VStack(spacing: rowSpacing) { rows }
            }
        } else {
            let content = LazyVStack(spacing: rowSpacing) { rows }
            let height = CGFloat(limit) * (rowHeight + rowSpacing) - rowSpacing
            if singleLineRowLimit != nil {
                ScrollView { content }
                    .frame(width: 340, height: height)
                    .modifier(ThinPickerScroller())
            } else {
                ScrollView { content.frame(width: 340) }
                    .frame(height: height)
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var optionList: some View {
        ScrollViewReader { proxy in
            listContent.fixedSize()
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear {
                focused = true
                highlighted = nil
                search = ""
                if let selectedIndex { proxy.scrollTo(selectedIndex, anchor: .center) }
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                search = ""
                let current = highlighted ?? selectedIndex ?? 0
                let next = current + (key.key == .downArrow ? 1 : -1)
                if options.indices.contains(next) {
                    highlighted = next
                    proxy.scrollTo(next)
                }
                return .handled
            }
            .onKeyPress(characters: .alphanumerics, phases: .down) { key in
                guard key.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                let now = ContinuousClock.now
                if now - lastKey > .seconds(1) { search = "" }
                lastKey = now
                search += key.characters.lowercased()
                if let index = options.firstIndex(where: { $0.title.lowercased().hasPrefix(search) }) {
                    highlighted = index
                    proxy.scrollTo(index)
                }
                return .handled
            }
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                if let index = highlighted ?? selectedIndex { choose(index) }
                return .handled
            }
            .onExitCommand { presented = false }
        }
    }

    private func row(_ option: Option, at index: Int) -> some View {
        let selected = option.value == selection
        return Button { choose(index) } label: {
            HStack(spacing: 10) {
                if let project = option.project { ProjectBadge(project: project, size: 16) }
                Text(option.title)
                    .lineLimit(singleLineRowLimit == nil ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ArtelTheme.accent)
                    .frame(width: 14)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? ArtelTheme.accent : ArtelTheme.controlText)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: rowHeight, maxHeight: singleLineRowLimit == nil ? nil : rowHeight)
            .background(highlighted == index ? ArtelTheme.selection : selected ? ArtelTheme.accent.opacity(0.1) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(option.title)
        .onHover { inside in
            if inside { highlighted = index }
            else if highlighted == index { highlighted = nil }
        }
    }

    private func choose(_ index: Int) {
        guard options.indices.contains(index) else { return }
        presented = false
        selection = options[index].value
    }
}

private struct PickerListLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let list = subviews.first else { return .zero }
        let width = min(380, max(188, list.sizeThatFits(.unspecified).width))
        let height = list.sizeThatFits(.init(width: width, height: nil)).height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct ThinPickerScroller: ViewModifier {
    @State private var position = ScrollPosition(edge: .top)
    @State private var geometry: ScrollGeometry?
    @State private var dragStart: CGFloat?

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, value in
                geometry = value
            }
            .overlay(alignment: .topTrailing) {
                if let geometry, geometry.contentSize.height > geometry.containerSize.height {
                    thumb(for: geometry)
                }
            }
    }

    private func thumb(for geometry: ScrollGeometry) -> some View {
        let height = geometry.containerSize.height
        let range = geometry.contentSize.height - height
        let offset = geometry.visibleRect.minY
        let track = height - 12
        let length = max(20, track * height / geometry.contentSize.height)
        let travel = max(1, track - length)
        return Capsule()
            .fill(ArtelTheme.workspaceSecondary.opacity(dragStart == nil ? 0.6 : 1))
            .frame(width: 3, height: length)
            .frame(width: 11)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let start = dragStart ?? offset
                dragStart = start
                let y = start + value.translation.height * range / travel
                position.scrollTo(y: min(range, max(0, y)))
            }.onEnded { _ in dragStart = nil })
            .offset(y: 6 + travel * min(1, max(0, offset / range)))
    }
}
