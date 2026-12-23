import Foundation
import Synchronization

struct PullRequest: Codable, Equatable, Identifiable {
    enum Checks: String, Codable { case none, green, running, failing }
    var repo: String
    var number: Int
    var title: String
    var url: String
    var author: String
    var isBot, isDraft, isMine, reviewRequestedFromMe: Bool
    var hasConflict: Bool
    var isMergeable: Bool     // false also when GitHub has not worked it out yet
    var isFork: Bool          // comes from a fork, so its branch name says nothing about branches here
    var branch: String
    var checks: Checks
    var review: String        // "APPROVED", "CHANGES_REQUESTED", "REVIEW_REQUIRED" or ""
    var updatedAt: Date
    var id: String { "\(repo)#\(number)" }
}

struct Issue: Codable, Equatable, Identifiable {
    var repo: String
    var number: Int
    var title: String
    var url: String
    var assignedToMe: Bool
    var updatedAt: Date
    var id: String { "\(repo)#\(number)" }
}

enum GitHubProblem: String, Codable { case notInstalled, notSignedIn, unreachable }

struct GitHubResult {
    var pulls: [PullRequest] = []
    var issues: [Issue] = []
    var failedRepos: [String] = []
    var hasMorePulls = false, hasMoreIssues = false   // some repository has more than were read
    var problem: GitHubProblem?
}

/// Open pull requests and issues, read through the user's own signed-in `gh`. Vassy only ever
/// asks `gh api user`, `gh pr list` and `gh issue list`; it holds no token and writes nothing.
/// (The one write, starring Vassy on the user's click, lives in GitHubStar.)
enum GitHubFacts {
    static let listLimit = 50

    private struct RawUser: Decodable { var login: String?; var is_bot: Bool? }
    private struct RawCheck: Decodable { var status, conclusion, state: String? }
    private struct RawPull: Decodable {
        var number: Int, title: String, url: String, updatedAt: Date
        var isDraft: Bool?, isCrossRepository: Bool?, author: RawUser?, headRefName: String?, mergeable: String?, reviewDecision: String?
        var reviewRequests: [RawUser]?, statusCheckRollup: [RawCheck]?
    }
    private struct RawIssue: Decodable { var number: Int, title: String, url: String, updatedAt: Date, assignees: [RawUser]? }

