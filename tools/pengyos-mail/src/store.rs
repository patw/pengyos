//! Account configuration (`pengyos-secrets` backed), local SQLite message cache,
//! HTML-to-readable-text rendering, and desktop notifications.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Account {
    pub id: String,
    pub name: String,
    pub email: String,
    pub imap_host: String,
    #[serde(default = "default_imap_port")]
    pub imap_port: u16,
    pub smtp_host: String,
    #[serde(default = "default_smtp_port")]
    pub smtp_port: u16,
    pub username: String,
    /// `pengyos-secrets` entry name holding the IMAP/SMTP password (never plaintext).
    pub secret_key: String,
}

fn default_imap_port() -> u16 {
    993
}

fn default_smtp_port() -> u16 {
    587
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Message {
    pub id: i64,
    pub account_id: String,
    pub folder: String,
    pub uid: u32,
    pub from_addr: String,
    pub to_addr: String,
    pub subject: String,
    pub date_str: String,
    pub date_ts: i64,
    pub unread: bool,
    pub body_text: String,
    pub body_html: String,
}

impl Message {
    pub fn display_body(&self) -> String {
        if !self.body_text.trim().is_empty() {
            self.body_text.clone()
        } else if !self.body_html.trim().is_empty() {
            html_to_text(&self.body_html)
        } else {
            "(No message body)".into()
        }
    }
}

pub fn default_config_path() -> PathBuf {
    let base = std::env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into())).join(".config")
        });
    base.join("pengyos-mail/accounts.json")
}

pub fn default_db_path() -> PathBuf {
    let base = std::env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into()))
                .join(".local/share")
        });
    base.join("pengyos-mail/mail.db")
}

pub fn load_accounts(path: &Path) -> Result<Vec<Account>, String> {
    if !path.exists() {
        return Ok(Vec::new());
    }
    let text = fs::read_to_string(path)
        .map_err(|e| format!("Could not read {}: {e}", path.display()))?;
    serde_json::from_str(&text).map_err(|e| format!("Could not parse {}: {e}", path.display()))
}

pub fn save_accounts(path: &Path, list: &[Account]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
    }
    let json = serde_json::to_string_pretty(list).map_err(|e| e.to_string())?;
    let tmp = path.with_extension(format!("json.tmp-{}", std::process::id()));
    fs::write(&tmp, json.as_bytes()).map_err(|e| format!("Could not write {}: {e}", tmp.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    }
    fs::rename(&tmp, path).map_err(|e| format!("Could not save {}: {e}", path.display()))
}

pub fn slug(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase());
        } else if !out.ends_with('-') && !out.is_empty() {
            out.push('-');
        }
    }
    while out.ends_with('-') {
        out.pop();
    }
    out.truncate(40);
    if out.is_empty() {
        "account".into()
    } else {
        out
    }
}

