import AppKit
import UserNotifications

/// Makes the daily briefing: collects what sessions, git and, if switched on, GitHub say, lets
/// `Recommender` choose, and keeps the result in ~/.vassy. The rules are in `TodayRules`.
@MainActor
final class Today: ObservableObject {
    nonisolated static let notificationId = "vassy-today"

    @Published private(set) var briefing: Briefing?
    @Published private(set) var git: [String: GitState] = [:]   // by session folder
    @Published private(set) var isCollecting = false

    /// Off until the user switches it on: with it, titles of pull requests and issues reach the summarizer CLI.
    @Published var githubEnabled = UserDefaults.standard.bool(forKey: "githubEnabled") {
        didSet {
            UserDefaults.standard.set(githubEnabled, forKey: "githubEnabled")
            guard githubEnabled != oldValue else { return }
            if githubEnabled { collect() } else if let b = briefing { briefing = TodayRules.withoutGitHub(b); saveBriefing() }
        }
    }
    /// How many recommendations at most.
    @Published var most = Recommender.allowed(UserDefaults.standard.integer(forKey: "recommendations")) {
        didSet {
            UserDefaults.standard.set(most, forKey: "recommendations")
            // Fewer is only a shorter list; for more, the model has to pick again.
            if most > oldValue { collect() }
        }
    }
    /// Today's recommendations, as many as the user wants to see.
    var picks: [Recommendation] { Array((briefing?.picks ?? []).prefix(most)) }

