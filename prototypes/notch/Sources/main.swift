// PROTOTYPE, throwaway. Question: what should a Vassy notch extension look like?
// Three structurally different variants, switchable from a floating control panel (or ← / →):
//   A "Ohren"  – the notch grows sideways; hover drops a list of sessions.
//   B "Insel"  – the notch drops a card for the session that waits; hover adds its options.
//   C "Regal"  – one dot per session beside the notch; hover opens a row of session cards.
// Reads ~/.vassy (events, summaries) read-only. Clicking a session only opens Vassy; option chips only print.
import AppKit
import SwiftUI

// MARK: - Data

enum Phase { case working, waiting, done }

struct Sess: Identifiable, Equatable {
    let id: String
    var agent: String
    var project: String
    var title: String
    var question: String
    var options: [String]
    var phase: Phase
    var since: Date
}

func loadLive() -> [Sess] {
    let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".vassy")
    let files = (try? FileManager.default.contentsOfDirectory(at: base.appendingPathComponent("events"), includingPropertiesForKeys: nil)) ?? []
    func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    var out: [Sess] = []
    for f in files where f.pathExtension == "json" {
        guard let e = json(f), (e["ended"] as? Bool) != true else { continue }
        let at = (e["at"] as? Double ?? 0) / 1000
        guard Date().timeIntervalSince1970 - at < 12 * 3600 else { continue }
        let id = e["sessionId"] as? String ?? f.deletingPathExtension().lastPathComponent
        let s = json(base.appendingPathComponent("summaries/\(id).json")) ?? [:]
        let fresh = (s["basedOn"] as? Double ?? 0) >= (e["at"] as? Double ?? 0) - 1
        let q = fresh ? (s["question"] as? String ?? "") : ""
        let ev = e["event"] as? String ?? ""
        let phase: Phase = ["Stop", "Notification"].contains(ev) ? ((s["blocks"] as? Bool == true && fresh) || !q.isEmpty ? .waiting : .done) : .working
        let cwd = e["cwd"] as? String ?? ""
        let opts = (s["options"] as? [[String: Any]] ?? []).compactMap { o -> String? in
            guard let l = o["label"] as? String else { return nil }
            let d = (o["detail"] as? String ?? "").prefix(38)
            return d.isEmpty ? l : "\(l) · \(d)\(d.count == 38 ? "…" : "")"
        }
        out.append(Sess(id: id, agent: (e["agent"] as? String ?? "claude").capitalized,
                        project: s["project"] as? String ?? URL(fileURLWithPath: cwd).lastPathComponent,
                        title: s["title"] as? String ?? "Session", question: q, options: fresh ? opts : [],
                        phase: phase, since: Date(timeIntervalSince1970: at)))
    }
    let rank: (Phase) -> Int = { $0 == .waiting ? 0 : $0 == .working ? 1 : 2 }
    return out.sorted { rank($0.phase) != rank($1.phase) ? rank($0.phase) < rank($1.phase) : $0.since > $1.since }
}

let demo: [Sess] = [
    Sess(id: "d1", agent: "Claude", project: "Shop", title: "Checkout auf Stripe umstellen",
         question: "Soll ich die alten Webhooks gleich entfernen?", options: ["A · Gleich entfernen", "B · Erst nächste Woche"],
         phase: .waiting, since: Date().addingTimeInterval(-260)),
    Sess(id: "d2", agent: "Codex", project: "Docs", title: "API-Referenz neu generieren",
         question: "Darf ich die Versionsnummer auf 2.0 setzen?", options: ["Ja", "Nein, 1.9"],
         phase: .waiting, since: Date().addingTimeInterval(-720)),
    Sess(id: "d3", agent: "Claude", project: "App", title: "Dark Mode für Einstellungen", question: "", options: [],
         phase: .working, since: Date().addingTimeInterval(-60)),
    Sess(id: "d4", agent: "Claude", project: "API", title: "Rate Limits für /search", question: "", options: [],
         phase: .waiting, since: Date().addingTimeInterval(-1900)),
    Sess(id: "d5", agent: "Codex", project: "Site", title: "Landingpage-Texte", question: "", options: [],
         phase: .done, since: Date().addingTimeInterval(-3000)),
]

// MARK: - Model

final class Model: ObservableObject {
    static let variants = ["Ohren", "Insel", "Regal"]
    static let sources = ["Live", "Ruhig", "1 wartet", "3 warten"]
    @Published var variant = 0
    @Published var source = 0
    @Published var hover = false
    @Published var pinned = false
    @Published var live: [Sess] = []
    @Published var page = 0
    let notchW: CGFloat
    let notchH: CGFloat

    init(notchW: CGFloat, notchH: CGFloat) { self.notchW = notchW; self.notchH = notchH }

