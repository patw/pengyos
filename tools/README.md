# `tools/` — the PengyOS toolkit and components

PengyOS is assembled by a **monorepo of small, bounded tools**. Each subdirectory
here is one of them: a self-contained project with its own README, license,
changelog, spec, tests and a pinned verifier. They fall into two groups:

- **The toolkit** — the tools that *build, verify, package, install, update and
  maintain* the distro (e.g. `pengyos-build`, `pengyos-qemu-verify`,
  `pengyos-sbom`, `pengyos-nightly`).
- **Components we author** — things the editions actually ship (e.g. the Rust
  Desktop apps `pengyos-updates` / `pengyos-disks`, the installer, `pengy-games`).

Prototypes that were measured but not shipped (`pengyos-jev`, `pengyos-stt-whistle`,
`pengyos-upscale`) live in [`../prototypes/`](../prototypes/), outside the gate.

Most tools have a `spec.md` (the contract) next to their README. Newer tools
written directly in the repo (`pengyos-update`, `pengyos-updates`) skip it; their
README is the contract.

## What a tool directory contains

```
tools/<id>/
├── README.md          # what it is + how to use it           (the entry point)
├── spec.md            # the contract: behaviour + acceptance criteria (frontier-authored)
├── LICENSE            # MIT, "Copyright (c) 2026 Pat Wendorf"
├── CHANGELOG.md       # Keep a Changelog
├── verify.toml        # how the tool is tested; the gate's full mode runs it
├── <package>/         # the tool itself (Python package / Rust crate / CMake project)
└── tests/             # its suite (the verifier runs this for real)
```

## Running a tool

```sh
# Python tools
cd tools/<id> && python3 -m pytest -q

# Rust tools
cd tools/<id> && cargo test
```

The **repo-level integration gate** lives at
[`../scripts/pengyos_gate.py`](../scripts/pengyos_gate.py). A tool's own suite is
self-consistent and can be green while the *integration* is broken, so the gate
runs an external check over the tree:

```sh
python3 scripts/pengyos_gate.py run --repo . --mode fast        # wiring lints (offline)
python3 scripts/pengyos_gate.py run --repo . --mode full        # + every tool's suite
```

## Index

