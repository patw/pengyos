#!/usr/bin/env python3
"""Load every shipped config in the program that reads it (scripts/shipped-configs.toml).

    shipped-configs.py coverage                 every overlay file has a rule; exit 1 if not
    shipped-configs.py check [--output DIR] [GLOB...]
                                                run each config's checker; exit 1 on a failure
    shipped-configs.py list                     each file with its checker or reason

A checker runs the edition's own binary from its Buildroot target tree
(DIR/<target>/target; default $PENGYOS_OUTPUT, else release.sh's
$PENGYOS_BUILD_ROOT or ~/build/pengyos, else /data/build/pengyos). It runs inside a user,
mount and network namespace on a tmpfs overlay of that tree, with the repo's copy
of the file at its path in the image, so the build output is never written.

Most checkers fail on any message that names the file: the programs report
"Unknown key", "Bad configuration option" and the like with the path and line.
"""

from __future__ import annotations

import fnmatch
import glob as globmod
import json
import os
import re
import shlex
import subprocess
import sys
import tomllib
from dataclasses import dataclass, field
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
RULES = HERE / "shipped-configs.toml"
BOARDS = REPO / "buildroot-external" / "board"
OVERLAY_BOARDS = ("core", "server", "desktop")
# The target tree whose binaries check a board's files. Since the 2026-11-30
# merge the NVIDIA supersets are the only Server and Desktop builds (the plain
# targets are retired; their ids are feed aliases). Core's files are read by the
# same programs on Server.
BOARD_TARGET = {"core": "pengyos-server-nvidia", "server": "pengyos-server-nvidia",
                "desktop": "pengyos-desktop-nvidia"}


def _default_output() -> Path:
    """$PENGYOS_OUTPUT, else where scripts/release.sh builds, else the box's /data/build."""
    if os.environ.get("PENGYOS_OUTPUT"):
        return Path(os.environ["PENGYOS_OUTPUT"])
    root = os.environ.get("PENGYOS_BUILD_ROOT") or os.path.expanduser("~/build/pengyos")
    for cand in (Path(root) / "output", Path("/data/build/pengyos/output")):
        if cand.is_dir():
            return cand
    return Path(root) / "output"


DEFAULT_OUTPUT = _default_output()
EXAMPLES = "usr/share/pengyos/examples/router/"


# --- the rule file -----------------------------------------------------------

@dataclass(frozen=True)
class Rule:
    glob: str
    check: str = ""
    reason: str = ""
    note: str = ""
    allow: tuple[str, ...] = ()        # regexes: messages this file is expected to cause


@dataclass(frozen=True)
class Config:
    board: str
    path: str          # path in the image, no leading slash
    src: Path          # the repo file

    @property
    def key(self) -> str:
        return f"{self.board}:{self.path}"


def load(path: Path = RULES) -> tuple[list[Rule], list[Config]]:
    data = tomllib.loads(path.read_text(encoding="utf-8"))
    rules = []
    for r in data.get("rule", []):
        unknown = set(r) - {"glob", "check", "reason", "note", "allow"}
        if unknown:
            raise ValueError(f"rule {r.get('glob')}: unknown keys {sorted(unknown)}")
        rule = Rule(**{**r, "allow": tuple(r.get("allow", ()))})
        if bool(rule.check) == bool(rule.reason):
            raise ValueError(f"rule {rule.glob}: give exactly one of check or reason")
        if rule.check and rule.check not in CHECKERS:
            raise ValueError(f"rule {rule.glob}: no checker {rule.check!r}")
        rules.append(rule)
    extras = []
    for e in data.get("extra", []):
        if set(e) != {"src", "dest", "board"}:
            raise ValueError(f"extra {e}: needs exactly src, dest, board")
        extras.append(Config(e["board"], e["dest"], REPO / e["src"]))
    return rules, extras


