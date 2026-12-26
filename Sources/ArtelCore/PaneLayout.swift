import Foundation

public enum SplitAxis: String, Codable, Sendable, CaseIterable {
    case horizontal
    case vertical
}

public enum PaneDirection: Sendable, CaseIterable {
    case left, right, up, down
}

public struct PaneRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
}

public struct PaneDivider: Equatable, Sendable {
    public var path: [Int]
    public var axis: SplitAxis
    public var rect: PaneRect
    public var container: PaneRect
}

public indirect enum PaneLayout: Hashable, Sendable {
    case pane(String)
    case split(SplitAxis, ratio: Double, PaneLayout, PaneLayout)

    public static let minRatio = 0.08
    public static let maxRatio = 0.92

    public var isSplit: Bool {
        if case .split = self { return true }
        return false
    }

    public var paneIDs: [String] {
        switch self {
        case .pane(let id): [id]
        case .split(_, _, let a, let b): a.paneIDs + b.paneIDs
        }
    }

    public func contains(_ id: String) -> Bool {
        switch self {
        case .pane(let p): p == id
        case .split(_, _, let a, let b): a.contains(id) || b.contains(id)
        }
    }

    public func inserting(_ id: String, nextTo target: String?, axis: SplitAxis) -> PaneLayout {
        guard let target, contains(target) else { return .split(axis, ratio: 0.5, self, .pane(id)) }
        return replacingPane(target) { .split(axis, ratio: 0.5, $0, .pane(id)) }
    }

    public func removing(_ id: String) -> PaneLayout? {
        switch self {
        case .pane(let p):
            return p == id ? nil : self
        case .split(let axis, let ratio, let a, let b):
            switch (a.removing(id), b.removing(id)) {
            case (nil, nil): return nil
            case (let rest?, nil), (nil, let rest?): return rest
            case (let a?, let b?): return .split(axis, ratio: ratio, a, b)
            }
        }
    }

    public func settingRatio(_ ratio: Double, at path: [Int]) -> PaneLayout {
        guard case .split(let axis, let old, let a, let b) = self else { return self }
        guard let head = path.first else {
            return .split(axis, ratio: Self.clamp(ratio.isFinite ? ratio : old), a, b)
        }
        let rest = Array(path.dropFirst())
        return head == 0
            ? .split(axis, ratio: old, a.settingRatio(ratio, at: rest), b)
            : .split(axis, ratio: old, a, b.settingRatio(ratio, at: rest))
    }

    public var equalized: PaneLayout {
        switch self {
        case .pane: self
        case .split(let axis, _, let a, let b):
            .split(axis, ratio: Double(a.count(along: axis)) / Double(a.count(along: axis) + b.count(along: axis)),
                   a.equalized, b.equalized)
        }
    }

    public func frames(in rect: PaneRect, gap: Double = 0) -> [String: PaneRect] {
        var result: [String: PaneRect] = [:]
        walk(rect, gap: gap, path: []) { node, rect, _ in
            if case .pane(let id) = node { result[id] = rect }
        }
        return result
    }

    public func dividers(in rect: PaneRect, gap: Double = 0) -> [PaneDivider] {
        var result: [PaneDivider] = []
        walk(rect, gap: gap, path: []) { node, rect, path in
            guard case .split(let axis, let ratio, _, _) = node else { return }
            let first = Self.halves(rect, axis: axis, ratio: ratio, gap: gap).0
            let handle = axis == .horizontal
                ? PaneRect(x: first.maxX, y: rect.y, width: gap, height: rect.height)
                : PaneRect(x: rect.x, y: first.maxY, width: rect.width, height: gap)
            result.append(PaneDivider(path: path, axis: axis, rect: handle, container: rect))
        }
        return result
    }

    public static func ratio(for position: Double, in container: PaneRect, axis: SplitAxis, gap: Double,
                             minimum: Double) -> Double {
        let start = axis == .horizontal ? container.x : container.y
        let length = (axis == .horizontal ? container.width : container.height) - gap
        guard length > 0 else { return 0.5 }
        let low = min(0.5, max(minRatio, minimum / length))
        return min(1 - low, max(low, (position - gap / 2 - start) / length))
    }

    public func autoAxis(for id: String?, in rect: PaneRect) -> SplitAxis {
        let frame = id.flatMap { frames(in: rect)[$0] } ?? rect
        return frame.width >= frame.height * 1.6 ? .horizontal : .vertical
    }

    public func neighbor(of id: String, _ direction: PaneDirection, in rect: PaneRect) -> String? {
        let frames = frames(in: rect)
        guard let from = frames[id] else { return nil }
        let eps = 0.5
        var best: (id: String, distance: Double, overlap: Double)?
        for (other, f) in frames where other != id {
            let distance: Double
            let overlap: Double
            switch direction {
            case .left:
                guard f.maxX <= from.x + eps else { continue }
                distance = from.x - f.maxX
                overlap = min(f.maxY, from.maxY) - max(f.y, from.y)
            case .right:
                guard f.x >= from.maxX - eps else { continue }
                distance = f.x - from.maxX
                overlap = min(f.maxY, from.maxY) - max(f.y, from.y)
            case .up:
                guard f.maxY <= from.y + eps else { continue }
                distance = from.y - f.maxY
                overlap = min(f.maxX, from.maxX) - max(f.x, from.x)
            case .down:
                guard f.y >= from.maxY - eps else { continue }
                distance = f.y - from.maxY
                overlap = min(f.maxX, from.maxX) - max(f.x, from.x)
            }
            guard overlap > eps else { continue }
            if let b = best, b.distance < distance - eps || (abs(b.distance - distance) <= eps && b.overlap >= overlap) {
                continue
            }
            best = (other, distance, overlap)
        }
        return best?.id
    }

    public static func grid(_ ids: [String]) -> PaneLayout? {
        guard !ids.isEmpty else { return nil }
        let columns = ids.count <= 3 ? ids.count : Int(Double(ids.count).squareRoot().rounded(.up))
        let rows = stride(from: 0, to: ids.count, by: columns).map { Array(ids[$0..<min($0 + columns, ids.count)]) }
        return even(rows.compactMap { even($0.map(PaneLayout.pane), axis: .horizontal) }, axis: .vertical)
    }

    public static func reconciled(_ layout: PaneLayout?, with ids: [String],
                                  in rect: PaneRect = PaneRect(x: 0, y: 0, width: 1600, height: 900)) -> PaneLayout? {
        let wanted = Set(ids)
        var result = layout
        for id in layout?.paneIDs ?? [] where !wanted.contains(id) {
            result = result?.removing(id)
        }
        if let r = result, Set(r.paneIDs).count != r.paneIDs.count {
            result = grid(r.paneIDs.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } })
        }
        for id in ids where !(result?.contains(id) ?? false) {
            guard let current = result else {
                result = .pane(id)
                continue
            }
            let frames = current.frames(in: rect)
            func area(_ id: String) -> Double { frames[id].map { $0.width * $0.height } ?? 0 }
            let largest = current.paneIDs.max { area($0) < area($1) }
            result = current.inserting(id, nextTo: largest, axis: current.autoAxis(for: largest, in: rect))
        }
        return result
    }

    private static func clamp(_ ratio: Double) -> Double { min(maxRatio, max(minRatio, ratio)) }

    private func count(along axis: SplitAxis) -> Int {
        guard case .split(let a, _, let first, let second) = self, a == axis else { return 1 }
        return first.count(along: axis) + second.count(along: axis)
    }

    private static func even(_ items: [PaneLayout], axis: SplitAxis) -> PaneLayout? {
        guard let first = items.first else { return nil }
        guard items.count > 1 else { return first }
        let half = items.count / 2
        guard let a = even(Array(items[..<half]), axis: axis), let b = even(Array(items[half...]), axis: axis) else { return nil }
        return .split(axis, ratio: Double(half) / Double(items.count), a, b)
    }

    private func replacingPane(_ id: String, with make: (PaneLayout) -> PaneLayout) -> PaneLayout {
        switch self {
        case .pane(let p): p == id ? make(self) : self
        case .split(let axis, let ratio, let a, let b):
            .split(axis, ratio: ratio, a.replacingPane(id, with: make), b.replacingPane(id, with: make))
        }
    }

    private static func halves(_ rect: PaneRect, axis: SplitAxis, ratio: Double, gap: Double) -> (PaneRect, PaneRect) {
        switch axis {
        case .horizontal:
            let w = max(0, rect.width - gap)
            let first = (w * ratio).rounded()
            return (PaneRect(x: rect.x, y: rect.y, width: first, height: rect.height),
                    PaneRect(x: rect.x + first + gap, y: rect.y, width: w - first, height: rect.height))
        case .vertical:
            let h = max(0, rect.height - gap)
            let first = (h * ratio).rounded()
            return (PaneRect(x: rect.x, y: rect.y, width: rect.width, height: first),
                    PaneRect(x: rect.x, y: rect.y + first + gap, width: rect.width, height: h - first))
        }
    }

    private func walk(_ rect: PaneRect, gap: Double, path: [Int], _ visit: (PaneLayout, PaneRect, [Int]) -> Void) {
        visit(self, rect, path)
        guard case .split(let axis, let ratio, let a, let b) = self else { return }
        let (r1, r2) = Self.halves(rect, axis: axis, ratio: ratio, gap: gap)
        a.walk(r1, gap: gap, path: path + [0], visit)
        b.walk(r2, gap: gap, path: path + [1], visit)
    }
}