    @Published var notifies = UserDefaults.standard.object(forKey: "todayNotification") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notifies, forKey: "todayNotification") }
    }

    private let store: Store
    private let isSnapshot: Bool   // for --snapshot: shows what is stored, collects and announces nothing
    private var repos: [KnownRepo] = []
    private var checked: Set<String> = []   // folders git was asked about since the app started
    private var retries = 0, triedAt: Date?
    private var isReadingGit = false
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var briefingFile: URL { Paths.base.appendingPathComponent("today.json") }
    private var reposFile: URL { Paths.base.appendingPathComponent("repos.json") }

    init(store: Store, isSnapshot: Bool = false) {
        self.store = store
        self.isSnapshot = isSnapshot
        if let d = try? Data(contentsOf: briefingFile), let b = try? JSONDecoder().decode(Briefing.self, from: d) {
            briefing = githubEnabled ? b : TodayRules.withoutGitHub(b)
        }
        if let d = try? Data(contentsOf: reposFile), let r = try? JSONDecoder().decode([KnownRepo].self, from: d) {
            repos = r.filter { GitState.isSlug($0.slug) }
        }
    }

    /// Looks once a minute, and when the screen wakes, whether there is something to do.
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    private func tick() {
        // While the display sleeps nobody is there; the briefing would be hours old when they come.
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        if isDue { collect(byUser: false) } else { noteRepos() }
    }

    private var isDue: Bool {
        !isSnapshot && TodayRules.isDue(last: briefing, today: TodayRules.day(Date()), githubEnabled: githubEnabled, retries: retries,
                         triedAt: triedAt, now: Date())
    }

    /// Yesterday's recommendations are not shown as today's.
    var isFromToday: Bool { briefing?.day == TodayRules.day(Date()) }

    /// The tab is on screen: make the day's briefing if it is missing, and look at git again.
    func appear() {
        if isDue { collect(byUser: false) } else { readGit() }
    }

    /// Live sessions, those that wait first and in queue order, then the ended ones.
    var sessions: [WorkSession] {
        let live = (store.queue + store.running + store.done).map {
            WorkSession(item: $0, git: state(of: $0), ended: false,
                        isReporting: TodayRules.isReporting($0, askedAt: store.statusAskedAt[$0.id]))
        }
        return live + store.ended.map { WorkSession(item: $0, git: state(of: $0), ended: true) }
    }
    private func state(of item: SessionItem) -> GitState? { item.folder.flatMap { git[$0] } }

    /// Where a repository lies on this Mac; nil when that is not known or the folder is gone.
    func repo(_ slug: String) -> KnownRepo? { repos.first { $0.slug == slug && Terminal.shellFolder($0.folder) != nil } }

    // MARK: - Collecting

    /// Makes a new briefing. `byUser`: the refresh button or the GitHub switch, not the timer.
    func collect(byUser: Bool = true) {
        guard !isCollecting else { return }
        isCollecting = true
        let now = Date(), day = TodayRules.day(now)
        let last = briefing, list = sessions, known = repos, gitHub = githubEnabled, most = most
        let isRetry = !byUser && last?.day == day
        if last?.day != day { retries = 0 }
        triedAt = now
        // Read directly, so that switching it off also stops a collection that is under way.
        let isWanted: @Sendable () -> Bool = { UserDefaults.standard.bool(forKey: "githubEnabled") }
        Task.detached(priority: .utility) { [weak self] in
            let git = GitState.read(folders: list.compactMap(\.item.folder))
            let work = list.map { WorkSession(item: $0.item, git: $0.item.folder.flatMap { git[$0] }, ended: $0.ended) }
            let repos = TodayRules.remember(known, seen: Today.seen(work), now: now)
            let loaded = gitHub ? GitHubFacts.load(repos: repos.map(\.slug), isWanted: isWanted) : nil
            let result = isWanted() ? loaded : nil
            // Still offline: what is there stays, and the model is not asked a second time.
            let made = isRetry && result?.problem == .unreachable ? nil
                : TodayRules.brief(last: last, day: day, now: now, sessions: work, github: result) { Recommender.pick($0, most: most) }
            await self?.finish(made, git: git, hadGitHub: result != nil, most: most, byUser: byUser)
        }
    }

    private func finish(_ made: Briefing?, git: [String: GitState], hadGitHub: Bool, most: Int, byUser: Bool) {
        isCollecting = false
        self.git = git
        checked.formUnion(sessions.compactMap(\.item.folder))
        noteRepos()
        if let made {
            briefing = githubEnabled ? made : TodayRules.withoutGitHub(made)
            saveBriefing()
        } else {
            retries += 1
        }
        if githubEnabled && !hadGitHub || self.most > most { collect(); return }   // switched on, or more wanted, meanwhile
        announce(silently: byUser)
    }

    /// Git moves on during the day, so its part is read again whenever the tab is shown.
    func readGit() {
        guard !isReadingGit, !isCollecting else { return }
        isReadingGit = true
        let folders = sessions.compactMap(\.item.folder)
        Task.detached(priority: .userInitiated) { [weak self] in
            let git = GitState.read(folders: folders)
            await self?.took(git, of: folders)
        }
    }

    private func took(_ states: [String: GitState], of folders: [String]) {
        isReadingGit = false
        checked.formUnion(folders)
        for f in folders { git[f] = states[f] }
        noteRepos()
    }

    // MARK: - Repositories

    /// Remembers the repositories of the current sessions. Git is only asked about folders not seen before.
    private func noteRepos() {
        let new = Set(sessions.compactMap(\.item.folder)).subtracting(checked)
        if !new.isEmpty, !isReadingGit, !isCollecting { readGit(); return }
        let next = TodayRules.remember(repos, seen: Today.seen(sessions), now: Date())
        guard next != repos else { return }
        repos = next
        if let d = try? JSONEncoder().encode(repos) { try? d.write(to: reposFile, options: .atomic) }
    }

    nonisolated private static func seen(_ sessions: [WorkSession]) -> [KnownRepo] {
        sessions.compactMap { s in
            guard let git = s.git, let slug = git.slug else { return nil }
            return KnownRepo(slug: slug, folder: git.root, agent: s.item.event.agentKind.rawValue,
                             lastSeen: Date(timeIntervalSince1970: s.item.event.at / 1000))
        }
    }

    private func saveBriefing() {
        if let d = try? JSONEncoder().encode(briefing) { try? d.write(to: briefingFile, options: .atomic) }
    }

    // MARK: - First look and notification

    /// True for the first opening of the panel each day, which then shows this tab. Someone
    /// without any session yet is better off with the queue and its explanation.
    func takeFirstLook() -> Bool {
        let day = TodayRules.day(Date())
        guard UserDefaults.standard.string(forKey: "todayLookedAt") != day else { return false }
        if sessions.isEmpty, briefing?.pulls.isEmpty != false, briefing?.issues.isEmpty != false { return false }
        UserDefaults.standard.set(day, forKey: "todayLookedAt")
        if isDue { collect(byUser: false) }
        return true
    }

    /// One notification a day, once nothing more is expected; none for someone who has already looked.
    private func announce(silently: Bool) {
        guard let b = briefing, !TodayRules.isWorthWaiting(b, githubEnabled: githubEnabled, retries: retries), UserDefaults.standard.string(forKey: "todayNotifiedAt") != b.day else { return }
        UserDefaults.standard.set(b.day, forKey: "todayNotifiedAt")
        guard !silently, notifies, !picks.isEmpty, UserDefaults.standard.string(forKey: "todayLookedAt") != b.day else { return }
        let c = UNMutableNotificationContent()
        c.title = "Your day is ready"
        c.body = TodayRules.notificationText(picks)
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Today.notificationId, content: c, trigger: nil))
    }
}
