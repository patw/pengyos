#!/usr/bin/env python3
"""Write /usr/share/pengyos.txt, /usr/share/pengyos/packages.txt and the motd nudge.

    python3 board/common/pengyos-txt.py TARGET_DIR [BUILD_DIR]

Run from each edition's post-build.sh, after os-release.sh and the tool stubs, so
the last edition's run describes the finished tree. It is idempotent: a second
post-build pass (release.sh's SBOM embed) writes the same files again.

pengyos.txt is the one page a person or an agent reads to learn how this machine
differs from the Linux they know: an image you do not change, updates by slot, the
dev guest, timers instead of cron, the container lanes, the firewall, the
commands this edition ships and what it leaves out on purpose. Every
edition-specific sentence is chosen by what TARGET_DIR holds, never by the edition
name, so the page cannot claim a tool the image lacks. The command list comes from
the files themselves, and a command with no entry in TOOLS still gets listed.

The motd's first line becomes "PengyOS <edition> <version> -- how this system
works: /usr/share/pengyos.txt". `ssh host cmd` never shows a motd, so the stubs,
/etc/os-release (PENGYOS_README) and the skills carry the same pointer.
"""
from __future__ import annotations

import os
import re
import sys
from pathlib import Path

README = "/usr/share/pengyos.txt"
PACKAGES = "/usr/share/pengyos/packages.txt"

