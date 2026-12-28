import Foundation
import Testing
@testable import ArtelCore

@Suite struct AgentBoardTests {
    let api = Project(name: "API", path: "/api")
    let web = Project(name: "Web", path: "/web")

    private func session(_ id: String, _ project: Project, agent: String = CodexAgent.id) -> SessionRecord {
        SessionRecord(id: id, name: id, projectID: project.id, cwd: project.path, agentID: agent,
                      model: nil, permissionMode: "auto", tabID: UUID())
    }

    @Test func onlyOpenAgentSessions() {
        var terminal = session("shell", api)
        terminal.kind = .terminal
        var stopped = session("stopped", web)
        stopped.exited = true
        let board = AgentBoard(projects: [api], sessions: [terminal, stopped, session("ended", api), session("gone", web)],
                               customAgents: []) { id in
            #expect(id == "ended")
            return (.exited, .now)
        }
        #expect(board.sessionCount == 0)
        #expect(board.agents.isEmpty && board.projects.isEmpty && board.states.isEmpty)
    }

    @Test func routesAcrossTabsAndProjects() throws {
        let sessions = [session("one", api), session("two", web), session("three", api, agent: ClaudeCodeAgent.id)]
        let board = AgentBoard(projects: [web, api], sessions: sessions, customAgents: []) { id in
            (id == "one" ? .working : .idle, .now)
        }
        #expect(board.sessionCount == 3)
        #expect(board.projects.map(\.id) == [.project(web.id), .project(api.id)])
        #expect(board.agents.map { $0.sessions.count } == [2, 1])
        #expect(board.states.map(\.id) == [.state(.inProgress), .state(.finished)])
        let working = try #require(board.states.first?.featured)
        #expect(working.touches(.agent(CodexAgent.id, .global)))
        #expect(working.touches(.project(api.id)))
        #expect(!working.touches(.project(web.id)))
        #expect(!working.touches(.state(.finished)))
        #expect(board.projects.last?.featured.id == "one")
    }

    @Test func reviewOldestRequestBeforeRecentWork() {
        let activities: [SessionActivity] = [.waitingPermission, .waitingInput, .error, .working, .ready, .starting, .idle]
        let sessions = activities.map { session($0.rawValue, api) }
        let board = AgentBoard(projects: [api], sessions: sessions, customAgents: []) { id in
            let index = sessions.firstIndex { $0.id == id }!
            return (activities[index], Date(timeIntervalSince1970: Double(index)))
        }
        #expect(board.projects.first?.featured.activity == .waitingPermission)
        #expect(board.projects.first?.sessions.first?.activity == .idle)
        #expect(board.states.map { $0.sessions.count } == [2, 3, 1, 1])
    }

    @Test func separateProjectProfilesAndPreserveUnknownAgents() {
        let profiles = [CustomAgentScope.global, .project(api.id)].map { scope in
            CustomAgent(config: CustomAgentConfig(id: "review", name: scope.isGlobal ? "Reviewer" : "API reviewer"),
                        scope: scope, fileURL: URL(fileURLWithPath: "/review.toml"))
        }
        let sessions = [session("one", api, agent: "review"), session("two", web, agent: "review"),
                        session("three", web, agent: "removed")]
        let board = AgentBoard(projects: [api, web], sessions: sessions, customAgents: profiles) { _ in
            (.starting, .distantPast)
        }
        #expect(board.agents.map { $0.featured.agentName } == ["API reviewer", "Reviewer", "removed"])
        #expect(board.agents.first?.featured.since == sessions.first?.createdAt)
    }
}
