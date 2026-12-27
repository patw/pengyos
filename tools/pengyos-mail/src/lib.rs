//! `pengyos-mail` — Desktop IMAP/SMTP email client, local cache, and agent CLI.

#[cfg(feature = "cosmic")]
pub mod app;
pub mod net;
pub mod store;

pub const APP_ID: &str = "io.catbee.pengyos.Mail";

#[cfg(test)]
mod tests {
    use super::net::parse_rfc822;
    use super::store::{html_to_text, MailDb, Message};

    #[test]
    fn converts_html_email_to_readable_text() {
        let html = "<html><head><style>body{color:red}</style></head><body><h1>Hello!</h1><p>Line &amp; <b>bold</b></p><p>Second</p></body></html>";
        let txt = html_to_text(html);
        assert!(txt.contains("Hello!"));
        assert!(txt.contains("Line & bold"));
        assert!(!txt.contains("color:red"));
    }

    #[test]
    fn parses_rfc822_and_stores_in_sqlite() {
        let raw = b"From: Alice <alice@example.com>\r\nTo: Bob <bob@example.com>\r\nSubject: Test Hello\r\nDate: Sun, 27 Dec 2026 12:00:00 +0000\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nHi Bob, welcome to PengyOS Mail!";
        let (from, to, subj, date_str, date_ts, plain, html) = parse_rfc822(raw);
        assert!(from.contains("alice@example.com"));
        assert!(to.contains("bob@example.com"));
        assert_eq!(subj, "Test Hello");
        assert!(plain.contains("welcome to PengyOS Mail"));
        assert!(html.is_empty());

        let dir = std::env::temp_dir().join(format!("pengyos-mail-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let db = MailDb::open(&dir.join("mail.db")).unwrap();
        let inserted = db
            .upsert_message(&Message {
                id: 0,
                account_id: "acct1".into(),
                folder: "INBOX".into(),
                uid: 42,
                from_addr: from,
                to_addr: to,
                subject: subj,
                date_str,
                date_ts,
                unread: true,
                body_text: plain,
                body_html: html,
            })
            .unwrap();
        assert!(inserted);
        let list = db.list(Some("INBOX"), true, 10).unwrap();
        assert_eq!(list.len(), 1);
        assert_eq!(db.search("PengyOS", 10).unwrap().len(), 1);
        db.set_unread(list[0].id, false).unwrap();
        assert_eq!(db.list(Some("INBOX"), true, 10).unwrap().len(), 0);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
