//! `pengyos-recorder` — Screen Recorder window on COSMIC and headless probe CLI.
//!
//! ```text
//! pengyos-recorder              open Screen Recorder
//! pengyos-recorder --list       list available audio monitors, app streams & mics
//! pengyos-recorder --json       same as JSON
//! pengyos-recorder --selftest   open with synthetic screen preview & mic meter
//! ```

use std::process::{Command, ExitCode};

use pengyos_recorder::{parse_pactl_sources, parse_pw_dump_app_streams, AudioCaptureSource, MicDevice};

fn discover_headless() -> (Vec<AudioCaptureSource>, Vec<MicDevice>) {
    let mut sources = vec![AudioCaptureSource::DesktopDefault];
    let mut mics = vec![MicDevice::DefaultMic];

    if let Ok(out) = Command::new("pactl").args(["list", "sources"]).output() {
        if out.status.success() {
            let (mons, physical_mics) = parse_pactl_sources(&String::from_utf8_lossy(&out.stdout));
            sources.extend(mons);
            mics.extend(physical_mics);
        }
    }
    if let Ok(out) = Command::new("pw-dump").output() {
        if out.status.success() {
            sources.extend(parse_pw_dump_app_streams(&String::from_utf8_lossy(&out.stdout)));
        }
    }
    (sources, mics)
}

fn run_list(as_json: bool) -> ExitCode {
    let (sources, mics) = discover_headless();
    if as_json {
        let src_labels: Vec<String> = sources.iter().map(|s| s.display_label()).collect();
        let mic_labels: Vec<String> = mics.iter().map(|m| m.display_label()).collect();
        let payload = serde_json::json!({
            "audio_sources": src_labels,
            "microphones": mic_labels,
        });
        println!("{}", serde_json::to_string_pretty(&payload).unwrap_or_default());
    } else {
        println!("System / App Audio Sources:");
        for s in &sources {
            println!("  - {}", s.display_label());
        }
        println!("Microphones:");
        for m in &mics {
            println!("  - {}", m.display_label());
        }
    }
    ExitCode::SUCCESS
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();

    if args.iter().any(|a| a == "--json") {
        return run_list(true);
    }
    if args.iter().any(|a| a == "--list") {
        return run_list(false);
    }

    #[cfg(feature = "cosmic")]
    {
        let selftest = args.iter().any(|a| a == "--selftest");
        let flags = pengyos_recorder::app::Flags { selftest };
        let settings = cosmic::app::Settings::default()
            .size(cosmic::iced::Size::new(900.0, 740.0))
            .size_limits(cosmic::iced::Limits::NONE.min_width(680.0).min_height(560.0));
        match cosmic::app::run::<pengyos_recorder::app::App>(settings, flags) {
            Ok(()) => ExitCode::SUCCESS,
            Err(err) => {
                eprintln!("pengyos-recorder: {err}");
                ExitCode::from(1)
            }
        }
    }

    #[cfg(not(feature = "cosmic"))]
    {
        let _ = args;
        eprintln!("pengyos-recorder: built without the window (--features cosmic); use --list or --json");
        ExitCode::from(2)
    }
}
