# PengyOS Skill

**How this machine works.** PengyOS is not a Debian, Ubuntu, Fedora or Arch
derivative — it has its own storage model, its own update path, and no package
manager in the familiar sense. Answering a PengyOS question with generic Linux
habits is the main way to get it wrong, so read this before touching system
files, installing anything, or explaining what you are running.

```sh
cat /usr/share/pengyos.txt   # this edition's own one page: start here
cat /etc/os-release          # edition, IMAGE_ID, IMAGE_VERSION, BUILD_ID
cat /proc/cmdline            # which root slot booted, and that this is PengyOS
ls /etc/pengyos/             # this machine's own config
```

`/usr/share/pengyos.txt` is written when the image is built, from what the image
holds: the commands this edition ships, what it leaves out on purpose (and what to
use instead), and the package list (`/usr/share/pengyos/packages.txt`). Where this
skill and that page disagree about this machine, the page is right.

## What it is

A Linux distribution built **from source with Buildroot** — assembled, not
derived. Every component is chosen on its merits and justified in writing; the
image ships with an SBOM and a signed attestation. Three editions that nest:

```
CORE   = the base: systemd, key-only sshd, Python 3, a default-deny firewall
         (pengyos-firewall opens a port), chrony, firmware
SERVER = Core + tmux/mosh/zsh/git/ripgrep/fd/bat/eza/zoxide/jq (+ fzf, starship and the zsh plugins on the comfort profile), rootless podman,
         distrobox, QEMU/KVM VMs (pengyos-vm, pengy-vmm), restic backups,
         alerts, fwupd, gdb/perf, systemd-oomd, the daily update check,
         pengy-web, Wi-Fi (wpa_supplicant), laptop-as-server care (lid ignored,
         battery limit, clean poweroff on low battery, screen off when idle)
DESKTOP= Server + every port above 1024 open, the COSMIC Wayland session, PipeWire, BlueZ, CUPS, Wi-Fi,
         Mesa/Vulkan, Flatpak + Flathub, Plymouth splash, the Pengy app, Waddle (Ladybird),
         Godot Engine 4.8 + pack-in GDScript games, PengyOS apps (Machines, Updates, Disks, Paint, Secrets, ...),
         RDP, pengyos-screen (agents at the screen), pengyos-rgb (RGB lighting), earlyoom
```

`…-nvidia` variants of Server and Desktop carry NVIDIA's open driver (Turing and
newer). x86_64 UEFI only.

## The storage model — the part that changes every answer

```
ESP        vfat   GRUB, grub.cfg, grubenv (which slot boots)
root-a     ext4   the system image, mounted READ-ONLY   ← /
root-b     ext4   empty until the first update
data       btrfs  everything that is *this machine*     ← never touched by an update
```

`data` holds one btrfs subvolume per area — `etc`, `var`, `home`, `root` — and
the system assembles them at boot (`init=/usr/lib/pengyos/preinit`):

- **`/` is the read-only image.** `/usr` cannot be written, not even by root.
- **`/etc` is an overlay**: the image's `/etc` as the lower layer,
  `/data/etc/upper` as the upper. Your edits land on `data` and survive updates.
  `mount | grep ' /etc '` showing `overlay` is the fingerprint of a PengyOS box.
- `/home`, `/var`, `/root` are binds of the `data` subvolumes.
- Swap is zram.

**Three tiers, and they decide what you may change:**

| Tier | Surface | Who changes it |
|---|---|---|
| 0 — base | kernel, libraries, the image | nobody at runtime; a signed image written to the other slot |
| 1 — machine | `/etc`, services, users' data, firewall, units | the admin (or Pengy), freely — it is all on `data` |
| 2 — trust root | signing keys, accepting a release, privilege changes | a human signs; never automate these |

## Updates

