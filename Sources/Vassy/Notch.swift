import AppKit
import Combine
import SwiftUI

/// The notch view: an opt-in black extension of the MacBook notch. When a session waits, the strip
/// below the notch shows its recommendation and buttons; hovering the notch opens one session at a
/// time in full. It acts through the Store with the panel's guards (see NotchLogic, NotchSend).
@MainActor
final class Notch: ObservableObject {
    @Published var enabled: Bool = NotchLogic.isEnabled(stored: UserDefaults.standard.object(forKey: "notch") as? Bool) {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "notch")
            rebuild()
            guard enabled != oldValue else { return }
            let effect = NotchLogic.switchEffect(toNotch: enabled)
            if effect.closesWindow { closePanel() }
            if effect.opensWindow { openPanel() }
            if effect.greets { say("Vassy is in the notch now") }
        }
    }
    @Published private(set) var available = Notch.screen() != nil
    @Published var hover = false
    @Published var page = 0
    @Published var focus = 0
    @Published var send = NotchSend()
    @Published var note: String?
    @Published private(set) var peek = NotchPeek()
    @Published private var confirmChoice: String?

    let store: Store
    var openPanel: () -> Void = {}
    var closePanel: () -> Void = {}
    /// For the shared settings menu in the open notch.
    var today: Today?
    private(set) var notchSize = CGSize(width: 180, height: 32)
    private var panel: NSPanel?
    private var screen: NSScreen?
    private var timer: Timer?
    private var leftAt: Date?
    /// Set when "More" opens the notch by a click: it stays open until the mouse has been inside.
    private var expandedAt: Date?
    private var bag = Set<AnyCancellable>()

    /// `live: false` for snapshots: no window, no observers.
    init(store: Store, live: Bool = true) {
        self.store = store
        guard live else { return }
        peek = NotchPeek(seen: store.queue)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }
            .store(in: &bag)
        // Redraw when sessions change; the view reads them from the store.
        store.$items.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }.store(in: &bag)
        rebuild()
    }

    /// The built-in display with a notch, if the lid is open.
    static func screen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil }
    }

    var queue: [SessionItem] { store.queue }
    var running: [SessionItem] { store.items.filter { $0.phase == .running } }
    var shown: SessionItem? { NotchLogic.shown(queue: peek.strip(queue: queue), page: page) }
    var stripCount: Int { peek.strip(queue: queue).count }
    var tabs: [SessionItem] { NotchLogic.tabs(queue: queue, running: running) }
    var focused: SessionItem? { tabs.isEmpty ? nil : tabs[focus % tabs.count] }
    var mark: PixelMarkView.Mode { !queue.isEmpty ? .waiting : !running.isEmpty ? .working : .idle }

    // MARK: Geometry

    static let shoulder: CGFloat = 7
    var shoulder: CGFloat { hover ? 14 : Self.shoulder }

    /// The black shape's size. Idle, it is the notch itself and so invisible.
    func size(open: Bool) -> CGSize {
        let w = notchSize.width, h = notchSize.height
        if open && !tabs.isEmpty { return CGSize(width: 500, height: h + 470) }
        if shown != nil { return CGSize(width: 720, height: h + NotchLayout.stripBody) }
        if note != nil { return CGSize(width: w + 2 * 170 + 2 * Self.shoulder, height: h) }
        if !running.isEmpty || !queue.isEmpty { return CGSize(width: w + 2 * 66 + 2 * Self.shoulder, height: h) }
        return CGSize(width: w + 2 * Self.shoulder, height: h)
    }

    var size: CGSize { size(open: hover) }

    // MARK: Window

    private func rebuild() {
        let s = Self.screen()
        available = s != nil
        guard enabled, let s, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { tearDown(); return }
        notchSize = CGSize(width: right.minX - left.maxX, height: s.safeAreaInsets.top)
        screen = s
        let frame = NSRect(x: s.frame.midX - 400, y: s.frame.maxY - 540, width: 800, height: 540)
        if let panel {
            panel.setFrame(frame, display: true)
        } else {
            let p = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.appearance = NSAppearance(named: .darkAqua)
            // Above the menu bar, on every space and next to full-screen apps.
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.becomesKeyOnlyIfNeeded = true
            p.contentView = NSHostingView(rootView: NotchView(notch: self))
            p.orderFrontRegardless()
            panel = p
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
    }

    private func tearDown() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        hover = false
        send.undo()
    }

    private func rect(_ s: CGSize) -> NSRect {
        guard let screen else { return .zero }
        return NSRect(x: screen.frame.midX - s.width / 2, y: screen.frame.maxY - s.height, width: s.width, height: s.height)
    }

    /// Follows the mouse: only the black shape takes clicks, and only the band beside the notch
    /// opens the focus view, so the strip's buttons can be reached without opening it.
    private func tick() {
        guard let panel else { return }
        let p = NSEvent.mouseLocation
        let closed = rect(size(open: false))
        let band = NSRect(x: closed.minX, y: closed.maxY - notchSize.height, width: closed.width, height: notchSize.height)
        // While the own-answer field has the keyboard, the notch stays open until it loses it.
        let inside = hover ? (panel.isKeyWindow || rect(size(open: true)).insetBy(dx: -10, dy: -10).contains(p)) : band.contains(p)
        if inside {
            leftAt = nil
            expandedAt = nil
            if !hover && !tabs.isEmpty {
                if let s = shown, let i = tabs.firstIndex(where: { $0.id == s.id }) { focus = i }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { hover = true }
            }
        } else if hover, expandedAt.map({ Date().timeIntervalSince($0) > 4 }) ?? true {
            if leftAt == nil { leftAt = Date() }
            if Date().timeIntervalSince(leftAt!) > 0.3 {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { hover = false }
                leftAt = nil
                expandedAt = nil
                releaseKeyboard()
            }
        }
        // The strip folds back after a few seconds unless the mouse is on it.
        var next = peek
        next.update(queue: queue, now: Date(), holding: hover || (shown != nil && rect(size).contains(p)))
        if next != peek { withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { peek = next; page = 0 } }
        panel.ignoresMouseEvents = !rect(size).contains(p)
        if let due = send.due(now: Date()) {
            let item = store.items.first(where: { $0.id == due.item })
            if let item, NotchLogic.deliverable(due, to: item) {
                store.send(due.text, to: item)
                say(store.toast ?? "Sent")
            } else {
                say("The session moved on; nothing was sent")
            }
        }
    }

    // MARK: Actions

    func perform(_ button: NotchButton, on item: SessionItem) {
        switch button {
        case .send(let action, _): _ = send.tap(action, on: item, now: Date())
        case .later: peek.dismiss(item); store.snooze(item); page = 0
        case .openTerminal: store.open(item)
        case .choose(let o): choose(o, on: item)
        case .answerInTerminal: store.answerInTerminal(item)
        case .hide: store.dismiss(item)
        case .retry: store.resummarize(item)
        case .more: expand(on: item)
        case .openWindow: openClassic()
        }
    }

    /// An option of a held question, with the same second click for risky ones as in the panel.
    func choose(_ o: PendingQuestion.Option, on item: SessionItem) {
        guard let q = item.question, let first = q.questions.first else { return }
        let key = q.toolUseId + "|" + o.label
        if NotchLogic.risky(o) && confirmChoice != key { confirmChoice = key; return }
        confirmChoice = nil
        store.answer(item, [first.question: o.label])
        say(store.toast ?? "Answered")
    }

    func isConfirming(_ o: PendingQuestion.Option, on item: SessionItem) -> Bool {
        confirmChoice == (item.question?.toolUseId ?? "") + "|" + o.label
    }

    /// Opens the notch on this session, as hovering does.
    func expand(on item: SessionItem) {
        if let i = tabs.firstIndex(where: { $0.id == item.id }) { focus = i }
        expandedAt = Date()
        leftAt = nil
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { hover = true }
    }

    func openClassic() {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { hover = false }
        openPanel()
    }

    func undo() { send.undo(); say("Not sent") }

    /// An own answer from the open notch: into the session, or as a held question's "Other".
    func sendOwn(_ text: String, to item: SessionItem) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        switch NotchLogic.ownAnswer(for: item) {
        case .reply: store.send(t, to: item)
        case .question:
            guard let q = item.question?.questions.first else { return }
            store.answer(item, [q.question: t])
        case .none: return
        }
        say(store.toast ?? "Sent")
        releaseKeyboard()
    }

    /// Hands the keyboard back to the app the user works in.
    private func releaseKeyboard() {
        guard let panel, panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func say(_ text: String) {
        note = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.note == text { self?.note = nil }
        }
    }
}

