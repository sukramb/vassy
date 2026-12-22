# Today: a morning briefing for your sessions and repositories

Status: draft, waiting for approval. Nothing is built yet.

## Why

In the morning a developer with several agents and repositories has to work out three things:
where did I stop, what matters now, and how do I get going again. Vassy answers the first one
only for sessions that are waiting, and knows nothing about pull requests or issues. A plain list
does not help either: with dozens of open pull requests and issues, nobody reads it twice.

So the feature is the **recommendation**. The lists only back it up.

## Goals

- At the first look of the day, see at most three things to do next, each with a reason.
- See where every recent session really stands, checked against git and GitHub, not only what
  the agent said.
- Act from there with one or two clicks: open, ask for the status, start a session.
- Work for Claude Code, Codex and Grok Build.

## Non-goals

- No merging, closing, commenting or any other write to GitHub.
- No full GitHub client: no diffs, no review threads.
- No asking every session automatically. It costs tokens and can set an agent working again.
- No fixed-time schedule. At a set hour the Mac is often asleep.

It has failed, even if it works, if the three recommendations are regularly not what the user
would have picked, or if the briefing is dismissed unread after a week.

## What the user sees

A third tab, `Queue | Today | All`. The panel opens on it the first time it is opened after
4:00 each day, and on Queue after that. Interface text is English like the rest of the app;
reasons are written in the configured summary language.

```
Today                              [Queue | Today | All]

1  Storefront · Checkout fix
   Waits for your OK since yesterday, blocks the agent
                                                 [Open]
2  Atlas API · PR #12 Rate limits
   Checks are green, no conflicts, open for 6 days
                                [Open PR] [Start session]
3  Storefront · Search filters
   Agent says done, but 2 files are not committed
                                [Open] [Ask for status]

Where you left off · 4                                  >
Pull requests · 9   (+ 6 from bots)                     >
Issues · 14                                             >
Updated 08:12                                       [↻]
```

- The three lists are collapsed. Expanded rows have the same buttons as the recommendations.
- "Where you left off" also has sessions that ended in the last 3 days. Their button is
  "Resume" and is offered for Claude Code only (`claude --resume <id>`).
- Pull requests by bots are one line per repository, never one row each.
- Nothing worth recommending: "Nothing urgent today." It is never padded to three.
- One notification a day when the briefing is ready. It can be switched off in the gear menu.

## Where the facts come from

| Source | What | How |
| --- | --- | --- |
| Sessions | Live ones, plus those that ended in the last 3 days | Event and summary files Vassy already keeps |
| Git | Branch, uncommitted files, unpushed commits | `git` in the session's folder, read-only |
| GitHub | Open pull requests (draft, checks, conflicts, review), open issues | The user's own signed-in `gh` |

**Repositories** are the ones the user worked in: Vassy notes the GitHub remote and folder of
each session and uses those seen in the last 14 days. The list starts with the sessions known
at first launch and fills up from there. Nothing has to be configured.

**When.** Collected once a day, at the first screen wake or app start after 4:00, so it is ready
before the panel opens. After that only on ↻. Git state is read again when the tab is shown.

## How the three are picked

Fixed rules make a ranked shortlist of up to 12 candidates:

1. A session that waits for the user, in the order the queue already uses.
2. Unfinished work: a session that ended or says it is done, with uncommitted or unpushed changes.
3. An own pull request that is close: ready to merge, or stopped by failing checks, a conflict
   or requested changes.
4. A pull request where the user's review is requested.
5. An issue assigned to the user, or updated in the last 14 days in an active repository.

Drafts rank below finished pull requests. Anything untouched for 30 days is counted in the list
but not recommended. Bot pull requests are not recommended.

The summarizer's small model then picks up to three from the shortlist and writes one reason
each. That is one model call per briefing. It answers with candidate ids only: an unknown id is
dropped, and titles, links and buttons always come from the collected facts. If the call fails,
the first three of the shortlist are shown with reasons written by the rules.

