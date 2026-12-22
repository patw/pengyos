//! Native COSMIC GUI for Pengy Secrets (`pengyos-secrets`).
//!
//! Two-pane master/detail layout (~760x620) with COSMIC header bar actions,
//! keyboard-first navigation, live TOTP 2FA countdown, first-run KDBX4 vault
//! picker (default `~/Documents/pengy-secrets.kdbx` or any Syncthing/NAS/NFS/CIFS
//! location), and Waddle browser bridge pairing.

use std::path::PathBuf;
use std::time::Duration;

use cosmic::app::{Core, Settings, Task};
use cosmic::dialog::file_chooser::{self, FileFilter};
use cosmic::iced::keyboard::{self, Key, Modifiers};
use cosmic::iced::widget::{Id as WidgetId, Space, text_input};
use cosmic::iced::{Alignment, Event, Length, Size, Subscription, clipboard, event, time};
use cosmic::widget::{
    button, column, container, divider, row, scrollable, text, toggler,
};
use cosmic::{Action, Application, Element};

use crate::config::{self, Config};
use crate::import::{self, CsvFormat};
use crate::vault::{self, Entry};
use crate::{daemon, modal, passgen};

pub const APP_ID: &str = "io.catbee.pengyos.Secrets";

fn search_id() -> WidgetId {
    WidgetId::new("pengyos-secrets-search")
}

fn master_pw_id() -> WidgetId {
    WidgetId::new("pengyos-secrets-master-pw")
}

#[derive(Clone, Debug)]
pub struct Flags {
    pub initial_vault: PathBuf,
}

impl cosmic::app::CosmicFlags for Flags {
    type SubCommand = String;
    type Args = Vec<String>;
}