def shipped(extras: list[Config]) -> list[Config]:
    """Every regular file the overlays ship (symlinks are wiring, not configs), plus extras."""
    out = []
    for board in OVERLAY_BOARDS:
        root = BOARDS / board / "rootfs-overlay"
        for p in sorted(root.rglob("*")):
            if p.is_symlink() or not p.is_file() or "__pycache__" in p.parts:
                continue
            out.append(Config(board, str(p.relative_to(root)), p))
    return out + extras


def match(rules: list[Rule], cfg: Config) -> Rule | None:
    for r in rules:
        if fnmatch.fnmatchcase(cfg.key, r.glob):
            return r
    return None


def coverage(rules: list[Rule], configs: list[Config]) -> list[str]:
    return [c.key for c in configs if match(rules, c) is None]


# --- running a target binary -------------------------------------------------

_SETUP = r'''
set -e
T=$1; shift; n=$1; shift
S=$(mktemp -d "${TMPDIR:-/tmp}/shipped-configs.XXXXXX")
mount -t tmpfs t "$S"; mkdir "$S/u" "$S/w" "$S/r"
mount -t overlay overlay -o "lowerdir=$T,upperdir=$S/u,workdir=$S/w" "$S/r"
mount --rbind /dev "$S/r/dev"; mount --rbind /proc "$S/r/proc"
mount -t tmpfs t "$S/r/tmp"; mount -t tmpfs t "$S/r/run"
i=0
while [ "$i" -lt "$n" ]; do
  src=$1; dest=$2; shift 2; i=$((i + 1))
  mkdir -p "$S/r$(dirname "$dest")"; rm -f "$S/r$dest"; cp "$src" "$S/r$dest"
done
set +e
exec chroot "$S/r" /bin/sh -c "$1"
'''


@dataclass
class Run:
    rc: int
    out: str


def run_in(target: Path, files: dict[Path, str], script: str, timeout: int = 60) -> Run:
    """Run sh `script` chrooted in an overlay of `target` with `files` (src -> /dest) in place."""
    argv = ["unshare", "-rmn", "--propagation", "private", "sh", "-c", _SETUP, "sh",
            str(target), str(len(files))]
    for src, dest in files.items():
        argv += [str(src), dest]
    argv.append(script)
    try:
        r = subprocess.run(argv, capture_output=True, text=True, timeout=timeout,
                           env={**os.environ, "LC_ALL": "C"})
    except subprocess.TimeoutExpired:
        return Run(124, f"timed out after {timeout}s")
    return Run(r.returncode, (r.stdout + r.stderr).strip())


def has(target: Path, path: str) -> bool:
    return os.path.lexists(target / path.lstrip("/"))


# --- checkers ----------------------------------------------------------------

@dataclass
class Result:
    ok: bool
    detail: str = ""
    skipped: bool = False


def _naming(out: str, *names: str) -> list[str]:
    return [ln for ln in out.splitlines() if any(n and n in ln for n in names)]


def _need(target: Path, *bins: str) -> Result | None:
    missing = [b for b in bins if not has(target, b)]
    if missing:
        return Result(True, f"skipped: {', '.join(missing)} not in {target} (not built yet)", True)
    return None


def _exit0(target: Path, cfg: Config, dest: str, binary: str, script: str,
           ok_rcs: tuple[int, ...] = (0,), quiet: bool = False) -> Result:
    if (s := _need(target, binary)):
        return s
    r = run_in(target, {cfg.src: dest}, script)
    bad = r.rc not in ok_rcs or (quiet and r.out)
    return Result(not bad, r.out or f"exit {r.rc}")


def c_tmux(t, cfg, dest):
    q = shlex.quote(dest)
    return _exit0(t, cfg, dest, "usr/bin/tmux",
                  f"TMUX_TMPDIR=/tmp tmux -L check -f /dev/null start-server \\; source-file {q}",
                  quiet=True)


