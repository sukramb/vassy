# Today Briefing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A "Today" tab that recommends up to three things to do next, from recent sessions, their git state and, if switched on, GitHub.

**Architecture:** Small files collect facts (`GitState`, `GitHubFacts`), a pure function ranks them (`Shortlist`), the existing summarizer CLI picks and explains (`Picker`). `Today` (an `ObservableObject`) runs this once a day and caches the result in `~/.vassy/today.json`. `TodayView` shows it.

**Tech Stack:** Swift 6, SwiftUI/AppKit, macOS 15+, the user's `git` and `gh`. No new package.

**Spec:** `docs/superpowers/specs/2026-12-22-today-briefing-design.md`

## Global Constraints

- Interface text is English. Model-written reasons use `Summarizer.language`.
- GitHub is off by default (`UserDefaults` key `githubEnabled`). While it is off, `gh` is never started.
- No writes to GitHub. `gh` is only called as `gh pr list`, `gh issue list` and `gh api user`.
- Text from GitHub is never typed into a terminal. Typed messages are fixed; only a number and the language vary.
- `git` and `gh` run without a shell, with a timeout of 10 s (`git`) and 20 s (`gh`).
- Only links that start with `https://github.com/` are opened.
- At most 3 recommendations, at most 12 candidates, one model call per briefing.
- Day change 4:00 local time. Repositories seen in the last 14 days. Ended sessions of the last 3 days. Nothing on GitHub untouched for 30 days is recommended.
- State goes in `~/.vassy` (`Paths.base`).

**How to test.** There is no Swift on the cloud machine. "Run the checks" means: push, then read the `build` job of CI on the pull request (`swift build`, then `--selftest`; every line must start with `ok`). On a Mac: `swift build && "$(swift build --show-bin-path)/Vassy" --selftest`.

## Review Focus

1. **Headless Claude sessions** (scripts, scheduled runs) also write event files. They must not fill "Where you left off". Test in Task 5.
2. **The network is not up yet when the screen wakes.** The first try fails; the briefing must retry instead of staying without GitHub all day. Test in Task 5.
3. **A repository with issues switched off** makes `gh issue list` fail. Its pull requests must still show. Test in Task 2.
4. **Two sessions in one folder** share the same uncommitted files. That is one recommendation, not two. Test in Task 3.
5. **A pull request and the session working on it** are the same piece of work and must not take two of the three places. Test in Task 3.

## Files

| File | Responsibility |
| --- | --- |
| `Sources/Vassy/Command.swift` (new) | Run a program with arguments and a timeout |
| `Sources/Vassy/GitState.swift` (new) | Repository, branch, uncommitted and unpushed work of a folder |
| `Sources/Vassy/GitHubFacts.swift` (new) | Pull requests and issues through `gh` |
| `Sources/Vassy/Shortlist.swift` (new) | Facts to ranked candidates, with a rule-written reason |
| `Sources/Vassy/Picker.swift` (new) | Prompt, model answer, fallback |
| `Sources/Vassy/Today.swift` (new) | When to collect, cache, known repositories, notification |
| `Sources/Vassy/SessionActions.swift` (new) | Fixed messages, Ask for status, Start session, Resume |
| `Sources/Vassy/TodayView.swift` (new) | The tab |
| `Sources/Vassy/TodayChecks.swift` (new, `#if DEBUG`) | Self-tests: `enum TodayChecks { static var all: [(String, Bool)] }` |
| `App.swift`, `Store.swift`, `Views.swift`, `Terminal.swift`, `Tmux.swift`, `Summarizer.swift` | Small hooks named in the tasks |

---

### Task 1: Git state of a folder

**Files:** Create `Command.swift`, `GitState.swift`, `TodayChecks.swift`. Modify `App.swift` (`checks + TodayChecks.all` in the self-test).

**Interfaces, produces:**

