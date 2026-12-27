//! `pengyos-mail` — Mail CLI & libcosmic GUI.

use std::io::Read;
use std::process::ExitCode;

use pengyos_mail::net::{send_message, sync_account};
use pengyos_mail::store::{
    default_config_path, default_db_path, load_accounts, save_accounts, slug, Account, MailDb,
    Message,
};

const USAGE: &str = "\
pengyos-mail — Desktop IMAP/SMTP email client and agent CLI

  pengyos-mail                                  open the Mail window (COSMIC)
  pengyos-mail sync [--notify]                  sync all configured IMAP accounts
  pengyos-mail list [--folder INBOX] [--unread] [--limit 25] [--json]
  pengyos-mail search <QUERY> [--json]          search cached messages
  pengyos-mail read <ID> [--json]               read full message body
  pengyos-mail send --to ADDR --subject SUBJ [--body TEXT | --stdin] [--account ID]
  pengyos-mail mark-read <ID> | mark-unread <ID> | delete <ID>
  pengyos-mail accounts [--json]                list configured accounts
  pengyos-mail account add --name NAME --email ADDR --imap HOST [--imap-port 993]
                           --smtp HOST [--smtp-port 587] --user USER --secret KEY
  pengyos-mail account remove <ID>
";

fn print_messages(msgs: &[Message], json: bool) {
    if json {
        println!("{}", serde_json::to_string_pretty(msgs).unwrap_or_else(|_| "[]".into()));
    } else if msgs.is_empty() {
        println!("No messages.");
    } else {
        for m in msgs {
            let dot = if m.unread { "●" } else { " " };
            println!(
                "{dot} #{:<5} [{:<6}] {:<28} {}",
                m.id,
                m.folder,
                m.from_addr.chars().take(28).collect::<String>(),
                m.subject
            );
        }
    }
}

fn cmd_account_add(args: &[String]) -> ExitCode {
    let mut name = String::new();
    let mut email = String::new();
    let mut imap_host = String::new();
    let mut imap_port: u16 = 993;
    let mut smtp_host = String::new();
    let mut smtp_port: u16 = 587;
    let mut user = String::new();
    let mut secret = String::new();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--name" if i + 1 < args.len() => {
                name = args[i + 1].clone();
                i += 2;
            }
            "--email" if i + 1 < args.len() => {
                email = args[i + 1].clone();
                i += 2;
            }
            "--imap" if i + 1 < args.len() => {
                imap_host = args[i + 1].clone();
                i += 2;
            }
            "--imap-port" if i + 1 < args.len() => {
                imap_port = args[i + 1].parse().unwrap_or(993);
                i += 2;
            }
            "--smtp" if i + 1 < args.len() => {
                smtp_host = args[i + 1].clone();
                i += 2;
            }
            "--smtp-port" if i + 1 < args.len() => {
                smtp_port = args[i + 1].parse().unwrap_or(587);
                i += 2;
            }
            "--user" if i + 1 < args.len() => {
                user = args[i + 1].clone();
                i += 2;
            }
            "--secret" if i + 1 < args.len() => {
                secret = args[i + 1].clone();
                i += 2;
            }
            other => {
                eprintln!("pengyos-mail: unknown option {other}");
                return ExitCode::from(2);
            }
        }
    }
    if email.is_empty() || imap_host.is_empty() || smtp_host.is_empty() || secret.is_empty() {
        eprintln!("usage: pengyos-mail account add --email ADDR --imap HOST --smtp HOST --secret KEY [--name NAME] [--user USER]");
        return ExitCode::from(2);
    }
    let display = if name.is_empty() { email.clone() } else { name };
    let username = if user.is_empty() { email.clone() } else { user };
    let id = slug(&display);
    let cfg_path = default_config_path();
    let mut list = load_accounts(&cfg_path).unwrap_or_default();
    list.retain(|a| a.id != id);
    list.push(Account {
        id: id.clone(),
        name: display,
        email,
        imap_host,
        imap_port,
        smtp_host,
        smtp_port,
        username,
        secret_key: secret,
    });
    if let Err(e) = save_accounts(&cfg_path, &list) {
        eprintln!("pengyos-mail: {e}");
        return ExitCode::FAILURE;
    }
    println!("Saved account {id}");
    ExitCode::SUCCESS
}

