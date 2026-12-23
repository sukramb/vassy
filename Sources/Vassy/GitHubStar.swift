import Foundation

/// Starring Vassy on GitHub through the user's own signed-in `gh`. This is the only write Vassy
/// ever makes to GitHub, and only when the user clicks "Star on GitHub".
enum GitHubStar {
    static let repo = "sukramb/vassy"
    static let page = URL(string: "https://github.com/sukramb/vassy")!

    private static func ask(_ gh: String, _ args: [String]) -> CommandResult? {
        Command.run(gh, args, timeout: 15, extraEnv: ["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "GH_HOST": "github.com"])
    }

    /// GitHub answers 204 when the user starred the repository and 404 when not. Anything else
    /// (no gh, not signed in, offline) is unknown.
    static func starred(from r: CommandResult?) -> Bool? {
        guard let r else { return nil }
        if r.status == 0 { return true }
        return r.err.contains("HTTP 404") ? false : nil
    }

    /// Blocking; call off the main thread.
    static func isStarred(gh: String? = Command.find("gh")) -> Bool? {
        guard let gh else { return nil }
        return starred(from: ask(gh, ["api", "user/starred/\(repo)"]))
    }

    /// Blocking; call off the main thread. False when gh is missing or the call failed.
    static func star(gh: String? = Command.find("gh")) -> Bool {
        guard let gh else { return false }
        return ask(gh, ["api", "-X", "PUT", "user/starred/\(repo)"])?.status == 0
    }
}
