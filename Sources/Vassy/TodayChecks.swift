#if DEBUG
import Foundation

/// Self-tests of the Today briefing, run by `Vassy --selftest` together with the older ones.
enum TodayChecks {
    static var all: [(String, Bool)] { gitState + gitHub + shortlist + picker }

    private static var gitState: [(String, Bool)] {
        [
            ("slug from https, ssh and git@", GitState.slug(remote: "https://github.com/acme/shop.git") == "acme/shop"
                && GitState.slug(remote: "git@github.com:acme/shop.git") == "acme/shop"
                && GitState.slug(remote: "ssh://git@github.com/acme/shop") == "acme/shop"),
            ("no slug from other hosts or odd names", GitState.slug(remote: "https://gitlab.com/acme/shop") == nil
                && GitState.slug(remote: "https://github.com.evil.example/acme/shop") == nil
                && GitState.slug(remote: "https://github.com/--repo/x y") == nil),
            ("status counts changed and new files apart", GitState.parseStatus(
                "# branch.head fix/a\n1 .M N... 1 1 1 a b f.swift\n2 R. N... 1 1 1 a b R1 n\to\nu UU N... 1 1 1 1 a b c g\n? new.txt\n")
                == ("fix/a", 3, 1)),
            ("detached head has no branch", GitState.parseStatus("# branch.head (detached)\n").branch == nil),
            ("new files alone are not unfinished work", {
                var g = GitState(root: "/r", changed: 0, untracked: 4, unpushed: 0)
                let filesOnly = g.isUnfinished
                g.unpushed = 1
                return !filesOnly && g.isUnfinished
            }()),
            ("no repository, no state", GitState.read(folder: NSTemporaryDirectory()) == nil),
            ("a real repository is read", withRepository { dir, git in
                try? "one".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
                git(["add", "a.txt"]); git(["commit", "-q", "-m", "first"])
                try? "two".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
                try? "new".write(toFile: dir + "/b.txt", atomically: true, encoding: .utf8)
                guard let s = GitState.read(folder: dir) else { return false }
                return s.changed == 1 && s.untracked == 1 && s.unpushed == nil && s.slug == nil && s.branch == "work"
            }),
            ("commits no remote has are unpushed", withRepository { dir, git in
                git(["commit", "-q", "--allow-empty", "-m", "first"])
                git(["remote", "add", "origin", "https://github.com/acme/shop.git"])
                git(["update-ref", "refs/remotes/origin/work", "HEAD"])
                git(["commit", "-q", "--allow-empty", "-m", "second"])
                let s = GitState.read(folder: dir)
                return s?.unpushed == 1 && s?.slug == "acme/shop"
            }),
            ("a command that hangs is stopped", {
                let start = Date()
                return Command.run("/bin/sleep", ["20"], timeout: 0.3) == nil && Date().timeIntervalSince(start) < 5
            }()),
            ("much output does not block a command", (Command.run("/bin/dd", ["if=/dev/zero", "bs=1000", "count=400"], timeout: 10)?.out.count ?? 0) == 400_000),
        ]
    }

    /// A throwaway repository on branch "work".
    private static func withRepository(_ body: (String, @escaping ([String]) -> Void) -> Bool) -> Bool {
        let dir = NSTemporaryDirectory() + "vassy-check-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        guard let path = Command.find("git") else { return false }
        let git = { (args: [String]) in
            _ = Command.run(path, ["-C", dir, "-c", "user.name=Vassy", "-c", "user.email=vassy@example.com",
                                   "-c", "commit.gpgsign=false"] + args, timeout: 10)
        }
        git(["init", "-q"]); git(["checkout", "-q", "-b", "work"])
        return body(dir, git)
    }

    // MARK: GitHub

