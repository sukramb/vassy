import SwiftUI
import ServiceManagement

enum Tab {
    case queue, today, all
    var title: String {
        switch self {
        case .queue: return "Queue"
        case .today: return "Today"
        case .all: return "All sessions"
        }
    }
}

/// How tall the panel may get, and who to tell when its content wants another height.
/// The panel grows with its content so everything is visible at a glance, and only
/// scrolls once it would reach the bottom of the screen.
@MainActor
final class PanelLayout: ObservableObject {
    static let width: CGFloat = 520
    @Published var maxHeight: CGFloat = 780
    @Published var tab: Tab = .queue
    // For --snapshot: the Today tab with its lists open, and a plain background, because glass
    // is not drawn into an image and takes the colours of text and icons with it.
    var expandsLists = false, isSnapshot = false
    var onHeight: (CGFloat) -> Void = { _ in }
}

/// The natural height of a scroll view's content.
struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    func reportsContentHeight() -> some View {
        background(GeometryReader { Color.clear.preference(key: ContentHeightKey.self, value: $0.size.height) })
    }

    /// ⌘1…⌘9 when a digit is given, no shortcut otherwise.
    @ViewBuilder func commandDigit(_ n: Int?) -> some View {
        if let n { keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command) } else { self }
    }
}

struct RootView: View {
    @ObservedObject var store: Store
    @ObservedObject var today: Today
    @ObservedObject var layout: PanelLayout
    @ObservedObject var notch: Notch
    @ObservedObject private var updates = Updates.shared
    @ObservedObject private var support = Support.shared
    @State private var contentHeight: CGFloat = 400
    @State private var headerHeight: CGFloat = 80
    @State private var footerHeight: CGFloat = 40

    private var tab: Tab { layout.tab }

    init(store: Store, today: Today, layout: PanelLayout, notch: Notch) {
        self.store = store
        self.today = today
        self.layout = layout
        self.notch = notch
    }

    /// Height of the scrolling part: all of its content, unless that would not fit on screen.
    private var bodyHeight: CGFloat {
        let room = layout.maxHeight - headerHeight - footerHeight - 2
        return max(min(contentHeight, room), 160)
    }
    private var totalHeight: CGFloat { (headerHeight + bodyHeight + footerHeight + 2).rounded(.up) }