    var open: Bool { hover || pinned }

    var sessions: [Sess] {
        switch source {
        case 1: return [demo[2]]
        case 2: return [demo[0], demo[2], demo[4]]
        case 3: return demo
        default: return live
        }
    }
    var waiting: [Sess] { sessions.filter { $0.phase == .waiting } }
    var working: [Sess] { sessions.filter { $0.phase == .working } }
    var current: Sess? { waiting.isEmpty ? nil : waiting[page % waiting.count] }

    var shoulder: CGFloat { open ? 14 : 7 }
    var bottomRadius: CGFloat { open ? 26 : (size(open: false).height > notchH + 1 ? 22 : 10) }

    var size: CGSize { size(open: open) }

    func size(open: Bool) -> CGSize {
        let w = notchW, h = notchH
        switch variant {
        case 0:
            if open {
                let rows = min(max(sessions.count, 1), 5)
                return CGSize(width: 500, height: h + 14 + CGFloat(rows) * 58 + 12)
            }
            if !waiting.isEmpty { return CGSize(width: w + 2 * 92 + 14, height: h) }
            if !working.isEmpty { return CGSize(width: w + 2 * 36 + 14, height: h) }
            return CGSize(width: w + 14, height: h)
        case 1:
            if open { return CGSize(width: 470, height: h + 100 + (current?.options.isEmpty == false ? 40 : 0)) }
            if current != nil { return CGSize(width: 430, height: h + 66) }
            if !working.isEmpty { return CGSize(width: w + 2 * 36 + 14, height: h) }
            return CGSize(width: w + 14, height: h)
        default:
            if open { return CGSize(width: 720, height: h + 168) }
            if sessions.isEmpty { return CGSize(width: w + 14, height: h) }
            let dots = CGFloat(min(sessions.count, 6)) * 13 + 20
            return CGSize(width: w + 2 * max(dots, waiting.isEmpty ? 40 : 70) + 14, height: h)
        }
    }
}

// MARK: - Look

extension Color {
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.20)
    static let busy = Color(red: 0.40, green: 0.62, blue: 1.0)
    static let fine = Color(red: 0.35, green: 0.86, blue: 0.55)
}

func color(_ p: Phase) -> Color { p == .waiting ? .amber : p == .working ? .busy : .fine }

func ago(_ d: Date) -> String {
    let m = Int(-d.timeIntervalSinceNow / 60)
    return m < 1 ? "jetzt" : m < 60 ? "\(m) Min." : "\(m / 60) Std."
}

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

struct Pulse: View {
    var color: Color
    var size: CGFloat = 7
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
            .background(Circle().fill(color.opacity(0.55)).scaleEffect(on ? 2.6 : 1).opacity(on ? 0 : 1))
            .shadow(color: color.opacity(0.9), radius: 4)
            .onAppear { withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true } }
    }
}

struct Spinner: View {
    var color: Color = .busy
    var size: CGFloat = 12
    @State private var turn = false
    var body: some View {
        Circle().trim(from: 0, to: 0.72).stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: size, height: size).rotationEffect(.degrees(turn ? 360 : 0))
            .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turn = true } }
    }
}

struct Status: View {
    var phase: Phase
    var size: CGFloat = 12
    var body: some View {
        switch phase {
        case .waiting: Pulse(color: .amber, size: size * 0.62)
        case .working: Spinner(size: size)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: size)).foregroundStyle(Color.fine)
        }
    }
}

struct Chip: View {
    var text: String
    var strong = false
    var action: () -> Void = {}
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .foregroundStyle(strong ? Color.black : Color.white.opacity(0.92))
                .background(Capsule().fill(strong ? Color.amber : Color.white.opacity(over ? 0.18 : 0.10)))
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

func openVassy() {
    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/Applications/Vassy.app"))
}

// MARK: - Container

struct Notch: View {
    @ObservedObject var m: Model
    var body: some View {
        let sz = m.size, r = m.shoulder
        let ear = max(0, (sz.width - 2 * r - m.notchW) / 2)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                left.padding(.leading, 12).frame(width: ear, height: m.notchH, alignment: .leading).clipped()
                Color.clear.frame(width: m.notchW, height: m.notchH)
                right.padding(.trailing, 12).frame(width: ear, height: m.notchH, alignment: .trailing).clipped()
            }
            if m.open || sz.height > m.notchH + 1 {
                detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .padding(.horizontal, r)
        .frame(width: sz.width, height: sz.height, alignment: .top)
        .background(NotchShape(top: r, bottom: m.bottomRadius).fill(Color.black))
        .clipShape(NotchShape(top: r, bottom: m.bottomRadius))
        .shadow(color: .black.opacity(m.open ? 0.45 : 0), radius: 24, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: sz)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: m.open)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder var left: some View {
        switch m.variant {
        case 0:
            if let s = m.waiting.first {
                HStack(spacing: 7) { Pulse(color: .amber); Text(s.project).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1) }
            } else if !m.working.isEmpty { Spinner(size: 11) }
        case 1:
            if m.current == nil && !m.working.isEmpty { Spinner(size: 11) }
        default:
            HStack(spacing: 6) {
                ForEach(m.sessions.prefix(6)) { s in
                    if s.phase == .waiting { Pulse(color: .amber, size: 6) } else { Circle().fill(color(s.phase)).frame(width: 6, height: 6) }
                }
            }
        }
    }

