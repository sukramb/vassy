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
    var state = ""
    var recommendation = ""
    var actions: [String] = []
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
                        phase: phase, since: Date(timeIntervalSince1970: at),
                        state: fresh ? (s["state"] as? String ?? "") : "",
                        recommendation: fresh ? (s["recommendation"] as? String ?? "") : "",
                        actions: fresh ? (s["actions"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String } : []))
    }
    let rank: (Phase) -> Int = { $0 == .waiting ? 0 : $0 == .working ? 1 : 2 }
    return out.sorted { rank($0.phase) != rank($1.phase) ? rank($0.phase) < rank($1.phase) : $0.since > $1.since }
}

let baseDemo: [Sess] = [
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

let demoExtra: [(String, String, [String])] = [
    ("Webhook-Handler auf Stripe umgestellt, alle Tests grün. Die alten Endpunkte laufen noch parallel.",
     "Alte Webhooks erst nach einer Woche Parallelbetrieb entfernen.", ["Eine Woche warten", "Jetzt entfernen"]),
    ("Referenz für 47 Endpunkte neu erzeugt. Zwei davon sind nicht mehr rückwärtskompatibel.",
     "Auf 2.0 setzen, weil zwei Endpunkte inkompatibel sind.", ["Auf 2.0 setzen", "Bei 1.9 bleiben"]),
    ("Baut gerade die Farben der Einstellungsseite für Dark Mode um.", "", []),
    ("Rate Limits gebaut. Offen ist, ob 60 Anfragen pro Minute reichen.",
     "Mit 60 pro Minute starten und die Logs eine Woche beobachten.", ["60/min übernehmen", "Anders festlegen"]),
    ("Texte überarbeitet und als PR #81 gepusht.", "PR #81 prüfen und mergen.", ["PR öffnen"]),
]
let demo: [Sess] = zip(baseDemo, demoExtra).map { var s = $0; s.state = $1.0; s.recommendation = $1.1; s.actions = $1.2; return s }

func act(_ s: Sess, _ a: String) { print("PROTOTYPE would send:", a, "to", s.id) }

// MARK: - Model

final class Model: ObservableObject {
    static let variants = ["Ohren", "Insel", "Regal", "Regal+", "Fokus", "Zeile", "Pfad"]
    static let letters = ["A", "B", "C", "D", "E", "F", "G"]
    static let sources = ["Live", "Ruhig", "1 wartet", "3 warten"]
    @Published var variant = 4      // chosen: E "Fokus"
    @Published var source = 0
    @Published var hover = false
    @Published var pinned = false
    @Published var live: [Sess] = []
    @Published var page = 0
    @Published var focus = 0
    @Published var pixel = true     // chosen: the pixel mark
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
    var focused: Sess? { sessions.isEmpty ? nil : sessions[focus % sessions.count] }
    var lead: Sess? { current ?? sessions.first }

    var shoulder: CGFloat { open ? 14 : 7 }
    var bottomRadius: CGFloat { open ? 26 : (size(open: false).height > notchH + 1 ? 22 : 10) }

    var size: CGSize { size(open: open) }

    var mark: MarkMode { !waiting.isEmpty ? .waiting : !working.isEmpty ? .working : sessions.isEmpty ? .idle : .done }

    func size(open: Bool) -> CGSize {
        var s = rawSize(open: open)
        if !open && variant != 5 && s.width > notchW + 20 && s.height <= notchH + 1 { s.width += 2 * (pixel ? 34 : 26) }
        return s
    }

    func rawSize(open: Bool) -> CGSize {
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
        case 2, 3:
            if variant == 3 && !open && current != nil { return CGSize(width: 660, height: h + 96) }
            if open { return variant == 2 ? CGSize(width: 720, height: h + 168) : CGSize(width: 800, height: h + 300) }
            if sessions.isEmpty { return CGSize(width: w + 14, height: h) }
            let dots = CGFloat(min(sessions.count, 6)) * 13 + 20
            return CGSize(width: w + 2 * max(dots, waiting.isEmpty ? 40 : 70) + 14, height: h)
        case 4:
            if open { return CGSize(width: 470, height: h + 352) }
            if current != nil { return CGSize(width: 660, height: h + 96) }
            if !waiting.isEmpty { return CGSize(width: w + 2 * 56 + 14, height: h) }
            if !working.isEmpty { return CGSize(width: w + 2 * 36 + 14, height: h) }
            return CGSize(width: w + 14, height: h)
        case 5:
            guard lead != nil else { return CGSize(width: w + 14, height: h) }
            return CGSize(width: 1180, height: open ? h + 46 : h)
        default:
            if open { return CGSize(width: 800, height: h + 18 + CGFloat(min(max(sessions.count, 1), 4)) * 86 + 6) }
            if !waiting.isEmpty { return CGSize(width: w + 2 * 110 + 14, height: h) }
            if !working.isEmpty { return CGSize(width: w + 2 * 36 + 14, height: h) }
            return CGSize(width: w + 14, height: h)
        }
    }
}

