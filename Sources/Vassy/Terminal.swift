import AppKit

/// Talks to Terminal.app: find the tab of a session by its tty, bring it forward,
/// or type a line into it (Terminal's `do script … in tab` types text plus Return).
enum Terminal {
    /// Text that goes into a terminal: no control characters (no Escape sequences,
    /// no early Return), one line, trimmed.
    static func clean(_ s: String) -> String {
        let scalars = s.unicodeScalars.map { ($0.value < 0x20 || $0.value == 0x7F) ? " " : Character($0) }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    private static func validTTY(_ tty: String?) -> String? {
        guard let tty, tty.range(of: #"^/dev/ttys[0-9]{1,4}\z"#, options: .regularExpression) != nil else { return nil }
        return tty
    }

    private static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func run(tty: String, body: String) -> Result<Void, TerminalError> {
        let src = """
        tell application "Terminal"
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
        var err: NSDictionary?
        let out = NSAppleScript(source: src)?.executeAndReturnError(&err)
        if let err {
            let n = err[NSAppleScript.errorNumber] as? Int ?? 0
            return .failure(TerminalError(message: n == -1743
                ? "Vassy may not control Terminal. Allow it in System Settings › Privacy & Security › Automation."
                : "Terminal did not respond (\(n))."))
        }
        return out?.stringValue == "ok" ? .success(()) : .failure(TerminalError(message: "Terminal tab not found. Was it closed?"))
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
        let found = procs.contains { $0.pid == pid || $0.command.range(of: agent.rawValue, options: .caseInsensitive) != nil }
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

    /// Closes the tab of a tty whose agent has exited. Terminal can only close whole windows
    /// by script, so a window with just this tab is closed; in a window with more tabs the
    /// shell is ended with `exit`, and Terminal's profile decides whether the tab goes away.
    /// Only call this after shellOnly(tty:) said nothing else runs there.
    static func closeTab(tty: String?) -> Result<Void, TerminalError> {
        guard let tty = validTTY(tty) else { return .failure(TerminalError(message: "This session has no known Terminal tab.")) }
        return run(tty: tty, body: """
        if (count of tabs of w) is 1 then
                  close w
                else
                  do script "exit" in tab i of w
                end if
        """)
    }

    static func agentInForeground(tty: String?, agent: Agent, pid: Int32? = nil) -> Bool {
        foreground(tty: tty, agent: agent, pid: pid).isAgent
    }

    static func send(_ text: String, tty: String?, agent: Agent, pid: Int32? = nil) -> Result<Void, TerminalError> {
        guard let tty = validTTY(tty) else { return .failure(TerminalError(message: "This session has no known Terminal tab.")) }
        let line = clean(text)
        guard !line.isEmpty else { return .failure(TerminalError(message: "The message is empty.")) }
        let front = foreground(tty: tty, agent: agent, pid: pid)
        guard front.isAgent else {
            return .failure(TerminalError(message: "Nothing sent: that tab is running \(front.others), not \(agent.name)."))
        }
        let typed = run(tty: tty, body: "do script \(appleScriptString(line)) in tab i of w")
        guard case .success = typed else { return typed }
        // Claude Code treats a fast burst of characters as a paste and swallows the
        // trailing Return, so submit with a separate, empty `do script` (= Return).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard agentInForeground(tty: tty, agent: agent, pid: pid) else { return }
            _ = run(tty: tty, body: "do script \"\" in tab i of w")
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

    /// Opens a new Terminal window in that folder and starts the agent there, with nothing
    /// carried over from the old session.
    static func startAgent(_ agent: Agent, in folder: String?) -> Result<Void, TerminalError> {
        guard let dir = shellFolder(folder) else { return .failure(TerminalError(message: "The folder of this session is not known.")) }
        let src = """
        tell application "Terminal"
          activate
          do script \(appleScriptString("cd -- \(dir) && \(agent.rawValue)"))
        end tell
        """
        var err: NSDictionary?
        _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
        guard let err else { return .success(()) }
        let n = err[NSAppleScript.errorNumber] as? Int ?? 0
        return .failure(TerminalError(message: n == -1743
            ? "Vassy may not control Terminal. Allow it in System Settings › Privacy & Security › Automation."
            : "Terminal did not respond (\(n))."))
    }

    static func focus(tty: String?) -> Result<Void, TerminalError> {
        guard let tty = validTTY(tty) else { return .failure(TerminalError(message: "This session has no known Terminal tab.")) }
        return run(tty: tty, body: """
        set selected of tab i of w to true
                set index of w to 1
                activate
        """)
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
