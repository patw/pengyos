#!/bin/sh
# PengyOS Desktop — post-build (runs after the rootfs is assembled).
#
# Runs AFTER Core's and Server's post-build (configs/layers/ stacks the
# scripts). Core's does the common work (SSH keys, host keys, provenance, SBOM,
# tool stubs); this one makes the image the Desktop: hostname, os-release, GRUB
# menu, COSMIC, the installer, the hardware and developer bits.
set -e

TARGET_DIR="$1"

# COSMIC is the `cosmic` package (package/cosmic), which installs the binaries. Its
# build dir holds every component's source (COSMIC_SRC, read below for schemas,
# icons, desktop files). The PengyOS GUI apps are still built with cargo on the
# build host by scripts/build-cosmic.sh, into $PENGYOS_COSMIC_BUILD/install-gui.
GUI_BUILD="${PENGYOS_COSMIC_BUILD:-$HOME/cosmic-build}"
COSMIC_INC="$(dirname "$0")/../../package/cosmic/cosmic-sources.inc"
COSMIC_SRC="${BUILD_DIR}/cosmic-$(sed -n 's/^COSMIC_VERSION = //p' "${COSMIC_INC}")"

# Hostname (belt-and-braces alongside BR2_TARGET_GENERIC_HOSTNAME).
echo "pengyos-desktop" > "${TARGET_DIR}/etc/hostname"

# --- Brand /etc/os-release as PengyOS Desktop ------------------------------------
# Buildroot ships a generic "Buildroot <version>" os-release; board/common's
# writer replaces it (and the /usr/lib copy) from the repository's VERSION.
# The NVIDIA edition shares this board: name it apart (IMAGE_ID is what an
# update feed matches, and an NVIDIA machine must only take NVIDIA images).
# PENGYOS_VARIANT / PENGYOS_VARIANT_ID override the guess. The merged universal
# desktop image carries the NVIDIA packages but must present itself as plain
# Desktop; publishing those same bytes under the legacy -nvidia id is
# update-publish's job (--also-publish-as), not the image's.
if [ -n "${PENGYOS_VARIANT:-}" ] && [ -n "${PENGYOS_VARIANT_ID:-}" ]; then
    _variant="${PENGYOS_VARIANT}"
    _variant_id="${PENGYOS_VARIANT_ID}"
elif [ -x "${TARGET_DIR}/usr/bin/nvidia-smi" ]; then
    _variant="Desktop NVIDIA"
    _variant_id=desktop-nvidia
else
    _variant=Desktop
    _variant_id=desktop
fi
sh "$(dirname "$0")/../common/os-release.sh" "${TARGET_DIR}" "${_variant}" "${_variant_id}"

# Bootable image: install our GRUB menu once grub2 has staged efi-part/ in
# BINARIES_DIR (same pattern as Core). Requires BR2_TARGET_GRUB2_X86_64_EFI.
BOARD_DIR=$(dirname "$0")
if [ -d "${BINARIES_DIR}/efi-part/" ]; then
    cp -f "${BOARD_DIR}/grub-efi.cfg" "${BINARIES_DIR}/efi-part/EFI/BOOT/grub.cfg"
    cp -f "${BOARD_DIR}/grub-pengyos.pf2" "${BINARIES_DIR}/efi-part/EFI/BOOT/grub-pengyos.pf2"
fi

# --- AppImages: inspect, add to the launcher, find missing libraries -----------
# tools/pengyos-appimage, a stdlib-only Python package installed like the
# installer and updater (Server's post-build): copied into site-packages with a
# /usr/bin wrapper. It never runs or unpacks an AppImage; it reads the payload
# in place (zstd payloads need Python 3.14's compression.zstd, which the image
# has). `check` is the answer to "why won't this AppImage start".
PENGYOS_TOOLS="$(cd "$(dirname "$0")/../../../tools" && pwd)"
SITE="$(ls -d "${TARGET_DIR}"/usr/lib/python3.*/site-packages 2>/dev/null | head -1)"
if [ -n "${SITE}" ]; then
    rm -rf "${SITE}/pengyos_appimage"
    cp -r "${PENGYOS_TOOLS}/pengyos-appimage/src/pengyos_appimage" "${SITE}/"
    find "${SITE}/pengyos_appimage" -name __pycache__ -prune -exec rm -rf {} +
    printf '#!/bin/sh\nexec /usr/bin/python3 -m pengyos_appimage "$@"\n' > "${TARGET_DIR}/usr/bin/pengyos-appimage"
    chmod 755 "${TARGET_DIR}/usr/bin/pengyos-appimage"
    echo "post-build: installed pengyos-appimage (${SITE#${TARGET_DIR}})"
fi

# --- COSMIC: the binaries come from the cosmic package -------------------------
# Until 2026-10-28 they were host-built and copied in here. Now the package installs
# them (a copy here would replace them after Buildroot's strip step); a Desktop
# without the package has no session, so say so.
if [ ! -x "${TARGET_DIR}/usr/bin/cosmic-comp" ] || [ ! -d "${COSMIC_SRC}" ]; then
    echo "post-build: the cosmic package is not built (${COSMIC_SRC}) — no desktop session"
fi

