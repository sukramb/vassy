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
    static let startHour = 4, maxRetries = 5
    static let repoDays = 14.0, endedDays = 3.0

    /// The day a moment belongs to, "2026-12-23". It starts at 4:00, so work after midnight still counts as yesterday.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let early = calendar.component(.hour, from: date) < startHour
        let d = calendar.dateComponents([.year, .month, .day], from: early ? calendar.date(byAdding: .day, value: -1, to: date) ?? date : date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// Once a day. Right after waking up the Mac is often not online yet, so an unreachable GitHub is tried a few times more.
    static func isDue(last: Briefing?, today: String, githubEnabled: Bool, retries: Int) -> Bool {
        guard let last, last.day == today else { return true }
        return githubEnabled && last.problem == .unreachable && retries < maxRetries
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
    static func isListedWhenEnded(_ ev: HookEvent, summary: Summary?, now: Double) -> Bool {
        ev.tty != nil && summary != nil && now - ev.at <= endedDays * 86_400_000
    }

    /// `github` is nil while GitHub is switched off. When it could not be reached, the last state stays, with its time.
    static func brief(last: Briefing?, day: String, now: Date, sessions: [WorkSession], github: GitHubResult?,
                      pick: ([Candidate]) -> [Recommendation]) -> Briefing {
        var b = Briefing(day: day, madeAt: now, picks: [], pulls: [], issues: [], problem: github?.problem, failedRepos: github?.failedRepos ?? [])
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

    static func withoutGitHub(_ b: Briefing) -> Briefing {
        var b = b
        b.picks.removeAll { if case .session = $0.candidate.target { false } else { true } }
        b.pulls = []
        b.issues = []
        b.githubAt = nil
        b.problem = nil
        b.failedRepos = []
        return b
    }

    /// The briefing stays the same all day; what was dealt with since then is shown as done.
    /// For pull requests and issues that is only known after the next look at GitHub.
    static func isSettled(_ r: Recommendation, sessions: [WorkSession]) -> Bool {
        guard case .session(let id) = r.candidate.target else { return false }
        let s = sessions.first { $0.item.id == id }
        if r.candidate.kind == .waiting { return s?.item.phase != .waiting }
        guard let s else { return false }
        return s.item.phase == .running || s.git?.isUnfinished == false
    }
}
