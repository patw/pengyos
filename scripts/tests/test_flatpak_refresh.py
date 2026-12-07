"""pengyos-flatpak-refresh: the Flatpak NVIDIA runtime follows the driver, and an
OS update refreshes the system Flatpaks without ever failing the update.

Runs the real script against a fake `flatpak` that keeps its state in files."""
from __future__ import annotations

import os
import subprocess
import textwrap
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
OVERLAY = REPO / "buildroot-external/board/desktop/rootfs-overlay"
SCRIPT = OVERLAY / "usr/libexec/pengyos/pengyos-flatpak-refresh"
STEP = OVERLAY / "usr/lib/pengyos/update.d/60-flatpak-refresh"

FAKE = textwrap.dedent("""\
    #!/usr/bin/env python3
    import os, sys
    st = os.environ["FAKE_STATE"]
    def read(n):
        try:
            return [l for l in open(os.path.join(st, n)).read().splitlines() if l]
        except FileNotFoundError:
            return []
    a = [x for x in sys.argv[1:] if x != "--system"]
    open(os.path.join(st, "log"), "a").write(" ".join(a) + "\\n")
    rts = [l.split() for l in read("runtimes")]   # name branch arch
    if a[0] == "remotes":
        print("\\n".join(read("remotes")))
    elif a[0] == "list" and "--app" in a:
        print("\\n".join(read("apps")))
    elif a[0] == "list" and "--columns=application,branch" in a:
        print("\\n".join(f"{n}\\t{b}" for n, b, _ in rts))
    elif a[0] == "list" and "--columns=application" in a and "--runtime" in a:
        print("\\n".join(n for n, _, _ in rts))
    elif a[0] == "info":
        name, branch = a[1].split("//")
        sys.exit(0 if any(n == name and b == branch for n, b, _ in rts) else 1)
    elif a[0] == "install":
        if os.path.exists(os.path.join(st, "offline")):
            sys.exit(1)
        name, branch = a[-1].split("//")
        open(os.path.join(st, "runtimes"), "a").write(f"{name} {branch} x86_64\\n")
    elif a[0] == "uninstall":
        name, branch = a[-1].split("//")
        keep = [f"{n} {b} {x}" for n, b, x in rts if not (n == name and b == branch)]
        open(os.path.join(st, "runtimes"), "w").write("".join(l + "\\n" for l in keep))
    elif a[0] == "update":
        sys.exit(1 if os.path.exists(os.path.join(st, "offline")) else 0)
""")


@pytest.fixture
def box(tmp_path: Path):
    st = tmp_path / "state"
    st.mkdir()
    fake = tmp_path / "flatpak"
    fake.write_text(FAKE)
    fake.chmod(0o755)
    mod = tmp_path / "module-nvidia"
    mod.mkdir()
    (mod / "version").write_text("620.85.02\n")
    new = tmp_path / "new-root"
    (new / "usr/lib").mkdir(parents=True)
    (new / "usr/lib/libnvidia-ml.so.620.85.02").write_text("")
    (new / "usr/lib/libnvidia-ml.so.1").symlink_to("libnvidia-ml.so.620.85.02")
    (st / "remotes").write_text("flathub\n")
    (st / "apps").write_text("com.valvesoftware.Steam\norg.mozilla.firefox\n")
    (st / "runtimes").write_text(
        "org.freedesktop.Platform 25.08 x86_64\n"
        "org.freedesktop.Platform.GL.nvidia-615-78-08 1.4 x86_64\n"
        "org.freedesktop.Platform.GL32.nvidia-615-78-08 1.4 x86_64\n"
        # as on behopc (12-07): the 32-bit runtimes are x86_64 refs too
        "org.freedesktop.Platform.Compat.i386 26.08 x86_64\n"
        "org.freedesktop.Platform.VAAPI.nvidia.i386 26.08 x86_64\n")
    conf = tmp_path / "update.conf"
    conf.write_text("channel = testing\n")

    class Box:
        state, root, module, config = st, new, mod, conf

        def run(self, *args: str) -> subprocess.CompletedProcess:
            env = {**os.environ, "FAKE_STATE": str(st), "PENGYOS_FLATPAK": str(fake),
                   "PENGYOS_UPDATE_CONF": str(conf), "PENGYOS_NVIDIA_MODULE": str(mod)}
            return subprocess.run(["sh", str(SCRIPT), *args], env=env, capture_output=True, text=True)

        def log(self) -> list[str]:
            p = st / "log"
            return p.read_text().splitlines() if p.exists() else []

        def runtimes(self) -> str:
            return (st / "runtimes").read_text()
    return Box()


def test_update_installs_the_new_drivers_pair_and_refreshes(box) -> None:
    r = box.run("--new-root", str(box.root))
    assert r.returncode == 0, r.stdout + r.stderr
    assert "org.freedesktop.Platform.GL.nvidia-620-85-02 1.4" in box.runtimes()
    assert "org.freedesktop.Platform.GL32.nvidia-620-85-02 1.4" in box.runtimes()
    # both slots run 620 now, so nothing needs 615's pair any more
    assert "nvidia-615-78-08" not in box.runtimes()
    assert "VAAPI.nvidia.i386" in box.runtimes()  # not a driver pair
    assert any(l.startswith("update") for l in box.log())
    # the driver pair comes before the full refresh
    order = [l.split()[0] for l in box.log() if l.split()[0] in ("install", "uninstall", "update")]
    assert order == ["install", "install", "uninstall", "uninstall", "update"]