# --- pop-launcher: the search backend behind cosmic-launcher -----------------
# cosmic-launcher (Super, the dock's launcher button, alt-tab) is only a frontend;
# it spawns `pop-launcher` and renders its results. Without it the launcher
# logged "pop-launcher failed to start" and never opened. Mirrors the
# pop-os/launcher justfile `install` with rootdir=/usr: one binary, every plugin
# a <plugin-dir>/<name>/<name> symlink to it next to its plugin.ron, + scripts.
# The cosmic package installs the binary as /usr/bin/pop-launcher.
POP_LAUNCHER_SRC="${COSMIC_SRC}/pop-launcher"
if [ -x "${TARGET_DIR}/usr/bin/pop-launcher" ] && [ -d "${POP_LAUNCHER_SRC}/plugins/src" ]; then
    PL_DIR="${TARGET_DIR}/usr/lib/pop-launcher"
    for plugin in calc desktop_entries files find pop_shell pulse recent scripts terminal web cosmic_toplevel; do
        mkdir -p "${PL_DIR}/plugins/${plugin}"
        install -m0644 "${POP_LAUNCHER_SRC}/plugins/src/${plugin}"/*.ron "${PL_DIR}/plugins/${plugin}/"
        ln -sf ../../../../bin/pop-launcher "${PL_DIR}/plugins/${plugin}/$(echo "${plugin}" | sed 's/_/-/')"
    done
    mkdir -p "${PL_DIR}/scripts"
    cp -r "${POP_LAUNCHER_SRC}/scripts/." "${PL_DIR}/scripts/"
    echo "post-build: installed pop-launcher + plugins"
else
    echo "post-build: pop-launcher not installed — the launcher will NOT open"
fi

# --- The graphical installer ----------------------------------------------------
# The engine + console installer come from Server's post-build. The libcosmic
# GUI is host-built like the COSMIC apps (tools/pengyos-install-gui: cargo build
# --release --features cosmic, CARGO_TARGET_DIR=~/cosmic-build/install-gui); the
# live medium starts it (pengyos-live-installer.service).
INSTALL_GUI="${GUI_BUILD}/install-gui/release/pengyos-install-gui"
if [ -x "${INSTALL_GUI}" ]; then
    install -Dm0755 "${INSTALL_GUI}" "${TARGET_DIR}/usr/bin/pengyos-install-gui"
    echo "post-build: installed pengyos-install-gui"
else
    echo "post-build: ${INSTALL_GUI} not built — the USB stick will have no graphical installer"
fi

# --- PengyOS Updates (app + notifier) -------------------------------------------
# tools/pengyos-updates, host-built the same way (cargo build --release
# --features cosmic, same CARGO_TARGET_DIR, so it shares the libcosmic build).
# The .desktop files are in the overlay; root's side is pengyos-update.
UPDATES_GUI="${GUI_BUILD}/install-gui/release/pengyos-updates"
if [ -x "${UPDATES_GUI}" ]; then
    install -Dm0755 "${UPDATES_GUI}" "${TARGET_DIR}/usr/bin/pengyos-updates"
    echo "post-build: installed pengyos-updates"
else
    echo "post-build: ${UPDATES_GUI} not built — no update app or notifications"
fi

# --- Hardware Monitor (sensors, fans, voltages, clocks, power, SMART) ---------
# tools/pengyos-hwmon, host-built the same way. The .desktop file is in the
# overlay; the kernel drivers it needs are in core (the Server TUI will want
# them too) and /etc/modules-load.d/60-pengyos-sensors.conf loads them, because
# none of the Super-I/O drivers can auto-load.
HWMON_GUI="${GUI_BUILD}/install-gui/release/pengyos-hwmon"
if [ -x "${HWMON_GUI}" ]; then
    install -Dm0755 "${HWMON_GUI}" "${TARGET_DIR}/usr/bin/pengyos-hwmon"
    echo "post-build: installed pengyos-hwmon"
else
    echo "post-build: ${HWMON_GUI} not built - no Hardware Monitor app"
fi

# --- Pengy Secrets (KDBX4 password & 2FA vault + panel applet + Waddle bridge)
SECRETS_GUI="${GUI_BUILD}/install-gui/release/pengyos-secrets"
if [ -x "${SECRETS_GUI}" ]; then
    install -Dm0755 "${SECRETS_GUI}" "${TARGET_DIR}/usr/bin/pengyos-secrets"
    echo "post-build: installed pengyos-secrets"
else
    echo "post-build: ${SECRETS_GUI} not built — no Pengy Secrets app"
fi

# --- Disks (partition and format drives, write images, eject) ----------------
# tools/pengyos-disks, host-built the same way. It only talks to UDisks2 (in the
# desktop layer); the .desktop file is in the overlay.
DISKS_GUI="${GUI_BUILD}/install-gui/release/pengyos-disks"
if [ -x "${DISKS_GUI}" ]; then
    install -Dm0755 "${DISKS_GUI}" "${TARGET_DIR}/usr/bin/pengyos-disks"
    echo "post-build: installed pengyos-disks"
else
    echo "post-build: ${DISKS_GUI} not built — no Disks app (partitioning needs a terminal)"
fi

# --- Machines (virtual machines, dev boxes, containers) -----------------------
# tools/pengyos-machines, host-built the same way. A window over pengyos-vm
# (Server layer), distrobox and podman/Quadlet; it runs them as the user and
# needs no privileges. The .desktop file is in the overlay.
MACHINES_GUI="${GUI_BUILD}/install-gui/release/pengyos-machines"
if [ -x "${MACHINES_GUI}" ]; then
    install -Dm0755 "${MACHINES_GUI}" "${TARGET_DIR}/usr/bin/pengyos-machines"
    echo "post-build: installed pengyos-machines"
else
    echo "post-build: ${MACHINES_GUI} not built — no Machines app (VMs and containers need a terminal)"
fi

# --- Disk Usage (what is taking the space, as a ring chart) -------------------
# tools/pengyos-usage, host-built the same way. Read-only and unprivileged: it
# walks what the user can read. The .desktop file is in the overlay.
USAGE_GUI="${GUI_BUILD}/install-gui/release/pengyos-usage"
if [ -x "${USAGE_GUI}" ]; then
    install -Dm0755 "${USAGE_GUI}" "${TARGET_DIR}/usr/bin/pengyos-usage"
    echo "post-build: installed pengyos-usage"
else
    echo "post-build: ${USAGE_GUI} not built — no Disk Usage app"
fi

# --- Gamepads (list the controllers and test their controls) ----------------
# tools/pengyos-gamepads, host-built the same way. It reads /dev/input through
# sysfs (enumeration) and evdev (the live panel); the .desktop file is in the
# overlay and the `input` group is in board/desktop/users.table.
GAMEPADS_GUI="${GUI_BUILD}/install-gui/release/pengyos-gamepads"
if [ -x "${GAMEPADS_GUI}" ]; then
    install -Dm0755 "${GAMEPADS_GUI}" "${TARGET_DIR}/usr/bin/pengyos-gamepads"
    echo "post-build: installed pengyos-gamepads"
else
    echo "post-build: ${GAMEPADS_GUI} not built — no Gamepads app (controllers are invisible)"
fi

# --- Camera (preview webcam, test mic levels, take photos & record video) ---
# tools/pengyos-camera, host-built the same way. Uses ffmpeg, pw-record/pw-play
# and wpctl already shipped in Desktop; the .desktop file is in the overlay.
CAMERA_GUI="${GUI_BUILD}/install-gui/release/pengyos-camera"
if [ -x "${CAMERA_GUI}" ]; then
    install -Dm0755 "${CAMERA_GUI}" "${TARGET_DIR}/usr/bin/pengyos-camera"
    echo "post-build: installed pengyos-camera"
else
    echo "post-build: ${CAMERA_GUI} not built — no Camera app"
fi

# --- VidClip (trim a video, export the clip) ----------------------------------
# tools/pengyos-vidclip, host-built the same way. Runs the image's ffmpeg and
# ffprobe, and dlopens libasound for sound; the .desktop file is in the overlay.
VIDCLIP_GUI="${GUI_BUILD}/install-gui/release/pengyos-vidclip"
if [ -x "${VIDCLIP_GUI}" ]; then
    install -Dm0755 "${VIDCLIP_GUI}" "${TARGET_DIR}/usr/bin/pengyos-vidclip"
    echo "post-build: installed pengyos-vidclip"
else
    echo "post-build: ${VIDCLIP_GUI} not built — no VidClip app"
fi

# --- Pengy Paint (screenshot markup & image annotation) -----------------------
# tools/pengyos-paint, host-built the same way. Captures via the COSMIC
# screenshot portal, copies/pastes PNG over Wayland clipboard; .desktop in overlay.
PAINT_GUI="${GUI_BUILD}/install-gui/release/pengyos-paint"
if [ -x "${PAINT_GUI}" ]; then
    install -Dm0755 "${PAINT_GUI}" "${TARGET_DIR}/usr/bin/pengyos-paint"
    echo "post-build: installed pengyos-paint"
else
    echo "post-build: ${PAINT_GUI} not built — no Pengy Paint app"
fi

# --- Screen Recorder (monitor/window capture with system & mic audio) ---------
# tools/pengyos-recorder, host-built the same way. Uses COSMIC's ScreenCast
# portal + GStreamer pipewiresrc + FFmpeg libx264/aac/amix; .desktop in overlay.
RECORDER_GUI="${GUI_BUILD}/install-gui/release/pengyos-recorder"
if [ -x "${RECORDER_GUI}" ]; then
    install -Dm0755 "${RECORDER_GUI}" "${TARGET_DIR}/usr/bin/pengyos-recorder"
    echo "post-build: installed pengyos-recorder"
else
    echo "post-build: ${RECORDER_GUI} not built — no Screen Recorder app"
fi

# --- Printers (add/remove printers, the print queue, test pages) ---------------
# tools/pengyos-printers, host-built the same way. It talks IPP to cupsd on its
# local socket; wheel members administer CUPS (SystemGroup, below) with no
# password, by peer credentials. The .desktop file is in the overlay.
PRINTERS_GUI="${GUI_BUILD}/install-gui/release/pengyos-printers"
if [ -x "${PRINTERS_GUI}" ]; then
    install -Dm0755 "${PRINTERS_GUI}" "${TARGET_DIR}/usr/bin/pengyos-printers"
    echo "post-build: installed pengyos-printers"
else
    echo "post-build: ${PRINTERS_GUI} not built — no Printers app (adding a printer needs a terminal)"
fi

# --- File Sharing (share folders on the network over SMB) --------------------
# tools/pengyos-sharing, host-built the same way. A window over pengyos-shares
# (board/server overlay), which it runs through pkexec; wheel needs no password
# (60-pengyos-shares.rules). The .desktop file is in the overlay.
SHARING_GUI="${GUI_BUILD}/install-gui/release/pengyos-sharing"
if [ -x "${SHARING_GUI}" ]; then
    install -Dm0755 "${SHARING_GUI}" "${TARGET_DIR}/usr/bin/pengyos-sharing"
    echo "post-build: installed pengyos-sharing"
else
    echo "post-build: ${SHARING_GUI} not built — no File Sharing app (sharing needs a terminal)"
fi

# --- Screen and input for agents -------------------------------------------------
# tools/pengyos-screen, host-built like the RDP server: programs of the user see
# and drive the desktop once the person allowed it (pengyos-screen allow). Its
# user units (overlay) start it on demand; it is off until allowed.
SCREEN_BIN="${GUI_BUILD}/install-gui/release/pengyos-screen"
if [ -x "${SCREEN_BIN}" ]; then
    install -Dm0755 "${SCREEN_BIN}" "${TARGET_DIR}/usr/bin/pengyos-screen"
    echo "post-build: installed pengyos-screen"
else
    echo "post-build: ${SCREEN_BIN} not built — no pengyos-screen"
fi

# --- RGB lighting: pengyos-rgb ------------------------------------------------------
# tools/pengyos-rgb, host-built: light shows on the RGB devices through OpenRGB's SDK
# server (package openrgb). pengyos-rgb.socket (overlay, enabled by preset) starts
# the daemon on the first request; scenes.md is the scene-file reference.
RGB_BIN="${GUI_BUILD}/install-gui/release/pengyos-rgb"
if [ -x "${RGB_BIN}" ]; then
    install -Dm0755 "${RGB_BIN}" "${TARGET_DIR}/usr/bin/pengyos-rgb"
    install -Dm0644 "${PENGYOS_TOOLS}/pengyos-rgb/scenes.md" \
        "${TARGET_DIR}/usr/share/doc/pengyos-rgb/scenes.md"
    echo "post-build: installed pengyos-rgb"
else
    echo "post-build: ${RGB_BIN} not built — no pengyos-rgb"
fi

# --- Lighting (the window over pengyos-rgb) -----------------------------------------
# tools/pengyos-lighting, host-built with the other libcosmic apps: pattern cards,
# brightness, a colour of your own and fan-header LED counts, all through
# pengyos-rgb's socket. The .desktop file is in the overlay.
LIGHTING_GUI="${GUI_BUILD}/install-gui/release/pengyos-lighting"
if [ -x "${LIGHTING_GUI}" ]; then
    install -Dm0755 "${LIGHTING_GUI}" "${TARGET_DIR}/usr/bin/pengyos-lighting"
    echo "post-build: installed pengyos-lighting"
else
    echo "post-build: ${LIGHTING_GUI} not built — no Lighting app (pengyos-rgb still works)"
fi

# --- Text to speech: say ---------------------------------------------------------
# tools/say, host-built: the `say` command, and as sd_kitten speech-dispatcher's
# synthesiser (external.mk configures speechd to load it from upstream's module
# dir). The model comes from the say-model package.
SAY_BIN="${GUI_BUILD}/install-gui/release/say"
if [ -x "${SAY_BIN}" ]; then
    install -Dm0755 "${SAY_BIN}" "${TARGET_DIR}/usr/bin/say"
    install -d "${TARGET_DIR}/usr/libexec/speech-dispatcher-modules"
    ln -sf /usr/bin/say "${TARGET_DIR}/usr/libexec/speech-dispatcher-modules/sd_kitten"
    echo "post-build: installed say (+ sd_kitten)"
else
    echo "post-build: ${SAY_BIN} not built — no say, and speech-dispatcher has no voice"
fi

# --- Remote desktop (RDP) ------------------------------------------------------
# tools/pengyos-rdp-server, host-built the same way: shares the logged-in
# session over RDP (portal + PipeWire + ironrdp). Run by the user unit
# pengyos-rdp-server.service, which pengyos-remote (overlay) turns on and off.
RDP_SERVER="${GUI_BUILD}/install-gui/release/pengyos-rdp-server"
if [ -x "${RDP_SERVER}" ]; then
    install -Dm0755 "${RDP_SERVER}" "${TARGET_DIR}/usr/libexec/pengyos-rdp-server"
    echo "post-build: installed pengyos-rdp-server"
else
    echo "post-build: ${RDP_SERVER} not built — no remote desktop"
fi
# The Remote Desktop window: outgoing RDP/VNC client + incoming pengyos-remote server.
REMOTE_GUI="${GUI_BUILD}/install-gui/release/pengyos-remote-desktop"
if [ -x "${REMOTE_GUI}" ]; then
    install -Dm0755 "${REMOTE_GUI}" "${TARGET_DIR}/usr/bin/pengyos-remote-desktop"
    echo "post-build: installed pengyos-remote-desktop"
else
    echo "post-build: ${REMOTE_GUI} not built — no Remote Desktop app (remote desktop needs pengyos-remote)"
fi

# PengyOS Sync: Syncthing-backed Macro Profiles + Publish/Subscribe folder sync.
SYNC_GUI="${GUI_BUILD}/install-gui/release/pengyos-sync"
if [ -x "${SYNC_GUI}" ]; then
    install -Dm0755 "${SYNC_GUI}" "${TARGET_DIR}/usr/bin/pengyos-sync"
    echo "post-build: installed pengyos-sync"
else
    echo "post-build: ${SYNC_GUI} not built — no Sync app"
fi

# PengyOS Mail & Calendar: IMAP/SMTP mail + local/CalDAV calendar with agent CLIs.
MAIL_GUI="${GUI_BUILD}/install-gui/release/pengyos-mail"
if [ -x "${MAIL_GUI}" ]; then
    install -Dm0755 "${MAIL_GUI}" "${TARGET_DIR}/usr/bin/pengyos-mail"
    echo "post-build: installed pengyos-mail"
fi
CAL_GUI="${GUI_BUILD}/install-gui/release/pengyos-calendar"
if [ -x "${CAL_GUI}" ]; then
    install -Dm0755 "${CAL_GUI}" "${TARGET_DIR}/usr/bin/pengyos-calendar"
    echo "post-build: installed pengyos-calendar"
fi
PROTON_GUI="${GUI_BUILD}/install-gui/release/pengyos-proton"
if [ -x "${PROTON_GUI}" ]; then
    install -Dm0755 "${PROTON_GUI}" "${TARGET_DIR}/usr/bin/pengyos-proton"
    echo "post-build: installed pengyos-proton"
fi

# --- Firmware (fwupd: device firmware updates) -------------------------------
# tools/pengyos-firmware, host-built the same way. The app and its session
# notifier are unprivileged; root's side is pengyos-firmware-check.service and
# pengyos-firmware-update@.service (overlay), which run this same binary. The
# .desktop file, the autostart entry and the polkit rule are in the overlay.
FIRMWARE_GUI="${GUI_BUILD}/install-gui/release/pengyos-firmware"
if [ -x "${FIRMWARE_GUI}" ]; then
    install -Dm0755 "${FIRMWARE_GUI}" "${TARGET_DIR}/usr/bin/pengyos-firmware"
    echo "post-build: installed pengyos-firmware"
else
    echo "post-build: ${FIRMWARE_GUI} not built — no Firmware app (firmware updates need a terminal)"
fi

# --- Themes (icon themes, colour themes, Looks; icons that follow dark/light) ---
# tools/pengyos-themes, host-built the same way: the Themes window (System
# folder; .desktop in the overlay) and the CLI in one binary. Per user and
# unprivileged. Its catalogue (Papirus, our colour themes,
# the Looks) goes to /usr/share/pengyos/themes; the session's `follow` (overlay
# autostart) swaps Papirus-Dark and Papirus-Light when the mode changes. The
# catalogue is installed even without the binary: it is data, and the theme
# defaults in theme-defaults/ were generated from it.
THEMES_BIN="${GUI_BUILD}/install-gui/release/pengyos-themes"
rm -rf "${TARGET_DIR}/usr/share/pengyos/themes"
mkdir -p "${TARGET_DIR}/usr/share/pengyos/themes"
cp -r "${PENGYOS_TOOLS}/pengyos-themes/catalogue/." "${TARGET_DIR}/usr/share/pengyos/themes/"
if [ -x "${THEMES_BIN}" ]; then
    install -Dm0755 "${THEMES_BIN}" "${TARGET_DIR}/usr/bin/pengyos-themes"
    echo "post-build: installed pengyos-themes and its catalogue"
else
    rm -f "${TARGET_DIR}/etc/xdg/autostart/io.catbee.pengyos.ThemesFollow.desktop"
    echo "post-build: ${THEMES_BIN} not built — no pengyos-themes (icons will not follow dark/light)"
fi

# --- The pack-in games (Godot 4.8 projects + thin launcher) ------------------
# tools/pengyos-games holds the 8 Godot 4.8 games plus the arcade hub launcher
# as plain-text GDScript projects, installed to /usr/share/pengyos-games/.
# /usr/bin/pengy-games (symlinked as /usr/bin/pengy-<game>) runs them on Godot
# and supports `--remix` (copy to ~/Games/<game> & open in Godot Editor) and
# `--headless` (automated smoke verification).
GAMES_SRC="${PENGYOS_TOOLS}/pengyos-games"
if [ -x "${GAMES_SRC}/pengy-games" ]; then
    install -Dm0755 "${GAMES_SRC}/pengy-games" "${TARGET_DIR}/usr/bin/pengy-games"
    rm -rf "${TARGET_DIR}/usr/share/pengyos-games"
    mkdir -p "${TARGET_DIR}/usr/share/pengyos-games"
    for game in solitaire merge blocks floe pong invaders lander rogue raid race hopper revenge command breaker sweeper sokoban freecell chomp asteroids serpent climber pinball swarm defense; do
        ln -sfn pengy-games "${TARGET_DIR}/usr/bin/pengy-${game}"
        cp -a "${GAMES_SRC}/${game}" "${TARGET_DIR}/usr/share/pengyos-games/${game}"
    done
    cp -a "${GAMES_SRC}/launcher" "${TARGET_DIR}/usr/share/pengyos-games/launcher"
    echo "post-build: installed pengy-games (Godot 4.8 launcher + 24 games)"
else
    echo "post-build: ${GAMES_SRC}/pengy-games missing — no games"
fi

# --- Strip the host-built binaries ---------------------------------------------
# Buildroot strips target binaries before post-build runs, so everything copied in
# above (COSMIC, pop-launcher, the installer GUI) arrived with its symbol tables.
STRIP_BIN="$(ls "${HOST_DIR}"/bin/*-buildroot-linux-gnu-strip 2>/dev/null | head -1)"
if [ -n "${STRIP_BIN}" ]; then
    for f in "${TARGET_DIR}"/usr/bin/cosmic-* "${TARGET_DIR}"/usr/bin/pop-launcher \
             "${TARGET_DIR}"/usr/bin/pengyos-install-gui "${TARGET_DIR}"/usr/bin/pengyos-updates \
             "${TARGET_DIR}"/usr/bin/pengyos-disks "${TARGET_DIR}"/usr/bin/pengyos-usage \
             "${TARGET_DIR}"/usr/bin/pengyos-gamepads \
             "${TARGET_DIR}"/usr/bin/pengyos-camera "${TARGET_DIR}"/usr/bin/pengyos-vidclip \
             "${TARGET_DIR}"/usr/bin/pengyos-paint "${TARGET_DIR}"/usr/bin/pengyos-recorder \
             "${TARGET_DIR}"/usr/bin/pengyos-printers "${TARGET_DIR}"/usr/bin/pengyos-firmware \
             "${TARGET_DIR}"/usr/bin/pengyos-themes \
             "${TARGET_DIR}"/usr/bin/pengyos-machines; do
        [ -f "$f" ] && [ ! -L "$f" ] && file -b "$f" | grep -q "^ELF" && "${STRIP_BIN}" "$f"
    done
    echo "post-build: stripped host-built binaries"
fi

# --- COSMIC portal data files (the cosmic package installs only the binary) ---
# cosmic.portal + portals.conf + the dbus service let xdg-desktop-portal route
# to the COSMIC backend (Screenshot/ScreenCast/Settings/FileChooser/...).
PCDIR="${COSMIC_SRC}/xdg-desktop-portal-cosmic/data"
if [ -d "${PCDIR}" ]; then
    mkdir -p "${TARGET_DIR}/usr/share/xdg-desktop-portal/portals" \
             "${TARGET_DIR}/usr/share/dbus-1/services"
    cp -f "${PCDIR}/cosmic.portal" "${TARGET_DIR}/usr/share/xdg-desktop-portal/portals/cosmic.portal"
    cp -f "${PCDIR}/cosmic-portals.conf" "${TARGET_DIR}/usr/share/xdg-desktop-portal/portals.conf"
    # D-Bus *activation* file (the upstream .service.in is a systemd unit, which
    # a plain dbus-daemon session bus cannot use).
    cat > "${TARGET_DIR}/usr/share/dbus-1/services/org.freedesktop.impl.portal.desktop.cosmic.service" <<'DBUSEOF'
[D-BUS Service]
Name=org.freedesktop.impl.portal.desktop.cosmic
Exec=/usr/bin/xdg-desktop-portal-cosmic
DBUSEOF
    echo "post-build: installed COSMIC portal data (cosmic.portal + dbus service)"
else
    echo "post-build: cosmic-portal data not found at ${PCDIR} (portal backend data skipped)"
fi

# --- Background portal backend (org.freedesktop.impl.portal.Background) --------
# xdg-desktop-portal exports org.freedesktop.portal.Background only if some
# backend declares it: init_background() returns as soon as no .portal file names
# the interface. Neither COSMIC's backend nor portal-gtk declares it, so the
# interface does not exist and flatpak apps that ask to run in the background or
# to autostart fail with UnknownMethod and report it as a denied permission
# (SyncThingy on 26.10.13: "Background permission request failed").
#
# The core already does the permission store, the Access dialog and writing
# ~/.config/autostart/<id>.desktop with a flatpak-rewritten Exec; the backend
# only answers GetAppState and NotifyBackground. Why each answer is what it is:
# board/desktop/background-portal/README.md.
BG_SRC="${BOARD_DIR}/background-portal/background-portal.c"
BG_BIN="${TARGET_DIR}/usr/libexec/pengyos/background-portal"
BG_CC="$(ls "${HOST_DIR}"/bin/*-buildroot-linux-gnu-gcc 2>/dev/null | head -1)"
if [ -z "${BG_CC}" ] || [ ! -f "${BG_SRC}" ] || [ -z "${STAGING_DIR}" ]; then
    echo "post-build: Background portal NOT built (need a cross gcc, ${BG_SRC} and STAGING_DIR) — flatpak autostart will fail" >&2
else
    mkdir -p "${TARGET_DIR}/usr/libexec/pengyos"
    PKG_CONFIG_SYSROOT_DIR="${STAGING_DIR}" \
    PKG_CONFIG_PATH="${STAGING_DIR}/usr/lib/pkgconfig" \
    PKG_CONFIG_LIBDIR="${STAGING_DIR}/usr/lib/pkgconfig" \
        "${BG_CC}" -Wall -O2 -o "${BG_BIN}" "${BG_SRC}" \
            $("${HOST_DIR}/bin/pkg-config" --cflags --libs gio-2.0) \
        || { echo "post-build: Background portal failed to compile" >&2; exit 1; }
    "${BG_CC%gcc*}strip" "${BG_BIN}" 2>/dev/null || true
    echo "post-build: built the Background portal backend"

    # Route it. The .portal file (which declares the interface) and the D-Bus
    # activation file come from the overlay; this names it for the interface in
    # the portals.conf installed above — the same mechanism the Secret portal
    # already uses for oo7-portal.
    BG_CONF="${TARGET_DIR}/usr/share/xdg-desktop-portal/portals.conf"
    if [ -f "${BG_CONF}" ]; then
        grep -q "impl.portal.Background" "${BG_CONF}" || \
            echo "org.freedesktop.impl.portal.Background=pengyos-background;" >> "${BG_CONF}"
        echo "post-build: portals.conf routes Background to pengyos-background"
    else
        echo "post-build: no portals.conf to route Background in" >&2
    fi
fi

# --- COSMIC shell defaults: panel layout / dock / applets --------------------
# cosmic-panel ships its default config as `data/default_schema/` and its own
# install rule copies it to <prefix>/share/cosmic/ (see cosmic-panel/justfile:
# `default-schema-target := INSTALL_DIR / 'cosmic'`). `cargo install` does NOT
# install data files, so without this the panel is EMPTY (cosmic-panel
# logged "Panel Entry Error: NoConfigDirectory", "Falling back to default panel
# configuration") and no dock. Copy the schema from the checked-out source tree
# so COSMIC shows its Panel (top bar + clock) and Dock.
COSMIC_PANEL_SRC="${COSMIC_SRC}/cosmic-panel/data/default_schema"
if [ -d "${COSMIC_PANEL_SRC}" ]; then
    mkdir -p "${TARGET_DIR}/usr/share/cosmic"
    cp -a "${COSMIC_PANEL_SRC}/." "${TARGET_DIR}/usr/share/cosmic/"
    # The checked-out schema lags the code: cosmic-panel reads padding_overlap
    # and keep_style_on_maximize but the schema has neither ("Panel Entry Error:
    # GetKey(...)"). Missing keys make the panel write its whole config into
    # ~/.config on first start and reload itself mid-startup off its own writes;
    # on the N100 the first boot then came up with no dock and a panel that
    # ignored clicks (later boots, with the config written, were fine). Complete
    # the defaults with the values the panel itself writes.
    for e in Panel Dock; do
        d="${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicPanel.${e}/v1"
        [ -e "$d/padding_overlap" ] || echo 0.5 > "$d/padding_overlap"
        [ -e "$d/keep_style_on_maximize" ] || echo false > "$d/keep_style_on_maximize"
    done
    echo "post-build: installed cosmic-panel default_schema -> /usr/share/cosmic/"
    # The Fans applet (pengyos-hwmon --applet) goes on the default panel, just
    # left of the volume applet. It draws nothing on a machine with no fan
    # controls, so it can be on every Desktop. Inserted, not a replaced file, so
    # the rest of the list stays upstream's. An existing user's panel config in
    # ~/.config wins: they add it from Settings > Desktop > Panel > Applets.
    wings="${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicPanel.Panel/v1/plugins_wings"
    if [ -x "${TARGET_DIR}/usr/bin/pengyos-hwmon" ] && ! grep -q io.catbee.pengyos.FansApplet "$wings"; then
        grep -q '"com.system76.CosmicAppletAudio"' "$wings" || {
            echo "post-build: ERROR no CosmicAppletAudio in $wings to put the Fans applet next to" >&2
            exit 1
        }
        sed -i 's/"com.system76.CosmicAppletAudio"/"io.catbee.pengyos.FansApplet", "com.system76.CosmicAppletAudio"/' "$wings"
        echo "post-build: Fans applet added to the default panel"
    fi
    if [ -x "${TARGET_DIR}/usr/bin/pengyos-secrets" ] && ! grep -q io.catbee.pengyos.SecretsApplet "$wings"; then
        sed -i 's/"com.system76.CosmicAppletAudio"/"io.catbee.pengyos.SecretsApplet", "com.system76.CosmicAppletAudio"/' "$wings"
        echo "post-build: Secrets applet added to the default panel"
    fi
else
    echo "post-build: ${COSMIC_PANEL_SRC} absent — COSMIC panel defaults NOT installed (panel will be empty)"
fi

# --- cosmic-settings data: theme defaults, illustrations, polkit -------------
# Mirrors cosmic-settings' `just install`, which `cargo install` skips:
#  - resources/default_schema -> /usr/share/cosmic: the system CosmicTheme.Dark/
#    Light(+.Builder)/Mode defaults. Without them libcosmic filled every Light
#    key from its dark default, so choosing Light re-themed nothing — and
#    Settings then wrote that dark "Light" theme into ~/.config, which it reads
#    back on every change (an install that was clicked before this fix must drop
#    ~/.config/cosmic/com.system76.CosmicTheme.* once).
#  - resources/icons -> hicolor: the Appearance page's Dark/Light and style
#    illustrations (scalable/status). Missing, the mode buttons collapsed to
#    empty 2px bars.
#  - the polkit rule + action for the Users page.
COSMIC_SETTINGS_SRC="${COSMIC_SRC}/cosmic-settings/resources"
if [ -d "${COSMIC_SETTINGS_SRC}/default_schema" ]; then
    mkdir -p "${TARGET_DIR}/usr/share/cosmic" "${TARGET_DIR}/usr/share/icons/hicolor"
    cp -a "${COSMIC_SETTINGS_SRC}/default_schema/." "${TARGET_DIR}/usr/share/cosmic/"
    cp -a "${COSMIC_SETTINGS_SRC}/icons/." "${TARGET_DIR}/usr/share/icons/hicolor/"
    install -Dm0644 "${COSMIC_SETTINGS_SRC}/polkit-1/rules.d/cosmic-settings.rules" \
        "${TARGET_DIR}/usr/share/polkit-1/rules.d/cosmic-settings.rules"
    for a in "${COSMIC_SETTINGS_SRC}"/polkit-1/actions/*.policy; do
        install -Dm0644 "$a" "${TARGET_DIR}/usr/share/polkit-1/actions/$(basename "$a")"
    done
    # PengyOS look: light mode, green accent, slightly round (theme-defaults/).
    cp -r "$(dirname "$0")/theme-defaults/." "${TARGET_DIR}/usr/share/cosmic/"
    rm -f "${TARGET_DIR}/usr/share/cosmic/README.md"
    echo "post-build: installed cosmic-settings theme defaults + illustrations + polkit"
else
    echo "post-build: ${COSMIC_SETTINGS_SRC} absent — theme defaults NOT installed (Light mode will render dark)"
fi

# --- Keyboard shortcuts: cosmic-comp + cosmic-settings-daemon data -----------
# The default keybindings (Super -> launcher, Super+T -> terminal, workspace and
# tiling keys, ...) are cosmic-comp's data/keybindings.ron, and what each system
# action runs is cosmic-settings-daemon's data/system_actions.ron — both placed
# by their Makefile `install`, not by cargo. Missing, every compositor shortcut
# was dead ("shortcuts defaults config error: NoConfigDirectory").
COSMIC_COMP_SRC="${COSMIC_SRC}/cosmic-comp/data"
COSMIC_SCD_SRC="${COSMIC_SRC}/cosmic-settings-daemon/data"
if [ -f "${COSMIC_COMP_SRC}/keybindings.ron" ] && [ -f "${COSMIC_SCD_SRC}/system_actions.ron" ]; then
    install -Dm0644 "${COSMIC_COMP_SRC}/keybindings.ron" \
        "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicSettings.Shortcuts/v1/defaults"
    if [ -x "${TARGET_DIR}/usr/bin/pengyos-secrets" ] && \
       ! grep -q 'pengyos-secrets' "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicSettings.Shortcuts/v1/defaults"; then
        sed -i '$i\    (modifiers: [Super], key: "p"): Spawn("pengyos-secrets"),' \
            "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicSettings.Shortcuts/v1/defaults"
        echo "post-build: added Super+P default shortcut for Pengy Secrets"
    fi
    install -Dm0644 "${COSMIC_COMP_SRC}/tiling-exceptions.ron" \
        "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicSettings.WindowRules/v1/tiling_exception_defaults"
    install -Dm0644 "${COSMIC_SCD_SRC}/system_actions.ron" \
        "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicSettings.Shortcuts/v1/system_actions"
    install -Dm0644 "${COSMIC_SCD_SRC}/polkit-1/rules.d/cosmic-settings-daemon.rules" \
        "${TARGET_DIR}/usr/share/polkit-1/rules.d/cosmic-settings-daemon.rules"
    echo "post-build: installed COSMIC keybindings + system actions + tiling exceptions"
else
    echo "post-build: cosmic-comp / cosmic-settings-daemon data absent — keyboard shortcuts will NOT work"
fi

# --- COSMIC applets: desktop files + multi-call symlinks ---------------------
# cosmic-panel resolves each panel plugin by its <plugin-id>.desktop entry in
# /usr/share/applications and runs that entry's Exec (e.g. cosmic-applet-time,
# cosmic-app-list). Every applet is the SAME multi-call binary (cosmic-applets, a
# busybox-style dispatcher on argv[0]); `cargo install` installs neither the data
# files nor the argv[0] symlinks. Without both, the panel resolves ZERO plugins,
# so each layer surface has zero-size content and never attaches a buffer — the
# bar simply never appears (observed 2026-09-25).
COSMIC_APPLETS_SRC="${COSMIC_SRC}/cosmic-applets"
if [ -d "${COSMIC_APPLETS_SRC}" ] && [ -x "${TARGET_DIR}/usr/bin/cosmic-applets" ]; then
    for f in "${COSMIC_APPLETS_SRC}"/*/data/*.desktop; do
        [ -e "$f" ] || continue
        install -Dm0644 "$f" "${TARGET_DIR}/usr/share/applications/$(basename "$f")"
    done
    for name in $(grep -rhoE '^Exec=[A-Za-z0-9._-]+' "${COSMIC_APPLETS_SRC}"/*/data/*.desktop | sed 's/^Exec=//' | sort -u); do
        case "$name" in
            cosmic-panel-button) continue ;;  # separate binary, already installed
        esac
        ln -sf cosmic-applets "${TARGET_DIR}/usr/bin/${name}"
    done
    echo "post-build: installed COSMIC applet desktop files + multi-call symlinks"
else
    echo "post-build: cosmic-applets source/binary missing — panel plugins will NOT resolve"
fi

# --- COSMIC icon theme + per-app icons ---------------------------------------
# cosmic-panel resolves every panel/app icon through the freedesktop icon theme.
# Without a theme, buttons and dock entries render blank (the dock is an empty
# pill). Install the COSMIC icon theme (a valid
# theme that Inherits hicolor) plus every app's own com.system76.* icon into
# hicolor (each app carries its icon under res/ or resources/icons/).
COSMIC_ICONS_SRC="${COSMIC_SRC}/cosmic-icons"
if [ -d "${COSMIC_ICONS_SRC}/freedesktop/scalable" ]; then
    mkdir -p "${TARGET_DIR}/usr/share/icons/Cosmic"
    cp -a "${COSMIC_ICONS_SRC}/freedesktop/scalable" "${TARGET_DIR}/usr/share/icons/Cosmic/"
    # ...and the theme's extra/ set, which upstream's `just install` also installs
    # (plugged-into-power-symbolic for the power applet on desktops, and more).
    cp -a "${COSMIC_ICONS_SRC}/extra/scalable/." "${TARGET_DIR}/usr/share/icons/Cosmic/scalable/"
    cp -f "${COSMIC_ICONS_SRC}/index.theme" "${TARGET_DIR}/usr/share/icons/Cosmic/index.theme" 2>/dev/null || true
    # hicolor's index.theme comes from BR2_PACKAGE_HICOLOR_ICON_THEME. (A
    # hand-written one listed Directories= without per-directory sections, which
    # icon lookup treats as empty — every hicolor-only icon went missing.)
    [ -f "${TARGET_DIR}/usr/share/icons/hicolor/index.theme" ] ||
        echo "post-build: WARNING no hicolor index.theme — enable BR2_PACKAGE_HICOLOR_ICON_THEME"
    # cosmic-osd asks for system-restart-symbolic (restart confirm dialog), which
    # upstream gets from the Pop theme Cosmic inherits; we ship only
    # system-reboot-symbolic, so alias it.
    for v in "" "-symbolic"; do
        [ -e "${TARGET_DIR}/usr/share/icons/Cosmic/scalable/actions/system-restart${v}.svg" ] ||
            ln -sf "system-reboot${v}.svg" "${TARGET_DIR}/usr/share/icons/Cosmic/scalable/actions/system-restart${v}.svg"
    done
    mkdir -p "${TARGET_DIR}/usr/share/icons/hicolor/scalable/apps"
    # An app often ships one SVG per hicolor size (16x16 ... 256x256) under the
    # same name, and each copy overwrites the last: install them in a fixed
    # order (name, then size; scalable/ last) so the largest wins on every build
    # host. Plain `find` order is the filesystem's and differed between hosts.
    find "${COSMIC_SRC}" -path "${COSMIC_SRC}/target" -prune -o -iname 'com.system76.*.svg' -print 2>/dev/null |
        awk -F/ '{ n = $NF; size = 0
                   for (i = 1; i < NF; i++) {
                       if ($i == "scalable") size = 100000
                       else if ($i ~ /^[0-9]+x[0-9]+(@[0-9]+)?$/) { split($i, d, "x"); if (d[1] + 0 > size) size = d[1] + 0 }
                   }
                   printf "%s\t%06d\t%s\n", n, size, $0 }' |
        LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2n -k3,3 | cut -f3- |
        while IFS= read -r s; do
        [ -f "$s" ] || continue
        install -Dm0644 "$s" "${TARGET_DIR}/usr/share/icons/hicolor/scalable/apps/$(basename "$s")"
        # The shell actually renders with the `Cosmic` theme (not hicolor): put the
        # app icons there too, or the panel/dock fall back to the generic gear.
        install -Dm0644 "$s" "${TARGET_DIR}/usr/share/icons/Cosmic/scalable/apps/$(basename "$s")"
    done
    # The applets' own status icons (Bluetooth on/off, notifications / Do Not
    # Disturb, battery levels, …) live in each applet's data/icons tree under
    # names like cosmic-applet-bluetooth-active-symbolic — not com.system76.*, so
    # the loop above skipped them and those panel buttons were blank on the N100.
    # upstream's `just install` puts the trees into hicolor; so do we, plus the
    # apps' sized icon trees (res/icons/hicolor/<size>/apps).
    for t in "${COSMIC_SRC}"/cosmic-applets/*/data/icons \
             "${COSMIC_SRC}"/*/res/icons/hicolor \
             "${COSMIC_SRC}"/*/resources/icons/hicolor; do
        [ -d "$t" ] || continue
        cp -r "$t/." "${TARGET_DIR}/usr/share/icons/hicolor/"
    done
    echo "post-build: installed COSMIC icon theme + com.system76.* app icons (Cosmic + hicolor)"
