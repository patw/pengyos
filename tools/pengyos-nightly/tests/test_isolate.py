"""The night stays buildable: a change that breaks the batch is dropped, the rest ship,
and a failure that keeps coming back, or that no change explains, is loud.

On 2026-12-07 and -08 one gate check failed on a gst1-plugins-good re-land and the act
lane built nothing at all - starship 1.28.0 and sudo-rs 0.2.16 with it - and the only
signal was a routine "refused" mail with the failing line cut off.
"""
from __future__ import annotations

import datetime as dt
import json
import subprocess

from pengyos_nightly import act as A, cli, escalate as X, isolate as I, report as R

import test_act_notify as N
import test_batch as B

TODAY = B.TODAY


class Tree(B.Fake):
    """The gate and the build fail while a given change is in the tree, the way a real
    bad change does: take it out and they pass."""

    def __init__(self, repo, *, gate_bad=(), gate_msg="recipe-source:{c}", build_bad=(),
                 build_msg="make[1]: *** [package/pkg-generic.mk:310: build/{c}-1.1.23/"
                           ".stamp_built] Error 1", main_broken=False, boot_fails=False):
        super().__init__(repo=repo)
        self.gate_bad, self.gate_msg = tuple(gate_bad), gate_msg
        self.build_bad, self.build_msg = tuple(build_bad), build_msg
        self.main_broken, self.boot_fails = main_broken, boot_fails

    def present(self, comp):
        r = self.repo / "buildroot-external"
        return (r / "patches" / comp).exists() or any(
            "1.1.23" in f.read_text() for f in (r / "package" / comp).glob("*.mk"))

    def __call__(self, argv, **kw):
        argv = [str(a) for a in argv]
        joined = " ".join(argv)
        if argv[0] == "git":
            return super().__call__(argv, **kw)
        if "pengyos_gate.py" in joined:
            self.calls.append(argv)
            if "--base" not in joined:                       # the gate on main alone
                rc = 1 if self.main_broken else 0
                return subprocess.CompletedProcess(argv, rc, stdout=(
                    "  [FAIL] shipped-configs — tmux.conf fails to load\n" if rc else "ok"),
                    stderr="")
            bad = [c for c in self.gate_bad if self.present(c)]
            if self.main_broken or bad:
                lines = (["  [FAIL] shipped-configs — tmux.conf fails to load"]
                         if self.main_broken else
                         ["  [FAIL] " + self.gate_msg.format(c=c) + " — refused" for c in bad])
                out = "  [ok  ] a\n" + "\n".join(lines) + "\n" + "  [ok  ] z\n" * 200
                return subprocess.CompletedProcess(argv, 1, stdout=out, stderr="")
            return subprocess.CompletedProcess(argv, 0, stdout="129/129 checks passed", stderr="")
        if "release.sh" in joined:
            self.calls.append(argv)
            bad = [c for c in self.build_bad if self.present(c)]
            if bad:
                return subprocess.CompletedProcess(argv, 2, stdout="[release] build\n" + "\n".join(
                    self.build_msg.format(c=c) for c in bad), stderr="")
            if self.boot_fails:
                return subprocess.CompletedProcess(
                    argv, 1, stdout="[release] boot check\n  check desktop-login FAIL", stderr="")
            return subprocess.CompletedProcess(argv, 0, stdout="published", stderr="")
        return super().__call__(argv, **kw)


def _go(tmp_path, actions, **tree):
    repo = B._repo(tmp_path)
    fake = Tree(repo, **tree)
    res = I.run_isolated(actions, B._cfg(key_file=B._key(tmp_path)), repo, tmp_path,
                         B._site(tmp_path), tmp_path / "state", apply=True, run=fake,
                         today=TODAY)
    return res, fake, repo


def _two():
    return [B._patch_action(), B._bump_action()]          # libxml2, libmtp


# --- the gate ---------------------------------------------------------------------

