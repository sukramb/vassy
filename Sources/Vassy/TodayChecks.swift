#if DEBUG
import Foundation

/// Self-tests of the Today briefing, run by `Vassy --selftest` together with the older ones.
enum TodayChecks {
    static var all: [(String, Bool)] { gitState + gitHub }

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
            "mergeable": "MERGEABLE", "reviewDecision": "", "reviewRequests": [], "statusCheckRollup": checks,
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
