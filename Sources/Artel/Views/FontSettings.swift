import ArtelCore
import SwiftUI

struct FontSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            FontRow(title: "Session Terminal", note: "Agent sessions, setup windows and terminal profiles without a custom font.",
                    choice: $model.state.settings.fonts.terminal, monospaced: true,
                    defaultSize: FontSettings.defaults.terminal.size)
            FontRow(title: "Text Editor", note: "Task text, prompts, project documents, templates.",
                    choice: $model.state.settings.fonts.editor, monospaced: false,
                    defaultSize: FontSettings.defaults.editor.size)
            FontRow(title: "Markdown Preview", note: "Preview mode and agent replies in the history.",
                    choice: $model.state.settings.fonts.preview, monospaced: false,
                    defaultSize: FontSettings.defaults.preview.size)
            FontRow(title: "Code and Files", note: "Diffs and file contents; the family is also used for code in the editor and preview.",
                    choice: $model.state.settings.fonts.code, monospaced: true,
                    defaultSize: FontSettings.defaults.code.size)
            Section {
                Button("Reset All Fonts") { model.state.settings.fonts = FontSettings() }
                    .disabled(model.state.settings.fonts == FontSettings())
            }
        }
        .windowForm()
    }
}

private struct FontRow: View {
    let title: String
    let note: String
    @Binding var choice: FontChoice
    let monospaced: Bool
    let defaultSize: Double

    var body: some View {
        Section {
            FontControls(choice: $choice, monospaced: monospaced)
            Text(monospaced ? "Claude Code ⌥ Kimi — 0123 {}[]" : "The quick brown fox jumps over the lazy dog")
                .font(choice.font(monospaced: monospaced))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Font sample")
        } header: {
            HStack {
                Text(title)
                Spacer()
                if choice != FontChoice(size: defaultSize) {
                    Button("Default") { choice = FontChoice(size: defaultSize) }
                        .buttonStyle(WindowLinkStyle()).font(.caption)
                }
            }
        } footer: {
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct FontControls: View {
    @Binding var choice: FontChoice
    let monospaced: Bool

    private var families: [String] { monospaced ? FontFamilies.monospaced : FontFamilies.all }

    private var options: [WindowPicker<String?>.Option] {
        let names = families
        var options = [WindowPicker<String?>.Option(value: nil, title: monospaced ? "System Monospaced" : "System")]
        if let f = choice.family, !names.contains(f) {
            options.append(.init(value: f, title: "\(f) (not installed)"))
        }
        return options + names.map { .init(value: $0, title: $0) }
    }

    var body: some View {
        WindowPicker(title: "Font", selection: $choice.family, options: options, showsLabel: true)
        Stepper(value: $choice.size, in: FontChoice.sizeRange, step: 1) {
            HStack {
                Text("Size")
                Spacer()
                Text("\(Int(choice.size)) pt").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
