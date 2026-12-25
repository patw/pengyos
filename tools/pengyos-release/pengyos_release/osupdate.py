"""The public update feed that installed machines read (``pengyos-update``).

Layout (``<site>`` is the web root; ``/update`` is what pengyos.catbee.ca serves)::

    <site>/update/
        feed.xml                      Atom feed: one entry per release (people + machines)
        index.html                    the same, for a browser
        <image>/<version>/            image = os-release IMAGE_ID, e.g. pengyos-desktop
            manifest.json             format pengyos-update-1: files + sha256s (signed)
            manifest.json.sig         pengyos-sig-v1 (ed25519 over sha256), pengyos-sign's format
            rootfs.ext4.zst           the root filesystem, for a root slot
            bzImage                   its kernel, for ESP/slot-X/
            release.json              channels, date, notes (NOT signed: presentation only)

The feed only announces; machines trust ``manifest.json`` alone, checked with
the public key their image ships. Channels (stable, testing) live in
``release.json`` and the feed, so promoting testing -> stable never re-signs.
"""

from __future__ import annotations

import datetime as _dt
import hashlib
import html
import json
import os
import shutil
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

from .errors import PengyOsError
from . import chunks as _chunks
from . import sitechrome
from .manifest import parse_version
from .notes import GUIDE, plain, problems, to_html

MANIFEST_FORMAT = "pengyos-update-1"
NS = "https://pengyos.catbee.ca/ns/update/1"
CHANNELS = ("stable", "testing")
DEFAULT_BASE_URL = "https://pengyos.catbee.ca/update/"


class UpdatePublishError(PengyOsError):
    """A release could not be published to the update feed."""


# --------------------------------------------------------------------------
# Signing: pengyos-sign's key and signature formats, ed25519 via `cryptography`
# --------------------------------------------------------------------------

def _private_key(path: Path):
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    except ImportError:  # pragma: no cover - host dependency
        raise UpdatePublishError("signing needs the Python 'cryptography' package on the build host")
    parts = path.read_text(encoding="ascii").split()
    if len(parts) != 4 or parts[0] != "pengyos-key-v1" or parts[1] != "ed25519":
        raise UpdatePublishError(f"{path} is not a pengyos-sign private key")
    key = Ed25519PrivateKey.from_private_bytes(bytes.fromhex(parts[3]))
    from cryptography.hazmat.primitives import serialization
    pub = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    keyid = hashlib.sha256(pub).hexdigest()
    if keyid != parts[2].lower():
        raise UpdatePublishError(f"{path}: key id does not match the key (damaged file?)")
    return key, keyid


def sign_bytes(data: bytes, key_path: Path) -> bytes:
    """A ``pengyos-sig-v1`` detached signature, byte-identical to ``pengyos-sign sign``."""
    key, keyid = _private_key(key_path)
    digest = hashlib.sha256(data).digest()
    header = f"pengyos-sig-v1 1 ed25519 {keyid} sha256 {digest.hex()}\n".encode("ascii")
    return header + key.sign(digest)


# --------------------------------------------------------------------------
# Publish / promote
# --------------------------------------------------------------------------

def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while b := fh.read(4 << 20):
            h.update(b)
    return h.hexdigest()


def _os_release(path: Path) -> dict[str, str]:
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            out[k] = v.strip().strip('"')
    return out


