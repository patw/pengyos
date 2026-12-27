//! `pengyos-proton` — GE-Proton / `umu-launcher` / Steam / Prefix CLI & GUI.

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::process::ExitCode;

use pengyos_proton::prefixes::{
    build_launch_command, delete_prefix, export_desktop_shortcut, find_prefix, list_prefixes,
    save_prefix, slug, Prefix,
};
use pengyos_proton::runners::{
    default_data_dir, default_home, ensure_umu_run, fetch_available_ge_proton, install_runner,
    install_runner_to_steam, installed_runners, remove_runner, remove_runner_from_steam,
    steam_targets,
};

const USAGE: &str = "\
pengyos-proton — Manage GE-Proton runners, Steam compatibility tools, and Windows prefixes (umu-launcher)

  pengyos-proton                                open the Proton / Windows Apps window (COSMIC)
  pengyos-proton <FILE.exe|FILE.msi>            open the window to run an installer in a prefix
  pengyos-proton runners [--available] [--json] list installed (or available GitHub) GE-Proton runners
  pengyos-proton runner install <TAG|latest> [--steam]
                                                download & SHA-512 verify GE-Proton (and optionally add to Steam)
  pengyos-proton runner remove <TAG>            remove an installed runner
  pengyos-proton steam list [--json]            list Steam installations & their GE-Proton tools
  pengyos-proton steam install <TAG>            install an already-downloaded runner into Steam
  pengyos-proton steam remove <TAG>             remove a runner from Steam
  pengyos-proton prefixes [--json]              list isolated Windows prefixes
  pengyos-proton prefix create <NAME> [--runner TAG] [--game-id ID] [--dgpu] [--gamemode]
  pengyos-proton prefix delete <NAME|ID>
  pengyos-proton run <PREFIX> <EXE> [-- ARGS...]
                                                run a Windows executable inside a prefix via umu-run
  pengyos-proton tool <PREFIX> winecfg|regedit|cmd|explorer|winetricks [ARGS...]
  pengyos-proton shortcut <PREFIX> --name LABEL --exe PATH
                                                export a COSMIC Applications grid launcher
";

fn cmd_runners(available: bool, json: bool) -> ExitCode {
    let data = default_data_dir();
    if available {
        match fetch_available_ge_proton() {
            Ok(rels) => {
                if json {
                    println!("{}", serde_json::to_string_pretty(&rels).unwrap_or_default());
                } else {
                    for r in &rels {
                        println!("{:<22} {:>5} MB", r.tag, r.size_bytes / 1_000_000);
                    }
                }
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-proton: {e}");
                ExitCode::FAILURE
            }
        }
    } else {
        let list = installed_runners(&data);
        if json {
            println!("{}", serde_json::to_string_pretty(&list).unwrap_or_default());
        } else if list.is_empty() {
            println!("No runners installed. Run `pengyos-proton runner install latest`.");
        } else {
            for r in &list {
                println!("{:<24} {}", r.name, r.path.display());
            }
        }
        ExitCode::SUCCESS
    }
}

fn cmd_runner_install(tag: &str, also_steam: bool) -> ExitCode {
    let data = default_data_dir();
    let rels = match fetch_available_ge_proton() {
        Ok(r) => r,
        Err(e) => {
            eprintln!("pengyos-proton: {e}");
            return ExitCode::FAILURE;
        }
    };
    let rel = if tag.eq_ignore_ascii_case("latest") {
        rels.first()
    } else {
        rels.iter().find(|r| r.tag.eq_ignore_ascii_case(tag))
    };
    let Some(rel) = rel else {
        eprintln!("pengyos-proton: no GE-Proton release matching {tag:?}");
        return ExitCode::FAILURE;
    };
    println!("Downloading & verifying {}…", rel.tag);
    let installed = match install_runner(&data, rel) {
        Ok(r) => r,
        Err(e) => {
            eprintln!("pengyos-proton: {e}");
            return ExitCode::FAILURE;
        }
    };
    println!("Installed {} -> {}", installed.name, installed.path.display());
    if also_steam {
        for t in steam_targets(&default_home()) {
            match install_runner_to_steam(&installed, &t) {
                Ok(()) => println!("Added {} to {}", installed.name, t.label),
                Err(e) => eprintln!("pengyos-proton: {}: {e}", t.label),
            }
        }
    }
    ExitCode::SUCCESS
}