```swift
struct CommandResult { var status: Int32; var out: Data; var err: String }
enum Command {
    static func find(_ name: String) -> String?     // the folders of Summarizer.find, plus /usr/bin
    static func run(_ path: String, _ args: [String], timeout: TimeInterval, extraEnv: [String: String] = [:]) -> CommandResult?  // nil: not started or timed out
}
struct GitState: Codable, Equatable {
    var root: String; var slug: String?; var branch: String?   // slug "owner/name", github.com only
    var changed: Int; var untracked: Int; var unpushed: Int?   // unpushed is nil without a remote
    var isUnfinished: Bool { changed > 0 || (unpushed ?? 0) > 0 }
    static func slug(remote: String) -> String?
    static func parseStatus(_ porcelainV2: String) -> (branch: String?, changed: Int, untracked: Int)
    static func read(folder: String) -> GitState?   // blocking, off the main thread
}
```

- [ ] **Step 1: Write the checks**

```swift
("slug from https, ssh and git@", GitState.slug(remote: "https://github.com/acme/shop.git") == "acme/shop"
    && GitState.slug(remote: "git@github.com:acme/shop.git") == "acme/shop"
    && GitState.slug(remote: "ssh://git@github.com/acme/shop") == "acme/shop"),
("no slug from other hosts or odd names", GitState.slug(remote: "https://gitlab.com/acme/shop") == nil
    && GitState.slug(remote: "https://github.com.evil.example/acme/shop") == nil
    && GitState.slug(remote: "https://github.com/--repo/x y") == nil),
("status counts changed and new files apart", GitState.parseStatus(
    "# branch.head fix/a\n1 .M N... 1 1 1 a b f.swift\n2 R. N... 1 1 1 a b R1 n\to\nu UU N... 1 1 1 1 a b c g\n? new.txt\n") == ("fix/a", 3, 1)),
("detached head has no branch", GitState.parseStatus("# branch.head (detached)\n").branch == nil),
("no repository, no state", GitState.read(folder: NSTemporaryDirectory()) == nil),
```

Two more:
  - "new files alone are not unfinished work": 4 untracked files are not `isUnfinished`; 1 unpushed commit is.
  - "a real repository is read": `Command.run` creates a repository in a temporary folder, commits one file, changes it and adds a second. Expect `changed == 1, untracked == 1, unpushed == nil, slug == nil`.

- [ ] **Step 2:** Implement. A slug must match `^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$`. Every git call starts with `-C <folder> --no-optional-locks -c core.fsmonitor=false -c core.hooksPath=/dev/null`. Calls: `rev-parse --show-toplevel`; `status --porcelain=v2 --branch --ignore-submodules=all`; `config --get remote.origin.url`; with a remote also `rev-list --count HEAD --not --remotes`. `Command.run` reads both pipes at the same time, so a full pipe cannot hang it, and stops the child as `Summarizer.launch` does.
- [ ] **Step 3:** Run the checks. Expected: all `ok`.
- [ ] **Step 4:** Commit "Read the git state of a session's folder".

### Task 2: Pull requests and issues through gh

**Files:** Create `GitHubFacts.swift`. Modify `TodayChecks.swift`.

**Interfaces, consumes:** `Command`. **Produces:**

```swift
struct PullRequest: Codable, Equatable, Identifiable {
    enum Checks: String, Codable { case none, green, running, failing }
    var repo: String; var number: Int; var title: String; var url: String; var author: String
    var isBot, isDraft, isMine, reviewRequestedFromMe, hasConflict: Bool
    var branch: String; var checks: Checks
    var review: String        // "APPROVED", "CHANGES_REQUESTED", "REVIEW_REQUIRED" or ""
    var updatedAt: Date
    var id: String { "\(repo)#\(number)" }
}
struct Issue: Codable, Equatable, Identifiable {
    var repo: String; var number: Int; var title: String; var url: String
    var assignedToMe: Bool; var updatedAt: Date
    var id: String { "\(repo)#\(number)" }
}
enum GitHubProblem: String, Codable { case notInstalled, notSignedIn, unreachable }
struct GitHubResult { var pulls: [PullRequest]; var issues: [Issue]; var failedRepos: [String]; var problem: GitHubProblem? }
enum GitHubFacts {
    static func parsePulls(_ json: Data, repo: String, me: String) -> [PullRequest]?
    static func parseIssues(_ json: Data, repo: String, me: String) -> [Issue]?
    static func problem(of r: CommandResult?) -> GitHubProblem?
    static func issuesDisabled(_ r: CommandResult) -> Bool
    static func link(_ s: String) -> URL?               // https and host github.com, else nil
    static func load(repos: [String]) -> GitHubResult   // blocking
}
```

