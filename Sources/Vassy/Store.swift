import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class Store: ObservableObject {
    @Published private(set) var items: [SessionItem] = []
    @Published var toast: String?
    @Published private(set) var handledToday = 0
    @Published var focusTick = 0   // bumped whenever the panel opens

    /// Order of the queue, kept across launches. Pinned cards stay first and cards moved back
    /// with "Later" stay at the back either way.
    @Published var urgentFirst: Bool = UserDefaults.standard.object(forKey: "urgentFirst") as? Bool ?? true {
        didSet { UserDefaults.standard.set(urgentFirst, forKey: "urgentFirst") }
    }

    var queue: [SessionItem] { Store.ordered(items.filter { $0.phase == .waiting }, urgentFirst: urgentFirst) }

    nonisolated static func ordered(_ waiting: [SessionItem], urgentFirst: Bool) -> [SessionItem] {
        guard urgentFirst else { return waiting.sorted { $0.sortKey < $1.sortKey } }
        return waiting.sorted { a, b in
            let ga = group(a), gb = group(b)
            if ga != gb { return ga < gb }
            if ga == 1 {
                let ua = a.urgency.score, ub = b.urgency.score
                if ua != ub { return ua > ub }
            }
            return a.sortKey < b.sortKey
        }
    }

    /// 0 pinned, 1 regular, 2 moved back with "Later".
    nonisolated private static func group(_ item: SessionItem) -> Int {
        if item.sortKey < 0 { return 0 }
        let since = item.question?.at ?? item.event.waitingSince ?? item.event.at
        return item.sortKey > since ? 2 : 1
    }
    var running: [SessionItem] { items.filter { $0.phase == .running }.sorted { $0.event.at > $1.event.at } }
    var done: [SessionItem] {
        Array(items.filter { $0.phase == .done }.sorted { $0.event.at > $1.event.at }.prefix(15))
    }

    /// Finished Claude Code sessions whose Terminal tab is still open and can be closed from here.
    var closable: [SessionItem] { items.filter(isClosable).sorted { $0.event.at > $1.event.at } }
    /// Never one that shows an approval dialog: the Return after /exit could accept it.
    func isClosable(_ item: SessionItem) -> Bool {
        item.phase == .done && item.event.agentKind == .claude && item.tty != nil && !item.event.needsPermission
    }
    @Published private(set) var closing: Set<String> = []

    private let fm = FileManager.default
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private var base: URL { Paths.base }
    private var eventsDir: URL { base.appendingPathComponent("events") }
    private var summariesDir: URL { base.appendingPathComponent("summaries") }
    private var marksFile: URL { base.appendingPathComponent("marks.json") }
    private var registryDir: URL { home.appendingPathComponent(".claude/sessions") }

    private var summaries: [String: Summary] = [:]
    private var marks: [String: UserMark] = [:]
    private var inFlight: Set<String> = []
    private var failedFor: [String: Double] = [:]
    private var notified: [String: Double] = [:]
    private var answered: Set<String> = []   // tool_use_ids answered here; the hook removes the file shortly after
    private var ttyCache: [Int32: String] = [:]
    private var contextCache: [String: (size: UInt64, tokens: Int?)] = [:]
    private var firstRun = true
    private var handledDay = Calendar.current.startOfDay(for: Date())
    private var timer: Timer?
    private var toastTask: Task<Void, Never>?

    init() {
        Paths.secure()
        try? fm.createDirectory(at: eventsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: summariesDir, withIntermediateDirectories: true)
        for url in (try? fm.contentsOfDirectory(at: summariesDir, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Summary.self, from: d) {
                summaries[url.deletingPathExtension().lastPathComponent] = s
            }
        }
        if let d = try? Data(contentsOf: marksFile), let m = try? JSONDecoder().decode([String: UserMark].self, from: d) {
            marks = m
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: - Polling

    func refresh() {
        let now = Date().timeIntervalSince1970 * 1000
        let questions = readQuestions()
        let registry = readRegistry()
        let registryAvailable = fm.fileExists(atPath: registryDir.path)
        seedFromRegistry(registry)
        var next: [SessionItem] = []

        for url in (try? fm.contentsOfDirectory(at: eventsDir, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            guard let d = try? Data(contentsOf: url), let ev = try? JSONDecoder().decode(HookEvent.self, from: d) else { continue }
            let sid = ev.sessionId
            // The id becomes part of file paths, so it must be well-formed and match its file.
            guard HookEvent.validId(sid), sid == url.deletingPathExtension().lastPathComponent else { continue }
            let reg = registry[sid]
            let recent = now - ev.at < 12 * 3_600_000
            let alive: Bool
            switch ev.agentKind {
            case .claude: alive = reg != nil || (!registryAvailable && recent)
            case .codex, .grok: alive = ev.pid.map { kill($0, 0) == 0 } ?? recent
            }
            if ev.ended == true || !alive {
                if now - ev.at > 3 * 86_400_000 { cleanup(sid) }
                continue
            }

            let ttyOf = { (pid: Int32) in self.ttyCache[pid] ?? Terminal.ttyOf(pid: pid).map { self.ttyCache[pid] = $0; return $0 } }
            let tty = reg.flatMap { ttyOf($0.pid) } ?? ev.tty ?? ev.pid.flatMap(ttyOf)
            let mark = marks[sid] ?? UserMark()
            let summary = summaries[sid]
            let question = questions[sid]
            let waitingEvent = ev.isWaiting
            let since = question?.at ?? ev.waitingSince ?? ev.at

            var phase: Phase
            if question != nil { phase = .waiting }
            else if let sent = mark.sentAt, sent > ev.at { phase = .running }
            else if !waitingEvent || reg?.status == "busy" { phase = .running }
            else if summary?.basedOn == ev.at && summary?.kind == "info" { phase = .done }
            else if let dis = mark.dismissedAt, dis > since { phase = .done }
            else { phase = .waiting }

            if phase != .running, waitingEvent, (summary?.basedOn ?? 0) < ev.at,
               !inFlight.contains(sid), failedFor[sid] != ev.at, now - ev.at > 1500, inFlight.count < 2 {
                startSummary(ev)
            }

            var sortKey = since
            if let s = mark.snoozedAt, s > since { sortKey = s }
            if let p = mark.pinnedAt, p > since, p > (mark.snoozedAt ?? 0) { sortKey = -p }
            let stale = (summary?.basedOn ?? 0) < ev.at
            next.append(SessionItem(id: sid, event: ev, registry: reg, summary: summary, tty: tty, phase: phase,
                                    summarizing: inFlight.contains(sid) || (phase == .waiting && stale && failedFor[sid] != ev.at),
                                    summaryFailed: stale && failedFor[sid] == ev.at && !inFlight.contains(sid),
                                    sortKey: sortKey,
                                    contextTokens: phase == .waiting ? contextTokens(ev) : nil,
                                    question: question))
        }

        if GrokBot.enabled { next += botItems(now: now) }

        // A question from a session the panel does not list would wait unseen: hand it back to the terminal.
        let listed = Set(next.map(\.id))
        for (sid, q) in questions where !listed.contains(sid) { release(q) }

        if Set(next.map(\.agentName)).count > 1 {
            for i in next.indices { next[i].showAgent = true }
        }
        notifyNewcomers(next)
        if Calendar.current.startOfDay(for: Date()) != handledDay {
            handledDay = Calendar.current.startOfDay(for: Date()); handledToday = 0
        }
        items = next
        firstRun = false
    }

    /// Waiting Grok Bot bots as cards. Their text comes from the app's own list, so no summary is
    /// made: the card shows the bot, its topic and why it waits, and answers go through the app.
    private func botItems(now: Double) -> [SessionItem] {
        GrokBot.waiting().compactMap { bot in
            let sid = GrokBot.sessionId(bot.id)
            let mark = marks[sid] ?? UserMark()
            if let dis = mark.dismissedAt, dis > bot.since { return nil }
            var sortKey = bot.since
            if let s = mark.snoozedAt, s > bot.since { sortKey = s }
            if let p = mark.pinnedAt, p > bot.since, p > (mark.snoozedAt ?? 0) { sortKey = -p }
            let summary = Summary(project: "Grok Bot", title: bot.name, context: bot.title, state: "", kind: "decision",
                                  question: bot.reason ?? "Waiting for you", recommendation: "", actions: [], basedOn: bot.since)
            let ev = HookEvent(sessionId: sid, cwd: nil, transcriptPath: nil, event: "Stop", at: bot.since,
                               waitingSince: bot.since, agent: "grokbot")
            return SessionItem(id: sid, event: ev, registry: nil, summary: summary, tty: nil, phase: .waiting,
                               summarizing: false, summaryFailed: false, sortKey: sortKey, contextTokens: nil,
                               question: nil, bot: bot)
        }
    }

    /// Questions whose hook is still waiting. Also tells the hooks that the app is running.
    private func readQuestions() -> [String: PendingQuestion] {
        try? fm.createDirectory(at: Ask.dir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: Ask.heartbeat.path) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: Ask.heartbeat.path)
        } else {
            fm.createFile(atPath: Ask.heartbeat.path, contents: nil)
        }
        var map: [String: PendingQuestion] = [:]
        for url in (try? fm.contentsOfDirectory(at: Ask.dir, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            let name = url.deletingPathExtension().lastPathComponent
            guard HookEvent.validId(name) else { continue }   // skips the .answer.json files
            guard let d = try? Data(contentsOf: url), let q = try? JSONDecoder().decode(PendingQuestion.self, from: d),
                  q.sessionId == name, !q.questions.isEmpty else { continue }
            // The hook is gone (Esc in the terminal, session ended): nothing waits for this any more.
            guard q.pid > 1, kill(q.pid, 0) == 0 else { try? fm.removeItem(at: url); continue }
            if answered.contains(q.toolUseId) { continue }
            map[name] = q
        }
        return map
    }

    private func readRegistry() -> [String: RegistryEntry] {
        var map: [String: RegistryEntry] = [:]
        for url in (try? fm.contentsOfDirectory(at: registryDir, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            guard let d = try? Data(contentsOf: url), let r = try? JSONDecoder().decode(RegistryEntry.self, from: d),
                  let sid = r.sessionId, r.kind == nil || r.kind == "interactive", kill(r.pid, 0) == 0 else { continue }
            map[sid] = r
        }
        return map
    }

    /// Sessions that were already idle before the hook existed get an event file
    /// built from Claude Code's registry, so they show up without waiting for a new turn.
    private func seedFromRegistry(_ registry: [String: RegistryEntry]) {
        for (sid, r) in registry where HookEvent.validId(sid) && (r.status == "idle" || r.status == "busy") {
            let file = eventsDir.appendingPathComponent(sid + ".json")
            guard !fm.fileExists(atPath: file.path), let transcript = findTranscript(sid) else { continue }
            let at = r.statusUpdatedAt ?? Date().timeIntervalSince1970 * 1000
            let idle = r.status == "idle"
            let ev = HookEvent(sessionId: sid, cwd: r.cwd, transcriptPath: transcript, event: idle ? "Stop" : "UserPromptSubmit",
                               at: at, waitingSince: idle ? at : nil, notification: nil, ended: false,
                               tty: Terminal.ttyOf(pid: r.pid))
            if let d = try? JSONEncoder().encode(ev) { try? d.write(to: file, options: .atomic) }
        }
    }

    private func findTranscript(_ sid: String) -> String? {
        let projects = home.appendingPathComponent(".claude/projects")
        for dir in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
            let f = dir.appendingPathComponent(sid + ".jsonl")
            if fm.fileExists(atPath: f.path) { return f.path }
        }
        return nil
    }

    /// Read again only when the transcript has grown or shrunk, not on every poll.
    private func contextTokens(_ ev: HookEvent) -> Int? {
        guard ev.agentKind == .claude, ContextMeter.hintAt > 0, let path = ev.transcriptPath,
              let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? UInt64 else { return nil }
        if let c = contextCache[ev.sessionId], c.size == size { return c.tokens }
        let tokens = ContextMeter.tokens(path: path)
        contextCache[ev.sessionId] = (size, tokens)
        return tokens
    }

    private func cleanup(_ sid: String) {
        contextCache[sid] = nil
        try? fm.removeItem(at: eventsDir.appendingPathComponent(sid + ".json"))
        try? fm.removeItem(at: summariesDir.appendingPathComponent(sid + ".json"))
        summaries[sid] = nil
        if marks.removeValue(forKey: sid) != nil { saveMarks() }
    }

    private func startSummary(_ ev: HookEvent) {
        let sid = ev.sessionId
        inFlight.insert(sid)
        Task.detached(priority: .utility) { [weak self] in
            let s = Summarizer.run(event: ev)
            await self?.finishSummary(sid: sid, at: ev.at, summary: s)
        }
    }

    private func finishSummary(sid: String, at: Double, summary s: Summary?) {
        inFlight.remove(sid)
        if let s {
            summaries[sid] = s
            if let d = try? JSONEncoder().encode(s) {
                try? d.write(to: summariesDir.appendingPathComponent(sid + ".json"), options: .atomic)
            }
        } else {
            failedFor[sid] = at
        }
        refresh()
    }

    // MARK: - Notifications

    private func notifyNewcomers(_ list: [SessionItem]) {
        for item in list where item.phase == .waiting {
            if let q = item.question {
                guard notified[item.id] != q.at else { continue }
                notified[item.id] = q.at
                if firstRun { continue }
                let c = UNMutableNotificationContent()
                c.title = "\(item.project.name) · \(item.event.agentKind.name) asks"
                c.body = q.questions.map(\.question).joined(separator: "\n")
                c.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.id + "-q\(Int(q.at))", content: c, trigger: nil))
                continue
            }
            guard let s = item.summary, let based = s.basedOn, based == item.event.at, notified[item.id] != based else { continue }
            notified[item.id] = based
            if firstRun { continue }
            let c = UNMutableNotificationContent()
            c.title = "\(item.project.name) · \(s.title)"
            c.body = s.question + (s.recommendation.isEmpty ? "" : "\nRecommendation: \(s.recommendation)")
            c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.id + "-\(Int(based))", content: c, trigger: nil))
        }
    }

    // MARK: - Actions

    func send(_ text: String, to item: SessionItem) {
        if let bot = item.bot {
            // Grok Bot only fills the reply in; sending it stays with the user, in the app.
            guard let url = GrokBot.promptURL(bot.id, text: text), NSWorkspace.shared.open(url) else {
                show("Could not open Grok Bot"); return
            }
            show("Reply filled in for \(bot.name). Press Return in Grok Bot to send it.")
            return
        }
        guard !item.event.needsPermission else { show("Answer the open dialog in the terminal."); return }
        switch Terminal.send(text, tty: item.tty, agent: item.event.agentKind, pid: item.registry?.pid ?? item.event.pid) {
        case .success:
            update(item.id) { $0.sentAt = Date().timeIntervalSince1970 * 1000 }
            handledToday += 1
            Support.shared.recordSend()
            show("Sent to \(item.title)")
        case .failure(let err):
            show(err.message)
            log("send failed for \(item.id.prefix(8)) on \(item.tty ?? "no tty"): \(err.message)")
        }
        refresh()
    }

    /// Answers a multiple-choice question; `answers` maps each question's text to the answer.
    /// The waiting hook passes it to Claude Code, which goes on without showing its picker.
    func answer(_ item: SessionItem, _ answers: [String: String]) {
        guard let q = item.question else { return }
        guard write(QuestionAnswer(toolUseId: q.toolUseId, answers: answers), for: q) else {
            show("Could not answer; answer in the terminal instead.")
            return
        }
        handledToday += 1
        Support.shared.recordSend()
        show("Answered \(item.title)")
        refresh()
    }

    /// Hands the question back to Claude Code's own picker and opens the tab.
    func answerInTerminal(_ item: SessionItem) {
        if let q = item.question { release(q) }
        open(item)
        refresh()
    }

    private func release(_ q: PendingQuestion) {
        _ = write(QuestionAnswer(toolUseId: q.toolUseId, answers: nil), for: q)
    }

    private func write(_ a: QuestionAnswer, for q: PendingQuestion) -> Bool {
        guard HookEvent.validId(q.sessionId), let d = try? JSONEncoder().encode(a),
              (try? d.write(to: Ask.answerFile(q.sessionId), options: .atomic)) != nil else {
            log("answer failed for \(q.sessionId.prefix(8))")
            return false
        }
        answered.insert(q.toolUseId)
        return true
    }

    /// Types /compact into the session. The question on the card stays open, so the session
    /// is not marked as answered: it comes back to the queue once the compaction is through.
    func compact(_ item: SessionItem) {
        guard !item.event.needsPermission else { show("Answer the open dialog in the terminal."); return }
        switch Terminal.send("/compact", tty: item.tty, agent: item.event.agentKind, pid: item.registry?.pid ?? item.event.pid) {
        case .success: show("Compacting \(item.title)")
        case .failure(let err):
            show(err.message)
            log("compact failed for \(item.id.prefix(8)) on \(item.tty ?? "no tty"): \(err.message)")
        }
    }

    /// Starts the same agent in a new Terminal window in the session's folder. The old
    /// session is left as it is: its question stays on the card until it is answered or dismissed.
    func freshSession(_ item: SessionItem) {
        switch Terminal.startAgent(item.event.agentKind, in: item.registry?.cwd ?? item.event.cwd, nextTo: item.tty) {
        case .success: show("New \(item.event.agentKind.name) session opened")
        case .failure(let err):
            show(err.message)
            log("fresh session failed for \(item.id.prefix(8)): \(err.message)")
        }
    }

    /// Ends one finished session with /exit and closes its Terminal tab.
    func close(_ item: SessionItem) {
        guard closing.isEmpty else { return }
        Task {
            closing = [item.id]
            let problem = await closeSession(item)
            closing = []
            show(problem.map { "\(item.title): \($0)" } ?? "Closed \(item.title)")
            refresh()
        }
    }

    /// Closes every finished Claude Code session, one after the other.
    func closeAll() {
        let list = closable
        guard closing.isEmpty, !list.isEmpty else { return }
        Task {
            closing = Set(list.map(\.id))
            var closed = 0
            for item in list {
                if await closeSession(item) == nil { closed += 1 }
                closing.remove(item.id)
                refresh()
            }
            closing = []
            show(closed == list.count ? "Closed \(closed) finished session\(closed == 1 ? "" : "s")"
                                      : "Closed \(closed) of \(list.count). The rest stay open; see ~/.vassy/vassy.log")
            refresh()
        }
    }

    /// Nil when the session ended and its tab was closed, otherwise why not. Nothing is closed
    /// unless Claude really exited and only a shell is left in the tab. The conversation stays
    /// on disk; `claude --resume` brings it back.
    private func closeSession(_ item: SessionItem) async -> String? {
        guard isClosable(item) else { return "only finished Claude Code sessions can be closed" }
        let pid = item.registry?.pid ?? item.event.pid
        // Claude may still be on its way out from an earlier attempt; then only the window is left to close.
        if Terminal.agentInForeground(tty: item.tty, agent: .claude, pid: pid) {
            if case .failure(let err) = Terminal.send("/exit", tty: item.tty, agent: .claude, pid: pid) { return note(item, err.message) }
            // Long sessions can take a while to shut down.
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                if !Terminal.agentInForeground(tty: item.tty, agent: .claude, pid: pid) { break }
            }
        }
        let front = Terminal.foreground(tty: item.tty, agent: .claude, pid: pid)
        if front.isAgent { return note(item, "Claude is still shutting down; try again in a moment") }
        guard Terminal.shellOnly(tty: item.tty) else { return note(item, "the tab now runs \(front.others), so it stays open") }
        if case .failure(let err) = Terminal.closeTab(tty: item.tty) { return note(item, err.message) }
        return nil
    }

    private func note(_ item: SessionItem, _ problem: String) -> String {
        log("close failed for \(item.id.prefix(8)) on \(item.tty ?? "no tty"): \(problem)")
        return problem
    }

    /// A short local log of failures (never message contents), to make rare problems traceable.
    private func log(_ line: String) {
        let file = base.appendingPathComponent("vassy.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let old = (try? Data(contentsOf: file)).map { $0.suffix(100_000) } ?? Data()
        try? (old + Data("\(stamp) \(line)\n".utf8)).write(to: file, options: .atomic)
    }

    func open(_ item: SessionItem) {
        if let bot = item.bot {
            if let url = GrokBot.openURL(bot.id), NSWorkspace.shared.open(url) { return }
            show("Could not open Grok Bot"); return
        }
        if case .failure(let err) = Terminal.focus(tty: item.tty) { show(err.message) }
    }

    func snooze(_ item: SessionItem) {
        update(item.id) { $0.snoozedAt = Date().timeIntervalSince1970 * 1000 }
        show("Moved to the back of the queue")
        refresh()
    }

    func dismiss(_ item: SessionItem) {
        update(item.id) { $0.dismissedAt = Date().timeIntervalSince1970 * 1000 }
        handledToday += 1
        show("Hidden until the session asks again")
        refresh()
    }

    func pullForward(_ item: SessionItem) {
        update(item.id) { $0.pinnedAt = Date().timeIntervalSince1970 * 1000 }
        refresh()
    }

    func resummarize(_ item: SessionItem) {
        failedFor[item.id] = nil
        summaries[item.id]?.basedOn = 0
        refresh()
    }

    private func update(_ sid: String, _ f: (inout UserMark) -> Void) {
        var m = marks[sid] ?? UserMark()
        f(&m)
        marks[sid] = m
        saveMarks()
    }

    private func saveMarks() {
        if let d = try? JSONEncoder().encode(marks) { try? d.write(to: marksFile, options: .atomic) }
    }

    func show(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}
