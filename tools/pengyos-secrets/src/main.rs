//! Pengy Secrets CLI, daemon, native-messaging host, COSMIC window, and panel applet.

use std::path::PathBuf;

use anyhow::{Result, bail};
use clap::{Parser, Subcommand};
use pengyos_secrets::{config, daemon, import, passgen, vault};

#[derive(Parser)]
#[command(name = "pengyos-secrets", version, about = "PengyOS-native KDBX4 password manager")]
struct Cli {
    /// Override the .kdbx vault path (otherwise read from config or default).
    #[arg(long, global = true)]
    vault: Option<PathBuf>,

    /// Run as the COSMIC panel applet (lock icon + quick popup).
    #[arg(long)]
    applet: bool,

    #[command(subcommand)]
    cmd: Option<Cmd>,
}

#[derive(Subcommand)]
enum Cmd {
    /// Create a new KDBX4 vault.
    Init,
    /// List entries (uses unlocked daemon if available, else prompts).
    List,
    /// Print an entry's password by title or id.
    Get { query: String },
    /// Print the current 6-digit TOTP code for an entry.
    Totp { query: String },
    /// Look up entries matching a strict browser origin (https://example.com).
    Lookup { origin: String },
    /// Generate a random password.
    Gen {
        #[arg(default_value_t = 24)]
        length: usize,
        #[arg(long)]
        no_symbols: bool,
    },
    /// Import passwords from a CSV export (LastPass, Bitwarden, Chrome, Firefox, 1Password, Apple, KeePassXC).
    Import {
        /// Path to the CSV file exported from a browser or password manager.
        file: PathBuf,
        /// Parse and report what would be imported without modifying the vault.
        #[arg(long)]
        dry_run: bool,
    },
    /// Run the background unlock daemon + browser bridge.
    Daemon,
    /// Lock the running daemon.
    Lock,
    /// Run as a WebExtensions Native Messaging host over stdin/stdout.
    NativeHost,
}

fn load_entries_or_prompt(vault_override: Option<&std::path::Path>) -> Result<Vec<vault::Entry>> {
    if let Ok((_, entries)) = daemon::client_list() {
        return Ok(entries);
    }
    let path = config::resolved_vault_path(vault_override);
    let pw = rpassword::prompt_password(format!("Master password ({}): ", path.display()))?;
    vault::load(&path, &pw)
}

fn main() -> Result<()> {
    let cli = Cli::parse();

    if cli.applet {
        #[cfg(feature = "cosmic")]
        return pengyos_secrets::applet::run().map_err(|e| anyhow::anyhow!("{e}"));
        #[cfg(not(feature = "cosmic"))]
        bail!("built without the `cosmic` feature");
    }

    match cli.cmd {
        None => {
            let vp = config::resolved_vault_path(cli.vault.as_deref());
            #[cfg(feature = "cosmic")]
            return pengyos_secrets::app::run(vp).map_err(|e| anyhow::anyhow!("{e}"));
            #[cfg(not(feature = "cosmic"))]
            {
                let _ = vp;
                bail!("GUI requires the `cosmic` feature; pass a subcommand (e.g. `list`, `gen`, `daemon`)");
            }
        }
        Some(Cmd::Init) => {
            let path = config::resolved_vault_path(cli.vault.as_deref());
            let pw1 = rpassword::prompt_password("New master password: ")?;
            let pw2 = rpassword::prompt_password("Confirm master password: ")?;
            if pw1 != pw2 {
                bail!("passwords do not match");
            }
            vault::create(&path, &pw1)?;
            let mut cfg = config::load();
            cfg.vault_path = Some(path.display().to_string());
            config::save(&cfg)?;
            println!("Created KDBX4 vault at {}", path.display());
            Ok(())
        }
        Some(Cmd::List) => {
            for e in load_entries_or_prompt(cli.vault.as_deref())? {
                println!("{}\t{}\t{}", e.title, e.username, e.url);
            }
            Ok(())
        }
        Some(Cmd::Get { query }) => {
            let q = query.to_ascii_lowercase();
            let entries = load_entries_or_prompt(cli.vault.as_deref())?;
            let hit = entries
                .into_iter()
                .find(|e| e.title.to_ascii_lowercase().contains(&q) || e.id == query)
                .ok_or_else(|| anyhow::anyhow!("no entry matching {query:?}"))?;
            println!("{}", hit.password);
            Ok(())
        }
        Some(Cmd::Totp { query }) => {
            let q = query.to_ascii_lowercase();
            let entries = load_entries_or_prompt(cli.vault.as_deref())?;
            let hit = entries
                .into_iter()
                .find(|e| e.title.to_ascii_lowercase().contains(&q) || e.id == query)
                .ok_or_else(|| anyhow::anyhow!("no entry matching {query:?}"))?;
            let totp = vault::current_totp(&hit.totp)
                .ok_or_else(|| anyhow::anyhow!("entry {} has no valid TOTP", hit.title))?;
            println!("{} ({}s left)", totp.code, totp.remaining_secs);
            Ok(())
        }
        Some(Cmd::Lookup { origin }) => {
            let ans = daemon::client_lookup(&origin)?;
            println!("{}", serde_json::to_string_pretty(&ans)?);
            Ok(())
        }
        Some(Cmd::Gen { length, no_symbols }) => {
            println!("{}", passgen::generate(length, !no_symbols));
            Ok(())
        }
        Some(Cmd::Import { file, dry_run }) => {
            let parsed = import::parse_csv_file(&file)?;
            println!(
                "Detected format: {} ({} parsed, {} empty rows skipped)",
                parsed.format.display_name(),
                parsed.entries.len(),
                parsed.skipped_empty
            );
            if dry_run {
                if let Ok((_, existing)) = daemon::client_list() {
                    let (new_entries, dupes) = import::dedupe_against(parsed.entries, &existing);
                    println!(
                        "Dry run: would import {} new entries ({} duplicates skipped).",
                        new_entries.len(),
                        dupes
                    );
                } else {
                    let (unique, dupes) = import::dedupe_against(parsed.entries, &[]);
                    println!(
                        "Dry run: {} unique entries ready ({} intra-file duplicates; vault locked so existing entries not checked).",
                        unique.len(),
                        dupes
                    );
                }
                return Ok(());
            }

            let summary = if let Ok((_, imported, duplicates)) =
                daemon::client_import_entries(&parsed.entries)
            {
                import::ImportSummary {
                    imported,
                    duplicates,
                }
            } else {
                let path = config::resolved_vault_path(cli.vault.as_deref());
                let pw =
                    rpassword::prompt_password(format!("Master password ({}): ", path.display()))?;
                let (_, summary) = vault::import_entries(&path, &pw, parsed.entries)?;
                summary
            };
            println!(
                "Imported {} new entries ({} duplicates skipped).",
                summary.imported, summary.duplicates
            );
            println!(
                "Reminder: delete {} once you have verified the import.",
                file.display()
            );
            Ok(())
        }
        Some(Cmd::Daemon) => daemon::run_daemon(cli.vault),
        Some(Cmd::Lock) => {
            daemon::client_lock();
            println!("Locked.");
            Ok(())
        }
        Some(Cmd::NativeHost) => daemon::run_native_host(),
    }
}
