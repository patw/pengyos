"""Install images for people: ``<site>/download/``.

    <site>/download/
        index.html                         what to pick, how to write it, how to boot (generated)
        pengyos-release-2026.pub           the release signing key (pengyos-key-v1, public)
        <YY.MM.N>/
            pengyos-<edition>-<YY.MM.N>-x86_64.img.xz   one per edition
            SHA256SUMS + SHA256SUMS.sig    sha256sum format; ed25519 (pengyos-sig-v1)
            downloads.json                 what index.html lists

Desktop and Server ship their *installer* stick (live system + installer). Core is not
an edition people install (2026-10-31): it has no installer, no updates and a 1 GB root.
Since 2026-12-08 it is offered again, but only as a **VM image**, in its own small
section at the foot of the page: a ready-to-boot disk for ``pengyos-vm run`` and other
throwaway VMs, which take root's SSH key as a systemd credential at boot. It is never
on the update feed, so the page shows the newest Core any release published.

``download-publish`` runs with every release, testing included, because the
images must come from the build that was boot-checked. ``index.html`` lists
only **stable** ones: per edition, the newest version whose update release
(``<site>/update/<image>/<version>/release.json``) is on stable, so a testing
release stays off the page until ``update-promote --channel stable``, which
regenerates it.
"""

from __future__ import annotations

import datetime as _dt
import hashlib
import html
import json
import os
import subprocess
from pathlib import Path

from . import sitechrome
from .manifest import parse_version
from .osupdate import UpdatePublishError, _os_release, _private_key, _sha256, sign_bytes

# What each image is for, in the order the page lists them.
# The editions a person chooses between on the download page. Since 26.11.36 there
# are two, and each one covers every GPU: the desktop image ships the NVIDIA driver
# and works on Intel and AMD too (the driver simply stays idle there), and the server
# image ships the NVIDIA compute stack for the same reason.
#
# pengyos-desktop-nvidia and pengyos-server-nvidia are NOT editions any more. They
# survive only as update-feed aliases, so machines installed before the merge keep
# updating (update-publish --also-publish-as publishes the same bytes under both
# ids). They must not appear here, or the download page would offer four choices and
# point the two retired ones at stale media.
EDITIONS = {
    "pengyos-desktop": ("Desktop", "The COSMIC desktop for Intel, AMD and NVIDIA graphics (and most "
                        "laptops) - one image for every GPU. Boots into a live desktop you can try, "
                        "with the installer one click away."),
    "pengyos-server": ("Server", "Headless: SSH, containers (podman), monitoring, backups and a "
                       "firewall, with the NVIDIA compute stack (CUDA, <code>nvidia-smi</code>, GPUs in "
                       "containers) included for GPU work. Boots into a console installer."),
}
# Images that are not editions: offered for VMs only, in their own section, never as
# a card. Core has no update-publish, so no channel: the newest published one is shown.
VM_IMAGES = {
    "pengyos-core": ("Core", "The minimal base the editions are built on, as a ready-to-boot disk "
                     "image for virtual machines: systemd, DHCP, key-only SSH, Python. No installer "
                     "and no updates."),
}
ORDER = list(EDITIONS) + list(VM_IMAGES)


def _known(image: str) -> tuple[str, str] | None:
    return EDITIONS.get(image) or VM_IMAGES.get(image)


def _image_file(build: Path) -> Path:
    images = build / "images"
    inst = sorted(images.glob("*-installer.img"))
    if inst:
        return inst[0]
    plain = sorted(p for p in images.glob("pengyos-*.img"))
    if not plain:
        raise UpdatePublishError(f"{images}: no pengyos-*.img to publish")
    return plain[0]


def _iso_file(build: Path) -> Path | None:
    """The installer ISO (board/common/iso-image.sh), if the build made one."""
    isos = sorted((build / "images").glob("pengyos-*-x86_64.iso"))
    return isos[0] if isos else None


def _place(src: Path, out: Path) -> None:
    """Put *src* at *out*: a hard link when they share a filesystem (an ISO is
    published uncompressed, so there is nothing to transform), else a copy."""
    tmp = out.with_name(out.name + ".part")
    tmp.unlink(missing_ok=True)
    try:
        os.link(src, tmp)
    except OSError:
        import shutil
        shutil.copyfile(src, tmp)
    os.replace(tmp, out)


