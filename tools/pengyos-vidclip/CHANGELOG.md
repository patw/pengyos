# Changelog

All notable changes to `pengyos-vidclip` (VidClip). The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are semver.

## [0.3.0] - 2026-12-11

### Added
- **Trim** cuts the IN..OUT section out of the video and resets IN/OUT to the
  whole video, for dropping a slow middle part (ends were already easy). Cut
  parts are drawn dark on the timeline, playback skips them, the label shows
  the length left, and Undo trim / `Ctrl+Z` puts the last one back. The export
  closes the gaps with `select` + `setpts` from each frame's own timestamp
  (every frame checked against a trim+concat reference). Copy refuses a middle
  cut. The command line takes `--cut START_MS-END_MS`, repeatable.

### Changed
- The To IN and To OUT buttons are gone (Trim took their place).
- The export dialog is two columns, video and audio: as one column it ran past
  the bottom of the default window and hid Output and the Export button. It
  scrolls in a window smaller than that.
- VA-API H.264/H.265 use QP = quality + 3. A constant QP spends far more bits
  than the same CRF: at the default 23, an AMD H.265 export of a 20 s Pixel cut
  was 59 MB, bigger than the 52 MB source. QP 26 matched libx264 CRF 23 (VMAF
  ~94, similar size) on Intel (behobasement) and AMD (beholaptop).

### Fixed
- Clicking any button in the window (IN, OUT, Clear, Play) also moved the
  playhead to that button's x: the timeline took every click, not only the ones
  on it. Found driving the window with pengyos-screen.

## [0.2.1] - 2026-12-10

### Fixed
Measured on a 20 s cut of a 1080p30 Pixel phone video (HEVC, ~20 Mbit/s), VMAF
against a lossless cut of the source:
- **VP9 took 11 minutes** (669 s): libvpx's defaults are its slowest settings.
  `-deadline good -cpu-used 4 -row-mt 1` brings it to 83 s (VMAF 96.6).
- **AV1 and VP9 files were bloated.** The quality slider (x264's scale, 23)
  went unchanged to encoders that count 0..63, where 23 is near-lossless: AV1
  came out 64 MB against H.264's 28 MB. AV1 now gets N+12 and VP9 N+8 (their
  own defaults at 23): AV1 18 MB at VMAF 94.1, H.264 27.7 MB at 94.3.

## [0.2.0] - 2026-12-10

Brought into PengyOS as a Desktop app (`tools/pengyos-vidclip`).

### Added
- GPU encoders: NVENC (`h264/hevc/av1_nvenc`) and VA-API (`h264/hevc/vp9/av1_vaapi`),
  each offered only after it encodes a test frame on this machine ("Encode on"
  in the dialog, `--gpu nvenc|vaapi` on the command line).
- `--encoders`: what this machine can encode with, GPU encoders tested.
- The command-line modes (`--probe`, `--export`, `--encoders`, `--selftest`)
  work in the window build too, for terminals, scripts and Pengy.
- AV1 in MP4.
- `-movflags +faststart` for MP4/MOV; H.264 written as 8-bit 4:2:0.

### Changed
- AV1 encodes with SVT-AV1 (`libsvtav1`), the encoder PengyOS ships, not libaom.
- The `cosmic` feature is off by default, like the other PengyOS apps; the image
  builds with `--features cosmic`. The libcosmic feature set and `Cargo.lock`
  match pengyos-camera's, so they share one build cache.

### Fixed
- A short FFmpeg failure (e.g. `Unknown encoder 'libx264'`) showed a bare exit
  code: the error text was only kept once stderr passed 8 KB. The dialog now
  shows FFmpeg's last few non-progress lines.
- VP9 exports used constrained quality under libvpx's default bitrate (a bare
  `-crf`); `-b:v 0` makes the CRF the quality.
- The scrub tests shared one fixture file that each deleted when done, so they
  failed when run in parallel. The probe test now asks for stereo, which an
  FFmpeg build may not keep from lavfi's mono `sine`.

## [0.1.0] - 2026-12-10

The Rust port of VidClipQT on libcosmic: probe, playback with sound, instant
scrub, IN/OUT markers with follow semantics and frame snapping, export with
stream copy or re-encode, loudness normalization and volume boost, encoder
probing (fail open), headless tests.