    var body: some View {
        VStack(spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            Divider().opacity(0.5)
            Group {
                switch tab {
                case .queue: QueueView(store: store)
                case .today: TodayView(store: store, today: today, expanded: layout.expandsLists)
                case .all: OverviewView(store: store)
                }
            }
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
            .frame(height: bodyHeight, alignment: .top)
            Divider().opacity(0.5)
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .frame(width: PanelLayout.width, height: totalHeight, alignment: .top)
        .onChange(of: totalHeight, initial: true) { layout.onHeight(totalHeight) }
        .overlay(alignment: .bottom) { toast }
        .modifier(GlassBackground(isPlain: layout.isSnapshot))
        .animation(.snappy(duration: 0.25), value: store.queue.first?.id)
        .animation(.easeOut(duration: 0.2), value: store.toast)
        .animation(.easeOut(duration: 0.2), value: support.nudgeVisible)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tab.title).font(.system(size: 17, weight: .bold))
                Spacer()
                Picker("", selection: $layout.tab) {
                    Text("Queue").tag(Tab.queue)
                    Text("Today").tag(Tab.today)
                    Text("All").tag(Tab.all)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            if tab == .queue { ProgressBar(done: store.handledToday, open: store.queue.count, urgentFirst: $store.urgentFirst) }
            if tab == .queue, !store.closable.isEmpty { tidyHint }
            if support.nudgeVisible { SupportNudge(support: support) }
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
    }

    /// Finished sessions keep their Terminal tabs open; this points to where they can be closed.
    private var tidyHint: some View {
        let n = store.closable.count
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.circle").foregroundStyle(Color.good)
            Text("\(n) finished session\(n == 1 ? " is" : "s are") still open in your terminal")
            Spacer()
            Button("Tidy up") { layout.tab = .all }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Color.accentColor)
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            let busy = store.running.count
            Text(busy == 0 ? "No session is working" : "Working right now: \(busy)")
            if let version = updates.available {
                Button("Update to \(version)") { updates.check() }
                    .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Color.waiting)
                    .help("Downloads the new version and restarts Vassy")
            }
            Spacer()
            Button { NSWorkspace.shared.open(Support.link) } label: {
                Text("\(Image(systemName: "cup.and.saucer.fill")) Buy me a coffee").contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Vassy is free. Opens buymeacoffee.com")
            Text("⌥⌘C").fontWeight(.semibold)
            SettingsMenu(today: today, notch: notch)
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 18).padding(.vertical, 10)
    }

    @ViewBuilder private var toast: some View {
        if let t = store.toast {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                Text(t).lineLimit(2)
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.thickMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
            .padding(.bottom, 52)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The gear, in the panel and in the notch.
struct SettingsMenu: View {
    @ObservedObject var today: Today
    @ObservedObject var notch: Notch
    @ObservedObject private var updates = Updates.shared

    var body: some View {
        Menu {
            SettingsMenuItems(today: today, notch: notch)
        } label: { Image(systemName: "gearshape") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Settings")
    }
}

struct GlassBackground: ViewModifier {
    var isPlain = false
    func body(content: Content) -> some View {
        if isPlain {
            content.background(Color(nsColor: .windowBackgroundColor))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

struct ProgressBar: View {
    let done: Int
    let open: Int
    @Binding var urgentFirst: Bool
    var body: some View {
        let total = done + open
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(open == 0 ? (done == 0 ? "Nothing waiting" : "All \(done) done")
                               : "\(done) of \(total) done · \(open) left")
                Spacer()
                Button { urgentFirst.toggle() } label: {
                    Label(urgentFirst ? "Urgent first" : "Oldest first", systemImage: "arrow.up.arrow.down")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(urgentFirst ? "What blocks an agent and takes one click comes first. Click for oldest first."
                                  : "The longest-waiting session comes first. Click for urgent first.")
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(0..<max(total, 1), id: \.self) { i in
                    Capsule().fill(i < done ? Color.good : Color.primary.opacity(0.12)).frame(height: 5)
                }
            }
        }
    }
}

// MARK: - Queue

struct QueueView: View {
    @ObservedObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let current = store.queue.first {
                    CurrentCard(store: store, item: current).id(current.id)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))
                    let rest = Array(store.queue.dropFirst())
                    if !rest.isEmpty {
                        SectionTitle(text: "Up next · \(rest.count)")
                        VStack(spacing: 4) {
                            ForEach(Array(rest.enumerated()), id: \.element.id) { idx, item in
                                NextRow(item: item, position: idx + 2) { store.pullForward(item) }
                            }
                        }
                    }
                } else {
                    EmptyQueue(running: store.running.count)
                }
            }
            .padding(16).padding(.bottom, 30)
            .reportsContentHeight()
        }
    }
}

struct SectionTitle: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.8)
            .foregroundStyle(color).padding(.horizontal, 6)
    }
}

struct ProjectChip: View {
    let item: SessionItem
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(item.project.color).frame(width: 8, height: 8)
            Text(item.project.name.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.6)
                .foregroundStyle(item.project.color)
            if item.showAgent { AgentTag(name: item.agentName) }
        }
    }
}

/// Names the agent a session belongs to; only shown when several agents are in use.
struct AgentTag: View {
    let name: String
    var body: some View {
        Text(name).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.07), in: Capsule())
    }
}