private final class NotchPanel: NSPanel {
    // Key only for the own-answer field (becomesKeyOnlyIfNeeded): a click on a button leaves the
    // keyboard with the app the user works in.
    override var canBecomeKey: Bool { true }
}

// MARK: - Look

private enum Ink {
    static let accent = Color(red: 0.992, green: 0.729, blue: 0.455)   // brand accent-on-ink
    static let paper = Color(red: 0.953, green: 0.937, blue: 0.902)
    static let busy = Color(red: 0.576, green: 0.773, blue: 0.992)
    static let good = Color(red: 0.525, green: 0.937, blue: 0.675)
    static func phase(_ p: Phase) -> Color { p == .waiting ? accent : p == .running ? busy : good }
}

private func since(_ d: Date) -> String {
    let m = Int(-d.timeIntervalSinceNow / 60)
    return m < 1 ? "just now" : m < 60 ? "\(m) min" : "\(m / 60) h"
}

/// The notch outline: flush with the top edge, shoulders curving into the menu bar, round below.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height, b = min(bottom, h / 2)
        p.move(to: .zero)
        p.addQuadCurve(to: CGPoint(x: top, y: top), control: CGPoint(x: top, y: 0))
        p.addLine(to: CGPoint(x: top, y: h - b))
        p.addQuadCurve(to: CGPoint(x: top + b, y: h), control: CGPoint(x: top, y: h))
        p.addLine(to: CGPoint(x: w - top - b, y: h))
        p.addQuadCurve(to: CGPoint(x: w - top, y: h - b), control: CGPoint(x: w - top, y: h))
        p.addLine(to: CGPoint(x: w - top, y: top))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - top, y: 0))
        p.closeSubpath()
        return p
    }
}