def c_starship(t, cfg, dest):
    if (s := _need(t, "usr/bin/starship")):
        return s
    r = run_in(t, {cfg.src: dest}, f"cd /tmp && HOME=/tmp STARSHIP_LOG=warn "
               f"STARSHIP_CONFIG={shlex.quote(dest)} starship prompt >/dev/null")
    bad = [ln for ln in r.out.splitlines() if "WARN" in ln or "ERROR" in ln]
    return Result(r.rc == 0 and not bad, "\n".join(bad) or r.out)


def c_sshd(t, cfg, dest):
    return _exit0(t, cfg, dest, "usr/bin/sshd",
                  # Buildroot adds its static users (sshd) when it makes the
                  # filesystem image, after the target tree is final.
                  "echo 'sshd:x:0:0::/var/empty:/bin/false' >> /etc/passwd; mkdir -p /var/empty; "
                  "ssh-keygen -q -t ed25519 -N '' -f /tmp/hostkey >/dev/null && "
                  f"sshd -t -f {shlex.quote(dest)} -h /tmp/hostkey", quiet=True)


def c_visudo(t, cfg, dest):
    return _exit0(t, cfg, dest, "usr/bin/visudo", f"visudo -cf {shlex.quote(dest)}")


def c_smartd(t, cfg, dest):
    # 17: the config parsed and there is nothing to monitor (no disks in a chroot).
    return _exit0(t, cfg, dest, "usr/bin/smartd",
                  f"smartd -q showtests -c {shlex.quote(dest)}", ok_rcs=(0, 17))


def c_networkmanager(t, cfg, dest):
    return _exit0(t, cfg, dest, "usr/bin/NetworkManager", "NetworkManager --print-config >/dev/null")


def c_dnsmasq(t, cfg, dest):
    return _exit0(t, cfg, dest, "usr/bin/dnsmasq", f"dnsmasq --test -C {shlex.quote(dest)}")


def c_podman(t, cfg, dest):
    return _exit0(t, cfg, dest, "usr/bin/podman",
                  f"HOME=/tmp CONTAINERS_CONF={shlex.quote(dest)} podman --help >/dev/null")


def c_quadlet(t, cfg, dest):
    if (s := _need(t, "usr/libexec/podman/quadlet")):
        return s
    user = "/users/" in dest
    unit = "/etc/containers/systemd/" + ("users/" if user else "") + "shipped-configs-check.container"
    probe = Path(os.environ.get("TMPDIR", "/tmp")) / "shipped-configs-check.container"
    probe.write_text("[Container]\nImage=docker.io/library/alpine\n")
    r = run_in(t, {cfg.src: dest, probe: unit},
               "HOME=/tmp /usr/libexec/podman/quadlet -dryrun" + (" -user" if user else "") + " >/dev/null")
    probe.unlink(missing_ok=True)
    bad = [ln for ln in r.out.splitlines() if "unsupported" in ln or "error" in ln.lower()]
    return Result(r.rc == 0 and not bad, "\n".join(bad) or r.out)


def _shell(t, cfg, dest, shell):
    return _exit0(t, cfg, dest, f"usr/bin/{shell}", f"{shell} -n {shlex.quote(dest)}", quiet=True)


def c_zsh(t, cfg, dest):
    return _shell(t, cfg, dest, "zsh")


def c_bash(t, cfg, dest):
    return _shell(t, cfg, dest, "bash")


def c_sh(t, cfg, dest):
    return _shell(t, cfg, dest, "sh")


_DAEMONS = {
    "logind.conf.d": "usr/lib/systemd/systemd-logind",
    "resolved.conf.d": "usr/lib/systemd/systemd-resolved",
    "coredump.conf.d": "usr/lib/systemd/systemd-coredump",
    ".network": "usr/lib/systemd/systemd-networkd",
    ".netdev": "usr/lib/systemd/systemd-networkd",
    ".link": "usr/lib/systemd/systemd-udevd",
}
# Daemons drop to their own user; mapping it to the namespace's only uid makes
# that a no-op, and they parse their config before anything else can fail.
_DAEMON_PREP = ("for u in systemd-resolve systemd-network systemd-timesync; do "
                "echo \"$u:x:0:0::/:/bin/false\" >> /etc/passwd; done; "
                "mkdir -p /run/systemd/resolve /run/systemd/netif; ")


