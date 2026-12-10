# Changelog

All notable changes to `pengyos-camera` are documented in this file.

## [0.3.0] - 2026-12-10

### Changed
- **Videos are H.264.** Recordings were MPEG-4 Part 2 (`mpeg4 -q:v 4`), the
  only video encoder PengyOS's FFmpeg had; since 26.12.19 it has libx264, so
  Camera records H.264 (`veryfast`, CRF 23, 4:2:0): smaller files that play and
  upload anywhere. An FFmpeg without libx264 still gets MPEG-4 (checked once per
  run with `ffmpeg -encoders`).

## [0.2.0] - 2026-12-02

### Added
- **Record Audio with no camera.** When no camera is present (unplugged, or a
  laptop camera switch off, which disconnects the device outright), the Record
  button records the default microphone to `~/Music/Camera_<time>.m4a` (AAC).
  An **Open Music** link joins Open Pictures and Open Videos.
- **A camera lost mid-recording ends the recording.** The file output carries
  `-shortest`, so the file stops when the camera does instead of recording on
  with a frozen picture; the app notices ffmpeg exiting and says "Camera
  disconnected. Video saved to Videos/…". Other unasked exits show ffmpeg's
  last error.

### Changed
- File names use local time (from `date`), not UTC.
- A preview whose ffmpeg died is restarted on the next 2 s scan, so a switch
  flipped off and on between two scans no longer leaves a blank preview.

### Removed
- **Hardware kill-switch detection** (`ideapad_acpi` `camera_power`). On
  beholaptop it reads `0` while the camera works, so `--list` claimed the
  switch was off. A missing camera now gets one message: no camera found, check
  a switch or shutter if the laptop has one. `--list` drops its "Hardware
  switch" line and `--json` its `hardware_switch` field.

## [0.1.1] - 2026-12-02

### Fixed
- **Laggy preview.** ffmpeg opened the camera in whatever mode the driver
  listed first; on UVC webcams that is raw YUYV at 1280x720, which USB 2.0
  carries at ~9 fps (beholaptop: 55 real frames in 6 s, padded to 24 fps with
  duplicates by `-r 24`). The camera's modes are now probed once with
  `ffmpeg -list_formats all` and it is opened as MJPEG at 30 fps: the smallest
  mode covering the 640x360 preview for the preview (a quarter of 720p's decode
  work), up to 1280x720 for recordings. Raw is the fallback, capped at 640x480.
  `-r` is gone from the preview output, so frames are never duplicated.
- **Frames waited for a 40 ms timer**, which beat against 30 fps and dropped or
  doubled frames unevenly. The capture thread now wakes the window per frame.
- **iced resampled each frame on the UI thread** (Lanczos, ~40% of a core)
  whenever the preview was drawn below 80% of the frame's size. Frames are now
  shrunk to the preview's on-screen size on the capture thread (a box filter),
  and shared with the window without a copy. Take Photo still saves the full
  640x360 frame.
- **The window hid the Record and Take Photo buttons and the mic section.**
  COSMIC opened the 760x660 window ~512 px tall, and the preview had a fixed
  360 px height. The preview now fills whatever height the controls leave;
  the window asks for 880x800 and has a 600x560 minimum. The status line keeps
  its place, so a note appearing no longer resizes the preview.

- **A silent room filled a third to half of the mic meter.** The bar showed
  each 40 ms window's peak on a -60..0 dBFS scale; a laptop mic's room noise
  sits near -48 dBFS RMS with peaks ~8 dB higher, so near-silence lit 10-16 of
  32 segments. The bar now shows the RMS level (rising at once, falling
  24 dB/s, like a VU meter) on a -50..0 dBFS scale: room noise is a segment or
  two, speech sits mid-bar, yellow starts at -15 and red at -6 dBFS. The
  peak-hold marker and clipping detection still use true peaks, and the dBFS
  readout shows the bar's value.

### Changed
- Mirror is a switch instead of a "Mirror: On" button.

## [0.1.0] - 2026-12-01

### Added
- Initial release of **Camera** (`pengyos-camera`), a `libcosmic` app for
  testing webcams and microphones, taking photos (`~/Pictures/`), and recording
  video+audio clips (`~/Videos/`).
- Live mirrored camera preview with mirror toggle and multi-camera picker.
- Hardware camera kill-switch detection (`ideapad_acpi` `camera_power`) with a
  clear empty-state message when the physical switch is off.
- Live microphone peak/clipping meter (`pw-record`), PipeWire input volume
  slider and mute toggle (`wpctl`), clipping warning hint, and 3-second
  record-and-playback mic test.
- Headless `--list`, `--json`, and synthetic `--selftest` modes.
