"""prune: delete superseded testing releases from update/ and download/."""

from __future__ import annotations

import json

import pytest

from pengyos_release.cli import main
from pengyos_release.prune import PruneError, apply, plan


def release(site, image, version, channels=("testing",)):
    d = site / "update" / image / version
    d.mkdir(parents=True)
    (d / "manifest.json").write_text("{}")
    (d / "release.json").write_text(json.dumps({
        "image": image, "version": version, "name": image, "channels": list(channels),
        "published": f"2026-10-{int(version.rsplit('.', 1)[1]):02d}T00:00:00Z", "notes": ""}))


def download(site, version, images):
    d = site / "download" / version
    d.mkdir(parents=True)
    (d / "downloads.json").write_text(json.dumps({
        "version": version, "published": "2026-10-01T00:00:00Z",
        "images": [{"image": i, "name": i, "file": f"{i}-{version}-x86_64.img.xz", "size": 1,
                    "raw_size": 1, "sha256": "00", "kind": "disk", "build": "x"} for i in images]}))
    (site / "download" / "pengyos-release-abcd1234.pub").write_text("pub\n")


ALL = ["pengyos-desktop", "pengyos-server", "pengyos-core"]


@pytest.fixture
def site(tmp_path):
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.4", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.5")            # superseded testing
    release(s, "pengyos-desktop", "26.10.6", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.7")            # superseded testing
    release(s, "pengyos-desktop", "26.10.8")            # newest: testing head
    release(s, "pengyos-server", "26.10.4", ("testing", "stable"))
    release(s, "pengyos-server", "26.10.7")             # newest for Server
    for v in ("26.10.4", "26.10.5", "26.10.6", "26.10.7", "26.10.8"):
        download(s, v, ALL)
    return s


def test_plan_keeps_stable_and_newest(site):
    p = plan(site)
    assert p.kept == {"pengyos-desktop": ["26.10.4", "26.10.6", "26.10.8"],
                      "pengyos-server": ["26.10.4", "26.10.7"]}
    assert p.pruned == {"pengyos-desktop": ["26.10.5", "26.10.7"]}
    # 26.10.7 downloads stay: Server 26.10.7 is still Server's newest.
    assert p.downloads_pruned == ["26.10.5"]
    assert p.downloads_kept == ["26.10.4", "26.10.6", "26.10.7", "26.10.8"]


def test_versions_sort_numerically(tmp_path):
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.9")
    release(s, "pengyos-desktop", "26.10.10")
    assert plan(s).pruned == {"pengyos-desktop": ["26.10.9"]}


def test_keep_stable_caps_history_but_not_the_newest(site):
    p = plan(site, keep_stable=1)
    assert p.kept["pengyos-desktop"] == ["26.10.6", "26.10.8"]
    assert p.kept["pengyos-server"] == ["26.10.4", "26.10.7"]  # its only stable stays
    with pytest.raises(PruneError):
        plan(site, keep_stable=0)


def test_core_only_download_dir_follows_editions(tmp_path):
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.2", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.3")
    download(s, "26.10.1", ["pengyos-core"])   # nothing of 26.10.1 is kept
    download(s, "26.10.2", ["pengyos-core"])   # Core rides along with Desktop 26.10.2
    download(s, "26.10.3", ["pengyos-core"])   # newest download dir
    assert plan(s).downloads_pruned == ["26.10.1"]


def test_newest_core_download_dir_stays_without_an_edition(tmp_path):
    """Core is offered as a VM image and has no update channel: the folder holding
    the newest one stays even when none of its editions is kept."""
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.2", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.4", ("testing", "stable"))
    download(s, "26.10.1", ["pengyos-core"])   # an older Core: goes
    download(s, "26.10.3", ["pengyos-core"])   # the newest Core, alone: stays
    download(s, "26.10.4", ["pengyos-desktop"])
    p = plan(s, keep_stable=1)
    assert "26.10.3" in p.downloads_kept and "26.10.1" in p.downloads_pruned


def test_half_published_release_is_an_error(site):
    (site / "update/pengyos-server/26.10.7/release.json").unlink()
    with pytest.raises(PruneError, match="half published"):
        plan(site)


def test_apply_deletes_and_rewrites_listings(site):
    removed = apply(site, plan(site))
    assert sorted(p.name for p in removed) == ["26.10.5", "26.10.5", "26.10.7"]
    assert not (site / "update/pengyos-desktop/26.10.5").exists()
    assert (site / "update/pengyos-server/26.10.7").is_dir()
    assert not (site / "download/26.10.5").exists()
    feed = (site / "update/feed.xml").read_text()
    assert "pengyos-desktop:26.10.8" in feed and "pengyos-desktop:26.10.5" not in feed
    assert (site / "download/index.html").is_file()
    assert plan(site).pruned == {}  # idempotent


def test_cli_dry_run_changes_nothing(site, capsys):
    assert main(["prune", "--site", str(site)]) == 0
    out = capsys.readouterr().out
    assert "would remove" in out and "dry run" in out
    assert (site / "update/pengyos-desktop/26.10.5").is_dir()


def test_cli_apply_json(site, capsys):
    assert main(["prune", "--site", str(site), "--apply", "--json"]) == 0
    result = json.loads(capsys.readouterr().out)
    assert result["dry_run"] is False
    assert result["pruned"] == {"pengyos-desktop": ["26.10.5", "26.10.7"]}
    assert len(result["removed"]) == 3


