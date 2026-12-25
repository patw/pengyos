#!/usr/bin/env python3
"""Verify PengyOS Godot 4.8 games suite (structure + launcher + headless smoke if Godot is built)."""
from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
GAMES = [
    "floe", "blocks", "merge", "invaders", "lander", "pong", "rogue", "solitaire",
    "raid", "race", "hopper", "revenge", "command", "breaker",
    "sweeper", "sokoban", "freecell", "chomp", "asteroids",
    "serpent", "climber", "pinball", "swarm", "defense",
]


def main() -> int:
    launcher = ROOT / "pengy-games"
    assert launcher.is_file() and os.access(launcher, os.X_OK), "pengy-games missing or not executable"
    out = subprocess.run([str(launcher), "--list"], check=True, capture_output=True, text=True).stdout
    for g in GAMES:
        assert g in out, f"{g} missing from pengy-games --list"

    for slug in GAMES + ["launcher"]:
        d = ROOT / slug
        for req in ("project.godot", "main.tscn", "main.gd", "pengy_shell.gd"):
            assert (d / req).is_file(), f"{slug}/{req} missing"
        if slug != "launcher":
            assert (d / "sfx.gd").is_file(), f"{slug}/sfx.gd missing"

    # If Godot has been built in the desktop target tree, run live headless smoke tests.
    tgt = Path("/data/build/pengyos/output/pengyos-desktop-nvidia/target")
    godot = tgt / "usr/bin/godot"
    ld = tgt / "lib/ld-linux-x86-64.so.2"
    if not ld.is_file():
        ld = tgt / "usr/lib/ld-linux-x86-64.so.2"
    if godot.is_file() and ld.is_file():
        for slug in GAMES + ["launcher"]:
            res = subprocess.run(
                [str(ld), "--library-path", f"{tgt}/usr/lib:{tgt}/lib",
                 str(godot), "--headless", "--path", str(ROOT / slug), "--", "--smoke"],
                capture_output=True, text=True, timeout=15,
            )
            assert res.returncode == 0 and f"SMOKE_OK {slug}" in res.stdout, (
                f"smoke failed for {slug}: rc={res.returncode}\n{res.stdout}\n{res.stderr}"
            )
        print(f"pengyos-games: all {len(GAMES) + 1} Godot projects passed headless smoke test")
    else:
        print(f"pengyos-games: all {len(GAMES) + 1} Godot projects validated (godot binary not yet built)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
