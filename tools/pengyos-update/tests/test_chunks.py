"""Content-defined chunked delta updates: end-to-end HTTP, verification, and fallback."""

from __future__ import annotations

import hashlib
import http.server
import json
import random
import shutil
import socketserver
import threading
import zlib
from pathlib import Path

import pytest

from pengyos_update import cli
from pengyos_update.chunks import (
    BLOCK_SIZE,
    CHUNKS_FORMAT,
    CUT_MASK,
    MAX_BLOCKS,
    MIN_BLOCKS,
    ChunkEntry,
    DeltaFallbackError,
    download_missing_chunks,
    parse_chunk_index,
    scan_local_slot,
    write_slot_from_chunks,
    zstd_decompress,
)
from pengyos_update.release import UpdateError, parse_manifest

pytest.importorskip("cryptography")
from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402

needs_tools = pytest.mark.skipif(
    shutil.which("openssl") is None or shutil.which("curl") is None,
    reason="needs openssl and curl CLIs",
)
_ORIG_WRITE_SLOT = cli.write_slot


def _zstd_compress(data: bytes, level: int = 3) -> bytes:
    try:
        from compression import zstd as _zstd
        return _zstd.compress(data, level=level)
    except ImportError:
        import subprocess
        r = subprocess.run(["zstd", f"-{level}", "-q", "-c"], input=data, capture_output=True, check=True)
        return r.stdout


