# Changelog

All notable changes to `pengyos-vidclip` (VidClip). The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are semver.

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
