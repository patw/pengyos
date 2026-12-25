"""Delete superseded releases from the public site: ``update/`` and ``download/``.

Per edition (``update/<image>/``) the site keeps

* the newest ``keep_stable`` releases on **stable** (default 2). The spare is the
  one an emergency reinstall falls back to when a stable release turns out bad,
* the newest ``keep_testing`` releases that are **testing only and ahead of the
  newest stable** (default 1). Testing only exists ahead of stable: a
  testing-only build at or below the newest stable release is superseded by it
  and always goes, whatever ``keep_testing`` says (26.12.3 and .4 stayed beside
  a stable 26.12.5 until 2026-12-02). Once the testing build is promoted it is
  stable, the rule above keeps it, and testing holds nothing; ``keep_testing=0``
  keeps no testing-only build at all (it kept every one before: ``[-0:]``), and
* the edition's **newest** release, whatever its channel, as a floor, so the
  feed always names something for machines on testing.

Every other release is a build that a newer one superseded, and goes. The
updater never downgrades, so no machine is left without a way forward.

A ``download/<version>/`` holds one image per edition of that build. It stays
while any of its editions is kept (Core rides along with any edition of its
version), while it holds the newest Core (the download page's VM image, which has
no update channel), or while it is the newest version, and goes as a whole otherwise. A half-kept directory is left as it is: removing single
images would mean re-signing its ``SHA256SUMS``, and prune never needs the key.

Dry run by default. ``apply`` deletes, then rewrites ``update/feed.xml``,
``update/index.html`` and ``download/index.html``. The site push must then
mirror deletions (``scripts/push-site.sh --delete SITE REMOTE``), or the server
keeps its copies.
"""

from __future__ import annotations

import json
import shutil
from dataclasses import dataclass, field
from pathlib import Path

from .errors import PengyOsError
from .manifest import parse_version


class PruneError(PengyOsError):
    """The site could not be pruned."""


@dataclass
class PrunePlan:
    kept: dict[str, list[str]] = field(default_factory=dict)       # image -> versions
    pruned: dict[str, list[str]] = field(default_factory=dict)     # image -> versions
    downloads_kept: list[str] = field(default_factory=list)
    downloads_pruned: list[str] = field(default_factory=list)

    def paths(self, site: Path) -> list[Path]:
        return ([site / "update" / i / v for i, vs in sorted(self.pruned.items()) for v in vs]
                + [site / "download" / v for v in self.downloads_pruned])


def _versions(d: Path) -> list[str]:
    """Version subdirectories of ``d``, oldest first (anything else is ignored)."""
    out = []
    for p in d.iterdir() if d.is_dir() else ():
        if not p.is_dir():
            continue
        try:
            parse_version(p.name)
        except PengyOsError:
            continue
        out.append(p.name)
    return sorted(out, key=parse_version)


def plan(site: Path, keep_stable: int | None = 2, keep_testing: int | None = 1) -> PrunePlan:
    if keep_stable is not None and keep_stable < 1:
        raise PruneError("--keep-stable must be at least 1: a stable release must stay installable")
    if keep_testing is not None and keep_testing < 0:
        raise PruneError("--keep-testing must be 0 or more")
    upd, dl = site / "update", site / "download"
    if not upd.is_dir() and not dl.is_dir():
        raise PruneError(f"{site} has neither update/ nor download/")
    result = PrunePlan()
    keep_pairs: set[tuple[str, str]] = set()
    for image_dir in sorted(p for p in upd.iterdir() if p.is_dir()) if upd.is_dir() else ():
        if image_dir.name == "chunks":
            continue
        versions = _versions(image_dir)
        if not versions:
            continue
        stable, testing_only = [], []
        for v in versions:
            rj = image_dir / v / "release.json"
            if not rj.is_file():
                raise PruneError(f"{rj} is missing: is {image_dir.name} {v} half published?")
            if "stable" in json.loads(rj.read_text()).get("channels", []):
                stable.append(v)
            else:
                testing_only.append(v)
        # Testing only exists ahead of stable.
        if stable:
            newest_stable = parse_version(stable[-1])
            testing_only = [v for v in testing_only if parse_version(v) > newest_stable]
        if keep_stable is not None:
            stable = stable[-keep_stable:]
        if keep_testing is not None:
            # Not testing_only[-keep_testing:]: [-0:] is the whole list.
            testing_only = testing_only[len(testing_only) - keep_testing:] if keep_testing else []
        keep = set(stable) | set(testing_only) | {versions[-1]}
        result.kept[image_dir.name] = [v for v in versions if v in keep]
        pruned = [v for v in versions if v not in keep]
        if pruned:
            result.pruned[image_dir.name] = pruned
        keep_pairs |= {(image_dir.name, v) for v in keep}
    kept_versions = {v for _, v in keep_pairs}
    keep_pairs |= {("pengyos-core", v) for v in kept_versions}

    dl_versions = _versions(dl)
    listings = {}
    for v in dl_versions:
        dj = dl / v / "downloads.json"
        listings[v] = [e["image"] for e in json.loads(dj.read_text())["images"]] if dj.is_file() else []
    core = [v for v in dl_versions if "pengyos-core" in listings[v]]
    if core:  # the VM image the download page offers: its newest copy stays
        keep_pairs.add(("pengyos-core", core[-1]))
    for v in dl_versions:
        images = listings[v]
        if v == dl_versions[-1] or any((i, v) in keep_pairs for i in images):
            result.downloads_kept.append(v)
        else:
            result.downloads_pruned.append(v)
    return result


def apply(site: Path, p: PrunePlan, base_url: str | None = None) -> list[Path]:
    """Delete what ``p`` prunes, GC unreferenced chunks, and regenerate listings."""
    from .chunks import gc_chunks
    from .downloads import refresh_index
    from .osupdate import DEFAULT_BASE_URL, write_feed

    removed = []
    for path in p.paths(site):
        shutil.rmtree(path)
        removed.append(path)
    gc_chunks(site)
    if (site / "update").is_dir():
        write_feed(site, base_url or DEFAULT_BASE_URL)
    refresh_index(site)
    return removed
