"""The guards. Each one is named, each one is tested, and none of them negotiate.

Two of them are not planner rules but hard walls, checked again on the way out:

* `CHANNEL` is a constant. The act lane publishes to `testing` and has no code
  path to `update-promote` or to a stable pointer; `assert_locked()` re-checks
  every argv the tool is about to run, so a future edit that assembles a
  different command fails here rather than in front of machines.
* `clean_tree` / `key_present` / `gate_first` are checked at act time and not
  only in the plan, because the tree and the key can change between the two.
"""
from __future__ import annotations

import datetime as dt
import os
import subprocess
from pathlib import Path

from pengyos_nightly import edits as E

CHANNEL = "testing"          # the only channel this tool may ever publish to
PROMOTE = "update-promote"   # the command this tool must never run

# Components the act lane may not touch in this phase, with the reason that goes
# into the plan. Report-only here is a decision, not an oversight. An operator approval
# (decisions.py) does not lift these: there is no act path for them to run.
# `pengy` left the list on 2026-10-16: it was here because its cargo-vendored hash only
# exists after `make pengy-source`, and the act lane has generated and verified exactly
# that kind of hash since 2026-10-12 (edits.hash_is_generated, act.run_batch).
# `linux` left the list on 2026-12-21: `pengyos_build/kernel.py` automatically
# cleans and rebuilds out-of-tree module packages (nvidia-open, v4l2loopback)
# whenever BR2_LINUX_KERNEL_CUSTOM_VERSION_VALUE moves. Same-series stable point
# releases (e.g. 7.3.8 -> 7.3.10) now run in the routine/security lanes via
# `kernel_bump`, while new kernel series (e.g. 7.3 -> 7.4) stay human-gated by
# `major_never`.
DENIED = {
    "nvidia-open": "a driver change is only proven on real hardware, which QEMU cannot do",
    "buildroot": "a Buildroot release change means a new tree and a full rebuild of every "
                 "edition; that is a scheduled event, not a nightly one",
    "cosmic": "COSMIC is host-built from pinned commits and moves as an epoch, which is a "
              "major decision by design",
}


#: Components that ride **every** nightly, by operator decision (2026-12-03).
#:
#: Pengy is the star application of the distribution, so a new upstream version must be in
#: the next build: no cooldown, no room in the batch to wait for, and no second question
#: when the version crosses a release series. What the operator kept is the nightly cadence
#: itself - one plan per night and `release_cap` (max_releases = 1) - so five upstream
#: releases in one day still produce one image, carrying the newest of them.
#:
#: An explicit denial on the decision page still wins: the planner records a denied version
#: as `operator_denied` before this policy is ever consulted.
ALWAYS_BUILD = {
    "pengy": "the star application: a new upstream version rides the next nightly",
}


class GuardError(Exception):
    """Raised when a hard wall is reached. The act lane never catches it."""


def assert_locked(argv: list[str]) -> list[str]:
    """Return argv unchanged, or raise. The stable channel is not reachable.

    Checked on the assembled command rather than on the planner's intent, so the
    guard survives someone later reordering or extending the argv.
    """
    joined = " ".join(argv)
    for word in (PROMOTE, "--channel stable", "--channel=stable"):
        if word in joined:
            raise GuardError(f"refusing to run a command that touches stable: {joined!r}")
    if "--channel" in argv:
        i = argv.index("--channel")
        if i + 1 < len(argv) and argv[i + 1] != CHANNEL:
            raise GuardError(f"refusing to publish to channel {argv[i + 1]!r}: this tool only "
                             f"ever publishes to {CHANNEL!r}")
    return argv


