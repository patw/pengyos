"""Pytest bootstrap for the pengyos-server-toolset suite.

Adds the tool root to ``sys.path`` so a bare ``python3 -m pytest -q`` works
without ``pip install -e .`` (the verifier runs exactly that, cwd =
``tools/pengyos-server-toolset``). Future items add shared helpers here (the
tool table / fragment emitter / shell-syntax checker); they live under
``tests/`` so they can be imported by both the scaffold and the validator test
modules.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))


def sh_n(path: str | Path) -> bool:
    """Return True when ``sh -n <path>`` reports no syntax error.

    The shell-syntax gate. ``sh`` (dash on this
    box) is the POSIX-sh interpreter; ``-n`` makes it parse-only (no
    execution), so the check needs no runtime, no network, no root. External
    interpreter: mocked in the teeth test so the suite never depends on a real
    ``sh`` being present.
    """
    proc = subprocess.run(
        ["sh", "-n", str(path)],
        capture_output=True,
        text=True,
    )
    return proc.returncode == 0


# --- tmux.conf: loaded by the real tmux -----------------------------------
#
# A hand-written parser used to stand in for tmux here. It passed a file with
# six lines tmux rejects (invented options and flags), and because tmux drops a
# config with any error, none of /etc/tmux.conf ever applied (26.12.7). Only
# tmux knows what tmux accepts, so the tests run the real binary (installed in
# the build box by scripts/provision-build-host.sh).


def tmux_binary() -> str:
    """The tmux to test with: $PENGYOS_TMUX, else `tmux` on PATH. Fails loudly."""
    import os
    import shutil

    tmux = os.environ.get("PENGYOS_TMUX") or shutil.which("tmux")
    if not tmux:
        raise RuntimeError(
            "tmux is not installed: the tmux.conf tests need the real binary "
            "(scripts/provision-build-host.sh installs it in the build box)"
        )
    return tmux


def tmux_run(tmpdir: Path, *args: str) -> subprocess.CompletedProcess:
    """Run tmux against a private server socket under ``tmpdir``."""
    import os

    env = {k: v for k, v in os.environ.items() if k != "TMUX"}
    env["TMUX_TMPDIR"] = str(tmpdir)
    env["SHELL"] = "/bin/sh"
    return subprocess.run(
        [tmux_binary(), "-L", "pengyos-test", *args],
        capture_output=True,
        text=True,
        env=env,
        timeout=30,
    )


def tmux_source_errors(conf: Path, tmpdir: Path) -> str:
    """tmux's own errors for ``conf`` ('' when it loads clean)."""
    r = tmux_run(tmpdir, "-f", "/dev/null", "start-server", ";", "source-file", str(conf))
    tmux_run(tmpdir, "kill-server")
    out = (r.stdout + r.stderr).strip()
    if r.returncode != 0 and not out:
        out = f"tmux exited {r.returncode}"
    return out


# --- no-telemetry scan ----------------------------
#
# The comfort configs (tmux.conf, the shell snippets) must never phone home: a
# fresh offline login must work, and the configs must not carry an
# analytics/telemetry endpoint or SDK. This scanner asserts that. It is a
# stand-in for a real "does this config reach out?" check — there is no network
# at test time, so we scan the *text* of the configs for the tell-tale tokens.
#
# The scan is deliberately conservative so it cannot produce false positives on
# the authored configs:
#   * it strips comments first (see :func:`strip_config_comments`) so a comment
#     that merely *mentions* "telemetry" does not trip the detector (that is also
#     a config key — starship's `telemetry` opt-out, set to `false`; starship.toml
#     was dropped at item 7, but the bare word is still an opt-out key, not a
#     phone-home signal);
#   * it only flags a *phone-home* token, not the bare word "telemetry" — the
#     desired `telemetry = false` state is asserted positively in
#     ``test_no_telemetry.py`` (``telemetry = false`` present, ``telemetry =
#     true`` absent), not by the bare word.