// MARK: - Look

extension Color {
    // brand/tokens.json: accent-on-ink; good and task lifted for a black surface
    static let amber = Color(red: 0.992, green: 0.729, blue: 0.455)
    static let busy = Color(red: 0.376, green: 0.647, blue: 0.980)
    static let fine = Color(red: 0.290, green: 0.871, blue: 0.502)
    static let paper = Color(red: 0.953, green: 0.937, blue: 0.902)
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

// MARK: - Animated Vassy mark (brand/logo/mark-on-ink.svg: three bars narrowing to the one answer that is yours)

enum MarkMode { case idle, working, waiting, done }

struct VassyMark: View {
    var mode: MarkMode
    var size: CGFloat = 16
    var pixel = false

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, sz in pixel ? drawPixel(&ctx, sz, t) : drawSmooth(&ctx, sz, t) }
        }
        .frame(width: pixel ? size * 1.55 : size, height: size)
    }

    // the SVG's bars: x, y, width, opacity (height 17, fully rounded) in a 100×100 box
    static let bars: [(CGFloat, CGFloat, CGFloat, Double)] = [(12, 19, 76, 0.30), (25, 41.5, 50, 0.68), (38, 64, 24, 1)]

    func bar(_ ctx: inout GraphicsContext, _ k: CGFloat, x: CGFloat, y: CGFloat, w: CGFloat, color: Color, glow: CGFloat = 0) {
        guard w > 0.5 else { return }
        let r = CGRect(x: x * k, y: y * k, width: w * k, height: 17 * k)
        var c = ctx
        if glow > 0 { c.addFilter(.shadow(color: Color.amber.opacity(0.9), radius: glow * k)) }
        c.fill(Path(roundedRect: r, cornerRadius: 8.5 * k), with: .color(color))
    }

    func drawSmooth(_ ctx: inout GraphicsContext, _ sz: CGSize, _ t: Double) {
        let k = sz.width / 100
        switch mode {
        case .working:
            // the queue moves: each bar slides one place down, narrows, and the last one turns into the answer and leaves
            let phase = (t / 0.95).truncatingRemainder(dividingBy: 1)
            let eased = phase < 0.5 ? 2 * phase * phase : 1 - pow(-2 * phase + 2, 2) / 2
            for i in 0..<4 {
                let p = CGFloat(i) - 1 + CGFloat(eased)            // -1 … 3
                guard p > -1, p < 3 else { continue }
                let widths: [CGFloat] = [76, 50, 24, 0]
                let lo = max(0, min(2, Int(floor(p)))), f = p - CGFloat(lo)
                let w = p < 0 ? 76 * (1 + p) : widths[lo] + (widths[lo + 1] - widths[lo]) * f
                let y = 19 + p * 22.5
                let alpha: Double = p < 0 ? 0.3 * Double(1 + p) : p < 1 ? 0.3 + 0.38 * Double(p) : p < 2 ? 0.68 + 0.32 * Double(p - 1) : Double(3 - p)
                let accent = p > 1.5
                bar(&ctx, k, x: 50 - w / 2, y: y, w: w, color: (accent ? Color.amber : Color.paper).opacity(alpha))
            }
        case .waiting:
            let pulse = 0.5 + 0.5 * sin(t * 4.2)
            for (i, b) in Self.bars.enumerated() {
                if i == 2 {
                    let w = b.2 + CGFloat(pulse) * 8
                    bar(&ctx, k, x: 50 - w / 2, y: b.1, w: w, color: .amber, glow: 4 + CGFloat(pulse) * 10)
                } else {
                    bar(&ctx, k, x: b.0, y: b.1, w: b.2, color: Color.paper.opacity(b.3 * (0.75 + 0.25 * pulse)))
                }
            }
        case .done, .idle:
            for (i, b) in Self.bars.enumerated() {
                let c: Color = i == 2 ? (mode == .done ? .fine : .amber) : .paper
                bar(&ctx, k, x: b.0, y: b.1, w: b.2, color: c.opacity((i == 2 ? 1 : b.3) * (mode == .idle ? 0.55 : 1)))
            }
        }
    }

    // the same mark as an LED dot matrix: 11 × 7 dots, bars of 9, 5 and 3 dots
    func drawPixel(_ ctx: inout GraphicsContext, _ sz: CGSize, _ t: Double) {
        let cols = 11, rows = 7
        let d = min(sz.width / CGFloat(cols), sz.height / CGFloat(rows)), dot = d * 0.72
        let ox = (sz.width - d * CGFloat(cols)) / 2, oy = (sz.height - d * CGFloat(rows)) / 2
        func lit(_ c: Int, _ r: Int) -> Int? {            // which bar a dot belongs to
            if r == 1 && (1...9).contains(c) { return 0 }
            if r == 3 && (3...7).contains(c) { return 1 }
            if r == 5 && (4...6).contains(c) { return 2 }
            return nil
        }
        for r in 0..<rows {
            for c in 0..<cols {
                var color = Color.white.opacity(0.07)
                let wave = sin(t * 7 - Double(c) * 0.55 - Double(r) * 0.9)
                if let b = lit(c, r) {
                    let base = Self.bars[b].3
                    switch mode {
                    case .working:
                        let a = base * (0.35 + 0.65 * max(0, wave))
                        color = (b == 2 ? Color.amber : Color.paper).opacity(b == 2 ? 0.45 + 0.55 * max(0, wave) : a)
                    case .waiting:
                        if b == 2 {
                            let chase = Int((t * 6).truncatingRemainder(dividingBy: 3))
                            color = Color.amber.opacity(c - 4 == chase ? 1 : 0.55)
                        } else { color = Color.paper.opacity(base) }
                    case .done: color = (b == 2 ? Color.fine : Color.paper).opacity(b == 2 ? 1 : base)
                    case .idle: color = (b == 2 ? Color.amber : Color.paper).opacity((b == 2 ? 1 : base) * 0.55)
                    }
                } else if mode == .working {
                    color = Color.white.opacity(0.06 + 0.16 * pow(max(0, wave), 12))
                } else if mode == .waiting, r == 6 || r == 4, (3...7).contains(c) {
                    let ring = 0.5 + 0.5 * sin(t * 4.2 - (r == 6 ? 0.8 : 0))
                    color = Color.amber.opacity(0.05 + 0.25 * ring * (r == 6 ? 0.6 : 1))
                }
                let rect = CGRect(x: ox + CGFloat(c) * d + (d - dot) / 2, y: oy + CGFloat(r) * d + (d - dot) / 2, width: dot, height: dot)
                ctx.fill(Path(roundedRect: rect, cornerRadius: dot * 0.28), with: .color(color))
            }
        }
    }
}