| Tool | What it is |
|---|---|
| [`pengy-blocks`](pengy-blocks/) | *Glacier Blocks*: ten columns, twenty rows, seven pieces — falling blocks with a 7-bag, wall kicks, hold and a ghost (Rust, libcosmic). |
| [`pengy-floe`](pengy-floe/) | *Flappy Pengy*: flap a penguin through the gaps in drifting ice pillars, under an aurora (Rust, libcosmic). |
| [`pengy-games`](pengy-games/) | The eight Desktop games in one binary: `pengy-games GAME`, or `pengy-GAME` as a symlink to it — one libcosmic for all eight (Rust). |
| [`pengy-invaders`](pengy-invaders/) | *Thaw Invaders*: Space Invaders (1978) — the formation, three ice shields, one laser (Rust, libcosmic). |
| [`pengy-lander`](pengy-lander/) | *Ice Lander*: Lunar Lander (1979) — land the probe slow and level on a pad, moon or asteroid (Rust, libcosmic). |
| [`pengy-merge`](pengy-merge/) | *Icefloe 2048*: slide the ice floes, fuse equal ones, reach 2048 (Rust, libcosmic). |
| [`pengy-pong`](pengy-pong/) | *Penguin Pong*: Pong (1972) on an ice rink, against the penguin at three levels or a friend (Rust, libcosmic). |
| [`pengy-rogue`](pengy-rogue/) | *Ice Rogue*: Rogue (1980) — five floors down to The Thaw, permadeath (Rust, libcosmic). |
| [`pengy-solitaire`](pengy-solitaire/) | *Frostbite Solitaire*: Klondike, draw three, drag and drop (Rust, libcosmic). |
| [`pengyos-appimage`](pengyos-appimage/) | Inspect AppImages, add them to the app launcher, and find the libraries they need. Never runs or unpacks one. Shipped on Desktop. |
| [`pengyos-attest`](pengyos-attest/) | A tamper-evident, append-only hash-chained attestation log for PengyOS: record build and change events as an append… |
| [`pengyos-build`](pengyos-build/) | Reproducible Buildroot build driver for PengyOS targets: drive a named target declared in targets.toml through a pi… |
| [`pengyos-cosmic-build`](pengyos-cosmic-build/) | The wiring lane that closes the gap between the COSMIC recipes' placeholder 'shapes' and a real Buildroot build. |
| [`pengyos-cosmic-native-deps`](pengyos-cosmic-native-deps/) | Buildroot recipes for the native (non-Rust) dependencies COSMIC needs that 2026.08 does not ship — the closing BR2_… |
| [`pengyos-cosmic-pkg`](pengyos-cosmic-pkg/) | The COSMIC packaging engine: turn a git Rust component (a component manifest — URL + pinned tag + Cargo.lock) into… |
| [`pengyos-cosmic-recipes`](pengyos-cosmic-recipes/) | Manifest-driven Buildroot cargo recipes for the COSMIC desktop components, built on top of the pengyos-cosmic-pkg e… |
| [`pengyos-desktop-nvidia`](pengyos-desktop-nvidia/) | Containment lint for the opt-in NVIDIA editions, Server and Desktop (package `nvidia-open`): the proprietary driver stays out of every default image. |
| [`pengyos-disks`](pengyos-disks/) | *Disks*: every drive and its partitions; create a partition table, create, format, grow and delete partitions, mount, swap; format, write images to and eject USB sticks and cards. The running system's own partitions are locked (Rust, libcosmic, over UDisks2). |
| [`pengyos-firmware`](pengyos-firmware/) | *Firmware*: the devices fwupd can update, what is on offer, and Update all / just this one, with update notifications (Rust, libcosmic, over fwupd). |
| [`pengyos-fans`](pengyos-fans/) | Fan profiles (quiet, balanced, full, firmware) and per-fan curves. `detect` maps each fan control to its fan; on a Nuvoton board the profile is written into the chip's own curve, so nothing has to keep running; USB fan controllers and fans that follow the GPU get a software curve from a small service that hands them back (chip curve, device mode, else full speed) when it stops. Laptops: firmware profiles. Server and Desktop. |
| [`pengyos-hwmon`](pengyos-hwmon/) | *Hardware Monitor*: temperatures, fans, voltages, clocks, utilization, power and SMART in one dense table with Value/Min/Max. Limits come from the kernel's own `*_crit`/`*_max` (read from sysfs when lm-sensors hid them), then a CPU family table, and the reason is shown. A COSMIC window with a per-sensor warning/critical editor on the Desktop; a terminal view (ratatui) on the Server and over ssh; `--check` prints every sensor as text (Rust, over HWall's collectors). A Fans view (profiles and per-fan curves over `pengyos-fans`) and a Fans panel applet (`--applet`). Desktop and Server. |
| [`pengyos-firewall`](pengyos-firewall/) | Open and close this machine's own ports on top of the default-deny nftables ruleset: one rule file per port in `/etc/pengyos/nftables.d/`, checked with `nft -c` before reload. Every edition. |
| [`pengyos-services`](pengyos-services/) | What this machine serves: for every unit, Quadlet and VM, whether it runs, starts at boot (and why), listens, and is reachable from the LAN through the firewall, with real memory use and the problems that need fixing. Read-only. Every edition. |
| [`pengyos-ssh-password`](pengyos-ssh-password/) | SSH password logins on or off (keys only is the default). `on` writes an `sshd_config.d` drop-in and a login reminder, checked with `sshd -t`; `off` refuses while no account has a key; root never logs in with a password. The installer's "Keys or password" runs it. Server and Desktop. |
| [`pengyos-gpu-memory`](pengyos-gpu-memory/) | How much system RAM an AMD GPU may map (GTT), and `set` to raise it (Strix Halo and other APUs: the BIOS carve-out stays minimal, the GPU maps RAM instead). Writes one modprobe.d file; ceiling RAM minus 4 GiB. Server and Desktop. |
| [`pengyos-backup`](pengyos-backup/) | Encrypted, deduplicated backups over restic (`package/restic`): jobs in `/etc/pengyos/backup.d`, read from btrfs read-only snapshots in a private mount namespace, to SFTP, a disk or S3/B2; retention, a monthly read-back check, alerts through `pengyos-alert`; `status`/`snapshots --json` for programs. Shipped in the Server overlay. |
| [`pengyos-alert`](pengyos-alert/) | Send an alert over ntfy and/or SMTP mail (and always the journal): smartd's hook, `OnFailure=pengyos-alert@%n.service` on the Server's timers and unattended update, the monitor's disk-full check. Secrets in a root-only `alert.cred`; one alert per condition per `REPEAT_HOURS`. Server and Desktop. |
| [`pengyos-shares`](pengyos-shares/) | Share folders over SMB with the kernel's ksmbd server: shares in `/etc/ksmbd/ksmbd.conf`, share passwords in `ksmbdpwd.db`, port 445 opened to LAN ranges only while a share exists. Server and Desktop. |
| [`pengyos-vm`](pengyos-vm/) | Run QEMU/KVM VMs as the user: `create` from an ISO or image, `start`/`stop`/`console`/`ssh`/`vnc`, `autostart`; NAT with forwards, or `bridge enable` for a LAN bridge (wired only; setuid `qemu-bridge-helper` limited to `pengyos-br0`). `pengy-vmm` is the same in a browser (127.0.0.1:5100, token). Server and Desktop. |
| [`pengyos-remote`](pengyos-remote/) | Remote desktop from the shell (Desktop): `password`, `on [--local]`, `off`, `status`, `forget`. Runs `pengyos-rdp-server` as a user unit in the desktop session; password and certificate in `~/.config/pengyos-remote`. |
| [`pengyos-rdp-server`](pengyos-rdp-server/) | The RDP server (Rust, host-built): the logged-in COSMIC session through the desktop portal and PipeWire, served by a vendored, patched ironrdp-server (ledgered fork). |
| [`pengyos-remote-desktop`](pengyos-remote-desktop/) | "Remote Desktop" (Desktop): a COSMIC window over `pengyos-remote`: on/off, where to connect, the RDP password, ask again. |
| [`pengyos-sharing`](pengyos-sharing/) | "File Sharing" (Desktop): a COSMIC window over `pengyos-shares` — what is shared and the `\\host\name` / `smb://host/name` addresses, share a folder, change or stop one, set your share password. Changes run `pkexec /usr/bin/pengyos-shares`; wheel needs no password (`60-pengyos-shares.rules`). |
| [`pengyos-gamepads`](pengyos-gamepads/) | *Gamepads*: list the attached game controllers and joysticks and test their buttons, sticks, triggers and D-pad live (Rust, libcosmic, over evdev + sysfs). |
| [`pengyos-camera`](pengyos-camera/) | *Camera*: live webcam preview, real-time microphone peak/clipping meter with PipeWire gain slider and 3-second playback test, photo capture (`~/Pictures/`), and video recording (`~/Videos/`), or audio alone (`~/Music/`) when there is no camera (Rust, libcosmic, over ffmpeg + PipeWire). |
| [`pengyos-vidclip`](pengyos-vidclip/) | *VidClip*: open a video, mark IN/OUT on the timeline (instant scrub with sound), export the clip: stream copy, or re-encoded to H.264/H.265/AV1/VP9 on the CPU or a tested GPU encoder (NVENC, VA-API), with loudness-normalized audio. `--export` does the same from a terminal (Rust, libcosmic, over ffmpeg). |
| [`say`](say/) | Text to speech (Desktop): `say "text"` for agents and people, and `sd_kitten`, the speech-dispatcher module that makes it the system voice (Firefox's Web Speech API, `spd-say`). KittenTTS 2 mini on the CPU, offline, run with tract (pure Rust). |
| [`pengyos-lighting`](pengyos-lighting/) | Lighting (Desktop): a COSMIC window over `pengyos-rgb` — fifteen pattern cards (pengyos-rgb's examples), brightness, keep-at-boot, a colour with a motion of your own, and the LED count of fan/strip headers. |
| [`pengyos-rgb`](pengyos-rgb/) | RGB light shows (Desktop): `pengyos-rgb set`/`play`/`off` drive keyboards, mice, GPUs, RAM, motherboards and strips through OpenRGB's SDK server, from TOML scene files an agent writes (layers, steps with crossfades, eleven effects). A socket-activated daemon (Rust) owns the frame loop; `--keep` replays a scene at boot. |
| [`pengyos-printers`](pengyos-printers/) | *Printers*: add and remove printers, manage the print queue and print a test page (Rust, libcosmic, IPP to CUPS' local socket). |
| [`pengyos-guest`](pengyos-guest/) | Declarative distrobox/podman guests (Lane 4) — the dev box: `pengyos-guest enter dev`. Ships in Server/Desktop images with the `dev` (and on NVIDIA `cuda`) guest. |
| [`pengyos-install`](pengyos-install/) | The edition-agnostic install engine for PengyOS. |
| [`pengyos-install-gui`](pengyos-install-gui/) | A libcosmic-native graphical installer for PengyOS Desktop. It drives pengyos-install through a pure, headless view… |
| [`pengyos-install-tui`](pengyos-install-tui/) | The Core/Server console installer: full screen (curses) with a line-by-line fallback; imports SSH keys from GitHub, a URL or another machine. |
| [`pengyos-layout`](pengyos-layout/) | The declarative disk/layout planner for PengyOS installs (ESP + A/B + data, optional LUKS2). |
| [`pengyos-nightly`](pengyos-nightly/) | The nightly maintenance loop: observe upstream, triage CVEs with the local model, email a report, batch the allowed fixes into one boot-checked testing release, and a web page to approve or deny what it recommends. |
| [`pengyos-postmortem`](pengyos-postmortem/) | Why did that session end? One read-only command over the journal. Shipped on Server and Desktop. |
| [`pengyos-qemu-verify`](pengyos-qemu-verify/) | A headless QEMU/KVM boot-test harness for PengyOS: boot a PengyOS disk image under QEMU (q35), wait for readiness m… |
| [`pengyos-recipe-lint`](pengyos-recipe-lint/) | A linter for the Buildroot package recipes PengyOS authors. It parses .mk/.hash recipe pairs and reports violations… |
| [`pengyos-release`](pengyos-release/) | Publish a signed, versioned PengyOS release to a local update feed. |
| [`pengyos-sbom`](pengyos-sbom/) | Turn Buildroot legal-info / show-info manifests into a valid SPDX 2.3 SBOM (and CycloneDX 1.5), with ed25519 signin… |
| [`pengyos-server-toolset`](pengyos-server-toolset/) | The Server edition's remote-admin comfort set for PengyOS. It ships two things, both validated by a pytest suite: |
| [`pengyos-sign`](pengyos-sign/) | Minimal, modern artifact signing for PengyOS. |
| [`pengyos-themes`](pengyos-themes/) | *Themes*: icon themes (checked downloads from a curated catalogue), colour themes (cosmic-themes.org, files, our own) and Looks that pair them, per user, with undo. The *Themes* window (System folder) and CLI in one binary; also generates the Desktop's default look and keeps Papirus Dark/Light matched to the mode (Rust, libcosmic). |
| [`pengyos-update`](pengyos-update/) | The on-device A/B updater: read the signed feed, write the release into the other root slot, boot it once, keep it only if it comes up (`status`/`check`/`apply`/`rollback`/`channel`). |
| [`pengyos-updates`](pengyos-updates/) | *PengyOS Updates*: the Desktop app + notifier (Rust, libcosmic) over `pengyos-update`. |
| [`pengyos-usage`](pengyos-usage/) | *Disk Usage*: what is taking the space, as a ring chart you click into beside a ranked list; your home or any filesystem, read-only (Rust, libcosmic). |
| [`pengyos-webui`](pengyos-webui/) | `pengyos-webui status\|on\|off` — serve the Pengy web UI as a named user (Server/Desktop): the `pengy-web@.service` system template, `User=%i`, loopback by default, state in `/etc/pengyos/webui.conf`. The UI has no login. |