def _chunk_bytes(raw: bytes) -> list[tuple[str, bytes]]:
    """Reference CDC chunker matching pengyos-release's 4 KiB-aligned algorithm."""
    out: list[tuple[str, bytes]] = []
    mv = memoryview(raw)
    pos, n = 0, len(mv)
    zero_prefix = b"\x00" * 8
    while n - pos > MIN_BLOCKS * BLOCK_SIZE:
        max_b = min(MAX_BLOCKS, (n - pos) // BLOCK_SIZE)
        cut = max_b
        for b in range(MIN_BLOCKS, max_b):
            o = pos + b * BLOCK_SIZE
            if (zlib.crc32(mv[o : o + 128]) & CUT_MASK) == 0 and mv[o : o + 8] != zero_prefix:
                cut = b
                break
        clen = cut * BLOCK_SIZE
        chunk = bytes(mv[pos : pos + clen])
        out.append((hashlib.sha256(chunk).hexdigest(), chunk))
        pos += clen
        if cut == max_b and n - pos > 0 and n - pos < MIN_BLOCKS * BLOCK_SIZE:
            break
    if pos < n:
        chunk = bytes(mv[pos:n])
        out.append((hashlib.sha256(chunk).hexdigest(), chunk))
    return out


def _make_blocks(seed: int, count: int) -> bytes:
    return random.Random(seed).randbytes(count * BLOCK_SIZE)


def _keypair(seed: int = 11):
    k = Ed25519PrivateKey.from_private_bytes(bytes([seed]) * 32)
    pub = k.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return k, pub, hashlib.sha256(pub).hexdigest()


def _sign(k, keyid: str, data: bytes) -> bytes:
    d = hashlib.sha256(data).digest()
    return f"pengyos-sig-v1 1 ed25519 {keyid} sha256 {d.hex()}\n".encode() + k.sign(d)


def _build_site(site: Path, raw_image: bytes, version: str, k, keyid: str,
                image: str = "pengyos-desktop", with_chunks: bool = True) -> dict:
    rel_dir = site / "update" / image / version
    rel_dir.mkdir(parents=True, exist_ok=True)
    kernel = b"kernel-" + version.encode()
    (rel_dir / "bzImage").write_bytes(kernel)

    zst_full = _zstd_compress(raw_image, level=3)
    (rel_dir / "rootfs.ext4.zst").write_bytes(zst_full)

    files: dict[str, dict] = {
        "kernel": {"file": "bzImage", "size": len(kernel),
                   "sha256": hashlib.sha256(kernel).hexdigest()},
        "rootfs": {"file": "rootfs.ext4.zst", "size": len(zst_full),
                   "sha256": hashlib.sha256(zst_full).hexdigest(),
                   "raw_size": len(raw_image),
                   "raw_sha256": hashlib.sha256(raw_image).hexdigest()},
    }

    chunk_list = []
    if with_chunks:
        store = site / "update" / "chunks"
        zst_sizes: dict[str, int] = {}
        for digest, raw_chunk in _chunk_bytes(raw_image):
            if digest not in zst_sizes:
                bucket = store / digest[:2]
                bucket.mkdir(parents=True, exist_ok=True)
                blob = bucket / f"{digest}.zst"
                if not blob.is_file():
                    blob.write_bytes(_zstd_compress(raw_chunk, level=3))
                zst_sizes[digest] = blob.stat().st_size
            chunk_list.append([digest, len(raw_chunk), zst_sizes[digest]])
        idx_doc = {
            "format": CHUNKS_FORMAT,
            "chunker": {
                "block": BLOCK_SIZE,
                "min_blocks": MIN_BLOCKS,
                "max_blocks": MAX_BLOCKS,
                "mask": CUT_MASK,
            },
            "raw_size": len(raw_image),
            "raw_sha256": hashlib.sha256(raw_image).hexdigest(),
            "store": "../../chunks/",
            "chunks": chunk_list,
        }
        idx_bytes = _zstd_compress(
            (json.dumps(idx_doc, separators=(",", ":"), sort_keys=True) + "\n").encode("utf-8"),
            level=6,
        )
        (rel_dir / "rootfs.chunks.json.zst").write_bytes(idx_bytes)
        files["rootfs_chunks"] = {
            "file": "rootfs.chunks.json.zst",
            "size": len(idx_bytes),
            "sha256": hashlib.sha256(idx_bytes).hexdigest(),
        }

    manifest = {
        "format": "pengyos-update-1",
        "image": image,
        "version": version,
        "build": "testbuild",
        "name": "PengyOS Desktop",
        "files": files,
    }
    man_bytes = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode("utf-8")
    (rel_dir / "manifest.json").write_bytes(man_bytes)
    (rel_dir / "manifest.json.sig").write_bytes(_sign(k, keyid, man_bytes))

    feed = f"""<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:pengyos="https://pengyos.catbee.ca/ns/update/1">
  <title>PengyOS releases</title>
  <entry>
    <title>PengyOS Desktop {version}</title>
    <pengyos:image>{image}</pengyos:image>
    <pengyos:version>{version}</pengyos:version>
    <pengyos:channel>testing</pengyos:channel>
    <pengyos:channel>stable</pengyos:channel>
    <pengyos:manifest>{image}/{version}/manifest.json</pengyos:manifest>
  </entry>
</feed>
"""
    (site / "update" / "feed.xml").write_text(feed, encoding="utf-8")
    return {"rel_dir": rel_dir, "chunks": chunk_list}


class _TrackingSiteServer:
    def __init__(self, root: Path):
        self.root = root
        self.requests: list[str] = []
        requests_ref = self.requests
        root_str = str(root)

        class Handler(http.server.SimpleHTTPRequestHandler):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, directory=root_str, **kwargs)

            def do_GET(self):
                requests_ref.append(self.path)
                super().do_GET()

            def log_message(self, format, *args):
                pass

        class ThreadedTCPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
            daemon_threads = True
            allow_reuse_address = True

        self._httpd = ThreadedTCPServer(("127.0.0.1", 0), Handler)
        self.port = self._httpd.server_address[1]
        self._thread = threading.Thread(target=self._httpd.serve_forever, daemon=True)

    def __enter__(self):
        self._thread.start()
        return self

    def __exit__(self, *exc):
        self._httpd.shutdown()
        self._httpd.server_close()

    @property
    def feed_url(self) -> str:
        return f"http://127.0.0.1:{self.port}/update/feed.xml"