else
    echo "post-build: ${COSMIC_ICONS_SRC} absent — icon theme NOT installed (panel/dock icons will be blank)"
fi

# --- COSMIC app .desktop files (apps + panel buttons resolve by app id) ------
# cosmic-panel's dock/panel buttons look each plugin up as <app-id>.desktop in
# the XDG data dirs; without these the button subprocess panics and the layer
# surface never attaches a buffer (the bar never appears). Install every entry.
# cosmic.desktop (cosmic-comp, cosmic-session) is a wayland-sessions entry, not an
# app: installed here it showed up in the App Library as "COSMIC" and launched a
# second compositor. examples/ is skipped for the same reason: libcosmic vendors
# iced, whose examples/todos ships iced-todos.desktop, and that put a "Todos - Iced"
# entry with no binary behind it in the App Library. The rm takes it out of build
# trees that already have it (post-build never deletes on its own).
find "${COSMIC_SRC}" \( -path '*/target/*' -o -path '*/examples/*' \) -prune -o -name '*.desktop' ! -name cosmic.desktop -print 2>/dev/null | while IFS= read -r d; do
    [ -f "$d" ] || continue
    install -Dm0644 "$d" "${TARGET_DIR}/usr/share/applications/$(basename "$d")"
 done
rm -f "${TARGET_DIR}/usr/share/applications/iced-todos.desktop"
# Give the 7 core COSMIC apps clean generic names in the App Library / Launcher
# (avoiding the 7-app "C" cluster under "COSMIC ..."), while keeping COSMIC in
# Keywords= and leaving upstream App IDs, About dialogs, and credits intact.
python3 - "${TARGET_DIR}/usr/share/applications" <<'PY'
import pathlib, sys