def public_key_line(key: Path) -> str:
    from cryptography.hazmat.primitives import serialization

    priv, keyid = _private_key(key)
    pub = priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return f"pengyos-key-v1 ed25519 {keyid} {pub.hex()}\n"


def publish_downloads(builds: list[Path], site: Path, key: Path, *, force: bool = False) -> Path:
    """Compress + checksum + sign one release's install images (all one version)."""
    entries, version = [], None
    for build in builds:
        osr = _os_release(build / "target" / "usr" / "lib" / "os-release")
        image, ver = osr.get("IMAGE_ID", ""), osr.get("IMAGE_VERSION", "")
        if _known(image) is None:
            raise UpdatePublishError(f"{build}: unknown image {image!r}")
        if version and ver != version:
            raise UpdatePublishError(f"{build} is {ver}, the others are {version}: publish one release at a time")
        version = ver
        entries.append((build, image, osr))
    if not version:
        raise UpdatePublishError("no builds given")
    parse_version(version)
    dest = site / "download" / version
    dest.mkdir(parents=True, exist_ok=True)

    listing = []
    for build, image, osr in entries:
        src = _image_file(build)
        name = f"{image}-{version}-x86_64.img.xz"
        out = dest / name
        if force or not out.exists():
            tmp = out.with_name(out.name + ".part")
            with open(tmp, "wb") as fh:
                subprocess.run(["xz", "-T0", "-6", "-c", str(src)], stdout=fh, check=True)
            os.replace(tmp, out)
        entry = {
            "image": image, "name": _known(image)[0], "file": name, "size": out.stat().st_size,
            "raw_size": src.stat().st_size, "sha256": _sha256(out),
            "kind": ("vm" if image in VM_IMAGES
                     else "installer" if src.name.endswith("-installer.img") else "disk"),
            "build": osr.get("BUILD_ID", ""),
        }
        iso = _iso_file(build)
        if iso is not None:
            iso_name = f"{image}-{version}-x86_64.iso"
            iso_out = dest / iso_name
            if force or not iso_out.exists():
                _place(iso, iso_out)
            entry["iso"] = {"file": iso_name, "size": iso_out.stat().st_size, "sha256": _sha256(iso_out)}
        listing.append(entry)
    old = dest / "downloads.json"
    if old.exists():  # keep editions published earlier for this version
        have = {e["image"] for e in listing}
        listing += [e for e in json.loads(old.read_text())["images"]
                    if e["image"] not in have and _known(e["image"])]
    listing.sort(key=lambda e: ORDER.index(e["image"]))

    sums = "".join(
        (f"{e['iso']['sha256']}  {e['iso']['file']}\n" if "iso" in e else "")
        + f"{e['sha256']}  {e['file']}\n" for e in listing).encode()
    (dest / "SHA256SUMS").write_bytes(sums)
    (dest / "SHA256SUMS.sig").write_bytes(sign_bytes(sums, key))
    published = _dt.datetime.now(_dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    (dest / "downloads.json").write_text(json.dumps(
        {"version": version, "published": published, "images": listing}, indent=2) + "\n")
    _, keyid = _private_key(key)
    (site / "download" / f"pengyos-release-{keyid[:8]}.pub").write_text(public_key_line(key))
    write_index(site, key_file=f"pengyos-release-{keyid[:8]}.pub")
    return dest


def _stable(site: Path) -> set[tuple[str, str]]:
    """(image, version) pairs on the stable update channel."""
    pairs = set()
    for rj in (site / "update").glob("*/*/release.json"):
        rel = json.loads(rj.read_text())
        if "stable" in rel.get("channels", []):
            pairs.add((rel["image"], rel["version"]))
    return pairs


def listed(site: Path) -> tuple[list[dict], list[dict]]:
    """What the page offers: (one entry per edition, its newest stable; older stable releases)."""
    releases = [json.loads(dj.read_text()) for dj in (site / "download").glob("*/downloads.json")]
    releases.sort(key=lambda r: parse_version(r["version"]), reverse=True)
    stable = _stable(site)
    current = {}
    for r in releases:
        for e in r["images"]:
            if e["image"] not in EDITIONS:  # no longer offered (Core)
                continue
            if (e["image"], r["version"]) in stable and e["image"] not in current:
                current[e["image"]] = {**e, "version": r["version"]}
    shown = {e["version"] for e in current.values()}
    older = [r for r in releases if r["version"] not in shown
             and any((e["image"], r["version"]) in stable and e["image"] in EDITIONS for e in r["images"])]
    return sorted(current.values(), key=lambda e: ORDER.index(e["image"])), older


def vm_images(site: Path) -> list[dict]:
    """The VM-only images (Core) to offer: the newest published one of each."""
    releases = [json.loads(dj.read_text()) for dj in (site / "download").glob("*/downloads.json")]
    releases.sort(key=lambda r: parse_version(r["version"]), reverse=True)
    newest = {}
    for r in releases:
        for e in r["images"]:
            if e["image"] in VM_IMAGES and e["image"] not in newest:
                newest[e["image"]] = {**e, "version": r["version"], "published": r["published"]}
    return [newest[i] for i in VM_IMAGES if i in newest]


def _slug(e: dict) -> str:
    """The card's anchor (``/download/#desktop``), so other pages link to an edition."""
    return e["name"].lower()


SITE_URL = "https://pengyos.catbee.ca"


def latest(site: Path, key_file: str) -> dict:
    """What the page offers, for programs and agents: ``/download/latest.json``.

    The same choice the page makes (per edition, its newest stable release), with
    absolute URLs and the checksums, so "download the newest Desktop ISO and check
    it" needs no HTML parsing."""
    current, _ = listed(site)
    base = f"{SITE_URL}/download/"
    eds = []
    for e in current:
        v = e["version"]
        entry = {"edition": _slug(e), "name": e["name"], "image": e["image"], "version": v,
                 "page": f"{base}#{_slug(e)}",
                 "sha256sums": f"{base}{v}/SHA256SUMS", "sha256sums_signature": f"{base}{v}/SHA256SUMS.sig"}
        if "iso" in e:
            entry["iso"] = {"url": f"{base}{v}/{e['iso']['file']}", "sha256": e["iso"]["sha256"],
                            "size": e["iso"]["size"]}
        entry["disk_image"] = {"url": f"{base}{v}/{e['file']}", "sha256": e["sha256"], "size": e["size"]}
        eds.append(entry)
    return {"about": "The newest stable PengyOS install media, per edition. Write the ISO to a USB stick "
                     "or attach it to a VM as a CD; installing erases the target disk.",
            "public_key": base + key_file, "update_feed": f"{SITE_URL}/update/feed.xml",
            "guide": base, "editions": eds,
            "vm_images": [{"name": e["name"], "image": e["image"], "version": e["version"],
                           "about": "A ready-to-boot disk image for VMs (pengyos-vm run --image URL); "
                                    "not an installer, no updates.",
                           "url": f"{base}{e['version']}/{e['file']}", "sha256": e["sha256"],
                           "size": e["size"], "sha256sums": f"{base}{e['version']}/SHA256SUMS"}
                          for e in vm_images(site)]}


def _older(r: dict) -> str:
    """An older release's line: its files, linked one by one. The web server lists no
    directories, so a link to ``<version>/`` is a 404."""
    v = r["version"]
    links = []
    for e in sorted((e for e in r["images"] if e["image"] in EDITIONS), key=lambda e: ORDER.index(e["image"])):
        f = e["iso"]["file"] if "iso" in e else e["file"]
        links.append(f'<a href="{v}/{f}">{html.escape(e["name"])}</a>')
    links.append(f'<a href="{v}/SHA256SUMS">SHA256SUMS</a>')
    return f'{v} ({r["published"][:10]}): ' + " · ".join(links)


def _line(version: str) -> str:
    """The release line people compare (``26.10``); the build (``26.10.7``) is small print."""
    return version.rsplit(".", 1)[0]


def _stick(raw: int) -> int:
    """The smallest common USB stick size (GB) the image fits on (sticks hold ~93%)."""
    return next(g for g in (4, 8, 16, 32, 64, 128) if g * 10**9 * 0.93 >= raw)


def _mib(n: int) -> str:
    return f"{n / (1 << 30):.1f} GB" if n >= 1 << 30 else f"{n >> 20} MB"


def _an(n: int) -> str:
    return "an" if n == 8 else "a"


def _download(e: dict) -> str:
    """A card's download links: the ISO first when there is one, the .img.xz
    as the legacy alternative (offered beside the ISO for one release)."""
    sums = f'<a href="{e["version"]}/SHA256SUMS">SHA256SUMS</a>'
    if "iso" in e:
        iso = e["iso"]
        stick = _stick(iso["size"])
        return f'''<p><a class="btn" href="{e["version"]}/{iso["file"]}">Download {html.escape(e["name"])} (ISO)</a>
<span class="m">{_mib(iso["size"])} · needs {_an(stick)} {stick} GB+ stick, or a VM's CD drive</span></p>
<p class="m">Legacy: <a href="{e["version"]}/{e["file"]}">disk image (.img.xz)</a>, {_mib(e["size"])}
(<a href="#legacy">how to write it</a>)</p>
<p class="m mono">build {e["version"]} · sha256 {iso["sha256"]} · {sums}</p>'''
    stick = _stick(e["raw_size"])
    return f'''<p><a class="btn" href="{e["version"]}/{e["file"]}">Download {html.escape(e["name"])}</a>
<span class="m">{_mib(e["size"])} download · {_mib(e["raw_size"])} written · needs {_an(stick)} {stick} GB+ stick</span></p>
<p class="m mono">build {e["version"]} · sha256 {e["sha256"]} · {sums}</p>'''


LEGACY_VM = """<h2 id="vm">Or: install in a virtual machine</h2>
<p>There is no ISO yet. Attach the unpacked image to the VM as a <strong>second disk</strong> (not a CD),
start from it, install to the VM's own disk, then remove the image disk. Unpack it first: <code>xz -d
pengyos-…img.xz</code>, or 7-Zip on Windows.</p>
<ul>
<li><strong>Every hypervisor:</strong> <strong>UEFI</strong> firmware (not BIOS), Secure Boot off, a blank disk
of 20 GB or more, 2 GB of memory for the Server, 4 GB for the Desktop. The Desktop needs no 3D: it draws in
software when the VM has none.</li>
<li><strong>Proxmox VE:</strong> BIOS <em>OVMF (UEFI)</em>, an EFI disk with <em>Pre-Enroll keys</em> unticked,
SCSI controller <em>VirtIO SCSI</em>, and for the Desktop, Display <em>VirtIO-GPU</em> (the default display
garbles it for now). Import the image as a disk:
<code>qm disk import &lt;vmid&gt; pengyos-…img &lt;storage&gt;</code>, attach it and put it first in the boot order.</li>
<li><strong>QEMU/KVM, libvirt:</strong> OVMF firmware, virtio disk, network and graphics.
<a href="/docs/vm.html">Step by step</a>.</li>
<li><strong>VirtualBox:</strong> System → <em>Enable EFI</em>. Convert the image:
<code>VBoxManage convertfromraw pengyos-…img pengyos.vdi --format VDI</code>, then attach the
<code>.vdi</code> to the SATA controller.</li>
<li><strong>VMware (ESXi, Workstation) and Hyper-V:</strong> from 26.11.10 on, as Generation 2 (Hyper-V) or
EFI (VMware) VMs with Secure Boot off. Convert the image to <code>.vmdk</code> or <code>.vhdx</code> with
<code>qemu-img convert</code>. Not yet tried on a real VMware or Hyper-V host: tell us how it goes.</li>
</ul>

"""


IMG_WRITE = """<p><strong>From a Linux terminal</strong>, plain <code>dd</code> is not enough: the image has to be unpacked,
and a stick that was used before keeps an old partition table at its far end that some computers refuse to
boot. Run it as <strong>one line</strong>, which does all three steps (clear the stick, write, fix the
partition table). Set <code>DEV</code> to the stick first; check with <code>lsblk</code>, because the
wrong name erases the wrong disk.</p>
<pre>DEV=/dev/sdX
sudo wipefs -a $DEV &amp;&amp; xz -dc pengyos-desktop-{v}-x86_64.img.xz | sudo dd of=$DEV bs=4M conv=fsync status=progress &amp;&amp; sudo sgdisk -e $DEV</pre>"""


def _write_section(v: str, has_iso: bool) -> str:
    """Step 3. With an ISO: write it as it is (any tool, or plain dd), the
    .img.xz kept below as legacy. Without (older releases): the .img.xz steps."""
    if not has_iso:
        return f"""<h2>3. Write it to a USB stick</h2>
<p>The download is a compressed <strong>disk image</strong> (<code>.img.xz</code>), not an ISO. The tools
below write it as it is: no need to unpack it first.</p>
<ul>
<li><strong>Windows, macOS or Linux:</strong> <a href="https://etcher.balena.io/">balenaEtcher</a> or
<a href="https://www.raspberrypi.com/software/">Raspberry Pi Imager</a> (“Use custom”): choose the
downloaded <code>.img.xz</code>, choose the stick, write.</li>
<li><strong>Windows:</strong> <a href="https://rufus.ie/">Rufus</a> works too (write in DD image mode).</li>
<li><strong>Linux:</strong> GNOME Disks → the stick → ⋮ → <em>Restore Disk Image…</em></li>
</ul>
{IMG_WRITE.format(v=v)}
<p class="m">To check the download first: <code>sha256sum -c SHA256SUMS --ignore-missing</code> in the folder
you saved it to.</p>
<p class="warn">If the computer does not list the stick in its boot menu, the stick still carries an old
partition table from earlier use. Delete all its partitions in your disk tool (or run the line above) and
write it again.</p>
"""
    return f"""<h2>3. Write it to a USB stick</h2>
<p>The download is an <strong>ISO</strong>. Write it to the stick as it is: no unpacking, no extra steps.</p>
<ul>
<li><strong>Windows, macOS or Linux:</strong> <a href="https://etcher.balena.io/">balenaEtcher</a> or
<a href="https://www.raspberrypi.com/software/">Raspberry Pi Imager</a> (“Use custom”): choose the ISO,
choose the stick, write.</li>
<li><strong>Windows:</strong> <a href="https://rufus.ie/">Rufus</a> (ISO or DD mode).</li>
<li><strong>Linux:</strong> GNOME Disks → the stick → ⋮ → <em>Restore Disk Image…</em>, or <code>dd</code>
from a terminal:</li>
</ul>
<pre>sudo dd if=pengyos-desktop-{v}-x86_64.iso of=/dev/sdX bs=4M oflag=direct status=progress</pre>
<p>Replace <code>/dev/sdX</code> with the stick (check with <code>lsblk</code>: the wrong name erases the
wrong disk). <code>oflag=direct</code> makes the progress line follow what really reaches the stick, so
when <code>dd</code> finishes the stick is ready to pull.</p>
<p class="m">To check the download first: <code>sha256sum -c SHA256SUMS --ignore-missing</code> in the folder
you saved it to.</p>
<p class="warn">If the computer does not list the stick in its boot menu, delete all the stick's partitions
in your disk tool and write it again.</p>
<details id="legacy"><summary>Legacy: the disk image (<code>.img.xz</code>)</summary>
<p>The <code>.img.xz</code> is the older download, offered beside the ISO for this release only. The
graphical tools above write it as it is (Rufus in DD image mode).</p>
{IMG_WRITE.format(v=v)}
</details>
"""


def _vm_section(has_iso: bool) -> str:
    """The virtual-machine section: the ISO in the VM's CD drive, or (older
    releases) the unpacked image as a second disk."""
    if not has_iso:
        return LEGACY_VM
    return """<h2 id="vm">Or: install in a virtual machine</h2>
<p>Attach the ISO to the VM's <strong>CD/DVD drive</strong>, start the VM from it, install to the VM's own
disk, then remove the ISO.</p>
<ul>
<li><strong>Every hypervisor:</strong> <strong>UEFI</strong> firmware (not BIOS), Secure Boot off, a blank disk
of 20 GB or more, 2 GB of memory for the Server, 4 GB for the Desktop. The Desktop needs no 3D: it draws in
software when the VM has none.</li>
<li><strong>Proxmox VE:</strong> upload the ISO to an ISO storage; BIOS <em>OVMF (UEFI)</em>, an EFI disk with
<em>Pre-Enroll keys</em> unticked, and for the Desktop, Display <em>VirtIO-GPU</em>.</li>
<li><strong>VMware (ESXi, Workstation):</strong> firmware <em>EFI</em>, Secure Boot off.</li>
<li><strong>Hyper-V:</strong> a <em>Generation 2</em> VM, Secure Boot off.</li>
<li><strong>VirtualBox:</strong> System → <em>Enable EFI</em>.</li>
<li><strong>QEMU/KVM, libvirt:</strong> OVMF firmware, virtio disk, network and graphics.
<a href="/docs/vm.html">Step by step</a>.</li>
</ul>

"""


def _vm_images_section(site: Path) -> str:
    """The small print at the foot of the page: Core, for VMs only."""
    rows = vm_images(site)
    if not rows:
        return ""
    items = "\n".join(
        f'<p><strong>{html.escape(e["name"])} {e["version"]}</strong>: {VM_IMAGES[e["image"]][1]}<br>\n'
        f'<a href="{e["version"]}/{e["file"]}">{e["file"]}</a>, {_mib(e["size"])} '
        f'({_mib(e["raw_size"])} unpacked) · <a href="{e["version"]}/SHA256SUMS">SHA256SUMS</a></p>'
        for e in rows)
    first = rows[0]
    return (
        '<h2 id="vm-images">For virtual machines only</h2>\n'
        '<p class="m">Not something to install. To install PengyOS in a VM, use an edition\'s ISO above.</p>\n'
        f'{items}\n'
        f'<pre>pengyos-vm run --image {SITE_URL}/download/{first["version"]}/{first["file"]} -- uname -a</pre>\n'
        '<p class="m">It boots to a serial console with DHCP and SSH, and takes root\'s SSH key as a systemd\n'
        'credential, so <code>pengyos-vm run</code> and <code>pengyos-vm create --ssh-key</code> can log in.\n'
        '<a href="/docs/machines.html#run">Throwaway VMs</a>.</p>\n')


def render_index(site: Path, key_file: str) -> str:
    current, past = listed(site)
    if not current:
        cards = "<p>No images published yet.</p>"
    else:
        cards = "\n".join(
            f'''<div class="card" id="{_slug(e)}"><h3>{html.escape(e["name"])} <span class="v">{_line(e["version"])}</span></h3>
<p>{EDITIONS[e["image"]][1]}</p>
{_download(e)}</div>''' for e in current)
    older = "".join(f'<li>{_older(r)}</li>' for r in past)
    v = current[0]["version"] if current else "YY.MM.N"
    has_iso = bool(current) and all("iso" in e for e in current)
    write_html, vm_html = _write_section(v, has_iso), _vm_section(has_iso)
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Download PengyOS</title>
<link rel="icon" type="image/png" href="/favicon.png">
<style>
body {{ font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif; color: #1f2328;
  background: #fff; max-width: 820px; margin: 0 auto; padding: 32px 16px 64px; line-height: 1.6; }}
a {{ color: #0f766e; }} header {{ display: flex; align-items: center; gap: 14px; }}
header img {{ width: 64px; height: 64px; }} h1 {{ font-size: 1.7rem; margin: 0; }}
h2 {{ font-size: 1.25rem; margin: 36px 0 8px; border-top: 1px solid #d0d7de; padding-top: 24px; }}
.lead {{ color: #656d76; }} .card {{ border: 1px solid #d0d7de; border-radius: 8px; padding: 14px 18px; margin: 12px 0; background: #f6f8fa; }}
.card h3 {{ margin: 0 0 4px; font-size: 1.1rem; }} .card p {{ margin: 6px 0; }} .v {{ color: #656d76; font-weight: 400; }}
.btn {{ display: inline-block; background: #0f766e; color: #fff; padding: 6px 14px; border-radius: 6px; font-weight: 600; text-decoration: none; margin-right: 10px; }}
.m {{ color: #656d76; font-size: .85rem; }} .mono {{ font-family: monospace; font-size: .75rem; word-break: break-all; }}
pre {{ background: #f0f2f4; padding: 10px 14px; border-radius: 6px; overflow-x: auto; font-size: .85rem; }}
code {{ font-size: .9em; }} .warn {{ border-left: 4px solid #9a6700; background: #fff8c5; padding: 8px 14px; border-radius: 4px; }}
li {{ margin: 4px 0; }}
{sitechrome.CSS}
</style></head><body>
{sitechrome.nav("/download/")}
<h1>Download PengyOS</h1>
<p class="lead">PengyOS is early, unfinished software. Try it on a spare computer or disk first —
installing <strong>erases the whole disk</strong> you install to.</p>

<h2>1. Pick an edition</h2>
{cards}
<p class="m">Each edition is updated on its own, and each image here is the newest for its edition: a fix
that only touches the Desktop does not make a new Server, so build numbers can differ.</p>
<p class="m">Each release lists its images in a SHA256SUMS file, signed by the PengyOS release key
(<code>SHA256SUMS.sig</code> beside it; <a href="{key_file}">public key</a>). Installed machines get
updates from <a href="/update/">the update feed</a>.</p>
{f'<div class="m">Older releases: <ul>{older}</ul></div>' if older else ''}

<h2>2. What you need</h2>
<ul>
<li>A 64-bit PC (x86-64) that starts in <strong>UEFI</strong> mode — anything from the last ten years.</li>
<li><strong>Secure Boot turned off</strong> in the firmware settings. PengyOS is not signed for Secure Boot yet.</li>
<li>A USB stick at least as big as the edition says (everything on it is replaced).</li>
<li>For installing: a disk of 20 GB or more that may be erased.</li>
</ul>

{write_html}
<h2>4. Start from the stick</h2>
<ol>
<li>Plug the stick in and switch the computer on.</li>
<li>Open the one-time boot menu straight away — usually <kbd>F12</kbd> (Dell, Lenovo, Acer),
<kbd>F11</kbd> (MSI, ASRock), <kbd>F8</kbd> (ASUS), <kbd>F9</kbd> (HP), <kbd>Esc</kbd> or <kbd>F7</kbd>
on others — and pick the entry that starts with <strong>UEFI</strong> and names the stick.</li>
<li><strong>Desktop</strong> starts a live desktop: try it, then click <strong>Install PengyOS</strong>,
pick the disk, choose a computer name, user name and password, and restart when it says so (take the stick
out). <strong>Server</strong> shows its installer on screen and asks the same questions.</li>
</ol>

{vm_html}<h2>5. After installing</h2>
<p>PengyOS checks for updates every day. On the Desktop, <strong>PengyOS Updates</strong> tells you when one
is ready (you choose whether and when); on a Server, <code>sudo pengyos-update apply</code> installs it.
An update goes into a second system slot and only becomes the default once it has started cleanly —
if it does not, the computer goes back to the previous version by itself.</p>
<p class="m">What to do on it next: <a href="/docs/apps.html">the apps and tools it comes with</a>,
<a href="/docs/how-it-works.html">how PengyOS works</a>, <a href="/docs/recipes/">recipes</a>. For programs:
<a href="latest.json">latest.json</a> lists these downloads with their checksums.</p>
{_vm_images_section(site)}</body></html>
"""


def refresh_index(site: Path) -> Path | None:
    """Rewrite index.html after a promotion, with the key file download-publish left there."""
    keys = sorted((site / "download").glob("pengyos-release-*.pub"))
    return write_index(site, key_file=keys[-1].name) if keys else None


def write_index(site: Path, key_file: str) -> Path:
    out = site / "download" / "index.html"
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_name("index.html.new")
    tmp.write_text(render_index(site, key_file), encoding="utf-8")
    os.replace(tmp, out)
    lj = out.with_name("latest.json")
    tmp = lj.with_name("latest.json.new")
    tmp.write_text(json.dumps(latest(site, key_file), indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, lj)
    return out
