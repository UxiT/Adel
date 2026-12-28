import Foundation

public struct AgentBoard: Sendable {
    public enum State: CaseIterable, Sendable {
        case inProgress, needsYou, ready, finished

        init?(_ activity: SessionActivity) {
            switch activity {
            case .starting, .working: self = .inProgress
            case .waitingPermission, .waitingInput, .error: self = .needsYou
            case .ready: self = .ready
            case .idle: self = .finished
            case .exited: return nil
            }
        }
    }

    public enum Node: Hashable, Sendable {
        case agent(String, CustomAgentScope)
        case project(UUID)
        case state(State)
    }

    public struct Session: Identifiable, Sendable {
        public let record: SessionRecord
        public let project: Project
        public let agent: Node
        public let agentName: String
        public let agentIcon: String?
        public let activity: SessionActivity
        public let since: Date
        public let state: State
        public var id: String { record.id }

        public func touches(_ node: Node) -> Bool {
            node == agent || node == .project(project.id) || node == .state(state)
        }
    }

    public struct Card: Identifiable, Sendable {
        public let id: Node
        public let sessions: [Session]
        public let featured: Session

        fileprivate init?(_ id: Node, _ sessions: [Session]?) {
            guard let sessions, let latest = sessions.first else { return nil }
            self.id = id
            self.sessions = sessions
            featured = sessions.last { $0.activity.needsAttention }
                ?? sessions.first { $0.state == .inProgress }
                ?? latest
        }
    }

    public let agents: [Card]
    public let projects: [Card]
    public let states: [Card]
    public let sessionCount: Int

    public init(projects: [Project], sessions: [SessionRecord], customAgents: [CustomAgent],
                snapshot: (String) -> (activity: SessionActivity, since: Date)) {
        let byID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let profiles = Dictionary(customAgents.map { (Node.agent($0.id, $0.scope), $0) },
                                  uniquingKeysWith: { first, _ in first })
        var agentOrder: [Node] = []
        var seen = Set<Node>()
        var live: [Session] = []
        for record in sessions where !record.isTerminal && !record.exited {
            guard let project = byID[record.projectID] else { continue }
            let (activity, since) = snapshot(record.id)
            guard let state = State(activity) else { continue }
            let id = record.agentID
            let profile = profiles[.agent(id, .project(project.id))] ?? profiles[.agent(id, .global)]
            let agent = CodingAgents.find(id: id, custom: profile.map { [$0] } ?? [])
            let key = Node.agent(id, (agent as? CustomAgent)?.scope ?? .global)
            if seen.insert(key).inserted { agentOrder.append(key) }
            live.append(Session(record: record, project: project, agent: key,
                                agentName: agent?.displayName ?? id, agentIcon: agent?.iconSymbol,
                                activity: activity, since: since == .distantPast ? record.createdAt : since, state: state))
        }
        live.sort { $0.since > $1.since }
        let byAgent = Dictionary(grouping: live, by: \.agent)
        let byProject = Dictionary(grouping: live, by: \.project.id)
        let byState = Dictionary(grouping: live, by: \.state)
        agents = agentOrder.compactMap { Card($0, byAgent[$0]) }
        self.projects = projects.compactMap { Card(.project($0.id), byProject[$0.id]) }
        states = State.allCases.compactMap { Card(.state($0), byState[$0]) }
        sessionCount = live.count
    }
}
