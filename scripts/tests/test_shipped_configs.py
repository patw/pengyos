"""scripts/shipped-configs.{toml,py}: every shipped config has a rule, the rules are
live, and each checker rejects a broken file in the program the image ships.

The checker tests need a built target tree (/data/build/pengyos/output, or
$PENGYOS_OUTPUT) and user namespaces; without them they skip, and the gate's
shipped-config check says it skipped.
"""

from __future__ import annotations

import fnmatch
import importlib.util
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("shipped_configs", REPO / "scripts/shipped-configs.py")
sc = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = sc  # dataclasses look their module up
spec.loader.exec_module(sc)


def test_every_shipped_file_has_a_rule():
    rules, extras = sc.load()
    assert sc.coverage(rules, sc.shipped(extras)) == []


def test_a_new_file_without_a_rule_is_reported(tmp_path):
    rules, _ = sc.load()
    new = sc.Config("server", "etc/foo/foo.conf", tmp_path / "foo.conf")
    assert sc.coverage(rules, [new]) == ["server:etc/foo/foo.conf"]


def test_every_rule_matches_a_shipped_file():
    rules, extras = sc.load()
    keys = [c.key for c in sc.shipped(extras)]
    dead = [r.glob for r in rules if not any(fnmatch.fnmatchcase(k, r.glob) for k in keys)]
    assert dead == [], f"rules that match nothing (stale): {dead}"


def test_rules_name_real_checkers_and_reasons_are_given():
    rules, _ = sc.load()
    for r in rules:
        assert r.check in sc.CHECKERS or r.reason.strip(), r.glob


def test_extras_exist():
    _, extras = sc.load()
    for e in extras:
        assert e.src.is_file(), e.src


def test_post_build_still_installs_the_extras():
    _, extras = sc.load()
    text = (REPO / "buildroot-external/board/server/post-build.sh").read_text()
    for e in extras:
        assert e.src.name in text, f"{e.src} is no longer installed by server/post-build.sh"


# --- the checkers, against the programs the image ships ----------------------

def _target(board: str) -> Path:
    return sc.DEFAULT_OUTPUT / sc.BOARD_TARGET[board] / "target"


def _usable() -> bool:
    if not (_target("server") / "usr/bin").is_dir() or not (_target("desktop") / "usr/bin").is_dir():
        return False
    if not shutil.which("unshare"):
        return False
    return subprocess.run(["unshare", "-rm", "true"], capture_output=True).returncode == 0


needs_target = pytest.mark.skipif(not _usable(), reason="no build output or no user namespaces")

# (checker, board, path in the image, broken content, text the program reports)
BROKEN = [
    ("tmux", "server", "etc/tmux.conf", "bind-key -o V split-window -v\n", "unknown flag"),
    ("sshd", "server", "etc/ssh/sshd_config", "BogusOption yes\n", "Bad configuration option"),
    ("visudo", "server", "etc/sudoers.d/x", "foo bar baz\n", "syntax error"),
    ("dnsmasq", "server", "etc/dnsmasq.conf", "bogus-opt=1\n", "bad option"),
    ("smartd", "server", "etc/smartd.conf", "DEVICESCAN -Z\n", ""),
    ("systemd-daemon", "server", "usr/lib/systemd/logind.conf.d/x.conf",
     "[Login]\nBogusLogin=1\n", "Unknown key"),
    ("systemd-daemon", "server", "etc/systemd/network/x.network",
     "[Match]\nName=en*\n[Network]\nBogusNet=1\n", "Unknown key"),
    ("systemd-unit", "server", "etc/systemd/system/x.service",
     "[Service]\nExecStart=/usr/bin/true\nBogusKey=1\n", "Unknown key"),
    ("pid1-keys", "server", "usr/lib/systemd/system.conf.d/x.conf",
     "[Manager]\nDefaultLimitMEMLOK=1\n", "DefaultLimitMEMLOK"),
    ("tmpfiles", "server", "usr/lib/tmpfiles.d/x.conf", "Z bogus line\n", "not absolute"),
    ("udev-rules", "desktop", "usr/lib/udev/rules.d/x.rules", 'ACTION=="add", BOGUS=="x"\n', "Invalid key"),
    ("modprobe", "desktop", "etc/modprobe.d/x.conf", "options amdgpu psr=1\n", "psr"),
    ("starship", "server", "etc/pengyos/shell/starship.toml", "[nope]\nfoo = 1\n", "Unknown key"),
    ("networkmanager", "desktop", "etc/NetworkManager/NetworkManager.conf", "[main\n", ""),
    ("pam", "desktop", "etc/pam.d/x", "auth required pam_nonexistent.so\n", "pam_nonexistent"),
]


@needs_target
@pytest.mark.parametrize("checker,board,path,content,says", BROKEN, ids=[b[0] + ":" + b[2] for b in BROKEN])
def test_checker_rejects_a_broken_file(tmp_path, checker, board, path, content, says):
    src = tmp_path / Path(path).name
    src.write_text(content)
    res = sc.CHECKERS[checker](_target(board), sc.Config(board, path, src), "/" + path)
    assert not res.ok and not res.skipped, res.detail
    assert says in res.detail, res.detail


@needs_target
def test_the_shipped_tmux_conf_loads():
    rules, extras = sc.load()
    cfg = next(e for e in extras if e.path == "etc/tmux.conf")
    res = sc.check_one(sc.match(rules, cfg), cfg, sc.DEFAULT_OUTPUT)
    assert res.ok, res.detail


@needs_target
def test_an_allowed_message_passes_and_others_still_fail(tmp_path):
    src = tmp_path / "x.netdev"
    src.write_text("[NetDev]\nName=wg0\nKind=wireguard\n[WireGuard]\nPrivateKeyFile=/etc/wg0.key\n"
                   "[WireGuardPeer]\nPublicKey=PLACEHOLDER=\n")
    cfg = sc.Config("server", "etc/systemd/network/x.netdev", src)
    allow = sc.Rule("*", check="systemd-daemon", allow=("Failed to decode wireguard key",))
    assert sc.check_one(allow, cfg, sc.DEFAULT_OUTPUT).ok
    src.write_text(src.read_text() + "BogusPeer=1\n")
    assert not sc.check_one(allow, cfg, sc.DEFAULT_OUTPUT).ok