/// The brand mark as an LED dot matrix. It never spins: the brand forbids rotating the mark.
struct PixelMarkView: View {
    enum Mode { case idle, working, waiting }
    var mode: Mode
    var height: CGFloat = 15

    var body: some View {
        // 20 frames a second is enough for dots, and nothing is redrawn while idle.
        TimelineView(.periodic(from: .now, by: mode == .idle ? 3600 : 1.0 / 20)) { tl in
            Canvas { ctx, size in draw(&ctx, size, tl.date.timeIntervalSinceReferenceDate) }
        }
        .frame(width: height * CGFloat(PixelMark.cols) / CGFloat(PixelMark.rows), height: height)
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let d = min(size.width / CGFloat(PixelMark.cols), size.height / CGFloat(PixelMark.rows)), dot = d * 0.72
        let opacity = [0.30, 0.68, 1.0]   // the SVG's bars
        for r in 0..<PixelMark.rows {
            for c in 0..<PixelMark.cols {
                var color = Color.white.opacity(0.07)
                let wave = sin(t * 7 - Double(c) * 0.55 - Double(r) * 0.9)
                if let b = PixelMark.bar(col: c, row: r) {
                    switch mode {
                    case .working:
                        color = b == 2 ? Ink.accent.opacity(0.45 + 0.55 * max(0, wave)) : Ink.paper.opacity(opacity[b] * (0.35 + 0.65 * max(0, wave)))
                    case .waiting:
                        let chase = Int((t * 6).truncatingRemainder(dividingBy: 3))
                        color = b == 2 ? Ink.accent.opacity(c - 4 == chase ? 1 : 0.55) : Ink.paper.opacity(opacity[b])
                    case .idle:
                        color = (b == 2 ? Ink.accent : Ink.paper).opacity(opacity[b] * 0.6)
                    }
                } else if mode == .working {
                    color = Color.white.opacity(0.06 + 0.16 * pow(max(0, wave), 12))
                } else if mode == .waiting, r == 6, (3...7).contains(c) {
                    color = Ink.accent.opacity(0.05 + 0.18 * (0.5 + 0.5 * sin(t * 4.2)))
                }
                let rect = CGRect(x: CGFloat(c) * d + (d - dot) / 2, y: CGFloat(r) * d + (d - dot) / 2, width: dot, height: dot)
                ctx.fill(Path(roundedRect: rect, cornerRadius: dot * 0.28), with: .color(color))
            }
        }
    }
}

