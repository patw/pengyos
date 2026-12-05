"""Syntax checks.

Covers: *"shell snippets pass ``sh -n``; tmux.conf parses."*

Two independent gates live here:

* **``sh -n`` over the shell snippets** — ``dash`` (the POSIX ``/bin/sh`` on
  this box) parses each snippet in *parse-only* mode (``-n`` = no execution),
  so the check needs no runtime, no network, no root and no real shell binary
  beyond ``sh`` itself. The interpreter is mocked in the teeth test so the
  suite never hard-depends on a real ``sh`` being present.
* **``tmux.conf`` loads in the real tmux** -- ``source-file`` against a
  private server must report nothing, the settings must take effect, and the
  default terminal must be one the image has terminfo for.
"""

from __future__ import annotations

import subprocess
from pathlib import Path
from unittest import mock

import pytest

from conftest import (
    sh_n,
    tmux_run,
    tmux_source_errors,
)

# A fake ``sh`` result. ``CompletedProcess`` lives in ``subprocess`` (not
# ``unittest.mock``); we only need it to build a return value with an exit code.
_Comp = subprocess.CompletedProcess

REPO_ROOT = Path(__file__).resolve().parents[1]
SHELL_DIR = REPO_ROOT / "shell"

PROFILE = SHELL_DIR / "profile"
TMUX_CONF = SHELL_DIR / "tmux.conf"
ZOXIDE_SH = SHELL_DIR / "zoxide.sh"
FZF_SH = SHELL_DIR / "fzf.sh"

# The POSIX-sh snippets that must pass ``sh -n`` (SPEC §Verification).
#
# `fzf.sh` was re-added at item 20 (the Buildroot package ships), so it is a
# POSIX-sh snippet again. `profile` + `fzf.sh` + `zoxide.sh` are the POSIX-sh
# files in `shell/` (tmux.conf and starship.toml are not shell).
SHELL_SNIPPETS = (PROFILE, FZF_SH, ZOXIDE_SH)


# --- sh -n over the shell snippets ------------------------------------------


def test_sh_n_is_available():
    """The gate is only meaningful if ``sh`` actually exists on the box.

    Guards against a silent pass: if ``sh`` were absent, ``sh_n`` would return
    False and every downstream assertion would fail loudly — but we assert the
    interpreter is present up front so the failure mode is obvious. A missing
    ``sh`` skips rather than fails (the suite is still correct elsewhere).
    """
    import shutil

    if shutil.which("sh") is None:
        pytest.skip("sh not available on this box")
    # a trivial parse-only invocation must exit 0 (it exists and is invocable)
    proc = subprocess.run(
        ["sh", "-n", "/dev/null"],
        capture_output=True,
        text=True,
    )
    assert proc.returncode == 0, "sh -n /dev/null should succeed"


def test_all_shell_snippets_pass_sh_n():
    """Every POSIX-sh snippet must parse cleanly under ``sh -n`` (item 5)."""
    for path in SHELL_SNIPPETS:
        assert path.is_file(), f"missing shell snippet: {path}"
        assert sh_n(path), (
            f"{path.name} failed `sh -n` — see the dash diagnostics below\n"
            f"{_sh_n_stderr(path)}"
        )


def test_sh_n_flags_a_syntax_error(tmp_path: Path):
    """The gate has teeth: a deliberately broken script must fail ``sh -n``.

    Without this, ``test_all_shell_snippets_pass_sh_n`` could pass vacuously
    (e.g. if ``sh_n`` were always True). We point ``sh -n`` at a temp file with
    an unterminated ``if`` and assert ``sh_n`` reports the error.
    """
    broken = tmp_path / "broken.sh"
    broken.write_text("if [ -n \"$X\" ]; then\n  echo oops\n", encoding="utf-8")
    assert not sh_n(broken), "a script with an unterminated `if` must fail `sh -n`"


def test_sh_n_is_not_vacuously_true_via_mock():
    """Even with ``sh`` mocked to always exit 1, ``sh_n`` must return False.

    Proves ``sh_n`` really reads the interpreter's exit code instead of
    hard-coding ``True``.
    """
    with mock.patch.object(
        subprocess,
        "run",
        return_value=_Comp(args=[], returncode=1, stdout="", stderr=""),
    ):
        assert sh_n(PROFILE) is False


def test_sh_n_reads_exit_code_via_mock():
    """With ``sh`` mocked to exit 0, ``sh_n`` must return True (complement)."""
    with mock.patch.object(
        subprocess,
        "run",
        return_value=_Comp(args=[], returncode=0, stdout="", stderr=""),
    ):
        assert sh_n(PROFILE) is True


def _sh_n_stderr(path: Path) -> str:
    """Return the ``sh -n`` stderr for ``path`` (for a readable failure report)."""
    proc = subprocess.run(
        ["sh", "-n", str(path)],
        capture_output=True,
        text=True,
    )
    return proc.stderr.strip() if proc.stderr.strip() else "(no diagnostics)"


# --- tmux.conf loads in the real tmux --------------------------------------

# Terminal types /usr/share/terminfo holds in the image (Buildroot's ncurses
# default set, as shipped in 26.12.7). A default-terminal outside it leaves
# programs in a pane with no terminfo (less, clear, top misbehave).
IMAGE_TERMINFO = {
    "ansi", "dumb", "linux", "putty", "putty-256color", "putty-vt100",
    "screen", "screen-256color", "vt100", "vt100-putty", "vt102", "vt200",
    "vt220", "xterm", "xterm+256color", "xterm-256color", "xterm-color",
    "xterm-xfree86",
}


def test_tmux_conf_loads_clean(tmp_path: Path):
    """tmux itself accepts every line: one error and tmux drops the whole file."""
    errors = tmux_source_errors(TMUX_CONF, tmp_path)
    assert errors == "", f"tmux rejects shell/tmux.conf:\n{errors}"


def test_tmux_load_check_has_teeth(tmp_path: Path):
    """A line tmux rejects is reported (the 26.12.7 file had six of them)."""
    bad = tmp_path / "bad.conf"
    bad.write_text("set -g base-index 1\nbind-key -o V split-window -v\n")
    assert "unknown flag -o" in tmux_source_errors(bad, tmp_path)
    bad.write_text("set -g monitor-interval 0\n")
    assert "invalid option" in tmux_source_errors(bad, tmp_path)


def test_tmux_conf_settings_take_effect(tmp_path: Path):
    """Started with the file as its config, tmux has our settings, not defaults."""
    r = tmux_run(tmp_path, "-f", str(TMUX_CONF), "new-session", "-d", "-s", "t", "sleep 30")
    assert r.returncode == 0, r.stderr
    try:
        def opt(name: str) -> str:
            got = tmux_run(tmp_path, "show-options", "-gv", name)
            if got.returncode != 0:
                got = tmux_run(tmp_path, "show-options", "-sv", name)
            return got.stdout.strip()

        assert opt("base-index") == "1"
        assert opt("mouse") == "on"
        assert opt("mode-keys") == "vi"
        assert opt("history-limit") == "50000"
        assert opt("status-position") == "top"
        term = opt("default-terminal")
        assert term in IMAGE_TERMINFO, (
            f"default-terminal {term!r} has no terminfo entry in the image"
        )
        keys = tmux_run(tmp_path, "list-keys", "-T", "prefix").stdout
        assert "split-window -v" in keys and "split-window -h" in keys
        assert "source-file /etc/tmux.conf" in keys
    finally:
        tmux_run(tmp_path, "kill-server")
