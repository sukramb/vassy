import Foundation

/// What the Today tab shows, made once a day and kept in ~/.vassy/today.json.
struct Briefing: Codable {
    var day: String
    var madeAt: Date
    var picks: [Recommendation]
    var pulls: [PullRequest]
    var issues: [Issue]
    var githubAt: Date?       // when pulls and issues were read
    var problem: GitHubProblem?
    var failedRepos: [String]
    var hasMorePulls = false, hasMoreIssues = false   // the lists are longer on GitHub
}

/// A repository the user worked in lately, and where it lies on this Mac.
struct KnownRepo: Codable, Equatable {
    var slug: String
    var folder: String
    var agent: String
    var lastSeen: Date
}

/// The parts of the daily briefing that only depend on their input.
enum TodayRules {
    static let startHour = 4
    /// Minutes between tries while GitHub is out of reach; the last one repeats.
    static let retryAfter = [1.0, 2, 5, 15, 30]
    /// So many tries the notification waits for, about eight minutes.
    static let triesWorthWaiting = 3
    static let repoDays = 14.0, endedDays = 3.0

    /// The day a moment belongs to, "2026-12-23". It starts at 4:00, so work after midnight still counts as yesterday.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let early = calendar.component(.hour, from: date) < startHour
        let d = calendar.dateComponents([.year, .month, .day], from: early ? calendar.date(byAdding: .day, value: -1, to: date) ?? date : date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// Once a day. Right after waking up the Mac is often not online yet, and on a train it may stay
    /// offline for hours, so an unreachable GitHub is tried again, less and less often.
    static func isDue(last: Briefing?, today: String, githubEnabled: Bool, retries: Int, triedAt: Date?, now: Date) -> Bool {
        guard let last, last.day == today else { return true }
        guard githubEnabled, last.problem == .unreachable else { return false }
        return triedAt.map { now.timeIntervalSince($0) >= retryAfter[min(retries, retryAfter.count - 1)] * 60 } ?? true
    }

    /// The next tries are close enough to hold the notification back for them.
    static func isWorthWaiting(_ b: Briefing, githubEnabled: Bool, retries: Int) -> Bool {
        githubEnabled && b.problem == .unreachable && retries < triesWorthWaiting
    }

    /// The newest sighting of each repository, newest first, without the ones not seen for two weeks.
    static func remember(_ repos: [KnownRepo], seen: [KnownRepo], now: Date) -> [KnownRepo] {
        var newest: [String: KnownRepo] = [:]
        for r in repos + seen where now.timeIntervalSince(r.lastSeen) <= repoDays * 86_400 {
            if let known = newest[r.slug], known.lastSeen > r.lastSeen { continue }
            newest[r.slug] = r
        }
        return newest.values.sorted { ($0.lastSeen, $1.slug) > ($1.lastSeen, $0.slug) }
    }

    /// Only sessions that ran in a terminal and got a summary: scripts and scheduled runs leave event files too.
    /// `isOpen`: the agent runs it again, which its hook only reports with the next prompt.
    static func isListedWhenEnded(_ ev: HookEvent, summary: Summary?, isOpen: Bool = false, now: Double) -> Bool {
        !isOpen && ev.tty != nil && summary != nil && now - ev.at <= endedDays * 86_400_000
    }

    /// `github` is nil while GitHub is switched off. When it could not be reached, the last state stays, with its time.
    static func brief(last: Briefing?, day: String, now: Date, sessions: [WorkSession], github: GitHubResult?,
                      pick: ([Candidate]) -> [Recommendation]) -> Briefing {
        var b = Briefing(day: day, madeAt: now, picks: [], pulls: [], issues: [], problem: github?.problem, failedRepos: github?.failedRepos ?? [],
                         hasMorePulls: github?.hasMorePulls == true, hasMoreIssues: github?.hasMoreIssues == true)
        if let github {
            if github.problem == .unreachable {
                b.pulls = last?.pulls ?? []
                b.issues = last?.issues ?? []
                b.githubAt = last?.githubAt
            } else if github.problem == nil {
                b.pulls = github.pulls
                b.issues = github.issues
                b.githubAt = now
            }
        }
        b.picks = pick(Shortlist.make(sessions: sessions, pulls: b.pulls, issues: b.issues, now: now))
        return b
    }

    static func notificationText(_ picks: [Recommendation]) -> String {
        let lines = picks.prefix(3).map { "\($0.candidate.project) · \($0.candidate.title)" }
        return (lines + (picks.count > 3 ? ["and \(picks.count - 3) more"] : [])).joined(separator: "\n")
    }

    static func withoutGitHub(_ b: Briefing) -> Briefing {
        var b = b
        b.picks.removeAll { if case .session = $0.candidate.target { false } else { true } }
        b.pulls = []
        b.issues = []
        b.githubAt = nil
        b.problem = nil
        b.failedRepos = []
        b.hasMorePulls = false
        b.hasMoreIssues = false
        return b
    }

    /// The briefing stays the same all day; what was dealt with since then is shown as done.
    /// For pull requests and issues that is only known after the next look at GitHub.
    static func isSettled(_ r: Recommendation, sessions: [WorkSession]) -> Bool {
        guard case .session(let id) = r.candidate.target else { return false }
        let s = sessions.first { $0.item.id == id }
        // Gone from both lists: closed, or resumed and in someone's hands.
        guard let s else { return true }
        // A status report settles nothing: the question is still open, the files are still there.
        let isWorkedOn = s.item.phase == .running && !s.isReporting
        return r.candidate.kind == .waiting ? isWorkedOn || s.item.phase == .done : isWorkedOn || s.git?.isUnfinished == false
    }

    /// The running turn is the one that "Ask for status" began.
    static func isReporting(_ item: SessionItem, askedAt: Date?) -> Bool {
        guard item.phase == .running, let askedAt else { return false }
        return abs(item.event.at / 1000 - askedAt.timeIntervalSince1970) < 10
    }
}