struct NotchButtonStyle: ButtonStyle {
    var primary: Bool
    var danger = false
    var wide = true
    var tall = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: wide ? 13 : 11.5, weight: .bold))   // no line limit: a reply's text must never be cut
            .foregroundStyle(primary || danger ? Color.black : Color.white.opacity(0.92))
            .padding(.horizontal, 11).frame(maxWidth: wide ? .infinity : nil).frame(minHeight: wide ? 34 : 26).padding(.vertical, tall ? 5 : 0)
            .background(RoundedRectangle(cornerRadius: wide ? 11 : 9, style: .continuous)
                .fill(danger ? Color(red: 0.98, green: 0.55, blue: 0.5) : primary ? Ink.accent : Color.white.opacity(configuration.isPressed ? 0.2 : 0.1)))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - Views

struct NotchView: View {
    @ObservedObject var notch: Notch

    var body: some View {
        let sz = notch.size, r = notch.shoulder
        let ear = max(0, (sz.width - 2 * r - notch.notchSize.width) / 2)
        let bottom: CGFloat = notch.hover ? 26 : (sz.height > notch.notchSize.height + 1 ? 22 : 10)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 9) {
                    if ear > 30 { PixelMarkView(mode: notch.mark) }
                    if !notch.queue.isEmpty {
                        Text("\(notch.queue.count)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    } else if !notch.running.isEmpty {
                        Text("\(notch.running.count)").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .padding(.leading, 12).frame(width: ear, height: notch.notchSize.height, alignment: .leading).clipped()
                Color.clear.frame(width: notch.notchSize.width, height: notch.notchSize.height)
                Group {
                    if let note = notch.note {
                        Text(note).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.good).lineLimit(1)
                    } else if !notch.queue.isEmpty {
                        Image(systemName: notch.hover ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                    }
                }
                .padding(.trailing, 12).frame(width: ear, height: notch.notchSize.height, alignment: .trailing).clipped()
            }
            if notch.hover {
                NotchFocus(notch: notch).transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            } else if notch.shown != nil {
                NotchStrip(notch: notch).transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, r)
        .frame(width: sz.width, height: sz.height, alignment: .top)
        .background(NotchShape(top: r, bottom: bottom).fill(Color.black))
        .clipShape(NotchShape(top: r, bottom: bottom))
        .overlay(NotchShape(top: r, bottom: bottom).stroke(Color.white.opacity(notch.hover ? 0.10 : 0), lineWidth: 1))
        .shadow(color: .black.opacity(notch.hover ? 0.45 : 0), radius: 24, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: sz)
        .environment(\.colorScheme, .dark)
    }
}

/// Below the notch while a session waits: its recommendation and buttons, no click needed.
private struct NotchStrip: View {
    @ObservedObject var notch: Notch