- [ ] **Step 1: Write the checks** with fixture JSON in `TodayChecks.swift`. Assertions:
  - A pull request with one `SUCCESS` and one `SKIPPED` check run is `.green`; plus one `FAILURE` is `.failing`; plus one `IN_PROGRESS` and no failure is `.running`; an empty rollup is `.none`. A `StatusContext` with `state: "FAILURE"` is `.failing`.
  - `mergeable: "CONFLICTING"` sets `hasConflict`; `"UNKNOWN"` does not.
  - `author.is_bot: true` sets `isBot`; an author equal to `me` in other letter case sets `isMine`.
  - `reviewRequests` with the user's login sets `reviewRequestedFromMe`; a team entry without `login` does not break parsing.
  - Exit code 4, or `HTTP 401` in stderr, is `.notSignedIn`; `nil` or `error connecting to` is `.unreachable`.
  - stderr `the 'acme/shop' repository has disabled issues` counts as issues disabled, not as a failed repository.
  - `link("https://github.com/a/b/pull/1") != nil`; `nil` for `http://`, for `https://github.com.evil.example/a` and for `javascript:alert(1)`.
- [ ] **Step 2:** Implement. Calls: `pr list --repo <slug> --state open --limit 50 --json number,title,url,isDraft,author,updatedAt,headRefName,mergeable,reviewDecision,reviewRequests,statusCheckRollup` and `issue list --repo <slug> --state open --limit 50 --json number,title,url,assignees,updatedAt`. Extra environment: `GH_PROMPT_DISABLED=1`, `GH_NO_UPDATE_NOTIFIER=1`. `gh api user --jq .login` runs first; its failure ends the load with that problem. At most 20 repositories, 3 at a time. Titles go through `Terminal.clean` and are cut at 120 characters.
- [ ] **Step 3:** Run the checks. Expected: all `ok`.
- [ ] **Step 4:** Commit "Read open pull requests and issues through gh".

### Task 3: The shortlist

**Files:** Create `Shortlist.swift`. Modify `TodayChecks.swift`.

**Interfaces, consumes:** `SessionItem`, `GitState`, `PullRequest`, `Issue`. **Produces:**

```swift
struct WorkSession { var item: SessionItem; var git: GitState?; var ended: Bool }
struct Candidate: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case waiting, unfinished, pull, review, draft, issue }   // in rank order
    enum Target: Codable, Equatable { case session(String), pull(String), issue(String) } // their ids
    var id: String            // "c1" … "c12"
    var kind: Kind; var target: Target; var project: String; var title: String
    var facts: String         // for the model, one line
    var reason: String        // written by the rules
}
enum Shortlist { static func make(sessions: [WorkSession], pulls: [PullRequest], issues: [Issue], now: Date) -> [Candidate] }
```

`sessions` arrive in queue order. Rules, in rank order, at most 4 per kind and 12 in total:

