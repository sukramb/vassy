import AppKit

/// What the Today tab can do with a session or a repository. Every one of these types a fixed
/// text (see Messages) and goes through the same guards as an answer from the queue.
extension Store {
    /// Asks the agent where it stands. Like /compact, this is no answer: the open question stays
    /// open, and the card refreshes once the agent has replied.
    func askStatus(_ item: SessionItem) {
        guard item.canAskStatus else { show("\(item.title) cannot be asked right now."); return }
        // Until the agent's hook reports the new turn the button is still there; one question is enough.
        if let asked = statusAskedAt[item.id], Date().timeIntervalSince(asked) < 15 { return }
        switch Terminal.send(Messages.status(language: Summarizer.language), tty: item.tty, agent: item.event.agentKind,
                             pid: item.registry?.pid ?? item.event.pid) {
        case .success:
            statusAskedAt[item.id] = Date()
            show("Asked \(item.title) for its status")
        case .failure(let err):
            show(err.message)
            log("status failed for \(item.id.prefix(8)) on \(item.tty ?? "no tty"): \(err.message)")
        }
    }

    /// Opens the agent last used in that repository with a first message.
    func start(_ message: String, in repo: KnownRepo) {
        let agent = Agent(rawValue: repo.agent) ?? .claude
        // The new window opens in the terminal app the user works in.
        let neighbour = items.first { $0.folder == repo.folder } ?? items.max { $0.event.at < $1.event.at }
        switch Terminal.startAgent(agent, .message(message), in: repo.folder, nextTo: neighbour?.tty) {
        case .success where agent == .grok:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message, forType: .string)
            show("Message copied. Paste it into Grok.")
        case .success: show("New \(agent.name) session opened")
        case .failure(let err):
            show(err.message)
            log("start failed in a repository: \(err.message)")
        }
    }

    /// Brings an ended Claude Code session back in its folder.
    func resume(_ item: SessionItem) {
        // Two windows on one conversation write to the same transcript and can lose messages.
        if let at = resumedAt[item.id], Date().timeIntervalSince(at) < 15 { return }
        switch Terminal.startAgent(item.event.agentKind, .resume(item.id), in: item.folder, nextTo: item.tty) {
        case .success:
            resumedAt[item.id] = Date()
            show("Resuming \(item.title)")
        case .failure(let err):
            show(err.message)
            log("resume failed for \(item.id.prefix(8)): \(err.message)")
        }
    }

    /// A live session works in this folder or below it.
    func isBusy(folder: String) -> Bool {
        items.contains { $0.folder == folder || $0.folder?.hasPrefix(folder + "/") == true }
    }
}
