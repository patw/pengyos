# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - 2026-12-01

Found by an agent driving a live desktop for a real task (read reddit's front page
on beholaptop, Desktop 26.11.36), then fixed here.

### Changed
- **`shot --json`'s `pointer` is now `input`.** It was the coordinate space a
  pointer is sent in, not the cursor's position; the name made an agent believe
  otherwise. `--help` now says what `scale`, `screen` and `input` mean.
- `shot --json`'s `scale` is the picture's pixel -> the screen's as a number (2,
  0.5) instead of a whole downscale factor, so `--scale` can mean either direction.
  A 0.2.0 CLI's `"scale": 2` still reads as the same factor.

### Added
- `shot --scale F` above 1: magnify a crop (nearest neighbour, crisp text) for
  reading small UI. Up to 8x; the printed mapping stays `X = origin + x*scale`.
- `windows` reports `focused` (and `minimized`) per window, from COSMIC's
  zcosmic_toplevel_info_v1, and the text listing marks the focused window with `*`.
  `null` on a compositor without it. No geometry: see README.
- `version` / `--version`, and `status --json` carries `version`.

## [0.2.0] - 2026-11-28

### Added
- `shot --crop X Y W H --scale F`: a part of the screen, shrunk by a whole factor
  (a box average, so text stays readable). A 420x32 crop is 5 KB where the full
  screen is 2 MB; the output says how to map the picture's points to click ones.
- `wait [--change] [--region X Y W H] [--settle S] [--timeout S]`: until the
  screen or a region has not changed for 0.3 s (a hash of its pixels per new
  frame); `--change` first waits for it to change at all. Exit 1 on timeout,
  saying whether nothing changed or it kept changing.

## [0.1.0] - 2026-11-28

### Added
- `status`, `allow [--output NAME]`, `revoke`, `shot [FILE]`, `click`, `move`,
  `drag`, `scroll`, `type`, `key`, `windows`, with `--json` where a program reads
  the answer. A socket-activated user unit holds the RemoteDesktop + ScreenCast
  portal session and exits after 10 idle minutes.
- Off until allowed: COSMIC's own question at the desktop, or the same permission
  written over SSH (`--output`). `revoke` deletes the token and the permission.
- Input refused while the session is locked (cosmic-greeter's lock file).
- A new session primes its keyboard and pointer, because the first libei event of
  each is lost; a grant that shares no screen is deleted with the reason.
- Tested on behobasement (Desktop 26.11.33): allow over SSH and at the desktop,
  shot (0.15 s with a session open), click, type (keysyms) and key (keycodes)
  into a Machines field, drag a window, windows, lock refusal, idle exit, revoke.
