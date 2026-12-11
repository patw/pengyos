//! pengyos-vidclip — VidClip, the PengyOS video clipper (port of VidClipQT).
//!
//! With the `cosmic` feature (the image's build) it opens the libcosmic window
//! unless the first argument is a command-line mode; without it, only the
//! command-line modes exist (probe / encoders / export / selftest).

use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();

    // The command-line modes work in every build, so a terminal, a script or
    // Pengy can trim a clip with no window: `pengyos-vidclip --export …`.
    let cli = args.first().is_some_and(|a| {
        matches!(a.as_str(), "--probe" | "--export" | "--selftest" | "--encoders" | "--help" | "-h")
    });

    #[cfg(feature = "cosmic")]
    if !cli {
        return match pengyos_vidclip::app::run(&args) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("pengyos-vidclip: {e}");
                ExitCode::FAILURE
            }
        };
    }
    #[cfg(not(feature = "cosmic"))]
    let _ = cli;

    headless(&args)
}

/// Command-line modes: `--probe FILE`, `--encoders`,
/// `--export IN OUT IN_MS OUT_MS [--container C] [--video V] [--audio A]
/// [--copy] [--no-normalize] [--crf N] [--scale S] [--gpu nvenc|vaapi]`,
/// `--selftest CLIP`.
fn headless(args: &[String]) -> ExitCode {
    use std::path::PathBuf;
    use pengyos_vidclip::export::{self, Container, ExportSettings};
    use pengyos_vidclip::probe;

    if args.is_empty() || args[0] == "--help" || args[0] == "-h" {
        eprintln!("usage: pengyos-vidclip [FILE]   (the window)");
        eprintln!("       pengyos-vidclip --probe FILE");
        eprintln!("       pengyos-vidclip --encoders   (the encoders this machine can use, GPU ones tested)");
        eprintln!("       pengyos-vidclip --export IN OUT IN_MS OUT_MS [--container mp4|mov|mkv] [--video h264|hevc|vp9|av1] [--audio aac|opus|pcm] [--copy] [--no-normalize] [--crf N] [--scale S] [--gpu nvenc|vaapi] [--cut START_MS-END_MS]...");
        eprintln!("         (OUT \"-\" = <input>_clip.<ext> next to the input)");
        eprintln!("       pengyos-vidclip --selftest CLIP   (headless playback-engine check)");
        return ExitCode::FAILURE;
    }

    match args[0].as_str() {
        "--encoders" => {
            let listed = export::probe_encoders();
            for code in ["h264", "hevc", "vp9", "av1"] {
                let enc = export::video_encoder_name(code);
                let have = listed.iter().any(|l| *l == enc);
                println!("{:<5} cpu {:<12} {}", code, enc, if have { "yes" } else { "no" });
            }
            let working = export::probe_hw_encoders(&listed);
            for (_, _, enc) in export::hw_candidates() {
                let state = if working.contains(&enc) {
                    "works"
                } else if listed.contains(&enc) {
                    "listed, cannot encode here"
                } else {
                    "not built"
                };
                println!("gpu   {:<16} {}", enc, state);
            }
            ExitCode::SUCCESS
        }
        "--probe" => {
            if args.len() < 2 {
                eprintln!("--probe needs a file");
                return ExitCode::FAILURE;
            }
            let info = probe::probe(&args[1]);
            if !info.valid {
                eprintln!("probe failed: {}", info.error);
                return ExitCode::FAILURE;
            }
            println!("{}", probe::format_info(&info));
            ExitCode::SUCCESS
        }
        "--export" => {
            // --export IN OUT IN_MS OUT_MS [flags...]
            if args.len() < 6 {
                eprintln!("--export needs IN OUT IN_MS OUT_MS");
                return ExitCode::FAILURE;
            }
            let mut s = ExportSettings {
                input_path: PathBuf::from(&args[1]),
                in_ms: args[3].parse().unwrap_or(0),
                out_ms: args[4].parse().unwrap_or(0),
                ..Default::default()
            };
            // args[2] is the output path; "-" (or empty) means the default
            // (<input stem>_clip.<ext> next to the input), resolved after
            // flag parsing since --container can change the extension.
            let explicit_out = if args[2] != "-" && !args[2].is_empty() {
                Some(PathBuf::from(&args[2]))
            } else {
                None
            };
            let mut i = 5;
            while i < args.len() {
                match args[i].as_str() {
                    "--container" => {
                        s.container = match args.get(i + 1).map(|s| s.as_str()) {
                            Some("mov") => Container::Mov,
                            Some("mkv") => Container::Mkv,
                            _ => Container::Mp4,
                        };
                        i += 1;
                    }
                    "--video" => {
                        use pengyos_vidclip::export::VideoCodec;
                        s.video_codec = match args.get(i + 1).map(|s| s.as_str()) {
                            Some("hevc") => VideoCodec::Hevc,
                            Some("vp9") => VideoCodec::Vp9,
                            Some("av1") => VideoCodec::Av1,
                            _ => VideoCodec::H264,
                        };
                        i += 1;
                    }
                    "--audio" => {
                        use pengyos_vidclip::export::AudioCodec;
                        s.audio_codec = match args.get(i + 1).map(|s| s.as_str()) {
                            Some("opus") => AudioCodec::Opus,
                            Some("pcm") => AudioCodec::Pcm,
                            _ => AudioCodec::Aac,
                        };
                        i += 1;
                    }
                    "--copy" => s.stream_copy = true,
                    "--no-normalize" => s.normalize = false,
                    "--crf" => {
                        if let Some(v) = args.get(i + 1).and_then(|v| v.parse().ok()) {
                            s.crf = v;
                            i += 1;
                        }
                    }
                    "--gpu" => {
                        use pengyos_vidclip::export::Accel;
                        s.accel = match args.get(i + 1).map(|s| s.as_str()) {
                            Some("nvenc") => Accel::Nvenc,
                            Some("vaapi") => Accel::Vaapi,
                            _ => Accel::Software,
                        };
                        i += 1;
                    }
                    "--cut" => {
                        // --cut START_MS-END_MS (repeatable): leave that part out.
                        if let Some((a, b)) = args.get(i + 1).and_then(|v| v.split_once('-')) {
                            if let (Ok(a), Ok(b)) = (a.parse(), b.parse()) {
                                s.cuts = export::add_cut(&s.cuts, a, b);
                            }
                            i += 1;
                        }
                    }
                    "--scale" => {
                        if let Some(v) = args.get(i + 1).and_then(|v| v.parse().ok()) {
                            s.scale = v;
                            i += 1;
                        }
                    }
                    _ => {}
                }
                i += 1;
            }
            s.output_path = explicit_out.unwrap_or_else(|| {
                export::default_output_path(&s.input_path, s.container)
            });
            let progress = std::sync::Arc::new(std::sync::Mutex::new(0.0f64));
            let cancel = std::sync::atomic::AtomicBool::new(false);
            let r = export::run_export(&s, &progress, &cancel);
            if r.success {
                println!("exported to {}", s.output_path.display());
                ExitCode::SUCCESS
            } else {
                eprintln!("export failed: {}", r.error);
                ExitCode::FAILURE
            }
        }
        "--selftest" => {
            // Exercise the playback engine headlessly: load → play ~3 s →
            // sample position/frames/audio → pause → seek → preview decode.
            if args.len() < 2 {
                eprintln!("--selftest needs a clip");
                return ExitCode::FAILURE;
            }
            use pengyos_vidclip::player::Player;
            let info = probe::probe(&args[1]);
            if !info.valid {
                eprintln!("probe failed: {}", info.error);
                return ExitCode::FAILURE;
            }
            println!("probe: {}", probe::format_info(&info));
            let mut player = Player::new();
            player.load(info);
            player.play();
            let mut ok = false;
            for t in 1..=3 {
                std::thread::sleep(std::time::Duration::from_secs(1));
                let st = player.state();
                println!(
                    "t={t}s pos_ms={} playing={} frame_seq={} audio_ok={} status={:?}",
                    st.position_ms, st.playing, st.frame_seq, st.audio_ok, st.status
                );
                if st.frame_seq > 0 {
                    ok = true;
                }
            }
            let pos = player.position();
            player.pause();
            player.seek(1000);
            match player.scrub_preview(1500) {
                Ok(f) => println!(
                    "preview frame: {}x{} pts_ms={} bytes={}",
                    f.width, f.height, f.pts_ms, f.rgba.len()
                ),
                Err(e) => {
                    eprintln!("preview decode failed: {e}");
                    return ExitCode::FAILURE;
                }
            }
            if !ok || pos <= 0 {
                eprintln!("SELFTEST FAILED: no frames or no position advance");
                return ExitCode::FAILURE;
            }
            println!("SELFTEST OK");
            ExitCode::SUCCESS
        }
        other => {
            eprintln!("unknown mode: {other}");
            ExitCode::FAILURE
        }
    }
}