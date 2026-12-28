import ArtelCore
import AppKit
import SwiftUI

struct LaunchPickers: View {
    @Environment(AppModel.self) private var model
    let projectID: UUID?
    @Binding var agentID: String
    @Binding var modelID: String?
    @Binding var permissionMode: String

    static let customModel = "__custom__"

    var body: some View {
        let agent = model.agent(forID: agentID, projectID: projectID)
        HStack(spacing: 0) {
            WindowPicker(title: "Agent", selection: $agentID, options: model.enabledAgents(for: projectID).map {
                .init(value: $0.agentID, title: $0.displayName)
            }, icon: "chevron.left.forwardslash.chevron.right", grouped: true)
            ArtelTheme.hairlineStrong.frame(width: 1)
            WindowPicker(title: "Model", selection: $modelID, options: agent.models.map {
                .init(value: $0.id, title: $0.id == nil ? "Default model" : $0.title)
            } + [.init(value: Self.customModel, title: "Other…", divider: true)], icon: "cube", grouped: true)
            ArtelTheme.hairlineStrong.frame(width: 1)
            WindowPicker(title: "Permissions", selection: $permissionMode, options: agent.permissionModes.map {
                .init(value: $0, title: permissionTitle($0))
            }, icon: "shield", grouped: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .windowBorder()
    }
}

struct ModelField: View {
    @Binding var model_: String?
    let agent: any CodingAgent
    var showsLabel = false
    private let customTag = LaunchPickers.customModel

    var body: some View {
        let known = agent.models.contains { $0.id == model_ }
        VStack(alignment: .leading, spacing: 6) {
            WindowPicker(title: "Model", selection: Binding(get: { known ? model_ : customTag }, set: { value in
                if value == customTag { if known { model_ = "" } } else { model_ = value }
            }), options: agent.models.map { .init(value: $0.id, title: $0.id == nil ? "Ask at Launch" : $0.title) }
                + [.init(value: customTag, title: "Other…", divider: true)], showsLabel: showsLabel)
            .help("The model passed to the agent. Ask at Launch chooses it in the launch dialog.")
            if !known {
                TextField("Model ID", text: Binding(get: { model_ ?? "" }, set: { model_ = $0 }))
                    .frame(minWidth: 120, maxWidth: showsLabel ? .infinity : 240)
            }
        }
    }
}

struct AgentField: View {
    @Environment(AppModel.self) private var app
    @Binding var agentID: String
    @Binding var model_: String?
    let projectID: UUID?
    var showsLabel = false

    var body: some View {
        let known = app.isKnownAgent(agentID, projectID: projectID)
        let fallback = known ? app.agent(forID: agentID, projectID: projectID).displayName : "\(agentID) (missing)"
        WindowPicker(title: "Agent", selection: Binding(get: { agentID }, set: { newID in
            TaskSettingsFields.switchAgent(to: newID, agentID: $agentID, model: $model_,
                                           resolvedAgent: app.agent(forID: newID, projectID: projectID))
        }), options: app.enabledAgents(for: projectID).map { .init(value: $0.agentID, title: $0.displayName) },
                     showsLabel: showsLabel, fallback: fallback, tint: known ? nil : ArtelTheme.amber)
        .help(known ? "The coding agent the task is launched with" : "Custom agent '\(agentID)' was not found. Choose another agent.")
    }
}

struct MetaRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            content
        }
    }
}

struct TaskSettingsFields: View {
    @Environment(AppModel.self) private var app
    @Binding var model_: String?
    @Binding var agentID: String
    var projectID: UUID? = nil

    private var agent: any CodingAgent { app.agent(forID: agentID, projectID: projectID) }

    static func switchAgent(to newID: String, agentID: Binding<String>, model: Binding<String?>,
                            resolvedAgent: (any CodingAgent)? = nil) {
        agentID.wrappedValue = newID
        let target = resolvedAgent ?? CodingAgents.agent(forID: newID)
        if let m = model.wrappedValue, !target.models.contains(where: { $0.id == m }) {
            model.wrappedValue = nil
        }
    }

    var body: some View {
        MetaRow("Agent") { AgentField(agentID: $agentID, model_: $model_, projectID: projectID) }
        MetaRow("Model") { ModelField(model_: $model_, agent: agent) }
    }
}