/// A thin bar with a segment that keeps sliding across: work is going on, length unknown.
/// With Reduce Motion it stays still and only shows that something is loading.
struct LoadingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, seg = max(w * 0.32, 40)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.waiting.opacity(0.12))
                if reduceMotion {
                    Capsule().fill(Color.waiting.opacity(0.45))
                } else {
                    TimelineView(.animation) { ctx in
                        // one sweep every 1.2 s, linear: a progress loop should not ease
                        let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        Capsule()
                            .fill(LinearGradient(colors: [Color.waiting.opacity(0), Color.waiting, Color.waiting.opacity(0)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: seg)
                            .offset(x: -seg + (w + seg) * t)
                    }
                }
            }
            .clipShape(Capsule())
        }
    }
}

/// A grey placeholder line for text that is still on its way.
struct SkeletonLine: View {
    var width: CGFloat              // share of the available width
    var height: CGFloat = 11
    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: height / 2).fill(Color.primary.opacity(0.09))
                .frame(width: geo.size.width * width, height: height)
        }
        .frame(height: height)
    }
}

struct KindBadge: View {
    let item: SessionItem
    var body: some View {
        let task = item.isTask
        Text(task ? "Your task" : "Decision")
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(task ? Color.task : Color.waiting)
            .background((task ? Color.task : Color.waiting).opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct CurrentCard: View {
    @ObservedObject var store: Store
    let item: SessionItem
    @State private var draft = ""
    @State private var confirm: String?   // text of the action awaiting its second click
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ProjectChip(item: item)
                if item.question != nil { QuestionBadge() }
                else if item.summary != nil { KindBadge(item: item) }
                if item.summary?.live == true { LiveBadge() }
                Spacer()
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(waitedText(since: item.waitingDate, now: ctx.date))
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }

            Text(item.title).font(.system(size: 18, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            if store.urgentFirst, !item.urgency.reasons.isEmpty {
                // Why this card is where it is in the queue.
                Label(item.urgency.reasons.joined(separator: " · "), systemImage: "arrow.up.circle")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.top, -6)
            }

            if let q = item.question {
                // Claude Code's own multiple-choice question, held until it is answered here.
                AskForm(question: q) { store.answer(item, $0) }.id(q.toolUseId)
                questionRow
            } else {
                regularBody
            }
        }
        .padding(18)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .top) {
            // Runs while the summary for the latest reply is being made.
            if item.summarizing {
                LoadingBar().frame(height: 3).padding(.horizontal, 18).padding(.top, 8)
                    .transition(.opacity)
                    .accessibilityLabel("Summarizing")
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardStroke))
        .animation(.easeOut(duration: 0.2), value: item.summarizing)
        .onAppear { focusSoon() }
        .onChange(of: store.focusTick) { focusSoon() }
        .onChange(of: item.summary?.basedOn) { confirm = nil }
    }

    private var questionRow: some View {
        HStack(spacing: 8) {
            Button { store.snooze(item) } label: { KeyLabel(title: "Later", key: "⌘→") }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button { store.answerInTerminal(item) } label: { KeyLabel(title: "Answer in terminal", key: "⌘O") }
                .keyboardShortcut("o", modifiers: .command)
                .help("Shows Claude's own question in its tab and brings the tab to the front")
        }
        .buttonStyle(ActionStyle(kind: .secondary))
        .padding(.top, 4)
    }

