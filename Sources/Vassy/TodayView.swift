import SwiftUI

/// The morning briefing: a few things to do next, and behind them, collapsed, every
/// recent session, pull request and issue they were picked from.
struct TodayView: View {
    @ObservedObject var store: Store
    @ObservedObject var today: Today
    @ObservedObject private var support = Support.shared
    @State private var open: Set<Section>
    @State private var confirm: String?   // id of the pull request or issue whose start message waits for its second click

    enum Section: CaseIterable { case sessions, pulls, issues }
    static let rowLimit = 30

    init(store: Store, today: Today, expanded: Bool = false) {
        self.store = store
        self.today = today
        _open = State(initialValue: expanded ? Set(Section.allCases) : [])
    }

    var body: some View {
        let sessions = today.sessions
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let b = today.briefing {
                    if today.isFromToday { recommendations(b, sessions) } else { collecting }
                    if support.starVisible { StarCard(support: support) }
                    notice(b)
                    lists(b, sessions)
                    updated(b)
                } else {
                    collecting
                }
            }
            .padding(16).padding(.bottom, 30)
            .reportsContentHeight()
        }
        .onAppear { today.appear() }
        .onChange(of: store.focusTick) { today.appear() }
    }

    // MARK: Recommendations

    @ViewBuilder private func recommendations(_ b: Briefing, _ sessions: [WorkSession]) -> some View {
        if today.picks.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.good)
                    .frame(width: 28, height: 28).background(Color.good.opacity(0.14), in: Circle())
                Text("Nothing urgent today.").font(.system(size: 15, weight: .semibold))
            }
            .padding(.vertical, 6)
        } else {
            VStack(spacing: 8) {
                ForEach(Array(today.picks.enumerated()), id: \.element.id) { i, pick in
                    card(i + 1, pick, b, sessions)
                }
            }
        }
    }

    private func card(_ n: Int, _ pick: Recommendation, _ b: Briefing, _ sessions: [WorkSession]) -> some View {
        let settled = TodayRules.isSettled(pick, sessions: sessions)
        return HStack(alignment: .top, spacing: 12) {
            Group {
                if settled { Image(systemName: "checkmark").foregroundStyle(Color.good).accessibilityLabel("Done") } else { Text("\(n)") }
            }
            .font(.system(size: 12, weight: .bold)).frame(width: 24, height: 24)
            .background(settled ? Color.good.opacity(0.14) : Color.primary.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                ProjectLabel(name: pick.candidate.project)
                Text(pick.candidate.title).font(.system(size: 15, weight: .semibold))
                    .strikethrough(settled, color: .secondary)
                if !settled {
                    Text(pick.reason).font(.system(size: 13)).foregroundStyle(.secondary)
                    actions(pick.candidate.target, b, sessions).padding(.top, 6)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .opacity(settled ? 0.65 : 1)
    }

    /// The buttons of a recommendation. Titles come from the briefing, but what a button opens or
    /// types is looked up in the collected facts.
    @ViewBuilder private func actions(_ target: Candidate.Target, _ b: Briefing, _ sessions: [WorkSession]) -> some View {
        switch target {
        case .session(let id):
            if let s = sessions.first(where: { $0.item.id == id }) { SessionButtons(store: store, session: s, style: .buttons) }
        case .pull(let id):
            if let p = b.pulls.first(where: { $0.id == id }) { gitHubButtons(p, .buttons) }
        case .issue(let id):
            if let i = b.issues.first(where: { $0.id == id }) { gitHubButtons(i, .buttons) }
        }
    }

    private func gitHubButtons(_ p: PullRequest, _ style: SmallButton.Look) -> some View {
        GitHubButtons(store: store, id: p.id, name: "Open PR", url: p.url, message: Messages.start(pull: p.number),
                      repo: today.repo(p.repo), style: style, confirm: $confirm)
    }
    private func gitHubButtons(_ i: Issue, _ style: SmallButton.Look) -> some View {
        GitHubButtons(store: store, id: i.id, name: "Open issue", url: i.url, message: Messages.start(issue: i.number),
                      repo: today.repo(i.repo), style: style, confirm: $confirm)
    }

    // MARK: GitHub on, off or in trouble

    @ViewBuilder private func notice(_ b: Briefing) -> some View {
        if !today.githubEnabled {
            HStack(alignment: .center, spacing: 12) {
                note("Show pull requests and issues too? Vassy uses your signed-in gh and stores no token.")
                Spacer(minLength: 4)
                SmallButton(title: "Turn on", look: .buttons) { today.githubEnabled = true }
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        } else {
            switch b.problem {
            case .notInstalled: warning("GitHub CLI not found. Install it with: brew install gh")
            case .notSignedIn: warning("GitHub CLI is not signed in. Run: gh auth login")
            case .unreachable:
                warning("GitHub was not reachable." + (b.githubAt.map { " Showing the state from \(Self.time($0))." } ?? ""))
            case nil: EmptyView()
            }
            if !b.failedRepos.isEmpty { warning("Could not read: " + b.failedRepos.joined(separator: ", ")) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func warning(_ text: String) -> some View {
        Label { note(text).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.waiting) }
            .font(.system(size: 12.5)).padding(.horizontal, 6)
    }

    // MARK: The lists behind it

    @ViewBuilder private func lists(_ b: Briefing, _ sessions: [WorkSession]) -> some View {
        let people = b.pulls.filter { !$0.isBot }.sorted { ($0.isMine ? 1 : 0, $0.updatedAt) > ($1.isMine ? 1 : 0, $1.updatedAt) }
        let bots = Dictionary(grouping: b.pulls.filter(\.isBot), by: \.repo).sorted { $0.key < $1.key }
        let botCount = bots.reduce(0) { $0 + $1.value.count }
        let issues = b.issues.sorted { ($0.assignedToMe ? 1 : 0, $0.updatedAt) > ($1.assignedToMe ? 1 : 0, $1.updatedAt) }
        VStack(alignment: .leading, spacing: 4) {
            if !sessions.isEmpty {
                header(.sessions, "Where you left off · \(sessions.count)")
                if open.contains(.sessions) {
                    ForEach(sessions, id: \.item.id) { s in
                        TodayRow(project: s.item.project.name, title: s.item.title, detail: Shortlist.standing(s, now: Date()), more: s.item.summary?.state) {
                            SessionButtons(store: store, session: s, style: .links)
                        }
                    }
                }
            }
            if !b.pulls.isEmpty {
                header(.pulls, "Pull requests · \(people.count)\(b.hasMorePulls ? "+" : "")", extra: botCount == 0 ? nil : "+ \(botCount) from bots")
                if open.contains(.pulls) {
                    ForEach(people.prefix(Self.rowLimit)) { p in
                        TodayRow(project: p.repo, title: "#\(p.number) \(p.title)", detail: detail(p)) { gitHubButtons(p, .links) }
                    }
                    rest(people.count, b.hasMorePulls)
                    ForEach(bots, id: \.key) { repo, list in
                        TodayRow(project: repo, title: "\(list.count) from bots", detail: nil) {
                            if let url = GitHubFacts.link("https://github.com/\(repo)/pulls") {
                                SmallButton(title: "Open list", look: .links) { NSWorkspace.shared.open(url) }
                            }
                        }
                    }
                }
            }
            if !issues.isEmpty {
                header(.issues, "Issues · \(issues.count)\(b.hasMoreIssues ? "+" : "")")
                if open.contains(.issues) {
                    ForEach(issues.prefix(Self.rowLimit)) { i in
                        TodayRow(project: i.repo, title: "#\(i.number) \(i.title)",
                                 detail: (i.assignedToMe ? "Assigned to you, updated " : "Updated ") + Shortlist.ago(i.updatedAt, Date())) { gitHubButtons(i, .links) }
                    }
                    rest(issues.count, b.hasMoreIssues)
                }
            }
        }
    }

    private func detail(_ p: PullRequest) -> String {
        let who = p.isMine ? (p.isDraft ? "Your draft" : "Yours") : (p.isDraft ? "Draft by \(p.author)" : "By \(p.author)")
        return "\(who) · \(Shortlist.pullReason(p)), updated \(Shortlist.ago(p.updatedAt, Date()))"
    }

    @ViewBuilder private func rest(_ count: Int, _ isMore: Bool) -> some View {
        if count > Self.rowLimit { note("and \(count - Self.rowLimit)\(isMore ? "+" : "") more on GitHub").padding(.horizontal, 10).padding(.vertical, 4) }
    }

    private func header(_ section: Section, _ title: String, extra: String? = nil) -> some View {
        let isOpen = open.contains(section)
        return Button { if isOpen { open.remove(section) } else { open.insert(section) } } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let extra { Text(extra).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.horizontal, 6).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "expanded" : "collapsed")
    }

    // MARK: Foot

    private var collecting: some View {
        VStack(alignment: .leading, spacing: 12) {
            LoadingBar().frame(height: 3)
            note("Looking at your sessions …")
        }
        .padding(.vertical, 6)
    }

    private func updated(_ b: Briefing) -> some View {
        HStack(spacing: 8) {
            // While a new briefing is made, the lists are still the ones from this time.
            Text("Updated \(Self.time(b.madeAt))")
            Spacer()
            if today.isCollecting {
                ProgressView().controlSize(.mini)
            } else {
                Button { today.collect() } label: { Image(systemName: "arrow.clockwise").contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Look again and pick anew").accessibilityLabel("Refresh")
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 6)
    }

    /// "08:12", with the date in front when it was not today.
    private static func time(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
}

// MARK: - Parts

struct ProjectLabel: View {
    let name: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().frame(width: 8, height: 8)
            Text(name.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.6).lineLimit(1)
        }
        .foregroundStyle(Projects.color(for: name))
    }
}

/// A small action: a bordered button on a card, a plain link in a list row.
struct SmallButton: View {
    enum Look { case buttons, links }
    let title: String
    let look: Look
    var primary = false
    let action: () -> Void

    var body: some View {
        switch look {
        case .buttons:
            Button(action: action) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(ActionStyle(kind: primary ? .primary : .secondary))
        case .links:
            Button(action: action) { Text(title).lineLimit(1).contentShape(Rectangle()) }
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accentColor)
        }
    }
}

struct TodayRow<Buttons: View>: View {
    let project: String
    let title: String
    let detail: String?
    var more: String?
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(project).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary).lineLimit(1)
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(title)
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) }
            if let more, !more.isEmpty { Text(more).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) }
            buttons.padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Open and Ask for status for a live session, Resume for an ended one.
struct SessionButtons: View {
    @ObservedObject var store: Store
    let session: WorkSession
    let style: SmallButton.Look

    var body: some View {
        let item = session.item
        HStack(spacing: style == .links ? 14 : 8) {
            if session.ended {
                if item.event.agentKind == .claude, Terminal.shellFolder(item.folder) != nil {
                    SmallButton(title: "Resume", look: style, primary: true) { store.resume(item) }
                        .help("Opens this conversation again in its folder: claude --resume \(item.id)")
                }
            } else {
                if item.tty != nil { SmallButton(title: "Open", look: style, primary: true) { store.open(item) } }
                if item.canAskStatus {
                    SmallButton(title: "Ask for status", look: style) { store.askStatus(item) }
                        .help("Types into the session: \(Messages.status(language: Summarizer.language))")
                }
            }
        }
    }
}

/// Opens the page, or starts an agent on it. The exact message is shown first and needs a second click.
struct GitHubButtons: View {
    @ObservedObject var store: Store
    let id: String
    let name: String
    let url: String
    let message: String
    let repo: KnownRepo?
    let style: SmallButton.Look
    @Binding var confirm: String?

    /// A recommendation and its row in the list are two places; only the clicked one unfolds.
    private var key: String { "\(style) \(id)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: style == .links ? 14 : 8) {
                if let link = GitHubFacts.link(url) {
                    SmallButton(title: name, look: style, primary: true) { NSWorkspace.shared.open(link) }
                }
                if repo != nil, confirm != key { SmallButton(title: "Start session", look: style) { confirm = key } }
            }
            if let repo, confirm == key { confirmation(repo) }
        }
    }

    private func confirmation(_ repo: KnownRepo) -> some View {
        let agent = Agent(rawValue: repo.agent) ?? .claude
        return VStack(alignment: .leading, spacing: 8) {
            Text("Opens \(agent.name) in \((repo.folder as NSString).abbreviatingWithTildeInPath) with:")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text("“\(message)”").font(.system(size: 11.5, design: .monospaced))
            if store.isBusy(folder: repo.folder) {
                Label("Another session is open in this folder.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Color.waiting)
            }
            HStack(spacing: 8) {
                SmallButton(title: agent == .grok ? "Open and copy" : "Open and send", look: .buttons, primary: true) {
                    confirm = nil
                    store.start(message, in: repo)
                }
                SmallButton(title: "Cancel", look: .buttons) { confirm = nil }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
}
