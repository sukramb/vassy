import Foundation

/// Sessions that run inside tmux. Their tty belongs to a tmux pane, not to a tab of a
/// terminal app, so they are driven through tmux itself: text goes in with `send-keys`,
/// and the terminal that shows the tmux session is brought to the front by its own tty.
/// Only the default tmux server is asked (the one plain `tmux` talks to).
enum Tmux {
    struct Pane: Equatable { let id: String; let session: String }   // "%12", "$3"

    static let binary: String? = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// The pane whose tty is `tty`, or nil if tmux is not installed, not running or has no such pane.
    static func pane(of tty: String) -> Pane? {
        guard binary != nil, let out = run(["list-panes", "-a", "-F", "#{pane_tty} #{pane_id} #{session_id}"]) else { return nil }
        return pane(of: tty, in: out)
    }

    /// Picks the line for `tty` from list-panes output. Ids must look like tmux's own,
    /// since they are handed back to tmux as targets.
    static func pane(of tty: String, in list: String) -> Pane? {
        for line in list.split(separator: "\n") {
            let f = line.split(separator: " ").map(String.init)
            guard f.count == 3, f[0] == tty,
                  f[1].range(of: #"^%[0-9]{1,6}\z"#, options: .regularExpression) != nil,
                  f[2].range(of: #"^\$[0-9]{1,6}\z"#, options: .regularExpression) != nil else { continue }
            return Pane(id: f[1], session: f[2])
        }
        return nil
    }

    /// Types `line` as literal text: no key names, nothing a shell sees.
    static func type(_ line: String, into pane: Pane) -> Bool { run(["send-keys", "-t", pane.id, "-l", "--", line]) != nil }
    static func submit(_ pane: Pane) -> Bool { run(["send-keys", "-t", pane.id, "Enter"]) != nil }
    static func close(_ pane: Pane) -> Bool { run(["kill-pane", "-t", pane.id]) != nil }

    /// Selects the pane in its window, then brings forward the terminal tab tmux is shown in.
    static func focus(_ pane: Pane) -> Result<Void, TerminalError> {
        guard run(["select-window", "-t", pane.id]) != nil, run(["select-pane", "-t", pane.id]) != nil else {
            return .failure(TerminalError(message: "tmux did not respond."))
        }
        return showClient(of: pane.session)
    }

    /// Opens a new tmux window in `folder` (checked by Terminal.shellFolder first), in the same
    /// tmux session, and starts the agent there. The window stays when the agent exits.
    static func startAgent(_ agent: Agent, in folder: String, nextTo pane: Pane) -> Result<Void, TerminalError> {
        guard let out = run(["new-window", "-t", pane.session + ":", "-c", literal(folder), "-P", "-F", "#{pane_id}"]),
              let id = out.split(separator: "\n").first.map(String.init),
              id.range(of: #"^%[0-9]{1,6}\z"#, options: .regularExpression) != nil else {
            return .failure(TerminalError(message: "tmux could not open a new window."))
        }
        let new = Pane(id: id, session: pane.session)
        guard type(agent.rawValue, into: new), submit(new) else { return .failure(TerminalError(message: "tmux did not respond.")) }
        _ = showClient(of: pane.session)
        return .success(())
    }

    /// tmux expands formats in some arguments, such as the start directory of a new window:
    /// "#(cmd)" there would run cmd. Doubling every "#" makes tmux read the text literally.
    static func literal(_ text: String) -> String { text.replacingOccurrences(of: "#", with: "##") }

    /// The tab of the terminal app that has this tmux session attached.
    private static func showClient(of session: String) -> Result<Void, TerminalError> {
        let clients = (run(["list-clients", "-t", session, "-F", "#{client_tty}"]) ?? "")
            .split(separator: "\n").map(String.init)
        guard !clients.isEmpty else {
            return .failure(TerminalError(message: "This tmux session is not attached to any terminal. Run tmux attach to see it."))
        }
        for tty in clients where Terminal.focusTab(tty: tty) { return .success(()) }
        return .failure(TerminalError(message: "The pane is selected, but the terminal that shows this tmux session was not found."))
    }

    /// Runs tmux with these arguments, no shell in between. Nil when it fails.
    @discardableResult
    private static func run(_ args: [String]) -> String? {
        guard let binary else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["TMUX"] = nil   // talk to the default server, never to a nested one
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