pub fn run(initial_vault: PathBuf) -> Result<(), String> {
    let settings = Settings::default()
        .size(Size::new(760.0, 620.0))
        .size_limits(
            cosmic::iced::Limits::NONE
                .min_width(560.0)
                .min_height(480.0),
        );
    cosmic::app::run_single_instance::<SecretsApp>(settings, Flags { initial_vault })
        .map_err(|e| e.to_string())
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum Screen {
    Welcome,
    Locked,
    Unlocked,
}

#[derive(Clone, Debug, Default)]
struct EntryDraft {
    id: String,
    title: String,
    username: String,
    password: String,
    url: String,
    totp: String,
    tags: String,
    notes: String,
    show_password: bool,
}

impl EntryDraft {
    fn from_entry(e: &Entry) -> Self {
        Self {
            id: e.id.clone(),
            title: e.title.clone(),
            username: e.username.clone(),
            password: e.password.clone(),
            url: e.url.clone(),
            totp: e.totp.clone(),
            tags: e.tags.join(", "),
            notes: e.notes.clone(),
            show_password: false,
        }
    }

    fn to_entry(&self) -> Entry {
        let tags = self
            .tags
            .split(',')
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect();
        Entry {
            id: self.id.clone(),
            title: self.title.trim().to_string(),
            username: self.username.trim().to_string(),
            password: self.password.clone(),
            url: self.url.trim().to_string(),
            notes: self.notes.clone(),
            tags,
            totp: self.totp.trim().to_string(),
        }
    }
}

#[derive(Clone, Debug)]
struct ImportCsvState {
    filename: String,
    format: CsvFormat,
    new_entries: Vec<Entry>,
    duplicates: usize,
    skipped_empty: usize,
}

#[derive(Clone, Debug)]
enum Modal {
    None,
    EditEntry(EntryDraft),
    Settings,
    ImportCsv(ImportCsvState),
}

struct SecretsApp {
    core: Core,
    cfg: Config,
    vault_path: PathBuf,
    screen: Screen,

    // Welcome / create vault form
    create_path_input: String,
    create_pw1: String,
    create_pw2: String,

    // Unlock form
    unlock_pw: String,

    // Unlocked state
    entries: Vec<Entry>,
    search: String,
    selected_id: Option<String>,
    reveal_password: bool,
    confirm_delete_id: Option<String>,

    // Active modal
    modal: Modal,

    // Status & clipboard auto-clear
    status: String,
    error: String,
    clip_clear_remaining: Option<u64>,
    tick_counter: u64,
}

#[derive(Clone, Debug)]
enum Message {
    // Welcome / vault selection
    CreatePathChanged(String),
    CreatePw1Changed(String),
    CreatePw2Changed(String),
    CreateVaultSubmit,
    BrowseCreateVault,
    BrowseOpenVault,
    VaultFilePickedForCreate(Option<PathBuf>),
    VaultFilePickedForOpen(Option<PathBuf>),
    SwitchToWelcome,

    // Unlock / lock
    UnlockPwChanged(String),
    UnlockSubmit,
    LockVault,

    // Navigation & selection
    SearchChanged(String),
    SelectEntry(String),
    ToggleRevealPassword,
    CopyPassword(String),
    CopyUsername(String),
    CopyTotp(String),
    CopyUrl(String),

    // Entry CRUD
    OpenAddEntry,
    OpenEditSelected,
    DraftTitle(String),
    DraftUsername(String),
    DraftPassword(String),
    DraftToggleShowPassword,
    DraftGeneratePassword,
    DraftUrl(String),
    DraftTotp(String),
    DraftTags(String),
    DraftNotes(String),
    SaveDraft,
    RequestDeleteSelected,
    ConfirmDelete(String),
    CancelDelete,

    // Import CSV
    BrowseImportCsv,
    CsvFilePicked(Option<PathBuf>),
    ConfirmImportCsv,

    // Settings
    OpenSettings,
    CloseModal,
    SetIdleSecs(u64),
    SetClipClearSecs(u64),
    SetAutostart(bool),
    SetBrowserBridge(bool),
    SetHotkeyPreset(Vec<String>, String),
    CopyBridgeToken,

    // Background / keyboard
    Tick,
    KeyEvent(Key, Modifiers),
}

impl Application for SecretsApp {
    type Executor = cosmic::executor::Default;
    type Flags = Flags;
    type Message = Message;
    const APP_ID: &'static str = APP_ID;

    fn core(&self) -> &Core {
        &self.core
    }
    fn core_mut(&mut self) -> &mut Core {
        &mut self.core
    }

    fn init(core: Core, flags: Flags) -> (Self, Task<Message>) {
        let initial_vault = flags.initial_vault;
        let mut cfg = config::load();
        if !cfg.panel_applet_seeded {
            let _ = config::ensure_cosmic_panel_applet();
            cfg.panel_applet_seeded = true;
            let _ = config::save(&cfg);
        }
        let mut screen = if vault::exists(&initial_vault) {
            Screen::Locked
        } else {
            Screen::Welcome
        };
        let mut entries = Vec::new();
        let mut vault_path = initial_vault;

        // If daemon is already unlocked, attach seamlessly without prompting!
        if let Ok((daemon_vp, list)) = daemon::client_list() {
            if !daemon_vp.as_os_str().is_empty() {
                vault_path = daemon_vp;
            }
            entries = list;
            screen = Screen::Unlocked;
        }

        let selected_id = entries.first().map(|e| e.id.clone());
        let create_path_input = vault_path.display().to_string();

        let app = Self {
            core,
            cfg,
            vault_path,
            screen: screen.clone(),
            create_path_input,
            create_pw1: String::new(),
            create_pw2: String::new(),
            unlock_pw: String::new(),
            entries,
            search: String::new(),
            selected_id,
            reveal_password: false,
            confirm_delete_id: None,
            modal: Modal::None,
            status: String::new(),
            error: String::new(),
            clip_clear_remaining: None,
            tick_counter: 0,
        };

        let focus_task = match screen {
            Screen::Unlocked => cosmic::widget::text_input::focus(search_id()),
            Screen::Locked => cosmic::widget::text_input::focus(master_pw_id()),
            Screen::Welcome => Task::none(),
        };
        (app, focus_task)
    }

    fn dbus_activation(&mut self, msg: cosmic::dbus_activation::Message) -> Task<Message> {
        let mut tasks = Vec::new();
        if msg.activation_token.is_none() {
            if let Some(id) = self.core.main_window_id() {
                tasks.push(cosmic::iced::window::gain_focus(id));
            }
        }
        match self.screen {
            Screen::Unlocked => tasks.push(cosmic::widget::text_input::focus(search_id())),
            Screen::Locked => tasks.push(cosmic::widget::text_input::focus(master_pw_id())),
            Screen::Welcome => {}
        }
        Task::batch(tasks)
    }

    fn header_start(&self) -> Vec<Element<'_, Message>> {
        let mut items = Vec::new();
        items.push(text("Pengy Secrets").size(15).into());
        if self.screen != Screen::Welcome {
            if let Some(name) = self.vault_path.file_name().and_then(|n| n.to_str()) {
                items.push(
                    container(text(name).size(11))
                        .padding([2, 8])
                        .class(cosmic::theme::Container::Custom(Box::new(modal::pill_style)))
                        .into(),
                );
            }
        }
        items
    }

    fn header_end(&self) -> Vec<Element<'_, Message>> {
        let mut items = Vec::new();
        if self.screen == Screen::Unlocked {
            items.push(
                button::suggested("+ Add")
                    .on_press(Message::OpenAddEntry)
                    .into(),
            );
            items.push(
                button::standard("Settings")
                    .on_press(Message::OpenSettings)
                    .into(),
            );
            items.push(
                button::destructive("Lock")
                    .on_press(Message::LockVault)
                    .into(),
            );
        } else {
            items.push(
                button::standard("Settings")
                    .on_press(Message::OpenSettings)
                    .into(),
            );
        }
        items
    }

    fn subscription(&self) -> Subscription<Message> {
        let timer = time::every(Duration::from_secs(1)).map(|_| Message::Tick);
        let keys = event::listen_with(|ev, _status, _id| match ev {
            Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                Some(Message::KeyEvent(key, modifiers))
            }
            _ => None,
        });
        Subscription::batch([timer, keys])
    }

    fn update(&mut self, msg: Message) -> Task<Message> {
        match msg {
            Message::CreatePathChanged(s) => {
                self.create_path_input = s;
                Task::none()
            }
            Message::CreatePw1Changed(s) => {
                self.create_pw1 = s;
                Task::none()
            }
            Message::CreatePw2Changed(s) => {
                self.create_pw2 = s;
                Task::none()
            }
            Message::BrowseCreateVault => {
                Task::perform(
                    async move {
                        let dialog = file_chooser::save::Dialog::new()
                            .title("Choose location for new KDBX4 vault".to_string())
                            .filter(FileFilter::new("KeePass Vault (*.kdbx)").glob("*.kdbx"));
                        match dialog.save_file().await {
                            Ok(resp) => resp.url().and_then(|u| u.to_file_path().ok()),
                            Err(_) => None,
                        }
                    },
                    |p| Action::App(Message::VaultFilePickedForCreate(p)),
                )
            }
            Message::BrowseOpenVault => Task::perform(
                async move {
                    let dialog = file_chooser::open::Dialog::new()
                        .title("Open existing KeePass (.kdbx) vault".to_string())
                        .filter(FileFilter::new("KeePass Vault (*.kdbx)").glob("*.kdbx"));
                    match dialog.open_file().await {
                        Ok(resp) => resp.url().to_file_path().ok(),
                        Err(_) => None,
                    }
                },
                |p| Action::App(Message::VaultFilePickedForOpen(p)),
            ),
            Message::VaultFilePickedForCreate(opt) => {
                if let Some(p) = opt {
                    self.create_path_input = p.display().to_string();
                    self.error.clear();
                }
                Task::none()
            }
            Message::VaultFilePickedForOpen(opt) => {
                if let Some(p) = opt {
                    self.vault_path = p.clone();
                    self.create_path_input = p.display().to_string();
                    self.cfg.vault_path = Some(p.display().to_string());
                    let _ = config::save(&self.cfg);
                    self.ensure_first_run_desktop_integration();
                    daemon::client_lock();
                    self.entries.clear();
                    self.unlock_pw.clear();
                    self.modal = Modal::None;
                    self.screen = Screen::Locked;
                    self.error.clear();
                    self.status = format!("Selected vault: {}", p.display());
                    return cosmic::widget::text_input::focus(master_pw_id());
                }
                Task::none()
            }
            Message::SwitchToWelcome => {
                self.modal = Modal::None;
                self.screen = Screen::Welcome;
                self.create_path_input = self.vault_path.display().to_string();
                self.error.clear();
                Task::none()
            }
            Message::CreateVaultSubmit => {
                self.error.clear();
                let raw_path = self.create_path_input.trim();
                if raw_path.is_empty() {
                    self.error = "Please choose a file path for your vault.".into();
                    return Task::none();
                }
                if self.create_pw1.len() < 8 {
                    self.error = "Master password should be at least 8 characters.".into();
                    return Task::none();
                }
                if self.create_pw1 != self.create_pw2 {
                    self.error = "Passwords do not match.".into();
                    return Task::none();
                }
                let mut path = PathBuf::from(raw_path);
                if path.extension().is_none() {
                    path.set_extension("kdbx");
                }
                match vault::create(&path, &self.create_pw1) {
                    Ok(_) => {
                        self.vault_path = path.clone();
                        self.cfg.vault_path = Some(path.display().to_string());
                        let _ = config::save(&self.cfg);
                        self.ensure_first_run_desktop_integration();
                        match daemon::client_unlock(&path, &self.create_pw1) {
                            Ok(entries) => {
                                self.entries = entries;
                                self.selected_id = None;
                                self.screen = Screen::Unlocked;
                                self.status = format!("Created vault at {}", path.display());
                            }
                            Err(e) => {
                                self.screen = Screen::Locked;
                                self.error = format!("Vault created, but daemon unlock failed: {e}");
                            }
                        }
                        self.create_pw1.clear();
                        self.create_pw2.clear();
                        cosmic::widget::text_input::focus(search_id())
                    }
                    Err(e) => {
                        self.error = e.to_string();
                        Task::none()
                    }
                }
            }
            Message::UnlockPwChanged(s) => {
                self.unlock_pw = s;
                Task::none()
            }
            Message::UnlockSubmit => {
                self.error.clear();
                if self.unlock_pw.is_empty() {
                    self.error = "Enter your master password.".into();
                    return Task::none();
                }
                match daemon::client_unlock(&self.vault_path, &self.unlock_pw) {
                    Ok(entries) => {
                        self.unlock_pw.clear();
                        self.entries = entries;
                        self.selected_id = self.entries.first().map(|e| e.id.clone());
                        self.reveal_password = false;
                        self.confirm_delete_id = None;
                        self.screen = Screen::Unlocked;
                        self.status = format!("Unlocked ({} entries)", self.entries.len());
                        cosmic::widget::text_input::focus(search_id())
                    }
                    Err(e) => {
                        self.error = e.to_string();
                        Task::none()
                    }
                }
            }
            Message::LockVault => {
                daemon::client_lock();
                self.entries.clear();
                self.selected_id = None;
                self.search.clear();
                self.reveal_password = false;
                self.confirm_delete_id = None;
                self.modal = Modal::None;
                self.screen = Screen::Locked;
                self.status = "Vault locked".into();
                cosmic::widget::text_input::focus(master_pw_id())
            }
            Message::SearchChanged(q) => {
                self.search = q;
                self.reveal_password = false;
                self.confirm_delete_id = None;
                let filtered = self.filtered_entries();
                if !filtered
                    .iter()
                    .any(|e| Some(&e.id) == self.selected_id.as_ref())
                {
                    self.selected_id = filtered.first().map(|e| e.id.clone());
                }
                Task::none()
            }
            Message::SelectEntry(id) => {
                if self.selected_id.as_deref() != Some(id.as_str()) {
                    self.selected_id = Some(id);
                    self.reveal_password = false;
                    self.confirm_delete_id = None;
                }
                Task::none()
            }
            Message::ToggleRevealPassword => {
                self.reveal_password = !self.reveal_password;
                daemon::client_touch();
                Task::none()
            }
            Message::CopyPassword(pw) => self.copy_secret("Copied password", pw),
            Message::CopyUsername(u) => self.copy_secret("Copied username", u),
            Message::CopyTotp(code) => self.copy_secret("Copied 2FA code", code),
            Message::CopyUrl(u) => {
                self.status = "Copied URL".into();
                clipboard::write(u)
            }
            Message::OpenAddEntry => {
                self.error.clear();
                self.confirm_delete_id = None;
                self.modal = Modal::EditEntry(EntryDraft::default());
                Task::none()
            }
            Message::OpenEditSelected => {
                self.error.clear();
                self.confirm_delete_id = None;
                if let Some(e) = self.selected_entry().cloned() {
                    self.modal = Modal::EditEntry(EntryDraft::from_entry(&e));
                }
                Task::none()
            }
            Message::DraftTitle(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.title = s;
                }
                Task::none()
            }
            Message::DraftUsername(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.username = s;
                }
                Task::none()
            }
            Message::DraftPassword(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.password = s;
                }
                Task::none()
            }
            Message::DraftToggleShowPassword => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.show_password = !d.show_password;
                }
                Task::none()
            }
            Message::DraftGeneratePassword => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.password = passgen::generate(24, true);
                    d.show_password = true;
                }
                Task::none()
            }
            Message::DraftUrl(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.url = s;
                }
                Task::none()
            }
            Message::DraftTotp(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.totp = s;
                }
                Task::none()
            }
            Message::DraftTags(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.tags = s;
                }
                Task::none()
            }
            Message::DraftNotes(s) => {
                if let Modal::EditEntry(d) = &mut self.modal {
                    d.notes = s;
                }
                Task::none()
            }
            Message::SaveDraft => {
                let entry = match &self.modal {
                    Modal::EditEntry(d) => d.to_entry(),
                    _ => return Task::none(),
                };
                if entry.title.is_empty() {
                    self.error = "Title is required.".into();
                    return Task::none();
                }
                let target_title = entry.title.clone();
                let target_id = entry.id.clone();
                match daemon::client_save_entry(&entry) {
                    Ok(entries) => {
                        self.entries = entries;
                        self.selected_id = self
                            .entries
                            .iter()
                            .find(|e| (!target_id.is_empty() && e.id == target_id) || e.title == target_title)
                            .map(|e| e.id.clone())
                            .or_else(|| self.entries.first().map(|e| e.id.clone()));
                        self.modal = Modal::None;
                        self.error.clear();
                        self.status = format!("Saved \"{target_title}\"");
                        Task::none()
                    }
                    Err(e) => {
                        self.error = e.to_string();
                        Task::none()
                    }
                }
            }
            Message::RequestDeleteSelected => {
                if let Some(id) = self.selected_id.clone() {
                    self.confirm_delete_id = Some(id);
                }
                Task::none()
            }
            Message::CancelDelete => {
                self.confirm_delete_id = None;
                Task::none()
            }
            Message::ConfirmDelete(id) => {
                self.confirm_delete_id = None;
                match daemon::client_delete_entry(&id) {
                    Ok(entries) => {
                        self.entries = entries;
                        self.selected_id = self.filtered_entries().first().map(|e| e.id.clone());
                        self.reveal_password = false;
                        self.status = "Deleted entry".into();
                    }
                    Err(e) => {
                        self.error = e.to_string();
                    }
                }
                Task::none()
            }
            Message::OpenSettings => {
                self.error.clear();
                self.modal = Modal::Settings;
                Task::none()
            }
            Message::CloseModal => {
                self.modal = Modal::None;
                self.error.clear();
                Task::none()
            }
            Message::SetIdleSecs(secs) => {
                self.cfg.idle_secs = secs;
                let _ = config::save(&self.cfg);
                self.status = format!("Auto-lock set to {}m", secs / 60);
                Task::none()
            }
            Message::SetClipClearSecs(secs) => {
                self.cfg.clipboard_clear_secs = secs;
                let _ = config::save(&self.cfg);
                self.status = if secs == 0 {
                    "Clipboard auto-clear disabled".into()
                } else {
                    format!("Clipboard auto-clear set to {secs}s")
                };
                Task::none()
            }
            Message::SetAutostart(enabled) => {
                self.cfg.autostart = enabled;
                let _ = config::save(&self.cfg);
                if let Ok(exe) = std::env::current_exe() {
                    let _ = config::set_autostart(&exe, enabled);
                }
                Task::none()
            }
            Message::SetBrowserBridge(enabled) => {
                self.cfg.browser_bridge = enabled;
                let _ = config::save(&self.cfg);
                self.status = if enabled {
                    "Waddle browser bridge enabled".into()
                } else {
                    "Waddle browser bridge disabled (restart daemon to apply)".into()
                };
                Task::none()
            }
            Message::SetHotkeyPreset(mods, key) => {
                self.cfg.hotkey_modifiers = mods;
                self.cfg.hotkey_key = key;
                let _ = config::save(&self.cfg);
                match config::install_cosmic_hotkey(&self.cfg) {
                    Ok(()) => {
                        self.status = format!(
                            "Global shortcut updated to {}",
                            config::hotkey_label(&self.cfg)
                        );
                    }
                    Err(e) => self.error = format!("Could not update COSMIC shortcut: {e}"),
                }
                Task::none()
            }
            Message::CopyBridgeToken => {
                daemon::ensure_daemon_running();
                if let Some(tok) = daemon::read_bridge_token() {
                    self.status = "Copied Waddle pairing token".into();
                    return clipboard::write(tok);
                }
                self.error = "Bridge token not available yet — unlock vault or start daemon.".into();
                Task::none()
            }
            Message::BrowseImportCsv => Task::perform(
                async move {
                    let dialog = file_chooser::open::Dialog::new()
                        .title("Import passwords from CSV".to_string())
                        .filter(FileFilter::new("CSV files (*.csv)").glob("*.csv"));
                    match dialog.open_file().await {
                        Ok(resp) => resp.url().to_file_path().ok(),
                        Err(_) => None,
                    }
                },
                |p| Action::App(Message::CsvFilePicked(p)),
            ),
            Message::CsvFilePicked(opt) => {
                if let Some(p) = opt {
                    match import::parse_csv_file(&p) {
                        Ok(parsed) => {
                            let (new_entries, duplicates) =
                                import::dedupe_against(parsed.entries, &self.entries);
                            let filename = p
                                .file_name()
                                .map(|n| n.to_string_lossy().to_string())
                                .unwrap_or_else(|| p.display().to_string());
                            self.error.clear();
                            self.modal = Modal::ImportCsv(ImportCsvState {
                                filename,
                                format: parsed.format,
                                new_entries,
                                duplicates,
                                skipped_empty: parsed.skipped_empty,
                            });
                        }
                        Err(e) => {
                            self.error = format!("Could not read CSV: {e:#}");
                        }
                    }
                }
                Task::none()
            }
            Message::ConfirmImportCsv => {
                let Modal::ImportCsv(state) = self.modal.clone() else {
                    return Task::none();
                };
                if state.new_entries.is_empty() {
                    self.modal = Modal::None;
                    return Task::none();
                }
                match daemon::client_import_entries(&state.new_entries) {
                    Ok((updated, imported, duplicates)) => {
                        self.entries = updated;
                        if self.selected_id.is_none() {
                            self.selected_id = self.entries.first().map(|e| e.id.clone());
                        }
                        self.modal = Modal::None;
                        self.error.clear();
                        let total_dupes = state.duplicates + duplicates;
                        self.status = format!(
                            "Imported {imported} from {} ({total_dupes} duplicates skipped) — remember to delete {}",
                            state.format.display_name(),
                            state.filename
                        );
                    }
                    Err(e) => {
                        self.error = format!("Import failed: {e:#}");
                    }
                }
                Task::none()
            }
            Message::Tick => {
                self.tick_counter = self.tick_counter.wrapping_add(1);
                // Check if daemon auto-locked in the background.
                if self.screen == Screen::Unlocked && self.tick_counter % 3 == 0 {
                    if let Some(st) = daemon::read_state_file() {
                        if !st.unlocked || !daemon::pid_alive(st.pid as i32) {
                            self.entries.clear();
                            self.selected_id = None;
                            self.modal = Modal::None;
                            self.screen = Screen::Locked;
                            self.status = format!("Locked ({})", st.reason);
                        }
                    }
                }
                if let Some(rem) = self.clip_clear_remaining {
                    if rem <= 1 {
                        self.clip_clear_remaining = None;
                        self.status = "Clipboard cleared".into();
                        return clipboard::write(String::new());
                    } else {
                        self.clip_clear_remaining = Some(rem - 1);
                    }
                }
                Task::none()
            }
            Message::KeyEvent(key, mods) => self.handle_key(key, mods),
        }
    }

    fn view(&self) -> Element<'_, Message> {
        let body: Element<'_, Message> = match &self.modal {
            Modal::EditEntry(draft) => self.view_edit_modal(draft),
            Modal::Settings => self.view_settings_modal(),
            Modal::ImportCsv(state) => self.view_import_modal(state),
            Modal::None => match self.screen {
                Screen::Welcome => self.view_welcome(),
                Screen::Locked => self.view_locked(),
                Screen::Unlocked => self.view_unlocked(),
            },
        };

        let mut root = column![body].height(Length::Fill).width(Length::Fill);

        // Footer status / hint bar
        let mut status_text = self.status.clone();
        if let Some(rem) = self.clip_clear_remaining {
            if !status_text.is_empty() {
                status_text.push_str(&format!(" · clears in {rem}s"));
            }
        }
        let footer = row![
            text(if !self.error.is_empty() {
                format!("Error: {}", self.error)
            } else if !status_text.is_empty() {
                status_text
            } else if self.screen == Screen::Unlocked {
                "↑/↓ select · Enter copy password · Ctrl+Shift+U copy user · Ctrl+N add · Ctrl+L lock".into()
            } else {
                format!("Global shortcut: {}", config::hotkey_label(&self.cfg))
            })
            .size(11)
            .width(Length::Fill),
        ]
        .padding([6, 14]);

        root = root.push(divider::horizontal::default()).push(footer);
        root.into()
    }
}

