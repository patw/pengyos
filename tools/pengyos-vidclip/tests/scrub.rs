//! Scrub-preview decode test (port of test_decoder.cpp / test_scrub.cpp).
//!
//! Generates a clip, fast-decodes the frame nearest a target position, and
//! checks geometry + pixel sanity. Skipped when ffmpeg is not installed.

use pengyos_vidclip::decode::{decode_frame, preview_geometry};
use pengyos_vidclip::probe::{self, MediaInfo};

fn ffmpeg_available() -> bool {
    std::process::Command::new("ffmpeg")
        .arg("-version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// A fixture clip of its own per test: the tests run in parallel and each
/// deletes its file when done.
fn fixture_info(name: &str) -> Option<MediaInfo> {
    if !ffmpeg_available() {
        return None;
    }
    let dir = std::path::PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("vidclip-tests");
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join(format!("scrub-{name}.mp4"));
    let status = std::process::Command::new("ffmpeg")
        .args([
            "-y", "-v", "error",
            "-f", "lavfi",
            "-i", "testsrc2=size=640x360:rate=30:duration=5",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-an",
            path.to_str().unwrap(),
        ])
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .ok()?;
    if !status.success() {
        return None;
    }
    let info = probe::probe(path.to_str().unwrap());
    if !info.valid {
        return None;
    }
    Some(info)
}

#[test]
fn preview_geometry_caps_width_and_pixels() {
    let mut info = MediaInfo::default();
    info.width = 1920;
    info.height = 1080;
    // Width cap 1280 → 1280x720 = 921.6k px, over the 480k budget →
    // scaled by sqrt(480000/921600) ≈ 0.7217 → 923x519.
    assert_eq!(preview_geometry(&info, 1280), (923, 519));
    // No width cap, but the pixel budget still applies:
    // sqrt(480000/2073600) ≈ 0.4811 → 923x519 (same aspect as above, so the
    // budget floor lands on the same size).
    assert_eq!(preview_geometry(&info, 0), (923, 519));
    assert_eq!(preview_geometry(&info, 4000), (923, 519));

    // 4:3 source: the budget is on pixel COUNT, so tall sources scale too
    // (a width-only cap would leave 960x720 = 2.6 MiB over the limit).
    let mut four_three = MediaInfo::default();
    four_three.width = 1440;
    four_three.height = 1080;
    let (w, h) = preview_geometry(&four_three, 0);
    assert!(w * h <= 480_000, "{w}x{h} over budget");
    assert!((w as f64 / h as f64 - 1440.0 / 1080.0).abs() < 0.02);

    // Small sources stay native.
    let mut small = MediaInfo::default();
    small.width = 640;
    small.height = 360;
    assert_eq!(preview_geometry(&small, 1280), (640, 360));
    assert_eq!(preview_geometry(&small, 0), (640, 360));

    // The whole point: every preview frame stays under the renderer's
    // 2 MiB synchronous-upload limit (MAX_SYNC_SIZE in iced's wgpu cache).
    for (w, h) in [
        preview_geometry(&info, 1280),
        preview_geometry(&info, 0),
        preview_geometry(&four_three, 0),
    ] {
        assert!(
            (w as usize) * (h as usize) * 4 < 2 * 1024 * 1024,
            "{w}x{h} exceeds the sync-upload limit"
        );
    }
}

#[test]
fn decode_frame_near_target() {
    let Some(info) = fixture_info("near") else {
        eprintln!("skipping: ffmpeg not installed");
        return;
    };
    // Native-size frame at ~2 s.
    let frame = decode_frame(&info.file_path, 2000, &info, 0).expect("decode at 2 s");
    assert_eq!((frame.width, frame.height), (640, 360));
    assert_eq!(frame.rgba.len(), 640 * 360 * 4);
    assert_eq!(frame.pts_ms, 2000);
    // testsrc2 is colorful: the frame must not be all-black (decode sanity).
    assert!(
        frame.rgba.iter().any(|&b| b != 0),
        "decoded frame is all zeros"
    );

    // Scaled preview frame: capped width, aspect kept.
    let small = decode_frame(&info.file_path, 1000, &info, 320).expect("decode at 1 s");
    assert_eq!(small.width, 320);
    assert_eq!(small.height, 180);
    assert_eq!(small.rgba.len(), 320 * 180 * 4);

    let _ = std::fs::remove_file(&info.file_path);
}

#[test]
fn decode_past_eof_reports_error() {
    let Some(info) = fixture_info("eof") else {
        eprintln!("skipping: ffmpeg not installed");
        return;
    };
    // 10 minutes into a 5-second clip: no frame, clean error (no panic).
    let r = decode_frame(&info.file_path, 600_000, &info, 0);
    assert!(r.is_err(), "expected an error past EOF, got {r:?}");
    let _ = std::fs::remove_file(&info.file_path);
}