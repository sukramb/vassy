#if DEBUG
import Foundation
import SwiftUI

/// Self-tests of the notch view and the GitHub star suggestion, run by `Vassy --selftest`.
enum NotchChecks {
    static var all: [(String, Bool)] { home + hover + strip + peek + projects + own + guards + mark + star + MainActor.assumeIsolated { layout } }

    /// Measures the real SwiftUI layout: a reply is never cut, and the strip holds the longest one.
    @MainActor private static var layout: [(String, Bool)] {
        func height(_ v: some View, width: CGFloat) -> CGFloat {
            let host = NSHostingView(rootView: v.frame(width: width))
            return host.fittingSize.height
        }
        func width(_ v: some View) -> CGFloat { NSHostingView(rootView: v).fittingSize.width }
        // Worst case: the longest reply the notch offers, in short words that wrap late.
        let longest = SessionAction(label: "Approve and continue", text: String(String(repeating: "go on, ", count: 10).prefix(NotchLogic.maxReply)))
        let short = SessionAction(label: "Approve and continue", text: "Yes.")
        let reply = { (a: SessionAction) in NotchReply(action: a, primary: true, confirming: false) {} }
        let column = { (a: SessionAction) in
            VStack(spacing: 6) {
                reply(a)
                Button("Later") {}.buttonStyle(NotchButtonStyle(primary: false))
            }.padding(.top, 8)
        }
        return [
            ("a long reply wraps on its button instead of being cut",
             height(reply(longest), width: NotchLayout.stripColumn) > height(reply(short), width: NotchLayout.stripColumn) + 6),
            ("the strip holds the longest reply the notch offers",
             height(column(longest), width: NotchLayout.stripColumn) <= NotchLayout.stripBody),
            ("the closed notch has room for its counts",
             width(NotchCount(count: 99, word: "running")) + 2 * NotchLayout.earPadding <= NotchLayout.runningEar
                && NotchLayout.markWidth + NotchLayout.earSpacing + width(NotchCount(count: 99, word: "waiting")) + NotchLayout.earPadding + 4 <= NotchLayout.waitingEar),
            ("the closed notch always shows the mark, so it can be found", NotchLayout.markWidth + 2 * NotchLayout.earPadding <= NotchLayout.idleEar),
            ("a row of the overview fits its height", {
                let i = item("a", state: String(repeating: "A long state that must stay on one line. ", count: 6))
                return height(NotchRow(item: i) {}, width: 444) <= NotchLayout.row
            }()),
            ("the strip holds the longest reply in wide characters too", {
                let wide = SessionAction(label: "続行", text: String(repeating: "続", count: NotchLogic.maxReply))
                return height(column(wide), width: NotchLayout.stripColumn) <= NotchLayout.stripBody
            }()),
        ]
    }

    /// Menu bar icon or notch, never both and never neither.
    private static var home: [(String, Bool)] {
        [
            ("Vassy is in the notch or in the menu bar, never in both",
             NotchLogic.home(wantsNotch: true, hasNotch: true) == .notch && NotchLogic.home(wantsNotch: false, hasNotch: true) == .menuBar),
            ("without a notch the menu bar icon comes back",
             NotchLogic.home(wantsNotch: true, hasNotch: false) == .menuBar && NotchLogic.home(wantsNotch: false, hasNotch: false) == .menuBar),
            ("the closed notch says how many wait and how many run",
             NotchLogic.count(1, "waiting") == "1 waiting" && NotchLogic.count(12, "running") == "12 running"),
            ("it names no zeros", NotchLogic.count(0, "waiting") == nil && NotchLogic.count(0, "running") == nil),
        ]
    }