def _patch_machine(monkeypatch, tmp_path: Path, feed_url: str, booted_file: Path,
                   target_file: Path, current: str = "26.12.49"):
    keys_dir = tmp_path / "keys"
    keys_dir.mkdir(parents=True, exist_ok=True)
    k, pub, keyid = _keypair()
    (keys_dir / "release.pub").write_text(f"pengyos-key-v1 ed25519 {keyid} {pub.hex()}\n")

    esp_dir = tmp_path / "esp"
    (esp_dir / "EFI/BOOT").mkdir(parents=True, exist_ok=True)

    class _FakeEsp:
        def __init__(self, dev):
            self.path = esp_dir
            self.boot_dir = esp_dir / "EFI/BOOT"
            self.env: dict[str, str] = {}

        def __enter__(self):
            return self

        def __exit__(self, *a):
            pass

        def set_env(self, **kv):
            self.env.update(kv)

    class _FakeLayout:
        booted = "a"
        other = "b"
        slots = {"a": str(booted_file), "b": str(target_file)}
        esp = str(esp_dir)
        partuuids = {"a": "aaa", "b": "bbb"}

    monkeypatch.setattr(cli, "require_root", lambda: None)
    monkeypatch.setattr(cli, "lock", lambda: None)
    monkeypatch.setattr(cli, "identity", lambda: ("pengyos-desktop", current, {}))
    monkeypatch.setattr(cli, "read_config", lambda *a: {"feed": feed_url, "channel": "stable"})
    monkeypatch.setattr(cli, "detect_layout", lambda: _FakeLayout())
    monkeypatch.setattr(cli, "read_env", lambda esp: {"pengyos_slot": "a"})
    monkeypatch.setattr(cli, "Esp", _FakeEsp)
    monkeypatch.setattr(cli, "CACHE", str(tmp_path / "cache"))
    monkeypatch.setattr(cli, "MOTD", str(tmp_path / "motd"))
    monkeypatch.setattr(cli, "run", lambda *a, **kw: None)
    monkeypatch.setattr(cli, "run_hooks", lambda *a, **kw: None)
    monkeypatch.setattr(cli, "write_boot_menu", lambda *a, **kw: False)
    monkeypatch.setattr(cli, "record_slots", lambda *a, **kw: None)

    # Regular files stand in for block devices in unit tests
    from pengyos_update import chunks as chunks_mod
    monkeypatch.setattr(cli, "device_size", lambda dev: 1 << 30)
    monkeypatch.setattr(chunks_mod, "device_size", lambda dev: 1 << 30)

    # Wrap write_slot_from_chunks / write_slot to allow regular file creation
    orig_write_chunks = chunks_mod.write_slot_from_chunks
    monkeypatch.setattr(
        cli,
        "write_slot_from_chunks",
        lambda *a, **kw: orig_write_chunks(*a, check_block_device=False, **kw),
    )

    def _file_write_slot(src, dev, raw_size, raw_sha256, progress=None):
        Path(dev).write_bytes(b"")
        return _ORIG_WRITE_SLOT(src, dev, raw_size, raw_sha256, progress)

    monkeypatch.setattr(cli, "write_slot", _file_write_slot)
    return k, keyid, str(keys_dir)


def test_parse_chunk_index_validation():
    raw = _make_blocks(1, 32)
    h = hashlib.sha256(raw).hexdigest()
    good = {
        "format": CHUNKS_FORMAT,
        "chunker": {"block": BLOCK_SIZE, "min_blocks": MIN_BLOCKS,
                    "max_blocks": MAX_BLOCKS, "mask": CUT_MASK},
        "raw_size": len(raw),
        "raw_sha256": h,
        "store": "../../chunks/",
        "chunks": [[h, len(raw), 100]],
    }
    blob = _zstd_compress(json.dumps(good).encode())
    idx = parse_chunk_index(blob, len(raw), h)
    assert idx.raw_size == len(raw) and len(idx.chunks) == 1

    # Tampered raw_sha256 rejected
    with pytest.raises(DeltaFallbackError, match="size/hash"):
        parse_chunk_index(blob, len(raw), "0" * 64)

    # Absolute or URL store path rejected
    for bad_store in ("/etc/", "https://evil.example/chunks/"):
        bad = {**good, "store": bad_store}
        with pytest.raises(DeltaFallbackError, match="relative store"):
            parse_chunk_index(_zstd_compress(json.dumps(bad).encode()), len(raw), h)

    # Incompatible chunker rejected
    bad_c = {**good, "chunker": {**good["chunker"], "mask": 0xFF}}
    with pytest.raises(DeltaFallbackError, match="incompatible"):
        parse_chunk_index(_zstd_compress(json.dumps(bad_c).encode()), len(raw), h)

    # Length sum mismatch rejected
    bad_len = {**good, "chunks": [[h, len(raw) - 1, 100]]}
    with pytest.raises(DeltaFallbackError, match="sum"):
        parse_chunk_index(_zstd_compress(json.dumps(bad_len).encode()), len(raw), h)