// MARK: - Container

struct Notch: View {
    @ObservedObject var m: Model
    var body: some View {
        let sz = m.size, r = m.shoulder
        let ear = max(0, (sz.width - 2 * r - m.notchW) / 2)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 9) {
                    if m.variant != 5 && ear > 20 { VassyMark(mode: m.mark, size: 15, pixel: m.pixel) }
                    left
                }.padding(.leading, 12).frame(width: ear, height: m.notchH, alignment: .leading).clipped()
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
        .overlay(NotchShape(top: r, bottom: m.bottomRadius).stroke(Color.white.opacity(m.open ? 0.10 : 0), lineWidth: 1))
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
        case 4:
            if !m.waiting.isEmpty {
                HStack(spacing: 6) { Pulse(color: .amber); Text("\(m.waiting.count)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white) }
            } else if !m.working.isEmpty { Spinner(size: 11) }
        case 5:
            if let s = m.lead {
                HStack(spacing: 8) {
                    Status(phase: s.phase, size: 11)
                    Text(s.project).font(.system(size: 12, weight: .bold)).foregroundStyle(color(s.phase))
                    Text(s.state.isEmpty ? s.title : s.state).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
        case 6:
            if let s = m.waiting.first {
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        Circle().fill(Color.fine).frame(width: 5, height: 5)
                        Rectangle().fill(Color.white.opacity(0.3)).frame(width: 8, height: 1.5)
                        Pulse(color: .amber, size: 5)
                        Rectangle().fill(Color.white.opacity(0.3)).frame(width: 8, height: 1.5)
                        Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1.2).frame(width: 6, height: 6)
                    }
                    Text(s.project).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                }
            } else if !m.working.isEmpty { Spinner(size: 11) }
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
        case 4:
            if !m.waiting.isEmpty { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.4)) }
        case 5:
            if let s = m.lead, !s.recommendation.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.amber)
                    Text(s.recommendation).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                    if let a = s.actions.first {
                        Button { act(s, a) } label: {
                            Text(a).font(.system(size: 11, weight: .bold)).foregroundStyle(.black).lineLimit(1)
                                .padding(.horizontal, 9).frame(height: 20).background(Capsule().fill(Color.amber))
                        }.buttonStyle(.plain).fixedSize()
                    }
                }
            }
        case 6:
            if !m.waiting.isEmpty {
                Text("\(m.waiting.count)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.black)
                    .frame(minWidth: 18, minHeight: 18).background(Circle().fill(Color.amber))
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
        case 2: ShelfDetail(m: m)
        case 3: if m.open { ShelfPlus(m: m) } else { WaitStrip(m: m) }
        case 4: if m.open { FocusDetail(m: m) } else { WaitStrip(m: m) }
        case 5: LineDetail(m: m)
        default: PathDetail(m: m)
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

// MARK: - shared bits for D–G

struct ActionButton: View {
    var text: String
    var primary: Bool
    var wide = false
    var action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: wide ? 13 : 11.5, weight: .bold)).lineLimit(1)
                .foregroundStyle(primary ? Color.black : Color.white.opacity(0.9))
                .padding(.horizontal, 11).frame(maxWidth: wide ? .infinity : nil).frame(height: wide ? 36 : 26)
                .background(RoundedRectangle(cornerRadius: wide ? 11 : 9, style: .continuous)
                    .fill(primary ? Color.amber.opacity(over ? 1 : 0.92) : Color.white.opacity(over ? 0.17 : 0.09)))
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

struct Recommendation: View {
    var text: String
    var big = false
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: big ? 11 : 9.5, weight: .bold)).foregroundStyle(Color.amber).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                if big { Text("EMPFEHLUNG").font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(Color.amber) }
                Text(text).font(.system(size: big ? 13.5 : 11.5, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(big ? 4 : 3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(big ? 12 : 8)
        .background(RoundedRectangle(cornerRadius: big ? 12 : 10, style: .continuous).fill(Color.amber.opacity(0.11)))
        .overlay(alignment: .leading) { if big { RoundedRectangle(cornerRadius: 2).fill(Color.amber).frame(width: 3).padding(.vertical, 10) } }
    }
}

// MARK: - D "Regal+": C with state, recommendation and buttons on every card

struct ShelfPlus: View {
    @ObservedObject var m: Model
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Status(phase: s.phase, size: 12)
                    Text(s.project.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(color(s.phase))
                    Spacer()
                    Text(ago(s.since)).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.4))
                }
                Text(s.title).font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                Text(s.state.isEmpty ? "Noch keine Zusammenfassung." : s.state).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !s.recommendation.isEmpty { Recommendation(text: s.recommendation) }
                if !s.actions.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(Array(s.actions.prefix(2).enumerated()), id: \.offset) { i, a in ActionButton(text: a, primary: i == 0, wide: true) { act(s, a) } }
                    }
                } else if s.phase == .working {
                    Text("Arbeitet …").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.busy)
                }
            }
            .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(over ? 0.12 : 0.08), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(s.phase == .waiting ? Color.amber.opacity(0.5) : Color.white.opacity(0.06), lineWidth: 1))
            .onHover { over = $0 }
        }
    }
}