    @ViewBuilder private var regularBody: some View {
            if let s = item.summary {
                Text([s.context, s.state].filter { !$0.isEmpty }.joined(separator: " "))
                    .font(.system(size: 13.5)).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .help([s.context, s.state].joined(separator: "\n"))
                if !s.question.isEmpty || !s.recommendation.isEmpty {
                    QuestionBox(item: item, summary: s)
                }
                // Ready-made answers belong to the question they were written for: none while a
                // newer turn is being summarized, and none for an approval dialog.
                if item.summarizing {
                    Label("Summarizing the new reply …", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else if !item.hasCurrentSummary {
                    // E.g. summarizing the newer turn failed: the answers were for an earlier one.
                    Label("These answers were for an earlier reply. Retry the summary or open the terminal.", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else if !item.event.needsPermission {
                    actionButtons(s)
                }
            } else {
                pendingSummary
            }

            if item.event.needsPermission {
                Label(item.event.notification == Hook.grokQuestion
                      ? "\(item.event.agentKind.name) is asking a question in its terminal. Open the tab and answer there."
                      : "\(item.event.agentKind.name) is asking for permission in its terminal. Open the tab and decide there.",
                      systemImage: "hand.raised")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.waiting)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                replyField
                if let tokens = item.contextTokens, ContextMeter.shouldHint(tokens) { contextHint(tokens) }
            }
            bottomRow
    }

    private var asks: Bool { item.question != nil || (!item.isTask && item.summary != nil) }
    private var cardFill: Color { asks ? Color.waiting.opacity(0.08) : Color.primary.opacity(0.04) }
    private var cardStroke: Color { asks ? Color.waiting.opacity(0.35) : Color.primary.opacity(0.08) }

    private func focusSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true }
    }

    @ViewBuilder private var pendingSummary: some View {
        if item.summaryFailed {
            HStack {
                Label("Summary failed", systemImage: "exclamationmark.triangle")
                Spacer()
                Button("Retry") { store.resummarize(item) }
            }
            .font(.system(size: 13)).foregroundStyle(.secondary)
        } else {
            Text("Summarizing …").font(.system(size: 13)).foregroundStyle(.secondary)
            // Where question, options and recommendation will appear, so nothing jumps.
            VStack(alignment: .leading, spacing: 9) {
                SkeletonLine(width: 0.72, height: 14)
                SkeletonLine(width: 0.9)
                SkeletonLine(width: 0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        }
        if let n = item.event.notification {
            Text(n).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func actionButtons(_ s: Summary) -> some View {
        if !s.actions.isEmpty {
            VStack(spacing: 6) {
                ForEach(Array(s.actions.enumerated()), id: \.offset) { i, a in
                    let confirming = confirm == a.text
                    Button {
                        if a.prod == true && !confirming { confirm = a.text; return }
                        confirm = nil
                        store.send(a.text, to: item)
                    } label: {
                        // The exact text that will be typed is always on the button, never
                        // only behind a hover: the label is written by the summarizer.
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                if a.prod == true { Image(systemName: "arrow.up.circle.fill") }
                                Text(confirming ? "Really send this? Click again" : (i == 0 ? "\(a.label)  ·  Recommended" : a.label))
                                Spacer()
                                Text("⌘\(i + 1)").font(.system(size: 11, weight: .medium)).opacity(0.7)
                            }
                            .font(.system(size: 13.5, weight: .semibold))
                            Text("“\(a.text)”").font(.system(size: 11.5, design: .monospaced)).opacity(0.78)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ActionStyle(kind: confirming ? .danger : (i == 0 ? .primary : .secondary)))
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
        }
    }

    private var replyField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your own answer").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("Type or dictate …").foregroundStyle(.secondary)
                            .padding(.leading, 5).padding(.top, 1).allowsHitTesting(false)
                    }
                    TextEditor(text: $draft)
                        .scrollContentBackground(.hidden)
                        .focused($fieldFocused)
                        .frame(minHeight: 56, maxHeight: 110)
                }
                .font(.system(size: 13.5))
                HStack {
                    Label("Ready for typing or your dictation app", systemImage: "mic")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        store.send(text, to: item)
                        draft = ""
                    } label: {
                        HStack(spacing: 8) { Text("Send"); Text("⌘↵").font(.system(size: 11)).opacity(0.75) }
                            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                    }
                    .buttonStyle(ActionStyle(kind: draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .muted : .send))
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(fieldFocused ? Color.accentColor : Color.primary.opacity(0.14),
                                                                     lineWidth: fieldFocused ? 2 : 1))
        }
    }

    /// Shown once the session carries a lot of conversation. Compact types /compact;
    /// Fresh session opens a new window in the same folder.
    private func contextHint(_ tokens: Int) -> some View {
        HStack(spacing: 8) {
            Label("Long context: \(ContextMeter.label(tokens)) tokens", systemImage: "gauge.with.needle")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Button { store.freshSession(item) } label: {
                Text("Fresh session").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).frame(height: 26)
            }
            .buttonStyle(ActionStyle(kind: .secondary))
            Button { store.compact(item) } label: {
                Text("Compact").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).frame(height: 26)
            }
            .buttonStyle(ActionStyle(kind: .secondary))
        }
        .help("Long sessions get slower, cost more and lose early details. Compact types /compact into this session; your question stays open. Fresh session starts a new one in the same folder, in a new window.")
    }

    private var bottomRow: some View {
        HStack(spacing: 8) {
            Button { store.snooze(item) } label: { KeyLabel(title: "Later", key: "⌘→") }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button { store.open(item) } label: { KeyLabel(title: "Open tab", key: "⌘O") }
                .keyboardShortcut("o", modifiers: .command)
            Button { store.dismiss(item) } label: { KeyLabel(title: "Hide", key: "⌘D") }
                .keyboardShortcut("d", modifiers: .command)
            if item.canAskStatus {
                Button { store.askStatus(item) } label: {
                    Text("Ask for status").font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity).frame(height: 32)
                }
                .help("Types into the session: \(Messages.status(language: Summarizer.language)) Your question stays open.")
            }
        }
        .buttonStyle(ActionStyle(kind: .secondary))
        .padding(.top, 4)
    }
}

