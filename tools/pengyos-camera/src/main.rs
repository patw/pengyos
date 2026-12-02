//! `pengyos-camera` — the "Camera" window, and its headless face.
//!
//! ```text
//! pengyos-camera                 the window
//! pengyos-camera --list          cameras, hardware switch & mic level (works over ssh)
//! pengyos-camera --json          the same as JSON
//! pengyos-camera --selftest      the window driven by a synthetic test card & meter
//! ```

use std::process::ExitCode;

use pengyos_camera::{
    detect_hardware_switch, discover_cameras, format_status, to_json, MicVolume, SystemStatus,
};

fn read_mic_volume() -> Option<MicVolume> {
    let out = std::process::Command::new("wpctl")
        .args(["get-volume", "@DEFAULT_AUDIO_SOURCE@"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    pengyos_camera::parse_wpctl_volume(&String::from_utf8_lossy(&out.stdout))
}

fn headless(json: bool) -> ExitCode {
    let status = SystemStatus {
        cameras: discover_cameras(),
        hardware_switch: detect_hardware_switch(),
        mic: read_mic_volume(),
    };
    if json {
        print!("{}", to_json(&status));
    } else {
        print!("{}", format_status(&status));
    }
    ExitCode::SUCCESS
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();

    if args.iter().any(|a| a == "--json") {
        return headless(true);
    }
    if args.iter().any(|a| a == "--list") {
        return headless(false);
    }

    #[cfg(feature = "cosmic")]
    {
        let selftest = args.iter().any(|a| a == "--selftest");
        let flags = pengyos_camera::app::Flags { selftest };
        // 760x660 hid the mic controls: they need ~350 px under the preview.
        // The preview fills whatever is left, so the minimum still shows them.
        let settings = cosmic::app::Settings::default()
            .size(cosmic::iced::Size::new(880.0, 800.0))
            .size_limits(cosmic::iced::Limits::NONE.min_width(600.0).min_height(560.0));
        match cosmic::app::run::<pengyos_camera::app::App>(settings, flags) {
            Ok(()) => ExitCode::SUCCESS,
            Err(err) => {
                eprintln!("pengyos-camera: {err}");
                ExitCode::from(1)
            }
        }
    }

    #[cfg(not(feature = "cosmic"))]
    {
        let _ = args;
        eprintln!("pengyos-camera: built without the window (--features cosmic); use --list or --json");
        ExitCode::from(2)
    }
}