def c_systemd_daemon(t, cfg, dest):
    daemon = next((d for k, d in _DAEMONS.items() if k in dest), None)
    if daemon is None:
        return Result(False, f"no daemon known for {dest}")
    if (s := _need(t, daemon)):
        return s
    arg = " --backtrace" if "coredump" in daemon else ""
    r = run_in(t, {cfg.src: dest}, _DAEMON_PREP + "SYSTEMD_LOG_TARGET=console timeout 3 "
               f"/{daemon}{arg} </dev/null")
    bad = _naming(r.out, dest)
    return Result(not bad, "\n".join(bad) or "no message names the file")


def c_pid1_keys(t, cfg, dest):
    blobs = [p for p in (t / "usr/lib/systemd").glob("libsystemd-core-*.so")]
    blobs.append(t / "usr/lib/systemd/systemd")
    if not all(b.exists() for b in blobs):
        return Result(True, "skipped: systemd not in the target", True)
    data = b"".join(b.read_bytes() for b in blobs)
    bad = []
    for ln in cfg.src.read_text().splitlines():
        ln = ln.strip()
        if not ln or ln[0] in "#;":
            continue
        name = ln.strip("[]") if ln.startswith("[") else ln.split("=", 1)[0].strip()
        if name.encode() + b"\0" not in data:
            bad.append(f"{dest}: {name!r} is not a name the shipped systemd knows")
    return Result(not bad, "\n".join(bad))


def c_preset(t, cfg, dest):
    if (s := _need(t, "usr/bin/systemctl")):
        return s
    r = run_in(t, {cfg.src: dest}, "systemctl --root=/ preset-all >/dev/null")
    bad = _naming(r.out, dest)
    return Result(not bad, "\n".join(bad))


def c_tmpfiles(t, cfg, dest):
    if (s := _need(t, "usr/bin/systemd-tmpfiles")):
        return s
    r = run_in(t, {cfg.src: dest}, "systemd-sysusers >/dev/null 2>&1; "
               f"systemd-tmpfiles --dry-run --create {shlex.quote(dest)} >/dev/null")
    bad = _naming(r.out, dest)
    return Result(not bad, "\n".join(bad))


def c_udev_rules(t, cfg, dest):
    if (s := _need(t, "usr/bin/udevadm")):
        return s
    # Group and user names resolve at boot (sysusers; the installer's owner-groups).
    r = run_in(t, {cfg.src: dest},
               "udevadm verify --no-style --resolve-names=never " + shlex.quote(dest))
    return Result(r.rc == 0, r.out)


def c_sysctl(t, cfg, dest):
    bad = []
    for ln in cfg.src.read_text().splitlines():
        ln = ln.strip()
        if not ln or ln[0] in "#;" or "=" not in ln:
            continue
        key = ln.split("=", 1)[0].strip().lstrip("-")
        path = "/proc/sys/" + key.replace(".", "/")
        if not globmod.glob(path):
            bad.append(f"{dest}: {key} is not a sysctl of the running kernel")
    return Result(not bad, "\n".join(bad))


def _kver(t: Path) -> str | None:
    vers = sorted(p.name for p in (t / "lib/modules").glob("*") if p.is_dir())
    return vers[-1] if vers else None


def _modinfo(t: Path, modules: list[str], params: bool) -> Run:
    k = _kver(t)
    script = "; ".join(f"echo '== {m}'; modinfo -k {k} {'-p ' if params else '-F name '}{m}"
                       for m in modules)
    return run_in(t, {}, script)


