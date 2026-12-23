#if DEBUG
import Foundation

/// Self-tests of the Today briefing, run by `Vassy --selftest` together with the older ones.
enum TodayChecks {
    static var all: [(String, Bool)] { gitState }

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
}
#endif