struct QuestionBox: View {
    let item: SessionItem
    let summary: Summary
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !summary.question.isEmpty {
                Label { Text(summary.question).font(.system(size: 15, weight: .semibold)) } icon: {
                    Image(systemName: "questionmark.circle").foregroundStyle(item.isTask ? Color.task : Color.waiting)
                }
            }
            if let options = summary.options, !options.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(options, id: \.self) { o in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(o.label).font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 6).padding(.vertical, 1.5).frame(minWidth: 22)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                            Text(o.detail).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.85))
                        }
                    }
                }
                .padding(.leading, 26)
            }
            if !summary.recommendation.isEmpty {
                Label {
                    (Text("Recommendation: ").fontWeight(.semibold).foregroundStyle(Color.good) + Text(summary.recommendation))
                        .font(.system(size: 13.5))
                } icon: { Image(systemName: "lightbulb").foregroundStyle(Color.good) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct QuestionBadge: View {
    var body: some View {
        Text("Question")
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(Color.waiting)
            .background(Color.waiting.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Claude Code's AskUserQuestion, answered in the panel. With one question that takes one
/// answer, a click on an option sends it; otherwise options are ticked and sent together.
/// Every question also takes an answer in the user's own words.
struct AskForm: View {
    let question: PendingQuestion
    let submit: ([String: String]) -> Void
    @State private var picked: [Int: [String]] = [:]
    @State private var other: [Int: String] = [:]
    @State private var confirm: String?   // a risky choice that waits for its second click
    @FocusState private var focused: Int?

    private var quick: Bool { question.questions.count == 1 && question.questions[0].multiSelect != true }
    private func text(_ i: Int) -> String { Ask.answerText(picked: picked[i] ?? [], other: other[i] ?? "") }
    private var complete: Bool { question.questions.indices.allSatisfy { !text($0).isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(question.questions.enumerated()), id: \.offset) { i, q in
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            if let h = q.header, !h.isEmpty, question.questions.count > 1 {
                                Text(h.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(.secondary)
                            }
                            Text(q.question).font(.system(size: 15, weight: .semibold))
                            if q.multiSelect == true {
                                Text("Pick any that apply").font(.system(size: 11.5)).foregroundStyle(.secondary)
                            }
                        }
                    } icon: { Image(systemName: "questionmark.circle").foregroundStyle(Color.waiting) }
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 6) {
                        ForEach(Array(q.options.enumerated()), id: \.offset) { j, o in
                            option(i, q, j, o)
                        }
                    }
                    ownWords(i)
                }
            }
            if !quick {
                HStack {
                    Spacer()
                    Button { if complete { send() } } label: {
                        HStack(spacing: 8) {
                            Text(question.questions.count == 1 ? "Send answer" : "Send answers")
                            Text("⌘↵").font(.system(size: 11)).opacity(0.75)
                        }
                        .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                    }
                    .buttonStyle(ActionStyle(kind: complete ? .send : .muted))
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
    }

    private func option(_ i: Int, _ q: PendingQuestion.Item, _ j: Int, _ o: PendingQuestion.Option) -> some View {
        let on = picked[i]?.contains(o.label) == true
        let multi = q.multiSelect == true
        let risky = Summarizer.isRisky(o.label + " " + (o.description ?? ""))
        let confirming = quick && confirm == o.label
        return Button {
            if quick {
                // the same second click as for risky ready-made answers
                if risky && !confirming { confirm = o.label; return }
                submit([q.question: o.label]); return
            }
            var list = picked[i] ?? []
            if multi { if on { list.removeAll { $0 == o.label } } else { list.append(o.label) } }
            else { list = on ? [] : [o.label]; other[i] = "" }
            picked[i] = list
        } label: {
            HStack(alignment: .top, spacing: 9) {
                if !quick {
                    Image(systemName: multi ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle"))
                        .font(.system(size: 13)).padding(.top, 1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        if quick && risky { Image(systemName: "arrow.up.circle.fill") }
                        Text(confirming ? "Really send “\(o.label)”? Click again" : o.label)
                    }
                    .font(.system(size: 13.5, weight: .semibold))
                    if let d = o.description, !d.isEmpty {
                        Text(d).font(.system(size: 12)).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if quick, j < 9 { Text("⌘\(j + 1)").font(.system(size: 11, weight: .medium)).opacity(0.7) }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        // Claude Code marks its own suggestion with "(Recommended)"; only that one stands out.
        .buttonStyle(ActionStyle(kind: confirming ? .danger : (on || (quick && o.label.localizedCaseInsensitiveContains("(recommended)")) ? .primary : .secondary)))
        .commandDigit(quick && j < 9 ? j + 1 : nil)
    }

    /// An answer in the user's own words, as Claude Code's "Other" choice.
    private func ownWords(_ i: Int) -> some View {
        HStack(spacing: 8) {
            TextField("Or answer in your own words …", text: Binding(
                get: { other[i] ?? "" },
                set: { v in
                    other[i] = v
                    if !v.isEmpty, question.questions[i].multiSelect != true { picked[i] = [] }
                }))
                .textFieldStyle(.plain).font(.system(size: 13.5))
                .focused($focused, equals: i)
                .onSubmit { if quick { sendOwn() } else if complete { send() } }
            if quick {
                let empty = (other[0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button { sendOwn() } label: {
                    HStack(spacing: 8) { Text("Send"); Text("⌘↵").font(.system(size: 11)).opacity(0.75) }
                        .font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 10).frame(height: 28)
                }
                .buttonStyle(ActionStyle(kind: empty ? .muted : .send))
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focused == i ? Color.accentColor : Color.primary.opacity(0.14),
                                                                 lineWidth: focused == i ? 2 : 1))
    }

    private func sendOwn() {
        let t = text(0)
        if !t.isEmpty { submit([question.questions[0].question: t]) }
    }

    private func send() {
        var out: [String: String] = [:]
        for (i, q) in question.questions.enumerated() { out[q.question] = text(i) }
        submit(out)
    }
}

struct KeyLabel: View {
    let title: String
    let key: String
    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Text(key).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .font(.system(size: 12.5, weight: .semibold))
        .frame(maxWidth: .infinity).frame(height: 32)
    }
}

struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Color.good).frame(width: 6, height: 6)
            Text("LIVE")
        }
        .font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.good)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(Color.good.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
    }
}

struct ActionStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, send, muted }
    let kind: Kind
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(fg)
            .background(bg.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(kind == .secondary ? Color.primary.opacity(0.16) : .clear))
            .offset(y: hovering && !configuration.isPressed ? -1 : 0)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
    private var bg: Color {
        switch kind {
        case .primary: Color.primary
        case .secondary: Color.clear
        case .danger: Color(red: 0.76, green: 0.25, blue: 0.05)
        case .send: Color.accentColor
        case .muted: Color.primary.opacity(0.07)
        }
    }
    private var fg: Color {
        switch kind {
        case .primary: Color(nsColor: .windowBackgroundColor)
        case .secondary: Color.primary
        case .danger, .send: .white
        case .muted: .secondary
        }
    }
}

struct NextRow: View {
    let item: SessionItem
    let position: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text("\(position)").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 22, height: 22).background(Color.primary.opacity(0.07), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(item.project.name.uppercased()).font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(item.project.color)
                        if item.showAgent { AgentTag(name: item.agentName) }
                        Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                    Text(item.ask ?? "Summarizing …").font(.system(size: 12))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(waitedText(since: item.waitingDate).replacingOccurrences(of: "waiting ", with: ""))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Move to the front")
    }
}

struct EmptyQueue: View {
    let running: Int
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 24, weight: .bold)).foregroundStyle(Color.good)
                .frame(width: 56, height: 56).background(Color.good.opacity(0.14), in: Circle())
            Text("All clear").font(.system(size: 18, weight: .bold))
            Text(running > 0 ? "\(running) session\(running == 1 ? " is" : "s are") still working. As soon as one finishes or has a question, it shows up here."
                             : "As soon as a session finishes or has a question, it shows up here.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity).padding(.top, 90)
    }
}

