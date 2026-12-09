import Foundation

/// A question Claude Code asks with its AskUserQuestion tool. The hook holds it until the
/// user answers it in Vassy, and hands the answer to Claude Code instead of its picker.
struct PendingQuestion: Codable, Equatable {
    struct Option: Codable, Hashable { var label: String; var description: String? }
    struct Item: Codable, Hashable {
        var question: String
        var header: String?
        var options: [Option]
        var multiSelect: Bool?
    }
    var sessionId: String
    var toolUseId: String
    var questions: [Item]
    var at: Double     // ms since 1970
    var pid: Int32     // the hook that waits for the answer
}

/// Written by the app next to the question. Without answers, the question goes back to the terminal.
struct QuestionAnswer: Codable {
    var toolUseId: String
    var answers: [String: String]?
}

/// `Vassy --ask claude`: a PreToolUse hook for AskUserQuestion. Unlike the lifecycle hook it
/// waits, at most `wait` seconds. Whenever nothing usable comes back (the app is not running,
/// the user picks "Answer in terminal", time runs out, anything fails) it prints nothing,
/// and Claude Code shows its own picker as usual.
enum Ask {
    static var dir: URL { Paths.base.appendingPathComponent("questions") }
    /// Touched by the app every few seconds, so the hook knows someone can answer.
    static var heartbeat: URL { dir.appendingPathComponent("app-alive") }
    static func questionFile(_ sid: String) -> URL { dir.appendingPathComponent(sid + ".json") }
    static func answerFile(_ sid: String) -> URL { dir.appendingPathComponent(sid + ".answer.json") }
    /// The hook's timeout in settings.json is 600 s; the hook gives up a little earlier itself.
    static let timeout = 600
    static let wait: TimeInterval = 570

    static var appAlive: Bool {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: heartbeat.path))?[.modificationDate] as? Date
        else { return false }
        return Date().timeIntervalSince(date) < 10
    }

    static func run() -> Never {
        // Grok runs this hook too (it reads ~/.claude/settings.json), but cannot take answers this way.
        if ProcessInfo.processInfo.environment["VASSY_SUMMARIZER"] != nil || GrokPaths.isHookOfGrok { exit(0) }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard input.count < 1_000_000,
              let e = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              e["hook_event_name"] as? String == "PreToolUse", e["tool_name"] as? String == "AskUserQuestion",
              let sid = e["session_id"] as? String, HookEvent.validId(sid),
              let toolUseId = e["tool_use_id"] as? String, !toolUseId.isEmpty, toolUseId.count < 200,
              let toolInput = e["tool_input"] as? [String: Any],
              let items = parse(toolInput), appAlive
        else { exit(0) }

        let fm = FileManager.default
        Paths.secure()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let qFile = questionFile(sid), aFile = answerFile(sid)
        try? fm.removeItem(at: aFile)
        let q = PendingQuestion(sessionId: sid, toolUseId: toolUseId, questions: items,
                                at: (Date().timeIntervalSince1970 * 1000).rounded(), pid: getpid())
        guard let data = try? JSONEncoder().encode(q), (try? data.write(to: qFile, options: .atomic)) != nil else { exit(0) }

        func finish(_ out: Data?) -> Never {
            try? fm.removeItem(at: qFile)
            try? fm.removeItem(at: aFile)
            if let out { FileHandle.standardOutput.write(out) }
            exit(0)
        }
        // If Claude Code stops the hook (Esc, or the session ends), the app finds the
        // question's pid gone and removes the file itself.
        let start = Date()
        var lastAliveCheck = Date.distantPast
        while Date().timeIntervalSince(start) < wait {
            if let d = try? Data(contentsOf: aFile), let a = try? JSONDecoder().decode(QuestionAnswer.self, from: d),
               a.toolUseId == toolUseId {
                finish(a.answers.flatMap { output(toolInput: toolInput, answers: $0) })
            }
            if Date().timeIntervalSince(lastAliveCheck) > 3 {
                if !appAlive { finish(nil) }
                lastAliveCheck = Date()
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        finish(nil)
    }

    /// The questions as Claude Code sent them, or nil if they do not look like AskUserQuestion's.
    static func parse(_ toolInput: [String: Any]) -> [PendingQuestion.Item]? {
        guard let list = toolInput["questions"] as? [[String: Any]], (1...8).contains(list.count) else { return nil }
        var items: [PendingQuestion.Item] = []
        for q in list {
            guard let text = q["question"] as? String, !text.isEmpty,
                  let opts = q["options"] as? [[String: Any]], opts.count <= 12 else { return nil }
            let options = opts.compactMap { o -> PendingQuestion.Option? in
                guard let label = o["label"] as? String, !label.isEmpty else { return nil }
                return PendingQuestion.Option(label: String(label.prefix(300)),
                                              description: (o["description"] as? String).map { String($0.prefix(600)) })
            }
            items.append(PendingQuestion.Item(question: String(text.prefix(1000)), header: (q["header"] as? String).map { String($0.prefix(60)) },
                                              options: options, multiSelect: q["multiSelect"] as? Bool))
        }
        return items
    }

    /// The hook's reply: Claude Code runs the tool with the answers filled in and skips its picker.
    /// Everything else in the tool input is passed back unchanged.
    static func output(toolInput: [String: Any], answers: [String: String]) -> Data? {
        let clean = answers.mapValues(cleanAnswer).filter { !$0.value.isEmpty }
        guard !clean.isEmpty else { return nil }
        var updated = toolInput
        updated["answers"] = clean
        let out: [String: Any] = ["hookSpecificOutput": [
            "hookEventName": "PreToolUse",
            "permissionDecision": "allow",
            "permissionDecisionReason": "Answered in Vassy",
            "updatedInput": updated,
        ]]
        return try? JSONSerialization.data(withJSONObject: out)
    }

    /// One line of plain text, at most 2000 characters.
    static func cleanAnswer(_ s: String) -> String {
        let flat = String(String.UnicodeScalarView(s.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F ? " " : $0 }))
        return String(flat.trimmingCharacters(in: .whitespaces).prefix(2000))
    }

    /// The text Claude Code expects for one question: the picked labels, comma separated,
    /// followed by the user's own words if there are any.
    static func answerText(picked: [String], other: String) -> String {
        let own = cleanAnswer(other)
        return (picked + (own.isEmpty ? [] : [own])).joined(separator: ", ")
    }
}
