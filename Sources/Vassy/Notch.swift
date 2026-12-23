import AppKit
import Combine
import SwiftUI

/// The notch view: a black extension of the MacBook notch that takes the place of the menu bar
/// icon, unless the user moves Vassy back there. Closed, it says how many sessions wait and run. When one waits, the strip below the
/// notch shows its recommendation and buttons; hovering the notch opens a session that
/// needs an answer in full, else the list of sessions at work, with the way to the panel and the
/// settings. It acts through the Store with the panel's guards (see NotchLogic, NotchSend).
@MainActor
final class Notch: ObservableObject {
    @Published var enabled: Bool = NotchLogic.isEnabled(stored: UserDefaults.standard.object(forKey: "notch") as? Bool) {
        didSet { UserDefaults.standard.set(enabled, forKey: "notch"); rebuild() }
    }
    @Published private(set) var available = Notch.screen() != nil
    @Published var hover = false
    @Published var page = 0
    @Published var focus = 0
    @Published var send = NotchSend()
    @Published var note: String?
    /// As tall as the session's texts need. It never shrinks while open: after "Later" the pointer
    /// would be outside a shorter view, and the notch would close.
    @Published private(set) var sessionHeight = NotchLayout.sessionBody
    func fit(_ height: CGFloat) {
        let wanted = min(max(height, sessionHeight), NotchLayout.sessionMax)
        if wanted > sessionHeight + 0.5 { sessionHeight = wanted }
    }

    /// The panel is open: it hangs where the strip and the focus view would be, so only the counts
    /// stay. With the strip goes its Undo, so a send that still waits is not sent.
    @Published var isCovered = false {
        didSet {
            guard isCovered else { return }
            hover = false
            if send.pending != nil { undo() }
        }
    }

    let store: Store
    let today: Today
    var openPanel: () -> Void = {}
    private(set) var notchSize = CGSize(width: 180, height: 32)
    private var panel: NSPanel?
    private var screen: NSScreen?
    private var timer: Timer?
    private var leftAt: Date?, enteredAt: Date?
    private var bag = Set<AnyCancellable>()

    /// `live: false` for snapshots: no window, no observers.
    init(store: Store, today: Today, live: Bool = true) {
        self.store = store
        self.today = today
        guard live else { return }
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

    /// The menu bar icon is shown exactly when this says so.
    var home: VassyHome { NotchLogic.home(wantsNotch: enabled, hasNotch: available) }

    var queue: [SessionItem] { store.queue }
    var running: [SessionItem] { store.running }
    var shown: SessionItem? { isCovered ? nil : NotchLogic.shown(queue: queue, page: page) }
    var tabs: [SessionItem] { NotchLogic.tabs(queue: queue, running: running) }
    var hoverView: NotchLogic.HoverView { NotchLogic.hoverView(queue: queue, running: running) }
    var rows: [SessionItem] { NotchLogic.rows(queue: queue, running: running) }
    var more: Int { NotchLogic.more(queue: queue, running: running) }
    var focused: SessionItem? { tabs.isEmpty ? nil : tabs[focus % tabs.count] }
    var mark: PixelMarkView.Mode { !queue.isEmpty ? .waiting : !running.isEmpty ? .working : .idle }

    // MARK: Geometry

    static let shoulder: CGFloat = 7
    var shoulder: CGFloat { hover ? 14 : Self.shoulder }

    /// The black shape's size. Idle, it is a little wider than the notch and shows the mark.
    func size(open: Bool) -> CGSize {
        let w = notchSize.width, h = notchSize.height
        if open {
            switch hoverView {
            case .session: return CGSize(width: 480, height: h + sessionHeight)
            case .overview: return CGSize(width: 480, height: h + NotchLayout.overview(rows: rows.count, more: more > 0))
            case .idle: return CGSize(width: 480, height: h + NotchLayout.idleBody)
            }
        }
        if shown != nil { return CGSize(width: 720, height: h + NotchLayout.stripBody) }
        let ear = !queue.isEmpty ? NotchLayout.waitingEar : !running.isEmpty ? NotchLayout.runningEar : NotchLayout.idleEar
        return CGSize(width: w + 2 * ear + 2 * Self.shoulder, height: h)
    }

    var size: CGSize { size(open: hover) }

    // MARK: Window

    private func rebuild() {
        let s = Self.screen()
        available = s != nil
        guard enabled, let s, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { tearDown(); return }
        notchSize = CGSize(width: right.minX - left.maxX, height: s.safeAreaInsets.top)
        screen = s
        let frame = NSRect(x: s.frame.midX - 400, y: s.frame.maxY - NotchLayout.window, width: 800, height: NotchLayout.window)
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
        let inside = hover ? rect(size(open: true)).insetBy(dx: -10, dy: -10).contains(p) : band.contains(p)
        if inside {
            leftAt = nil
            if enteredAt == nil { enteredAt = Date() }
            // With no session to show, a pointer on its way through the menu bar opens nothing.
            if !hover, !isCovered, !tabs.isEmpty || Date().timeIntervalSince(enteredAt!) > 0.25 {
                sessionHeight = NotchLayout.sessionBody
                focus = shown.flatMap { s in NotchLogic.needsYou(s) ? tabs.firstIndex { $0.id == s.id } : nil } ?? 0
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { hover = true }
            }
        } else if hover {
            enteredAt = nil
            if leftAt == nil { leftAt = Date() }
            if Date().timeIntervalSince(leftAt!) > 0.3 {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { hover = false }
                leftAt = nil
            }
        } else {
            enteredAt = nil
        }
        // While the panel is open, a click here passes through and closes it like any click outside.
        panel.ignoresMouseEvents = isCovered || !rect(size).contains(p)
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
        case .later: store.snooze(item); page = 0
        case .openTerminal: store.open(item)
        case .openVassy: openPanel()
        }
    }