pub fn lookup_secret(query: &str) -> Result<String, String> {
    let q = query.trim();
    if q.is_empty() {
        return Err("Account has no Pengy Secrets entry configured.".into());
    }
    let out = Command::new("pengyos-secrets")
        .args(["get", q])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Could not run pengyos-secrets: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout)
            .trim_end_matches(['\r', '\n'])
            .to_string())
    } else {
        Err(format!(
            "Unlock Pengy Secrets to read {q:?}: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

pub struct MailDb {
    conn: Connection,
}

impl MailDb {
    pub fn open(path: &Path) -> Result<Self, String> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
        }
        let conn = Connection::open(path)
            .map_err(|e| format!("Could not open {}: {e}", path.display()))?;
        conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                account_id TEXT NOT NULL,
                folder TEXT NOT NULL,
                uid INTEGER NOT NULL,
                from_addr TEXT NOT NULL DEFAULT '',
                to_addr TEXT NOT NULL DEFAULT '',
                subject TEXT NOT NULL DEFAULT '',
                date_str TEXT NOT NULL DEFAULT '',
                date_ts INTEGER NOT NULL DEFAULT 0,
                unread INTEGER NOT NULL DEFAULT 1,
                body_text TEXT NOT NULL DEFAULT '',
                body_html TEXT NOT NULL DEFAULT '',
                UNIQUE(account_id, folder, uid)
            );
            CREATE INDEX IF NOT EXISTS idx_messages_date ON messages(date_ts DESC);",
        )
        .map_err(|e| format!("Mail DB init failed: {e}"))?;
        Ok(Self { conn })
    }

    /// Insert or update a message. Returns `true` if this was a brand-new message.
    pub fn upsert_message(&self, m: &Message) -> Result<bool, String> {
        let existed: bool = self
            .conn
            .query_row(
                "SELECT 1 FROM messages WHERE account_id=?1 AND folder=?2 AND uid=?3",
                params![m.account_id, m.folder, m.uid],
                |_| Ok(true),
            )
            .unwrap_or(false);
        self.conn
            .execute(
                "INSERT INTO messages (account_id, folder, uid, from_addr, to_addr, subject, date_str, date_ts, unread, body_text, body_html)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                 ON CONFLICT(account_id, folder, uid) DO UPDATE SET
                   from_addr=excluded.from_addr,
                   to_addr=excluded.to_addr,
                   subject=excluded.subject,
                   date_str=excluded.date_str,
                   date_ts=excluded.date_ts,
                   unread=excluded.unread,
                   body_text=excluded.body_text,
                   body_html=excluded.body_html",
                params![
                    m.account_id,
                    m.folder,
                    m.uid,
                    m.from_addr,
                    m.to_addr,
                    m.subject,
                    m.date_str,
                    m.date_ts,
                    m.unread as i32,
                    m.body_text,
                    m.body_html,
                ],
            )
            .map_err(|e| format!("Could not store message: {e}"))?;
        Ok(!existed)
    }

    pub fn list(&self, folder: Option<&str>, unread_only: bool, limit: usize) -> Result<Vec<Message>, String> {
        let mut sql = String::from(
            "SELECT id, account_id, folder, uid, from_addr, to_addr, subject, date_str, date_ts, unread, body_text, body_html FROM messages WHERE 1=1",
        );
        if folder.is_some() {
            sql.push_str(" AND folder = ?1");
        }
        if unread_only {
            sql.push_str(" AND unread = 1");
        }
        sql.push_str(" ORDER BY date_ts DESC, id DESC LIMIT ");
        sql.push_str(&limit.max(1).to_string());

        let mut stmt = self.conn.prepare(&sql).map_err(|e| e.to_string())?;
        let rows = if let Some(f) = folder {
            stmt.query_map(params![f], row_to_message)
        } else {
            stmt.query_map([], row_to_message)
        }
        .map_err(|e| e.to_string())?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn search(&self, query: &str, limit: usize) -> Result<Vec<Message>, String> {
        let pat = format!("%{}%", query.trim());
        let mut stmt = self
            .conn
            .prepare(
                "SELECT id, account_id, folder, uid, from_addr, to_addr, subject, date_str, date_ts, unread, body_text, body_html
                 FROM messages
                 WHERE subject LIKE ?1 OR from_addr LIKE ?1 OR to_addr LIKE ?1 OR body_text LIKE ?1
                 ORDER BY date_ts DESC, id DESC
                 LIMIT ?2",
            )
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![pat, limit.max(1) as i64], row_to_message)
            .map_err(|e| e.to_string())?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn get(&self, id: i64) -> Result<Option<Message>, String> {
        match self.conn.query_row(
            "SELECT id, account_id, folder, uid, from_addr, to_addr, subject, date_str, date_ts, unread, body_text, body_html
             FROM messages WHERE id = ?1",
            params![id],
            row_to_message,
        ) {
            Ok(m) => Ok(Some(m)),
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(None),
            Err(e) => Err(e.to_string()),
        }
    }

    pub fn set_unread(&self, id: i64, unread: bool) -> Result<(), String> {
        self.conn
            .execute(
                "UPDATE messages SET unread = ?1 WHERE id = ?2",
                params![unread as i32, id],
            )
            .map_err(|e| e.to_string())?;
        Ok(())
    }

    pub fn delete(&self, id: i64) -> Result<bool, String> {
        let n = self
            .conn
            .execute("DELETE FROM messages WHERE id = ?1", params![id])
            .map_err(|e| e.to_string())?;
        Ok(n > 0)
    }

    pub fn next_local_uid(&self, account_id: &str, folder: &str) -> u32 {
        let max: u32 = self
            .conn
            .query_row(
                "SELECT COALESCE(MAX(uid), 0) FROM messages WHERE account_id=?1 AND folder=?2",
                params![account_id, folder],
                |r| r.get(0),
            )
            .unwrap_or(0);
        max.saturating_add(1)
    }
}

fn row_to_message(r: &rusqlite::Row<'_>) -> rusqlite::Result<Message> {
    Ok(Message {
        id: r.get(0)?,
        account_id: r.get(1)?,
        folder: r.get(2)?,
        uid: r.get(3)?,
        from_addr: r.get(4)?,
        to_addr: r.get(5)?,
        subject: r.get(6)?,
        date_str: r.get(7)?,
        date_ts: r.get(8)?,
        unread: r.get::<_, i32>(9)? != 0,
        body_text: r.get(10)?,
        body_html: r.get(11)?,
    })
}

/// Convert HTML email content into clean readable plain text.
pub fn html_to_text(html: &str) -> String {
    let mut out = String::with_capacity(html.len() / 2);
    let mut in_tag = false;
    let mut in_skip = false;
    let mut tag_buf = String::new();

    for c in html.chars() {
        if c == '<' {
            in_tag = true;
            tag_buf.clear();
        } else if c == '>' && in_tag {
            in_tag = false;
            let t = tag_buf.trim().to_ascii_lowercase();
            let name = t.split_whitespace().next().unwrap_or("");
            match name {
                "style" | "script" | "head" => in_skip = true,
                "/style" | "/script" | "/head" => in_skip = false,
                "br" | "br/" | "p" | "/p" | "div" | "/div" | "li" | "tr" | "h1" | "h2" | "h3" => {
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                }
                _ => {}
            }
        } else if in_tag {
            tag_buf.push(c);
        } else if !in_skip {
            out.push(c);
        }
    }

    let decoded = out
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'");

    // Collapse excessive blank lines
    let mut clean = String::with_capacity(decoded.len());
    let mut blanks = 0usize;
    for line in decoded.lines() {
        let t = line.trim();
        if t.is_empty() {
            blanks += 1;
            if blanks <= 1 && !clean.is_empty() {
                clean.push('\n');
            }
        } else {
            blanks = 0;
            clean.push_str(t);
            clean.push('\n');
        }
    }
    clean.trim().to_string()
}

/// Fire a freedesktop desktop notification for a newly arrived email.
pub fn notify_new_mail(m: &Message) {
    let title = format!("New mail from {}", m.from_addr);
    let _ = Command::new("notify-send")
        .args(["-a", "Mail", "-i", "io.catbee.pengyos.Mail", &title, &m.subject])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}