// D, closed: the waiting session's recommendation with its buttons, no click needed to get there
struct WaitStrip: View {
    @ObservedObject var m: Model
    @State private var sent: String?
    var body: some View {
        if let s = m.current {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(s.project.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(Color.amber)
                        Text("wartet seit \(ago(s.since))").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                        if m.waiting.count > 1 {
                            Button { m.page += 1 } label: {
                                HStack(spacing: 3) { Text("\(m.page % m.waiting.count + 1)/\(m.waiting.count)").monospacedDigit(); Image(systemName: "chevron.right") }
                                    .font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                            }.buttonStyle(.plain)
                        }
                    }
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "sparkle").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.amber).padding(.top, 3)
                        Text(s.recommendation.isEmpty ? (s.question.isEmpty ? s.title : s.question) : s.recommendation)
                            .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id(s.id).transition(.opacity)
                Spacer(minLength: 0)
                if let a = sent {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.fine)
                            Text("„\(a)“ gesendet").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        }
                        Button("Rückgängig") { sent = nil; print("PROTOTYPE would cancel", a) }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .bold)).foregroundStyle(Color.amber)
                    }.frame(width: 210)
                } else {
                    VStack(spacing: 6) {
                        if let a = s.actions.first {
                            ActionButton(text: a, primary: true, wide: true) { send(s, a) }
                        } else {
                            ActionButton(text: "Öffnen", primary: true, wide: true, action: openVassy)
                        }
                        HStack(spacing: 6) {
                            if s.actions.count > 1 { ActionButton(text: s.actions[1], primary: false, wide: true) { send(s, s.actions[1]) } }
                            ActionButton(text: "Später", primary: false, wide: true) { print("PROTOTYPE would snooze", s.id); m.page += 1 }
                        }
                    }.frame(width: 210)
                }
            }
            .padding(.horizontal, 18).padding(.top, 8)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: m.page)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: sent)
        }
    }

    // a short undo window before the answer really goes to the agent
    func send(_ s: Sess, _ a: String) {
        sent = a
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            guard sent == a else { return }
            act(s, a); sent = nil; m.page += 1
        }
    }
}

