# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.18.0] — 2026-12-08

### Added
- `download-publish` takes Core again, as a **VM image**: a ready-to-boot disk for
  `pengyos-vm run`, listed in its own "For virtual machines only" section at the foot of
  `/download/` (never an edition card) and in `latest.json` as `vm_images`. It has no
  update channel, so the page shows the newest Core any release published.

### Changed
- `prune` keeps the download folder holding the newest Core, even when none of that
  version's editions is kept.

## [0.17.0] — 2026-12-08

### Added
- `/download/latest.json`: per edition, the newest stable ISO and disk image with absolute
  URLs, sizes and sha256, plus the SHA256SUMS, signature and public-key URLs, so a
  program or an agent fetches and checks the current media without parsing HTML.
- `/download/` "Older releases" links each release's media and SHA256SUMS; it linked the
  release folder, which the web server does not list (404).
- `/download/` edition cards carry anchors (`#desktop`, `#server`) for other pages to
  link to.

### Changed
- `/download/` and `/update/` carry the site's navigation bar (`sitechrome.py`): both
  were dead ends with only a logo back to the home page.
- `/update/` shows each release once. The same bytes are published under two feed ids
  (the `-nvidia` aliases), and the page listed every release twice; the card now names
  both ids with their manifests, and keeps both anchors so feed links still land. One
  badge per release (stable, or testing until promoted) instead of both. The feed is
  unchanged: machines still need an entry per id.

## [0.16.0] — 2026-12-02

### Fixed
- `prune --keep-testing 0` kept every testing-only release instead of none
  (`testing_only[-0:]` is the whole list).
- Testing-only releases at or below the newest stable are always pruned:
  testing only exists ahead of stable (operator, 2026-12-02). Before, the
  newest testing-only build was kept even when a newer one had been promoted:
  26.12.3 and 26.12.4 sat on the site next to a stable 26.12.5. `--keep-testing`
  now counts only builds ahead of stable.

## [0.15.0] — 2026-11-30

### Added
- `update-publish --also-publish-as IMAGE_ID` (repeatable): publish one build's
  bytes under extra image ids. Each id gets its own `manifest.json` and
  signature; the rootfs and kernel are **hard linked**, never copied, so the
  site keeps one copy of the blobs. `release.json` records the relationship
  (`also_published_as` on the primary, `also_of` on the pair) so a site check can
  verify it later. Publishing refuses to fall back to a copy when the link fails
  (cross-device), and re-checks that the pair shares inodes before returning.
  This is the mechanism the GPU-variant merge needs: a machine only ever takes
  the feed entry matching its own `IMAGE_ID`, so both desktop ids must exist.

### Changed
- `board/desktop/post-build.sh` honours `PENGYOS_VARIANT` + `PENGYOS_VARIANT_ID`
  when both are set, falling back to the `nvidia-smi` sniff. The merged universal
  desktop image carries the NVIDIA packages but must present itself as plain
  Desktop; naming the *publish* under the legacy id is `--also-publish-as`'s job.

## [0.14.0] — 2026-11-30

### Changed
- The `prune` policy is now **newest 2 stable + newest testing-only**, not
  "every stable release + each edition's newest". A spare stable release is what
  an emergency reinstall falls back to when a stable release turns out bad, and
  testing needs at most one build to update to - none at all once that build has
  been promoted, because it is stable then and the stable rule already keeps it.
  `--keep-stable N|all` (now defaulting to 2) and the new `--keep-testing N|all`
  override either half; `all` restores the old uncapped behaviour. The previous
  "keep every stable" policy was the 2026-10-18 decision; this one was requested
  by the operator on 2026-11-30.

## [0.13.0] — 2026-11-09

### Added
- `download-publish` publishes each edition's installer ISO (uncompressed, a
  hard link when the site shares the build's filesystem) beside its `.img.xz`,
  both in the signed SHA256SUMS; `downloads.json` entries carry an `iso` object.
- Download page: when every current edition has an ISO, the ISO is the download
  button, step 3 is "write it as it is" (any tool, or one plain `dd` with
  `oflag=direct`), the `.img.xz` and its steps move to a "Legacy" section, and
  the VM section attaches the ISO as a CD. Releases without ISOs keep the
  previous page.

## [0.12.2] — 2026-11-09

### Changed
- Download page: VMware and Hyper-V are listed as working from 26.11.10 (the
  release with their disk drivers), with how to convert the image, and marked
  as not yet tried on a real host.

## [0.12.1] — 2026-11-09

### Changed
- Download page: the Linux terminal instructions are one line that cannot be
  half-run (clear the stick, write, fix the partition table), and say up front
  that the download is a disk image, not an ISO. A new "install in a virtual
  machine" section covers Proxmox, QEMU/libvirt and VirtualBox, and says VMware
  and Hyper-V do not work yet. The stale line about Core (no longer a download)
  is gone.