# One line per command, for the "Commands on this machine" list. A command that
# the image ships and this table lacks is listed with no description, and
# scripts/tests/test_pengyos_txt.py fails, so the table keeps up. Each line fits
# in 54 columns: with the longest name, the table is still 80 wide.
TOOLS = {
    "pengy-cli": "ask Pengy, the built-in assistant, in this terminal",
    "pengy-web": "Pengy in a browser",
    "pengy": "the Pengy desktop app",
    "pengy-vmm": "VMs and their screens in a browser (127.0.0.1:5100)",
    "pengy-games": "the Godot games hub (--list, --remix, --headless)",
    "godot": "Godot Engine 4.8 IDE & runtime (2D/3D GDScript games)",
    "pengyos-update": "version, slots, updates and rollback",
    "pengyos-services": "what this machine serves, and after a reboot",
    "pengyos-firewall": "status; allow PORT [--from CIDR] (as root)",
    "pengyos-guest": "distrobox guests; `dev` has the compilers",
    "dx": "one command in the dev guest, here (dx --shell)",
    "pengyos-vm": "VMs in ~/vms: create, start, snapshot, iso, console",
    "pengyos-shares": "share folders over SMB: add, remove, passwd",
    "pengyos-backup": "restic backups: init, enable JOB, run, status, restore",
    "pengyos-alert": "alerts over ntfy/mail: status, test, send",
    "pengyos-webui": "serve pengy-web at boot (no login: loopback only)",
    "pengyos-gpu-memory": "how much RAM an AMD GPU may use: status, set",
    "pengyos-ssh-password": "SSH password logins: status, on, off (keys only)",
    "pengyos-postmortem": "why did that session or boot end? (the journal)",
    "pengyos-skills": "bring ~/skills up to date (runs at each login)",
    "pengyos-install": "the install engine the installers drive",
    "pengyos-install-tui": "the console installer",
    "pengyos-install-gui": "the graphical installer",
    "pengyos-autologin": "automatic login to the desktop: on or off",
    "pengyos-appimage": "add an AppImage to the launcher; why won't it start",
    "pengyos-remote": "remote desktop (RDP) of the logged-in session",
    "pengyos-screen": "agents see and drive this desktop, once you allow it",
    "pengyos-rgb": "RGB lights: set a colour or play a light show",
    "pengyos-lighting": "the Lighting app: pattern cards over pengyos-rgb",
    "pengyos-remote-desktop": "Remote Desktop: outgoing RDP/VNC client and incoming pengyos-remote server",
    "pengyos-sync": "first-class OS file & profile sync over Syncthing (profiles, publish/subscribe, device pairing)",
    "pengyos-mail": "Desktop IMAP/SMTP email client, local SQLite cache, notifications, and agent CLI",
    "pengyos-calendar": "Desktop local + CalDAV calendar, .ics import, reminders, and agent CLI",
    "pengyos-sharing": "the File Sharing app over pengyos-shares",
    "pengyos-updates": "the Updates app and notifier",
    "pengyos-disks": "the Disks app: partition, format, write images",
    "pengyos-usage": "the Disk Usage app: what is taking the space",
    "pengyos-hwmon": "Hardware Monitor: temps, fans, power",
    "pengyos-fans": "fan profiles: status, detect, profile (as root)",
    "pengyos-firmware": "the Firmware app (fwupd)",
    "pengyos-machines": "the Machines app: VMs, dev boxes, containers",
    "pengyos-gamepads": "the Gamepads app: list and test controllers",
    "pengyos-camera": "the Camera app: webcam preview, mic meter, video",
    "pengyos-vidclip": "VidClip: trim a video; --export for scripts",
    "pengyos-paint": "Pengy Paint: screenshot markup & image annotation",
    "pengyos-recorder": "Screen Recorder: screen/window + audio & mic",
    "pengyos-printers": "the Printers app: printers, queue, test page",
    "pengyos-themes": "icon themes, colour themes and Looks, with undo",
    "pengyos-secrets": "KeePass KDBX4 password & 2FA vault (GUI, applet, CLI)",
    "pengyos-dri-prime": "run an app on the discrete AMD GPU",
    "prime-run": "run an app on the NVIDIA GPU",
    # The games (their own packages, so the repo test does not see them).
    "pengy-blocks": "Glacier Blocks: falling blocks",
    "pengy-floe": "Flappy Pengy: flap through the gaps in the ice",
    "pengy-invaders": "Thaw Invaders: one laser against the invaders",
    "pengy-lander": "Ice Lander: land the probe, slow and level",
    "pengy-merge": "Icefloe 2048: slide and fuse the floes",
    "pengy-pong": "Penguin Pong: first to eleven",
    "pengy-rogue": "Ice Rogue: 10-floor arctic roguelike",
    "pengy-solitaire": "Frostbite Solitaire: Klondike, draw three",
    "pengy-raid": "Glacier Raid: icy fjord flight & fuel depots",
    "pengy-race": "Polar Position: pseudo-3D snow grand prix",
    "pengy-hopper": "Frost Hopper: dodge fat seals & killer whales",
    "pengy-revenge": "Pengy's Revenge: neutral zone & Zorlon cannon",
    "pengy-command": "Igloo Command: defend six igloos with cryo-silos",
    "pengy-breaker": "Glacier Breaker: brick breaker with upgrades",
    "pengy-sweeper": "Snow Sweeper: icy Minesweeper with 3 sizes",
    "pengy-sokoban": "Frost Sokoban: ice-crate puzzles with undo",
    "pengy-freecell": "Polar FreeCell: open-info card solitaire",
    "pengy-chomp": "Krill Chomp: ice-maze arcade chaser",
    "pengy-asteroids": "Iceberg Blaster: 360 vector iceberg shooter",
    "pengy-serpent": "Frost Serpent: arcade snake + 2P ice-cycles",
    "pengy-climber": "Igloo Climber: arcade ice-ladder platformer",
    "pengy-pinball": "Glacier Pinball: aurora table + multiball",
    "pengy-swarm": "Tundra Swarm: arctic survivor roguelite",
    "pengy-defense": "Arctic Defense: polar tower defense",
}

# Commands people reach for that no edition ships, and what to do instead. Each is
# listed only when the image really lacks it (no file of that name, or only a
# PengyOS stub), so an edition that gains one stops claiming it is absent.
# {elsewhere} becomes where this edition can run it: in the dev guest, in a
# container, or (Core) on another machine.
ABSENT = [
    (("apt", "apt-get", "dnf", "yum", "pacman", "zypper"),
     "no package manager: the system is one signed image"),
    (("cc", "gcc", "make", "cmake", "cargo", "go"), "no compilers: build {elsewhere}"),
    (("crontab", "cron", "at"), "no cron or at: systemd timers do this"),
    (("nginx", "caddy", "httpd", "apache2"), "no web server: run one {container}"),
    (("node", "npm", "dotnet", "java", "php", "ruby"),
     "no runtimes beyond Python: run them {elsewhere}"),
    (("ffmpeg",), "no ffmpeg command: run it {elsewhere}"),
    (("docker",), "no docker{docker}"),
    (("syncthing", "snap"), "not shipped"),
]