fn cmd_prefix_create(args: &[String]) -> ExitCode {
    let Some(name) = args.first() else {
        eprintln!("usage: pengyos-proton prefix create <NAME> [--runner TAG] [--game-id ID] [--dgpu] [--gamemode]");
        return ExitCode::from(2);
    };
    let data = default_data_dir();
    let mut runner = installed_runners(&data)
        .first()
        .map(|r| r.name.clone())
        .unwrap_or_default();
    let mut game_id = "umu-0".to_string();
    let mut use_dgpu = false;
    let mut use_gamemode = false;

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--runner" if i + 1 < args.len() => {
                runner = args[i + 1].clone();
                i += 2;
            }
            "--game-id" if i + 1 < args.len() => {
                game_id = args[i + 1].clone();
                i += 2;
            }
            "--dgpu" => {
                use_dgpu = true;
                i += 1;
            }
            "--gamemode" => {
                use_gamemode = true;
                i += 1;
            }
            other => {
                eprintln!("pengyos-proton: unknown option {other}");
                return ExitCode::from(2);
            }
        }
    }
    let id = slug(name);
    let p = Prefix {
        id: id.clone(),
        name: name.clone(),
        runner,
        game_id,
        use_dgpu,
        use_gamemode,
        env: BTreeMap::new(),
        programs: Vec::new(),
    };
    match save_prefix(&data, &p) {
        Ok(()) => {
            println!("Created prefix {id} ({})", p.name);
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-proton: {e}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_run(prefix_q: &str, exe: &str, extra_args: &[String]) -> ExitCode {
    let data = default_data_dir();
    let Some(prefix) = find_prefix(&data, prefix_q) else {
        eprintln!("pengyos-proton: no prefix matching {prefix_q:?}");
        return ExitCode::FAILURE;
    };
    let umu = match ensure_umu_run(&data) {
        Ok(u) => u,
        Err(e) => {
            eprintln!("pengyos-proton: {e}");
            return ExitCode::FAILURE;
        }
    };
    let mut cmd = match build_launch_command(&data, &umu, &prefix, exe, extra_args) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("pengyos-proton: {e}");
            return ExitCode::FAILURE;
        }
    };
    match cmd.status() {
        Ok(s) if s.success() => ExitCode::SUCCESS,
        Ok(s) => ExitCode::from(s.code().unwrap_or(1) as u8),
        Err(e) => {
            eprintln!("pengyos-proton: launch failed: {e}");
            ExitCode::FAILURE
        }
    }
}