    @ViewBuilder var right: some View {
        switch m.variant {
        case 0:
            if m.waiting.count > 0 {
                HStack(spacing: 5) {
                    Text(m.waiting.count == 1 ? "wartet" : "warten").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                    Text("\(m.waiting.count)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.black)
                        .frame(minWidth: 18, minHeight: 18).background(Circle().fill(Color.amber))
                }
            } else if !m.working.isEmpty {
                Text("\(m.working.count)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.7))
            }
        case 1:
            if m.waiting.count > 1 {
                HStack(spacing: 4) {
                    ForEach(0..<min(m.waiting.count, 5), id: \.self) { i in
                        Capsule().fill(i == m.page % m.waiting.count ? Color.white : Color.white.opacity(0.25))
                            .frame(width: i == m.page % m.waiting.count ? 12 : 5, height: 5)
                    }
                }
            } else if m.current == nil && !m.working.isEmpty {
                Text("\(m.working.count)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.7))
            }
        default:
            if let s = m.waiting.min(by: { $0.since < $1.since }) {
                Text(ago(s.since)).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(Color.amber).monospacedDigit()
            }
        }
    }

    @ViewBuilder var detail: some View {
        switch m.variant {
        case 0: ListDetail(m: m)
        case 1: CardDetail(m: m)
        default: ShelfDetail(m: m)
        }
    }
}

// MARK: - A "Ohren": list

struct ListDetail: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(spacing: 4) {
            if m.sessions.isEmpty {
                Text("Alles ruhig. Kein Agent braucht dich.").font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity, minHeight: 52)
            }
            ForEach(m.sessions.prefix(5)) { s in Row(s: s) }
        }
        .padding(.horizontal, 10).padding(.top, 10)
    }

    struct Row: View {
        var s: Sess
        @State private var over = false
        var body: some View {
            Button(action: openVassy) {
                HStack(spacing: 12) {
                    Status(phase: s.phase, size: 13).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(s.project).foregroundStyle(color(s.phase))
                            Text("·").foregroundStyle(.white.opacity(0.3))
                            Text("\(s.agent) · \(ago(s.since))").foregroundStyle(.white.opacity(0.45))
                        }.font(.system(size: 10.5, weight: .semibold))
                        Text(s.question.isEmpty ? s.title : s.question).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(over ? 0.8 : 0))
                }
                .padding(.horizontal, 12).frame(height: 54)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(over ? 0.09 : 0.0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }
        }
    }
}

// MARK: - B "Insel": one card

struct CardDetail: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = m.current {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [.amber, Color(red: 1, green: 0.45, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Text(String(s.agent.prefix(1))).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.black)
                    }.frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(s.project.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(0.8).foregroundStyle(Color.amber)
                            Text(ago(s.since)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                        }
                        Text(s.question.isEmpty ? s.title : s.question).font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .id(s.id).transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                if m.open {
                    if !s.options.isEmpty {
                        HStack(spacing: 6) { ForEach(s.options, id: \.self) { o in Chip(text: o) { print("PROTOTYPE would send:", o, "to", s.id) } } }
                    }
                    HStack(spacing: 8) {
                        Chip(text: "Öffnen", strong: true, action: openVassy)
                        Chip(text: "Später") { print("PROTOTYPE would snooze", s.id) }
                        Spacer()
                        Text(s.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                    }
                }
            } else {
                Text(m.working.isEmpty ? "Alles ruhig. Kein Agent braucht dich." : "\(m.working.count) Agent\(m.working.count == 1 ? "" : "s") arbeitet gerade.")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: m.page)
    }
}

// MARK: - C "Regal": cards side by side