def lane_allowed(action: dict, cfg: dict) -> tuple[bool, str]:
    lane = action.get("lane")
    if lane == "approved":
        # The planner puts a candidate here only when decisions.json holds the operator's
        # yes for this version (see decisions.py). That is the decision the major lane
        # waits for; it lifts nothing else.
        return True, "approved by the operator (pengyos_nightly web)"
    if lane == "major":
        if action.get("component") in ALWAYS_BUILD:
            return True, (f"always_build: {action['component']} does not wait for a human "
                          f"({ALWAYS_BUILD[action['component']]})")
        return False, "major_never: a new release series is a human decision"
    if lane == "bump":
        # Its own lane, so that scheduling a Buildroot bump cannot quietly enable the
        # other major findings (the kernel, the NVIDIA driver) that share the label.
        if not (cfg or {}).get("bump_buildroot"):
            return False, "lane_disabled: the bump lane exists only when bump_buildroot is set"
        return True, "lane bump is enabled by the scheduled event"
    if lane not in cfg["lanes"]:
        return False, f"lane_disabled: {lane!r} is not in lanes={cfg['lanes']}"
    return True, f"lane {lane} is enabled"


def major_never(action: dict) -> tuple[bool, str]:
    """A version bump may not cross a release series. The patch shape does not move
    a version at all, so it has nothing to check here — `stock_version_immovable`
    is what keeps the patch shape from pretending to be a bump."""
    if action.get("shape") == "patch_dir":
        return True, "patch shape: the pinned version does not move"
    if action.get("shape") == "tree_move":
        return True, "tree move: crossing to a new release series is the event itself"
    if action.get("bump_kind") == "none":
        return False, "nothing_newer: upstream has no newer release than the pin"
    if action.get("component") in ALWAYS_BUILD:
        return True, (f"{action['current']} -> {action['target']} is exempt from major_never "
                      f"({ALWAYS_BUILD[action['component']]})")
    if action.get("bump_kind") == "major":
        if action.get("lane") == "approved":
            return True, (f"{action['current']} -> {action['target']} changes the series, "
                          "and the operator approved it")
        return False, f"major_never: {action['current']} -> {action['target']} changes the series"
    return True, f"{action['current']} -> {action['target']} is patch-level"


def stock_version_immovable(action: dict) -> tuple[bool, str]:
    """The routine lane means 'move the pin', and a stock package's pin is not ours
    to move (see edits.py). Routine bumps apply to recipes we author."""
    if action.get("lane") in ("routine", "approved") and action.get("shape") == "patch_dir":
        return False, ("stock_version_immovable: a stock package moves with a Buildroot "
                       "release, not with a nightly bump; only recipes we author are "
                       "bumped")
    return True, "the pin is ours to move"


def evidence_required(action: dict) -> tuple[bool, str]:
    if action.get("lane") != "security":
        return True, "routine lane: no CVE evidence required"
    if action.get("shape") == "patch_dir":
        hit = [c for c in action.get("cves", []) if c.get("affected")]
        if not hit:
            return False, (f"evidence_required: NVD does not place {action.get('current')} "
                           "inside any affected range here, so there is nothing to fix")
        return True, (f"{len(hit)} CVE match(es) put {action['current']} inside NVD's "
                      "affected range")
    covered = [c for c in action.get("cves", []) if c.get("covered")]
    if not covered:
        return False, (f"evidence_required: nothing proves {action.get('target')} closes any "
                       "CVE match here")
    return True, f"{len(covered)} CVE match(es) closed by {action['target']} per NVD's range"