// MARK: - E "Fokus": one decision at a time, tabs on top

struct FocusDetail: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(Array(m.sessions.prefix(5).enumerated()), id: \.element.id) { i, s in
                    let on = i == m.focus % max(m.sessions.count, 1)
                    Button { m.focus = i } label: {
                        HStack(spacing: 6) {
                            Circle().fill(color(s.phase)).frame(width: 6, height: 6)
                            Text(s.project).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.55))
                        }
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(on ? 0.16 : 0.05)))
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            if let s = m.focused {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(s.agent) · \(s.phase == .waiting ? "wartet seit" : "aktiv vor") \(ago(s.since))").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("STAND").font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(.white.opacity(0.4))
                    Text(s.state.isEmpty ? "Noch keine Zusammenfassung." : s.state).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                if !s.recommendation.isEmpty { Recommendation(text: s.recommendation, big: true) }
                Spacer(minLength: 0)
                if let first = s.actions.first {
                    VStack(spacing: 8) {
                        ActionButton(text: first, primary: true, wide: true) { act(s, first) }
                        HStack(spacing: 8) {
                            ForEach(s.actions.dropFirst().prefix(2), id: \.self) { a in ActionButton(text: a, primary: false, wide: true) { act(s, a) } }
                            ActionButton(text: "Öffnen", primary: false, wide: true, action: openVassy)
                        }
                    }
                } else {
                    ActionButton(text: "Öffnen", primary: false, wide: true, action: openVassy)
                }
            } else {
                Text("Alles ruhig. Kein Agent braucht dich.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: m.focus)
    }
}

// MARK: - F "Zeile": everything in the menu bar line; hover adds the buttons

struct LineDetail: View {
    @ObservedObject var m: Model
    var body: some View {
        HStack(spacing: 8) {
            if let s = m.lead {
                Text(s.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                Spacer()
                ForEach(Array(s.actions.prefix(3).enumerated()), id: \.offset) { i, a in ActionButton(text: a, primary: i == 0) { act(s, a) } }
                ActionButton(text: "Später", primary: false) { print("PROTOTYPE would snooze", s.id) }
                ActionButton(text: "Öffnen", primary: false, action: openVassy)
                if m.waiting.count > 1 {
                    Button { m.page += 1 } label: {
                        HStack(spacing: 4) {
                            Text("\(m.page % m.waiting.count + 1)/\(m.waiting.count)").monospacedDigit()
                            Image(systemName: "chevron.right")
                        }.font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.7)).padding(.leading, 6)
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 6)
    }
}

// MARK: - G "Pfad": each session as Stand → Empfehlung → Aktion

struct PathDetail: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(spacing: 6) {
            if m.sessions.isEmpty {
                Text("Alles ruhig. Kein Agent braucht dich.").font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity, minHeight: 70)
            }
            ForEach(m.sessions.prefix(4)) { s in Row(s: s) }
        }
        .padding(.horizontal, 10).padding(.top, 12)
    }

    struct Node: View {
        var icon: String
        var tint: Color
        var label: String
        var text: String
        var spinning = false
        var body: some View {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    Circle().fill(tint.opacity(0.18))
                    if spinning { Spinner(color: tint, size: 10) } else { Image(systemName: icon).font(.system(size: 8.5, weight: .bold)).foregroundStyle(tint) }
                }.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 9, weight: .heavy)).tracking(0.7).foregroundStyle(.white.opacity(0.4))
                    Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    struct Row: View {
        var s: Sess
        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.project.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(0.8).foregroundStyle(color(s.phase))
                    Text(ago(s.since)).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.4))
                }.frame(width: 64, alignment: .leading).padding(.top, 3)
                Node(icon: "checkmark", tint: s.phase == .working ? .busy : .fine, label: "STAND",
                     text: s.state.isEmpty ? s.title : s.state, spinning: s.phase == .working)
                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 16, height: 1.5).padding(.top, 10)
                Node(icon: "sparkle", tint: s.recommendation.isEmpty ? .white.opacity(0.4) : .amber, label: "EMPFEHLUNG",
                     text: s.recommendation.isEmpty ? "—" : s.recommendation)
                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 16, height: 1.5).padding(.top, 10)
                VStack(alignment: .trailing, spacing: 5) {
                    if s.actions.isEmpty {
                        ActionButton(text: "Öffnen", primary: false, action: openVassy)
                    } else {
                        ForEach(Array(s.actions.prefix(2).enumerated()), id: \.offset) { i, a in ActionButton(text: a, primary: i == 0) { act(s, a) } }
                    }
                }.frame(width: 150, alignment: .trailing)
            }
            .padding(10).frame(height: 80, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(s.phase == .waiting ? 0.06 : 0.03)))
        }
    }
}

