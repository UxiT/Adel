import Foundation

enum TerminalAgentPrompt {
    case claude, codex, kimi

    init?(command: String) {
        switch (command as NSString).lastPathComponent.lowercased() {
        case "claude", "claude-code": self = .claude
        case "codex", "codex-cli": self = .codex
        case "kimi", "kimi-cli": self = .kimi
        default: return nil
        }
    }

    private var marker: Character {
        switch self {
        case .claude: "❯"
        case .codex: "›"
        case .kimi: ">"
        }
    }

    private func isHeader(_ line: String) -> Bool {
        guard line.first != marker else { return false }
        return switch self {
        case .claude: line.contains("Claude Code v")
        case .codex: line.contains(">_ OpenAI Codex")
        case .kimi: line.contains("Kimi Code CLI") || line.contains("Kimi CLI v")
        }
    }

    func submitted(in pane: String) -> String? {
        let lines = pane.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let start = lines.lastIndex(where: isHeader).map { $0 + 1 } ?? 0
        var candidate: String?
        for line in lines[start...] {
            if line.first == marker, line.count == 1 || line.dropFirst().first?.isWhitespace == true {
                if let candidate { return candidate }
                let text = line.dropFirst().trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, !text.hasPrefix("/"), !text.hasPrefix("[Pasted"),
                      text != "Ask Codex to do anything" else { continue }
                if start == 0, let executable = text.split(whereSeparator: \.isWhitespace).first,
                   TerminalAgentPrompt(command: String(executable)) == self { continue }
                let rest = text.drop(while: \.isNumber)
                if rest.startIndex != text.startIndex && (rest.hasPrefix(". ") || rest.hasPrefix(") ")) { continue }
                candidate = text
            } else if let candidate, line.lowercased().contains("esc to interrupt") {
                return candidate
            }
        }
        return nil
    }
}

extension Tmux {
    public func terminalAgentPrompt(_ name: String) -> (recognized: Bool, prompt: String?) {
        guard let command = currentCommand(name), let agent = TerminalAgentPrompt(command: command),
              let result = try? tmux(["capture-pane", "-p", "-J", "-t", "=\(name):"]), result.ok else {
            return (false, nil)
        }
        return (true, agent.submitted(in: result.stdout))
    }
}