| Kind | Is a candidate when | Order inside | Example reason |
| --- | --- | --- | --- |
| waiting | live, phase `.waiting` | as given | "Waits for you and blocks the agent" |
| unfinished | ended or `.done`, `git.isUnfinished` | newest first, one per `git.root` | "Agent is done, 2 files not committed" |
| pull | mine, no draft, no bot; ready (no conflict, checks `.green` or `.none`, review neither `REVIEW_REQUIRED` nor `CHANGES_REQUESTED`) or stopped (`.failing`, conflict or `CHANGES_REQUESTED`) | ready first, then newest | "Checks are green, no conflicts" / "Checks are failing" |
| review | `reviewRequestedFromMe`, no draft, no bot | oldest first | "Your review is requested" |
| draft | mine, draft, no bot | newest first | "Your draft, updated 2 days ago" |
| issue | assigned to me, or updated in the last 14 days | assigned first, then newest | "Assigned to you" |

- [ ] **Step 1: Write the checks:**
  - One of each kind given in reverse order comes out in the order of the table, ids `c1` to `c6`.
  - Two ended sessions with the same `git.root` give one `unfinished` candidate, the newer one.
  - A pull request whose `repo` and `branch` match the git state of a session candidate is not a candidate of its own; that session's `facts` contain `pull request #12`.
  - Bot pull requests, and pull requests and issues untouched for 31 days, are left out.
  - A pull request with `REVIEW_REQUIRED` and green checks is left out: it waits for others.
  - 30 ready pull requests and 2 issues give 4 pulls and 2 issues.
- [ ] **Step 2:** Implement `Shortlist.make`.
- [ ] **Step 3:** Run the checks. Expected: all `ok`.
- [ ] **Step 4:** Commit "Rank what could be done next".

### Task 4: The pick

**Files:** Create `Picker.swift`. Modify `Summarizer.swift` (new `static func ask(_ text: String, system: String) -> String?`, used by `run` as well), `TodayChecks.swift`.

**Interfaces, consumes:** `Candidate`, `Summarizer`. **Produces:**

```swift
struct Recommendation: Codable, Equatable, Identifiable { var candidate: Candidate; var reason: String; var id: String { candidate.id } }
enum Picker {
    static func prompt(_ c: [Candidate], language: String) -> String
    static func parse(_ reply: String, from c: [Candidate]) -> [Recommendation]
    static func fallback(_ c: [Candidate]) -> [Recommendation]   // first three, rule reasons
    static func pick(_ c: [Candidate]) -> [Recommendation]       // blocking
}
```

- [ ] **Step 1: Write the checks:**
  - `parse` of `Sure: {"picks":[{"id":"c2","reason":"Quick win"},{"id":"c9","reason":"x"},{"id":"c2","reason":"again"}]}` with candidates c1 to c3 gives exactly c2 with "Quick win".
  - Five valid picks are cut to three. A reason with control characters is cleaned; one of 400 characters is cut to 140. An empty reason becomes the rule reason.
  - `parse("no json")` is empty.
  - `prompt` holds every candidate between `<today-data-…>` markers, and two calls use different markers.
- [ ] **Step 2:** Implement. The prompt follows `Summarizer.prompt`: data only, one JSON object, the marker new for each call. It asks for up to 3 ids, most useful first, with one reason each of at most 110 characters in `language`; prefers what unblocks an agent or finishes started work; uses only the given facts; says that fewer than three is fine. `pick` returns `[]` for no candidates without calling the model, and `fallback` if the reply has no valid pick.
- [ ] **Step 3:** Run the checks. Expected: all `ok`, the old summarizer checks too.
- [ ] **Step 4:** Commit "Let the summarizer pick three and say why".

### Task 5: Collect once a day

**Files:** Create `Today.swift`. Modify `Store.swift` (`@Published private(set) var ended: [SessionItem]`, filled in `refresh()`), `App.swift` (create, start, notification click), `TodayChecks.swift`.

**Interfaces, consumes:** Tasks 1 to 4. **Produces:**

