//! `pengyos-lighting` — the "Lighting" app.
//!
//! * `pengyos-lighting` — the window (with the `cosmic` feature), or the text list
//!   below without it.
//! * `pengyos-lighting --list` — the built-in patterns.

use std::process::ExitCode;

const HELP: &str = "\
pengyos-lighting — the RGB lights of this computer

  pengyos-lighting          the Lighting window (COSMIC)
  pengyos-lighting --list   the built-in patterns

The same from a terminal, or for an agent: pengyos-rgb --help.
";

fn main() -> ExitCode {
    let first = std::env::args().nth(1).unwrap_or_default();
    match first.as_str() {
        "--help" | "-h" | "help" => {
            print!("{HELP}");
            return ExitCode::SUCCESS;
        }
        "--list" => return list(),
        _ => {}
    }

    #[cfg(feature = "cosmic")]
    {
        let settings = cosmic::app::Settings::default().size(cosmic::iced::Size::new(900.0, 760.0));
        match cosmic::app::run::<pengyos_lighting::app::App>(settings, ()) {
            Ok(()) => ExitCode::SUCCESS,
            Err(err) => {
                eprintln!("pengyos-lighting: {err}");
                ExitCode::from(1)
            }
        }
    }

    #[cfg(not(feature = "cosmic"))]
    list()
}

fn list() -> ExitCode {
    for p in pengyos_lighting::PRESETS {
        println!("{:12} {:14} {}", p.id, p.title, p.blurb);
    }
    println!("\nPlay one from a terminal: pengyos-rgb play ID");
    ExitCode::SUCCESS
}
