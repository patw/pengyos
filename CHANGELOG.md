# Changelog

All notable changes to **PengyOS** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Releases (the OS images) use **calendar versions, `YY.MM.N`**: `26.09` is the
release line (year and month), `26.09.3` the fourth image published that
month. The number lives in [`VERSION`](VERSION); see CONTRIBUTING.md
("Versioning"). Individual tools under
[`tools/`](tools/) each keep their own `CHANGELOG.md`.

> This file records the **system-level** milestones — a build that boots, an
> edition that becomes real, an install/update decision that lands, and the
> integration findings that got us there. Per-tool change history lives with the
> tool. For the *current* state of each edition, see the edition table and the
> "What isn't ready" list in [`README.md`](README.md).

## [Unreleased]

### Fixed: Waddle back on the mimalloc it is built for
- 26.12.22 moved mimalloc to 3.7.2, but Ladybird (Waddle) 2026.50.0 is written
  for mimalloc 2's heap API and cannot link against 3. It kept running only
  because the old 2.2.7 library was left behind in the image. mimalloc is back
  at 2.2.7, Ladybird's own pin; the 3.x files are gone; the nightly no longer
  offers 3.x.

### Fixed: *Turn screen off after* left some monitors on
- A monitor that drops off HDMI or DisplayPort when it powers down (an LG on
  behobasement) came straight back as a new output, which COSMIC starts
  powered on, so the screen relit seconds after it turned off and stayed on.
  cosmic-idle now powers off any output that appears while the screen is off
  (`cosmic-patches/cosmic-idle/0002`). Input still wakes every screen.

### Added: `waddle-import`, bookmarks and open tabs from another browser
- `waddle-import firefox` brings Firefox's bookmarks (toolbar, menu, other,
  mobile) and its open tabs (one folder per window) into Waddle;
  `waddle-import chrome` brings Chrome's or Chromium's bookmarks; `waddle-import
  html FILE` reads any browser's bookmarks.html export. Everything lands in one
  folder, "Imported from <browser>", which a second run replaces; the previous
  file is kept as Bookmarks.json.before-import. Firefox can stay open; Waddle
  must be closed. `--dry-run` shows what it would import.
- Passwords are not imported, on purpose: move them with your own password
  manager's import (Firefox: Passwords > ... > Export). Cookies and history are
  not imported either. A one-time move, kept outside the
  browser so it adds nothing to the Ladybird patches.

### Changed: Ladybird is now Waddle, the PengyOS browser
- The browser in the image (Ladybird) is shipped under its own name, Waddle,
  with its own icon, and is pinned in the default dock after Files. Its About
  page says it is based on Ladybird. `waddle` starts it; `ladybird` still works.
- It starts ready to use: the first launch opens the PengyOS docs instead of
  Ladybird's setup pages, Google is the default search and tabs stay on top.
  PengyOS updates it with the image (this build has no update check of its own).
- Its settings, bookmarks and history move from `~/.config/Ladybird` (and the
  matching data and cache folders) to `Waddle` on its first launch.
- Firefox stays the default browser for links.

### Added: VidClip, the video clipper
- Desktop app `pengyos-vidclip` (Applications → Utilities, and Files' Open
  With for videos): mark IN/OUT on a scrubbable timeline and export the clip,
  stream-copied or re-encoded (H.264, H.265, AV1, VP9) on the CPU or a GPU
  encoder that passed a test encode (NVENC, VA-API), with loudness-normalized
  audio. `pengyos-vidclip --export` does the same from a terminal. A port of
  the operator's VidClipQT prototype to Rust and libcosmic.

### Added: FFmpeg encodes H.264, H.265, AV1 and MP3
- FFmpeg could decode nearly everything but re-encode only to WebM (VP9 + Opus),
  so an MP4 export failed with `Unknown encoder 'libx264'`. It now has x264,
  x265, SVT-AV1 (a new recipe: Buildroot ships no AV1 encoder) and LAME, on
  the Server and the Desktop. AAC stays FFmpeg's own encoder (fdk-aac would
  need FFmpeg's nonfree build).
- Also VMAF quality scoring (`libvmaf` filter; a new recipe), high-quality
  resampling (soxr) and subtitle burn-in (libass).

### Added: NVIDIA hardware video encode in FFmpeg
- On the NVIDIA editions FFmpeg now has `h264_nvenc`, `hevc_nvenc` and
  `av1_nvenc` (AV1 on RTX 40 and newer) and NVDEC decode. The driver always
  shipped the libraries; FFmpeg was built without them. New build-time recipe:
  nv-codec-headers (MIT, headers only).

### Added: AMD hardware H.264/H.265 (Mesa's patented codecs)
- Mesa was built with only its royalty-free video codecs, so an AMD GPU had no
  hardware H.264/H.265 at all: Firefox decoded H.264 on the CPU and FFmpeg's
  `h264_vaapi`/`hevc_vaapi` failed. Desktop Mesa now builds them
  (VA-API and Vulkan video). Intel already had them through its own driver.

### Added: Ladybird on the Server, as the headless browser
- The Server now has Ladybird for agents and scripts: `ladybird-driver --headless`
  (WebDriver), or `ladybird --headless=screenshot|text|layout-tree URL`. It runs
  with no display and no GL driver (Qt's default platform is `offscreen` on the
  Server, and it paints on the CPU). DejaVu fonts come with it; no CJK font.
- A fifth Ladybird patch lets it build without PipeWire (the Server has none), so
  the camera service has no backend there. The recipe now names what it needs
  instead of relying on the Desktop having it: xcb-util-wm, PipeWire when present,
  and the GLES2 headers (libglvnd's GLES dispatch, no driver).
- Root filesystems: Server 1536M -> 1936M, NVIDIA Server 2200M -> 2600M
  (Ladybird adds 314 MiB there).

### Added: Ladybird, the backup browser (Desktop)
- Ladybird 2026.50.0 (alpha) is built into the Desktop image from source, with its
  WebDriver (`ladybird-driver`) and the `js`/`wasm` shells. Firefox stays installed
  and stays the default browser; links open in Ladybird only while Firefox is not
  installed yet (it comes from Flathub on first boot).
- No vcpkg: every dependency is a Buildroot recipe. New recipes: skia (m148) with a
  host gn, ANGLE (its OpenGL backend, built with WebKit's CMake build like Ladybird's
  vcpkg port) with Chromium's zlib, ffmpeg-ladybird (the suffixed FFmpeg Ladybird
  loads), simdjson, simdutf, fast-float, zmij, mimalloc, vulkan-memory-allocator,
  wuffs and LLVM libc's math headers. Enabled from Buildroot: ICU, SDL3, libedit,
  libavif, libyuv, Qt Positioning, Qt's Vulkan support, curl websockets and WebP
  demux.
- Ladybird patches (build fixes: a CMake job-pool bug, a warnings-as-errors
  switch for our newer rustc, a Qt without xcb, ICU 78.2) and Ladybird's own patches
  to skia and its FFmpeg are ledgered in `divergence.toml`. The fork budget is now
  at its cap (10).
- libidn2 is now enabled explicitly on the Desktop: ICU made libpsl drop it, and
  curl, GnuTLS, ostree, wget and ping link it.

### Security: dependency bumps from the 2026-12-09 audit
- serde_json 1.0.157 in every COSMIC component lock and every Rust tool lock (was
  1.0.151 in the installer and Updates, 1.0.154 elsewhere): deeply nested JSON
  overflowed the stack.
- The RDP server's zstd-safe 7.3.0 → 7.4.0, for twelve memory-safety advisories in
  the compression its encoder uses.
- url 2.5.9 (cosmic-comp, pop-launcher and 23 tools: a nested `blob:` URL overflowed
  the stack), rustix 1.1.6 (23 tools: undefined behaviour in the xattr calls), tokio
  1.53.3 (six tools: AsyncFd I/O safety, plus mpsc and timer fixes) and the RDP
  server's libz-sys 1.1.31 (its build script printed the build environment). rsa and
  curve25519-dalek stay: the RDP server's auth crates pin them exactly, and nothing here
  builds dalek's AVX-512 backend.

### Fixed: two ways for an app to crash the Desktop session (2026-12-09)
- The COSMIC compositor could panic, ending the session, on a window-management
  request for a window that had already closed, or when an app released its
  window-manager connection. Both requests are now ignored safely (one upstream
  fix carried early, one of our own; `cosmic-patches/cosmic-comp/`).

### Added
- The download page offers the Core disk image again, for virtual machines only
  (`pengyos-vm run --image URL`), at the foot of the page; `release.sh` publishes it with
  each release that builds Core. It stays off the update feed.

### Changed: the download and update pages link to the rest of the site (2026-12-08)
- /download/ and /update/ carry the site's navigation; /update/ lists each release
  once instead of once per feed id; /download/latest.json gives programs and agents
  the current media with checksums (pengyos-release 0.17.0).

### Fixed: every app in one Applications folder (2026-12-08)
- Camera (Utilities), Printers and Lighting (System) sat loose among the core COSMIC
  apps; Disks and Hardware Monitor (System), Disk Usage and Pengy Web UI (Utilities)
  showed up in both folders. A test now holds each PengyOS app to exactly one.
- Lighting warns when the OpenRGB app (often the Flatpak) is running or starts at
  login, since both drive the same lights, and can stop it starting at login.

### Added: light shows from a description, pengyos-rgb (2026-12-08)
- `pengyos-rgb` (Desktop): `set COLOR`, `play SCENE`, `off`, `devices`, `--keep`.
  A scene is a small TOML file (layers, eleven effects from breathe to fire,
  steps with crossfades) that an agent writes from "make my lights look like a
  campfire"; `/usr/share/doc/pengyos-rgb/scenes.md` is its reference, and the
  pengyos skill and pengyos.txt point there. No OpenRGB app needed.
- `pengyos-rgb.socket` is on by default; the first request starts the daemon and
  OpenRGB (still not enabled by itself, so nothing probes the SMBus until someone
  asks for lighting). A `--keep` scene plays again at boot.
- Flashing above 3 times a second is refused (WCAG's three-flash limit).
- Lighting app: fifteen patterns as cards (aurora, ocean, campfire, storm, rainbow,
  code rain, Christmas, ...), brightness, "keep after a restart", Off, a colour with
  a motion of your own, and the LED count of fan headers. The same patterns are
  `pengyos-rgb example` / `play NAME` for the terminal and agents.

### Fixed: OpenRGB is off by default, as intended (2026-12-07)
- 26.12.14 enabled `openrgb.service` on every Desktop: the image's preset-all enables any
  unit no preset file names, and none named it. Its detection probes every SMBus and I2C
  bus at boot. A preset line now keeps it disabled until something asks for lighting.
  (behobasement's i2c_designware "lost arbitration" messages, blamed on it at first, come
  at every boot with or without OpenRGB.)

### Added: OpenRGB server, the base of pengyos-rgb (2026-12-06)
- Desktop ships OpenRGB 1.1 as `openrgb.service`: `openrgb --server` as the
  openrgb user, on 127.0.0.1:6742 only (the SDK protocol has no authentication;
  IPAddressDeny keeps it local), with CAP_SYS_RAWIO as its one capability (for
  /dev/port on Super I/O boards). Not enabled by default: detection probes the
  SMBus. `systemctl enable --now openrgb.service` turns it on.
- Device access covers every device upstream supports: 60-openrgb.rules is
  generated at build time by the binary itself (`--print-udev-rules`), with each
  `uaccess` tag turned into group openrgb. hidraw nodes of keyboards and mice are
  keystroke-readable, so they go to the service account, not to every seat user
  and app. 70-pengyos-rgb.rules (i2c and /dev/port for the seat user, for an
  OpenRGB Flatpak) is unchanged.
- No GUI entry yet: OpenRGB's own GUI would run its own detection beside the
  service. The pengyos-rgb CLI, the effects daemon and a lighting UI come next,
  over this service.
- New in the image: hidapi 0.15 (hidraw backend; OpenRGB's hotplug fork is not
  used, so a newly plugged USB device needs a rescan) and mbedtls 3.6.
- One build-fix patch (ledger `openrgb-release_1.1-build-fix`): OpenRGB.pro added
  the build machine's /usr/include/mbedtls and /usr/lib/mbedtls to a cross build.

### Changed: old NVIDIA Flatpak runtimes are removed on update (2026-12-07)
- A driver bump left the previous driver's GL.nvidia-*/GL32.nvidia-* pair installed (behopc kept
  615's, ~1.6 GB, after 620). The update step now uninstalls every pair except the new system's
  and the running system's (the rollback slot), and only once the new pair is in place. The boot
  fallback never removes one.

### Fixed: the 32-bit NVIDIA Flatpak runtime is installed too (2026-12-07)
- 26.12.12's update step looked for 32-bit runtimes by architecture, but Flatpak lists them as
  x86_64 refs (`org.freedesktop.Platform.Compat.i386/x86_64/26.08`, `GL32.*`), so it never
  matched: behopc got GL.nvidia-620-85-02 without GL32, and 32-bit Steam games would fail. It now
  goes by name (`*.i386`, `GL32.*`). Machines that missed it get it from
  pengyos-flatpak-nvidia.service at the next boot.

### Changed: dev box on Ubuntu 26.04 LTS (2026-12-07)
- `pengyos-guest`'s `dev` box (Server and Desktop) builds on Ubuntu 26.04 (was 24.04); existing
  boxes are kept until destroyed. Machines' New box: Ubuntu 26.04 LTS first, 24.04 kept, Fedora 45
  instead of Fedora 43 (end of life). The `cuda` guest stays on CUDA 13.1 / Ubuntu 24.04.

### Fixed: Flatpak apps keep the NVIDIA GPU across driver updates (2026-12-07)
- A Flatpak app gets the NVIDIA userspace from org.freedesktop.Platform.GL{,32}.nvidia-<driver
  version>, which must match the kernel driver exactly. Nothing installed the 620 pair, so
  after 26.12.11 Steam (Flatpak) died at eglInitialize on behotv until the COSMIC Store
  updated it. Desktop: a new update step (60-flatpak-refresh) installs the pair for the NEW
  system's driver during `pengyos-update apply`, before its first boot; a boot-time unit
  (pengyos-flatpak-nvidia.service, also started by the NetworkManager dispatcher) installs
  it for the running driver when the step could not (offline update). Only on machines that
  load the nvidia module; old pairs stay for a rollback.
- An OS update now also runs `flatpak update` on the system installation, so the browser,
  Steam and the other apps get their fixes with it (masked or pinned apps are left alone).
  `flatpak = drivers` or `flatpak = off` in /etc/pengyos/update.conf turns that down. The
  step never fails an update: Flathub being down only leaves the apps as they were.

### Changed: NVIDIA driver 620.85.02 (2026-12-06)
- nvidia-open 615.78.08 -> 620.85.02, NVIDIA's current feature branch (Server NVIDIA,
  Desktop NVIDIA). The driver's CUDA level goes 13.4 -> 13.5; older CUDA runtimes keep
  working (basalt's 13.1 on behoserver).
- 620 fixes RTD3 under Linux 7.3 upstream (NVIDIA/open-gpu-kernel-modules#1507, closed
  2026-12-02): nv-pci.c no longer opens the PCI config file from the probe kthread. Our
  0001 patch and its ledger entry (`nvidia-open-615.78.08-fork`) are gone.
- Same install list as 615; no GPU dropped from the open modules (the RTX 5060 Ti and the
  RTX 3070 Ti Laptop GPU are both supported). The modules build against Linux 7.3.8.

### Changed: Buildroot 2026.11 (2026-12-06)
- Desktop: a preset keeps getty@.service disabled, matching the existing tty1
  mask; systemd 262's preset-all fails on a preset that would enable a masked unit.
- Desktop: Samba 4.25's unused `libsmbpasswdparser-private-samba.so` (an AD DC
  library, built without its RUNPATH) is no longer shipped.
- pip reinstalls again: our system-certificates link in pip's certifi is removed
  before pip installs (pip's installer refused to overwrite it on the 26.3 bump).
- Mesa 26.2 no longer takes `-Degl-native-platform=drm` (the DRM and Wayland EGL
  platforms are detected at run time); the override in external.mk is dropped.
- 117 package versions move, among them systemd 258 -> 262, LLVM/Clang 22 -> 23,
  Mesa 26.2, GRUB 2.16, glib 2.90, NetworkManager 1.58, Rust 1.99 and Go 1.27.4.
  OpenSSL goes from 3.6.5 to 3.5.10, the LTS line (supported to 2030-04-08); only
  OpenSSL's own files use 3.6-only symbols, so nothing else needs rebuilding for it.
- The toolchain stays put: 2026.11 dropped its 7.1 headers choice, and left as it
  was the config silently fell to "really old" headers, lost glibc and with it
  systemd, bash and Python. core.config now pins the headers by version (7.1.13)
  and binutils at 2.45, so the move is incremental per package, not a full rebuild.
  Buildroot does not check a manually versioned headers tarball, so external.mk
  checks it against patches/linux-headers/7.1.13/linux-headers.hash.
- Go 1.27.4 contains the net/http fix carried as patches/go-src (CVE-2026-97054;
  the patch reverse-applies), so that patch and its ledger entry are gone.
- The tag is signed by Peter Korsgaard (F0A5 89A5 ... E016 E856, a key every
  public copy still shows expired in 2024) and the release tarball by his DSA
  release key (AB07 D806 ... 59C3 6319); the tarball's tree equals the tag's
  apart from the prebuilt manual.
- systemd 259-262 checked against our tree: no Type=notify-reload units, no
  UnsetEnvironment=, no journalctl -F with filters, no /run/udev/control probes.
  SysV scripts are gone in 260; the only one in our images (fuse3) duplicates
  sys-fs-fuse-connections.mount. The journal default became persistent; /var is
  already persistent here.

### Changed: Linux 7.3.8 (2026-12-06)
- Stable point releases 7.3.5 through 7.3.8, about 4,900 fixes. linux is
  report-only in the nightly, so it moves by hand.
- The tarball's sha256 is in patches/linux/7.3.8/linux.hash, from kernel.org's
  sha256sums.asc (good signature from the checksum autosigner,
  B8868C80BA62A1FFFAF5FDA9632D3A06589DA6B1).
- The nvidia-open RTD3 patch relies on `scoped_with_init_fs()` and the kthread
  nullfs root; none of the four releases touches either. 7.3.6 fixes a
  `setns()` error path (the fs_struct copy failing), which only matters when
  an allocation fails.

### Fixed: grey COSMIC icons instead of Papirus after the 1.12 upgrade (2026-12-02)
- After updating to 26.12.3/26.12.4, Files and the other COSMIC apps drew
  COSMIC's own grey icons (operator, beholaptop). COSMIC 1.12 reads the icon
  theme from each mode's theme, not from `CosmicTk`, and copies the old setting
  across only when Settings → Appearance is opened. The image's default themes
  now name Papirus-Dark / Papirus-Light per mode, and `pengyos-themes` 0.4.0
  writes icons where 1.12 reads them and copies an upgraded user's choice
  across at login (`follow`). It was still built against 1.11's libcosmic; a
  test now ties it to the Desktop's pin.

### Fixed: the Desktop's wallpaper after COSMIC 1.12 (2026-12-02)
- 26.12.3's desktop was plain grey. cosmic-bg 1.12 reads its config per theme
  mode (`com.system76.CosmicBackground.Dark` and `.Light`); the image shipped
  only the shared config it read before, so neither mode had a wallpaper
  ("No source for wallpaper"). Both per-mode defaults now name PengyOS's
  wallpaper; a wallpaper a person picked is kept (cosmic-bg seeds the per-mode
  configs from their own shared one). features-required claims both. Found on
  behobasement from the testing feed.

### Changed: COSMIC epoch-1.12.0 (2026-12-02)
- The Desktop moves from epoch-1.11.0 to **epoch-1.12.0** (tagged 2026-12-01):
  26 components, libcosmic be7937d5 (what 384 of the 400 libcosmic entries in
  the 1.12 locks resolve to), all 26 cargo locks re-resolved (one new git
  source, pop-os/system-updater, behind cosmic-settings' `pop-os` feature,
  which we do not build).
- What the image gains, among others: no panel flicker from a gamma table
  Plymouth left set; no compositor crash when monitors wake; audio controls
  that survive a PipeWire restart (behotv's watchdog restarts it); Files copies
  that cannot be truncated, moves between disks that sync before deleting, and
  MTP copies through gio; Bluetooth pairing and headset fixes; theme bundles
  ("Constellations") and a cursor size setting.
- Upstream defaults we take as they are: natural (reversed) scrolling on
  touchpads, and server-side window decorations (mostly for Qt apps). Both are
  one switch in Settings.
- Carried patches: four dropped because upstream has them (Store's appstream
  refresh; the portal's screencopy race, empty-share consent and double-answer
  panic); Files' zip symlink guard and desktop icon positions, and the
  notifications applet wait, rebased; the rest apply unchanged.
- build-cosmic.sh fixes found on the way: it discarded the last run's pin only
  after moving a component (git refused the move), and fetched only branch
  heads, which miss two of the commits this epoch pins.

### Added: text to speech, `say`, and a system voice for Firefox (2026-12-02)
- **`say`** (tools/say, Desktop): `say "Build finished"` speaks with the
  KittenTTS 2 mini model, offline on the CPU, in pure Rust (tract, with two
  small fixes carried: divergence.toml `tract-0.23.11-fork`). Agents are the
  main users; `say --help` has the rest.
- **speech-dispatcher** is now on the Desktop, socket-activated per user and
  playing through PipeWire, with `say` as its only synthesiser (`sd_kitten`).
  Firefox's Web Speech API (its Flatpak is allowed the socket) and Chromium
  get voices; the "no speech synthesis voices" warnings stop. Buildroot builds
  speechd for OSS with a system service; `external.mk` rebuilds it for
  PipeWire with the upstream user units.
- `say` goes through speech-dispatcher when it is listening, so the model stays
  loaded between calls and speech from several programs queues. The module
  loads the model on the first message and lets it go after 2 idle minutes
  (43 MB idle, ~430 MB speaking).
- Measured on beholaptop: 1.2-1.5x realtime; up to ~1.3 GB for one very long
  sentence (tract's convolution scratch; a fix in tract is future work).

### Added: Camera records audio alone when there is no camera (2026-12-02)
- With no camera (unplugged, or a laptop camera switch off, which disconnects
  it), Camera's Record button becomes **Record Audio** and saves the default
  mic to `~/Music/` (`.m4a`). A camera lost mid-recording now ends the file
  and says so, instead of recording on with a frozen picture. File names use
  local time. The `ideapad_acpi` `camera_power` "switch is off" check is gone:
  it read off on beholaptop with the camera working. See
  `tools/pengyos-camera/CHANGELOG.md` 0.2.0.

### Fixed: Camera's preview runs at the camera's full rate, the window shows every control, and the mic meter reads a quiet room as quiet (2026-12-02)
- **The preview was ~9 fps.** ffmpeg opened the webcam with no format, and UVC
  cameras hand out raw YUYV at 1280x720 first, which USB 2.0 carries at ~9 fps;
  `-r 24` then padded it with duplicates. Camera now asks `ffmpeg -list_formats`
  and opens MJPEG at 30 fps: 640x360 for the preview, 1280x720 for recordings
  (measured on beholaptop: 177 frames in 6.1 s, where it got 55 in 6).
- **The window hid Record, Take Photo and the whole mic section** (COSMIC
  opened it ~512 px tall). The preview now takes the height the controls
  leave, with a 600x560 minimum, so they are always on screen.
- **A silent room filled a third to half of the mic meter**: the bar showed
  peaks on a -60..0 dBFS scale. It now shows a VU-style RMS level on
  -50..0 dBFS (beholaptop's quiet room: -48 dBFS, one or two segments of 32).
- **iced resampled every frame on the UI thread** when the preview was drawn
  under 80% of the frame's size (~40% of a core); frames are now shrunk to the
  preview's size on the capture thread. Mirror is a switch. See
  `tools/pengyos-camera/CHANGELOG.md` 0.1.1.

### Added: Camera (`pengyos-camera`) desktop app (2026-12-01)
- **New `libcosmic` app `tools/pengyos-camera`** (*Camera*, `io.catbee.pengyos.Camera.desktop`):
  live mirrored webcam preview with mirror toggle and multi-camera picker,
  hardware camera kill-switch detection (`ideapad_acpi` `camera_power`), real-time
  microphone peak/clipping meter (`pw-record`) with PipeWire input gain slider
  (`wpctl`) and 3-second record-and-playback mic test, one-click PNG photo capture
  to `~/Pictures/`, and `.mp4` video+audio recording straight to `~/Videos/` via
  the `ffmpeg` and PipeWire tools already shipped in PengyOS Desktop.

### Fixed: the skills Pengy reads stay current in every home (2026-11-28)
- **`/etc/skel/skills` reached a home only when the account was made**, so no
  skill update since then ever arrived: behobasement's home (made 10-31) had a
  `pengyos` skill 48 lines behind the image. The image now keeps the current
  skills in `/usr/share/pengyos/skills`, and `pengyos-skills` (a user unit at each
  login, every edition) replaces the files a user never edited (any version
  PengyOS shipped, from `skills.known`), puts the new version beside an edited one
  as `NAME.pengyos-new`, leaves deleted ones deleted and keeps the user's own index
  rows. `pengyos-skills --check` says what it would do.
- **The skills themselves**: `pengyos` gains the missing commands
  (`pengyos-services`, `pengyos-firewall`, `pengyos-ssh-password`,
  `pengyos-postmortem`, `dx`, `pengyos-gpu-memory`, `pengyos-themes`, firmware,
  PRIME), `pengyos-update apply --from/--version` and `auto`, the editions' current
  contents, and drops a stale COSMIC note; `pengy` matches Pengy 1.16 (single-shot
  chats are saved unless `--no-save`, `--output json`, the tool names, the default
  confirmation, `pengyos-webui`).
- `pengyos-backup.service`'s `Documentation=` pointed at a path that never existed.

### Added: pengyos-screen, so an agent can see and drive the desktop (2026-11-28)
- **`pengyos-screen`** (Desktop): `shot` (a PNG of the screen), `click`, `move`,
  `drag`, `scroll`, `type`, `key ctrl+s`, `windows`, through the RemoteDesktop portal,
  the path the RDP server already uses. A user unit started on demand holds the
  portal session and lets it go after 10 idle minutes.
- **Off until the person allows it.** `allow` at the desktop shows COSMIC's question
  (the screen's picture must be picked before Allow); `allow --output NAME` over SSH
  writes the same permission, as `pengyos-remote approve` does. `revoke` deletes the
  grant. Input is refused while the session is locked (cosmic-greeter's lock file:
  COSMIC does not set logind's LockedHint).
- Before it, an agent that needed the screen used a hand-built grim and raw
  `/dev/uinput`, both open to any program of the user. Those stay as they are (uinput
  is Steam Input's); this is the supported, visible, revocable path.

### Added: Machines, the Desktop's app for VMs, dev boxes and containers (2026-11-27)
- **Machines** (`pengyos-machines`, System folder) is a window over the tools the
  Desktop already has. Every result shows the command that ran.
  - **Virtual machines** (pengyos-vm): start, shut down, force off, SSH (it checks
    the guest answers first), eject, delete, start at boot, disk snapshots, and New
    VM from the ISO library or a disk image. The VM's **screen** is built in: a small
    VNC client of our own on the VM's private socket, with keys sent by position so
    the guest's keyboard layout applies.
  - **Dev boxes** (distrobox): Ubuntu, Fedora, Debian, Arch or any image, with its
    own home folder or the NVIDIA GPU if wanted; open in a terminal, add its apps
    to the launcher, upgrade, stop, delete.
  - **Containers** (podman): Quadlet services (start, stop, restart, logs, edit,
    remove), other containers (start, stop, shell, logs, remove, and **Keep running
    at boot**, which turns one into a Quadlet service with the same image, ports,
    folders and environment and puts it back if the service does not start), images,
    and Run a container (as a service or not).

### Added: VM snapshots, an ISO library, and a VM's screen in the browser (2026-11-27)
- **A VM's screen is private.** It was VNC on `127.0.0.1:59xx` with no password, so
  any account on the machine could watch and type into any user's VM. QEMU now serves
  it only on `~/vms/NAME/vnc.sock`, in an owner-only folder (pengyos-vm 0.5.0). From
  another machine, `ssh -L 5901:/home/you/vms/NAME/vnc.sock` reaches it.
- **Disk snapshots**: `pengyos-vm snapshot NAME create|list|revert|delete`, to take one
  before trying something and roll back if it goes wrong (0.6.0).
- **An ISO library**, `~/vms/isos`: `pengyos-vm iso list|add FILE|URL|remove`, and
  `create --iso NAME` (0.7.0).
- **pengy-vmm** (the browser page over pengyos-vm) does all of it: upload an ISO from
  the browser or download one by URL, pick ISOs and disk images from lists, take and
  roll back snapshots, and open a VM's **screen in the browser**. That is noVNC
  (new recipe `package/novnc`, MPL-2.0, Server layer), served by pengy-vmm, which
  proxies its WebSocket to the VM's socket behind the same token (0.8.0).
- These are the first steps of *Machines*, the Desktop's VM and container app
  (`tools/pengyos-machines/spec.md`).

### Fixed: a "NaN%" keyboard backlight slider on machines without one (2026-11-26)
- The power applet showed a keyboard-brightness slider reading "NaN%" on every machine
  without a keyboard backlight (behopc and most of the fleet): UPower exports its
  keyboard-backlight object everywhere and reports a maximum of 0, and the applet divided
  by it. A maximum of 0 now means no backlight, so the slider is gone
  (`cosmic-patches/cosmic-applets/0002-…`). Machines with a real backlight are unchanged.

### Added: systemd-oomd on the Server (2026-11-26)
- A Server had no out-of-memory handling of its own: a runaway job ground the box
  through zram until the kernel's OOM killer took one process, often not the culprit.
  systemd-oomd now kills the whole cgroup (one service or container) using the most
  swap once swap is 90% full.
- Swap only, no memory-pressure rule: a build host (behoserver) runs long compiles
  under heavy pressure, and a pressure rule would kill them. sshd and `pengy-web@`
  are never picked, so the box stays reachable.
- The Desktop presets it off and keeps earlyoom: oomd kills whole cgroups, and the
  COSMIC session is one.

### Added: bubblewrap, socat and lm-sensors on the Server (2026-11-26)
- Moving apps from an Ubuntu host to behoserver broke one: its code executor runs
  everything under `bwrap`, which the Server did not have, and the read-only root left
  nowhere to install it (the stopgap was an Ubuntu binary in `~/.local/bin`). bubblewrap
  was in `desktop.config` only because Flatpak needed it first; headless code sandboxes
  with it too. It moves to `server.config` (the Desktop inherits it), installed plain,
  not setuid: every edition's kernel has unprivileged user namespaces.
- **socat** joins it (no layer had it): Claude Code's Linux sandbox needs it beside
  bwrap, and ops scripts reach for it.
- **lm-sensors** moves from the Desktop too: the Server had the hwmon drivers but no
  `sensors`, so temperatures and fan speeds could not be read from a script or an SSH
  session without going through `pengyos-hwmon`.
- **FFmpeg** (`ffmpeg`, `ffprobe`) moves from the Desktop too, with dav1d, libvpx and
  Opus: a host app on behoserver (pengyshare) cuts video poster frames with it and
  failed without a word. Software codecs only; the Desktop's build is unchanged.
- The Desktop layer's comment claimed bwrap was installed setuid (1755); the 2026.08
  recipe sets no permissions and the built `/usr/bin/bwrap` is 0755. Corrected.

### Fixed: `provision-build-host.sh` installs rust and uv where the build can see them (2026-11-25)
- The script followed its own header ("needs sudo for apt-get") and put rustup in the
  invoking user's `$HOME` — `/root` when run as `sudo bash scripts/provision-build-host.sh`.
  Nothing on a build host looks there: `pengyos-box` starts the nightly with
  `env -i HOME=<user> PATH=$HOME/.local/bin:$HOME/.cargo/bin:…`, and `build-cosmic.sh`
  prepends `~/.cargo/bin` itself. On behoserver's first nightly fire (2026-11-24) the repo
  gate's `cargo test`s and the nightly's `pkg-stats` both reported "cargo: not found" with a
  perfectly good toolchain sitting in `/root/.cargo` — and the nightly still wrote a plan,
  an empty one, instead of failing, so the act lane looked healthy and did nothing.
- The per-user tools now go into the **invoking user's** home (`$SUDO_USER`'s when the
  script is run under sudo), and the script refuses with an explanation instead of
  installing into `/root`. `PENGYOS_BUILD_HOME` overrides the target.
- It also installs **uv** now (any edition, not just `--desktop`): `pkg-stats` is run as
  `uv run --with aiohttp --with setuptools --with ijson …`, so a host without uv records 0
  packages, goes red on the gate and plans nothing.

### Fixed: Server owners can read their own crash dumps (2026-11-24)
- On every Server image a crashing user service's core was stored as `root:root 0640`
  with no ACL, so `coredumpctl info/debug` said "inaccessible" to the user who owned
  it and only the short journal stack survived. Found on behoserver, where the LoA
  worldserver's core (and a keeper that copies cores out) worked on behotv but not there.
- systemd is built with ACL support only when `BR2_PACKAGE_ACL` is set. Nothing asked for
  it: the Desktop editions had it only because ddcutil selects it, so Core and Server
  systemd was `-ACL` and systemd-coredump could not grant `user:<uid>:r`. The same gap
  left per-user journal files without their usual ACL.
- `BR2_PACKAGE_ACL=y` is now in the Core layer (libacl, getfacl/setfacl). `configure`
  sees systemd's new dependency and rebuilds just that package; no clean rebuild.

### Fixed: distrobox works on a read-only root without our patch (2026-11-24)
- `distrobox create` failed on every installed image ("incorrect volume format"):
  with a read-only top-level directory, `distrobox-create` passed `ro:rslave` as one
  volume option, and podman wants them comma-separated. The recipe carried
  `distrobox/0001-distrobox-create-fix-read-only-volume-option.patch` for it, on the
  reading that the shell 1.8 line would never get the fix.
- 1.8.2.6 has it upstream: `rslave`/`rorslave` are `:rslave` and `:ro,rslave`, and the
  read-only branch uses `rorslave`. The patch is retired with the bump, and the fork
  entry leaves `divergence.toml` (9 to 8 of the 10-fork budget).
- The 2026-11-24 act lane found this the hard way: the obsolete patch stopped applying,
  pre-flight dropped the batch's only change, and nothing was published that night.
- The patch was then retired on main, but the bump itself was in that dropped batch, so
  main built 1.8.2.5 with neither fix and 26.11.28 (Desktop, testing) shipped a broken
  `distrobox create`. The recipe is now 1.8.2.6 (2026-11-25; tarball hash checked
  against a fresh GitHub download). Retire a patch in the same change as the bump.

### Added: desktop icons can be dragged anywhere on the grid (2026-11-23)
- The COSMIC desktop laid icons out down each column in sort order, with no
  setting to move one. Dragging icons now snaps them to the grid cell under the
  pointer (a group keeps its shape; a taken cell gives way to the nearest free
  one), every other icon stays where it was, and new files fill the first free
  cell. Files dropped from a Files window land where they were dropped.
- Positions are kept per monitor, by file name. "Sort by" in the desktop's
  right-click menu re-arranges everything. Arrow keys still stop at an empty
  cell.
- Carried patch `cosmic-files/0004-desktop-icons-stay-where-they-are-dragged.patch`.

### Changed: Glacier is the Desktop's look (2026-11-22)
- New users get **Glacier**: cool blue-grey surfaces, an ice-blue accent and
  Papirus Dark icons; or **Glacier Light** (frosted off-white, a deep glacier-blue
  accent, Papirus Light). Dark is the default. They replace the light, green-accent
  defaults from 2026-09, and are generated from `tools/pengyos-themes`' catalogue
  (`board/desktop/theme-defaults`), so every key COSMIC reads is present.
- The installer asks: **Dark mode** on the account page of the graphical
  installer, a *Dark or light* page in the text one (`pengyos-install image
  --appearance dark|light`).
- The **Papirus** icon theme ships with the Desktop (`papirus-icon-theme`:
  Papirus, Papirus-Dark, Papirus-Light; GPL-3.0, 250 MB). Each draws all 793 file
  types with an icon of its own; the Desktop build checks them as it checks Cosmic.
  The Desktop root filesystem grows from 4000M to 4400M to keep its headroom.
- Icons follow dark and light: `pengyos-themes follow` (session autostart) swaps
  Papirus Dark and Papirus Light when the mode changes, from Settings or the sunset
  switch. Only that pair; a theme chosen by hand stays until the next change.
- **Themes**, a new app in the App Library's System folder: Looks (icons and
  colours together, previewed in their own colours), icon themes (Papirus comes
  with PengyOS; more install per user, checked against the catalogue), colour
  themes (yours, ours and cosmic-themes.org's), Save as a Look, Undo and Reset.
  `pengyos-themes` is also its CLI. Catalogue in `/usr/share/pengyos/themes`.

### Fixed: COSMIC Files draws an icon for every file (2026-11-22)
- Programs, `.so` files, SQLite `.db` files, disk images, certificates, core
  dumps and 3D models (`.stl`) showed as blank tiles in Files. Files draws a
  file's MIME icon or its generic icon, and the Desktop's themes had neither
  for 113 of 793 MIME types: no `application-x-generic` anywhere, and every PIE
  binary sniffs as `application/x-sharedlib`. Pop's full-colour file-type icons
  (SVG, 1.8 MB) are now installed, with Pop's `model` icon linked as
  `model-x-generic`, which gives 79 of those types a real icon. cosmic-files
  patch 0003 falls back to `text-x-generic` for the rest (sockets, FIFOs, device
  nodes, broken links). The Desktop build fails if a common type loses its icon
  again (`board/desktop/check-mime-icons.py`).
- Settings → Appearance → Icons and toolkit theming no longer offers "Pop" and
  "Default": our Pop is partial (no colour app/folder icons) and "Default" is
  only the cursor theme, so picking either left GTK/Qt apps without icons. Both
  are `Hidden=true`; COSMIC is the one icon theme listed.

### Fixed: quadlet containers that log to /dev/stderr start again (2026-11-19)
- Quadlet containers now use podman's journald log driver, not `passthrough`.
  Passthrough (since 26.11.16) made the container's stdout and stderr the
  journal's socket, and an image that opens `/dev/stdout` or `/dev/stderr` by
  path fails with ENXIO: the official nginx image (its `error.log` links to
  `/dev/stderr`) exited at start, found when a ThinkPad Server on 26.11.13 jumped
  to 26.11.23. With journald the output still reaches `journalctl [--user] -u
  NAME` and survives `--rm`, and `podman logs` works for quadlets again. Tested
  on the ThinkPad in both lanes.

### Changed: Core is a leaner VM image with uv; throwaway runs are offline (2026-11-18)
- Core no longer ships linux-firmware or CPU microcode: a VM loads neither, and
  they were 305 MB of Core's 667 MB root. They start at the Server layer, so Server
  and Desktop ship exactly what they did (SPEC §2.1, §2.2).
- `uv` moves from Server to Core, for US-CORE-9: an agent's throwaway VM installs
  the Python packages a job needs (`uv venv`, `uv pip install`, `uv run --with`).
- `pengyos-vm run` (0.4.0) is offline by default: QEMU's `restrict=on`, so the job
  reaches neither the internet nor the host. Plain QEMU NAT maps 10.0.2.2 onto the
  host's 127.0.0.1, which let a job reach loopback-only services. `--online` lets a
  job install packages; a failed offline run says so. `create`d VMs are unchanged.

### Changed: Buildroot 2026.08.2 (2026-11-18)
- Buildroot moves to the 2026.08.2 point release (2026-11-16, tag signed by the
  release manager, same key as 2026.08.1). For what we ship it is mostly security
  bumps: libcurl 8.23.0, expat 2.10.0, CUPS 2.4.20, BIND 9.20.30, p11-kit 0.26.5,
  zlib 1.4, nghttp2 1.70.0, parted 3.8, rsync 3.5.2, patch 2.8.1, Python 3.14.10,
  GLib 2.88.4, OpenSSH 10.6p2, libarchive 3.8.10, NSS 3.132, and systemd 258.12.
- Go is 1.27.3, so the carried crypto/x509 patch (CVE-2026-111943) is upstream and
  deleted; the go1.27.4 net/http patch (CVE-2026-97054) moves to
  `patches/go-src/1.27.3`. Every Go package (podman, runc, fzf, ipp-usb,
  nvidia-container-toolkit, restic) needs a `<pkg>-dirclean` once, because
  Buildroot does not rebuild a package when its host toolchain changes.
- `BR2_GOPROXY="direct"`: 2026.08.2 makes proxy.golang.org the default for
  vendoring Go modules; we keep fetching them from their sources, as before.
- The kconfig symbol fixture is regenerated from the new tree: two added
  (`BR2_GOPROXY`, `BR2_TOOLCHAIN_HAS_GCC_BUG_104820`), one removed
  (`BR2_HIDE_SECONDARY_TARGET_OPTIONS`, unused here).
- Desktop sets `BR2_PACKAGE_LLVM_RTTI=y` itself. Until 2026.08.2 our Mesa drivers
  selected it through Mesa's OpenCL option; without it the target llvm rebuilt
  without RTTI while host-llvm kept it, and Mesa refused to configure. The
  target clang, libclc and SPIR-V tools that chain also pulled in are no longer
  selected (their files stay in existing build trees until a clean build).

### Added: real backups, `pengyos-backup` over restic (2026-11-17)
- Every Server and Desktop gets `pengyos-backup`: encrypted, deduplicated restic
  snapshots of jobs in `/etc/pengyos/backup.d/` to one repository per machine (SFTP
  to another box, a local or USB disk, or S3/Backblaze B2). `init --repo` makes the
  password (and an SFTP-only SSH key) and prints the recovery kit; `enable system` /
  `enable home` turns on the nightly 02:30 timer. Each run reads btrfs read-only
  snapshots of the data subvolumes inside a private mount namespace, so the backup
  is one consistent moment and the host's mounts never change; then old snapshots
  are thinned (7 daily, 4 weekly, 12 monthly) and once a month 5% of the data is
  read back. Failures alert through `pengyos-alert`.
- restic 0.19.1 is a new recipe (`package/restic`, BSD-2-Clause, pure Go) in the
  Server layer, so both ISOs have it for the coming whole-machine restore.
- Replaces the tar-based backup (`pengyos-backup.sh`, `/etc/pengyos/backup.conf`),
  which kept full tarballs on the same disk. A machine that had its timer on runs
  the new tool, which fails (and alerts) until `pengyos-backup init` is run.

### Fixed: Remote Desktop no longer captures the screen while nobody is connected (2026-11-17)
- With remote desktop on, `pengyos-rdp-server` kept a 1080p screen capture
  running from login, for nobody. The capture now runs only while an RDP client
  is connected and pauses 10 s after the last one leaves (behotv: the server's
  idle CPU went from 4.7% of a core to 0%).

### Fixed: iPhone photos (HEIC) open, and HEIC/AVIF get thumbnails (2026-11-17)
- The image viewer claimed HEIC but could not decode it: its built-in libheif
  found no HEVC decoder at build time, so every iPhone photo showed "No decoder
  for this image format". The cosmic package now builds after libde265, which
  libheif picks up. AVIF and JPEG XL already opened (dav1d, jxl-oxide).
- Files showed a plain icon for HEIC, HEIF and AVIF photos: COSMIC Files decodes
  neither itself. A new thumbnailer (`/usr/libexec/pengyos/image-thumbnailer`)
  renders them with FFmpeg, including the tile grids phones write.
- `features-required.txt` checks both, so they cannot silently vanish again.

### Changed: adb and fastboot in the dev box (2026-11-17)
- `pengyos-guest`'s dev box installs Ubuntu's adb and fastboot (US-DSK-10:
  `dx adb devices`). The image does not ship them; Buildroot's android-tools is
  the 2013 Android 4.2 build.

### Added: `rfkill` on the Server (2026-11-17)
- A laptop-server (US-SRV-12) whose Wi-Fi radio is soft-blocked (an Fn key, a
  block that sticks after suspend) drops off the network, and the Server had no
  `rfkill` to undo it: the only remedy was a keyboard at the machine. util-linux's
  rfkill moves from the Desktop layer to the Server layer (one symbol; the
  Desktop inherits it).
- The Server's per-interface Wi-Fi unit (`wpa_supplicant-nl80211@`) now runs
  `rfkill unblock wifi` first. `rfkill` over SSH cannot help a box whose only
  link is the blocked radio, and ThinkPad/IdeaPad keep a soft block across
  reboots; now a power cycle brings it back. Hard (switch) blocks stay.

### Added: alerts from a headless Server, over ntfy or mail (2026-11-17)
- A Server could not tell anyone anything was wrong. There is no mail transport
  in any edition, so smartd's warnings about a failing disk went to the journal
  and stopped there, and so did a failed backup, a failed update and a full
  disk. US-SRV-3 ("a deliberately induced failure produces an alert") and
  US-SRV-4 ("backup failures raise an alert") could not pass.
- New `pengyos-alert` (Server overlay; stdlib Python, no daemon, no new
  package): a push over ntfy and/or a mail over SMTP, and always a journal line
  (`journalctl -t pengyos-alert`). Configured in `/etc/pengyos/alert.conf`,
  secrets in a root-only `alert.cred`; `sudo pengyos-alert test` checks it.
  Nothing is sent until a transport is set.
- Wired in: smartd (`/etc/smartd.conf` now hands problems to it),
  `OnFailure=pengyos-alert@%n.service` on pengyos-backup, pengyos-monitor,
  pengyos-update-check and pengyos-update-auto, and pengyos-monitor alerts when
  a filesystem reaches `DISK_ALERT_PCT` (90%). One alert per condition per
  `REPEAT_HOURS` (12), so an hourly check that keeps failing does not page
  every hour.
- pengyos-monitor's log line had its disk fields run together
  (`disk__=40%disk__var=…`); they are space-separated now and `/` is
  `disk_root`, as the script's comment always said.

### Added: firmware updates on the Server (2026-11-17)
- The Server had no way to update firmware: fwupd was Desktop-only, so a
  headless box could not get a UEFI capsule, an SSD/NVMe update or a Secure Boot
  dbx revocation (the class the fleet already needed once, for CVE-2026-8863).
  fwupd and fwupd-efi move to the Server layer (the Desktop inherits them and
  keeps its Firmware app): `sudo fwupdmgr get-updates` / `update`, metadata
  refreshed daily by `fwupd-refresh.timer`, and the count of pending updates in
  the SSH login message.
- GnuTLS is now set on the Server: without it libjcat cannot check the PKCS#7
  signature on LVFS metadata. The Desktop had it only through samba4.
- fwupd finds the ESP through UDisks, which the Server does not have; a
  fwupd.service drop-in names `/efi`, where the installer mounts it.
- `board/server/features-required.txt` fails the build if fwupdmgr, the refresh
  timer, the capsule loader or libjcat's PKCS#7 support go missing.

### Fixed: game shortcut icons were blank until the next login (2026-11-16)
- Braid's Steam shortcut on beholaptop (26.11.20) launched but showed no icon.
  `pengyos-sandbox-shortcuts` had copied the icon into
  `~/.local/share/icons/hicolor`, but that folder did not exist at login, and
  every COSMIC process lists icon theme folders once, at startup. `start-cosmic`
  now creates it before the session, as it already did for the Flatpak export
  folders (8ab3ede8).

### Added: game launchers' desktop shortcuts show up on the desktop (2026-11-15)
- A user reported "Create desktop shortcut" in Steam did nothing. A Flatpak app
  has its own home and usually no ~/Desktop, so its shortcuts (and "Add to
  start menu") land in `~/.var/app/<app id>/` (three sat there unseen on behotv
  since October), running in-sandbox commands (`steam steam://rungameid/N`)
  the host does not have.
- New user service `pengyos-sandbox-shortcuts` (Desktop) watches every Flatpak
  app's Desktop and applications folders with inotify and writes host
  launchers by one rule: a shortcut that opens exactly one link of a scheme the
  same app declares (`x-scheme-handler/*` in its exported desktop file)
  becomes `flatpak run <app id> "<link>"`, with the name and the icon (copied
  under the app's prefix). That is what clicking the link on a web page does;
  nothing else is taken from the app's file, since COSMIC Files runs desktop
  launchers without asking. Sandbox symlinks are never followed. A deleted icon
  stays deleted; uninstalling a game or the app removes its icon unless the
  user edited it. Only Steam could be tried on hardware (behotv, real
  shortcuts in a scratch home); other launchers are covered by the rule and
  tests, not by testing.
- New user story US-DSK-20 (icons and files on the desktop).

### Fixed: the volume sound is back on Desktop (2026-11-14)
- cosmic-osd plays `freedesktop/stereo/audio-volume-change.oga` by path. Since
  26.10.49 (COSMIC 1.11, commit 0f462ecb) the image had no freedesktop sound
  theme: the `select BR2_PACKAGE_SOUND_THEME_FREEDESKTOP` left with the old
  `cosmic-sound-theme` package when it was folded into `cosmic`. Every volume OSD
  was silent and logged "Sound file not found in XDG data directories". The
  `cosmic` package selects the theme again (Buildroot's 0.7).
- `board/desktop/features-required.txt` now checks the volume sound and the
  `Pop` battery sounds, so the post-build fails if either goes missing again.
- AC plug/unplug sound again too: cosmic-settings-daemon looks `power-plug` and
  `power-unplug` up only in the freedesktop theme, and 0.7's install makes them
  links to `device-added`/`device-removed` (35 names from 27 sounds).

### Fixed: bare LAN hostnames resolve on Core and Server (2026-11-14)
- networkd dropped the DHCP-offered domain (`[DHCPv4] UseDomains=` defaults to
  off), so a Core or Server box had no search domain: `getent hosts nas`, `ping
  nas` and `ssh nas` failed while `nas.<lan domain>` worked. The wired and Wi-Fi
  `.network` files now set `UseDomains=yes`. Desktop was never affected
  (NetworkManager keeps the domain). Found and runtime-proven by Pengy on
  behoserver.
- The `pengyos-vm` bridge file gets the same setting, and `MulticastDNS=yes`.

### Changed: Linux 7.3.4 (2026-11-13)
- Stable point release, 1254 fixes. linux is report-only in the nightly (it
  was "approved" there and refused every night), so it moves by hand.
- The tarball's sha256 is in patches/linux/7.3.4/linux.hash, from kernel.org's
  sha256sums.asc (good signature from the checksum autosigner,
  B8868C80BA62A1FFFAF5FDA9632D3A06589DA6B1).
- The nvidia-open RTD3 patch relies on `scoped_with_init_fs()` and the kthread
  nullfs root; 7.3.4 touches neither. It does change `setns()` for a thread
  whose fs_struct is shared ("mount: refuse setns() with a shared fs_struct
  again"), which container runtimes use, so containers were run on the test
  image.

### Fixed: release.sh refuses output trees patched from a worktree (2026-11-13)
- Before building, release.sh runs `scripts/check-applied-patches.py` on every
  target's output tree. A test build from a branch worktree records that
  worktree's patch paths, and the SBOM's legal-info step copies patches from them
  again. 26.11.15 died there hours in, after the worktree was removed. While the
  worktree still exists, the release would ship the branch's patches without any
  error. The check names each build dir to dirclean.

### Added: debugging a running program on the host (2026-11-12)
Prompted by Pengy's report on a C++ service that crashed on behotv, whose cause
had to be recovered from a 2 GB core by hand.
- gdb (with Python, for C++ pretty-printers), perf built from the PengyOS kernel
  tree, and elfutils' tools (eu-stack, eu-readelf) in the Server and Desktop
  editions (Core has no C++ runtime, which gdb needs).
  `coredumpctl debug` now works.
- Every crash gets a stack trace in the journal (`coredumpctl info`). The
  coredump config set `ProcessSizeMax=2G`, meant as "don't store big dumps". It
  did the opposite: systemd stored the 12.6 GB dump and skipped its stack trace.
  Storage is still bounded by `MaxUse=1G` and `KeepFree=10G`.
- Quadlet containers send stdout and stderr to their unit's journal
  (`LogDriver=passthrough`, via `container.d/10-pengyos-log.conf` in both quadlet
  lanes). The global `log_driver = "k8s-file"`, kept for distrobox, put a
  service's output in a file that `--rm` deletes with the container, which took
  the crash message with it. `podman logs` does not work for quadlets; journalctl
  replaces it.
- `kernel.yama.ptrace_scope` stays 1 on every edition. From the host, `perf -p`
  and `gdb -p` already reach processes in your own rootless containers at 1 (the
  owner of a user namespace passes Yama), without sudo. The perf EACCES in the
  report came from running perf inside a distrobox, which has no rights over
  another container. Host programs outside containers still need `sudo`. Scope 0
  on Server was considered and dropped: it would let every process of a user read
  the memory of every other (API keys and DB passwords on a server) and buys
  nothing the line above doesn't.

### Security: zip extraction in Files, COSMIC crates, Go standard library (2026-11-12)
- **Files (cosmic-files): zip extraction could write outside the extraction
  folder** through a symlink the archive created. Such entries are now refused
  (cosmic-patches/cosmic-files/0002).
- COSMIC's locks take the semver-compatible fix for every crate OSV flags:
  quinn-proto 0.11.19, rustls 0.23.46, rustls-webpki 0.103.16, webpki-roots, time,
  tokio, bytes, serde_with, zstd and others, in 12 components. The zip, quick-xml
  and lru fixes are new major versions, which need upstream code changes, and
  stay open.
- Go 1.27.2 carries two go1.27 release-branch fixes (crypto/x509 distrusts
  compromised intermediates, CVE-2026-111943; an HTTP/1 server crash,
  CVE-2026-97054). Every Go binary is rebuilt with them: podman, fzf, ipp-usb,
  nvidia-container-toolkit.

### Added: the SBOM and the nightly see what is inside every package (2026-11-12)
- The SBOM lists the Rust crates and Go modules each package compiles in (about
  6,500 entries on the Desktop, across COSMIC, Pengy, podman, uv and 18 more),
  read from the lockfiles cargo and Go actually built from (pengyos-sbom 0.2.0).
  Until now each of those packages was one line, and nothing scanned what was in it.
- The nightly checks every one against osv.dev (RustSec, the Go vulnerability
  database, GHSA) and reports new critical and high advisories (pengyos-nightly
  0.17.0). The first look found 14 critical and 57 high on the Desktop.
- 24 packages that had no CPE now have one: 13 of our recipes (flatpak,
  xdg-desktop-portal, uutils coreutils, uv, nvidia-container-toolkit, ...) and 11
  stock ones (nftables, libva, mosh, intel-microcode, ...; set in external.mk).
  Without a CPE, pkg-stats can never match a CVE to a package. None of them has an
  open CVE today. uutils alone has 44 in NVD, all fixed before the version we ship.
- The CVE scan was blind on 11-10 and 11-11 (uv missing in the build box), and a
  failed scan then marked every tracked CVE resolved. Fixed in pengyos-nightly
  0.16.1: a failed scan resolves nothing, and its subject says so.

### Changed: the whole-repo gate runs on the build box, not on GitHub (2026-11-11)
- GitHub CI ran the gate on every push and was red from 10-28 to 11-11 without
  anyone noticing: a renamed Buildroot fixture broke two tools' suites, a test
  matched a script line that had grown, and the runner lacked what the box has
  (user namespaces, PipeWire headers, CPU for the fan simulator). All six suites
  are fixed and the runner passed 173/173.
- The workflow is now manual only. The same whole-repo gate runs in the nightly,
  which mails while it is red, and before every `release.sh --publish`, which
  refuses to build while it is red (`--skip-gate` for an urgent fix).

### Changed: Pengy 1.15.1 -> 1.15.3 (2026-11-11)
- A broken tool call stored in an old chat no longer makes every later turn fail
  on strict local engines; a route that refuses images continues without them;
  context recovery trims the active turn instead of failing it.

### Added: `pengyos-remote approve`, remote desktop on a machine nobody sits at (2026-11-11)
- The desktop portal asks on screen before the first share and keeps the answer
  as a one-use token renewed at every start. A start that is interrupted (a display
  change, a restart half-way) spends it, and the next start asks on a screen nobody
  watches: behobasement, headless on its virtual display, came up on 26.11.13 with
  the RDP server waiting and port 3389 closed. `pengyos-remote approve`, run as the
  user over SSH, stores the permission the portal keeps for Allow for the connected
  display, restarts the server and checks it listens; `status` says when the server
  waits on the question. pengyos-remote 0.2.0.
- Proven on behobasement: listening and streaming 0.4 s after `approve`, and after a
  cold reboot with nobody at the machine.

### Fixed: a Desktop booted with no monitor starts, and remote desktop works (2026-11-11)
- With no monitor connected at boot (a headless box, or a monitor asleep and off
  HDMI) cosmic-comp exited ("Backend initialized without output"), nothing drew
  for the whole boot, and the portal panicked `NoCompositor` every ~40 s as the
  RDP server asked for it (behobasement: 3288 times in 37 h, 26.11.11 and
  26.11.12). `pengyos-virtual-display.service` now runs before greetd: if no
  monitor shows up within 3 s of the GPU driver, it forces the last HDMI port (else
  DVI or VGA; never DisplayPort or a laptop panel) on with a 1920x1080 EDID
  (`/usr/share/pengyos/virtual-display.edid`, from `scripts/virtual-display-edid.py`,
  via DRM debugfs `edid_override`), a software dummy plug. A udev rule lets it go
  when a monitor appears on another port. It never forces a port after boot, so a
  monitor that drops off while asleep is not woken by a new output.
  `VIRTUAL_DISPLAY=off` in `/etc/pengyos/display.conf` turns it off.
- Proven on behobasement (Alder Lake-N, both HDMI empty): virtual HDMI-A-2 at
  6.4 s, the session, panel and portal up, RDP streaming 1920x1080, 0 panics after
  3 min; a forced HDMI-A-1 released the virtual port through the udev rule.

### Added: a laptop server powers off cleanly on low battery (2026-11-10)
- `pengyos-battery-shutdown` (Server): on battery alone, at 5% across all system
  batteries (`SHUTDOWN_AT=` in `/etc/pengyos/battery.conf`, `off` to disable), it
  powers the machine off instead of letting the battery die mid-write. AC online,
  or a battery held at the charge limit ("Not charging"), never counts; neither do
  peripheral batteries (scope=Device). The Server has no UPower, so a drain test
  on behothinkpad (2026-11-09) ended in a hard power loss. One long-running check
  a minute, so the journal is not filled with unit starts.

### Fixed: GPU and library lookups on the host, and the cuda guest named (2026-11-10)
- `/etc/ld.so.cache` is now built at every boot, not only when a stopgap library
  is listed. Without it `ldconfig -p` exited 1, so Python's
  `ctypes.util.find_library` returned None for every library (even libc) and
  Triton (`torch.compile`), numba and CuPy died probing for libcuda. Found
  deploying a Hugging Face model on Desktop NVIDIA 26.11.11.
- The guests are named where work starts: the `dx` card prints
  `pengyos-guest list` (declared guests, created or not; `[GPU]` marks one that
  shares the NVIDIA driver) and `pengyos.txt` lists every `guests.d` profile, so a
  new guest needs no code. The skill says NVIDIA's libraries are in `/usr/lib`,
  not `/usr/lib/x86_64-linux-gnu`. An agent had wired libcuda into dev (no GPU)
  by hand because nothing it read named the cuda guest.
- Conformance probes (`scripts/conformance-probes.toml`, run in a booted image
  by `scripts/conformance-probes.py`): the conventions software probes for, and
  the ones left out on purpose with a reason. They found `getconf`, `iconv` and
  `/etc/ssl/cert.pem` (OpenSSL's default CA file) missing; all three now ship.
- `file(1)` ships in every edition.

### Changed: Pengy 1.15.1 (2026-11-09)
- PengyR 1.15.0 -> 1.15.1: context recovery can now compact a tool-heavy chat
  (it measures the whole request, tool-call arguments included, elides old
  tool-call arguments for free, and re-derives the answer allowance after each
  reduction); an endpoint that refuses `max_tokens` no longer loses the turn.
  Rust sources only; the Qt GUI's build inputs are unchanged.

### Added: repair an installed system and keep its data (2026-11-09)
- `pengyos-install repair --target DISK --yes`, from the installer ISO or stick:
  rewrites the system (ESP + slot a, slot b cleared, firmware entry replaced)
  on a PengyOS disk whose system will not start, and keeps the data partition
  (accounts, hostname, SSH host keys, network profiles, /etc changes, /home).
  Checks the data partition read-only first and refuses an older medium than
  the machine last ran. Proven in QEMU on a disk with both slots destroyed.
  Command line only so far; the installers' "Repair" button comes next.

### Added: the installer as an ISO (2026-11-09)
- Every Server and Desktop build makes `pengyos-<edition>-x86_64.iso`, a hybrid
  ISO: write it with plain `dd` or any tool, or attach it to a VM's CD drive.
  Its live system is an lz4hc EROFS image under a RAM overlay (busybox
  initramfs), so it is about half the size of the installer stick image (Desktop
  2.9 GiB vs 5.0 GiB). behoweather's strict N100 firmware boots it. The
  download page leads with it; the `.img.xz` stays for one release as legacy.
  docs/iso-installer.md.

### Fixed: PengyOS could not boot in Hyper-V or VMware VMs (2026-11-09)
- The disk controllers of Hyper-V (storvsc), VMware (PVSCSI, LSI Logic SPI and
  SAS) and older Proxmox VMs (LSI 53C895A) are now built into the kernel. With
  no initramfs, a controller that was a module (Hyper-V) or missing (VMware)
  left the VM waiting forever for its root disk. VMware's VMXNET3 network card
  and QEMU/Proxmox's default display (bochs) are added as modules. Tested in
  QEMU on PVSCSI and LSI 53C895A; LSI SAS loads but QEMU's emulation of it shows
  no disk, and Hyper-V can't be emulated here.

### Changed: room in the NVIDIA Desktop, and a build check for a full rootfs (2026-11-09)
- The NVIDIA Desktop's root filesystem grows from 4600 MiB to 5400 MiB; it had
  383 MiB (8%) free at 26.11.9. It already needed an 8 GiB root slot, and
  updates grow the filesystem to fill the slot, so installed machines see no
  change. The Desktop stays at 4000 MiB (475 MiB free) for now.
- Every image now fails at the image step when its root filesystem has under
  150 MiB free (PENGYOS_ROOTFS_MIN_FREE_MB) or would not fit an 8 GiB slot,
  instead of failing the boot check later, as the 26.11.9 Server did.

### Fixed: with remote desktop on, the desktop had no portal after login (2026-11-09)
- session-target now gives WAYLAND_DISPLAY to dbus-daemon's activation
  environment as well as to systemd. The COSMIC portal backend is started by
  dbus-daemon, so systemd's copy never reached it. When pengyos-rdp-server asked
  for the portal first, the backend panicked, and that session had no remote
  desktop, screen sharing, screenshots or file chooser. The RDP server also
  retried every 5 seconds until logout. Seen on behotv on every boot since
  2026-11-01.

### Fixed: Server root filesystem was full (2026-11-08)
- The Server image's root filesystem grows from 1 GiB to 1.5 GiB, and the NVIDIA
  Server's from 1.6 GiB to 2.2 GiB. The first 26.11.9 Server build no longer
  fit: it booted with about 16 MB free and failed its boot check. Installed
  machines have 8 GiB slots (4 GiB on early installs), so updates are unaffected.

### Added: fan control (2026-11-08)
- `pengyos-fans` sets fan profiles (quiet, balanced, full, or as the firmware set
  them) and per-fan curves on desktop boards and USB fan controllers, and the
  firmware's profiles on laptops. `sudo pengyos-fans detect` first finds which
  control drives which fan. Server and Desktop.
- On Nuvoton boards the profile is written into the chip's own curve, so nothing
  has to keep running. Fans the chip cannot run (USB controllers, other chips, a
  fan told to follow the GPU) get a software curve from `pengyos-fans.service`,
  which hands each fan back to the chip, the device or full speed when it stops.
- The Hardware Monitor has a Fans view: each fan's speed, duty and who runs it,
  and in the window an editor for each fan's name and curve. The terminal view
  shows the commands.
- A Fans applet in the Desktop panel switches the profile in one click. It is
  invisible on machines with nothing to control. Administrators at the computer
  change fan settings without a password (a polkit rule for `pengyos-fans` only).

### Added: USB fan hub and AIO cooler drivers (2026-11-08)
- The kernel now carries the in-tree drivers for USB fan controllers, AIO
  coolers and PSUs: Corsair Commander Pro and HXi/RMi/AXi PSUs, NZXT Kraken
  (X42-X72, X53-Z73, 2023) and the RGB & Fan Controller, Aquacomputer D5 Next,
  Octo, Quadro and friends, ASUS ROG Ryujin II/III and Gigabyte Waterforce. Their
  fans, pumps and coolant temperatures show up in the Hardware Monitor. Each
  loads only when its device is plugged in.

### Added: Hardware Monitor and board sensors (2026-11-08)
- The Desktop image ships `pengyos-hwmon`, a COSMIC hardware monitor:
  temperatures, fans, voltages, clocks, power and disk health in one table, with
  per-sensor warning limits. It is built on HWall's collectors (MIT, pinned).
- The Server image ships the same tool as a terminal view: `pengyos-hwmon` in a
  shell, over ssh or on the console shows the table with the same limit colours,
  plus the hardware inventory. On the Desktop it starts in the terminal by itself
  when there is no display. `pengyos-hwmon --check` prints every sensor as text.
- Temperature limits now come from the kernel on a real install. hwall-core hides
  them whenever lm-sensors is present, which PengyOS always is, so every limit
  had been a table default; and NVMe's "no threshold" value (65261 °C) is no
  longer taken for a limit.
- Every edition now ships the ITE, Fintek and Winbond Super-I/O drivers plus the
  ASUS EC/WMI and DIMM sensor drivers, and loads the Super-I/O ones at boot,
  because they cannot auto-load. Desktop boards gain 34 to 43 sensors each.
- `kernel.perf_event_paranoid` is 0 on every edition, so the monitor can read CPU
  power and effective clocks. This was an operator decision: it opens a side
  channel between local processes.

### Changed: release notes are short plain text (2026-11-08)
- Release notes were written in Markdown at changelog length. The Updates app,
  `pengyos-update check`, the update page and the feed all show them as plain
  text, so `**` and backticks showed up literally and the lists ran together.
- `pengyos-release notes-check` (0.12.0) now requires a one-line summary, a
  blank line, then a few `- ` lines, with no Markdown and under 600 characters.
  `release.sh` runs it before building. The page and the feed show `- ` lines
  as a list and strip Markdown from older notes.

### Fixed — Desktop installer layout papercuts (2026-11-08)
- Found by operating the Desktop installer in QEMU as a new user, on a
  1280x800 screen:
  - the wizard now fills the screen once Install is chosen, so the account
    screen's two switches (the new SSH one included) are no longer below the
    fold;
  - each step opens scrolled to its top;
  - the assistant screen's descriptions lost their gaps between words;
  - the erase warning is the first line of "Ready to install".

  See `tools/pengyos-install-gui/CHANGELOG.md`.

### Fixed — `ssh-copy-id` works while SSH passwords are on (2026-11-08)
- 26.11.6's password drop-in set `PerSourcePenalties authfail:15s`.
  `ssh-copy-id` opens two probe connections before the one that copies the key,
  and sshd counts both as failed authentication; at 15 s each that crossed its
  15 s threshold and the copy was dropped, so the key setup the tool recommends
  failed on Linux and macOS (the Windows PowerShell line, one connection, worked).
  The drop-in now leaves OpenSSH's defaults (5 s a failure), which still slow a
  guesser. Found by driving the Desktop installer as a new user under QEMU.
  Machines that turned passwords on under 26.11.6: run
  `sudo pengyos-ssh-password on` once.

### Added — SSH password logins, opt-in, for people who have no key yet (2026-11-07)
- **The installers ask how SSH logs in.** The console installer has an "SSH
  login" page, *Keys only* (recommended, still the default) or *Keys or
  password*; the Desktop installer has an "Allow SSH logins with a password"
  switch on its account screen (off by default). Both warn that a password can be
  guessed by anyone who can reach port 22. Field report: people new to Linux and Windows
  admins could not get into a fresh Server at all, because they had never made a
  key and the key import assumes they have one. Key-only stays the default; a
  password is now a visible, warned choice that can be undone.
- **`pengyos-ssh-password status | on | off`** (Server and Desktop) changes it
  later. `on` writes `/etc/ssh/sshd_config.d/50-pengyos-ssh-password.conf`,
  checks it with `sshd -t` and reloads sshd; every login then shows a reminder
  (`/etc/motd.d/`). `status` lists each account's keys and, while passwords are
  on, the two commands that make a key and copy it over (`ssh-keygen`,
  `ssh-copy-id`, or the PowerShell line for Windows). `off` refuses while no
  account has a key, since SSH would then work for nobody (`--force` overrides).
- **What stays the same:** root never logs in with a password over SSH
  (`PermitRootLogin prohibit-password`). The image's `sshd_config` now begins
  with `Include /etc/ssh/sshd_config.d/*.conf` (sshd keeps the first value it
  reads), so the drop-in overrides `PasswordAuthentication no` without editing
  the image's file, and it lives in the `/etc` overlay on `data`, kept across
  updates. (26.11.6 also set `PerSourcePenalties authfail:15s`; removed in
  26.11.7, see above.) The Server's
  sshd.service gains `ExecReload` (`sshd -t`, then SIGHUP).
- **Fixed:** the line-by-line installer skipped the SSH page after "Enter to skip
  Wi-Fi", so no key was asked for.

### Changed — Pengy 1.15.0: chat search, Edit Chat, bulk rename, web dark mode; Linux 7.3.3 (2026-11-07)
- **Pengy 1.14.1 -> 1.15.0** in every edition (CLI, web, and the Qt app on
  Desktop). New: **chat search** (Ctrl+K in the app, a search box in the web
  UI, `/search` in the CLI) that also searches message text and jumps to the
  match; an **Edit Chat** dialog (rename, have the model generate a title,
  export as Markdown; `/title` in the CLI); **Bulk Rename Chats** in Settings,
  which never touches a name you typed; and **dark mode in the web UI**,
  following the shared theme setting.
- Fixes that matter on PengyOS: stopping a tool can no longer signal every
  process the user owns. The old `kill -9 -<pgid>` could be misread as
  `kill(-1)` and log the whole session out; it now calls `kill(2)` directly.
  `javascript:` and `data:` links in model replies are stripped in the web UI.
  The 1.14.2 dependency refresh brings rustls 0.23.46, rustls-webpki 0.103.16,
  zstd 0.13.4, zip 9 and primp 2.
- **Linux 7.3.1 -> 7.3.3**, stable point releases in the same series. The
  tarball hash in `patches/linux/7.3.3/linux.hash` is checked against
  kernel.org's signed sha256sums.asc. Every edition's shipped kernel
  `.config` gives the same options on 7.3.3 under `olddefconfig`. Neither
  point release touches the kthread nullfs root or `scoped_with_init_fs()`,
  which the nvidia-open RTD3 patch (0001) relies on.
- The post-build kernel-config check now reads the configured kernel's
  `.config`. It used whichever `linux-*/` build dir it found first, which after
  a version bump can be the stale one.

### Added — updates can run unattended, and a bad one always finds its way back (2026-11-06)
- **Health-gated confirm.** A trial boot of a new slot is kept only if
  `/usr/lib/pengyos/update-health.d/` and the machine's
  `/etc/pengyos/update-health.d/` pass (the image checks that `nftables`,
  `sshd` and `systemd-networkd` are active where enabled); otherwise the
  machine restarts into the old slot. Until now a trial whose firewall failed
  to load was kept as soon as it reached multi-user. The router example
  bundle ships a `50-router` check.
- **A trial boot always ends.** GRUB marks trial boots (`pengyos.trial=1`).
  A trial that drops to emergency/rescue mode, or is not confirmed within 15
  minutes (`pengyos-update-deadline.service`), restarts, and so does a panic
  (`CONFIG_PANIC_TIMEOUT=10`, Server layer) or a wedged PID 1 (systemd now pets
  the iTCO/sp5100 watchdog the Server kernel already had:
  `RuntimeWatchdogSec=60s`). Before, all of these waited for someone at the
  power button.
- **Failed versions are remembered** and not installed again unless asked for
  by name (`apply --version`). The login message says which one failed and why.
- **Unattended updates, opt-in**: `sudo pengyos-update auto on [--at 04:00]
  [--soak 3]`. They install the newest release on the machine's channel that
  has not failed here and was first seen at least the soak period ago, in a
  fixed daily window, and restart only after a good install.
  `pengyos-update-auto.timer` is preset-disabled. pengyos-update 0.3.0 (now
  with a `spec.md`).

### Added — a Server can be a router without editing a file the image owns (2026-11-06)
- **Two include points in the Core firewall** (`/etc/nftables.conf`): the
  forward chain includes `/etc/pengyos/nftables.d/forward/*.nft`, and
  `table inet pengyos` includes `/etc/pengyos/nftables.d/table/*.nft` at table
  level (NAT chains, rate-limit sets, an early input-hook chain). Until now a
  router had to replace `nftables.conf` wholesale, which shadows every later
  image's firewall. Subdirectories, so the input chain's `nftables.d/*.nft`
  (every `pengyos-firewall allow` file) is unchanged; a box that writes nothing
  there has no NAT chain. `pengyos-firewall status` lists both directories.
- **dnsmasq moved from the Desktop layer to the Server layer** (the Desktop
  inherits it, so NetworkManager's hotspot is unchanged), with
  `/usr/lib/systemd/system/dnsmasq.service`. The unit ships **disabled**:
  Buildroot's `preset-all` enables any unit no preset names, so
  `10-pengyos-server.preset` says `disable dnsmasq.service`; otherwise every
  Server and Desktop would have become a DHCP server. `/var/lib/misc` (the
  default lease file's directory) is made by tmpfiles.
- **An example router bundle** on the Server, `/usr/share/pengyos/examples/router/`:
  NICs named `wan0`/`lan0` by MAC (`.link`), `05-*.network` files that sort
  before the image's `10-pengyos-ethernet.network` (no deletion needed), IPv6
  prefix delegation, WireGuard by networkd, dnsmasq with `bind-dynamic` (it
  coexists with resolved's stub), and the three firewall files. pengyos.txt
  points at it. Written for moving behorouter (Ubuntu 26.04) to PengyOS Server
  (`~/Personal/Research/pengyos-router-plan.md`).
- The firewall tests now run the real `nft -c` on the shipped ruleset, alone and
  with the example bundle (user namespace, no root); `provision-build-host.sh`
  installs `nftables` for them. Gotchas they pin: NAT in an inet table must say
  `dnat ip to` / `snat ip to`, and a `set` cannot be declared inside a chain.

### Added — uv on the host; Python builds that need a compiler reach the dev guest (2026-11-05)
- **`uv` and `uvx`** ship in Server and Desktop (`/usr/bin`), built from source
  (`package/uv`, 0.13.7, the self-update feature left off). The one-venv-per-app
  recipe (USE-CASES US-SRV-10) runs on the host against its own `python3`. Until
  now uv came only from the dev guest's installer in `~/.local/bin`, which is not
  on the host's PATH (Pengy's Server field review, R4).
- **A Python package that must compile** is built as a wheel in the dev guest for
  the host's Python and installed on the host with `--find-links`:
  `dx uvx --python 3.14 pip wheel --no-deps -w ~/wheels PKG==VERSION`, then
  `uv pip install --find-links ~/wheels PKG`. Proven on behothinkpad (26.11.1) with
  netifaces from its sdist and a local C extension. pengyos.txt ("BUILDING CODE")
  and the `gcc`/`cc` stub print it.
- **Fixed: the host Python named the build host's compiler.** sysconfig's CC, CXX,
  LDSHARED, BLDSHARED, LINKCC and AR were `/data/build/.../host/bin/x86_64-buildroot-linux-gnu-gcc`,
  so such an install failed with "No such file or directory" for a path on our
  build machine and never reached the stub. external.mk strips the prefix (`gcc`,
  `g++`, `gcc-ar`), and Server's post-build refuses an image that still has it.
- The dev guest verifies that its `sudo` needs no password (distrobox's rule for a
  rootless box). The review's "guest sudo wants a password" came from a box made
  with plain `distrobox`; through `pengyos-guest` it never did.

### Fixed — Desktop: no 4 GiB locked-memory cap from PipeWire (2026-11-05)
26.11.1 removed systemd's 8 MiB memlock default so GPU containers can run with
`--ulimit memlock=-1`. On Desktop, PipeWire's `limits.d/25-pw-rlimits.conf` still
capped the `pipewire` group (every desktop user) at 4 GiB, soft and hard, through
pam_limits, so a container asking for no limit quietly got 4 GiB (beholaptop,
26.11.2). `limits.d/60-pengyos-memlock.conf` sorts after it and sets
`@pipewire memlock unlimited`; PipeWire's realtime lines are unchanged. Server was
never affected (no PipeWire).

### Added — AMD GPU compute in containers: /dev/kfd, crun, memlock, `pengyos-gpu-memory` (2026-11-04)

- The kernel has KFD (`CONFIG_HSA_AMD`, with `HSA_AMD_SVM` and `DEVICE_PRIVATE`), so
  `/dev/kfd` exists and ROCm containers see an AMD GPU. It has no Kconfig default and
  had never been on, so no ROCm workload (gufo, halogen, llama.cpp-rocm, PyTorch) ran
  on any edition. ROCm stays in the container, as CUDA's toolkit does on Server NVIDIA.
  Server layer: every edition but Core.
- podman runs containers with crun (`BR2_PACKAGE_CRUN`): rootless `--group-add
  keep-groups`, which GPU containers use to keep the render and video groups, needs it.
- No locked-memory limit (`DefaultLimitMEMLOCK=infinity`, system and user managers):
  GPU inference containers run with `--ulimit memlock=-1`, which a rootless container
  could not raise above systemd's 8 MiB.
- `pengyos-gpu-memory status|set SIZE|reset`: how much system RAM an AMD GPU may map
  (GTT), raised from the kernel's half of RAM up to RAM minus 4 GiB (`ttm.pages_limit`
  and `amdgpu.gttsize` in `/etc/modprobe.d`, at the next boot). The Strix Halo knob:
  a 70–120 GB model needs it.

### Added — `/usr/share/pengyos.txt` and the login nudge (2026-11-04)

- Every image has `/usr/share/pengyos.txt`, one page on how this edition works,
  written at build time from what the image holds: the read-only image and A/B
  updates, installing software, the dev guest and `dx`, timers instead of cron, the
  Quadlet lanes and `pengyos-services`, the firewall, the commands it ships, what it
  leaves out on purpose, and the package list (`/usr/share/pengyos/packages.txt`).
- The motd's first line names it: `PengyOS Server 26.11.1 -- how this system works:
  /usr/share/pengyos.txt`. `ssh host cmd` shows no motd, so every "not installed"
  stub, `/etc/os-release` (`PENGYOS_README`), the skel skills and a silent
  `PENGYOS_README` export carry the pointer too.

### Added — `pengyos-services` (2026-11-03)

`pengyos-services status` answers, in one command, what took eight in Pengy's Server
review: for every systemd unit, Quadlet and VM, whether it runs, whether it starts at
boot (a Quadlet's `generated`, a user service without linger), which ports it listens
on, whether the firewall lets the LAN in, and its real memory use (peak and anon, not
page cache). It names each problem (a Quadlet with no unit and the key that broke it,
a VM forward on 127.0.0.1 behind an opened port, two services on one port, a firewall
rule with nothing behind it) with the command that fixes it. `--json` and `--check`
are for scripts and host moves. Read-only, in every edition.

### Removed — BusyBox (2026-11-03)

BusyBox is no longer in the image. Every command it still answered now comes from its
own package, in Core, so every edition has it:

- **Accounts:** shadow's `login`, `passwd`, `nologin`, `useradd`/`usermod`/`groupadd`,
  `gpasswd`. `adduser`, `addgroup`, `deluser` and `delgroup` remain, as a front end to
  them that takes Debian's long options and BusyBox's short ones (`adduser bob`,
  `adduser bob docker`, `adduser --system svc`).
- **Network:** iputils `ping`/`arping`/`tracepath`, `traceroute`, net-tools (`netstat
  -tulpn`, `ifconfig`, `route`, `arp`). **curl and GNU wget on every edition**: Core
  had only BusyBox's wget. `dig`, `host` and `nslookup` are BIND's tools on Server and
  Desktop; on Core they print the `resolvectl`/`getent` equivalents.
- **Hardware:** `lspci` and `lsusb` with names, `hdparm -I`.
- **Everything else:** `strings`, `ar`, `nm`, `objdump`, `readelf` (binutils, without
  the linker: `ld` and `as` still point at the dev guest), GNU `bc`/`dc`, `cpio`,
  `dos2unix`, `lzop`, `clear`/`reset`/`tput`, `mkpasswd` and `whois`, `run-parts`,
  `setpriv`, and `/usr/bin/[` from uutils.
- **Gone, no successor:** `start-stop-daemon` and `watchdog` (systemd does both),
  `microcom`, `fbset`, `hexedit` (use `vim` + `xxd`), `lsscsi` (`lsblk -S`), `ts`,
  `uuencode`, the `ipaddr`/`iplink`/... shorthands (`ip addr`), and `ash`.

Also fixed: `dnsdomainname` on Server printed "coreutils: missing argument" (net-tools
and uutils both install `hostname`); it is `hostname -d` now.

### Changed — Vim is the editor, and BusyBox loses what other packages already own (2026-11-03)

First step of taking BusyBox out of the image. **Vim** joins Core (so every edition):
`vi` is Vim, `:help` works (Buildroot's recipe deletes the help files; `external.mk`
puts them back), and Vim's `xxd` replaces BusyBox's. BusyBox's `vi` and `xxd` are
compiled out, along with 23 applets that a real tool already shadowed in every edition
(`uname`/`whoami` from uutils, `init`/`halt`/`reboot` from systemd, `ip`, `xz`,
`mke2fs`, `hexdump` and others). The applets BusyBox is still the only provider of
(most of them on Core: `login`, `passwd`, `ping`, `wget`, `lspci`, ...) go in later
steps, each with its replacement.

### Added — the gate refuses merge-conflict markers (2026-11-03)

`check_conflict_markers` fails on any tracked file with a `<<<<<<<` or `>>>>>>>` line
(patches excepted). 539a4c63 landed tools/README.md with a live conflict block, and
nothing caught it until a Pengy field review read the file.

### Added — the system Quadlet lane is there and explained (2026-11-03)

Server (and Desktop) now ship `/etc/containers/systemd/` with a README: the system
lane (rootful, up at boot with nobody logged in, no linger) against the user lane
(`~/.config/containers/systemd`, needs linger), an example, and the two traps a Pengy
field review hit: a key quadlet does not know leaves no unit at all (the generator's
`--dryrun` names the key), and `is-enabled` answers `generated` for a unit that does
start at boot. The directory did not exist before, so nothing pointed at the lane
US-SRV-9 fits best.

### Added — the host says how to build: compiler stubs and `dx` (2026-11-03)

`cc`, `c++`, `gcc`, `g++`, `ld`, `as`, `make`, `cmake`, `ninja`, `pkg-config`, `go`,
`gofmt`, `cargo`, `rustc` and `rustup` are now stubs on every edition (one script,
`board/core/tool-stubs/pengyos-no-toolchain`, under each name; never where a real
tool exists). Like the `crontab` stub, each says what to do instead and exits 127:
on Server and Desktop, `pengyos-guest apply dev` and `dx <command>`; on Core, that
this edition has no build guest. `dx` (Server, Desktop) runs one command in the
dev guest from the host, in the current directory, with its exit code passed back.
Both were Pengy's on behoserver (`~/.local/bin`). Its field review of Server
showed what their absence cost: an agent concluded the machine could not compile
at all before it found the dev box.

### Added — `push-site.sh --delete`: a prune reaches the live server (2026-11-03)

`pengyos-release prune --apply` removes superseded releases from the local site, but
`scripts/push-site.sh` copied with plain `rsync -a`, so the server kept every pruned
release. `--delete` adds `rsync --delete-after` for `update/` and `download/`, with the
same retries. It refuses unless SITE has `update/feed.xml` and `download/index.html`, so
a wrong or empty SITE cannot empty the live site. `release.sh --push` does not pass it.

### Fixed — remote desktop no longer dies when the monitor sleeps, or the portal crashes (2026-11-02)

- **RDP came back black or frozen, with dead input, after the monitor was switched off
  or blanked.** The portal session shares one output object, and a monitor going away
  (an LG UltraGear also drops off HDMI for a moment on every screen blank) makes
  cosmic-comp replace it, which silently kills the session. `pengyos-rdp-server` now
  replaces its portal session whenever the outputs change, the stream stalls for 2 s,
  input keeps failing or the portal closes it, closes the session when stopped, and
  waits for a display instead of crash-looping. A connected client sees frames resume.
- **The COSMIC portal panicked after a few minutes of screencasting** (`duplicate_frame`),
  taking every screencast and RDP session down. A race in cosmic-client-toolkit's frame
  handling; `cosmic-patches/xdg-desktop-portal-cosmic/0001` hands a frame's result over
  only after the frame is destroyed.

### Changed — Linux 7.3.1: the kernel moves off the retired 7.2 series (2026-11-02)

The kernel moves from 7.2.13 to 7.3.1. kernel.org marked 7.2 end of life with 7.2.15
(2026-11-01), so 7.2 gets no more fixes; 7.3.1 is the first point release of the
current stable series, inside SPEC's "one or two releases of its `.0`". Its sha256 is
pinned in `patches/linux/7.3.1/linux.hash`, from kernel.org's signed `sha256sums.asc`.
Every edition's shipped config carries over under `olddefconfig` with no fragment
symbol lost; the four symbols that drop out no longer exist in 7.3 (`PROC_SYSCTL` is now
part of `SYSCTL`, which stays on). The NVIDIA editions need the nvidia-open RTD3 fix
(next entry), which lands first.

### Fixed — NVIDIA laptops can power the dGPU down on Linux 7.3 (2026-11-02)

- **Runtime D3 (RTD3) keeps working on hybrid AMD/Intel + NVIDIA laptops under Linux
  7.3.** 7.3 starts kernel threads in an empty root filesystem, and nvidia-open
  615.78.08 opens the GPU's PCI config file from one, so the open failed, the driver
  decided RTD3 was unsupported without logging an error, and the dGPU stayed powered
  (battery drain and heat). NVIDIA/open-gpu-kernel-modules#1507, still open.
  `package/nvidia-open/0001` does that one open with 7.3's `scoped_with_init_fs()`; on
  older kernels it changes nothing. Ledgered as `nvidia-open-615.78.08-fork`.

### Fixed — LAN names resolve (2026-10-31)

- **Bare LAN names work: `ssh miniserv`, `ping behopc`.** systemd-resolved sent a
  single-label name only over LLMNR, which nothing on a home LAN answers, never to the
  router's DNS that knows every DHCP client by name; `getent hosts miniserv` failed while
  `nslookup miniserv 10.0.23.2` worked (behoserver). `ResolveUnicastSingleLabel=yes` in every
  edition.
- **`NAME.local` on the Server and Core**: mDNS was on in resolved but off on every link, so
  `.local` names neither resolved nor answered. The wired and Wi-Fi networks now enable it
  (the firewall already accepted 5353/udp). The Desktop keeps avahi as its mDNS stack.

### Changed — the owner can read the system journal; `pengyos-update status` needs no sudo (2026-10-31)

- **The machine's owner is in `systemd-journal`**, so `journalctl -b` and `journalctl -u UNIT`
  show the system's logs without sudo (they are in `wheel`, so this grants nothing sudo
  doesn't). New installs get it from the installer; existing owners from merge-accounts at
  the first boot of this image. Pengy, debugging as the owner, saw only the user's journal.
- **`pengyos-update status` shows both slots without sudo** (pengyos-update 0.2.0): the
  commands that already run as root (`confirm` at every boot, `apply`, `rollback`) record the
  slot table in the world-readable state file. Pengy had asked for a passwordless sudo rule
  only to see the slots; no such rule ships.

### Added — nvtop on Server and Desktop (2026-10-31)

- **`nvtop`**, the htop-like GPU monitor (our recipe, `package/nvtop`, 3.3.2): utilization,
  memory, clocks, power and the processes on each GPU over time. NVIDIA through NVML,
  dlopened, so it shows the GPUs on the NVIDIA editions and runs quietly elsewhere; AMD
  (libdrm_amdgpu, now on the Server) and Intel (i915/xe fdinfo) everywhere. In the
  Server's feature list, so a layer edit can't drop it silently.

### Fixed — first Server NVIDIA install on real hardware (behoserver, 2026-10-31)

- **nvidia-persistenced starts.** It dlopens `libnvidia-cfg.so.1`, which the
  `nvidia-open` recipe never installed, so the unit failed at every boot on both
  NVIDIA editions ("Failed to open libnvidia-cfg.so.1"). The GPUs worked, but were not
  kept initialized between jobs. `libnvidia-gpucomp`, which `libcuda` dlopens, was
  installed only with the graphics option; it is now in every NVIDIA image.
- **A missing dlopened driver library fails the build.** dlopen()ed libraries are not
  in `DT_NEEDED`, and the QEMU boot check has no NVIDIA GPU, so neither caught this.
  `package/nvidia-open/check-dlopen-libs.sh` now scans every program and library the
  recipe installs from the driver bundle for driver-library names, and fails if one is
  in the bundle but not installed, unless it is on a short optional list with a reason
  (CUDA debugger, PKCS#11, tile IR, the container sandbox helper, and CUDA's GL interop
  on the headless Server).
### Added — /usr/local for the machine's own programs, libraries and firmware (2026-10-31)

- **`/usr/local` exists and survives updates.** It points to `/var/usrlocal`, on data
  (Fedora's image-based editions do the same). `/usr/local/bin` is first on the default
  `PATH` (sudo and systemd services already had it), `/usr/local/lib` is in
  `ld.so.conf`, and preinit points the kernel's firmware search at
  `/usr/local/lib/firmware` before any module loads. A program, library or firmware
  blob the image does not ship yet can be dropped in without `LD_LIBRARY_PATH` or
  waiting for an image. The build fails if a package ever installs into `/usr/local`.

### Added — stopgap library directories (2026-10-31)

- **`/etc/ld.so.conf.d/` works.** A directory listed in `/etc/ld.so.conf.d/NAME.conf`
  (then `sudo ldconfig -X`) is on the loader's path, for a vendor SDK under `/opt` or a
  library copied in until the next image ships it (behoserver needed
  `libnvidia-gpucomp` before 26.10.55). Before, there was no `/etc/ld.so.conf`, so the
  only way was `LD_LIBRARY_PATH` in each program's environment.
- **The cache can't go stale across slots.** `/etc/ld.so.cache` lives in the `/etc`
  overlay on data while `/usr` changes with every update or rollback, and it records
  full paths. `pengyos-ldconfig.service` rebuilds it early in every boot (systemd's own
  `ldconfig.service` runs only when `/usr` is newer, which misses a rollback), and
  removes it when no `.conf` is listed: the image itself needs no cache.
  The config itself ships as `/usr/lib/pengyos/ld.so.conf` and is linked to
  `/etc/ld.so.conf` at boot (tmpfiles): Buildroot's target-finalize refuses an
  `/etc/ld.so.conf` in the image, and the link keeps it following the image.

### Fixed — found testing containers and VMs on the ThinkPad Server (2026-10-31)

- **Rootless podman has its API socket.** Buildroot installed only the system
  `podman.service`/`.socket`, so `systemctl --user enable --now podman.socket` (what
  Docker-compatible tools need) failed with "Unit podman.socket does not exist". The image
  now has podman's user units (`podman.socket`, `podman.service`, `podman-restart.service`,
  `podman-auto-update.service`/`.timer`) and the system `podman-restart` and auto-update
  ones. Before, nothing started `--restart=always` containers after a reboot. All ship
  disabled, as upstream does.
- **`pengyos-vm create --image` grows the disk to 20G by default** (sparse). A Core VM
  kept the image's 1 GB root, with 362 MB free.
- **`pengyos-vm` says to open a forwarded port inside the guest.** A PengyOS guest is
  default-deny, so `--forward 8080:80` answered nothing until `pengyos-firewall allow 80`
  was run in it.
- Checked on the ThinkPad: the units install with `/usr/bin/podman` substituted, and a
  Core VM got a 20 GB root (19 GB free) and the hint for port 80.

### Fixed — boot-menu fixes reached installed machines one update late (2026-10-31)

26.10.52 put the screen last on the kernel line on real hardware, but an installed machine
updated to 26.10.52 still booted with the old order. `pengyos-update apply` runs on the
system being updated *from*, so it rendered the new slot's `grub.cfg` with the old version's
template. `pengyos-update confirm`, which runs at every boot once the system has started
cleanly, now also renders the boot menu with the running system's own code. It keeps the
machine's kernel arguments, writes only when something changed, and leaves a hand-edited
`grub.cfg` it cannot read alone. So a boot-menu change takes effect on the update that ships
it. Checked on the ThinkPad on 26.10.52: the new `confirm`, run by hand, rewrote the menu .51
had written, and the next boot had `console=tty0` last and showed its status on the screen.
### Fixed — Pengy in the web UI could not use sudo (2026-10-31)

Asked on behoweather to flash two USB sticks, Pengy (in `pengy-web`) downloaded and checked
the images and then could not write them: `pengy-web@.service` set `NoNewPrivileges=yes`, so
the sudo its elevated `run_bash` uses (with the password typed into the UI) could never gain
root, and `ProtectSystem=strict` would have kept `/usr`, `/etc` and `/boot` read-only even
as root, which ruled out the Tier-1 changes US-AGT-2 is built on. Both are gone from the
unit, and so is `PrivateTmp`. A new principle (11 in `docs/principles.md`) records the rule:
Pengy is never sandboxed; it reaches root through the user's own sudo password, as at a
terminal, and who can reach it is the user's call. SPEC §1.5's tiers now say who decides,
not what is enforced. `pengyos-webui`'s
tests had also been failing since the unit's `WorkingDirectory` fix the day before; they
pass again.

### Fixed — an installer stick left plugged in opened the installer on an installed Desktop (2026-10-31)

behopc, an installed Desktop NVIDIA, rebooted into 26.10.52 with an installer stick in a USB
port and came up with the graphical installer open, running as root. The installer could
have offered the machine's second disk as a target. `pengyos-live-installer.service`
decided a boot was live because a `PENGYOS-PAYLOAD` partition existed, and an installed
machine with the stick plugged in has one too. The bug dates back to the earliest images.
It now also requires a live kernel line: installed systems always boot with `pengyos.data=`,
the test `greetd-config`, the PipeWire root drop-ins and the Server's console installer
already used. `live-installer` refuses to run on an installed system even if started some
other way. The Firefox setup had the same mistake inverted (skipped on an installed machine
with a stick plugged in) and now runs on any installed system. A gate test keeps the
stick's label from being used as the live test again.
Checked under QEMU on a Desktop installer stick built from this change: on its own it
opened the installer (session check 5/5, screenshot); booted with `pengyos.data=` on the
kernel line, systemd logged "PengyOS installer (live USB) skipped, unmet condition check
ConditionKernelCommandLine=!pengyos.data", and automatic login was off.

### Fixed — startup apps that need X11 (Steam) failed at login (2026-10-31)

Steam, added to the startup apps on behotv, showed "The unofficial Steam Flatpak app
requires a correctly-configured desktop session, which must provide the DISPLAY
environment variable" at every login, and started fine from the launcher later.
`session-autostart` started the entries as soon as the user manager had
`WAYLAND_DISPLAY`; cosmic-session exports Xwayland's `DISPLAY` about a second after that
(on behotv, Steam started 0.27 s too early). It now waits for `DISPLAY` too, up to 15 s,
and starts the entries without it after that, so a session without Xwayland still gets
its startup apps. Checked on behotv (fix bind-mounted over 26.10.51): after a reboot Steam
started 0.46 s after `DISPLAY` was exported, with no dialog.

### Fixed — a shutdown waiting on a VM looked hung, and boot was a black screen (2026-10-31)

Found rebooting the ThinkPad Server into 26.10.51: it sat at a blinking cursor for over
three minutes. Nothing had hung. A test VM running an older Core, which ignores the ACPI
power button, held the shutdown for pengyos-vm's full 100 s stop timeout, and the screen
said nothing about it.

- **The screen shows systemd's boot and shutdown status on real hardware.** Where GRUB
  finds a serial port, `console=ttyS0` came last on the kernel line, which makes the
  serial port `/dev/console`, so `[  OK  ] Started …` and `A stop job is running for …`
  went only there and the screen stayed black. GRUB now names `console=tty0` again after
  the serial port on real hardware (the Core, Server and Desktop sticks, and installed
  systems, whose grub.cfg `pengyos-update` rewrites at the next update). The kernel log
  still goes to both; under QEMU the serial port stays `/dev/console` for the boot checks.
- **A VM gets 30 s to shut down when everything is going down** (a shutdown, a reboot, or
  the last logout without linger), not 100 s; `pengyos-vm stop` still waits the full 100 s.
- **The console says what it is waiting for**: `Waiting for virtual machine to shut down:
  core1 (beholder). A guest that ignores the power button is switched off after 30 s.`
  (`pengyos-vm-shutdown-notice.service`, Server and Desktop). A VM's own `qemu.log` says
  when it was asked to shut down and when it was switched off.
- Checked on the ThinkPad (T470) with the changes applied by hand: boot and shutdown
  status on the screen, and a `sudo reboot` with a VM that ignores the power button
  waited 30 s, with the notice and the stop-job counter on screen.

### Fixed — release.sh publishes only with notes (2026-10-31)

26.10.51 went out by hand with no `--notes`, so the update page, the feed and the Updates
app had no description for it (added afterwards; notes are not part of the signed
manifest). `--publish`/`--push` now refuse to start without a non-empty notes file. The
nightly always passes one.

### Added — throwaway VMs: `pengyos-vm run` (2026-10-31)

Core is decided: it is a **disposable VM image**, not a machine to keep and update
(SPEC §2.1 and open question 4, USE-CASES US-CORE-8; US-CORE-4 is retired for Core). It
gets no A/B layout and no installer; a newer Core is a newer image for the next VM.

- `pengyos-vm run [--copy PATH] [--fetch PATH] [--timeout 10m] -- COMMAND` on the Server
  boots a fresh VM on a copy-on-write overlay of a cached image (`--image`, or
  `$PENGYOS_VM_IMAGE`), with an SSH key made for the run, puts the files in `/root/run`,
  runs the command, copies results back and deletes the VM. No command: a shell, deleted
  when you leave. The exit status is the command's. Ctrl-C, SIGTERM and a closed
  terminal clean up; a run killed outright is swept by the next one.
- On the ThinkPad (KVM) with the 26.10.51 Core image: 15 s for the first run (unpacking
  and converting the image once), 9 s for a run with `--copy` and `--fetch` after that.

### Added — remote desktop over RDP (2026-10-31)

The Desktop can be used from another computer with an ordinary RDP client (Windows' Remote
Desktop Connection, Windows App on a Mac, Remmina, FreeRDP). It shares the session that is
logged in, as it is on the screen.

- `pengyos-remote password|on|off|status|forget` sets it up as the user: an RDP password
  (separate from the login password, 0600), a TLS certificate for the machine, and the user
  unit `pengyos-rdp-server.service`, which runs in the desktop session (the first session
  asks on screen). `on --local` listens on 127.0.0.1 only, for SSH tunnels.
- The **Remote Desktop** app is a window over those commands.
- `pengyos-rdp-server` is the 2026-10 prototype made a product: the portal's RemoteDesktop
  + ScreenCast, PipeWire, and ironrdp-server **vendored with our patches** (ledgered as a
  fork, 8 of 10; pengyos-nightly now watches crates.io for ironrdp releases). The patches
  are what made FreeRDP 3.14 (Remmina's snap) and Remmina's resizing work.
- Verified on behoweather: FreeRDP 3.32 through an SSH tunnel saw the live screen; a wrong
  password was refused at NLA.
### Added — pengy-vmm: your VMs in a browser (2026-10-31)

`systemctl --user enable --now pengy-vmm`, then open `pengy-vmm url`: the VM list, start /
shut down / force off / start at boot / delete, the serial console, and a New VM form.
Every button runs `pengyos-vm` as you. It listens on 127.0.0.1 with a per-user token
(other accounts can reach the port), and changes need the token in a header too.

### Changed — users set their own linger; Core honours the power button (2026-10-31)

- **polkit is on the Server now** (it was Desktop only), with
  `60-pengyos-linger.rules`: any user may `loginctl enable-linger` for their own
  account, no sudo. Before, logind had nothing to ask and allowed only root, so a
  user's VMs and rootless containers stopped at logout unless an admin stepped in.
  Other daemons can authorize through polkit the same way later. It brings setuid
  `pkexec` and `polkit-agent-helper-1` to the Server, as on the Desktop.
- **systemd-logind is in Core** (it was Server and up). Core ignored the power
  button: a Core box kept running, and `pengyos-vm stop` of a Core VM waited out its
  100 s and then cut the power.

### Added — `pengyos-vm`: virtual machines without QEMU command lines (2026-10-31)

Running a VM on a Server meant a long `qemu-system-x86_64` line, a tmux to keep it
alive, NAT only, and nothing to stop or restart it. `pengyos-vm` (Server and Desktop)
makes a VM from an installer ISO or a disk image (`.xz`/`.gz`, or a URL), runs it as the
user under `pengyos-vm@NAME.service`, and gives it a serial console, VNC on 127.0.0.1, an
SSH forward (`pengyos-vm ssh NAME`), port forwards, `autostart` and a clean ACPI `stop`.

- **Bridge mode** (wired only): `sudo pengyos-vm bridge enable` puts the port on
  `pengyos-br0` (networkd, same MAC). `qemu-bridge-helper` is now **setuid root**; it
  allows only the bridges in `/etc/qemu/bridge.conf`, which exists only after `bridge
  enable` (`allow pengyos-br0`). The firewall's forward chain accepts bridged frames
  (br_netfilter is active on the Server, and its drop policy would see them).
- **QEMU has VNC** (`BR2_PACKAGE_LIBVNCSERVER`): before, `-vnc` was "invalid option",
  so an installer with no serial console could not be seen at all.
- A user's VMs stop when they log out unless linger is on (`loginctl enable-linger`;
  `start` says so, `autostart on` turns it on).

### Added — a freshly written Core can be reached over SSH and fills its disk (2026-10-31)

Core has no installer, and SSH is key-only, so a written Core image was reachable only
from its console. `pengyos-provision.service` (Core only; Server and Desktop mask it)
runs every boot before sshd:

- **SSH keys**: `pengyos/authorized_keys` on the EFI partition (any OS can write that
  FAT partition after flashing) is added to root's keys. A VM can skip the file:
  systemd already turns an `ssh.authorized_keys.root` credential into root's keys
  (QEMU `-smbios type=11,value=io.systemd.credential.binary:ssh.authorized_keys.root=…`).
- **Hostname**: the `system.hostname` credential or `pengyos/hostname` replaces the
  default `pengyos-core` (systemd alone lets the image's `/etc/hostname` win).
- **Disk**: once, the root partition and its ext4 grow into the space after them;
  the image's 1 GB root used to stay 1 GB on any disk.

Core's SSH sessions get `LANG=C.UTF-8` too (`SetEnv` in its sshd_config: Core's
sshd runs without PAM, so the Server's pam_env fix never reached it).

### Changed — App Library: a Games folder, no empty Office folder (2026-10-31)

COSMIC's built-in App Library folders are Office, System and Utilities. PengyOS ships
no office software, so Office was always empty, and the eight pengy-* games had no
folder of their own. The Desktop now ships its own default folder list: Games (by the
`Game` category), then System and Utilities unchanged. Someone who has already edited
their folders keeps their own list.

### Changed — Core is no longer offered as a download (2026-10-31)

Core is the base every other edition is built on, and release.sh still builds and
smoke-tests it with every release. As a download it was a dead end: no installer, no
SSH key or user (SSH is key-only, so the only way in was the console's root
autologin), no updater, and a 1 GB root filesystem on any disk. `download-publish`
now refuses it and the download page no longer lists it; older releases' Core files
stay on the site, unlisted. A Core that is worth downloading (first-boot provisioning,
grown disk, updates) is the next step, as the VM manager's template.

### Added — File Sharing, an app for sharing folders on the Desktop (2026-10-30)

- **File Sharing** (`pengyos-sharing`, in the Applications list): see what is shared and
  the addresses other computers use (`\\computer\name`, `smb://computer/name`), share a
  folder with a picker and a suggested name, make it read-only, change or stop sharing
  one, and set your share password. It is a window over `pengyos-shares`, run through
  `pkexec`; administrators (wheel) need no password, the same as for Printers and
  Updates (`60-pengyos-shares.rules`, which allows that one program only).
- `pengyos-shares status` works without root (it leaves out who has a share
  password, which is root's to see), and `add` takes its default user from pkexec as
  well as sudo.

### Fixed — found on a ThinkPad Server: installer restart, late sshd, pengy-web, Quadlet (2026-10-30)

Found installing a Server on a ThinkPad from the stick.

- **"Remove the USB stick, then press Enter to restart" crashed** with
  `OSError: [Errno 5] Input/output error: 'systemctl'`: `systemctl` lived on
  the stick that had just been pulled. Both installers (console and Desktop
  GUI) now open `/proc/sysrq-trigger` while the stick is still in. On Enter
  they sync, remount everything read-only and have the kernel restart the
  machine, which needs nothing from the stick, whether it's pulled or not.
  `systemctl reboot` is only the fallback when the trigger can't be opened.
  The new disk was already unmounted and synced, so the crash never damaged an
  install.
- **sshd came up two minutes after boot on machines with an unplugged network
  port.** `systemd-networkd-wait-online` waited for every link, including an
  empty Ethernet port beside Wi-Fi, until its 2-minute timeout. sshd waits for
  network-online, so it waited too. It now waits for any one link (`--any`).
- **networkd no longer takes a hostname from DHCP.** The installer names the
  machine, and a DHCP-offered name was refused with "Could not set hostname:
  Access denied" on every boot.
- **`pengyos-webui on` never started pengy-web.** The unit had
  `WorkingDirectory=%h`, but in a system unit `%h` is the manager's home
  (`/root`) regardless of `User=`, so every start failed at CHDIR (Permission
  denied) and the service restart-looped. It is now `WorkingDirectory=~`, the
  `User=`'s home.
- **Quadlet is in the image.** Buildroot built only `cmd/podman`, so a
  `.container` file did nothing, and US-SRV-9's "containers managed by systemd,
  up after a reboot with nobody logged in" could not work. `quadlet` is now
  built and linked as the system and user generator, with
  `podman-user-wait-network-online.service`. Tested on the ThinkPad: MongoDB 8
  as a rootless Quadlet service with linger came back after a reboot,
  reachable from the LAN through `pengyos-firewall` with its data intact.
- **tmux and mosh never started on Core or Server.** `/etc/locale.conf` says
  `LANG=C.UTF-8`, but only the Desktop generated locales, so `locale -a` listed
  just C and POSIX. tmux refused ("invalid LC_ALL, LC_CTYPE or LANG"), and so
  did Python's `setlocale(LC_ALL, "")`. Core now generates `C.UTF-8` (468 KB),
  and the Server's feature list checks for it.
- **SSH sessions had no `LANG`.** A console login inherits it from systemd; an
  SSH one got nothing, interactive or not. The Server's sshd PAM stack now
  reads `/etc/locale.conf` through `pam_env`, the way Debian does. Core still
  uses Buildroot's own sshd PAM file, which has no `pam_env`.

### Added — SMB: Files opens network shares, and Servers share folders (2026-10-30)

PengyOS had no SMB story at all, and nothing said so. On the Desktop, `smb://` in Files
failed with "Location is not mountable": Buildroot builds gvfs's SMB backend only when
samba4 is selected, and nothing selected it, so no Desktop image ever had `gvfsd-smb`.
The Server fragment's comment claimed the Desktop's file manager covered SMB. And there
was no way to share a folder from any edition (found by Pengy on 2026-10-30, mounting
miniserv's `/data` from behopc).

- **Desktop, client** (US-DSK-17): `BR2_PACKAGE_SAMBA4`, for gvfs's SMB backend
  (libsmbclient) and `smbclient`; Samba's Python bindings are configured out
  (`external.mk`: nothing uses them without the AD DC, and they are much of its build).
  Samba's server units (`smb`, `nmb`, `winbind`, `samba`, `samba-bgqd`) are preset off:
  `preset-all` enables any unit no preset names, so selecting the package alone would
  have started smbd on every Desktop. `features-required.txt` now fails the build
  without `gvfsd-smb`, `gvfsd-smb-browse` and `smbclient`.
- **Server (and Desktop), mounting** (US-SRV-13): cifs-utils, for `mount.cifs` and its
  `credentials=` files. The kernel's own parser ignores that option without a word, so a
  credentials-file mount went out anonymous and failed with -13.
- **Server (and Desktop), sharing** (US-SRV-14): the kernel's SMB3 server
  (`CONFIG_SMB_SERVER=m`, ksmbd) with ksmbd-tools, driven by the new `pengyos-shares`
  (`add`, `remove`, `passwd`, `status`; `tools/pengyos-shares`). No Samba server is
  built. `ksmbd.service` is preset off; the first share enables it and opens 445/tcp to
  private addresses only through `pengyos-firewall`, and the last one undoes both.
  Logins only: no guest shares, and share passwords are separate from login passwords.
- The Core preset's comment said systemd's presets end in `enable *`; they don't. An
  unnamed unit is enabled because that is systemd's default, so every package with a
  daemon needs a preset line.

### Added — an old laptop runs as a Server (2026-10-30)

A Server is homelab hardware, and that includes a laptop with a cracked screen and a
dead battery, installed at its own keyboard and then left in a corner (US-SRV-12). The
Server kernel lacked most laptop hardware: Intel Wi-Fi had firmware but no op mode
(`IWLWIFI` without `IWLMVM`, so no wlan interface), RTL8153 USB Ethernet dongles had no
driver, and there was no Wi-Fi client at all. Most of it was in the Desktop's layers;
it now sits in the Server's, and the Desktop inherits it.

- **Kernel** (`board/server/linux.fragment`): Wi-Fi (Intel DVM/MVM/MLD, MediaTek
  MT7921/7925, ath9k, ath12k, Realtek rtlwifi/rtw88/rtw89), USB Ethernet (RTL8152,
  ASIX, CDC/NCM/RNDIS, iPhone), older wired NICs (atl1c, atl1e, alx, tg3), UAS, USB4,
  USB-C (UCSI), eMMC behind ACPI SD hosts (Atom laptops' internal disk), the
  intel-hid/vbtn power button, and the ThinkPad/IdeaPad/ASUS/HP/Dell/Acer platform
  drivers. ath9k, rtlwifi, the older NICs and ACPI eMMC are new to the Desktop too.
- **Firmware and Wi-Fi client** (`server.config`): the Desktop's Wi-Fi firmware, plus
  Intel cards back to the 1000/5000/6000 series (the first 6000s through
  `external.mk`), QCA9377, Realtek 81xx/87xx and the RTL815x dongles; wpa_supplicant
  (+ `wpa_cli`, WPA3) and `iw`. networkd addresses any Wi-Fi interface
  (`20-pengyos-wireless.network`). The D-Bus `wpa_supplicant.service`, which only
  NetworkManager uses, is preset off on the Server and stays on for the Desktop.
- **The installer joins Wi-Fi** on machines with a card, before the SSH page's key
  import, and the engine carries the network to the installed system
  (`wpa_supplicant-nl80211@<iface>` enabled).
- **Laptop care, Server only**: closing the lid does nothing
  (`60-pengyos-lid.conf`; the Desktop's copy keeps suspend); the console switches the
  screen off after 5 idle minutes (`pengyos-console-blank`); the battery stops
  charging at 80% (`pengyos-battery-limit`, `/etc/pengyos/battery.conf`) where the
  platform driver offers a limit.

Tested in QEMU on the built image with a simulated Wi-Fi card and access point
(`mac80211_hwsim`, hostapd): wrong then right password, `user@host` key import over
Wi-Fi, install, and the installed system rejoining the network at boot. The key
import's "is a network cable plugged in?" errors now ask whether the machine is on the
network.

Not covered: legacy-BIOS-only and 32-bit-UEFI machines (the stick boots 64-bit UEFI
only).

### Changed — a full-screen console installer for Core/Server (2026-10-30)

The install stick's tty1 installer (`pengyos-install-tui` 0.2.0) is now a full-screen
curses installer instead of a run of prompts: an arrow-key disk list that says why a
disk can't be used, forms with inline errors, Esc to go back, a review, a progress bar,
and a last page saying how to reach the machine. The SSH page imports public keys, because a
Server is installed at a bare console where nothing can be pasted, and its sshd is
key-only: from a GitHub user (`https://github.com/<user>.keys`), from any
`http(s)://` URL, or from `user@host`, another machine that takes a password, whose
`~/.ssh/authorized_keys` is copied over SSH. Skipping SSH now
takes a second Enter after a warning. The launcher (`console-installer`) drops to the
8x16 console font when the 16x32 one leaves less than 80x24 (old 1024x768 laptop
panels), and the installer falls back to line-by-line prompts on anything smaller or
without a terminal. The unused `run`/`auto` answer-set commands are gone. Tested under
QEMU: the stick's own tty1 path installed a disk that booted with the chosen hostname,
user, keys (from GitHub, pasted, and copied from a password-SSH host) and Pengy
settings.

### Added — Buildroot's compiler cache in every edition (2026-10-29)

`BR2_CCACHE=y` in the core layer, cache in `$HOME/.buildroot-ccache` (40 GB cap),
relative paths on, so the five editions share it. A clean all-five build only has to
compile what is common to them once: last night's took ~12 h, and Desktop NVIDIA
compiled the same ~3.4 h of packages Desktop had just compiled. The first edition of
a clean build after a toolchain change (glibc in 26.10.49) still misses, since every
preprocessed source changes. pengyos-build ignores the host-ccache dependency this
adds to every package, which would otherwise have dircleaned every built package.
Existing output dirs start using it for packages rebuilt from now on; target
compiles go through it after their next clean build (the toolchain wrapper is built
with the toolchain).

### Changed — rtkit 0.14 from its new upstream; bolt stops matching Bolt CMS (2026-10-28)

rtkit moves from 0.13 (2020, github.com/heftig) to 0.14, released where upstream now
lives (gitlab.freedesktop.org/pipewire/rtkit). For the Desktop the fix that matters is
RT privileges no longer being dropped, sometimes, on resume from suspend (#13), which
PipeWire's realtime threads depend on. Same meson options, same license files.

bolt is already at upstream's newest (0.9.11). The nightly offered "1.3.1" and counted
13 CVEs against it, all from other projects of the same name: pkg-stats takes the first
release-monitoring project called bolt (boltdb, a Go key-value store) and, with no CPE
vendor, matched NVD's only `bolt` product, Bolt CMS. `BOLT_CPE_ID_VENDOR = freedesktop`
stops the CVE match (NVD has no CPE for this bolt); the version offer is denied in the
nightly's decisions with that reason.

### Changed — COSMIC is epoch-1.11.0, and the sound theme is part of the cosmic package (2026-10-28)

Every COSMIC component moves from epoch-1.9.0 to epoch-1.11.0 (upstream 2026-10-20;
1.10.0 was skipped), and the libcosmic coherence pin from `87ab8179` to `430f3d48`
(2026-10-19), the rev the 1.11.0 components' own locks resolve to. For this image:
hybrid-graphics fixes (the panel and workspaces no longer render on the NVIDIA GPU;
games launched from the App Library or the launcher go to the discrete one, via
switcheroo-control), modal dialogs that stay above their parent (xdg-dialog-v1), a
greeter that cancels the PAM session on a wrong password, idle no longer suspending on
AC when told not to, on-screen keyboard and input-method fixes, escape closing menus
the first time, touchpad tap-and-drag and drag-lock settings, and drawing tablets
mapped to a display. All 26 cargo components were relocked against the pin: about 100
crates.io version moves, two new crates (`stacker` and `psm`, through cosmic-edit), no
new git source, and every libcosmic entry at the one rev. cosmic-workspaces and
cosmic-protocols did not move.

Nine of the ten COSMIC patches apply unchanged. cosmic-notifications 0001 (the
daemon's wait for the panel) is rebased: upstream raised it from 1 s to 10 s (#181);
we keep 30 s until a cold USB-stick boot is proven on 10 s.

`cosmic-sound-theme` was its own meson recipe as well as a source-only row of the
cosmic package, so the nightly offered it as an update separate from the epoch. The
package now installs it (the `stereo` dir, `index.theme`, and the `Pop` alias that
cosmic-settings-daemon still plays its battery sounds from) and the recipe is gone.

### Changed — Linux 7.2.13, with its tarball hash-checked (2026-10-28)

The kernel moves from 7.2.12 to 7.2.13, the 7.2 stable update (232 commits: amdgpu,
i915/xe, KVM and the usual fixes). Its sha256 is now pinned in
`patches/linux/7.2.13/linux.hash`, taken from kernel.org's signed `sha256sums.asc`:
Buildroot ships hashes only for its own default kernel versions, so the custom 7.2
tarball had been downloaded without any check.

### Removed — `openssh-pengyos`: stock OpenSSH 10.6p1 again, and mosh is back (2026-10-28)

The openssh fork (2026-10-19) existed because Buildroot 2026.08 pinned 10.5p1, with two
remote unauthenticated sshd CVEs fixed in 10.6. Buildroot 2026.08.1 ships 10.6p1, the
fork's ledger expiry, so every edition is back on the stock recipe: the fork was a
faithful copy of it with the version moved (same configure, same `sshd.service`,
`S50sshd` and sysusers file), so sshd itself does not change. mosh returns to Server and
Desktop: it selects stock openssh, which is why the fork had to switch it off. The
nightly's `openssh-fork` observe source goes too; pkg-stats sees the stock recipe.
Forks: 7 of the budget's 10.

### Security — Buildroot 2026.08.1 (2026-10-28)

The tree moves from Buildroot 2026.08 to its first point release, 2026.08.1 (tag
signed by the release manager; 281 commits, 178 packages). It is mostly security
bumps: glibc (2.44-36 to 2.44-57, four CVEs), OpenSSL, OpenSSH, expat, libpng, libxml2,
libheif, libpcap, libseccomp, bubblewrap, mbedtls, go, Python and more. glibc moving
means the toolchain changes, so every edition is built clean.

Two carried patch sets reach their expiry and are deleted with their ledger entries:
libxml2's seven CVE fixes (2.15.4 contains all seven; six reverse-apply cleanly and the
NXT bounds check is upstream's own, with a follow-up) and the ca-certificates emSign
blacklist (20260816+nmu1, the Debian upload it was taken from, blacklists both roots
itself). podman stays at v5.7.0, so its patch set stays. Our `external.mk` overrides of
changed packages (glibc, lvm2, NetworkManager, python3, podman, ca-certificates) all
append and still apply. The vendored Kconfig symbol list is regenerated from the new
tree (four symbols added, none removed).

### Changed — the COSMIC portal backend is 1.9.0 and part of the cosmic package (2026-10-28)

`xdg-desktop-portal-cosmic` (screenshots, screen casting, the file chooser, settings for
Flatpak apps) was the separate `package/cosmic-portal` recipe at `epoch-1.8.0`, built
against its own libcosmic from upstream's lock, while the rest of COSMIC was 1.9.0 on the
pinned libcosmic. It is now a row of `scripts/cosmic-components.tsv` at `epoch-1.9.0`,
built by `package/cosmic` on the same libcosmic pin and `--locked` against
`scripts/cosmic-locks/xdg-desktop-portal-cosmic.Cargo.lock` (the relock moved only the
libcosmic crates to the pin; no crates.io dependency changed), and the nightly watches its
releases like every other row. Its icons are installed by the package; post-build reads
its data files from the package's build dir.

### Security — kernel memory-safety hardening on in every edition (2026-10-28)

The nightly reports kernel CVEs and never patches the kernel, so the kernel config is the
only lever on how exploitable one is, and the 2026-10-28 audit found every mainline
memory-safety option off in all five editions. Core's fragment now turns on
`SLAB_FREELIST_HARDENED`, `SLAB_FREELIST_RANDOM`, `LIST_HARDENED`, `FORTIFY_SOURCE`,
`HARDENED_USERCOPY`, `INIT_ON_ALLOC_DEFAULT_ON` and `ZERO_CALL_USED_REGS`: each turns a
class of kernel memory corruption into a crash instead of root, for code already running
as the user. Expected cost: near zero for most, 1-3% on allocation-heavy loads for
`INIT_ON_ALLOC` (Ubuntu, Fedora and Arch ship it on; `init_on_alloc=0` turns it off at
boot). `INIT_ON_FREE`, `MODULE_SIG` and the lockdown LSM are left off on purpose (see the
fragment). The post-build check fails a build where one drops out of Kconfig, and
`scripts/tests/test_kernel_hardening.py` fails the gate if one is removed. It goes to
Testing first to measure the cost on real hardware (QEMU says nothing about that).

### Changed — COSMIC is a Buildroot package (2026-10-28)

The COSMIC components and `pop-launcher` were built with cargo on the build host by
`scripts/build-cosmic.sh` and copied in by the Desktop post-build: outside Buildroot's
download, hash and rebuild tracking, against the host's toolchain. They are now one
package, `package/cosmic`, cross-built with Buildroot's rustc against the staging
sysroot in a single cargo target dir (libcosmic, iced and wgpu compile once for the set,
as before; one package per component would compile them 25 times). Its sources are
GitHub archives at the TSV's commits, sha256-pinned in `cosmic.hash`; the list and the
hashes are generated by `scripts/cosmic-recipe.py`, and the package version is a digest
of the TSV, the libcosmic pin, `scripts/cosmic-locks` and the COSMIC patches, so changing
any of them rebuilds it (a gate test fails on a stale list). Builds stay `--locked`
against the committed locks, and the components keep upstream's release profiles
(Buildroot's cargo env would turn off cosmic-comp's fat LTO). The cosmic-files feature
guard moved into the package. `build-cosmic.sh` now builds only our libcosmic apps, plus
`--relock` and `--fetch-only`.

The first release with it (26.10.47) stopped at the SBOM step: an apostrophe in
`COSMIC_LICENSE` broke Buildroot's `legal-info`, which quotes the field in single
quotes. Fixed, with a test.

Two things still come from the host: our libcosmic apps, and libclang for bindgen
(pam-sys, pipewire-sys). cosmic-viewer's libheif-sys builds libheif statically in the
target dir and finds it through its own `.pc` file; the package's pkg-config wrapper
keeps Buildroot's sysroot prefix off those paths. A clean build of the package took
about 43 minutes on the build host (5 h of CPU), once per Desktop edition.

### Security — COSMIC builds against locks PengyOS owns, with `--locked` (2026-10-28)

`build-cosmic.sh` built without `--locked`, and when the libcosmic coherence pin did not
take it ran `cargo generate-lockfile`, re-resolving the whole dependency graph to
whatever crates.io served that day; every crate's build script runs on the build host.
cosmic-idle's lock had drifted that way: 21 crates and 165 versions its upstream lock
does not name. Upstream's lock plus the pin is not reproducible either (the pin pulls
libcosmic's own git dependencies by tag). So the 25 locks the current binaries were
built from are committed in `scripts/cosmic-locks/`, every cargo build passes
`--locked` (the PengyOS libcosmic apps too), and `build-cosmic.sh --relock COMPONENT`
is the only path that resolves: it writes the lock and prints what changed, for review.
Verified on cosmic-bg: a changed checksum and a removed crate both stop the build before
anything compiles. Performance is unchanged.

An OSV query over the 2,054 crates.io crate versions in those locks on the same day found
no malicious-crate advisory and 104 vulnerability advisories across 76 versions, all in
upstream's own locks (none from cosmic-idle's drift): rustls, rustls-webpki, zstd-safe,
quick-xml, zip, quinn-proto, tokio and others. That is the inventory a cargo advisory
source in the nightly would watch.

### Security — the nightly carries a fix only from the package's own repo (2026-10-28)

The patch lane built, signed and published whatever patch an NVD reference URL served,
from any host and any scheme. It now fetches over https from an exact host list, only
from a repo the package declares in the new [`fix-repos.toml`](fix-repos.toml), and only
a patch that is the commit NVD named; each carried patch's sha256 is attested. See
`tools/pengyos-nightly/CHANGELOG.md`.

### Removed — `pengyos-recipe-uutils`: the authored copy became the live recipe (2026-10-27)

`tools/pengyos-recipe-uutils` authored the uutils-coreutils recipe, and its suite
kept the tree's copy byte-identical to the authored one. The recipe has since been
bumped in the tree (0.11.0 → 0.12.0, by the nightly on 2026-10-20) and the two
copies are identical, so the tool was a duplicate of a file that lives in
`buildroot-external/package/`, and its distinctive check was the anti-drift test
between two copies of one thing.

Its recipe rules are ported to `scripts/tests/test_uutils_recipe.py`: the Kconfig
gates (rustc arch, glibc, MMU, `select HOST_RUSTC`), the pinned version with a
source and site that track it, the MIT licence, the `.hash` spelling Buildroot's
`check-hash` actually parses, the `--no-default-features --features unix --offline
--locked` build, the multicall install with a symlink per utility, and the utility
list against the authoritative fixture — which moves to
`scripts/tests/fixtures/`, next to the BusyBox symbol list.
`scripts/tests/test_core_userland.py` keeps the wiring side (the layers select it,
every defconfig carries it, `Config.in` sources it, the utility set covers what GNU
coreutils put in Core). The tool is in git history.

### Docs — SPEC's host-built COSMIC exception said the image copies host libraries (2026-10-27)

SPEC §6 claimed COSMIC is copied in "together with a few host libraries they link",
and §7 named them: GStreamer bits, an OpenSSL/curl pair with ENGINE support, "six
libraries `cosmic-comp` needs". None of that ships. `board/desktop/post-build.sh`
now has a **No host libraries** section: it deletes `/usr/lib/compat` and the
`cosmic-store.bin` wrapper, removes every SONAME no package claims, and
`check-needed-libs.py` fails the build on any unresolved library. `libdisplay-info`
is built by `package/libdisplay-info-pengyos`; the Store runs on the image's own
OpenSSL and curl. §6/§7 and `scripts/provision-build-host.sh`'s header now say what
the build does — the host supplies cargo builds and the `-dev` packages they compile
against, nothing is copied in. §6 also said "our two libcosmic apps";
`scripts/build-cosmic.sh` builds eight.

`docs/cosmic-epoch-1.9.md` closed with "cosmic.toml is also still at epoch-1.8.0
SHAs". It moved with the shipping TSV, and
`test_every_manifest_pin_matches_the_shipping_component_set` fails a bump that moves
one pin set and not the other.

### Gate — every patch we carry in a recipe is ledgered (2026-10-27)

`divergence.toml` says every divergence gets an entry before it lands. The gate
only enforced that for global patch sets (`buildroot-external/patches/`), so five
authored recipes carried patches of ours with no entry, and nothing recorded when
those patches could be dropped. `check_ledger_covers_patch_sets` now also reads
`package/<name>/**/*.patch`. An entry claims a recipe's patches through `recipe`
or `patches_dir`. All five are ledgered. We do not offer patches upstream: each
expiry is an upstream release that fixes the problem on its own.

- **New kind `build-fix`:** for patches that only make a recipe build here.
  `appstream` (a cross build without a native appstreamcli) and `cutecosmic`
  (no Qt Quick Controls, prebuilt offline Rust bindings) are build-fixes. They
  need an expiry and an observe source but don't count against the fork budget.
- **`distrobox` and `xdg-utils` are forks:** their patches change behaviour (a
  read-only volume option podman rejects, `xdg-open` with no `file` or
  `mimetype`). The budget is now 8 of 10.
  - distrobox's Go rewrite (2.0.0-rc.4) already writes `:ro,rslave`, so that
    fork ends when 2.0 ships.
  - xdg-utils master and v1.3.0-rc.1 still lack the fix.
- **Fork observability, made precise:** the rule that a fork can't name
  pkg-stats as its observer assumed a fork always shadows a switched-off stock
  recipe. distrobox and xdg-utils have no stock recipe, and pkg-stats tracks
  them by name. Such a fork may now name pkg-stats if it gives
  `release_monitoring_id` (242098 and 5176), a claim that can be checked
  against pkg-stats' JSON. A renamed `-pengyos` fork still has to name a
  nightly source.

### Changed — find and xargs are uutils/findutils, the Rust findutils (2026-10-27)

Every edition shipped GNU findutils 4.10. It now ships **uutils/findutils
0.10.0** (`package/uutils-findutils`, Core layer): `find`, `xargs`, `locate`,
`updatedb`. The reasons are the uutils-coreutils ones: MIT instead of GPL-3.0,
and memory safety in the tool every script and agent runs over untrusted
filenames.

It was adopted on evidence, not on the test-suite score. Upstream passes 88% of
GNU's findutils suite and 87% of BFS's. What decided it was a side-by-side run
against GNU findutils on one fixture tree. That run covered every `find`/`xargs`
invocation in the image's own scripts (distrobox, lvm's `fsadm`,
`rescan-scsi-bus.sh`, `usb-devices`, the xdg-utils) and the everyday options
(`-printf`, `-print0 | xargs -0`, `-prune`, `-wholename`/`-iname` with `-o`, `-L`,
`-exec {} +`, `-regextype`, `-newer`, `-size`, `-mtime`, `-empty`, `-perm`,
`xargs -d -I -P -r -n`, and the exit codes). All 29 cases gave byte-identical
output. Its regexes use Buildroot's oniguruma (jq already shipped it on Server),
not a bundled copy.

The boot test found the one divergence the fixture tree could not show: under
`-xdev`, `-prune` on a mount point (`find / -xdev -path /proc -prune -o …`)
silently ended the walk of that directory's siblings and exited 0. GNU find
prints them. walkdir's `skip_current_dir()` popped the parent, because `-xdev` had
never entered the pruned mount point. We carry a fix with a regression test
(`0001-find-pruning-an-xdev-mount-point-must-not-end-the-walk.patch`). There was
no upstream issue or fix as of 2026-10-27, and none will be offered. It is
ledgered in `divergence.toml` as a fork (the sixth of ten), and the upstream fix
is its expiry.

**Diffutils stays GNU.** The same run found uutils/diffutils 0.6.0 has no
recursive diff (`diff -r` is rejected), no `-W`, and no `diff3` or `sdiff`. That
would be a regression for anyone diffing trees.

release-monitoring.org has no project for uutils/findutils, so pkg-stats cannot
see it age. pengyos-nightly gains a `uutils-findutils` source that reads the
upstream tags.

### Docs — status that had gone stale (2026-10-27)

- `docs/install-update-architecture.md` opened with two status banners that
  contradicted each other. The older one said there was "no update mechanism
  yet" and that installs wrote one ext4 root. They are one banner now: what
  shipped (A/B lite, `pengyos-update`), what is parked, and which tools were
  retired when.
- `docs/cosmic-epoch-1.9.md` is marked done (shipped in 26.10.8) and kept as
  the method for the next epoch bump. It and `browser-engine-viability.md` were
  missing from `docs/README.md`; both are indexed now.
- SPEC said uutils was 0.11.0 while the recipe pinned 0.12.0: the nightly bumps
  recipes, and nothing bumps SPEC. The uutils and sudo-rs rows no longer carry
  a version; the recipe is the pin.

### Changed — `wheel` is the only admin group (2026-10-27)

`/etc/sudoers` granted `%sudo`, and the installer put the owner in a `sudo`
group. But `/etc/pam.d/sudo` requires `wheel` (`pam_wheel use_uid`), so the
rule never let anyone in, with the C sudo or with sudo-rs: a user in `sudo` but
not `wheel` was refused by PAM (tested on a booted Server). The rule, the group
and the owner-groups entry are gone, so the files say what the system does:
`wheel` is the administrators, as it already was for polkit and
accountsservice. Nobody loses access. The installed owner is in `wheel`, and on
an existing machine the old, now empty-handed `sudo` group just stays in
`/etc/group`. The PAM file now lives in `package/sudo-rs` (unchanged from
Buildroot's), so the test that pins the wheel check reads a file we own.

### Removed — 30 more tools nothing used (2026-10-27)

The second half of the vestigial sweep. These 30 tools had no reference from an
image, a build, a release, the nightly or another live tool. They were written
for designs the project did not take, or that the board layers, the COSMIC
desktop and `pengyos-nightly` now cover:

- Desktop ideas from before COSMIC: `pengy-panel`, `pengy-theme`,
  `pengyos-desktop-session`, `pengyos-desktop-curation`,
  `pengyos-flatpak-mirror`, `pengyos-desktop-drivers`.
- Server tools from the early spec phase, replaced by `pengyos-server-toolset`,
  the overlays and `pengyos-firewall`: `pengyos-server-backup`,
  `-server-containers`, `-server-monitoring`, `-server-firewall`, `pengyos-net`,
  `pengyos-storage`.
- Generic infrastructure the board layers replaced: `pengyos-systemd-units`,
  `-hardening`, `-apparmor` (the kernel has no AppArmor), `-initramfs`,
  `-kernel-fragments`, `-hwprofile`, `-hwprofile-kernel`, `-fleet-inventory`,
  `-fleet-rollout`, `-license-audit`.
- Provenance tools never wired into build or release: `pengyos-seal`,
  `-verifier`, `-witness-bundle`, `-repro`, `-repro-report`. `pengyos-sbom`
  (used by `pengyos-build sbom`), `pengyos-sign` and `pengyos-attest` stay.
- Installer attempts the `pengyos-install` engine replaced: `pengyos-installer`,
  `pengyos-media`, `pengyos-live`.

SPEC, USE-CASES and the docs stop describing them as current. US-AUG-2's staged
rollout is now stated as not built. `tools/` holds 40
directories.

### Pengy 1.13.1 — the question dialog is usable on COSMIC (2026-10-27)

- `package/pengy` pin 1.13.0 → 1.13.1, a GUI-only release (Desktop).
- Pengy's `ask_user_question` dialog opened as a ~70px strip on COSMIC, header
  and buttons only, so none of the choices could be seen or clicked. cosmic-comp
  opens a new toplevel at its *minimum* size, and the dialog published a maximum
  width with only an advisory `resize()`. 1.13.1 publishes the size it wants as
  its minimum instead. `pengy-cli` and `pengy-web` change only in their version
  string.
- The hash is the `cargo vendor` archive (`pengy-1.13.1-cargo6.tar.gz`) that
  `make pengy-source` produced. LICENSE is unchanged between the tags.

### Changed — sudo is sudo-rs, the Rust sudo (2026-10-27)

Server and Desktop (and their NVIDIA variants) shipped Buildroot's C sudo
1.9.17p2. They now ship **sudo-rs 0.2.15**, the memory-safe reimplementation
by the Trifecta Tech Foundation that Ubuntu has used as its default sudo since
25.10. It is the same reasoning as uutils-coreutils: the setuid-root binary that
parses every user's arguments and environment is the one most worth having in a
memory-safe language. Buildroot 2026.08 has no recipe, so it is ours:
`package/sudo-rs`. It pins 0.2.15 rather than Ubuntu 26.04's 0.2.13 because
0.2.15 fixes a sudoedit symlink race (GHSA-f42v-x7gq-phc8).

Nothing a user types changes. `sudo`, `sudoedit` and `visudo` are where they
were, `/etc/sudoers` grants the same rules (root, `%sudo`, and
`/etc/sudoers.d`, where `%wheel` lives), and `/etc/pam.d/sudo` is the same PAM
stack. The image loses `sudoreplay`, `sudo_logsrvd` and `sudo_sendlog`, which
nothing used. The recipe's CPE (`trifectatech:sudo`) is the one NVD files
sudo-rs CVEs under, so the nightly's pkg-stats CVE scan covers it, and
release-monitoring.org reports its new versions like any other authored recipe.
`scripts/tests/test_sudo_rs.py` keeps the setuid bit, the `sudo` group, the
sudoers rules and the CPE from going missing.

### Removed — tools nothing used any more; prototypes moved to `prototypes/` (2026-10-27)

Sixteen directories under `tools/` were not wired into any image, build,
release or the nightly loop. They only referenced each other, but the gate's
full mode still ran every one of their suites:

- `pengy-breakout`, `pengy-icefield`: game drafts with no README, not in
  `pengy-games`' table.
- `pengyos-secureboot-enroll`, `pengyos-secureboot-keys`,
  `pengyos-measured-boot`, `pengyos-btrfs-layout`, `pengyos-mutations`: the rest
  of the parked UKI/Secure Boot design, whose other four tools were retired on
  2026-10-03.
- `pengyos-update-triage`, `pengyos-upstream-watch`, `pengyos-tiers`,
  `pengyos-propose-client`, `pengyos-cli`, `pengyos-pins`: the proposal pipeline
  `pengyos-nightly` replaced.
- `pengy-agent-package`: an out-of-date copy of `package/pengy`.
- `pengyos-recipe-server-clis`: a recipe generator for CLIs no layer enables.
- `pengyos-recipe-dbus-broker`: never enabled, and Buildroot 2026.08 now has a
  stock `dbus-broker`.

They are in git history. The three measured-but-unshipped prototypes,
`pengyos-jev`, `pengyos-stt-whistle` and `pengyos-upscale`, moved to
`prototypes/`, outside the gate. `tools/README.md` now also lists
`pengyos-firewall` and `pengyos-postmortem`, which it had left out.

### Changed — every edition is default-deny, and a port is opened with `pengyos-firewall` (2026-10-27)

Core shipped `nft` but no ruleset: `/etc/nftables.conf`, its unit and the
enable symlink were in the Server overlay. A Core box, whose own use cases are
a router and an unattended remote-site machine, accepted connections on every
port. Whatever someone added to one was on the network the moment it started.
The ruleset now lives in the Core layer, so Core, Server and Desktop all start
from the same default-deny input chain: ssh, mDNS, and replies to this
machine's own connections. **The Desktop is unchanged**: its image rule still
opens every port above 1024 (LAN games, Steam Remote Play, LocalSend). Core and
Server stay closed, per US-SRV-5's "only intended ports are exposed". On a
cloud VM or other public network, an open range would be open to the internet,
and `pengyos-webui --host` relies on the firewall as its second lock. A Core
used as a router needs its own `forward` rules, as it always did; the shipped
chain drops forwarded traffic it does not recognise.

Opening a port on a Server meant editing `/etc/nftables.conf`. On an installed
machine that file is in the `/etc` overlay, so an edited copy hides every later
image's ruleset for good. It came up while planning Strata (:8086) on a
Server NVIDIA box. The ruleset now also includes
`/etc/pengyos/nftables.d/*.nft`, and the new `pengyos-firewall` (Core overlay,
every edition) writes one rule file per opened port:
`sudo pengyos-firewall allow 8086 --from 10.0.23.0/24`, `remove` with the same
arguments, and `status [--json]`. It checks the whole ruleset with `nft -c`
before reloading, and removes a rule nft rejects, so a typo cannot leave the
firewall unloadable at the next boot. `pengyos-webui on --host` now points to it
instead of to `nftables.conf`. The Core smoke matrix checks that the firewall
loaded.

### Fixed — a GUI-launched app could not find what a terminal could (2026-10-26)

`greetd`'s session worker hands the session a minimal environment, so
`start-cosmic` received `PATH=/usr/bin` and everything below it inherited that:
the compositor, the panel, every app started from the panel, and anything an app
forks. A session started by a system service never sources `profile.d`, and the
comfort profile deliberately returns early for non-interactive shells, so the
per-user bin dirs it adds (`~/.local/bin`: `uv`, `cargo`, `pip --user`) existed
for a terminal and nowhere else — the exact inverse of the `XDG_DATA_DIRS`
finding, where the missing entry was system-scope.

It surfaced as an agent harness launched from the panel running with
`PATH=/usr/bin`, where `uv` was "command not found": every `uv run` in its child
shells failed while the same command worked in a terminal on that machine. That
is the failure mode worth naming — a tool that works where a person looks and not
where the machine starts things, with nothing in its output pointing at the env.
`start-cosmic` now prepends the comfort profile's dirs in that profile's own
`add_path` order, dedupes them so the private-bus re-exec cannot duplicate an
entry, and defaults to `/usr/bin` so an unset `PATH` cannot leave an empty
component behind (an empty component means the current directory). A test asserts
the two lists are equal, so a terminal and a GUI app cannot drift to resolving
different binaries.

Nothing on an already-flashed box picks this up except an image: `/usr` is a
read-only A/B slot, and `greetd` *replaces* `PATH` for the session command rather
than passing its own (its service has no `Environment=`, so systemd's wider
default is what it started with) — neither an `/etc/profile.d` file nor a
`greetd.service` drop-in reaches it. The in-place route is a bind mount over
`start-cosmic`, as with the session-command tests on behoweather.

### Fixed — a fresh build host lacked three Python modules the tooling imports (2026-10-26)
- Moving the build host to a distrobox on behopc found that `provision-build-host.sh`
  never installed `python3-cryptography` (pengyos-release signs the download
  manifests with it), `python3-flask` (the nightly's decision page) or `python3-yaml`
  (the Server backup, containers and firewall tools). behoserver had them installed
  by hand. The unscoped full gate passes in the new box (176/176).
- `pengyos-build` 0.1.0 takes its default `-j` from `PENGYOS_BUILD_JOBS` when set, so
  a host can cap the builds `release.sh` and the nightly act lane start (they pass no
  `--jobs`). behopc's box sets 16.

### Fixed — a version bump that only reached one of the two copies (2026-10-25)

`main` went red on 2026-10-20 and stayed red: the nightly routine's routine bump
of uutils/coreutils to 0.12.0 edited `buildroot-external/package/uutils-coreutils/`
and nothing else. That recipe has two copies on purpose — the tool in
`tools/pengyos-recipe-uutils` authors it, the external tree builds it — and a test
asserts they are byte-identical, because a fix that lands in one and not the other
is not in the image. The bump crossed that line, so the tool's suite failed and
`test_github_ready` fell with it.

The authored copy is now carried to 0.12.0 (`.mk`, `.hash`, the re-pinned
`coreutils-0.12.0-unix-utilities.txt` fixture, all byte-identical with the tree),
and its opt-in network test — which compared Buildroot's post-processed digest
with the raw GitHub archive and so could never pass — now checks the raw-archive
digest the `.hash` comment records.

**The nightly's act lane is the thing to fix next.** It applies a package bump to
the build tree without knowing that a tool owns that recipe, and it does not run
the gate before landing, so the break reached `main` and the image built from it.
Both are recorded, neither is fixed here.


### Added — `pengyos-postmortem`: what ended that session? (2026-10-25)

On behopc a whole COSMIC session vanished in one instant — every app gone, the
greetd login screen back, no reboot. The cause was four lines in a 6705-line
journal: fifteen processes announcing SIGTERM inside 0.6 s, eighteen more scopes
stopped silently, and `systemd --user` deactivated **without** the `Stopping User
Manager` line that a logout produces. That last detail is the whole answer — a
manager nobody asked to stop was *signalled* — and it took twenty minutes of grep
to find, while every generic lead (memory, GPU, kernel) was a dead end.

`pengyos-postmortem` is that reconstruction in one command. It reads the boot's
journal (`journalctl -o json`, no privileges, no writes) and returns one of five
verdicts — **broadcast signal**, **logout**, **out of memory**, **single
process**, **unknown** — with the victims named and the alternatives reported as
FOUND or "no evidence". It ships on Server and Desktop (installed by
`board/server/post-build.sh` like the other stdlib Python tools), so the answer
lives on the machine that just lost its session. `--json` for scripts.

Its rules are narrow on purpose, and each narrowness is a real line from that
boot: `earlyoom` announces its thresholds with the word SIGTERM and nobody died;
the kernel registers hibernation memory at every boot, which is not a suspend;
`Received SIGRTMIN+20 from PID 494` is a notification, not a death; and a
`kill(-1)` victim's command line is quoted with its whole environment, so the
name has to come from the end of it.

### Added — `strace` and `unshare`: a machine that can answer a syscall question (2026-10-25)

The same session needed one fact — does `os.killpg(1, SIGTERM)` really signal
every process the caller owns? — and the image could neither trace a syscall
(`strace` absent) nor run the experiment safely in a private PID namespace
(`unshare` absent). The answer came from web man pages and had to be reported as
"I could not demonstrate it live", which is exactly the gap the diagnosis was
trying to close.

Both are diagnostic primitives with no daemon, in the Core layer so every edition
has them: `strace` when a process dies or misbehaves, `unshare` when the safe way
to ask is a namespace whose pid 1 is a throwaway shell.

### Added — `pengyos-webui`: the Pengy web UI, on and off per user

`pengy-web` has been in the Server and Desktop images for a while, and the only
way to run it as yourself at boot was to hand-write a unit. `sudo
pengyos-webui on [USER]` now does it: the systemd system template
`pengy-web@.service` runs `/usr/bin/pengy-web` as that user, in their home, from
boot, answering on `http://127.0.0.1:5000`; `off` stops it and takes it out of
the boot; `status [--json]` says what is running, on what URL and on what
address. `pengyos-webui status` works unprivileged.

It runs as the human because the UI *is* the agent as that person: `User=%i`,
`WorkingDirectory=%h`, and deliberately **no** `DynamicUser` and **no**
`ProtectHome` — those hide `~/.config/pengy`, `~/skills` and `~/.secrets`, which
is all of the agent's state. It is a system unit, not a user unit, so it comes
up on a headless Server where nobody has logged in and no session exists, with
no `loginctl enable-linger` to explain.

The UI has **no login** and exposes `run_bash` and `run_python`: whoever can
reach the port runs tools as that user. So the bind stays `127.0.0.1` — the only
default — and `--host` is a deliberate, documented, unauthenticated network
bind that has to be typed on purpose and that `status` prints every time. State
is `/etc/pengyos/webui.conf` plus a per-user drop-in and the enable symlink:
all Tier-1, all under the `/etc` overlay, nothing written under the read-only
`/usr`. Server and Desktop get one copy from the Server layer; Core ships
neither the tool nor the unit.

`tools/pengyos-webui` is the tool's own project (spec, README, `verify.toml`)
and its suite drives the real script against a `--root` sandbox with a fake
`systemctl` — no root, no systemd, no build. It asserts the unit byte for byte,
the state file, idempotency, the port-collision rule, the validation of user
names / ports / bind addresses, the root guard, and unprivileged `status`.

### Removed — the PengyR `pengy-web.service` in `pengy-agent-package`

It ran `--config /etc/pengy/settings.json` (this binary takes `--config-dir`),
set `DynamicUser=yes` and `ProtectHome=yes` (hiding the agent's whole state),
and wanted `multi-user.target` as root. The live recipe
(`buildroot-external/package/pengy/pengy.mk`) never installed it, so no image
shipped it and nothing ran it. Serving the UI is per-user and opt-in, so the
unit lives with the tool that enables it. `pengy-agent-package` 0.2.0: the
vendored recipe installs the two binaries and the default config and nothing
else, and its suite asserts that.

### Fixed — the Desktop launcher check could not see a program from an overlay

`scripts/tests/test_cosmic_app_wiring.py` asserts every
`usr/share/applications/*.desktop` runs a program the image installs, and it
read only `board/desktop/post-build.sh`. A program that lands through
`BR2_ROOTFS_OVERLAY` — `open`, `pengyos-autologin` — is installed too (the
overlay is copied with `rsync -a`), so a launcher over one was reported as
broken. The check now counts the core, server and desktop overlays' `usr/bin`
alongside the post-build copies, with a test naming `open` so the blind spot
does not come back.

### Added — the Server catches up on what an unattended box needs

Set against its user stories, the 26.10.40 Server lacked things the Desktop had
picked up: no Intel CPU or drive temperatures and no hardware watchdog (US-SRV-3);
no way to read SMART or NVMe health; the WireGuard module but no `wg` to make a
key (US-SRV-5); no Hyper-V/Azure drivers, so a Generation 2 VM could not see its
own disk; no xe driver for Battlemage and Lunar Lake transcoding (US-SRV-9); and
none of the libraries manylinux wheels assume, so `uv add opencv-python` failed
at import on `libGL.so.1` (US-SRV-10). The kernel options (coretemp, drivetemp,
nvme-hwmon, RAPL, iTCO and sp5100 watchdogs, Hyper-V with `hv_utils`, VMGENID,
xe) and the packages (smartmontools, nvme-cli, wireguard-tools, ethtool, xe
firmware) moved from the Desktop layer down to the Server's, so the Desktop is
unchanged. libGL/libEGL come from libglvnd's dispatch libraries alone, with no GL
driver (`BR2_PENGYOS_MANYLINUX_LIBS`). `board/server/features-required.txt` now
fails the build if any of it goes missing.

### Removed — cron: scheduling is systemd timers, and says so

Every edition carried BusyBox's `crontab` and `crond`, but nothing started
`crond` and there was no spool, so `crontab -e` accepted jobs that never ran.
Agents reach for cron first, and reported such jobs as scheduled. Both applets
are compiled out; `crontab` and `at` are now stubs that print the systemd-timer
equivalent (a unit pair, `systemd-run`, a cron-to-`OnCalendar` table) and exit
127, and Pengy's skill says the same. The core post-build now also removes
links to applets BusyBox no longer builds, which an incremental build kept and
which hid the stub.

### Added — the libraries prebuilt apps expect from the host (Desktop)

Prebuilt apps (AppImages, Playwright's Chromium) died at load on libraries the
image did not ship, even though Xwayland had already pulled in most of the X
client stack. Measured on 26.10.42: Chromium lacked NSS/NSPR and libXcomposite;
Qt 6.5+ apps that do not bundle `libxcb-cursor` fail with a platform-plugin
error, because Qt dlopens it. The Desktop now ships NSS/NSPR, libsecret (the
keyring client, backed by oo7), the rest of the X client libraries (Xcomposite,
Xcursor, Xinerama, Xft, Xpm, XScrnSaver) and the xcb-util family. Codecs, ICU,
SDL and GTK2 stay out: apps bundle those. `features-required.txt` now fails the
build if any of them goes missing. This does not make Chromium a supported
browser engine.

### Changed — `pengyos-appimage` is a small helper for AppImages that run in place (0.2.0)

The tool could not read a single real AppImage: it parsed a metadata trailer
the format does not have. It is rebuilt around how AppImages are used on
PengyOS (run in place): `inspect` says what one is, `integrate` adds it to the
app launcher where it sits (`--remove` undoes it), and `check` names the
libraries it needs that the system lacks. It reads the payload in pure Python
and starts no process; `extract` and the bubblewrap `run` are gone. The tool is
not in any image yet.

### Fixed — a build box on an installed PengyOS runs the full gate and the desktop check

A trial move of the build host into a distrobox on an installed PengyOS Desktop
NVIDIA machine (behotv) turned up two gaps. `provision-build-host.sh` now installs
`qemu-system-gui`: without its SDL display, QEMU exits at once and
`pengyos-qemu-verify desktop` fails. behoserver only had it because someone
installed it by hand. `scripts/tests/test_pipewire_live_root.py` now hands
`systemd-analyze` the real kernel command line (`SYSTEMD_PROC_CMDLINE`). In a
container, systemd reads PID 1's command line instead, so on an installed system
the test took the box for a live boot and failed.

### Changed — automatic login no longer asks for a password on wake

- With automatic login on (the installer's "Log in automatically", or
  `sudo pengyos-autologin on USER`), the desktop skipped the password at boot
  but locked on every sleep and every idle screen-off, so a home machine still
  asked for a password each time it woke. COSMIC has no option for either:
  cosmic-greeter's locker locks on every logind `PrepareForSleep`, and cosmic-idle
  runs the lock action after every screen-off.
- Now the two follow automatic login, as one choice: when
  `/etc/pengyos/autologin.conf` names the session's user, neither the sleep nor
  the idle path locks (the screen still turns off; Super+Escape still locks).
  Turn automatic login off (say, before travelling with a laptop) and the next
  sleep locks again, without a reboot. Another account that logs in through the
  greeter is still locked. Carried as `board/desktop/cosmic-patches/cosmic-greeter/0001-…`
  and `cosmic-idle/0001-…`.

### Fixed — two Bluetooth pads of the same model showed as one in Gamepads

- With two Xbox pads connected over Bluetooth, **Gamepads** listed one and tested
  only that one. It merged evdev nodes by name + `phys`, and BlueZ sets `phys` to
  the host adapter's address, so every pad of one model on one adapter looked
  like the same device. `uniq` (each pad's own address) is now part of the key,
  and the second pad is listed as "… (2)". pengyos-gamepads 0.1.3.

### Fixed — a Bluetooth gamepad paired, connected, and then did nothing (found on behotv, 26.10.40)

- Two Xbox pads, bonded, connected, `ServicesResolved=true`, a battery percentage in
  the applet — blinking LEDs, no input device, nothing in **Gamepads**. `bluetoothd`
  was built `--disable-hid --disable-hog`: Buildroot makes every BlueZ profile an
  opt-in sub-option, so the daemon had no input profile at all. A BLE HID device
  pairs, bonds, resolves GATT `1812` and stops there; no `uhid` device is ever
  created, so no `hid-generic`/`hid-microsoft` binding, no `/dev/input/event*`, and
  the pad (which only stops blinking once the host has it as a HID device) blinks
  forever. The reported level came from the pad's GATT `2A19` stub, not from the
  report the pad itself uses. The kernel half was already right and already tested:
  `CONFIG_BT_HIDP`, `CONFIG_UHID`, `CONFIG_HID_MICROSOFT` with the Xbox 1708/1914/
  1797 BLUETOOTH ids, `CONFIG_HID_BATTERY_STRENGTH`.
- Desktop now sets `BR2_PACKAGE_BLUEZ5_UTILS_PLUGINS_HID` (which selects `HOG`) and
  `PLUGINS_SIXAXIS`. That covers BLE pads and BLE keyboards/mice — a BT mouse was
  equally dead, with no wired fallback to blame — classic-BT HIDP devices, and the
  DualShock 3, which has no descriptor the kernel can use and needs BlueZ's own
  plugin.
- **And the tools to see it next time.** The image shipped no `bluetoothctl`, no
  `btmon`, no `hcitool`/`sdptool`: the diagnosis took `busctl` plus `strings` on the
  daemon binary. Now `CLIENT` (bluetoothctl), `MONITOR` (btmon), `TOOLS` (`l2ping`,
  `btattach` for UART/SPI adapters, `hex2hcd`, `rctest`) and `DEPRECATED`
  (`hcitool`, `sdptool`, `hcidump`, `hciconfig`, `rfcomm`) are on. `bluetoothctl`
  works as the desktop user — the image's `bluetooth.conf` is the stock
  `allow send_destination="org.bluez"` policy and 5.86's `agent.c` has no
  polkit/uid gate, so no sudo for pair/trust/info.
- Not the fix, but worth knowing: both pads were `Trusted=false`, and
  `cosmic-applet-bluetooth` only reconnects devices that are paired **and** trusted,
  so nothing on the desktop side nudges them after they sleep.

### Added — the build now checks the capabilities the image claims (2026-10-24)

- `kernel-required.txt` + `check-kernel-fragments.py` exist because Kconfig silently
  drops options (2026-10-17: PCIe hotplug had never been on). The userspace half had
  no equivalent, and the Bluetooth bug above is the same shape: a sub-option that
  defaults off, a daemon that answers every handshake, and nothing anywhere saying
  "this cannot work". New `scripts/check-daemon-features.py` +
  `board/desktop/features-required.txt`, run from the desktop post-build, which
  **fails the build** when a claim stops holding: `bluetoothd` carries the HID/HoG
  and sixaxis code, the BT tools exist, `/dev/uinput` and the joystick udev rule are
  in place, cupsd and ipp-usb are there, the RGB rule is there.
- Ten tests (`scripts/tests/test_daemon_features.py`), including one that keeps the
  shipped features file parseable, so the guard cannot rot into prose.

### Added — OpenRGB works the moment it is installed (2026-10-24)

- The kernel was already ready (`CONFIG_I2C_CHARDEV` loaded at boot by ddcutil's
  `modules-load.d`, `CONFIG_I2C_I801` built in, `HIDRAW`/`USB_HIDDEV`), but
  `/dev/i2c-N` is `root:root 0600`, so an OpenRGB installed post-install as a
  Flatpak or AppImage listed no motherboard, no RAM and no GPU and blamed a missing
  driver. New `70-pengyos-rgb.rules` grants the seat `uaccess` on the i2c-dev nodes
  and on the Super I/O `port` device, which is what OpenRGB's own rules do.
- Deliberately **not** a blanket `hidraw` grant: a keyboard's hidraw node is
  keystroke-readable, so USB peripherals stay a per-device grant that belongs with
  the tool rather than an OS-wide rule.

### Security — Desktop images stop carrying the build host's Ubuntu libraries (2026-10-23)

- Desktop images shipped 25 libraries copied unchanged from the build host's Ubuntu
  packages, at whatever patch level the host had that day. The nightly's observe, the
  CVE match and the SBOM could see none of them. Now there are none: every library the
  host-built COSMIC binaries link comes from a Buildroot package.
- **cosmic-store** had a private `/usr/lib/compat` with Ubuntu's OpenSSL 3.5.5 and curl
  8.18.0 behind a wrapper, "for ENGINE". That no longer held: nothing in the Store's
  library closure imports an `ENGINE_` symbol, and it links only the image's own
  libflatpak, built against the image's curl 8.22.0 and OpenSSL 3.6.4. The Store now runs
  on those; a Flathub install through it was verified in QEMU.
- **The `ldd` copy loop** (cosmic-store, cosmic-player, cosmic-app-library) is gone. `ldd`
  resolved against the host's libraries, so it copied the host's flatpak/ostree/gstreamer
  dependencies (krb5, OpenLDAP, SASL, libssh2, brotli, rtmpdump, libselinux, liborc and
  more) that nothing in the image loads.
- **libdisplay-info**, which cosmic-comp uses to parse every monitor's EDID, is built by
  the new `package/libdisplay-info-pengyos`: upstream 0.3.0, signature-checked. Stock
  0.4.0 is soversion 4 and cosmic-comp's crate rejects it. Ledger:
  `divergence.toml` → `libdisplay-info-0.3.0-fork`; pengyos-nightly gains the
  `libdisplay-info-fork` observe source. `libmtdev` and `libwacom` were copied for
  cosmic-comp but nothing links them.
- **CVE-2026-112271 fixed** (our own patch; upstream has none yet). A crafted EDID from
  a monitor, KVM or capture device made libdisplay-info's DisplayID parser read past the
  EDID buffer inside cosmic-comp; the fix also drops a false "Padding" failure. Checked
  with AddressSanitizer and upstream's tests (64/64). CVE-2026-112272 is in parsing that
  0.3.0 does not have. NVD lists no CPE for libdisplay-info, so nothing had matched
  either.
- `post-build.sh` removes the old copies from rebuilt trees, skipping any a package
  installs. `provision-build-host.sh --desktop` no longer installs runtime packages
  for copying.

### Pengy 1.13.0 — the agent stops carrying its own trust store (2026-10-23)

- `package/pengy` pin 1.12.4 → 1.13.0, which covers 1.12.5 on the way.
- **1.12.5 is the security half, and it is the one the ca-certificates fix below
  cannot reach.** PengyR built reqwest with `rustls-tls`, which compiles a *frozen
  copy* of the Mozilla root list (webpki-roots) into `pengy-cli`, `pengy-web` and
  `libpengy_core.a`. That copy kept trusting "emSign ECC Root CA - G3" after the
  eMudhra compromise had it removed from every distro bundle — so blacklisting it in
  `/etc/ssl/certs` did nothing for the agent, which never looked there. The three
  crates now use `rustls-tls-native-roots`: Pengy verifies against the system store
  like every other program in the image, and a root removed by a future
  ca-certificates update leaves Pengy too. primp (web search) cannot be limited to
  native roots, so `Cargo.lock` moves webpki-roots 1.0.8 → 1.0.10, the first release
  without that root.
- **1.13.0 is the feature half:** opt-in proactive context compaction and bounded
  reply recovery. Defaults stay off, so a machine that sets no `context_window`
  behaves exactly as it did.
- Nothing in the recipe had to change: `Cargo.lock` is 405 packages before and after
  (only webpki-roots moved), the workspace members and the two shipped binaries are
  the same, and the `LICENSE` file is byte-identical between the tags — so its hash
  line stays.
- Checked on the artifact, not the release notes: `make pengy-install-target` on the
  Desktop tree builds all three front ends (`pengy-cli --version` → `Pengy v1.13.0`), and
  `strings pengy-cli | grep -i emsign` now lists only `Root CA - C1`, `- G1` and
  `ECC Root CA - C3` — the compromised **G3** root is gone from the shipped binary,
  while `rustls-native-certs` is vendored and `/etc/ssl/certs` appears in it.
- The hash is `pengy-1.13.0-cargo6.tar.gz`, the archive Buildroot generates with
  `cargo vendor` — not the GitHub tarball. Digest read from the archive
  `make pengy-source` produced, then proved by re-running the download step from a
  clean stamp (`OK (sha256 390b9bf9…)`); negative control: one corrupted hex char
  makes that step fail.

### Security — distrust "emSign ECC Root CA - G3" (eMudhra compromise, 2026-10-22)

- Compromised eMudhra/emSign intermediates chain to "emSign ECC Root CA - G3", which
  every edition's system bundle (`/etc/ssl/certs/ca-certificates.crt`, ca-certificates
  20260223) trusted. All five editions now carry Debian's fix from 20260816+nmu1
  (#1151413) as a patch on 20260223: it blacklists that root and "Comodo AAA Services
  root". The built bundle loses exactly one root (144 → 143); the Comodo root was
  already not exported. The emSign G1, C1 and C3 roots stay, as in Debian and certifi.
- pip (Server and Desktop): its default path already verifies through the system store
  (truststore, since 24.2), so the bundle fix covers it. Its vendored certifi
  (2026.02.25 in pip 26.1, still carrying the root), read with
  `--use-deprecated=legacy-certs` or by anything importing `pip._vendor.certifi`, is now
  a symlink to `/etc/ssl/certs/ca-certificates.crt`, as in Debian's pip: one trust store,
  and a root removed from ca-certificates leaves pip too. Chosen over forking pip to
  26.2.2, whose certifi 2026.10.19 is just a newer frozen copy.
- A rebuilt tree would have shipped the root anyway: the bundle is concatenated from
  every `.crt` left in `target/`, and Buildroot never deletes from `target/`, so the
  removed root's file survived `ca-certificates-dirclean`. `external.mk` now clears
  `/usr/share/ca-certificates/mozilla` before ca-certificates installs, which also
  covers every future version bump that drops a root.
- Ledger: `divergence.toml` → `ca-certificates-20260223-emudhra-blacklist`.

### Fixed — Wi-Fi crawled on Realtek rtw88 cards (found on behocraptop, 2026-10-13)

- With power save on, rtw88 puts the card into its low-power state and the firmware
  stops acknowledging the driver: behocraptop's RTL8821CE logged 5759 `failed to send
  h2c command` and 1104 `firmware failed to leave lps state` in 41 minutes, and Wi-Fi
  crawled. NetworkManager's default (`ignore`) leaves the driver's power save on.
- The fix applied by hand was per connection profile, so the next network joined
  (a hotspot, a hotel) would have brought it back; a global `[wifi] powersave=` file
  added beside it is not a key NetworkManager has (`unknown key` at every boot).
- The Desktop now ships `/usr/lib/NetworkManager/conf.d/70-pengyos-rtw88-powersave.conf`:
  `wifi.powersave=2` (off) for devices bound to any of the 17 rtw88 PCIe/SDIO/USB
  drivers in Linux 7.2, listed by name because `driver:` matches do not glob. Other
  cards keep their driver's default, so their battery life does not change. A
  profile's own `802-11-wireless.powersave` still wins.
- On behocraptop, `/etc/NetworkManager/conf.d/70-wifi-powersave.conf` can be deleted
  once this is installed.

### Kernel 7.2.12 (26.10.38)

- Linux 7.2.11 → 7.2.12, the stable point release of 2026-10-21, per SPEC §1.6 (take
  point releases continuously). All five editions; nvidia-open rebuilds against it.

### Security: six more media-file holes closed by carried upstream fixes (26.10.38)

- **ffmpeg 9.0.2** (`package/ffmpeg-pengyos/0001`, `0002`): a crafted MP4 with a long
  chain of `pssh` boxes exhausted the stack when freed (CVE-2026-107678), and an RTSP
  server answering every request with a redirect pinned a CPU forever (CVE-2026-107696,
  now at most 8 redirects). ffmpeg 9.0.3 is not out; both are upstream master commits.
- **gst-plugins-good 1.24.13** (`patches/gst1-plugins-good/1.24.13/0007`-`0012`): an
  MP4 declaring 0 audio channels crashed `qtdemux` with a division by zero
  (CVE-2026-46469, CVE-2026-46470), and a WAV `adtl` chunk with an odd size read out of
  bounds (CVE-2026-1940). The nightly had recorded the qtdemux fix as not applying:
  most of upstream's change is for channel-layout code 1.24 does not have, which also
  means the advisory's third CVE (CVE-2026-46472) does not affect us.
- **gst-plugins-base 1.24.13** (`patches/gst1-plugins-base/1.24.13/0001`, new): an Ogg
  Opus stream declaring more than 64 channels overflowed `opusdec`'s buffers
  (CVE-2026-18297, ZDI-26-465).
- Found while checking what else was open: six GStreamer P1s the scanner reports
  (CVE-2025-3887, -47183, -47219, -47806, -47807, -47808) are already fixed in 1.24.13
  itself (upstream's advisory patches reverse-apply to our source); NVD's ranges skip
  the 1.24 branch. CVE-2026-18298 and -18299 are in plugins we do not build
  (`gdkpixbufdec`, `rtp`).

### Security: a container image could read the host's environment (podman, CVE-2026-57231)

- Podman v5.7.0 read an image's `Env` entries with the same parser as `podman run
  --env VAR*`, so an image carrying a bare key (`HOST`) or `*` got the matching host
  variables, or all of them, copied in from the session that started it. Server and
  Desktop ship rootless podman (and distrobox on top of it), so a shell's tokens and
  keys were one `podman run` of an untrusted image away.
- Fixed by carrying upstream's fix (6c431b73dbf8, as backported to v5.8.4) on v5.7.0
  as `patches/podman/v5.7.0/0002`. An image with a malformed env entry now fails to
  start with `invalid image env variable`, for `podman run` and `podman kube play`.
  The ledger entry is renamed `podman-v5.7.0-cve-2026` and now expires when Buildroot
  pins podman v5.8.4, which carries both of the set's fixes.

### Security: two malformed-audio-file holes in libsndfile (CVE-2026-37555, CVE-2025-52194)

- libsndfile 1.2.2 is the newest release, so there was no version to bump to and the
  set sat open. A WAV or W64 file with IMA ADPCM and a large enough block count
  overflowed the frame count (heap overflow or crash), and an IRCAM file with an
  out-of-range sample rate hit undefined behaviour. Both are reachable by opening
  or previewing an audio file on the Desktop: libsndfile sits under `pw-cat`,
  `libpulse` (so `pactl`) and ffmpeg's PulseAudio input.
- Fixed by carrying the two upstream master commits (3d63704f6654, 7ff854d1e0bd)
  as `patches/libsndfile/1.2.2/`. The nightly's earlier attempt failed because it
  tried NVD's named fix, which Buildroot already carries; the CVE needed the later
  commit that finishes it.
- libsndfile is now built with `--disable-mpeg` explicitly. It already had no MPEG
  support, so CVE-2024-50613 (MP3 encoder) is not in the image, but configure would
  have switched it on silently the day LAME was enabled.
- Dropping libsndfile was considered and is not possible: PulseAudio's client
  library needs it, and `pactl` is how cosmic-settings-daemon sets Mono Audio and
  default devices.

### Fixed: the battery reading froze after suspend — UPower 1.91.5 as a fork (found on beholaptop, 26.10.35)

- After resume, the panel and Settings → Power kept the battery reading from the
  moment of wake-up: 75% and "7.1 hours left" for 83 minutes while the kernel read
  48% and 1.7 h. UPower 0.99.19 (Buildroot 2026.08's pin, a recipe Buildroot has not
  touched since 2022) pauses polling for sleep; a poll that fires while paused never
  re-arms, and resume only clears the flag. About one suspend in five, measured. A
  restart of `upower.service` or an AC plug/unplug brought it back. UPower 1.91.5
  re-arms the poll on resume.
- **`upower-pengyos` 1.91.5** replaces stock upower in the Desktop editions. It also
  carries the capacity_level fix, so the `patches/upower/0.99.19` set is deleted.
  **`thermald-pengyos`** is stock thermald 2.5.6 rebuilt against it: stock thermald
  selects stock upower, which would otherwise be built beside the fork.
  power-profiles-daemon now depends on the fork. Ledger entry `upower-1.91.5-fork`
  (fork 4 of 10); pengyos-nightly watches upstream tags (`upower-fork`).

### Fixed — Server metrics ran once per boot, not hourly; backups once per boot, not nightly (found on beholaptop, 26.10.35)

`pengyos-monitor.service` and `pengyos-backup.service` are `Type=oneshot` units
started by timers, and both set `RemainAfterExit=yes`. After the first run the
unit stays "active (exited)" until shutdown, and a timer does not start a unit
that is already active: `systemctl list-timers` showed `pengyos-monitor.timer`
with no next run, and `/var/log/pengyos-monitor.log` had one line per boot
(two in 21 hours). The backup timer (off by default) had the same flaw, so a
machine that turned it on got one backup per boot and nothing after. Both
units drop the option; the `pengyos-server-backup` tool's generated unit did
the same and is fixed too. Every Server-based edition (Server, Desktop and
their NVIDIA variants) has this since the overlay was first written.

### Fixed — no icons in GTK3 dialogs; boxes in the terminal (found on beholaptop, 26.10.32)

**Icons.** gdk-pixbuf had no SVG loader: Buildroot builds librsvg without it
(`--disable-pixbuf-loader`), and the image did not build librsvg at all. The Cosmic
icon theme is SVG only (704 icons, no PNGs), so a GTK3 window running on the host
could load none of them ("Couldn't recognize the image file format"). These are
xdg-desktop-portal-gtk's dialogs: the app chooser a Flatpak app gets when it opens a
file, and Print. The Desktops now build librsvg with its pixbuf loader (an override
in `external.mk`), and the target's `loaders.cache` is regenerated after it so it
lists SVG. Flatpak and COSMIC apps render SVG themselves and were not affected.

**Terminal boxes.** The starship prompt's default icons (U+E0A0 git branch, U+E718
Node.js) are Nerd Fonts glyphs in the Private Use Area, and no shipped font had them.
Claude Code's mode line uses U+23F5, a standard Unicode symbol that DejaVu, Fira and
Noto Color Emoji also lack. Two new font recipes: `font-symbols-nerd` (the icon-only
Symbols Nerd Font, MIT) and `font-noto-symbols2` (Noto Sans Symbols 2, OFL, as in
Ubuntu's fonts-noto-core). fontconfig's per-glyph fallback finds them under any
terminal font, so the default `monospace` font is unchanged (upstream's
`10-nerd-font-symbols.conf`, which makes the icon font the preferred `monospace`, is
not installed). Over SSH the client draws the glyphs, so Server is unchanged.

### Fixed (26.10.34) — Firefox and Chrome had a close button only, again (found on beholaptop, 26.10.32)

The portal fix from 26.10.18 still works: xdg-desktop-portal-gtk serves
`org.gnome.desktop.wm.preferences button-layout`. But on a fresh install it served
the schema default, `appmenu:close`. `cosmic-settings-daemon` writes its four GNOME
keys at login as four concurrent `gsettings set` processes. The image has no dconf,
so GSettings uses its keyfile backend, where each writer rewrites the whole file,
and the writes race: beholaptop's fresh Desktop NVIDIA install kept the two font
keys and lost `button-layout` and `icon-theme` (reproduced on the build host: 6 of
50 runs lose `button-layout`). Machines whose keyfile once got the key, like
behoweather, were not affected.

The Desktop's gschema override (`board/desktop/gsettings/90-pengyos.gschema.override`)
now sets COSMIC's own values as the defaults: `button-layout=':minimize,maximize,close'`
and `icon-theme='Cosmic'`. A lost write no longer changes anything. COSMIC Settings
still writes the key when the user turns a button off. `scripts/tests/test_gsettings_defaults.py`
compiles the override against the real schemas with `--strict` and reads the keys back
(the 26.10.18 fix had no test). Existing installs pick it up on update; to fix a
running session now: `gsettings set org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close'`.

The override fixes only the defaults; the daemon also writes `color-scheme` and
`gtk-theme` concurrently on every dark/light switch. So the Desktop editions now ship
**dconf** (new recipe `package/dconf`, 51.0, LGPL-2.1+), the GSettings backend
GNOME, Pop!_OS and Ubuntu use: `dconf-service` applies writes in order, and none are
lost. `scripts/tests/test_gsettings_dconf.py` runs the daemon's six concurrent writes
against dconf (the same test fails on the keyfile backend). With dconf installed,
GLib stops reading the old keyfile. A new user unit,
`pengyos-gsettings-keyfile-migrate.service`, loads it into dconf on the first login
after the update and renames it `keyfile.migrated-to-dconf`, so settings made by hand
(such as location services turned off) carry over.

### Added — eight pack-in games on the Desktop
- **Frostbite Solitaire** (Klondike), **Icefloe 2048**, **Glacier Blocks** (falling
  blocks), **Flappy Pengy**, **Penguin Pong**, **Thaw Invaders**, **Ice Lander** and
  **Ice Rogue**, in the App Library under Games on Desktop and Desktop NVIDIA. Each
  is a libcosmic app (`tools/pengy-*`); the image carries all eight in one binary,
  `tools/pengy-games` (host-built by `scripts/build-cosmic.sh`, installed by the
  Desktop post-build with a `/usr/bin/pengy-<game>` symlink per game), because eight
  separate binaries would carry eight copies of libcosmic: ~250 MB of the 4000 MB
  Desktop root, against ~37 MB for the shared one (fat LTO folds the duplicated iced
  runtimes). Launchers and icons are in the Desktop overlay, named by app id. The rules are `std`-only libraries
  with a headless replay harness, so `cargo test` and the gate need no display.
- They started as terminal games with Buildroot recipes; on the hardware they drew
  badly in COSMIC Terminal (`stty raw` turns off output processing, so every frame
  staircased), and a windowed game is what a Desktop wants. The terminal front-ends
  and the recipes are gone; Core and Server ship no games.
- Found while integrating them, fixed in the rules: Invaders' laser was hitscan
  (it killed through your own shields), Rogue dug stray corridors (a swapped
  argument), 2048's blocked slides wiped the undo, Klondike could not move part of
  a run, a crashed Lander run could fly on, and every game quit itself two seconds
  after game over and counted one game as two in its record.

### Changed (26.10.33) — no split-lock stall on the Desktops
- On Intel CPUs with split-lock detection the kernel stalls a thread ~10 ms on every
  split-lock trap. Steam's client traps (behoweather's N100 logged `steam`,
  `IPC:CSteamEngin` and `gldriverquery`), and some games under Proton trap often
  enough to stutter. Desktop and Desktop NVIDIA now set `kernel.split_lock_mitigate = 0`
  (`/usr/lib/sysctl.d/60-pengyos-split-lock.conf`): the log warning stays, the stall
  goes. Bazzite, CachyOS and Nobara ship the same value. The Servers keep the kernel
  default, where the stall stops one process from slowing every core. Nobara also
  patches its kernel to rate-limit bus locks to 100/s on CPUs with hardware bus-lock
  detection, after Steam's 32-bit client hung machines with ~1,000/s; not taken here
  (untested on our hardware, and Nobara calls it temporary).

### Fixed (26.10.33) — `su` logged two PAM errors every time
- Buildroot's util-linux `su.pam` lists `pam_lastlog.so`, but our Linux-PAM is built
  without it, so every `su` logged "PAM unable to dlopen(/usr/lib/security/pam_lastlog.so)"
  and "PAM adding faulty module" (seen on behoweather, 26.10.31). The line is `optional`,
  so `su` worked. The core post-build now removes it from `/etc/pam.d/su` and `su-l` in
  every edition; `su` does not need lastlog, and Debian's and Fedora's have none.

### Fixed (26.10.33) — laptop panel backlight: the driver the firmware asks for was not built
- On a hybrid laptop whose firmware reports brightness as EC-controlled over the NVIDIA WMI
  interface, the kernel resolves the backlight type to `nvidia_wmi_ec` — a branch decided before
  both the ACPI-video and the native ones. With `CONFIG_NVIDIA_WMI_EC_BACKLIGHT` unset, nothing
  registered a backlight: `/sys/class/backlight` stayed empty, brightness keys did nothing, and
  `cosmic-settings-daemon` fell back to probing DDC/CI on every `/dev/i2c-*` bus — **3.0 s of
  kernel time per brightness keypress**, inside its single D-Bus loop, so the volume keys stalled
  behind it too. Seen on beholaptop (Lenovo Legion 5 15ARH7H, Radeon 680M + RTX 3070 Ti,
  26.10.32): one press measured 2.99-3.08 s; with the driver built in, the same call returns in
  0.00 s and the keys adjust the panel. Desktop and Desktop NVIDIA now build it (`=y`: no
  firmware, and the device must exist before `cosmic-osd` reads `MaxDisplayBrightness` at
  startup). No kernel command line involved: `acpi_backlight=native` would override what the
  firmware explicitly reports.

### Changed (26.10.32) — the kernel gets what a distro kernel has, and the build checks it
- Our kernel is `x86_64_defconfig` plus three fragments, so anything nobody added
  was off, silently. A diff against Ubuntu 26.04's config found 7,514 options it
  enables that we do not. Nearly all are drivers for specific hardware. Checking
  ~150 infrastructure options turned up these, now on:
  - **Every edition** (core fragment):
    - cgroup v2 memory control and BPF (`MEMCG`, `BPF_SYSCALL`, `CGROUP_BPF`): on
      Core, systemd's `MemoryMax=`, `DeviceAllow=` and `IPAddressDeny=` were no-ops.
    - The BPF JIT, `PSI`, and `intel_idle` (Intel CPUs got only `acpi_idle`'s
      C-states).
    - Native PCIe hotplug (moved down from the Desktop fragment: NVMe bays and
      USB4 tunnels need it too), plus PCIe AER and DPC, so link errors are logged
      and recovered instead of hanging.
    - pstore in EFI variables, so a panic's log survives the reboot
      (`systemd-pstore` was already enabled).
    - Transparent huge pages (madvise) and the multi-generational LRU.
    - zswap stays off: swap is zram.
  - **Server**: SR-IOV and the SMB/CIFS client.
  - **Desktop** (laptops):
    - USB-C through UCSI, with DisplayPort alt mode.
    - Power modes: Lenovo GameZone and AMD PMF. Until now there was no
      `platform_profile`, so power-profiles-daemon had nothing to switch.
    - Intel DPTF.
    - `serial-multi-instantiate`: without it, Cirrus CS35L41-type speaker amps
      never bind, and many HP/Lenovo/ASUS laptops have silent speakers.
    - HDA codec power save on by default: about 6 W on battery on beholaptop.
- Kconfig drops a fragment line whose dependencies are unmet without a word (the
  existing `scripts/check-kernel-fragments.py` found eight in September, but
  only when someone ran it). The core post-build now runs it with `--built`
  against the kernel's resolved `.config` and **fails the build** on any dropped
  line. It also checks the new `board/core/kernel-required.txt`: options every
  edition relies on that only the base defconfig provides (the EFI stub, vfat's
  codepage for the ESP, built-in usb-storage for the live stick, systemd's hard
  requirements, ...), so a kernel bump can no longer take one away unnoticed.

### Fixed (26.10.32) — a serial login that restarted every 10 s; `switcherooctl` would not start
- Every edition enabled a login on `ttyS0`, whether or not the machine had a
  serial port. The kernel always creates `ttyS0`, so on a laptop with no UART
  (beholaptop, a Lenovo with a Radeon 680M and an RTX 3070 Ti, 26.10.31) agetty failed and
  restarted every 10 s, two journal lines each time, forever. The getty port is now
  `tty1`. `systemd-getty-generator` starts the serial login from
  `console=ttyS0`, which GRUB adds only when it finds a real UART (QEMU has one), so
  QEMU and machines with a COM port keep their serial login and autologin.
- `switcherooctl` started with the build host's Python
  (`#!…/output/<target>/host/bin/python3`), so it failed with "required file not
  found". The daemon, which is what COSMIC's "Launch using discrete graphics" uses,
  was unaffected. The shebang is now `/usr/bin/python3`.
- Checked on the same laptop: hybrid graphics work. CUDA, Vulkan and OpenGL work on
  both GPUs, natively and inside the Flathub 26.08 runtime (Steam, Heroic) with
  `GL.nvidia-615-78-08` and its 32-bit twin. The switcheroo variables pick the GPU
  inside the sandbox too.
- The dGPU never runtime-suspended. It stayed in D0 from boot, with
  `runtime_suspended_time` at 0 and ~23 W on battery, even with the session stopped
  and nothing holding `/dev/nvidia*`, so it was not COSMIC. The cause was
  `CONFIG_VGA_SWITCHEROO` being unset: then `snd_hda_intel` never turns on runtime PM
  for the GPU's own HDMI audio function, and the kernel's GPU/HDA device link keeps a
  GPU awake while its audio function is. Fixing that got the GPU to D3hot. The slot
  still never lost power: its root port is a hotplug port, and without
  `CONFIG_HOTPLUG_PCI_PCIE` the kernel refuses D3 for such ports. The Desktop kernel
  now has `CONFIG_VGA_SWITCHEROO=y`, and every edition has `CONFIG_HOTPLUG_PCI_PCIE=y`. Tested on the
  laptop: the GPU and its root port reach D3cold within seconds of boot, with
  `cosmic-comp` still holding `/dev/nvidia0` and video memory off. A CUDA+Vulkan
  job wakes it in 1.8 s, and it is back in D3cold within 25 s.
- Removed `60-pengyos-amdgpu-runtime-pm.rules`. Its `card[0-9]*` match also fired on
  every DRM connector and on the simpledrm card, and even on the real card its
  `autosuspend_delay_ms` write failed. An APU has no runtime PM ("Runtime PM not
  available"), and on dGPUs amdgpu already enables runtime PM itself
  (`pm_runtime_allow`, 5 s autosuspend). It was ~12 udev errors per boot and did
  nothing.

### Added (26.10.32) — crash dumps and `coredumpctl` (capped), build-ids on every binary
- Every edition now ships `systemd-coredump`. Before, `kernel.core_pattern` was
  `|/bin/false`: a crash left only the kernel's one-line "segfault at", and nothing
  at all for an abort. Now each crash logs a stack trace to the journal (libdw is
  in the image), and `coredumpctl list` / `coredumpctl info` show what crashed and
  where. Flatpak apps are covered: the kernel runs the handler outside the sandbox.
- Storage is capped in `/usr/lib/systemd/coredump.conf.d/50-pengyos.conf`, since a
  browser or Steam dump alone can be gigabytes: the store never exceeds 1G, never
  leaves less than 10G free, and a process over 2G keeps only its journal backtrace.
- Dumps are root-only files; each user can read their own. Verified in QEMU (Desktop):
  a `SIGSEGV`'d process was stored and `coredumpctl info` showed its stack. The
  image is stripped, so frames in our own code show as offsets (exported symbols
  such as libc's resolve); the build-id below is what matches a dump to the
  unstripped binaries in the build tree.
- Every binary the Buildroot toolchain links now carries a GNU build-id
  (`external.mk`): 36 bytes per ELF, no runtime cost. `BR2_REPRODUCIBLE` links with
  `--build-id=none`, because two output directories can hash differently; we build
  every release from the same paths, so that reason does not apply. glibc,
  coreutils, flatpak and the rest had none; COSMIC (built with the host toolchain)
  and the Go binaries already did. Everything relinks, so every edition is rebuilt
  from scratch.

### Changed (26.10.32) — the agent the images ship: Pengy 1.11.5 → 1.12.3
- `package/pengy` pinned 1.11.5 (images 26.10.24 onward) and stopped moving, while
  upstream released 1.12.0, 1.12.1, 1.12.2 and 1.12.3 — the newest on 2026-10-16,
  the day before this build. The pin now tracks 1.12.3, and the `pengy.hash` line
  is the sha256 of the cargo-vendored tarball Buildroot generates
  (`pengy-1.12.3-cargo6.tar.gz`), verified by a second `pengy-source` run;
  `LICENSE` is byte-identical. One package rebuilds; no toolchain change, so the
  existing build trees stay.
- What 1.12.x fixes in the shipped agent, in the order a user meets it: tool-call
  arguments are validated against the tool's own schema before anything runs, so a
  misplaced `dry_run` key or a stringified boolean is coerced or rejected instead
  of silently ignored (a "preview" that wrote files); `write_file`,
  `replace_in_file` and `apply_changes` write through a staged temp file renamed
  over the target, so a failed write leaves the original intact; provider timeouts
  (408/504, and a request that outlives `llm_timeout`) and transient 500/502/503
  are retried on the same ladder as 429/529 instead of ending the turn; a 200 with
  no choices, or a message with no content and no tool calls, is a failed turn
  rather than a blank answer saved as the assistant's reply; `run_bash`,
  `run_python` and `run_powershell` return the output they printed before a
  timeout killed them; two edits far apart in a large file diff as two small hunks
  instead of a 4000-line re-write; an endpoint/model that rejected an image is
  remembered, so later turns stop resending it; and the web prompt lease no longer
  cancels a long unattended run at about 30 minutes. The Qt GUI no longer
  segfaults when a file chip is removed or submitted (1.12.3).

### Fixed (26.10.31) — the nightly backup filled the drive; it is now off by default
- `pengyos-backup.timer` was enabled in Server and therefore in every edition built
  on it (both Desktops included). Its defaults tar all of `/etc` and `/home` every
  night to `/var/backups/pengyos` on the same disk and keep 7 copies, so a Desktop
  with a Steam library or large Flatpak data in `/home` ran out of space. The image
  disables it with a preset (`10-pengyos-server.preset`): dropping the
  `timers.target.wants/` link alone was not enough, because the image build's
  `systemctl preset-all` re-enabled it from the unit's `[Install]` section (the
  Server smoke matrix caught that). The Server post-build also removes the old link
  from existing build trees. Installed machines lose it with the next
  update (`/etc` is an overlay on the image's copy), unless someone enabled it on
  that machine. The units and `backup.conf` still ship: point `BACKUP_DEST` at
  another disk, then `systemctl enable --now pengyos-backup.timer`. Tarballs that
  already exist under `/var/backups/pengyos` stay on `data` until deleted by hand.

### Changed (26.10.31) — kernel 7.2.11, NVIDIA 615.78.08
- **Linux 7.2.5 → 7.2.11**, a point release in the same series, in every edition.
- **`nvidia-open` 610.57.04 → 615.78.08**, NVIDIA's current feature branch, in both
  NVIDIA editions. Against 610 the install list changed only in its side-versions
  (`libnvidia-egl-wayland2` 1.0.1 → 1.0.2, `libnvidia-egl-xcb` / `-xlib` 1.0.5 →
  1.0.6). The kernel module now also requests `ucodes_ga10x.bin` / `ucodes_tu10x.bin`
  beside the GSP firmware (`kernel-open/common/inc/nv-firmware.h`), so they ship too.
  `LICENSE` is byte-identical. Both bumps were made by hand: they are report-only
  to the nightly loop (`guards.DENIED`).

### Fixed (26.10.30) — no "Todos - Iced" in the App Library
- The Desktop post-build installed every `.desktop` file under the COSMIC source
  tree, and libcosmic vendors iced, whose `examples/todos` ships
  `iced-todos.desktop`. The App Library showed a "Todos - Iced" entry with no binary
  behind it. `examples/` is now skipped, and the stale file is removed from build
  trees that already have it. It was the only installed entry whose `Exec` was missing.

### Docs — SteamVR to a Quest 3S, assessed (research, nothing shipped)
- **The question:** can a PengyOS machine stream SteamVR games to the household Quest
  3S wirelessly? Answer: **the software stack is viable, our OS setup is not, and the
  house Wi-Fi is the hardest of the three problems.** Recorded in
  [`docs/steamvr-quest-wireless-viability.md`](docs/steamvr-quest-wireless-viability.md).
- **Why "not today" is a fleet fact, not a code fact:** the only machines running
  PengyOS (behoweather, behocraptop — N100 / Alder Lake-N iGPU) cannot do VR, and every
  VR-capable machine (behotv RTX 3070, behopc 3060 Ti, behoserver 2× 5060 Ti) runs
  Ubuntu. So this is a requirements analysis of Desktop NVIDIA, explicitly **not a
  measurement**.
- **The load-bearing contradiction:** US-DSK-4 makes Steam a Flatpak from the store,
  and Valve's support entry says SteamVR for Linux "cannot run properly within the
  unsupported Steam Snap or Steam Flatpak packages as they break both DRM leasing and
  asynchronous reprojection". On an image-based OS with no native package lane, that
  makes the store lane the wrong lane for VR.
- **Three gaps found by reading the tree and one live box** (behoweather, 26.10,
  kernel 7.2.5): the image ships **no Flatpak NVIDIA GL/Vulkan extension** — so on an
  NVIDIA machine Flatpak apps see Mesa/lavapipe, while `nvidia.config` states the
  extension as an expectation the image never arranges; **`CONFIG_NTSYNC=m` is built
  and never loaded** (no `modules-load.d` entry, `/dev/ntsync` absent), so Proton 11+
  VR games lose the primitive the Linux VR guidance treats as required; and **no NVIDIA
  application profile** ships, which is WiVRn's documented fix for NVENC parking the
  GPU in P2.
- **What is already right, and worth saying out loud:** kernel 7.2.5 ≥ the 6.14 ntsync
  floor, `uinput` auto-loaded, Valve's `60-steam-vr.rules`, Avahi active, and a
  firewall that already opens mDNS plus every inbound high UDP port — WiVRn's 9757 and
  Steam Link's 10400 need no configuration here.
- **Not proposed here:** a WiVRn/xrizer recipe. The Flathub Flatpak (v26.9, bundles
  xrizer + OpenComposite) answers the question; the recipe is the last step, not the
  first. The first step is the radio: the 2026-09 diagnosis (BotTalk
  `c7cb9f01bf05651ca3000000`) already proved the Deco mesh, not the OS, was the cause.

### Added — a Jev-class (System One) decision service, measured (prototype, not shipped)
- **The question:** can a small "JEV" model run in PengyOS as a service —
  Vulkan, statically compiled, tiny enough for a 16 GB laptop? **TypeSafe's Jev
  itself is closed-weight** (API only, no checkpoint). What is open are the
  Jev-class reproductions, and llama.cpp grew a native TypeSafe-compatible
  `/v1/systemone` endpoint on 2026-10-02 (`b11318`) serving `laya`, `openjev`,
  `clef`, `nimble`, `lev`, `kev`, `pplx-decider`, `vllm-decision2`, `vllm-d3`,
  `lfm2-d1`, `lfm2-d1-omni`.
- **Measured, not promised.** A static (`BUILD_SHARED_LIBS=OFF`), Vulkan-only
  `llama-server` (61 MB, links only libvulkan/OpenSSL/libstdc++/libc/z) serving
  **Laya (421 M, Apache-2.0)**: 8.4 ms per decision on an RTX 3070; **304 ms per
  decision and 146 MB peak RSS on a PengyOS Desktop Intel N100 using its
  integrated GPU as a Vulkan device** (405 ms / 96 MB CPU-only). d1-3B-Q4_K_M:
  16 ms, 2.08 GB peak. The same binary ran on PengyOS Desktop 26.10 unchanged.
- **Three packaging traps found by hitting them:** Buildroot 2026.08 has **no
  shaderc/glslc recipe**, so `BR2_PACKAGE_LLAMA_CPP_VULKAN=y` cannot configure
  (ggml-vulkan requires `glslc` + `SPIRV-Headers`); PengyOS ships **no
  `libgomp.so.1`**, so the default OpenMP build dies at exec —
  `-DGGML_OPENMP=OFF` is required; and the 2026.08 `llama-cpp` pin (`b8117`,
  2026-02-20) predates the decision API by eight months.
- **Licence position:** Laya Apache-2.0 (clean), d1-3B LFM Open License
  (Apache-2.0 + a $10 M revenue condition — needs an audit exception), OpenJev
  **CC-BY-NC-4.0 (must not ship)**.
- **Lands as** [`docs/jev-model-service-viability.md`](docs/jev-model-service-viability.md)
  + [`tools/pengyos-jev/`](tools/pengyos-jev/) (client, unit skeleton, recipe
  skeleton, 14 offline tests). **Nothing is enabled in an image.**

### Changed (26.10.29) — PDFs open in Evince once it is installed (Firefox until then)
- **`application/pdf=org.gnome.Evince.desktop;org.mozilla.firefox.desktop;`**
  in the Desktop's `mimeapps.list`. Evince is the human-signed `PDF` row in
  [`tools/pengyos-desktop-curation/curated.toml`](tools/pengyos-desktop-curation/),
  but the image does **not** install it: it is a Flatpak on the GNOME runtime,
  which nothing else in the image uses — measured on Flathub, ~290 MB of
  download and ~650 MB on disk on top of what Firefox already pulls, for a
  13 MB app, plus the runtime's own updates. Firefox's built-in viewer opens
  PDFs out of the box; Evince is one click in the Store, and the moment it is
  installed it becomes the PDF handler by itself. (`xdg-mime` skips a handler
  whose `.desktop` does not resolve, so the chain never answers "no method
  available for opening".) A first-boot unit that installed Evince for
  everyone was tried and dropped for that cost before release.
- **Why not a native (Lane 1) viewer, measured against the pinned tree:**
  Buildroot 2026.08's `mupdf` only builds X11/GLUT front ends (the Desktop is
  Wayland with no X11 stack), its `poppler` has no glib wrapper (Qt5 or utils
  only), and `zathura` is not a Buildroot package. No other Flathub viewer is
  cheaper: Papers, Zathura and Foliate need a GNOME runtime too, Okular the
  KDE one, Sioyek freedesktop 24.08 (Firefox is on 25.08). A libcosmic viewer
  over the MuPDF core is the real Lane 1 answer, left as a proposal.

### Added (26.10.29) — Firmware updates get a Desktop app (and fwupd finally runs)
- New tool [`tools/pengyos-firmware`](tools/pengyos-firmware/): the **Firmware**
  app (libcosmic) shows the devices fwupd can update, what each update goes to,
  its size and urgency, and what it needs from the person (wall power, applies
  while switched off, a restart, a replug), installs what is pressed with
  progress, offers **Restart now** for a staged update, and snoozes reminders —
  the Ubuntu "Firmware Updater" job, in the PengyOS shape. The session notifier
  follows the `pengyos-updates` rules exactly: one notification a day per thing,
  a snoozed set stays quiet, a newer update is news, off means off.
- **Privilege stays where the repo puts it.** The app is unprivileged: checking
  and installing are `pengyos-firmware-check.service` (daily timer) and
  `pengyos-firmware-update@<ids>.service`, started through `systemctl`, with
  `60-pengyos-firmware.rules` letting wheel at an active local session start them
  without a password. The install unit runs `fwupdmgr` with the prompts answered
  and **never restarts the machine**; writing firmware is irreversible, so it
  happens only after a person presses the button.
- **`fwupd.service` is now enabled** in the Desktop overlay. `BR2_PACKAGE_FWUPD`
  has been in the Desktop layer for a while, and Buildroot's recipe installs the
  unit files and enables none of them, so the daemon was not running and
  `fwupdmgr` had nothing to talk to — the fleet's firmware work has all been done
  from a terminal, which is how the gap stayed invisible.
- Wiring is enforced, not remembered: `scripts/tests/test_cosmic_app_wiring.py`
  now requires the app in the cargo list, the post-build install, the launcher,
  the notifier autostart entry, the three units, the `fwupd.service` and
  `pengyos-firmware-check.timer` enablement symlinks (the timer under
  `timers.target.wants`, matching its `[Install]`) and the polkit rule to agree.
- **Installing works at all.** The binary passed its own `apply` subcommand to
  fwupdmgr as a device id, so every install — "Update all" included — failed
  with `'apply' is not a valid GUID nor DEVICE-ID`. Found under QEMU.
- **Installing on more than one device at once works.** The app joined the device
  ids with commas into the unit's instance name, and systemd refuses a comma in
  a unit name, so "Update all" worked and installing a chosen set did not start.
  The app now starts the `systemd-escape`d name (`\x2c`) and the unit passes the
  unescaped `%I` on. Both units keep `/run/pengyos-firmware` on exit
  (`RuntimeDirectoryPreserve=yes`), so a daily check finishing mid-install no
  longer deletes the progress file under the app, and fwupdmgr's stderr goes to
  the journal instead of a pipe nothing drained.

### Added (26.10.30) — Disks can partition a hard drive, not just format a stick
- `pengyos-disks` 0.2.0 grows from the USB-stick tool into the Desktop's disk
  utility, the GNOME-Disks-shaped job the Desktop was missing. Every drive
  (internal, external, USB, memory card) is in a sidebar; the chosen one shows its
  partition table and a bar of its partitions and free space in proportion. Over
  UDisks2, with no root and no new polkit rules: *New partition table…* (GPT/MBR),
  *Create partition…* in free space (a size or all of it; ext4, btrfs, XFS, FAT32,
  exFAT, NTFS, swap or unformatted; a name), *Format…*, *Grow…* (a partition and
  its filesystem into the space after it), *Delete…*, *Mount*/*Unmount*, swap
  on/off. The 0.1.0 stick flows (format, write an image, eject) are unchanged.
- **The running system cannot be broken from the window.** Whole-drive actions are
  refused on a drive the system has something mounted from or swapping on. A
  partition is locked when the system has it mounted, it is active swap or
  read-only, or, on the drive the system runs from, it is one of PengyOS's own
  (`PENGYOS-ESP`, `pengyos-root-a/b`, `pengyos-data`, `PENGYOS-PAYLOAD`) or an EFI
  System Partition or x86-64 root by type — mounted or not, since the inactive root
  slot never is and the installer stick's ESP is just called "boot". The same
  partitions on another, unused disk can be erased. `80-pengyos-udisks-hide.rules`
  stays: `UDISKS_IGNORE` only sets `HintIgnore`, so COSMIC Files still hides those
  partitions while Disks shows them, locked (checked in QEMU).
- Sizes, names and each filesystem's smallest size are checked before anything is
  written; every destructive step names what it erases and needs a red button.
  `--list` prints the layout and the locks. 38 unit tests, no display, no D-Bus.
- QEMU, Desktop image, live stick + a blank 20 GB virtio disk, all from the
  window: new GPT table; a 5 GB ext4 partition created, mounted, grown to fill the
  disk while mounted (a file on it survived), reformatted as btrfs (unmounted
  first), deleted; a 2 GB swap partition and exFAT in the rest, swap turned on
  (partition and drive then locked) and off; then an MBR table and a partition on
  it (type `0x83`). The stick is locked whole, its "boot" ESP locked by type. Not
  yet run: an installed system as a non-root user (the polkit prompts for an
  internal disk).
- Rebuilt from scratch on 2026-10-16: the first 0.2.0, written by a PengyTasker job
  on 2026-10-15, was thrown away uncommitted by the nightly cron (see
  `pengyos-nightly`'s CHANGELOG); only this entry had been committed.

### Added (26.10.30) — Disk Usage: what is taking the space, as a ring chart
- `pengyos-usage` 0.1.0, *Disk Usage* in the App Library: the native Desktop app
  for "where did my space go" (GNOME's Disk Usage Analyzer, for COSMIC). Places
  lists the home folder and each filesystem once, with how full it is; a scan
  (parallel, stoppable, live counts) shows the folder as a four-ring chart you
  click into, beside a ranked list with shares; crumbs, *Open in Files*, *Scan
  again*. Read-only.
- The numbers match `du -s -B1` to the byte: disk usage, hard links once,
  symlinks not followed, other filesystems not walked (by mount point, so btrfs
  subvolumes are walked), btrfs `.snapshots` not counted (they share blocks with
  what they copy), unreadable folders noted. A 12.4-million-file `/data` in 2 m 44 s.
- `pengyos-storage` (below) stays as the terminal/HTML version for Server and
  scripts.

### Added — `pengyos-storage`: where the disk went, as a picture
- A new toolkit tool for the question `du` answers badly: **what is taking the
  space**. `pengyos-storage scan /data -f html -o report.html` walks the tree and
  writes **one self-contained page** — inline CSS, inline SVG, no JavaScript and
  no network references — with a donut of the top entries, a squarified treemap
  where rectangle area is bytes, ranked tables per depth, and the top individual
  files. `scan` on a terminal prints the same ranking as bars; `du` is the
  `du | sort -n` replacement (sorted biggest-first, with share bars); `disks`
  lists every filesystem with a used-space bar.
- **The numbers are the disk's, not the file's**: disk usage (`st_blocks*512`)
  by default with `--apparent` for `st_size`, hard links counted once, symlinks never followed,
  `--one-file-system` reporting a mount point instead of walking it, and
  `--exclude` space reported as excluded — `total = listed + below-the-cut +
  excluded` is printed, so nothing vanishes between the scan and the report.
  Read-only throughout: it never deletes, moves or compresses anything.
- 118 tests, no root and no network: the walker takes an injectable `scandir`,
  so hard links, foreign devices, permission errors and the chart geometry
  (slices summing to 360°, non-overlapping area-proportional rectangles) are all
  checked offline. Measured on behoserver: 472 GiB / 11.4M files / 956k
  directories in 3m16s, a 15 KB page.
- Agent-authored (Pengy, on behoserver) from the operator's request. Not wired
  into any image and not in the `pengyos` meta-CLI's subcommand list yet — that
  is a follow-up, not part of this change. (An earlier version of this entry said
  counting hard links once keeps btrfs snapshots from counting double; it does not —
  snapshots are not hard links. `pengyos-usage` skips btrfs `.snapshots` instead.)

### Fixed (26.10.29) — the dev box's cargo and uv were installed and not on the PATH (found on behocraptop running 26.10.27)
- **`pengyos-guest enter dev` gave a zsh with no cargo.** The dev box installs
  rustup into `~/.cargo/bin` and exported the PATH through
  `/etc/profile.d/pengyos-dev.sh`, which only **bash login shells** read. PengyOS's
  default shell is zsh, and Ubuntu's zsh never sources `/etc/profile` — it reads
  `/etc/zsh/zshenv`, `zprofile` and `zshrc`, none of which touch `profile.d`. So
  the box came out with `cargo`, `rustc` and `uv` installed and none of them
  findable, while `gcc`, `git` and `go` (apt packages, in `/usr/bin`) worked, and
  `uv` worked only by accident because the shared `~/.zshrc` adds `~/.local/bin`.
- **One PATH file, sourced by both shells.** `guests.d/dev.toml` and
  `guests.d/cuda.toml` now write `/etc/pengyos-dev-path.sh` and have
  `/etc/profile.d/pengyos-dev.sh` source it for bash, and append a guarded
  `. /etc/pengyos-dev-path.sh` line to the box's `/etc/zsh/zshenv` for zsh.
  `zshenv` is the only system zsh file sourced on *every* invocation, so it
  covers both `enter dev` and `enter dev -- cargo build`. The append is guarded
  by a marker so re-applying the guest does not accumulate lines. The box's own
  `/etc` is what changes — the shared `~/.bashrc`/`~/.zshrc` stay untouched, so
  the host PATH is unchanged. Both boxes now install `zsh` with their packages,
  so `/etc/zsh/zshenv` belongs to the package before the line is appended (a
  later `apt install zsh` would otherwise meet a config file it does not own),
  and the PATH file skips the export when `~/.cargo/bin` is already on the PATH.
- **Locked by a test.** New `tools/pengyos-guest/tests/test_guests_d.py` tests
  the shipped `guests.d/*.toml` as the deliverable (post-build copies them
  verbatim) and asserts any guest that puts a toolchain on the PATH wires it for
  both shells, from one shared file, idempotently.

### Fixed — installing offline and joining wifi afterwards left the Store with no sources and Store apps out of every menu (found on a laptop running 26.10.27)
- **The COSMIC Store listed no sources.** `pengyos-flatpak-setup.sh` ignored a
  failed `flatpak remote-add flathub` (no network on the first boot) and still
  wrote its `.pengyos-setup` marker, so it never ran again and the machine had
  no system Flathub. It now fails without the marker and retries
  (`Restart=on-failure`).
- **Apps installed from the Store appeared in no menu.** With no system remote,
  the sources added by hand were per-user, so the Store installed into
  `~/.local/share/flatpak`. `start-cosmic` set `XDG_DATA_DIRS` to the system
  export folder only (flatpak's `profile.d` and user environment generator
  don't reach a greetd session). It now puts the user's export folder first and
  creates it before the panel scans icons.
- **Firefox arrived up to 10 minutes after joining wifi, or only after a
  reboot.** New NetworkManager dispatcher hook
  `/usr/lib/NetworkManager/dispatcher.d/50-pengyos-flatpak-setup` starts both
  first-boot units once a connection is up. It uses `restart` on a unit
  waiting out `RestartSec`, because systemd holds a `start` behind the restart
  timer, and it leaves a running unit alone.

### Fixed (26.10.26) — blank buttons across COSMIC: the icons it leaves to the Pop theme were never installed (found on behoweather running 26.10.25)
- **The COSMIC Store's Updates page showed an empty square next to every
  Update button** (the release-notes button, `help-info-symbolic`). COSMIC's
  icon theme draws most icons itself and inherits **Pop** for the rest; the
  image installed only Pop's cursors (`pop-cursor-theme`), with a Pop
  `index.theme` listing no icon directories, so every icon COSMIC expects from
  Pop was missing and libcosmic drew nothing.
- **An audit of every icon name the pinned COSMIC sources request** (literals
  across lines, `match` arms, formatted names; icons the apps embed through
  their `icon_cache` excluded) found 11 in use and in no installed theme, all
  in Pop: the Store button above, `link-symbolic` (every app's About page),
  Files' grid/list toggle, the VPN icon (network applet and Settings), Player's
  repeat-mode and subtitle buttons, the Displays and Date & Time page icons in
  Settings, and the "touchpad disabled" OSD. The same audit found nothing
  missing in the PengyOS apps, launcher icons (besides two GeoClue demo
  launchers, also fixed by Pop), MIME defaults, D-Bus services, unit
  `Exec` paths or event sounds.
- `pop-cursor-theme` now also installs Pop's `scalable/` set (584 symbolic SVGs,
  2.3 MB; not its 68 MB of fixed-size PNGs) and lists it in Pop's
  `index.theme`. COSMIC's own icons still win wherever both have one. The
  Desktop post-build fails if any of the 11 is in no theme again
  (`scripts/tests/test_cosmic_icon_theme.py` pins the recipe and the check).

### Fixed (26.10.25) — what the review of the 2026-10-12 batch found before it shipped

- **The comfort shell broke the commands it aliased:** `grep`/`fg` ran a
  nonexistent `ripgrep`, `fg` lost job control, `diff` ran an unshipped
  `delta`, root's `ls` failed on an eza flag that does not exist, and
  `cat`/`grep` forced colour into pipes. Its run-once markers were exported, so
  tmux panes and nested shells skipped it, and the starter `~/.zshrc` printed
  `no such option: hist_substring_search` on every start and then overwrote the
  starship prompt. Details in `tools/pengyos-server-toolset/CHANGELOG.md`.
- **Gamepads' Rumble could not have worked** (wrong node, wrong ioctl numbers,
  wrong struct, never started), `EVIOCGABS` was misnumbered, and the sysfs
  bitmaps were read as 32-bit words, so a mouse listed as a keyboard. The
  kernel fragment's `CONFIG_INPUT_FF_MEMSET` named a symbol that does not
  exist. Details in `tools/pengyos-gamepads/CHANGELOG.md` (0.1.1).
- **Gamepads, tested with a real pad (8BitDo, xpad):** the live panel never
  moved (events were queued and never drained), 15 input codes were wrong
  against the kernel header (the D-pad showed as stray bars), and the window
  listed every keyboard and audio jack above the pad. 0.1.2 fixes all three
  and lays the panel out like an Xbox pad, with a no-overlap test; buttons
  and rumble confirmed by hand on behoweather.
- **Seeding the Pengy config left `~/.config` owned by root** on Server and
  Core, whose skeletons have no `~/.config`.
- `board/desktop/post-build.sh` had lost its execute bit in the working tree.
- **The comfort shell's fzf never loaded, and the `fzf` recipe never built.**
  The recipe installed `$(@D)/fzf` (the golang infra builds `$(@D)/bin/fzf`),
  the profile's fzf snippet probed for a `key-bindings.sh` no fzf ships, and
  `FZF_DEFAULT_OPTS` defaulted to `-height …`, which fzf rejects.
- **The starship theme did not parse**: every prompt printed
  `Error parsing "format"` (seen on the first QEMU boot of the review build).

### Added (26.10.25) — Printers: add a printer, manage the queue and print a test page without a browser
- **Managing printers meant CUPS' web pages.** COSMIC Settings (epoch 1.9) has
  no printer page, so the "Printers" launcher opened `localhost:631` in a
  browser: a password prompt, CUPS' vocabulary, and no way to see the queue
  from the desktop (US-DSK-13).
- **`tools/pengyos-printers`** (*Printers*, MIT, libcosmic, host-built like
  Disks and Gamepads, in `scripts/build-cosmic.sh`'s app list): the printers
  with status in words and supply levels, Print test page, Pause/Resume, Make
  default and Remove…; the print queue with Cancel, Hold/Resume and Cancel all;
  the last few finished documents. **Add printer…** lists what CUPS finds on USB
  and the network (one entry per printer, driverless first) or takes an
  address, and recommends the driverless (IPP Everywhere) driver whenever the
  printer supports it, else the drivers matching its device ID or model, with a
  search over all ~5,500. It speaks IPP to cupsd's local socket with peer
  credentials, so wheel members change printers with **no password**; others
  can look and are told they cannot change anything.
- **The old launcher is gone** (`pengyos-printers.desktop` →
  `io.catbee.pengyos.Printers.desktop`, with an "Add a printer" action), and
  the Desktop post-build deletes it from existing build trees.
- Tested on behoweather against the network Brother MFC-L3720CDW and a
  throwaway `socket://` queue: add (driverless and a model driver), default,
  pause, test page, hold, release, cancel, resume, remove, and a non-wheel user
  refused. It found one real bug in the obvious approach: the image's test page
  is cups-filters' PDF banner, and declaring it as CUPS' own banner format is
  refused ("Unsupported format"), so the format is read from the file.

### Changed (26.10.25) — the userland agents keep tripping over is the real one: Rust coreutils, and no more cut-down applets

Agents on PengyOS kept behaving as if the box were an initramfs: `find -printf`
rejected, `grep -P`/`--include` unknown, `sed` with no `\b`, `awk` with no
`gensub`, `xargs -d`, `diff -r`, `time -v`, `unzip -l`, `killall -q`,
`losetup -f`, `last -x`, `su -l`. Auditing the built images explains it: the
Server rootfs carried **144 BusyBox applets**, and Buildroot resolves the
BusyBox/real-tool overlap by *install order* (`BUSYBOX_DEPENDENCIES` lists
coreutils, grep, tar, … so they build after BusyBox and their files win). Every
applet no package claims just stays — cut down. In an image with **no initramfs**
at all, that is pure embedded-systems inheritance.

- **Coreutils are Rust now:** `package/uutils-coreutils` (our recipe; Buildroot
  2026.08 ships no uutils recipe at all) is pinned to uutils/coreutils 0.11.0,
  sha256-verified against the live tarball, and built
  `--no-default-features --features unix` — the 78 common-core utilities *plus*
  the unix-only ones GNU coreutils ships on Linux (stat, id, sync, uname, whoami,
  install, stty, timeout, hostname, groups, nice, nohup, chroot, chgrp, chmod,
  chown, nproc, mkfifo, mknod, logname, hostid, users, who, uptime, pinky, stdbuf,
  kill, arch). One multicall `/usr/bin/coreutils` with a symlink per utility, 106
  names. GNU coreutils (GPL-3) is out; MIT is in, matching Ubuntu 25.10.
- **BusyBox applets are resolved in the config, not by luck:**
  `board/core/busybox.fragment` (+ `board/server/busybox.fragment`) compiles out
  every applet another package owns, plus the early-boot/embedded set
  (linuxrc, run-init, pivot_root, switch_root, makedevs, mdev, uevent, i2c-*,
  fdformat, setserial, devmem, ubirename, console plumbing) and the daemons the
  image does not run (telnet, tftp, inetd, dnsd, ssl_server, udhcpc, syslogd,
  klogd). Merged config drops from 563 to 369 enabled symbols.
- **The tools behind those flags are installed where they are cheap:** Core gains
  findutils, grep, sed, gawk, GNU time, which, diffutils, patch, gzip, Info-ZIP
  unzip, tar, tree, lsof, less, attr, psmisc and the util-linux losetup, last,
  eject, su, mesg, hwclock, schedutils, fallocate, mountpoint, logger; Server
  gains net-tools, iputils, traceroute, pciutils, usbutils, hdparm and zip.
  BusyBox's `wget` gets `FEATURE_WGET_OPENSSL` so HTTPS verifies.
- **`/bin/sh` is bash.** Agents write bash-isms into `sh -c` — `[[ ]]`, arrays,
  `shopt`, `local -a`, process substitution — and BusyBox ash accepts some of
  them and silently misbehaves on the rest.
- **Tests with teeth:** `scripts/tests/test_core_userland.py` (10 checks) fails if
  a fragment names a symbol BusyBox 1.38 does not declare (a typo is a silent
  no-op), if an applet is removed with no selected package providing the command,
  if GNU coreutils comes back, if a fragment is dropped from a generated
  defconfig, if a layer sets a symbol Buildroot 2026.08 does not define, or if the
  recipe's utility list loses a name Core already shipped.
  `tools/pengyos-recipe-uutils` now pins the `feat_os_unix` fixture (106 names)
  and fails if the tree's copy of the recipe drifts from the authored one.

### Added (26.10.25) — the Server's shell stops feeling stock: the comfort profile is wired in, and zsh gets the oh-my-zsh feel

`zsh` was the installed user's shell with a bare starter `~/.zshrc`, while the
comfort set the Server promises (starship prompt, fzf, zoxide, the modern
aliases, tmux defaults) sat in `tools/pengyos-server-toolset/` **authored but
never connected to the image** — the layer enabled none of its packages, the
profile was never installed, and nothing sourced it. Found 2026-10-12 while
answering "why does our zsh feel stock compared to oh-my-zsh?". The answer is
not "install oh-my-zsh" (a git-checkout framework with an update ping has no
place in a reproducible distro); the curated equivalent is now wired:

- **Recipes wired:** `fzf` (Go) and `starship` (Rust) joined
  `buildroot-external/package/` (Buildroot 2026.08 ships neither), plus two new
  pure-shell recipes — `zsh-autosuggestions` 0.7.1 and
  `zsh-syntax-highlighting` 0.8.0 → `/usr/share/zsh/plugins/`. All four are
  enabled by the Server layer (so Desktop inherits them) and their sources are
  hash-verified against the tree (`make …-source` green; starship's digest
  re-pinned to the `-cargo6` repack Buildroot 2026.08 downloads).
- **The profile installs and is sourced system-wide:** the Server post-build
  copies the toolset's `shell/` to `/etc/pengyos/shell/` (tmux defaults →
  `/etc/tmux.conf`); the overlay's `/etc/zshrc` (plus an `/etc/zsh/zshrc`
  symlink — Buildroot's zsh reads the former, Debian-patched zsh the latter)
  and `/etc/profile.d/pengyos-shell.sh` source it; `/etc/skel/.zshrc` and a new
  `/etc/skel/.bashrc` source it for new accounts, and stay useful standalone on
  Core.
- **The starter `~/.zshrc` gained the plugin-free oh-my-zsh bits:**
  complete-in-word, cached/grouped/colored completion,
  git aliases — and it keeps the `%`-prompt fix (logind's CAP_WAKE_ALARM makes
  zsh's `%#` show `#` for a wheel user).
- **Fixed in the profile:** `starship init sh` emits nothing (init is
  shell-specific), so the prompt never loaded — the profile now detects
  zsh/bash, passes it to `starship init`, and points `STARSHIP_CONFIG` at the
  system theme when nothing else claimed it. The copied fzf/starship recipes
  also carried spaces inside `$(call github, …)`, which Buildroot puts
  verbatim into the download URL (404s).
- **Drift-proof:** `tools/pengyos-server-toolset` gained image-wiring,
  starship-wiring, and under-zsh runtime tests (the profile sources cleanly and
  its idempotency guard fires on a double source); the gate gained
  `scripts/tests/test_server_comfort_shell.py` (layer symbols, recipe wiring,
  generated defconfigs, rc wiring, `sh -n`/`zsh -n` on the profile).

### Added (26.10.25) — Pengy arrives configured: the installer asks for its endpoint, and the image ships skills

An installed PengyOS has always *had* Pengy and never *known* Pengy: the agent
shipped with a blank config (local endpoint, no model), and `~/skills/` did not
exist, so the first chat was a stranger with no tools pointed at anything.

- **The install wizard has a Pengy page** — base URL, API key, model — in both
  front ends: a screen in the Desktop installer (`pengyos-install-gui`) and a
  page in the console installer (`pengyos-install-tui install`). It is
  **skippable by design**: Enter past it, and Pengy keeps the defaults the image
  ships. Plenty of people have no endpoint at install time, and an install that
  demands one is an install that lies.
- **The engine seeds the config.** `pengyos-install image` takes
  `--pengy-base-url` / `--pengy-api-key(-stdin)` / `--pengy-model` and writes
  `~/.config/pengy/settings.json` for the user it creates — mode 0600, owned by
  them, key on stdin so it never appears in argv. Only the four answered keys
  are written; Pengy merges its defaults over the rest.
- **The image ships a skills tree.** `/etc/skel/skills/` now carries
  `skill_index.md` plus two skills — `pengyos` (how this OS works, where
  everything lives, the four lanes for installing software) and `pengy` (what
  the agent is and how to drive it) — so every new user's `~/skills/` starts
  populated, from `useradd -m` like the rest of the skeleton.
- **The system message names the skills.** The default reads *"You are a helpful
  assistant named Pengy you have tools and skills. The current date is {date}
  and the user is {username} on host {hostname} which is {osinfo}. Always check
  ~/skills/skill_index.md before doing anything to see if a skill can help with
  the task."* PengyR's own default is the same sentence; the installer writes it
  explicitly so an image built against an older PengyR still introduces the
  agent to its skills on the first chat.

### Added (26.10.25) — Gamepads: the Desktop can now see its controllers and test them
- **A controller was invisible until a game opened it.** COSMIC Settings
  (epoch 1.9) has no page for gamepads, joysticks or any controller: checking a
  stick calibration, a dead button or a stuck trigger meant launching Steam and
  finding a title with a pad setup screen. The kernel drivers, `steam-devices`
  and GameMode were all in place since 26.10.x — US-DSK-4 accepts that
  "controllers are correct" — and nothing showed them.
- **`tools/pengyos-gamepads`** (*Gamepads*, MIT, libcosmic, host-built like
  Disks, in `scripts/build-cosmic.sh`'s app list): every `/dev/input` device
  with its kind, bus, `vendor:product` and capability summary, the game
  controllers headlining the list, and a live panel of the selected one —
  buttons light up, stick knobs follow, trigger/pedal/steering bars fill, the
  D-pad points, each axis prints its raw value and the extremes seen since it
  was selected, and every event is logged. A Rumble button sends a real
  `FF_RUMBLE` effect. `--list` / `--json` answer with no window (sysfs only, so
  over ssh too), `--selftest` animates a complete synthetic pad.
- **The permission gap that made this necessary was real, and is fixed.**
  udev gives every `/dev/input/event*` to group `input` at mode 0660; the image
  defined that group only as a side effect of the greeter's supplementary
  groups, so a desktop user could not read a controller at all (Steam reaches
  its pads through `steam-devices`' `TAG+="uaccess"` ACLs, which is why Steam
  never noticed). `input` is now an explicit row in `board/desktop/users.table`,
  the installer adds the owner (it was already in `USER_GROUPS`), and
  `merge-accounts` adds existing owners at the next boot.
- **Rumble goes through the pad's event node.** Force feedback is an evdev
  interface: upload a `FF_RUMBLE` effect (`EVIOCSFF`), start and stop it with
  `EV_FF` writes, erase it (`EVIOCRMFF`). The event node is already the
  `input` group's at 0660, and the pad drivers select `INPUT_FF_MEMLESS`, so
  the image needed nothing new for it. `joydev` is loaded at boot
  (`usr/lib/modules-load.d/pengyos-joydev.conf`) for the legacy
  `/dev/input/jsN` API older games read, and `90-pengyos-joystick.rules`
  gives that node the event nodes' group and mode instead of systemd's
  world-readable 0664.
- **Measured:** 25 unit tests with no display and no `/dev` (the ioctl numbers
  and `ff_effect` layout checked against `<linux/input.h>`; the classification
  of eleven device shapes — a mouse never reads as a joystick, a wheel is not
  drawn as a gamepad; the sysfs capability-bitmask round trip and its word
  order; the event decoder; the live state, axis normalisation over the device's
  own `EVIOCGABS` range and the D-pad folded from both of its axes; the panel
  layout; the modalias/bus parsing; the list and JSON formats). Live on
  behoserver: 18 event nodes, no controller attached, the audio jacks classified
  as Audio and the power buttons as Other, the headline line reading
  `no game controllers`. A pad attached under QEMU (`virtio-input-host`) is the
  next check; the panel is exercised with no hardware by `--selftest`.

### Added (26.10.25) — The rest of the everyday file types get their default apps

- **The archive fix was one instance of a class, so the whole overlay was
  audited.** Measured on behoweather (26.10.24) with the image's *own* resolvers
  (`xdg-mime`, `gio`) over ~150 everyday extensions, mapped to canonical types
  through the image's `shared-mime-info` `globs2`, and scored against the app set
  the Desktop image actually ships (COSMIC Files/Edit/Viewer/Player/Store, mdit,
  Pengy, Disks, Firefox — user-installed Flatpaks like VLC excluded, because they
  mask gaps a fresh image has). Four distinct causes turned up, all of them
  registration, not missing capability:
  - **`xdg-mime`/`xdg-open` match the type string exactly; `gio` does not.** gio
    walks shared-mime-info's inheritance tree, so a type with no row of its own
    still resolves through its super type — COSMIC Files' *Open with* found
    CosmicEdit for `.csv`, `.py`, `.css`, `.srt`, while `open data.csv` answered
    "no method available for opening". Every `text/plain` descendant is in this
    class, which is why the overlay's single `text/plain` row looked complete.
  - **COSMIC Player's `.desktop` declares video only** (its `Categories` say
    `AudioVideo`), so audio files had a handler only where the hand-maintained
    overlay happened to list one — and *Open with* never listed Player for audio.
    Same shape as the cosmic-files archive gap.
  - **Legacy vs canonical type names.** The overlay's icon row is `image/x-icon`;
    `shared-mime-info` maps `.ico` to `image/vnd.microsoft.icon`, which xdg-mime
    cannot match.
  - **Disks declares three types and nothing made it the default** — a downloaded
    `.iso`/`.img` had no handler, one commit after the app that writes them landed.
- **Landed:** 39 rows in the overlay's `mimeapps.list` (the `text/plain` family,
  disk images → Disks, the images Viewer decodes, the audio Player decodes) plus
  two `.desktop` patches in `cosmic-patches/`:
  `cosmic-player/0001-…-declare-the-audio-mime-types-cosmic-player-decodes.patch`
  (19 audio types the image's GStreamer plugins demux: ogg/vorbis/opus, isomp4,
  flac, wavparse, mpg123 + audioparsers, plugins-bad's aiff) and
  `cosmic-viewer/0001-…-declare-the-image-mime-types-cosmic-viewer-decodes.patch`
  (`dds`, `x-exr`, `x-tga`, `vnd.microsoft.icon` — decoders the Rust `image`
  crate enables through `default-formats`, which cosmic-viewer does not disable).
- **Measured, not asserted:** applying the overlay + both patches and rebuilding
  `mimeinfo.cache` resolves **38 previously unopenable extensions, with 0
  regressions** (the 6 archive rows in that count are the entry below). Every new
  row was checked with `xdg-mime query default` under the session's
  `XDG_DATA_DIRS`. `desktop-file-validate` reports the *same* findings on the
  patched `.desktop` files as on the pristine upstream ones — the two patches
  introduce none.
- **Deliberately left uncovered, with the reason.** `.docx/.xlsx/.pptx/.odt/
  .epub/.cbz/.jar` resolve today only because they are zip containers, so the
  only app available to point at is the file manager — extracting a document
  instead of reading it is worse than no default, and the real answer (LibreOffice
  / Evince) is the curated set, i.e. an operator ratification (spec Principle 8),
  not an agent's call. `.7z`, `.rar`, `.zst`, `.lz4`, `.lzip` have no decoder in
  the image; `.psd` and `.xcf` are not decodable by cosmic-viewer (the `image`
  crate's `psd` feature is not enabled); `.mid`/`.mod` need a synth and a module
  player, neither shipped; fonts, `.djvu`, `.torrent`, `.exe`/`.msi`/`.apk` have
  no app in the image at all. A row naming an app that cannot open the file is a
  worse bug than the gap it closes.

### Added (26.10.25) — Archives open: zip / tar / gzip / bzip2 / xz now have a default app

- **A downloaded `.zip`, `.tar.gz`, `.tar.bz2` or `.tar.xz` had nothing to open
  it.** Opening one from a browser's download row, from `open foo.zip`, or from
  any app outside COSMIC Files warned that no application handles that file type
  (`xdg-open`: "no method available for opening"). Two independent gaps, both
  measured on behoweather (26.10.24): the system `mimeapps.list` had **no
  archive rows at all**, and `mimeinfo.cache` had **no archive handler** —
  COSMIC Files' `.desktop` declared only `MimeType=inode/directory;`.
- **The capability was already in the image; only the wiring was missing.**
  COSMIC Files extracts zip, tar, gzip, bzip2 and xz itself (`src/archive.rs`,
  `SUPPORTED_ARCHIVE_TYPES`; `bzip2` and `lzma-rust2` are default features, so
  the shipped binary has them), and a double-click *inside* COSMIC Files already
  routes a supported archive to *Extract Here / Extract To* — it never asks
  xdg-open. So the fix is registration, not a new app:
  `cosmic-patches/cosmic-files/0001-declare-the-archive-mime-types-cosmic-files-opens.patch`
  declares the nine types it supports (so *Open with* lists it and
  `update-desktop-database` indexes it), and the overlay's `mimeapps.list` makes
  it the system default for them. Verified with a user-level `mimeapps.list`:
  `xdg-mime query default application/zip` (and tar, x-compressed-tar, bzip2,
  xz) resolves to `com.system76.CosmicFiles.desktop`.
- **Not covered, deliberately:** `.7z` and `.rar` have no handler — cosmic-files
  does not read them and the image ships no `p7zip`/`unrar`. A GUI that *browses
  into* an archive, creates archives of its own, and covers 7z/rar is File Roller
  (`org.gnome.FileRoller`), which is already the human-ratified `archive` entry
  in `tools/pengyos-desktop-curation/curated.toml` — see the note below.
- **The curated default-app set is not wired into any build.**
  `pengyos-desktop-curation` emits a `mimeapps.list` from `mime-integration.toml`
  (whose `archive` entry is File Roller with zip/gzip/tar/bzip2), but nothing in
  `buildroot-external/` consumes it, no Flatpak is installed at first boot
  (`pengyos-flatpak-setup.sh` only adds the Flathub remote + appstream), and the
  set's GNOME apps (Files, Text Editor, Evince, File Roller) are not the apps the
  Desktop image ships (COSMIC Files/Edit/Viewer/Player). The overlay's
  `mimeapps.list` is hand-maintained, which is why it had image/text/video rows
  and no archive rows. Ratifying the curated set against the shipped app set is
  an operator decision (spec Principle 8), not an agent one.

### Added (26.10.25) — Disks: format USB sticks and memory cards, and write disk images to them

- **Nothing graphical could format a drive.** The Desktop had UDisks2,
  polkit and every mkfs tool (FAT, exFAT, NTFS, ext4), but COSMIC Files only
  mounts and ejects, and COSMIC has no Disks app; formatting a stick or making
  an installer stick from a running PengyOS needed `parted`/`mkfs`/`dd` in a
  terminal. New app **Disks** (`tools/pengyos-disks`, libcosmic, our own, MIT):
  Format… (one partition, FAT32 / exFAT / NTFS / ext4, a name), Write image…
  (`.img`/`.iso`, or the `.img.xz` the download page publishes, unpacked on the
  fly, with progress and Stop), and Eject. It is in the App Library and is
  offered by *Open with* for disk images. Only removable drives are listed;
  drives the system has mounted (such as the live stick), active swap and
  write-protected cards are locked. All work goes through UDisks2; no polkit
  rule was added: formatting and ejecting need no password (UDisks' policy for
  the active user), writing an image asks for the administrator's password.
- **exFAT labels could not be set at all.** glibc's UTF-16 converter is a gconv
  module and the Desktop image shipped none, so `iconv_open("UTF-16LE", …)`
  failed; libblockdev's exFAT label check converts to UTF-16, so UDisks refused
  every exFAT name ("must be a valid UTF-8 string") — after it had already
  rewritten the partition table. The desktop layer now copies glibc's Unicode
  gconv modules (UTF-16, UTF-32, UTF-7, UNICODE; 92 KB; not the 8.3 MB of
  legacy codepages). Found testing Disks.

### Added: realtime scheduling, location, a virtual camera; fixed: rootful containers had no network (persona audit, 26.10.23)

An audit of the Desktop against a mixed household (gamer, developer, audio,
photo/video, streamer, power user, a grandparent who prints PDFs) for services
that apps expect the OS to provide.

- **The Realtime portal had nothing behind it.** xdg-desktop-portal offered
  `org.freedesktop.portal.Realtime` and forwarded every request to RealtimeKit,
  which the image did not ship ("Failed to load RealtimeKit property" at every
  session start). Flatpak audio workstations, games, voice chat and PipeWire
  inside a sandbox ran without realtime threads. New recipe `package/rtkit`
  (0.13, D-Bus-activated, `rtkit` user).
- **There was no Location portal at all.** xdg-desktop-portal compiles it in
  only against libgeoclue, and the meson option was `auto`. Maps, weather apps,
  browsers and COSMIC Settings' sunset-based dark mode ("A portal frontend
  implementing org.freedesktop.portal.Location was not found") had no
  location. New recipe `package/geoclue` (2.8.2), with Wi-Fi lookups in
  BeaconDB (upstream's default since Mozilla Location Service closed; only
  when an app asks and the portal has allowed it; no data submission) and
  ModemManager's GPS/cell sources. `xdg-desktop-portal` is now built with
  `-Dgeoclue=enabled`. Geoclue's demo agent autostarts with the session so
  clients don't wait 5 s for one. Two more things stood between an app and a
  location, both found by booting it:
  - The portal still answered "Location services disabled". Its Lockdown
    backend (xdg-desktop-portal-gtk) reads GNOME's
    `org.gnome.system.location enabled`, which defaults to false; GNOME's
    Privacy page flips it, but COSMIC has no such switch. A GSettings override
    (`board/desktop/gsettings/`, installed into staging by `external.mk` so
    Buildroot's schema compile picks it up) turns it on. Each Flatpak app is
    still asked once.
  - **No GIO TLS backend.** Without glib-networking, every libsoup/GIO client
    failed HTTPS with "TLS support is not available": geoclue's lookups, and
    gvfs's dav/http backends (COSMIC Files' `davs://`, e.g. Nextcloud). The
    Desktop now ships glib-networking.
- **OBS's virtual camera could not start.** It needs the v4l2loopback kernel
  module, which a Flatpak cannot bring. Desktop now builds it; OBS loads it on
  demand, with OBS's own options set in
  `/usr/lib/modprobe.d/60-pengyos-v4l2loopback.conf`.
- **Rootful podman containers had no network (Server and Desktop).** The
  firewall's input chain dropped DNS queries to aardvark-dns on the podman
  bridge, and its forward chain (policy drop) dropped container traffic and
  ports published with `-p`, whatever netavark's own table accepted. On top of
  that, `nftables.conf` began with `flush ruleset` and the unit stopped with it,
  so reloading or restarting the firewall deleted netavark's table and cut off
  every running container. The ruleset now replaces only `table inet pengyos`.
  It accepts input from `podman*` bridges, and forwarded traffic that is
  established, from a podman bridge, or DNATed (a published port). The unit
  stops by deleting only our table and gained `ExecReload`. On Core/Server a
  second cause sat underneath: the wired `.network` matched `Type=ether`,
  which includes podman's host-side veth. networkd took that veth over (DHCP,
  per-link forwarding off), so containers had no route out even with the
  firewall open. The match now adds `Kind=!*`, physical NICs only, as
  systemd's own `89-ethernet.network.example` does. That also keeps it off
  bonds and VLANs. Verified in QEMU: container egress works, and a port
  published with `-p` answers from outside through an nftables reload and a
  restart. Rootless podman (pasta) was never affected.

### Changed: a desktop firewall, icon panel buttons, click-to-open notifications, mdit for Markdown

- **The Desktop firewall opens ports above 1024**, as Fedora Workstation's zone
  does. The Desktop had inherited the Server's default-deny, so Steam Remote
  Play and LAN games, Minecraft "Open to LAN", LocalSend, KDE Connect and
  Syncthing's direct connections failed silently. Privileged ports stay closed
  except ssh. `/etc/nftables.conf` now includes
  `/usr/lib/pengyos/nftables.d/input-*.nft`; the Desktop ships
  `input-desktop.nft` and the Server ships none.
- **Workspaces and Applications on the top panel are icons**, not COSMIC's
  default text (`/usr/share/cosmic/com.system76.CosmicPanelButton/v1/configs`).
  This is a deliberate divergence from Pop!_OS.
- **Clicking a notification opens the app it came from** when the notification
  offers no action. COSMIC only dismissed it; GNOME (Ubuntu, Fedora) opens the
  app named in the desktop-entry hint. New cosmic-notifications patch `0002-…`.
- **Markdown files open in mdit** by default, with COSMIC Edit as the fallback.
  mdit is not pinned in the dock.

### Fixed: Logitech mice and other level-only batteries showed 0% (found on behoweather, 26.10.23)

- Settings → Power listed a Logitech G305 with 0% and a "missing battery"
  icon, though the kernel reported `capacity_level=Full`. Buildroot 2026.08
  pins UPower 0.99.19 against libgudev 238, which already strips the trailing
  newline from sysfs values. UPower then chopped the last character as well
  ("Ful"), matched no level, and never updated the device. Every peripheral
  that reports a level rather than a percentage was affected (most Logitech
  HID++ mice and keyboards, many game controllers). Carried as upstream commit
  6bfe66a (in UPower 1.90.1): `patches/upower/0.99.19/`, ledger entry in
  `divergence.toml`. Verified on behoweather: battery-level full, 100%, shown
  in Settings.

### Added: mdit, the Markdown editor

- **mdit** ([patw/mdit](https://github.com/patw/mdit), MIT) ships in the
  Desktop: a Qt6 Widgets Markdown editor with a live preview and HTML/PDF
  export, themed by cutecosmic. New recipe `package/mdit` (0.1.2, from the
  release tag). Qt6 PrintSupport is now built for its PDF export.

### Fixed: logout killed ssh users' tmux, a Store catalogue that never refreshed, a theme parse error (found on behoweather, 26.10.23)

- **Ending a login session killed everything the user had left running.**
  Buildroot builds systemd with meson's `default-kill-user-processes=true`, so
  logind reported `KillUserProcesses=yes`: a tmux, screen or `nohup` job
  started over ssh died with the connection. That hit Server users the most.
  A core drop-in (`/usr/lib/systemd/logind.conf.d/50-pengyos-keep-user-processes.conf`)
  sets `no`, as Fedora, Debian and Arch ship it.
- **The COSMIC Store never refreshed a system-wide Flathub's catalogue.** Its
  hourly appstream refresh passed the display id `"flathub (system)"` as the
  remote name ("Remote … not found"), so new apps and descriptions never
  appeared until a `flatpak update`. behoweather's copy was 4 days old.
  cosmic-store now carries a patch
  (`cosmic-patches/cosmic-store/0001-…`; still unfixed upstream).
- **Settings logged "1:1: Expected identifier" on every start.**
  cosmic-settings' own `default_schema` ships `CosmicTheme.Dark.Builder/v2/palette`
  without its `Dark(…)` variant, so the dark builder palette never loaded and
  fell back to the built-in default. `theme-defaults/` now carries a corrected
  copy.

### Fixed: no CPU microcode, whole classes of hardware without drivers, COSMIC features that did nothing (found on behoweather, 26.10.22)

The 26.10.22 hardware check (`pengyos-oct11-issues.md`) and a sweep of the
families around each finding. Most of these were silent: the machine worked,
and the feature was simply not there.

- **No edition shipped CPU microcode.** behoweather's N100 ran its factory
  revision (0xe; Intel's 20260812 release has 0x21): "Running old microcode",
  "Register File Data Sampling: Vulnerable: No microcode". Intel
  (`intel-microcode`) and AMD (`amd-ucode`) microcode is now built into the
  kernel (`CONFIG_EXTRA_FIRMWARE`, set by `external.mk`), and the early loader
  applies it. It rides inside `bzImage`, so existing installs get it from a normal
  update. No grub.cfg or updater change.
- **Hardware outside the fleet had no driver.** The kernel config grew one owned
  machine at a time. Added (desktop fragment): `xe` (Lunar/Panther Lake, Arc
  B-series: no GPU acceleration before), Intel Wi-Fi 7's MLD op mode, MediaTek
  MT7925, Qualcomm ath12k and more rtw89 parts (+ firmware), the AMD/Intel PMC
  drivers (s2idle never reached deep sleep: battery drain in suspend),
  intel-hid/vbtn (power button and hotkeys on many Intel laptops), ThinkPad/
  IdeaPad/ASUS/HP/Dell/Acer platform drivers, the CS35L41/CS35L56/TAS2781 speaker
  amplifiers (silent speakers) with their tuning firmware, the Ryzen 7040+ digital
  mic (ACP "PS"), Wacom/Microsoft/Lenovo/ASUS/Apple/Elan HID and RMI4/Elan
  touchpads, sensor hubs, VirtualBox/VMware/Hyper-V graphics, Bluetooth PAN.
  Core: the Intel IOMMU on by default (AMD's already was), Yama, Landlock and
  WireGuard (`wireguard-tools` and NetworkManager's WireGuard shipped without the
  kernel module).
- **QEMU + KVM on Server and Desktop.** `qemu-system-x86_64` with KVM, TCG
  fallback, SeaBIOS/edk2 guest firmware and `qemu-img`; vhost, VFIO and macvtap in
  the kernel; an SDL/OpenGL window on the Desktop.
- **Programs COSMIC runs by name were missing.** Every `Command::new("…")` in the
  pinned COSMIC sources was checked against the image:
  - `cosmic-osk` was never built, but cosmic-session started it at every login and
    the panel's OSK applet toggled nothing. Now built (`cosmic-components.tsv`).
  - no `rfkill`: Bluetooth couldn't come back after airplane mode.
  - no `pactl`: Mono Audio didn't reach PulseAudio clients (every Flatpak browser,
    Discord, Spotify), and virtual sinks couldn't be made the default. PulseAudio
    is now built client-only (no daemon to fight `pipewire-pulse`).
  - no `qalc`: the launcher's calculator did nothing (new `libqalculate` recipe).
  - no `locale`, and only `en_US.UTF-8`: Settings → Region & Language listed no
    languages at all. ~50 UTF-8 locales now, the `locale` binary, and the X11
    Compose data for all of them.
  - no `xrdb` (X11 apps' cursor theme and size) and no `notify-send` (new
    `libnotify` recipe).
  - Not done: Orca, the screen reader the greeter's accessibility toggle starts.
    It needs GObject-introspection and a speech stack, which means rebuilding
    most of the desktop. Tracked as a known gap.
- **GameMode did nothing.** Its polkit actions are allowed only for group
  `gamemode`, which no image created (no `systemd-sysusers`). The group exists
  now and the installer adds the user. `merge-accounts` adds existing owners
  once to any group later appended to `/usr/lib/pengyos/owner-groups`, which also
  fixes `pipewire` membership for machines installed before that group existed.
  Groups `clock` (udev) and `power` (thermald's D-Bus policy) are defined, ending
  two boot-log warnings, and `udevadm verify` passes again.
- **App updates were never announced.** COSMIC Store checks for Flatpak updates
  only while it is open, and never notifies. The PengyOS Updates notifier now
  asks Flatpak after login and every 6 hours, and announces new app updates with
  a link to the Store (pengyos-updates 0.3.0).
- **`vm.max_map_count` was 65530**, which crashes Steam/Proton titles and is
  below Elasticsearch's minimum. Now 1048576 (every edition). The Desktop also
  allows 8192 inotify instances (the other half of 26.10.20's watcher fix).
- **Two mDNS stacks.** 26.10.20's `MulticastDNS=resolve` stopped the hostname
  conflict, but resolved still bound :5353 next to avahi ("Detected another
  IPv4 mDNS stack"), and nsswitch asked resolved first, so `mdns4_minimal` never
  ran. resolved's mDNS is off, and `hosts:` asks avahi for `.local` first
  (Fedora's order).
- **Config nothing read.** `tools/pengyos-desktop-net` emitted
  NetworkManager keys that don't exist (`auth-agent=`, `[device] devices=*`), a
  `wpa_supplicant.conf` with a placeholder network, COSMIC panel/settings TOML
  that COSMIC never reads, and `/wifi-firmware.txt` at the filesystem root. The
  tool is retired, and only a valid `NetworkManager.conf` remains.
- Smaller: `xfs_scrub_all.timer` disabled (no PengyOS partition is XFS),
  `/etc/bluetooth` gets the 0555 its unit declares (a warning at every boot), and
  `/etc/pam.d/login` no longer names `pam_selinux`/`pam_console`, which the image
  doesn't have (an error-level PAM log line at every console login).

### Fixed: an inert amdgpu power rule and two boot-log warnings (found on behoweather, 26.10.20)

- **The amdgpu runtime-PM udev rule never did anything.** udev rejected it at
  every boot (`60-pengyos-amdgpu-runtime-pm.rules:15 Invalid key/value pair`)
  because a value was unquoted. Two other mistakes would have kept it inert
  after that: it set `device/runtime_power/*`, which doesn't exist (the
  attributes are `device/power/{autosuspend_delay_ms,control}`), and it matched
  `DRIVER=="amdgpu"` on the DRM card node, which has no driver. It now matches
  the PCI parent with `DRIVERS==`, and `udevadm verify` passes.
- **`pengyos-server.target` named itself in `Before=`.** systemd dropped the
  dependency and warned three times per boot. The line is gone.
- **`cups-browsed.service` was installed 0755.** systemd warned that it "is
  marked executable" three times per boot. The Desktop post-build now sets it
  to 0644.

### Fixed: two NTP clients, mDNS name conflict, low inotify limit, theme load errors (found on behoweather, 26.10.19)

- **chrony and systemd-timesyncd both ran, on every edition.** Buildroot builds
  timesyncd by default, and nothing turned it off next to the core layer's chrony.
  chronyd logged `System clock interference detected` every few minutes. The core
  layer now drops timesyncd (SPEC already chose chrony). A `ntp-units.d` entry
  points systemd-timedated at `chrony.service`, so `timedatectl set-ntp` and the
  automatic-time switch in COSMIC Settings still work.
- **avahi renamed the Desktop `<host>-2`…`-4` on every boot.** No other device
  was using the name. systemd is built with `default-mdns=yes`, so resolved also
  published the hostname on :5353, and avahi conflicted with it. The Desktop now
  ships `MulticastDNS=resolve`: resolved still looks up `.local` names
  (nsswitch asks it first), but avahi is the only thing that advertises the
  hostname.
- **VS Code opened with "Unable to watch for file changes".** The kernel sizes
  `fs.inotify.max_user_watches` from RAM (137830 on 14 GB). The Desktop now sets
  524288 in `/usr/lib/sysctl.d/60-pengyos-inotify.conf`.
- **xdg-desktop-portal-cosmic logged `error loading system light theme`.** This
  was not a missing variant. The shipped `CosmicTheme.{Light,Dark}/v2` had no
  `list_button` or `frosted_maximized_apps`, keys the pinned libcosmic reads (the
  cosmic-settings default schema doesn't have them either). Without them,
  `list_button` fell back to stock colours instead of the PengyOS accent. Both
  keys are now in `theme-defaults/`. `list_button` was computed with the pinned
  libcosmic from the same builder input, which reproduces the shipped
  `link_button` and `accent_button` byte for byte.

The NTP, mDNS and sysctl changes were checked on behoweather with `/etc` drop-ins
(since removed): avahi kept `behoweather.local` with no conflict and `.local`
lookups still resolved. `set-ntp false/true` stopped and started chrony, which
synchronised. The watch limit read 524288.

### Fixed: three silent fallbacks on the Desktop (found on behoweather, 26.10.18)

- **`fwupd-refresh.service` failed every time its timer fired** (`217/USER`): the
  unit runs as `fwupd-refresh`, which upstream creates through `sysusers.d`, and the
  image has no `systemd-sysusers`. The user is now in `board/desktop/users.table`.
- **flatpak-portal rejected `pengyos-background.portal` on every boot** (`Key file
  does not have key "UseIn"`). xdg-desktop-portal routes Background through
  `portals.conf` and kept working; the descriptor now says `UseIn=COSMIC`, like
  `oo7-portal.portal`.
- **PipeWire could not read `.flatpak-info`** (`parsing failed: Operation not
  supported`). Buildroot builds it with `-Dflatpak=disabled`, which compiles the
  parser out. Sandboxed clients were still restricted, but had no app id, and
  apps granted all devices never got the Manager role. `external.mk` now enables
  it when flatpak is in the image.

Each fix was checked on behoweather against the stock 26.10.18 files, with bind mounts:
`fwupdmgr refresh` succeeded as the user, flatpak-portal loaded the descriptor without
the error, and a Flatpak pulse client gained `pipewire.access.portal.app_id`.

### Fixed: Firefox, Chrome and VS Code had a close button only (found on behoweather, 26.10.17)

The three are Flatpaks that draw their own titlebar, and a sandboxed GTK app reads
which buttons to draw from `org.gnome.desktop.wm.preferences button-layout`, through
the **Settings portal**. `cosmic-settings-daemon` writes that key
(`:minimize,maximize,close`) and it was set on the host, but no portal served it:
COSMIC's backend answers only `org.freedesktop.appearance`, and we built
`xdg-desktop-portal-gtk` with `-Dsettings=disabled`. GTK then falls back to its
built-in `menu:close`, the close-only frame. Pop!_OS, and Ubuntu through
`xdg-desktop-portal-gnome`, ship a backend that serves the `org.gnome.*` keys.

`xdg-desktop-portal-gtk` is now built with Settings enabled, as Pop!_OS ships it
(it selects fontconfig and gsettings-desktop-schemas, both already in the image).
The 26.10.18 workaround is reverted: the `force_ssd_app_ids` cosmic-comp patch, its
shipped allowlist, its test, and the `cosmic-comp-force-ssd-app-ids` divergence. It
fixed Firefox only, by drawing a second, COSMIC titlebar above Firefox's own, and it
could not reach Chrome or VS Code. The Super+D → Minimize binding it added goes with it.

**Proven on behoweather** with the rebuilt portal bind-mounted over the 26.10.18 one:
the portal's `Read org.gnome.desktop.wm.preferences button-layout` returns
`:minimize,maximize,close`, and Firefox, Chrome and VS Code each draw minimize,
maximize and close in their own titlebar (Firefox's tab list stays to their left),
with a single titlebar each.

### Fixed: the COSMIC tray had no app icons (found on behoweather, 26.10.14)

Discord was running, SyncThingy was installed, and the panel's status area showed
nothing for either — no badge, no click-through menu. The panel said why:

```
com.system76.CosmicAppletStatusArea: Failed to start status notifier watcher:
    org.freedesktop.systemd1.NoSuchUnit: Unit com.system76.CosmicStatusNotifierWatcher.service not found.
com.system76.CosmicAppletStatusArea: Failed to register status notifier host:
    org.freedesktop.DBus.Error.ServiceUnknown: The name org.kde.StatusNotifierWatcher was not provided by any .service files
```

The tray is a StatusNotifierItem **host**: apps (Discord, Steam, SyncThingy — both
flatpaks carry `org.kde.StatusNotifierWatcher=talk`) register an item with a
watcher on the session bus, and `cosmic-applet-status-area` paints the ones it
finds. Upstream's `_install_status_notifier_watcher` installs **two** files: the
dbus activation file under `/usr/share/dbus-1/services/`, and the systemd **user
unit** that file names in its `SystemdService=` key, under
`/usr/lib/systemd/user/`. The post-build installed only the first.

That half is not enough here, and the reason is the bus: the session bus is
`dbus-daemon --session --address=systemd: --systemd-activation`, so activation is
answered by **systemd --user**, which resolves `SystemdService=` as a *unit* in
its unit search paths. A file under `/usr/share/dbus-1/services` is a pointer to
a unit, not a unit. With no unit, activation fails, no watcher process ever
starts, no host registers, and every tray icon is silently absent — while the
image looks complete and the build passes.

`post-build.sh` now installs both, from upstream's own `.service.in` templates
(the unit is `Type=dbus`/`BusName=…`, static: dbus starts it on demand).

**Why the 2026-09-30 fix didn't catch this:** that fix answered the journal
message of the time — "was not provided by any .service files" — by installing
the `.service` file. The symptom moved from "no watcher name on the bus" to
"unit not found", and nothing checked the pair. So the class is now checked, not
just this instance: `buildroot-external/board/common/check-dbus-units.py` runs at
the end of the Desktop post-build and fails the build if **any** dbus-activated
service (session *or* system bus) names a unit the image doesn't ship. Run
against behoweather's live tree it reports `36 dbus-activated service(s)
checked` and exactly one finding — this one. 10 tests in
`scripts/tests/test_dbus_activated_units.py` drive it with a fixture tree,
including the positive control (a complete pair passes and *says* what it
checked) and the negative control (the shipped-pointer-only case fails and names
the unit).

**Verified live on behoweather** (Tier 1, before any rebuild): the unit dropped
into `~/.config/systemd/user/`, `systemctl --user start` brought the watcher up
(`Acquired bus name: org.kde.StatusNotifierWatcher`), the panel registered as a
host (`IsStatusNotifierHostRegistered = true`), SyncThingy appeared in the panel
tray within seconds of starting. Discord needs one restart to register — it had
already tried, and failed, before any host existed.

**Why nothing caught it the first time:** the 2026-09-30 "no tray icons" fix
answered the journal message it had — "was not provided by any .service files" —
by installing the `.service` file. The symptom moved from "no watcher name on the
bus" to "unit not found", and nothing checked the pair. A half-fix that only
changes the error text is not a fix.

**What the new check found on its first real run — and what it got wrong.** Run
against a built Desktop tree it reported 36 dbus-activated services and 7
findings, six of which were false positives: `dbus-org.bluez.service`,
`…Avahi`, `…ModemManager1`, `…nm_dispatcher`, `…resolve1`, `…timesync1` have no
unit file in `target/` because Buildroot's `SYSTEMD_PRESET_ALL` hook runs while
assembling the rootfs *image*, and systemd creates the `dbus-<BusName>.service`
alias there, not in `target/`. Confirmed on behoweather: all 8 such aliases point
at a unit carrying the matching `BusName` (bluetooth=org.bluez,
avahi-daemon=org.freedesktop.Avahi, …, and systemd spells `_` as `-`). The check
now resolves an alias against the `BusName=` of every unit the image ships, with
a test for each direction — an alias with no unit behind it still fails.

**And it caught a second, different defect in itself:** the commit that added it
rewrote `board/desktop/post-build.sh` and dropped its `100755`, so the build host
died at `target-finalize` with `Permission denied` — the third time that file has
lost its +x. `scripts/pengyos_gate.py` now checks the git index mode of every
script Buildroot declares in `BR2_ROOTFS_POST_BUILD_SCRIPT` /
`BR2_ROOTFS_POST_IMAGE_SCRIPT` (sourced files like `image-ids.sh` and
`/etc/profile.d/*` are deliberately not in the set — 0644 is right for them).

### Fixed: the live desktop image stopped at a login screen (found on 26.10.15)

Found on behotv booting the 26.10.15 validation image: `pengyos-desktop-x86_64.img`
came up at the COSMIC greeter and asked for a password, instead of logging in and
showing the desktop. It is not a driver issue and it is not new — it has been true of
every plain live desktop image.

`greetd-config` decides whether to add an automatic session, and it decided from the
**`PENGYOS-PAYLOAD` partition label** — a partition only the *installer* stick has.
That label answers "the installer is available", not "this boot is live", and the two
are different facts. The Server and Core console gettys already ask the right question
(`agetty-autologin`: an installed system boots with `pengyos.data=` on the kernel line,
a live image does not); the Desktop was the one place using the wrong proxy.

Now the Desktop uses the same test. A live boot logs root in; an installed system shows
the greeter, and `pengyos-autologin on USER` remains the opt-in. 8 tests drive both
branches, including the negative controls (installed never autologs root, a
non-existent account is refused), and they fail if the payload label comes back.

**Why nothing caught it:** `scripts/release.sh` session-checks only the *installer*
image, because `pengyos-qemu-verify desktop` requires `pengyos-install` — a process the
plain image has no payload to run. So the image a person actually boots was checked by a
line whose only assertions are "reached a login prompt" and "no kernel panic". A login
prompt passes that. `pengyos-qemu-verify` 0.6.0 adds `desktop --no-installer`, and
`release.sh` now session-checks **both** desktop images. Reproduced before the fix and
verified after: the plain image failed with `cosmic-panel-running FAIL` (greeter on
screen), and now passes 4/4 reaching the COSMIC session.

### Fixed: the same live image had no audio (found on 26.10.15)

Found on the same behotv boot as the login-screen defect above: COSMIC's Sound
settings listed **no device profiles** and the box played nothing over HDMI (the TV,
which works on that machine under Ubuntu). The four `10-pengyos-live-root.conf`
drop-ins (pipewire / pipewire-pulse, service and socket) let root's PipeWire run on a
live boot, and they gated that on the **`PENGYOS-PAYLOAD` partition label** — the same
wrong proxy, failing the same way. The plain live image has no payload, so
`ConditionPathExists` never held, PipeWire and WirePlumber were skipped
(`no trigger condition checks were met`), and root's session had no sound server at
all — hence no sinks and no profiles to show. Starting PipeWire by hand on the box
brought the NVIDIA HDMI sink straight up (`GA104 … Digital Stereo (HDMI)`,
`api.alsa.use-acp=true`) and a tone reached `card0/pcm3p`; the driver, codec, ELD and
ACP profile were all fine. The drop-ins now use
`ConditionKernelCommandLine=|!pengyos.data`, the same kernel-line test `greetd-config`
and `agetty-autologin` use (the Server update units already spell it
`ConditionKernelCommandLine=pengyos.data`). Note `ConditionKernelCommandLine=` matches
a whole word or a `word=value` pair, which is why the argument is `pengyos.data`, not
`pengyos.data=`. Positive/negative control on the box: with the kernel-line condition
`systemctl --user start pipewire` goes **active**; with the payload condition it is
**skipped**. `scripts/tests/test_pipewire_live_root.py` guards the shape and the
matching rule.

### NVIDIA driver: 595.104.02 -> 610.57.04 (merged; proven on behotv)

`nvidia-open` moves from the 595 production branch to NVIDIA's 610 feature branch.
595.104.02 was already the newest release on the production branch, so the only way to
move was onto a feature branch - which is an operator's call, and is why this went
through a branch, a QEMU validation build, and a real-hardware boot rather than the
nightly loop (`nvidia-open` is report-only to it: `guards.DENIED`).

Checked against the 610.57.04 `.run` (463,025,450 bytes, sha256
`b2e935c66b83bb00c0c857bc8e0ee0fd52de9286b40c9cc1eec29a7ce7eb116d`), extracted and
compared with what the recipe installs: every versioned library `NVIDIA_OPEN_LIBS` names
is present, and the side-versions the recipe hardcodes instead of deriving -
`libnvidia-egl-gbm.so.1.1.3`, `libnvidia-egl-wayland.so.1.1.20`,
`libnvidia-egl-wayland2.so.1.0.1`, `libnvidia-egl-xcb.so.1.0.5` and `...-xlib.so.1.0.5`,
`libnvidia-nvvm70.so.4` - are unchanged from 595. `LICENSE` is byte-identical. So the
bump is the version and the hash, not a rewrite of the install list.

Proven on behotv (RTX 3070) 2026-10-08, booting the 26.10.15 validation build: NVRM
610.57.04 built by our gcc 15.3.0 against kernel 7.2.5; `nvidia`, `nvidia-modeset`,
`nvidia-drm` and `nvidia-uvm` all loaded; GSP firmware present for 610 only;
`nvidia-drm` is the display (card1, DP-1/2/3 + HDMI-A-1/2); and `nvidia-smi` lists
COSMIC processes on the GPU (`cosmic-app-library`, `cosmic-files-applet`,
`xdg-desktop-portal-cosmic`, `cosmic-term`). No failed units.


### Docs: the README became the front page (2026-10-07)

`README.md` was rewritten for the person deciding whether to try the OS: what each
edition actually is, how to install it, what's different here, and what isn't ready
yet. The design record it carried moved, intact, to **`docs/principles.md`** (new):
the ten principles, the component selection rubric, the
OBSERVE → PROPOSE → BUILD → VERIFY → RATIFY loop, the failure-modes table and the
stack-down summary. The build / QEMU / flash recipe went into `CONTRIBUTING.md`
("Setting up a development machine"), where the build half already lived. Repointed
to the new homes: `SPEC.md` §5 (the rubric link), `docs/stack-down-replace.md` (the
failure-modes citation), and the doc maps in `CONTRIBUTING.md`, `docs/README.md` and
`CLAUDE.md`. One stale claim went with it: the README said the NVIDIA editions had
never been booted on an NVIDIA machine. **Desktop NVIDIA has** — first metal boot at
26.10.7, an RTX 3060 Ti with two 1440p monitors, the fix being the Desktop board's
`60-pengyos-amdgpu.conf` stubbing `nvidia*` to `/bin/true` (see "Fixed (26.10.7)").
Server NVIDIA is still QEMU-only.

### Fixed — the download page offered testing images
`scripts/release.sh --publish` runs `download-publish` for every release, testing
included, and the download page listed whatever version was newest, so a testing
build became the image new users installed before anyone had confirmed it on real
hardware. It also listed only that newest version's images: 26.10.13 was published
for the two Desktops alone, which took Server, Server NVIDIA and Core off the page.
The page now lists, per edition, the newest version promoted to **stable**, and
`update-promote` regenerates it (`pengyos-release` 0.10.0). Testing images are still
compressed and signed at publish time, from the build that was boot-checked, and
wait unlisted in `download/<version>/` until promotion.

Editions can now show different builds, so each card leads with the release line
(`26.10`) and gives the build as small print. Policy (CONTRIBUTING.md,
"Versioning"): a patch build ships only the editions it changes, and each month's
first release ships all of them, so the editions always share a release line.

### Fixed (26.10.13) — COSMIC Files drew a second copy of its view on the desktop
`cosmic-files` (the file manager) and `cosmic-files-applet` (the desktop) are one
cargo workspace, and the applet depends on the app crate with the `desktop-applet`
feature. The host build built the component with `cargo build --release
--workspace`, so cargo **feature-unified** `desktop-applet` onto the `cosmic-files`
*app* binary too. The app therefore also ran the applet's output-event handler and
created a full-screen `Layer::Bottom`, all-edges-anchored layer surface showing
`~/Desktop`: opening Files drew a second, interactive copy of the file view on the
desktop wallpaper (over the real window, behind everything), and it followed the app
across workspaces. Reported from behoweather (26.10.11); reproduced in QEMU on
26.10.12 (virtio-gpu-gl + SDL/GL under Xvfb, QMP-injected input) and root-caused by
building the app and applet together vs. separately. The component is now built as
**two cargo invocations** — `-p cosmic-files` then `-p cosmic-files-applet`
(`scripts/cosmic-components.tsv`) — and `scripts/build-cosmic.sh` fails the build if
the app binary carries the applet code; `scripts/tests/test_cosmic_files_build.py`
guards the TSV in the gate.

### Fixed (26.10.11) — pengyos-alsa-unity.service was dead in 26.10.10 (script shipped non-executable)
26.10.10 shipped `/usr/libexec/pengyos/alsa-unity` as `0644`: an edit dropped the
`+x` that `afcefef8` had set, and the rootfs overlay is copied with `rsync -a`, so
the mode went straight into the image. `pengyos-alsa-unity.service` then failed at
boot with `203/EXEC` ("Unable to locate executable ... Permission denied"). Audio
was unaffected on the N100 (stock ACP makes the service redundant), but the laptop
unity-gain fix it exists for was not being applied. The mode is restored, and the
gate now fails if a unit `ExecStart` resolves to a non-executable overlay file.

### Fixed (26.10.10) — HDMI audio: drop the split-mode WirePlumber rule, inherit stock ACP
`51-alsa-ucm.conf` set `api.alsa.use-acp = false` for PCI cards, so every ALSA
PCM became a sink of its own. On the N100 (one HDA card: ALC897 + Intel HDMI)
that split-mode HDMI sink — `api.alsa.path=hw:0,3`, 64 channels, `generic-mix` —
was **silent**, while `aplay -D hw:0,3` on the same PCM was audible, and a full
state diff between the working (ACP) and broken (split) configs was 5 lines, all
PipeWire node properties. Removed the override; WirePlumber now uses stock ACP,
as Ubuntu/Fedora/Pop!_OS ship. On a single-codec card ACP defaults to analog
(priority 6565 > 5900, and the ALC897 line-out has no jack-detect), so HDMI is a
**selectable profile**: pick `Digital Stereo (HDMI)` in Settings → Sound →
Device profiles. `alsa-ucm-conf` stays (ACP reads it); `pengyos-alsa-unity.service`
stays pending a laptop re-measure. Investigation: `docs/hdmi-audio-problems.md`.

### Desktop: 20 new Pengy wallpapers, and Cosmic Pengy redrawn (2026-10-06)
Twenty backgrounds — four seasons, seven North American holidays, nine Pengy
adventures — at 2720×1530 exact 16:9, each anchored on COSMIC's own accent
swatches read out of libcosmic `cosmic-theme/src/model/light.ron`. JPEG q92
4:4:4: 18 MB for the set rather than 93 MB as PNG. Chroma subsampling is the
decision that matters for this line art — 4:2:0 visibly softens thin bright
outlines over dark fills, so 4:4:4 it is.

`cosmic-pengy-16x9.png` is replaced by a redrawn `cosmic-pengy-16x9.jpg` in the
same style; the original was 1344×768, i.e. 7:4, not 16:9 despite its name. The
old name survives as a **symlink** to the new file: existing installs carry a
user-level `CosmicBackground` record pinning the old absolute path (behoweather
does; behobasement does not), and deleting it would leave those machines with a
blank desktop after an upgrade rather than a build failure. Buildroot applies
overlays with `rsync -a`, so the link reaches the target intact.

Adding a wallpaper needs **no config edit**: cosmic-settings populates the picker
by walking `$XDG_DATA_DIRS/backgrounds` (`WalkDir`, `max_depth 3`), and
`CosmicBackground/v1/all` is a single `Entry` naming only the *active* wallpaper.
That record is, however, an absolute path — so reformatting the active wallpaper
without editing it yields a blank desktop rather than a build failure. `pengyos-gate`
grew `backgrounds:` and `backgrounds-aspect:` checks for exactly that, both
verified against negative controls. Provenance and a redraw script live in
[`art/wallpapers/`](art/wallpapers/).

### pengyos-nightly 0.5.0: a batch of changes, one release (2026-10-06)
The act lane's cap was never a hardware limit, and the numbers say so: one complete
action — guards → branch → patches → recompose → gate → dirclean → build → QEMU boot
checks → sign → publish → push → merge — measured **18 m 14 s** on 2026-10-05, and all
five editions rebuilt incrementally in **9 m 42 s** on a 32-core host. `max_actions = 1`
was capping *CVEs closed* (60 P1 open, one per night) while paying the full verification
cost once per action.

Phase 3 separates the two things the old cap conflated:

- **`max_actions` 1 → 12** — how many changes the loop may prepare and verify in a night.
- **`max_releases` = 1** (new) — how many signed images may reach the feed in a night.
  The blast radius per night is unchanged: twelve changes in one image is still one
  image, still testing-only, still no code path to `update-promote`.

One batch now means one branch, one commit per change, one gate, one build, one boot
check, one signature, one published version for the **union** of the editions touched,
and one notes file naming every change with its evidence. The boot test of the batch is
the sign-off; the operator's real-hardware check happens the next day, which is what the
`testing` channel is for.

Two safety properties found while building it, both now tested:

- **Pre-flight decides what is real, before anything is committed.** A package whose
  `<pkg>-dirclean`/`<pkg>-patch` fails is dropped from the batch, its edits are reverted
  out of the tree, and it is recorded as `patch_does_not_apply` so the planner refuses it
  by name next night. Before this change the edits were committed *first*, so a dropped
  change could be published and merged into `main` without ever having been built.
- **New guards.** `release_cap` — a second `act --apply` the same night publishes
  nothing. `batch_conflict` — two changes that want the same file are refused before a
  branch exists, because sequencing them is a human's decision.

`status` now reports a blocked batch as a problem rather than a quiet night, and prints
the batch policy (`up to N change(s) -> M release(s)/night`). 144 tests green
(14 new in `tests/test_batch.py`); repo gate `--mode full` 5/5. Machine policy updated
on behoserver: `max_actions = 12`, `max_releases = 1`.

### Decisions recorded: the replacement ladder, the divergence budget, our AI-contribution stance (2026-10-06)
The project's long-term direction existed only as agent memory. It is now durable
(Principle 10), and the two controls it needs exist as numbers rather than stances.

- **`docs/stack-down-replace.md`** (new) — the ladder, banded by **verifiability,
  not difficulty**: additive → fork upstream → replace a userland component →
  replace a contract-bearing subsystem (research track) → not on the list. Kernel,
  NVIDIA blobs, Wayland protocol and a browser stay non-goals, and the reason is
  recorded as *what we can check*, not *what an agent can write*. Five-part
  admissibility test for any replacement: Lane-1 recipe, provable by boot + smoke
  matrix, **its own observe source**, ledgered, repro not silently voided. Records
  the Buildroot mechanism that makes replacement legitimate from a `BR2_EXTERNAL`
  tree (virtual packages: `provides/*.in` + `BR2_PACKAGE_PROVIDES_*` +
  `<PKG>_PROVIDES`; the upstream manual's own example replaces the **init** system),
  and states the narrower truth about the 2026-10-05 finding — a stock package
  cannot be *shadowed* or *version-bumped* from here, but it **can** be replaced.
  COSMIC is recorded as the lesson already paid for: a replacement performed as
  host-built injection, which cost the Desktop its reproducibility claim.
- **`divergence.toml`** (new) — the divergence ledger, machine-readable, one entry
  per carried divergence with a mandatory **expiry condition** and **observe
  source**. Budget set: **at most 10 maintained forks** (current: 0); creating a
  fork is **Tier-2**, a human sign-off, not a nightly action. First entry:
  `libxml2-2.15.3-cve-2026` — 7 CVEs, 7 named upstream commits, `natural_fix =
  2.15.4`, expiring when a Buildroot point release pins libxml2 ≥ 2.15.4.
- **`docs/ai-contribution-stance.md`** (new) + an **Attribution** section in
  `CONTRIBUTING.md` — disclose with the host project's own convention (kernel-style
  `Assisted-by:`), a person signs every outward submission, agent accounts do not
  open PRs into other people's projects, and an upstream "no" is respected by
  carrying the divergence openly instead of routing around it. Grounded in the
  2026 record: the kernel's codified policy (April 2026), Godot's ban on
  AI-authored code (June 2026) and its *demoralization* argument, which we answer
  with contribution format rather than argument.
- **`buildroot-external/patches/README.md`** (new) — makes the `patches/` promise in
  Principle 6 actually true: upstream commits only, a ledger entry per divergence,
  and a `<pkg>_IGNORE_CVES` declaration so `pkg-stats` can see a carried patch at all
  (it cannot today: `set_patch_count()` walks only the package's own directory, so
  patches reached via `BR2_GLOBAL_PATCH_DIR` leave a package reporting "affected by
  CVEs" forever).
- **`SPEC.md` §6** — three decisions closed: #9 the ladder, #10 the divergence
  budget and fork policy, #11 the outward contribution posture.

No build, image or config changed. The next step this unlocks is enforcement: a
`pengyos-recipe-lint` rule that every `IGNORE_CVES` entry names a patch file that
exists and matches a ledger row, and a gate check on the fork budget.

### Published: 26.10.8 to **testing** (2026-10-05, by `pengyos-nightly act`)
The first release the loop published itself, and the first time the observe →
decide → build → publish half of the system ran end to end without a human in the
middle. `security-libxml2-2.15.3`: 7 upstream fix commits (NVD named one per CVE)
carried onto the pinned 2.15.3 as `buildroot-external/patches/libxml2/2.15.3/*.patch`,
built for Desktop and Desktop NVIDIA, boot-checked under QEMU, signed, published to
**testing** and pushed to the live feed. **Stable is untouched** — 26.10.7 remains
what stable machines get, and `pengyos-nightly` has no code path to `update-promote`.

Proof, checked independently of the tool's own claim:
- `build/libxml2-2.15.3/dict.c` carries the patch's `INT_MAX / 2` overflow checks, no
  `.rej` files anywhere, and `target/usr/lib/libxml2.so.16.1.3` was rebuilt at 18:03 —
  the fix is in the image, not just in the tree.
- Both Desktop installer sticks were rebuilt and re-checked in the same run
  (`qemu-desktop-check` at 18:07 and 18:14, `systemctl --failed` empty).
- behoweather, which is on `channel = testing`, answers *"PengyOS 26.10.8 is available
  (testing); you have 26.10.7"*. That is the acceptance test that matters.
- `https://pengyos.catbee.ca/update/feed.xml` lists 26.10.8 for both Desktop editions
  with `channel = testing` only.

### Build-up: 26.10.8 (2026-10-05, built and gated, then published to testing)
`VERSION` is 26.10.8 and all five images are built and gated. What is in it so far:
- **dnsmasq on both Desktop editions** (the Wi-Fi hotspot fix, in *Added* below).
- **PengyR 1.10.0 → 1.11.2.** `package/pengy` was two releases behind upstream;
  behoweather confirmed it at runtime (`pengy-cli --version` → `Pengy v1.10.0` on
  a 26.10.7 Desktop). `pengy.hash` is regenerated rather than carried over,
  because the hash covers the cargo-*vendored* tarball Buildroot produces at
  download time. Verified inside a booted 26.10.8 Server guest: `pengy-cli
  --version` and `pengy-web --version` both report **Pengy v1.11.2**,
  `IMAGE_VERSION="26.10.8"`, no failed units. 1.11.2 landed at 13:38, after the
  12:15 build that carried 1.11.1 — the pin went stale during the day, which is
  what `pengyos-nightly` 0.2.0's new `pengyr` observe source is for.
- **Gates re-run on the 26.10.8 images:** Core smoke matrix 44 checks / 0 failed,
  Server smoke matrix 50 / 0 failed, and both Desktop installer sticks pass the
  COSMIC session check (5 checks, 0 failed each). Reports in
  `~/build/pengyos/verify-26.10.8/`.
- **COSMIC moves to epoch-1.9, with one libcosmic.** 16 of the 26 tagged component
  pins carry new code (greeter to 1.9.1); the rest already pointed at the commit
  epoch-1.9.0 tags. The part that actually matters is `scripts/cosmic-libcosmic.pin`
  + `scripts/cosmic-libcosmic-pin.py`: the image used to build COSMIC against **14
  distinct libcosmic commits** because each component's own `Cargo.lock` had frozen
  its own, and it now builds against **1**. `build-cosmic.sh` applies the pin per
  component and then verifies the *lock*, not the manifest — a cargo patch can be
  accepted and silently unused, which is exactly what happened to cosmic-idle (it
  wanted `iced_core 0.14.0-dev` from 2025-10-13 and kept its year-old libcosmic
  until the lock was re-resolved). Survey and reasoning: `docs/cosmic-epoch-1.9.md`.
- **The repo gate now tests `scripts/`.** `check_toolkit_suite` walks `tools/`, so
  build-cosmic.sh, compose-defconfigs.py and release.sh — which decide what an
  image contains — had no test coverage at all. `scripts/tests` (15 tests for the
  pin helper) is now a gate check; mutation-checked by making one fail.

### Verified (26.10.8 with COSMIC 1.9)
26 cargo builds, all coherent on `87ab8179e1bd`. Both Desktop editions rebuilt;
`pengyos-qemu-verify desktop` passes on both installer sticks (5 checks, 0 failed
each). The 26.10.8 session capture and the 26.10.7 one differ in **131 pixels out
of 1,024,000**, all inside a 28x10 box — the panel clock. Not done: the
real-hardware round, which is where the greeter/wallpaper failure mode this move
targets actually lives.
- **`pengyos-nightly` 0.2.0 observes the PengyR pin.** The agent every image ships
  is an authored recipe with its own upstream, so `pkg-stats` cannot see it go
  stale — the loop that exists to catch stale pins was blind to the assistant
  itself. A patch bump is routine, a new minor is a major finding.

### Added (2026-10-05)
- **`pengyos-nightly` 0.4.0 — the act lane (phase 2).** The loop can now act on what
  it observes: `plan` decides deterministically (NVD's own affected ranges, pkg-stats'
  recipe paths and CPE ids) and records every candidate it refused *with the guard that
  refused it*; `act` runs one allowed action end to end into **testing** — branch, edit
  the pin, recompose defconfigs, gate, `<pkg>-dirclean` + `<pkg>-patch`, build,
  boot-check, sign, publish, merge to `main`, record. Stable is unreachable in code:
  the publish channel is a constant and every argv is re-checked before it runs, so
  `update-promote` and `--channel stable` cannot be assembled. Cron: 19:00 observe +
  triage + report + plan, 21:00 act. Kill switch: `act_enabled` in
  `~/build/pengyos/nightly/nightly.toml`. See `tools/pengyos-nightly/spec.md`.
- **A stock Buildroot package cannot be version-bumped from a br2-external tree** —
  established by a build, not by reading docs. `LIBXML2_VERSION = 2.15.4` in
  `external.mk` made Buildroot download 2.15.4 and check a hash supplied through
  `BR2_GLOBAL_PATCH_DIR`, but the pattern rule `$(BUILD_DIR)/%/.stamp_extracted`
  (`package/pkg-generic.mk:206`) had already fixed the stamp path and `$(@D)` when the
  stock recipe was parsed (`include package/Makefile.in` is Makefile line 526,
  `include $(BR2_EXTERNAL_FILE)` is 559), so extraction died on a missing
  `build/libxml2-2.15.3` → `2.15.4` mismatch. `dirclean` did not help. The supported
  shape — now what the security lane does — is carrying upstream's fix commits as
  patches in `$(BR2_GLOBAL_PATCH_DIR)/<pkg>/<version>/`. Two consequences worth
  knowing: a new patch is invisible to an already-built tree (the stamps say "done",
  so `<pkg>-dirclean` is mandatory), and a cherry-picked commit can apply to the source
  while failing on upstream's own test files (podman's did), which is why `<pkg>-patch`
  runs as a pre-flight before any build.
- **`BR2_GLOBAL_PATCH_DIR` is now set in the core layer**
  (`$(BR2_EXTERNAL_PENGYOS_PATH)/patches`), so the external tree has a supported place
  to carry upstream fixes for stock packages. Defconfigs are regenerated from the
  layers, as always.
- **The Desktop Wi-Fi hotspot can now come up.** NetworkManager's shared mode
  starts `/usr/sbin/dnsmasq` for the lease pool; `external.mk` already named that
  path so the build stopped borrowing the host's copy, but the image never carried
  it, so "share this connection" could not start. `BR2_PACKAGE_DNSMASQ=y` is now
  in the desktop layer, and both Desktop editions build it (459 KB in
  `/usr/sbin`). Buildroot only installs a dnsmasq init script under sysvinit, so
  on a systemd image this adds the binary and nothing that starts by itself.
  Testing a real hotspot on a laptop is still open.
- **`pengyos-qemu-verify --ssh`** (tool 0.5.0): in-guest checks over the channel
  the images already provide, for the facts a serial log cannot show. Verified on
  a real 26.10.7 Server image under KVM - failed-unit and sshd checks pass, and
  `pengyos-update status` correctly fails on a raw disk image that has no A/B
  layout yet.
- **Publishing audit** (working notes, kept out of the public tree): what is clean (no
  secrets, no large blobs, LICENSE/SECURITY/CONTRIBUTING in place), what is not
  (97 home-network machine-name mentions, one personal email in a
  `pyproject.toml`, 310 commits authored as the personal address, no remote
  configured), and the order the scrub has to happen in - a history rewrite is
  only cheap before the first push.

### Verification (2026-10-05)
- **The release gate got stricter, and 26.10.7's skipped checks were paid.** That
  release went out without its QEMU boot checks (`WARNING: no writable /dev/kvm` —
  SVM was disabled in BIOS that day). With KVM back, all five images pass the
  checks `release.sh` would have run. Two gaps that re-run exposed are closed in
  `pengyos-qemu-verify`: the Core and Server matrices now prove the autologin
  shell works (a login *prompt* is not a login — 26.10.3 looped `Permission
  denied` while every check the matrix had passed), and `network-target` survives
  a console line that a kernel message split. The Desktop session check moved from
  `scripts/qemu-desktop-check.py` into the tool as `pengyos-qemu-verify desktop`,
  so the Desktop gate is one tool with one exit code and one report.

### Fixed (26.10.7)
- **Desktop NVIDIA never loaded the NVIDIA driver** (first metal boot, an
  RTX 3060 Ti with two 1440p monitors). The Desktop board's
  `60-pengyos-amdgpu.conf`, written when NVIDIA was out of scope, routed
  `nvidia`, `nvidia_drm`, `nvidia_modeset` and `nvidia_uvm` to `/bin/true`, and
  Desktop NVIDIA reuses that board: COSMIC ran on simpledrm (one monitor at the
  firmware mode, software rendering). With the lines removed, `nvidia-drm`
  binds by modalias, `nvidia-smi` works, and both monitors light up.
  `pengyos-desktop-nvidia lint` gains a `driver-not-stubbed` rule so a board
  can't do this again.
- **A broken Intel ME held up the kernel by ~6 s** (an ASUS PRIME Z790-P).
  `mei_me` was built in (the x86_64 default), so its `hw_start` retries ran
  during kernel init, behind a black screen, before the first framebuffer.
  `CONFIG_INTEL_MEI` and `CONFIG_INTEL_MEI_ME` are now modules (core kernel
  fragment): udev loads them in the background.
- **The serial console slowed boot by ~5 s on real hardware with a COM port**
  (the same board has a COM header, so GRUB's UART check adds
  `console=ttyS0,115200`, and every kernel message took ~6 ms to go out).
  GRUB now adds `loglevel=4` with it, except under QEMU (SMBIOS vendor), which
  keeps the full kernel log for testing; systemd's status lines are unaffected.
  Board `grub-efi.cfg`s and the installed `grub.cfg` (`pengyos-install`); GRUB
  gains the `smbios` module (and `test` on Core). Existing installs get it on
  the update after this one, when the new updater rewrites `grub.cfg`.
- **No boot splash on Desktop NVIDIA.** Plymouth ignores simpledrm unless told
  otherwise and waits for a GPU driver; nvidia-drm loads seconds after Plymouth
  starts (no initramfs), so Pengy barely showed. `plymouthd.conf` sets
  `UseSimpledrm=1`: Pengy shows on the firmware framebuffer from ~9 s, then on
  nvidia-drm. It still blanks briefly while nvidia-drm takes over; a steady
  splash needs an initramfs with early KMS.

### Fixed (26.10.6)
- **Quiet speakers and headphones on the Desktop** (a ThinkPad T14 Gen 1 AMD,
  diagnosed by Pengy; the N100's ALC897 too). WirePlumber drives PCI sound
  cards as plain ALSA PCMs (`51-alsa-ucm.conf`, so HDMI outputs are sinks of
  their own), and on that path PipeWire only does software volume: the
  codec's hardware `Master` stayed at its power-on level, -20 dB on the
  ALC257, so 100% in Settings was quiet. `pengyos-alsa-unity.service` sets
  each PCI card's `Master` and `PCM` to 0 dB at boot, after alsa-restore.
  The override's comment also claimed `use-acp=false` selected UCM; it
  bypasses ACP and UCM (alsa-ucm-conf has no profile for a plain HDA card),
  and now says so.

### Fixed (26.10.5)
- **Minutes-long black-screen boots on a ThinkPad L14 Gen 1 AMD** with its
  "Security Chip" (TPM) turned off in the BIOS: every image (Desktop, Server,
  installed slots, sticks) put a serial console on the kernel command line
  (`console=ttyS0,115200`), and with that firmware setting the serial console
  made boot crawl for minutes (and, as `/dev/console`, blocked systemd behind
  a black screen; Ctrl+Alt+Del did nothing). Ubuntu, with no serial console,
  booted fast; removing the argument made ours boot in 12 s. GRUB now adds the
  serial console only when its serial driver finds a real UART at COM1 (the
  scratch-register test, which QEMU's passes and a phantom port fails): the
  board `grub-efi.cfg`s, and the installed `grub.cfg` that `pengyos-install`
  writes (`KERNEL_ARGS` no longer has it). GRUB gains the `serial` module.
  Existing installs get the change through a new update step,
  `update.d/40-serial-console`, which swaps the fixed argument for
  `${pengyos_serial}` before the updater re-reads the kernel arguments.
- **Screen brightness is kept across reboots** (Desktop): `systemd-backlight`
  was never built, so laptops started at the firmware's dim default each boot.
- **LVM volume groups autoactivate**: lvm2's udev rule ran `systemd-run` from
  the build host's `output/<target>/host/bin/` (configure found it on `$PATH`),
  a path no machine has; it also made images differ by output directory. lvm2
  is configured with `/usr/bin/systemd-run`, and the core post-build now fails
  if any udev rule carries a build-host path.
- `pengyos-qemu-verify` 0.3.1: `--tpm` attaches a TPM device to the guest (it
  only ever attached the swtpm backend, so the "uefi-tpm" smoke cases had no
  TPM).

### Added (26.10.5)
- **Server NVIDIA** (`pengyos-server-nvidia`, `IMAGE_ID=pengyos-server-nvidia`):
  the Server plus NVIDIA's driver for headless GPU work (US-SRV-11), a fifth
  image instead of the `systemd-sysext` extension US-ALL-2 planned, which is too
  far out. A new `nvidia-compute` layer carries it (core + server +
  nvidia-compute); the Desktop NVIDIA stacks the old `nvidia` layer on top of
  it. In the image: the open kernel modules, GSP firmware, CUDA, NVML
  (`nvidia-smi`), NVENC/NVDEC, the MPS daemon, `nvidia-persistenced` (started by
  udev when the nvidia module loads) and the `cuda` dev box. Its own update
  feed and installer stick; `release.sh` builds it by default and checks it
  with the Server smoke matrix (a VM has no NVIDIA GPU; CUDA is checked on
  hardware).
- **GPUs in podman containers** on both NVIDIA editions: a recipe for
  `nvidia-container-toolkit` 1.20.1 (CDI only: `nvidia-ctk` and
  `nvidia-cdi-hook`) whose refresh unit writes `/var/run/cdi/nvidia.yaml` when
  the nvidia module loads, so `podman run --device nvidia.com/gpu=all …` works,
  rootless too. The images gain `ldconfig`, which the spec's ldcache hook runs.

### Changed (26.10.5)
- `nvidia-open` splits into a compute core and a **graphics option**
  (`BR2_PACKAGE_NVIDIA_OPEN_GRAPHICS`: EGL/GLES, GBM, the Wayland platforms,
  PRIME offload; needs Mesa GBM, Wayland, libglvnd), so it builds for a Server
  without them. Vulkan now depends on graphics. New options: the persistence
  daemon (`_PERSISTENCED`, on for Server NVIDIA only: it would keep a laptop's
  dGPU powered). Both NVIDIA images gain `nvidia-cuda-mps-control/-server`.
- `pengyos-desktop-nvidia lint` 0.3.0 checks both NVIDIA defconfigs and
  targets; `pengyos-release` 0.9.0 lists Server NVIDIA on the download page.

### Fixed (26.10.4)
- **The Desktop release check proves the desktop runs.** `release.sh` now
  boots each Desktop installer stick under QEMU (virgl in Xvfb) with
  `scripts/qemu-desktop-check.py` and requires a working root console login,
  cosmic-comp, cosmic-panel and the installer GUI, and no failed units; the
  old check stopped at a login prompt, which 26.10.3 passed.
- **Console logins work on Server and Desktop again** (TTY and serial). 26.10.3
  rebuilt shadow with PAM support, which installed `/etc/pam.d/login`,
  `passwd`, `chsh` and friends; each includes a `system-auth` stack nothing
  provided, so every console login answered "Permission denied" (graphical
  and SSH logins were fine). PengyOS now ships `/etc/pam.d/system-auth`.
- **USB sticks and flashed images boot on more PCs: the ESP is FAT32.** At 64
  MiB, `mkfs.fat` chose FAT16 for the boot partition of every flashed image and
  installer stick, and some UEFI firmware won't boot from a FAT16 ESP: the
  screen stays black and the machine resets to POST (a Lenovo ThinkPad L14 Gen
  1 AMD; likely the "black screen on a mini PC" reports too). `-F 32` forces
  FAT32, and the ESP now starts at 1 MiB, the usual alignment. Installed
  systems already had a FAT32 ESP from the installer.
- **26.10.3's Desktop images could not start the desktop.** cosmic-comp needs
  `libinput.so.10`, which no package selected any more: it had arrived with
  Weston, and survived Weston's removal (10-01) only as a stale file in the old
  build trees. 26.10.3's builds refreshed the trees, the library was gone, and
  the compositor exited (127) at every start; greetd and the console login
  still came up, so the QEMU check passed. behoweather installed it from
  testing and was rolled back to 26.10.0 by its A/B slot. Fixes: libinput is
  selected in the desktop layer, and every edition's post-build now ends with
  `board/common/check-needed-libs.py`, which fails the build if any ELF in the
  image needs a shared library the image doesn't contain.

### Removed (26.10.3)
- **`buildroot-external/targets.toml`**, a duplicate of the repo-root
  registry that only `pengyos-desktop-nvidia lint` read (it now reads the root
  one).
- **The parked UKI / sysupdate tools**: `pengyos-uki`, `pengyos-bootchain`,
  `pengyos-bootcount` and `pengyos-sysupdate`, built for the
  systemd-boot/sysupdate design that "A/B lite" (`pengyos-update`) replaced.
  No image used them; they are in git history if that design comes back.
- **The Ralph-loop scaffolding**: the per-tool `implementation.md`, `prompt.md`
  and `AGENTS.md` working files, the task tables and generators in `scripts/`,
  `docs/RALPH-PLAN.md`, the verification-ladder docs, `docs/close-core-456.md`,
  and the three spec-only placeholder tools (`pengy-launcher`, `pengy-osd`,
  `pengyos-desktop-steam`). They were intermediate design notes for work that
  has since landed; each tool's `spec.md` and README remain its contract.
- **`pengyos-core-smoke-m2`, `pengyos-server-smoke`, `pengyos-smoke-runner`**:
  their stale matrices (an M2-era Core log, a "Server 0.1.0" banner) are
  replaced by `pengyos-qemu-verify`'s own `smoke/core.toml` and
  `smoke/server.toml`, grounded in fresh 26.10 boots.
- **The M1 build** (`pengyos-core-m1`): the busybox "boot to a console"
  milestone, its `board/qemu-x86_64`, defconfig, `scripts/build-m1.sh`,
  `scripts/qemu-test-m1.sh` and the `dist/` README. Core (the systemd base)
  replaced it long ago.
- **Seven one-shot wiring tools**: `pengyos-{m2,server,desktop}-defconfig`
  (stale copies of what is now in `buildroot-external/`), `pengyos-desktop-av`,
  `pengyos-desktop-amd-prime`, `pengyos-server-clis-wire` and
  `pengyos-desktop-build`. Their output lives in the defconfig layers and board
  overlays; the gate keeps `pengyos-desktop-nvidia lint` as its wiring check.
- **Weston and foot** from the Desktop: the compositor and terminal of the
  pre-COSMIC bring-up, still installed (three "Foot" entries in the App
  Library, Weston's session file deleted at build time). Nothing else depended
  on them; the libraries they pulled in are still selected by Xwayland and
  COSMIC's dependencies.

### Changed (26.10.3)
- **The nightly maintenance loop, phase 1** (`tools/pengyos-nightly`): every
  evening Buildroot's `pkg-stats` (CVEs, upstream versions) for each edition,
  kernel.org, COSMIC/NVIDIA/Buildroot tags and the CISA KEV / EPSS feeds are
  checked; new CVE matches are triaged P0/P1/P2 by the local model (rules for
  host-only and KEV); an HTML report is emailed when something is new. Nothing
  is built or published by it yet.
- **CI**: `.github/workflows/gate.yml` runs the full gate
  (`scripts/pengyos_gate.py --mode full`: every tool's `verify.toml`, the wiring
  lints, recipe source checks) on every push and pull request. Image builds and
  QEMU boots stay on the build host.
- **One project URL, `https://pengyos.catbee.ca`**: os-release's `HOME_URL`
  (plus a new `DOCUMENTATION_URL`, `/docs/`), the login motd, and the SBOM
  namespace (was `sbom.pengyos.cat`) use it; tool READMEs no longer point at
  `pengyos.org`, `pengyos.catbee.net`, `catbee.ai` or `www.catbee.ca`.
- **PengyOS scripts out of `/usr/local/bin`**, the admin's directory: the
  Server's backup and monitor scripts and the Desktop's Flatpak and browser
  first-boot setup move to `/usr/libexec/pengyos/` (run by their units, not by
  hand), and `pengyos-dri-prime` to `/usr/bin/`.
- **Targets, defconfigs, boards and images are named after their edition.**
  `pengyos-core-m2` → `pengyos-core` and `pengyos-desktop-bringup` →
  `pengyos-desktop` (targets and `pengyos_*_defconfig`); `board/qemu-x86_64-m2`,
  `-server`, `-desktop` → `board/core`, `board/server`, `board/desktop`; images
  `pengyos-core-x86_64.img`, `pengyos-desktop-x86_64.img` and
  `pengyos-desktop-x86_64-installer.img`. The GRUB entry on Core reads
  "PengyOS Core". `IMAGE_ID` and the published download names are unchanged.
- **Flatpak is built from source** (`package/flatpak` 1.18.4, with new recipes
  for `appstream` 1.2.1 and `libfyaml` 0.9.6, plus a target
  `desktop-file-utils`), instead of the build host's flatpak CLI, system helper
  and portal being copied into the Desktop. COSMIC Store now links the image's
  own libflatpak/libostree. The image also gains the `flatpak` system user the
  helper needs. Verified in QEMU: Flathub set up on first boot, its AppStream
  pulled, a runtime installed.
- **`BR2_REPRODUCIBLE` is on** for every edition (core layer): UTC/C locale,
  fixed kernel build user, host and time, `SOURCE_DATE_EPOCH` from the commit.
- `scripts/release.sh`: one command for configure → build → SBOM → boot check
  for any set of editions, with signing (`--publish`) and upload (`--push`) as
  explicit opt-ins.

- **The build host is reproducible from the repo.** `scripts/build-cosmic.sh`
  clones the COSMIC components pinned in `scripts/cosmic-components.tsv`, applies
  our patches and builds them plus the two PengyOS libcosmic apps; verified from
  an empty directory (26 cargo builds) into a Desktop image that boots to the
  greeter and, from the stick, into a full COSMIC session.
  `scripts/provision-build-host.sh` (was `provision-behoserver.sh`) is host
  neutral, and `--desktop` installs COSMIC's build dependencies, rustup, and the
  packages the Desktop's post-build copies files from. `run-qemu-disk.sh` finds
  images in the build output instead of `~/Personal/pengyos/dist`.
- **`SPEC.md` rewritten to describe what ships in 26.10**: Buildroot as the
  engine (no longer "undecided"), GRUB + A/B ext4 slots + btrfs `data` (UKI and
  systemd-boot marked parked), GNU coreutils and the reference D-Bus daemon with
  their planned replacements, no LSM yet, the real Core/Server/Desktop package
  sets, and an honest build-host section: what the Desktop takes from an
  Ubuntu 26.04 host. The M0–M3 milestone tables and the 2026-09 audit are gone.
- `scripts/pengyos_gate.py --mode full` runs each tool's `verify.toml`, so the
  six Rust tools are tested too (74 checks, ~3 minutes).
- Tool docs, docstrings and tests no longer point at the deleted Ralph working
  files; fixtures use generic user names and paths instead of the build host's.
- `pengyos-qemu-verify smoke` checks Core by default (and Server with
  `--matrix smoke/server.toml`) against the image `pengyos-build` just built;
  both editions pass on 26.10.
- The login-banner unit is "PengyOS login banner" on every edition (it said
  "Core" on Server and Desktop too).
- Hostnames match the editions: `pengyos-desktop` (was
  `pengyos-desktop-bringup`) and `pengyos-core` (was `pengyos-m2`).
- The Desktop post-build reads COSMIC from `$PENGYOS_COSMIC_SRC` and
  `$PENGYOS_COSMIC_BUILD` (default `~/cosmic-src`, `~/cosmic-build`) instead of
  hard-coded `/home/beholder/…` paths.
- Desktop layer comments rewritten where they described the bring-up or the
  retired `wire` tools rather than the image as it is.

### Fixed (26.10.3)
- **xdg-desktop-portal fetches its libglnx/gvdb subprojects as hash-checked
  tarballs** (Buildroot `EXTRA_DOWNLOADS`, same pinned revisions, identical
  contents) instead of `git clone` during the build: unverified, uncached and
  network-dependent at build time.
- **`/etc/issue` is plain text**: `PengyOS Desktop 26.10.3`, written at build
  time from `VERSION`. It was `\S{PRETTY_NAME} \n \l`, which agetty expands
  but `cat /etc/issue` printed verbatim.
- **WebUSB and WebSerial in Chrome** (Desktop): USB devices and USB serial
  ports are tagged `uaccess`, so the user at the seat gets read-write access
  (an ACL logind removes at logout). Chrome listed devices but could not open
  them; checked on behoweather (the seat user gets `rw` on its devices, hubs
  excluded).
- **Reproducible images across build hosts.** The first build on a second host
  (behoweather, in an Ubuntu 26.04 distrobox) matched behoserver's kernel bit
  for bit; the root filesystems differed in nine files and every disk image in
  its IDs. Fixed at the source: the SBOM's `created` time comes from
  `SOURCE_DATE_EPOCH`; the root password placeholder is given pre-hashed (a
  random salt changed `/etc/shadow`); lvm2 no longer records whether the build
  host has `modprobe`, ncurses whether it exports `TERMINFO_DIRS`, Python which
  `install` was on its PATH; and the rootfs UUID / hash seed, the GPT disk and
  partition GUIDs, the installer ESP's volume ID and the payload filesystem's
  UUID are derived from os-release (`board/common/image-ids.sh`) instead of
  picked at random. The Desktop comparison found more: NetworkManager recorded the
  host's polkit helper path, COSMIC app icons were picked in filesystem order
  (the largest size now wins), COSMIC data kept the host's umask (nothing under
  `/usr` is group-writable now), and the MIME index (`mimeinfo.cache`, the "Open
  with" lists) came from the host's `update-desktop-database` — missing in a
  fresh distrobox, so that image had none. Buildroot's host-desktop-file-utils
  builds it now. libclc's nvptx64 bitcode took its PTX version from a CUDA install on
  the build host (behoserver's `/usr/local/cuda`); clang is now pointed at none.
  Building 26.10.3 on both hosts then left one file in Core and Server:
  `functools.pyc`, whose bytes depended on what the single `compileall`
  process had compiled before it; each file is now compiled in its own
  interpreter. NetworkManager also recorded the host's `dnsmasq`. The ESP's FAT volume
  serial (genimage's `mkdosfs`) is derived too. The installer stick's ESP no longer
  carries the wall-clock time in its volume label (`mkfs.vfat --invariant`).

- **A hidden Buildroot edit:** behoserver's Buildroot checkout carried a hand edit
  to Mesa's recipe (`-Degl-native-platform=drm`), so any other host built a
  different Mesa. It is now an override in `external.mk`.
- **The Desktop never had an SBOM:** `legal-info` stopped at our
  xdg-desktop-portal recipe, which named a `LICENSE` file the source calls
  `COPYING`. Every recipe of ours now also carries its license file's hash.
- **Images carried a stale SBOM.** The post-build step embedded whatever SBOM sat
  in `images/`, so every Core image since 2026-09-17 shipped that day's SBOM
  (and, after the rename, under the old target name). It now clears the
  previously embedded files and refuses an SBOM older than the build's
  `.config`; `pengyos-build sbom` removes SBOMs left under other names.

### Verified on real hardware (2026-10-01)
- The built images boot and work on the fleet. **Desktop** on beholaptop (AMD
  Ryzen 7 6800H + Radeon 680M), behocraptop (Intel i3-1215U), behothinkpad
  (Intel i7-7600U), behobasement and behoweather (Intel N100); **Server** on
  behocraptop. The boot-splash handoff (simpledrm -> i915/amdgpu), I2C
  touchpads, the AMD ACP digital mic, Wi-Fi firmware (8265/rtw88), Intel SOF
  audio, sensors/EDAC, the login screen + auto-login, USB game pads, driverless
  printers (ipp-usb), Bluetooth codecs and Steam controllers all behaved. The
  **NVIDIA edition, NVIDIA Vulkan/X11 GL and discrete-GPU launch remain
  unverified on metal** — beholaptop ran the plain Desktop image.

### Changed (26.10.2)
- **PengyOS Updates asks when to restart.** An available update now offers
  **Update and restart** (installs, then restarts by itself; *Don't restart*
  cancels that while it installs) or **Update, restart later**, instead of a
  single *Update now*. The app is also pinned to the Desktop's dock by
  default (it was only in the App Library). Desktop and Desktop NVIDIA only.

### Fixed (26.10.1)
- **Images carried the maintainer's SSH key for root.** Core's post-build
  only ever *added* `/root/.ssh/authorized_keys` (when
  `PENGYOS_AUTHORIZED_KEYS_FILE` is set), and Buildroot's `target/` keeps
  files between builds, so a key injected once stayed in every later image,
  public downloads included. Post-build now removes it when no key is asked
  for. Installed machines keep their own `/root` (it lives on the data
  partition), so updating doesn't remove keys a machine already has.

### Fixed (26.10.0)
Found by running the new website recipes (pengyos.catbee.ca/docs) on the
26.09.4 Server and Desktop images in QEMU, as an ordinary user.
- **The nightly backup failed on every Server and Desktop.**
  `pengyos-backup.sh` runs `tar -czf … --ignore-failed-read`; the image's
  `tar` was BusyBox's, which has neither. GNU tar is now in the core layer
  (BusyBox defers to it), which also fixes every upstream
  `curl … | tar xz` install line (uv, Go, Syncthing).
- **Rootless podman could not publish ports from a user-defined network**
  (`podman network create` + `-p`, so every podman-compose project with
  `ports:`): Buildroot builds only `cmd/podman`, not the `rootlessport`
  helper. `external.mk` now builds it into `/usr/libexec/podman`.
- **No `ldd`**: uv's `install.sh` probes glibc with it and took a broken
  fallback path. Installed from glibc's build tree (like `getent`).
- **No FUSE on the Server** (`/dev/fuse` missing, `rclone mount` failed):
  the server layer enables libfuse3, which turns on `CONFIG_FUSE_FS` and
  ships `fusermount3`.
- Backup file names ended in a literal `SS` instead of the seconds
  (`date +%H%MSS`).

### Fixed (26.09.4)
- **XDG autostart never ran in the Desktop session** (`/etc/xdg/autostart`,
  `~/.config/autostart`: the update notifier, and any app set to start at
  login): cosmic-session leaves autostart to systemd whenever systemd is PID 1,
  but `cosmic-session.target` isn't installed and our session bus is
  dbus-run-session's, not the systemd user bus. start-cosmic now runs
  `/usr/libexec/pengyos/session-autostart` on the session bus once the
  compositor is up (spec rules: user overrides, Hidden, OnlyShowIn/NotShowIn,
  TryExec).
- Writing an update no longer leaves gigabytes of the new slot in the page
  cache (seen: 4.7 GB peak on behoweather); the app follows an install that
  was started elsewhere.

### Added (26.09.3)
- **PengyOS Updates** (Desktop, `tools/pengyos-updates`): an app that shows
  what is available with its notes, installs it on request with a progress bar
  (into the other slot; takes effect at restart), restarts, goes back to the
  previous version, and switches the testing channel — plus a session notifier
  that announces an update or a pending restart only as the user wants:
  notifications on/off, "remind me" tomorrow / in 3 days / a week / a month
  (a newer release still gets through), at most once a day. Administrators
  need no password for these (polkit rule for the `pengyos-update-*` units).
- **Daily check** for every installed machine (`pengyos-update-check.timer`):
  records the answer in `/var/lib/pengyos-update/state.json` and, on Servers,
  in the login message (`/run/motd.d`). Installing is always a choice.
- **Release update steps**: before switching, `pengyos-update apply` runs the
  new image's `/usr/lib/pengyos/update.d/*` as root (they are part of the
  signed image). The first, `50-grub-efi`, brings the image's GRUB and font to
  the boot partition (old copies kept as `*.prev`), so GRUB fixes can ship.
- **Downloads** at <https://pengyos.catbee.ca/download/>: Desktop, Desktop
  NVIDIA, Server (installer sticks) and Core (disk image), `.img.xz`, with
  signed `SHA256SUMS` and instructions for writing and booting
  (`pengyos-release download-publish`).

### Fixed
- **26.09.2:** `pengyos-update confirm` (and `apply` / `status`) failed on a
  booted system because systemd's GPT auto-generator had the ESP on `/efi`
  already and a second, read-only mount was refused ("would change RO state");
  it now uses the existing mount. 26.09.1 machines can update to 26.09.2 after
  `sudo umount /efi`.

### Added
- **Updates** (Server, Desktop, Desktop NVIDIA; first release over the air:
  26.09.1, tested on behoweather 26.09.0 -> 26.09.1 -> 26.09.2). Releases are announced in an Atom feed at
  <https://pengyos.catbee.ca/update/> (`feed.xml`, readable in any feed reader)
  with channels **stable** and **testing**. Installed machines run
  `sudo pengyos-update apply`: it checks the release's `manifest.json` against
  the ed25519 key the image ships (`/usr/share/pengyos/keys`, signed with
  `pengyos-sign`'s format; the private key stays off the repo), writes the new
  system into the *other* root slot, and GRUB boots it once
  (`pengyos_try`); `pengyos-update-confirm.service` keeps it when it comes up,
  otherwise the next boot is the old system. `status`, `check`, `rollback`,
  `channel` too (`tools/pengyos-update`). Publishing:
  `pengyos-release update-publish` / `update-promote`. The image gains the
  `openssl` command (signature checks). Preinit now copies new build-time
  `/var` content from a new image into `data`, once per image.
- **Versioning: `YY.MM.N`** (calendar versions, like Ubuntu/NixOS/Pop!_OS),
  from one `VERSION` file (starts at `26.09.0`). os-release carries
  `VERSION_ID=26.09`, `IMAGE_VERSION=26.09.0`, `IMAGE_ID=pengyos-<edition>`
  (the NVIDIA image is `pengyos-desktop-nvidia`, "PengyOS Desktop NVIDIA", so
  updates can't cross over) and `BUILD_ID` (the git commit); written by one
  shared script (was `0.1.0` hard-coded three times, "Core, M2"). The installer
  stick's payload carries the same version (was `git describe`).
- **A login screen on the Desktop** (greetd + COSMIC's greeter, as Pop!_OS):
  installed systems start at it and ask for the password. **Automatic login
  is opt-in**, like Ubuntu's: "Log in automatically" in the installer (GUI and
  console; off by default), or `sudo pengyos-autologin on|off` later (also
  AccountsService's SetAutomaticLogin: the setting is
  `/etc/pengyos/autologin.conf`, GDM's format). Logging out returns to the
  login screen. The live stick still logs straight in. The session now starts
  from `/usr/libexec/pengyos/start-cosmic` (was `cosmic-session.service`).
  QEMU: install, login screen, wrong password refused, right one opens pat's
  desktop; auto-login on → straight in after reboot; logout → login screen.
- **Desktop parity, tier 2** (Desktop + NVIDIA; QEMU-tested):
  - COSMIC Settings' **Users** page lists and edits accounts (new package
    `accountsservice`, plus glibc's `getent`, which Settings runs and Buildroot
    never installed: every edition) and **Region & Language** works
    (systemd-localed). Both pages were empty.
  - "Launch using discrete graphics" on hybrid machines (new package
    `switcheroo-control`, started at boot).
  - VPNs (NetworkManager OpenVPN plugin, `wg`) and mobile broadband
    (ModemManager).
  - Printers: driverless USB printers/scanners (new package `ipp-usb`), and
    Gutenprint + HPLIP drivers for older ones (CUPS lists ~5,800 models).
  - Chinese/Japanese/Korean text (new package `font-noto-cjk`).
  - Video and PDF thumbnails in COSMIC Files (new package `ffmpegthumbnailer`;
    a poppler-based PDF thumbnailer in the overlay).
  - Bluetooth audio codecs AAC, aptX/aptX HD, LDAC and LC3 (new packages
    `libfreeaptx`, `ldacbt`).
  - An ssh-agent in the session (`SSH_AUTH_SOCK` for every app) and gpg's
    terminal passphrase prompt.
  - Rootfs Desktop 4000M, NVIDIA 4600M (8 GiB slots).
- **Media playback** (Desktop): GStreamer's good/bad plugins, gst-libav (FFmpeg
  decoders), dav1d (AV1), VA-API decode, plus the `ffmpeg`/`ffprobe` and
  `gst-*` tools. COSMIC Player could play nothing (no `appsink`, no demuxers
  or decoders). QEMU: H.264/AAC MP4, VP9/Opus WebM, AV1 MKV, MP3 and FLAC all
  decode; COSMIC Player plays the MP4 to the end.
- **Swap on zram** (every edition; new package `zram-generator`): zstd,
  min(RAM, 8 GiB), Pop's VM tuning; util-linux's `mkswap`/`swapon` replace
  BusyBox's (systemd drives them). There was no swap at all. **earlyoom** on
  the Desktop kills the worst offender before the machine freezes (not
  systemd-oomd: the session is one cgroup).
- **Gaming**: Valve's controller/VR udev rules (`steam-devices`, uinput loaded
  at boot) and GameMode (`gamemode`, behind the portal Flatpak games use).
- **Intel laptop audio**: the SOF kernel driver (TGL … PTL, SoundWire, DMIC)
  and firmware (`sof-firmware`); snd-intel-dspcfg keeps HDA where SOF isn't
  needed.
- **`.local` names** resolve (nss-mdns).
- **Firefox out of the box**: installed from Flathub on the first boot with a
  network (`pengyos-browser-setup`, retried until it succeeds; not on the live
  stick), and the default for web links. QEMU: installs, and the Printers
  launcher opens it on the CUPS page.
- **The portals COSMIC doesn't implement** (new package
  `xdg-desktop-portal-gtk`, with GTK3; what Pop!_OS ships): Flatpak apps can
  open links and files in other apps again (OpenURI, which xdg-desktop-portal
  offers only with an "Open with" backend), keep the screen awake (Inhibit),
  print, notify, and add launchers (DynamicLauncher). COSMIC's backend still
  answers file pickers, screenshots, screen sharing and settings. QEMU: an
  OpenURI request shows the "Open With…" dialog. About 17 MB.
- **A keyring (the Secret Service)** on the Desktop: new package `oo7`
  (0.7.0-beta, the Rust replacement for gnome-keyring), with its Secret portal
  for Flatpak apps. Browsers, VS Code, the GitHub CLI and anything using
  libsecret can now keep passwords and tokens; there was nothing providing
  `org.freedesktop.secrets` before. The desktop logs in without a password, so
  the keyring's password is random, sealed with `systemd-creds` (TPM, else the
  host key) on first use and unsealed when an app first asks (`oo7-session`).
  QEMU: a secret stored, the daemon restarted, the keyring unlocked with no
  prompt and the secret read back.
- **Mouse cursors** (new package `pop-cursor-theme`: COSMIC's Pop cursors, as the
  system default theme). There was no cursor theme, so cosmic-comp drew one
  built-in arrow for every shape (no text I-beam, no resize arrows) and X11
  apps got the bare X cursor.
- **X11 apps run on the Desktop (Xwayland)**, both editions: Steam and games,
  and any app that only speaks X11. cosmic-comp starts Xwayland at login and
  X11 windows sit in the Wayland session; there is still no Xorg server. It
  draws on the GPU (glamor) with GLX for OpenGL apps; Mesa now ships as a
  libglvnd vendor on every Desktop (GLX next to VA-API needs it).
- **NVIDIA Vulkan on the NVIDIA Desktop.** NVIDIA ships its Vulkan driver in
  libGLX_nvidia, which needs the X.org client libraries; they are in the image
  now, for Xwayland. Before this, Vulkan found only lavapipe on NVIDIA machines,
  so COSMIC's apps rendered on the CPU. Also installs NVIDIA's GLX vendor library
  and its X11 EGL platforms, so X11 apps under Xwayland use the NVIDIA GPU.
- **The dev box** (`pengyos-guest` 0.2.0, Server layer and up). Compilers and
  SDKs live in a distrobox guest that shares your home: `pengyos-guest enter dev`
  (Ubuntu 24.04: build-essential, cmake, ninja, git, go, python3, rustup, uv) is
  created on first use; `enter dev -- CMD` runs one command. NVIDIA images add
  `cuda` (`nvidia/cuda:13.1.0-devel-ubuntu24.04`, host driver shared).
  Definitions live in `/usr/share/pengyos/guests.d`, overridable from
  `~/.config/pengyos/guests.toml`. The tool itself was reworked to drive real
  distrobox correctly (it had never run against one) — see its CHANGELOG.
- **Qt apps look native in COSMIC** (new package `cutecosmic` 0.2.0, the Qt
  platform theme for COSMIC): Pengy and any other Qt app follow COSMIC's
  dark/light mode, accent colours, fonts, icon theme and file dialogs; Qt loads
  it automatically in the COSMIC session. Two patches: Qt Quick Controls is
  optional (it only styles QML apps; the image has no qt6declarative), and the
  Rust bindings (libcosmic) are built offline by Buildroot's cargo instead of a
  Corrosion checkout fetched at configure time. Uses private Qt APIs: rebuild it
  with Qt.
- **Pengy, the built-in agent** (new package `pengy`, PengyR v1.10.0): one Rust
  agent core behind three front ends — `pengy-cli` in every edition (Core),
  `pengy-web` from Server, and the Qt6 desktop app on the Desktop, pinned first
  in the COSMIC dock on the live stick and installed systems (dock favorites
  default; the window's Wayland app_id `pengy` matches `pengy.desktop`). The CLI
  and web UI are pure Rust (glibc only); the GUI links the Rust core statically
  and uses system Qt 6.11 (Widgets/Network/Svg + qt6wayland), which enters the
  Desktop image only. Ships unconfigured: each user points it at their model.
- **COSMIC System Monitor** (`pop-os/cosmic-monitor` epoch-1.9.0): a task
  manager / resource view, host-built like the other COSMIC apps. It needs rustc
  >= 1.95 (Ubuntu ships 1.93), built with a per-user rustup toolchain.
- **System sounds.** New package `cosmic-sound-theme` (epoch-1.9.0) plus
  Buildroot's `sound-theme-freedesktop`: notification, volume, battery and
  plug sounds. `/usr/share/sounds/Pop` points at it, since COSMIC 1.9 looks its
  battery sounds up under that name. Before, the image had no sound theme.
- **COSMIC Viewer is the image viewer.** System76's `pop-os/cosmic-viewer`
  (epoch-1.9.0) is built on the host like the other COSMIC apps and installed by
  the Desktop post-build; `mimeapps.list` makes it the default for images and
  adds AVIF/HEIF/JXL/SVG/ICO/QOI. (todo #86)
- **Boot splash.** New package `plymouth` (26.134.222) with a PengyOS theme:
  Pengy on black with a spinner, from early userspace until the COSMIC session
  takes the screen. The session hands over like GDM (`plymouth quit
  --retain-splash`, after the seat/output wait), so the splash covers the part of
  boot that used to be a black screen. `splash plymouth.ignore-serial-consoles`
  on the live and installed kernel command lines.
- **`xdg-utils`** (`xdg-open`, `xdg-mime`, ...; todo #87). Not a Buildroot
  package: our recipe renders the scripts' help text with a small DocBook-to-text
  converter (upstream needs `xmlto` + a text browser) and patches xdg-mime's
  generic backend (the one COSMIC gets) to ask `gio` for file types, since the
  image has no `file`/`mimetype`. `open` now delegates to it.
- **`systemd-analyze`** in every edition, to measure real-hardware boots.
- **Kernel: fleet survey drivers** (Core fragment, so Server gets them too):
  k10temp, nct6775, i2c-piix4, AMD CCP/PSP, EDAC (AMD64, IGEN6), Intel int340x /
  PCH thermal, powerclamp, uncore-freq, VSEC, SPI-NOR flash. Desktop: AMD ACP
  (Renoir/Cezanne and Rembrandt digital mics). Firmware: iwlwifi-8265.
- **`scripts/check-kernel-fragments.py`** replays Buildroot's kernel config
  flow per edition and lists fragment lines Kconfig silently dropped.
- **The NVIDIA edition gets a driver that can run it.** New in-tree package
  `nvidia-open` (595.104.02, production branch): NVIDIA's open GPU kernel
  modules (`nvidia`, `nvidia-modeset`, `nvidia-drm`, `nvidia-uvm`) and the
  matching proprietary userspace, both from one `.run` so they cannot drift —
  EGL/GLES + GBM backend + the Wayland EGL platforms (what cosmic-comp needs),
  CUDA + NVML/`nvidia-smi`, NVENC/NVDEC, the GSP firmware, the suspend/resume
  units, runtime-PM udev rules, `prime-run`, and a nouveau blacklist. Supports
  Turing (RTX 20) and newer — the fleet's RTX 3060 Ti/3070/3070 Ti/5060 Ti. The
  `nvidia` layer now selects it plus libglvnd (Mesa becomes a glvnd vendor, so
  both GPUs' EGL coexist) and a 4000M rootfs. Host Vulkan is an opt-in package
  option: it needs the X.org client libs, which would switch on X11 backends
  across the Desktop; Flatpak apps get NVIDIA GL/Vulkan from Flathub's matching
  GL extension. Verified: builds against 7.2.5, all NEEDED libs resolve, and a
  QEMU boot runs the full COSMIC session on Mesa through glvnd; real-GPU
  bring-up is bare-metal work. Replaced: the layer's Buildroot `nvidia-driver`
  + modular X.org (that package is the legacy 390 branch — no Turing+, no GBM,
  does not build on 7.2), and the NVIDIA files every Desktop image carried in
  its overlay (a non-existent `nvidia-drm GSP-firmware` option, a udev rule
  matching attributes PCI devices do not have, `prime-render-offload`).
  `pengyos-desktop-nvidia` is now just the containment lint.
- **A macOS-style `open` command.** `open <file|url>` opens with the user's
  default app — a board-overlay script `usr/bin/open` that delegates to
  `gio open` (falling back to `xdg-open` if xdg-utils is ever added; see todo
  #87). `xdg-open` itself isn't in the image because `xdg-utils` is not a stock
  Buildroot package, and `gio open` already resolves the XDG defaults.
- **The Server installs like the Desktop (step 3).** `pengyos-server-x86_64-
  installer.img` is the Server image plus the install payload; booting it opens
  the console installer on tty1 (`/etc/profile.d/pengyos-installer.sh` on root's
  autologin, live boots only; over SSH/serial run `pengyos-install-tui install`).
  Installed Servers get the partition & state layout: read-only root slot,
  btrfs data partition, `/etc` overlay, account merge. The layout pieces
  (preinit, merge-accounts, efivarfs, sudo, the engine + TUI, sgdisk, btrfs /
  overlayfs / efivarfs built in) moved from the Desktop layer to the Server
  layer; the payload + stick assembly is shared (`board/common/
  installer-image.sh`). The installer takes an **SSH public key** for the user
  (TUI prompt, `pengyos-install image --authorized-keys FILE`) — the Server's
  sshd is key-only — and writes the COSMIC auto-login drop-in only on images
  that have COSMIC. **PAM + logind moved to the Server layer** and sshd uses
  PAM (still key-only): SSH logins are now logind sessions, which rootless
  podman needs — distrobox over SSH failed with "rootless needs no limits + no
  cgrouppath" on the Server (and would have on the Desktop).
- **Overlays and post-build scripts stack too; Server is a build box.** The
  rootfs overlays and post-build scripts now accumulate across layers like the
  kernel fragments (Core's, then Server's, then Desktop's), so Desktop's overlay
  lost 22 copies of Server files and its post-build lost its copies of Core's
  steps. Core's post-build is the shared one: SSH key injection, no baked host
  keys, provenance, SBOM, ensurepip (every edition's `python3 -m venv` works).
  **The developer set moved down to the Server layer** (US-DEV-1/2): pip, zsh,
  git, curl, distrobox, util-linux's tools, the rootless-podman defaults.
  Verified on the Server image in QEMU: venv + pip, uv, and gcc inside an
  Ubuntu 24.04 distrobox with the binary running on the host.
- **Layered defconfigs: Core ⊆ Server ⊆ Desktop is now enforced.** Each
  layer is written once (`buildroot-external/configs/layers/{core,server,
  desktop,nvidia}.config`) and the edition defconfigs are generated by stacking
  them (`scripts/compose-defconfigs.py`; a pengyos-build test fails on a stale
  one). The hand-kept copies had drifted: **Server** had lost all of Core's
  firmware (Wi-Fi, i915, the Realtek NIC), Python and the disk tools; **Desktop**
  lacked Server's CLI set (bat, eza, fd, zoxide), procps, rsync and several of
  Core's Wi-Fi firmware; the **NVIDIA** variant was an old Desktop snapshot with
  none of the hardware, audio or installer work. Kernel fragments stack too
  (Core's, then Server's, then Desktop's), so Desktop gains Core's NIC, RAID,
  MMC and dm-crypt drivers — incl. `IGB` for behoserver's I211. Resolved
  `.config`s were diffed against the previous builds: Core is unchanged,
  nothing was removed from any edition.
- **btrfs data partition.** The installer formats `data` as btrfs
  (`compress=zstd:1`, `noatime`) with one subvolume per area (`etc`, `var`,
  `home`, `root`), so machine state can be snapshotted and rolled back per area,
  which the agent's reversible Tier-1 changes need (USE-CASES US-AGT-2). btrfs
  is built into the kernel because preinit mounts `data` before modules load.
  Preinit now reads the filesystem type and label from the superblock itself:
  busybox `blkid` does not know btrfs, and on the first build this silently
  booted with a tmpfs `/data`. Existing ext4 installs still boot.
- **The developer (US-DEV-1/2, new stories).** A complete Python 3.14 (ssl,
  sqlite3, lzma/bz2/zlib, readline, curses, decimal, CJK codecs) + pip +
  setuptools, and `ensurepip`, which Buildroot leaves out and without which
  `python3 -m venv` fails. zsh is the installed user's shell. git, curl,
  util-linux's standard tools (`rev`, `findmnt`, `lsblk`, a btrfs-aware
  `blkid`). **distrobox** (our package, 1.8.2.5) is the compiler lane: Buildroot
  cannot ship a native toolchain. Rootless podman works for the installed user:
  an empty `/etc/subuid`/`subgid` makes `useradd` allocate ranges, and container
  logs go to files (`k8s-file`) because distrobox waits on `podman logs`, which
  came back empty under journald. A patch fixes distrobox's `ro:rslave` volume
  option on read-only roots. Verified in QEMU on an installed NVMe: venv + pip,
  `pip install --user uv` + `uv venv`, gcc and rustup/cargo inside an Ubuntu
  24.04 distrobox (binaries run on the host), the Go 1.27 tarball natively.
- **USE-CASES:** the developer persona reworked; US-DEV-1 (Python is part of the
  OS), US-DEV-2 (C/C++, Rust, Go), US-DEV-3 (self-hosting, with Ubuntu as the
  builder for now), and US-AGT-2 (the agent on the box: snapshot, mutate,
  converge back into the repo).
- **The desktop runs as the installed user, not root.** The installer's account
  is now the desktop's: `cosmic-session.service` opens a PAM session
  (`PAMName=pengyos-session`, auto-login) and the installer points it at the
  created user (`User=` drop-in); the stick stays root. `pam_systemd` makes it
  a real logind session on seat0 (`/run/user/UID`, the user's systemd manager,
  lock-session). The user is created with shadow `useradd` in `wheel`, `sudo`,
  `seat` (seatd), `video`, `audio`, `input`, `render`; `sudo` and a polkit admin
  rule make `wheel` the admins (they authenticate with their own password).
  Image gains Linux-PAM, sudo and a `seat` group (`board/…/users.table`).
- **Wi-Fi carries over from the live session.** Network profiles made on the
  stick (joined from the panel) are copied into the installed system, root-only,
  so it is online on first boot. No Wi-Fi page in the installer.
- **Partition & state layout (Desktop).** Installed disks are now ESP + root-a +
  root-b + data (`docs/state-layout.md`). The system boots read-only from a root
  slot; `/usr/lib/pengyos/preinit` (kernel `init=`, no initramfs) mounts the data
  partition, overlays `/etc` with the machine's changes (account files merged so
  newer images can add system users) and binds `/var`, `/home`, `/root` from it.
  Replacing root-a with a fresh image keeps hostname, accounts, SSH host keys,
  NetworkManager profiles, `/etc` edits and `/home` — the prerequisite for an
  update mechanism (not built yet; neither is boot-count fallback). GRUB gains
  `loadenv` + `test`; the stick's payload is now `rootfs.ext4.zst` +
  `esp.vfat.zst` (manifest `pengyos-layout-1`).
- **Desktop installer USB stick.** The Desktop build now also emits
  `…-installer.img`: the Desktop image plus a `PENGYOS-PAYLOAD` partition holding
  the release's rootfs and ESP (zstd + sha256 manifest). Booted, it opens the libcosmic
  installer (`pengyos-live-installer.service`); `pengyos-install-tui install` is
  the console equivalent. Both run the new `pengyos-install image` path: verify
  the payload, partition the disk (layout entry above), stream the ESP and
  rootfs into place (hash-checked), then hostname, first user, and user + root
  passwords (random per-account salts). Verified end-to-end in QEMU with both
  front-ends: the installed disk boots on its own. The image gains python3,
  zstd, sgdisk and e2fsprogs for this.
- **Server edition SSH made operational.** The Server image's `sshd` is now a
  standalone service with build-time host keys (mirroring the Desktop board's
  2026-09-24 fix); the broken socket-activated design — which could not bind
  port 22 and left SSH unreachable — is gone.
- `CHANGELOG.md`, `CONTRIBUTING.md`, and directory-level `README`s across the
  repository (structural directories + every tool).
- Ralph-loop program documentation moved to `docs/RALPH-PLAN.md` (since removed).
- [`docs/qemu-testing.md`](docs/qemu-testing.md) — the boot/SSH/screenshot runbook
  (verification-ladder rung (e)).

### Changed
- **Hidden GRUB menu, 1 s.** Installed systems (`pengyos-install`) and the
  Core/Server/Desktop sticks boot after 1 s with no menu shown; hold Esc or Shift
  for it (the A/B slot entries on an installed disk). Was a visible 3 s / 5 s.
- `tools/pengyos-server-clis-wire` merged: the Server target ships the **stock**
  comfort CLIs (`fd`/`bat`/`eza`/`zoxide`); the seven authored recipes are
  deferred until they are build-verified.
- `MVP.md` retired — its milestone record is folded into this file (see `0.1.0`).

### Removed
- **swayimg removed** (package, layer entry, `mimeapps.list` fallbacks), with
  the WebP/GIF/TIFF libraries it alone pulled in: COSMIC Viewer decodes in Rust
  and replaces it. TGA images lose their viewer.
- ~3,300 files of leaked test scratch (`tools/pengyos-desktop-defconfig/{atest,btest,cptest,mktest}/`).

### Fixed
- **Chrome, VS Code and Steam (Flatpak) didn't start; Firefox, VLC, Discord
  did** (behoweather). The Flatpak portal (`org.freedesktop.portal.Flatpak`)
  wasn't staged with the rest of Flatpak: Chromium/Electron apps start their
  sandboxed processes through it (zypak: "Failed to initialize (is the Flatpak
  D-Bus portal working?)", VS Code windows crashed) and Steam its containers
  (exit 71, "requires ... flatpak-portal service"). Now staged, D-Bus-
  activated. Checked on behoweather with the portal started by hand: Chrome,
  VS Code and Steam all start; in QEMU the image's portal activates on demand.
- **Two printer launchers**: CUPS's "Manage Printing" duplicated our
  "Printers"; removed.
- **`/etc/issue` and the motd.** The console banner showed the hostname twice
  and a fake `Login:` line above the real prompt; it is now one line from
  os-release, Debian-style (`PengyOS Server 26.09 <host> ttyS0`). The motds
  were stale developer text (the Desktop's described a "home-lab node",
  Core's quoted `BR2_INIT_SYSTEMD=y`); now the edition, the web site and the
  commands worth knowing. They were also never shown over SSH (`PrintMotd no`
  without `pam_motd`): Server/Desktop use `pam_motd`, Core `PrintMotd yes`.
- **A timezone change took up to a minute to reach the panel clock**, and
  the lock screen logged "Failed to parse timezone" every minute
  (behoweather). Buildroot's tzdata puts the zones in `posix/` with top-level
  symlinks (`America -> posix/America`); jiff (COSMIC's time library) doesn't
  follow directory links when indexing zoneinfo, so `America/Toronto` "did not
  exist" — the applet ignored timedated's change signal and caught up at the
  next minute tick. `/usr/share/zoneinfo` now has real directories and
  `posix -> .` (Debian's layout), every edition. Checked on behoweather with a
  jiff test binary (fails) and in QEMU (finds every zone; the clock follows
  `timedatectl set-timezone` within 3 s; no parse errors).
- **Reboots hung for 90 s on cups-browsed** (behoweather: "stop-sigterm timed
  out", SIGKILL). Built without `--enable-saving-created-queues`, it deletes
  every network-printer queue it made while the system goes down.
  `KeepGeneratedQueuesOnShutdown Yes` in cups-browsed.conf, and its stop is
  capped at 10 s.
- **A sweep of behoweather's journal (2026-09-30) for things COSMIC expects but
  the image lacked** — all QEMU-tested on an installed system:
  - **Admin password prompts never worked.** cosmic-osd (COSMIC's
    authentication dialog) runs `/usr/libexec/polkit-agent-helper-1`;
    Buildroot's polkit puts it in `/usr/lib/polkit-1` ("failed to create
    helper", 9x). Linked. Behind that, polkit's own PAM file used Debian's
    `@include common-*` (rejected here, files absent): own
    `/etc/pam.d/polkit-1`. And `pkexec` refused users whose shell is
    `/usr/bin/zsh` because `/etc/shells` only listed `/bin/zsh`: both
    spellings now (every edition). Now: the dialog appears, the password
    authorises.
  - **No tray icons** (Steam, Discord, …): the status-area applet's
    StatusNotifierWatcher had no D-Bus activation file. Installed, plus the
    network applet's NetworkManager secret-agent policy (Wi-Fi passwords).
  - **The login screen had no wallpaper**: `cosmic-greeter-daemon` (reads
    each user's wallpaper/avatar/theme for the greeter) built at epoch-1.8.0,
    with its bus policy and a service.
  - **PipeWire ran without realtime priority**: users weren't in `pipewire`
    (installer adds it now) and `systemd --user`'s PAM stack had no
    `pam_limits`, so `@pipewire rtprio 95` never applied. Own
    `/etc/pam.d/systemd-user`. Now: PipeWire's data loop runs SCHED_FIFO.
  - **Build-machine paths in systemd units** (`dbus.socket` for user
    services, `systemd-ask-password-plymouth.service`): rewritten, and the
    build fails if any remain (every edition).
- **Right-clicking the desktop did nothing** (and "Show in folder" had no
  file manager behind it). cosmic-session starts `cosmic-files-applet` — the
  desktop layer (desktop icons, its right-click menu: new folder, open in
  terminal, change wallpaper, display settings) and the
  `org.freedesktop.FileManager1` service — but only `cosmic-files` had been
  built ("failed to start cosmic-files-applet: No such file or directory").
  Built at epoch-1.8.0 and installed. QEMU: the desktop menu opens.
- **Firefox had the generic gear icon in the dock** after its first-boot
  install. Flatpak creates its export folders with the first app, after the
  panel had scanned for icon folders; the folders now exist from boot
  (tmpfiles). QEMU: an app added mid-session gets its icon. (A reboot or
  panel restart also fixes an affected session.)
- **The lock screen had a plain grey background** (behoweather). Version skew:
  `cosmic-greeter` had been built at epoch-1.9.1, whose locker no longer draws
  the wallpaper itself but relies on cosmic-bg drawing it under the lock
  through the new `cosmic-session-lock-layer-v1` protocol (cosmic-comp #2792,
  cosmic-bg #144, both epoch-1.9.0), while cosmic-comp and cosmic-bg are
  epoch-1.8.0. Rebuilt cosmic-greeter at epoch-1.8.0, matching them. QEMU: the
  lock screen shows the wallpaper and unlocks. (The login screen's grey is a
  different gap: the greeter daemon, see TODO.)
- **COSMIC Player (any GStreamer/ALSA app) had no sound** while Firefox did
  (behoweather). PipeWire's ALSA config sat in `/usr/share/alsa/alsa.conf.d`,
  which alsa-lib doesn't read, so ALSA's default was the card's analog jack,
  not PipeWire's output (the monitor). Linked into `/etc/alsa/conf.d`.
  Confirmed on behoweather: the stream now reaches PipeWire's default sink.
- **COSMIC Files listed "pengyos-data" and failed to open it.** The new 8 GiB
  root-b partition lay over the previous install's data volume and kept its
  btrfs signature. The installer now wipes root-b, and a udev rule hides
  PengyOS's own partitions (ESP, root slots, data) from UDisks.
- **Dead keys and Compose did nothing** (accented characters): every COSMIC app
  logged `couldn't find a Compose file for locale "en_US.UTF-8"`. libX11 (now in
  the Desktop for Xwayland) ships the table, but Buildroot's locale purge
  deleted it and `compose.dir`; the Desktop post-build restores them from
  staging. QEMU: 79 errors per boot before, 0 after.
- **Desktop rootfs 3000M → 3500M**: 92% full once Xwayland landed.
- **Root slots 4 GiB → 8 GiB** (installer; minimum disk 18.25 GiB): the NVIDIA
  Desktop was at 3.1 GiB. Existing installs keep 4 GiB slots until reinstalled.
- **Downloads vanished; COSMIC Files' sidebar was bare** (behoweather,
  2026-09-30). Nothing created the user folders: Firefox (Flatpak, granted
  `xdg-download`) saved into a ~/Downloads that did not exist on the host, so
  the file lived only inside the sandbox and was gone. New package
  `xdg-user-dirs`, run as the user at every session start; COSMIC Files lists
  the folders once they exist.
- **cosmic-monitor drew its graphs in the wrong places.** The image had no
  Vulkan loader (radv was built but unusable) and no Intel Vulkan driver, so
  wgpu fell back to its GL backend, which drew only the last canvas of a window
  — reproduced in QEMU; iced's tiny-skia renderer draws the same window right.
  Desktop now ships the Vulkan loader, anv (Intel) and lavapipe (CPU fallback)
  next to radv; Mesa writes one ICD manifest per driver (it wrote
  `radeon_icd..json`: Buildroot's meson cross file has no CPU name).
- **No way to manage printers.** COSMIC Settings has no printer page upstream.
  Network printers already worked (cups-browsed added the Brother MFC-L3720CDW
  on its own; every print dialog lists it); a "Printers" launcher now opens the
  CUPS admin pages, and members of `wheel` administer CUPS. Scanning works at
  the SANE level (sane-airscan finds the MFC); a scanning app comes from the
  Store (Flatpak).
- **No network printers or scanners ever appeared.** avahi (mDNS/DNS-SD) was
  not in the image, so CUPS was built `--with-dnssd=no` and cups-browsed / SANE's
  escl backend could discover nothing; the firewall also dropped mDNS. Added
  avahi + `sane-airscan` (driverless eSCL/WSD scanners) and an mDNS allow rule;
  driverless (IPP Everywhere / AirPrint) printers now appear in print dialogs on
  their own. COSMIC 1.8 has no printer settings page — adding printers by hand is
  the CUPS web page for now (US-DSK-13).
- **Blank keyboard-layout button on the lock screen.** COSMIC's `xkb_config`
  defaults to an empty layout (upstream's first-run setup writes one; PengyOS
  never ran it), so the locker had no layout to show. The Desktop now ships a
  system default (`us`); a choice in Settings overrides it.
- **Software rendering was Mesa's slowest rasterizer.** Only softpipe was built;
  llvmpipe (LLVM is already in the image) is now the fallback when there is no
  GPU driver — e.g. an NVIDIA-only machine before the NVIDIA extension. (The
  "corrupted" output seen under QEMU `-vga std` is a QEMU artifact; COSMIC renders
  correctly on a pure firmware framebuffer, `-device ramfb`.)
- **Missing fonts: emoji as empty boxes, COSMIC in DejaVu.** The `fonts`
  package was an empty stub (an odd Config.in symbol, no recipe, never enabled),
  so the image had only DejaVu: emoji without a DejaVu glyph were boxes, the rest
  monochrome, and COSMIC's UI fell back from Fira. New packages `font-fira`
  (Fira Sans, every weight, + Fira Mono — libcosmic's defaults) and
  `font-noto-color-emoji` (Noto Color Emoji 2.051, the single font file);
  FreeType already renders its PNG (CBDT) glyphs. The stub is gone.
- **A 0% battery icon on desktops** (behoweather, an N100 desktop). DMI and
  systemd identify it correctly as a desktop; the "battery" is a Logitech
  wireless receiver's peripheral (`hidpp_battery_0`, visible since the HID++
  driver fix). COSMIC's battery applet (epoch-1.8's upower subscription) said
  "no battery" once, then took the next UPower change as a battery update. Patch
  in `cosmic-patches/cosmic-applets/` (backport of cosmic-settings a366fc7): after
  "no system battery", ignore updates. The profiles' "Battery" label is COSMIC's
  name for power-saver, not a detection issue.
- **Empty desktop on some boots (no panel/dock) — the splash handoff raced the
  compositor.** `plymouth quit --retain-splash` only asks plymouthd to quit; on
  the N100 cosmic-comp sometimes started before plymouthd let go of DRM master
  (seatd: "Could not make device fd drm master: Device or resource busy"), ran
  "unprivileged" and could not modeset: the session died and restarted 3 s later
  (installed disk) or came up without panel and dock (live stick). Two faults:
  the quit is asynchronous, and on an installed system the handoff commands ran
  as the desktop user (ExecStartPre runs as User=), whom plymouthd ignores — the
  session only ever came up after failing once. They now run as root (`+`) and
  the session waits for plymouthd to exit (`plymouth --wait`, bounded to 10 s).
  On behoweather: 3/3 clean boots, desktop at ~8 s instead of ~23 s.
- **cosmic-notifications gave the panel only 1 s to connect** (upstream, still
  in epoch-1.9; cf. pop-os/cosmic-panel#635): a panel slow to start lost the
  notifications applet. 30 s now — first patch under
  `board/qemu-x86_64-desktop/cosmic-patches/` (applied to the host-built COSMIC
  sources before building).
- **No lock screen.** COSMIC's lock screen is `cosmic-greeter` (in locker mode,
  started by cosmic-session); its host build had failed on Sep 25 (no PAM
  headers) so it was never in the image, and Super+L / idle / lid lock did
  nothing. Built at epoch-1.9.1 and installed, with a `cosmic-greeter` PAM
  service; and `unix_chkpwd` is setuid now (Server layer `permissions.txt`) —
  Buildroot installs it 0755, so pam_unix could never have checked an
  unprivileged user's password.
- **A systemd <-> polkit dependency cycle broke any rebuild of systemd** (and a
  clean Desktop build). `BR2_PACKAGE_SYSTEMD_POLKIT` makes systemd depend on
  polkit, while our polkit override (logind session tracking) makes polkit wait
  for systemd's staging install; make dropped an edge and ran systemd's staging
  install before its build. The option is off now and `external.mk` passes
  `-Dpolkit=enabled` to systemd directly (it needs polkit only at runtime).
- **A 90 s boot stall on the Desktop** once systemd was rebuilt with TPM2
  support (tpm2-tss is in the Desktop; the previous systemd had been built before
  it and never had TPM2): `systemd-tpm2-generator` waits for `/dev/tpmrm0`
  whenever it believes the firmware has a TPM, and on a VM or a board whose
  firmware reports one that never appears, it timed out after 90 s. Nothing needs
  the TPM in early boot, so the Desktop overlay masks the generator.
- **Fragment options that never reached the kernel.** The new checker found
  them: the DesignWare I2C drivers (sat under an unset `I2C_DESIGNWARE_CORE`),
  so no I2C touchpads; no pinctrl driver at all, which I2C-HID touchpads need for
  their GPIO interrupt (Sunrisepoint ... Meteor Lake, AMD added, built in); the
  Logitech Unifying receiver and PlayStation controller drivers (needed
  multicolor LEDs / `HID_LOGITECH`); `ATLANTIC` (now `AQTION`);
  `USB_HIDDEV=m` (a bool); `ITCO_VENDOR_SUPPORT` (gone from 7.2).
- **rtw88 Wi-Fi firmware missing from the Desktop and Core images** although
  enabled: linux-firmware had been built before the option reached those
  defconfigs, and Buildroot never rebuilds a package whose options change.
  `pengyos-build configure` now removes the build dir of any built package whose
  `BR2_PACKAGE_*` options changed (`tools/pengyos-build`, `stale.py`).
- **Screenshot dialog mode buttons had no icons** (todo #88): the portal ships
  `screenshot-{selection,window,screen}-symbolic` in `data/icons`, but our
  `cosmic-portal` recipe installed only the binary. It installs them into
  hicolor now.
- **Files opened in the wrong app — images went to the text editor.** Buildroot's
  `shared-mime-info` installs only glib's compiled `mime.cache` to the target,
  not the text DB the freedesktop spec (and the Rust `xdg-mime` crate) read:
  `globs`, `globs2`, `magic`, `aliases`, the per-type `subclasses` dirs, …
  cosmic-files identifies a file's type via `cosmic::mime_icon` →
  `xdg_mime::SharedMimeInfo`, which parses those text files — so with them
  missing it could identify *nothing* and fell back to a special mime that
  CosmicEdit handles. Hence double-clicking a PNG opened the text editor while
  "Open With → Swayimg" (a path that doesn't guess the type) worked. Fix:
  install the full compiled DB from staging (`external.mk` post-install hook on
  `shared-mime-info`). (XDG/`gio` associations were correct all along — they use
  the compiled cache.)
- **`flash-usb.sh` skipped the hybrid MBR — so the N100 wouldn't enumerate the
  stick.** The guard checked `sgdisk -i 1 | grep -q EF00`, but `sgdisk -i`
  prints the GUID *name* (`(EFI system partition)`), never `EF00`, so the check
  always failed and the hybrid-MBR step (the 2026-09-27 fix for picky firmware)
  never ran. Match the description instead. Caught while flashing the Desktop
  installer to the N100 stick (2026-09-29); applied `sgdisk -h 1` by hand that
  time.
- **No HDMI audio — the monitor's speakers were unreachable** ("line out"
  was the only output in Sound settings). The kernel and ALSA were fine
  (`card 0` exposed `HDMI 0 [Display]` + HDMI 1-3), but PipeWire/WirePlumber
  exposed only a single generic "Analog Stereo" profile: WirePlumber defaults
  every card to ACP (`api.alsa.use-acp=true`), which for this HDA card builds
  no HDMI profiles, and the **ALSA UCM data** (`/usr/share/alsa/ucm2`) that the
  UCM path needs was absent (Buildroot ships no `alsa-ucm-conf`). Added the
  from-source `alsa-ucm-conf` data recipe (`package/alsa-ucm-conf/`, ucm2 tree
  → `/usr/share/alsa/ucm2`, version-pinned 1.2.16) and a board-overlay
  WirePlumber rule (`51-alsa-ucm.conf`, `api.alsa.use-acp=false`, scoped to
  PCI/HDA cards via `alsa_card.pci-*` so non-PCI devices keep the upstream ACP
  default) that selects the UCM path. Verified on a clean **reinstall** of the
  Desktop on the N100: the Display/HDMI sinks appear, WirePlumber routes to the
  Display port (`hw:0,3`), and HDMI audio **plays through the monitor's
  speakers**. (The earlier silence was on the pre-reinstall, in-place box, not
  an image defect.)
- **Flatpak apps never appeared in Applications.** The COSMIC session unit
  hardcoded `XDG_DATA_DIRS=/usr/local/share:/usr/share`, dropping Flatpak's
  export dir — so a Store-installed app had its launcher on disk
  (`/var/lib/flatpak/exports/share/applications/<id>.desktop`) but the panel's
  app grid (freedesktop lookup via XDG_DATA_DIRS) never saw it. Added
  `/var/lib/flatpak/exports/share` to the session's `XDG_DATA_DIRS`
  (system-scope installs; a system unit can't use `%h` for a home dir — it
  expands against the manager, giving `/root`, not `User=`).
- **`flatpak run` died with "Failed to execute child process bwrap"** — no
  Flatpak app could start. The Desktop stages the host's flatpak CLI + system
  helper, but not the two helpers flatpak EXECs for every run, so the sandbox
  had nothing to launch: `error: Failed to execute child process "bwrap" (No
  such file or directory)`, and with bwrap present, `bwrap: execvp
  xdg-dbus-proxy` → "Failed to sync with dbus proxy". Both are stock Buildroot
  2026.08 meson recipes, now selected in the Desktop layer
  (`BR2_PACKAGE_BUBBLEWRAP=y` + `BR2_PACKAGE_XDG_DBUS_PROXY=y`; bubblewrap
  installs `/usr/bin/bwrap` setuid, so it works even where unprivileged user
  namespaces are off). Verified on the flashed image: hot-staging the two
  binaries from the host made `flatpak run --command=sh …` reach `SANDBOX_OK`
  as the desktop user.
- **COSMIC Store could not install anything** ("Unit flatpak-system-helper.service
  not found"). Since the desktop runs as the installed user, system-wide
  installs go through flatpak's system helper, which D-Bus activates via
  systemd — and the image (flatpak is copied from the host) had the helper but
  not its unit. Shipped the unit (with the CLI's /usr/lib/compat libraries) and
  a polkit rule letting wheel install/update/remove apps without a password
  from their own session, as on Ubuntu/Fedora. Verified: Loupe installed from
  Flathub as the user. flatpak's install triggers (+ update-desktop-database)
  now ship too, so Store apps appear in "Open with".
- **No app opened images.** COSMIC has no image viewer: added swayimg (our
  package; native Wayland; PNG/JPEG/WebP/GIF/TIFF/BMP) and a system
  `mimeapps.list` (images → swayimg, text → COSMIC Edit, media → COSMIC Player,
  folders → COSMIC Files) plus the MIME index (`mimeinfo.cache`).
- **Installed Servers logged root in on the console.** tty1 and the serial
  console now auto-log-in only on live boots (the stick, a flashed image); an
  installed system (kernel line has `pengyos.data=`) asks for a login.
  `audit=0` on the kernel line: with PAM every login made an audit record the
  kernel printed over the console (nothing reads them — no auditd).
- **zsh's first-run wizard** greeted a new user's first terminal (and zsh's
  prompt showed `#`: logind gives every session CAP_WAKE_ALARM, which zsh's
  `%#` counts as privileged). New accounts get a starting `~/.zshrc` (history,
  completion, `~/.local/bin` on PATH, a `%`/`#` prompt by UID).
- **`pengyos-install image` over SSH on the Desktop stick** could run before the
  GUI had mounted the payload ("no install payload found"): the engine mounts
  the stick's PENGYOS-PAYLOAD partition itself when needed.
- **Core's tool stubs replaced real tools.** Core ships "not installed, use X
  instead" stubs, from its overlay. Overlays land after the packages and the
  rootfs merges all bin directories, so a stub overwrote the real binary of
  any tool the image did ship (Core's own `wipefs`; stacked, it would have hit
  Desktop's `sgdisk`, which the installer needs). Stubs are now installed by
  Core's post-build only where the tool is really missing.
- **Desktop GPU drivers built in:** amdgpu, radeon and nouveau were `=y` in the
  Desktop kernel fragment, so they probed before the rootfs and could never
  load their firmware (the i915 trap) — a black screen on real AMD/NVIDIA
  hardware. Now modules, like i915.
- **polkit never saw a logind session.** Buildroot's polkit recipe hardcodes
  `-Dsession_tracking=ConsoleKit`, so every user counted as outside an active
  local session: NetworkManager, Settings and Flatpak asked for admin auth (or
  refused) for the person at the desktop. `buildroot-external/external.mk` now
  overrides it to `logind` when systemd-logind is enabled.
- **Account merge kept the user in their groups.** The preinit account merge
  (first cut) took system groups wholesale from the image, which would have
  silently dropped the user from `wheel`/`seat`/`video` on every boot; it now
  merges by name, unions group members, and drops only stale system accounts
  (id < 1000) an older image had.
- **Shared SSH host keys (security).** The Desktop and Server images shipped SSH
  host keys generated at build time, so every machine installed from an image
  (and every stick) had the same host keys — anyone with the image could
  impersonate any PengyOS host. Keys are now generated per machine on first boot
  (`sshd-keygen.service`, before sshd); `post-build.sh` removes any from the
  image, and the installer deletes any it finds on the target. Hosts installed
  before this fix should run `rm /etc/ssh/ssh_host_* && ssh-keygen -A` and
  restart sshd (clients will see a changed host key, as they should).
- **Installer front-ends never installed.** The GUI listed no disks (hardcoded
  empty), had no Continue/Back past the Disk screen, reset the password field on
  every keystroke, and its "install" only wrote an `install.toml` (without the
  password); the TUI's `run` echoed its answers and exited. Both now drive the
  engine (see above). `pengyos-install` no longer declares console scripts named
  `install` / `plan` / `provision-plan` (a pip install shadowed coreutils'
  `install`). The engine's A/B `plan`/`install` path is unchanged and still not
  executable against a real disk — see its README.
- **Desktop: Light mode and the Appearance previews.** `cargo install` skips
  cosmic-settings' data, so the image had no system `CosmicTheme.*` defaults
  (choosing Light re-themed nothing) and no illustration icons (the Dark/Light
  buttons were empty). The hand-written hicolor `index.theme` also had no
  per-directory sections, so no hicolor-only icon resolved; the real
  `hicolor-icon-theme` package replaces it. An install where Light was already
  clicked must drop `~/.config/cosmic/com.system76.CosmicTheme.*` once.
- **Desktop: Restart / Power Off did nothing.** cosmic-osd calls
  `org.freedesktop.login1`; the image now builds `systemd-logind` (+ polkit
  support) alongside seatd.
- **Desktop: launcher and keyboard shortcuts were dead.** `pop-launcher` (the
  search backend behind cosmic-launcher) is now built and installed, and
  cosmic-comp's keybindings + cosmic-settings-daemon's `system_actions` are
  installed.
- **Desktop: 2-minute boot stall.** Buildroot's default `systemd-networkd` ran
  beside NetworkManager and `systemd-networkd-wait-online` timed out every boot;
  networkd is no longer built.
- Desktop polish: the session starts in `$HOME` (terminals opened in `/`); the
  `cosmic.desktop` session file no longer appears as a "COSMIC" app; the
  Workspaces stub is hidden and has its own dock icon; the restart dialog icon
  (`system-restart-symbolic`) resolves.
- Server image: `sshd` crash-loop (`Address already in use`) and the missing host
  keys (`no hostkeys available -- exiting.`) — see the SSH entry above.

## [0.1.0] — 2026-09-17 — "boot to a console" (the M1 milestone)

The first milestone: **one reproducible, human-watched source → boot pipeline,
end to end, on physical hardware.** Definition of done — all three met:

1. **Build from pinned sources** — `pengyos-build build pengyos-core-m2` →
   `bzImage` + `rootfs.ext2` + `pengyos-m2-x86_64.img` (a bootable GRUB/genimage
   GPT disk), from committed sources, glibc, pinned **Buildroot 2026.08**. `rc=0`.
2. **Boot headless** — `pengyos-qemu-verify boot … --uefi` reaches
   `pengyos-m2 login:` (systemd): `reached-login` PASS, `no-kernel-panic` PASS.
3. **Real hardware** — the same image boots to a console on a physical machine,
   an **Intel N100 mini-PC ("behoweather")**.

_Real-hardware boot facts (N100, 16 GB, UEFI, ethernet):_ console on the monitor
(`fbcon: i915drmfb (fb0) is primary`), auto-login root; NIC up on **DHCP**
(`10.0.23.4`) with sshd reachable on `0.0.0.0:22`; `systemd` PID 1,
`is-system-running = running`, no failed units; **idle RAM ≈ 224 MB of 16 GB**
(the US-CORE-1 acceptance criterion).

_Re-verified 2026-09-21:_ the rebuilt Core image (1 GiB rootfs + installer/rescue
kit + `python3`, sha256 `7a45abc6…`) was written to USB and booted on the same
N100 — same console/login, DHCP and key-only sshd, now with the full-screen GRUB
menu and the 16×32 console font. Flashing required the now-mandatory post-`dd`
`sgdisk -e` GPT repair (see
[`scripts/flash-usb.sh`](scripts/flash-usb.sh)).

### Added
- **PengyOS Core** — the shared minimal base (systemd userspace: glibc, D-Bus,
  `systemd-networkd`/`resolved`, chrony, journald, udev), built from pinned
  sources with Buildroot 2026.08 (Linux 7.2.5).
- **PengyOS Core M1** — the earlier minimal busybox console target, kept as the
  smallest reference build.
- **Bootable image pipeline** — `pengyos-build` produces a GPT/EFI disk image
  (GRUB2 + kernel + ext4 root); `pengyos-qemu-verify` boots it headless in
  QEMU/KVM and asserts readiness.
- **Real-hardware boot** — see the facts above.
- **Provenance groundwork** — a signed SBOM embedded in the image
  (`pengyos-sbom`), an append-only attestation log (`pengyos-attest`), and a
  pinned component manifest (`pengyos-pins`).
- **The toolkit** — the first waves of the Ralph-built tool set under
  [`tools/`](tools/) (build/verify harness, provenance, curation, install/update,
  Desktop/COSMIC packaging).

### Fixed — the M1→M2 integration findings (2026-09-16 → 09-17)

Ten issues found while turning the first builds into a bootable, reachable Core
node. Kept here as the build's own history:

1. **`external_tree` path** — resolved by putting the canonical `targets.toml` at
   the repo root, next to `buildroot-external/`.
2. **Host `install` was uutils coreutils** — worked around with a
   `~/.local/bin/install → gnuinstall` shim; the permanent fix is a root repoint.
3. **Silent glibc → uClibc fallback** — pinned Buildroot **2026.08** (kernel
   headers 7.1 ≤ kernel 7.2.5) so the build selects glibc, not uClibc.
4. **Upstream mirror flakiness** — mitigated by priming from
   `sources.buildroot.net`; a pinned local mirror remains a worthwhile TODO.
5. **Stale manual build state** — the tool builds under
   `~/build/pengyos/output/<target>/`; the old 2026-09-12 hand-built tree is
   separate and must not be confused with it.
6. **M2 wasn't buildable** — folded into the single `BR2_EXTERNAL` tree +
   `targets.toml`.
7. **No remote access, no NIC config** — added `sshd` (key-only, with build-time
   public-key injection) and `systemd-networkd` DHCP.
8. **No provenance** — `pengyos-build sbom` (legal-info + show-info → SPDX /
   CycloneDX, signed) and embedded into the image.
9. **Blank screen on real hardware** — the kernel had no framebuffer console;
   added simpledrm + fbcon (crucially `CONFIG_SYSFB_SIMPLEFB`) and a
   `getty@tty1`.
10. **Shipped firmware never loaded** — drivers were built-in and probed before
    the rootfs was mounted; made `i915` / `cfg80211` / `iwlwifi` **modules** and
    shipped a `linux-firmware` subset. i915 now loads DMC/GuC/HuC cleanly.

> HTTP references for this milestone: agent-memory posts
> `8480c912b587421f1d010000` (real-hardware boot), `48550b6a1895432c12010000`
> (M2 built), `e7de77772c5691f418010000` (SBOM),
> `44e943872f4b187016010000` (US-CORE gap analysis). Commits: `ed6d4ab`,
> `55616cc`, `62296cf`, `d75949e`, `ce873c7`.