def test_manifest_parses_optional_rootfs_chunks():
    base = {
        "format": "pengyos-update-1", "image": "pengyos-desktop", "version": "26.12.50",
        "build": "x", "files": {
            "rootfs": {"file": "rootfs.ext4.zst", "size": 10, "sha256": "aa" * 32,
                       "raw_size": 20, "raw_sha256": "bb" * 32},
            "kernel": {"file": "bzImage", "size": 5, "sha256": "cc" * 32},
        },
    }
    m_old = parse_manifest(json.dumps(base).encode())
    assert m_old.rootfs_chunks is None

    with_chunks = json.loads(json.dumps(base))
    with_chunks["files"]["rootfs_chunks"] = {
        "file": "rootfs.chunks.json.zst", "size": 42, "sha256": "DD" * 32,
    }
    m_new = parse_manifest(json.dumps(with_chunks).encode())
    assert m_new.rootfs_chunks is not None
    assert m_new.rootfs_chunks.file == "rootfs.chunks.json.zst"
    assert m_new.rootfs_chunks.sha256 == "dd" * 32


@needs_tools
def test_chunked_delta_e2e_over_http_reuses_shifted_and_grown_slot(tmp_path, monkeypatch):
    # v1 on booted slot (grown with trailing zeros + mutated block 0 like tune2fs/resize2fs)
    body = _make_blocks(100, 480)
    zeros = bytes(96 * BLOCK_SIZE)
    tail = _make_blocks(101, 160)
    raw_v1_booted = _make_blocks(99, 1) + _make_blocks(102, 23) + body + zeros + tail + bytes(128 * BLOCK_SIZE)
    # v2 has fresh superblock + 3 inserted blocks (shifting body & tail) + small edit
    raw_v2 = _make_blocks(200, 27) + body + zeros + tail

    booted = tmp_path / "slot-a.img"
    target = tmp_path / "slot-b.img"
    booted.write_bytes(raw_v1_booted)

    site = tmp_path / "site"
    with _TrackingSiteServer(site) as srv:
        k, keyid, keys_dir = _patch_machine(monkeypatch, tmp_path, srv.feed_url, booted, target)
        info = _build_site(site, raw_v2, "26.12.50", k, keyid, with_chunks=True)

        progress_file = tmp_path / "progress.json"
        state_file = tmp_path / "state.json"
        args = cli.build_parser().parse_args([
            "apply", "--keys", keys_dir, "--state", str(state_file),
            "--progress", str(progress_file),
        ])
        assert cli.cmd_apply(args) == 0

    # Full rootfs.ext4.zst was NEVER fetched!
    assert not any(p.endswith("/rootfs.ext4.zst") for p in srv.requests)
    assert any(p.endswith("/rootfs.chunks.json.zst") for p in srv.requests)
    chunk_fetches = [p for p in srv.requests if p.startswith("/update/chunks/")]
    unique_total = len({c[0] for c in info["chunks"]})
    # Vast majority of chunks reused (only the changed header region fetched)
    assert 0 < len(chunk_fetches) < unique_total * 0.30
    # Zero chunks synthesized locally, never downloaded
    zero_digest = hashlib.sha256(bytes(MAX_BLOCKS * BLOCK_SIZE)).hexdigest()
    assert not any(zero_digest in p for p in chunk_fetches)
    # Assembled slot matches v2 byte-for-byte
    assert target.read_bytes() == raw_v2
    assert json.loads(progress_file.read_text())["phase"] == "done"