```sh
pengyos-update status            # version, channel, slots (sudo for the slots)
pengyos-update check             # is a newer signed release out?
sudo pengyos-update apply        # write it to the other slot and boot it once on trial
sudo pengyos-update apply --from DIR   # offline: a copy of the release on a stick
sudo pengyos-update apply --version YY.MM.N   # exactly that release (also older)
pengyos-update confirm           # keep the slot that just booted (runs at boot)
sudo pengyos-update rollback     # make the other slot the default again
sudo pengyos-update channel      # testing | stable  (writes /etc/pengyos/update.conf)
sudo pengyos-update auto on      # unattended: daily at 04:00, a release 3 days old (--at, --soak); off by default
```

An update that fails to reach `multi-user.target` falls back to the old slot by
itself. Releases are checked against PengyOS's signing key in
`/usr/share/pengyos/keys` before anything is written. **`apply` changes the
running system — confirm the user wants it first.** Core cannot update in place
yet.

## Where to find everything

| Path | What |
|---|---|
| `/etc/os-release` | `ID=pengyos`, `VARIANT`, `IMAGE_ID`, `IMAGE_VERSION`, `BUILD_ID` |
| `/etc/pengyos/` | this machine's config: `update.conf`, `autologin.conf`, `backup.toml` + `backup.d/` (backups), `monitor.conf`, `buildroot.config` |
| `/usr/lib/pengyos/` | the boot machinery: `preinit`, the `update.d/` steps, session scripts |
| `/usr/share/pengyos/` | signing keys, guest definitions (`guests.d/`), `packages.txt`, `examples/` (a router), and `skills/`: the current version of these skills |
| `/data/` | the btrfs data partition (mounted as `/etc` upper, `/home`, `/var`) |
| `/efi` | the ESP, automounted on access (fwupd stages UEFI capsules here) |
| `/etc/skel/` | what a new user's home starts with (`.zshrc`, `.bashrc`, `skills/`) |
| `~/.config/pengy/` | Pengy's config + chats; `~/skills/` for the skills |
| `~/skills/` | yours. At each login `pengyos-skills` brings the image's skills up to date there: a file you never changed is replaced, one you edited is kept and the new one put beside it as `NAME.pengyos-new`, a skill you deleted stays deleted |
| `/usr/libexec/pengyos/` | the helpers behind the panels and the installer |

The **source of truth is the repository**, not this machine: `SPEC.md`,
`docs/`, `tools/` (one tested project per directory), `buildroot-external/`
(boards, defconfigs, recipes). It lives on the build host at `/data/PengyOS`;
`/etc/pengyos/buildroot.config` records which config built this image. Public
site: <https://pengyos.catbee.ca>.

## Commands this image ships

