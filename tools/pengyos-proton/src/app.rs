//! Libcosmic GUI for `pengyos-proton` (Prefixes, Runners, and Steam integration).

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use cosmic::dialog::file_chooser::{self, FileFilter};
use cosmic::iced::alignment::Horizontal;
use cosmic::iced::Length;
use cosmic::prelude::*;
use cosmic::widget::settings::{item, section};
use cosmic::widget::{self, button, column, container, icon, nav_bar, row, text};

use crate::prefixes::{
    build_launch_command, delete_prefix, export_desktop_shortcut, list_prefixes, prefix_root,
    save_prefix, slug, wineprefix_dir, Prefix,
};
use crate::runners::{
    default_data_dir, default_home, ensure_umu_run, fetch_available_ge_proton, install_runner,
    install_runner_to_steam, installed_runners, remove_runner, remove_runner_from_steam,
    runners_dir, steam_targets, InstalledRunner, ReleaseInfo, SteamTarget,
};

#[derive(Debug, Clone, Default)]
pub struct Flags {
    pub pending_exe: Option<PathBuf>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Page {
    Prefixes,
    Runners,
    Steam,
}

#[derive(Debug, Clone)]
pub enum Message {
    // Prefixes
    NewPrefixName(String),
    NewPrefixGameId(String),
    CreatePrefix,
    DeletePrefix(String),
    ToggleDgpu(String, bool),
    ToggleGameMode(String, bool),
    SetRunner(String, usize),
    EnvInput(String, String),
    AddEnv(String),
    RemoveEnv(String, String),
    RunExeInput(String),
    ShortcutNameInput(String),
    BrowseExe(Option<String>),
    ExeChosen(Option<String>, Option<PathBuf>),
    RunInPrefix(String, String),
    StopPrefix(String),
    ExportShortcut(String, String),
    RunTool(String, String),
    OpenDriveC(String),

    // Runners
    FetchAvailable,
    AvailableLoaded(Result<Vec<ReleaseInfo>, String>),
    InstallRunner(ReleaseInfo),
    RemoveRunner(String),

    // Steam
    InstallToSteam(String, usize),
    RemoveFromSteam(String, usize),

    BgDone(Result<String, String>),
}

pub struct App {
    core: cosmic::Core,
    nav: nav_bar::Model,
    page: Page,

    prefixes: Vec<Prefix>,
    runners: Vec<InstalledRunner>,
    runner_names: Vec<String>,
    available: Vec<ReleaseInfo>,
    steam: Vec<SteamTarget>,

    new_name: String,
    new_game_id: String,
    run_exe_path: String,
    shortcut_name: String,
    env_inputs: BTreeMap<String, String>,

    busy: Option<String>,
    error: Option<String>,
    note: Option<String>,
}

impl App {
    fn reload(&mut self) {
        let data = default_data_dir();
        self.runners = installed_runners(&data);
        self.runner_names = self.runners.iter().map(|r| r.name.clone()).collect();
        self.prefixes = list_prefixes(&data);
        // If a prefix was created before any runner was downloaded, bind the
        // newest installed runner automatically so launching works out of the box.
        if let Some(default_runner) = self.runner_names.first() {
            for p in &mut self.prefixes {
                if p.runner.trim().is_empty() {
                    p.runner = default_runner.clone();
                    let _ = save_prefix(&data, p);
                }
            }
        }
        self.steam = steam_targets(&default_home());
    }

    fn run_bg<F>(&mut self, label: impl Into<String>, f: F) -> Task<cosmic::Action<Message>>
    where
        F: FnOnce() -> Result<String, String> + Send + 'static,
    {
        self.busy = Some(label.into());
        self.error = None;
        self.note = None;
        cosmic::task::future(async move {
            let r = std::thread::spawn(f)
                .join()
                .unwrap_or(Err("Background task crashed".into()));
            Message::BgDone(r)
        })
    }
}

impl cosmic::Application for App {
    type Executor = cosmic::executor::Default;
    type Flags = Flags;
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
        vec![text::heading("Proton & Windows Apps").into()]
    }