def c_modprobe(t, cfg, dest):
    if (s := _need(t, "usr/bin/modinfo")) or _kver(t) is None:
        return s or Result(True, "skipped: no kernel modules in the target", True)
    wanted: dict[str, list[str]] = {}
    for ln in cfg.src.read_text().splitlines():
        f = shlex.split(ln, comments=True)
        if len(f) >= 3 and f[0] == "options":
            wanted.setdefault(f[1], []).extend(p.split("=", 1)[0] for p in f[2:])
    if not wanted:
        return Result(True, "no options lines")
    r = _modinfo(t, list(wanted), params=True)
    known: dict[str, set[str]] = {}
    cur = None
    for ln in r.out.splitlines():
        if ln.startswith("== "):
            cur = ln[3:]
            known[cur] = set()
        elif cur and ":" in ln:
            known[cur].add(ln.split(":", 1)[0].strip())
    bad = [f"{dest}: {m} has no parameter {p!r} in kernel {_kver(t)}"
           for m, ps in wanted.items() for p in ps if p not in known.get(m, set())]
    return Result(not bad, "\n".join(bad))


def c_modules_load(t, cfg, dest):
    if (s := _need(t, "usr/bin/modinfo")) or _kver(t) is None:
        return s or Result(True, "skipped: no kernel modules in the target", True)
    mods = [ln.strip() for ln in cfg.src.read_text().splitlines()
            if ln.strip() and ln.strip()[0] not in "#;"]
    r = _modinfo(t, mods, params=False)
    bad = [ln for ln in r.out.splitlines() if "not found" in ln]
    return Result(not bad, "\n".join(bad))


_PAM_TYPES = {"auth", "account", "password", "session"}


def c_pam(t, cfg, dest):
    bad = []
    for n, ln in enumerate(cfg.src.read_text().splitlines(), 1):
        f = ln.split("#", 1)[0].split()
        if not f:
            continue
        typ = f[0]
        if typ.startswith("@include"):
            inc = f[1] if len(f) > 1 else ""
            if not (has(t, f"etc/pam.d/{inc}") or (cfg.src.parent / inc).exists()):
                bad.append(f"{dest}:{n}: @include {inc}: no such file")
            continue
        optional = typ.startswith("-")
        if typ.lstrip("-") not in _PAM_TYPES:
            bad.append(f"{dest}:{n}: unknown type {typ!r}")
            continue
        if len(f) < 3:
            bad.append(f"{dest}:{n}: needs a control and a module")
            continue
        if f[1].startswith("["):        # [value=action ...] control: find its end
            i = 1
            while i < len(f) and not f[i].endswith("]"):
                i += 1
            mod = f[i + 1] if i + 1 < len(f) else ""
        else:
            mod = f[2]
        if f[1] in ("include", "substack"):
            if not (has(t, f"etc/pam.d/{mod}") or (cfg.src.parent / mod).exists()):
                bad.append(f"{dest}:{n}: {f[1]} {mod}: no such file")
            continue
        if not optional and not any(has(t, f"{d}/{mod}") for d in
                                    ("usr/lib/security", "lib/security", "usr/lib64/security")):
            bad.append(f"{dest}:{n}: module {mod} is not in the image")
    return Result(not bad, "\n".join(bad))


def c_limits(t, cfg, dest):
    so = next((p for d in ("usr/lib/security", "lib/security")
               if (p := t / d / "pam_limits.so").exists()), None)
    if so is None:
        return Result(True, "skipped: pam_limits.so not in the target", True)
    data = so.read_bytes()
    bad = []
    for ln in cfg.src.read_text().splitlines():
        f = ln.split("#", 1)[0].split()
        if not f:
            continue
        if len(f) != 4 or f[1] not in ("soft", "hard", "-"):
            bad.append(f"{dest}: {ln.strip()!r} is not <domain> <soft|hard|-> <item> <value>")
        elif f[2].encode() + b"\0" not in data:
            bad.append(f"{dest}: pam_limits knows no item {f[2]!r}")
    return Result(not bad, "\n".join(bad))