impl SecretsApp {
    fn ensure_first_run_desktop_integration(&self) {
        let _ = config::install_cosmic_hotkey(&self.cfg);
        let _ = config::ensure_cosmic_panel_applet();
        if self.cfg.autostart {
            if let Ok(exe) = std::env::current_exe() {
                let _ = config::set_autostart(&exe, true);
            }
        }
    }

    fn copy_secret(&mut self, label: &str, secret: String) -> Task<Message> {
        daemon::client_touch();
        self.status = label.to_string();
        if self.cfg.clipboard_clear_secs > 0 {
            self.clip_clear_remaining = Some(self.cfg.clipboard_clear_secs);
        }
        clipboard::write(secret)
    }

    fn filtered_entries(&self) -> Vec<&Entry> {
        let q = self.search.trim().to_ascii_lowercase();
        self.entries
            .iter()
            .filter(|e| {
                q.is_empty()
                    || e.title.to_ascii_lowercase().contains(&q)
                    || e.username.to_ascii_lowercase().contains(&q)
                    || e.url.to_ascii_lowercase().contains(&q)
                    || e.tags
                        .iter()
                        .any(|t| t.to_ascii_lowercase().contains(&q))
            })
            .collect()
    }

    fn selected_entry(&self) -> Option<&Entry> {
        let id = self.selected_id.as_deref()?;
        self.entries.iter().find(|e| e.id == id)
    }