    /// Hovering: who needs an answer gets the whole view, else everyone at work is listed.
    private static var hover: [(String, Bool)] {
        let run = { (id: String) in var i = item(id, state: "Tests pass"); i.phase = .running; return i }
        let fresh = { (id: String) in var i = item(id); i.summarizing = true; return i }
        return [
            ("hovering lists the sessions at work", NotchLogic.hoverView(queue: [], running: [run("r")]) == .overview),
            ("a session with a question takes the whole view", NotchLogic.hoverView(queue: [item("w")], running: [run("a"), run("b"), run("c")]) == .session),
            ("so does a permission dialog, before any summary", {
                var i = item("p", event: "PermissionRequest", summary: false); i.summarizing = true
                return NotchLogic.hoverView(queue: [i], running: [run("r")]) == .session
            }()),
            ("a held question too, while it is summarized", {
                var i = item("q", held: true); i.summarizing = true
                return NotchLogic.hoverView(queue: [i], running: []) == .session
            }()),
            ("a session that just stopped does not, until it is known what it needs",
             NotchLogic.hoverView(queue: [fresh("f")], running: [run("r")]) == .overview
                && NotchLogic.rows(queue: [fresh("f")], running: [run("r")]).map(\.id) == ["f", "r"]),
            ("nothing at work and nothing waiting", NotchLogic.hoverView(queue: [], running: []) == .idle),
            ("three rows, the rest is counted", {
                let four = ["a", "b", "c", "d"].map(run), three = Array(four.prefix(3))
                return NotchLogic.rows(queue: [], running: four).map(\.id) == ["a", "b", "c"] && NotchLogic.more(queue: [], running: four) == 1
                    && NotchLogic.rows(queue: [], running: three).count == 3 && NotchLogic.more(queue: [], running: three) == 0
            }()),
            ("tabs are only for sessions that need an answer, not for those at work or being summarized",
             NotchLogic.tabs(queue: [fresh("f"), item("w"), item("p", event: "PermissionRequest", summary: false)]).map(\.id) == ["w", "p"]),
            ("the whole view says what is asked", NotchLogic.question(for: item("a", question: "Which one?")) == "Which one?"
                && NotchLogic.question(for: item("a", held: true)) == "Pick one"),
            ("no question from an earlier turn, none for a working session, none if there is none", {
                var old = item("a"); old.event.at += 1
                return NotchLogic.question(for: old) == nil && NotchLogic.question(for: run("r")) == nil
                    && NotchLogic.question(for: item("a", question: "")) == nil
            }()),
            ("a row says what is known, and that it is from the last turn", NotchLogic.line(for: run("r")) == "Working · last: Tests pass"
                && NotchLogic.line(for: { var i = item("r", summary: false); i.phase = .running; return i }()) == "Working …"
                && NotchLogic.line(for: fresh("f")) == "Summarizing …"),
        ]
    }

    static func item(_ id: String, actions: [SessionAction] = [], rec: String = "", question: String = "Ship it?", state: String = "",
                     context: String = "", event: String = "Stop", summary: Bool = true, held: Bool = false) -> SessionItem {
        let at = Date().timeIntervalSince1970 * 1000
        let s = Summary(project: "Shop", title: "Title \(id)", context: context, state: state, kind: "decision", question: question,
                        recommendation: rec, actions: actions, basedOn: at, blocks: true)
        let q = held ? PendingQuestion(sessionId: id, toolUseId: "t", questions: [.init(question: "Pick one", options: [.init(label: "A")])],
                                       at: at, pid: 1) : nil
        return SessionItem(id: id, event: HookEvent(sessionId: id, cwd: "/a", event: event, at: at, waitingSince: at),
                           summary: summary ? s : nil, phase: .waiting, summarizing: false, summaryFailed: false, sortKey: at, question: q)
    }

    static let ship = SessionAction(label: "Ship", text: "Ship it.")
    static let wait = SessionAction(label: "Wait", text: "Wait a week.")
    static let deploy = SessionAction(label: "Deploy", text: "Deploy to production.", prod: true)