apps = pathlib.Path(sys.argv[1])
renames = {
    "com.system76.CosmicFiles.desktop": "Files",
    "com.system76.CosmicPlayer.desktop": "Media Player",
    "com.system76.CosmicSettings.desktop": "PengyOS Settings",
    "com.system76.CosmicStore.desktop": "App Store",
    "com.system76.CosmicTerm.desktop": "Terminal",
    "com.system76.CosmicEdit.desktop": "Text Editor",
    "com.system76.CosmicViewer.desktop": "Image Viewer",
}
for fname, label in renames.items():
    p = apps / fname
    if not p.is_file():
        continue
    out = []
    section = ""
    has_keywords = False
    for line in p.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if s.startswith("[") and s.endswith("]"):
            if section == "[Desktop Entry]" and not has_keywords:
                out.append("Keywords=COSMIC;")
            section = s
            out.append(line)
            continue
        if section == "[Desktop Entry]":
            if line.startswith("Name="):
                out.append(f"Name={label}")
                continue
            if line.startswith("GenericName=COSMIC "):
                out.append(f"GenericName={label}")
                continue
            if line.startswith("Keywords="):
                has_keywords = True
                vals = [v for v in line[len("Keywords="):].split(";") if v]
                if not any(v.lower() == "cosmic" for v in vals):
                    vals.append("COSMIC")
                out.append("Keywords=" + ";".join(vals) + ";")
                continue
        elif line == "Name=COSMIC Viewer":
            out.append(f"Name={label}")
            continue
        out.append(line)
    if section == "[Desktop Entry]" and not has_keywords:
        out.append("Keywords=COSMIC;")
    p.write_text("\n".join(out) + "\n", encoding="utf-8")
