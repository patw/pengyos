# Changelog

All notable changes to `pengyos-camera` are documented in this file.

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
