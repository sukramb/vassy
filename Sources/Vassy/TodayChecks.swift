#if DEBUG
import Foundation

/// Self-tests of the Today briefing, run by `Vassy --selftest` together with the older ones.
enum TodayChecks {
    static var all: [(String, Bool)] { gitState + gitHub + shortlist + picker + rules + actions }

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
            ("a branch deleted after its merge has nothing to push", withRepository { dir, git in
                git(["commit", "-q", "--allow-empty", "-m", "first"])
                git(["remote", "add", "origin", "https://github.com/acme/shop.git"])
                git(["update-ref", "refs/remotes/origin/main", "HEAD"])
                git(["commit", "-q", "--allow-empty", "-m", "squashed on GitHub"])
                git(["update-ref", "refs/remotes/origin/work", "HEAD"])
                git(["branch", "-q", "--set-upstream-to=origin/work"])
                let before = GitState.read(folder: dir)
                git(["update-ref", "-d", "refs/remotes/origin/work"])
                let after = GitState.read(folder: dir)
                return before?.unpushed == 0 && after?.isUnfinished == false && after?.unpushed == nil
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
            ("own work is found in busy repositories too", withFakeGh("""
                item() { echo "{\\"number\\":$1,\\"title\\":\\"A\\",\\"url\\":\\"https://github.com/acme/shop/x/$1\\",\\"updatedAt\\":\\"2026-12-20T08:00:00Z\\"}"; }
                case "$*" in
                  "api user"*) echo ada;;
                  "pr list"*"--author @me"*) echo "[$(item 900)]";;
                  "pr list"*"review-requested:@me"*) echo "[$(item 901),$(item 900)]";;
                  "issue list"*"--assignee @me"*) echo "[$(item 902)]";;
                  *acme/shop*) n=1; l=$(item 1); while [ $n -lt 50 ]; do n=$((n+1)); l="$l,$(item $n)"; done; echo "[$l]";;
                  *"@me"*) echo "[$(item 999)]";;
                  *) echo "[$(item 1)]";;
                esac
                """) { gh in
                let r = GitHubFacts.load(repos: ["acme/shop", "acme/calm"], gh: gh)
                let busy = r.pulls.filter { $0.repo == "acme/shop" }.map(\.number), calm = r.pulls.filter { $0.repo == "acme/calm" }.map(\.number)
                return busy == Array(1...50) + [900, 901] && r.issues.contains { $0.number == 902 } && r.hasMorePulls && r.hasMoreIssues && calm == [1]
            }),
            ("switched off, gh is not asked any more", withFakeGh("echo ada") {
                let r = GitHubFacts.load(repos: ["acme/shop"], gh: $0, isWanted: { false })
                return r.pulls.isEmpty && r.failedRepos.isEmpty && r.problem == nil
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
            ("where a session stands is checked against git", {
                let says = { (s: WorkSession) in Shortlist.standing(s, now: now) }
                var new = session("a", .done, root: "/a")
                new.git?.untracked = 1
                var local = session("a", .done, root: "/a")
                local.git?.unpushed = nil
                return says(session("a", .done, root: "/a", changed: 2)) == "Done · 2 files not committed"
                    && says(session("a", .done, root: "/a")) == "Done · everything pushed" && says(local) == "Done · everything committed"
                    && says(new) == "Done · 1 new file" && says(session("a", .running)) == "Working" && says(session("a")) == "Waits for you"
                    && says(session("a", .done, ended: true, hoursAgo: 30)) == "Ended yesterday"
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
            ("a session's facts carry its state, not the whole summary", {
                var s = session("waits")
                s.item.summary?.state = "Tests pass, nothing pushed"
                let facts = list([s]).first?.facts ?? ""
                return facts.contains("state: Tests pass, nothing pushed") && !facts.contains("Summary(")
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
            ("a pull request carries the project name of its sessions", {
                // The session's project depends on the user's own ~/.vassy/projects.json, so the check takes it from there.
                let s = session("runs", .running, root: "/a")
                let expected = s.item.project.isOther ? "shop" : s.item.project.name
                return list([s], [pr(1)]).first?.project == expected && list([], [pr(1)]).first?.project == "shop"
            }()),
        ]
    }

    // MARK: Recommender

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
                let r = Recommender.parse(#"Sure: {"picks":[{"id":"c2","reason":"Quick win"},{"id":"c9","reason":"x"},{"id":"c2","reason":"again"}]}"#, from: Array(some.prefix(3)))
                return r.map(\.id) == ["c2"] && r.first?.reason == "Quick win"
            }()),
            ("three picks at most", Recommender.parse(reply([("c5", "a"), ("c4", "b"), ("c3", "c"), ("c2", "d"), ("c1", "e")]), from: some).map(\.id) == ["c5", "c4", "c3"]),
            ("reasons are short, clean and never empty", {
                let r = Recommender.parse(reply([("c1", "A\u{1B}[2J\nB"), ("c2", String(repeating: "x", count: 400)), ("c3", " \n ")]), from: some).map(\.reason)
                return r == ["A [2J B", String(repeating: "x", count: 140), "Rule 3"]
            }()),
            ("no picks from other text", Recommender.parse("no json", from: some).isEmpty && Recommender.parse("} {", from: some).isEmpty),
            ("the rules pick the first three", Recommender.fallback(some).map(\.id) == ["c1", "c2", "c3"] && Recommender.fallback(some)[0].reason == "Rule 1"),
            ("the user can ask for more than three", Recommender.fallback(some, most: 5).count == 5
                && Recommender.parse(reply([("c5", "a"), ("c4", "b"), ("c3", "c"), ("c2", "d")]), from: some, most: 5).count == 4
                && Recommender.prompt(some, most: 5, language: "German").contains("Pick up to 5 candidates")
                && Recommender.prompt(some, language: "German").contains("Pick up to 3 candidates")),
            ("only offered numbers count", Recommender.allowed(5) == 5 && Recommender.allowed(0) == 3 && Recommender.allowed(500) == 3),
            ("the notification stays short", {
                let five = Recommender.fallback(some, most: 5)
                return TodayRules.notificationText(Array(five.prefix(3))).components(separatedBy: "\n").count == 3
                    && TodayRules.notificationText(five).hasSuffix("\nand 2 more")
            }()),
            ("nothing to do, nothing to ask", Recommender.pick([]).isEmpty),
            ("candidates stay inside a fence that is new each time", {
                let fence = { (p: String) in p.range(of: "<today-data-[a-z0-9-]+>", options: .regularExpression).map { String(p[$0]) } }
                let a = Recommender.prompt(some, language: "German"), b = Recommender.prompt(some, language: "German")
                guard let open = fence(a), let other = fence(b), open != other,
                      let from = a.range(of: open), let to = a.range(of: open.replacingOccurrences(of: "<", with: "</")) else { return false }
                let inside = a[from.upperBound..<to.lowerBound], outside = a[..<from.lowerBound] + a[to.upperBound...]
                return some.allSatisfy { inside.contains($0.id) && inside.contains($0.title) && !outside.contains($0.title) } && a.contains("in German")
            }()),
        ]
    }

    // MARK: Once a day

    private static var rules: [(String, Bool)] {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let at = { (day: Int, hour: Int, minute: Int) in berlin.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))! }
        let made = { (day: String, problem: GitHubProblem?) in Briefing(day: day, madeAt: now, picks: [], pulls: [], issues: [], problem: problem, failedRepos: []) }
        let due = { (last: Briefing?, gitHub: Bool, retries: Int, minutes: Double) in
            TodayRules.isDue(last: last, today: "2026-03-02", githubEnabled: gitHub, retries: retries, triedAt: now.addingTimeInterval(-minutes * 60), now: now)
        }
        let repo = { (slug: String, folder: String, daysAgo: Double) in
            KnownRepo(slug: slug, folder: folder, agent: "claude", lastSeen: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let first = { (c: [Candidate]) in Recommender.fallback(c) }
        let brief = { (last: Briefing?, gitHub: GitHubResult?, sessions: [WorkSession]) in
            TodayRules.brief(last: last, day: "2026-03-02", now: now, sessions: sessions, github: gitHub, pick: first)
        }
        return [
            ("the day starts at four", TodayRules.day(at(2, 3, 59), calendar: berlin) == "2026-03-01" && TodayRules.day(at(2, 4, 0), calendar: berlin) == "2026-03-02"
                && TodayRules.day(at(1, 1, 0), calendar: berlin) == "2026-02-28"),
            ("the clock change does not move the start", TodayRules.day(at(29, 3, 59), calendar: berlin) == "2026-03-28"
                && TodayRules.day(at(29, 4, 0), calendar: berlin) == "2026-03-29"),
            ("due once a day", due(nil, false, 0, 0) && due(made("2026-03-01", nil), false, 0, 0) && !due(made("2026-03-02", nil), true, 0, 600)),
            ("GitHub out of reach is tried again all day, less and less often", {
                let off = made("2026-03-02", .unreachable)
                return due(off, true, 0, 1) && !due(off, true, 0, 0.5) && !due(off, true, 2, 4) && due(off, true, 2, 5)
                    && !due(off, true, 40, 29) && due(off, true, 40, 30) && !due(off, false, 0, 600) && !due(made("2026-03-02", .notSignedIn), true, 0, 600)
            }()),
            ("the notification waits a few minutes for GitHub, not all day", {
                let off = made("2026-03-02", .unreachable)
                return TodayRules.isWorthWaiting(off, githubEnabled: true, retries: 0) && !TodayRules.isWorthWaiting(off, githubEnabled: true, retries: 3)
                    && !TodayRules.isWorthWaiting(off, githubEnabled: false, retries: 0) && !TodayRules.isWorthWaiting(made("2026-03-02", nil), githubEnabled: true, retries: 0)
            }()),
            ("repositories are remembered for two weeks", {
                let r = TodayRules.remember([repo("a/a", "/old", 3), repo("b/b", "/b", 15), repo("c/c", "/c", 5)],
                                            seen: [repo("a/a", "/new", 1), repo("a/a", "/older", 2), repo("c/c", "/stale", 9)], now: now)
                return r.map(\.slug) == ["a/a", "c/c"] && r.map(\.folder) == ["/new", "/c"]
            }()),
            ("ended sessions are listed for three days", {
                let ms = now.timeIntervalSince1970 * 1000
                let ev = { (tty: String?, days: Double) in HookEvent(sessionId: "abcdefgh", event: "Stop", at: ms - days * 86_400_000, ended: true, tty: tty) }
                let s = session("x").item.summary
                return TodayRules.isListedWhenEnded(ev("/dev/ttys001", 2.9), summary: s, now: ms)
                    && !TodayRules.isListedWhenEnded(ev("/dev/ttys001", 1), summary: s, isOpen: true, now: ms)   // resumed
                    && !TodayRules.isListedWhenEnded(ev(nil, 1), summary: s, now: ms)               // headless
                    && !TodayRules.isListedWhenEnded(ev("/dev/ttys001", 1), summary: nil, now: ms)
                    && !TodayRules.isListedWhenEnded(ev("/dev/ttys001", 3.1), summary: s, now: ms)
            }()),
            ("a briefing holds what was found", {
                let b = brief(nil, GitHubResult(pulls: [pr(1)], issues: [issue(2)], failedRepos: ["a/b"]), [session("waits")])
                return b.picks.map(\.candidate.target) == [.session("waits"), .pull("acme/shop#1"), .issue("acme/shop#2")]
                    && b.githubAt == now && b.failedRepos == ["a/b"] && b.problem == nil && b.day == "2026-03-02"
            }()),
            ("offline keeps the last state and says from when", {
                var last = made("2026-03-01", nil)
                last.pulls = [pr(1)]; last.githubAt = now.addingTimeInterval(-86_400)
                let b = brief(last, GitHubResult(problem: .unreachable), [])
                let out = brief(last, GitHubResult(problem: .notSignedIn), [])
                return b.pulls == [pr(1)] && b.githubAt == last.githubAt && b.problem == .unreachable && b.picks.count == 1
                    && out.pulls.isEmpty && out.picks.isEmpty && out.problem == .notSignedIn
            }()),
            ("GitHub switched off leaves nothing of it", {
                let b = brief(nil, GitHubResult(pulls: [pr(1)], issues: [issue(2)]), [session("waits")])
                let off = TodayRules.withoutGitHub(b), never = brief(b, nil, [session("waits")])
                return [off, never].allSatisfy { $0.picks.map(\.candidate.target) == [.session("waits")] && $0.pulls.isEmpty && $0.issues.isEmpty && $0.githubAt == nil }
            }()),
            ("what was dealt with is not asked again", {
                let pick = { (s: WorkSession) in Recommendation(candidate: list([s])[0], reason: "") }
                let waits = pick(session("a")), left = pick(session("b", .done, root: "/b", changed: 1))
                return !TodayRules.isSettled(waits, sessions: [session("a")]) && TodayRules.isSettled(waits, sessions: [session("a", .running)])
                    && TodayRules.isSettled(waits, sessions: [])
                    && !TodayRules.isSettled(left, sessions: [session("b", .done, root: "/b", changed: 1)])
                    && TodayRules.isSettled(left, sessions: [session("b", .done, root: "/b")])
                    && !TodayRules.isSettled(left, sessions: [session("b", .done)])          // git not read yet
                    && !TodayRules.isSettled(Recommendation(candidate: list([], [pr(1)])[0], reason: ""), sessions: [])
                    && TodayRules.isSettled(left, sessions: [])                              // resumed: someone is at it
            }()),
            ("asking for a status settles nothing", {
                var a = session("a", .running), b = session("b", .running, root: "/b", changed: 1)
                a.isReporting = true
                b.isReporting = true
                return !TodayRules.isSettled(Recommendation(candidate: list([session("a")])[0], reason: ""), sessions: [a])
                    && !TodayRules.isSettled(Recommendation(candidate: list([session("b", .done, root: "/b", changed: 1)])[0], reason: ""), sessions: [b])
            }()),
            ("a report is the turn that began with the question", {
                var item = session("a", .running).item
                item.event.at = now.timeIntervalSince1970 * 1000
                let is_ = { (seconds: Double?) in TodayRules.isReporting(item, askedAt: seconds.map { now.addingTimeInterval(-$0) }) }
                let early = is_(2), late = is_(300), never = is_(nil)
                item.phase = .waiting
                return early && !late && !never && !is_(2)
            }()),
            ("many folders are read at once", withRepository { dir, _ in
                let all = GitState.read(folders: [dir, dir, "/", "relative"])
                return all.count == 1 && all[dir]?.branch == "work"
            }),
        ]
    }

    // MARK: Actions

    private static var actions: [(String, Bool)] {
        let id = "01a17713-d095-7ef2-bbcf"
        let start = "Look at pull request #12 in this repository and tell me what is missing before it can be merged. Do not change anything yet."
        return [
            ("status question names the language, and only a language", Messages.status(language: "German").hasSuffix("do not change anything. Answer in German.")
                && Messages.status(language: "Português (Brasil)").hasSuffix("Answer in Português (Brasil).")
                && ["x; rm -rf ~", "a\nb", "", "it's"].allSatisfy { Messages.status(language: $0).hasSuffix("do not change anything.") }),
            ("start messages are fixed but for the number", Messages.start(pull: 12) == start
                && Messages.start(issue: 34) == "Look at issue #34 in this repository and suggest how to solve it. Do not change anything yet."),
            ("claude and codex take the message as one word", Terminal.agentLine(.claude, .message(start)) == "claude '\(start)'"
                && Terminal.agentLine(.codex, .message(start)) == "codex '\(start)'"),
            ("grok starts without it", Terminal.agentLine(.grok, .message(start)) == "grok" && Terminal.agentLine(.grok, .fresh) == "grok"),
            ("a message cannot leave its quotes", Terminal.agentLine(.claude, .message("a' ; rm -rf ~ '")) == nil
                && Terminal.agentLine(.claude, .message("a\nb")) == nil && Terminal.agentLine(.claude, .message("--help")) == nil
                && Terminal.agentLine(.claude, .message("")) == nil),
            ("only claude sessions with a sound id resume", Terminal.agentLine(.claude, .resume(id)) == "claude --resume \(id)"
                && Terminal.agentLine(.claude, .resume("../../x")) == nil && Terminal.agentLine(.claude, .resume("-x-abcdefgh")) == nil
                && Terminal.agentLine(.codex, .resume(id)) == nil),
            ("status is only asked where it can be answered", {
                func item(_ phase: Phase = .waiting, tty: String? = "/dev/ttys001", event: String = "Stop", asks: Bool = false) -> SessionItem {
                    var i = session("a", phase).item
                    i.tty = tty
                    i.event.event = event
                    if asks { i.question = PendingQuestion(sessionId: "a", toolUseId: "t", questions: [], at: 0, pid: 1) }
                    return i
                }
                return item().canAskStatus && item(.done).canAskStatus && !item(.running).canAskStatus && !item(tty: nil).canAskStatus
                    && !item(event: "PermissionRequest").canAskStatus && !item(asks: true).canAskStatus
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