    /// One pull request as `gh pr list --json` prints it, with some fields replaced.
    private static func pull(_ changes: [String: Any] = [:], checks: [[String: Any]] = []) -> PullRequest? {
        var o: [String: Any] = [
            "number": 12, "title": "Rate limits", "url": "https://github.com/acme/shop/pull/12", "isDraft": false,
            "author": ["login": "ada", "is_bot": false], "updatedAt": "2026-12-20T08:00:00Z", "headRefName": "limits",
            "mergeable": "MERGEABLE", "isCrossRepository": false, "reviewDecision": "", "reviewRequests": [], "statusCheckRollup": checks,
        ]
        o.merge(changes) { $1 }
        guard let d = try? JSONSerialization.data(withJSONObject: [o]) else { return nil }
        return GitHubFacts.parsePulls(d, repo: "acme/shop", me: "Ada")?.first
    }
    private static func run(_ conclusion: String, status: String = "COMPLETED") -> [String: Any] {
        ["__typename": "CheckRun", "name": "build", "status": status, "conclusion": conclusion]
    }

    private static var gitHub: [(String, Bool)] {
        let ok = run("SUCCESS"), skipped = run("SKIPPED"), running = run("", status: "IN_PROGRESS")
        let context = { (state: String) in ["__typename": "StatusContext", "context": "ci", "state": state] as [String: Any] }
        return [
            ("checks add up", pull(checks: [ok, skipped])?.checks == .green && pull(checks: [ok, running])?.checks == .running
                && pull(checks: [ok, running, run("FAILURE")])?.checks == .failing && pull()?.checks == PullRequest.Checks.none),
            ("old commit statuses count as checks", pull(checks: [ok, context("FAILURE")])?.checks == .failing
                && pull(checks: [context("PENDING")])?.checks == .running && pull(checks: [context("SUCCESS")])?.checks == .green),
            ("only a known conflict is one", pull(["mergeable": "CONFLICTING"])?.hasConflict == true
                && pull(["mergeable": "UNKNOWN"])?.hasConflict == false),
            ("no word on conflicts is not a promise", pull()?.isMergeable == true && pull(["mergeable": "UNKNOWN"])?.isMergeable == false),
            ("bots and own pull requests", pull(["author": ["login": "app/dependabot", "is_bot": true]])?.isBot == true
                && pull()?.isBot == false && pull()?.isMine == true && pull(["author": ["login": "bob"]])?.isMine == false),
            ("a deleted author breaks nothing", pull(["author": NSNull()])?.author == ""),
            ("review requests, teams included", pull(["reviewRequests": [["__typename": "Team", "name": "Core"], ["login": "ada"]]])?
                .reviewRequestedFromMe == true && pull(["reviewRequests": [["name": "Core", "slug": "acme/core"]]])?.reviewRequestedFromMe == false),
            ("titles become one short line", pull(["title": "A\u{1B}[2J\nB" + String(repeating: "x", count: 300)])?.title.count == 120
                && pull(["title": "A\nB"])?.title == "A B"),
            ("issues are read", {
                let json = #"[{"number":34,"title":"Search","url":"https://github.com/acme/shop/issues/34","assignees":[{"login":"ada"}],"updatedAt":"2026-12-20T08:00:00Z"},{"number":35,"title":"B","url":"u","assignees":[],"updatedAt":"2026-12-20T08:00:00Z"}]"#
                let list = GitHubFacts.parseIssues(Data(json.utf8), repo: "acme/shop", me: "Ada")
                return list?.map(\.id) == ["acme/shop#34", "acme/shop#35"] && list?.map(\.assignedToMe) == [true, false]
            }()),
            ("no list from other output", GitHubFacts.parsePulls(Data("oops".utf8), repo: "a/b", me: "x") == nil),
            ("why gh failed", {
                let failed = { (code: Int32, err: String) in GitHubFacts.problem(of: CommandResult(status: code, out: Data(), err: err)) }
                return failed(4, "") == .notSignedIn && failed(1, "gh: Bad credentials (HTTP 401)") == .notSignedIn
                    && GitHubFacts.problem(of: nil) == .unreachable && failed(1, "error connecting to api.github.com") == .unreachable
                    && failed(1, "GraphQL: Could not resolve to a Repository") == nil && failed(0, "") == nil
            }()),
            ("issues switched off is no failure", GitHubFacts.issuesDisabled(CommandResult(status: 1, out: Data(),
                err: "the 'acme/shop' repository has disabled issues")) && !GitHubFacts.issuesDisabled(CommandResult(status: 1, out: Data(), err: "HTTP 502"))),
            ("only github.com links open", GitHubFacts.link("https://github.com/a/b/pull/1") != nil
                && ["http://github.com/a", "https://github.com.evil.example/a", "https://github.com@evil.example/a", "javascript:alert(1)", ""]
                    .allSatisfy { GitHubFacts.link($0) == nil }),
            ("one bad repository does not hide the others", withFakeGh("""
                case "$1 $2 $4" in
                  "api user "*) echo ada;;
                  "pr list acme/shop") echo '[{"number":1,"title":"A","url":"https://github.com/acme/shop/pull/1","updatedAt":"2026-12-20T08:00:00Z"}]';;
                  "issue list acme/shop") echo "the 'acme/shop' repository has disabled issues" >&2; exit 1;;
                  *) echo "GraphQL: Could not resolve to a Repository" >&2; exit 1;;
                esac
                """) { gh in
                let r = GitHubFacts.load(repos: ["acme/shop", "acme/gone", "--repo"], gh: gh)
                return r.pulls.map(\.id) == ["acme/shop#1"] && r.issues.isEmpty && r.failedRepos == ["acme/gone"] && r.problem == nil
            }),
            ("signed out ends the load", withFakeGh("exit 4") { GitHubFacts.load(repos: ["acme/shop"], gh: $0).problem == .notSignedIn }),
            ("offline after the sign-in is a problem, not a list of bad repositories", withFakeGh("""
                [ "$1" = api ] && echo ada && exit; echo "error connecting to api.github.com" >&2; exit 1
                """) { let r = GitHubFacts.load(repos: ["acme/shop"], gh: $0); return r.problem == .unreachable && r.failedRepos.isEmpty }),
            ("no gh, no GitHub", GitHubFacts.load(repos: ["acme/shop"], gh: nil).problem == .notInstalled),
        ]
    }

