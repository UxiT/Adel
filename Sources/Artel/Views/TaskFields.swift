import ArtelCore
import AppKit
import SwiftUI

struct ModelField: View {
    @Binding var model_: String?
    let agent: any CodingAgent
    private let customTag = "__custom__"

    var body: some View {
        let known = agent.models.contains { $0.id == model_ }
        HStack {
            Picker("", selection: Binding(get: { known ? model_ : customTag }, set: { v in
                if v == customTag { if known { model_ = "" } } else { model_ = v }
            })) {
                Text("Ask at Launch").tag(String?.none)
                ForEach(agent.models.filter { $0.id != nil }) { m in Text(m.title).tag(m.id) }
                Text("Other…").tag(Optional(customTag))
            }
            .labelsHidden()
            if !known {
                TextField("Model ID", text: Binding(get: { model_ ?? "" }, set: { model_ = $0.isEmpty ? "" : $0 }))
                    .frame(minWidth: 120)
            }
        }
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
        MetaRow("Agent") {
            Picker("", selection: Binding(get: { agentID }, set: { newID in
                Self.switchAgent(to: newID, agentID: $agentID, model: $model_,
                                 resolvedAgent: app.agent(forID: newID, projectID: projectID))
            })) {
                ForEach(app.enabledAgents(for: projectID), id: \.agentID) { agent in
                    Text(agent.displayName).tag(agent.agentID)
                }
            }.labelsHidden()
        }
        MetaRow("Model") { ModelField(model_: $model_, agent: agent) }
    }
}