// MARK: - Overview

struct OverviewView: View {
    @ObservedObject var store: Store
    @State private var filter: Project?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 6) {
                    FilterPill(label: "All", color: .secondary, on: filter == nil) { filter = nil }
                    ForEach(projects, id: \.self) { p in
                        FilterPill(label: p.name, color: p.color, on: filter == p) { filter = p }
                    }
                }
                let q = store.queue.filter(match), r = store.running.filter(match), d = store.done.filter(match)
                if !q.isEmpty {
                    SectionTitle(text: "Needs you · \(q.count)", color: .waiting)
                    ForEach(q) { OverviewRow(store: store, item: $0, style: .waiting) }
                }
                if !r.isEmpty {
                    SectionTitle(text: "Running · \(r.count)")
                    ForEach(r) { OverviewRow(store: store, item: $0, style: .running) }
                }
                if !d.isEmpty {
                    HStack {
                        SectionTitle(text: "Done · \(d.count)")
                        Spacer()
                        let n = store.closable.count
                        if n > 0, filter == nil {
                            Button(store.closing.isEmpty ? "Close all \(n)" : "Closing …") { store.closeAll() }
                                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accentColor)
                                .disabled(!store.closing.isEmpty)
                                .help("Ends each finished Claude Code session with /exit and closes its terminal tab. The conversations stay on disk; claude --resume brings one back.")
                        }
                    }
                    ForEach(d) { OverviewRow(store: store, item: $0, style: .done) }
                }
                if q.isEmpty && r.isEmpty && d.isEmpty {
                    Text("No sessions found.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(16).padding(.bottom, 30)
            .reportsContentHeight()
        }
    }

    private func match(_ i: SessionItem) -> Bool { filter == nil || i.project == filter }
    /// Projects that currently have sessions, in a stable order with "other" last.
    private var projects: [Project] {
        let present = Set((store.queue + store.running + store.done).map(\.project))
        return present.sorted { ($0.isOther ? 1 : 0, $0.name.lowercased()) < ($1.isOther ? 1 : 0, $1.name.lowercased()) }
    }
}