```swift
struct Briefing: Codable {
    var day: String; var madeAt: Date; var picks: [Recommendation]
    var pulls: [PullRequest]; var issues: [Issue]
    var githubAt: Date?       // when pulls and issues were read
    var problem: GitHubProblem?; var failedRepos: [String]
}
struct KnownRepo: Codable, Equatable { var slug: String; var folder: String; var agent: String; var lastSeen: Date }
@MainActor final class Today: ObservableObject {
    init(store: Store)
    @Published private(set) var briefing: Briefing?
    @Published private(set) var git: [String: GitState]     // by session folder
    @Published private(set) var isCollecting: Bool
    var githubEnabled: Bool { get set }     // UserDefaults, default false
    var notifies: Bool { get set }          // UserDefaults, default true
    var sessions: [WorkSession] { get }     // live, then ended
    func repo(_ slug: String) -> KnownRepo?
    func collect()                          // the refresh button
    func readGit()                          // when the tab is shown
    func takeFirstLook() -> Bool            // true once per day; the panel then opens on Today
    nonisolated static func day(_ date: Date, calendar: Calendar) -> String
    nonisolated static func isDue(last: Briefing?, today: String, githubEnabled: Bool, retries: Int) -> Bool
    nonisolated static func remember(_ repos: [KnownRepo], seen: [KnownRepo], now: Date) -> [KnownRepo]
}
extension Store { nonisolated static func isListedWhenEnded(_ ev: HookEvent, summary: Summary?, now: Double) -> Bool }
```

- [ ] **Step 1: Write the checks:**
  - `day` at 03:59 is the day before, at 04:00 the same day (fixed `Europe/Berlin` calendar).
  - `isDue`: no briefing, or one from yesterday, is due. Today's is not. Today's with problem `.unreachable` is due while `retries < 5`, then not. With `githubEnabled == false` a problem never makes it due.
  - `remember`: a repository seen again gets the new folder, agent and time; one last seen 15 days ago is dropped.
  - `isListedWhenEnded` is false without a tty (headless), without a summary, and after more than 3 days; otherwise true.
- [ ] **Step 2:** Implement. A 60-second timer collects when `isDue` and the display is awake (`CGDisplayIsAsleep(CGMainDisplayID()) == 0`), and calls `remember` for the folders of current and ended sessions. Files: `today.json`, `repos.json`. Facts and pick run in a detached task, one at a time. When GitHub fails, the last pulls and issues with their `githubAt` stay. Switching GitHub on collects at once; switching it off removes pulls, issues and the picks made from them.
- [ ] **Step 3:** One notification per day, id `vassy-today`, title "Your day is ready", body the titles of the picks; none without picks or with `notifies` off, and none for ↻. A click opens the panel on Today.
- [ ] **Step 4:** Run the checks. Expected: all `ok`.
- [ ] **Step 5:** Commit "Collect the briefing once a day".

### Task 6: Ask for status, start session, resume

**Files:** Create `SessionActions.swift`. Modify `Terminal.swift`, `Tmux.swift` (`startAgent` takes the line to run), `Store.swift` (`freshSession` uses it), `TodayChecks.swift`.

**Interfaces, produces:**

```swift
enum Messages {
    static func status(language: String) -> String
    static func start(pull n: Int) -> String
    static func start(issue n: Int) -> String
}
enum AgentLaunch { case fresh, message(String), resume(String) }
extension Terminal {
    static func agentLine(_ agent: Agent, _ launch: AgentLaunch) -> String?   // nil if not allowed
    static func startAgent(_ agent: Agent, _ launch: AgentLaunch = .fresh, in folder: String?, nextTo tty: String?) -> Result<Void, TerminalError>
}
extension Store {
    func canAskStatus(_ item: SessionItem) -> Bool
    func askStatus(_ item: SessionItem)
    func start(_ message: String, in repo: KnownRepo)
    func resume(_ item: SessionItem)
    func isBusy(folder: String) -> Bool    // a live session has this folder
}
```

Exact copy: the three messages in the spec's "Actions" section, on one line. The language sentence is left out unless the language matches `^[\p{L}() -]{1,40}$`.

