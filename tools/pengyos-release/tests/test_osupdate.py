"""The public update feed: publish (signed), promote, feed + index."""

from __future__ import annotations

import hashlib
import json
import xml.etree.ElementTree as ET

import pytest

from pengyos_release.cli import main
from pengyos_release.osupdate import (
    NS,
    UpdatePublishError,
    promote,
    publish_update,
    render_feed,
    sign_bytes,
    write_feed,
)

crypto = pytest.importorskip("cryptography")
from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import (  # noqa: E402
    Ed25519PrivateKey,
    Ed25519PublicKey,
)

ATOM = "http://www.w3.org/2005/Atom"


@pytest.fixture
def key(tmp_path):
    k = Ed25519PrivateKey.from_private_bytes(bytes(range(32)))
    pub = k.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    keyid = hashlib.sha256(pub).hexdigest()
    path = tmp_path / "release.key"
    path.write_text(f"pengyos-key-v1 ed25519 {keyid} {bytes(range(32)).hex()}\n")
    return path, pub, keyid


def make_build(root, version="26.09.1", image="pengyos-desktop"):
    (root / "target/usr/lib").mkdir(parents=True)
    (root / "target/usr/lib/os-release").write_text(
        f'NAME="PengyOS"\nPRETTY_NAME="PengyOS Desktop 26.09"\nVARIANT="Desktop"\nIMAGE_ID={image}\n'
        f'IMAGE_VERSION="{version}"\nBUILD_ID="abc123"\n')
    pl = root / "images/payload"
    pl.mkdir(parents=True)
    rootfs = b"zstd-compressed-rootfs"
    (pl / "rootfs.ext4.zst").write_bytes(rootfs)
    (root / "images/bzImage").write_bytes(b"kernel")
    (pl / "manifest.json").write_text(json.dumps({
        "format": "pengyos-layout-1", "version": version, "build": "abc123",
        "files": {"rootfs": {"file": "rootfs.ext4.zst", "sha256": hashlib.sha256(rootfs).hexdigest(),
                             "raw_size": 1024, "raw_sha256": "ab" * 32}}}))
    return root


def test_sign_bytes_is_pengyos_sig_v1(key):
    path, pub, keyid = key
    blob = sign_bytes(b"hello", path)
    head, _, sig = blob.partition(b"\n")
    digest = hashlib.sha256(b"hello").digest()
    assert head.decode() == f"pengyos-sig-v1 1 ed25519 {keyid} sha256 {digest.hex()}"
    Ed25519PublicKey.from_public_bytes(pub).verify(sig, digest)  # raises if bad


def test_sign_rejects_mismatched_keyid(tmp_path):
    p = tmp_path / "bad.key"
    p.write_text(f"pengyos-key-v1 ed25519 {'00' * 32} {bytes(range(32)).hex()}\n")
    with pytest.raises(UpdatePublishError, match="key id"):
        sign_bytes(b"x", p)


def test_publish_promote_and_feed(tmp_path, key):
    path, pub, _ = key
    build = make_build(tmp_path / "out")
    site = tmp_path / "site"
    p = publish_update(build, site, path, channel="testing", notes="First update.\n\nSecond para.")
    d = site / "update/pengyos-desktop/26.09.1"
    assert p.path == d
    assert {f.name for f in d.iterdir()} == {"rootfs.ext4.zst", "bzImage", "manifest.json",
                                            "manifest.json.sig", "release.json"}
    data = (d / "manifest.json").read_bytes()
    man = json.loads(data)
    assert man["format"] == "pengyos-update-1" and man["image"] == "pengyos-desktop"
    assert man["name"] == "PengyOS Desktop"
    assert man["files"]["kernel"]["sha256"] == hashlib.sha256(b"kernel").hexdigest()
    assert man["files"]["rootfs"]["raw_size"] == 1024
    sig = (d / "manifest.json.sig").read_bytes().partition(b"\n")[2]
    Ed25519PublicKey.from_public_bytes(pub).verify(sig, hashlib.sha256(data).digest())

    with pytest.raises(UpdatePublishError, match="already published"):
        publish_update(build, site, path)

    root = ET.fromstring(render_feed(site))
    (entry,) = root.findall(f"{{{ATOM}}}entry")
    assert entry.findtext(f"{{{NS}}}image") == "pengyos-desktop"
    assert entry.findtext(f"{{{NS}}}version") == "26.09.1"
    assert [c.text for c in entry.findall(f"{{{NS}}}channel")] == ["testing"]
    assert entry.findtext(f"{{{NS}}}manifest") == "pengyos-desktop/26.09.1/manifest.json"
    assert entry.findtext(f"{{{NS}}}notes") == "First update.\n\nSecond para."

    promote(site, "pengyos-desktop", "26.09.1", "stable")
    root = ET.fromstring(render_feed(site))
    assert [c.text for c in root.iter(f"{{{NS}}}channel")] == ["testing", "stable"]
    written = write_feed(site)
    assert [w.name for w in written] == ["feed.xml", "index.html"]
    assert "Second para." in (site / "update/index.html").read_text()


