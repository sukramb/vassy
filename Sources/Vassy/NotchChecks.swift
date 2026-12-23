#if DEBUG
import Foundation
import SwiftUI

/// Self-tests of the notch view and the GitHub star suggestion, run by `Vassy --selftest`.
enum NotchChecks {
    static var all: [(String, Bool)] { strip + peek + guards + mark + star + MainActor.assumeIsolated { layout } }

    /// Measures the real SwiftUI layout: a reply is never cut, and the strip holds the longest one.
    @MainActor private static var layout: [(String, Bool)] {
        func height(_ v: some View, width: CGFloat) -> CGFloat {
            let host = NSHostingView(rootView: v.frame(width: width))
            return host.fittingSize.height
        }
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
            ("the strip holds the longest reply in wide characters too", {
                let wide = SessionAction(label: "続行", text: String(repeating: "続", count: NotchLogic.maxReply))
                return height(column(wide), width: NotchLayout.stripColumn) <= NotchLayout.stripBody
            }()),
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
            ("two actions, the first primary, then Later", NotchLogic.buttons(for: item("a", actions: [ship, wait, deploy]))
                == [.send(ship, primary: true), .send(wait, primary: false), .later]),
            ("a permission dialog only opens the terminal", NotchLogic.buttons(for: item("a", actions: [ship], event: "PermissionRequest"))
                == [.openTerminal]),
            ("a held question is answered in the panel", NotchLogic.buttons(for: item("a", actions: [ship], held: true)) == [.openVassy]),
            ("no ready-made answers while a newer turn is being summarized", {
                var i = item("a", actions: [ship, wait]); i.summarizing = true
                return NotchLogic.buttons(for: i) == [.openVassy, .later]
            }()),
            ("answers from a summary of an earlier turn are not offered", {
                var i = item("a", actions: [ship]); i.event.at += 1   // e.g. its summary failed
                return !i.hasCurrentSummary && NotchLogic.buttons(for: i) == [.openVassy, .later]
            }()),
            ("a reply too long to show whole is answered in the panel", {
                let long = SessionAction(label: "Go", text: String(repeating: "word ", count: 20))
                return NotchLogic.buttons(for: item("a", actions: [long, ship])) == [.send(ship, primary: true), .later]
                    && NotchLogic.buttons(for: item("a", actions: [long])) == [.openVassy, .later]
            }()),
            ("the strip offers one answer; the focus view offers both", {
                let i = item("a", actions: [ship, wait])
                return NotchLogic.stripButtons(for: i) == [.send(ship, primary: true), .later]
                    && NotchLogic.buttons(for: i).count == 3
            }()),
            ("the notch is on unless the user switched it off", NotchLogic.isEnabled(stored: nil)
                && NotchLogic.isEnabled(stored: true) && !NotchLogic.isEnabled(stored: false)),
            ("no summary or no actions: open Vassy", NotchLogic.buttons(for: item("a", summary: false)) == [.openVassy]
                && NotchLogic.buttons(for: item("a")) == [.openVassy, .later]),
            ("tabs: waiting first, then working, at most five", {
                var run = item("r"); run.phase = .running
                let tabs = NotchLogic.tabs(queue: (1...5).map { item("w\($0)") }, running: [run])
                return tabs.count == 5 && tabs.first?.id == "w1"
                    && NotchLogic.tabs(queue: [item("w")], running: [run]).map(\.id) == ["w", "r"]
            }()),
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
            ("More expands the notch; only the open notch hands over to the Vassy window",
             NotchLogic.openVassy(open: false) == .expand && NotchLogic.openVassy(open: true) == .panel),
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