fn cmd_send(args: &[String]) -> ExitCode {
    let mut to = String::new();
    let mut subject = String::new();
    let mut body = String::new();
    let mut read_stdin = false;
    let mut account_id: Option<String> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--to" if i + 1 < args.len() => {
                to = args[i + 1].clone();
                i += 2;
            }
            "--subject" if i + 1 < args.len() => {
                subject = args[i + 1].clone();
                i += 2;
            }
            "--body" if i + 1 < args.len() => {
                body = args[i + 1].clone();
                i += 2;
            }
            "--stdin" => {
                read_stdin = true;
                i += 1;
            }
            "--account" if i + 1 < args.len() => {
                account_id = Some(args[i + 1].clone());
                i += 2;
            }
            other => {
                eprintln!("pengyos-mail: unknown option {other}");
                return ExitCode::from(2);
            }
        }
    }
    if read_stdin {
        let _ = std::io::stdin().read_to_string(&mut body);
    }
    if to.is_empty() || subject.is_empty() {
        eprintln!("usage: pengyos-mail send --to ADDR --subject SUBJ [--body TEXT | --stdin]");
        return ExitCode::from(2);
    }
    let accounts = load_accounts(&default_config_path()).unwrap_or_default();
    let acc = match account_id {
        Some(ref id) => accounts.iter().find(|a| &a.id == id || a.email == *id),
        None => accounts.first(),
    };
    let Some(acc) = acc else {
        eprintln!("pengyos-mail: no account configured (`pengyos-mail account add ...`)");
        return ExitCode::FAILURE;
    };
    let db = match MailDb::open(&default_db_path()) {
        Ok(d) => d,
        Err(e) => {
            eprintln!("pengyos-mail: {e}");
            return ExitCode::FAILURE;
        }
    };
    match send_message(&db, acc, &to, &subject, &body) {
        Ok(()) => {
            println!("Sent to {to}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-mail: {e}");
            ExitCode::FAILURE
        }
    }
}