fn launch_gui(pending_exe: Option<PathBuf>) -> ExitCode {
    #[cfg(feature = "cosmic")]
    {
        let settings = cosmic::app::Settings::default().size(cosmic::iced::Size::new(960.0, 680.0));
        match cosmic::app::run::<pengyos_proton::app::App>(
            settings,
            pengyos_proton::app::Flags { pending_exe },
        ) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("pengyos-proton: {e}");
                ExitCode::FAILURE
            }
        }
    }
    #[cfg(not(feature = "cosmic"))]
    {
        let _ = pending_exe;
        cmd_runners(false, false)
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let json = args.iter().any(|a| a == "--json");
    match args.first().map(String::as_str) {
        None => launch_gui(None),
        Some("-h" | "--help") => {
            print!("{USAGE}");
            ExitCode::SUCCESS
        }
        Some(p)
            if (p.to_ascii_lowercase().ends_with(".exe")
                || p.to_ascii_lowercase().ends_with(".msi"))
                && std::path::Path::new(p).is_file() =>
        {
            launch_gui(Some(PathBuf::from(p)))
        }
        Some("runners") => cmd_runners(args.iter().any(|a| a == "--available"), json),
        Some("runner") => match args.get(1).map(String::as_str) {
            Some("install") => match args.get(2) {
                Some(tag) => cmd_runner_install(tag, args.iter().any(|a| a == "--steam")),
                None => {
                    eprintln!("usage: pengyos-proton runner install <TAG|latest> [--steam]");
                    ExitCode::from(2)
                }
            },
            Some("remove" | "rm") => match args.get(2) {
                Some(tag) => match remove_runner(&default_data_dir(), tag) {
                    Ok(()) => {
                        println!("Removed {tag}");
                        ExitCode::SUCCESS
                    }
                    Err(e) => {
                        eprintln!("pengyos-proton: {e}");
                        ExitCode::FAILURE
                    }
                },
                None => ExitCode::from(2),
            },
            _ => {
                eprintln!("usage: pengyos-proton runner install|remove <TAG>");
                ExitCode::from(2)
            }
        },
        Some("steam") => {
            let targets = steam_targets(&default_home());
            match args.get(1).map(String::as_str) {
                Some("list") | None => {
                    if json {
                        println!("{}", serde_json::to_string_pretty(&targets).unwrap_or_default());
                    } else if targets.is_empty() {
                        println!("No Steam installation found.");
                    } else {
                        for t in &targets {
                            println!("{} ({}): {}", t.label, t.compat_dir.display(), t.installed.join(", "));
                        }
                    }
                    ExitCode::SUCCESS
                }
                Some("install") => match args.get(2) {
                    Some(tag) => {
                        let runners = installed_runners(&default_data_dir());
                        let Some(r) = runners.iter().find(|x| x.name.eq_ignore_ascii_case(tag)) else {
                            eprintln!("pengyos-proton: runner {tag:?} is not installed yet");
                            return ExitCode::FAILURE;
                        };
                        for t in &targets {
                            match install_runner_to_steam(r, t) {
                                Ok(()) => println!("Added {} to {}", r.name, t.label),
                                Err(e) => eprintln!("pengyos-proton: {}: {e}", t.label),
                            }
                        }
                        ExitCode::SUCCESS
                    }
                    None => ExitCode::from(2),
                },
                Some("remove" | "rm") => match args.get(2) {
                    Some(tag) => {
                        for t in &targets {
                            let _ = remove_runner_from_steam(tag, t);
                        }
                        println!("Removed {tag} from Steam");
                        ExitCode::SUCCESS
                    }
                    None => ExitCode::from(2),
                },
                _ => ExitCode::from(2),
            }
        }
        Some("prefixes") => {
            let list = list_prefixes(&default_data_dir());
            if json {
                println!("{}", serde_json::to_string_pretty(&list).unwrap_or_default());
            } else if list.is_empty() {
                println!("No prefixes yet. Run `pengyos-proton prefix create <NAME>`.");
            } else {
                for p in &list {
                    println!("{:<18} {:<20} runner={} game_id={}", p.id, p.name, p.runner, p.game_id);
                }
            }
            ExitCode::SUCCESS
        }
        Some("prefix") => match args.get(1).map(String::as_str) {
            Some("create") => cmd_prefix_create(&args[2..]),
            Some("delete" | "rm") => match args.get(2) {
                Some(q) => {
                    let data = default_data_dir();
                    let id = find_prefix(&data, q).map(|p| p.id).unwrap_or_else(|| q.clone());
                    match delete_prefix(&data, &id) {
                        Ok(()) => {
                            println!("Deleted prefix {id}");
                            ExitCode::SUCCESS
                        }
                        Err(e) => {
                            eprintln!("pengyos-proton: {e}");
                            ExitCode::FAILURE
                        }
                    }
                }
                None => ExitCode::from(2),
            },
            _ => ExitCode::from(2),
        },
        Some("run") => {
            if args.len() < 3 {
                eprintln!("usage: pengyos-proton run <PREFIX> <EXE> [-- ARGS...]");
                return ExitCode::from(2);
            }
            let extra: Vec<String> = args[3..]
                .iter()
                .skip_while(|a| a.as_str() == "--")
                .cloned()
                .collect();
            cmd_run(&args[1], &args[2], &extra)
        }
        Some("tool") => {
            if args.len() < 3 {
                eprintln!("usage: pengyos-proton tool <PREFIX> winecfg|regedit|cmd|explorer|winetricks [ARGS...]");
                return ExitCode::from(2);
            }
            cmd_run(&args[1], &args[2], &args[3..])
        }
        Some("shortcut") => {
            let Some(pq) = args.get(1) else {
                eprintln!("usage: pengyos-proton shortcut <PREFIX> --name LABEL --exe PATH");
                return ExitCode::from(2);
            };
            let mut label = String::new();
            let mut exe = String::new();
            let mut i = 2;
            while i < args.len() {
                match args[i].as_str() {
                    "--name" if i + 1 < args.len() => {
                        label = args[i + 1].clone();
                        i += 2;
                    }
                    "--exe" if i + 1 < args.len() => {
                        exe = args[i + 1].clone();
                        i += 2;
                    }
                    _ => i += 1,
                }
            }
            if label.is_empty() || exe.is_empty() {
                eprintln!("usage: pengyos-proton shortcut <PREFIX> --name LABEL --exe PATH");
                return ExitCode::from(2);
            }
            let Some(prefix) = find_prefix(&default_data_dir(), pq) else {
                eprintln!("pengyos-proton: no prefix matching {pq:?}");
                return ExitCode::FAILURE;
            };
            match export_desktop_shortcut(&default_home(), &prefix, &label, &exe) {
                Ok(p) => {
                    println!("Created shortcut {}", p.display());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("pengyos-proton: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        Some(other) => {
            eprintln!("pengyos-proton: unknown command {other}");
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
    }
}