    private static var strip: [(String, Bool)] {
        [
            ("the strip shows the first in the queue, and pages", {
                let q = [item("a"), item("b"), item("c")]
                return NotchLogic.shown(queue: q, page: 0)?.id == "a" && NotchLogic.shown(queue: q, page: 4)?.id == "b"
                    && NotchLogic.shown(queue: [], page: 0) == nil
            }()),
            ("the strip says the recommendation, else the question, else the title",
             NotchLogic.text(for: item("a", rec: "Merge it")) == "Merge it"
                && NotchLogic.text(for: item("a", question: "Which one?")) == "Which one?"
                && NotchLogic.text(for: item("a", question: "")) == "Title a"),
            ("the state is the summary's state, else its context", NotchLogic.state(for: item("a", state: "Tests pass")) == "Tests pass"
                && NotchLogic.state(for: item("a", context: "Shop checkout")) == "Shop checkout"
                && NotchLogic.state(for: item("a", summary: false)) == nil),
            ("the open notch offers every answer, the first recommended, then Later, Open tab, Hide",
             NotchLogic.buttons(for: item("a", actions: [ship, wait, deploy]))
                == [.send(ship, primary: true), .send(wait, primary: false), .send(deploy, primary: false), .later, .openTerminal, .hide]),
            ("a permission dialog offers no answer, only Later, Open tab, Hide",
             NotchLogic.buttons(for: item("a", actions: [ship], event: "PermissionRequest")) == [.later, .openTerminal, .hide]),
            ("a held question is answered in the notch, with its options", {
                let i = item("a", actions: [ship], held: true)
                return NotchLogic.buttons(for: i) == [.choose(.init(label: "A")), .later, .answerInTerminal]
            }()),
            ("a held question with several parts opens the Vassy window", {
                var i = item("a", held: true)
                i.question?.questions.append(.init(question: "And?", options: [.init(label: "B")]))
                return NotchLogic.buttons(for: i) == [.openWindow, .later, .answerInTerminal]
            }()),
            ("no ready-made answers while a newer turn is being summarized", {
                var i = item("a", actions: [ship, wait]); i.summarizing = true
                return NotchLogic.buttons(for: i) == [.later, .openTerminal, .hide]
            }()),
            ("answers from a summary of an earlier turn are not offered; Retry is", {
                var i = item("a", actions: [ship]); i.event.at += 1   // e.g. its summary failed
                return !i.hasCurrentSummary && NotchLogic.buttons(for: i) == [.retry, .later, .openTerminal, .hide]
            }()),
            ("a failed summary offers Retry, a pending one waits", {
                var failed = item("a", summary: false); failed.summaryFailed = true
                return NotchLogic.buttons(for: failed) == [.retry, .later, .openTerminal, .hide]
                    && NotchLogic.buttons(for: item("a", summary: false)) == [.later, .openTerminal, .hide]
            }()),
            ("the strip offers the recommended answer if it fits, then Later and More", {
                let long = SessionAction(label: "Go", text: String(repeating: "word ", count: 20))
                return NotchLogic.stripButtons(for: item("a", actions: [ship, wait])) == [.send(ship, primary: true), .later, .more]
                    && NotchLogic.stripButtons(for: item("a", actions: [long, ship])) == [.more, .later]
                    && NotchLogic.stripButtons(for: item("a", actions: [ship], event: "PermissionRequest")) == [.openTerminal, .later]
            }()),
            ("the open notch shows long answers whole instead of sending to the window", {
                let long = SessionAction(label: "Go", text: String(repeating: "word ", count: 20))
                return NotchLogic.buttons(for: item("a", actions: [long])).first == .send(long, primary: true)
            }()),
            ("the open notch never sends you elsewhere to answer", [item("a", actions: [ship]), item("a"), item("a", summary: false),
                item("a", held: true), item("a", event: "PermissionRequest")].allSatisfy { !NotchLogic.buttons(for: $0).contains(.more) }),
            ("the open notch says why it offers no answers, as the panel does", {
                var busy = item("a", actions: [ship]); busy.summarizing = true
                var old = item("a", actions: [ship]); old.event.at += 1
                return NotchLogic.status(for: item("a", event: "PermissionRequest"))?.contains("permission") == true
                    && NotchLogic.status(for: busy) == "Summarizing the new reply …"
                    && NotchLogic.status(for: old)?.contains("earlier reply") == true
                    && NotchLogic.status(for: item("a", actions: [ship])) == nil
            }()),
            ("the notch is on unless the user switched it off", NotchLogic.isEnabled(stored: nil)
                && NotchLogic.isEnabled(stored: true) && !NotchLogic.isEnabled(stored: false)),
            ("tabs keep the order of the queue, at most five",
             NotchLogic.tabs(queue: (1...6).map { item("w\($0)") }).map(\.id) == ["w1", "w2", "w3", "w4", "w5"]),
        ]
    }