def _now() -> str:
    return _dt.datetime.now(_dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


@dataclass(frozen=True)
class Published:
    image: str
    version: str
    path: Path
    also: tuple[Published, ...] = ()    # extra ids written from the same bytes


def publish_update(build: Path, site: Path, key: Path, channel: str = "testing",
                   notes: str = "", force: bool = False,
                   also_as: Sequence[str] = ()) -> Published:
    """Turn a Buildroot output dir (``target/`` + ``images/payload``) into a release.

    ``also_as`` publishes the *same bytes* under extra image ids - what the GPU
    variant merge needs, because a machine only ever takes the feed entry matching
    its own IMAGE_ID. Each extra id gets its own directory, manifest and signature,
    while the rootfs and kernel are hard linked rather than copied, so the site
    keeps one copy of the blobs.
    """
    if channel not in CHANNELS:
        raise UpdatePublishError(f"unknown channel {channel!r}")
    if notes.strip() and (bad := problems(notes)):
        raise UpdatePublishError("the release notes need work:\n  " + "\n  ".join(bad) + "\n" + GUIDE)
    osr = _os_release(build / "target" / "usr" / "lib" / "os-release")
    image, version = osr.get("IMAGE_ID", ""), osr.get("IMAGE_VERSION", "")
    if not image or not version:
        raise UpdatePublishError(f"{build}: os-release has no IMAGE_ID / IMAGE_VERSION")
    parse_version(version)
    images = build / "images"
    payload = json.loads((images / "payload" / "manifest.json").read_text())
    if payload.get("version") != version:
        raise UpdatePublishError(
            f"the install payload is {payload.get('version')!r} but the image says {version!r} — rebuild")
    rootfs_src = images / "payload" / payload["files"]["rootfs"]["file"]
    kernel_src = images / "bzImage"
    ids = [image]
    for extra in also_as:
        if not extra or not extra.startswith("pengyos-"):
            raise UpdatePublishError(
                f"--also-publish-as {extra!r}: expected an image id such as pengyos-desktop")
        if extra == image:
            raise UpdatePublishError(f"--also-publish-as {extra}: that is the image itself")
        if extra in ids:
            raise UpdatePublishError(f"--also-publish-as {extra}: repeated")
        ids.append(extra)
    dests = {i: site / "update" / i / version for i in ids}
    for i, d in dests.items():
        if d.exists() and not force:
            raise UpdatePublishError(f"{i} {version} is already published ({d}); bump VERSION")
    dest = dests[image]
    dest.mkdir(parents=True, exist_ok=True)
    for src in (rootfs_src, kernel_src):
        shutil.copyfile(src, dest / src.name)
    rootfs = payload["files"]["rootfs"]
    if _sha256(dest / rootfs_src.name) != rootfs["sha256"]:
        raise UpdatePublishError("the copied rootfs does not match the payload manifest")
    name = " ".join(filter(None, (osr.get("NAME", "PengyOS"), osr.get("VARIANT"))))
    files: dict[str, dict] = {
        "rootfs": {"file": rootfs_src.name, "size": (dest / rootfs_src.name).stat().st_size,
                   "sha256": rootfs["sha256"], "raw_size": rootfs["raw_size"],
                   "raw_sha256": rootfs["raw_sha256"]},
        "kernel": {"file": kernel_src.name, "size": (dest / kernel_src.name).stat().st_size,
                   "sha256": _sha256(dest / kernel_src.name)},
    }
    raw_ext2 = images / "rootfs.ext2"
    blobs_to_link = [rootfs_src.name, kernel_src.name]
    if raw_ext2.is_file() or _chunks.is_zstd_file(dest / rootfs_src.name):
        chunks_ref = _chunks.publish_chunks(
            dest / rootfs_src.name,
            site / "update" / "chunks",
            dest / _chunks.CHUNKS_INDEX_FILE,
            int(rootfs["raw_size"]),
            str(rootfs["raw_sha256"]),
            raw_source=raw_ext2 if raw_ext2.is_file() else None,
        )
        files["rootfs_chunks"] = chunks_ref
        blobs_to_link.append(_chunks.CHUNKS_INDEX_FILE)
    published: list[Published] = []
    for i in ids:
        d = dests[i]
        if i != image:
            d.mkdir(parents=True, exist_ok=True)
            for fname in blobs_to_link:
                try:
                    os.link(dest / fname, d / fname)
                except OSError as exc:
                    raise UpdatePublishError(
                        f"cannot hard link {fname} into {d}: {exc}. Paired images must keep one "
                        f"copy of the bytes: put both image ids on the same filesystem.") from None
        manifest = {"format": MANIFEST_FORMAT, "image": i, "version": version,
                    "build": osr.get("BUILD_ID", payload.get("build", "")),
                    "name": name, "files": files}
        data = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode()
        (d / "manifest.json").write_bytes(data)
        (d / "manifest.json.sig").write_bytes(sign_bytes(data, key))
        release = {"image": i, "version": version, "name": name,
                   "channels": [channel], "published": _now(), "notes": notes}
        if i == image and len(ids) > 1:
            release["also_published_as"] = ids[1:]
        elif i != image:
            release["also_of"] = image
        (d / "release.json").write_text(json.dumps(release, indent=2) + "\n")
        published.append(Published(i, version, d))
    for pair in published[1:]:
        for fname in blobs_to_link:
            a, b = (dest / fname).stat(), (pair.path / fname).stat()
            if (a.st_dev, a.st_ino) != (b.st_dev, b.st_ino):
                raise UpdatePublishError(
                    f"{pair.image}/{version}/{fname} is not the same file as the primary's")
    return Published(image, version, dest, tuple(published[1:]))


def promote(site: Path, image: str, version: str, channel: str) -> None:
    if channel not in CHANNELS:
        raise UpdatePublishError(f"unknown channel {channel!r}")
    rj = site / "update" / image / version / "release.json"
    if not rj.is_file():
        raise UpdatePublishError(f"{image} {version} is not published")
    rel = json.loads(rj.read_text())
    if channel not in rel["channels"]:
        rel["channels"].append(channel)
        rel.setdefault("promoted", {})[channel] = _now()
    rj.write_text(json.dumps(rel, indent=2) + "\n")


# --------------------------------------------------------------------------
# Feed + index page
# --------------------------------------------------------------------------

def _releases(site: Path) -> list[dict]:
    rels = []
    for rj in (site / "update").glob("*/*/release.json"):
        rel = json.loads(rj.read_text())
        rels.append(rel)
    rels.sort(key=lambda r: (r.get("published", ""), parse_version(r["version"])), reverse=True)
    return rels


def _anchor(r: dict) -> str:
    return f"{r['image']}-{r['version']}"


def render_feed(site: Path, base_url: str = DEFAULT_BASE_URL) -> str:
    rels = _releases(site)
    updated = rels[0]["published"] if rels else _now()
    out = [
        '<?xml version="1.0" encoding="utf-8"?>',
        f'<feed xmlns="http://www.w3.org/2005/Atom" xmlns:pengyos="{NS}">',
        "  <title>PengyOS releases</title>",
        "  <subtitle>New PengyOS system images. Installed machines read this feed; "
        "every release is signed.</subtitle>",
        f"  <id>{escape(base_url)}</id>",
        f'  <link rel="self" type="application/atom+xml" href={quoteattr(base_url + "feed.xml")}/>',
        f'  <link rel="alternate" type="text/html" href={quoteattr(base_url)}/>',
        f"  <updated>{updated}</updated>",
        "  <author><name>PengyOS</name><uri>https://pengyos.catbee.ca/</uri></author>",
    ]
    for r in rels:
        rel_dir = f"{r['image']}/{r['version']}/"
        url = base_url + rel_dir
        chans = ", ".join(r["channels"])
        body = f"<p><strong>{html.escape(r.get('name', r['image']))}</strong> — channels: {html.escape(chans)}</p>"
        if r.get("notes"):
            body += to_html(r["notes"])
        out += [
            "  <entry>",
            f"    <title>{escape(r.get('name', r['image']))} {escape(r['version'])}</title>",
            f"    <id>urn:pengyos:{escape(r['image'])}:{escape(r['version'])}</id>",
            f"    <updated>{r.get('promoted', {}).get('stable', r['published'])}</updated>",
            f"    <published>{r['published']}</published>",
            f'    <link rel="alternate" type="text/html" href={quoteattr(base_url + "#" + _anchor(r))}/>',
            f'    <link rel="enclosure" type="application/json" href={quoteattr(url + "manifest.json")}/>',
            *[f"    <category term={quoteattr(t)}/>" for t in [r["image"], *r["channels"]]],
            f"    <pengyos:image>{escape(r['image'])}</pengyos:image>",
            f"    <pengyos:version>{escape(r['version'])}</pengyos:version>",
            *[f"    <pengyos:channel>{escape(c)}</pengyos:channel>" for c in r["channels"]],
            f"    <pengyos:manifest>{escape(rel_dir + 'manifest.json')}</pengyos:manifest>",
            *([f"    <pengyos:notes>{escape(plain(r['notes']))}</pengyos:notes>"] if r.get("notes") else []),
            f'    <content type="html">{escape(body)}</content>',
            "  </entry>",
        ]
    out.append("</feed>")
    return "\n".join(out) + "\n"


def _grouped(site: Path) -> list[list[dict]]:
    """Releases as people see them: one per edition and version.

    The same bytes are published under two feed ids (``pengyos-desktop`` and the
    ``pengyos-desktop-nvidia`` alias, kept so machines installed before the merge
    keep updating). The feed needs both; a page listing both shows every release
    twice. Releases with the same name, version, notes and channels are one card."""
    groups: dict[tuple, list[dict]] = {}
    for r in _releases(site):
        key = (r.get("name", r["image"]), r["version"], r.get("notes", ""), tuple(sorted(r["channels"])))
        groups.setdefault(key, []).append(r)
    return list(groups.values())


def render_index(site: Path, base_url: str = DEFAULT_BASE_URL) -> str:
    rows = []
    for group in _grouped(site):
        r = group[0]
        chan = "stable" if "stable" in r["channels"] else (r["channels"][-1] if r["channels"] else "")
        badge = f'<span class="b {chan}">{chan}</span>' if chan else ""
        ids = " · ".join(
            f'<code>{html.escape(g["image"])}</code> (<a href="{g["image"]}/{g["version"]}/manifest.json">manifest</a>,'
            f' <a href="{g["image"]}/{g["version"]}/manifest.json.sig">signature</a>)' for g in group)
        anchors = "".join(f'<a id="{_anchor(g)}"></a>' for g in group[1:])
        notes = to_html(r.get("notes", ""))
        rows.append(
            f'<article id="{_anchor(r)}">{anchors}<h2>{html.escape(r.get("name", r["image"]))} '
            f'{html.escape(r["version"])} {badge}</h2>'
            f'<p class="m">published {html.escape(r["published"][:10])} · {ids}</p>{notes}</article>')
    body = "\n".join(rows) or "<p>No releases yet.</p>"
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>PengyOS updates</title>
<link rel="icon" type="image/png" href="/favicon.png">
<link rel="alternate" type="application/atom+xml" title="PengyOS releases" href="feed.xml">
<style>
body {{ font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif; color: #1f2328;
  background: #fff; max-width: 760px; margin: 0 auto; padding: 32px 16px; line-height: 1.6; }}
a {{ color: #0f766e; }} header {{ display: flex; align-items: center; gap: 14px; margin-bottom: 8px; }}
header img {{ width: 56px; height: 56px; }} h1 {{ font-size: 1.6rem; margin: 0; }}
.lead {{ color: #656d76; }} article {{ border: 1px solid #d0d7de; border-radius: 8px; padding: 14px 18px; margin: 14px 0; background: #f6f8fa; }}
h2 {{ font-size: 1.1rem; margin: 0 0 4px; }} .m {{ color: #656d76; font-size: .85rem; margin: 0 0 6px; }}
.b {{ font-size: .7rem; font-weight: 700; border-radius: 10px; padding: 2px 8px; vertical-align: middle; }}
.stable {{ background: #dafbe1; color: #116329; }} .testing {{ background: #fff8c5; color: #7d4e00; }}
article p {{ margin: 6px 0; }} article ul {{ margin: 4px 0 8px; padding-left: 22px; }}
code {{ font-size: .85em; }} pre {{ background: #f0f2f4; padding: 10px 14px; border-radius: 6px; overflow-x: auto; }}
{sitechrome.CSS}
</style></head><body>
{sitechrome.nav("/update/")}
<h1>PengyOS updates</h1>
<p class="lead">Every PengyOS release, newest first. A release goes to <span class="b testing">testing</span>
first and to <span class="b stable">stable</span> once it has been tried on real machines. Subscribe to
<a href="feed.xml">the feed</a> in any feed reader. Installed machines read the same feed and check each
release's signature before installing it. To install PengyOS, see <a href="/download/">Download</a>.</p>
<pre>pengyos-update check            # is there something new?
sudo pengyos-update apply --reboot
sudo pengyos-update channel testing   # follow testing builds too</pre>
{body}
</body></html>
"""


def write_feed(site: Path, base_url: str = DEFAULT_BASE_URL) -> list[Path]:
    upd = site / "update"
    upd.mkdir(parents=True, exist_ok=True)
    out = []
    for name, text in (("feed.xml", render_feed(site, base_url)), ("index.html", render_index(site, base_url))):
        tmp = upd / (name + ".new")
        tmp.write_text(text, encoding="utf-8")
        os.replace(tmp, upd / name)
        out.append(upd / name)
    return out