def test_a_change_the_gate_names_is_dropped_and_the_rest_ship(tmp_path):
    res, fake, repo = _go(tmp_path, _two(), gate_bad=["libxml2"])
    assert res["published"], res.get("error")
    assert res["applied_actions"] == ["routine-libmtp-1.1.23"]
    assert [(d["component"], d["stage"]) for d in res["isolated"]] == [("libxml2", "gate")]
    assert "recipe-source:libxml2" in res["isolated"][0]["why"]
    assert fake.count("release.sh") == 1, "the gate is cheap; the build runs once"
    assert fake.count("pengyos_gate.py") == 2
    assert not (repo / "buildroot-external/patches/libxml2").exists(), \
        "a dropped change leaves nothing in the tree that was published"
    assert B._branch(repo) == "main" and not B._dirty(repo)
    assert not res.get("serious")


def test_a_failing_check_that_names_no_package_is_found_by_probing(tmp_path):
    res, fake, repo = _go(tmp_path, _two(), gate_bad=["libxml2"],
                          gate_msg="patch-declaration:some-ledger-id")
    assert res["published"], res.get("error")
    assert [d["component"] for d in res["isolated"]] == ["libxml2"]
    assert any("probing 2 change(s)" in j.get("detail", "") for j in res["journal"])
    # the batch, a probe per change, the rest again; a probe builds nothing
    assert fake.count("pengyos_gate.py") == 4
    assert fake.count("release.sh") == 1
    assert B._branch(repo) == "main" and not B._dirty(repo)


def test_main_failing_the_gate_is_serious_and_builds_nothing(tmp_path):
    res, fake, repo = _go(tmp_path, _two(), main_broken=True)
    assert not res["published"]
    assert "main itself fails the repo gate" in res["serious"]
    assert "tmux.conf" in res["serious"], "the alert says which check"
    assert not fake.asked("release.sh")
    assert B._branch(repo) == "main" and not B._dirty(repo)


def test_every_change_failing_while_main_passes_drops_them_all_quietly(tmp_path):
    res, fake, repo = _go(tmp_path, _two(), gate_bad=["libxml2", "libmtp"])
    assert not res["published"] and not res.get("serious")
    assert sorted(d["component"] for d in res["isolated"]) == ["libmtp", "libxml2"]
    assert not fake.asked("release.sh")


def test_the_report_shows_the_failing_check_not_the_tail(tmp_path):
    """200 passing lines after the failure used to push it out of the 1500-char tail."""
    res, *_ = _go(tmp_path, [B._patch_action()], gate_bad=["libxml2"])
    assert "[FAIL] recipe-source:libxml2" in res["isolated"][0]["why"]
    out = "  [ok  ] a\n  [FAIL] x — y\n" + "  [ok  ] z\n" * 500
    assert A.gate_detail(out).startswith("failing checks:\n[FAIL] x — y")


# --- the build --------------------------------------------------------------------

def test_a_build_error_in_one_package_drops_it_and_builds_the_rest(tmp_path):
    res, fake, repo = _go(tmp_path, _two(), build_bad=["libmtp"])
    assert res["published"], res.get("error")
    assert res["applied_actions"] == ["security-libxml2-2.15.3"]
    assert [(d["component"], d["stage"]) for d in res["isolated"]] == [("libmtp", "release")]
    assert fake.count("release.sh") == 2


def test_a_boot_failure_that_names_no_package_is_serious(tmp_path):
    res, fake, repo = _go(tmp_path, _two(), boot_fails=True)
    assert not res["published"]
    assert "names no package" in res["serious"]
    assert fake.count("release.sh") == 1, "no blind rebuilds"
    assert B._branch(repo) == "main" and not B._dirty(repo)


def test_blame_reads_whole_package_names():
    live = [{"id": "a", "component": "gst1-plugins"}, {"id": "b", "component": "gst1-plugins-good"},
            {"id": "c", "component": "starship"}]
    out = "  [FAIL] patch-declaration:gst1-plugins-good-1.24.13-cve-2026-73433 — x\n"
    assert A.blame_gate(out, live) == ["b"]
    assert A.blame_gate("  [FAIL] recipe-source:starship\n", live) == ["c"]
    assert A.blame_gate("  [ok  ] recipe-source:starship\n", live) == []
    assert A.blame_release("make: *** [build/starship-1.28.0/.stamp_built] Error 1", live) == ["c"]
    assert A.blame_release("build/starship-1.28.0/ compiled fine", live) == []


# --- loud -------------------------------------------------------------------------