    // MARK: Shortlist

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func session(_ id: String, _ phase: Phase = .waiting, ended: Bool = false, root: String? = nil, changed: Int = 0,
                        unpushed: Int = 0, branch: String = "main", hoursAgo: Double = 1, blocks: Bool = true) -> WorkSession {
        let at = (now.timeIntervalSince1970 - hoursAgo * 3600) * 1000
        let summary = Summary(project: "Shop", title: id, context: "", state: "", kind: "decision", question: "Ship it?",
                              recommendation: "", actions: [], blocks: blocks)
        let item = SessionItem(id: id, event: HookEvent(sessionId: id, cwd: root, event: "Stop", at: at, waitingSince: at),
                               summary: summary, phase: phase, summarizing: false, summaryFailed: false, sortKey: at)
        let git = root.map { GitState(root: $0, slug: "acme/shop", branch: branch, changed: changed, untracked: 0, unpushed: unpushed) }
        return WorkSession(item: item, git: git, ended: ended)
    }

    static func pr(_ n: Int, daysAgo: Double = 1, _ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
        var p = PullRequest(repo: "acme/shop", number: n, title: "Change \(n)", url: "https://github.com/acme/shop/pull/\(n)", author: "ada",
                            isBot: false, isDraft: false, isMine: true, reviewRequestedFromMe: false, hasConflict: false, isMergeable: true,
                            isFork: false, branch: "b\(n)", checks: .green, review: "", updatedAt: now.addingTimeInterval(-daysAgo * 86_400))
        change(&p)
        return p
    }

    static func issue(_ n: Int, daysAgo: Double = 1, mine: Bool = false) -> Issue {
        Issue(repo: "acme/shop", number: n, title: "Bug \(n)", url: "https://github.com/acme/shop/issues/\(n)", assignedToMe: mine,
              updatedAt: now.addingTimeInterval(-daysAgo * 86_400))
    }

    private static func list(_ s: [WorkSession] = [], _ p: [PullRequest] = [], _ i: [Issue] = []) -> [Candidate] {
        Shortlist.make(sessions: s, pulls: p, issues: i, now: now)
    }