    var body: some View {
        if let item = notch.shown {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(item.project.name.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(Ink.accent)
                        Text("waiting \(since(item.waitingDate))").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                        if notch.stripCount > 1 {
                            Button { notch.page += 1 } label: {
                                HStack(spacing: 3) {
                                    Text("\(notch.page % notch.stripCount + 1)/\(notch.stripCount)").monospacedDigit()
                                    Image(systemName: "chevron.right")
                                }.font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                            }.buttonStyle(.plain).accessibilityLabel("Next waiting session")
                        }
                    }
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "sparkle").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.accent).padding(.top, 3)
                        Text(NotchLogic.text(for: item)).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                NotchActions(notch: notch, item: item, compact: true).frame(width: NotchLayout.stripColumn)
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
    }
}

/// The buttons of one session, with the second click for production actions and the undo window.
/// The strip shows its few buttons in a column; the open notch lists the answers, then a row with
/// Later, Open tab and Hide, as the classic card does.
private struct NotchActions: View {
    @ObservedObject var notch: Notch
    var item: SessionItem
    var compact: Bool

    var body: some View {
        if let p = notch.send.pending, p.item == item.id {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Sending …").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                }
                Text("“\(p.text)”").font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button("Undo") { notch.undo() }.buttonStyle(NotchButtonStyle(primary: false, wide: true))
            }
        } else if compact {
            let buttons = NotchLogic.stripButtons(for: item)
            let first = buttons.first, rest = Array(buttons.dropFirst())
            VStack(spacing: 6) {
                if let first { button(first) }
                if !rest.isEmpty {
                    HStack(spacing: 6) { ForEach(Array(rest.enumerated()), id: \.offset) { button($0.element) } }
                }
            }
        } else {
            let all = NotchLogic.buttons(for: item)
            let footer = all.filter(Self.isFooter), answers = all.filter { !Self.isFooter($0) }
            VStack(spacing: 6) {
                if !answers.isEmpty {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) { ForEach(Array(answers.enumerated()), id: \.offset) { button($0.element) } }
                    }
                    .frame(maxHeight: 200).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) { ForEach(Array(footer.enumerated()), id: \.offset) { button($0.element, small: true) } }
            }
        }
    }

    private static func isFooter(_ b: NotchButton) -> Bool {
        switch b { case .later, .openTerminal, .answerInTerminal, .hide: return true; default: return false }
    }

    @ViewBuilder private func button(_ b: NotchButton, small: Bool = false) -> some View {
        let style = { (primary: Bool) in NotchButtonStyle(primary: primary, wide: true) }
        switch b {
        case .send(let a, let primary):
            NotchReply(action: a, primary: primary, confirming: notch.send.isConfirming(a, on: item)) { notch.perform(b, on: item) }
        case .choose(let o):
            NotchChoice(option: o, confirming: notch.isConfirming(o, on: item)) { notch.perform(b, on: item) }
        case .later:
            Button("Later") { notch.perform(b, on: item) }.buttonStyle(style(false))
        case .openTerminal:
            // The one way forward for a permission dialog, so it stands out there.
            Button(compact ? "Open terminal" : "Open tab") { notch.perform(b, on: item) }.buttonStyle(style(item.event.needsPermission))
        case .answerInTerminal:
            Button("Answer in terminal") { notch.perform(b, on: item) }.buttonStyle(style(false))
        case .hide:
            Button("Hide") { notch.perform(b, on: item) }.buttonStyle(style(false))
        case .retry:
            Button("Retry the summary") { notch.perform(b, on: item) }.buttonStyle(style(true))
        case .more:
            Button("More") { notch.perform(b, on: item) }.buttonStyle(style(false))
        case .openWindow:
            Button("Answer in the window") { notch.perform(b, on: item) }.buttonStyle(style(true))
        }
    }
}

/// One option of a held question: its label and description, the second click for risky ones.
private struct NotchChoice: View {
    var option: PendingQuestion.Option
    var confirming: Bool
    var tap: () -> Void

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if NotchLogic.risky(option) { Image(systemName: "arrow.up.circle.fill") }
                    Text(confirming ? "Really send “\(option.label)”? Click again" : option.label)
                }
                if let d = option.description, !d.isEmpty {
                    Text(d).font(.system(size: 11, weight: .regular)).opacity(0.75)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(NotchButtonStyle(primary: NotchLogic.recommended(option) && !confirming, danger: confirming, wide: true, tall: true))
    }
}