| Command | What |
|---|---|
| `pengy-cli` / `pengy-web` / `pengy` | the assistant (CLI / web / Desktop app) |
| `pengyos-update` | the updater (above) |
| `pengyos-services status [--json]` | what this machine serves: every unit, container and VM, whether it starts after a reboot, its ports, whether the firewall lets the LAN in, and each problem with its fix (sudo: every user's) |
| `pengyos-firewall status [--json]\|allow PORT[/udp] [--from CIDR]\|remove PORT` | the default-deny firewall (ssh and mDNS open; Desktop also every port above 1024); `allow`/`remove` need sudo; one file per port in `/etc/pengyos/nftables.d/`. A container's published port stays closed to the LAN until allowed |
| `pengyos-ssh-password status\|on\|off` | Server/Desktop: password logins over SSH for people's accounts (never root); keys only by default |
| `pengyos-postmortem [--boot N] [--json]` | why did a session or a burst of processes end (OOM, crash, logout)? Reads the journal |
| `dx CMD` / `dx --shell` / `dx -g NAME CMD` | one command (or a shell) in the `dev` guest, or another guest, in the current directory |
| `pengyos-install` | the install engine (`disks`, `image`) — what the installers drive |
| `pengyos-install-tui` | the console installer (`install`) |
| `pengyos-autologin on\|off` | Desktop: skip the login screen at boot and the lock screen on sleep/idle |
| `pengyos-webui status\|on\|off` | Server/Desktop: serve the Pengy web UI as a user, on `http://127.0.0.1:5000` (no login — see Gotchas) |
| `pengyos-backup status\|run\|snapshots\|restore\|kit` | Server/Desktop: restic backups of the jobs in `/etc/pengyos/backup.d` (`system`, `home`; `enable JOB`) to the repository in `/etc/pengyos/backup.toml` (`init --repo`), read from btrfs snapshots; nightly 02:30; `status --json`. Restores go to `/var/tmp/pengyos-restore-*` unless `--in-place` |
| `pengyos-alert status\|test\|send` | Server/Desktop: alerts over ntfy/mail (`/etc/pengyos/alert.conf`, secrets in root-only `alert.cred`); smartd, failed timers and full disks already call it; your units join with `OnFailure=pengyos-alert@%n.service` |
| `pengyos-shares status\|add\|remove\|passwd` | Server/Desktop: share folders over SMB (the kernel's ksmbd; no Samba server) — see Gotchas |
| `pengyos-vm list\|create\|start\|ssh\|console\|stop` | Server/Desktop: VMs in `~/vms`, NAT or `sudo pengyos-vm bridge enable` (wired only); `loginctl enable-linger` (no sudo) or they stop at logout. `--json` on `list`/`show`; `create --progress` prints JSON progress lines |
| `pengyos-vm iso list\|add FILE\|URL\|remove` | the ISO library in `~/vms/isos`; `create NAME --iso NAME` takes a name from it |
| `pengyos-vm snapshot NAME create [LABEL]\|list\|revert sN\|delete sN` | disk snapshots (not memory), running or not; revert and delete take the ID (`s2`), not the label |
| `pengyos-vm vnc NAME` | the VM's screen is a socket only you can open (`~/vms/NAME/vnc.sock`, no port): prints the `ssh -N -L` line for a viewer elsewhere. Serial output is in `~/vms/NAME/console.log` |
| `pengy-vmm url` / `systemctl --user enable --now pengy-vmm` | the VMs in a browser on 127.0.0.1:5100 (token in the URL): create, ISO upload, snapshots, and each VM's screen (noVNC) |
| `pengyos-machines` | Desktop: the Machines app (VMs with their screen and serial console, dev boxes, containers and Quadlet services incl. `.pod`/`.kube`). `--list [--json]` prints what it would show |
| `coredumpctl list\|info PID\|debug PID` | Server/Desktop: crashes keep a core dump with a stack trace; `gdb`, `perf`, `eu-stack` are installed. Your own processes (rootless containers included) need no sudo; others' do (ptrace_scope 1). `gdb -p` freezes every thread: on a live service use `perf top -p` or `eu-stack -p` |
| `pengyos-remote status\|password\|on [--local]\|off\|approve` | Desktop: incoming remote desktop (RDP) of the logged-in session; run as the user. `pengyos-remote-desktop` is the unified RDP + VNC client and server app (`list [--json]`, `add`, `remove`, `connect <name\|rdp://\|vnc://>`, `--status`). `approve` (over SSH) allows incoming RDP when nobody is at the screen |
| `pengyos-sync status\|id\|enable\|disable\|devices\|pair\|unpair\|profiles\|profile\|folders\|pending\|publish\|subscribe\|unsubscribe` | Server/Desktop: first-class OS file & profile sync over Syncthing. Macro Profiles (`documents`, `pictures`, `browser`, `themes`, `skills`) auto-link across paired machines; `publish <path>` and `subscribe <id> <path>` sync arbitrary folders (like `~/Personal`). Add `--json` for structured output |
| `pengyos-mail sync\|list\|search\|read\|send\|mark-read\|delete\|accounts` | Desktop: IMAP/SMTP email client + local SQLite cache + notifications (`--json` on list/search/read/accounts; credentials stored in `pengyos-secrets`) |
| `pengyos-calendar today\|upcoming\|search\|add\|delete\|import\|calendars\|sync\|remind` | Desktop: local + CalDAV calendar with `.ics` import and desktop reminders (`--json` on today/upcoming/search/calendars) |
| `pengyos-proton runners\|runner\|steam\|prefixes\|prefix\|run\|tool\|shortcut` | Desktop: manage GE-Proton runners (SHA-512 verified), Steam `compatibilitytools.d`, and isolated Windows prefixes over `umu-launcher` (`--json` on list commands) |
| `pengyos-screen status\|allow\|revoke\|shot\|click X Y\|type TEXT\|key COMBO\|windows` | Desktop: see and drive the desktop (screenshots as PNG, then click by its pixel coordinates). Off until the person allows it: `allow` at the desktop (COSMIC asks; they pick the screen, then Allow), or `allow --output NAME` over SSH. Input is refused while the session is locked; ask the person to unlock. `shot --crop X Y W H --scale 0.5` for a small picture (it prints how to map its points back); after an action, `wait --region X Y W H` (add `--change` for slow ones) instead of a fixed sleep: whole-screen waits trip on apps that repaint by themselves. Prefer this to grim or `/dev/uinput` |
| `say "TEXT"` / `echo TEXT \| say` | Desktop: speak out loud (English, offline). Returns when the speech has ended; goes through speech-dispatcher, so calls queue instead of talking over each other and the model stays warm (first call ~3 s slower). `-v NAME` (`say --voices`), `-s 1.2` faster, `-o FILE.wav` to write instead of play, `-q` no stderr chatter. Keep it to a sentence or two: a status, a finish, a question for the person. `spd-say -C` stops what is speaking |
| `pengyos-rgb devices\|set COLOR\|play FILE\|off\|stop\|status` | Desktop: RGB lighting (keyboards, mice, GPUs, RAM, motherboards, strips; whatever OpenRGB supports), no sudo. For "make my lights do X": `pengyos-rgb devices` to see what is there, write a TOML scene (read `/usr/share/doc/pengyos-rgb/scenes.md` first; `pengyos-rgb example aurora` is a model), `pengyos-rgb validate FILE`, then `play FILE` (`-` for stdin). Fifteen scenes are built in (`pengyos-rgb example` lists them: aurora, ocean, calm, focus, campfire, lava, sunset, starfield, storm, rainbow, neon, code-rain, party, christmas, halloween): `play storm` plays one; start from the closest when writing a new one. `set purple --target keyboard` for one colour. `--keep` makes it last after a restart (`forget` undoes). Read what `play` prints: it names targets that matched nothing. Flashing above 3 a second is refused (seizure risk). Fans or strips on a motherboard header show as an addressable zone with 0 LEDs: ask the person how many LEDs, then `pengyos-rgb resize "motherboard/header 1" N` (kept). The first call starts OpenRGB and can take ~20 s. The OpenRGB app must not run at the same time. The Lighting app (`pengyos-lighting`) is the same with buttons, for people who would rather click |
| `pengyos-sharing` | Desktop: the File Sharing window over pengyos-shares (`--list` prints the same as text) |
| `pengyos-fans` | Server/Desktop: which fans can be controlled and how they are set. `sudo pengyos-fans detect` maps each fan control to its fan (spins each up for a few seconds), then `sudo pengyos-fans profile quiet\|balanced\|full\|firmware`; `name`, `role`, `follow CHANNEL cpu+gpu` per fan. Laptops: firmware profiles only. Mini PCs: nothing to control |
| `pengyos-hwmon --check` | Server/Desktop: every temperature, fan, voltage, clock and power reading as text, with each device's limit and where it came from (`pengyos-hwmon` alone is the live view for a person) |
| `pengyos-guest list\|apply [NAME]\|enter NAME\|export\|destroy` | declarative distrobox guests (`apply` creates and provisions them from `/usr/share/pengyos/guests.d`); `dev` is the box with compilers, `cuda` (NVIDIA editions) the one with a GPU. `list` shows declared guests that are not created yet and marks a GPU guest `[GPU]`; `dx --list` is the same |
| `distrobox create\|enter` | a full distro userspace sharing `$HOME` |
| `flatpak install flathub <app>` | third-party GUI apps (Desktop) |
| `pengyos-gpu-memory status\|set max` | AMD: how much system RAM the GPU may map (APUs; takes a reboot) |
| `pengyos-themes` | Desktop: icon themes, colour themes and Looks, with undo |
| `godot` / `pengy-games` | Desktop: **Godot Engine 4.8** (full 2D/3D GDScript IDE + runtime, Vulkan/GLES3, Wayland, audio, gamepads) is built into the base image, powering all 24 pack-in games in `/usr/share/pengyos-games/` (`pengy-floe`, `pengy-blocks`, `pengy-merge`, `pengy-invaders`, `pengy-lander`, `pengy-pong`, `pengy-rogue`, `pengy-solitaire`, `pengy-raid`, `pengy-race`, `pengy-hopper`, `pengy-revenge`, `pengy-command`, `pengy-breaker`, `pengy-sweeper`, `pengy-sokoban`, `pengy-freecell`, `pengy-chomp`, `pengy-asteroids`, `pengy-serpent`, `pengy-climber`, `pengy-pinball`, `pengy-swarm`, `pengy-defense`). Run `pengy-<game> --remix` (or press `G` in-game) to copy a game to `~/Games/<game>` and open it in the Godot Editor. To build a new game on the fly with a user/kid, scaffold plain-text `project.godot`, `main.tscn`, and `main.gd` in `~/Games/<name>/` (no compiler or dev guest needed — use `gl_compatibility` / `--rendering-driver opengl3` for instant 2D startup, or Vulkan Forward+/Mobile for 3D), syntax/smoke-check with `godot --headless --path ~/Games/<name> --quit`, run with `godot --display-driver wayland --path ~/Games/<name>`, or open in the IDE with `godot --editor --path ~/Games/<name>` |
| `fwupdmgr get-updates\|update` | Server/Desktop: firmware (UEFI, SSDs, docks); the Desktop's Firmware app does the same |
| `pengyos-dri-prime CMD` / `prime-run CMD` | Desktop: run an app on the discrete AMD / NVIDIA GPU |

## How to install things — four lanes, in trust order

There is **no apt, dpkg, pacman or dnf here, and `/usr` is read-only.** Never
propose `apt install`, `pip install` into system paths, or editing files under
`/usr` as a fix.

1. **Recipes (Lane 1)** — everything with source is a Buildroot recipe in the
   repo. Adding a package means changing the definition and building a new
   image; it is build-host work, not a change to a running machine.
2. **Upstream artifacts (Lane 2)** — a vendor's own prebuilt binary, pinned by
   hash and isolated in its own prefix.
3. **Sandboxed apps (Lane 3)** — **Flatpak** from Flathub is the primary way to
   add a GUI app on Desktop (Waddle is the built-in default browser; Firefox is available in App Store); AppImage works too
   (FUSE is present). On Desktop, `pengyos-appimage integrate APP.AppImage`
   adds one to the app launcher where it sits, and when one will not start,
   `pengyos-appimage check APP.AppImage` names the libraries it needs that the
   image lacks (exit 4). It never runs the AppImage.
4. **Guests (Lane 4)** — anything needing a full distro userspace: `podman`
   rootless, `distrobox`, `pengyos-guest`. **Compilers and build toolchains live
   in the `dev` guest** (`pengyos-guest enter dev`), which shares `$HOME` and
   feels native — the base image has no compiler by design.
   A service that should run at boot (a database, Jellyfin) is a Quadlet file,
   `~/.config/containers/systemd/NAME.container` with `[Install]
   WantedBy=default.target`, then `systemctl --user daemon-reload` and `start
   NAME`. With `loginctl enable-linger` (no sudo needed) it starts at boot with
   nobody logged in. A published port is still closed to the LAN until
   `sudo pengyos-firewall allow PORT --from CIDR`.

For a user's own tools, `pip install --user`, `venv`, and `uv` work against
Core's Python. Installing a binary that runs with system access is a Tier-2 act
— say so and let the human decide.

## Gotchas

- **Out of memory is handled before the kernel's killer.** Server:
  systemd-oomd stops the service or container using the most once swap is
  nearly full (`oomctl` shows what it watches); `sshd` and `pengy-web@` are
  never picked. Desktop: earlyoom instead (oomd would kill the whole COSMIC
  session, one cgroup): browser tabs and Electron apps first, the session's own
  processes never (`/etc/default/earlyoom`). A service that vanished under
  memory pressure shows in `journalctl -u systemd-oomd` or `-u earlyoom`.
- **`pengyos-webui` serves a UI with no login.** `sudo pengyos-webui on
  [USER]` runs `pengy-web` as that user at boot, on `127.0.0.1:5000`; `off`
  stops it, `status [--json]` says what is running. The UI has no login and
  exposes `run_bash`/`run_python`, so anyone who can reach the port runs tools
  as that user: loopback is the only default, `--host` is an unauthenticated
  network bind that has to be typed on purpose, and `status` prints the bind.
  State is `/etc/pengyos/webui.conf` (Tier 1, survives updates). Core has no
  `pengy-web` and no `pengyos-webui`.
- **`/usr` is read-only.** A "fix" that edits `/usr` cannot work; the mutable
  surface is `/etc` (Tier 1) and the data partition.
- **Stopgaps until an image ships the fix go in `/usr/local`** (it is
  `/var/usrlocal`, on data, kept across updates): a program in
  `/usr/local/bin` (first on `PATH`), a library in `/usr/local/lib` (then
  `sudo ldconfig -X`), firmware in `/usr/local/lib/firmware` laid out like
  `/lib/firmware` (the kernel looks there first; reload the module). Another
  library directory goes in `/etc/ld.so.conf.d/NAME.conf`. These win over the
  image's own files and never expire, so tell the human what you put there,
  and remove it once an update ships the real fix.
- **Scheduling is systemd timers; there is no cron or `at`.** A recurring job
  is a `.service` + `.timer` pair (`OnCalendar=`, `Persistent=true`) in
  `~/.config/systemd/user/` (as the user; `loginctl enable-linger` once so it
  runs while logged out) or `/etc/systemd/system/` (as root). A one-off is
  `systemd-run --user --on-active=2h CMD`. Check a schedule with
  `systemd-analyze calendar '...'`; the `crontab` command prints the mapping.
  Cron inside a distrobox guest never fires (no init there).
- **Wi-Fi on the Server is wpa_supplicant + networkd, not NetworkManager.**
  One `wpa_supplicant-nl80211@<iface>.service` per Wi-Fi interface, config in
  `/etc/wpa_supplicant/wpa_supplicant-nl80211-<iface>.conf` (root-only: it holds
  the password; the installer writes it for the network it joined). Join or
  change networks with `sudo wpa_cli -i <iface>` (`scan`, `scan_results`,
  `add_network`, `set_network`, `save_config`); networkd gives the address
  (`networkctl status <iface>`). `iw dev` shows the radio and its link. There
  is no `nmcli` on the Server.
- **SMB: ksmbd serves, Samba only on the Desktop as a client.** Share a folder
  with `sudo pengyos-shares add NAME /path [--read-only] [--user U]`, then
  `sudo pengyos-shares passwd U` (a share password, NOT the login one; `--stdin`
  for scripts). It owns `/etc/ksmbd/ksmbd.conf` + `ksmbdpwd.db`, enables
  `ksmbd.service` with the first share and opens 445 to LAN ranges only; the last
  `remove` undoes both. No guest shares, no SMB1. To mount someone else's share:
  `mount.cifs` with `credentials=` (a 0600 file; the kernel alone ignores that
  option and fails with -13), or `smb://host/share` in Files on the Desktop.
  `smbclient -L host -U user` (Desktop) tells "the share" from "this machine".
- **A laptop server ignores its lid, holds its battery at 80% and blanks its
  screen.** Closing the lid does nothing (`/usr/lib/systemd/logind.conf.d/
  60-pengyos-lid.conf`; override in `/etc/systemd/logind.conf.d/`). The charge
  limit is `LIMIT=` in `/etc/pengyos/battery.conf` (100 = charge to full), applied
  by `sudo systemctl restart pengyos-battery-limit` and only where the laptop's
  platform driver offers `charge_control_end_threshold` (`journalctl -u
  pengyos-battery-limit` says which). On battery alone it powers off cleanly at
  5% (`SHUTDOWN_AT=` in the same file, `off` to disable; `sudo systemctl restart
  pengyos-battery-shutdown`), so a power cut never ends in a dead battery
  mid-write. The console screen switches off after 5
  idle minutes (`pengyos-console-blank.service`); a key brings it back. None of
  this runs on the Desktop.
- **A Desktop with no monitor gets a virtual 1920x1080 display.** Booted
  headless, or with the monitor asleep and off HDMI, it makes the last HDMI port
  (else DVI or VGA; never DisplayPort) a virtual display before the login screen,
  so the desktop starts and `pengyos-remote` has a screen to show; without one,
  cosmic-comp exits and nothing draws all boot. A monitor plugged into another
  port replaces it; one in that same port shows at 1920x1080 until a restart.
  `journalctl -b -u pengyos-virtual-display` says what it did;
  `VIRTUAL_DISPLAY=off` in `/etc/pengyos/display.conf` turns it off.
- **GPU compute runs in containers; the toolkits are not on the host.** NVIDIA
  (Server/Desktop NVIDIA): to build or run GPU code (CUDA, PyTorch,
  `torch.compile`, llama.cpp) use the **`cuda` guest**: `pengyos-guest apply cuda`
  once, then `dx -g cuda CMD`. It shares the host driver; **`dev` has no GPU** —
  don't wire libcuda into it by hand. To run a ready-made image:
  `podman run --device nvidia.com/gpu=all IMAGE` (CDI). Driver libraries live in
  `/usr/lib` (`libcuda.so.1`), on the host and in the guest, never
  `/usr/lib/x86_64-linux-gnu`: an `ls` of the Debian path finding nothing is not
  evidence of a missing driver. Find a library with `ldconfig -p | grep NAME`.
  AMD (ROCm: gufo, halogen, llama.cpp-rocm, PyTorch): `podman run --device /dev/kfd
  --device /dev/dri --group-add keep-groups --ulimit memlock=-1:-1 IMAGE`; ROCm is in
  the image. An APU (Strix Halo, Ryzen iGPU) only gets about half of RAM for the GPU
  until `sudo pengyos-gpu-memory set max` and a reboot; keep the BIOS UMA frame
  buffer at its minimum. Don't suggest `amd_iommu=off`: it removes the NPU.
- **sshd is key-only by default** (password logins over SSH are off). A user with
  no key in `~/.ssh/authorized_keys` can log in at the console and not over SSH.
  On Server and Desktop, `sudo pengyos-ssh-password on` lets people's accounts log
  in with a password too (root never); `pengyos-ssh-password` says which is on and
  how to set up a key; `off` refuses until some account has one. Suggest keys
  first, but don't lecture someone who just needs to get in.
- **This machine cannot rebuild its own image.** COSMIC is a Buildroot package
  and the PengyOS apps are built on the build host; a Desktop has no COSMIC source
  and no cargo toolchain for it. A change to the image is a change to the
  repository and a new release.
- **Reboots, firmware writes, destructive removals, keys and spending are the
  operator's call** in every zone — propose them, don't run them.
- **A live fix belongs in the repo.** Something you repaired on this machine
  (a fragment, an overlay file, a unit) is worth carrying back into the
  definition so the next image already has it.