extension PaneLayout: Codable {
    private enum CodingKeys: String, CodingKey { case pane, axis, ratio, first, second }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let id = try c.decodeIfPresent(String.self, forKey: .pane) {
            self = .pane(id)
            return
        }
        let ratio = try c.decodeIfPresent(Double.self, forKey: .ratio) ?? 0.5
        self = .split(try c.decode(SplitAxis.self, forKey: .axis),
                      ratio: ratio.isFinite ? Self.clamp(ratio) : 0.5,
                      try c.decode(PaneLayout.self, forKey: .first),
                      try c.decode(PaneLayout.self, forKey: .second))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pane(let id):
            try c.encode(id, forKey: .pane)
        case .split(let axis, let ratio, let a, let b):
            try c.encode(axis, forKey: .axis)
            try c.encode(ratio, forKey: .ratio)
            try c.encode(a, forKey: .first)
            try c.encode(b, forKey: .second)
        }
    }
}

public struct TerminalPanel: Codable, Equatable, Hashable, Sendable {
    public let sessionID: String
    public var hidden = false

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

extension WorkspaceTab {
    public var visibleLayout: PaneLayout? {
        guard let panel = terminalPanel, panel.hidden else { return layout }
        return layout?.removing(panel.sessionID)
    }

    public mutating func insertPane(_ id: String, nextTo target: String?, axis: SplitAxis?, in rect: PaneRect) {
        guard let layout else {
            self.layout = .pane(id)
            return
        }
        let direction = axis ?? (visibleLayout ?? layout).autoAxis(for: target, in: rect)
        self.layout = layout.inserting(id, nextTo: target, axis: direction)
    }