def test_publish_refuses_payload_version_mismatch(tmp_path, key):
    build = make_build(tmp_path / "out")
    m = json.loads((build / "images/payload/manifest.json").read_text())
    m["version"] = "26.09.0"
    (build / "images/payload/manifest.json").write_text(json.dumps(m))
    with pytest.raises(UpdatePublishError, match="rebuild"):
        publish_update(build, tmp_path / "site", key[0])


def test_cli_update_publish(tmp_path, key, capsys):
    build = make_build(tmp_path / "out")
    rc = main(["update-publish", "--build", str(build), "--site", str(tmp_path / "site"),
               "--key", str(key[0]), "--json"])
    assert rc == 0
    assert json.loads(capsys.readouterr().out)["version"] == "26.09.1"
    assert (tmp_path / "site/update/feed.xml").is_file()
    rc = main(["update-promote", "--site", str(tmp_path / "site"), "--image", "pengyos-desktop",
               "--release", "26.09.1", "--channel", "stable"])
    assert rc == 0


def test_download_publish(tmp_path, key):
    from pengyos_release.downloads import publish_downloads, _stick

    def build(name, image, img_name, variant):
        b = make_build(tmp_path / name, image=image)
        (b / "target/usr/lib/os-release").write_text(
            f'NAME="PengyOS"\nVARIANT="{variant}"\nIMAGE_ID={image}\nIMAGE_VERSION="26.09.1"\nBUILD_ID="x"\n')
        (b / "images" / img_name).write_bytes(b"disk image " * 100)
        return b
    desk = build("d", "pengyos-desktop", "pengyos-desktop-x86_64-installer.img", "Desktop")
    (desk / "images/pengyos-desktop-x86_64.img").write_bytes(b"live only")
    core = build("c", "pengyos-core", "pengyos-core-x86_64.img", "Core")
    site = tmp_path / "site"
    dest = publish_downloads([core, desk], site, key[0])   # Core: a VM image, not an edition
    listing = json.loads((dest / "downloads.json").read_text())
    assert [e["image"] for e in listing["images"]] == ["pengyos-desktop", "pengyos-core"]
    assert [e["kind"] for e in listing["images"]] == ["installer", "vm"]
    assert "pengyos-core-26.09.1-x86_64.img.xz" in (dest / "SHA256SUMS").read_text()
    page = (site / "download/index.html").read_text()
    # Core is offered at once (it has no channel), in its own section, never as a card
    assert 'id="vm-images"' in page and 'id="core"' not in page
    assert page.index('id="vm-images"') > page.index("5. After installing")
    assert "pengyos-vm run --image https://pengyos.catbee.ca/download/26.09.1/pengyos-core-26.09.1-x86_64.img.xz" in page
    vm = json.loads((site / "download/latest.json").read_text())["vm_images"]
    assert [(v["name"], v["version"]) for v in vm] == [("Core", "26.09.1")]
    assert vm[0]["url"].endswith("/26.09.1/pengyos-core-26.09.1-x86_64.img.xz")
    dest = publish_downloads([desk], site, key[0])     # a later publish keeps Core in the listing
    listing = json.loads((dest / "downloads.json").read_text())
    assert [e["image"] for e in listing["images"]] == ["pengyos-desktop", "pengyos-core"]
    import lzma
    assert lzma.decompress((dest / "pengyos-desktop-26.09.1-x86_64.img.xz").read_bytes()) == b"disk image " * 100
    sums = (dest / "SHA256SUMS").read_text()
    sig = (dest / "SHA256SUMS.sig").read_bytes().partition(b"\n")[2]
    Ed25519PublicKey.from_public_bytes(key[1]).verify(sig, hashlib.sha256(sums.encode()).digest())
    page = (site / "download/index.html").read_text()
    assert "Secure Boot" in page
    assert "pengyos-desktop-26.09.1-x86_64.img.xz" not in page  # testing until promoted
    publish_update(desk, site, key[0], channel="testing")
    promote(site, "pengyos-desktop", "26.09.1", "stable")
    from pengyos_release.downloads import refresh_index
    refresh_index(site)
    page = (site / "download/index.html").read_text()
    assert "26.09.1/pengyos-desktop-26.09.1-x86_64.img.xz" in page
    cards = page[page.index("1. Pick an edition"):page.index("2. What you need")]
    assert "pengyos-core" not in cards and "Core" not in cards
    assert list((site / "download").glob("pengyos-release-*.pub"))
    assert _stick(6 * 10**9) == 8 and _stick(1_400_000_000) == 4
    # a mixed-version set is refused
    other = build("s", "pengyos-server", "pengyos-server-x86_64-installer.img", "Server")
    (other / "target/usr/lib/os-release").write_text('IMAGE_ID=pengyos-server\nIMAGE_VERSION="26.09.2"\n')
    with pytest.raises(UpdatePublishError, match="one release at a time"):
        publish_downloads([desk, other], site, key[0])


