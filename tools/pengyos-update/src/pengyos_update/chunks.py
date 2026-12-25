"""Content-defined chunked delta updates for ``pengyos-update``.

Scans the currently booted (read-only) root slot on 4 KiB ext4-block-aligned
content-defined boundaries, downloads only the compressed chunks missing from
disk over HTTP/2, and assembles the new rootfs into the inactive slot while
verifying every chunk's SHA-256 and the full image's signed ``raw_sha256``.

If the delta would fetch >= 80% of the full compressed image, or if any chunk
cannot be fetched or verified, ``apply`` falls back seamlessly to downloading
``rootfs.ext4.zst``.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import tempfile
import zlib
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urljoin

from .release import UpdateError
from .system import device_size

CHUNKS_FORMAT = "pengyos-chunks-1"
BLOCK_SIZE = 4096
MIN_BLOCKS = 8
MAX_BLOCKS = 128
CUT_MASK = 0x1F
_ZERO_PREFIX = b"\x00" * 8
_HEX64 = re.compile(r"^[0-9a-f]{64}$")

# Fall back to downloading full rootfs.ext4.zst when delta savings are < 20%.
DELTA_MAX_RATIO = 0.80
# Chunks fetched per curl --parallel batch (keeps progress smooth).
_CURL_BATCH = 128
_CURL_PARALLEL = 16


class DeltaFallbackError(Exception):
    """Non-fatal delta failure: caller should fall back to full rootfs.ext4.zst."""


def zstd_decompress(data: bytes) -> bytes:
    """Decompress zstd bytes (Python 3.14 stdlib, CLI fallback)."""
    try:
        from compression import zstd as _zstd
        return _zstd.decompress(data)
    except ImportError:
        r = subprocess.run(["zstd", "-dcq"], input=data, capture_output=True)
        if r.returncode != 0:
            raise DeltaFallbackError(f"zstd decompression failed (exit {r.returncode})") from None
        return r.stdout


@dataclass(frozen=True)
class ChunkEntry:
    sha256: str
    raw_len: int
    zst_size: int


@dataclass(frozen=True)
class ChunkIndex:
    raw_size: int
    raw_sha256: str
    store: str
    chunks: tuple[ChunkEntry, ...]

    def unique_chunks(self) -> dict[str, ChunkEntry]:
        out: dict[str, ChunkEntry] = {}
        for c in self.chunks:
            out.setdefault(c.sha256, c)
        return out


def parse_chunk_index(zst_bytes: bytes, expected_raw_size: int,
                      expected_raw_sha256: str) -> ChunkIndex:
    """Decompress and validate a signed ``rootfs.chunks.json.zst`` index."""
    try:
        doc = json.loads(zstd_decompress(zst_bytes))
    except Exception as exc:
        raise DeltaFallbackError(f"chunk index could not be decoded ({exc})") from None

    if not isinstance(doc, dict) or doc.get("format") != CHUNKS_FORMAT:
        raise DeltaFallbackError(f"unsupported chunk index format {doc.get('format')!r}")

    chunker = doc.get("chunker")
    if (not isinstance(chunker, dict)
            or chunker.get("block") != BLOCK_SIZE
            or chunker.get("min_blocks") != MIN_BLOCKS
            or chunker.get("max_blocks") != MAX_BLOCKS
            or chunker.get("mask") != CUT_MASK):
        raise DeltaFallbackError("chunk index uses incompatible chunker parameters")

    raw_size = doc.get("raw_size")
    raw_sha256 = str(doc.get("raw_sha256", "")).lower()
    if raw_size != expected_raw_size or raw_sha256 != expected_raw_sha256.lower():
        raise DeltaFallbackError("chunk index does not match the signed rootfs size/hash")

    store = str(doc.get("store", "../../chunks/"))
    if not store or store.startswith("/") or "://" in store:
        raise DeltaFallbackError(f"chunk index names an invalid relative store {store!r}")

    raw_chunks = doc.get("chunks")
    if not isinstance(raw_chunks, list) or not raw_chunks:
        raise DeltaFallbackError("chunk index contains no chunks")

    entries: list[ChunkEntry] = []
    total = 0
    for item in raw_chunks:
        if not isinstance(item, list) or len(item) != 3:
            raise DeltaFallbackError("malformed chunk entry")
        digest = str(item[0]).lower()
        rlen = int(item[1])
        zlen = int(item[2])
        if not _HEX64.match(digest) or rlen <= 0 or zlen <= 0:
            raise DeltaFallbackError(f"invalid chunk metadata for {digest!r}")
        entries.append(ChunkEntry(digest, rlen, zlen))
        total += rlen

    if total != expected_raw_size:
        raise DeltaFallbackError(
            f"chunk lengths sum to {total}, expected {expected_raw_size}"
        )

    return ChunkIndex(expected_raw_size, raw_sha256, store, tuple(entries))


def zero_chunk_digests(lengths: set[int]) -> dict[str, int]:
    """Map SHA-256 of all-zero buffers -> length for fast zero synthesis."""
    out: dict[str, int] = {}
    for length in lengths:
        if length <= MAX_BLOCKS * BLOCK_SIZE:
            out[hashlib.sha256(bytes(length)).hexdigest()] = length
    return out


def scan_local_slot(
    dev: str | Path,
    needed: set[str],
    max_bytes: int | None = None,
    progress_cb: Callable[[int, int], None] | None = None,
) -> dict[str, tuple[int, int]]:
    """Scan *dev* (read-only) with 4 KiB-aligned CDC and locate *needed* chunks.

    Returns ``{sha256: (byte_offset, byte_len)}`` for every chunk found on *dev*
    that appears in *needed*.
    """
    if not needed:
        return {}
    fd = os.open(str(dev), os.O_RDONLY)
    found: dict[str, tuple[int, int]] = {}
    try:
        try:
            total_size = os.lseek(fd, 0, os.SEEK_END)
            os.lseek(fd, 0, os.SEEK_SET)
        except OSError:
            total_size = 0
        if max_bytes is not None and (total_size == 0 or max_bytes < total_size):
            total_size = max_bytes

        buf = bytearray()
        window = MAX_BLOCKS * BLOCK_SIZE
        base_offset = 0
        read_total = 0
        last_report = 0
        read_size = 4 << 20

        while True:
            to_read = read_size
            if max_bytes is not None:
                rem = max_bytes - read_total
                if rem <= 0:
                    break
                to_read = min(to_read, rem)
            data = os.read(fd, to_read)
            if not data:
                break
            buf.extend(data)
            read_total += len(data)
            if read_total - last_report >= (128 << 20):
                last_report = read_total
                try:
                    os.posix_fadvise(fd, 0, read_total, os.POSIX_FADV_DONTNEED)
                except OSError:
                    pass
                if progress_cb and total_size:
                    progress_cb(read_total, total_size)

            mv = memoryview(buf)
            pos = 0
            n = len(mv)
            while n - pos >= window:
                cut = MAX_BLOCKS
                for b in range(MIN_BLOCKS, MAX_BLOCKS):
                    o = pos + b * BLOCK_SIZE
                    if (zlib.crc32(mv[o : o + 128]) & CUT_MASK) == 0 and mv[o : o + 8] != _ZERO_PREFIX:
                        cut = b
                        break
                clen = cut * BLOCK_SIZE
                digest = hashlib.sha256(mv[pos : pos + clen]).hexdigest()
                if digest in needed and digest not in found:
                    found[digest] = (base_offset + pos, clen)
                pos += clen
            del mv
            if pos:
                del buf[:pos]
                base_offset += pos
            if len(found) == len(needed):
                break

        if buf and len(found) < len(needed):
            mv = memoryview(buf)
            pos = 0
            n = len(mv)
            while n - pos > MIN_BLOCKS * BLOCK_SIZE:
                max_b = min(MAX_BLOCKS, (n - pos) // BLOCK_SIZE)
                cut = max_b
                for b in range(MIN_BLOCKS, max_b):
                    o = pos + b * BLOCK_SIZE
                    if (zlib.crc32(mv[o : o + 128]) & CUT_MASK) == 0 and mv[o : o + 8] != _ZERO_PREFIX:
                        cut = b
                        break
                clen = cut * BLOCK_SIZE
                digest = hashlib.sha256(mv[pos : pos + clen]).hexdigest()
                if digest in needed and digest not in found:
                    found[digest] = (base_offset + pos, clen)
                pos += clen
                if cut == max_b and n - pos > 0 and n - pos < MIN_BLOCKS * BLOCK_SIZE:
                    break
            if pos < n:
                digest = hashlib.sha256(mv[pos:n]).hexdigest()
                if digest in needed and digest not in found:
                    found[digest] = (base_offset + pos, n - pos)
            del mv
        if progress_cb and total_size:
            progress_cb(total_size, total_size)
    finally:
        os.close(fd)
    return found


def _curl_escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def _verify_chunk_file(path: Path, expected: ChunkEntry) -> bool:
    """Return True iff *path* has expected zst size and decompresses to *expected*."""
    try:
        if not path.is_file() or path.stat().st_size != expected.zst_size:
            return False
        raw = zstd_decompress(path.read_bytes())
    except (OSError, DeltaFallbackError, Exception):
        return False
    return len(raw) == expected.raw_len and hashlib.sha256(raw).hexdigest() == expected.sha256


def download_missing_chunks(
    store_url: str,
    missing: list[ChunkEntry],
    dest_dir: Path,
    progress_cb: Callable[[int, int], None] | None = None,
) -> None:
    """Download *missing* compressed chunks into *dest_dir* using parallel HTTP/2 curl."""
    dest_dir.mkdir(parents=True, exist_ok=True)
    if not store_url.endswith("/"):
        store_url += "/"

    total_bytes = sum(c.zst_size for c in missing)
    done_bytes = 0
    to_fetch: list[ChunkEntry] = []

    for c in missing:
        target = dest_dir / f"{c.sha256}.zst"
        if _verify_chunk_file(target, c):
            done_bytes += c.zst_size
        else:
            target.unlink(missing_ok=True)
            to_fetch.append(c)

    if progress_cb and total_bytes:
        progress_cb(done_bytes, total_bytes)

    for start in range(0, len(to_fetch), _CURL_BATCH):
        batch = to_fetch[start : start + _CURL_BATCH]
        cfg_lines: list[str] = []
        for c in batch:
            url = urljoin(store_url, f"{c.sha256[:2]}/{c.sha256}.zst")
            tmp_path = dest_dir / f".{c.sha256}.part"
            cfg_lines.append(f'url = "{_curl_escape(url)}"')
            cfg_lines.append(f'output = "{_curl_escape(str(tmp_path))}"')

        fd, cfg_path = tempfile.mkstemp(prefix="pengyos-chunks-", suffix=".cfg", dir=dest_dir)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write("\n".join(cfg_lines) + "\n")
            r = subprocess.run(
                [
                    "curl", "-fsSL", "--http2",
                    "--parallel", "--parallel-max", str(_CURL_PARALLEL),
                    "--retry", "3", "--connect-timeout", "20",
                    "-K", cfg_path,
                ],
                capture_output=True,
                text=True,
            )
        finally:
            try:
                os.unlink(cfg_path)
            except OSError:
                pass

        if r.returncode != 0:
            for c in batch:
                (dest_dir / f".{c.sha256}.part").unlink(missing_ok=True)
            detail = (r.stderr or "").strip().splitlines()
            raise DeltaFallbackError(
                f"chunk batch download failed (curl exit {r.returncode}"
                + (f": {detail[-1]}" if detail else "") + ")"
            )

        for c in batch:
            tmp_path = dest_dir / f".{c.sha256}.part"
            final_path = dest_dir / f"{c.sha256}.zst"
            if not _verify_chunk_file(tmp_path, c):
                tmp_path.unlink(missing_ok=True)
                raise DeltaFallbackError(
                    f"chunk {c.sha256[:12]}… failed integrity check after download"
                )
            os.replace(tmp_path, final_path)
            done_bytes += c.zst_size

        if progress_cb and total_bytes:
            progress_cb(done_bytes, total_bytes)


def _write_all(fd: int, data: bytes) -> None:
    view = memoryview(data)
    while view:
        n = os.write(fd, view)
        view = view[n:]


def write_slot_from_chunks(
    index: ChunkIndex,
    booted_dev: str | Path,
    local_map: dict[str, tuple[int, int]],
    chunks_dir: Path,
    target_dev: str,
    progress=None,
    say_fn: Callable[[str], None] | None = None,
    check_block_device: bool = True,
) -> None:
    """Assemble *index* into *target_dev* from *booted_dev* + *chunks_dir*, verifying every byte."""
    if check_block_device:
        if index.raw_size > device_size(target_dev):
            raise UpdateError(
                f"the new system ({index.raw_size >> 20} MiB) does not fit in {target_dev} — "
                "this machine needs a reinstall to take it"
            )
        with open("/proc/mounts") as fh:
            if any(line.split()[0] == target_dev for line in fh):
                raise UpdateError(f"{target_dev} is mounted — refusing to write over it")

    zero_map = zero_chunk_digests({c.raw_len for c in index.chunks})
    zero_cache: dict[int, bytes] = {}
    whole_hash = hashlib.sha256()
    done = 0
    last_pct_bucket = -1
    last_flush = 0

    booted_fd = os.open(str(booted_dev), os.O_RDONLY)
    try:
        flags = os.O_WRONLY | (0 if check_block_device else os.O_CREAT | os.O_TRUNC)
        target_fd = os.open(target_dev, flags, 0o644)
        try:
            for c in index.chunks:
                if c.sha256 in zero_map and zero_map[c.sha256] == c.raw_len:
                    data = zero_cache.get(c.raw_len)
                    if data is None:
                        data = bytes(c.raw_len)
                        zero_cache[c.raw_len] = data
                elif c.sha256 in local_map:
                    off, rlen = local_map[c.sha256]
                    data = os.pread(booted_fd, rlen, off)
                    if len(data) != c.raw_len or hashlib.sha256(data).hexdigest() != c.sha256:
                        # Local read changed/mismatched — try downloaded cache if present.
                        blob = chunks_dir / f"{c.sha256}.zst"
                        if not blob.is_file():
                            raise UpdateError(
                                f"local chunk {c.sha256[:12]}… changed during assembly"
                            )
                        data = zstd_decompress(blob.read_bytes())
                        if len(data) != c.raw_len or hashlib.sha256(data).hexdigest() != c.sha256:
                            raise UpdateError(
                                f"chunk {c.sha256[:12]}… did not match its signed digest"
                            )
                else:
                    blob = chunks_dir / f"{c.sha256}.zst"
                    if not blob.is_file():
                        raise UpdateError(f"missing downloaded chunk {c.sha256[:12]}…")
                    data = zstd_decompress(blob.read_bytes())
                    if len(data) != c.raw_len or hashlib.sha256(data).hexdigest() != c.sha256:
                        raise UpdateError(
                            f"chunk {c.sha256[:12]}… did not match its signed digest"
                        )

                whole_hash.update(data)
                _write_all(target_fd, data)
                done += len(data)

                if done - last_flush >= (256 << 20):
                    last_flush = done
                    os.fdatasync(target_fd)
                    try:
                        os.posix_fadvise(target_fd, 0, 0, os.POSIX_FADV_DONTNEED)
                    except OSError:
                        pass

                pct = done * 100 // max(index.raw_size, 1)
                if progress:
                    progress.update("write", done / max(index.raw_size, 1), "Writing the new system")
                if pct // 10 != last_pct_bucket:
                    last_pct_bucket = pct // 10
                    if say_fn:
                        say_fn(f"  writing the new system: {min(pct, 100)}%")

            os.fsync(target_fd)
        finally:
            os.close(target_fd)
    finally:
        os.close(booted_fd)

    if done != index.raw_size or whole_hash.hexdigest() != index.raw_sha256:
        raise UpdateError(
            "the assembled system image did not match what the manifest signed — "
            "the other slot is now unusable, but this one is untouched"
        )
