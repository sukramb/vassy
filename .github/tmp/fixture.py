# Temporary: fills a throwaway ~/.vassy for the snapshots of this pull request. Removed before the merge.
import json, os, subprocess, sys, time
base, pid = sys.argv[1], int(sys.argv[2]); now = time.time()
for d in ("events", "summaries"): os.makedirs(f"{base}/{d}", exist_ok=True)
def git(root, *a): subprocess.run(["git", "-C", root, "-c", "user.name=x", "-c", "user.email=x@example.com", *a], check=True, capture_output=True)
def repo(name, changed=0, unpushed=0, new=0):
    r = f"{base}/{name}"; os.makedirs(r); git(r, "init", "-q"); git(r, "checkout", "-q", "-b", "work")
    for i in range(changed): open(f"{r}/f{i}", "w").write("a")
    git(r, "add", "-A"); git(r, "commit", "-q", "--allow-empty", "-m", "a")
    git(r, "remote", "add", "origin", f"https://github.com/acme/{name}.git"); git(r, "update-ref", "refs/remotes/origin/work", "HEAD")
    for i in range(unpushed): git(r, "commit", "-q", "--allow-empty", "-m", "b")
    for i in range(changed): open(f"{r}/f{i}", "w").write("b")
    for i in range(new): open(f"{r}/n{i}", "w").write("b")
    return r
def session(i, folder, project, title, state, kind, event="Stop", hours=1, agent="codex", ended=False, **s):
    sid, at = f"snapshot-{i:04d}", round((now - hours * 3600) * 1000)
    ev = dict(sessionId=sid, cwd=folder, event=event, at=at, tty=f"/dev/ttys00{i}", agent=agent, pid=pid, ended=ended)
    if event == "Stop": ev["waitingSince"] = at
    json.dump(ev, open(f"{base}/events/{sid}.json", "w"))
    json.dump(dict(dict(project=project, title=title, context="", state=state, kind=kind, question="", recommendation="", actions=[], basedOn=at), **s), open(f"{base}/summaries/{sid}.json", "w"))
    return sid
shop, api, docs = repo("storefront", changed=2), repo("atlas-api"), repo("handbook", unpushed=1)
a = session(1, api, "Atlas API", "Zahlungsablauf mit Wiederholung absichern", "Die Tests laufen, die Migration ist vorbereitet.", "decision", hours=15,
            question="Soll die Migration jetzt auf Staging laufen?", recommendation="Ja, erst auf Staging.", blocks=True, quick=True,
            actions=[dict(label="Staging starten", text="Ja, starte die Migration auf Staging.", prod=False)])
b = session(2, shop, "Storefront", "Suchfilter nach Preis und Verfügbarkeit", "Filter sind fertig und getestet.", "info", hours=14)
session(3, docs, "Handbook", "Onboarding neu gegliedert", "Kapitel 1 bis 3 sind umgeschrieben.", "info", hours=30, agent="claude", ended=True, event="SessionEnd")
session(4, api, "Atlas API", "Ratenbegrenzung je Kunde", "Schreibt gerade die Tests.", "info", event="UserPromptSubmit", hours=0.1)
session(9, docs, "Handbook", "Glossar gliedern", "Beide Fassungen liegen vor.", "decision", hours=0.6, question="Alphabetisch oder nach Thema?", recommendation="Nach Thema.", blocks=True,
        actions=[dict(label="Nach Thema", text="Bitte nach Thema.", prod=False)])
session(5, shop, "Storefront", "Suchfilter nach Preis", "Filter für Preis und Farbe stehen, Verfügbarkeit fehlt noch.", "info", event="UserPromptSubmit", hours=0.2)
session(6, docs, "Handbook", "Kapitel 4 umschreiben", "Kapitel 1 bis 3 sind umgeschrieben.", "info", event="UserPromptSubmit", hours=0.3)
session(7, docs, "Handbook", "Glossar anlegen", "Begriffe sind gesammelt.", "info", event="UserPromptSubmit", hours=0.4)
session(8, shop, "Storefront", "Bilder verkleinern", "Die Hälfte ist fertig.", "info", event="UserPromptSubmit", hours=0.5)
ref = now - 978307200  # Swift counts from 2001
def pr(n, repo, title, **k):
    return dict(dict(repo=f"acme/{repo}", number=n, title=title, url=f"https://github.com/acme/{repo}/pull/{n}", author="ada", isBot=False, isDraft=False, isMine=True,
        reviewRequestedFromMe=False, hasConflict=False, isMergeable=True, isFork=False, branch=f"b{n}", checks="green", review="", updatedAt=ref - 2 * 86400), **k)
def issue(n, repo, title, mine): return dict(repo=f"acme/{repo}", number=n, title=title, url=f"https://github.com/acme/{repo}/issues/{n}", assignedToMe=mine, updatedAt=ref - 86400)
pulls = [pr(12, "atlas-api", "Rate limits per customer"), pr(15, "storefront", "Checkout keeps the cart after a failed payment", checks="failing"),
         pr(9, "handbook", "Rewrite the on-call chapter", isMine=False, author="grace", reviewRequestedFromMe=True, review="REVIEW_REQUIRED"), pr(21, "storefront", "Dark mode", isDraft=True, checks="running")]
pulls += [pr(100 + i, "storefront", "Bump x", isMine=False, isBot=True, author="app/dependabot") for i in range(6)]
issues = [issue(34, "storefront", "Search ignores umlauts", True), issue(40, "atlas-api", "Document the webhook retries", False)]
def pick(i, kind, target, project, title, reason): return dict(candidate=dict(id=f"c{i}", kind=kind, target=target, project=project, title=title, facts="", reason=""), reason=reason)
picks = [pick(1, "waiting", {"session": {"_0": a}}, "Atlas API", "Zahlungsablauf mit Wiederholung absichern", "Der Agent wartet seit gestern auf dein Okay und kann ohne die Entscheidung nicht weiterarbeiten."),
         pick(2, "pull", {"pull": {"_0": "acme/atlas-api#12"}}, "Atlas API", "PR #12 Rate limits per customer", "Alle Checks sind grün und es gibt keine Konflikte, der Pull Request kann also gemergt werden."),
         pick(3, "unfinished", {"session": {"_0": b}}, "Storefront", "Suchfilter nach Preis und Verfügbarkeit", "Der Agent ist fertig, aber zwei Dateien sind noch nicht committet.")]
full = dict(day=time.strftime("%Y-%m-%d", time.localtime(now - 4 * 3600)), madeAt=ref, picks=picks, pulls=pulls, issues=issues, githubAt=ref, failedRepos=[], hasMorePulls=False, hasMoreIssues=False)
variants = dict(full=full, empty=dict(full, picks=[], pulls=[], issues=[]), offline=dict(full, picks=picks[1:], problem="unreachable", githubAt=ref - 90000, failedRepos=["acme/legacy"]))
for name, v in variants.items(): json.dump(v, open(f"{base}/{name}.json", "w"))
json.dump(dict(language="German"), open(f"{base}/config.json", "w"))
