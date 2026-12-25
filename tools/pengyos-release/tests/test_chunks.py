"""Content-defined chunk publishing, hardlink pairing, and prune GC."""

from __future__ import annotations

import hashlib
import json
import random
from pathlib import Path

import pytest

from pengyos_release.chunks import (
    BLOCK_SIZE,
    CHUNKS_FORMAT,
    CHUNKS_INDEX_FILE,
    gc_chunks,
    zstd_compress,
    zstd_decompress,
)
from pengyos_release.osupdate import promote, publish_update
from pengyos_release.prune import apply as prune_apply, plan as prune_plan

pytest.importorskip("cryptography")
from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import (  # noqa: E402
    Ed25519PrivateKey,
    Ed25519PublicKey,
)


@pytest.fixture
def key(tmp_path):
    k = Ed25519PrivateKey.from_private_bytes(bytes(range(32)))
    pub = k.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    keyid = hashlib.sha256(pub).hexdigest()
    path = tmp_path / "release.key"
    path.write_text(f"pengyos-key-v1 ed25519 {keyid} {bytes(range(32)).hex()}\n")
    return path, pub, keyid


def _make_blocks(seed: int, count: int) -> bytes:
    rng = random.Random(seed)
    return rng.randbytes(count * BLOCK_SIZE)


def _make_real_build(root: Path, raw_image: bytes, version: str,
                     image: str = "pengyos-desktop", with_raw_ext2: bool = True) -> Path:
    (root / "target/usr/lib").mkdir(parents=True)
    (root / "target/usr/lib/os-release").write_text(
        f'NAME="PengyOS"\nPRETTY_NAME="PengyOS Desktop"\nVARIANT="Desktop"\n'
        f'IMAGE_ID={image}\nIMAGE_VERSION="{version}"\nBUILD_ID="deadbeef"\n'
    )
    pl = root / "images/payload"
    pl.mkdir(parents=True)
    zst = zstd_compress(raw_image, level=3)
    (pl / "rootfs.ext4.zst").write_bytes(zst)
    if with_raw_ext2:
        (root / "images/rootfs.ext2").write_bytes(raw_image)
    (root / "images/bzImage").write_bytes(b"kernel-" + version.encode())
    (pl / "manifest.json").write_text(json.dumps({
        "format": "pengyos-layout-1",
        "version": version,
        "build": "deadbeef",
        "files": {
            "rootfs": {
                "file": "rootfs.ext4.zst",
                "sha256": hashlib.sha256(zst).hexdigest(),
                "raw_size": len(raw_image),
                "raw_sha256": hashlib.sha256(raw_image).hexdigest(),
            }
        },
    }))
    return root


def test_publish_generates_chunks_index_and_hardlinks_pair(tmp_path, key):
    key_path, pub, _ = key
    raw = _make_blocks(1, 300) + bytes(64 * BLOCK_SIZE) + _make_blocks(2, 200)
    build = _make_real_build(tmp_path / "out", raw, "26.12.50", with_raw_ext2=False)
    site = tmp_path / "site"

    pub_res = publish_update(
        build, site, key_path, channel="testing",
        notes="Chunked release.", also_as=["pengyos-desktop-nvidia"],
    )
    primary = pub_res.path
    paired = pub_res.also[0].path

    idx_path = primary / CHUNKS_INDEX_FILE
    assert idx_path.is_file()
    assert (idx_path.stat().st_mode & 0o777) == 0o644
    # Hard-linked to paired alias directory
    a, b = idx_path.stat(), (paired / CHUNKS_INDEX_FILE).stat()
    assert (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino)

    # Signed manifest includes rootfs_chunks matching the file
    for d in (primary, paired):
        data = (d / "manifest.json").read_bytes()
        sig = (d / "manifest.json.sig").read_bytes().partition(b"\n")[2]
        Ed25519PublicKey.from_public_bytes(pub).verify(sig, hashlib.sha256(data).digest())
        man = json.loads(data)
        ref = man["files"]["rootfs_chunks"]
        assert ref["file"] == CHUNKS_INDEX_FILE
        assert ref["size"] == idx_path.stat().st_size
        assert ref["sha256"] == hashlib.sha256(idx_path.read_bytes()).hexdigest()

    # Reassembling every chunk reproduces raw byte-for-byte
    doc = json.loads(zstd_decompress(idx_path.read_bytes()))
    assert doc["format"] == CHUNKS_FORMAT
    assert doc["raw_size"] == len(raw)
    assert doc["raw_sha256"] == hashlib.sha256(raw).hexdigest()
    assert doc["store"] == "../../chunks/"

    store = site / "update/chunks"
    reassembled = bytearray()
    for digest, rlen, zlen in doc["chunks"]:
        blob = store / digest[:2] / f"{digest}.zst"
        assert blob.is_file()
        assert (blob.stat().st_mode & 0o777) == 0o644
        assert blob.stat().st_size == zlen
        part = zstd_decompress(blob.read_bytes())
        assert len(part) == rlen
        assert hashlib.sha256(part).hexdigest() == digest
        reassembled.extend(part)
    assert bytes(reassembled) == raw


