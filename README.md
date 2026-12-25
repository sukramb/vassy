<p align="center">
  <img src="brand/logo/icon.svg" width="96" height="96" alt="Vassy logo">
</p>

<h1 align="center">Vassy</h1>

<p align="center">A queue for your coding-agent sessions, in the notch or the menu bar of your Mac.</p>

<p align="center">
  <a href="https://vassy.app">Website</a> ·
  <a href="https://github.com/sukramb/vassy/releases/latest">Download</a> ·
  <a href="https://buymeacoffee.com/sukrambm"><img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?logo=buymeacoffee&logoColor=black" alt="Buy Me a Coffee" align="center"></a>
</p>

<p align="center">
  <img src="brand/export/notch-preview.webp" width="800" alt="Vassy opened from the MacBook notch: one waiting session with its question, a recommendation, two ready-made answers and a field for your own">
</p>

When you run several Claude Code, Codex (beta) or Grok Build (beta) sessions in parallel, each one eventually
stops and waits for you. Vassy notices, boils the session down to one question and a
recommendation, and types your answer into the right terminal tab.

## Watch it in 30 seconds

https://github.com/user-attachments/assets/26e62a75-eee3-4245-aba8-a7e21698dc00

## What it does

<p align="center">
  <img src="brand/export/panel-preview.webp" width="400" alt="The Vassy panel: one waiting session with its question, a recommendation and ready-made answers, and three more sessions queued behind it">
</p>

- Lists every session that is waiting on you, urgent first: what blocks an agent and takes one
  click comes before what needs reading or can wait, and each card says why it is where it is.
  One click switches to oldest first.
- Shows what the session is about, the one thing it needs, and a recommendation. When the agent
  laid out options (1, 2, A, B …), the card lists them, so the recommendation can be checked.
