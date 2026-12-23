import Foundation
import Synchronization

/// What git says about the folder a session works in: which repository it is, and what is not
/// committed or pushed yet. An agent can say "done" while its work exists only on this Mac.
struct GitState: Codable, Equatable {
    var root: String
    var slug: String?      // "owner/name" when the remote is on github.com
    var branch: String?
    var changed: Int       // tracked files with changes
    var untracked: Int     // new files git does not know
    var unpushed: Int?     // commits on no remote; nil when that cannot be told

    /// New files alone do not count: many folders have some lying around for good.
    var isUnfinished: Bool { changed > 0 || (unpushed ?? 0) > 0 }

    /// "owner/name" of a github.com remote. The result is handed to gh, so it must look like one.
    static func slug(remote: String) -> String? {
        let prefixes = ["https://github.com/", "ssh://git@github.com/", "git@github.com:"]
        guard let prefix = prefixes.first(where: { remote.lowercased().hasPrefix($0) }) else { return nil }
        var s = String(remote.dropFirst(prefix.count))
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix(".git") { s.removeLast(4) }
        return isSlug(s) ? s : nil
    }

    static func isSlug(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}\z"#, options: .regularExpression) != nil
    }

    /// Reads `git status --porcelain=v2 --branch`.
    static func parseStatus(_ porcelainV2: String) -> (branch: String?, changed: Int, untracked: Int) {
        var branch: String?, changed = 0, untracked = 0
        for line in porcelainV2.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") {
                let name = String(line.dropFirst(14))
                branch = name == "(detached)" ? nil : name
            } else if line.hasPrefix("1 ") || line.hasPrefix("2 ") || line.hasPrefix("u ") {
                changed += 1
            } else if line.hasPrefix("? ") {
                untracked += 1
            }
        }
        return (branch, changed, untracked)
    }

    /// The branch was pushed once and is gone from the remote. That is what a merged pull request leaves
    /// behind, and after a squash merge its commits are on no remote although nothing is missing there.
    static func isUpstreamGone(_ porcelainV2: String) -> Bool {
        porcelainV2.contains("# branch.upstream ") && !porcelainV2.contains("# branch.ab ")
    }

    private static let binary: String? = {
        guard let path = Command.find("git") else { return nil }
        #if os(macOS)
        // Without the developer tools, /usr/bin/git only opens a dialog that offers to install them.
        if path == "/usr/bin/git", Command.run("/usr/bin/xcode-select", ["-p"], timeout: 5)?.status != 0 { return nil }
        #endif
        return path
    }()

    /// Several folders at once. Blocking; call off the main thread. Folders without a repository are left out.
    static func read(folders: [String]) -> [String: GitState] {
        let list = Array(Set(folders)), found = Mutex<[String: GitState]>([:])
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            if let state = read(folder: list[i]) { found.withLock { $0[list[i]] = state } }
        }
        return found.withLock { $0 }
    }

    /// Blocking; call off the main thread. Nil when the folder is in no git repository.
    static func read(folder: String) -> GitState? {
        guard let binary, folder.hasPrefix("/") else { return nil }
        // Without locks, file watcher and hooks, so looking does not get in a running agent's way.
        let look = { (args: [String]) -> String? in
            let r = Command.run(binary, ["-C", folder, "--no-optional-locks", "-c", "core.fsmonitor=false",
                                         "-c", "core.hooksPath=/dev/null"] + args, timeout: 10)
            return r?.status == 0 ? r?.text : nil
        }
        guard let root = look(["rev-parse", "--show-toplevel"]), !root.isEmpty,
              let status = look(["status", "--porcelain=v2", "--branch", "--ignore-submodules=all"]) else { return nil }
        let s = parseStatus(status)
        let remote = look(["config", "--get", "remote.origin.url"])
        return GitState(root: root, slug: remote.flatMap(slug(remote:)), branch: s.branch, changed: s.changed, untracked: s.untracked,
                        unpushed: remote == nil || isUpstreamGone(status) ? nil : look(["rev-list", "--count", "HEAD", "--not", "--remotes"]).flatMap { Int($0) })
    }
}