    /// The strip opens for a new wait only, and folds back into the notch after a while or "Later".
    private static var peek: [(String, Bool)] {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func later(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        func turn(_ id: String, at: Double) -> SessionItem {
            var i = item(id); i.event = HookEvent(sessionId: id, cwd: "/a", event: "Stop", at: at, waitingSince: at); return i
        }
        let a = turn("a", at: 1), b = turn("b", at: 2)
        return [
            ("a new wait opens the strip", {
                var p = NotchPeek(); p.update(queue: [a], now: t0, holding: false)
                return p.strip(queue: [a]).map { $0.id } == ["a"]
            }()),
            ("the strip folds back after a few seconds, and stays folded", {
                var p = NotchPeek(); p.update(queue: [a], now: t0, holding: false)
                p.update(queue: [a], now: later(NotchPeek.linger), holding: false)
                p.update(queue: [a], now: later(60), holding: false)
                return p.strip(queue: [a]).isEmpty
            }()),
            ("the strip stays open while the mouse is on it", {
                var p = NotchPeek(); p.update(queue: [a], now: t0, holding: false)
                p.update(queue: [a], now: later(NotchPeek.linger - 1), holding: true)
                p.update(queue: [a], now: later(NotchPeek.linger + 2), holding: false)
                return p.strip(queue: [a]).map { $0.id } == ["a"]
            }()),
            ("Later folds that wait away and shows the next new one", {
                var p = NotchPeek(); p.update(queue: [a, b], now: t0, holding: false)
                p.dismiss(a)
                p.update(queue: [a, b], now: later(1), holding: false)
                return p.strip(queue: [a, b]).map { $0.id } == ["b"]
            }()),
            ("a new turn of a folded session opens the strip again", {
                var p = NotchPeek(); p.dismiss(a)
                let next = turn("a", at: 5)
                p.update(queue: [next], now: t0, holding: false)
                return p.strip(queue: [next]).map { $0.id } == ["a"]
            }()),
            ("sessions already waiting at launch do not pop up",
             NotchPeek(seen: [a, b]).strip(queue: [a, b]).isEmpty),
            ("switching to the notch closes the classic window and shows where Vassy went",
             NotchLogic.switchEffect(toNotch: true) == .init(closesWindow: true, opensWindow: false, greets: true)),
            ("switching to classic opens the classic window",
             NotchLogic.switchEffect(toNotch: false) == .init(closesWindow: false, opensWindow: true, greets: false)),
        ]
    }

    /// A session is filed under the project it works on, not only the folder it started in.
    private static var projects: [(String, Bool)] {
        let rules = [ProjectRule(name: "Heartly", match: ["heartly"]), ProjectRule(name: "TAVA", match: ["tavaa"])]
        let cwd = "/Volumes/Dev/heartly-cloud"
        func name(_ s: String?) -> String { Projects.resolve(summary: s, cwd: cwd, rules: rules).name }
        return [
            ("the project the transcript names beats the folder's", name("TAVA") == "TAVA"),
            ("a project missing from the list is named as the transcript says", name("Vassy") == "Vassy"),
            ("without a name from the transcript the folder decides", name(nil) == "Heartly" && name("Other") == "Heartly" && name(" ") == "Heartly"),
            ("listed names keep their own spelling", name("tava") == "TAVA"),
            ("nothing known: Other", Projects.resolve(summary: nil, cwd: "/tmp/x", rules: rules).name == Projects.other),
            ("the summarizer may name a project missing from the list",
             Projects.promptField(rules: rules).contains("another") && Projects.promptIntro(rules: rules).contains("another repository")),
        ]
    }

    /// Typing an own answer in the open notch, where the classic card has its field.
    private static var own: [(String, Bool)] {
        var multi = item("a", held: true)
        multi.question?.questions.append(.init(question: "And?", options: [.init(label: "B")]))
        return [
            ("an own answer is typed into the session", NotchLogic.ownAnswer(for: item("a", actions: [ship])) == .reply),
            ("a held question takes an own answer as its Other choice", NotchLogic.ownAnswer(for: item("a", held: true)) == .question),
            ("no typing into a permission dialog or a question with several parts",
             NotchLogic.ownAnswer(for: item("a", event: "PermissionRequest")) == .none && NotchLogic.ownAnswer(for: multi) == .none),
        ]
    }

    private static var guards: [(String, Bool)] {
        let now = Date()
        let a = item("a", actions: [ship, wait, deploy])
        return [
            ("a click waits three seconds before it sends", {
                var g = NotchSend()
                let started = g.tap(ship, on: a, now: now)
                return started && g.due(now: now.addingTimeInterval(2.9)) == nil
                    && g.due(now: now.addingTimeInterval(3))?.text == "Ship it." && g.pending == nil
            }()),
            ("undo cancels the send", {
                var g = NotchSend()
                _ = g.tap(ship, on: a, now: now)
                g.undo()
                return g.pending == nil && g.due(now: now.addingTimeInterval(10)) == nil
            }()),
            ("a production action needs a second click", {
                var g = NotchSend()
                let first = g.tap(deploy, on: a, now: now)
                let wasConfirming = g.isConfirming(deploy, on: a) && g.pending == nil
                let second = g.tap(deploy, on: a, now: now)
                return !first && wasConfirming && second && g.pending?.text == deploy.text && !g.isConfirming(deploy, on: a)
            }()),
            ("another click ends the confirmation", {
                var g = NotchSend()
                _ = g.tap(deploy, on: a, now: now)
                _ = g.tap(ship, on: a, now: now)
                return !g.isConfirming(deploy, on: a) && g.pending?.text == ship.text
            }()),
            ("a production confirmation belongs to its turn", {
                var g = NotchSend()
                _ = g.tap(deploy, on: a, now: now)
                var next = a; next.event.at += 1
                return !g.isConfirming(deploy, on: next) && !g.tap(deploy, on: next, now: now) && g.pending == nil
            }()),
            ("a ready-made answer cannot break lines or hide text with Unicode controls", {
                // Line and paragraph separators, a C1 next-line, a right-to-left override and a zero-width space.
                let raw = SessionAction(label: "Go\u{2028}on", text: "Yes.\u{2028}\u{2029}Then delete\u{0085}it \u{202E}fdp.exe\u{200B}")
                guard let a = Summarizer.safeAction(raw) else { return false }
                let hidden: Set<UInt32> = [0x2028, 0x2029, 0x85, 0x202E, 0x200B]
                let clean = { (t: String) in !t.unicodeScalars.contains { hidden.contains($0.value) } }
                return clean(a.text) && clean(a.label) && a.text.contains("Then delete it") && a.label == "Go on"
            }()),
            ("a delayed send only goes to the turn it was meant for", {
                var g = NotchSend()
                _ = g.tap(ship, on: a, now: now)
                guard let p = g.due(now: now.addingTimeInterval(3)) else { return false }
                var newer = a; newer.event.at += 1
                var busy = a; busy.summarizing = true
                let other = item("a", actions: [wait])
                var failed = a; failed.summary?.basedOn = a.event.at - 1
                return NotchLogic.deliverable(p, to: a) && !NotchLogic.deliverable(p, to: newer) && !NotchLogic.deliverable(p, to: failed)
                    && !NotchLogic.deliverable(p, to: busy) && !NotchLogic.deliverable(p, to: nil)
                    && !NotchLogic.deliverable(p, to: other)
            }()),
        ]
    }

    private static var mark: [(String, Bool)] {
        let dots = (0..<PixelMark.rows).map { r in (0..<PixelMark.cols).filter { PixelMark.bar(col: $0, row: r) != nil }.count }
        return [
            ("the pixel mark's bars are 9, 5 and 3 dots", dots.filter { $0 > 0 } == [9, 5, 3]),
            ("the pixel mark's bars are centred", (0..<PixelMark.rows).allSatisfy { r in
                let cols = (0..<PixelMark.cols).filter { PixelMark.bar(col: $0, row: r) != nil }
                return cols.isEmpty || cols.first! == PixelMark.cols - 1 - cols.last!
            }),
            ("the bottom bar is the answer", PixelMark.bar(col: 5, row: 5) == 2 && PixelMark.bar(col: 5, row: 1) == 0),
        ]
    }

    private static var star: [(String, Bool)] {
        let now = Date()
        let day = 86_400.0
        func state(_ answered: Int, _ change: (inout SupportState) -> Void = { _ in }) -> SupportState {
            var s = SupportState(answered: answered, nudgeClosed: true)
            change(&s)
            return s
        }
        return [
            ("the star is suggested after 30 answers", !Support.shouldSuggestStar(state(29), now: now, coffeeVisible: false)
                && Support.shouldSuggestStar(state(30), now: now, coffeeVisible: false)),
            ("never next to the coffee nudge", !Support.shouldSuggestStar(state(80), now: now, coffeeVisible: true)),
            ("never once starred or done", !Support.shouldSuggestStar(state(80) { $0.starred = true }, now: now, coffeeVisible: false)
                && !Support.shouldSuggestStar(state(80) { $0.starDone = true }, now: now, coffeeVisible: false)),
            ("not now hides it for 30 days, the second time for good", {
                var s = state(80)
                Support.notNow(&s, now: now)
                let hidden = !Support.shouldSuggestStar(s, now: now.addingTimeInterval(29 * day), coffeeVisible: false)
                let back = Support.shouldSuggestStar(s, now: now.addingTimeInterval(30 * day), coffeeVisible: false)
                Support.notNow(&s, now: now.addingTimeInterval(30 * day))
                let gone = !Support.shouldSuggestStar(s, now: now.addingTimeInterval(400 * day), coffeeVisible: false)
                return hidden && back && gone
            }()),
            ("gh's answer says whether Vassy is starred", {
                func r(_ status: Int32, _ err: String) -> CommandResult { CommandResult(status: status, out: Data(), err: err) }
                return GitHubStar.starred(from: r(0, "")) == true && GitHubStar.starred(from: r(1, "gh: Not Found (HTTP 404)")) == false
                    && GitHubStar.starred(from: r(4, "To get started with GitHub CLI, please run:  gh auth login")) == nil
                    && GitHubStar.starred(from: nil) == nil
            }()),
            ("an older support.json still loads", (try? JSONDecoder().decode(SupportState.self, from: Data(#"{"answered":3,"nudgeClosed":false}"#.utf8)))?.answered == 3),
            ("the starred check runs at most once a day", Support.needsStarCheck(state(80), now: now)
                && !Support.needsStarCheck(state(80) { $0.starCheckedAt = now.timeIntervalSince1970 - 3600 }, now: now)
                && Support.needsStarCheck(state(80) { $0.starCheckedAt = now.timeIntervalSince1970 - day }, now: now)
                && !Support.needsStarCheck(state(10), now: now)),
        ]
    }
}
#endif