    fn init(core: cosmic::Core, flags: Flags) -> (Self, Task<cosmic::Action<Message>>) {
        let mut nav = nav_bar::Model::default();
        nav.insert()
            .text("Prefixes")
            .icon(icon::from_name("applications-games-symbolic"))
            .data(Page::Prefixes)
            .activate();
        nav.insert()
            .text("Runners")
            .icon(icon::from_name("folder-download-symbolic"))
            .data(Page::Runners);
        nav.insert()
            .text("Steam")
            .icon(icon::from_name("input-gaming-symbolic"))
            .data(Page::Steam);

        let mut app = App {
            core,
            nav,
            page: Page::Prefixes,
            prefixes: Vec::new(),
            runners: Vec::new(),
            runner_names: Vec::new(),
            available: Vec::new(),
            steam: Vec::new(),
            new_name: String::new(),
            new_game_id: "umu-0".into(),
            run_exe_path: flags
                .pending_exe
                .as_ref()
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default(),
            shortcut_name: flags
                .pending_exe
                .as_ref()
                .and_then(|p| p.file_stem())
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default(),
            env_inputs: BTreeMap::new(),
            busy: None,
            error: None,
            note: None,
        };
        app.reload();
        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("Proton & Windows Apps".into(), id),
            None => Task::none(),
        };
        (app, title)
    }

    fn update(&mut self, msg: Message) -> Task<cosmic::Action<Message>> {
        match msg {
            Message::NewPrefixName(v) => self.new_name = v,
            Message::NewPrefixGameId(v) => self.new_game_id = v,
            Message::CreatePrefix => {
                if self.new_name.trim().is_empty() {
                    self.error = Some("Enter a prefix name.".into());
                    return Task::none();
                }
                let runner = self
                    .runners
                    .first()
                    .map(|r| r.name.clone())
                    .unwrap_or_default();
                let id = slug(&self.new_name);
                let p = Prefix {
                    id,
                    name: self.new_name.trim().to_string(),
                    runner,
                    game_id: if self.new_game_id.trim().is_empty() {
                        "umu-0".into()
                    } else {
                        self.new_game_id.trim().to_string()
                    },
                    use_dgpu: false,
                    use_gamemode: true,
                    env: BTreeMap::new(),
                    programs: Vec::new(),
                };
                if let Err(e) = save_prefix(&default_data_dir(), &p) {
                    self.error = Some(e);
                } else {
                    self.new_name.clear();
                    self.note = Some(format!("Created prefix {}.", p.name));
                    self.error = None;
                    self.reload();
                }
            }
            Message::DeletePrefix(id) => {
                if let Err(e) = delete_prefix(&default_data_dir(), &id) {
                    self.error = Some(e);
                } else {
                    self.note = Some("Prefix deleted.".into());
                    self.reload();
                }
            }
            Message::ToggleDgpu(id, on) => {
                if let Some(mut p) = self.prefixes.iter().find(|x| x.id == id).cloned() {
                    p.use_dgpu = on;
                    let _ = save_prefix(&default_data_dir(), &p);
                    self.reload();
                }
            }
            Message::ToggleGameMode(id, on) => {
                if let Some(mut p) = self.prefixes.iter().find(|x| x.id == id).cloned() {
                    p.use_gamemode = on;
                    let _ = save_prefix(&default_data_dir(), &p);
                    self.reload();
                }
            }
            Message::SetRunner(id, idx) => {
                if let Some(name) = self.runner_names.get(idx).cloned() {
                    if let Some(mut p) = self.prefixes.iter().find(|x| x.id == id).cloned() {
                        p.runner = name;
                        let _ = save_prefix(&default_data_dir(), &p);
                        self.reload();
                    }
                }
            }
            Message::EnvInput(id, val) => {
                self.env_inputs.insert(id, val);
            }
            Message::AddEnv(id) => {
                let raw = self.env_inputs.get(&id).cloned().unwrap_or_default();
                let Some((k, v)) = raw.split_once('=') else {
                    self.error = Some("Enter an environment variable as KEY=VALUE.".into());
                    return Task::none();
                };
                let key = k.trim();
                if key.is_empty() || key.contains(char::is_whitespace) {
                    self.error = Some("Environment variable name cannot be empty or contain spaces.".into());
                    return Task::none();
                }
                let mut val = v.trim();
                if val.len() >= 2
                    && ((val.starts_with('"') && val.ends_with('"'))
                        || (val.starts_with('\'') && val.ends_with('\'')))
                {
                    val = &val[1..val.len() - 1];
                }
                if let Some(mut p) = self.prefixes.iter().find(|x| x.id == id).cloned() {
                    p.env.insert(key.to_string(), val.to_string());
                    if let Err(e) = save_prefix(&default_data_dir(), &p) {
                        self.error = Some(e);
                    } else {
                        self.env_inputs.remove(&id);
                        self.error = None;
                        self.note = Some(format!("Set {key} on {}.", p.name));
                        self.reload();
                    }
                }
            }
            Message::RemoveEnv(id, key) => {
                if let Some(mut p) = self.prefixes.iter().find(|x| x.id == id).cloned() {
                    p.env.remove(&key);
                    let _ = save_prefix(&default_data_dir(), &p);
                    self.note = Some(format!("Removed {key} from {}.", p.name));
                    self.reload();
                }
            }
            Message::RunExeInput(v) => {
                let prev_stem = PathBuf::from(self.run_exe_path.trim())
                    .file_stem()
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_default();
                let new_stem = PathBuf::from(v.trim())
                    .file_stem()
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_default();
                if self.shortcut_name.trim().is_empty() || self.shortcut_name == prev_stem {
                    self.shortcut_name = new_stem;
                }
                self.run_exe_path = v;
            }
            Message::ShortcutNameInput(v) => self.shortcut_name = v,
            Message::BrowseExe(launch_prefix) => {
                let filter = FileFilter::new("Windows executables & installers")
                    .glob("*.exe")
                    .glob("*.EXE")
                    .glob("*.msi")
                    .glob("*.MSI")
                    .glob("*.bat")
                    .glob("*.BAT");
                let dialog = file_chooser::open::Dialog::new()
                    .title("Choose a Windows .exe or .msi")
                    .filter(filter);
                return cosmic::task::future(async move {
                    let path = dialog
                        .open_file()
                        .await
                        .ok()
                        .and_then(|r| r.url().to_file_path().ok());
                    Message::ExeChosen(launch_prefix, path)
                });
            }
            Message::ExeChosen(launch_prefix, Some(path)) => {
                let s = path.to_string_lossy().into_owned();
                if let Some(stem) = path.file_stem() {
                    self.shortcut_name = stem.to_string_lossy().into_owned();
                }
                self.run_exe_path = s.clone();
                if let Some(id) = launch_prefix {
                    return self.update(Message::RunInPrefix(id, s));
                }
            }
            Message::ExeChosen(_, None) => {}
            Message::ExportShortcut(id, exe) => {
                let Some(prefix) = self.prefixes.iter().find(|x| x.id == id).cloned() else {
                    return Task::none();
                };
                if exe.trim().is_empty() {
                    self.error = Some("Choose an .exe file first.".into());
                    return Task::none();
                }
                let label = if !self.shortcut_name.trim().is_empty() {
                    self.shortcut_name.trim().to_string()
                } else {
                    PathBuf::from(exe.trim())
                        .file_stem()
                        .map(|s| s.to_string_lossy().into_owned())
                        .unwrap_or_else(|| prefix.name.clone())
                };
                match export_desktop_shortcut(&default_home(), &prefix, &label, exe.trim()) {
                    Ok(path) => {
                        self.error = None;
                        self.note = Some(format!(
                            "Added '{label}' to Applications ({}).",
                            path.display()
                        ));
                    }
                    Err(e) => self.error = Some(e),
                }
            }
            Message::StopPrefix(id) => {
                let Some(prefix) = self.prefixes.iter().find(|x| x.id == id).cloned() else {
                    return Task::none();
                };
                return self.run_bg(format!("Stopping {}…", prefix.name), move || {
                    let data = default_data_dir();
                    let pfx = wineprefix_dir(&data, &prefix.id);
                    let runner_name = if prefix.runner.trim().is_empty() {
                        installed_runners(&data)
                            .into_iter()
                            .next()
                            .map(|r| r.name)
                            .unwrap_or_default()
                    } else {
                        prefix.runner.clone()
                    };
                    let wineserver = runners_dir(&data)
                        .join(&runner_name)
                        .join("files/bin/wineserver");
                    if wineserver.is_file() {
                        let _ = Command::new(&wineserver)
                            .arg("-k")
                            .env("WINEPREFIX", &pfx)
                            .status();
                    }
                    Ok(format!("Stopped background Wine processes in {}.", prefix.name))
                });
            }
            Message::RunInPrefix(id, exe) | Message::RunTool(id, exe) => {
                let Some(prefix) = self.prefixes.iter().find(|x| x.id == id).cloned() else {
                    return Task::none();
                };
                if exe.trim().is_empty() {
                    self.error = Some("Enter a path to an .exe or .msi file first.".into());
                    return Task::none();
                }
                return self.run_bg(format!("Launching {exe} (first run initializes Proton/umu)…"), move || {
                    let data = default_data_dir();
                    let umu = ensure_umu_run(&data)?;
                    let mut cmd = build_launch_command(&data, &umu, &prefix, exe.trim(), &[])?;
                    let log_path = prefix_root(&data, &prefix.id).join("last-launch.log");
                    let _ = std::fs::create_dir_all(prefix_root(&data, &prefix.id));
                    if let Ok(log_file) = std::fs::File::create(&log_path) {
                        if let Ok(err_file) = log_file.try_clone() {
                            cmd.stdout(Stdio::from(log_file)).stderr(Stdio::from(err_file));
                        } else {
                            cmd.stdout(Stdio::null()).stderr(Stdio::null());
                        }
                    } else {
                        cmd.stdout(Stdio::null()).stderr(Stdio::null());
                    }
                    let mut child = cmd
                        .stdin(Stdio::null())
                        .spawn()
                        .map_err(|e| format!("Failed to launch {exe}: {e}"))?;
                    // Catch immediate failures (bad path, missing runtime, crash on startup).
                    std::thread::sleep(std::time::Duration::from_millis(1200));
                    if let Ok(Some(status)) = child.try_wait() {
                        if !status.success() {
                            let tail = std::fs::read_to_string(&log_path)
                                .unwrap_or_default()
                                .lines()
                                .rev()
                                .take(4)
                                .collect::<Vec<_>>()
                                .into_iter()
                                .rev()
                                .collect::<Vec<_>>()
                                .join(" | ");
                            return Err(format!(
                                "Exited with {status}. {tail} (see {})",
                                log_path.display()
                            ));
                        }
                    }
                    Ok(format!(
                        "Launched {exe} in {} (log: {}).",
                        prefix.name,
                        log_path.display()
                    ))
                });
            }
            Message::OpenDriveC(id) => {
                let dir = wineprefix_dir(&default_data_dir(), &id).join("drive_c");
                let _ = std::fs::create_dir_all(&dir);
                let _ = Command::new("xdg-open")
                    .arg(&dir)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn();
            }
            Message::FetchAvailable => {
                self.busy = Some("Checking GitHub for GE-Proton releases…".into());
                self.error = None;
                return cosmic::task::future(async move {
                    let r = std::thread::spawn(fetch_available_ge_proton)
                        .join()
                        .unwrap_or(Err("Background task crashed".into()));
                    Message::AvailableLoaded(r)
                });
            }
            Message::AvailableLoaded(res) => {
                self.busy = None;
                match res {
                    Ok(list) => self.available = list,
                    Err(e) => self.error = Some(e),
                }
            }
            Message::InstallRunner(rel) => {
                let tag = rel.tag.clone();
                return self.run_bg(format!("Downloading & verifying {tag}…"), move || {
                    let r = install_runner(&default_data_dir(), &rel)?;
                    Ok(format!("Installed {}.", r.name))
                });
            }
            Message::RemoveRunner(name) => {
                if let Err(e) = remove_runner(&default_data_dir(), &name) {
                    self.error = Some(e);
                } else {
                    self.note = Some(format!("Removed {name}."));
                    self.reload();
                }
            }
            Message::InstallToSteam(runner_name, steam_idx) => {
                let Some(runner) = self.runners.iter().find(|r| r.name == runner_name).cloned() else {
                    return Task::none();
                };
                let Some(target) = self.steam.get(steam_idx).cloned() else {
                    return Task::none();
                };
                return self.run_bg(format!("Adding {} to {}…", runner.name, target.label), move || {
                    install_runner_to_steam(&runner, &target)?;
                    Ok(format!(
                        "Added {} to {} (restart Steam to pick it in Compatibility).",
                        runner.name, target.label
                    ))
                });
            }
            Message::RemoveFromSteam(name, steam_idx) => {
                if let Some(target) = self.steam.get(steam_idx) {
                    let _ = remove_runner_from_steam(&name, target);
                    self.note = Some(format!("Removed {name} from {}.", target.label));
                    self.reload();
                }
            }
            Message::BgDone(res) => {
                self.busy = None;
                match res {
                    Ok(msg) => self.note = Some(msg),
                    Err(e) => self.error = Some(e),
                }
                self.reload();
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut body: Vec<Element<'_, Message>> = Vec::new();
        if let Some(b) = &self.busy {
            body.push(text::body(b.clone()).into());
        }
        if let Some(e) = &self.error {
            body.push(text::body(e.clone()).class(cosmic::theme::Text::Accent).into());
        } else if let Some(n) = &self.note {
            body.push(text::body(n.clone()).into());
        }
        match self.page {
            Page::Prefixes => body.extend(self.view_prefixes()),
            Page::Runners => body.extend(self.view_runners()),
            Page::Steam => body.extend(self.view_steam()),
        }
        let content = column::with_children(body)
            .spacing(spacing.space_m)
            .max_width(760);
        container(widget::scrollable(content))
            .width(Length::Fill)
            .height(Length::Fill)
            .padding(spacing.space_m)
            .align_x(Horizontal::Center)
            .into()
    }
}

impl App {
    fn view_prefixes(&self) -> Vec<Element<'_, Message>> {
        let spacing = cosmic::theme::spacing();
        let mut out = Vec::new();

        let create_sec = section().title("Create Windows Prefix").add(
            column::with_children([
                row::with_children([
                    widget::text_input("Prefix Name (e.g. Windows Apps, Mod Organizer)", &self.new_name)
                        .on_input(Message::NewPrefixName)
                        .width(Length::FillPortion(3))
                        .into(),
                    widget::text_input("UMU Game ID (default umu-0)", &self.new_game_id)
                        .on_input(Message::NewPrefixGameId)
                        .width(Length::FillPortion(1))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([button::suggested("Create Prefix")
                    .on_press_maybe((self.busy.is_none() && !self.new_name.trim().is_empty()).then_some(Message::CreatePrefix))
                    .into()])
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        out.push(create_sec.into());

        let exe_sec = section().title("Run .exe or .msi Installer").add(
            column::with_children([
                row::with_children([
                    widget::text_input(
                        "Path to .exe or .msi (or click Browse / Run .exe… on a prefix)",
                        &self.run_exe_path,
                    )
                    .on_input(Message::RunExeInput)
                    .width(Length::Fill)
                    .into(),
                    button::standard("Browse…")
                        .on_press_maybe(self.busy.is_none().then(|| Message::BrowseExe(None)))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                widget::text_input(
                    "Shortcut name (optional, for Add Shortcut — extracts .exe icon automatically)",
                    &self.shortcut_name,
                )
                .on_input(Message::ShortcutNameInput)
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        out.push(exe_sec.into());

        let mut list_sec = section().title("Prefixes");
        if self.prefixes.is_empty() {
            list_sec = list_sec.add(text::caption(
                "No prefixes yet. Install a GE-Proton runner in Runners, then create a prefix above.",
            ));
        } else {
            for p in &self.prefixes {
                let runner_lbl = if p.runner.is_empty() {
                    "No runner installed"
                } else {
                    p.runner.as_str()
                };
                let desc = format!("Runner: {runner_lbl} · GAMEID: {}", p.game_id);
                let has_exe = !self.run_exe_path.trim().is_empty();
                let run_label = if has_exe { "Run .exe" } else { "Run .exe…" };
                let run_msg = if has_exe {
                    Message::RunInPrefix(p.id.clone(), self.run_exe_path.clone())
                } else {
                    Message::BrowseExe(Some(p.id.clone()))
                };
                let mut row_btns: Vec<Element<'_, Message>> = vec![
                    button::suggested(run_label)
                        .on_press_maybe(self.busy.is_none().then_some(run_msg))
                        .into(),
                ];
                if has_exe {
                    row_btns.push(
                        button::standard("Add Shortcut")
                            .on_press_maybe(
                                self.busy
                                    .is_none()
                                    .then(|| Message::ExportShortcut(p.id.clone(), self.run_exe_path.clone())),
                            )
                            .into(),
                    );
                }
                row_btns.extend([
                    button::standard("Stop")
                        .on_press_maybe(self.busy.is_none().then(|| Message::StopPrefix(p.id.clone())))
                        .into(),
                    button::standard("winecfg")
                        .on_press_maybe(self.busy.is_none().then(|| Message::RunTool(p.id.clone(), "winecfg".into())))
                        .into(),
                    button::standard("C:\\")
                        .on_press(Message::OpenDriveC(p.id.clone()))
                        .into(),
                ]);
                list_sec = list_sec.add(
                    item::builder(p.name.clone())
                        .description(desc)
                        .control(
                            button::destructive("Delete")
                                .on_press_maybe(self.busy.is_none().then(|| Message::DeletePrefix(p.id.clone()))),
                        ),
                );
                list_sec = list_sec.add(row::with_children(row_btns).spacing(spacing.space_xs));
                let id_gpu = p.id.clone();
                let id_gm = p.id.clone();
                let id_runner = p.id.clone();
                if !self.runner_names.is_empty() {
                    let sel = self.runner_names.iter().position(|n| n == &p.runner);
                    list_sec = list_sec.add(
                        row::with_children([
                            text::caption("Runner:").into(),
                            widget::dropdown(&self.runner_names, sel, move |idx| {
                                Message::SetRunner(id_runner.clone(), idx)
                            })
                            .into(),
                        ])
                        .spacing(spacing.space_s),
                    );
                }
                list_sec = list_sec.add(
                    row::with_children([
                        text::caption("Hybrid dGPU (prime-run):").into(),
                        widget::toggler(p.use_dgpu)
                            .on_toggle(move |on| Message::ToggleDgpu(id_gpu.clone(), on))
                            .into(),
                        text::caption("GameMode:").into(),
                        widget::toggler(p.use_gamemode)
                            .on_toggle(move |on| Message::ToggleGameMode(id_gm.clone(), on))
                            .into(),
                    ])
                    .spacing(spacing.space_s),
                );

                for (k, v) in &p.env {
                    let id_rm = p.id.clone();
                    let k_rm = k.clone();
                    list_sec = list_sec.add(
                        row::with_children([
                            text::caption(format!("{k}={v}")).width(Length::Fill).into(),
                            button::standard("Remove")
                                .on_press_maybe(
                                    self.busy
                                        .is_none()
                                        .then(|| Message::RemoveEnv(id_rm, k_rm)),
                                )
                                .into(),
                        ])
                        .spacing(spacing.space_xs),
                    );
                }
                let id_env_in = p.id.clone();
                let id_env_add = p.id.clone();
                let env_draft = self.env_inputs.get(&p.id).map(String::as_str).unwrap_or("");
                list_sec = list_sec.add(
                    row::with_children([
                        widget::text_input(
                            "Add env (KEY=VALUE, e.g. DXVK_HUD=fps)",
                            env_draft,
                        )
                        .on_input(move |v| Message::EnvInput(id_env_in.clone(), v))
                        .on_submit(move |_| Message::AddEnv(id_env_add.clone()))
                        .width(Length::Fill)
                        .into(),
                        button::standard("Add Env")
                            .on_press_maybe(
                                (self.busy.is_none() && env_draft.contains('='))
                                    .then(|| Message::AddEnv(p.id.clone())),
                            )
                            .into(),
                    ])
                    .spacing(spacing.space_xs),
                );
            }
        }
        out.push(list_sec.into());
        out
    }

    fn view_runners(&self) -> Vec<Element<'_, Message>> {
        let mut inst_sec = section().title("Installed GE-Proton Runners");
        if self.runners.is_empty() {
            inst_sec = inst_sec.add(text::caption("No runners installed yet."));
        } else {
            for r in &self.runners {
                inst_sec = inst_sec.add(
                    item::builder(r.name.clone())
                        .description(r.path.display().to_string())
                        .control(
                            button::destructive("Remove")
                                .on_press_maybe(self.busy.is_none().then(|| Message::RemoveRunner(r.name.clone()))),
                        ),
                );
            }
        }

        let mut avail_sec = section().title("Available GE-Proton Releases (GitHub)");
        avail_sec = avail_sec.add(
            item::builder("GloriousEggroll/proton-ge-custom")
                .description("Verified against upstream SHA-512 checksums before unpacking.")
                .control(
                    button::standard("Refresh List")
                        .on_press_maybe(self.busy.is_none().then_some(Message::FetchAvailable)),
                ),
        );
        for rel in &self.available {
            let already = self.runners.iter().any(|r| r.name == rel.tag);
            let ctrl: Element<'_, Message> = if already {
                text::caption("Installed").into()
            } else {
                button::suggested(format!("Install ({} MB)", rel.size_bytes / 1_000_000))
                    .on_press_maybe(self.busy.is_none().then(|| Message::InstallRunner(rel.clone())))
                    .into()
            };
            avail_sec = avail_sec.add(item::builder(rel.tag.clone()).control(ctrl));
        }

        vec![inst_sec.into(), avail_sec.into()]
    }

    fn view_steam(&self) -> Vec<Element<'_, Message>> {
        let mut out = Vec::new();
        if self.steam.is_empty() {
            out.push(
                section()
                    .title("Steam Compatibility Tools")
                    .add(text::caption("No Steam installation detected on this computer yet."))
                    .into(),
            );
            return out;
        }
        for (idx, t) in self.steam.iter().enumerate() {
            let mut sec = section().title(t.label.clone());
            sec = sec.add(text::caption(t.compat_dir.display().to_string()));
            if self.runners.is_empty() {
                sec = sec.add(text::caption(
                    "Install a GE-Proton runner in the Runners tab first, then add it to Steam here.",
                ));
            } else {
                for r in &self.runners {
                    let in_steam = t.installed.iter().any(|n| n == &r.name);
                    let ctrl: Element<'_, Message> = if in_steam {
                        button::destructive("Remove from Steam")
                            .on_press_maybe(self.busy.is_none().then(|| Message::RemoveFromSteam(r.name.clone(), idx)))
                            .into()
                    } else {
                        button::suggested("Add to Steam")
                            .on_press_maybe(self.busy.is_none().then(|| Message::InstallToSteam(r.name.clone(), idx)))
                            .into()
                    };
                    sec = sec.add(item::builder(r.name.clone()).control(ctrl));
                }
            }
            out.push(sec.into());
        }
        out
    }
}