struct ShelfDetail: View {
    @ObservedObject var m: Model
    var body: some View {
        HStack(spacing: 10) {
            if m.sessions.isEmpty {
                Text("Alles ruhig. Kein Agent braucht dich.").font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(m.sessions.prefix(4)) { s in Card(s: s) }
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 14)
    }

    struct Card: View {
        var s: Sess
        @State private var over = false
        var body: some View {
            Button(action: openVassy) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Status(phase: s.phase, size: 14)
                        Spacer()
                        Text(ago(s.since)).font(.system(size: 10.5, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer(minLength: 0)
                    Text(s.project.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(color(s.phase))
                    Text(s.question.isEmpty ? s.title : s.question).font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white).lineLimit(3).multilineTextAlignment(.leading)
                }
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(over ? 0.13 : 0.08), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                )
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(s.phase == .waiting ? Color.amber.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1))
                .shadow(color: s.phase == .waiting ? Color.amber.opacity(0.18) : .clear, radius: 12)
                .scaleEffect(over ? 1.02 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: over)
            }
            .buttonStyle(.plain).onHover { over = $0 }
        }
    }
}

// MARK: - Prototype control panel

struct Controls: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button { m.variant = (m.variant + 2) % 3 } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Text("\(["A", "B", "C"][m.variant]) · \(Model.variants[m.variant])").font(.system(size: 13, weight: .bold)).frame(width: 110)
                Button { m.variant = (m.variant + 1) % 3 } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            Picker("", selection: $m.source) { ForEach(0..<4) { Text(Model.sources[$0]).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            HStack {
                Toggle("Aufgeklappt halten", isOn: $m.pinned).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("Beenden") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            Text("PROTOTYP · liest ~/.vassy nur · Maus auf die Notch zum Aufklappen").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(14).frame(width: 380)
    }
}

// MARK: - App

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: Model!
    var panel: NotchPanel!
    var controls: NSPanel!
    var screen: NSScreen!
    var outsideSince: Date?

    func applicationDidFinishLaunching(_ n: Notification) {
        screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        var w: CGFloat = 180, h: CGFloat = 32
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea { w = r.minX - l.maxX; h = screen.safeAreaInsets.top }
        model = Model(notchW: w, notchH: h)
        model.live = loadLive()

        let W: CGFloat = 900, H: CGFloat = 360
        panel = NotchPanel(contentRect: NSRect(x: screen.frame.midX - W / 2, y: screen.frame.maxY - H, width: W, height: H),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: Notch(m: model))
        panel.orderFrontRegardless()

        controls = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150), styleMask: [.titled, .closable, .utilityWindow, .hudWindow],
                           backing: .buffered, defer: false)
        controls.title = "Vassy Notch · Prototyp"
        controls.contentView = NSHostingView(rootView: Controls(m: model))
        let vf = NSScreen.main!.visibleFrame
        controls.setFrameOrigin(NSPoint(x: vf.midX - 190, y: vf.minY + 40))
        controls.isFloatingPanel = true
        controls.makeKeyAndOrderFront(nil)
        NSApp.activate()

        Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.track() }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.model.live = loadLive() }
        Timer.scheduledTimer(withTimeInterval: 4.5, repeats: true) { [weak self] _ in
            guard let m = self?.model, !m.open, m.waiting.count > 1 else { return }
            m.page += 1
        }
    }

    func rect(_ s: CGSize) -> NSRect {
        NSRect(x: screen.frame.midX - s.width / 2, y: screen.frame.maxY - s.height, width: s.width, height: s.height)
    }

    func track() {
        let p = NSEvent.mouseLocation
        let notch = rect(CGSize(width: model.notchW + 20, height: model.notchH))
        let inside = model.hover ? rect(model.size(open: true)).insetBy(dx: -10, dy: -10).contains(p)
                                 : rect(model.size(open: false)).contains(p) || notch.contains(p)
        if inside {
            outsideSince = nil
            if !model.hover { model.hover = true }
        } else if model.hover {
            if outsideSince == nil { outsideSince = Date() }
            if Date().timeIntervalSince(outsideSince!) > 0.25 { model.hover = false; outsideSince = nil }
        }
        panel.ignoresMouseEvents = !rect(model.size).contains(p)
    }
}

// `--snapshot DIR` renders every variant, closed and open, with demo data under a fake menu bar.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    let dir = CommandLine.arguments[i + 1]
    MainActor.assumeIsolated {
        for v in 0..<3 { for (src, srcName) in [(2, "one"), (3, "three")] { for open in [false, true] {
            let m = Model(notchW: 179, notchH: 32)
            m.variant = v; m.source = src; m.pinned = open
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.32, green: 0.36, blue: 0.5), Color(red: 0.6, green: 0.5, blue: 0.55)], startPoint: .top, endPoint: .bottom)
                Rectangle().fill(Color.white.opacity(0.35)).frame(height: 32)
                Notch(m: m)
            }.frame(width: 900, height: 340)
            let r = ImageRenderer(content: view); r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(["A", "B", "C"][v])-\(srcName)-\(open ? "open" : "closed").png"))
            }
        } } }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