STUB_MARK = b"PengyOS stub"
PATH_DIRS = ("usr/bin", "usr/sbin", "bin", "sbin")


def os_release(target: Path) -> dict[str, str]:
    out = {}
    for line in (target / "usr/lib/os-release").read_text().splitlines():
        k, sep, v = line.partition("=")
        if sep:
            out[k] = v.strip().strip('"')
    return out


def has(target: Path, rel: str) -> bool:
    return (target / rel).exists() or (target / rel).is_symlink()


def preset_disables(target: Path, unit: str) -> bool:
    """True when a systemd preset in the image says `disable UNIT`."""
    for d in ("usr/lib/systemd/system-preset", "etc/systemd/system-preset"):
        for f in sorted((target / d).glob("*.preset")) if (target / d).is_dir() else []:
            for line in f.read_text(errors="replace").splitlines():
                if line.split() == ["disable", unit]:
                    return True
    return False


def is_stub(p: Path) -> bool:
    try:
        with open(p, "rb") as f:
            return STUB_MARK in f.read(512)
    except OSError:
        return False


def command(target: Path, name: str) -> str | None:
    """'real', 'stub' or None for a command name in TARGET_DIR's PATH."""
    for d in PATH_DIRS:
        p = target / d / name
        if p.exists():
            return "stub" if is_stub(p) else "real"
    return None


def real(target: Path, name: str) -> bool:
    return command(target, name) == "real"


def shipped_tools(target: Path) -> list[str]:
    names = set()
    for d in PATH_DIRS:
        dd = target / d
        if not dd.is_dir():
            continue
        for p in dd.iterdir():
            n = p.name
            if (n.startswith(("pengy-", "pengyos-")) or n == "pengy" or n in TOOLS) and not is_stub(p):
                if p.exists():
                    names.add(n)
    order = list(TOOLS)
    return sorted(names, key=lambda n: (order.index(n) if n in order else len(order), n))


def stubs(target: Path) -> list[str]:
    d = target / "usr/bin"
    return sorted(p.name for p in d.iterdir() if p.is_file() and is_stub(p)) if d.is_dir() else []


# --------------------------------------------------------------------------
# Package list: names from Buildroot's packages-file-list.txt, versions from the
# build directory names (NAME-VERSION).
# --------------------------------------------------------------------------

def packages(build_dir: Path | None) -> list[tuple[str, str]]:
    if not build_dir or not (build_dir / "packages-file-list.txt").is_file():
        return []
    names = set()
    with open(build_dir / "packages-file-list.txt", errors="replace") as f:
        for line in f:
            n = line.split(",", 1)[0].strip()
            if n:
                names.add(n)
    dirs = [p.name for p in build_dir.iterdir() if p.is_dir()]
    out = []
    for n in sorted(names):
        # util-linux-2.41.5 belongs to util-linux, util-linux-libs-2.41.5 does not:
        # a directory is n's when what follows "n-" is no longer package's tail.
        longer = [x[len(n) + 1:] for x in names if x.startswith(n + "-")]
        cands = [d[len(n) + 1:] for d in dirs if d.startswith(n + "-")]
        cands = [c for c in cands if not any(c == t or c.startswith(t + "-") for t in longer)]
        ver = [c for c in cands if re.match(r"v?\d", c)] or cands
        if n.startswith("skeleton"):
            continue  # Buildroot's base-layout pseudo-packages: no version, no software
        out.append((n, ver[0] if len(ver) == 1 else "-"))
    return out


def guests(target: Path) -> list[tuple[str, str, bool]]:
    """(name, description, shares the NVIDIA driver) per guest in guests.d, dev first."""
    import tomllib
    out = []
    for f in sorted((target / "usr/share/pengyos/guests.d").glob("*.toml")):
        try:
            book = tomllib.loads(f.read_text(encoding="utf-8")).get("guests", {})
        except (OSError, tomllib.TOMLDecodeError):
            continue
        for name, body in book.items():
            out.append((name, str(body.get("description", "")), bool(body.get("nvidia", False))))
    return sorted(out, key=lambda g: (g[0] != "dev", g[0]))