def fix_commits_available(action: dict, known_bad=()) -> tuple[bool, str]:
    """A patch is carried per CVE, and only for a CVE NVD names an upstream fix for.

    Per CVE, not per component: `edits.carried_cves` decides what is written to the
    tree and the planner takes `closes` from the same function, so a component whose
    CVEs name a mix of fetchable fixes and vendor errata is actionable for the
    fetchable ones and names the rest as still open in the notes. Refusing a whole
    component because one CVE has no named commit throws away the fixes upstream
    *did* publish — measured 2026-10-06, that veto was holding 28 fetchable patches
    behind 17 CVEs that have nothing to fetch.

    `known_bad` is the same set `patch_does_not_apply` and `patch_dir` use, so the two
    guards ask one filtered question. This one keeps its own reason: "NVD named no
    commit" is a fact about the record, while "every commit NVD named is already proved
    not to apply" is `patch_does_not_apply`'s call to make — naming it there is what
    keeps a refusal reviewable, and it stops the same candidate being refused twice for
    two different stories.
    """
    if action.get("shape") != "patch_dir":
        return True, "bump shape: no patch to fetch"
    need = [c for c in action.get("cves", []) if c.get("affected")]
    fetchable = E.carried_cves(need)
    carried = E.carried_cves(need, known_bad)
    if not fetchable:
        return False, ("no_fix_commit: NVD names no upstream commit or review request for "
                       + ", ".join(c["cve"] for c in need)
                       + " (vendor errata are not something to cherry-pick)")
    if not carried:
        return True, (f"{len(fetchable)} upstream fix commit(s) named by NVD, every one of "
                      "them known-bad for this pin — see patch_does_not_apply")
    missing = [c["cve"] for c in need if c["cve"] not in carried]
    if missing:
        return True, (f"{len(carried)} of {len(need)} affected CVE(s) name an upstream fix; "
                      f"report-only: {', '.join(missing)}")
    return True, f"{len(carried)} upstream fix commit(s) named by NVD"


def confirmed_only(action: dict) -> tuple[bool, str]:
    unsure = [c["cve"] for c in action.get("cves", []) if c.get("unsure")]
    if unsure:
        return False, f"confirmed_only: {', '.join(unsure)} are pkg-stats 'unsure' matches"
    return True, "every match is a confirmed pkg-stats CVE"


def not_host_only(pkg: dict) -> tuple[bool, str]:
    if pkg.get("host_only"):
        return False, "not_host_only: a build-host tool is not in any image"
    if not pkg.get("editions"):
        return False, "not_host_only: the package is in no configured edition"
    return True, f"in {', '.join(pkg['editions'])}"


def denied_component(component: str, cfg: dict | None = None) -> tuple[bool, str]:
    if component in DENIED:
        # The one thing that lifts a report-only decision is the operator scheduling it.
        # A Buildroot bump is not something the loop may decide for itself; when
        # `bump_buildroot` names a target, that is the operator's decision, for that
        # event only.
        if component == "buildroot" and (cfg or {}).get("bump_buildroot"):
            return True, (f"operator scheduled it: bump_buildroot = {cfg['bump_buildroot']} "
                          "lifts the report-only default for this event")
        return False, f"denied_component: {component} is report-only — {DENIED[component]}"
    return True, "component is actable"


def bump_event_approved(component: str, target: str, cfg: dict) -> tuple[bool, str]:
    """A new Buildroot release series is a *finding*. Moving the tree to it is a decision.

    The finding arrives on its own (sources.buildroot_findings reads the tag list); what
    must not happen is the loop deciding quarterly that every edition rebuilds against a
    new line. `bump_buildroot = "2026.11"` in nightly.toml is the operator scheduling that
    event, and the target has to match what was scheduled.
    """
    if component != "buildroot":
        return True, "not a Buildroot bump"
    want = (cfg or {}).get("bump_buildroot") or ""
    if not want:
        return False, ("bump_event_approved: no Buildroot bump is scheduled; a newer release "
                       "series is a finding, and moving the tree is the operator's decision")
    if want != target:
        return False, (f"bump_event_approved: the scheduled bump is to {want}, not {target}")
    return True, f"scheduled by the operator: bump_buildroot = {want}"