def c_earlyoom(t, cfg, dest):
    if (s := _need(t, "usr/bin/earlyoom")):
        return s
    # As systemd reads it: EnvironmentFile quoting, then $EARLYOOM_ARGS split on whitespace.
    args = ""
    for ln in cfg.src.read_text().splitlines():
        if ln.startswith("EARLYOOM_ARGS="):
            args = " ".join(shlex.split(ln.split("=", 1)[1]))
    argv = " ".join(shlex.quote(a) for a in args.split())
    r = run_in(t, {}, f"timeout 2 earlyoom {argv}")
    # 124: still running after reading its arguments, which is success.
    return Result(r.rc == 124, r.out[-600:])


def c_gtk_settings(t, cfg, dest):
    lib = next(iter(sorted((t / "usr/lib").glob("libgtk-3.so*"))), None)
    if lib is None:
        return Result(True, "skipped: libgtk-3 not in the target", True)
    data = Path(os.path.realpath(lib)).read_bytes()
    bad = []
    for ln in cfg.src.read_text().splitlines():
        ln = ln.strip()
        if not ln or ln[0] in "#;[":
            continue
        key = ln.split("=", 1)[0].strip()
        if key.encode() + b"\0" not in data:
            bad.append(f"{dest}: GTK 3 has no setting {key!r}")
    return Result(not bad, "\n".join(bad))


def _kv(src: Path) -> dict[str, str]:
    out = {}
    for ln in src.read_text().splitlines():
        if "=" in ln and not ln.lstrip().startswith("#"):
            k, v = ln.split("=", 1)
            out[k.strip()] = v.strip().strip('"')
    return out


def c_locale(t, cfg, dest):
    if (s := _need(t, "usr/bin/locale")):
        return s
    env = " ".join(f"{k}={shlex.quote(v)}" for k, v in _kv(cfg.src).items())
    r = run_in(t, {}, f"env {env} locale >/dev/null")
    return Result(r.rc == 0 and not r.out, r.out)


def c_vconsole(t, cfg, dest):
    kv = _kv(cfg.src)
    bad = []
    if (font := kv.get("FONT")) and not list((t / "usr/share/consolefonts").glob(f"{font}.*")):
        bad.append(f"{dest}: no console font {font!r} in the image")
    if (km := kv.get("KEYMAP")) and not list((t / "usr/share/keymaps").rglob(f"{km}.map*")):
        bad.append(f"{dest}: no keymap {km!r} in the image")
    return Result(not bad, "\n".join(bad))


def c_ldconfig(t, cfg, dest):
    return _exit0(t, cfg, dest, "usr/bin/ldconfig",
                  f"ldconfig -X -C /tmp/ld.so.cache -f {shlex.quote(dest)}", quiet=True)


def _post_build_installs(prog: str) -> bool:
    """A board post-build.sh installs it (the host-built apps: Camera, the installer GUI...)."""
    pat = re.compile(r"/usr/(bin|libexec)/" + re.escape(prog) + r'(["\s]|$)', re.M)
    for p in BOARDS.glob("*/post-build.sh"):
        text = p.read_text(errors="replace")
        if pat.search(text):
            return True
        if prog.startswith("pengy-"):
            slug = prog.removeprefix("pengy-")
            m = re.search(r"for\s+game\s+in\s+([^;]+);", text)
            if m and slug in m.group(1).split():
                return True
    return False