# A line is a full-line comment when its first non-space char is ``#``. This is
# true for every file type here (shell, tmux, TOML).
_FULLLINE_COMMENT_RE = re.compile(r"^\s*#")
# An inline shell comment: ``#`` preceded by whitespace (or at line start). We
# split on the first such ``#`` to drop the trailing comment. tmux.conf / TOML
# keep their inline content (tmux ``#[fg=...]`` colour codes are never at line
# start, so this never eats a colour code).
_INLINE_COMMENT_RE = re.compile(r"\s+#")


def strip_config_comments(text: str, is_shell: bool) -> str:
    """Return ``text`` with comments removed, so the scan checks *code*.

    Full-line comments (first non-space char is ``#``) are dropped for every
    file type. Shell snippets additionally drop inline ``#`` comments; tmux.conf
    and TOML keep their inline content (tmux ``#[fg=...]`` colour codes live
    inside quoted values, never at line start, so they survive).
    """
    out: list[str] = []
    for line in text.splitlines():
        if not line.strip() or _FULLLINE_COMMENT_RE.match(line):
            continue  # blank or full-line comment
        if is_shell:
            line = _INLINE_COMMENT_RE.split(line, maxsplit=1)[0]
        out.append(line)
    return "\n".join(out)


# Tokens that mean a config reaches out (analytics / telemetry / phone-home).
# A config whose *code* (comments stripped) contains any of these is phoning
# home. Kept conservative: no bare word "telemetry" (that is a config key such
# as starship's opt-out, set to `false`) — the scanner flags phone-home URLs,
# analytics SDKs and
# explicit telemetry *enablement* instead.
NO_TELEMETRY_TOKENS: tuple[str, ...] = (
    # network egress — anything that would reach out at runtime
    "http://",
    "https://",
    "//github.com",
    # analytics / telemetry SDKs and endpoints
    "analytics",
    "telemeter",
    "phone-home",
    "phonehome",
    "sentry",
    "segment.io",
    "mixpanel",
    "amplitude",
    "posthog",
    "matomo",
    "google-analytics",
    "googletagmanager",
    "gtm.js",
    "analytics.js",
    "doubleclick",
)

# Starship's opt-out key. The desired state is `telemetry = false`; only
# `telemetry = true` (enablement) is a problem. Checked *positively*, so this matches a `= true` enablement but never a `= false` opt-out.
_TELEMETRY_ENABLE_RE = re.compile(r"telemetry\s*=\s*true\b", re.IGNORECASE)


def scan_config_for_telemetry(text: str, is_shell: bool) -> list[str]:
    """Return the telemetry/phone-home problems in ``text`` (empty == clean).

    The no-telemetry assertion. Strips comments, then
    flags every line that contains a phone-home token (see
    :data:`NO_TELEMETRY_TOKENS`) or an explicit telemetry *enablement*
    (``telemetry = true``). Returns a list of ``"line<N>: <text>"`` problem
    strings (empty == the config does not phone home). This is the inverse-friendly
    shape of :func:`validate_tmux_conf` / :func:`toolset.validate`.

    Note: the bare word "telemetry" is *not* a problem (it is a config key such
    as starship's opt-out, `telemetry = false`); only an *enablement*
    (`telemetry = true`) is.
    """
    code = strip_config_comments(text, is_shell)
    problems: list[str] = []
    for lineno, line in enumerate(code.splitlines(), start=1):
        lowered = line.lower()
        for token in NO_TELEMETRY_TOKENS:
            if token.lower() in lowered:
                problems.append(f"{lineno}: {line.strip()}")
                break  # one problem per line is enough
        else:
            # no bare token matched — but an explicit telemetry enablement is
            # still a problem (and `telemetry = false` is not).
            if _TELEMETRY_ENABLE_RE.search(line):
                problems.append(f"{lineno}: {line.strip()}")
    return problems


def scan_config_path_for_telemetry(path: Path) -> list[str]:
    """Return the telemetry/phone-home problems in the config file at ``path``.

    Thin wrapper over :func:`scan_config_for_telemetry` that reads the file and
    decides whether it is a shell snippet (by extension) to pick the right
    comment-stripping rule.
    """
    text = Path(path).read_text(encoding="utf-8")
    is_shell = path.name == "profile" or path.suffix == ".sh"
    return scan_config_for_telemetry(text, is_shell)