def test_cli_empty_site_is_an_error(tmp_path, capsys):
    assert main(["prune", "--site", str(tmp_path)]) == 2
    assert "neither update/ nor download/" in capsys.readouterr().err


# --- policy from 2026-11-30: 2 stable (emergency reinstall) + 1 testing-only (0 once promoted) ---

def test_keeps_two_stable_and_only_the_newest_testing_only(tmp_path):
    s = tmp_path / "site"
    for v in ("26.10.1", "26.10.2", "26.10.3"):
        release(s, "pengyos-desktop", v, ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.4")   # testing only, superseded
    release(s, "pengyos-desktop", "26.10.5")   # testing only, newest
    p = plan(s)
    assert p.kept["pengyos-desktop"] == ["26.10.2", "26.10.3", "26.10.5"]
    assert p.pruned["pengyos-desktop"] == ["26.10.1", "26.10.4"]


def test_promoted_testing_build_needs_no_testing_only_slot(tmp_path):
    # The newest testing build was promoted, so it IS stable: keep exactly the 2
    # stable ones, no third directory.
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.1", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.2", ("testing", "stable"))
    p = plan(s)
    assert p.kept["pengyos-desktop"] == ["26.10.1", "26.10.2"]
    assert p.pruned == {}


def test_keep_two_stable_keeps_both_install_images(tmp_path):
    # The whole point of 2: the older one must stay installable.
    s = tmp_path / "site"
    for v in ("26.10.1", "26.10.2", "26.10.3"):
        release(s, "pengyos-desktop", v, ("testing", "stable"))
        download(s, v, ALL)
    p = plan(s)
    assert p.downloads_kept == ["26.10.2", "26.10.3"]      # exactly the kept pair
    assert p.downloads_pruned == ["26.10.1"]


def test_keep_testing_caps_testing_only_history(tmp_path):
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.1", ("testing", "stable"))
    for v in ("26.10.2", "26.10.3", "26.10.4"):
        release(s, "pengyos-desktop", v)
    assert plan(s, keep_testing=2).kept["pengyos-desktop"] == ["26.10.1", "26.10.3", "26.10.4"]
    assert plan(s, keep_testing=None).kept["pengyos-desktop"] == [
        "26.10.1", "26.10.2", "26.10.3", "26.10.4"]
    with pytest.raises(PruneError):
        plan(s, keep_testing=-1)


def test_keep_testing_zero_still_keeps_the_floor(tmp_path):
    # 0 must never leave the feed with nothing to offer testing machines.
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.1", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.10.2")
    p = plan(s, keep_testing=0)
    assert p.kept["pengyos-desktop"] == ["26.10.1", "26.10.2"]
    assert p.pruned == {}


def test_keep_stable_all_restores_the_old_behaviour(tmp_path):
    s = tmp_path / "site"
    for v in ("26.10.1", "26.10.2", "26.10.3", "26.10.4"):
        release(s, "pengyos-desktop", v, ("testing", "stable"))
    assert plan(s, keep_stable=None).pruned == {}
    assert plan(s).pruned == {"pengyos-desktop": ["26.10.1", "26.10.2"]}


def test_cli_accepts_all_for_both_flags(site, capsys):
    assert main(["prune", "--site", str(site), "--keep-stable", "all",
                 "--keep-testing", "all", "--json"]) == 0
    result = json.loads(capsys.readouterr().out)
    # 'all' keeps every testing-only build ahead of stable (26.10.7); 26.10.5 is
    # behind the stable 26.10.6 and goes regardless.
    assert result["pruned"] == {"pengyos-desktop": ["26.10.5"]}


def test_testing_behind_the_newest_stable_always_goes(tmp_path):
    # The 2026-12-02 site: 26.12.3 and .4 were testing builds, 26.12.5 was
    # promoted. Testing only exists ahead of stable, so both go, with any
    # --keep-testing.
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.12.1", ("testing", "stable"))
    release(s, "pengyos-desktop", "26.12.2")
    release(s, "pengyos-desktop", "26.12.3")
    release(s, "pengyos-desktop", "26.12.5", ("testing", "stable"))
    for keep in (0, 1, 3, None):
        p = plan(s, keep_testing=keep)
        assert p.kept["pengyos-desktop"] == ["26.12.1", "26.12.5"], keep
        assert p.pruned["pengyos-desktop"] == ["26.12.2", "26.12.3"], keep


def test_keep_testing_zero_keeps_no_testing_build_ahead_but_the_floor(tmp_path):
    # 0 kept every testing-only build ([-0:] is the whole list).
    s = tmp_path / "site"
    release(s, "pengyos-desktop", "26.10.1", ("testing", "stable"))
    for v in ("26.10.2", "26.10.3", "26.10.4"):
        release(s, "pengyos-desktop", v)
    p = plan(s, keep_testing=0)
    assert p.kept["pengyos-desktop"] == ["26.10.1", "26.10.4"]   # 26.10.4: the newest, as a floor
    assert p.pruned["pengyos-desktop"] == ["26.10.2", "26.10.3"]


def test_with_no_stable_every_testing_build_is_ahead(tmp_path):
    s = tmp_path / "site"
    for v in ("26.10.1", "26.10.2", "26.10.3"):
        release(s, "pengyos-desktop", v)
    assert plan(s, keep_testing=2).kept["pengyos-desktop"] == ["26.10.2", "26.10.3"]
