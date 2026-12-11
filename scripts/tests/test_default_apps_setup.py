"""pengyos-browser-setup.sh installs each default Flathub app once.

Run against a fake flatpak that logs its calls: a fresh machine gets Firefox and
KeePassXC; a machine installed before KeePassXC was added (Firefox marker only)
gets just KeePassXC; an app whose marker exists (installed, or uninstalled by
its owner since) is never installed again; a failed install leaves its marker
unwritten so the service retries.
"""
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OVERLAY = ROOT / "buildroot-external" / "board" / "desktop" / "rootfs-overlay"
SCRIPT = OVERLAY / "usr" / "libexec" / "pengyos" / "pengyos-browser-setup.sh"
UNIT = OVERLAY / "etc" / "systemd" / "system" / "pengyos-browser-setup.service"
APPS = ("org.mozilla.firefox", "org.keepassxc.KeePassXC")


def run(tmp: Path, fail: str = "") -> tuple[int, list[str]]:
    state = tmp / "state"
    state.mkdir(exist_ok=True)
    log = tmp / "calls"
    fake = tmp / "flatpak"
    fake.write_text(
        "#!/bin/sh\n"
        f'echo "$*" >> {log}\n'
        f'case "$*" in *install*{fail or "NOMATCH"}*) exit 1 ;; esac\n'
        "exit 0\n"
    )
    fake.chmod(0o755)
    env = dict(os.environ, PENGYOS_FLATPAK=str(fake), PENGYOS_FLATPAK_STATE=str(state))
    rc = subprocess.run(["sh", str(SCRIPT)], env=env, capture_output=True).returncode
    calls = log.read_text().splitlines() if log.exists() else []
    log.unlink(missing_ok=True)
    return rc, [c.split()[-1] for c in calls if " install " in f" {c} "]


def test_fresh_machine_gets_both(tmp_path):
    rc, installed = run(tmp_path)
    assert rc == 0 and installed == list(APPS)
    assert (tmp_path / "state" / ".pengyos-browser").exists()
    assert (tmp_path / "state" / ".pengyos-app-org.keepassxc.KeePassXC").exists()
    assert run(tmp_path) == (0, [])          # second run: nothing, not even remote-add


def test_existing_machine_gets_only_keepassxc(tmp_path):
    (tmp_path / "state").mkdir()
    (tmp_path / "state" / ".pengyos-browser").touch()
    assert run(tmp_path) == (0, ["org.keepassxc.KeePassXC"])


def test_failed_install_retries(tmp_path):
    rc, _ = run(tmp_path, fail="KeePassXC")
    assert rc != 0
    assert (tmp_path / "state" / ".pengyos-browser").exists()
    assert not (tmp_path / "state" / ".pengyos-app-org.keepassxc.KeePassXC").exists()
    assert run(tmp_path) == (0, ["org.keepassxc.KeePassXC"])


def test_unit_runs_while_any_marker_is_missing():
    text = UNIT.read_text()
    conds = re.findall(r"^ConditionPathExists=(.*)$", text, re.M)
    assert conds == ["|!/var/lib/flatpak/.pengyos-browser",
                     "|!/var/lib/flatpak/.pengyos-app-org.keepassxc.KeePassXC"]
    script = SCRIPT.read_text()
    for app in APPS:
        assert app in script
