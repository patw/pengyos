#!/usr/bin/env python3
"""Write buildroot-external/board/core/skills.known: every version of the shipped
skills (etc/skel/skills) that git has, as "sha256 relpath" lines.

pengyos-skills reads it on each machine: a file in ~/skills that matches any
shipped version was never edited, so the new one may replace it. Run this after
changing a shipped skill (scripts/tests/test_pengyos_skills.py fails until you do):

    python3 scripts/skills-known.py
"""
import hashlib
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SKEL = "buildroot-external/board/core/rootfs-overlay/etc/skel/skills"
OUT = REPO / "buildroot-external/board/core/skills.known"


def versions() -> set[tuple[str, str]]:
    out = set()
    # The working tree's files too: the commit that changes a skill carries its hash.
    for p in (REPO / SKEL).rglob("*"):
        if p.is_file():
            out.add((hashlib.sha256(p.read_bytes()).hexdigest(), str(p.relative_to(REPO / SKEL))))
    log = subprocess.run(["git", "-C", str(REPO), "log", "--format=%H", "--", SKEL],
                         capture_output=True, text=True, check=True).stdout.split()
    for commit in log:
        files = subprocess.run(["git", "-C", str(REPO), "ls-tree", "-r", "--name-only", commit, "--", SKEL],
                               capture_output=True, text=True, check=True).stdout.split()
        for f in files:
            blob = subprocess.run(["git", "-C", str(REPO), "show", f"{commit}:{f}"],
                                  capture_output=True, check=True).stdout
            out.add((hashlib.sha256(blob).hexdigest(), f[len(SKEL) + 1:]))
    return out


def main() -> int:
    old = set()
    if OUT.exists():
        old = {tuple(l.split(None, 1)) for l in OUT.read_text().splitlines() if l and not l.startswith("#")}
    rows = sorted(old | versions(), key=lambda r: (r[1], r[0]))
    OUT.write_text("# Every version of the shipped skills (scripts/skills-known.py). Only grows.\n"
                   + "".join(f"{h} {rel}\n" for h, rel in rows))
    print(f"{OUT.relative_to(REPO)}: {len(rows)} versions")
    return 0


if __name__ == "__main__":
    sys.exit(main())