    fn handle_key(&mut self, key: Key, mods: Modifiers) -> Task<Message> {
        if !matches!(self.modal, Modal::None) {
            if matches!(key, Key::Named(keyboard::key::Named::Escape)) {
                self.modal = Modal::None;
                self.error.clear();
            }
            return Task::none();
        }
        if self.screen != Screen::Unlocked {
            return Task::none();
        }

        if mods.control() {
            if let Key::Character(c) = &key {
                match c.to_ascii_lowercase().as_str() {
                    "n" => return self.update(Message::OpenAddEntry),
                    "l" => return self.update(Message::LockVault),
                    "u" if mods.shift() => {
                        if let Some(e) = self.selected_entry() {
                            return self.copy_secret("Copied username", e.username.clone());
                        }
                    }
                    _ => {}
                }
            }
            return Task::none();
        }

        match key {
            Key::Named(keyboard::key::Named::Escape) => {
                if !self.search.is_empty() {
                    self.search.clear();
                } else {
                    self.confirm_delete_id = None;
                }
                Task::none()
            }
            Key::Named(keyboard::key::Named::ArrowDown) => {
                let list = self.filtered_entries();
                if list.is_empty() {
                    return Task::none();
                }
                let cur = list
                    .iter()
                    .position(|e| Some(&e.id) == self.selected_id.as_ref())
                    .unwrap_or(0);
                let next = (cur + 1).min(list.len() - 1);
                self.selected_id = Some(list[next].id.clone());
                self.reveal_password = false;
                self.confirm_delete_id = None;
                Task::none()
            }
            Key::Named(keyboard::key::Named::ArrowUp) => {
                let list = self.filtered_entries();
                if list.is_empty() {
                    return Task::none();
                }
                let cur = list
                    .iter()
                    .position(|e| Some(&e.id) == self.selected_id.as_ref())
                    .unwrap_or(0);
                let prev = cur.saturating_sub(1);
                self.selected_id = Some(list[prev].id.clone());
                self.reveal_password = false;
                self.confirm_delete_id = None;
                Task::none()
            }
            Key::Named(keyboard::key::Named::Enter) => {
                if let Some(e) = self.selected_entry() {
                    return self.copy_secret("Copied password", e.password.clone());
                }
                Task::none()
            }
            _ => Task::none(),
        }
    }

