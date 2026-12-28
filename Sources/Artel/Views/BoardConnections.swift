import ArtelCore
import SwiftUI

struct BoardConnections: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var active
    let from: [AgentBoard.Card]
    let to: [AgentBoard.Card]
    let highlight: AgentBoard.Node?

    static let spacing: CGFloat = 12
    static let maxCardWidth: CGFloat = 296
    private let inset: CGFloat = 4

    private struct Wire {
        let path: Path
        let color: Color
        let related: Bool
        let working: Bool
        let start: CGPoint
        let end: CGPoint
    }

    var body: some View {
        GeometryReader { geo in
            let wires = connections(in: geo.size)
            let animate = active && !reduceMotion && wires.contains { $0.working && $0.related }
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animate)) { frame in
                Canvas { context, _ in
                    for wire in wires {
                        let color = wire.color.opacity(wire.related ? (highlight == nil ? 0.52 : 0.95) : 0.1)
                        context.stroke(wire.path, with: .color(color), lineWidth: wire.related && highlight != nil ? 1.6 : 1)
                        if animate && wire.working && wire.related {
                            let phase = frame.date.timeIntervalSinceReferenceDate / 2.6
                            let end = (phase - floor(phase)) * 1.14
                            let spark = wire.path.trimmedPath(from: max(0, end - 0.14), to: min(1, end))
                            context.stroke(spark, with: .color(wire.color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        }
                        for point in [wire.start, wire.end] {
                            let port = Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
                            context.fill(port, with: .color(ArtelTheme.surface))
                            context.stroke(port, with: .color(color), lineWidth: 1.25)
                        }
                    }
                }
            }
        }
        .frame(height: 72 + 2 * inset)
        .padding(.vertical, -inset)
        .zIndex(1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func connections(in size: CGSize) -> [Wire] {
        func center(_ index: Int, of count: Int) -> CGFloat {
            let stride = min(Self.maxCardWidth + Self.spacing, (size.width + Self.spacing) / CGFloat(count))
            return size.width / 2 + (CGFloat(index) - CGFloat(count - 1) / 2) * stride
        }

        let targets = Dictionary(to.enumerated().map { ($1.id, $0) }, uniquingKeysWith: min)
        var wires: [Wire] = []
        for (index, card) in from.enumerated() {
            let source = center(index, of: from.count)
            let groups = Dictionary(grouping: card.sessions) { session -> AgentBoard.Node in
                if case .agent = card.id { return .project(session.project.id) }
                return .state(session.state)
            }
            for destination in groups.keys.compactMap({ targets[$0] }).sorted() {
                guard let sessions = groups[to[destination].id] else { continue }
                let target = center(destination, of: to.count)
                let matches = highlight.map { node in sessions.filter { $0.touches(node) } } ?? sessions
                guard let session = matches.first ?? sessions.first else { continue }
                let start = CGPoint(x: source, y: inset)
                let end = CGPoint(x: target, y: size.height - inset)
                let lane = inset + (size.height - 2 * inset) * CGFloat(index + 1) / CGFloat(from.count + 1)
                var path = Path()
                path.move(to: start)
                if abs(target - source) > 1 {
                    let bend = min(7, abs(target - source) / 2, lane - inset, end.y - lane)
                    let a = CGPoint(x: source, y: lane)
                    let b = CGPoint(x: target, y: lane)
                    path.addArc(tangent1End: a, tangent2End: b, radius: bend)
                    path.addArc(tangent1End: b, tangent2End: end, radius: bend)
                }
                path.addLine(to: end)
                wires.append(Wire(path: path, color: session.tint, related: !matches.isEmpty,
                                  working: matches.contains { $0.activity == .working }, start: start, end: end))
            }
        }
        return wires.sorted { !$0.related && $1.related }
    }
}