PY
echo "post-build: installed COSMIC app .desktop files (with PengyOS display names)"

# cosmic-panel's App button launches the App Library, whose binary is not part
# of this spike; ship a minimal .desktop so the button resolves (its absence
# made the button subprocess panic and exit).
if [ ! -e "${TARGET_DIR}/usr/share/applications/com.system76.CosmicAppLibrary.desktop" ]; then
    cat > "${TARGET_DIR}/usr/share/applications/com.system76.CosmicAppLibrary.desktop" <<'PENGYOS_APPLIB'
[Desktop Entry]
Type=Application
Name=App Library
Comment=COSMIC App Library
Exec=/usr/bin/cosmic-launcher
Icon=com.system76.CosmicLauncher
Terminal=false
Categories=COSMIC;
PENGYOS_APPLIB
    echo "post-build: added CosmicAppLibrary .desktop stub"
fi

# --- COSMIC dock: default favorites (the bottom launcher bar) ----------------
# cosmic-panel's dock app-list reads com.system76.CosmicAppList/v1/favorites, a
# RON list of app ids. It is empty by default, so the Dock renders as an empty
# pill. Seed it so the Dock shows a real launcher bar out of the box. Pengy
# (package/pengy, the Qt desktop app) leads when the image has it; the id is its
# .desktop name, which is also the app_id its window reports (so the running
# window shows on the pinned icon). Waddle (Ladybird, package/ladybird) follows
# Files when the image has it: the default built-in browser for new installs.
# This is the system default; a dock a user has changed keeps its own list.
# PengyOS Updates closes the list, so checking for and installing updates is one
# click away.
PENGY_FAVORITE=""
[ -f "${TARGET_DIR}/usr/share/applications/pengy.desktop" ] && PENGY_FAVORITE='    "pengy",'
WADDLE_FAVORITE=""
[ -f "${TARGET_DIR}/usr/share/applications/io.catbee.pengyos.Waddle.desktop" ] && WADDLE_FAVORITE='    "io.catbee.pengyos.Waddle",'
mkdir -p "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicAppList/v1"
cat > "${TARGET_DIR}/usr/share/cosmic/com.system76.CosmicAppList/v1/favorites" <<PENGYOS_FAVORITES
[
${PENGY_FAVORITE}
    "com.system76.CosmicTerm",
    "com.system76.CosmicFiles",
${WADDLE_FAVORITE}
    "com.system76.CosmicEdit",
    "com.system76.CosmicStore",
    "com.system76.CosmicPlayer",
    "com.system76.CosmicSettings",
    "io.catbee.pengyos.Updates",
]
PENGYOS_FAVORITES
echo "post-build: seeded COSMIC dock favorites"

# --- App Library + Workspaces desktop entries --------------------------------
# cosmic-app-library is a separate upstream repo; its data lands with the binary
# above. The Workspaces overview is pop-os/cosmic-workspaces-epoch (binary
# cosmic-workspaces, installed with the COSMIC binaries; its .desktop comes in
# with the other COSMIC entries). Only when that is not built, fall back to a
# launcher-backed stub so the panel's workspaces button still resolves.
if [ -f "${COSMIC_SRC}/cosmic-app-library/data/com.system76.CosmicAppLibrary.desktop" ]; then
    install -Dm0644 "${COSMIC_SRC}/cosmic-app-library/data/com.system76.CosmicAppLibrary.desktop" \
        "${TARGET_DIR}/usr/share/applications/com.system76.CosmicAppLibrary.desktop"
