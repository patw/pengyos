# Changelog

All notable changes to pengyos-lighting are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.1.1] - 2026-12-08

### Added
- A warning when the person's own OpenRGB (the OpenRGB app, often the Flatpak) is
  running or starts at login: it drives the same lights, so the two fight. "Don't
  start it at login" renames its autostart entry to `NAME.desktop.off`.

### Fixed
- The launcher is in the System folder of the Applications grid (it sat loose).

## [0.1.0] - 2026-12-08

### Added
- The Lighting window: fifteen pattern cards (pengyos-rgb's examples), the one
  playing marked; brightness; keep after a restart; Off.
- "Your own": fifteen colours, each still, breathing, as a wave, twinkling or
  chasing.
- Devices, with the LED count of addressable fan/strip headers.
- `--list` prints the patterns.