def test_download_page_lists_newest_stable_per_edition(tmp_path, key):
    """A testing release stays off the page; each edition shows its own newest stable."""
    from pengyos_release.downloads import publish_downloads

    site = tmp_path / "site"

    def release(image, version, channel):
        b = make_build(tmp_path / f"{image}-{version}", version=version, image=image)
        (b / "images" / f"{image}-x86_64-installer.img").write_bytes(b"img")
        publish_update(b, site, key[0], channel="testing")
        if channel == "stable":
            promote(site, image, version, "stable")
        publish_downloads([b], site, key[0])

    release("pengyos-server", "26.09.1", "stable")
    release("pengyos-desktop", "26.09.1", "stable")
    release("pengyos-desktop", "26.09.2", "testing")
    page = (site / "download/index.html").read_text()
    assert "26.09.1/pengyos-desktop-26.09.1-x86_64.img.xz" in page
    assert "26.09.2" not in page
    assert "26.09.1/pengyos-server-26.09.1-x86_64.img.xz" in page

    assert main(["update-promote", "--site", str(site), "--image", "pengyos-desktop",
                 "--release", "26.09.2", "--channel", "stable"]) == 0
    page = (site / "download/index.html").read_text()
    assert "26.09.2/pengyos-desktop-26.09.2-x86_64.img.xz" in page
    assert "26.09.1/pengyos-server-26.09.1-x86_64.img.xz" in page  # Server keeps its own newest
    assert "26.09.1/pengyos-desktop-26.09.1-x86_64.img.xz" not in page
    # both cards lead with the release line; the build is small print
    assert page.count('<span class="v">26.09</span>') == 2
    assert "build 26.09.2" in page and "build 26.09.1" in page


def test_core_published_earlier_is_kept_but_never_an_edition_card(tmp_path, key):
    """A Core in a release's downloads.json is the VM image: it is not one of the
    edition cards, and republishing that version keeps it in the sums."""
    from pengyos_release.downloads import listed, publish_downloads
    site = tmp_path / "site"
    old = site / "download" / "26.09.1"
    old.mkdir(parents=True)
    (old / "downloads.json").write_text(json.dumps({"version": "26.09.1", "published": "x", "images": [
        {"image": "pengyos-desktop", "name": "Desktop", "file": "pengyos-desktop-26.09.1-x86_64.img.xz",
         "size": 1, "raw_size": 1, "sha256": "a", "kind": "installer", "build": "x"},
        {"image": "pengyos-core", "name": "Core", "file": "pengyos-core-26.09.1-x86_64.img.xz",
         "size": 1, "raw_size": 1, "sha256": "b", "kind": "disk", "build": "x"}]}))
    rel = site / "update" / "pengyos-desktop" / "26.09.1"
    rel.mkdir(parents=True)
    (rel / "release.json").write_text(json.dumps(
        {"image": "pengyos-desktop", "version": "26.09.1", "channels": ["stable"]}))
    current, older = listed(site)
    assert [e["image"] for e in current] == ["pengyos-desktop"] and older == []
    b = make_build(tmp_path / "d", image="pengyos-desktop")
    (b / "target/usr/lib/os-release").write_text(
        'IMAGE_ID=pengyos-desktop\nIMAGE_VERSION="26.09.1"\nBUILD_ID="x"\n')
    (b / "images/pengyos-desktop-x86_64-installer.img").write_bytes(b"x" * 10)
    dest = publish_downloads([b], site, key[0], force=True)
    assert "pengyos-core-26.09.1-x86_64.img.xz" in (dest / "SHA256SUMS").read_text()
    from pengyos_release.downloads import vm_images
    assert [e["version"] for e in vm_images(site)] == ["26.09.1"]