def python_version(target: Path) -> str | None:
    """``3.14`` for an image with usr/lib/python3.14/os.py[c], else None."""
    found = []
    for d in (target / "usr/lib").glob("python3.*"):
        m = re.fullmatch(r"python(3\.\d+)", d.name)
        if m and ((d / "os.py").exists() or (d / "os.pyc").exists()):
            found.append(m.group(1))
    return max(found, key=lambda v: int(v.split(".")[1])) if found else None


# --------------------------------------------------------------------------
# The page
# --------------------------------------------------------------------------

def wrap_list(items: list[str], indent: str = "  ", width: int = 78) -> list[str]:
    lines, cur = [], indent
    for it in items:
        add = it if cur.strip() == "" else " " + it
        if len(cur) + len(add) > width and cur.strip():
            lines.append(cur)
            cur = indent + it
        else:
            cur += add
    if cur.strip():
        lines.append(cur)
    return lines


def render(target: Path, pkgs: list[tuple[str, str]]) -> str:
    rel = os_release(target)
    variant = rel.get("VARIANT", "")
    version = rel.get("IMAGE_VERSION", "")
    image_id = rel.get("IMAGE_ID", "")
    build = rel.get("BUILD_ID", "")
    ab = has(target, "usr/bin/pengyos-update")
    guest = real(target, "pengyos-guest")
    dx = real(target, "dx")
    declared = guests(target) if guest else []
    gpu_guest = any(g[2] for g in declared)
    podman = real(target, "podman")
    quadlet_readme = has(target, "etc/containers/systemd/README")
    flatpak = real(target, "flatpak")
    desktop_fw = has(target, "usr/lib/pengyos/nftables.d/input-desktop.nft")
    router_example = has(target, "usr/share/pengyos/examples/router/README.md")
    nm = real(target, "NetworkManager") or real(target, "nmcli")
    wpa = real(target, "wpa_supplicant")
    uv = real(target, "uv")
    pyver = python_version(target)
    services = real(target, "pengyos-services")
    vm = real(target, "pengyos-vm")
    # oomd comes with the Server layer, and the Desktop's preset turns it off for
    # earlyoom (oomd kills whole cgroups, and the COSMIC session is one).
    oomd = has(target, "etc/systemd/system/-.slice.d/50-pengyos-oomd.conf") and not preset_disables(
        target, "systemd-oomd.service")
    earlyoom = has(target, "etc/default/earlyoom") and real(target, "earlyoom")
    sudo = real(target, "sudo")
    S = "sudo " if sudo else ""

    L: list[str] = []
    title = f"PengyOS {variant} {version} -- how this system works"
    L += [title, "=" * len(title), ""]
    L += [
        "PengyOS is built from source with Buildroot. It is not Debian, Fedora or Arch,",
        "and several habits from those do not apply here. Read this before installing",
        "software, editing system files or scheduling jobs. It describes this edition",
        "only, and was written when the image was built:",
        f"{image_id} {version}, commit {build}.",
        "",
    ]

    L += ["THE SYSTEM IS AN IMAGE", ""]
    L += [
        "  /           the system image, read-only. Not even root can change /usr.",
        "  /etc        an overlay: the image's /etc below, your changes above (kept",
        "              on the data partition, they survive updates).",
        "  /home /var /root   on the data partition; updates never touch them.",
        "  /usr/local  yours, on data, first on PATH: the place for a stopgap binary",
        "              or library until an image ships the real fix.",
        "",
    ]
    if ab:
        L += [
            "  Updates replace the whole image. There are two system slots: an update",
            "  is written to the one not running, booted once on trial, and kept only",
            "  if the system comes up. If it doesn't, the old slot boots again.",
            "",
        ]
        cmds = [("pengyos-update status", "version, channel, slots"),
                ("pengyos-update check", "is a newer signed release out?"),
                (f"{S}pengyos-update apply", "write it to the other slot"),
                (f"{S}pengyos-update rollback", "make the other slot the default again"),
                (f"{S}pengyos-update channel stable|testing", "")]
        w = max(len(c) for c, d in cmds if d) + 2
        L += [f"    {c.ljust(w)}{d}".rstrip() for c, d in cmds] + [""]
    else:
        L += ["  This edition does not update in place: install a newer image.", ""]

    L += ["INSTALLING SOFTWARE", ""]
    L += ["  There is no apt, dnf or pacman, and /usr is read-only. Instead:", ""]
    if flatpak:
        L += ["  - Desktop apps: Flatpak from Flathub (flatpak install flathub APP).",
              "    An AppImage works too: pengyos-appimage integrate APP.AppImage."]
    if guest:
        L += ["  - A full distribution, compilers, SDKs: the dev guest, an Ubuntu box",
              "    that shares your home directory (pengyos-guest enter dev)."]
    if podman:
        L += ["  - Services and other software: containers (podman, rootless)."]
    pip = "  - Python packages: python3 -m venv, or pip install --user"
    L += [pip + (", or uv." if uv else ".")]
    L += ["  - A program for this machine only: /usr/local/bin.",
          "  - Into the image itself: a recipe in the PengyOS repository and a new image.",
          ""]

    L += ["BUILDING CODE", ""]
    if guest:
        L += ["  The host has no compilers. cc, gcc, make, cargo and the rest print how",
              "  to build in the dev guest instead of \"command not found\":", "",
              "    pengyos-guest apply dev       once: gcc, cmake, ninja, go, rust, uv"]
        if dx:
            L += ["    dx make -j$(nproc)            one command in the guest, here",
                  "    dx --shell                    a shell in the guest"]
        else:
            L += ["    pengyos-guest enter dev       a shell in the guest"]
        L += ["", "  What you build there runs on the host: the guest's glibc is older.", ""]
        if len(declared) > 1 or gpu_guest:
            # Every guest the image declares, read from guests.d, so a new profile is
            # named here with no change to this script. On 2026-11-10 an agent wired
            # libcuda into dev (no GPU) by hand: nothing it read named the cuda guest.
            L += ["  The guests this image declares (pengyos-guest list also shows yours):", ""]
            for name, about, gpu in declared:
                L += [f"    {name:<8} {about}" + (" [GPU]" if gpu else "")]
            how = "dx -g NAME CMD" if dx else "pengyos-guest enter NAME"
            L += ["", f"  pengyos-guest apply NAME once, then {how}."]
            if gpu_guest:
                L += ["  GPU code (CUDA, PyTorch, torch.compile, llama.cpp) goes in a [GPU] guest,",
                      "  which shares this machine's NVIDIA driver; the others have no GPU.",
                      "  NVIDIA's libraries are in /usr/lib (libcuda.so.1), on the host and in",
                      "  the guest, not /usr/lib/x86_64-linux-gnu."]
            L += [""]
        if pyver and uv and dx:
            # Proven on behothinkpad (26.11.1, 2026-11-05): netifaces from its sdist
            # and a local C extension, built in the guest, imported on the host.
            L += ["  A Python package that must compile (pip or uv stops at gcc): build its",
                  f"  wheel in the guest for this Python ({pyver}) and install it here:", "",
                  f"    dx uvx --python {pyver} pip wheel --no-deps -w ~/wheels PKG==VERSION",
                  f"    dx uv build --wheel --python {pyver} --out-dir ~/wheels  # your project",
                  "    uv pip install --find-links ~/wheels PKG", ""]
    else:
        L += ["  This edition has no compilers and no dev guest. "
              + ("Build in a container." if podman else "Build on another machine."), ""]

    L += ["SCHEDULED JOBS", ""]
    L += [
        "  systemd timers, not cron (there is no cron daemon and no at). A job is a",
        "  NAME.service plus a NAME.timer with OnCalendar=, in ~/.config/systemd/user/",
        "  (yourself) or /etc/systemd/system/ (root). `crontab` prints a full recipe",
        "  and a cron-to-OnCalendar table. A one-off job:",
        "  systemd-run --user --on-active=2h CMD.",
        "  User timers and services run while you are logged out only after",
        "  `loginctl enable-linger` (no sudo needed).",
        "",
    ]

    if podman:
        L += ["CONTAINERS AND SERVICES", ""]
        L += ["  A container that should start at boot is a Quadlet file, in one of two lanes:", "",
              "    /etc/containers/systemd/NAME.container      system lane: root, at boot",
              "    ~/.config/containers/systemd/NAME.container user lane: rootless; at boot",
              "                                                only with linger on", "",
              "  then `systemctl [--user] daemon-reload` and `start NAME`. A key the",
              "  generator does not know leaves no unit at all, without an error."]
        if quadlet_readme:
            L += ["  /etc/containers/systemd/README has the details."]
        L += [""]
        if real(target, "pengyos-gpu-memory"):
            L += ["  An AMD GPU in a container (ROCm stays in the image you run):",
                  "    podman run --device /dev/kfd --device /dev/dri --group-add keep-groups \\",
                  "        --ulimit memlock=-1:-1 IMAGE",
                  "  An APU (Strix Halo) maps system RAM: pengyos-gpu-memory set max, reboot.", ""]
        if real(target, "nvidia-ctk") or has(target, "etc/cdi/nvidia.yaml"):
            L += ["  An NVIDIA GPU in a container: podman run --device nvidia.com/gpu=all IMAGE"]
            if gpu_guest:
                L += ["  (to build or develop GPU code, a [GPU] guest does this for you: BUILDING CODE)"]
            L += [""]
        if services:
            L += ["  pengyos-services status shows what this machine serves: every unit,",
                  "  container" + (" and VM" if vm else "") + ", whether it starts after a reboot, its ports, whether",
                  "  the firewall lets the LAN reach them, and each problem with its fix.",
                  "  sudo shows every user's services.", ""]
        if oomd:
            # 26.11.32: -.slice.d/50-pengyos-oomd.conf, sshd and pengy-web@ omitted.
            L += ["  When memory and swap run out, systemd-oomd stops the service or",
                  "  container using the most (oomctl shows what it watches); sshd and",
                  "  Pengy are never picked.", ""]
        elif earlyoom:
            L += ["  When RAM and swap both run low, earlyoom stops one process before the",
                  "  machine freezes: browser tabs and Electron apps first, never the",
                  "  desktop session itself (/etc/default/earlyoom).", ""]
    elif services:
        L += ["SERVICES", "",
              "  pengyos-services status shows every service, whether it starts after a",
              "  reboot, its ports and whether the firewall lets the LAN reach them.", ""]

    if vm:
        L += ["VIRTUAL MACHINES", ""]
        L += ["  pengyos-vm runs QEMU/KVM machines as you, no root; each lives in",
              "  ~/vms/NAME:", ""]
        cmds = [("iso add FILE|URL", "the ISO library (~/vms/isos)"),
                ("create NAME --iso ISO", "an installer (or --image FILE|URL)"),
                ("start NAME --console", "boot, on its serial console"),
                ("snapshot NAME create LABEL", "then list, revert s1, delete s1"),
                ("ssh NAME", "once the guest runs sshd")]
        w = max(len(c) for c, _ in cmds) + 2
        L += [f"    pengyos-vm {c.ljust(w)}{d}" for c, d in cmds]
        L += ["",
              "  Snapshots hold the disk, not what is running: take one before trying",
              "  something, revert if it goes wrong. A VM's screen is a socket only you",
              "  can open (~/vms/NAME/vnc.sock), with no network port; `pengyos-vm vnc",
              "  NAME` prints the ssh -L line for a VNC viewer on another machine."]
        if real(target, "pengy-vmm"):
            L += ["  pengy-vmm shows the VMs in a browser, screens included: `pengy-vmm url`."]
        if real(target, "pengyos-machines"):
            L += ["  The Machines app does all of this in a window, with dev boxes and",
                  "  containers alongside."]
        L += [""]

    if real(target, "gdb") or real(target, "perf"):
        L += ["DEBUGGING", ""]
        L += ["  A crash leaves a core dump with its stack trace in the journal:",
              "  coredumpctl list, then coredumpctl info PID (the trace) or",
              "  coredumpctl debug PID (gdb on it)."]
        have = [t for t in ("gdb", "perf", "eu-stack") if real(target, t)]
        L += [f"  {', '.join(have)} are installed. Your own processes, rootless containers",
              f"  included, need no sudo; another user's or a system service's do",
              "  (ptrace_scope is 1). `gdb -p` stops every thread of a running service:",
              "  for a live one, perf top -p PID or eu-stack -p PID."]
        if real(target, "pengyos-postmortem"):
            L += ["  Why did a session or boot end? pengyos-postmortem."]
        L += [""]

    if real(target, "pengyos-screen"):
        L += ["AGENTS AND THE SCREEN", ""]
        L += ["  pengyos-screen lets a program of yours (an agent) see and drive this",
              "  desktop, after you allow it; it is off until then.", ""]
        cmds = [("allow", "COSMIC asks; pick the screen, Allow"),
                ("shot", "a PNG of the screen (it prints where)"),
                ("shot --crop X Y W H", "a part; --scale 0.5 halves, 2 doubles"),
                ("wait --region X Y W H", "until that part stops changing"),
                ("click X Y", "pixels of that picture, 0 0 top left"),
                ("type TEXT", "text as written"),
                ("key ctrl+s", "keys and combos: Return, alt+F4, super"),
                ("windows", "the open windows, and which has focus"),
                ("version", "this binary's version"),
                ("revoke", "withdraw it")]
        w = max(len(c) for c, _ in cmds) + 2
        L += [f"    pengyos-screen {c.ljust(w)}{d}" for c, d in cmds]
        L += ["",
              "  Over SSH, with nobody at the screen: pengyos-screen allow --output NAME.",
              "  Input is refused while the session is locked."]
        L += [""]

    if real(target, "pengyos-rgb"):
        L += ["RGB LIGHTING", ""]
        L += ["  pengyos-rgb drives the RGB lights of keyboards, mice, GPUs, RAM, motherboards",
              "  and strips (whatever OpenRGB supports): a colour, or a light show described",
              "  in a scene file. The first request starts OpenRGB; nothing runs before.",
              "  The Lighting app is the same with buttons: patterns, brightness, colours.", ""]
        cmds = [("devices", "what lights up: zones, LED counts"),
                ("set COLOR --target T", "one colour (#rrggbb or a name)"),
                ("play FILE", "a scene file (TOML; - is stdin)"),
                ("effects", "the effects and their settings"),
                ("example aurora", "an example scene to start from"),
                ("off / stop", "dark / stop animating"),
                ("resize ZONE COUNT", "LEDs on a fan or strip header"),
                ("... --keep", "also after a restart")]
        w = max(len(c) for c, _ in cmds) + 2
        L += [f"    pengyos-rgb {c.ljust(w)}{d}" for c, d in cmds]
        L += ["",
              "  Scene keys: /usr/share/doc/pengyos-rgb/scenes.md. Flashing is capped at 3 a",
              "  second. Don't run the OpenRGB app at the same time: both drive the devices."]
        L += [""]

    if real(target, "godot"):
        L += ["GAMES AND GODOT ENGINE", ""]
        L += ["  Godot Engine 4.8 (GDScript IDE + runtime, Vulkan/GLES3, Wayland, audio,",
              "  controllers) is built into this Desktop image and powers all eight",
              "  pack-in PengyOS games (/usr/share/pengyos-games/<game>).", ""]
        cmds = [("godot --project-manager", "open the Godot Engine IDE (Games folder)"),
                ("godot --path DIR", "run any Godot project directly"),
                ("godot --headless --path DIR --quit", "syntax/smoke-check a project"),
                ("pengy-games [--list]", "open the Pengy Games hub (or list games)"),
                ("pengy-<game> --remix", "copy to ~/Games/<game> and open in Godot")]
        w = max(len(c) for c, _ in cmds) + 2
        L += [f"    {c.ljust(w)}{d}" for c, d in cmds]
        L += ["",
              "  Because Godot projects are plain text (project.godot, .tscn, .gd), users",
              "  and agents can create or remix 2D/3D games directly in ~/Games/ with no",
              "  compiler or dev guest needed."]
        L += [""]

    L += ["NETWORK AND FIREWALL", ""]
    if real(target, "pengyos-ssh-password"):
        L += ["  The firewall denies inbound connections by default; ssh (22) and mDNS",
              "  are open. SSH takes keys only unless passwords were allowed:",
              "  pengyos-ssh-password shows which, and how to set up a key."]
    else:
        L += ["  The firewall denies inbound connections by default; ssh (22, keys only,",
              "  no passwords) and mDNS are open."]
    if desktop_fw:
        L += ["  This Desktop also opens every port above 1024."]
    L += [f"  Open a port: {S}pengyos-firewall allow PORT [--from CIDR]; see the rules:",
          "  pengyos-firewall status. A container's published port is closed to the",
          "  LAN until you open it."]
    if router_example:
        L += ["  To make this machine a router (NAT, DHCP + DNS with dnsmasq, WireGuard):",
              "  /usr/share/pengyos/examples/router/README.md. Its files go in /etc and",
              "  edit nothing the image owns."]
    if nm:
        L += ["  Networks are NetworkManager's (nmcli, or the panel)."]
    elif wpa:
        L += ["  Wi-Fi is wpa_supplicant + systemd-networkd, not NetworkManager: there",
              "  is no nmcli. Change networks with `sudo wpa_cli -i IFACE`."]
    L += [""]

    tools = shipped_tools(target)
    if tools:
        L += ["COMMANDS ON THIS MACHINE", ""]
        w = max(len(t) for t in tools) + 2
        for t in tools:
            L.append(f"  {t.ljust(w)}{TOOLS.get(t, '')}".rstrip())
        L += [""]

    L += ["DELIBERATELY ABSENT", ""]
    where = {
        "elsewhere": ("in the dev guest or a container" if guest and podman
                      else "in a container" if podman else "on another machine"),
        "container": "in a container" if podman else "on another machine",
        "docker": ": podman is rootless and takes the same commands" if podman else "",
    }
    for names, why in ABSENT:
        missing = [n for n in names if not real(target, n)]
        if missing:
            L += [f"  {', '.join(missing)}", f"      {why.format(**where)}"]
    st = stubs(target)
    if st:
        L += ["", "  These names print what to use instead (and exit 127):"]
        L += wrap_list(st, "    ")
    L += [""]

    L += ["WHAT IS INSTALLED", ""]
    if pkgs:
        L += [f"  {len(pkgs)} packages, one per line with its version: {PACKAGES}"]
    sbom = sorted(p.name for p in (target / "etc/pengyos").glob("*.spdx.json")) if (target / "etc/pengyos").is_dir() else []
    if sbom:
        L += [f"  The full bill of materials (SPDX): /etc/pengyos/{sbom[0]}"]
    L += ["  The build configuration: /etc/pengyos/buildroot.config" if has(target, "etc/pengyos/buildroot.config")
          else "  The edition and version: /etc/os-release"]
    L += ["", "MORE", "",
          "  https://pengyos.catbee.ca  the site and the release notes"]
    if has(target, "etc/skel/skills/pengyos/pengyos_skill.md"):
        L += ["  ~/skills/pengyos/         the longer version Pengy reads (from /etc/skel)"]
    return "\n".join(L) + "\n"


