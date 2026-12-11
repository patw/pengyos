# spec.md: pengyos-vidclip (VidClip)

VidClip trims a video. The user opens a file, marks an IN and an OUT point on a
timeline scrubber, and exports that range: stream-copied, or re-encoded to the
container and codec they choose, with loudness-normalized audio. It is the
Desktop's answer to "cut this bit out and send it", without a whole editor.

It is a port of the operator's VidClipQT prototype (C++20/Qt6), rewritten in
Rust on the same libcosmic as the other PengyOS apps. FFmpeg does all media work
as a subprocess (`ffmpeg`, `ffprobe` from `PATH`); nothing links libav*.

## Purpose

Load, scrub, mark, export: one file in, one trimmed file out. The feel is
VLC-like: dragging the scrubber updates the picture and plays sound near-instantly,
even if the sound is jumpy.

Non-goals: no multi-track or multi-clip timeline, no project files, no proxies,
titles, keyframes or effects beyond normalize + volume boost, no network features,
no bundled FFmpeg.

## Behaviour

1. **Open.** The Open button, `Ctrl+O`, or a path argument
   (`pengyos-vidclip FILE`; a path that is not a file leaves the empty state).
   The launcher takes `%f`, so Files' "Open With" works. `ffprobe` reads
   duration, resolution, frame rate, codecs and the audio layout, shown in an info
   line. A file with neither video nor audio is refused with a clear message.
2. **Playback.** Play/Pause (button, `Space`), speed 0.25x to 2x (`J`/`K`/`L`),
   volume slider. Sound goes to ALSA (`libasound.so.2`, dlopened at run time, so
   PipeWire's ALSA plugin); without it, playback is video-only.
3. **Scrub.** Clicking (a press on the strip itself, not a click elsewhere in
   the window) or dragging the timeline seeks and shows the frame nearest
   the position from a fast single-frame decode, before playback catches up.
   With a known frame rate, the playhead and markers snap to whole frames
   (`snap_to_frame`); with an unknown rate (`fps <= 0`) snapping is a no-op.
   Preview frames are capped at 480k pixels (the wgpu image cache uploads only
   images under 2 MiB synchronously; bigger ones flash white).
4. **Markers.** `I` sets IN and `O` sets OUT at the playhead, `Del` clears both;
   the handles drag. Follow semantics: dragging IN past OUT pushes OUT along,
   dragging OUT before IN pulls IN along; always `0 <= IN <= OUT <= duration`.
   `←`/`→` nudge 1 s, `Shift` 5 s.
4a. **Trim.** The Trim button cuts IN..OUT out of the video (to drop a slow
   middle part) and resets IN/OUT to the whole video. Cuts are source ranges,
   kept sorted with overlaps merged (`add_cut`); the timeline draws them dark
   and struck through, the marker label gives the length left, and playback
   jumps over them. Undo trim (`Ctrl+Z`) restores the cuts as they were before
   the last Trim; opening a file clears them. Trim with IN/OUT on the whole
   video, or one that would leave nothing, only says why in the status line.
5. **Export.** The dialog offers only valid pairs:

   | Container | Video | Audio |
   |---|---|---|
   | MP4 | H.264, H.265, AV1 | AAC |
   | MOV | H.264, H.265 | AAC, PCM |
   | MKV | H.265, VP9, AV1 | Opus |

   plus **Copy** (stream copy, no re-encode), a CRF quality slider, a resolution
   scale (100/75/50/25 %), the audio bitrate, normalize, volume boost and the
   output path (default `<input stem>_clip.<ext>` beside the input), in two
   columns (video left, audio right; one long column ran past the bottom of
   the default window), scrollable when the window is smaller still. The range
   is validated (`0 <= IN < OUT`) before FFmpeg starts, and so are the cuts
   (`check_cuts`): Copy refuses a cut inside the range (a stream copy cannot
   leave a middle part out), and cuts that remove everything are refused. The export runs off the
   UI thread, shows progress from FFmpeg's `time=` field as a fraction of the
   clip, and can be cancelled (the result says `cancelled`). On failure the
   dialog shows FFmpeg's own error lines (the last few non-progress lines of
   stderr), never a bare exit code.