def tree_move_executable(shape: str) -> tuple[bool, str]:
    """A tree move is planned and reviewed here; the act lane cannot run one yet.

    Refusing it by name is the point: a plan that *allows* a tree move would hand it to an
    act lane that has no full-rebuild path, and the honest failure would surface at 21:00
    as a build error rather than as a guard that says what is not built.
    """
    if shape != "tree_move":
        return True, "not a tree move"
    return False, ("tree_move_not_executable: the bump lane can plan, guard and account for "
                   "a tree move (spec phase 4), but the act lane has no full-rebuild path "
                   "for it yet, so it is published as a decision to review, not an action")


def release_script_executable(repo: Path) -> tuple[bool, str]:
    """The one command the act lane cannot run without must actually be runnable.

    Commit 2d894fba (2026-10-07, "Build path: document and run pengyos-build acquire")
    flipped scripts/release.sh from git mode 100755 to 100644 while editing it. The
    2026-10-08 batch found out at the last step - after the branch, the edits, four
    pre-flights, three commits and a green gate - as a PermissionError that propagated
    out of run_batch, so no failure was recorded and main's working tree was never
    restored. A missing exec bit is a precondition, not a build failure: name it before
    a branch exists, when nothing has been spent yet.
    """
    script = repo / "scripts" / "release.sh"
    if not script.is_file():
        return False, f"release_script_missing: {script} is not in the repo"
    if not os.access(script, os.X_OK):
        return False, ("release_script_not_executable: scripts/release.sh is not runnable "
                       "(git file mode 100644). chmod +x it and commit the mode.")
    return True, "scripts/release.sh is runnable"



def patch_failure(component: str, st: dict, version: str = "") -> dict:
    """The recorded pre-flight failure for a component, or `{}` when it does not bind.

    The **only** reader of `state.json:patch_failures`. The guard and the planner ask
    the same question through this function, because two copies of the lookup is how a
    guard and a plan start disagreeing about the same package.

    A known-bad verdict is about a **pinned version**: a commit authored against
    ffmpeg 8.x that failed on 6.1.5 says nothing about the same commit on 6.1.6, so an
    entry recorded against a pin we no longer ship stops binding when the pin moves.
    An entry with no recorded version predates pin tracking and is honoured as
    version-independent — dropping a recorded failure by accident is the wrong
    direction to err in.
    """
    bad = (st.get("patch_failures") or {}).get(component) or {}
    if not bad:
        return {}
    recorded = str(bad.get("version") or "")
    if recorded and version and recorded != version:
        return {}
    return bad


def known_bad_fixes(component: str, st: dict, version: str = "") -> set[str]:
    """Fix URLs a pre-flight already proved do not apply to this component.

    Empty when nothing was recorded, and empty when the only record is about a version
    we no longer pin (see `patch_failure`). A record from before per-fix tracking has
    no fix list and therefore contributes nothing here — that case is a component-wide
    block, and `patch_does_not_apply` is the one that says so.
    """
    return {f for f in (patch_failure(component, st, version).get("fixes") or []) if f}


