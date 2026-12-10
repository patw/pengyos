//! Encoder-list parsing + live probe tests (port of test_probe_encoders.cpp).

use pengyos_vidclip::export::{parse_encoder_list, probe_encoders};

const FIXTURE: &str = "\
Encoders:
  V..... libx264          H.264 (H264) / AVC
  V..... libx265          H.265 / HEVC
  V....D libvpx-vp9       VP9
  V..XB. libaom-av1       AV1
  A..... aac              AAC (Advanced Audio Coding)
  A....D libopus          Opus
  A..... pcm_s16le        PCM
  V..... png              
 V..... = Video
 A..... = Audio
 S..... = Subtitle
";

#[test]
fn parse_encoder_list_extracts_names() {
    let encs = parse_encoder_list(FIXTURE);
    for expected in [
        "libx264",
        "libx265",
        "libvpx-vp9",
        "libaom-av1",
        "aac",
        "libopus",
        "pcm_s16le",
    ] {
        assert!(
            encs.contains(&expected.to_string()),
            "missing {expected} in {encs:?}"
        );
    }
    // Legend lines (" V..... = Video") and junk are skipped.
    assert!(!encs.contains(&"=".to_string()));
    assert!(!encs.contains(&"Video".to_string()));
    // Sorted (BTreeSet), like the Qt QSet iteration order.
    let mut sorted = encs.clone();
    sorted.sort();
    assert_eq!(encs, sorted);
}

#[test]
fn parse_encoder_list_empty() {
    assert!(parse_encoder_list("").is_empty());
    assert!(parse_encoder_list("no encoders here\njust text").is_empty());
}

#[test]
fn live_probe_is_non_empty() {
    if std::process::Command::new("ffmpeg")
        .arg("-version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| !s.success())
        .unwrap_or(true)
    {
        eprintln!("skipping: ffmpeg not installed");
        return;
    }
    let encs = probe_encoders();
    assert!(
        !encs.is_empty(),
        "ffmpeg -encoders parsed to an empty list"
    );
    // PengyOS ships libx264 + aac; if this ever fails the export defaults
    // would silently change, so it is worth knowing.
    assert!(
        encs.iter().any(|e| e == "libx264") || encs.iter().any(|e| e == "aac"),
        "expected at least libx264 or aac in {encs:?}"
    );
}