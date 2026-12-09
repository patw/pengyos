"""Keep the night buildable: drop the change that breaks the batch, ship the rest.

`act.run_batch` is all-or-nothing after the pre-flight: one change that fails the gate or
the build takes every other change in the batch with it. On 2026-12-07 and -08 a
gst1-plugins-good re-land failed one gate check and starship 1.28.0 and sudo-rs 0.2.16,
which passed it, were not built either - two nights, nothing published.

`run_isolated` runs the batch, and when it fails at a stage a single change can cause:

- **gate**: the failing checks usually name the package (``recipe-source:starship``,
  ``patch-declaration:gst1-plugins-good-...``). Those changes are dropped and the rest
  run again from a clean main. When no check names a package, each change is probed on
  its own (``gate_only``: edits, pre-flight and the gate, nothing built) and the ones
  that fail alone are dropped. If every change fails alone, main itself is gated: a
  main that fails is **serious** and nothing is retried.
- **release** (build, boot check, publish): a build error that names one of the batch's
  packages drops it, and the rest are built again (at most MAX_RELEASE_RETRIES times). A
  failure that names none (an image that does not boot) is **serious**: bisecting it
  would cost a build per change.

A change dropped this way is not serious by itself: it is recorded, and it is retried
next night (escalate.py makes a repeat loud). **Serious** means a person is needed now:
main fails the gate, the changes conflict only together, or the build fails without
naming a package.

Each round reruns `run_batch` from scratch on a deep copy of the plan's actions, so the
edits, generated hashes, pre-flight and declarations are made exactly as on a first run,
and a dropped change leaves nothing behind (run_batch's bail restores main). Every round
drops at least one change, so the loop ends.

The result is the last round's, with ``isolated`` (what was dropped, at which stage, and
why), ``serious`` (when the night could not be saved and a person is needed), the earlier
rounds' journals in front of its own, and their pre-flight drops and patch failures.
"""
from __future__ import annotations

import copy
import datetime as dt
import subprocess
from pathlib import Path

from pengyos_nightly import act as A

MAX_RELEASE_RETRIES = 2   # incremental rebuilds, ~15 min each


def _main_gate(repo: Path, run) -> tuple[bool, str]:
    """The whole-repo gate on main as it stands: is the base itself broken?"""
    p = A._run(run, ["python3", "scripts/pengyos_gate.py", "run", "--repo", ".",
                     "--mode", "full"], cwd=str(repo), timeout=3600)
    out = p.stdout + p.stderr
    return p.returncode == 0, "\n".join(A.gate_failures(out)) or out[-600:]


def run_isolated(actions: list[dict], cfg: dict, repo: Path, build_root: Path, site: Path,
                 state_dir: Path, apply: bool = False, run=subprocess.run,
                 today: dt.date | None = None) -> dict:
    originals = [copy.deepcopy(a) for a in actions]
    by_id = {a["id"]: a for a in originals}
    remaining = [a["id"] for a in originals]
    isolated: list[dict] = []
    journal: list[dict] = []
    patch_failures: dict = {}
    preflight_dropped: list[str] = []
    release_retries = 0
    rounds = 0

    def batch_of(ids):
        return [copy.deepcopy(by_id[i]) for i in ids]

    def drop(ids, stage, why):
        for i in ids:
            isolated.append({"id": i, "component": by_id[i]["component"],
                             "stage": stage, "why": why[:600]})
        remaining[:] = [i for i in remaining if i not in ids]

    def mark(text):
        journal.append({"step": "isolate", "ok": True, "detail": text})
        print(f"[act] isolate: {text}", flush=True)

    while True:
        rounds += 1
        res = A.run_batch(batch_of(remaining), cfg, repo, build_root, site, state_dir,
                          apply=apply, run=run, today=today)
        journal.extend(res.get("journal") or [])
        patch_failures.update(res.get("patch_failures") or {})
        preflight_dropped += [i for i in (res.get("dropped") or []) if i not in preflight_dropped]
        if res.get("published") or not apply:
            break
        stage = res.get("stage")
        # What reached the gate this round; a pre-flight drop is already handled by
        # run_batch and must not be built again.
        live = [i for i in (res.get("live") or []) if i in remaining]
        remaining[:] = live or remaining
        blamed = [i for i in (res.get("blamed") or []) if i in remaining]

        if stage == "gate":
            why = "\n".join(res.get("gate_failures") or []) or "the gate failed"
            if not blamed and len(remaining) == 1:
                blamed = list(remaining)          # the only suspect
            elif not blamed:
                mark(f"no failing check names a package; probing {len(remaining)} "
                     "change(s) one at a time (gate only, nothing built)")
                for i in list(remaining):
                    pr = A.run_batch(batch_of([i]), cfg, repo, build_root, site, state_dir,
                                     apply=True, run=run, today=today, gate_only=True)
                    journal.extend(pr.get("journal") or [])
                    if pr.get("stage") == "gate":
                        blamed.append(i)
                if not blamed:
                    res["serious"] = ("the batch fails the gate together while every change "
                                      "passes it alone (two changes that conflict):\n" + why)
                    break
            if set(blamed) >= set(remaining):
                # Every change fails. Either they are all bad, or main is.
                ok, detail = _main_gate(repo, run)
                if not ok:
                    res["serious"] = ("main itself fails the repo gate: no nightly change is "
                                      "to blame, and nothing can be built until main is "
                                      "fixed:\n" + detail)
                    break
            mark(f"dropping {', '.join(by_id[i]['component'] for i in blamed)} "
                 "(the gate fails on it)" + ("; running the rest again from main"
                                              if set(blamed) < set(remaining) else ""))
            drop(blamed, "gate", why)
        elif stage == "release":
            why = (res.get("batch_failure") or {}).get("detail", "") or res.get("error", "")
            if not blamed:
                res["serious"] = ("the build or boot check failed and the error names no "
                                  "package in the batch (an image that does not boot, or the "
                                  "build machine itself):\n" + why[:1200])
                break
            drop(blamed, "release", why)
            if not remaining:
                break
            if release_retries >= MAX_RELEASE_RETRIES:
                mark("no rebuild left tonight; the rest wait for tomorrow")
                break
            release_retries += 1
            mark(f"dropped {', '.join(by_id[i]['component'] for i in blamed)} "
                 "(the build fails in it); building the rest once more")
            continue
        else:
            break                    # a guard or a local error: not a change's fault
        if not remaining:
            break

    res["journal"] = journal
    res["rounds"] = rounds
    res["isolated"] = isolated
    if patch_failures:
        res["patch_failures"] = patch_failures
    res["dropped"] = preflight_dropped + [d["id"] for d in isolated
                                          if d["id"] not in preflight_dropped]
    res["planned"] = [a["id"] for a in originals]
    return res