def patch_does_not_apply(component: str, st: dict,
                         fixes: list[str] | None = None,
                         action: dict | None = None) -> tuple[bool, str]:
    """Refuse a candidate only when **nothing carriable is left**.

    A known-bad **fix** removes the CVEs whose only fix is that one; it does not remove
    the component. The candidate is allowed while at least one fetchable, not-known-bad
    fix remains, and refused — with this guard named — only when every fetchable fix it
    names has already been proved not to apply.

    That is the same correction `fix_commits_available` got on 2026-10-06 (see its
    docstring: a whole-component veto was holding 28 fetchable patches behind 17 CVEs
    with nothing to fetch). Measured 2026-10-08, this one was holding 11 carried ffmpeg
    patches and 6 gst1-plugins-good patches behind 8 and 1 bad fixes, and the
    26.10.14 batch shipped 1 change instead of the 4 it was queued with.

    The carriable set is `edits.carried_patches` with the known-bad fixes removed — the
    same function `patch_dir` writes the tree from and the planner takes `closes` from,
    so the guard cannot allow what the edit builder would then refuse.

    Two input shapes, one rule. Pass the `action` (the planner does) and the question is
    per CVE. Pass only `fixes` and it is the URL-level question: candidate fixes that are
    all known-bad is still nothing to try.

    A record with no fix list predates per-fix tracking. It is honoured as a
    component-wide block rather than silently dropped: refusing something for the
    wrong reason in the open beats un-blocking it by accident.
    """
    raw = (st.get("patch_failures") or {}).get(component) or {}
    if not raw:
        return True, "no recorded patch failure"
    current = str((action or {}).get("current") or "")
    known = known_bad_fixes(component, st, current)

    if not (raw.get("fixes") or []):
        return False, (f"patch_does_not_apply: {component}'s upstream patch failed on "
                       f"{raw.get('where', 'the source')} on {raw.get('date', '?')}; recorded "
                       "before per-fix tracking, so it needs a human to adapt the patch, "
                       "pick another fix, or clear state.json:patch_failures")
    if not known:
        return True, (f"{component}'s recorded failure was against {raw.get('version')} on "
                      f"{raw.get('date', '?')}; this candidate is at {current or '?'}, so "
                      f"{len(raw.get('fixes') or [])} known-bad fix(es) do not bind at this pin")

    cves = [c for c in ((action or {}).get("cves") or []) if c.get("affected")]
    if cves:
        fetchable = E.carried_patches(cves)
        kept = E.carried_patches(cves, known_bad=known)
        if kept:
            dropped = len(fetchable) - len(kept)
            return True, (f"{component} has {len(known)} known-bad fix(es); "
                          + (f"{dropped} dropped, {len(kept)} of {len(fetchable)} fetchable "
                             f"fix(es) still carriable" if dropped
                             else "this candidate names none of them"))
        if fetchable:
            return False, (f"patch_does_not_apply: nothing carriable for {component} — all "
                           f"{len(fetchable)} fetchable fix(es) are known-bad "
                           f"({raw.get('where', 'the source')}, {raw.get('date', '?')}); "
                           f"{len(known)} fix(es) are known-bad for {component} and this "
                           "candidate has nothing else to try, so it needs a human to pick "
                           "another fix or clear state.json:patch_failures")
        return True, (f"{component} has {len(known)} known-bad fix(es); this candidate names "
                      "no fetchable fix at all")

    named = {f for f in (fixes or []) if f}
    hit = named & known
    if not hit:
        return True, (f"{component} has {len(known)} known-bad fix(es); this candidate names "
                      "none of them")
    if named - known:
        return True, (f"{len(hit)} of {component}'s candidate fix(es) are known-bad; "
                      f"{len(named - known)} still tryable")
    return False, (f"patch_does_not_apply: all {len(hit)} of {component}'s candidate fix(es) "
                   f"already failed on {raw.get('where', 'the source')} "
                   f"({raw.get('date', '?')}); {len(known)} fix(es) are known-bad for "
                   f"{component} and this candidate names nothing else to try")


def cooldown(component: str, log: dict, days: int, today: dt.date) -> tuple[bool, str]:
    if component in ALWAYS_BUILD:
        return True, f"always_build: {component} has no cooldown ({ALWAYS_BUILD[component]})"
    last = log.get(component)
    if not last:
        return True, "never acted on before"
    try:
        then = dt.date.fromisoformat(str(last)[:10])
    except ValueError:
        return True, "never acted on before"
    gap = (today - then).days
    if gap < days:
        return False, f"cooldown: {component} was bumped {gap}d ago (needs {days}d)"
    return True, f"last bumped {gap}d ago"


