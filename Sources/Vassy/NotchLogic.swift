import Foundation

/// What the notch shows and offers for a session. Kept apart from the window so the rules can be tested.
enum NotchButton: Equatable {
    case send(SessionAction, primary: Bool)
    case choose(PendingQuestion.Option)   // an option of Claude Code's own held question
    case later
    case openTerminal
    case answerInTerminal
    case hide
    case retry
    case more          // the strip: opens the notch on this session
    case openWindow    // a question with several parts needs the Vassy window's form
}

enum NotchLogic {
    static let maxTabs = 5
    /// Longest reply the strip offers. It always shows the whole text on the button; anything
    /// longer is offered only in the open notch, so no clause can hide in a cut-off line.
    static let maxReply = 64

    /// The session the strip below the notch shows: the queue's order, so "Urgent first" applies.
    static func shown(queue: [SessionItem], page: Int) -> SessionItem? {
        queue.isEmpty ? nil : queue[max(page, 0) % queue.count]
    }

    /// One line for the strip: what to do, else what the agent asks, else what the session is.
    static func text(for item: SessionItem) -> String {
        if let r = item.summary?.recommendation, !r.isEmpty { return r }
        if let a = item.ask, !a.isEmpty { return a }
        return item.title
    }

    static func state(for item: SessionItem) -> String? {
        guard let s = item.summary else { return nil }
        if !s.state.isEmpty { return s.state }
        return s.context.isEmpty ? nil : s.context
    }

    /// The open notch offers what the classic card offers, minus typing: every ready-made answer
    /// (whole text on the button), the options of a held question, Retry for a failed or outdated
    /// summary, then Later, Open tab and Hide. Nothing is typed into a permission dialog.
    static func buttons(for item: SessionItem) -> [NotchButton] {
        if let q = item.question {
            let quick = q.questions.count == 1 && q.questions[0].multiSelect != true
            let answers: [NotchButton] = quick ? q.questions[0].options.map { .choose($0) } : [.openWindow]
            return answers + [.later, .answerInTerminal]
        }
        return answers(for: item) + [.later, .openTerminal, .hide]
    }

    private static func answers(for item: SessionItem) -> [NotchButton] {
        if item.event.needsPermission { return [] }
        guard let summary = item.summary else { return item.summaryFailed ? [.retry] : [] }
        // Ready-made answers belong to the question they were written for, as in the panel.
        if item.summarizing { return [] }
        if !item.hasCurrentSummary { return [.retry] }
        return summary.actions.enumerated().map { .send($1, primary: $0 == 0) }
    }

    /// Why the open notch offers no ready-made answers, in the panel's words.
    static func status(for item: SessionItem) -> String? {
        if item.question != nil { return nil }
        if item.event.needsPermission { return "\(item.event.agentKind.name) is asking for permission in its terminal. Open the tab and decide there." }
        if item.summary == nil { return item.summaryFailed ? "Summary failed" : "Summarizing …" }
        if item.summarizing { return "Summarizing the new reply …" }
        if !item.hasCurrentSummary { return "These answers were for an earlier reply. Retry the summary or open the tab." }
        return nil
    }

    enum OwnAnswer: Equatable { case none, reply, question }
    /// Where an own answer typed in the open notch goes, as in the classic card: into the session,
    /// or as the "Other" choice of a held question. Never into a permission dialog.
    static func ownAnswer(for item: SessionItem) -> OwnAnswer {
        if let q = item.question { return q.questions.count == 1 && q.questions[0].multiSelect != true ? .question : .none }
        return item.event.needsPermission ? .none : .reply
    }

    /// Option labels Claude Code marks as its own suggestion.
    static func recommended(_ o: PendingQuestion.Option) -> Bool { o.label.localizedCaseInsensitiveContains("(recommended)") }
    static func risky(_ o: PendingQuestion.Option) -> Bool { Summarizer.isRisky(o.label + " " + (o.description ?? "")) }

    /// A delayed send still goes out only to the turn it was clicked for, while that turn's
    /// summary still offers the same text: a newer question never inherits an older approval.
    static func deliverable(_ p: NotchSend.Pending, to item: SessionItem?) -> Bool {
        guard let item, item.id == p.item, item.event.at == p.turn, !item.summarizing, item.hasCurrentSummary else { return false }
        return item.summary?.actions.contains { $0.text == p.text } == true
    }

