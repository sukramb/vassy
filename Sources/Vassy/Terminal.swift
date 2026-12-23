import AppKit
import Synchronization

/// A terminal app Vassy can drive by AppleScript. A session is found by the tty of its
/// tab (Terminal), session (iTerm2) or terminal surface (Ghostty).
enum TerminalApp: CaseIterable, Sendable {
    case terminal, iterm, ghostty

    var bundleId: String {
        switch self {
        case .terminal: "com.apple.Terminal"
        case .iterm: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        }
    }
    var name: String {
        switch self {
        case .terminal: "Terminal"
        case .iterm: "iTerm2"
        case .ghostty: "Ghostty"
        }
    }
    /// Only running apps are asked: a `tell application` would otherwise launch them.
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty }

    /// Finds the session on `tty` and runs `body` there. In `body`, the session is
    /// `tab i of w` in Terminal, `s` (in tab `t`, window `w`) in iTerm2 and `term` in Ghostty.
    func script(tty: String, body: String) -> String {
        switch self {
        case .terminal: """
            tell application id "\(bundleId)"
              repeat with w in windows
                repeat with i from 1 to (count of tabs of w)
                  if tty of tab i of w is "\(tty)" then
                    \(body)
                    return "ok"
                  end if
                end repeat
              end repeat
            end tell
            return "notfound"
            """
        case .iterm: """
            tell application id "\(bundleId)"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if tty of s is "\(tty)" then
                      \(body)
                      return "ok"
                    end if
                  end repeat
                end repeat
              end repeat
            end tell
            return "notfound"
            """
        case .ghostty: """
            tell application id "\(bundleId)"
              repeat with term in terminals
                if (tty of term is "\(tty)") or (tty of term is "\(tty.dropFirst(5))") then
                  \(body)
                  return "ok"
                end if
              end repeat
            end tell
            return "notfound"
            """
        }
    }

    /// Types a line. Terminal's `do script` adds a Return, which Claude Code swallows as part of
    /// the paste; iTerm2 and Ghostty are told not to add one. `submit` then presses Return.
    func type(_ quoted: String) -> String {
        switch self {
        case .terminal: "do script \(quoted) in tab i of w"
        case .iterm: "tell s to write text \(quoted) newline NO"
        case .ghostty: "input text \(quoted) to term"
        }
    }
    var submit: String {
        switch self {
        case .terminal: "do script \"\" in tab i of w"
        case .iterm: "tell s to write text \"\""
        case .ghostty: "send key \"enter\" to term"
        }
    }
    var focus: String {
        switch self {
        // Terminal raises its last key window when it is activated, so it is activated first
        // and the session's window is put on top afterwards.
        case .terminal: """
            activate
                    set selected of tab i of w to true
                    set index of w to 1
            """
        case .iterm: """
            tell w to select
                      tell t to select
                      tell s to select
                      activate
            """
        case .ghostty: """
            focus term
                  activate
            """
        }
    }
    /// Closes a session whose agent has exited. Terminal can only close whole windows by
    /// script, so a window with just this tab is closed; in a window with more tabs the shell
    /// is ended with `exit`, and Terminal's profile decides whether the tab goes away.
    var close: String {
        switch self {
        case .terminal: """
            if (count of tabs of w) is 1 then
                      close w
                    else
                      do script "exit" in tab i of w
                    end if
            """
        case .iterm: "tell s to close"
        case .ghostty: "close term"
        }
    }
}

/// Talks to the terminal app a session runs in: find it by its tty, bring it forward,
/// type a line into it, start a new session next to it or close it.
enum Terminal {
    /// Which app hosts which tty, so the right app is asked first next time.
    private static let hosts = Mutex<[String: TerminalApp]>([:])