def test_the_version_comes_from_the_new_system_not_the_running_driver(box) -> None:
    (box.module / "version").write_text("615.78.08\n")
    box.run("--new-root", str(box.root))
    assert "GL.nvidia-620-85-02" in box.runtimes()
    # 615 is the running driver: the rollback slot needs its pair
    assert "GL.nvidia-615-78-08 1.4" in box.runtimes()
    assert "GL32.nvidia-615-78-08 1.4" in box.runtimes()


def test_a_pair_no_slot_uses_is_removed_and_the_rollback_pair_kept(box) -> None:
    # behopc after 26.12.12: 615 and 620 pairs; an update to a 625 system
    (box.state / "runtimes").write_text(box.runtimes() +
        "org.freedesktop.Platform.GL.nvidia-620-85-02 1.4 x86_64\n"
        "org.freedesktop.Platform.GL32.nvidia-620-85-02 1.4 x86_64\n")
    (box.root / "usr/lib/libnvidia-ml.so.620.85.02").rename(box.root / "usr/lib/libnvidia-ml.so.625.10.01")
    r = box.run("--new-root", str(box.root))
    assert r.returncode == 0, r.stdout + r.stderr
    rts = box.runtimes()
    assert "GL.nvidia-625-10-01" in rts and "GL32.nvidia-625-10-01" in rts
    assert "GL.nvidia-620-85-02" in rts and "GL32.nvidia-620-85-02" in rts
    assert "615-78-08" not in rts
    assert "removed org.freedesktop.Platform.GL32.nvidia-615-78-08" in r.stdout


def test_drivers_policy_also_drops_stale_pairs(box) -> None:
    box.config.write_text("flatpak = drivers\n")
    box.run("--new-root", str(box.root))
    assert "615-78-08" not in box.runtimes()


def test_boot_never_removes_a_pair(box) -> None:
    box.run("--boot")
    assert "GL.nvidia-615-78-08" in box.runtimes()
    assert not any(l.startswith("uninstall") for l in box.log())


def test_drivers_policy_skips_the_full_refresh(box) -> None:
    box.config.write_text("channel = testing\nflatpak = drivers  # keep apps as they are\n")
    box.run("--new-root", str(box.root))
    assert "GL.nvidia-620-85-02" in box.runtimes()
    assert not any(l.startswith("update") for l in box.log())


def test_off_policy_touches_nothing(box) -> None:
    box.config.write_text("flatpak = off\n")
    r = box.run("--new-root", str(box.root))
    assert r.returncode == 0
    assert box.log() == []


def test_no_nvidia_module_means_no_nvidia_runtime(box) -> None:
    (box.module / "version").unlink()
    box.module.rmdir()
    box.run("--new-root", str(box.root))
    assert "620-85-02" not in box.runtimes()
    assert any(l.startswith("update") for l in box.log())


def test_steams_compat_runtime_alone_brings_gl32(box) -> None:
    # behopc 26.12.12: Steam's Compat.i386 (an x86_64 ref) and no GL32 yet
    (box.state / "runtimes").write_text(
        "org.freedesktop.Platform 26.08 x86_64\n"
        "org.freedesktop.Platform.Compat.i386 26.08 x86_64\n")
    box.run("--boot")
    assert "GL32.nvidia-620-85-02" in box.runtimes()


def test_no_32bit_runtimes_means_no_gl32(box) -> None:
    (box.state / "runtimes").write_text("org.freedesktop.Platform 25.08 x86_64\n")
    box.run("--new-root", str(box.root))
    assert "GL.nvidia-620-85-02" in box.runtimes()
    assert "GL32" not in box.runtimes()


def test_offline_update_never_fails(box) -> None:
    (box.state / "offline").write_text("")
    r = box.run("--new-root", str(box.root))
    assert r.returncode == 0
    assert "could not install" in r.stdout
    # without the new pair in place nothing old is taken away
    assert "GL.nvidia-615-78-08" in box.runtimes()
    assert not any(l.startswith("uninstall") for l in box.log())


def test_boot_fallback_fails_offline_so_its_service_retries(box) -> None:
    (box.state / "offline").write_text("")
    assert box.run("--boot").returncode == 1
    (box.state / "offline").unlink()
    r = box.run("--boot")
    assert r.returncode == 0
    assert "GL.nvidia-620-85-02" in box.runtimes()
    assert not any(l.startswith("update") for l in box.log())  # boot never refreshes apps


def test_nothing_to_do_without_flathub_or_apps(box) -> None:
    (box.state / "remotes").write_text("")
    assert box.run("--boot").returncode == 0
    (box.state / "remotes").write_text("flathub\n")
    (box.state / "apps").write_text("")
    assert box.run("--boot").returncode == 0
    assert not any(l.startswith(("install", "update")) for l in box.log())


def test_already_installed_is_left_alone(box) -> None:
    box.run("--boot")
    n = sum(l.startswith("install") for l in box.log())
    box.run("--boot")
    assert sum(l.startswith("install") for l in box.log()) == n


def test_update_step_never_fails_the_update(tmp_path: Path) -> None:
    new = tmp_path / "new"
    helper = new / "usr/libexec/pengyos/pengyos-flatpak-refresh"
    helper.parent.mkdir(parents=True)
    helper.write_text("#!/bin/sh\nexit 7\n")
    helper.chmod(0o755)
    r = subprocess.run(["sh", str(STEP)], env={**os.environ, "PENGYOS_NEW_ROOT": str(new)},
                       capture_output=True, text=True)
    assert r.returncode == 0