    private static func decode<T: Decodable>(_ json: Data) -> [T]? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode([T].self, from: json)
    }

    /// Titles are written by anyone who can open an issue: one line, no control characters, not endless.
    private static func title(_ s: String) -> String { String(Terminal.clean(s).prefix(120)) }

    private static func isMe(_ user: RawUser?, _ me: String) -> Bool {
        user?.login.map { $0.caseInsensitiveCompare(me) == .orderedSame } ?? false
    }

    static func parsePulls(_ json: Data, repo: String, me: String) -> [PullRequest]? {
        (decode(json) as [RawPull]?)?.map { p in
            PullRequest(repo: repo, number: p.number, title: title(p.title), url: p.url, author: p.author?.login ?? "",
                        isBot: p.author?.is_bot == true, isDraft: p.isDraft == true, isMine: isMe(p.author, me),
                        reviewRequestedFromMe: (p.reviewRequests ?? []).contains { isMe($0, me) },
                        hasConflict: p.mergeable == "CONFLICTING", isMergeable: p.mergeable == "MERGEABLE",
                        isFork: p.isCrossRepository == true, branch: p.headRefName ?? "",
                        checks: sum(p.statusCheckRollup ?? []), review: p.reviewDecision ?? "", updatedAt: p.updatedAt)
        }
    }

    static func parseIssues(_ json: Data, repo: String, me: String) -> [Issue]? {
        (decode(json) as [RawIssue]?)?.map { i in
            Issue(repo: repo, number: i.number, title: title(i.title), url: i.url,
                  assignedToMe: (i.assignees ?? []).contains { isMe($0, me) }, updatedAt: i.updatedAt)
        }
    }

    /// A check run has a status and, once completed, a conclusion. An older commit status only has a state.
    private static func sum(_ checks: [RawCheck]) -> PullRequest.Checks {
        if checks.isEmpty { return .none }
        let results = checks.map { c -> PullRequest.Checks in
            if let status = c.status, status != "COMPLETED" { return .running }
            switch c.state ?? c.conclusion ?? "" {
            case "SUCCESS", "NEUTRAL", "SKIPPED": return .green
            case "PENDING", "EXPECTED", "": return .running
            default: return .failing
            }
        }
        return results.contains(.failing) ? .failing : results.contains(.running) ? .running : .green
    }

    /// What is wrong with gh as a whole. Nil when the call worked or only its repository is the problem.
    static func problem(of r: CommandResult?) -> GitHubProblem? {
        guard let r else { return .unreachable }   // timed out
        if r.status == 0 { return nil }
        let says = { (texts: [String]) in texts.contains { r.err.range(of: $0, options: .caseInsensitive) != nil } }
        if r.status == 4 || says(["HTTP 401", "gh auth login"]) { return .notSignedIn }
        if says(["error connecting to", "dial tcp", "no such host", "i/o timeout"]) { return .unreachable }
        return nil
    }

    static func issuesDisabled(_ r: CommandResult) -> Bool { r.status != 0 && r.err.contains("has disabled issues") }

    /// The only links Vassy opens from GitHub data.
    static func link(_ s: String) -> URL? {
        guard s.hasPrefix("https://github.com/"), let url = URL(string: s), url.host == "github.com" else { return nil }
        return url
    }

    /// Blocking; call off the main thread. `isWanted` is asked before every call, so switching GitHub
    /// off stops a load that is under way.
    static func load(repos: [String], gh: String? = Command.find("gh"), isWanted: @escaping @Sendable () -> Bool = { true }) -> GitHubResult {
        guard let gh else { return GitHubResult(problem: .notInstalled) }
        let ask = { @Sendable (args: [String]) in
            Command.run(gh, args, timeout: 20, extraEnv: ["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "GH_HOST": "github.com"])
        }
        guard isWanted() else { return GitHubResult() }
        let user = ask(["api", "user", "--jq", ".login"])
        guard let user, user.status == 0, !user.text.isEmpty else { return GitHubResult(problem: problem(of: user) ?? .unreachable) }
        let me = user.text

        let repos = Array(repos.filter(GitState.isSlug).prefix(20))
        let loaded = Mutex<[String: GitHubResult]>([:])
        let work = OperationQueue()
        work.maxConcurrentOperationCount = 3
        for repo in repos {
            work.addOperation {
                guard isWanted() else { return }
                let list = { (kind: String, fields: String, filter: [String]) in
                    ask([kind, "list", "--repo", repo, "--state", "open", "--limit", "\(listLimit)", "--json", fields] + filter)
                }
                let pullList = { (filter: [String]) in
                    list("pr", "number,title,url,isDraft,author,updatedAt,headRefName,isCrossRepository,mergeable,reviewDecision,reviewRequests,statusCheckRollup", filter)
                }
                let issueList = { (filter: [String]) in list("issue", "number,title,url,assignees,updatedAt", filter) }
                var r = GitHubResult()
                let pulls = pullList([])
                if let pulls, pulls.status == 0, let parsed = parsePulls(pulls.out, repo: repo, me: me) { r.pulls = parsed } else {
                    r.problem = problem(of: pulls)
                    r.failedRepos = [repo]
                }
                if r.failedRepos.isEmpty, isWanted() {
                    let issues = issueList([])
                    if let issues, issues.status == 0, let parsed = parseIssues(issues.out, repo: repo, me: me) { r.issues = parsed }
                    else if issues.map(issuesDisabled) != true { r.failedRepos = [repo] }
                }
                // The lists hold the newest only. Where one is full, the user's own older work is asked for by name.
                r.hasMorePulls = r.pulls.count >= listLimit
                r.hasMoreIssues = r.issues.count >= listLimit
                for filter in r.hasMorePulls ? [["--author", "@me"], ["--search", "review-requested:@me"]] : [] where isWanted() {
                    if let own = pullList(filter), own.status == 0, let parsed = parsePulls(own.out, repo: repo, me: me) {
                        r.pulls += parsed.filter { p in !r.pulls.contains { $0.id == p.id } }
                    } else { r.failedRepos = [repo] }
                }
                if r.hasMoreIssues, isWanted() {
                    if let own = issueList(["--assignee", "@me"]), own.status == 0, let parsed = parseIssues(own.out, repo: repo, me: me) {
                        r.issues += parsed.filter { i in !r.issues.contains { $0.id == i.id } }
                    } else { r.failedRepos = [repo] }
                }
                loaded.withLock { $0[repo] = r }
            }
        }
        work.waitUntilAllOperationsAreFinished()

        let all = loaded.withLock { l in repos.compactMap { l[$0] } }
        // The network went away or the sign-in ended meanwhile: that is one problem, not many bad repositories.
        if !all.isEmpty, all.allSatisfy({ $0.problem != nil }) { return GitHubResult(problem: all[0].problem) }
        return GitHubResult(pulls: all.flatMap(\.pulls), issues: all.flatMap(\.issues), failedRepos: all.flatMap(\.failedRepos),
                            hasMorePulls: all.contains(where: \.hasMorePulls), hasMoreIssues: all.contains(where: \.hasMoreIssues))
    }
}
