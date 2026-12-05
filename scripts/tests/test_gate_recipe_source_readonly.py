"""Tests for the gate's recipe-source check (scripts/pengyos_gate.py).

The check runs `make <pkg>-source` with the gated checkout's BR2_EXTERNAL, and
Buildroot records that path in `<O>/.br2-external.mk`. Run with O= pointing at the
live pengyos-server-nvidia tree, a gate run from a worktree left the nightly's tree
pointing at the worktree; once it was removed, the 19:00 `make show-info` scan failed
and the act lane would have dropped the edition (found 2026-12-05; the same failure
published 26.11.17 without Desktop NVIDIA on 2026-11-14). The check must leave the
tree's .br2-external.mk exactly as it found it.

Run: python3 -m pytest scripts/tests -q   (from the repo root)
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import pengyos_gate as gate  # noqa: E402


REAL = b"BR2_EXTERNAL ?= /data/PengyOS/buildroot-external\n"


def setup(tmp_path: Path):
    repo = tmp_path / "repo"
    (repo / gate.RECIPE_SOURCE_PACKAGE_DIR / "foo").mkdir(parents=True)
    (repo / gate.RECIPE_SOURCE_PACKAGE_DIR / "foo" / "foo.mk").write_text("FOO_VERSION = 1\n")
    buildroot = tmp_path / "buildroot"
    buildroot.mkdir()
    out = tmp_path / "output" / "pengyos-server-nvidia"
    out.mkdir(parents=True)
    (out / ".config").write_text("BR2_x86_64=y\n")
    (out / ".br2-external.mk").write_bytes(REAL)
    return repo, buildroot, out


def make_writes_external(argv, cwd=None, timeout=None, rc=0):
    """What Buildroot does: record the BR2_EXTERNAL it was given in <O>."""
    o = Path(next(a for a in argv if a.startswith("O="))[2:])
    ext = next(a for a in argv if a.startswith("BR2_EXTERNAL="))[len("BR2_EXTERNAL="):]
    (o / ".br2-external.mk").write_text(f"BR2_EXTERNAL ?= {ext}\n")
    return rc, "ok" if rc == 0 else "foo.tar.gz: hash mismatch"


def test_recipe_source_restores_the_trees_external(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", make_writes_external)
    [check] = gate.check_recipe_sources(repo, None, buildroot, out)
    assert check.name == "recipe-source:foo" and check.ok
    assert (out / ".br2-external.mk").read_bytes() == REAL


def test_recipe_source_failure_fails_and_still_restores(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", lambda argv, cwd=None, timeout=None:
                        make_writes_external(argv, rc=2))
    [check] = gate.check_recipe_sources(repo, None, buildroot, out)
    assert not check.ok and "hash mismatch" in check.detail
    assert (out / ".br2-external.mk").read_bytes() == REAL


def test_recipe_source_restores_even_when_make_raises(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)

    def boom(argv, cwd=None, timeout=None):
        make_writes_external(argv)
        raise KeyboardInterrupt
    monkeypatch.setattr(gate, "_run", boom)
    try:
        gate.check_recipe_sources(repo, None, buildroot, out)
    except KeyboardInterrupt:
        pass
    assert (out / ".br2-external.mk").read_bytes() == REAL


def test_recipe_source_skips_without_a_config(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    (out / ".config").unlink()
    monkeypatch.setattr(gate, "_run", lambda *a, **k: (_ for _ in ()).throw(AssertionError("ran make")))
    [check] = gate.check_recipe_sources(repo, None, buildroot, out)
    assert check.ok and "skipped" in check.detail