    private static var shortlist: [(String, Bool)] {
        let theirs = { (p: inout PullRequest) in p.isMine = false }
        return [
            ("every kind, in order of rank", {
                let all = list([session("done", .done, root: "/a", changed: 2), session("waits")],
                               [pr(3) { $0.isDraft = true }, pr(2) { theirs(&$0); $0.reviewRequestedFromMe = true }, pr(1)], [issue(9)])
                return all.map(\.kind) == [.waiting, .unfinished, .pull, .review, .draft, .issue]
                    && all.map(\.id) == ["c1", "c2", "c3", "c4", "c5", "c6"]
                    && all.map(\.target) == [.session("waits"), .session("done"), .pull("acme/shop#1"), .pull("acme/shop#2"),
                                             .pull("acme/shop#3"), .issue("acme/shop#9")]
            }()),
            ("reasons say what is known", {
                let r = { (p: PullRequest) in list([], [p]).first?.reason }
                return list([session("a", .done, root: "/a", changed: 2)]).first?.reason == "Agent is done, 2 files not committed"
                    && list([session("a", .done, ended: true, root: "/a", changed: 1, unpushed: 3)]).first?.reason
                        == "Session ended, 1 file not committed, 3 commits not pushed"
                    && list([session("a")]).first?.reason == "Waits for you and blocks the agent"
                    && list([session("a", blocks: false)]).first?.reason == "Waits for your answer"
                    && r(pr(1)) == "Checks are green, no conflicts" && r(pr(1) { $0.isMergeable = false }) == "Checks are green"
                    && r(pr(1) { $0.checks = .none; $0.review = "APPROVED" }) == "Approved, no conflicts"
                    && r(pr(1) { $0.checks = .failing; $0.hasConflict = true; $0.isMergeable = false }) == "Has merge conflicts, checks are failing"
                    && r(pr(1, daysAgo: 2) { $0.isDraft = true }) == "Your draft, updated 2 days ago"
            }()),
            ("one folder, one recommendation", list([session("old", .done, ended: true, root: "/a", changed: 1, hoursAgo: 9),
                session("new", .done, ended: true, root: "/a", changed: 1, hoursAgo: 2)]).map(\.target) == [.session("new")]),
            ("a folder someone works in is not left behind", list([session("runs", .running, root: "/a", changed: 1),
                session("old", .done, ended: true, root: "/a", changed: 1)]).isEmpty
                && list([session("waits", root: "/a", changed: 1), session("old", .done, root: "/a", changed: 1)]).map(\.target) == [.session("waits")]),
            ("a pull request belongs to the session on its branch", {
                let all = list([session("waits", root: "/a", branch: "b12")], [pr(12), pr(13)])
                return all.map(\.target) == [.session("waits"), .pull("acme/shop#13")] && all[0].facts.contains("pull request #12")
            }()),
            ("a fork's branch of the same name is something else", list([session("waits", root: "/a", branch: "main")],
                [pr(12) { $0.branch = "main"; $0.isFork = true }]).count == 2),
            ("a pull request an agent is working on is left alone", list([session("runs", .running, root: "/a", branch: "b12")], [pr(12)]).isEmpty),
            ("bots and dust are left out", list([], [pr(1) { $0.isBot = true }, pr(2, daysAgo: 31), pr(3, daysAgo: 31) { $0.isDraft = true }],
                                               [issue(4, daysAgo: 31, mine: true), issue(5, daysAgo: 15)]).isEmpty),
            ("waiting for others is not work", list([], [pr(1) { $0.review = "REVIEW_REQUIRED" }, pr(2) { $0.checks = .running }, pr(3, theirs)]).isEmpty),
            ("ready before stopped, assigned before new", {
                let all = list([], [pr(1) { $0.checks = .failing }, pr(2, daysAgo: 3)], [issue(3), issue(4, daysAgo: 20, mine: true)])
                return all.map(\.target) == [.pull("acme/shop#2"), .pull("acme/shop#1"), .issue("acme/shop#4"), .issue("acme/shop#3")]
                    && all[2].reason == "Assigned to you"
            }()),
            ("the oldest review request comes first", list([], [pr(1) { theirs(&$0); $0.reviewRequestedFromMe = true },
                pr(2, daysAgo: 5) { theirs(&$0); $0.reviewRequestedFromMe = true }]).map(\.target) == [.pull("acme/shop#2"), .pull("acme/shop#1")]),
            ("no kind crowds out the others", {
                let all = list([], (1...30).map { pr($0) }, [issue(90), issue(91)])
                return all.filter { $0.kind == .pull }.count == 4 && all.filter { $0.kind == .issue }.count == 2
            }()),
            ("never more than twelve", list((1...6).map { session("w\($0)") } + (1...6).map { session("d\($0)", .done, root: "/\($0)", changed: 1) },
                (1...6).map { pr($0) }, (1...6).map { issue($0) }).count == 12),
            ("a pull request carries the project name of its sessions", list([session("runs", .running, root: "/a")], [pr(1)]).first?.project == "Shop"
                && list([], [pr(1)]).first?.project == "shop"),
        ]
    }

