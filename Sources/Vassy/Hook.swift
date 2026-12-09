import Foundation

/// The hook the agents call: `Vassy --hook <agent>`, with the event as JSON on stdin.
/// It records the latest lifecycle event of the session in ~/.vassy/events so the app
/// knows who is waiting for an answer. It prints nothing, so the agent carries on
/// unchanged, and it never blocks: hard exit after 1.5 s, every failure is silent.
enum Hook {
    static let events: [Agent: [String]] = [
        .claude: ["Stop", "Notification", "UserPromptSubmit", "SessionEnd"],
        .codex: ["Stop", "PermissionRequest", "UserPromptSubmit", "PostToolUse", "SessionEnd"],
        .grok: ["Stop", "Notification", "UserPromptSubmit", "PostToolUse", "SessionEnd"],
    ]

    /// The card text for a Grok session that shows its question dialog.
    static let grokQuestion = "Question waiting in the terminal"

    static func run(agent name: String?) -> Never {
        // the app's own summary calls must not show up as sessions
        if ProcessInfo.processInfo.environment["VASSY_SUMMARIZER"] != nil { exit(0) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { exit(0) }

        let agent = Agent(rawValue: name ?? "") ?? .claude
        // Grok also runs the hooks from ~/.claude/settings.json. Its sessions are recorded
        // by the hook in ~/.grok/hooks only, so nothing is counted twice or as Claude.
        if GrokPaths.isHookOfGrok != (agent == .grok) { exit(0) }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard input.count < 1_000_000,
              let e = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let sid = e["session_id"] as? String, HookEvent.validId(sid),
              let event = e["hook_event_name"] as? String, events[agent]?.contains(event) == true
        else { exit(0) }

        // Grok's notifications: only these mean the session waits for the user.
        var dialog = false
        if agent == .grok, event == "Notification" {
            switch e["notificationType"] as? String {
            case "permission_prompt", "elicitation_dialog": dialog = true
            case "agent_error": break
            // idle_prompt repeats the Stop from a minute before; task_complete and anything
            // new are no reason to wait.
            default: exit(0)
            }
        }

        Paths.secure()
        let dir = Paths.base.appendingPathComponent("events")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(sid + ".json")
        let prev = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(HookEvent.self, from: $0) }

        // PostToolUse only matters to end a "waiting for permission" state.
        if event == "PostToolUse", prev?.needsPermission != true { exit(0) }

        // Looked up on every call: a resumed session can live in another tab under a new pid.
        let found = origin(of: getppid(), agent: agent)
        let tty = found.tty ?? prev?.tty, pid = found.pid ?? prev?.pid
        // Sessions without a terminal (desktop apps, headless runs) cannot be answered from Vassy.
        if agent != .claude, tty == nil { exit(0) }

        let now = (Date().timeIntervalSince1970 * 1000).rounded()
        var out = HookEvent(sessionId: sid, cwd: e["cwd"] as? String ?? prev?.cwd,
                            transcriptPath: e["transcript_path"] as? String ?? prev?.transcriptPath,
                            event: event, at: now)
        // a reminder after Stop keeps the original waiting time
        out.waitingSince = out.isWaiting ? (prev?.waitingSince ?? now) : nil
        switch event {
        case "Notification" where agent == .grok:
            out.dialog = dialog
            out.notification = e["notificationType"] as? String == "elicitation_dialog" ? grokQuestion
                : dialog ? "Permission needed: " + String((e["message"] as? String ?? "approval").prefix(200))
                : (e["message"] as? String).map { String($0.prefix(300)) }
        case "Notification": out.notification = (e["message"] as? String).map { String($0.prefix(300)) }
        case "PermissionRequest": out.notification = permissionText(e)
        default: break
        }
        out.ended = event == "SessionEnd"
        out.tty = tty
        out.agent = agent.rawValue
        out.pid = pid
        if let data = try? JSONEncoder().encode(out) { try? data.write(to: file, options: .atomic) }
        exit(0)
    }

    private static func permissionText(_ e: [String: Any]) -> String {
        let input = e["tool_input"] as? [String: Any] ?? [:]
        let detail = ["description", "command", "file_path"].compactMap { input[$0] as? String }.first { !$0.isEmpty }
        let tool = e["tool_name"] as? String ?? "tool"
        return String(("Permission needed: " + tool + (detail.map { " · " + $0 } ?? "")).prefix(300))
    }

    /// The process name of each agent, as `ps -o comm=` shows it. Grok's installer links
    /// `grok` to a versioned file such as `grok-1.2.0-darwin-arm64`.
    static func binaryPattern(_ agent: Agent) -> String {
        switch agent {
        case .claude: return #"(^|/)claude$"#
        case .codex: return #"(^|/)codex[^/]*$"#
        case .grok: return #"(^|/)(grok|grok-[0-9][^/]*|xai-grok-pager)$"#
        }
    }

    /// Walks up from the hook's parent: the first ancestor that owns a terminal gives the
    /// tty, the first one that looks like the agent binary gives the pid to watch.
    private static func origin(of start: Int32, agent: Agent) -> (tty: String?, pid: Int32?) {
        let binary = binaryPattern(agent)
        var tty: String?, agentPid: Int32?, pid = start
        for _ in 0..<6 where pid > 1 {
            guard let line = ps(pid) else { break }
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 3, let parent = Int32(parts[1]) else { break }
            if tty == nil, parts[0].range(of: #"^ttys\d+$"#, options: .regularExpression) != nil { tty = "/dev/" + parts[0] }
            if agentPid == nil, parts[2].range(of: binary, options: .regularExpression) != nil { agentPid = pid }
            if tty != nil, agentPid != nil { break }
            pid = parent
        }
        return (tty, agentPid)
    }

    private static func ps(_ pid: Int32) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-o", "tty=,ppid=,comm=", "-p", String(pid)]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}