    /// Text that goes into a terminal: no control characters (no Escape sequences,
    /// no early Return), one line, trimmed.
    /// One line of plain text from untrusted input: control characters (C0, DEL, C1) and Unicode
    /// line and paragraph separators become spaces, and invisible format characters (direction
    /// overrides, zero-width spaces) are dropped, so what is shown is what gets typed.
    static func clean(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: out.append(" ")
            case .format: continue
            default: out.append(u)
            }
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }

    private static func validTTY(_ tty: String?) -> String? {
        guard let tty, tty.range(of: #"^/dev/ttys[0-9]{1,4}\z"#, options: .regularExpression) != nil else { return nil }
        return tty
    }

    private static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func execute(_ src: String, app: TerminalApp) -> Result<String, TerminalError> {
        var err: NSDictionary?
        let out = NSAppleScript(source: src)?.executeAndReturnError(&err)
        guard let err else { return .success(out?.stringValue ?? "") }
        let n = err[NSAppleScript.errorNumber] as? Int ?? 0
        return .failure(TerminalError(message: n == -1743
            ? "Vassy may not control \(app.name). Allow it in System Settings › Privacy & Security › Automation."
            : "\(app.name) did not respond (\(n))."))
    }

    /// Runs `body(app)` in the app whose session is on `tty`: the app that had it last time
    /// first, then every other running terminal app.
    @discardableResult
    private static func run(tty: String, _ body: (TerminalApp) -> String) -> Result<TerminalApp, TerminalError> {
        let known = hosts.withLock { $0[tty] }
        let order = (known.map { [$0] } ?? []) + TerminalApp.allCases.filter { $0 != known }
        var refused: TerminalError?
        for app in order where app.isRunning {
            switch execute(app.script(tty: tty, body: body(app)), app: app) {
            case .success("ok"):
                hosts.withLock { $0[tty] = app }
                return .success(app)
            case .success: continue
            case .failure(let err): refused = refused ?? err
            }
        }
        return .failure(refused ?? TerminalError(message: "The session's terminal tab was not found. Was it closed?"))
    }

    /// The app that shows the session on `tty`, if any.
    static func app(of tty: String?) -> TerminalApp? {
        guard let tty = validTTY(tty) else { return nil }
        if case .success(let app) = run(tty: tty, { _ in "" }) { return app }
        return nil
    }

    /// What is in the foreground of a tab: the agent, or something else (named for the error
    /// message). If the agent has exited, the tab is back at a shell prompt and typed text
    /// would run as a shell command, so nothing is sent unless the agent is found.
    ///
    /// The agent counts as found when the foreground group contains its known pid, or a
    /// process whose command line names it. The command line is used rather than the short
    /// name because Claude Code can run as `claude`, as `node …/claude-code/cli.js`, or from a
    /// versioned path such as `…/claude/versions/2.1.0`.
    static func foreground(tty: String?, agent: Agent, pid: Int32? = nil) -> (isAgent: Bool, others: String) {
        guard validTTY(tty) != nil else { return (false, "no terminal") }
        guard let procs = foregroundProcesses(tty: tty) else { return (false, "unknown") }
        let found = procs.contains { p in
            if p.pid == pid { return true }
            // "grok" alone would also match ngrok, so Grok is recognised by its program name.
            if agent == .grok { return p.command.split(separator: " ").first.map(String.init)?
                .range(of: Hook.binaryPattern(.grok), options: .regularExpression) != nil }
            return p.command.range(of: agent.rawValue, options: .caseInsensitive) != nil
        }
        let names = procs.map(\.name)
        return (found, names.isEmpty ? "nothing" : names.prefix(3).joined(separator: ", "))
    }

    /// The processes in the foreground group of a tty, or nil if ps could not be run.
    private static func foregroundProcesses(tty: String?) -> [(pid: Int32?, command: String, name: String)]? {
        guard let tty = validTTY(tty) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-o", "stat=,pid=,command=", "-t", String(tty.dropFirst(5))]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var procs: [(pid: Int32?, command: String, name: String)] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, parts[0].contains("+") else { continue }   // "+" marks the foreground group
            let command = String(parts[2])
            let program = command.split(separator: " ").first.map(String.init) ?? command
            procs.append((Int32(parts[1]), command, (program as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-"))))
        }
        return procs
    }

    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "tcsh", "csh", "ksh", "dash", "login"]

    /// True when nothing but a shell is left in the foreground: closing the tab stops nothing that runs.
    static func isShellOnly(_ names: [String]) -> Bool { !names.isEmpty && names.allSatisfy { shells.contains($0) } }

    static func shellOnly(tty: String?) -> Bool { foregroundProcesses(tty: tty).map { isShellOnly($0.map(\.name)) } ?? false }

    /// Closes the tab of a tty whose agent has exited (see TerminalApp.close).
    /// Only call this after shellOnly(tty:) said nothing else runs there.
    static func closeTab(tty: String?) -> Result<Void, TerminalError> {
        guard let tty = validTTY(tty) else { return .failure(TerminalError(message: "This session has no known terminal tab.")) }
        if let pane = Tmux.pane(of: tty) {
            return Tmux.close(pane) ? .success(()) : .failure(TerminalError(message: "tmux could not close the pane."))
        }
        return run(tty: tty) { $0.close }.map { _ in () }
    }

    static func agentInForeground(tty: String?, agent: Agent, pid: Int32? = nil) -> Bool {
        foreground(tty: tty, agent: agent, pid: pid).isAgent
    }

    static func send(_ text: String, tty: String?, agent: Agent, pid: Int32? = nil) -> Result<Void, TerminalError> {
        guard let tty = validTTY(tty) else { return .failure(TerminalError(message: "This session has no known terminal tab.")) }
        let line = clean(text)
        guard !line.isEmpty else { return .failure(TerminalError(message: "The message is empty.")) }
        let front = foreground(tty: tty, agent: agent, pid: pid)
        guard front.isAgent else {
            return .failure(TerminalError(message: "Nothing sent: that tab is running \(front.others), not \(agent.name)."))
        }
        if let pane = Tmux.pane(of: tty) {
            guard Tmux.type(line, into: pane) else { return .failure(TerminalError(message: "tmux did not take the text.")) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                guard agentInForeground(tty: tty, agent: agent, pid: pid) else { return }
                _ = Tmux.submit(pane)
            }
            return .success(())
        }
        let quoted = appleScriptString(line)
        let typed = run(tty: tty) { $0.type(quoted) }
        guard case .success = typed else { return typed.map { _ in () } }
        // Claude Code treats a fast burst of characters as a paste and swallows a Return
        // that comes with it, so Return is pressed separately a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard agentInForeground(tty: tty, agent: agent, pid: pid) else { return }
            run(tty: tty) { $0.submit }
        }
        return .success(())
    }

    /// A folder as one shell word. Nil unless it is an absolute path to an existing folder
    /// without control characters: the path comes from a hook file, and what is typed into
    /// the new window must be exactly `cd` into that folder and nothing else.
    static func shellFolder(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/"), !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Opens a new window in that folder, in the same terminal app as the session on `tty`
    /// (Terminal if that is unknown), and starts the agent there: with nothing carried over,
    /// with a first message, or with an earlier conversation.
    static func startAgent(_ agent: Agent, _ launch: AgentLaunch = .fresh, in folder: String?, nextTo tty: String?) -> Result<Void, TerminalError> {
        guard let command = agentLine(agent, launch) else { return .failure(TerminalError(message: "\(agent.name) cannot be started like this.")) }
        guard let dir = shellFolder(folder), let path = folder else { return .failure(TerminalError(message: "The folder of this session is not known.")) }
        if let tty = validTTY(tty), let pane = Tmux.pane(of: tty) { return Tmux.start(command, in: path, nextTo: pane) }
        let app = app(of: tty) ?? .terminal
        let line = appleScriptString("cd -- \(dir) && \(command)")
        let src: String
        switch app {
        case .terminal: src = """
            tell application id "\(app.bundleId)"
              activate
              do script \(line)
            end tell
            """
        case .iterm: src = """
            tell application id "\(app.bundleId)"
              activate
              set w to (create window with default profile)
              tell current session of w to write text \(line)
            end tell
            """
        case .ghostty: src = """
            tell application id "\(app.bundleId)"
              activate
              set cfg to new surface configuration
              set initial working directory of cfg to \(appleScriptString(path))
              set initial input of cfg to \(appleScriptString(command)) & linefeed
              new window with configuration cfg
            end tell
            """
        }
        return execute(src, app: app).map { _ in () }
    }

    static func focus(tty: String?) -> Result<Void, TerminalError> {
        guard let tty = validTTY(tty) else { return .failure(TerminalError(message: "This session has no known terminal tab.")) }
        if let pane = Tmux.pane(of: tty) { return Tmux.focus(pane) }
        return run(tty: tty) { $0.focus }.map { _ in () }
    }

    /// Brings a terminal app's own tab to the front (used for the terminal tmux runs in).
    static func focusTab(tty: String) -> Bool {
        guard let tty = validTTY(tty), case .success = run(tty: tty, { $0.focus }) else { return false }
        return true
    }

    static func ttyOf(pid: Int32) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-o", "tty=", "-p", String(pid)]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.hasPrefix("ttys") ? "/dev/" + s : nil
    }
}

struct TerminalError: Error { let message: String }