@needs_tools
def test_delta_falls_back_when_too_much_changed(tmp_path, monkeypatch, capsys):
    # Completely unrelated slot contents -> 100% missing -> exceeds 80% threshold
    raw_v1 = _make_blocks(1, 200)
    raw_v2 = _make_blocks(2, 200)
    booted, target = tmp_path / "slot-a.img", tmp_path / "slot-b.img"
    booted.write_bytes(raw_v1)

    site = tmp_path / "site"
    with _TrackingSiteServer(site) as srv:
        k, keyid, keys_dir = _patch_machine(monkeypatch, tmp_path, srv.feed_url, booted, target)
        _build_site(site, raw_v2, "26.12.50", k, keyid, with_chunks=True)

        args = cli.build_parser().parse_args([
            "apply", "--keys", keys_dir, "--state", str(tmp_path / "state.json"),
        ])
        assert cli.cmd_apply(args) == 0

    assert any(p.endswith("/rootfs.ext4.zst") for p in srv.requests)
    assert not any(p.startswith("/update/chunks/") for p in srv.requests)
    assert "downloading full image" in capsys.readouterr().out
    assert target.read_bytes() == raw_v2


@needs_tools
def test_delta_falls_back_on_missing_or_corrupt_chunk(tmp_path, monkeypatch, capsys):
    body = _make_blocks(300, 400)
    raw_v1 = _make_blocks(301, 20) + body
    raw_v2 = _make_blocks(302, 20) + body
    booted, target = tmp_path / "slot-a.img", tmp_path / "slot-b.img"
    booted.write_bytes(raw_v1)

    # Case 1: missing chunk (HTTP 404)
    site1 = tmp_path / "site1"
    with _TrackingSiteServer(site1) as srv:
        k, keyid, keys_dir = _patch_machine(monkeypatch, tmp_path / "m1", srv.feed_url, booted, target)
        info = _build_site(site1, raw_v2, "26.12.50", k, keyid, with_chunks=True)
        # Delete the first chunk (from the changed header) so it 404s
        first_digest = info["chunks"][0][0]
        (site1 / "update/chunks" / first_digest[:2] / f"{first_digest}.zst").unlink()

        args = cli.build_parser().parse_args([
            "apply", "--keys", keys_dir, "--state", str(tmp_path / "s1.json"),
        ])
        assert cli.cmd_apply(args) == 0
    assert any(p.endswith("/rootfs.ext4.zst") for p in srv.requests)
    assert "falling back to full image" in capsys.readouterr().out
    assert target.read_bytes() == raw_v2

    # Case 2: corrupted chunk of the exact same byte length
    site2 = tmp_path / "site2"
    with _TrackingSiteServer(site2) as srv:
        k, keyid, keys_dir = _patch_machine(monkeypatch, tmp_path / "m2", srv.feed_url, booted, target)
        info = _build_site(site2, raw_v2, "26.12.50", k, keyid, with_chunks=True)
        first_digest = info["chunks"][0][0]
        blob = site2 / "update/chunks" / first_digest[:2] / f"{first_digest}.zst"
        corrupted = bytearray(blob.read_bytes())
        corrupted[-1] ^= 0xFF
        blob.write_bytes(bytes(corrupted))

        args = cli.build_parser().parse_args([
            "apply", "--keys", keys_dir, "--state", str(tmp_path / "s2.json"),
        ])
        assert cli.cmd_apply(args) == 0
    assert any(p.endswith("/rootfs.ext4.zst") for p in srv.requests)
    assert "falling back to full image" in capsys.readouterr().out
    assert target.read_bytes() == raw_v2


@needs_tools
def test_apply_full_flag_and_legacy_manifest_skip_chunks(tmp_path, monkeypatch):
    body = _make_blocks(400, 300)
    raw_v1 = _make_blocks(401, 20) + body
    raw_v2 = _make_blocks(402, 20) + body
    booted, target = tmp_path / "slot-a.img", tmp_path / "slot-b.img"
    booted.write_bytes(raw_v1)

    # --full bypasses chunked delta even when manifest offers rootfs_chunks
    site1 = tmp_path / "site1"
    with _TrackingSiteServer(site1) as srv:
        k, keyid, keys_dir = _patch_machine(monkeypatch, tmp_path / "f1", srv.feed_url, booted, target)
        _build_site(site1, raw_v2, "26.12.50", k, keyid, with_chunks=True)
        args = cli.build_parser().parse_args([
            "apply", "--full", "--keys", keys_dir, "--state", str(tmp_path / "sf1.json"),
        ])
        assert cli.cmd_apply(args) == 0
    assert not any("chunks" in p for p in srv.requests)
    assert any(p.endswith("/rootfs.ext4.zst") for p in srv.requests)
    assert target.read_bytes() == raw_v2

    # Legacy manifest without rootfs_chunks still works identically
    site2 = tmp_path / "site2"
    with _TrackingSiteServer(site2) as srv:
        k, keyid, keys_dir = _patch_machine(monkeypatch, tmp_path / "f2", srv.feed_url, booted, target)
        _build_site(site2, raw_v2, "26.12.50", k, keyid, with_chunks=False)
        args = cli.build_parser().parse_args([
            "apply", "--keys", keys_dir, "--state", str(tmp_path / "sf2.json"),
        ])
        assert cli.cmd_apply(args) == 0
    assert not any("chunks" in p for p in srv.requests)
    assert any(p.endswith("/rootfs.ext4.zst") for p in srv.requests)
    assert target.read_bytes() == raw_v2