def cap(index: int, limit: int, component: str | None = None) -> tuple[bool, str]:
    """At most `limit` candidate actions in the night's batch.

    `component` is optional so the guard stays callable on its own; the planner passes it,
    because the policy has one exception (see ALWAYS_BUILD): a component that must be in
    every build cannot be the one the cap drops.
    """
    if component in ALWAYS_BUILD:
        return True, (f"always_build: {component} is not dropped by the cap "
                      f"({ALWAYS_BUILD[component]})")
    if index >= limit:
        return False, f"cap: {limit} action(s) per night is the limit"
    return True, f"action {index + 1} of {limit}"


def release_cap(published_today: int, limit: int) -> tuple[bool, str]:
    """How many signed images may reach the feed in one night.

    Separate from `cap` on purpose: `cap` sizes the batch, this limits the blast
    radius. A batch of twelve changes is still one image. Checked against what has
    already been published today, so a second `act --apply` cannot publish a second
    release and a re-run after a success is a no-op rather than a surprise.
    """
    if published_today >= limit:
        return False, (f"release_cap: {published_today} release(s) already published today, "
                       f"limit is {limit}")
    return True, f"release {published_today + 1} of {limit} today"


#: Edit kinds `apply_edits` makes idempotent: the line is written only when it is
#: missing, so applying the same one twice is the same as applying it once.
IDEMPOTENT_KINDS = ("ensure", "append")


def batch_conflict(actions: list[dict]) -> tuple[bool, str]:
    """Two changes in one batch may not edit the same file *differently*.

    Batching is safe when the changes are independent, which they usually are: a
    patch under patches/<pkg>/ and a version in a recipe we author do not touch. When
    two candidates do want the same file — the same recipe, the same layer config —
    the order they are applied in changes the result. That is a human's decision, so
    it is refused before a branch exists rather than resolved by whoever ran last.

    Identical idempotent edits are not an ordering problem, and calling them one was
    a real cost: every stock-package action carries the same `ensure` of
    BR2_GLOBAL_PATCH_DIR into core.config, so four security actions "conflicted" with
    each other and 25 CVE fixes across ffmpeg, gst1-plugins-bad, gst1-plugins-good and
    libsndfile sat unpublished from 2026-10-07 to 2026-10-08. `ensure`/`append` write
    the line only if it is missing, so two of them are one change. A `replace` or a
    `create` on the same path still conflicts even when the text matches: applying it
    twice is not the same as applying it once.
    """
    seen: dict[str, tuple[tuple[str, str], str]] = {}
    for a in actions:
        for e in a.get("edits") or []:
            path = e.get("path", "")
            if not path:
                continue
            sig = (e.get("kind", ""), e.get("new", ""))
            prev = seen.get(path)
            if prev is not None:
                same_line = prev[0] == sig and sig[0] in IDEMPOTENT_KINDS
                if not same_line:
                    return False, (f"batch_conflict: {prev[1]} and {a['id']} both edit "
                                   f"{path}; one of them needs a human to sequence it")
                continue
            seen[path] = (sig, a["id"])
    return True, f"{len(seen)} file(s), no two actions editing the same one differently"


def patch_shape_allowed(shape: str, cfg: dict) -> tuple[bool, str]:
    if shape == "patch_dir" and not cfg["allow_patch_shape"]:
        return False, ("patch_shape_off: cherry-picking upstream fix commits into "
                       "BR2_GLOBAL_PATCH_DIR is planned but not applied unless "
                       "allow_patch_shape = true")
    return True, f"shape {shape} is allowed"


def clean_tree(repo: Path, run=subprocess.run) -> tuple[bool, str]:
    out = run(["git", "-C", str(repo), "status", "--porcelain"],
              capture_output=True, text=True).stdout.strip()
    if out:
        return False, "clean_tree: the working tree has uncommitted changes"
    return True, "working tree is clean"


def key_present(key: str | None) -> tuple[bool, str]:
    if not key:
        return False, "key_present: no release key (PENGYOS_RELEASE_KEY or the key file)"
    if not Path(key).expanduser().is_file():
        return False, f"key_present: {key} is not a readable file"
    return True, "release key is present"