def put(path: Path, text: str) -> None:
    """Write by rename, never in place: a hard-linked tree keeps its other copy."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".pengyos-txt.tmp")
    tmp.write_text(text)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def write_motd(target: Path, line: str) -> None:
    motd = target / "etc/motd"
    old = motd.read_text().splitlines() if motd.is_file() else []
    # Drop the overlay's own header and an earlier pass's nudge; keep the rest.
    lead = []
    while old and old[0].strip() == "":
        lead.append(old.pop(0))
    if old and old[0].startswith("PengyOS "):
        old.pop(0)
    put(motd, "\n".join(lead + [line] + old) + "\n")


def main(argv: list[str]) -> int:
    if len(argv) not in (2, 3):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    target = Path(argv[1])
    build_dir = Path(argv[2]) if len(argv) == 3 and argv[2] else None
    rel = os_release(target)
    pkgs = packages(build_dir)

    put(target / README.lstrip("/"), render(target, pkgs))
    if pkgs:
        w = max(len(n) for n, _ in pkgs) + 2
        put(target / PACKAGES.lstrip("/"), "".join(f"{n.ljust(w)}{v}\n" for n, v in pkgs))
    nudge = f"PengyOS {rel.get('VARIANT', '')} {rel.get('IMAGE_VERSION', '')} -- how this system works: {README}"
    write_motd(target, nudge)
    print(f"post-build: {README} ({len(pkgs)} packages listed) and the motd nudge")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