fn launch_gui() -> ExitCode {
    #[cfg(feature = "cosmic")]
    {
        let settings = cosmic::app::Settings::default().size(cosmic::iced::Size::new(1080.0, 720.0));
        match cosmic::app::run::<pengyos_mail::app::App>(settings, ()) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("pengyos-mail: {e}");
                ExitCode::FAILURE
            }
        }
    }
    #[cfg(not(feature = "cosmic"))]
    {
        let db = match MailDb::open(&default_db_path()) {
            Ok(d) => d,
            Err(e) => {
                eprintln!("pengyos-mail: {e}");
                return ExitCode::FAILURE;
            }
        };
        print_messages(&db.list(Some("INBOX"), false, 25).unwrap_or_default(), false);
        ExitCode::SUCCESS
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let json = args.iter().any(|a| a == "--json");
    match args.first().map(String::as_str) {
        None => launch_gui(),
        Some("-h" | "--help") => {
            print!("{USAGE}");
            ExitCode::SUCCESS
        }
        Some("sync") => {
            let notify = args.iter().any(|a| a == "--notify");
            let db = match MailDb::open(&default_db_path()) {
                Ok(d) => d,
                Err(e) => {
                    eprintln!("pengyos-mail: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let accounts = load_accounts(&default_config_path()).unwrap_or_default();
            for acc in &accounts {
                match sync_account(&db, acc, notify) {
                    Ok((f, n)) => println!("Synced {}: {f} fetched ({n} new unread)", acc.email),
                    Err(e) => eprintln!("pengyos-mail: {e}"),
                }
            }
            ExitCode::SUCCESS
        }
        Some("list") => {
            let folder = args
                .iter()
                .position(|a| a == "--folder")
                .and_then(|i| args.get(i + 1))
                .map(String::as_str);
            let unread = args.iter().any(|a| a == "--unread");
            let limit = args
                .iter()
                .position(|a| a == "--limit")
                .and_then(|i| args.get(i + 1))
                .and_then(|s| s.parse::<usize>().ok())
                .unwrap_or(25);
            let db = match MailDb::open(&default_db_path()) {
                Ok(d) => d,
                Err(e) => {
                    eprintln!("pengyos-mail: {e}");
                    return ExitCode::FAILURE;
                }
            };
            print_messages(&db.list(folder, unread, limit).unwrap_or_default(), json);
            ExitCode::SUCCESS
        }
        Some("search") => match args.get(1) {
            Some(q) => {
                let db = match MailDb::open(&default_db_path()) {
                    Ok(d) => d,
                    Err(e) => {
                        eprintln!("pengyos-mail: {e}");
                        return ExitCode::FAILURE;
                    }
                };
                print_messages(&db.search(q, 50).unwrap_or_default(), json);
                ExitCode::SUCCESS
            }
            None => {
                eprintln!("usage: pengyos-mail search <QUERY>");
                ExitCode::from(2)
            }
        },
        Some("read") => match args.get(1).and_then(|s| s.parse::<i64>().ok()) {
            Some(id) => {
                let db = match MailDb::open(&default_db_path()) {
                    Ok(d) => d,
                    Err(e) => {
                        eprintln!("pengyos-mail: {e}");
                        return ExitCode::FAILURE;
                    }
                };
                match db.get(id) {
                    Ok(Some(m)) => {
                        if json {
                            println!("{}", serde_json::to_string_pretty(&m).unwrap_or_default());
                        } else {
                            println!("From:    {}", m.from_addr);
                            println!("To:      {}", m.to_addr);
                            println!("Date:    {}", m.date_str);
                            println!("Subject: {}", m.subject);
                            println!("\n{}", m.display_body());
                        }
                        ExitCode::SUCCESS
                    }
                    Ok(None) => {
                        eprintln!("pengyos-mail: message #{id} not found");
                        ExitCode::FAILURE
                    }
                    Err(e) => {
                        eprintln!("pengyos-mail: {e}");
                        ExitCode::FAILURE
                    }
                }
            }
            None => {
                eprintln!("usage: pengyos-mail read <ID>");
                ExitCode::from(2)
            }
        },
        Some("send") => cmd_send(&args[1..]),
        Some("mark-read") => match args.get(1).and_then(|s| s.parse::<i64>().ok()) {
            Some(id) => match MailDb::open(&default_db_path()).and_then(|d| d.set_unread(id, false)) {
                Ok(()) => ExitCode::SUCCESS,
                Err(e) => {
                    eprintln!("pengyos-mail: {e}");
                    ExitCode::FAILURE
                }
            },
            None => ExitCode::from(2),
        },
        Some("mark-unread") => match args.get(1).and_then(|s| s.parse::<i64>().ok()) {
            Some(id) => match MailDb::open(&default_db_path()).and_then(|d| d.set_unread(id, true)) {
                Ok(()) => ExitCode::SUCCESS,
                Err(e) => {
                    eprintln!("pengyos-mail: {e}");
                    ExitCode::FAILURE
                }
            },
            None => ExitCode::from(2),
        },
        Some("delete" | "rm") => match args.get(1).and_then(|s| s.parse::<i64>().ok()) {
            Some(id) => match MailDb::open(&default_db_path()).and_then(|d| d.delete(id)) {
                Ok(_) => ExitCode::SUCCESS,
                Err(e) => {
                    eprintln!("pengyos-mail: {e}");
                    ExitCode::FAILURE
                }
            },
            None => ExitCode::from(2),
        },
        Some("accounts") => match load_accounts(&default_config_path()) {
            Ok(list) => {
                if json {
                    println!("{}", serde_json::to_string_pretty(&list).unwrap_or_default());
                } else if list.is_empty() {
                    println!("No accounts configured.");
                } else {
                    for a in &list {
                        println!("{:<16} {:<28} {}:{}", a.id, a.email, a.imap_host, a.imap_port);
                    }
                }
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-mail: {e}");
                ExitCode::FAILURE
            }
        },
        Some("account") if args.get(1).map(String::as_str) == Some("add") => cmd_account_add(&args[2..]),
        Some("account") if args.get(1).map(String::as_str) == Some("remove") => {
            if let Some(id) = args.get(2) {
                let cfg = default_config_path();
                let mut list = load_accounts(&cfg).unwrap_or_default();
                list.retain(|a| &a.id != id && a.email != *id);
                let _ = save_accounts(&cfg, &list);
                println!("Removed account {id}");
                ExitCode::SUCCESS
            } else {
                ExitCode::from(2)
            }
        }
        Some(other) => {
            eprintln!("pengyos-mail: unknown command {other}");
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
    }
}
