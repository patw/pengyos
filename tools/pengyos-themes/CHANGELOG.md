# Changelog — pengyos-themes

## [Unreleased]

## [0.4.0] - 2026-12-02

### Fixed
- COSMIC 1.12 reads the icon theme from each mode's theme
  (`CosmicTheme.{Dark,Light}` and their builders), not from `CosmicTk`, and
  copies the old key across only when Settings → Appearance is opened. After
  the 26.12.3 upgrade every app drew COSMIC's grey icons instead of Papirus
  (seen in Files on beholaptop). Icons are now read and written per mode, as
  1.12's Settings does (the `CosmicTk` key is still written); `follow` copies
  the old key into each mode that has none at login; a Look sets its mode
  before its icons; resetting a mode's colours keeps its icons; and the
  "applied / default / custom" check ignores the icon theme.

### Changed
- Built against the Desktop's libcosmic again (be7937d5, epoch-1.12.0), and a
  test fails when the pin drifts from scripts/cosmic-libcosmic.pin. The image's
  theme defaults are regenerated: each mode names its own Papirus variant, and
  1.12's new theme keys (fonts, cursor) are written with libcosmic's defaults.

## [0.3.1] - 2026-11-23

### Fixed
- Reset (and removing an icon pack that is in use) went to Cosmic's icons,
  which overrode the image's own default: since 26.11.26 Reset gave Glacier's
  colours with Cosmic icons, and the icon follower then had nothing to follow.
  Both now go to the system's icon theme (Papirus-Dark on PengyOS Desktop),
  then follow the mode once (Papirus-Light in light mode).
- `status` said "Colours: COSMIC's defaults" on a Desktop whose defaults are
  Glacier. It now names the Look the system ships for the mode: "the system
  defaults (Glacier)". `reset`, the Reset dialog and the remove messages say the
  same.

## [0.3.0] - 2026-11-22

### Added
- The **Themes** window (feature `cosmic`; `pengyos-themes` with no arguments):
  Looks, Icons and Colours pages, previews drawn in each theme's own colours and
  icons, Undo and Reset in the header, cosmic-themes.org search. In the App
  Library's System folder (`io.catbee.pengyos.Themes.desktop`).
- Library helpers for it: `colours::swatch`, `icons::installed_themes` (what
  Settings' picker lists), `icons::preview`, `looks::swatch`.
- libcosmic is pinned to the Desktop's rev, like cosmic-theme; its git
  dependency on dbus-settings-bindings is locked to the commit the Desktop's own
  COSMIC builds with (that repository's head no longer has the crate).

## [0.2.0] - 2026-11-22

### Added
- `follow`: in each session (Desktop autostart), swaps a pack's dark and light
  variants (`follow = { dark, light }` in the catalogue: Papirus-Dark and
  Papirus-Light) whenever `CosmicTheme.Mode` changes, and once at login. Only a
  declared pair, only on a mode change; not an undo step.
- `system-defaults DIR`: writes COSMIC's default theme files for the catalogue's
  new `[defaults]` (the Look for each mode, and the mode), with the same
  `write_entry` calls as Settings. The Desktop's `board/desktop/theme-defaults`
  is this output, and a test fails when the two disagree.
- A pack that comes with the system (`/usr/share/icons`, as Papirus does on the
  Desktop) shows as "comes with PengyOS": `install` has nothing to do and
  `remove` refuses.
- In the Desktop image: `/usr/bin/pengyos-themes`, the catalogue in
  `/usr/share/pengyos/themes`, and the `follow` autostart entry.

## [0.1.1] - 2026-11-22

### Added
- Glacier Light: a light Look as complete as Glacier (frosted off-white surfaces,
  brighter cards, a slate-blue neutral tint, a deep glacier-blue accent readable on
  white, Papirus Light), after the operator found the light side the weaker one.

### Fixed
- A catalogue that exists but does not load (say, a bad edit) was silently treated
  as no catalogue, so `looks apply` said "no Look" instead of why. It is now an error.
- Catalogue ids are unique per kind, so a Look can share its colour theme's id
  (`glacier-light`).

## [0.1.0] - 2026-11-22

### Added
- The `pengyos-themes` CLI (spec.md): `icons list|install|use|remove`,
  `colours search|apply|library|forget`, `looks list|apply|save|forget`, `undo`,
  `reset`, `status` (`--json` on the read-only ones).
- Icon packs install from the catalogue only, refused unless the download's
  sha256 matches; only the declared theme directories are unpacked, into staging,
  and an absolute or `..` path, a link leaving the themes, a write through a
  symlink, a hard link or device, or an archive past its size budget refuses the
  whole pack and leaves nothing behind. Themes this tool did not install are never
  replaced or removed.
- Colour themes are written with libcosmic's own `write_entry`, exactly as COSMIC
  Settings' *Import* writes them (a test compares the two key by key).
- Every change is snapshotted first; `undo` restores it byte for byte (20 steps).
- The catalogue: Papirus 20260801 (793 of 793 MIME types have an icon), three
  colour themes of our own (Glacier, Meadow, Ember) and a Look for each.
