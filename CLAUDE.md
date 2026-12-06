# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Warning

**Claude Code and Pengy may commit and push on their own** (operator's standing
instruction: Pengy since 2026-10-19, Claude Code since 2026-10-27; until then Claude Code
never committed). Both show up as contributors. The rules for landing do not relax:
one logical change per commit, a message that says *why*, the repo gate run before
landing, and work landed the way this repo lands it (a branch, merged into `main` with
`--no-ff` and a "Merge branch 'x': why" message). Changes across the security boundary
(see Conventions) still need the operator's sign-off before they land.

The nightly's act lane runs from this same checkout at 02:00 and refuses a dirty tree
(`clean_tree`), so do not leave uncommitted work or a non-`main` branch checked out
overnight.

Also the machine is tight on memory use /data/tmp not /tmp for temporary stuff.

**No clean rebuilds (operator, 2026-11-15).** A clean rebuild of an output tree (wiping
`output/<edition>`, `make clean`, rebuilding every package) is 14+ hours of compiling at
500W+. Do not run, schedule or even *suggest* one unless it is a literal emergency:
something deadly serious with no incremental fix. Cosmetic problems never qualify, and
neither do dead files that are unreachable and trivial in size (such as the leftovers
`pengyos-build` reports as `leftovers:`). Fix incrementally instead: a
`<pkg>-dirclean`/`<pkg>-rebuild` of the one package, a `configure`, removing the one stale
file, or leaving a harmless leftover alone. Even in an emergency, ask the operator first
with the reason and the incremental options ruled out.

## What this is

