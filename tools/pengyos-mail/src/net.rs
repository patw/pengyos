//! IMAP sync (via `imap` + `rustls-tls`), MIME parsing (`mailparse`), and SMTP
//! sending (`lettre` + `rustls-tls`).

use chrono::Utc;
use lettre::transport::smtp::authentication::Credentials;
use lettre::{Message as LettreMessage, SmtpTransport, Transport as _};
use mailparse::{dateparse, parse_mail, MailHeaderMap, ParsedMail};

use crate::store::{lookup_secret, notify_new_mail, Account, MailDb, Message};

/// Parse raw RFC822 message bytes into `(from, to, subject, date_str, date_ts, plain, html)`.
pub fn parse_rfc822(raw: &[u8]) -> (String, String, String, String, i64, String, String) {
    let Ok(parsed) = parse_mail(raw) else {
        return (
            String::new(),
            String::new(),
            "(Unparseable message)".into(),
            String::new(),
            0,
            String::from_utf8_lossy(raw).into_owned(),
            String::new(),
        );
    };
    let from = parsed.headers.get_first_value("From").unwrap_or_default();
    let to = parsed.headers.get_first_value("To").unwrap_or_default();
    let subject = parsed
        .headers
        .get_first_value("Subject")
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "(No subject)".into());
    let date_str = parsed.headers.get_first_value("Date").unwrap_or_default();
    let date_ts = dateparse(&date_str).unwrap_or_else(|_| Utc::now().timestamp());

    let mut plain = String::new();
    let mut html = String::new();
    collect_bodies(&parsed, &mut plain, &mut html);
    (from, to, subject, date_str, date_ts, plain, html)
}

fn collect_bodies(part: &ParsedMail<'_>, plain: &mut String, html: &mut String) {
    if part.subparts.is_empty() {
        let ct = part.ctype.mimetype.to_ascii_lowercase();
        if let Ok(body) = part.get_body() {
            if ct == "text/plain" && plain.is_empty() {
                *plain = body;
            } else if ct == "text/html" && html.is_empty() {
                *html = body;
            } else if plain.is_empty() && html.is_empty() && ct.starts_with("text/") {
                *plain = body;
            }
        }
    } else {
        for sub in &part.subparts {
            collect_bodies(sub, plain, html);
        }
    }
}

/// Sync the latest messages from an account's `INBOX` over IMAPS into `db`.
/// Returns `(fetched_count, new_unread_count)`.
pub fn sync_account(db: &MailDb, acc: &Account, notify: bool) -> Result<(usize, usize), String> {
    let password = lookup_secret(&acc.secret_key)?;
    let connector = rustls_connector::RustlsConnector::new_with_platform_verifier()
        .map_err(|e| format!("TLS init failed: {e}"))?;
    let tcp = std::net::TcpStream::connect((acc.imap_host.as_str(), acc.imap_port))
        .map_err(|e| format!("IMAP connect to {}:{} failed: {e}", acc.imap_host, acc.imap_port))?;
    let tls = connector
        .connect(&acc.imap_host, tcp)
        .map_err(|e| format!("IMAP TLS handshake with {}:{} failed: {e}", acc.imap_host, acc.imap_port))?;
    let mut client = imap::Client::new(tls);
    client
        .read_greeting()
        .map_err(|e| format!("IMAP greeting from {}:{} failed: {e}", acc.imap_host, acc.imap_port))?;
    let mut session = client
        .login(&acc.username, &password)
        .map_err(|(e, _)| format!("IMAP login failed for {}: {e}", acc.email))?;

    let mailbox = session
        .select("INBOX")
        .map_err(|e| format!("Could not select INBOX: {e}"))?;
    let exists = mailbox.exists;
    if exists == 0 {
        let _ = session.logout();
        return Ok((0, 0));
    }

    let start = exists.saturating_sub(74).max(1);
    let seq = format!("{start}:{exists}");
    let fetches = session
        .fetch(&seq, "(UID FLAGS RFC822)")
        .map_err(|e| format!("IMAP fetch failed: {e}"))?;

    let mut fetched = 0usize;
    let mut new_unread = 0usize;
    for f in fetches.iter() {
        let Some(uid) = f.uid else { continue };
        let Some(raw) = f.body() else { continue };
        let unread = !f.flags().iter().any(|fl| matches!(fl, imap::types::Flag::Seen));
        let (from_addr, to_addr, subject, date_str, date_ts, body_text, body_html) =
            parse_rfc822(raw);
        let msg = Message {
            id: 0,
            account_id: acc.id.clone(),
            folder: "INBOX".into(),
            uid,
            from_addr,
            to_addr,
            subject,
            date_str,
            date_ts,
            unread,
            body_text,
            body_html,
        };
        let is_new = db.upsert_message(&msg)?;
        fetched += 1;
        if is_new && unread {
            new_unread += 1;
            if notify && new_unread <= 3 {
                notify_new_mail(&msg);
            }
        }
    }
    let _ = session.logout();
    Ok((fetched, new_unread))
}

/// Send an email over SMTP (implicit TLS on port 465, STARTTLS on 587/other)
/// and record a copy in the local `Sent` folder.
pub fn send_message(
    db: &MailDb,
    acc: &Account,
    to: &str,
    subject: &str,
    body: &str,
) -> Result<(), String> {
    let password = lookup_secret(&acc.secret_key)?;
    let from_mb = acc
        .email
        .parse()
        .map_err(|e| format!("Invalid sender address {:?}: {e}", acc.email))?;
    let to_mb = to
        .trim()
        .parse()
        .map_err(|e| format!("Invalid recipient address {to:?}: {e}"))?;

    let email = LettreMessage::builder()
        .from(from_mb)
        .to(to_mb)
        .subject(subject)
        .body(body.to_string())
        .map_err(|e| format!("Could not build email: {e}"))?;

    let creds = Credentials::new(acc.username.clone(), password);
    let mailer = if acc.smtp_port == 465 {
        SmtpTransport::relay(&acc.smtp_host)
            .map_err(|e| format!("SMTP relay setup failed: {e}"))?
            .port(acc.smtp_port)
            .credentials(creds)
            .build()
    } else {
        SmtpTransport::starttls_relay(&acc.smtp_host)
            .map_err(|e| format!("SMTP STARTTLS setup failed: {e}"))?
            .port(acc.smtp_port)
            .credentials(creds)
            .build()
    };

    mailer
        .send(&email)
        .map_err(|e| format!("SMTP send failed: {e}"))?;

    let now = Utc::now();
    let uid = db.next_local_uid(&acc.id, "Sent");
    let _ = db.upsert_message(&Message {
        id: 0,
        account_id: acc.id.clone(),
        folder: "Sent".into(),
        uid,
        from_addr: acc.email.clone(),
        to_addr: to.trim().to_string(),
        subject: subject.to_string(),
        date_str: now.to_rfc2822(),
        date_ts: now.timestamp(),
        unread: false,
        body_text: body.to_string(),
        body_html: String::new(),
    });
    Ok(())
}