    public mutating func reconcilePanes(with sessions: [SessionRecord]) {
        if let panel = terminalPanel, !sessions.contains(where: { $0.id == panel.sessionID && $0.isTerminal }) {
            terminalPanel = nil
        }
        let ids = sessions.map(\.id)
        layout = layout == nil ? PaneLayout.grid(ids) : PaneLayout.reconciled(layout, with: ids)
    }

    public mutating func resizeSplit(_ ratio: Double, at path: [Int]) {
        updateVisibleRatios { $0.settingRatio(ratio, at: path) }
    }

    public mutating func equalizePanes() {
        updateVisibleRatios { $0.equalized }
    }

    private mutating func updateVisibleRatios(_ edit: (PaneLayout) -> PaneLayout) {
        guard let visibleLayout else { return }
        let edited = edit(visibleLayout)
        if let panel = terminalPanel, panel.hidden {
            layout = layout?.applyingRatios(from: edited, hiding: panel.sessionID)
        } else {
            layout = edited
        }
    }

    public mutating func removePane(_ id: String) {
        if id == terminalPanel?.sessionID { terminalPanel = nil }
        layout = layout?.removing(id)
    }
}

extension PaneLayout {
    fileprivate func applyingRatios(from visible: PaneLayout, hiding id: String) -> PaneLayout {
        guard case .split(let axis, let ratio, let a, let b) = self else { return self }
        if a == .pane(id) { return .split(axis, ratio: ratio, a, visible) }
        if b == .pane(id) { return .split(axis, ratio: ratio, visible, b) }
        guard case .split(_, let updated, let first, let second) = visible else { return self }
        return .split(axis, ratio: updated, a.applyingRatios(from: first, hiding: id),
                      b.applyingRatios(from: second, hiding: id))
    }
}
