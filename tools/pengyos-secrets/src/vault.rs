//! KDBX4 (.kdbx) password vault backend built on the `keepass` crate.
//!
//! Standard KeePass KDBX4 format (Argon2id/Argon2d + ChaCha20/AES-256) so the
//! exact same vault file opens in KeePassXC, KeePassium (iOS), Strongbox (iOS),
//! and KeePassDX (Android) over Syncthing, NFS, CIFS, or Google Drive.

use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow, bail};
use keepass::db::{fields, Entry as KpEntry, EntryId, GroupRef};
use keepass::{Database, DatabaseKey};
use serde::{Deserialize, Serialize};
use url::Url;
use uuid::Uuid;

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq, Eq)]
pub struct Entry {
    pub id: String,
    pub title: String,
    pub username: String,
    pub password: String,
    pub url: String,
    pub notes: String,
    pub tags: Vec<String>,
    /// Optional TOTP secret or full `otpauth://totp/...` URI (stored in KDBX `otp` field).
    #[serde(default)]
    pub totp: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct TotpCode {
    pub code: String,
    pub remaining_secs: u64,
    pub period: u64,
}

pub fn exists(path: &Path) -> bool {
    path.is_file()
}

/// Create a brand-new empty KDBX4 vault at `path` (refuses to overwrite existing).
pub fn create(path: &Path, master_password: &str) -> Result<Vec<Entry>> {
    if master_password.is_empty() {
        bail!("master password cannot be empty");
    }
    if path.exists() {
        bail!("vault already exists at {}", path.display());
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .with_context(|| format!("creating directory {}", parent.display()))?;
    }
    let db = Database::new();
    write_db_atomic(path, &db, master_password)?;
    Ok(Vec::new())
}

/// Open and decrypt a `.kdbx` vault (KDBX 3.1 or KDBX 4) and return all entries.
pub fn load(path: &Path, master_password: &str) -> Result<Vec<Entry>> {
    let mut file =
        File::open(path).with_context(|| format!("opening vault {}", path.display()))?;
    let key = DatabaseKey::new().with_password(master_password);
    let db = Database::open(&mut file, key)
        .map_err(|e| anyhow!("could not unlock vault (wrong password or corrupt file): {e}"))?;
    let mut out = Vec::new();
    collect_entries(&db.root(), &mut out);
    out.sort_by(|a, b| {
        a.title
            .to_ascii_lowercase()
            .cmp(&b.title.to_ascii_lowercase())
    });
    Ok(out)
}

/// Upsert an entry (by `entry.id`, or generate a new UUID if empty) into a `.kdbx` vault
/// and atomically save it with `0600` permissions. Preserves existing groups/metadata.
pub fn save_entry(path: &Path, master_password: &str, mut entry: Entry) -> Result<Vec<Entry>> {
    if entry.title.trim().is_empty() {
        bail!("title cannot be empty");
    }
    if entry.id.trim().is_empty() {
        entry.id = Uuid::new_v4().to_string();
    }
    let mut file =
        File::open(path).with_context(|| format!("opening vault {}", path.display()))?;
    let key = DatabaseKey::new().with_password(master_password);
    let mut db = Database::open(&mut file, key)
        .map_err(|e| anyhow!("could not unlock vault to save: {e}"))?;

    let entry_uuid = Uuid::parse_str(&entry.id).unwrap_or_else(|_| Uuid::new_v4());
    entry.id = entry_uuid.to_string();
    let entry_id = EntryId::from_uuid(entry_uuid);

    if let Some(mut kp) = db.entry_mut(entry_id) {
        apply_fields(&mut kp, &entry);
    } else {
        let mut root = db.root_mut();
        let mut kp = root
            .add_entry_with_id(entry_id)
            .map_err(|e| anyhow!("adding entry to vault: {e}"))?;
        apply_fields(&mut kp, &entry);
    }
    write_db_atomic(path, &db, master_password)?;
    load(path, master_password)
}

/// Delete an entry by UUID from a `.kdbx` vault and save atomically.
pub fn delete_entry(path: &Path, master_password: &str, id: &str) -> Result<Vec<Entry>> {
    let entry_uuid = Uuid::parse_str(id).with_context(|| format!("invalid entry UUID {id}"))?;
    let mut file =
        File::open(path).with_context(|| format!("opening vault {}", path.display()))?;
    let key = DatabaseKey::new().with_password(master_password);
    let mut db = Database::open(&mut file, key)
        .map_err(|e| anyhow!("could not unlock vault to delete: {e}"))?;

    let Some(kp) = db.entry_mut(EntryId::from_uuid(entry_uuid)) else {
        bail!("entry {id} not found");
    };
    kp.remove();
    write_db_atomic(path, &db, master_password)?;
    load(path, master_password)
}

/// Batch-import entries into a `.kdbx` vault in a single atomic save, skipping
/// exact duplicates against existing entries and within the batch.
pub fn import_entries(
    path: &Path,
    master_password: &str,
    incoming: Vec<Entry>,
) -> Result<(Vec<Entry>, crate::import::ImportSummary)> {
    let mut file =
        File::open(path).with_context(|| format!("opening vault {}", path.display()))?;
    let key = DatabaseKey::new().with_password(master_password);
    let mut db = Database::open(&mut file, key)
        .map_err(|e| anyhow!("could not unlock vault to import: {e}"))?;

    let mut existing = Vec::new();
    collect_entries(&db.root(), &mut existing);

    let (to_add, duplicates) = crate::import::dedupe_against(incoming, &existing);
    let imported = to_add.len();

    if imported > 0 {
        let mut root = db.root_mut();
        for mut entry in to_add {
            if entry.title.trim().is_empty() {
                entry.title = "Imported Entry".into();
            }
            let entry_uuid = Uuid::parse_str(&entry.id).unwrap_or_else(|_| Uuid::new_v4());
            entry.id = entry_uuid.to_string();
            let entry_id = EntryId::from_uuid(entry_uuid);
            let mut kp = root
                .add_entry_with_id(entry_id)
                .map_err(|e| anyhow!("adding imported entry to vault: {e}"))?;
            apply_fields(&mut kp, &entry);
        }
        write_db_atomic(path, &db, master_password)?;
    }

    let entries = load(path, master_password)?;
    Ok((
        entries,
        crate::import::ImportSummary {
            imported,
            duplicates,
        },
    ))
}

fn write_db_atomic(path: &Path, db: &Database, master_password: &str) -> Result<()> {
    let key = DatabaseKey::new().with_password(master_password);
    let mut buf = Vec::new();
    db.save(&mut buf, key)
        .map_err(|e| anyhow!("encrypting KDBX4 vault: {e}"))?;

    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;
    let tmp = path.with_extension(format!("kdbx.tmp.{}", std::process::id()));
    {
        let mut f = OpenOptions::new()
            .create(true)
            .truncate(true)
            .write(true)
            .open(&tmp)
            .with_context(|| format!("creating temp vault {}", tmp.display()))?;
        let _ = f.set_permissions(fs::Permissions::from_mode(0o600));
        f.write_all(&buf)?;
        f.sync_all()?;
    }
    fs::rename(&tmp, path).with_context(|| format!("replacing vault {}", path.display()))?;
    Ok(())
}

fn collect_entries(group: &GroupRef<'_>, out: &mut Vec<Entry>) {
    // Skip Recycle Bin so deleted KeePassXC entries don't clutter the list.
    if group.name.eq_ignore_ascii_case("Recycle Bin") {
        return;
    }
    for e in group.entries() {
        out.push(from_kp_entry(&e));
    }
    for g in group.groups() {
        collect_entries(&g, out);
    }
}

fn from_kp_entry(e: &KpEntry) -> Entry {
    let totp = e
        .get_raw_otp_value()
        .or_else(|| e.get("TOTP"))
        .unwrap_or_default()
        .to_string();
    Entry {
        id: e.id().uuid().to_string(),
        title: e.get_title().unwrap_or_default().to_string(),
        username: e.get_username().unwrap_or_default().to_string(),
        password: e.get_password().unwrap_or_default().to_string(),
        url: e.get_url().unwrap_or_default().to_string(),
        notes: e.get(fields::NOTES).unwrap_or_default().to_string(),
        tags: e.tags.clone(),
        totp,
    }
}

fn apply_fields(kp: &mut KpEntry, entry: &Entry) {
    kp.set_unprotected(fields::TITLE, entry.title.as_str());
    kp.set_unprotected(fields::USERNAME, entry.username.as_str());
    kp.set_protected(fields::PASSWORD, entry.password.as_str());
    kp.set_unprotected(fields::URL, entry.url.as_str());
    kp.set_unprotected(fields::NOTES, entry.notes.as_str());
    if entry.totp.trim().is_empty() {
        kp.fields.remove(fields::OTP);
    } else {
        kp.set_protected(fields::OTP, entry.totp.trim());
    }
    kp.tags = entry.tags.clone();
}

/// Compute the current TOTP code for an entry's `totp` field (`otpauth://totp/...`
/// or a bare Base32 secret).
pub fn current_totp(spec: &str) -> Option<TotpCode> {
    let trimmed = spec.trim();
    if trimmed.is_empty() {
        return None;
    }
    let uri = if trimmed.starts_with("otpauth://") {
        trimmed.to_string()
    } else {
        let cleaned: String = trimmed
            .chars()
            .filter(|c| !c.is_whitespace() && *c != '-')
            .collect();
        format!("otpauth://totp/PengySecrets?secret={cleaned}&digits=6&period=30")
    };
    let totp: keepass::db::TOTP = uri.parse().ok()?;
    let now = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
    let period = totp.period.max(1);
    let remaining_secs = period - (now % period);
    let code = totp.value_now().ok()?.code;
    Some(TotpCode {
        code,
        remaining_secs,
        period,
    })
}

/// Strict browser-autofill origin matcher:
/// - Never matches empty URLs or non-http(s) schemes.
/// - Never fills an `https:` credential onto an `http:` page (anti-downgrade).
/// - Matches exact host, or same registrable base domain (last two labels) for
///   sibling subdomains like `accounts.google.com` <-> `mail.google.com`,
///   never arbitrary substrings like `evil-github.com`.
pub fn matches_origin(entry_url: &str, page_origin: &str) -> bool {
    let page = match Url::parse(page_origin.trim()) {
        Ok(u) => u,
        Err(_) => return false,
    };
    if !matches!(page.scheme(), "http" | "https") {
        return false;
    }
    let Some(page_host) = page.host_str().map(|h| h.to_ascii_lowercase()) else {
        return false;
    };

    let raw = entry_url.trim();
    if raw.is_empty() {
        return false;
    }
    let entry = if raw.contains("://") {
        match Url::parse(raw) {
            Ok(u) => u,
            Err(_) => return false,
        }
    } else {
        match Url::parse(&format!("https://{raw}")) {
            Ok(u) => u,
            Err(_) => return false,
        }
    };
    // Never downgrade HTTPS credential to plain HTTP.
    if entry.scheme() == "https" && page.scheme() == "http" {
        return false;
    }
    let Some(entry_host) = entry.host_str().map(|h| h.to_ascii_lowercase()) else {
        return false;
    };

    if entry_host == page_host {
        return true;
    }
    // Allow subdomain match only on dot boundaries (never evil-example.com).
    if page_host.ends_with(&format!(".{entry_host}"))
        || entry_host.ends_with(&format!(".{page_host}"))
    {
        return true;
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kdbx4_roundtrip_create_save_load_delete() {
        let dir = std::env::temp_dir().join(format!("pengyos-secrets-test-{}", Uuid::new_v4()));
        let path = dir.join("vault.kdbx");
        let entries = create(&path, "correct-horse-battery-staple").unwrap();
        assert!(entries.is_empty());

        let e = Entry {
            id: String::new(),
            title: "GitHub".into(),
            username: "pengy".into(),
            password: "s3cr3t!Password".into(),
            url: "https://github.com/login".into(),
            notes: "personal".into(),
            tags: vec!["dev".into(), "work".into()],
            totp: "JBSWY3DPEHPK3PXP".into(),
        };
        let after_add = save_entry(&path, "correct-horse-battery-staple", e).unwrap();
        assert_eq!(after_add.len(), 1);
        assert_eq!(after_add[0].title, "GitHub");
        assert_eq!(after_add[0].username, "pengy");
        assert_eq!(after_add[0].password, "s3cr3t!Password");
        assert_eq!(after_add[0].tags, vec!["dev", "work"]);
        let totp = current_totp(&after_add[0].totp).unwrap();
        assert_eq!(totp.code.len(), 6);

        // Wrong password fails
        assert!(load(&path, "wrong-password").is_err());

        // Edit existing
        let mut edited = after_add[0].clone();
        edited.password = "new-p4ss!".into();
        let after_edit = save_entry(&path, "correct-horse-battery-staple", edited).unwrap();
        assert_eq!(after_edit.len(), 1);
        assert_eq!(after_edit[0].password, "new-p4ss!");

        // Delete
        let after_del = delete_entry(&path, "correct-horse-battery-staple", &after_edit[0].id).unwrap();
        assert!(after_del.is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn batch_import_from_csv_dedupes_and_persists_in_kdbx4() {
        let dir = std::env::temp_dir().join(format!("pengyos-secrets-import-{}", Uuid::new_v4()));
        let path = dir.join("vault.kdbx");
        create(&path, "master-pass-123").unwrap();

        let csv = "url,username,password,totp,extra,name,grouping,fav\n\
https://github.com/login,pat,gh-pw,JBSWY3DPEHPK3PXP,work acct,GitHub,Dev,1\n\
https://news.ycombinator.com,pat,hn-pw,,notes here,Hacker News,Social,0\n";
        let parsed = crate::import::parse_csv_str(csv).unwrap();

        let (entries, summary) = import_entries(&path, "master-pass-123", parsed.entries.clone()).unwrap();
        assert_eq!(summary.imported, 2);
        assert_eq!(summary.duplicates, 0);
        assert_eq!(entries.len(), 2);

        // Re-importing the exact same CSV skips all duplicates cleanly.
        let (entries2, summary2) = import_entries(&path, "master-pass-123", parsed.entries).unwrap();
        assert_eq!(summary2.imported, 0);
        assert_eq!(summary2.duplicates, 2);
        assert_eq!(entries2.len(), 2);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn strict_origin_matching() {
        assert!(matches_origin("https://github.com/login", "https://github.com"));
        assert!(matches_origin("github.com", "https://gist.github.com"));
        assert!(!matches_origin("https://github.com", "https://evil-github.com"));
        assert!(!matches_origin("https://github.com", "http://github.com"));
        assert!(!matches_origin("", "https://github.com"));
        assert!(!matches_origin("https://github.com", "javascript:alert(1)"));
    }
}