PengyOS is a from-source Linux distribution built with **Buildroot 2026.11**, in three nested editions: **Core ⊆ Server ⊆ Desktop** (plus opt-in Server NVIDIA and Desktop NVIDIA variants). The Desktop runs COSMIC behind greetd. Installed machines use an A/B layout (two read-only ext4 root slots chosen by GRUB, plus a btrfs `data` partition) and update from a signed feed. `README.md` is the user-facing front page (editions, install, what isn't ready); `docs/principles.md` holds the *why* (principles, the maintenance loop, the component rubric, the failure modes); `SPEC.md` the *what* (component decisions and rejected alternatives); `USE-CASES.md` the user stories. When `USE-CASES.md` and the spec disagree, `USE-CASES.md` wins.

**Before automating anything here, read `docs/operations.md`.** The repo is a complete
*build* system and deliberately an incomplete *operations* system: the schedule, the
policy file, the state dir, the mailer, the model gateway, the site host and the signing
key all live outside it, by design. That doc gives every contract, and the list of things
that cannot be reproduced. Do not infer the operational layer from the tool source, and
do not invent a schedule — the act lane's `clean_tree` guard refuses on a dirty tree, so a
bad schedule silently loses nights.

## Commands

```sh
# Unit tests for one tool (each tools/<id>/ is its own Python or Rust project)
cd tools/<id> && python3 -m pytest -q          # or: cargo test
python3 -m pytest -q tests/test_foo.py::test_bar   # a single test

# Repo-level integration gate. A tool's own suite can pass while the wiring is broken.
python3 scripts/pengyos_gate.py run --repo . --mode fast   # wiring lints, offline
python3 scripts/pengyos_gate.py run --repo . --mode full   # + every tool's verify.toml (Python and Rust) + recipe source checks
#   --base REF limits checks to what changed since REF

# Defconfigs are GENERATED. Edit the layer, then recompose.
scripts/compose-defconfigs.py            # rewrite configs/pengyos_*_defconfig
scripts/compose-defconfigs.py --check    # exit 1 if stale (a test runs this)

# Every config the overlays ship, loaded by the program the image ships (gate: shipped-configs).
# A new overlay file needs a check or a reason in scripts/shipped-configs.toml.
scripts/shipped-configs.py check [GLOB...]   # needs a built target tree

# Build an edition (targets come from the repo-root targets.toml; output goes to ~/build/pengyos/output/<target>/)
cd tools/pengyos-build
python3 -m pengyos_build list  --targets ../../targets.toml
python3 -m pengyos_build build pengyos-desktop --targets ../../targets.toml

# Boot headless under QEMU/KVM + UEFI and assert it reaches a login prompt
cd tools/pengyos-qemu-verify
python3 -m pengyos_qemu_verify boot ~/build/pengyos/output/<target>/images/<img> --uefi
```

Targets: `pengyos-core` (Core), `pengyos-server`, `pengyos-server-nvidia`, `pengyos-desktop` (the main Desktop), `pengyos-desktop-nvidia`.

Host gotcha: a trailing colon in `LD_LIBRARY_PATH` breaks Buildroot. `pengyos-build build` drops the empty and `.` entries Buildroot rejects, but run raw `make` or other host tools with `env -u LD_LIBRARY_PATH`.

`docs/qemu-testing.md` is the runbook for booting, SSH (`PENGYOS_AUTHORIZED_KEYS_FILE` at build time, then `--hostfwd tcp::2222-:22`), serial console, testing the installer, and screenshotting the Desktop via Xvfb + virgl. If you change an image or a board, build it and boot it; the unit tests alone are not enough.

## Architecture

### Buildroot external tree (`buildroot-external/`)
- **Defconfig layers.** `configs/layers/{core,server,desktop,nvidia-compute,nvidia}.config` are stacked per `configs/layers/editions.toml` to produce `configs/pengyos_*_defconfig`. Never hand-edit a generated defconfig. A symbol set in a later layer overrides the earlier one. Three lists *accumulate* in layer order instead: `BR2_ROOTFS_OVERLAY`, `BR2_ROOTFS_POST_BUILD_SCRIPT`, `BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES`. Put a package or overlay file in the **lowest** layer that needs it.
- **Boards map to layers.** `board/core` is the core layer, `board/server` the server layer, and `board/desktop` the desktop layer (each NVIDIA edition reuses its base edition's board; `nvidia-compute` and `nvidia` have no board). Each layer has a `rootfs-overlay/`, `post-build.sh`, and `linux.fragment`. The core `post-build.sh` runs first in every edition: SSH key injection, provenance, the SBOM, and the tool stubs. Post-image scripts are per edition. Shared installer-stick and os-release logic lives in `board/common/`.
- **Overlay rules.** Overlays land after packages and `/bin`, `/sbin`, `/usr/sbin` merge into `/usr/bin`. So never put a tool stub in an overlay; stubs go in `board/core/tool-stubs/`. An overlay `/etc/group` *replaces* the skeleton's copy, so it must keep `root:` (the gate checks this).
- **Authored recipes** live in `package/<name>/`. They are auto-included by `external.mk` but must also be `source`d in `Config.in`. Every `BR2_PACKAGE_*` symbol must resolve against Buildroot 2026.11 or one of these recipes. `external.mk` also holds overrides of stock Buildroot recipes (polkit/logind, gvfs MTP, PipeWire codecs, shared-mime-info, …), each with a comment saying why. Follow that pattern for new overrides.
- **COSMIC is a Buildroot package; our libcosmic apps are host-built.** The COSMIC compositor, shell and apps and `pop-launcher` are ONE package, `package/cosmic` (since 2026-10-28): every component in `scripts/cosmic-components.tsv`, cross-built with Buildroot's rustc into one cargo target dir (`output/<edition>/build/cosmic-<version>/target`) so libcosmic, iced and wgpu compile once for the set. Its sources are GitHub archives at the TSV's commits, hashed in `cosmic.hash`; `cosmic-sources.inc` and `cosmic.hash` are generated by `scripts/cosmic-recipe.py`, and `COSMIC_VERSION` is a digest of the TSV, the libcosmic pin, `scripts/cosmic-locks` and `board/desktop/cosmic-patches`, so changing any of them rebuilds the package. After changing one, rerun `scripts/cosmic-recipe.py` (a gate test fails on a stale `.inc`). Each component builds `--locked` against `scripts/cosmic-locks/<component>.Cargo.lock`, which PengyOS owns; cargo fetches the crates at build time into Buildroot's cargo home (the network is needed the first time). To change a dependency run `scripts/build-cosmic.sh --relock <component>`, review the printed diff, commit the lock and regenerate the recipe. bindgen (pam-sys, pipewire-sys) needs libclang, which comes from the build host (`/usr/lib/llvm-*/lib`). The PengyOS libcosmic apps (`pengyos-install-gui`, `pengyos-updates`, `pengyos-disks`, `pengyos-usage`, `pengyos-gamepads`, `pengyos-printers`, `pengyos-firmware`, `pengyos-machines`, and `pengy-games`, which carries the eight games: the `for app in` list in `build-cosmic.sh`) are still built with cargo on the build host by `scripts/build-cosmic.sh` into `$PENGYOS_COSMIC_BUILD/install-gui` (default `~/cosmic-build/install-gui`); a Desktop build needs a host provisioned with `scripts/provision-build-host.sh --desktop` for them. No host library is copied into the image: every library they link comes from a Buildroot package (`check-needed-libs.py` fails the build otherwise), and `libdisplay-info` is the `libdisplay-info-pengyos` fork because cosmic-comp needs `.so.3`. Flatpak is a recipe (`package/flatpak`). `board/desktop/post-build.sh` installs each component's data (schemas, icons, desktop files) from the package's build dir and copies the apps in; each app copy is guarded, so a host without them still builds an image that is silently missing them. Patches we carry on COSMIC live in `board/desktop/cosmic-patches/<component>/`. After changing one of our Rust apps, rebuild it (`scripts/build-cosmic.sh pengyos-updates`) before rebuilding the image. **`cosmic-files` and `cosmic-files-applet` are one cargo workspace** and the applet depends on the app crate with `desktop-applet`; they must be built as two separate cargo invocations (the TSV does), because a single `--workspace` build feature-unifies `desktop-applet` onto the app binary and the file manager then draws a second, interactive copy of its view on the desktop. The package fails the build if the app binary carries the feature.
- **NVIDIA containment.** `BR2_PACKAGE_NVIDIA_OPEN*` may appear only in the `nvidia-compute`/`nvidia` layers and the two NVIDIA defconfigs. `pengyos-desktop-nvidia lint` enforces this.
- Buildable targets live in the repo-root `targets.toml` (the only one; `pengyos-desktop-nvidia lint` reads it too).

### `tools/` — one bounded project per directory
Each tool follows a fixed contract: `README.md`, `spec.md` (the contract with acceptance criteria), `LICENSE` (MIT), `CHANGELOG.md`, a `verify.toml` (how the gate runs its tests), and real tests. For a new tool, write `spec.md` first. Tools keep their own semver; only images use the root `VERSION`.

Key runtime components shipped in images (as opposed to build-time tooling):
- `pengyos-install`, `pengyos-install-gui` (libcosmic), `pengyos-install-tui`: the installer.
- `pengyos-update`: the on-device A/B updater (`apply` / `rollback` / `status`).
- `pengyos-updates`: the Rust Desktop app and notifier.
- `pengyos-disks`: *Disks*, the Rust Desktop app that partitions, formats and mounts any drive, writes images to and ejects removable ones (over UDisks2). It locks the running system's own partitions.
- `pengyos-usage`: *Disk Usage*, the Rust Desktop app that shows what takes the space as a ring chart (read-only).
- `pengyos-gamepads`, `pengyos-printers`, `pengyos-firmware`: the *Gamepads*, *Printers* and *Firmware* (fwupd) Desktop apps.
- `pengy-solitaire`, `pengy-merge`, `pengy-blocks`, `pengy-floe`, `pengy-pong`, `pengy-invaders`, `pengy-lander`, `pengy-rogue`: the eight pack-in games, Desktop only. Each keeps its rules in a `std`-only `src/lib.rs`, its program in `src/cli.rs` (a headless `--replay`/`--headless` harness, which the tests and the gate drive) and its window in `src/app.rs` behind the `cosmic` feature. The image ships them as **one binary**, `pengy-games` (fat LTO folds the eight libcosmic copies: ~37 MB instead of ~250 MB), with `/usr/bin/pengy-<game>` symlinks; it dispatches on the name it was run as. A new game goes into its `GAMES` table (see `tools/pengy-games/README.md`).

Build and release tooling: `pengyos-build`, `pengyos-qemu-verify`, `pengyos-release` (`update-publish`, `download-publish`), `pengyos-sbom`. COSMIC packaging: `pengyos-cosmic-pkg`, `pengyos-cosmic-recipes`, `pengyos-cosmic-native-deps`.

### Install and update flow
See `docs/state-layout.md`. `pengyos-release update-publish` writes `update/<IMAGE_ID>/<YY.MM.N>/` (a manifest signed with ed25519, `rootfs.ext4.zst`, `bzImage`). On a machine, `pengyos-update apply`:
1. writes the rootfs into the other slot;
2. runs the **new image's** `/usr/lib/pengyos/update.d/*` steps;
3. sets `pengyos_try` so the next boot tries the new slot once;
4. `pengyos-update-confirm.service` (`confirm --boot`) keeps the new slot only if it reaches multi-user and passes the health checks (`update-health.d`); a trial that fails them, panics, hangs or hits emergency mode restarts into the old slot and is remembered as failed. `pengyos-update auto on` (opt-in) installs in a nightly window. See `tools/pengyos-update/spec.md`.

Updates never touch `data`. Update feeds match on `IMAGE_ID`. The UKI / systemd-boot / systemd-sysupdate design in `docs/install-update-architecture.md` is **parked**. Its tools (`pengyos-sysupdate`, `pengyos-bootchain`, `pengyos-uki`, `pengyos-bootcount`, and on 2026-10-27 `pengyos-secureboot-{enroll,keys}`, `pengyos-measured-boot`, `pengyos-btrfs-layout`, `pengyos-mutations`) were retired; anything retired before the 2026-10-07 squash lives only on the `main-prepublic` branch; `pengyos-install plan/install` are still in the tree but unused by any image.

## Conventions

- **Versioning.** Images use `YY.MM.N` from the root `VERSION` file. Bump it when publishing an image; a new month resets N to 0. `board/common/os-release.sh` writes `VERSION_ID`, `IMAGE_VERSION`, `IMAGE_ID`, and `BUILD_ID` (the git commit) from it.
- **Docs in the same change.** System-level changes get an entry in the root `CHANGELOG.md` (Keep a Changelog, under `[Unreleased]` or the image version). Tool changes go in that tool's `CHANGELOG.md`. Each directory's `README.md` must stay accurate. Open work lives as GitHub issues, not in a backlog file.
- **Small, atomic commits** whose messages say *why*.
- **Security boundary.** Release signing, update acceptance and privilege changes need a human's sign-off. Signing keys never live in this repo.
- **Pengy is never sandboxed** (principle 11 in `docs/principles.md`). Never add hardening to Pengy's units or processes (`pengy-web@.service`, pengy-cli, the Qt app): no `NoNewPrivileges`, `Protect*`, `Private*`, capability or syscall filters, no denying policy, no kernel lockdown that limits root. Pengy reaches root through its user's sudo, as at a terminal. Sandbox every *other* service as usual.
- **Licenses.** Prefer MIT/Apache-2.0 components. Any GPL/LGPL component or binary blob must be documented explicitly in `SPEC.md`.
