# pengyos-vidclip (VidClip)

*VidClip* trims a video on the PengyOS Desktop: open a file, drag IN/OUT
markers on the timeline scrubber, export the range. Stream copy for a plain cut,
or a re-encode (H.264, H.265, AV1, VP9 with AAC, Opus or PCM) on the CPU or on a
GPU encoder that has proved it works on this machine (NVENC, VA-API), with
loudness-normalized audio. Scrubbing feels like VLC: picture and sound follow
the drag.

A port of the operator's VidClipQT prototype (C++20/Qt6) to Rust and libcosmic.
FFmpeg does the media work as a subprocess (the image's `ffmpeg` and
`ffprobe`); sound goes to ALSA through a dlopened `libasound.so.2`. The
contract is [`spec.md`](spec.md).

## Use

```sh
pengyos-vidclip                     # the window (Applications → Utilities → VidClip)
pengyos-vidclip clip.mp4            # open this file (also Files → Open With)
pengyos-vidclip --encoders          # what this machine can encode with (GPU ones tested)
pengyos-vidclip --export in.mkv - 12000 27500 --video h264 --gpu nvenc
                                    # IN/OUT in ms; "-" = in_clip.mp4 beside the input
pengyos-vidclip --export in.mp4 - 0 90000 --cut 20000-45000
                                    # 0:00-1:30 without 0:20-0:45
```

| Action | How |
|--------|-----|
| Open a file | **Open** button, `Ctrl+O`, or a path argument |
| Play / pause | `Space` (or the Play/Pause button) |
| Scrub | click or drag the timeline scrubber |
| Set IN / OUT | `I` / `O` (at the playhead), buttons too; `Del` clears |
| Cut out a middle part | set IN / OUT around it, then **Trim**; `Ctrl+Z` (or **Undo trim**) puts it back |
| Nudge position | `←` / `→` (±1 s), `Shift+←/→` (±5 s) |
| Speed | `J` / `K` / `L` (slower / reset / faster) or the `<<` `>>` buttons |
| Volume | slider in the transport row |
| Export | **Export Clip** button → dialog → Export |


## Encoders

The dialog offers the codecs the installed FFmpeg has (`ffmpeg -encoders`,
fail-open when that fails). PengyOS's FFmpeg has libx264, libx265, libsvtav1
and libvpx-vp9 since the POS-053 codec update (26.12). GPU encoders are listed
by FFmpeg whether or not the hardware exists, so each one encodes a test frame
first; "Encode on" offers only the ones that passed:

- NVIDIA editions: `h264_nvenc`, `hevc_nvenc`, `av1_nvenc` (RTX 40 and newer).
- Intel (iHD) and AMD (Mesa): `h264_vaapi`, `hevc_vaapi`, and `vp9_vaapi`,
  `av1_vaapi` where the chip has them (an Alder Lake-N has no AV1 encoder).

## Build and test

```sh
cargo test                                   # std-only core, no display
cargo build --release --features cosmic      # the window
scripts/build-cosmic.sh pengyos-vidclip      # as the image builds it (repo root)
```

`Cargo.lock` is pengyos-camera's (same libcosmic pin and features) and is
load-bearing: libcosmic's unpinned git dependencies have drifted upstream, so
do not `cargo update` it; reseed from another app's lock instead. The
ffmpeg-backed tests (probe a generated clip, scrub decode, live encoder list)
skip where ffmpeg is missing.

## Known gaps

- Playback position reads ~60 ms behind wall clock (ALSA buffer latency); video
  pacing is independent, so picture/audio stay in sync — only the readout lags.
- No drag & drop (the Qt original had it); open via dialog/`Ctrl+O`/CLI arg.
- No thumbnail strip on the scrubber (the Qt widget supported one; the canvas
  program here draws ruler + range + markers + playhead).
- **Preview frames are capped at 480k pixels (~923×519 for 16:9).** This iced
  fork's wgpu image cache only uploads images synchronously under 2 MiB
  (`MAX_SYNC_SIZE` in `iced/wgpu/src/image/cache.rs`); bigger frames go to the
  async raster worker and the first draw comes back blank — at 30 fps that is a
  white flash between every frame. The cap lives in
  `decode::PREVIEW_PIXEL_BUDGET` (pixel *count*, so 4:3/portrait sources are
  covered too). Raising it requires a renderer change, not just a bigger number.