    // --- Views ---------------------------------------------------------------

    fn view_welcome(&self) -> Element<'_, Message> {
        let card = container(
            column![
                text("Welcome to Pengy Secrets").size(22),
                text(
                    "Uses the standard KeePass KDBX4 (.kdbx) format so the exact same vault \
                     opens on your phone (KeePassium, Strongbox, KeePassDX) and KeePassXC \
                     over Syncthing, NAS, NFS, CIFS, or Google Drive."
                )
                .size(13),
                divider::horizontal::default(),
                text("Create a new vault").size(15),
                row![
                    text_input("Vault file path (.kdbx)", &self.create_path_input)
                        .on_input(Message::CreatePathChanged)
                        .width(Length::Fill),
                    button::standard("Browse…").on_press(Message::BrowseCreateVault),
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                text_input("Master password (min 8 chars)", &self.create_pw1)
                    .secure(true)
                    .on_input(Message::CreatePw1Changed),
                text_input("Confirm master password", &self.create_pw2)
                    .secure(true)
                    .on_input(Message::CreatePw2Changed)
                    .on_submit(Message::CreateVaultSubmit),
                row![
                    button::suggested("Create Vault").on_press(Message::CreateVaultSubmit),
                    Space::new().width(Length::Fill),
                    button::standard("Open Existing .kdbx…").on_press(Message::BrowseOpenVault),
                ]
                .spacing(10)
                .align_y(Alignment::Center),
            ]
            .spacing(12)
            .padding(24),
        )
        .max_width(540)
        .class(cosmic::theme::Container::Custom(Box::new(modal::card_style)));

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(20)
            .into()
    }

