"""Make a failing act lane loud, and a passing one quiet.

The act lane already mailed a report for every refused night, and on 2026-12-07 and -08
those mails read like every other "refused" notice: the failing gate check was cut off,
and two nights of nothing looked like one routine refusal. Mail is where the operator
reads the loop's work; an **alert** (ntfy push + mail, `pengyos-alert` on the host) is
for "a person is needed".

`escalate` is called after every applied act run. It keeps `act_health` in state.json:

    failed_nights   nights in a row that had work and published nothing
    dropped         per component: how many nights in a row it was isolated, since when,
                    at which stage, and the last reason

and returns the alert to raise, or None. An alert is raised when

- the night is **serious** (isolate.py: main fails the gate, changes conflict only
  together, a build or boot failure that names no package): priority urgent;
- the night had work and **published nothing**: priority high;
- a change was dropped **two nights running** (REPEAT): priority default, naming it, so
  it is remediated by hand instead of being retried forever in the background.

A first-time drop is not an alert: the night shipped everything else, and the mail
(report.act_subject) says what was dropped and why.

The alert is written to ``<state_dir>/alert.json``; the act unit's host-side hook sends
it with `pengyos-alert send` (which needs root for its credentials, and the act lane
runs unprivileged in the build box) and removes it.
"""
from __future__ import annotations

import datetime as dt
import json
from pathlib import Path

REPEAT = 2
ALERT_FILE = "alert.json"


def _consecutive(last: str, today: dt.date) -> bool:
    """Was `last` the previous act night? Allow a skipped night or two (a disarmed lane
    during a release, a night with nothing to do) without resetting the streak."""
    try:
        return 0 < (today - dt.date.fromisoformat(last)).days <= 3
    except (TypeError, ValueError):
        return False


def update_health(result: dict, st: dict, today: dt.date, comp_of: dict | None = None) -> dict:
    """Fold tonight's result into st["act_health"]; return it."""
    h = st.setdefault("act_health", {"failed_nights": 0, "dropped": {}})
    h.setdefault("dropped", {})
    planned = result.get("planned") or []
    if result.get("published"):
        h["failed_nights"] = 0
        h["last_published"] = today.isoformat()
    elif planned and result.get("error"):
        h["failed_nights"] = int(h.get("failed_nights", 0)) + 1
    h["last_run"] = today.isoformat()

    isolated = {d["component"]: d for d in result.get("isolated") or []}
    for comp, d in isolated.items():
        cur = h["dropped"].get(comp) or {}
        count = (int(cur.get("count", 0)) + 1
                 if cur and _consecutive(cur.get("last", ""), today) else 1)
        h["dropped"][comp] = {"count": count, "since": cur.get("since") if count > 1
                              else today.isoformat(), "last": today.isoformat(),
                              "stage": d.get("stage", ""), "id": d.get("id", ""),
                              "why": (d.get("why") or "")[:600]}
    # A component that shipped tonight is healthy again.
    shipped = {(comp_of or {}).get(i) for i in result.get("applied_actions") or []}
    for comp in list(h["dropped"]):
        if comp not in isolated and comp in shipped:
            del h["dropped"][comp]
    return h


def alert_for(result: dict, h: dict, today: dt.date, report: str = "") -> dict | None:
    lines, priority = [], None
    if result.get("serious"):
        priority = "urgent"
        lines.append("SERIOUS: " + result["serious"].splitlines()[0])
        lines += [l for l in result["serious"].splitlines()[1:8]]
    if (result.get("planned") and not result.get("published") and result.get("error")):
        priority = priority or "high"
        n = int(h.get("failed_nights", 1))
        lines.append(f"The act lane published nothing tonight"
                     + (f" ({n} nights in a row)" if n > 1 else "")
                     + f": {result['error'].splitlines()[0][:300]}")
    repeat = {c: d for c, d in (h.get("dropped") or {}).items()
              if d.get("count", 0) >= REPEAT and d.get("last") == today.isoformat()}
    if repeat:
        priority = priority or "default"
        for c, d in sorted(repeat.items()):
            first = (d.get("why") or "").splitlines()[:1]
            lines.append(f"{c} dropped {d['count']} nights running (since {d['since']}, "
                         f"at the {d['stage']}): {first[0][:300] if first else ''} - needs a "
                         "look by hand")
    if not lines:
        return None
    if report:
        # By its place in the state dir: the act lane sees that dir at a box path, and
        # whoever reads the alert on the host (the operator, or Pengy triaging the
        # mailbox) at another, so an absolute path from here would lead nowhere.
        lines.append(f"Report: reports/{Path(report).name} in the nightly state dir "
                     "(pengyos-nightly's --state-dir), with the failing checks and every step")
    title = ("PengyOS nightly: needs a person" if priority in ("urgent", "high")
             else "PengyOS nightly: a change keeps failing")
    return {"date": today.isoformat(), "key": f"pengyos-nightly-act-{today.isoformat()}",
            "priority": priority, "title": title, "message": "\n".join(lines)}


def escalate(result: dict, st: dict, state_dir: Path, today: dt.date,
             report: str = "", comp_of: dict | None = None) -> dict | None:
    """Update act_health in `st` (the caller saves it) and write alert.json if loud."""
    h = update_health(result, st, today, comp_of)
    alert = alert_for(result, h, today, report)
    path = state_dir / ALERT_FILE
    if alert:
        state_dir.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".json.new")
        tmp.write_text(json.dumps(alert, indent=2) + "\n")
        tmp.replace(path)
        print(f"act: ALERT ({alert['priority']}) written to {path}: "
              f"{alert['message'].splitlines()[0]}")
    return alert
