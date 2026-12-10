//! Media probing against a real generated clip (port of test_mediainfo.cpp).
//!
//! Generates a `testsrc2` + `sine` clip with ffmpeg, probes it, and asserts
//! codec/resolution/fps/duration. Skipped when ffmpeg is not installed.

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

/// Generate a 2-second 320x240@30 clip with h264 + aac audio.
fn generate_clip(path: &std::path::Path) -> Result<(), String> {
    let status = std::process::Command::new("ffmpeg")
        .args([
            "-y",
            "-v", "error",
            "-f", "lavfi",
            "-i", "testsrc2=size=320x240:rate=30:duration=2",
            "-f", "lavfi",
            "-i", "sine=frequency=440:sample_rate=48000:duration=2",
            "-c:v", "libx264",
            "-pix_fmt", "yuv420p",
            "-c:a", "aac",
            // lavfi's sine is mono; whether the encoder keeps it mono differs
            // between FFmpeg builds, so ask for the stereo the test expects.
            "-ac", "2",
            path.to_str().unwrap(),
        ])
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::piped())
        .status()
        .map_err(|e| e.to_string())?;
    if status.success() {
        Ok(())
    } else {
        Err("ffmpeg clip generation failed".into())
    }
}

#[test]
fn parse_frame_rate() {
    assert_eq!(probe::parse_frame_rate("30/1"), 30.0);
    assert_eq!(probe::parse_frame_rate("24000/1001"), 24000.0 / 1001.0);
    assert_eq!(probe::parse_frame_rate("0/0"), 0.0); // unknown
    assert_eq!(probe::parse_frame_rate(""), 0.0);
    assert_eq!(probe::parse_frame_rate("garbage"), 0.0);
    assert_eq!(probe::parse_frame_rate("30"), 0.0); // no denominator
}

#[test]
fn parse_probe_json_picks_primary_streams() {
    let doc = serde_json::json!({
        "format": { "format_name": "mov,mp4,m4a", "duration": "12.5" },
        "streams": [
            { "codec_type": "video", "codec_name": "h264", "width": 1920, "height": 1080,
              "avg_frame_rate": "30000/1001", "r_frame_rate": "30/1" },
            { "codec_type": "video", "codec_name": "mjpeg", "width": 160, "height": 120 },
            { "codec_type": "audio", "codec_name": "aac", "sample_rate": "48000", "channels": "2" },
            { "codec_type": "audio", "codec_name": "opus", "sample_rate": "44100", "channels": "1" }
        ]
    });
    let info = probe::parse_probe_json(&doc, "/x/video.mp4");
    assert!(info.valid);
    assert_eq!(info.video_codec, "h264");
    assert_eq!((info.width, info.height), (1920, 1080));
    assert!((info.fps - 30000.0 / 1001.0).abs() < 1e-9);
    assert_eq!(info.audio_codec, "aac");
    assert_eq!(info.sample_rate, 48000);
    assert_eq!(info.channels, 2);
    assert!((info.duration_seconds - 12.5).abs() < 1e-9);
    assert_eq!(info.duration_ms(), 12500);
    assert_eq!(info.container, "mov,mp4,m4a");
    assert!(info.has_video() && info.has_audio());
}

#[test]
fn parse_probe_json_no_streams_is_invalid() {
    let doc = serde_json::json!({ "format": { "format_name": "raw" }, "streams": [] });
    let info = probe::parse_probe_json(&doc, "/x/empty");
    assert!(!info.valid);
    assert!(info.error.contains("No video or audio"));
}

#[test]
fn format_helpers() {
    assert_eq!(probe::format_time(65500), "01:05.500");
    assert_eq!(probe::format_clock(3661500), "01:01:01.500");
    assert_eq!(probe::format_span(5000), "5s");
    assert_eq!(probe::format_span(65000), "1:05s");
    assert_eq!(probe::format_span(3600000), "1:00:00s");
}

#[test]
fn probe_generated_clip() {
    if !ffmpeg_available() {
        eprintln!("skipping: ffmpeg not installed");
        return;
    }
    let dir = std::path::PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("vidclip-tests");
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("fixture.mp4");
    generate_clip(&path).expect("generate fixture");

    let info = probe::probe(path.to_str().unwrap());
    assert!(info.valid, "probe failed: {}", info.error);
    assert_eq!(info.video_codec, "h264");
    assert_eq!(info.audio_codec, "aac");
    assert_eq!((info.width, info.height), (320, 240));
    assert!((info.fps - 30.0).abs() < 0.5, "fps was {}", info.fps);
    assert!(
        (info.duration_seconds - 2.0).abs() < 0.25,
        "duration was {}",
        info.duration_seconds
    );
    assert_eq!(info.sample_rate, 48000);
    assert_eq!(info.channels, 2);

    let _ = std::fs::remove_file(&path);
}

#[test]
fn probe_missing_file_is_invalid() {
    let info = probe::probe("/nonexistent/vidclip/nope.mp4");
    assert!(!info.valid);
    assert!(info.error.contains("does not exist"));
    let _ = MediaInfo::default(); // smoke: Default impl exists
}