def _night(**kw):
    r = {"planned": ["routine-libmtp-1.1.23", "security-libxml2-2.15.3"], "published": True,
         "applied_actions": ["security-libxml2-2.15.3"], "isolated": [
             {"id": "routine-libmtp-1.1.23", "component": "libmtp", "stage": "gate",
              "why": "[FAIL] recipe-source:libmtp — refused"}]}
    r.update(kw)
    return r


COMP = {"routine-libmtp-1.1.23": "libmtp", "security-libxml2-2.15.3": "libxml2"}


def test_a_first_drop_is_mail_only_and_a_second_night_is_an_alert(tmp_path):
    st = {}
    d1, d2 = TODAY, TODAY + dt.timedelta(days=1)
    assert X.escalate(_night(), st, tmp_path, d1, comp_of=COMP) is None
    assert not (tmp_path / "alert.json").exists()
    alert = X.escalate(_night(), st, tmp_path, d2, comp_of=COMP)
    assert alert and alert["priority"] == "default"
    assert "libmtp dropped 2 nights running" in alert["message"]
    assert json.loads((tmp_path / "alert.json").read_text())["key"].endswith(d2.isoformat())


def test_a_change_that_ships_again_clears_its_streak(tmp_path):
    st = {}
    X.escalate(_night(), st, tmp_path, TODAY, comp_of=COMP)
    ok = _night(isolated=[], applied_actions=list(COMP))
    assert X.escalate(ok, st, tmp_path, TODAY + dt.timedelta(days=1), comp_of=COMP) is None
    assert st["act_health"]["dropped"] == {}


def test_a_night_that_published_nothing_is_a_high_alert_at_once(tmp_path):
    st = {}
    bad = _night(published=False, applied_actions=[], error="gate_first: x")
    alert = X.escalate(bad, st, tmp_path, TODAY, comp_of=COMP)
    assert alert["priority"] == "high" and "published nothing" in alert["message"]
    alert = X.escalate(bad, st, tmp_path, TODAY + dt.timedelta(days=1), comp_of=COMP)
    assert "2 nights in a row" in alert["message"]


def test_serious_is_urgent(tmp_path):
    bad = _night(published=False, applied_actions=[], error="gate_first: x",
                 serious="main itself fails the repo gate: ...\n[FAIL] shipped-configs")
    alert = X.escalate(bad, {}, tmp_path, TODAY, comp_of=COMP)
    assert alert["priority"] == "urgent" and "SERIOUS" in alert["message"]


def test_a_quiet_good_night_writes_no_alert(tmp_path):
    ok = _night(isolated=[], applied_actions=list(COMP))
    assert X.escalate(ok, {}, tmp_path, TODAY, comp_of=COMP) is None
    assert not (tmp_path / "alert.json").exists()


# --- end to end through do_act ----------------------------------------------------

def test_do_act_ships_the_rest_mails_the_drop_and_records_health(tmp_path):
    repo = B._repo(tmp_path)
    state_dir = N._seed(tmp_path, _two())
    sent = []
    res = cli.do_act(N._args(tmp_path, state_dir, repo), today=N.TODAY,
                     run=Tree(repo, gate_bad=["libxml2"]),
                     send=lambda s, b, f, **k: sent.append((s, b)) or f.write_text(b) or True)
    assert res["published"]
    assert len(sent) == 1 and "dropped 1: libxml2 (gate)" in sent[0][0], sent
    st = json.loads((state_dir / "state.json").read_text())
    assert st["act_health"]["dropped"]["libxml2"]["count"] == 1
    assert not (state_dir / "alert.json").exists(), "a first drop is not an alert"


def test_the_subject_of_a_serious_night_says_so():
    s = R.act_subject("2026-12-09", {"planned": ["a"], "cves": [], "error": "gate_first: x",
                                    "serious": "main itself fails the repo gate: y"})
    assert s.startswith("[act lane] SERIOUS, needs a person")


def test_the_alert_names_the_report_by_its_place_in_the_state_dir(tmp_path):
    bad = _night(published=False, applied_actions=[], error="gate_first: x")
    alert = X.escalate(bad, {}, tmp_path, TODAY, comp_of=COMP,
                       report="/data/build/pengyos/nightly/reports/2026-10-06-act.html")
    assert "reports/2026-10-06-act.html in the nightly state dir" in alert["message"]
    assert "/data/build" not in alert["message"], "a box path means nothing on the host"