struct FilterPill: View {
    let label: String
    let color: Color
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(label)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 28)
            .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : Color.primary)
            .background(on ? Color.primary : Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct OverviewRow: View {
    enum Style { case waiting, running, done }
    @ObservedObject var store: Store
    let item: SessionItem
    let style: Style

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            icon.frame(width: 18).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.project.name.uppercased()).font(.system(size: 10.5, weight: .bold)).foregroundStyle(item.project.color)
                    if item.showAgent { AgentTag(name: item.agentName) }
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if item.summary?.live == true { LiveBadge() }
                }
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            if style == .done, store.isClosable(item) {
                if store.closing.contains(item.id) {
                    ProgressView().controlSize(.mini)
                } else {
                    Button { store.close(item) } label: { Image(systemName: "xmark.square") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).disabled(!store.closing.isEmpty)
                        .help("Ends this session with /exit and closes its terminal tab. The conversation stays on disk: claude --resume \(item.id)")
                        .accessibilityLabel("Close this session")
                }
            }
            if item.canAskStatus {
                Button { store.askStatus(item) } label: { Image(systemName: "text.bubble") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Ask for status: \(Messages.status(language: Summarizer.language))")
                    .accessibilityLabel("Ask for status")
            }
            Button { store.open(item) } label: { Image(systemName: "arrow.up.forward.square") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Open the terminal tab")
                .accessibilityLabel("Open the terminal tab")
        }
        .padding(10)
        .background(style == .waiting ? Color.waiting.opacity(0.08) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private var subtitle: String {
        switch style {
        case .waiting: return item.ask ?? "Summarizing …"
        case .running: return item.summary.map { "Working · last: \($0.title)" } ?? "Working …"
        case .done: return item.summary?.state ?? ""
        }
    }

    @ViewBuilder private var icon: some View {
        switch style {
        case .waiting: Image(systemName: "questionmark.circle.fill").foregroundStyle(Color.waiting)
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark").foregroundStyle(Color.good)
        }
    }
}

/// The settings, shared by the classic window's gear and the notch's gear: the two are two looks
/// of one app, so they offer the same choices.
struct SettingsMenuItems: View {
    @ObservedObject var today: Today
    @ObservedObject var notch: Notch
    @ObservedObject private var updates = Updates.shared

    var body: some View {
        Section("Vassy") {
            Toggle("Launch at login", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }))
                .help("Starts Vassy when you log in to your Mac.")
            Toggle("Update automatically", isOn: Binding(get: { updates.enabled }, set: { updates.enabled = $0 }))
                .help("Installs new Vassy versions on its own. Off: Vassy only tells you about them.")
            if notch.available {
                Picker("Show Vassy in", selection: $notch.enabled) {
                    Text("Menu bar").tag(false)
                    Text("Notch").tag(true)
                }
                .pickerStyle(.menu)
                .help("Where Vassy lives: the icon in the menu bar, or a black extension of the notch. Never both.")
            }
        }
        Section("Today") {
            Toggle("Pull requests and issues from GitHub", isOn: $today.githubEnabled)
                .help("Adds your repositories' open pull requests and issues to Today's briefing and its recommendations. "
                      + "Uses your gh login; their titles go to the summarizer. Off by default.")
            Toggle("Morning notification", isOn: $today.notifies)
                .help("Sends a notification once a day when Today's briefing is ready.")
            Picker("Recommendations", selection: $today.most) {
                ForEach(Recommender.choices, id: \.self) { Text("Up to \($0)").tag($0) }
            }
            .pickerStyle(.menu)
            .help("How many next steps Today suggests at most.")
        }
        Divider()
        Button("Check for updates…") { updates.check() }
        Button("Agents…") { SetupWindow.show() }
            .help("Choose which coding agents Vassy watches and set up their hooks.")
        Text("Vassy \(Updates.current)")
        Divider()
        Button("Quit") { NSApp.terminate(nil) }
    }
}
