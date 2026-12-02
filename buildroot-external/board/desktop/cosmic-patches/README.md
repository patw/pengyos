# `cosmic-patches/` — fixes we carry on COSMIC components

COSMIC is one Buildroot package, `package/cosmic`. Fixes we carry on top of
upstream live here, one directory per component, as `git am`-style patches, so
they are reviewed and versioned with the tree. The package's post-patch hook
applies each component's patches inside that component's source dir (Buildroot's
own patch step works on the package root, not per component), and a patch that
fails to apply fails the build. The patches are an input of `COSMIC_VERSION`:
adding or changing one rebuilds the package (rerun `scripts/cosmic-recipe.py`).

To check a patch against a new upstream commit by hand:

```sh
cd <component checkout at the new commit>
patch -p1 --dry-run < <repo>/buildroot-external/board/desktop/cosmic-patches/<component>/<patch>
```

| Component | Patch | Why |
|---|---|---|
| `cosmic-notifications` | `0001-applet-wait-longer-for-the-panel-connection.patch` | The daemon gave the panel 1 s to connect; a slow-starting panel lost its notifications applet. Upstream went to 10 s in epoch-1.11.0 (#181); we keep 30 s until a cold USB-stick boot is proven on 10 s, then drop it. Rebased onto epoch-1.12.0 (zbus 6: `Builder::unix_stream`). |
| `cosmic-notifications` | `0002-app-clicking-a-notification-with-no-actions-opens-its-app.patch` | A notification without actions was only dismissed on click; now its app (desktop-entry hint) is launched with the activation token, as GNOME Shell does. Single-instance apps come to the front. |
| `cosmic-applets` | `0001-battery-no-battery-icon-on-machines-without-a-system-battery.patch` | A desktop with a wireless mouse/keyboard showed a 0% battery icon: the applet took later UPower updates after "no battery". Backport of cosmic-settings a366fc7 (epoch-1.9). |
| `cosmic-applets` | `0002-battery-no-keyboard-backlight-slider-without-a-keyboard-backlight.patch` | Every machine without a keyboard backlight (all desktops, most laptops) showed a keyboard-brightness slider reading "NaN%" in the power applet: UPower 1.91.5 exports its `KbdBacklight` object everywhere and answers `GetMaxBrightness` = 0, and the applet showed `100 * 0 / 0`. A maximum of 0 now means no backlight: no slider, and no keyboard icon in the panel. Unfixed on upstream master as of 2026-11-26; remove when the applet checks the maximum. |
| `cosmic-files` | `0001-declare-the-archive-mime-types-cosmic-files-opens.patch` | cosmic-files extracts zip/tar/gzip/bzip2/xz itself (`src/archive.rs`) but its `.desktop` declared only `MimeType=inode/directory;`, so it never appeared in *Open with* for an archive and `mimeinfo.cache` had no archive handler at all. Declares the nine types its `SUPPORTED_ARCHIVE_TYPES` covers. |
| `cosmic-files` | `0002-archive-refuse-zip-entries-written-through-a-symlink.patch` | **Security.** Zip extraction could write outside the extraction directory through a symlink the archive itself created (`enclosed_name()` checks names, not the filesystem). Now an entry whose path runs through, or ends on, a symlink inside the extraction directory is refused; ordinary archives with in-archive links extract as before. Verified 2026-11-12 against the shipped code, and again 2026-12-02 on epoch-1.12.0: its move to zip 9 and the copy-root symlink fix (#2148) leave extraction unguarded; rebased. Remove when upstream's zip_extract checks the filesystem before writing. |
| `cosmic-files` | `0003-mime-icon-end-every-fallback-chain-with-text-x-generic.patch` | Files asked the icon theme for a file's MIME icon and its generic icon and used `text-x-generic` only when there were no names at all, so a type the theme has no icon for drew a **blank tile**: 113 of 793 types in the 2026-11-22 Desktop, among them `application/x-sharedlib` — every PIE binary and `.so`. Now `text-x-generic` ends every fallback chain. (`pop-cursor-theme` also ships Pop's file-type icons, which gives 78 of those types a real icon.) Remove when upstream's `mime_icon` falls back to a generic icon for a type whose names the theme lacks. |
| `cosmic-files` | `0004-desktop-icons-stay-where-they-are-dragged.patch` | The desktop was an auto-flow grid (down each column, in sort order) with no setting and nowhere to keep a position, so an icon could not be moved (operator, 2026-11-16). Now a drag within the desktop snaps the icons to the grid cell under the pointer, keeping a group's shape; a taken cell gives way to the nearest free one; every other icon is pinned where it was, and new files fill the first free cell (files dropped from a Files window land where they were dropped). Cells are kept per output by file name in the state key `desktop_positions`; a cell that does not fit the screen is ignored, not forgotten. *Sort by* in the desktop menu re-arranges everything. Arrow keys still stop at an empty cell. Ported to epoch-1.12.0, where an item's position and rectangle moved to `item.state`. Remove when upstream's desktop keeps icon positions. |
| `cosmic-player` | `0001-declare-the-audio-mime-types-cosmic-player-decodes.patch` | Player's `.desktop` declares 100 media types and exactly one of them audio (`audio/x-pn-realaudio`), while its `Categories` say `AudioVideo` and the image's GStreamer plugins demux/decode the rest of the common audio. So *Open with* never listed Player for an `.ogg`/`.m4a`/`.aiff`, and `mimeinfo.cache` had no audio handler for them. Declares the 19 the shipped plugins cover (ogg/vorbis/opus, isomp4, flac, wav, mp3, adts aac, aiff). No MIDI synth or module player is shipped, so `.mid`/`.mod` stay out. |
| `cosmic-viewer` | `0001-declare-the-image-mime-types-cosmic-viewer-decodes.patch` | cosmic-viewer depends on the Rust `image` crate with its default features on, so `default-formats` gives it `dds`, `exr` and `tga` decoders, and `image/x-icon` is the legacy name — `.ico` is `image/vnd.microsoft.icon` in shared-mime-info. Its `.desktop` declared none of the four, so Viewer was not a handler for any of them. Declares the four it decodes. (`psd` is *not* enabled in the image crate, so `.psd` stays out.) |
| `cosmic-greeter` | `0001-locker-no-lock-for-sleep-when-the-session-logged-in-automatically.patch` | The locker locked on every logind `PrepareForSleep`, with no option to turn it off, so a machine set to log in without a password still asked for one on every wake (Ubuntu doesn't). Now the sleep lock is skipped, and the sleep-delay inhibitor released, when `/etc/pengyos/autologin.conf` names the session's user. Read at each sleep, so `pengyos-autologin off` brings the lock back at once. A hand lock (Super+Escape, `loginctl lock-session`) is unchanged. |
| `cosmic-idle` | `0001-no-idle-lock-when-the-session-logged-in-automatically.patch` | The same for the idle screen-off: it turned the screen off and then ran the lock action. Now the screen still turns off but does not lock for the automatic-login user (`$USER`). Same file, same parsing rules as `greetd-config`. |
| `cosmic-settings` | `0001-vpn-show-every-config-file-in-the-add-vpn-picker.patch` | The VPN page's *Add VPN* picker shipped two filters — OpenVPN (`.ovpn`) and WireGuard (`.conf*`) — with OpenVPN as the default, so the dropdown reads "OpenVPN", the file list hides every `wg*.conf`, and the page presents as OpenVPN-only: the WireGuard entry is never found (behoweather 26.10.24, reproduced 2026-10-12 through the portal with screenshots). Adds an "All Files" filter and makes it the default, so `.conf` files are listed and both VPN filters are visible. The WireGuard import path (`import_wireguard` → NM's built-in plugin, verified working on the live image) is untouched. |

Dropped at epoch-1.12.0 (2026-12-02), upstream now has them: cosmic-store 0001
(the appstream refresh by remote name, upstream #644); xdg-desktop-portal-cosmic
0001 (cosmic-client-toolkit now destroys a frame before calling `ready`/`failed`,
cosmic-protocols 815b2c5, which the portal's lock uses), 0002 (#400) and 0003
(#394), the last two byte-for-byte ours.

When the COSMIC recipes move into `package/`, these become that package's
patches.