    /// The strip below the notch is narrow: the recommended answer if its whole text fits, then
    /// Later and More, which opens the notch with everything else.
    static func stripButtons(for item: SessionItem) -> [NotchButton] {
        if item.event.needsPermission { return [.openTerminal, .later] }
        if item.question == nil, case .send(let a, _)? = buttons(for: item).first,
           a.text.count <= maxReply, !a.text.contains(where: \.isNewline) {
            return [.send(a, primary: true), .later, .more]
        }
        return [.more, .later]
    }

    /// On by default on a Mac with a notch; only the user's own choice in the gear menu turns it off.
    static func isEnabled(stored: Bool?) -> Bool { stored ?? true }

    struct SwitchEffect: Equatable { var closesWindow: Bool; var opensWindow: Bool; var greets: Bool }
    /// Notch and classic window are two ways to use Vassy: switching to one puts the other away.
    static func switchEffect(toNotch: Bool) -> SwitchEffect {
        toNotch ? .init(closesWindow: true, opensWindow: false, greets: true) : .init(closesWindow: false, opensWindow: true, greets: false)
    }


    static func tabs(queue: [SessionItem], running: [SessionItem]) -> [SessionItem] {
        Array((queue + running).prefix(maxTabs))
    }
}

/// When the strip below the notch is open. It opens for a new wait (a session's new turn), stays
/// while the mouse is on it, and folds back into the notch after `linger` seconds or "Later".
/// Folded waits stay counted beside the notch, and hovering it opens them all.
struct NotchPeek: Equatable {
    static let linger: TimeInterval = 8
    private var seen: Set<String> = []
    private var since: Date?

    /// `seen`: the sessions already waiting when Vassy starts, so a launch does not pop them all up.
    init(seen: [SessionItem] = []) { self.seen = Set(seen.map(Self.key)) }

    private static func key(_ item: SessionItem) -> String { "\(item.id)@\(item.event.at)" }

    /// The waits the strip still shows, in queue order.
    func strip(queue: [SessionItem]) -> [SessionItem] { queue.filter { !seen.contains(Self.key($0)) } }

    mutating func update(queue: [SessionItem], now: Date, holding: Bool) {
        let open = strip(queue: queue)
        guard !open.isEmpty else { since = nil; return }
        if since == nil || holding { since = now }
        if let since, now.timeIntervalSince(since) >= Self.linger {
            seen.formUnion(open.map(Self.key))
            self.since = nil
        }
    }

    /// "Later": this wait folds away; the next new one gets its own few seconds.
    mutating func dismiss(_ item: SessionItem) { seen.insert(Self.key(item)); since = nil }
}

/// A click in the notch: a production action first asks for a second click, then every send waits
/// a few seconds so it can be undone, as the notch shows less context than the panel.
struct NotchSend {
    struct Pending: Equatable { var item: String; var turn: Double; var text: String; var label: String; var due: Date }
    static let delay: TimeInterval = 3
    private var confirming: (text: String, item: String, turn: Double)?
    private(set) var pending: Pending?
    func isConfirming(_ action: SessionAction, on item: SessionItem) -> Bool {
        confirming.map { $0.text == action.text && $0.item == item.id && $0.turn == item.event.at } ?? false
    }
    /// A production action needs a second click on the same answer for the same turn.
    mutating func tap(_ action: SessionAction, on item: SessionItem, now: Date) -> Bool {
        if action.prod == true && !isConfirming(action, on: item) { confirming = (action.text, item.id, item.event.at); return false }
        confirming = nil
        pending = Pending(item: item.id, turn: item.event.at, text: action.text, label: action.label, due: now.addingTimeInterval(Self.delay))
        return true
    }
    mutating func undo() { pending = nil }
    mutating func due(now: Date) -> Pending? { guard let p = pending, now >= p.due else { return nil }; pending = nil; return p }
}

enum PixelMark {
    static let cols = 11, rows = 7
    static func bar(col: Int, row: Int) -> Int? {
        switch row {
        case 1 where (1...9).contains(col): return 0
        case 3 where (3...7).contains(col): return 1
        case 5 where (4...6).contains(col): return 2
        default: return nil
        }
    }
}
