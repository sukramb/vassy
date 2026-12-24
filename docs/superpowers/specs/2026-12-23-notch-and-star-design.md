# Notch view and GitHub star

Status: design chosen by the owner on 2026-12-23 from a local prototype (variant "Fokus" with
the pixel mark). The prototype stays on the local branch `prototype/notch`; it is not merged.

**Changed on 2026-12-23, after 1.11.0:** the notch takes the place of the menu bar icon instead of
adding to it. The owner's rule: one or the other, never both. So the notch also has what only the
icon offered: closed it shows the mark and the counts ("1 waiting", "2 running") even when idle, on
hover the gear and a button that opens the panel. Hovering lists up to three sessions at work; only
a session that needs an answer takes the whole view (the "Focus view" below). Without a notch display the icon comes back. Where
the text below differs ("Show in notch", "Nothing" when idle, settings only in the panel), this holds.

## Why

Vassy's job is to show that an agent waits for you. The menu bar icon does that quietly; the
notch of a MacBook sits in the middle of the screen, always in view. A waiting agent there,
with its recommendation and the button that approves it, turns "an agent waits" into one click
without opening anything.

The star is about the open-source project: people find Vassy through GitHub, and stars are how
GitHub ranks it. Asking once, politely, at the right moment, is fair. Asking often is not.

## Goals

- "Show in notch" setting on Macs with a notch. On by default there (changed after 1.11.0 at the
  owner's request); switching it off in the gear menu is remembered.
- When a session waits: below the notch, without a click, the recommendation and its buttons.
- Hovering the notch opens a focused view: one session at a time with its state, the
  recommendation and every action; projects as tabs on top.
- An animated Vassy mark in the notch: the brand's three bars as an LED dot matrix.
- A one-time, dismissable suggestion in Today to star Vassy on GitHub.

## Non-goals

- No second full interface. The notch shows the queue and acts on it; everything else stays in
  the panel (lists, Today, All, settings).
- No notch on Macs without one, and no fake notch on external displays.
- No star without a click on the button that says so. No reward for a star.

## The notch

### Where and when

- Only on a screen that has a notch (`NSScreen.safeAreaInsets.top > 0` with auxiliary top
  areas). With the lid closed or no such screen, nothing is shown.
- The setting appears in the gear menu only while such a screen exists.
- The view rebuilds when screens change (`didChangeScreenParametersNotification`).

### States

| State | Closed | On hover |
|---|---|---|
| Nothing running | Nothing; the notch looks as without Vassy | Nothing |
| Agents working, none waits | Mark animates ("flow") beside the notch, count of working agents | Focus view |
| One or more wait | Strip below the notch: project, waiting time, recommendation, buttons; `1/3 ›` to page | Focus view, opened on the session the strip showed |

The strip shows the session first in the queue (`Store.queue`, so "Urgent first" applies).
Its text is the summary's recommendation, else the open question, else the title.

### Buttons and their guards

The notch uses the panel's rules, never weaker ones:

- First action is primary, the second is secondary, then "Later" (snooze, as in the panel).
- An action marked `prod` needs a second click ("Really send? Click again"), as in the panel.
- After the click, the strip shows "Sending … Undo" for 3 seconds; only then `Store.send` types
  the text. Undo cancels it.
- A session behind a permission dialog shows only "Open terminal" (`Store.open`).
- A held multiple-choice question shows only "Open Vassy" (the panel answers those).
- Without a summary yet: "Open Vassy".

### Focus view

Tabs for the waiting sessions, then the working ones (at most five). For the selected one:
title, agent and waiting time; "State" (the summary's state, else its context); the
recommendation in an accent box; the primary action as a wide button, the others below,
"Open" to bring its terminal forward. Leaving the notch area closes it after a short delay.

### Mark

The three bars of `brand/logo/mark-on-ink.svg` as an 11 × 7 dot matrix (bars of 9, 5 and 3
dots). Working: a wave runs through the bars. Waiting: the bottom bar chases and glows in the
accent. All done: the bottom bar turns green. The brand forbids rotating the mark, so it does
not spin.

### Mouse

The window covers the area the view may grow into, transparent and click-through. It takes
mouse events only where the black shape is. Opening on hover uses the band beside the notch,
so moving down to the strip's buttons does not open the focus view.

## The GitHub star

A suggestion card at the top of Today:

> **Enjoying Vassy?** Vassy is free and open source. A star on GitHub helps other developers
> find it. **[★ Star on GitHub]** [Not now]

- Shown once at least 30 answers went out through Vassy (`support.json`, which already counts
  them for the coffee nudge), and not while the coffee nudge is visible.
- Not shown if `gh` says the user has starred `sukramb/vassy` already
  (`gh api user/starred/sukramb/vassy`, checked at most once a day, cached).
- "Not now" hides it for 30 days; the second "Not now" hides it for good.
- "Star on GitHub": with a signed-in `gh`, `gh api -X PUT user/starred/sukramb/vassy`, then
  "Thanks for the star!". Without `gh`, or if that fails, the repository page opens in the
  browser. Either way the card does not come back.

This is the first and only write Vassy makes to GitHub, and only on that click. README and
the GitHubFacts comment say so.

## Testing

Self-tests (`Vassy --selftest`) for the logic: which session and which buttons the strip
shows, the send guard (prod needs a second click, undo cancels, permission dialogs and held
questions offer no send), the star rules (threshold, starred, not now twice, coffee first), and
the mark's dot map. The window itself is checked by hand on a Mac with a notch.