    // MARK: Picker

    private static var picker: [(String, Bool)] {
        let some = (1...6).map { n in
            Candidate(id: "c\(n)", kind: .issue, target: .issue("acme/shop#\(n)"), project: "Shop", title: "Bug \(n)", facts: "fact \(n)", reason: "Rule \(n)")
        }
        let reply = { (picks: [(String, String)]) in
            let list = picks.map { ["id": $0.0, "reason": $0.1] }
            return String(decoding: (try? JSONSerialization.data(withJSONObject: ["picks": list])) ?? Data(), as: UTF8.self)
        }
        return [
            ("unknown and repeated picks are dropped", {
                let r = Picker.parse(#"Sure: {"picks":[{"id":"c2","reason":"Quick win"},{"id":"c9","reason":"x"},{"id":"c2","reason":"again"}]}"#, from: Array(some.prefix(3)))
                return r.map(\.id) == ["c2"] && r.first?.reason == "Quick win"
            }()),
            ("three picks at most", Picker.parse(reply([("c5", "a"), ("c4", "b"), ("c3", "c"), ("c2", "d"), ("c1", "e")]), from: some).map(\.id) == ["c5", "c4", "c3"]),
            ("reasons are short, clean and never empty", {
                let r = Picker.parse(reply([("c1", "A\u{1B}[2J\nB"), ("c2", String(repeating: "x", count: 400)), ("c3", " \n ")]), from: some).map(\.reason)
                return r == ["A [2J B", String(repeating: "x", count: 140), "Rule 3"]
            }()),
            ("no picks from other text", Picker.parse("no json", from: some).isEmpty && Picker.parse("} {", from: some).isEmpty),
            ("the rules pick the first three", Picker.fallback(some).map(\.id) == ["c1", "c2", "c3"] && Picker.fallback(some)[0].reason == "Rule 1"),
            ("nothing to do, nothing to ask", Picker.pick([]).isEmpty),
            ("candidates stay inside a fence that is new each time", {
                let fence = { (p: String) in p.range(of: "<today-data-[a-z0-9-]+>", options: .regularExpression).map { String(p[$0]) } }
                let a = Picker.prompt(some, language: "German"), b = Picker.prompt(some, language: "German")
                guard let open = fence(a), let other = fence(b), open != other,
                      let from = a.range(of: open), let to = a.range(of: open.replacingOccurrences(of: "<", with: "</")) else { return false }
                let inside = a[from.upperBound..<to.lowerBound], outside = a[..<from.lowerBound] + a[to.upperBound...]
                return some.allSatisfy { inside.contains($0.id) && inside.contains($0.title) && !outside.contains($0.title) } && a.contains("in German")
            }()),
        ]
    }

    /// A stand-in for gh that runs these shell lines.
    private static func withFakeGh(_ script: String, _ body: (String) -> Bool) -> Bool {
        let path = NSTemporaryDirectory() + "vassy-gh-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard FileManager.default.createFile(atPath: path, contents: Data(("#!/bin/sh\n" + script + "\n").utf8),
                                             attributes: [.posixPermissions: 0o700]) else { return false }
        return body(path)
    }
}
#endif