    fn view_locked(&self) -> Element<'_, Message> {
        let card = container(
            column![
                text("Unlock Vault").size(22),
                text(self.vault_path.display().to_string()).size(12),
                text_input("Master password", &self.unlock_pw)
                    .id(master_pw_id())
                    .secure(true)
                    .on_input(Message::UnlockPwChanged)
                    .on_submit(Message::UnlockSubmit),
                row![
                    button::suggested("Unlock")
                        .on_press(Message::UnlockSubmit)
                        .width(Length::Fill),
                ],
                divider::horizontal::default(),
                row![
                    button::text("Open different .kdbx…").on_press(Message::BrowseOpenVault),
                    Space::new().width(Length::Fill),
                    button::text("Create new vault…").on_press(Message::SwitchToWelcome),
                ]
                .spacing(8),
            ]
            .spacing(12)
            .padding(24),
        )
        .max_width(440)
        .class(cosmic::theme::Container::Custom(Box::new(modal::card_style)));

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(20)
            .into()
    }

    fn view_unlocked(&self) -> Element<'_, Message> {
        let filtered = self.filtered_entries();

        // Left pane: search + clean two-line list
        let mut list_col = column![].spacing(4);
        if filtered.is_empty() {
            list_col = list_col.push(
                container(
                    text(if self.entries.is_empty() {
                        "No entries yet.\nClick + Add to create one."
                    } else {
                        "No matching entries."
                    })
                    .size(13),
                )
                .padding(16),
            );
        } else {
            for e in &filtered {
                let is_selected = Some(&e.id) == self.selected_id.as_ref();
                let subtitle = if !e.username.is_empty() {
                    e.username.clone()
                } else if !e.url.is_empty() {
                    e.url.clone()
                } else {
                    "—".into()
                };
                let inner = column![
                    text(e.title.clone()).size(14),
                    text(subtitle).size(11),
                ]
                .spacing(2)
                .width(Length::Fill);

                let row_box = if is_selected {
                    container(inner)
                        .padding([8, 10])
                        .width(Length::Fill)
                        .class(cosmic::theme::Container::Custom(Box::new(
                            modal::selected_row_style,
                        )))
                } else {
                    container(inner).padding([8, 10]).width(Length::Fill)
                };

                list_col = list_col.push(
                    button::custom(row_box)
                        .width(Length::Fill)
                        .on_press(Message::SelectEntry(e.id.clone())),
                );
            }
        }

        let left_pane = container(
            column![
                text_input("Search title, user, URL, tag…", &self.search)
                    .id(search_id())
                    .on_input(Message::SearchChanged),
                text(format!("{} of {} entries", filtered.len(), self.entries.len())).size(11),
                scrollable(list_col).height(Length::Fill),
            ]
            .spacing(8)
            .padding(12),
        )
        .width(Length::Fixed(260.0))
        .height(Length::Fill);

        // Right pane: detail card
        let right_pane: Element<'_, Message> = if let Some(entry) = self.selected_entry() {
            self.view_detail_card(entry)
        } else if self.entries.is_empty() {
            container(
                column![
                    text("Your vault is empty").size(18),
                    text("Add a login manually or import a CSV export from LastPass, Bitwarden, Chrome, Firefox, 1Password, Apple Passwords, or KeePassXC.")
                        .size(13),
                    row![
                        button::suggested("+ Add Entry").on_press(Message::OpenAddEntry),
                        button::standard("Import CSV…").on_press(Message::BrowseImportCsv),
                    ]
                    .spacing(10),
                ]
                .spacing(12)
                .max_width(400)
                .align_x(Alignment::Center),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(24)
            .into()
        } else {
            container(
                column![
                    text("Select an entry").size(16),
                    text("Or press Ctrl+N to add a new login.").size(13),
                ]
                .spacing(6)
                .align_x(Alignment::Center),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into()
        };

        row![left_pane, right_pane]
            .height(Length::Fill)
            .width(Length::Fill)
            .into()
    }

    fn view_detail_card<'a>(&'a self, entry: &'a Entry) -> Element<'a, Message> {
        let confirming_delete = self.confirm_delete_id.as_deref() == Some(entry.id.as_str());

        let header = row![
            text(entry.title.clone()).size(20).width(Length::Fill),
            if confirming_delete {
                row![
                    button::destructive("Confirm Delete")
                        .on_press(Message::ConfirmDelete(entry.id.clone())),
                    button::standard("Cancel").on_press(Message::CancelDelete),
                ]
                .spacing(6)
            } else {
                row![
                    button::standard("Edit").on_press(Message::OpenEditSelected),
                    button::destructive("Delete").on_press(Message::RequestDeleteSelected),
                ]
                .spacing(6)
            }
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        let mut fields_col = column![header, divider::horizontal::default()].spacing(12);

        // Username
        fields_col = fields_col.push(
            column![
                text("Username").size(11),
                row![
                    text(if entry.username.is_empty() {
                        "—"
                    } else {
                        entry.username.as_str()
                    })
                    .size(14)
                    .width(Length::Fill),
                    button::standard("Copy")
                        .on_press(Message::CopyUsername(entry.username.clone())),
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(3),
        );

        // Password
        let pw_display = if self.reveal_password {
            entry.password.clone()
        } else {
            "•".repeat(entry.password.chars().count().clamp(8, 24))
        };
        fields_col = fields_col.push(
            column![
                text("Password").size(11),
                row![
                    text(pw_display).size(14).width(Length::Fill),
                    button::standard(if self.reveal_password { "Hide" } else { "Show" })
                        .on_press(Message::ToggleRevealPassword),
                    button::suggested("Copy")
                        .on_press(Message::CopyPassword(entry.password.clone())),
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(3),
        );

        // Live TOTP 2FA (when configured)
        if let Some(totp) = vault::current_totp(&entry.totp) {
            let formatted = if totp.code.len() == 6 {
                format!("{} {}", &totp.code[..3], &totp.code[3..])
            } else {
                totp.code.clone()
            };
            fields_col = fields_col.push(
                column![
                    text(format!("2FA Code (refreshes in {}s)", totp.remaining_secs)).size(11),
                    row![
                        text(formatted).size(18).width(Length::Fill),
                        button::standard("Copy").on_press(Message::CopyTotp(totp.code)),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                ]
                .spacing(3),
            );
        }

        // URL
        if !entry.url.is_empty() {
            fields_col = fields_col.push(
                column![
                    text("Website").size(11),
                    row![
                        text(entry.url.clone()).size(13).width(Length::Fill),
                        button::standard("Copy").on_press(Message::CopyUrl(entry.url.clone())),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                ]
                .spacing(3),
            );
        }

        // Tags
        if !entry.tags.is_empty() {
            let mut tag_row = row![].spacing(6);
            for t in &entry.tags {
                tag_row = tag_row.push(
                    container(text(t.clone()).size(11))
                        .padding([2, 8])
                        .class(cosmic::theme::Container::Custom(Box::new(modal::pill_style))),
                );
            }
            fields_col = fields_col.push(column![text("Tags").size(11), tag_row].spacing(4));
        }

        // Notes
        if !entry.notes.is_empty() {
            fields_col = fields_col.push(
                column![
                    text("Notes").size(11),
                    text(entry.notes.clone()).size(13),
                ]
                .spacing(4),
            );
        }

        let card = container(scrollable(fields_col.padding(20)))
            .width(Length::Fill)
            .height(Length::Fill)
            .class(cosmic::theme::Container::Custom(Box::new(modal::card_style)));

        container(card)
            .padding([12, 12, 12, 0])
            .width(Length::Fill)
            .height(Length::Fill)
            .into()
    }

    fn view_edit_modal<'a>(&'a self, draft: &'a EntryDraft) -> Element<'a, Message> {
        let heading = if draft.id.is_empty() {
            "New Entry"
        } else {
            "Edit Entry"
        };
        let fields = scrollable(
            column![
                text("Title").size(12),
                text_input("e.g. GitHub", &draft.title).on_input(Message::DraftTitle),
                text("Username / Email").size(12),
                text_input("user@example.com", &draft.username).on_input(Message::DraftUsername),
                text("Password").size(12),
                row![
                    text_input("Password", &draft.password)
                        .secure(!draft.show_password)
                        .on_input(Message::DraftPassword)
                        .width(Length::Fill),
                    button::standard(if draft.show_password { "Hide" } else { "Show" })
                        .on_press(Message::DraftToggleShowPassword),
                    button::standard("Generate").on_press(Message::DraftGeneratePassword),
                ]
                .spacing(6),
                text("Website URL (used for strict Waddle autofill)").size(12),
                text_input("https://github.com/login", &draft.url).on_input(Message::DraftUrl),
                text("2FA / TOTP Secret or otpauth:// URI (optional)").size(12),
                text_input("JBSWY3DPEHPK3PXP or otpauth://totp/...", &draft.totp)
                    .on_input(Message::DraftTotp),
                text("Tags (comma-separated)").size(12),
                text_input("work, dev, finance", &draft.tags).on_input(Message::DraftTags),
                text("Notes").size(12),
                text_input("Optional notes…", &draft.notes).on_input(Message::DraftNotes),
            ]
            .spacing(6)
            .padding([0, 4, 4, 0]),
        )
        .height(Length::Fill);

        let card = container(
            column![
                text(heading).size(18),
                divider::horizontal::default(),
                fields,
                divider::horizontal::default(),
                row![
                    button::standard("Cancel").on_press(Message::CloseModal),
                    Space::new().width(Length::Fill),
                    button::suggested("Save Entry").on_press(Message::SaveDraft),
                ]
                .spacing(10),
            ]
            .spacing(10)
            .padding(18),
        )
        .max_width(540)
        .height(Length::Fill)
        .class(cosmic::theme::Container::Custom(Box::new(modal::card_style)));

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(16)
            .into()
    }

    fn view_settings_modal(&self) -> Element<'_, Message> {
        let idle_btn = |label: &'static str, secs: u64| {
            if self.cfg.idle_secs == secs {
                button::suggested(label).on_press(Message::SetIdleSecs(secs))
            } else {
                button::standard(label).on_press(Message::SetIdleSecs(secs))
            }
        };
        let clip_btn = |label: &'static str, secs: u64| {
            if self.cfg.clipboard_clear_secs == secs {
                button::suggested(label).on_press(Message::SetClipClearSecs(secs))
            } else {
                button::standard(label).on_press(Message::SetClipClearSecs(secs))
            }
        };
        let hotkey_label = config::hotkey_label(&self.cfg);
        let hotkey_btn = |label: &'static str, mods: Vec<String>, key: &'static str| {
            let active = self.cfg.hotkey_modifiers == mods
                && self.cfg.hotkey_key.eq_ignore_ascii_case(key);
            let msg = Message::SetHotkeyPreset(mods, key.into());
            if active {
                button::suggested(label).on_press(msg)
            } else {
                button::standard(label).on_press(msg)
            }
        };

        let body = scrollable(
            column![
                text("Vault File (.kdbx)").size(13),
                text(self.vault_path.display().to_string()).size(11),
                row![
                    button::standard("Open Existing .kdbx…").on_press(Message::BrowseOpenVault),
                    button::standard("Create New Vault…").on_press(Message::SwitchToWelcome),
                ]
                .spacing(8),
                if self.screen == Screen::Unlocked {
                    row![
                        button::suggested("Import CSV…").on_press(Message::BrowseImportCsv),
                        text("LastPass, Bitwarden, Chrome, Firefox, 1Password, Apple, KeePassXC")
                            .size(11),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center)
                } else {
                    row![text("Unlock your vault to import passwords from a CSV file.").size(11)]
                },
                divider::horizontal::default(),
                row![
                    column![
                        text("Auto-lock after inactivity").size(13),
                        row![
                            idle_btn("1m", 60),
                            idle_btn("5m", 300),
                            idle_btn("15m", 900),
                            idle_btn("60m", 3600),
                        ]
                        .spacing(6),
                    ]
                    .spacing(4)
                    .width(Length::Fill),
                    column![
                        text("Auto-clear clipboard").size(13),
                        row![
                            clip_btn("30s", 30),
                            clip_btn("1m", 60),
                            clip_btn("2m", 120),
                            clip_btn("Off", 0),
                        ]
                        .spacing(6),
                    ]
                    .spacing(4)
                    .width(Length::Fill),
                ]
                .spacing(12),
                divider::horizontal::default(),
                row![
                    text("Start unlock daemon at login")
                        .size(13)
                        .width(Length::Fill),
                    toggler(self.cfg.autostart).on_toggle(Message::SetAutostart),
                ]
                .align_y(Alignment::Center),
                text(format!("Global COSMIC Shortcut: {hotkey_label}")).size(13),
                row![
                    hotkey_btn("Super + P", vec!["Super".into()], "p"),
                    hotkey_btn("Super + Shift + P", vec!["Super".into(), "Shift".into()], "p"),
                    hotkey_btn("Ctrl + Alt + P", vec!["Ctrl".into(), "Alt".into()], "p"),
                ]
                .spacing(6),
                divider::horizontal::default(),
                text("Waddle Browser Autofill Bridge").size(13),
                row![
                    text("Enable local authenticated bridge (127.0.0.1:17842)")
                        .size(12)
                        .width(Length::Fill),
                    toggler(self.cfg.browser_bridge).on_toggle(Message::SetBrowserBridge),
                ]
                .align_y(Alignment::Center),
                row![
                    button::suggested("Copy Waddle Pairing Token")
                        .on_press(Message::CopyBridgeToken),
                ],
            ]
            .spacing(8)
            .padding([0, 4, 4, 0]),
        )
        .height(Length::Fill);

        let card = container(
            column![
                row![
                    text("Settings").size(18).width(Length::Fill),
                    button::standard("Done").on_press(Message::CloseModal),
                ]
                .align_y(Alignment::Center),
                divider::horizontal::default(),
                body,
            ]
            .spacing(10)
            .padding(18),
        )
        .max_width(560)
        .height(Length::Fill)
        .class(cosmic::theme::Container::Custom(Box::new(modal::card_style)));

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(16)
            .into()
    }

    fn view_import_modal(&self, state: &ImportCsvState) -> Element<'_, Message> {
        let mut body_col = column![
            text(format!("File: {}", state.filename)).size(13),
            text(format!("Detected format: {}", state.format.display_name())).size(13),
            text(format!(
                "{} new entries to import · {} duplicates skipped{}",
                state.new_entries.len(),
                state.duplicates,
                if state.skipped_empty > 0 {
                    format!(" · {} empty rows skipped", state.skipped_empty)
                } else {
                    String::new()
                }
            ))
            .size(13),
        ]
        .spacing(8)
        .padding([0, 4, 4, 0]);

        if !state.new_entries.is_empty() {
            body_col = body_col
                .push(divider::horizontal::default())
                .push(text("Preview:").size(12));
            for entry in state.new_entries.iter().take(5) {
                let mut detail = String::new();
                if !entry.username.is_empty() {
                    detail.push_str(&entry.username);
                }
                if !entry.url.is_empty() {
                    if !detail.is_empty() {
                        detail.push_str(" · ");
                    }
                    let url_short: String = if entry.url.chars().count() > 56 {
                        format!("{}…", entry.url.chars().take(55).collect::<String>())
                    } else {
                        entry.url.clone()
                    };
                    detail.push_str(&url_short);
                }
                if !entry.totp.is_empty() {
                    detail.push_str(" · 2FA");
                }
                body_col = body_col.push(
                    column![
                        text(entry.title.clone()).size(13),
                        text(if detail.is_empty() {
                            "—".to_string()
                        } else {
                            detail
                        })
                        .size(11),
                    ]
                    .spacing(1),
                );
            }
            if state.new_entries.len() > 5 {
                body_col = body_col.push(
                    text(format!("… and {} more entries", state.new_entries.len() - 5)).size(11),
                );
            }
        }

        body_col = body_col
            .push(divider::horizontal::default())
            .push(
                text("Plaintext CSV files store passwords unencrypted. Delete the CSV file once you verify the import.")
                    .size(11),
            );

        let body = scrollable(body_col).height(Length::Fill);

        let import_btn = if state.new_entries.is_empty() {
            button::standard("Nothing New to Import")
        } else {
            button::suggested(format!("Import {} Entries", state.new_entries.len()))
                .on_press(Message::ConfirmImportCsv)
        };

        let card = container(
            column![
                row![
                    text("Import Passwords from CSV").size(18).width(Length::Fill),
                    button::standard("Cancel").on_press(Message::CloseModal),
                ]
                .align_y(Alignment::Center),
                divider::horizontal::default(),
                body,
                divider::horizontal::default(),
                row![
                    button::standard("Choose Different File…").on_press(Message::BrowseImportCsv),
                    Space::new().width(Length::Fill),
                    import_btn,
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(10)
            .padding(18),
        )
        .max_width(560)
        .height(Length::Fill)
        .class(cosmic::theme::Container::Custom(Box::new(modal::card_style)));

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(16)
            .into()
    }
}
