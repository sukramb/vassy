import Foundation

/// The messages Vassy types on its own. They are fixed: only a number and the language from the
/// user's own config vary, and nothing that was read from GitHub or a transcript gets in.
enum Messages {
    static func status(language: String) -> String {
        let ask = "What is done, what is still missing, and what is the next step? Only report, do not change anything."
        let isName = language.range(of: #"^[\p{L}() -]{1,40}\z"#, options: .regularExpression) != nil
        return isName ? ask + " Answer in \(language)." : ask
    }
    static func start(pull n: Int) -> String {
        "Look at pull request #\(n) in this repository and tell me what is missing before it can be merged. Do not change anything yet."
    }
    static func start(issue n: Int) -> String {
        "Look at issue #\(n) in this repository and suggest how to solve it. Do not change anything yet."
    }
}

/// How a new agent session begins.
enum AgentLaunch { case fresh, message(String), resume(String) }

extension Terminal {
    /// The command line that starts the agent. It is typed at a shell prompt, so anything that
    /// could be more than one plain word in quotes is refused.
    static func agentLine(_ agent: Agent, _ launch: AgentLaunch) -> String? {
        switch launch {
        case .fresh: return agent.rawValue
        case .message(let text):
            guard text.first?.isLetter == true, !text.contains("'"), clean(text) == text else { return nil }
            // Grok gets its message from the clipboard (see Store.start).
            return agent == .grok ? agent.rawValue : "\(agent.rawValue) '\(text)'"
        case .resume(let id):
            return agent == .claude && HookEvent.validId(id) && !id.hasPrefix("-") ? "claude --resume \(id)" : nil
        }
    }
}

extension SessionItem {
    /// Not while the agent works, and not where typed text would answer something else: an open
    /// permission dialog or a question that is held for an answer.
    var canAskStatus: Bool { phase != .running && question == nil && !event.needsPermission && tty != nil }

    var folder: String? { registry?.cwd ?? event.cwd }
}