## [0.12.0] — 2026-11-08

### Added

- `notes-check FILE`: release notes must be short plain text. That means a
  one-line summary, a blank line, then `- ` lines, all under 600 characters, with
  no Markdown. Nothing that shows the notes renders Markdown: not the Updates
  app, not `pengyos-update check`, not the page and not the feed. `**` and
  backticks showed up literally, and the notes had grown to changelog length.
  `update-publish` refuses notes that fail the check, and `release.sh` runs it
  before it builds anything.

### Changed

- The update page and the feed's HTML show `- ` lines as a bulleted list. They
  used to run on as one paragraph.
- The page and the feed (`pengyos:notes`, which the Updates app reads) show
  notes published before the check with their Markdown stripped and their
  wrapped list items joined.

## [0.11.0] — 2026-10-17

### Added

- `prune --site DIR [--apply] [--keep-stable N]` deletes superseded testing
  releases from the public site. Per edition it keeps every stable release (or
  the newest N) and the newest release of any channel; every other one is a
  testing build a newer one replaced. A `download/<version>/` goes once none of
  its editions is kept (Core follows any edition of its version) and it isn't
  the newest; a half-kept one stays whole, so prune never needs the signing
  key. Dry run by default; `--apply` deletes and rewrites `update/feed.xml`,
  `update/index.html` and `download/index.html`. The old `retain` only knew the
  legacy `<feed>/pengyos/` layout, so the site had never been pruned (49 GB
  by 26.10.31).

## [0.10.0] — 2026-10-07

### Changed

- The download page (`download/index.html`) lists only **stable** images: per
  edition, the newest version whose update release is on the stable channel
  (Core, which has no update feed, follows any edition of its version). Each
  edition can show a different version, and each card links its own
  `SHA256SUMS`. `download-publish` still stages a testing release's images.
- Each card leads with the release line (`26.10`) and shows the build
  (`26.10.7`) as small print, with a note that editions update separately, so
  differing build numbers don't read as one edition being behind.
- `update-promote` regenerates the download page, so promoting to stable is what
  puts an image in front of new users.

### Fixed

- The page listed only the newest version's images, dropping editions that
  version was not published for.

## [0.9.0] — 2026-10-03

### Added

- `download-publish` lists the **Server NVIDIA** image
  (`IMAGE_ID=pengyos-server-nvidia`), between Server and Core.

## [0.8.0] — 2026-09-30

### Added

- **The public update feed** (`pengyos_release/osupdate.py`), read by
  `pengyos-update` on installed machines: `update-publish` (a Buildroot output
  -> `update/<IMAGE_ID>/<YY.MM.N>/` with `rootfs.ext4.zst`, `bzImage`, a
  `pengyos-update-1` `manifest.json` and its ed25519 `manifest.json.sig`),
  `update-promote` (testing -> stable without re-signing) and `update-feed`
  (Atom `feed.xml` + `index.html`). Signatures are `pengyos-sig-v1`,
  byte-compatible with `pengyos-sign verify`; keys are `pengyos-sign keygen`
  files. Signing needs `cryptography` on the build host only.

## [0.7.0] — 2026-09-24

### Added

- **Robust GitHub-ready contract enforcement** (`tests/test_github_ready.py`,
  8 -> 13). The `test_github_ready` subtask is now complete: beyond asserting
  that `README.md`, `LICENSE`, `CHANGELOG.md`, and `.gitignore` exist, the suite
  now verifies the contract from spec.md is *actually* met — "Docs are authored
  — keep them in sync":
  - `test_gitignore_is_functional` — `.gitignore` must actually ignore the noisy
    artifacts (`__pycache__/`, `*.py[cod]`, `*.egg-info/`, `.pytest_cache/`), not
    merely exist.
  - `test_readme_is_nonempty_and_describes_the_tool` — the README must be
    non-empty and describe the tool (mentions `pengyos`/`pengyos-release` and
    `publish`/`feed`), not a placeholder.
  - `test_changelog_uses_keep_a_changelog_format` — the CHANGELOG must use
    Keep a Changelog `## [x.y.z]` version headings.
  - `test_readme_and_license_agree_on_copyright_holder` — the README's
    "Copyright (c) ..." line must agree with the LICENSE's (trailing sentence
    punctuation is normalised), so a copyright drift fails the build.
  - `test_pyproject_license_matches_licenses_file` — `pyproject.toml`'s declared
    license must be MIT, matching the LICENSE file.
- Version bumped 0.6.0 -> 0.7.0. Tests: 208 -> 213.

## [0.6.0] — 2026-09-24

### Added