    func undo() { send.undo(); say("Not sent") }

    private func say(_ text: String) {
        note = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.note == text { self?.note = nil }
        }
    }
}

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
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
                HStack(spacing: NotchLayout.earSpacing) {
                    PixelMarkView(mode: notch.mark)
                    NotchCount(count: notch.queue.count, word: "waiting")
                }
                .padding(.leading, NotchLayout.earPadding).frame(width: ear, height: notch.notchSize.height, alignment: .leading).clipped()
                Color.clear.frame(width: notch.notchSize.width, height: notch.notchSize.height)
                HStack(spacing: 10) {
                    if let note = notch.note {
                        Text(note).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.good).lineLimit(1)
                    } else if !notch.hover {
                        NotchCount(count: notch.running.count, word: "running")
                    }
                    if notch.hover { NotchTools(notch: notch).layoutPriority(1) }
                }
                .padding(.trailing, NotchLayout.earPadding).frame(width: ear, height: notch.notchSize.height, alignment: .trailing).clipped()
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

/// "2 running" beside the notch; nothing for zero.
struct NotchCount: View {
    var count: Int
    var word: String
    var body: some View {
        if let text = NotchLogic.count(count, word) {
            Text(text).font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(word == "waiting" ? Ink.accent : Color.white.opacity(0.75))
        }
    }
}

