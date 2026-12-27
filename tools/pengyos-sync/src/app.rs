//! Libcosmic GUI for `pengyos-sync` (Macro Profiles, Publish/Subscribe Folders,
//! and Device Pairing over Syncthing).

use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::Duration;

use cosmic::iced::alignment::Horizontal;
use cosmic::iced::{Length, Subscription};
use cosmic::prelude::*;
use cosmic::widget::settings::{item, section};
use cosmic::widget::{self, button, column, container, icon, nav_bar, row, text};

use crate::api::{
    service_disable, service_enable, service_is_active, CurlTransport, PendingFolder, SyncClient,
    SyncSnapshot,
};
use crate::profiles::{
    default_home, find_profile, prepare_profile_dir, profile_path, share_folder_id, PROFILES,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Page {
    Profiles,
    Folders,
    Devices,
}

#[derive(Debug, Clone)]
pub enum Message {
    Refresh,
    Loaded(bool, Result<SyncSnapshot, String>),
    ToggleService(bool),
    ToggleProfile(String, bool),

    // Publish / Subscribe
    PublishPath(String),
    PublishLabel(String),
    PublishSubmit,
    SubscribeStart(PendingFolder),
    SubscribePath(String),
    SubscribeConfirm,
    SubscribeCancel,
    Unsubscribe(String),

    // Devices
    CopyMyId,
    PairId(String),
    PairName(String),
    PairSubmit,
    AcceptPendingDevice(String, String),
    UnpairDevice(String),

    Done(Result<String, String>),
}

pub struct App {
    core: cosmic::Core,
    nav: nav_bar::Model,
    page: Page,

    service_active: bool,
    snapshot: Option<SyncSnapshot>,
    busy: bool,

    publish_path: String,
    publish_label: String,
    subscribe_prompt: Option<(PendingFolder, String)>,

    pair_id: String,
    pair_name: String,

    error: Option<String>,
    note: Option<String>,
}

impl App {
    fn load(&self) -> Task<cosmic::Action<Message>> {
        cosmic::task::future(async move {
            let (active, res) = std::thread::spawn(|| {
                let active = service_is_active();
                let res = CurlTransport::discover(&default_home())
                    .and_then(|t| SyncClient::new(t).snapshot());
                (active, res)
            })
            .join()
            .unwrap_or((false, Err("background task crashed".into())));
            Message::Loaded(active, res)
        })
    }

    fn run_bg<F>(&mut self, f: F) -> Task<cosmic::Action<Message>>
    where
        F: FnOnce() -> Result<String, String> + Send + 'static,
    {
        self.busy = true;
        self.error = None;
        self.note = None;
        cosmic::task::future(async move {
            let r = std::thread::spawn(f)
                .join()
                .unwrap_or(Err("background task crashed".into()));
            Message::Done(r)
        })
    }
}

impl cosmic::Application for App {
    type Executor = cosmic::executor::Default;
    type Flags = ();
    type Message = Message;
    const APP_ID: &'static str = crate::APP_ID;

    fn core(&self) -> &cosmic::Core {
        &self.core
    }

    fn core_mut(&mut self) -> &mut cosmic::Core {
        &mut self.core
    }

    fn nav_model(&self) -> Option<&nav_bar::Model> {
        Some(&self.nav)
    }

    fn on_nav_select(&mut self, id: nav_bar::Id) -> Task<cosmic::Action<Message>> {
        self.nav.activate(id);
        if let Some(p) = self.nav.data::<Page>(id) {
            self.page = *p;
        }
        Task::none()
    }

    fn header_center(&self) -> Vec<Element<'_, Message>> {
        vec![text::heading("Sync").into()]
    }

    fn init(core: cosmic::Core, _flags: ()) -> (Self, Task<cosmic::Action<Message>>) {
        let mut nav = nav_bar::Model::default();
        nav.insert()
            .text("Profiles")
            .icon(icon::from_name("emblem-synchronizing-symbolic"))
            .data(Page::Profiles)
            .activate();
        nav.insert()
            .text("Folders")
            .icon(icon::from_name("folder-remote-symbolic"))
            .data(Page::Folders);
        nav.insert()
            .text("Devices")
            .icon(icon::from_name("computer-symbolic"))
            .data(Page::Devices);

        let mut app = App {
            core,
            nav,
            page: Page::Profiles,
            service_active: false,
            snapshot: None,
            busy: false,
            publish_path: "~/Personal".into(),
            publish_label: "Personal".into(),
            subscribe_prompt: None,
            pair_id: String::new(),
            pair_name: String::new(),
            error: None,
            note: None,
        };
        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("Sync".into(), id),
            None => Task::none(),
        };
        let load = app.load();
        (app, Task::batch([title, load]))
    }

    fn update(&mut self, msg: Message) -> Task<cosmic::Action<Message>> {
        match msg {
            Message::Refresh => {
                if !self.busy {
                    return self.load();
                }
            }
            Message::Loaded(active, res) => {
                self.service_active = active;
                match res {
                    Ok(snap) => {
                        self.snapshot = Some(snap);
                    }
                    Err(e) => {
                        self.snapshot = None;
                        if active {
                            self.error = Some(e);
                        }
                    }
                }
            }
            Message::ToggleService(enable) => {
                return self.run_bg(move || {
                    if enable {
                        service_enable()?;
                        // Give Syncthing a brief moment to bind its loopback API on first start.
                        std::thread::sleep(Duration::from_millis(800));
                        Ok("Sync service is running.".into())
                    } else {
                        service_disable()?;
                        Ok("Sync service stopped.".into())
                    }
                });
            }
            Message::ToggleProfile(id, enable) => {
                return self.run_bg(move || {
                    let prof = find_profile(&id).ok_or_else(|| format!("Unknown profile {id}"))?;
                    let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                    if enable {
                        let dir = profile_path(&default_home(), prof);
                        prepare_profile_dir(&dir, prof.stignore)?;
                        let snap = client.snapshot()?;
                        let peers: Vec<String> = snap.devices.iter().map(|d| d.id.clone()).collect();
                        client.upsert_folder(prof.folder_id, prof.name, &dir, &peers)?;
                        Ok(format!("Enabled {} sync.", prof.name))
                    } else {
                        client.remove_folder(prof.folder_id)?;
                        Ok(format!("Disabled {} sync (local files kept).", prof.name))
                    }
                });
            }
            Message::PublishPath(v) => self.publish_path = v,
            Message::PublishLabel(v) => self.publish_label = v,
            Message::PublishSubmit => {
                let raw_path = self.publish_path.trim().to_string();
                let raw_label = self.publish_label.trim().to_string();
                if raw_path.is_empty() {
                    self.error = Some("Enter a folder path to publish.".into());
                    return Task::none();
                }
                return self.run_bg(move || {
                    let path = expand_tilde(&raw_path);
                    std::fs::create_dir_all(&path)
                        .map_err(|e| format!("Could not create {}: {e}", path.display()))?;
                    let label = if raw_label.is_empty() {
                        path.file_name()
                            .and_then(|n| n.to_str())
                            .unwrap_or("Shared Folder")
                            .to_string()
                    } else {
                        raw_label
                    };
                    let fid = share_folder_id(&label);
                    let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                    let snap = client.snapshot()?;
                    let peers: Vec<String> = snap.devices.iter().map(|d| d.id.clone()).collect();
                    client.upsert_folder(&fid, &label, &path, &peers)?;
                    Ok(format!("Published {label} ({fid}) to paired devices."))
                });
            }
            Message::SubscribeStart(pf) => {
                let default_dest = format!("~/{}", pf.label);
                self.subscribe_prompt = Some((pf, default_dest));
                self.error = None;
            }
            Message::SubscribePath(p) => {
                if let Some((_, ref mut path)) = self.subscribe_prompt {
                    *path = p;
                }
            }
            Message::SubscribeCancel => self.subscribe_prompt = None,
            Message::SubscribeConfirm => {
                if let Some((pf, raw_path)) = self.subscribe_prompt.take() {
                    return self.run_bg(move || {
                        let path = expand_tilde(&raw_path);
                        std::fs::create_dir_all(&path)
                            .map_err(|e| format!("Could not create {}: {e}", path.display()))?;
                        let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                        client.upsert_folder(&pf.id, &pf.label, &path, &pf.offered_by)?;
                        Ok(format!("Subscribed to {} at {}.", pf.label, path.display()))
                    });
                }
            }
            Message::Unsubscribe(fid) => {
                return self.run_bg(move || {
                    let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                    client.remove_folder(&fid)?;
                    Ok(format!("Unsubscribed from {fid} (local files kept)."))
                });
            }
            Message::CopyMyId => {
                if let Some(ref snap) = self.snapshot {
                    if let Ok(mut child) = Command::new("wl-copy")
                        .stdin(Stdio::piped())
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .spawn()
                    {
                        if let Some(mut stdin) = child.stdin.take() {
                            let _ = std::io::Write::write_all(&mut stdin, snap.my_id.as_bytes());
                        }
                        let _ = child.wait();
                        self.note = Some("Copied this computer's Device ID to clipboard.".into());
                    }
                }
            }
            Message::PairId(v) => self.pair_id = v,
            Message::PairName(v) => self.pair_name = v,
            Message::PairSubmit => {
                let id = self.pair_id.trim().to_string();
                let name = self.pair_name.trim().to_string();
                if id.is_empty() {
                    self.error = Some("Paste the other computer's Device ID.".into());
                    return Task::none();
                }
                self.pair_id.clear();
                self.pair_name.clear();
                return self.run_bg(move || {
                    let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                    client.pair_device(&id, (!name.is_empty()).then_some(name.as_str()))?;
                    Ok(format!("Paired device {id}."))
                });
            }
            Message::AcceptPendingDevice(id, name) => {
                return self.run_bg(move || {
                    let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                    client.pair_device(&id, Some(&name))?;
                    Ok(format!("Accepted and paired {name}."))
                });
            }
            Message::UnpairDevice(id) => {
                return self.run_bg(move || {
                    let client = SyncClient::new(CurlTransport::discover(&default_home())?);
                    client.unpair_device(&id)?;
                    Ok("Device unpaired.".into())
                });
            }
            Message::Done(res) => {
                self.busy = false;
                match res {
                    Ok(msg) => self.note = Some(msg),
                    Err(e) => self.error = Some(e),
                }
                return self.load();
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut body: Vec<Element<'_, Message>> = Vec::new();
        if let Some(e) = &self.error {
            body.push(text::body(e.clone()).class(cosmic::theme::Text::Accent).into());
        }
        if let Some(n) = &self.note {
            body.push(text::body(n.clone()).into());
        }
        match self.page {
            Page::Profiles => body.extend(self.view_profiles()),
            Page::Folders => body.extend(self.view_folders()),
            Page::Devices => body.extend(self.view_devices()),
        }
        let content = column::with_children(body)
            .spacing(spacing.space_m)
            .max_width(720);
        container(widget::scrollable(content))
            .width(Length::Fill)
            .height(Length::Fill)
            .padding(spacing.space_m)
            .align_x(Horizontal::Center)
            .into()
    }

    fn subscription(&self) -> Subscription<Message> {
        cosmic::iced::time::every(Duration::from_secs(4)).map(|_| Message::Refresh)
    }
}

impl App {
    fn view_service_switch(&self) -> Element<'_, Message> {
        let (title, desc) = match (self.service_active, &self.snapshot) {
            (true, Some(s)) => {
                let online = s.devices.iter().filter(|d| d.connected).count();
                (
                    "PengyOS Sync is on".to_string(),
                    format!(
                        "Syncthing {} · {online}/{} paired devices online · {} active folder(s).",
                        s.version,
                        s.devices.len(),
                        s.folders.len()
                    ),
                )
            }
            (true, None) => (
                "Starting PengyOS Sync…".to_string(),
                "Waiting for the local Syncthing engine to come online.".to_string(),
            ),
            (false, _) => (
                "PengyOS Sync is off".to_string(),
                "Turn on to continuously sync profiles and shared folders across your PengyOS machines.".to_string(),
            ),
        };
        let toggle = widget::toggler(self.service_active);
        let toggle = if !self.busy {
            toggle.on_toggle(Message::ToggleService)
        } else {
            toggle
        };
        section()
            .add(item::builder(title).description(desc).control(toggle))
            .into()
    }

    fn view_profiles(&self) -> Vec<Element<'_, Message>> {
        let mut out = vec![self.view_service_switch()];
        let home = default_home();
        let mut sec = section().title("Sync Profiles");
        for p in PROFILES {
            let active = self
                .snapshot
                .as_ref()
                .and_then(|s| s.folders.iter().find(|f| f.id == p.folder_id));
            let is_on = active.is_some();
            let path_display = active
                .map(|f| f.path.clone())
                .unwrap_or_else(|| profile_path(&home, p).to_string_lossy().into_owned());
            let desc = match active {
                Some(f) => format!("{} — {} ({}, {} files)", p.summary, path_display, f.state, f.global_files),
                None => format!("{} ({})", p.summary, path_display),
            };
            let id = p.id.to_string();
            let toggle = widget::toggler(is_on);
            let toggle = if !self.busy && self.snapshot.is_some() {
                toggle.on_toggle(move |on| Message::ToggleProfile(id.clone(), on))
            } else {
                toggle
            };
            sec = sec.add(item::builder(p.name).description(desc).control(toggle));
        }
        out.push(sec.into());
        out
    }

    fn view_folders(&self) -> Vec<Element<'_, Message>> {
        let spacing = cosmic::theme::spacing();
        let mut out = Vec::new();

        if let Some((ref pf, ref dest)) = self.subscribe_prompt {
            let card = section().title(format!("Subscribe to {}", pf.label)).add(
                column::with_children([
                    text::body(format!("Folder ID: {}", pf.id)).into(),
                    widget::text_input("Local destination path", dest)
                        .on_input(Message::SubscribePath)
                        .on_submit(|_| Message::SubscribeConfirm)
                        .into(),
                    row::with_children([
                        button::suggested("Subscribe")
                            .on_press(Message::SubscribeConfirm)
                            .into(),
                        button::standard("Cancel")
                            .on_press(Message::SubscribeCancel)
                            .into(),
                    ])
                    .spacing(spacing.space_xs)
                    .into(),
                ])
                .spacing(spacing.space_xs),
            );
            out.push(card.into());
        }

        // Publish a folder
        let pub_sec = section().title("Publish a Folder").add(
            column::with_children([
                text::caption("Share any folder (like ~/Personal) with your paired PengyOS machines.").into(),
                row::with_children([
                    widget::text_input("Folder path (e.g. ~/Personal)", &self.publish_path)
                        .on_input(Message::PublishPath)
                        .width(Length::FillPortion(3))
                        .into(),
                    widget::text_input("Display label", &self.publish_label)
                        .on_input(Message::PublishLabel)
                        .width(Length::FillPortion(2))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([button::suggested("Publish Folder")
                    .on_press_maybe((!self.busy && self.snapshot.is_some()).then_some(Message::PublishSubmit))
                    .into()])
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        out.push(pub_sec.into());

        // Available to Subscribe (pending offers from peers)
        let mut sub_sec = section().title("Available to Subscribe");
        let pending = self
            .snapshot
            .as_ref()
            .map(|s| s.pending_folders.as_slice())
            .unwrap_or(&[]);
        if pending.is_empty() {
            sub_sec = sub_sec.add(text::caption(
                "No pending folder offers from paired devices right now.",
            ));
        } else {
            for pf in pending {
                sub_sec = sub_sec.add(
                    item::builder(pf.label.clone())
                        .description(format!("ID: {} · offered by {} device(s)", pf.id, pf.offered_by.len()))
                        .control(
                            button::suggested("Subscribe")
                                .on_press_maybe((!self.busy).then(|| Message::SubscribeStart(pf.clone()))),
                        ),
                );
            }
        }
        out.push(sub_sec.into());

        // Active shared folders (non-profile)
        let mut active_sec = section().title("Published & Subscribed Folders");
        let custom: Vec<_> = self
            .snapshot
            .as_ref()
            .map(|s| s.folders.iter().filter(|f| !f.is_profile).collect())
            .unwrap_or_default();
        if custom.is_empty() {
            active_sec = active_sec.add(text::caption("No custom shared folders yet."));
        } else {
            for f in custom {
                active_sec = active_sec.add(
                    item::builder(f.label.clone())
                        .description(format!("{} · {} ({} files)", f.path, f.state, f.global_files))
                        .control(
                            button::destructive("Unsubscribe")
                                .on_press_maybe((!self.busy).then(|| Message::Unsubscribe(f.id.clone()))),
                        ),
                );
            }
        }
        out.push(active_sec.into());
        out
    }

    fn view_devices(&self) -> Vec<Element<'_, Message>> {
        let spacing = cosmic::theme::spacing();
        let mut out = Vec::new();

        // This computer's ID
        let my_id = self
            .snapshot
            .as_ref()
            .map(|s| s.my_id.clone())
            .unwrap_or_else(|| "Turn on Sync first to generate a Device ID.".into());
        let me_sec = section().title("This Computer").add(
            column::with_children([
                text::caption("Share this Device ID with your other PengyOS machines to pair them.").into(),
                text::monotext(my_id).into(),
                row::with_children([button::standard("Copy Device ID")
                    .on_press_maybe(self.snapshot.is_some().then_some(Message::CopyMyId))
                    .into()])
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        out.push(me_sec.into());

        // Pending device requests
        let pending = self
            .snapshot
            .as_ref()
            .map(|s| s.pending_devices.as_slice())
            .unwrap_or(&[]);
        if !pending.is_empty() {
            let mut psec = section().title("Pending Pair Requests");
            for d in pending {
                psec = psec.add(
                    item::builder(d.name.clone())
                        .description(format!("{} ({})", d.id, d.address))
                        .control(
                            button::suggested("Accept & Pair").on_press_maybe(
                                (!self.busy)
                                    .then(|| Message::AcceptPendingDevice(d.id.clone(), d.name.clone())),
                            ),
                        ),
                );
            }
            out.push(psec.into());
        }

        // Pair a device
        let pair_sec = section().title("Pair a Device").add(
            column::with_children([
                widget::text_input("Paste Device ID (XXXXX-XXXXX-…)", &self.pair_id)
                    .on_input(Message::PairId)
                    .into(),
                widget::text_input("Friendly Name (e.g. behothinkpad, behoserver)", &self.pair_name)
                    .on_input(Message::PairName)
                    .on_submit(|_| Message::PairSubmit)
                    .into(),
                row::with_children([button::suggested("Pair Device")
                    .on_press_maybe(
                        (!self.busy && self.snapshot.is_some() && !self.pair_id.trim().is_empty())
                            .then_some(Message::PairSubmit),
                    )
                    .into()])
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        out.push(pair_sec.into());

        // Paired devices
        let mut dev_sec = section().title("Paired Devices");
        let devices = self
            .snapshot
            .as_ref()
            .map(|s| s.devices.as_slice())
            .unwrap_or(&[]);
        if devices.is_empty() {
            dev_sec = dev_sec.add(text::caption("No paired devices yet."));
        } else {
            for d in devices {
                let st = if d.connected {
                    format!("Online · {}", d.address)
                } else {
                    "Offline".into()
                };
                dev_sec = dev_sec.add(
                    item::builder(d.name.clone())
                        .description(format!("{st} · {}", d.id))
                        .control(
                            button::destructive("Unpair")
                                .on_press_maybe((!self.busy).then(|| Message::UnpairDevice(d.id.clone()))),
                        ),
                );
            }
        }
        out.push(dev_sec.into());
        out
    }
}

fn expand_tilde(s: &str) -> PathBuf {
    if let Some(rest) = s.strip_prefix("~/") {
        default_home().join(rest)
    } else if s == "~" {
        default_home()
    } else {
        PathBuf::from(s)
    }
}