@needs_tools
def test_download_missing_chunks_resumes_and_replaces_corrupt_cache(tmp_path):
    c1_raw, c2_raw = _make_blocks(501, 12), _make_blocks(502, 12)
    c1_h, c2_h = hashlib.sha256(c1_raw).hexdigest(), hashlib.sha256(c2_raw).hexdigest()
    c1_z, c2_z = _zstd_compress(c1_raw), _zstd_compress(c2_raw)

    site = tmp_path / "site"
    for h, z in ((c1_h, c1_z), (c2_h, c2_z)):
        b = site / "chunks" / h[:2]
        b.mkdir(parents=True, exist_ok=True)
        (b / f"{h}.zst").write_bytes(z)

    cache = tmp_path / "cache"
    cache.mkdir()
    # c1 is already validly cached; c2 has same size but corrupt bytes
    (cache / f"{c1_h}.zst").write_bytes(c1_z)
    (cache / f"{c2_h}.zst").write_bytes(bytes(len(c2_z)))

    entries = [
        ChunkEntry(c1_h, len(c1_raw), len(c1_z)),
        ChunkEntry(c2_h, len(c2_raw), len(c2_z)),
    ]
    with _TrackingSiteServer(site) as srv:
        download_missing_chunks(f"http://127.0.0.1:{srv.port}/chunks/", entries, cache)

    # c1 was kept from cache; only c2 was re-downloaded
    assert srv.requests == [f"/chunks/{c2_h[:2]}/{c2_h}.zst"]
    assert zstd_decompress((cache / f"{c2_h}.zst").read_bytes()) == c2_raw


def test_write_slot_from_chunks_rejects_corrupted_chunk(tmp_path):
    raw = _make_blocks(600, 16)
    digest = hashlib.sha256(raw).hexdigest()
    bad_zst = _zstd_compress(bytes(len(raw)))
    chunks_dir = tmp_path / "chunks"
    chunks_dir.mkdir()
    (chunks_dir / f"{digest}.zst").write_bytes(bad_zst)

    booted = tmp_path / "booted"
    booted.write_bytes(b"")
    target = tmp_path / "target"

    idx = parse_chunk_index(
        _zstd_compress(json.dumps({
            "format": CHUNKS_FORMAT,
            "chunker": {"block": BLOCK_SIZE, "min_blocks": MIN_BLOCKS,
                        "max_blocks": MAX_BLOCKS, "mask": CUT_MASK},
            "raw_size": len(raw),
            "raw_sha256": digest,
            "store": "../../chunks/",
            "chunks": [[digest, len(raw), len(bad_zst)]],
        }).encode()),
        len(raw),
        digest,
    )
    with pytest.raises(UpdateError, match="signed digest"):
        write_slot_from_chunks(idx, booted, {}, chunks_dir, str(target), check_block_device=False)


def test_scan_local_slot_stops_early_when_all_found(tmp_path):
    part = _make_blocks(700, 16)
    h = hashlib.sha256(part).hexdigest()
    # Place part at start, followed by 8 MiB of unrelated data
    slot = tmp_path / "slot"
    chunks = _chunk_bytes(part + _make_blocks(701, 2000))
    slot.write_bytes(part + _make_blocks(701, 2000))
    first_h, first_raw = chunks[0]
    found = scan_local_slot(slot, {first_h})
    assert found == {first_h: (0, len(first_raw))}
    assert h != first_h or found[first_h][1] == len(part)