fi
# Install PengyOS's custom COSMIC panel button icons (Applications, Launcher,
# Workspaces) and core app icons (Files, Media Player, Settings, App Store,
# Terminal, Text Editor, Image Viewer) from the overlay source (AFTER the
# upstream COSMIC icon copy above, which overwrote hicolor) across hicolor,
# Cosmic and Papirus, plus beveled Retro 98 under SE98/apps/ (no index.theme,
# so pengyos-themes only activates them once SE98 is installed).
PENGYOS_ICON_SRC="$(dirname "$0")/rootfs-overlay/usr/share/icons"
for spec in \
    "com.system76.CosmicAppLibrary:com.system76.CosmicPanelAppButton" \
    "com.system76.CosmicLauncher:com.system76.CosmicPanelLauncherButton" \
    "com.system76.CosmicWorkspaces:com.system76.CosmicPanelWorkspacesButton" \
    "com.system76.CosmicFiles" \
    "com.system76.CosmicPlayer" \
    "com.system76.CosmicSettings" \
    "com.system76.CosmicStore" \
    "com.system76.CosmicTerm" \
    "com.system76.CosmicEdit" \
    "com.system76.CosmicViewer"; do
    icon_name="${spec%%:*}"
    if [ "${spec}" != "${icon_name}" ]; then
        names="${icon_name} ${spec##*:}"
    else
        names="${icon_name}"
    fi
    src="${PENGYOS_ICON_SRC}/hicolor/scalable/apps/${icon_name}.svg"
    if [ -f "${src}" ]; then
        for name in ${names}; do
            # Drop any upstream fixed-size copies in hicolor so our scalable SVG wins.
            rm -f "${TARGET_DIR}"/usr/share/icons/hicolor/*/apps/"${name}".*
            install -Dm0644 "${src}" "${TARGET_DIR}/usr/share/icons/hicolor/scalable/apps/${name}.svg"
            install -Dm0644 "${src}" "${TARGET_DIR}/usr/share/icons/Cosmic/scalable/apps/${name}.svg"
            for ptheme in Papirus Papirus-Dark Papirus-Light; do
                if [ -d "${TARGET_DIR}/usr/share/icons/${ptheme}" ]; then
                    for sz in 16x16 22x22 24x24 32x32 48x48 64x64 96x96 128x128; do
                        install -Dm0644 "${src}" "${TARGET_DIR}/usr/share/icons/${ptheme}/${sz}/apps/${name}.svg"
                    done
                fi
            done
        done
    fi
    se98_src="${PENGYOS_ICON_SRC}/SE98/apps/48/${icon_name}.svg"
    if [ -f "${se98_src}" ]; then
        for name in ${names}; do
            install -Dm0644 "${se98_src}" "${TARGET_DIR}/usr/share/icons/SE98/apps/48/${name}.svg"
            for sz in 16 22 24 32 64 128; do
                mkdir -p "${TARGET_DIR}/usr/share/icons/SE98/apps/${sz}"
                ln -sfn "../48/${name}.svg" "${TARGET_DIR}/usr/share/icons/SE98/apps/${sz}/${name}.svg"
            done
        done
    fi
    winxp_src="${PENGYOS_ICON_SRC}/Windows-XP/128x128/apps/${icon_name}.svg"
    if [ -f "${winxp_src}" ]; then
        for name in ${names}; do
            install -Dm0644 "${winxp_src}" "${TARGET_DIR}/usr/share/icons/Windows-XP/128x128/apps/${name}.svg"
            for sz in 16x16 22x22 24x24 32x32 48x48; do
                mkdir -p "${TARGET_DIR}/usr/share/icons/Windows-XP/${sz}/apps"
                ln -sfn "../../128x128/apps/${name}.svg" "${TARGET_DIR}/usr/share/icons/Windows-XP/${sz}/apps/${name}.svg"
            done
        done
    fi
    kawaii_src="${PENGYOS_ICON_SRC}/Kawaii/scalable/apps/${icon_name}.svg"
    if [ -f "${kawaii_src}" ]; then
        for name in ${names}; do
            install -Dm0644 "${kawaii_src}" "${TARGET_DIR}/usr/share/icons/Kawaii/scalable/apps/${name}.svg"
        done
    fi
done
# Refresh icon-theme.cache on themes that already ship one so GTK apps see our
# newly added SVG overrides immediately.
GTK_IC="${HOST_DIR}/bin/gtk-update-icon-cache"
if [ -x "${GTK_IC}" ]; then
    for ptheme in Papirus Papirus-Dark Papirus-Light; do
        if [ -f "${TARGET_DIR}/usr/share/icons/${ptheme}/icon-theme.cache" ]; then
            "${GTK_IC}" -q -f -t "${TARGET_DIR}/usr/share/icons/${ptheme}" || true
        fi
    done
fi
# Refresh Waddle icons from package/ladybird/branding/ so icon tweaks land on
# incremental Desktop builds without forcing a full ladybird rebuild.
WADDLE_BRANDING="$(dirname "$0")/../../package/ladybird/branding"
if [ -f "${TARGET_DIR}/usr/share/applications/io.catbee.pengyos.Waddle.desktop" ] && [ -f "${WADDLE_BRANDING}/waddle.svg" ]; then
    install -Dm0644 "${WADDLE_BRANDING}/waddle.svg" "${TARGET_DIR}/usr/share/icons/hicolor/scalable/apps/io.catbee.pengyos.Waddle.svg"
    install -Dm0644 "${WADDLE_BRANDING}/waddle.svg" "${TARGET_DIR}/usr/share/Lagom/icons/waddle.svg"
    [ -f "${WADDLE_BRANDING}/waddle-48.png" ] && install -Dm0644 "${WADDLE_BRANDING}/waddle-48.png" "${TARGET_DIR}/usr/share/Lagom/icons/48x48/app-browser.png"
fi
if [ ! -e "${TARGET_DIR}/usr/share/applications/com.system76.CosmicWorkspaces.desktop" ]; then
    cat > "${TARGET_DIR}/usr/share/applications/com.system76.CosmicWorkspaces.desktop" <<'WSEOF'
[Desktop Entry]
Type=Application
Name=Workspaces
Comment=COSMIC Workspaces overview
Exec=/usr/bin/cosmic-launcher
Icon=com.system76.CosmicPanelWorkspacesButton
Terminal=false
NoDisplay=true
Categories=COSMIC;
WSEOF
fi
echo "post-build: installed App Library entry + Workspaces stub"

# --- No host libraries ---------------------------------------------------------
# Every library the host-built COSMIC binaries link comes from a Buildroot
# package; check-needed-libs.py (end of this script) fails the build if one
# does not resolve. Post-build used to copy 25 libraries from the build host's
# Ubuntu (a fixed list for cosmic-comp, the ldd closure of cosmic-store,
# cosmic-player and cosmic-app-library, and a private /usr/lib/compat with
# Ubuntu's OpenSSL + libcurl behind a cosmic-store wrapper), at whatever patch
# level the host had, where no observe, CVE match or SBOM could see them. ldd
# resolved against the HOST's libraries, so most were never loaded at all.
# libdisplay-info now comes from package/libdisplay-info-pengyos; the Store
# runs on the image's curl and OpenSSL (Flatpak install verified in QEMU,
# 2026-10-23).
#
# Clear what the copies left in TARGET_DIR (Buildroot never deletes target
# files). A library is removed only if no package lists it, so a package that
# provides one of these SONAMEs keeps its file.
rm -rf "${TARGET_DIR}/usr/lib/compat"
rm -f "${TARGET_DIR}/usr/libexec/cosmic-store.bin"
for _so in libaccountsservice.so.0 libbrotlicommon.so.1 libbrotlidec.so.1 \
           libcomposefs.so.1 libcrypt.so.1 libdisplay-info.so.3 libgpgme.so.45 \
           libgssapi_krb5.so.2 libk5crypto.so.3 libkrb5.so.3 libkrb5support.so.0 \
           liblber.so.2 libldap.so.2 libmalcontent-0.so.0 libmtdev.so.1 \
           liborc-0.4.so.0 librtmp.so.1 libsasl2.so.2 libselinux.so.1 \
           libssh2.so.1 libwacom.so.9 libxxhash.so.0; do
    grep -q ",\./usr/lib/${_so}\$" "${BUILD_DIR}/packages-file-list.txt" 2>/dev/null && continue
    rm -f "${TARGET_DIR}/usr/lib/${_so}"
done
echo "post-build: cleared host-library copies left by older builds"

# --- Flatpak: CLI + system helper + Flathub (so cosmic-store can INSTALL) ----
# Flatpak is built by package/flatpak (CLI, system helper, portal, D-Bus and
# polkit files, install triggers). Images used to copy the build host's; clear
# the wrappers that left in TARGET_DIR (Buildroot never deletes target files).
rm -f "${TARGET_DIR}/usr/libexec/flatpak.bin" "${TARGET_DIR}/usr/libexec/flatpak-portal.bin"
# The Flatpak portal (org.freedesktop.portal.Flatpak): apps start
# sub-sandboxes through it. Chromium/Electron apps (Chrome, VS Code: zypak)
# and Steam (pressure-vessel) need it; without it Chrome died with "Failed
# to initialize (is the Flatpak D-Bus portal working?)", VS Code's windows
# crashed and Steam exited (71) (behoweather, 2026-09-30). Activate it by
# Exec=: the session bus is dbus-run-session's, so upstream's
# SystemdService= activation would never start it. It exits when idle.
if [ -x "${TARGET_DIR}/usr/libexec/flatpak-portal" ]; then
    printf '[D-BUS Service]\nName=org.freedesktop.portal.Flatpak\nExec=/usr/libexec/flatpak-portal\n' \
        > "${TARGET_DIR}/usr/share/dbus-1/services/org.freedesktop.portal.Flatpak.service"
    echo "post-build: flatpak portal D-Bus-activated by Exec"
else
    echo "post-build: flatpak-portal missing -- Chrome/VS Code/Steam Flatpaks will NOT start" >&2
fi
# The SYSTEM installation, the Flathub remote and its appstream can only be
# created by root (flatpak refuses EnsureRepo for a non-root build user), so
# they are a first-boot oneshot: etc/systemd/system/pengyos-flatpak-setup.service

# --- Mesa DRI driver aliases -------------------------------------------------
# Mesa's loader looks for <driver>_dri.so in ${libdir}/dri and dispatches to the
# megadriver's __driDriverGetExtensions_<driver>. Buildroot installs only the
# megadriver (libgallium-<ver>.so) with no /usr/lib/dri, so on real GPUs Mesa
# fell back to swrast (software GL, no dmabuf import) -> cosmic-comp could not
# composite the panel ("Dmabuf import extension not available"). Create the
# per-driver aliases as symlinks to the megadriver (exactly how distros ship it).
mkdir -p "${TARGET_DIR}/usr/lib/dri"
GALLIUM="$(cd "${TARGET_DIR}/usr/lib" && ls libgallium-*.so 2>/dev/null | sort -V | tail -1)"
if [ -n "${GALLIUM}" ]; then
    for d in iris crocus i915 radeonsi nouveau virtio_gpu swrast kms_swrast softpipe llvmpipe zink v3d vc4; do
        ln -sf "../${GALLIUM}" "${TARGET_DIR}/usr/lib/dri/${d}_dri.so"
    done
    echo "post-build: created /usr/lib/dri/*_dri.so -> ${GALLIUM}"
fi

# --- Clean up files the old pengyos-desktop-av overlay left in TARGET_DIR -------
# (Buildroot never deletes target files.) Its wireplumber.conf was invalid for
# WirePlumber 0.5 ("section 'global.policy.alsa' has no value" -> wireplumber
# crash-looped -> no audio devices); its /etc/group carried comment lines.
# Its user wireplumber.service and system bluetooth.service replaced the
# packages' own units — `make wireplumber-reinstall bluez5_utils-reinstall`
# restores those on an existing output dir.
rm -f "${TARGET_DIR}/etc/xdg/wireplumber/wireplumber.conf"
sed -i '/^#/d' "${TARGET_DIR}/etc/group"
# Mesa used to name the radv manifest radeon_icd..json (see external.mk); an
# output dir built before that still has it next to radeon_icd.json, and the
# Vulkan loader would then list every AMD GPU twice.
rm -f "${TARGET_DIR}/usr/share/vulkan/icd.d/radeon_icd..json"
# VA-API: libva looks for drivers in /usr/lib/va (where Intel's iHD installs), but
# Mesa's Gallium VA drivers (radeonsi for AMD, …) install to /usr/lib/dri — link
# them in so AMD hardware video decode is found too.
mkdir -p "${TARGET_DIR}/usr/lib/va"
for d in "${TARGET_DIR}"/usr/lib/dri/*_drv_video.so; do
    [ -e "$d" ] && ln -sf "../dri/${d##*/}" "${TARGET_DIR}/usr/lib/va/${d##*/}"
done

# The session ran as cosmic-session.service (auto-login only) until greetd took
# over (2026-09-30). An output dir built before that still has the unit, its
# drop-ins and its enable link from the old overlay; left there it races
# greetd for tty1 (logind: VirtualTerminalAlreadyTaken, no /run/user/UID).
rm -rf "${TARGET_DIR}/etc/systemd/system/cosmic-session.service" \
       "${TARGET_DIR}/etc/systemd/system/cosmic-session.service.d" \
       "${TARGET_DIR}/etc/systemd/system/multi-user.target.wants/cosmic-session.service"

# --- COSMIC data that `just install` puts in place --------------------------
# Only the binaries are copied above; each component's justfile also installs
# D-Bus/polkit data. Missing ones found in behoweather's journal (2026-09-30):
# - the tray: cosmic-applet-status-area --status-notifier-watcher, D-Bus-
#   activated as com.system76.CosmicStatusNotifierWatcher ("was not provided
#   by any .service files": no tray icons for Steam, Discord, ...);
# - the network applet's NetworkManager secret agent (Wi-Fi password prompts);
# - cosmic-greeter-daemon's bus policy: the login screen asks it (as root) for
#   each user's wallpaper, avatar and theme; without it the screen was grey.
#
# The watcher is TWO files and upstream's `_install_status_notifier_watcher`
# installs both. The dbus-1/services file is only a pointer: it ends with
# `SystemdService=com.system76.CosmicStatusNotifierWatcher.service`, and the
# session bus is `dbus-daemon --session --systemd-activation`, so activation is
# answered by systemd --user, which resolves that name as a *unit* — a file in
# /usr/share/dbus-1/services is not one. The pointer without the unit fails at
# runtime: `Unit com.system76.CosmicStatusNotifierWatcher.service not found`, the
# panel logs "Failed to start status notifier watcher" / "Failed to register
# status notifier host", no StatusNotifierHost exists, and every tray icon
# (Discord, Steam, SyncThingy, …) is silently absent. behoweather showed exactly
# that on 26.10.14 (2026-10-08): the 2026-09-30 "no tray icons" fix had shipped
# half the pair. check-dbus-units.py (below) now fails the build on any of them.
CA_SRC="${COSMIC_SRC}/cosmic-applets"
if [ -d "${CA_SRC}" ]; then
    sed "s|@bindir@|/usr/bin|" "${CA_SRC}/cosmic-applet-status-area/data/dbus-1/com.system76.CosmicStatusNotifierWatcher.service.in" \
        > "${TARGET_DIR}/usr/share/dbus-1/services/com.system76.CosmicStatusNotifierWatcher.service"
    mkdir -p "${TARGET_DIR}/usr/lib/systemd/user"
    sed "s|@bindir@|/usr/bin|" "${CA_SRC}/cosmic-applet-status-area/data/com.system76.CosmicStatusNotifierWatcher.service.in" \
        > "${TARGET_DIR}/usr/lib/systemd/user/com.system76.CosmicStatusNotifierWatcher.service"
    echo "post-build: COSMIC tray watcher installed as both a dbus service and its systemd user unit"
    install -Dm0644 "${CA_SRC}/cosmic-applet-network/data/dbus-1/system.d/com.system76.CosmicSettings.Applet.NetworkManager.SecretAgent.conf" \
        "${TARGET_DIR}/usr/share/dbus-1/system.d/com.system76.CosmicSettings.Applet.NetworkManager.SecretAgent.conf"
fi
CG_SRC="${COSMIC_SRC}/cosmic-greeter"
if [ -f "${CG_SRC}/dbus/com.system76.CosmicGreeter.conf" ]; then
    install -Dm0644 "${CG_SRC}/dbus/com.system76.CosmicGreeter.conf" \
        "${TARGET_DIR}/usr/share/dbus-1/system.d/com.system76.CosmicGreeter.conf"
fi

# --- polkit's agent helper where COSMIC looks for it --------------------------
# cosmic-osd (COSMIC's polkit agent: the "authentication required" dialog)
# runs /usr/libexec/polkit-agent-helper-1; Buildroot's polkit installs it in
# /usr/lib/polkit-1. Every admin prompt failed ("failed to create helper,
# entity not found", 9x on behoweather). The link keeps the setuid binary.
ln -sf ../lib/polkit-1/polkit-agent-helper-1 "${TARGET_DIR}/usr/libexec/polkit-agent-helper-1"

# --- Login screen sessions ----------------------------------------------------
# The greeter's state (runs as cosmic-greeter; upstream's tmpfiles).
mkdir -p "${TARGET_DIR}/usr/lib/tmpfiles.d"
cat > "${TARGET_DIR}/usr/lib/tmpfiles.d/cosmic-greeter.conf" <<'TMPF'
d /var/lib/cosmic-greeter 0750 cosmic-greeter cosmic-greeter -
d /run/cosmic-greeter     0755 cosmic-greeter cosmic-greeter -
TMPF

# --- ALSA -> PipeWire ----------------------------------------------------------
# PipeWire installs its ALSA plugin config in /usr/share/alsa/alsa.conf.d, but
# alsa-lib only reads /etc/alsa/conf.d (and /var/lib, /usr/etc); distros link
# the files in. Without them ALSA's "default" was the card itself: GStreamer
# apps (COSMIC Player) played to the ALC897 analog jack while PipeWire's
# default was the monitor -- no sound (behoweather, 2026-09-30). Firefox talks
# to PipeWire directly and was fine.
mkdir -p "${TARGET_DIR}/etc/alsa/conf.d"
for f in 50-pipewire.conf 99-pipewire-default.conf; do
    [ -e "${TARGET_DIR}/usr/share/alsa/alsa.conf.d/$f" ] && \
        ln -sf "/usr/share/alsa/alsa.conf.d/$f" "${TARGET_DIR}/etc/alsa/conf.d/$f"
done
ls "${TARGET_DIR}/etc/alsa/conf.d/99-pipewire-default.conf" >/dev/null

# --- Compose / dead keys: the X11 locale data -------------------------------
# libxkbcommon (every COSMIC app) and Xlib find the Compose table through
# /usr/share/X11/locale/compose.dir, which maps every UTF-8 locale to
# en_US.UTF-8/Compose. Buildroot's locale purge (whitelist "C en_US") deletes
# en_US.UTF-8/ and also every *file* there (compose.dir, locale.alias), so
# dead keys and Compose sequences did nothing ("couldn't find a Compose file").
# The purge runs before post-build scripts; restore from staging.
X11_LOCALE="${STAGING_DIR}/usr/share/X11/locale"
# Every UTF-8 directory, not just en_US: since 26.10.23 the image generates other
# locales (desktop.config), and el_GR, fi_FI, pt_BR, ru_RU and the CJK locales
# have Compose files of their own (compose.dir). 16 directories, ~0.8 MB.
if [ -f "${X11_LOCALE}/compose.dir" ]; then
    cp -a "${X11_LOCALE}"/*.UTF-8 "${X11_LOCALE}/compose.dir" "${X11_LOCALE}/locale.alias" \
        "${X11_LOCALE}/locale.dir" "${TARGET_DIR}/usr/share/X11/locale/"
    echo "post-build: restored the X11 Compose data (UTF-8 locales)"
fi

# --- cups-browsed: keep its network-printer queues at shutdown ----------------
# Deleting them on the way down stalled a reboot for 90 s (behoweather,
# 2026-09-30; the overlay also caps its stop at 10 s: cups-browsed.service.d).
# They are recreated/updated from DNS-SD at the next start anyway.
if [ -f "${TARGET_DIR}/etc/cups/cups-browsed.conf" ]; then
    grep -q '^KeepGeneratedQueuesOnShutdown' "${TARGET_DIR}/etc/cups/cups-browsed.conf" || \
        echo 'KeepGeneratedQueuesOnShutdown Yes' >> "${TARGET_DIR}/etc/cups/cups-browsed.conf"
    # Don't create duplicate queues for printers re-advertised by another PC's CUPS.
    grep -q '^CreateRemoteCUPSPrinterQueues' "${TARGET_DIR}/etc/cups/cups-browsed.conf" || \
        echo 'CreateRemoteCUPSPrinterQueues No' >> "${TARGET_DIR}/etc/cups/cups-browsed.conf"
fi
# Its recipe installs the unit 0755; systemd warned "is marked executable"
# three times per boot (behoweather, 26.10.20).
[ ! -f "${TARGET_DIR}/usr/lib/systemd/system/cups-browsed.service" ] || \
    chmod 0644 "${TARGET_DIR}/usr/lib/systemd/system/cups-browsed.service"

# --- Files earlier images shipped -------------------------------------------------
# Removed from the overlay in 26.10.23 (tools/pengyos-desktop-net, retired: none
# of them was read by anything). Buildroot never deletes from target/, so an
# existing build tree would keep shipping them.
rm -f "${TARGET_DIR}/etc/NetworkManager/conf.d/10-pengyos.conf" \
      "${TARGET_DIR}/etc/skel/.config/cosmic-settings/network.toml" \
      "${TARGET_DIR}/etc/skel/.config/cosmic/panel.toml" \
      "${TARGET_DIR}/etc/wpa_supplicant.conf" \
      "${TARGET_DIR}/wifi-firmware.txt"
rmdir "${TARGET_DIR}/etc/skel/.config/cosmic-settings" 2>/dev/null || true
# The "Printers" launcher that opened CUPS' web pages, replaced by the Printers
# app (io.catbee.pengyos.Printers.desktop) on 2026-10-12.
rm -f "${TARGET_DIR}/usr/share/applications/pengyos-printers.desktop"
# The amdgpu runtime-PM udev rule, removed in 26.10.32. amdgpu turns runtime PM on
# itself (pm_runtime_allow, 5 s autosuspend) wherever the GPU supports it; on an APU
# it has none, so the rule only logged a sysfs write error per DRM connector.
rm -f "${TARGET_DIR}/etc/udev/rules.d/60-pengyos-amdgpu-runtime-pm.rules"

# --- Host names: .local through avahi first (nss-mdns) -------------------------
# One mDNS stack, avahi (resolved.conf.d sets MulticastDNS=no). systemd's recipe
# puts "resolve [!UNAVAIL=return]" first in hosts:, and resolved answers every
# name, so the mdns4_minimal entry nss-mdns adds after it was never reached and
# resolved had to keep its own mDNS stack running next to avahi's ("Detected
# another IPv4 mDNS stack", every boot). Fedora's order: files, then .local via
# avahi, then resolved for DNS.
if grep -q '^hosts:' "${TARGET_DIR}/etc/nsswitch.conf" && \
   [ -e "${TARGET_DIR}/usr/lib/libnss_mdns4_minimal.so.2" ]; then
    sed -i 's/^hosts:.*/hosts:          files myhostname mdns4_minimal [NOTFOUND=return] resolve [!UNAVAIL=return] dns/' \
        "${TARGET_DIR}/etc/nsswitch.conf"
fi

# --- One printer launcher --------------------------------------------------------
# CUPS ships cups.desktop ("Manage Printing", opens localhost:631); the Printers
# app (io.catbee.pengyos.Printers.desktop) does that job.
rm -f "${TARGET_DIR}/usr/share/applications/cups.desktop"

# --- CUPS administration: the wheel group --------------------------------------
# The desktop user is in wheel (the installer adds it; sudo too); CUPS only let
# lpadmin/sys/root add printers or change defaults. With wheel in SystemGroup the
# Printers app (and lpadmin) administer CUPS over its local socket by peer
# credentials, with no password; CUPS' web pages still ask for one (CUPS is
# built without PAM and checks it against /etc/shadow itself).
if [ -f "${TARGET_DIR}/etc/cups/cups-files.conf" ]; then
    sed -i -E 's/^SystemGroup .*/SystemGroup lpadmin sys root wheel/' "${TARGET_DIR}/etc/cups/cups-files.conf"
    grep -q '^SystemGroup .*wheel' "${TARGET_DIR}/etc/cups/cups-files.conf"
    echo "post-build: CUPS admin group: wheel"
fi

# --- Icons COSMIC asks the theme for -------------------------------------------
# A COSMIC button whose icon is missing from every theme renders as a blank
# square, with no error anywhere. COSMIC's theme inherits Pop for these (they
# exist only in Pop's symbolic set, installed by pop-cursor-theme); until
# 26.10.25 only Pop's cursors were installed, and the Store's release-notes
# button, Files' grid/list toggle, the VPN icon, Player's repeat/subtitle
# buttons, About pages' links and two Settings page icons were all blank. The
# list is every name the pinned COSMIC sources request by literal that no
# app embeds (audited 2026-10-12); fail the build if one goes missing again.
for icon in help-info-symbolic link-symbolic view-grid-symbolic view-list-symbolic \
            network-vpn-symbolic media-playlist-no-repeat-symbolic \
            media-playlist-repeat-song-symbolic media-view-subtitles-symbolic \
            preferences-desktop-display-symbolic preferences-system-time-symbolic \
            touchpad-disabled-symbolic; do
    if ! find "${TARGET_DIR}/usr/share/icons/Cosmic" "${TARGET_DIR}/usr/share/icons/Pop" \
              "${TARGET_DIR}/usr/share/icons/hicolor" -name "${icon}.svg" 2>/dev/null | grep -q .; then
        echo "post-build: ERROR: icon ${icon} is in no installed theme (COSMIC draws a blank button)" >&2
        exit 1
    fi
done
echo "post-build: COSMIC's theme icons are all present"

# --- Guaranteed hicolor fallbacks for every PengyOS app icon -----------------
# Switching icon themes (e.g. Cosmic, SE98) falls back to hicolor when a theme
# lacks an app's icon. Without a hicolor fallback, apps using Papirus/GNOME
# icon names (Machines, VidClip, Lighting, Updates) turn into generic gears.
HICOLOR_APPS="${TARGET_DIR}/usr/share/icons/hicolor/scalable/apps"
mkdir -p "${HICOLOR_APPS}"
_seeded=0
for desktop in "${TARGET_DIR}"/usr/share/applications/io.catbee.pengyos.*.desktop; do
    [ -f "$desktop" ] || continue
    ic="$(sed -n 's/^Icon=//p' "$desktop" | head -n 1)"
    [ -n "$ic" ] || continue
    case "$ic" in /*) continue ;; esac
    if ! find "${TARGET_DIR}/usr/share/icons/hicolor" \( -name "${ic}.svg" -o -name "${ic}.png" \) 2>/dev/null | grep -q .; then
        for sub in 64x64/apps 48x48/apps 64x64/devices 48x48/devices 64x64/categories 64x64/mimetypes 64x64/places; do
            src="${TARGET_DIR}/usr/share/icons/Papirus/${sub}/${ic}.svg"
            if [ -e "$src" ]; then
                cp -L "$src" "${HICOLOR_APPS}/${ic}.svg"
                _seeded=$((_seeded + 1))
                break
            fi
        done
    fi
done
echo "post-build: seeded ${_seeded} hicolor fallback icon(s) for PengyOS apps"

# --- File-type icons COSMIC Files draws ---------------------------------------
# Files draws a file's MIME icon or its generic icon, and nothing when the theme
# has neither: until 2026-11-22 every PIE binary and .so (application/x-sharedlib),
# SQLite file, disk image and core dump was a blank tile (no application-x-generic
# in any theme). pop-cursor-theme now ships Pop's file-type icons, and cosmic-files
# patch 0003 falls back to text-x-generic; this fails the build if a common type
# loses its real icon again, which the fallback alone would hide.
python3 "$(dirname "$0")/check-mime-icons.py" "${TARGET_DIR}"

# --- gdk-pixbuf can load those icons ---------------------------------------------
# The themes are SVG only. Until 26.10.35 gdk-pixbuf had no SVG loader, so a
# host GTK3 window (the portal's app chooser and print dialog) loaded none of
# them, silently. librsvg's loader is enabled in external.mk; this checks it
# landed in loaders.cache and that the loader the cache names is installed.
PIXBUF_CACHE="${TARGET_DIR}/usr/lib/gdk-pixbuf-2.0/2.10.0/loaders.cache"
if ! grep -q '^"svg" ' "${PIXBUF_CACHE}" 2>/dev/null; then
    echo "post-build: ERROR: gdk-pixbuf's loaders.cache lists no SVG loader (GTK3 icons will not load)" >&2
    exit 1
fi
_svg_loader="$(grep -B1 '^"svg" ' "${PIXBUF_CACHE}" | head -1 | tr -d '"')"
if [ ! -f "${TARGET_DIR}${_svg_loader}" ]; then
    echo "post-build: ERROR: loaders.cache names ${_svg_loader}, which is not installed" >&2
    exit 1
fi
echo "post-build: gdk-pixbuf loads SVG (${_svg_loader})"

# --- The MIME index: which installed app opens which file type ------------------
# (update-desktop-database -> /usr/share/applications/mimeinfo.cache.) Without
# it, "Open with" lists stayed empty ("No registered applications"); the
# defaults themselves are in the overlay's mimeapps.list. Buildroot's own
# host-desktop-file-utils (a dependency of desktop-file-utils-target) builds it:
# a build host without update-desktop-database (a fresh distrobox) silently
# shipped an image with no index.
UDD="${HOST_DIR}/bin/update-desktop-database"
[ -x "${UDD}" ] || { echo "post-build: ${UDD} missing (host-desktop-file-utils)" >&2; exit 1; }
"${UDD}" -q "${TARGET_DIR}/usr/share/applications"
echo "post-build: MIME index built (mimeinfo.cache)"

# --- No group/other-writable files under /usr ----------------------------------
# Data copied from the COSMIC checkouts with cp -a keeps the build host's modes
# (664/775 under a umask-002 account, 644/755 elsewhere), so two hosts built
# different images. Nothing under /usr is meant to be writable by others.
find "${TARGET_DIR}/usr" -perm /022 ! -type l -exec chmod go-w {} +

# --- The image still has the daemon capabilities this edition claims ------------
# The kernel has board/*/kernel-required.txt, checked from the core post-build.
# This is the userspace twin: a Buildroot sub-option that defaults off ships a
# daemon missing half its protocols and says nothing — bluez5_utils --disable-hog
# gave us a gamepad that paired, connected, resolved GATT 1812 and never became an
# input device (26.10.40). Fail the build instead of shipping that.
python3 "$(dirname "$0")/../../../scripts/check-daemon-features.py" \
    --target-dir "${TARGET_DIR}" \
    --require "$(dirname "$0")/features-required.txt" || {
    echo "post-build: the rootfs lost capabilities listed above" >&2
    exit 1
}

# --- Every dbus-activated service must name a unit the image ships -------------
# See board/common/check-dbus-units.py: with --systemd-activation on both buses,
# a SystemdService= that resolves to no unit is a feature that quietly never
# starts (the COSMIC tray on behoweather 26.10.14).
python3 "$(dirname "$0")/../common/check-dbus-units.py" "${TARGET_DIR}"

# --- /usr/share/pengyos.txt: how this system works, and the motd nudge -------
# Written from the finished tree (commands, stubs, packages), so each later
# edition's post-build writes it again over what it added.
python3 "$(dirname "$0")/../common/pengyos-txt.py" "${TARGET_DIR}" "${BUILD_DIR:-}"

# --- Last: every shared library the image needs is in it ------------------------
# (the edition's later post-build runs this again over the finished tree)
python3 "$(dirname "$0")/../common/check-needed-libs.py" "${TARGET_DIR}"
