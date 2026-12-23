import Foundation

/// What the notch shows and offers for a session. Kept apart from the window so the rules can be tested.
enum NotchButton: Equatable {
    case send(SessionAction, primary: Bool)
    case later
    case openTerminal
    case openVassy
}

enum NotchLogic {
    static let maxTabs = 5
    /// Longest reply the notch offers. It always shows the whole text on the button; anything
    /// longer is answered in the panel, so no clause can hide in a cut-off line.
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

    /// The panel's rules: nothing is typed into a permission dialog, held questions are answered
    /// in the panel, and at most two actions fit.
    static func buttons(for item: SessionItem) -> [NotchButton] {
        if item.event.needsPermission { return [.openTerminal] }
        if item.question != nil { return [.openVassy] }
        guard let summary = item.summary else { return [.openVassy] }
        // Ready-made answers belong to the question they were written for, as in the panel.
        if item.summarizing || !item.hasCurrentSummary { return [.openVassy, .later] }
        let actions = summary.actions.filter { $0.text.count <= maxReply && !$0.text.contains(where: \.isNewline) }.prefix(2)
        if actions.isEmpty { return [.openVassy, .later] }
        return actions.enumerated().map { .send($1, primary: $0 == 0) } + [.later]
    }

    /// A delayed send still goes out only to the turn it was clicked for, while that turn's
    /// summary still offers the same text: a newer question never inherits an older approval.
    static func deliverable(_ p: NotchSend.Pending, to item: SessionItem?) -> Bool {
        guard let item, item.id == p.item, item.event.at == p.turn, !item.summarizing, item.hasCurrentSummary else { return false }
        return item.summary?.actions.contains { $0.text == p.text } == true
    }

    /// The strip below the notch is narrow: it offers the recommended answer only, with room to
    /// show its whole text. Hovering opens the focus view with every answer.
    static func stripButtons(for item: SessionItem) -> [NotchButton] {
        var sentOne = false
        return buttons(for: item).filter {
            guard case .send = $0 else { return true }
            defer { sentOne = true }
            return !sentOne
        }
    }

    /// On by default on a Mac with a notch; only the user's own choice in the gear menu turns it off.
    static func isEnabled(stored: Bool?) -> Bool { stored ?? true }

    enum OpenVassy: Equatable { case expand, panel }
    /// "More" in the strip opens the notch itself; only the open notch hands over to the Vassy
    /// window, for what the notch cannot answer (held questions, long replies).
    static func openVassy(open: Bool) -> OpenVassy { open ? .panel : .expand }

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
