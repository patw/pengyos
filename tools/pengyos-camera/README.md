# pengyos-camera

**Camera** — a lightweight `libcosmic` app for PengyOS Desktop to preview your
webcam, check microphone levels and clipping, snap photos, and record video
clips directly to `~/Videos/`. With no camera (unplugged, or a laptop's camera
switch off) it records audio alone to `~/Music/`.

## Usage

```sh
pengyos-camera              # open the Camera window
pengyos-camera --list       # list cameras and mic volume
pengyos-camera --json       # same as JSON
pengyos-camera --selftest   # open the window with a synthetic test card & meter
```

## Building & Testing

```sh
# Unit tests (std-only, no display or hardware required)
cargo test -q

# Desktop binary (via the shared libcosmic cache)
../../scripts/build-cosmic.sh pengyos-camera
```

## Runtime dependencies

Uses only tools already shipped in PengyOS Desktop:
- `ffmpeg` (V4L2 preview, PNG photo save, `.mp4` video+audio recording)
- `pw-record` and `pw-play` (live microphone meter and 3-second mic playback test)
- `wpctl` (default microphone volume and mute control)
- `xdg-open` (opening `~/Videos/`, `~/Pictures/` or `~/Music/`)
- `date` (local time for file names)

## License

MIT — see [LICENSE](LICENSE).