def c_exec_resolves(t, cfg, dest):
    bad = []
    for ln in cfg.src.read_text().splitlines():
        if not re.match(r"^(Exec|TryExec)=", ln):
            continue
        words = shlex.split(ln.split("=", 1)[1])
        while words and (words[0] == "env" or re.match(r"^\w+=", words[0])):
            words.pop(0)
        if not words:
            continue
        prog = words[0]
        if prog.startswith("/"):
            found = has(t, prog) or any((BOARDS / b / "rootfs-overlay" / prog.lstrip("/")).exists()
                                        for b in OVERLAY_BOARDS)
        else:
            found = any(has(t, f"{d}/{prog}") or (BOARDS / b / "rootfs-overlay" / d / prog).exists()
                        for d in ("usr/bin", "usr/libexec") for b in OVERLAY_BOARDS)
        if not found and not _post_build_installs(Path(prog).name):
            bad.append(f"{dest}: {ln.split('=', 1)[0]} names {prog}, which is not in the image")
    return Result(not bad, "\n".join(bad))


def c_portal(t, cfg, dest):
    kv = _kv(cfg.src)
    name, bad = kv.get("DBusName", ""), []
    if not kv.get("Interfaces"):
        bad.append(f"{dest}: no Interfaces=")
    svc = f"usr/share/dbus-1/services/{name}.service"
    if not name or not (has(t, svc) or any((BOARDS / b / "rootfs-overlay" / svc).exists()
                                           for b in OVERLAY_BOARDS)):
        bad.append(f"{dest}: DBusName {name!r} has no D-Bus service file")
    return Result(not bad, "\n".join(bad))


_UNIT_BAD = re.compile(r"Unknown (key|section|lvalue)|Failed to parse|Invalid|Missing '='|"
                       r"not a valid|bad-setting|Unknown setting|Ignoring unknown", re.I)


def c_systemd_unit(t, cfg, dest):
    if (s := _need(t, "usr/bin/systemd-analyze")):
        return s
    user = "/systemd/user/" in dest
    parent = Path(dest).parent
    if parent.name.endswith(".d"):            # a drop-in: verify the unit it extends
        unit = parent.name[:-2]
        if unit.endswith("@.service") or unit.endswith("@.socket"):
            unit = unit.replace("@.", "@check.")
        if unit.startswith("-.") or "." not in unit:
            return _verify_toplevel_dropin(t, cfg, dest, unit)
    else:
        unit = Path(dest).name.replace("@.", "@check.")
    scope = "--user " if user else ""
    r = run_in(t, {cfg.src: dest}, "systemd-sysusers >/dev/null 2>&1; "
               f"XDG_RUNTIME_DIR=/run SYSTEMD_LOG_LEVEL=warning systemd-analyze verify "
               f"{scope}--man=no --generators=no {shlex.quote(unit)}")
    bad = [ln for ln in r.out.splitlines() if _UNIT_BAD.search(ln) and
           (dest in ln or Path(dest).name in ln or unit in ln)]
    return Result(not bad, "\n".join(bad) or "verified")


def _verify_toplevel_dropin(t, cfg, dest, unit):
    # -.slice.d and friends apply to every unit of the type: verify one of them.
    r = run_in(t, {cfg.src: dest}, "SYSTEMD_LOG_LEVEL=warning systemd-analyze verify "
               "--man=no --generators=no -.slice")
    bad = [ln for ln in r.out.splitlines() if _UNIT_BAD.search(ln) and dest in ln]
    return Result(not bad, "\n".join(bad) or "verified")


CHECKERS = {
    "tmux": c_tmux, "starship": c_starship, "sshd": c_sshd, "visudo": c_visudo,
    "smartd": c_smartd, "networkmanager": c_networkmanager, "dnsmasq": c_dnsmasq,
    "podman": c_podman, "quadlet": c_quadlet, "zsh": c_zsh, "bash": c_bash, "sh": c_sh,
    "systemd-daemon": c_systemd_daemon, "pid1-keys": c_pid1_keys, "preset": c_preset,
    "tmpfiles": c_tmpfiles, "udev-rules": c_udev_rules, "sysctl": c_sysctl,
    "modprobe": c_modprobe, "modules-load": c_modules_load, "pam": c_pam,
    "limits": c_limits, "earlyoom": c_earlyoom, "gtk-settings": c_gtk_settings,
    "locale": c_locale, "vconsole": c_vconsole, "ldconfig": c_ldconfig,
    "exec-resolves": c_exec_resolves, "portal": c_portal, "systemd-unit": c_systemd_unit,
}