- **A committed fixture build-output** (`tests/fixtures/sample-build/`): a real,
  read-only directory shipped in the repo that mirrors a `pengyos-build` output
  (``images/rootfs.img``, ``images/uki.efi``, ``sbom.json``, ``attestation.json``,
  ``repro-report.txt``). The `build_output` test fixture now points at it instead
  of generating bytes in `tmp_path`, so the suite is *grounded* in a fixed input.
- **Golden publish** (`tests/test_fixture_golden.py`): publishing the fixed
  fixture is deterministic — two independent publishes are byte-identical, the
  published rootfs round-trips back to the fixture, the verbatim artifacts match
  the source bytes, and the recorded digests match the source digests.
- **`tests/test_fixture_golden.py`** (16): fixture well-formedness, the golden
  publish property, and that `verify` catches each mutation distinctly.

### Changed

- **`verify_feed` now reports mutations distinctly.** An *unsigned* release (no
  signature present) reports "manifest/index has no signature"; a *tampered*
  stored file reports "digest mismatch"; a *dangling* channel pointer reports
  "dangles". A *wrong* (but present) signature still reports "did not verify" —
  so `verify` can tell "never signed" apart from "signed by the wrong key".
- Version bumped 0.5.0 -> 0.6.0.

## [0.5.0] — 2026-09-24

### Added

- **`retain`** — the `retain` feed operation (`pengyos_release/feed.py`) and the
  `pengyos-release retain` CLI handler. `retain(feed, *, keep, dry_run=True,
  signer=None) -> RetainResult` prunes old versions from a feed:
  - For every edition, keeps the newest `keep` versions (by `parse_version`
    order) and prunes the rest. `kept` / `pruned` come back oldest-first,
    edition-grouped, in lock-step with `list_all`.
  - **Never prunes a version a channel points at** — the updater fetches the
    pointed-at version, so pruning it would dangle the channel pointer. The
    protected set is read from the signed index.
  - **Dry run by default**: by default it reports what *would* be pruned without
    touching the feed. `--apply` actually deletes the pruned version dirs and
    re-signs the index (via `regenerate_index`) so the feed is left consistent —
    the pruned releases drop out of the index and surviving channel pointers
    still resolve.
  - CLI: `--keep` (required, >= 1), `--apply` (actually prune), `--json`. A dry
    run is the default; `--dry-run` is accepted for symmetry. `--keep 0` and a
    missing feed fail with a `FeedError` (exit 2).
- Public API: `pengyos_release.retain` and `pengyos_release.RetainResult`.

### Changed

- Version bumped 0.4.0 -> 0.5.0.

## [0.4.0] — 2026-09-24

### Added

- **`index`** — the `regenerate_index` feed operation (`pengyos_release/feed.py`)
  and the `pengyos-release index` CLI handler. `regenerate_index(feed, *,
  signer=None, channels=None)` rebuilds the signed :class:`FeedIndex` + the
  `channels/<name>` pointers from the on-disk state:
  - Discovers every release manifest under
    `<feed>/pengyos/<edition>/<version>/` (via `list_all`) and rebuilds a fresh
    signed index over them.
  - Reads the channel pointers from the durable plain-text mirror under
    `<feed>/channels/<name>` (written by `publish`/`index`) and mirrors them
    back into the rebuilt index, then writes the index + pointers atomically.
    This is the recovery path: a missing/corrupt `index.json` is rebuilt as long
    as the channel pointer files survive.
  - `channels` optionally filters which channels are (re)written (default: every
    channel that has a pointer file).
  - Requires the feed directory to exist (a typo'd `--feed` fails cleanly with a
    `FeedError`); a corrupt/missing `index.json` inside an existing feed still
    recovers. Deterministic — a second regenerate is byte-identical.
