import Foundation

/// A session together with what git says about its folder.
struct WorkSession {
    var item: SessionItem
    var git: GitState?
    var ended: Bool
    var isReporting = false   // works, but only on an answer to "Ask for status"
}

/// Something that could be done next.
struct Candidate: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case waiting, unfinished, pull, review, draft, issue }   // in rank order
    enum Target: Codable, Equatable { case session(String), pull(String), issue(String) }               // their ids
    var id: String            // "c1" … "c12"
    var kind: Kind
    var target: Target
    var project: String
    var title: String
    var facts: String         // for the model, one line
    var reason: String        // written by the rules
}

/// Ranks what could be done next by fixed rules. The model only picks from this list, so what
/// it can recommend is always real, recent and the user's own business.
enum Shortlist {
    static let perKind = 4, total = 12
    static let staleDays = 30.0, freshIssueDays = 14.0

    /// `sessions` in the order of the queue.
    static func make(sessions: [WorkSession], pulls: [PullRequest], issues: [Issue], now: Date) -> [Candidate] {
        let days = { (d: Date) in now.timeIntervalSince(d) / 86_400 }
        let project = { (repo: String) in
            sessions.first { $0.git?.slug == repo && !$0.item.project.isOther }?.item.project.name ?? String(repo.split(separator: "/").last ?? "")
        }

        let live = sessions.filter { !$0.ended }
        let waiting = Array(live.filter { $0.item.phase == .waiting }.prefix(perKind))
        // The changes in a folder belong to whoever works there now, or else to the newest session.
        var taken = Set(live.filter { $0.item.phase != .done }.compactMap { $0.git?.root })
        var unfinished: [WorkSession] = []
        for s in sessions.filter({ $0.ended || $0.item.phase == .done }).sorted(by: { $0.item.event.at > $1.item.event.at }) {
            guard unfinished.count < perKind, let git = s.git, git.isUnfinished, taken.insert(git.root).inserted else { continue }
            unfinished.append(s)
        }

        let pull = { (s: WorkSession) in pulls.first { p in !p.isFork && s.git?.slug == p.repo && s.git?.branch == p.branch } }
        // Shown with its session, or in an agent's hands right now: not a recommendation of its own.
        let covered = Set((waiting + unfinished + live.filter { $0.item.phase == .running }).compactMap { pull($0)?.id })
        let open = pulls.filter { !$0.isBot && days($0.updatedAt) <= staleDays && !covered.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
        let own = open.filter { $0.isMine && !$0.isDraft }
        let candidates: [Candidate.Kind: [Candidate]] = [
            .waiting: waiting.map { sessionCandidate(.waiting, $0, pull($0), now) },
            .unfinished: unfinished.map { sessionCandidate(.unfinished, $0, pull($0), now) },
            .pull: (own.filter(isReady) + own.filter(isStopped)).map { pullCandidate(.pull, $0, project($0.repo), pullReason($0), now) },
            .review: open.filter { $0.reviewRequestedFromMe && !$0.isMine && !$0.isDraft }.reversed()
                .map { pullCandidate(.review, $0, project($0.repo), "Your review is requested", now) },
            .draft: open.filter { $0.isMine && $0.isDraft }
                .map { pullCandidate(.draft, $0, project($0.repo), "Your draft, updated \(ago($0.updatedAt, now))", now) },
            .issue: issues.filter { days($0.updatedAt) <= ($0.assignedToMe ? staleDays : freshIssueDays) }
                .sorted { ($0.assignedToMe ? 1 : 0, $0.updatedAt) > ($1.assignedToMe ? 1 : 0, $1.updatedAt) }
                .map { issueCandidate($0, project($0.repo), now) },
        ]
        let ranked = Candidate.Kind.allCases.flatMap { (candidates[$0] ?? []).prefix(perKind) }.prefix(total)
        return ranked.enumerated().map { n, c in
            var c = c
            c.id = "c\(n + 1)"
            return c
        }
    }

    /// Nothing known stands in the way of merging.
    static func isReady(_ p: PullRequest) -> Bool {
        !p.hasConflict && (p.checks == .green || p.checks == .none) && p.review != "REVIEW_REQUIRED" && p.review != "CHANGES_REQUESTED"
    }
    /// It will not move until its author does something.
    static func isStopped(_ p: PullRequest) -> Bool { p.hasConflict || p.checks == .failing || p.review == "CHANGES_REQUESTED" }

    static func pullReason(_ p: PullRequest) -> String {
        var parts: [String] = []
        if p.hasConflict { parts.append("has merge conflicts") }
        if p.checks == .failing { parts.append("checks are failing") }
        if p.review == "CHANGES_REQUESTED" { parts.append("changes were requested") }
        if parts.isEmpty {
            if p.review == "APPROVED" { parts.append("approved") }
            if p.checks == .green { parts.append("checks are green") }
            if p.checks == .running { parts.append("checks are running") }
            if p.isMergeable { parts.append("no conflicts") }
            if p.review == "REVIEW_REQUIRED" { parts.append("waits for a review") }
        }
        return parts.isEmpty ? "Open pull request" : sentence(parts)
    }

    /// "2 files not committed, 1 commit not pushed", or nil when git has nothing to add.
    static func leftBehind(_ git: GitState?) -> String? {
        guard let git, git.isUnfinished else { return nil }
        var parts: [String] = []
        if git.changed > 0 { parts.append("\(git.changed) file\(git.changed == 1 ? "" : "s") not committed") }
        if let n = git.unpushed, n > 0 { parts.append("\(n) commit\(n == 1 ? "" : "s") not pushed") }
        return parts.joined(separator: ", ")
    }

    /// One line on where a session stands: its phase, then what git says. An agent can call its
    /// work done while it was never committed.
    static func standing(_ s: WorkSession, now: Date) -> String {
        let phase: String
        switch s.item.phase {
        case _ where s.ended: phase = "Ended \(ago(Date(timeIntervalSince1970: s.item.event.at / 1000), now))"
        case .waiting: phase = "Waits for you"
        case .running: phase = "Working"
        case .done: phase = "Done"
        }
        guard let git = s.git else { return phase }
        if let left = leftBehind(git) { return "\(phase) · \(left)" }
        if git.untracked > 0 { return "\(phase) · \(git.untracked) new file\(git.untracked == 1 ? "" : "s")" }
        return "\(phase) · everything \(git.unpushed == nil ? "committed" : "pushed")"
    }

    static func ago(_ date: Date, _ now: Date) -> String {
        switch Int(now.timeIntervalSince(date) / 86_400) {
        case ..<1: return "today"
        case 1: return "yesterday"
        case let n: return "\(n) days ago"
        }
    }

    private static func sentence(_ parts: [String]) -> String {
        let s = parts.joined(separator: ", ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private static func facts(_ parts: [String?]) -> String { String(Terminal.clean(parts.compactMap { $0 }.joined(separator: "; ")).prefix(600)) }

    private static func sessionCandidate(_ kind: Candidate.Kind, _ s: WorkSession, _ pull: PullRequest?, _ now: Date) -> Candidate {
        let item = s.item, left = leftBehind(s.git)
        let reason: String
        if kind == .waiting {
            reason = item.urgency.reasons.contains("Blocks the agent") ? "Waits for you and blocks the agent" : "Waits for your answer"
        } else {
            reason = [s.ended ? "Session ended" : "Agent is done", left].compactMap { $0 }.joined(separator: ", ")
        }
        let summary = item.summary
        return Candidate(id: "", kind: kind, target: .session(item.id), project: item.project.name, title: item.title, facts: facts([
            "\(item.agentName) session, \(reason), last active \(ago(Date(timeIntervalSince1970: item.event.at / 1000), now))",
            item.ask.flatMap { $0.isEmpty ? nil : "question: \($0)" }, summary.flatMap { $0.state.isEmpty ? nil : "state: \($0.state)" },
            kind == .waiting && !item.urgency.reasons.isEmpty ? item.urgency.reasons.joined(separator: ", ") : nil,
            kind == .waiting ? left : nil,
            pull.map { "on its branch: pull request #\($0.number), \($0.isDraft ? "draft, " : "")\(pullReason($0))" },
        ]), reason: reason)
    }

    private static func pullCandidate(_ kind: Candidate.Kind, _ p: PullRequest, _ project: String, _ reason: String, _ now: Date) -> Candidate {
        Candidate(id: "", kind: kind, target: .pull(p.id), project: project, title: "PR #\(p.number) \(p.title)", facts: facts([
            "\(p.isMine ? "own" : "someone else's") \(p.isDraft ? "draft " : "")pull request", reason, kind == .pull ? nil : pullReason(p),
            "last updated \(ago(p.updatedAt, now))",
        ]), reason: reason)
    }

    private static func issueCandidate(_ i: Issue, _ project: String, _ now: Date) -> Candidate {
        let reason = i.assignedToMe ? "Assigned to you" : "Open issue, updated \(ago(i.updatedAt, now))"
        return Candidate(id: "", kind: .issue, target: .issue(i.id), project: project, title: "Issue #\(i.number) \(i.title)",
                         facts: facts([reason, "last updated \(ago(i.updatedAt, now))"]), reason: reason)
    }
}