/// Sizes the checks hold the notch to.
enum NotchLayout {
    static let stripColumn: CGFloat = 270     // the strip's button column
    static let stripBody: CGFloat = 124       // the strip's height below the notch
}

/// One ready-made answer. The exact text that will be typed is on the button, never only behind
/// a hover, because the label is written by the summarizer.
struct NotchReply: View {
    var action: SessionAction
    var primary: Bool
    var confirming: Bool
    var tap: () -> Void

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if action.prod == true { Image(systemName: "arrow.up.circle.fill") }
                    Text(confirming ? "Really send? Click again" : action.label).lineLimit(1)
                }
                Text("“\(action.text)”").font(.system(size: 10.5, weight: .regular, design: .monospaced)).opacity(0.75)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(NotchButtonStyle(primary: primary && !confirming, danger: confirming, wide: true, tall: true))
    }
}

/// Hovering the notch: one session at a time, its state, the recommendation and every action.
private struct NotchFocus: View {
    @ObservedObject var notch: Notch

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(Array(notch.tabs.enumerated()), id: \.element.id) { i, s in
                    let on = i == notch.focus % max(notch.tabs.count, 1)
                    Button { notch.focus = i } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Ink.phase(s.phase)).frame(width: 6, height: 6)
                            Text(s.project.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.55)).lineLimit(1)
                        }
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(on ? 0.16 : 0.05)))
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                NotchSettings(notch: notch)
            }
            if let s = notch.focused {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(s.agentName) · \(s.phase == .waiting ? "waiting \(since(s.waitingDate))" : "working")")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                }
                if let note = NotchLogic.status(for: s) {
                    Label(note, systemImage: s.event.needsPermission ? "hand.raised" : "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(s.event.needsPermission ? Ink.accent : .white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let q = s.question?.questions.first {
                    Text(q.question).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let state = NotchLogic.state(for: s) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("STATE").font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(.white.opacity(0.4))
                        Text(state).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(3)
                    }
                }
                if let rec = s.summary?.recommendation, !rec.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "sparkle").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.accent).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("RECOMMENDATION").font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(Ink.accent)
                            Text(rec).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(4)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.accent.opacity(0.11)))
                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(Ink.accent).frame(width: 3).padding(.vertical, 10) }
                }
                Spacer(minLength: 0)
                if s.phase == .waiting {
                    NotchActions(notch: notch, item: s, compact: false).layoutPriority(1)
                    if NotchLogic.ownAnswer(for: s) != .none { NotchOwnAnswer(notch: notch, item: s).id(s.id) }
                } else {
                    Button("Open terminal") { notch.perform(.openTerminal, on: s) }.buttonStyle(NotchButtonStyle(primary: false))
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: notch.focus)
    }
}

/// The open notch's own settings, so it can be used without the classic window.
private struct NotchSettings: View {
    @ObservedObject var notch: Notch

    var body: some View {
        Menu {
            if let today = notch.today { SettingsMenuItems(today: today, notch: notch) }
        } label: {
            Image(systemName: "gearshape.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                .frame(width: 26, height: 26).background(Circle().fill(Color.white.opacity(0.08)))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Notch settings")
    }
}

/// The open notch's field for an answer in the user's own words, as on the classic card.
private struct NotchOwnAnswer: View {
    @ObservedObject var notch: Notch
    var item: SessionItem
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var empty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $draft, prompt: Text("Your own answer …").foregroundStyle(.white.opacity(0.4)))
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(.white)
                .focused($focused)
                .onSubmit(send)
            Button("Send", action: send).buttonStyle(NotchButtonStyle(primary: !empty, wide: false)).disabled(empty)
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(focused ? 0.12 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(focused ? Ink.accent.opacity(0.7) : .clear))
    }

    private func send() {
        guard !empty else { return }
        notch.sendOwn(draft, to: item)
        draft = ""
    }
}
