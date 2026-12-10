# pengyos-camera — "Camera", test your camera & mic and record photos or videos

## Summary
A small libcosmic app for the PengyOS Desktop that lets you check your camera
and microphone before a call, snap photos, and record short video clips straight
to `~/Videos/`. It shows a live mirrored camera preview, a real-time microphone
peak/clipping meter with a PipeWire input gain slider and 3-second playback
test, one-click Photo (`~/Pictures/`) and Record Video (`~/Videos/`) capture,
and, with no camera at all, Record Audio (`~/Music/`).

## Purpose
COSMIC Settings (epoch 1.12) has no camera preview and no live microphone level
meter, so users have no way to verify framing, hardware camera kill switches, or
mic clipping (such as Realtek `Internal Mic Boost` over-driving above ~40%)
until they join a video call. PengyOS Desktop also does not ship a dedicated
camera or photobooth app. `pengyos-camera` closes both gaps using only media
tools already shipped in the Desktop image (`ffmpeg`, `pw-record`, `pw-play`,
`wpctl`) and the shared `libcosmic` build.

## Deliverable
A Rust crate `pengyos-camera` (MIT), built like `pengyos-gamepads` and
`pengyos-disks`:
- `src/lib.rs` — `std`-only decision logic, `cargo test`-able with no display
  and no `/dev`: V4L2 sysfs camera discovery and metadata-node filtering,
  `wpctl get-volume` parser, PCM s16le peak/RMS/dBFS/clipping meter math,
  timestamped output path generation (`~/Videos/`, `~/Pictures/`, `~/Music/`),
  `ffmpeg` command builders for preview / recording / audio-only recording /
  photo capture, the status lines a recording ends with, and `--list` /
  `--json` formatters.
- `src/backend.rs` (feature `cosmic`) — process management for live camera
  preview (`ffmpeg` -> RGBA frames), live mic metering (`pw-record` -> s16le
  chunks), simultaneous preview + `.mp4` recording (single `ffmpeg` with two
  outputs so `/dev/videoN` is never opened twice), PNG photo saving, 3-second
  mic test record/playback, audio-only `.m4a` recording, noticing an `ffmpeg`
  that exited by itself, local-time file stamps (`date`), and `wpctl`
  volume/mute control.
- `src/app.rs` (feature `cosmic`) — the `libcosmic` window: camera selector,
  mirrored preview canvas with flip toggle, a no-camera empty state, live
  mic meter bar with green/yellow/red clipping zones and clipping hint, mic
  volume slider + mute + 3-second mic test, Take Photo button, Record
  Video / Record Audio / Stop button with live timer, and a status line with
  "Open Pictures" / "Open Videos" / "Open Music".
- `src/main.rs` — CLI entry point (`--list`, `--json`, `--selftest`, or GUI).

## Interface
- `pengyos-camera` — opens the Camera window.
- `pengyos-camera --list` — prints detected cameras and the current default mic
  volume (no window; works over SSH).
- `pengyos-camera --json` — prints the same status as JSON.
- `pengyos-camera --selftest` — opens the window driven by a synthetic color
  test card and synthetic mic meter, with no camera or microphone required.

## Behaviour

**Camera discovery.** Reads `/sys/class/video4linux/videoN/{name,index}`. UVC
webcams expose two nodes per physical camera (`index = 0` for video capture and
`index = 1` for metadata); nodes with `index != 0` are filtered out so each
physical camera appears once. Devices are sorted numerically by `videoN`.

**No camera.** A laptop's camera switch or a pulled USB cable removes the
device outright, so the app cannot tell why a camera is missing and does not
guess: it says no camera was found and to check a switch or shutter if the
laptop has one. (0.1 read Lenovo's `ideapad_acpi` `camera_power` for this; on
beholaptop it reads `0` with the camera working, so it was dropped in 0.2.) The
microphone section works as usual, and the Record button becomes **Record
Audio**, which saves the default microphone to
`~/Music/Camera_YYYY-MM-DD_HH-MM-SS.m4a` (AAC). Cameras are rescanned every
2 s, so the preview stops when the camera goes and restarts when it returns.

**Live preview & recording.** The camera's modes are probed once per device
(`ffmpeg -f v4l2 -list_formats all`). It is opened as MJPEG at 30 fps, never in
ffmpeg's default mode (on UVC webcams raw YUYV at 720p, ~9 fps over USB 2.0):
the smallest mode covering 640×360 for the preview, up to 1280×720 for a
recording; raw YUYV up to 640×480 is the fallback, and ffmpeg's own choice when
nothing is listed. Preview runs `ffmpeg -f v4l2` producing 640×360 RGBA frames
at the camera's rate (no `-r`), and the capture thread wakes the window for each
frame, displayed via `widget::image::Handle::from_rgba`. When the preview is
drawn smaller than 85% of 640×360 (in physical pixels), the capture thread
shrinks the frame to that size first, because iced would otherwise resample
every frame on the UI thread. The preview fills the height the controls leave,
so the controls stay visible at the 600×560 minimum window size.
Horizontal mirroring (`hflip`) is on by default for preview ("mirror mode") and
can be toggled. When recording starts, preview switches seamlessly to a single
`ffmpeg` process reading V4L2 video + PipeWire/Pulse default audio with two
outputs: the live preview pipe (mirrored if enabled) and an unmirrored `.mp4`
(H.264 via `libx264 -preset veryfast -crf 23 -pix_fmt yuv420p`, or `mpeg4 -q:v 4`
when FFmpeg has no libx264, + `aac` + `faststart`) saved to `~/Videos/Camera_YYYY-MM-DD_HH-MM-SS.mp4`.
File names use local time. Stopping sends `q\n` to `ffmpeg` so the container
finalizes cleanly, then resumes preview-only mode. The file output carries
`-shortest`, so if the camera goes away mid-recording the file ends there and
`ffmpeg` exits; the app notices the exit, says "Camera disconnected. Video saved
to Videos/…", and falls back to the no-camera state. Any other unasked exit is
reported with ffmpeg's last error line.

**Photos.** Clicking **Take Photo** encodes the current preview frame via
`ffmpeg` to `~/Pictures/Camera_YYYY-MM-DD_HH-MM-SS.png` without interrupting
the live preview stream.

**Microphone meter & controls.** A background `pw-record` stream (16 kHz mono
s16le) computes peak amplitude, dBFS, and clipping (`peak >= 0.95` sustained).
The bar shows the RMS level (instant attack, 24 dB/s release) on a -50..0 dBFS
scale, so a quiet room's noise floor (about -48 dBFS on a laptop mic) reads
near empty; a peak-hold marker shows peaks.
The UI renders a segmented green/yellow/red meter, a clipping hint when
over-driven, a PipeWire input volume slider (`wpctl set-volume`), a mute toggle,
and a **Test Mic (3s)** button that records 3 seconds and plays it back via
`pw-play`.

## Acceptance criteria
1. `cargo test -q` passes all unit tests in `tools/pengyos-camera` with no
   display, no `/dev/video*`, and no PipeWire daemon.
2. `scripts/build-cosmic.sh pengyos-camera` builds `pengyos-camera` with
   `--features cosmic --locked` into `$PENGYOS_COSMIC_BUILD/install-gui/release/pengyos-camera`.
3. `pengyos-camera --list` and `--json` work headlessly over SSH.
4. `scripts/pengyos_gate.py run --mode full` passes, including wiring checks in
   `scripts/tests/test_cosmic_app_wiring.py`.