# --- the commands ------------------------------------------------------------

def check_one(rule: Rule, cfg: Config, output: Path) -> Result:
    target = output / BOARD_TARGET[cfg.board] / "target"
    if not (target / "usr/bin").is_dir():
        return Result(True, f"skipped: no build output at {target}", True)
    dest = "/" + cfg.path
    if cfg.path.startswith(EXAMPLES):        # an example is checked where it would be installed
        dest = "/" + cfg.path[len(EXAMPLES):]
    try:
        res = CHECKERS[rule.check](target, cfg, dest)
    except Exception as exc:                 # a checker bug must not pass silently
        return Result(False, f"checker {rule.check} raised {type(exc).__name__}: {exc}")
    if not res.ok and rule.allow:
        left = [ln for ln in res.detail.splitlines()
                if ln.strip() and not any(re.search(a, ln) for a in rule.allow)]
        if not left:
            return Result(True, "only allowed messages:\n" + res.detail)
    return res


def target_version(output: Path, board: str) -> str:
    osr = output / BOARD_TARGET[board] / "target/usr/lib/os-release"
    for ln in osr.read_text().splitlines() if osr.exists() else []:
        if ln.startswith("VERSION="):
            return ln.split("=", 1)[1].strip('"')
    return "not built"


def run_checks(output: Path = DEFAULT_OUTPUT, only: list[str] | None = None):
    rules, extras = load()
    for cfg in shipped(extras):
        if only and not any(fnmatch.fnmatchcase(cfg.key, g) for g in only):
            continue
        rule = match(rules, cfg)
        if rule is None or not rule.check:
            continue
        yield cfg, rule, check_one(rule, cfg, output)


def main(argv: list[str]) -> int:
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if argv else 2
    cmd, rest = argv[0], argv[1:]
    rules, extras = load()
    if cmd == "coverage":
        missing = coverage(rules, shipped(extras))
        for m in missing:
            print(f"no rule: {m} (add a check or a reason to scripts/shipped-configs.toml)")
        return 1 if missing else 0
    if cmd == "list":
        for cfg in shipped(extras):
            r = match(rules, cfg)
            print(f"{cfg.key:<90} {('check ' + r.check) if r and r.check else ('reason' if r else 'NO RULE')}")
        return 0
    if cmd == "check":
        output, only, as_json = DEFAULT_OUTPUT, [], False
        it = iter(rest)
        for a in it:
            if a == "--output":
                output = Path(next(it))
            elif a == "--json":
                as_json = True
            else:
                only.append(a)
        results, bad = [], 0
        if not as_json:
            for b in ("server", "desktop"):
                print(f"{BOARD_TARGET[b]}: {output / BOARD_TARGET[b] / 'target'} "
                      f"({target_version(output, b)})")
        for cfg, rule, res in run_checks(output, only or None):
            bad += not res.ok
            results.append({"config": cfg.key, "check": rule.check, "ok": res.ok,
                            "skipped": res.skipped, "detail": res.detail})
            if not as_json:
                tag = "skip" if res.skipped else ("ok" if res.ok else "FAIL")
                print(f"[{tag:4}] {cfg.key:<80} {rule.check}")
                if not res.ok:
                    for ln in res.detail.splitlines()[:6]:
                        print(f"         {ln}")
        if as_json:
            print(json.dumps(results))
        else:
            print(f"{len(results) - bad}/{len(results)} shipped configs load")
        return 1 if bad else 0
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