def test_iso_page_puts_the_iso_first_and_the_img_as_legacy():
    from pengyos_release.downloads import _download, _write_section, _vm_section
    e = {"image": "pengyos-server", "name": "Server", "version": "26.11.11",
         "file": "pengyos-server-26.11.11-x86_64.img.xz", "size": 500 << 20, "raw_size": 2 << 30,
         "sha256": "a" * 64, "iso": {"file": "pengyos-server-26.11.11-x86_64.iso",
                                     "size": 900 << 20, "sha256": "b" * 64}}
    card = _download(e)
    assert card.index("x86_64.iso") < card.index(".img.xz")
    assert "Legacy" in card and "b" * 64 in card
    write = _write_section("26.11.11", True)
    assert "of=/dev/sdX bs=4M oflag=direct status=progress" in write
    assert write.index(".iso") < write.index('id="legacy"') < write.index("sgdisk -e")
    assert "CD/DVD drive" in _vm_section(True)
    old = {k: v for k, v in e.items() if k != "iso"}
    assert "Legacy" not in _download(old)
    assert "sgdisk -e" in _write_section("26.11.11", False) and "second disk" in _vm_section(False)


# --- --also-publish-as: one build, two image ids, one copy of the bytes ---------

def test_also_publish_as_writes_a_hardlinked_pair(tmp_path, key):
    path, pub, _ = key
    build = make_build(tmp_path / "out")
    site = tmp_path / "site"
    p = publish_update(build, site, path, channel="testing",
                       notes="Same bytes, two ids.", also_as=["pengyos-desktop-nvidia"])

    primary = site / "update/pengyos-desktop/26.09.1"
    paired = site / "update/pengyos-desktop-nvidia/26.09.1"
    assert p.path == primary
    assert [x.image for x in p.also] == ["pengyos-desktop-nvidia"]
    assert p.also[0].path == paired

    # same files in both, and the blobs are the SAME inode (no second copy)
    for name in ("rootfs.ext4.zst", "bzImage"):
        a, b = (primary / name).stat(), (paired / name).stat()
        assert (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino), name

    # manifests differ only by the image id; each is signed over its own bytes
    for d, image in ((primary, "pengyos-desktop"), (paired, "pengyos-desktop-nvidia")):
        data = (d / "manifest.json").read_bytes()
        man = json.loads(data)
        assert man["image"] == image
        assert man["version"] == "26.09.1"
        assert man["name"] == "PengyOS Desktop"          # hardware-agnostic, not "NVIDIA"
        assert man["files"]["rootfs"]["raw_sha256"] == "ab" * 32
        sig = (d / "manifest.json.sig").read_bytes().partition(b"\n")[2]
        Ed25519PublicKey.from_public_bytes(pub).verify(sig, hashlib.sha256(data).digest())

    # release.json records the relationship, so a site check can verify the pair later
    assert json.loads((primary / "release.json").read_text())["also_published_as"] == [
        "pengyos-desktop-nvidia"]
    assert json.loads((paired / "release.json").read_text())["also_of"] == "pengyos-desktop"

    images = {e.findtext(f"{{{NS}}}image") for e in ET.fromstring(
        render_feed(site)).findall(f"{{{ATOM}}}entry")}
    assert images == {"pengyos-desktop", "pengyos-desktop-nvidia"}

    # a second publish of the same version must refuse for EITHER id
    with pytest.raises(UpdatePublishError, match="already published"):
        publish_update(build, site, path, also_as=["pengyos-desktop-nvidia"])