- **`verify`** — the `verify_feed` feed operation and the
  `pengyos-release verify` CLI handler. `verify_feed(feed, *,
  check_signatures=True, signer=None)` re-checks what `publish` stored:
  - Re-reads every stored artifact file and confirms its sha256 matches the
    digest recorded in the manifest (catches a tampered or partially-written
    rootfs/UKI/SBOM — the `verify` command's core job).
  - Verifies every manifest + the index signature against `signer` (default: a
    deterministic stub, so a stub-published feed verifies with no key; pass
    `--key` for a keyed HMAC feed).
  - Flags a **dangling channel pointer** (a pointer whose version has no manifest
    on disk) so a feed that lost a version does not silently keep pointing at it.
  - `check_signatures=False` re-checks only the hashes (no signer needed).
- Public API: `pengyos_release.verify_feed`, `pengyos_release.regenerate_index`,
  `pengyos_release.FeedVerification`, and `pengyos_release.DEFAULT_SIGNER`.

### Changed

- `verify` gains an optional `--key` (raw key or key-file, defaults to a
  deterministic stub).
- Version bumped 0.3.0 -> 0.4.0.

### Notes

- The `retain` handler is still scaffolded (parse + dispatch) and reports
  "not yet implemented" until its logic lands. See `implementation.md`.

## [0.3.0] — 2026-09-24

### Added

- **`publish`** — the first real release handler (`pengyos_release/publish.py`).
  `publish(build, edition, version, feed, *, signer=None, channel="stable")`
  turns a `pengyos-build` output into a signed, versioned release under
  `<feed>/pengyos/<edition>/<version>/`:
  - Collects the five release artifacts (rootfs, UKI, SBOM, attestation,
    reproducible-report) via a canonical `_ARTIFACT_SOURCES` mapping;
    `ARTIFACTS` exposes the published names.
  - **Deterministically compresses** the rootfs to `rootfs.img.gz` (gzip,
    `mtime=0`, no embedded filename, level 6) so two identical builds produce
    byte-identical archives — the release is the unit of change for a
    reproducible distro. Compression + hashing are streamed in 1 MiB blocks, so
    a large rootfs never has to fit in memory.
  - Records a **real sha256 over each stored file** (the digest is over the
    compressed rootfs, i.e. what lives on disk) and **signs every artifact and
    the manifest** itself.
  - Writes the signed `manifest.json`, then (unless `channel=None`) registers
    the release in the signed index and updates the channel pointer atomically;
    republishing the same edition+version replaces rather than duplicates.
  - CLI: `pengyos-release publish` now implements the handler (was a scaffold);
    adds an optional `--key` (raw key or key-file, defaults to a deterministic
    stub so a local feed signs without a key on disk).
- Public API: `pengyos_release.publish` and `pengyos_release.ARTIFACTS` are
  re-exported.

### Changed

- Version bumped 0.2.0 -> 0.3.0.

### Fixed

- `tests/test_github_ready::test_package_imports_with_version` now reads the
  version from `pyproject.toml` instead of hardcoding it, so it stops drifting.

### Notes

- The `index`/`verify`/`retain` handlers are still scaffolded (parse + dispatch)
  and report "not yet implemented" until their logic lands. See `implementation.md`.
- The default signer is a non-keyed stub (see `AGENTS.md`); use `--key` for a
  keyed HMAC feed.

## [0.2.0] — 2026-09-24

### Added

- Real sha256 digest computation over build artifacts: `sha256_bytes` and a
  streaming `sha256_file` (so a large rootfs image is hashed in chunks), plus
  `is_sha256_hex` and the `DIGEST_ALGORITHM` constant. Digests are lowercase hex
  (`sha256sum`-compatible).
- First-class Channel model: the `Channel` dataclass, `validate_channel_name`
  (lowercase `[a-z][a-z0-9-]*`), the `KNOWN_CHANNELS` defaults (`stable`,
  `testing`), and `FeedIndex` wiring (`channel`, `set_channel`,
  `channels_as_list`). Channel names/versions validate on construction.
- Structural validation of the committed, validated data: `Artifact.validate`,
  `ReleaseManifest.validate`, `FeedIndex.validate`, and the on-disk
  `validate_feed` walker (with `FeedValidation` results). `validate_feed` checks
  every release manifest + the signed index and its channel pointers, collecting
  every problem; `check_signatures=True` additionally verifies the index and
  each manifest against a signer.
- `Signer` protocol is now `@runtime_checkable` so `isinstance` works with any
  signer-like object.
- Tests for hashing, the channel model, and validation (56 -> 119).

### Notes

- The `publish`/`index`/`verify`/`retain` handlers are still scaffolded (parse +
  dispatch) and report "not yet implemented" until their logic lands. See
  `implementation.md`.

## [0.1.0] — 2026-09-24

### Added

- Scaffold the `pengyos_release` package and `pengyos-release` console script.
- Injectable signing abstraction (HMAC-SHA256 implementation + stub for tests).
- Release metadata + feed-index schema (`manifest.py`): canonicalised,
  deterministic manifests and a signed index with channel pointers.
- Feed layout, discovery, and atomic persistence (`feed.py`).
- CLI with `publish`, `index`, `verify`, and `retain` subcommands, dispatch,
  structured error handling, and `--json` output.
- Test suite (`pytest`) covering signing, the schema, feed layout, and the CLI.
- GitHub-ready docs: README, MIT LICENSE (Copyright (c) 2026 Pat Wendorf),
  CHANGELOG, and .gitignore.

### Notes

- The `publish`/`index`/`verify`/`retain` handlers are scaffolded (parse +
  dispatch) and report "not yet implemented" until their logic lands. See
  `implementation.md`.
