"""Tests for the gate's recipe-source check (scripts/pengyos_gate.py).

The check runs `make <pkg>-source` with the gated checkout's BR2_EXTERNAL in the live
pengyos-server-nvidia tree, and Buildroot rewrites that tree for it: .br2-external.mk,
and through syncconfig .config itself. A gate run from a worktree left the nightly's
tree pointing at the worktree; once it was removed, the 19:00 `make show-info` scan
failed and the act lane would have dropped the edition (found 2026-12-05; the same
failure published 26.11.17 without Desktop NVIDIA on 2026-11-14). The check must
leave .config and .br2-external.mk exactly as it found them, and say so loudly when
it cannot.

Run: python3 -m pytest scripts/tests -q   (from the repo root)
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import pengyos_gate as gate  # noqa: E402

REAL_EXT = b"BR2_EXTERNAL ?= /data/PengyOS/buildroot-external\n"
REAL_CONFIG = (b'BR2_EXTERNAL_PENGYOS_PATH="/data/PengyOS/buildroot-external"\n'
               b"BR2_x86_64=y\nBR2_PACKAGE_GONE=y\n")


def setup(tmp_path: Path):
    repo = tmp_path / "repo"
    (repo / gate.RECIPE_SOURCE_PACKAGE_DIR / "foo").mkdir(parents=True)
    (repo / gate.RECIPE_SOURCE_PACKAGE_DIR / "foo" / "foo.mk").write_text("FOO_VERSION = 1\n")
    buildroot = tmp_path / "buildroot"
    buildroot.mkdir()
    out = tmp_path / "output" / "pengyos-server-nvidia"
    out.mkdir(parents=True)
    (out / ".config").write_bytes(REAL_CONFIG)
    (out / ".br2-external.mk").write_bytes(REAL_EXT)
    return repo, buildroot, out


class FakeMake:
    """What Buildroot does to O= when given a BR2_EXTERNAL: record it in
    .br2-external.mk and .config, and drop symbols that checkout does not define."""

    def __init__(self, rc=0, raise_on_source=None, syncconfig_rc=0):
        self.rc, self.raise_on_source, self.syncconfig_rc = rc, raise_on_source, syncconfig_rc
        self.calls = []

    def __call__(self, argv, cwd=None, timeout=None):
        self.calls.append(argv)
        o = Path(next(a for a in argv if a.startswith("O="))[2:])
        ext = next((a.split("=", 1)[1] for a in argv if a.startswith("BR2_EXTERNAL=")), None)
        if ext:
            (o / ".br2-external.mk").write_text(f"BR2_EXTERNAL ?= {ext}\n")
            cfg = (o / ".config").read_text().splitlines()
            cfg = [f'BR2_EXTERNAL_PENGYOS_PATH="{ext}"' if l.startswith("BR2_EXTERNAL_PENGYOS_PATH")
                   else l for l in cfg]
            if "/data/PengyOS" not in ext:      # the branch removed package GONE
                cfg = [l for l in cfg if "GONE" not in l]
            (o / ".config").write_text("\n".join(cfg) + "\n")
        if "syncconfig" in argv:
            return self.syncconfig_rc, "synced"
        if self.raise_on_source:
            raise self.raise_on_source
        return self.rc, "ok" if self.rc == 0 else "foo.tar.gz: hash mismatch"


def by_name(checks):
    return {c.name: c for c in checks}


def assert_restored(out):
    assert (out / ".config").read_bytes() == REAL_CONFIG
    assert (out / ".br2-external.mk").read_bytes() == REAL_EXT


def test_restores_config_and_external(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    make = FakeMake()
    monkeypatch.setattr(gate, "_run", make)
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert checks["recipe-source:foo"].ok and checks["recipe-source-restore"].ok
    assert_restored(out)
    # derived files are regenerated with the tree's own external, not the checkout's
    assert "syncconfig" in make.calls[-1]
    assert "BR2_EXTERNAL=/data/PengyOS/buildroot-external" in make.calls[-1]


def test_failure_still_fails_and_restores(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", FakeMake(rc=2))
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert not checks["recipe-source:foo"].ok
    assert "hash mismatch" in checks["recipe-source:foo"].detail
    assert_restored(out)


def test_restores_even_when_make_raises(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", FakeMake(raise_on_source=KeyboardInterrupt()))
    try:
        gate.check_recipe_sources(repo, None, buildroot, out)
    except KeyboardInterrupt:
        pass
    assert_restored(out)


def test_failed_restore_fails_the_gate(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", FakeMake(syncconfig_rc=2))
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert not checks["recipe-source-restore"].ok
    assert "reconfigure it" in checks["recipe-source-restore"].detail


def test_nothing_in_scope_does_not_touch_the_tree(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", lambda *a, **k: (_ for _ in ()).throw(AssertionError("ran make")))
    [check] = gate.check_recipe_sources(repo, set(), buildroot, out)
    assert check.ok and check.detail == "nothing in scope"


def test_skips_without_a_config(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    (out / ".config").unlink()
    monkeypatch.setattr(gate, "_run", lambda *a, **k: (_ for _ in ()).throw(AssertionError("ran make")))
    [check] = gate.check_recipe_sources(repo, None, buildroot, out)
    assert check.ok and "skipped" in check.detail


class RestampingMake(FakeMake):
    """Real Buildroot also stamps the external's `git describe` into both files, so
    after the act lane's batch commit syncconfig writes a new hash (2026-12-06)."""

    def __init__(self, stamp_path=None, **kw):
        super().__init__(**kw)
        self.stamp_path = stamp_path

    def __call__(self, argv, cwd=None, timeout=None):
        rc, log = super().__call__(argv, cwd, timeout)
        if "syncconfig" in argv:
            o = Path(next(a for a in argv if a.startswith("O="))[2:])
            for f, line in ((".config", 'BR2_EXTERNAL_PENGYOS_VERSION="-g7c857efa"'),
                            (".br2-external.mk", "export BR2_EXTERNAL_PENGYOS_VERSION = -g7c857efa")):
                text = [l for l in (o / f).read_text().splitlines() if "_VERSION" not in l]
                (o / f).write_text("\n".join(text + [line]) + "\n")
            if self.stamp_path:
                (o / ".br2-external.mk").write_text(f"BR2_EXTERNAL ?= {self.stamp_path}\n")
        return rc, log