def test_also_publish_as_rejects_bad_ids(tmp_path, key):
    path, _, _ = key
    build = make_build(tmp_path / "out")
    site = tmp_path / "site"
    with pytest.raises(UpdatePublishError, match="expected an image id"):
        publish_update(build, site, path, also_as=["desktop-nvidia"])
    with pytest.raises(UpdatePublishError, match="the image itself"):
        publish_update(build, site, path, also_as=["pengyos-desktop"])
    with pytest.raises(UpdatePublishError, match="repeated"):
        publish_update(build, site, path,
                       also_as=["pengyos-desktop-nvidia", "pengyos-desktop-nvidia"])
    assert not (site / "update").exists()          # nothing half written


def test_cli_also_publish_as_json(tmp_path, key, capsys):
    path, _, _ = key
    build = make_build(tmp_path / "out")
    site = tmp_path / "site"
    assert main(["update-publish", "--build", str(build), "--site", str(site),
                 "--key", str(path), "--notes", "Pair.", "--json",
                 "--also-publish-as", "pengyos-desktop-nvidia"]) == 0
    out = json.loads(capsys.readouterr().out)
    assert out["image"] == "pengyos-desktop"
    assert [e["image"] for e in out["also"]] == ["pengyos-desktop-nvidia"]


def test_generated_pages_carry_the_site_nav_and_group_alias_releases(tmp_path, key):
    """/download/ and /update/ link back to the rest of the site, and the update page
    shows a release published under two feed ids (the -nvidia alias) once."""
    from pengyos_release.downloads import publish_downloads, latest
    site = tmp_path / "site"
    for image in ("pengyos-desktop", "pengyos-desktop-nvidia"):
        b = make_build(tmp_path / image, image=image)
        publish_update(b, site, key[0], channel="testing")
        promote(site, image, "26.09.1", "stable")
    write_feed(site)
    page = (site / "update/index.html").read_text()
    assert '<nav class="site"' in page and 'href="/docs/"' in page and 'aria-current="page"' in page
    assert page.count("<article") == 1, "one card per release, not one per feed id"
    assert 'id="pengyos-desktop-26.09.1"' in page and 'id="pengyos-desktop-nvidia-26.09.1"' in page
    assert "pengyos-desktop-nvidia/26.09.1/manifest.json" in page
    assert page.count('class="b stable"') == 2  # the release's badge, and the one in the lead
    assert '<span class="b testing">testing</span>\nfirst' in page
    feed = (site / "update/feed.xml").read_text()
    assert feed.count("<entry>") == 2, "machines still find both feed ids"

    desk = make_build(tmp_path / "dl", image="pengyos-desktop")
    (desk / "images/pengyos-desktop-x86_64-installer.img").write_bytes(b"img")
    publish_downloads([desk], site, key[0])
    dl = (site / "download/index.html").read_text()
    assert '<nav class="site"' in dl and 'id="desktop"' in dl
    lj = json.loads((site / "download/latest.json").read_text())
    (d,) = lj["editions"]
    assert d["edition"] == "desktop" and d["version"] == "26.09.1"
    assert d["disk_image"]["url"].startswith("https://pengyos.catbee.ca/download/26.09.1/")
    assert d["sha256sums"].endswith("26.09.1/SHA256SUMS")
    assert lj == json.loads(json.dumps(latest(site, lj["public_key"].rsplit("/", 1)[1])))


def test_older_releases_link_their_files_not_their_folder(tmp_path, key):
    """The site lists no directories: an older release links its media and sums."""
    from pengyos_release.downloads import publish_downloads
    site = tmp_path / "site"
    for v in ("26.09.1", "26.09.2"):
        b = make_build(tmp_path / v, version=v, image="pengyos-desktop")
        (b / "images/pengyos-desktop-x86_64-installer.img").write_bytes(b"img")
        publish_update(b, site, key[0], channel="testing")
        promote(site, "pengyos-desktop", v, "stable")
        publish_downloads([b], site, key[0])
    page = (site / "download/index.html").read_text()
    assert 'href="26.09.1/"' not in page
    assert '<a href="26.09.1/pengyos-desktop-26.09.1-x86_64.img.xz">Desktop</a>' in page
    assert '<a href="26.09.1/SHA256SUMS">SHA256SUMS</a>' in page
