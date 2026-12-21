//! Auto-detecting CSV password importer for Pengy Secrets.
//!
//! Zero-dependency RFC 4180 CSV parser + header-based format detector supporting
//! exports from LastPass, Bitwarden, Chrome / Chromium / Edge / Brave, Firefox,
//! Apple Passwords, 1Password, KeePassXC, and generic CSVs.

use std::collections::HashSet;
use std::fs;
use std::path::Path;

use anyhow::{Context, Result, bail};
use url::Url;

use crate::vault::Entry;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CsvFormat {
    LastPass,
    Bitwarden,
    Chrome,
    Firefox,
    ApplePasswords,
    OnePassword,
    KeePassXC,
    Generic,
}

impl CsvFormat {
    pub fn display_name(self) -> &'static str {
        match self {
            Self::LastPass => "LastPass",
            Self::Bitwarden => "Bitwarden",
            Self::Chrome => "Chrome / Edge / Brave",
            Self::Firefox => "Firefox",
            Self::ApplePasswords => "Apple Passwords",
            Self::OnePassword => "1Password",
            Self::KeePassXC => "KeePassXC",
            Self::Generic => "Generic CSV",
        }
    }
}

#[derive(Clone, Debug)]
pub struct ParsedCsv {
    pub format: CsvFormat,
    pub entries: Vec<Entry>,
    pub skipped_empty: usize,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ImportSummary {
    pub imported: usize,
    pub duplicates: usize,
}

/// Read a CSV file from disk and parse its password entries.
pub fn parse_csv_file(path: &Path) -> Result<ParsedCsv> {
    let raw = fs::read_to_string(path)
        .with_context(|| format!("reading CSV file {}", path.display()))?;
    parse_csv_str(&raw)
}

/// Parse a CSV string, auto-detecting the source format from the header row.
pub fn parse_csv_str(input: &str) -> Result<ParsedCsv> {
    let input = input.strip_prefix('\u{feff}').unwrap_or(input);
    let records = parse_csv_records(input)?;
    if records.is_empty() {
        bail!("CSV file is empty");
    }

    let headers: Vec<String> = records[0]
        .iter()
        .map(|h| h.trim().to_ascii_lowercase())
        .collect();

    let format = detect_format(&headers);
    let cols = resolve_columns(&headers, format)?;

    let mut entries = Vec::new();
    let mut skipped_empty = 0usize;

    for row in records.iter().skip(1) {
        if row.iter().all(|c| c.trim().is_empty()) {
            continue;
        }
        match build_entry(row, &cols, format) {
            Some(entry) => entries.push(entry),
            None => skipped_empty += 1,
        }
    }

    Ok(ParsedCsv {
        format,
        entries,
        skipped_empty,
    })
}

/// Filter `incoming` entries against `existing` vault entries (and against
/// duplicates within `incoming` itself). Returns `(new_entries, duplicate_count)`.
pub fn dedupe_against(incoming: Vec<Entry>, existing: &[Entry]) -> (Vec<Entry>, usize) {
    let mut seen: HashSet<(String, String, String)> =
        existing.iter().map(dedupe_key).collect();
    let mut out = Vec::with_capacity(incoming.len());
    let mut duplicates = 0usize;

    for entry in incoming {
        let key = dedupe_key(&entry);
        if seen.insert(key) {
            out.push(entry);
        } else {
            duplicates += 1;
        }
    }
    (out, duplicates)
}

fn dedupe_key(e: &Entry) -> (String, String, String) {
    let site = normalized_host(&e.url)
        .unwrap_or_else(|| e.title.trim().to_ascii_lowercase());
    (
        site,
        e.username.trim().to_ascii_lowercase(),
        e.password.clone(),
    )
}

fn normalized_host(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let parsed = if trimmed.contains("://") {
        Url::parse(trimmed).ok()?
    } else {
        Url::parse(&format!("https://{trimmed}")).ok()?
    };
    let host = parsed.host_str()?.to_ascii_lowercase();
    Some(host.strip_prefix("www.").unwrap_or(&host).to_string())
}

fn title_from_url(raw: &str) -> Option<String> {
    normalized_host(raw)
}

#[derive(Default)]
struct ColumnMap {
    title: Option<usize>,
    username: Option<usize>,
    password: Option<usize>,
    url: Option<usize>,
    totp: Option<usize>,
    notes: Option<usize>,
    extra_fields: Option<usize>,
    tags: Option<usize>,
    entry_type: Option<usize>,
}

fn has_col(headers: &[String], name: &str) -> bool {
    headers.iter().any(|h| h == name)
}

fn find_col(headers: &[String], candidates: &[&str]) -> Option<usize> {
    for c in candidates {
        if let Some(i) = headers.iter().position(|h| h == c) {
            return Some(i);
        }
    }
    None
}

fn detect_format(headers: &[String]) -> CsvFormat {
    if has_col(headers, "login_uri")
        && (has_col(headers, "login_username") || has_col(headers, "login_password"))
    {
        return CsvFormat::Bitwarden;
    }
    if has_col(headers, "url")
        && has_col(headers, "username")
        && has_col(headers, "password")
        && (has_col(headers, "extra") || has_col(headers, "grouping") || has_col(headers, "fav"))
    {
        return CsvFormat::LastPass;
    }
    if has_col(headers, "url")
        && has_col(headers, "username")
        && has_col(headers, "password")
        && (has_col(headers, "httprealm")
            || has_col(headers, "formactionorigin")
            || has_col(headers, "guid"))
    {
        return CsvFormat::Firefox;
    }
    if has_col(headers, "group")
        && has_col(headers, "title")
        && has_col(headers, "username")
        && has_col(headers, "password")
    {
        return CsvFormat::KeePassXC;
    }
    if has_col(headers, "title")
        && has_col(headers, "url")
        && has_col(headers, "username")
        && has_col(headers, "password")
        && has_col(headers, "otpauth")
        && !has_col(headers, "favorite")
        && !has_col(headers, "archived")
        && !has_col(headers, "tags")
    {
        return CsvFormat::ApplePasswords;
    }
    if has_col(headers, "title")
        && has_col(headers, "username")
        && has_col(headers, "password")
        && (has_col(headers, "otpauth")
            || has_col(headers, "one-time password")
            || has_col(headers, "archived")
            || has_col(headers, "website"))
    {
        return CsvFormat::OnePassword;
    }
    if has_col(headers, "name")
        && has_col(headers, "url")
        && has_col(headers, "username")
        && has_col(headers, "password")
    {
        return CsvFormat::Chrome;
    }
    CsvFormat::Generic
}

fn resolve_columns(headers: &[String], format: CsvFormat) -> Result<ColumnMap> {
    let cols = match format {
        CsvFormat::LastPass => ColumnMap {
            title: find_col(headers, &["name", "title"]),
            username: find_col(headers, &["username"]),
            password: find_col(headers, &["password"]),
            url: find_col(headers, &["url"]),
            totp: find_col(headers, &["totp"]),
            notes: find_col(headers, &["extra", "notes"]),
            extra_fields: None,
            tags: find_col(headers, &["grouping", "folder"]),
            entry_type: None,
        },
        CsvFormat::Bitwarden => ColumnMap {
            title: find_col(headers, &["name"]),
            username: find_col(headers, &["login_username"]),
            password: find_col(headers, &["login_password"]),
            url: find_col(headers, &["login_uri"]),
            totp: find_col(headers, &["login_totp"]),
            notes: find_col(headers, &["notes"]),
            extra_fields: find_col(headers, &["fields"]),
            tags: find_col(headers, &["folder"]),
            entry_type: find_col(headers, &["type"]),
        },
        CsvFormat::Firefox => ColumnMap {
            title: find_col(headers, &["title", "name"]),
            username: find_col(headers, &["username"]),
            password: find_col(headers, &["password"]),
            url: find_col(headers, &["url"]),
            totp: find_col(headers, &["totp", "otp"]),
            notes: find_col(headers, &["notes", "note"]),
            extra_fields: None,
            tags: None,
            entry_type: None,
        },
        CsvFormat::Chrome => ColumnMap {
            title: find_col(headers, &["name"]),
            username: find_col(headers, &["username"]),
            password: find_col(headers, &["password"]),
            url: find_col(headers, &["url"]),
            totp: find_col(headers, &["totp", "otp"]),
            notes: find_col(headers, &["note", "notes"]),
            extra_fields: None,
            tags: None,
            entry_type: None,
        },
        CsvFormat::ApplePasswords | CsvFormat::OnePassword | CsvFormat::KeePassXC => ColumnMap {
            title: find_col(headers, &["title", "name"]),
            username: find_col(headers, &["username", "user"]),
            password: find_col(headers, &["password"]),
            url: find_col(headers, &["url", "website", "uri"]),
            totp: find_col(headers, &["otpauth", "totp", "one-time password", "otp"]),
            notes: find_col(headers, &["notes", "note"]),
            extra_fields: None,
            tags: find_col(headers, &["tags", "group", "folder"]),
            entry_type: find_col(headers, &["type"]),
        },
        CsvFormat::Generic => ColumnMap {
            title: find_col(headers, &["title", "name", "account", "service", "label", "site"]),
            username: find_col(headers, &["username", "user", "login", "email", "login_username"]),
            password: find_col(headers, &["password", "pass", "secret", "login_password"]),
            url: find_col(headers, &["url", "uri", "website", "origin", "host", "login_uri"]),
            totp: find_col(headers, &["totp", "otp", "otpauth", "one-time password", "2fa", "login_totp"]),
            notes: find_col(headers, &["notes", "note", "extra", "comment", "memo", "description"]),
            extra_fields: find_col(headers, &["fields"]),
            tags: find_col(headers, &["tags", "tag", "folder", "group", "grouping", "category"]),
            entry_type: find_col(headers, &["type"]),
        },
    };

    if cols.password.is_none() && cols.username.is_none() && cols.url.is_none() {
        bail!(
            "unrecognized CSV header (expected columns like url, username, password; got: {})",
            headers.join(", ")
        );
    }

    Ok(cols)
}

fn cell(row: &[String], idx: Option<usize>) -> &str {
    idx.and_then(|i| row.get(i)).map(String::as_str).unwrap_or("")
}

fn build_entry(row: &[String], cols: &ColumnMap, format: CsvFormat) -> Option<Entry> {
    let raw_title = cell(row, cols.title).trim().to_string();
    let username = cell(row, cols.username).trim().to_string();
    let password = cell(row, cols.password).to_string();
    let mut url = cell(row, cols.url).trim().to_string();
    let totp = cell(row, cols.totp).trim().to_string();
    let mut notes = cell(row, cols.notes).trim().to_string();
    let extra_fields = cell(row, cols.extra_fields).trim();
    let raw_tags = cell(row, cols.tags).trim();
    let entry_type = cell(row, cols.entry_type).trim().to_ascii_lowercase();

    let mut tags = parse_tags(raw_tags);

    // LastPass encodes Secure Notes with `url = http://sn`.
    if format == CsvFormat::LastPass
        && (url.eq_ignore_ascii_case("http://sn") || url.eq_ignore_ascii_case("https://sn"))
    {
        url.clear();
        push_tag_unique(&mut tags, "secure-note");
    }

    // Bitwarden can put multiple URIs in `login_uri` separated by commas or newlines.
    if format == CsvFormat::Bitwarden && !url.is_empty() {
        let uris: Vec<&str> = url
            .split(|c| c == '\n' || c == ',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .collect();
        if uris.len() > 1 {
            let first = uris[0].to_string();
            let extra = uris[1..].join("\n");
            url = first;
            if !notes.is_empty() {
                notes.push_str("\n\n");
            }
            notes.push_str("Additional URLs:\n");
            notes.push_str(&extra);
        }
    }

    if !extra_fields.is_empty() {
        if !notes.is_empty() {
            notes.push_str("\n\n");
        }
        notes.push_str(extra_fields);
    }

    if entry_type == "note" {
        push_tag_unique(&mut tags, "note");
    }

    // Skip rows with no meaningful data at all.
    if raw_title.is_empty()
        && username.is_empty()
        && password.is_empty()
        && url.is_empty()
        && notes.is_empty()
    {
        return None;
    }

    let title = if !raw_title.is_empty() {
        raw_title
    } else if let Some(host) = title_from_url(&url) {
        host
    } else if !username.is_empty() {
        username.clone()
    } else {
        "Imported Entry".to_string()
    };

    Some(Entry {
        id: String::new(),
        title,
        username,
        password,
        url,
        notes,
        tags,
        totp,
    })
}

fn parse_tags(raw: &str) -> Vec<String> {
    let mut tags = Vec::new();
    for part in raw.split(|c| matches!(c, ',' | ';' | '/' | '\\')) {
        let t = part.trim();
        if t.is_empty() || t.eq_ignore_ascii_case("root") {
            continue;
        }
        push_tag_unique(&mut tags, t);
    }
    tags
}

fn push_tag_unique(tags: &mut Vec<String>, tag: &str) {
    if !tags.iter().any(|existing| existing.eq_ignore_ascii_case(tag)) {
        tags.push(tag.to_string());
    }
}

/// RFC 4180 CSV parser supporting quoted fields, `""` escapes, CRLF/LF, and
/// embedded newlines inside quoted values.
fn parse_csv_records(input: &str) -> Result<Vec<Vec<String>>> {
    let mut records: Vec<Vec<String>> = Vec::new();
    let mut row: Vec<String> = Vec::new();
    let mut field = String::new();
    let mut in_quotes = false;
    let mut chars = input.chars().peekable();

    while let Some(c) = chars.next() {
        if in_quotes {
            if c == '"' {
                if chars.peek() == Some(&'"') {
                    chars.next();
                    field.push('"');
                } else {
                    in_quotes = false;
                }
            } else {
                field.push(c);
            }
        } else {
            match c {
                '"' if field.is_empty() => {
                    in_quotes = true;
                }
                ',' => {
                    row.push(std::mem::take(&mut field));
                }
                '\r' => {
                    if chars.peek() == Some(&'\n') {
                        chars.next();
                    }
                    row.push(std::mem::take(&mut field));
                    records.push(std::mem::take(&mut row));
                }
                '\n' => {
                    row.push(std::mem::take(&mut field));
                    records.push(std::mem::take(&mut row));
                }
                other => field.push(other),
            }
        }
    }

    if in_quotes {
        bail!("malformed CSV: unterminated quoted field");
    }

    if !field.is_empty() || !row.is_empty() {
        row.push(field);
        records.push(row);
    }

    // Trim completely empty trailing records.
    while records
        .last()
        .is_some_and(|r| r.iter().all(|c| c.trim().is_empty()))
    {
        records.pop();
    }

    Ok(records)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_lastpass_csv_with_multiline_notes_totp_and_secure_note() {
        let csv = "\u{feff}url,username,password,totp,extra,name,grouping,fav\r\n\
https://github.com/login,pat,s3cr3t,JBSWY3DPEHPK3PXP,\"line1\r\nline \"\"2\"\"\",GitHub,Work\\Dev,1\r\n\
http://sn,,, ,\"wifi: guest123\",Home WiFi,Personal,0\r\n";

        let parsed = parse_csv_str(csv).unwrap();
        assert_eq!(parsed.format, CsvFormat::LastPass);
        assert_eq!(parsed.entries.len(), 2);

        let gh = &parsed.entries[0];
        assert_eq!(gh.title, "GitHub");
        assert_eq!(gh.username, "pat");
        assert_eq!(gh.password, "s3cr3t");
        assert_eq!(gh.totp, "JBSWY3DPEHPK3PXP");
        assert_eq!(gh.notes, "line1\r\nline \"2\"");
        assert_eq!(gh.tags, vec!["Work", "Dev"]);

        let sn = &parsed.entries[1];
        assert_eq!(sn.title, "Home WiFi");
        assert_eq!(sn.url, "");
        assert_eq!(sn.notes, "wifi: guest123");
        assert_eq!(sn.tags, vec!["Personal", "secure-note"]);
    }

    #[test]
    fn parses_bitwarden_csv_with_multiple_uris_and_fields() {
        let csv = "folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n\
Finance,,login,Bank,main acct,PIN: 1234,0,\"https://bank.example.com,https://m.bank.example.com\",alice,pw123,otpauth://totp/Bank?secret=JBSWY3DPEHPK3PXP\n\
,,note,Recovery Codes,abc-def,,0,,,,\n";

        let parsed = parse_csv_str(csv).unwrap();
        assert_eq!(parsed.format, CsvFormat::Bitwarden);
        assert_eq!(parsed.entries.len(), 2);

        let bank = &parsed.entries[0];
        assert_eq!(bank.url, "https://bank.example.com");
        assert!(bank.notes.contains("https://m.bank.example.com"));
        assert!(bank.notes.contains("PIN: 1234"));
        assert_eq!(bank.tags, vec!["Finance"]);
        assert!(bank.totp.starts_with("otpauth://"));

        let note = &parsed.entries[1];
        assert_eq!(note.title, "Recovery Codes");
        assert_eq!(note.tags, vec!["note"]);
    }

    #[test]
    fn parses_chrome_and_firefox_csvs() {
        let chrome = "name,url,username,password,note\nExample,https://example.com/login,bob,pass,hi\n";
        let c = parse_csv_str(chrome).unwrap();
        assert_eq!(c.format, CsvFormat::Chrome);
        assert_eq!(c.entries[0].title, "Example");
        assert_eq!(c.entries[0].notes, "hi");

        let ff = "url,username,password,httpRealm,formActionOrigin,guid,timeCreated,timeLastUsed,timePasswordChanged\n\
https://www.reddit.com/login,pengy,r3ddit,,,{guid},1,2,3\n";
        let f = parse_csv_str(ff).unwrap();
        assert_eq!(f.format, CsvFormat::Firefox);
        assert_eq!(f.entries[0].title, "reddit.com");
        assert_eq!(f.entries[0].username, "pengy");
    }

    #[test]
    fn parses_apple_and_keepassxc_csvs() {
        let apple = "Title,URL,Username,Password,Notes,OTPAuth\n\
iCloud,https://icloud.com,me@me.com,hunter2,my note,otpauth://totp/iCloud?secret=ABCDEF\n";
        let a = parse_csv_str(apple).unwrap();
        assert_eq!(a.format, CsvFormat::ApplePasswords);
        assert_eq!(a.entries[0].totp, "otpauth://totp/iCloud?secret=ABCDEF");

        let kp = "Group,Title,Username,Password,URL,Notes,TOTP,Icon,Last Modified,Created\n\
Root/Servers,NAS,admin,naspass,https://nas.local,,JBSWY3DPEHPK3PXP,0,,\n";
        let k = parse_csv_str(kp).unwrap();
        assert_eq!(k.format, CsvFormat::KeePassXC);
        assert_eq!(k.entries[0].tags, vec!["Servers"]);
    }

    #[test]
    fn deduplicates_against_existing_and_within_batch() {
        let existing = vec![Entry {
            id: "1".into(),
            title: "GitHub".into(),
            username: "Pat".into(),
            password: "pw".into(),
            url: "https://www.github.com/login".into(),
            ..Default::default()
        }];
        let incoming = vec![
            // Duplicate of existing (case/www insensitive)
            Entry {
                title: "GH".into(),
                username: "pat".into(),
                password: "pw".into(),
                url: "https://github.com".into(),
                ..Default::default()
            },
            // New account on same site (different username)
            Entry {
                title: "GitHub Work".into(),
                username: "pat-work".into(),
                password: "pw2".into(),
                url: "https://github.com".into(),
                ..Default::default()
            },
            // Intra-batch duplicate
            Entry {
                title: "GitHub Work".into(),
                username: "pat-work".into(),
                password: "pw2".into(),
                url: "https://github.com/login".into(),
                ..Default::default()
            },
        ];

        let (added, dupes) = dedupe_against(incoming, &existing);
        assert_eq!(added.len(), 1);
        assert_eq!(added[0].username, "pat-work");
        assert_eq!(dupes, 2);
    }

    #[test]
    fn rejects_unterminated_quote_and_unknown_headers() {
        assert!(parse_csv_str("url,username,password\n\"unterminated,a,b").is_err());
        assert!(parse_csv_str("foo,bar,baz\n1,2,3\n").is_err());
    }
}