6. **The FFmpeg command** (`build_args`, pure):
   - fast seek (the default): `-ss IN` before `-i`, `-t DURATION`; accurate
     seek: `-ss IN` after `-i`, `-to END`.
   - encoders: `h264→libx264`, `hevc→libx265`, `vp9→libvpx-vp9`,
     `av1→libsvtav1`; audio `aac→aac`, `opus→libopus`, `pcm→pcm_s16le`
     (PCM has no `-b:a`).
   - quality: the slider is on x264's CRF scale (0..51, default 23), passed as
     is to libx264/libx265. SVT-AV1 and libvpx-vp9 count 0..63, where 23 is
     near-lossless, so they get `N+12` and `N+8` (their own defaults, 35 and 31,
     at 23), clamped to 63. VP9 adds `-b:v 0` (constant quality; a bare CRF is
     only a cap under libvpx's default bitrate) and `-deadline good -cpu-used 4
     -row-mt 1` (libvpx's defaults are its slowest settings).
   - H.264 is written `-pix_fmt yuv420p` (a 10-bit or 4:4:4 source would
     otherwise give a stream most players and sites refuse), except on VA-API,
     which uploads nv12.
   - scale: `-vf scale=trunc(iw*S/2)*2:trunc(ih*S/2)*2` only when `S != 1`.
   - audio: `loudnorm=I=-16:TP=-1.5:LRA=11` when normalizing, `volume=+XdB`
     when boosting; neither applies to stream copy.
   - cuts (`kept_segments`, `cut_filters`): the seek runs from the start of
     the first kept part to the end of the last, so a cut at either end only
     moves it. Cuts in the middle add `select='between(t,a,b)+…'` and
     `setpts='PTS-(gte(T,s1)*g1+…)/TB'` (and `aselect`/`asetpts`) ahead of the
     other filters: each frame's own timestamp minus the gaps before it, so
     variable-frame-rate video and the audio stay in sync. Times are relative
     to the seek point. Progress is against the length after cuts.
   - MP4/MOV: `-movflags +faststart`.
7. **Encoder probing.** At start, `ffmpeg -encoders` is parsed and the dialog
   offers only codecs the installed FFmpeg has. A codec row left empty says so.
   If the probe fails or ffmpeg is missing, the dialog **fails open** with the
   full table, so MP4/H.264 + AAC stays selectable.

   7a. **GPU encoders.** `-encoders` lists `*_nvenc` and `*_vaapi` whether or not
   the machine can use them, so each listed one (`h264/hevc/av1_nvenc`,
   `h264/hevc/vp9/av1_vaapi`) is tested by encoding one 320x240 black frame to
   the null muxer, in the background. "Encode on" offers the CPU always, and a
   GPU path only for a codec whose encoder passed (NVENC first). A GPU choice
   the new codec cannot use falls back to the CPU. Rate control: NVENC
   `-preset p5 -rc vbr -b:v 0 -cq N`; VA-API `-vaapi_device
   /dev/dri/renderD128 … -vf [scale,]format=nv12,hwupload -rc_mode CQP -qp N`
   with QP `N+3` for H.264/H.265 (a constant QP spends far more bits than the
   same CRF: QP 26 matched libx264 CRF 23 on Intel and AMD); VP9/AV1 on VA-API
   take a 0..255 q-index: `4N`, clamped. Stream copy never
   uses the GPU.
8. **Command line.** The same binary, in any build, takes:
   `--probe FILE`, `--encoders` (each codec's CPU encoder, and every GPU
   encoder as works / listed but cannot encode here / not built),
   `--export IN OUT IN_MS OUT_MS [--container …] [--video …] [--audio …]
   [--copy] [--no-normalize] [--crf N] [--scale S] [--gpu nvenc|vaapi]
   [--cut START_MS-END_MS]...`
   (OUT `-` = the default path) and `--selftest CLIP` (the playback engine,
   headless). Anything else opens the window.

## Acceptance criteria

- `cargo test` (std-only, no display) passes: export argv for every
  container/codec pair, both seek modes, scale, stream copy, filters, VP9
  constant quality, H.264 pixel format, faststart, NVENC and VA-API argv, GPU
  fallback, the one-frame probe argv, `accels_for`, the stderr error text,
  timeline math and follow semantics, frame snapping, ffprobe JSON parsing,
  encoder-list parsing, progress parsing. The ffmpeg-backed tests (probe a
  generated clip, scrub decode, live encoder list) skip where ffmpeg is absent.
- On a Desktop image with the POS-053 codecs: `pengyos-vidclip --encoders`
  shows libx264, libx265, libsvtav1 and libvpx-vp9 as yes, and the GPU
  encoders the hardware really has as `works` (behobasement, Alder Lake-N:
  h264_vaapi and hevc_vaapi work, av1_vaapi is listed but cannot encode).
- `pengyos-vidclip --export` produces a playable clip for MP4/H.264,
  MP4/AV1, MKV/VP9 and stream copy; the dialog does the same.
- A cut export keeps every frame where it belongs: against a trim+concat
  reference of the same parts, every frame matches (Pixel clip, 0-30 s minus
  10-20 s on the CPU and 20-60 s minus two cuts on NVENC: 600/600 and 750/750
  frames, mean PSNR 47-48 dB), and audio ends within 0.1 s of video.

## Layout

- `src/lib.rs`: module map and helpers. `src/main.rs`: the window or the
  command-line modes.
- `src/probe.rs` (ffprobe), `src/timeline.rs` (scrubber math), `src/export.rs`
  (argv, encoder and GPU probing, the runner), `src/decode.rs` (frame and audio
  streams off ffmpeg), `src/audio.rs` (ALSA via dlopen), `src/player.rs`
  (playback clock).
- `src/app/` (feature `cosmic`): the libcosmic window and the timeline canvas.
