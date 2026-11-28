"""pengyos-skills: the shipped skills reach homes made before the image changed.

On 2026-11-28 a home made on 10-31 still had that day's pengyos skill (203 lines,
the image 251): /etc/skel is copied once. pengyos-skills (a user unit at each
login) replaces what the user never edited, keeps what they did, and remembers
what they deleted. These tests run it on fake homes.
"""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CORE = REPO / "buildroot-external/board/core"
SKEL = CORE / "rootfs-overlay/etc/skel/skills"
TOOL = CORE / "rootfs-overlay/usr/bin/pengyos-skills"


def sha(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def run(home: Path, shipped: Path, known: Path, *args: str) -> str:
    env = dict(os.environ, HOME=str(home), PENGYOS_SKILLS_SHIPPED=str(shipped), PENGYOS_SKILLS_KNOWN=str(known))
    return subprocess.run([sys.executable, str(TOOL), *args], env=env, capture_output=True, text=True, check=True).stdout


def setup(tmp: Path):
    shipped = tmp / "shipped"
    (shipped / "pengyos").mkdir(parents=True)
    (shipped / "pengy").mkdir()
    (shipped / "pengyos/pengyos_skill.md").write_text("v2 pengyos\n")
    (shipped / "pengy/pengy_skill.md").write_text("v2 pengy\n")
    (shipped / "skill_index.md").write_text("# Index\n| pengyos/ | os | no |\n| pengy/ | agent | no |\n")
    known = tmp / "known"
    known.write_text(f"{sha(b'v1 pengyos' + bytes([10]))} pengyos/pengyos_skill.md\n"
                     f"{sha(b'v2 pengyos' + bytes([10]))} pengyos/pengyos_skill.md\n")
    home = tmp / "home"
    (home / "skills/pengyos").mkdir(parents=True)
    (home / "skills/pengy").mkdir()
    return shipped, known, home


def test_known_list_covers_every_shipped_file():
    """A changed skill needs `python3 scripts/skills-known.py`, or homes holding the
    new version would read as edited at the next update."""
    known = {tuple(l.split(None, 1)) for l in (CORE / "skills.known").read_text().splitlines() if not l.startswith("#")}
    for p in SKEL.rglob("*"):
        if p.is_file():
            rel = str(p.relative_to(SKEL))
            assert (sha(p.read_bytes()), rel) in known, f"{rel}: run python3 scripts/skills-known.py"


def test_unedited_is_replaced_edited_gets_the_new_one_beside_it(tmp_path):
    shipped, known, home = setup(tmp_path)
    (home / "skills/pengyos/pengyos_skill.md").write_text("v1 pengyos\n")   # an old shipped version
    (home / "skills/pengy/pengy_skill.md").write_text("my own notes\n")    # edited by its owner
    (home / "skills/mine").mkdir()
    (home / "skills/mine/mine_skill.md").write_text("mine\n")
    (home / "skills/skill_index.md").write_text("# Index\n| pengyos/ | os | no |\n| mine/ | my skill | yes |\n")
    report = run(home, shipped, known, "--check")
    assert "would: updated" in report and (home / "skills/pengyos/pengyos_skill.md").read_text() == "v1 pengyos\n"
    run(home, shipped, known)
    assert (home / "skills/pengyos/pengyos_skill.md").read_text() == "v2 pengyos\n"
    assert (home / "skills/pengy/pengy_skill.md").read_text() == "my own notes\n"
    assert (home / "skills/pengy/pengy_skill.md.pengyos-new").read_text() == "v2 pengy\n"
    assert (home / "skills/mine/mine_skill.md").read_text() == "mine\n"
    index = (home / "skills/skill_index.md").read_text()
    assert "| mine/ | my skill | yes |" in index and "| pengy/ | agent | no |" in index
    assert index.count("| pengyos/") == 1
    assert "up to date" in run(home, shipped, known) or "waiting" in run(home, shipped, known)


def test_deleted_stays_deleted_and_new_skills_arrive(tmp_path):
    shipped, known, home = setup(tmp_path)
    run(home, shipped, known)
    state = json.loads((home / "skills/.pengyos-skills.json").read_text())
    assert set(state) == {"pengyos/pengyos_skill.md", "pengy/pengy_skill.md", "skill_index.md"}
    (home / "skills/pengy/pengy_skill.md").unlink()
    (shipped / "newone").mkdir()
    (shipped / "newone/newone_skill.md").write_text("new\n")
    run(home, shipped, known)
    assert not (home / "skills/pengy/pengy_skill.md").exists()
    assert (home / "skills/newone/newone_skill.md").read_text() == "new\n"
    # A file installed by pengyos-skills and never touched updates by its record.
    (shipped / "newone/newone_skill.md").write_text("newer\n")
    run(home, shipped, known)
    assert (home / "skills/newone/newone_skill.md").read_text() == "newer\n"


def test_wired_into_every_edition():
    unit = (CORE / "rootfs-overlay/usr/lib/systemd/user/pengyos-skills.service").read_text()
    assert "ExecStart=/usr/bin/pengyos-skills" in unit
    link = CORE / "rootfs-overlay/etc/systemd/user/default.target.wants/pengyos-skills.service"
    assert os.readlink(link) == "/usr/lib/systemd/user/pengyos-skills.service"
    post = (CORE / "post-build.sh").read_text()
    assert '"${TARGET_DIR}/usr/share/pengyos/skills"' in post and "skills.known" in post
