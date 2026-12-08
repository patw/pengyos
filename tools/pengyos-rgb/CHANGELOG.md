# Changelog

All notable changes to pengyos-rgb are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.1.0] - 2026-12-08

### Added
- `pengyos-rgb`: `devices`, `set`, `play`, `validate`, `off`, `stop`, `status`,
  `current`, `forget`, `effects`, `example`, and `serve` (the daemon).
- Scene files (TOML): layers with targets (all, a device type, part of a name,
  `/zone`), eleven effects (solid, off, fade, breathe, strobe, rainbow, wave,
  gradient, chase, twinkle, fire), blends, steps with crossfades, looping.
- Flashing faster than 3 times a second is refused (WCAG's three-flash limit).
- An OpenRGB SDK client (protocol 5) written from OpenRGB's protocol document;
  no GPL client crate is linked.
- `--keep` saves the scene for `pengyos-rgb-restore.service` to play at boot.
- Fifteen example scenes: aurora, ocean, calm, focus, campfire, lava, sunset,
  starfield, storm, rainbow, neon, code-rain, party, christmas, halloween.
- `resize DEVICE/ZONE COUNT`: the LED count of an addressable header (OpenRGB
  starts them at 0), kept in the daemon's state and applied at every connection.