- Offers up to three ready-made answers on `⌘1` `⌘2` `⌘3`, or you type your own or dictate it with
  any dictation app, such as [Handy](https://handy.computer) or [Wispr Flow](https://wisprflow.ai).
- Answers Claude Code's multiple-choice questions right in the panel: pick an option, tick
  several or write your own answer, and Claude goes on without you opening its tab.
- Marks answers that would ship something to production.
- Sends the answer to the session's tab in Terminal, iTerm2 or Ghostty, also inside tmux, or brings that tab to the front.
- Tells you when a Claude Code session has grown long, and compacts it or starts a fresh one in the same folder with one click.
- Keeps your terminal tidy: finished Claude Code sessions can be closed one by one or all at once
  (`/exit`, then the window closes; `claude --resume` brings a conversation back).
- Starts your day with **Today**: up to three things to do next, each with a reason (or up to 5 or 8, if you like). It looks at
  your sessions, at work that was never committed or pushed and, if you switch GitHub on, at open
  pull requests and issues. See [Today](#today).
- Asks a session where it stands: what is done, what is missing, what comes next.
- Opens from anywhere with `⌥⌘C`.

## Today

The first time you open Vassy each day, it shows the Today tab. It is made once a day, after 4:00,
as soon as your Mac is awake (offline, Vassy keeps trying to reach GitHub), and a notification tells you when it is ready.

| You see | Where it comes from |
| --- | --- |
| Sessions that wait for you, and work left uncommitted or unpushed | Vassy's own state and `git status` in the session's folder |
| Your pull requests that can be merged, fail their checks or have conflicts, and reviews you were asked for | [`gh`](https://cli.github.com), only with GitHub switched on |
| Your drafts, issues assigned to you, and other issues updated in the last two weeks | `gh`, only with GitHub switched on |

Fixed rules rank up to 12 candidates ([`Shortlist.swift`](Sources/Vassy/Shortlist.swift)). The
summarizer CLI picks up to three of them (5 or 8 under gear menu › Recommendations) and writes the reason. It can only name candidates from
that list, and without an answer from it the rules decide alone.

From there you open the session or the page, ask a session for its status, resume a Claude Code
session that ended in the last three days, or start a new session on a pull request or issue.
Vassy shows the exact message before it starts one, and that message asks the agent not to
change anything yet.

**GitHub is off by default.** Switch it on in the Today tab or under gear menu › Pull requests and issues from GitHub. Vassy only
reads: it never merges, closes or comments. It asks about at most 20 repositories, those you had a
session in during the last two weeks. The notification can be switched off in the gear menu.

After you have sent 30 answers through Vassy, Today suggests once to star Vassy on GitHub. With a
signed-in `gh`, "Star on GitHub" stars it right there; otherwise it opens the page. "Not now" hides
the suggestion for 30 days, a second "Not now" for good, and it never shows if you starred Vassy
already.

## Notch

On a MacBook with a notch, Vassy sits in the notch instead of the menu bar: it is in one place or the
other, never in both. Gear menu › Show Vassy in › Menu bar moves it back, and the choice is
remembered. With the lid closed, the menu bar icon comes back by itself until the notch is there
again. On other Macs Vassy is always in the menu bar.

- Closed, the notch says how many sessions wait and run, for example `1 waiting` and `2 running`.
- When a session starts to wait, its recommendation and buttons hang right below the notch, so
  the recommended answer is one click away. After 8 seconds, or with Later, the strip folds back
  and the waiting sessions stay counted beside the notch. A new reply opens it again.
- Moving the pointer onto the notch, or More in the strip, opens it. If a session has a question
  or needs a decision, that session fills the view, with a tab for each session that waits. It
  offers what the panel's card offers: every ready-made answer, the options of Claude Code's own
  question, a field for your own answer, Retry, Later, Open tab and Hide. Otherwise it lists up
  to three sessions at work; a click brings the terminal forward.
- The gear and the button that opens the panel are in the top right corner of the open notch.
- While agents work, Vassy's mark runs as a small dot-matrix animation beside the notch.

## Requirements

- macOS 15 or later, with Terminal, iTerm2 or Ghostty (1.3 or later); tmux inside any of them works too
- Claude Code, Codex CLI and/or Grok Build, signed in (Codex and Grok support are in beta)
- Optional: the [GitHub CLI](https://cli.github.com), signed in, for pull requests and issues in Today

## Install

Download the latest `Vassy.zip` from the
[releases page](https://github.com/sukramb/vassy/releases/latest), move `Vassy.app` into
your Applications folder and open it. The app is signed and notarized. On first launch
it asks which agents it should watch.

Or with [Homebrew](https://brew.sh):

```sh
brew install --cask sukramb/tap/vassy
```

Without Homebrew, in one line from Terminal. It downloads the latest release, checks it
against the SHA-256 that GitHub lists for it, checks Apple's signature and notarization,
and only then moves Vassy to `/Applications` (it stops if Vassy is already there; that copy
updates itself):

```sh
cd "$(mktemp -d)" && curl -fsSLO https://github.com/sukramb/vassy/releases/latest/download/Vassy.zip && curl -fsSL https://api.github.com/repos/sukramb/vassy/releases/latest | grep -Eo 'sha256:[0-9a-f]{64}' | head -1 | sed 's/^sha256://; s/$/  Vassy.zip/' | shasum -a 256 -c && ditto -x -k Vassy.zip . && spctl --assess --type execute Vassy.app && if [ -e /Applications/Vassy.app ]; then echo "Vassy is already installed; it updates itself."; else mv Vassy.app /Applications/ && open /Applications/Vassy.app; fi
```

Or build it from source (needs the Xcode Command Line Tools, Swift 6):

```sh
git clone https://github.com/sukramb/vassy.git
cd vassy && ./install.sh
```

Either way, Vassy registers a small hook with each agent you picked:

| Agent             | Config file changed         |
| ----------------- | --------------------------- |
| Claude Code       | `~/.claude/settings.json`   |
| Codex (beta)      | `~/.codex/hooks.json`       |
| Grok Build (beta) | `~/.grok/hooks/vassy.json`  |

Each file is backed up to `~/.vassy/backups` first. Codex only runs hooks you have
approved: start `codex`, type `/hooks` and trust the Vassy entries. Grok Build gets a file
of its own, which it runs without a trust step. Grok also runs the hooks in
`~/.claude/settings.json`; Vassy's Claude hooks recognise that and do nothing there, so a
Grok session is never counted twice or shown as Claude.

You can change the selection later under gear menu › Agents…. From source, without
questions: `./install.sh --agents claude,codex,grok`. To remove every hook entry:
`./install.sh --uninstall`, or `~/.vassy/hook --uninstall` for a downloaded or Homebrew app
(run it before `brew uninstall --cask vassy`).

## How it works

1. **Hook.** The agents call `~/.vassy/hook`, a link to the app's own binary, when a
   session finishes a turn, asks for permission, gets a new prompt or ends. It writes
   one small JSON file per session to `~/.vassy/events` and prints nothing, so the
   agent is not affected.

   One more hook runs before Claude Code shows a multiple-choice question (its
   `AskUserQuestion` tool). If the app is running, the hook holds the question until you
   answer it in the panel and hands your answer to Claude Code, which then skips its own
   picker. While it waits, the tab shows "running PreToolUse hooks". If the app is not
   running, you choose "Answer in terminal", press Esc in the tab, or nothing happens for
   about 10 minutes, the hook steps aside and Claude Code asks in the tab as usual.
2. **Summary.** The app reads the tail of the session's transcript and asks a CLI you
   already have for a compact JSON summary: `claude -p` on the small model, or
   `codex exec` if only Codex is installed (Grok sessions are summarized the same way). Claude runs with tools and MCP servers
   switched off; Codex runs without your config in a read-only sandbox. The transcript
   is passed as data, not as instructions.
3. **Answer.** Your reply is typed into the session's tab through AppleScript, in Terminal,
   iTerm2 or Ghostty, whichever runs it. macOS asks once per app for permission to control it.
   A session inside tmux gets its text through `tmux send-keys` into its own pane; Vassy then
   brings forward the tab that tmux is shown in. Only the default tmux server is used.

## Safety

A summary is written by a model that has read your session, and a session can contain
text from web pages or repositories you do not control. Vassy therefore treats the
ready-made answers as untrusted:

- The exact text that will be typed is always shown on the button.
- Answers that look like a shell command, slash command, memory note, link or shell
  syntax are dropped.
- Control characters, Unicode line breaks and invisible formatting characters (such as
  direction overrides) are removed from the answers, so the text you see is the text typed.
- Anything that deploys, merges, deletes or installs needs a second click, decided by
  Vassy as well as by the model.
- Nothing is typed unless the agent is the program in the foreground of that tab, so a
  reply can never land at a shell prompt.
- While an agent shows a permission dialog, Vassy sends nothing and only opens the tab.
- Ready-made answers are only offered for the turn they were written for: not while a newer turn
  is being summarized, and not after summarizing it failed.
- In the notch, the whole text is on the button too; replies longer than 64 characters and held
  multiple-choice questions are answered in the panel. Every answer waits three seconds, can be
  undone, and is dropped if a newer turn arrives meanwhile.
- The messages Vassy writes itself (asking for a status, starting a session on a pull request or
  issue) are fixed texts. Only a number and your language are filled in, never a title or
  anything else read from GitHub.
- Answers to Claude Code's multiple-choice questions are handed to Claude Code as answers,
  never typed into the terminal. Grok Build's questions are answered in its tab: Grok
  takes no answers from a hook.

`~/.vassy` is readable by your user only.

## Privacy

Vassy has no account and no analytics. A transcript is only ever handed to an agent CLI
that is already on your Mac (Claude Code, or Codex if that is the one you have), on the
login you already use. All state lives in `~/.vassy`.

For Today, that same CLI gets a list of up to 12 candidates, once a day and whenever you refresh or
switch GitHub on. For a session it holds the project, title, open question, current state and git
state. With GitHub switched on, Vassy also runs `gh`, which asks GitHub for the open pull requests
and issues of your recent repositories under your own login. Their titles and status, such as
failing checks, then join the list. Vassy never sees or stores a token. It reads your GitHub
username to tell which pull requests and issues are yours, and keeps the last result in `~/.vassy`.

The star suggestion asks `gh` at most once a day whether you starred `sukramb/vassy`. Starring it from
the card is the only thing Vassy ever writes to GitHub, and only when you click that button.

To read the git state, Vassy runs `git status` in the folders your sessions run in. If one of them is
on an external drive or in Documents, Desktop or Downloads, macOS asks once whether Vassy may open
files there. Without that permission, Today simply shows no git state for those folders.

The only requests the app makes itself are for updates: every few hours it reads
`https://www.vassy.app/appcast.xml`, without cookies or any identifier. When a newer version
exists it downloads it from this repository's GitHub releases, checks its signature and installs it while the panel
is closed, using [Sparkle](https://sparkle-project.org). A notification then names what is new; a click on it opens the [releases page](https://github.com/sukramb/vassy/releases) in your browser. Switch updates off under gear menu › Update automatically.

## Configuration

Both files are optional and live in `~/.vassy`.

`projects.json` groups sessions under your own project names. Without it, sessions are
grouped by the name the summarizer derives or by their folder.

```json
[
  { "name": "Storefront", "hint": "online shop, checkout, pricing", "match": ["storefront"] },
  { "name": "Atlas API", "hint": "public REST API", "match": ["atlas"] }
]
```

`match` lists keywords looked for in the session's folder path; `hint` helps the
summarizer assign sessions that run elsewhere.

`config.json` is written by the installer:

| Key          | Meaning                                                             |
| ------------ | ------------------------------------------------------------------- |
| `agents`     | Agents picked at install time                                       |
| `summarizer` | `"claude"` or `"codex"`; default is whichever CLI is installed      |
| `language`   | Language of the summaries, e.g. `"German"`; default is the system language |
| `codexModel` | Model for Codex summaries; default is your Codex default            |
| `contextHint` | Tokens from which a card offers to compact a Claude Code session; default `120000`, `0` turns it off |

## Limits

- Terminal, iTerm2 and Ghostty only, with or without tmux. Sessions in other terminals
  (Warp, IDE terminals) or in desktop apps are not listed for Codex, and cannot be
  answered for Claude Code. tmux servers started with their own socket (`tmux -L` or
  `-S`) are not found.
- Grok Build: only sessions in a terminal tab are listed, not ones run with `--leader` or
  headless. Multiple-choice questions and the context meter are Claude Code only.
- Claude Code's list of live sessions is read from an undocumented folder
  (`~/.claude/sessions`); if that format changes, liveness falls back to a time limit.

- Today reads repositories on github.com only, and resumes Claude Code sessions only.

## Development

```sh
./build.sh                 # build and install for this Mac (ad-hoc signed)
swift build && "$(swift build --show-bin-path)/Vassy" --selftest   # safety guards, the rules behind Today, the support nudge
scripts/release.sh         # signed, notarized build, GitHub release and update-feed pull request
```

A debug build run with `VASSY_TEST_BASE=/some/folder/.vassy` keeps its state and the agent
config files it edits under that folder, so hooks and setup can be tried without touching
your real `~/.vassy` or `~/.claude`. Release builds ignore the variable.

The website is the static page in `site/`.

What changes for users goes into [`CHANGELOG.md`](CHANGELOG.md), under the version in `VERSION`; the release
notes and the note after an update come from there.

Issues and pull requests are welcome. The rules behind Today are plain functions with their checks
next to them in [`TodayChecks.swift`](Sources/Vassy/TodayChecks.swift), so a better ranking is a
good first contribution.

## Support

Vassy is free and open source. A coffee helps keep it maintained:
[buymeacoffee.com/sukrambm](https://buymeacoffee.com/sukrambm).

## License

MIT, see [LICENSE](LICENSE). The fonts in `site/fonts` are under the SIL Open Font
License; their license texts are in the same folder.

---

Vassy is a product of Heartly Apps UG (haftungsbeschränkt). It is an independent project, not affiliated with or endorsed by Anthropic or OpenAI.