// MARK: - Prototype control panel

struct Controls: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button { m.variant = (m.variant + Model.variants.count - 1) % Model.variants.count } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Text("\(Model.letters[m.variant]) · \(Model.variants[m.variant])").font(.system(size: 13, weight: .bold)).frame(width: 110)
                Button { m.variant = (m.variant + 1) % Model.variants.count } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            Picker("", selection: $m.source) { ForEach(0..<4) { Text(Model.sources[$0]).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            HStack {
                Toggle("Aufgeklappt halten", isOn: $m.pinned).toggleStyle(.switch).controlSize(.small)
                Toggle("Pixel-Icon", isOn: $m.pixel).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("Beenden") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            Text("PROTOTYP · liest ~/.vassy nur · Maus auf die Notch zum Aufklappen").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(14).frame(width: 440)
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

        let W: CGFloat = 1240, H: CGFloat = 440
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

        controls = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 150), styleMask: [.titled, .closable, .utilityWindow, .hudWindow],
                           backing: .buffered, defer: false)
        controls.title = "Vassy Notch · Prototyp"
        controls.contentView = NSHostingView(rootView: Controls(m: model))
        let vf = NSScreen.main!.visibleFrame
        controls.setFrameOrigin(NSPoint(x: vf.midX - 220, y: vf.minY + 40))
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

    func band() -> NSRect {
        let r = rect(model.size(open: false))
        return NSRect(x: r.minX, y: r.maxY - model.notchH, width: r.width, height: model.notchH)
    }

    func track() {
        let p = NSEvent.mouseLocation
        let notch = rect(CGSize(width: model.notchW + 20, height: model.notchH))
        let inside = model.hover ? rect(model.size(open: true)).insetBy(dx: -10, dy: -10).contains(p)
                                 : band().contains(p) || notch.contains(p)
        if inside {
            outsideSince = nil
            if !model.hover {
                if let c = model.current, let i = model.sessions.firstIndex(of: c) { model.focus = i }
                model.hover = true
            }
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
        for v in 0..<Model.variants.count { for (src, srcName) in [(2, "one"), (3, "three")] { for open in [false, true] {
            let m = Model(notchW: 179, notchH: 32)
            m.variant = v; m.source = src; m.pinned = open
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.32, green: 0.36, blue: 0.5), Color(red: 0.6, green: 0.5, blue: 0.55)], startPoint: .top, endPoint: .bottom)
                Rectangle().fill(Color.white.opacity(0.35)).frame(height: 32)
                Notch(m: m)
            }.frame(width: 1240, height: 440)
            let r = ImageRenderer(content: view); r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(Model.letters[v])-\(srcName)-\(open ? "open" : "closed").png"))
            }
        } } }
    }
    MainActor.assumeIsolated {
        let view = VStack(spacing: 28) {
            ForEach(0..<2) { px in
                HStack(spacing: 36) {
                    ForEach([MarkMode.idle, .working, .waiting, .done], id: \.self) { mode in VassyMark(mode: mode, size: 96, pixel: px == 1) }
                }
            }
        }.padding(40).background(Color.black)
        let r = ImageRenderer(content: view); r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "\(dir)/mark.png"))
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