- [ ] **Step 1: Write the checks:**
  - `Messages.status(language: "German")` ends with "Answer in German."; with `"x; rm -rf ~"` it ends with "do not change anything."
  - `agentLine(.claude, .message(Messages.start(pull: 12)))` is `claude 'Look at pull request #12 in this repository and tell me what is missing before it can be merged. Do not change anything yet.'`
  - A message containing `'` or a newline gives `nil`. `.resume("../../x")` gives `nil`, `.resume` for Codex gives `nil`, a valid Claude id gives `claude --resume <id>`.
  - `agentLine(.grok, .message(…))` is `grok`: Grok gets its message by clipboard.
  - `canAskStatus` is false while running, with a permission dialog, with a held question and without a tty.
- [ ] **Step 2:** Implement. `askStatus` uses `Terminal.send` and, like `compact`, neither sets `sentAt` nor counts as handled. For Grok, `start` puts the message on the clipboard and says "Message copied. Paste it into Grok."
- [ ] **Step 3:** Run the checks. Expected: all `ok`.
- [ ] **Step 4:** Commit "Ask for status, start and resume sessions".

### Task 7: The Today tab

**Files:** Create `TodayView.swift`. Modify `Views.swift` (tab, header title, gear menu, "Ask for status" in `CurrentCard` and `OverviewRow`), `App.swift` (pass `Today`; `--snapshot … today`).

**Interfaces, consumes:** everything above. **Produces:** `struct TodayView: View { init(store: Store, today: Today) }`, `Tab.today`.

- [ ] **Step 1:** Build the tab as sketched in the spec: numbered recommendations with project chip, title, reason and buttons; then three collapsed sections with counts; then "Updated 08:12" and ↻. Bot pull requests are one line per repository ("6 from bots"), linked to that repository's pull request page.
- [ ] **Step 2:** Start session: the first click shows the exact message with "Open and send" and "Cancel", plus "Another session is open in this folder." when `isBusy`. Without a known folder on disk the button is hidden.
- [ ] **Step 3:** States and their exact text:

| State | Text |
| --- | --- |
| First collection | "Looking at your sessions …" |
| No picks | "Nothing urgent today." |
| GitHub off | "Show pull requests and issues too? Vassy uses your signed-in gh and stores no token." with button "Turn on" |
| `gh` missing | "GitHub CLI not found. Install it with: brew install gh" |
| Not signed in | "GitHub CLI is not signed in. Run: gh auth login" |
| Unreachable | "GitHub was not reachable. Showing the state from 08:12." |
| Repositories failed | "Could not read: owner/name" |

- [ ] **Step 4:** Opening the panel: Today if `takeFirstLook()`; otherwise Queue if Today was left open; otherwise the tab as it was. Gear menu: toggles "GitHub" and "Morning notification".
- [ ] **Step 5:** Snapshots in light and dark from a debug build with a filled `VASSY_TEST_BASE`: recommendations, all sections open, GitHub off, nothing urgent. Made by a temporary CI step that uploads them, removed again before the merge. Check that nothing is cut off with 40-character titles and German reasons, then show them to the owner.
- [ ] **Step 6:** Run the checks. Expected: all `ok`. Commit "Add the Today tab".

### Task 8: Say what it does, and hand over a test build

**Files:** Modify `README.md`, `site/privacy.html`, `site/index.html`, `VERSION` (`1.11.0`).

- [ ] **Step 1:** README: Today in "What it does"; `gh` as optional in "Requirements"; "Privacy" says that with GitHub on, `gh` asks GitHub on the user's behalf and titles go to the summarizer CLI, and that this is off by default. Correct "The app's only requests of its own".
- [ ] **Step 2:** The same facts in `site/privacy.html` ("The Vassy app") and in the two privacy points of `site/index.html`.
- [ ] **Step 3:** Run the checks, and `code-review` on the whole branch; fix what it finds.
- [ ] **Step 4:** Owner, on the Mac: `./build.sh` from the branch, then the list under "Checking it" in the spec. Use it for a few working days.
- [ ] **Step 5:** After the owner's yes: merge, then the owner runs `scripts/release.sh`. The website goes live with the merge, so merge and release belong on the same day.