def test_publish_deduplicates_shifted_blocks_across_versions(tmp_path, key):
    key_path, _, _ = key
    site = tmp_path / "site"

    head = _make_blocks(10, 40)
    body = _make_blocks(20, 400)
    tail = _make_blocks(30, 120)
    raw_v1 = head + body + tail
    # Shift body by +3 ext4 blocks and mutate header (simulates kernel/package churn)
    raw_v2 = _make_blocks(11, 43) + body + tail

    b1 = _make_real_build(tmp_path / "b1", raw_v1, "26.12.50", with_raw_ext2=True)
    b2 = _make_real_build(tmp_path / "b2", raw_v2, "26.12.51", with_raw_ext2=True)

    publish_update(b1, site, key_path, channel="testing")
    idx1 = json.loads(zstd_decompress((site / "update/pengyos-desktop/26.12.50" / CHUNKS_INDEX_FILE).read_bytes()))
    digests1 = {c[0] for c in idx1["chunks"]}

    publish_update(b2, site, key_path, channel="testing")
    idx2 = json.loads(zstd_decompress((site / "update/pengyos-desktop/26.12.51" / CHUNKS_INDEX_FILE).read_bytes()))
    digests2 = {c[0] for c in idx2["chunks"]}

    reused = digests1 & digests2
    # Almost the entire body+tail (~520 of 563 blocks) should be reused despite the +3 block shift
    assert len(reused) / len(digests2) > 0.70


def test_prune_gc_deletes_only_unreferenced_chunks(tmp_path, key):
    key_path, _, _ = key
    site = tmp_path / "site"

    shared = _make_blocks(100, 320)
    v1_raw = _make_blocks(101, 160) + shared
    v2_raw = _make_blocks(102, 160) + shared
    v3_raw = _make_blocks(103, 160) + shared

    for ver, raw, is_stable in (
        ("26.12.1", v1_raw, False),
        ("26.12.2", v2_raw, True),
        ("26.12.3", v3_raw, False),
    ):
        b = _make_real_build(tmp_path / ver, raw, ver)
        publish_update(b, site, key_path, channel="testing")
        if is_stable:
            promote(site, "pengyos-desktop", ver, "stable")

    # Plan must ignore update/chunks/ and prune only 26.12.1 (testing behind stable 26.12.2)
    p = prune_plan(site)
    assert "chunks" not in p.kept and "chunks" not in p.pruned
    assert p.pruned == {"pengyos-desktop": ["26.12.1"]}
    assert p.kept == {"pengyos-desktop": ["26.12.2", "26.12.3"]}

    def _digests(ver: str) -> set[str]:
        idx = site / "update/pengyos-desktop" / ver / CHUNKS_INDEX_FILE
        return {c[0] for c in json.loads(zstd_decompress(idx.read_bytes()))["chunks"]}

    d1, d2, d3 = _digests("26.12.1"), _digests("26.12.2"), _digests("26.12.3")
    only_v1 = d1 - d2 - d3
    still_needed = d2 | d3
    assert only_v1, "v1 must have unique chunks to verify GC"
    assert d1 & still_needed, "v1 must share chunks with v2/v3 to verify shared chunks stay"

    prune_apply(site, p)

    store = site / "update/chunks"
    for h in only_v1:
        assert not (store / h[:2] / f"{h}.zst").exists()
    for h in still_needed:
        assert (store / h[:2] / f"{h}.zst").is_file()

    # Running gc_chunks again is a no-op
    assert gc_chunks(site) == []