def test_new_external_version_hash_is_still_restored(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    for f, line in ((".config", b'BR2_EXTERNAL_PENGYOS_VERSION="-gbdcdf572"\n'),
                    (".br2-external.mk", b"export BR2_EXTERNAL_PENGYOS_VERSION = -gbdcdf572\n")):
        (out / f).write_bytes((out / f).read_bytes() + line)
    monkeypatch.setattr(gate, "_run", RestampingMake())
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert checks["recipe-source-restore"].ok, checks["recipe-source-restore"].detail


def test_wrong_external_path_after_restore_still_fails(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", RestampingMake(stamp_path="/data/tmp/gone-worktree"))
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert not checks["recipe-source-restore"].ok
    assert ".br2-external.mk" in checks["recipe-source-restore"].detail


class NewSymbolsMake(FakeMake):
    """main gained packages the tree was configured without: syncconfig writes them
    as "is not set" comments plus a menu comment, which changes no setting (the
    2026-12-09 gate went red on this after Ladybird's recipes merged)."""

    def __call__(self, argv, cwd=None, timeout=None):
        rc, log = super().__call__(argv, cwd, timeout)
        if "syncconfig" in argv:
            o = Path(next(a for a in argv if a.startswith("O="))[2:])
            with (o / ".config").open("a") as f:
                f.write("# BR2_PACKAGE_SKIA is not set\n\n#\n# ladybird needs Qt6\n#\n")
        return rc, log


def test_new_unset_symbols_are_still_restored(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    monkeypatch.setattr(gate, "_run", NewSymbolsMake())
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert checks["recipe-source-restore"].ok, checks["recipe-source-restore"].detail


def test_a_changed_setting_still_fails_the_restore(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)

    class Flips(FakeMake):
        def __call__(self, argv, cwd=None, timeout=None):
            rc, log = super().__call__(argv, cwd, timeout)
            if "syncconfig" in argv:
                o = Path(next(a for a in argv if a.startswith("O="))[2:])
                cfg = (o / ".config").read_text().replace("BR2_PACKAGE_GONE=y",
                                                          "# BR2_PACKAGE_GONE is not set")
                (o / ".config").write_text(cfg)
            return rc, log

    monkeypatch.setattr(gate, "_run", Flips())
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    assert not checks["recipe-source-restore"].ok
    assert ".config" in checks["recipe-source-restore"].detail


def test_host_only_recipe_uses_the_host_source_target(tmp_path, monkeypatch):
    repo, buildroot, out = setup(tmp_path)
    gn = repo / gate.RECIPE_SOURCE_PACKAGE_DIR / "gn"
    gn.mkdir()
    (gn / "gn.mk").write_text("HOST_GN_VERSION = 1\n$(eval $(host-generic-package))\n")
    both = repo / gate.RECIPE_SOURCE_PACKAGE_DIR / "bar"
    both.mkdir()
    (both / "bar.mk").write_text("$(eval $(cmake-package))\n$(eval $(host-cmake-package))\n")
    make = FakeMake()
    monkeypatch.setattr(gate, "_run", make)
    checks = by_name(gate.check_recipe_sources(repo, None, buildroot, out))
    targets = [c[-1] for c in make.calls if "syncconfig" not in c]
    assert targets == ["bar-source", "foo-source", "host-gn-source"]
    assert checks["recipe-source:gn"].ok