/// What the menu bar icon would offer: the panel and the settings.
private struct NotchTools: View {
    @ObservedObject var notch: Notch
    var body: some View {
        HStack(spacing: 10) {
            Button { notch.openPanel() } label: { Image(systemName: "rectangle.stack").contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Open Vassy (⌥⌘C)").accessibilityLabel("Open Vassy")
            SettingsMenu(today: notch.today, notch: notch)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85)).tint(.white)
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
                        if notch.queue.count > 1 {
                            Button { notch.page += 1 } label: {
                                HStack(spacing: 3) {
                                    Text("\(notch.page % notch.queue.count + 1)/\(notch.queue.count)").monospacedDigit()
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
        } else {
            let buttons = compact ? NotchLogic.stripButtons(for: item) : NotchLogic.buttons(for: item)
            let first = buttons.first, rest = Array(buttons.dropFirst())
            VStack(spacing: 6) {
                if let first { button(first, wide: true) }
                if !rest.isEmpty {
                    HStack(spacing: 6) { ForEach(Array(rest.enumerated()), id: \.offset) { button($0.element, wide: true) } }
                }
            }
        }
    }

    @ViewBuilder private func button(_ b: NotchButton, wide: Bool) -> some View {
        switch b {
        case .send(let a, let primary):
            let confirming = notch.send.isConfirming(a, on: item)
            NotchReply(action: a, primary: primary, confirming: confirming) { notch.perform(b, on: item) }
        case .later:
            Button("Later") { notch.perform(b, on: item) }.buttonStyle(NotchButtonStyle(primary: false, wide: wide))
        case .openTerminal:
            Button("Open terminal") { notch.perform(b, on: item) }.buttonStyle(NotchButtonStyle(primary: true, wide: wide))
        case .openVassy:
            Button("Open Vassy") { notch.perform(b, on: item) }.buttonStyle(NotchButtonStyle(primary: false, wide: wide))
        }
    }
}

/// Sizes the checks hold the notch to.
enum NotchLayout {
    static let stripColumn: CGFloat = 270     // the strip's button column
    static let stripBody: CGFloat = 124       // the strip's height below the notch
    // The hover view with a session that needs an answer, for short and for the longest texts,
    // and the transparent window that holds it with its shadow.
    static let sessionBody: CGFloat = 360, sessionMax: CGFloat = 580, window: CGFloat = 660
    static let idleBody: CGFloat = 92         // the hover view without any session
    static let row: CGFloat = 52, rowSpacing: CGFloat = 6, moreRow: CGFloat = 26, listTop: CGFloat = 10
    /// The overview's height below the notch.
    static func overview(rows: Int, more: Bool) -> CGFloat {
        listTop + CGFloat(rows) * (row + rowSpacing) + (more ? moreRow + rowSpacing : 0) + 10
    }
    // The black parts beside the notch: the mark alone, with the running count, with both counts.
    static let idleEar: CGFloat = 48, runningEar: CGFloat = 96, waitingEar: CGFloat = 122
    static let earPadding: CGFloat = 12, earSpacing: CGFloat = 8
    static let markWidth = 15 * CGFloat(PixelMark.cols) / CGFloat(PixelMark.rows)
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

/// One session at work in the overview. A click brings its terminal forward.
struct NotchRow: View {
    var item: SessionItem
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Circle().fill(Ink.phase(item.phase)).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.project.name.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(0.8)
                            .foregroundStyle(Ink.phase(item.phase))
                        Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    }
                    Text(NotchLogic.line(for: item)).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "terminal").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 12).padding(.vertical, 8).frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Open its terminal")
    }
}

/// Hovering the notch: the session that needs an answer in full, else the sessions at work.
private struct NotchFocus: View {
    @ObservedObject var notch: Notch

    var body: some View {
        switch notch.hoverView {
        case .session:
            sessions.frame(height: notch.sessionHeight)
                // The same card without a set height tells how much its texts need.
                .background(alignment: .top) {
                    sessions.fixedSize(horizontal: false, vertical: true).hidden().accessibilityHidden(true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notch.fit($0) }
                }
        case .overview: overview
        case .idle: idle
        }
    }

    private var overview: some View {
        VStack(spacing: NotchLayout.rowSpacing) {
            ForEach(notch.rows) { item in
                NotchRow(item: item) { notch.perform(.openTerminal, on: item) }.frame(height: NotchLayout.row)
            }
            if notch.more > 0 {
                Button("\(notch.more) more in Vassy") { notch.openPanel() }
                    .buttonStyle(NotchButtonStyle(primary: false, wide: false)).frame(height: NotchLayout.moreRow)
            }
        }
        .padding(.horizontal, 18).padding(.top, NotchLayout.listTop)
    }

    private var idle: some View {
        HStack {
            Text("No session is waiting or working.").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            Spacer()
            Button("Open Vassy") { notch.openPanel() }.buttonStyle(NotchButtonStyle(primary: false, wide: false))
        }
        .padding(.horizontal, 18).frame(height: NotchLayout.idleBody - 8)
    }

    private var sessions: some View {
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
            }
            if let s = notch.focused {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(s.agentName) · \(s.phase == .waiting ? "waiting \(since(s.waitingDate))" : "working")")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                }
                if let question = NotchLogic.question(for: s) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("QUESTION").font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(.white.opacity(0.4))
                        Text(question).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(4)
                    }.layoutPriority(1)
                }
                if let state = NotchLogic.state(for: s) {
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
                } else {
                    Button("Open terminal") { notch.perform(.openTerminal, on: s) }.buttonStyle(NotchButtonStyle(primary: false))
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: notch.focus)
    }
}