## Actions

| Button | What it does |
| --- | --- |
| Open | Brings the session's tab forward, as today |
| Open PR / Open issue | Opens the page in the browser. Only `https://github.com/` links |
| Ask for status | Types a fixed question into the session's tab; the card refreshes when the agent has answered |
| Start session | Opens the agent in the repository's folder with a fixed first message |
| Resume | Reopens an ended Claude Code session in its folder |

**Ask for status** sends: "What is done, what is still missing, and what is the next step?
Only report, do not change anything. Answer in <language>." It goes through the existing send
path with all its guards: agent in the foreground, no permission dialog open. It is also offered
on the cards in Queue and the rows in All. It is not offered while the agent is working. It does not
count as an answer: the original question stays open and is not added to "done today".

**Start session** shows the exact text first and needs a second click. For a pull request: "Look
at pull request #12 in this repository and tell me what is missing before it can be merged. Do
not change anything yet." For an issue: "Look at issue #34 in this repository and suggest how to
solve it. Do not change anything yet." If another session is live in that folder, the
confirmation says so, because two agents in one checkout get in each other's way.

## Safety

- Titles of issues and pull requests can be written by strangers. They are shown, and given to
  the model inside the same one-time fence as transcripts. They are never typed into a terminal.
- The messages Vassy types are fixed. The only variable parts are the number, checked to be
  digits, and the language from the user's own config.
- `gh` and `git` run without a shell, with fixed arguments and a timeout. Repository names must
  match `owner/name`. Git runs with `core.fsmonitor` off and without optional locks, so reading a
  repository's state neither starts a program it configures nor disturbs a running agent.
- Vassy stores no GitHub token and never reads the one `gh` has.

## Privacy

GitHub is **off until the user switches it on**, with one click in the Today tab or under gear
menu › GitHub. The tab works without it, with sessions and git only.

The README says that the app's only requests of its own are for updates, and that only
transcripts go to the agent CLI. With GitHub on, `gh` asks GitHub on the user's behalf, and
titles go to the same CLI that writes the summaries. The README and the website's privacy page
must say so in the same release.

## When something is missing

| Case | What happens |
| --- | --- |
| `gh` not installed or not signed in | One line with the command to fix it; the rest works |
| Offline, or GitHub refuses | Last result with its time, marked as old |
| One repository fails | It is left out and named; the others are shown |
| Folder deleted or not a git repository | No git facts, no Start session |
| Session has no known tab | Open and Ask for status are hidden |

## Approaches considered

1. **In the app, facts from `git` and `gh`, rules first, model last. Picked.** Cheap, checkable,
   needs no token, and still works when the model does not answer. Users need `gh`.
2. **Own GitHub sign-in and API calls.** No `gh` needed, but Vassy would have to hold a token and
   maintain a sign-in. That goes against what the app promises.
3. **A headless agent writes the briefing each morning.** Little code, but it costs more, its facts
   cannot be checked, and it would read strangers' text with tools switched on.

Decided with the owner: everything ships together, not in stages, including Ask for status and
Start session.

## Left to the builder

- File layout. `Views.swift` and `Store.swift` are already long, so new files are expected.
- The exact scores behind the ranking, as long as the order above holds.
- Whether Codex and Grok take the first message as an argument. If one does not, its Start
  session button only opens the agent and puts the text on the clipboard.

## Checking it

- Self-tests, run by CI on macOS: ranking, bot grouping, unknown ids from the model, repository
  name and link checks, `gh` output parsing, the typed texts, the 4:00 day change.
- By hand on a Mac: Terminal, iTerm2, Ghostty and tmux for Ask for status and Start session; `gh`
  started from the app instead of a shell; the macOS prompt when `git` reads a folder in Documents.
- The owner uses a build for a few working days before the release goes to everyone. Question to
  answer: were the three recommendations the right ones?

Open pull request #38 removes the Grok Bot integration from the same files. It should be merged or
closed before building starts.
