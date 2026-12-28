//! Unified "Remote Desktop" window (libcosmic):
//! - **Connect** tab: saved RDP & VNC connections (with `pengyos-secrets`
//!   integration), Quick Connect, LAN auto-discovery, and a live embedded
//!   RDP/VNC viewer with mouse, keyboard, wheel, and Ctrl+Alt+Del forwarding.
//! - **Share This Desktop** tab: the incoming `pengyos-remote` RDP server
//!   controls (on/off, addresses, certificate fingerprint, RDP password).

use std::path::PathBuf;
use std::time::Duration;

use cosmic::iced::alignment::Horizontal;
use cosmic::iced::keyboard::{self, key::Named, Key};
use cosmic::iced::mouse;
use cosmic::iced::widget::canvas::{self, Canvas, Geometry, Program};
use cosmic::iced::{Color, Event, Length, Point, Rectangle, Subscription};
use cosmic::prelude::*;
use cosmic::widget::settings::{item, section};
use cosmic::widget::{self, button, column, container, icon, image, nav_bar, row, text};

use crate::client::{ClientInput, ClientSession, MouseBtn, SessionState};
use crate::connections::{
    default_store_path, discover_lan_hosts, load_connections, lookup_secret, map_fit_coords,
    named_key_to_keysym, named_key_to_scancode, parse_target, remove_connection, save_connections,
    slug, upsert_connection, Connection, DiscoveredHost, Protocol,
};
use crate::{forget_argv, off_argv, on_argv, password_argv, password_problem, run, status, Status};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Page {
    Connect,
    Share,
}

#[derive(Debug, Clone)]
pub struct Flags {
    /// Optional saved connection name/id or `rdp://`/`vnc://` URI to open right away.
    pub initial_target: Option<String>,
}

impl Default for Flags {
    fn default() -> Self {
        Self {
            initial_target: None,
        }
    }
}

#[derive(Debug, Clone)]
pub enum Message {
    // --- Server (Share This Desktop) ---
    RefreshServer,
    ServerLoaded(Result<Status, String>),
    ToggleServer(bool),
    SetServerPassword(String),
    SetServerPasswordAgain(String),
    SaveServerPassword,
    ForgetConsent,
    ToggleLogs,
    ServerDone(Result<String, String>),

    // --- Client (Connect tab) ---
    QuickProtocol(Protocol),
    QuickHost(String),
    QuickUser(String),
    QuickPassword(String),
    QuickConnect,
    QuickSave,

    OpenEditorNew,
    OpenEditorFor(String),
    CancelEditor,
    EditName(String),
    EditProtocol(Protocol),
    EditHost(String),
    EditPort(String),
    EditUser(String),
    EditDomain(String),
    EditSecretKey(String),
    EditResolution(u16, u16),
    SaveEditor,

    DeleteConnection(String),
    ConnectSaved(String),
    ConnectPromptPassword(String),
    SubmitConnectPrompt,
    CancelConnectPrompt,

    ScanNetwork,
    NetworkScanned(Vec<DiscoveredHost>),
    ConnectDiscovered(DiscoveredHost),
    SaveDiscovered(DiscoveredHost),

    // --- Active remote viewer session ---
    ViewerTick,
    ViewerMouseMove(u16, u16),
    ViewerMouseButton(MouseBtn, bool, u16, u16),
    ViewerMouseWheel(i16, u16, u16),
    RawEvent(Event),
    SendCtrlAltDel,
    ReconnectSession,
    DisconnectSession,
}

#[derive(Clone, Debug)]
struct EditorForm {
    id: String,
    name: String,
    protocol: Protocol,
    host: String,
    port: String,
    username: String,
    domain: String,
    secret_key: String,
    width: u16,
    height: u16,
}

impl EditorForm {
    fn blank() -> Self {
        Self {
            id: String::new(),
            name: String::new(),
            protocol: Protocol::Rdp,
            host: String::new(),
            port: Protocol::Rdp.default_port().to_string(),
            username: String::new(),
            domain: String::new(),
            secret_key: String::new(),
            width: 1280,
            height: 800,
        }
    }

    fn from_conn(c: &Connection) -> Self {
        Self {
            id: c.id.clone(),
            name: c.name.clone(),
            protocol: c.protocol,
            host: c.host.clone(),
            port: c.port.to_string(),
            username: c.username.clone(),
            domain: c.domain.clone(),
            secret_key: c.secret_key.clone().unwrap_or_default(),
            width: c.width,
            height: c.height,
        }
    }
}

pub struct App {
    core: cosmic::Core,
    nav: nav_bar::Model,
    page: Page,

    // Share This Desktop (incoming RDP server)
    server_state: Option<Status>,
    server_password: String,
    server_password_again: String,
    server_busy: bool,
    show_logs: bool,

    // Connect (outgoing RDP/VNC client)
    store_path: PathBuf,
    connections: Vec<Connection>,
    discovered: Vec<DiscoveredHost>,
    scanning_lan: bool,

    quick_protocol: Protocol,
    quick_host: String,
    quick_user: String,
    quick_password: String,

    editor: Option<EditorForm>,
    /// Inline password prompt when connecting to a saved connection without a secret_key.
    password_prompt: Option<(Connection, String)>,

    // Active live session
    session: Option<ClientSession>,
    session_password: String,
    frame_seq: u64,
    frame_size: (u32, u32),
    frame_handle: Option<image::Handle>,
    session_state: SessionState,

    error: Option<String>,
    note: Option<String>,
}

impl App {
    fn load_server(&self) -> Task<cosmic::Action<Message>> {
        cosmic::task::future(async move {
            let r = std::thread::spawn(status)
                .join()
                .unwrap_or(Err("crashed".into()));
            Message::ServerLoaded(r)
        })
    }

    fn scan_lan_task(&mut self) -> Task<cosmic::Action<Message>> {
        self.scanning_lan = true;
        cosmic::task::future(async move {
            let found = std::thread::spawn(discover_lan_hosts)
                .join()
                .unwrap_or_default();
            Message::NetworkScanned(found)
        })
    }

    fn change_server(
        &mut self,
        argv: Vec<String>,
        stdin: Option<String>,
        ok: String,
    ) -> Task<cosmic::Action<Message>> {
        self.server_busy = true;
        self.error = None;
        self.note = None;
        cosmic::task::future(async move {
            let r = std::thread::spawn(move || run(&argv, stdin.as_deref()).map(|_| ok))
                .join()
                .unwrap_or(Err("crashed".into()));
            Message::ServerDone(r)
        })
    }

    fn persist_connections(&mut self) {
        if let Err(e) = save_connections(&self.store_path, &self.connections) {
            self.error = Some(e);
        }
    }

    fn start_session(&mut self, conn: Connection, password: String) {
        self.error = None;
        self.note = None;
        self.password_prompt = None;
        self.frame_seq = 0;
        self.frame_size = (conn.width as u32, conn.height as u32);
        self.frame_handle = None;
        self.session_password = password.clone();
        let sess = ClientSession::start(conn, password);
        self.session_state = sess.state();
        self.session = Some(sess);
    }

    fn try_connect_saved(&mut self, conn: Connection) {
        if let Some(ref key) = conn.secret_key {
            if !key.trim().is_empty() {
                match lookup_secret(key) {
                    Ok(pw) => {
                        self.start_session(conn, pw);
                        return;
                    }
                    Err(e) => {
                        self.error = Some(format!(
                            "Could not read password from Pengy Secrets ({key}): {e}"
                        ));
                        self.password_prompt = Some((conn, String::new()));
                        return;
                    }
                }
            }
        }
        // Prompt for password for RDP (almost always requires one); for VNC allow empty or prompt.
        self.password_prompt = Some((conn, String::new()));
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
        if self.session.is_some() {
            None
        } else {
            Some(&self.nav)
        }
    }

    fn on_nav_select(&mut self, id: nav_bar::Id) -> Task<cosmic::Action<Message>> {
        self.nav.activate(id);
        if let Some(p) = self.nav.data::<Page>(id) {
            self.page = *p;
        }
        Task::none()
    }

    fn header_center(&self) -> Vec<Element<'_, Message>> {
        if let Some(ref s) = self.session {
            let label = match &self.session_state {
                SessionState::Connected { label, .. } => label.clone(),
                SessionState::Connecting(msg) => msg.clone(),
                SessionState::Disconnected(_) => format!(
                    "{} · {} (Disconnected)",
                    s.connection.protocol.label(),
                    s.connection.name
                ),
            };
            vec![text::heading(label).into()]
        } else {
            vec![text::heading("Remote Desktop").into()]
        }
    }

    fn header_end(&self) -> Vec<Element<'_, Message>> {
        if self.session.is_some() {
            vec![
                button::standard("Ctrl+Alt+Del")
                    .on_press(Message::SendCtrlAltDel)
                    .into(),
                button::destructive("Disconnect")
                    .on_press(Message::DisconnectSession)
                    .into(),
            ]
        } else {
            vec![]
        }
    }

    fn init(core: cosmic::Core, flags: Flags) -> (Self, Task<cosmic::Action<Message>>) {
        let mut nav = nav_bar::Model::default();
        nav.insert()
            .text("Connect")
            .icon(icon::from_name("network-workgroup-symbolic"))
            .data(Page::Connect)
            .activate();
        nav.insert()
            .text("Share This Desktop")
            .icon(icon::from_name("preferences-desktop-remote-desktop-symbolic"))
            .data(Page::Share);

        let store_path = default_store_path();
        let connections = load_connections(&store_path).unwrap_or_default();

        let mut app = App {
            core,
            nav,
            page: Page::Connect,
            server_state: None,
            server_password: String::new(),
            server_password_again: String::new(),
            server_busy: false,
            show_logs: false,
            store_path,
            connections,
            discovered: Vec::new(),
            scanning_lan: false,
            quick_protocol: Protocol::Rdp,
            quick_host: String::new(),
            quick_user: std::env::var("USER").unwrap_or_default(),
            quick_password: String::new(),
            editor: None,
            password_prompt: None,
            session: None,
            session_password: String::new(),
            frame_seq: 0,
            frame_size: (1280, 800),
            frame_handle: None,
            session_state: SessionState::Disconnected(None),
            error: None,
            note: None,
        };

        if let Some(target) = flags.initial_target {
            if let Some(saved) = crate::connections::find_connection(&app.connections, &target).cloned() {
                app.try_connect_saved(saved);
            } else if let Ok((proto, host, port, user)) = parse_target(&target, Protocol::Rdp) {
                let mut conn = Connection::new(host.clone(), proto, host);
                conn.port = port;
                if let Some(u) = user {
                    conn.username = u;
                }
                app.password_prompt = Some((conn, String::new()));
            } else {
                app.error = Some(format!("Could not find connection {target:?}."));
            }
        }

        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("Remote Desktop".into(), id),
            None => Task::none(),
        };
        let load = app.load_server();
        let scan = app.scan_lan_task();
        (app, Task::batch([title, load, scan]))
    }

    fn update(&mut self, msg: Message) -> Task<cosmic::Action<Message>> {
        match msg {
            // --- Incoming server ---
            Message::RefreshServer => {
                if !self.server_busy && self.session.is_none() {
                    return self.load_server();
                }
            }
            Message::ServerLoaded(Ok(s)) => self.server_state = Some(s),
            Message::ServerLoaded(Err(e)) => {
                if self.page == Page::Share {
                    self.error = Some(e);
                }
            }
            Message::ToggleServer(true) => {
                let first = !self.server_state.as_ref().is_some_and(|s| s.consent_saved);
                let ok = if first {
                    "Remote desktop is on. The first time someone connects, this screen asks you to allow it."
                } else {
                    "Remote desktop is on."
                };
                return self.change_server(on_argv(), None, ok.into());
            }
            Message::ToggleServer(false) => {
                return self.change_server(
                    off_argv(),
                    None,
                    "Remote desktop is off. Nobody can connect.".into(),
                );
            }
            Message::SetServerPassword(p) => self.server_password = p,
            Message::SetServerPasswordAgain(p) => self.server_password_again = p,
            Message::SaveServerPassword => {
                if let Some(p) = password_problem(&self.server_password, &self.server_password_again) {
                    self.error = Some(p);
                    return Task::none();
                }
                let pw = format!("{}\n", self.server_password);
                self.server_password.clear();
                self.server_password_again.clear();
                let ok = "The RDP password is set. Use it, with your user name, from the other computer.";
                return self.change_server(password_argv(), Some(pw), ok.into());
            }
            Message::ForgetConsent => {
                return self.change_server(
                    forget_argv(),
                    None,
                    "The next connection asks you again.".into(),
                );
            }
            Message::ToggleLogs => self.show_logs = !self.show_logs,
            Message::ServerDone(r) => {
                self.server_busy = false;
                match r {
                    Ok(said) => self.note = Some(said),
                    Err(e) => self.error = Some(e),
                }
                return self.load_server();
            }

            // --- Quick connect ---
            Message::QuickProtocol(p) => self.quick_protocol = p,
            Message::QuickHost(h) => self.quick_host = h,
            Message::QuickUser(u) => self.quick_user = u,
            Message::QuickPassword(p) => self.quick_password = p,
            Message::QuickConnect => {
                match parse_target(&self.quick_host, self.quick_protocol) {
                    Ok((proto, host, port, uri_user)) => {
                        let mut conn = Connection::new(host.clone(), proto, host);
                        conn.port = port;
                        conn.username = uri_user.unwrap_or_else(|| self.quick_user.trim().to_string());
                        let pw = self.quick_password.clone();
                        self.start_session(conn, pw);
                    }
                    Err(e) => self.error = Some(e),
                }
            }
            Message::QuickSave => {
                match parse_target(&self.quick_host, self.quick_protocol) {
                    Ok((proto, host, port, uri_user)) => {
                        let mut conn = Connection::new(host.clone(), proto, host);
                        conn.port = port;
                        conn.username = uri_user.unwrap_or_else(|| self.quick_user.trim().to_string());
                        upsert_connection(&mut self.connections, conn.clone());
                        self.persist_connections();
                        self.note = Some(format!("Saved {} ({}).", conn.name, conn.protocol.label()));
                        self.error = None;
                    }
                    Err(e) => self.error = Some(e),
                }
            }

            // --- Saved connection editor ---
            Message::OpenEditorNew => {
                self.editor = Some(EditorForm::blank());
                self.error = None;
            }
            Message::OpenEditorFor(id) => {
                if let Some(c) = self.connections.iter().find(|c| c.id == id) {
                    self.editor = Some(EditorForm::from_conn(c));
                    self.error = None;
                }
            }
            Message::CancelEditor => self.editor = None,
            Message::EditName(v) => {
                if let Some(ed) = &mut self.editor {
                    ed.name = v;
                }
            }
            Message::EditProtocol(p) => {
                if let Some(ed) = &mut self.editor {
                    let was_default = ed.port == ed.protocol.default_port().to_string();
                    ed.protocol = p;
                    if was_default || ed.port.is_empty() {
                        ed.port = p.default_port().to_string();
                    }
                }
            }
            Message::EditHost(v) => {
                if let Some(ed) = &mut self.editor {
                    ed.host = v;
                }
            }
            Message::EditPort(v) => {
                if let Some(ed) = &mut self.editor {
                    ed.port = v;
                }
            }
            Message::EditUser(v) => {
                if let Some(ed) = &mut self.editor {
                    ed.username = v;
                }
            }
            Message::EditDomain(v) => {
                if let Some(ed) = &mut self.editor {
                    ed.domain = v;
                }
            }
            Message::EditSecretKey(v) => {
                if let Some(ed) = &mut self.editor {
                    ed.secret_key = v;
                }
            }
            Message::EditResolution(w, h) => {
                if let Some(ed) = &mut self.editor {
                    ed.width = w;
                    ed.height = h;
                }
            }
            Message::SaveEditor => {
                if let Some(ed) = self.editor.clone() {
                    let host = ed.host.trim().to_string();
                    if host.is_empty() {
                        self.error = Some("Enter a host name or IP address.".into());
                        return Task::none();
                    }
                    let port = match ed.port.trim().parse::<u16>() {
                        Ok(p) if p > 0 => p,
                        _ => {
                            self.error = Some("Enter a valid port number (1–65535).".into());
                            return Task::none();
                        }
                    };
                    let name = if ed.name.trim().is_empty() {
                        host.clone()
                    } else {
                        ed.name.trim().to_string()
                    };
                    let id = if ed.id.is_empty() { slug(&name) } else { ed.id };
                    let secret_key = (!ed.secret_key.trim().is_empty())
                        .then(|| ed.secret_key.trim().to_string());
                    let conn = Connection {
                        id,
                        name: name.clone(),
                        protocol: ed.protocol,
                        host,
                        port,
                        username: ed.username.trim().to_string(),
                        domain: ed.domain.trim().to_string(),
                        secret_key,
                        width: ed.width,
                        height: ed.height,
                        notes: String::new(),
                        last_connected: None,
                    };
                    upsert_connection(&mut self.connections, conn);
                    self.persist_connections();
                    self.editor = None;
                    self.error = None;
                    self.note = Some(format!("Saved {name}."));
                }
            }
            Message::DeleteConnection(id) => {
                if remove_connection(&mut self.connections, &id) {
                    self.persist_connections();
                    self.note = Some("Connection removed.".into());
                }
            }
            Message::ConnectSaved(id) => {
                if let Some(c) = self.connections.iter().find(|c| c.id == id).cloned() {
                    self.try_connect_saved(c);
                }
            }
            Message::ConnectPromptPassword(p) => {
                if let Some((_, ref mut pw)) = self.password_prompt {
                    *pw = p;
                }
            }
            Message::SubmitConnectPrompt => {
                if let Some((conn, pw)) = self.password_prompt.take() {
                    self.start_session(conn, pw);
                }
            }
            Message::CancelConnectPrompt => self.password_prompt = None,

            // --- LAN discovery ---
            Message::ScanNetwork => {
                if !self.scanning_lan {
                    return self.scan_lan_task();
                }
            }
            Message::NetworkScanned(hosts) => {
                self.scanning_lan = false;
                self.discovered = hosts;
            }
            Message::ConnectDiscovered(d) => {
                let mut conn = Connection::new(d.name, d.protocol, d.host);
                conn.port = d.port;
                conn.username = std::env::var("USER").unwrap_or_default();
                self.password_prompt = Some((conn, String::new()));
            }
            Message::SaveDiscovered(d) => {
                let mut conn = Connection::new(d.name.clone(), d.protocol, d.host);
                conn.port = d.port;
                conn.username = std::env::var("USER").unwrap_or_default();
                upsert_connection(&mut self.connections, conn);
                self.persist_connections();
                self.note = Some(format!("Saved {}.", d.name));
            }

            // --- Live viewer ---
            Message::ViewerTick => {
                if let Some(ref sess) = self.session {
                    self.session_state = sess.state();
                    if let Some(snap) = sess.frames.take_newer(self.frame_seq) {
                        self.frame_seq = snap.seq;
                        self.frame_size = (snap.width, snap.height);
                        self.frame_handle = Some(image::Handle::from_rgba(
                            snap.width,
                            snap.height,
                            snap.rgba,
                        ));
                    }
                }
            }
            Message::ViewerMouseMove(x, y) => {
                if let Some(ref sess) = self.session {
                    sess.send(ClientInput::MouseMove { x, y });
                }
            }
            Message::ViewerMouseButton(button, pressed, x, y) => {
                if let Some(ref sess) = self.session {
                    sess.send(ClientInput::MouseButton {
                        button,
                        pressed,
                        x,
                        y,
                    });
                }
            }
            Message::ViewerMouseWheel(dy, x, y) => {
                if let Some(ref sess) = self.session {
                    sess.send(ClientInput::MouseWheel { dy, x, y });
                }
            }
            Message::RawEvent(ev) => {
                if let Some(ref sess) = self.session {
                    match ev {
                        Event::Keyboard(keyboard::Event::KeyPressed { key, .. }) => {
                            if let Some(inp) = translate_key(&key, true) {
                                sess.send(inp);
                            }
                        }
                        Event::Keyboard(keyboard::Event::KeyReleased { key, .. }) => {
                            if let Some(inp) = translate_key(&key, false) {
                                sess.send(inp);
                            }
                        }
                        _ => {}
                    }
                }
            }
            Message::SendCtrlAltDel => {
                if let Some(ref sess) = self.session {
                    sess.send(ClientInput::SendCtrlAltDel);
                }
            }
            Message::ReconnectSession => {
                if let Some(old) = self.session.take() {
                    let conn = old.connection.clone();
                    let pw = self.session_password.clone();
                    drop(old);
                    self.start_session(conn, pw);
                }
            }
            Message::DisconnectSession => {
                if let Some(sess) = self.session.take() {
                    sess.disconnect();
                }
                self.frame_handle = None;
                self.session_password.clear();
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        if self.session.is_some() {
            return self.view_live_session();
        }
        let spacing = cosmic::theme::spacing();
        let mut body: Vec<Element<'_, Message>> = Vec::new();
        if let Some(e) = &self.error {
            body.push(text::body(e.clone()).class(cosmic::theme::Text::Accent).into());
        }
        if let Some(n) = &self.note {
            body.push(text::body(n.clone()).into());
        }
        match self.page {
            Page::Connect => body.extend(self.view_connect_page()),
            Page::Share => body.extend(self.view_share_page()),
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
        if self.session.is_some() {
            Subscription::batch([
                cosmic::iced::time::every(Duration::from_millis(25)).map(|_| Message::ViewerTick),
                cosmic::iced::event::listen().map(Message::RawEvent),
            ])
        } else {
            cosmic::iced::time::every(Duration::from_secs(5)).map(|_| Message::RefreshServer)
        }
    }
}

// ---------------------------------------------------------------------------
// Views
// ---------------------------------------------------------------------------

impl App {
    fn view_live_session(&self) -> Element<'_, Message> {
        match (&self.session_state, &self.frame_handle) {
            (SessionState::Disconnected(err), _) => {
                let msg = err
                    .as_deref()
                    .unwrap_or("The remote desktop session ended.");
                container(
                    column::with_children([
                        text::title3("Disconnected").into(),
                        text::body(msg.to_string()).into(),
                        row::with_children([
                            button::suggested("Reconnect")
                                .on_press(Message::ReconnectSession)
                                .into(),
                            button::standard("Back to Connections")
                                .on_press(Message::DisconnectSession)
                                .into(),
                        ])
                        .spacing(12)
                        .into(),
                    ])
                    .spacing(12)
                    .align_x(Horizontal::Center),
                )
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into()
            }
            (SessionState::Connecting(status), None) => container(
                column::with_children([
                    text::title3(status.clone()).into(),
                    button::standard("Cancel")
                        .on_press(Message::DisconnectSession)
                        .into(),
                ])
                .spacing(12)
                .align_x(Horizontal::Center),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into(),
            (_, Some(handle)) => {
                let (rw, rh) = self.frame_size;
                let overlay = Canvas::new(ViewportOverlay { rw, rh })
                    .width(Length::Fill)
                    .height(Length::Fill);
                let img = image(handle.clone())
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .content_fit(cosmic::iced::ContentFit::Contain);
                let stack = cosmic::iced::widget::stack![img, overlay]
                    .width(Length::Fill)
                    .height(Length::Fill);
                container(stack)
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .class(cosmic::theme::Container::custom(|_| container::Style {
                        background: Some(Color::BLACK.into()),
                        ..Default::default()
                    }))
                    .into()
            }
            (SessionState::Connected { label, .. }, None) => container(
                column::with_children([
                    text::title3(format!("Connected: {label}")).into(),
                    text::body("Waiting for first frame from remote screen…").into(),
                ])
                .spacing(10)
                .align_x(Horizontal::Center),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into(),
        }
    }

    fn view_connect_page(&self) -> Vec<Element<'_, Message>> {
        let spacing = cosmic::theme::spacing();
        let mut out: Vec<Element<'_, Message>> = Vec::new();

        // Password prompt modal card if connecting to a saved host without a secret_key
        if let Some((ref conn, ref pw)) = self.password_prompt {
            let prompt_card = section().title(format!(
                "Connect to {} ({})",
                conn.name,
                conn.protocol.label()
            ))
            .add(
                column::with_children([
                    text::body(format!(
                        "{}{}",
                        if conn.username.is_empty() {
                            String::new()
                        } else {
                            format!("{}@", conn.username)
                        },
                        conn.endpoint()
                    ))
                    .into(),
                    widget::secure_input("Password (leave blank if none)", pw.as_str(), None, true)
                        .on_input(Message::ConnectPromptPassword)
                        .on_submit(|_| Message::SubmitConnectPrompt)
                        .into(),
                    row::with_children([
                        button::suggested("Connect")
                            .on_press(Message::SubmitConnectPrompt)
                            .into(),
                        button::standard("Cancel")
                            .on_press(Message::CancelConnectPrompt)
                            .into(),
                    ])
                    .spacing(spacing.space_xs)
                    .into(),
                ])
                .spacing(spacing.space_xs),
            );
            out.push(prompt_card.into());
        }

        // Quick Connect section
        let rdp_btn = if self.quick_protocol == Protocol::Rdp {
            button::suggested("RDP")
        } else {
            button::standard("RDP")
        }
        .on_press(Message::QuickProtocol(Protocol::Rdp));
        let vnc_btn = if self.quick_protocol == Protocol::Vnc {
            button::suggested("VNC")
        } else {
            button::standard("VNC")
        }
        .on_press(Message::QuickProtocol(Protocol::Vnc));

        let quick = section().title("Quick Connect").add(
            column::with_children([
                row::with_children([
                    rdp_btn.into(),
                    vnc_btn.into(),
                    widget::text_input("host or IP (e.g. behopc.local or 10.0.0.5:5900)", &self.quick_host)
                        .on_input(Message::QuickHost)
                        .on_submit(|_| Message::QuickConnect)
                        .width(Length::Fill)
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([
                    widget::text_input("Username", &self.quick_user)
                        .on_input(Message::QuickUser)
                        .width(Length::FillPortion(2))
                        .into(),
                    widget::secure_input("Password", self.quick_password.as_str(), None, true)
                        .on_input(Message::QuickPassword)
                        .on_submit(|_| Message::QuickConnect)
                        .width(Length::FillPortion(3))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([
                    button::suggested("Connect")
                        .on_press_maybe((!self.quick_host.trim().is_empty()).then_some(Message::QuickConnect))
                        .into(),
                    button::standard("Save")
                        .on_press_maybe((!self.quick_host.trim().is_empty()).then_some(Message::QuickSave))
                        .into(),
                    button::standard("New Connection…")
                        .on_press(Message::OpenEditorNew)
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        out.push(quick.into());

        // Editor form (if open)
        if let Some(ref ed) = self.editor {
            let erdp = if ed.protocol == Protocol::Rdp {
                button::suggested("RDP")
            } else {
                button::standard("RDP")
            }
            .on_press(Message::EditProtocol(Protocol::Rdp));
            let evnc = if ed.protocol == Protocol::Vnc {
                button::suggested("VNC")
            } else {
                button::standard("VNC")
            }
            .on_press(Message::EditProtocol(Protocol::Vnc));

            let res_row = row::with_children([
                text::caption("Resolution:").into(),
                button::standard("1280×800")
                    .on_press(Message::EditResolution(1280, 800))
                    .into(),
                button::standard("1600×900")
                    .on_press(Message::EditResolution(1600, 900))
                    .into(),
                button::standard("1920×1080")
                    .on_press(Message::EditResolution(1920, 1080))
                    .into(),
                text::caption(format!("({}×{})", ed.width, ed.height)).into(),
            ])
            .spacing(spacing.space_xs);

            let editor_sec = section().title("Connection Details").add(
                column::with_children([
                    row::with_children([
                        erdp.into(),
                        evnc.into(),
                        widget::text_input("Display Name", &ed.name)
                            .on_input(Message::EditName)
                            .width(Length::Fill)
                            .into(),
                    ])
                    .spacing(spacing.space_xs)
                    .into(),
                    row::with_children([
                        widget::text_input("Host or IP", &ed.host)
                            .on_input(Message::EditHost)
                            .width(Length::FillPortion(3))
                            .into(),
                        widget::text_input("Port", &ed.port)
                            .on_input(Message::EditPort)
                            .width(Length::FillPortion(1))
                            .into(),
                    ])
                    .spacing(spacing.space_xs)
                    .into(),
                    row::with_children([
                        widget::text_input("Username", &ed.username)
                            .on_input(Message::EditUser)
                            .width(Length::FillPortion(2))
                            .into(),
                        widget::text_input("Domain (optional)", &ed.domain)
                            .on_input(Message::EditDomain)
                            .width(Length::FillPortion(2))
                            .into(),
                    ])
                    .spacing(spacing.space_xs)
                    .into(),
                    widget::text_input(
                        "Pengy Secrets entry name (optional — avoids typing password)",
                        &ed.secret_key,
                    )
                    .on_input(Message::EditSecretKey)
                    .into(),
                    res_row.into(),
                    row::with_children([
                        button::suggested("Save Connection")
                            .on_press(Message::SaveEditor)
                            .into(),
                        button::standard("Cancel")
                            .on_press(Message::CancelEditor)
                            .into(),
                    ])
                    .spacing(spacing.space_xs)
                    .into(),
                ])
                .spacing(spacing.space_xs),
            );
            out.push(editor_sec.into());
        }

        // Saved Connections section
        let mut saved_sec = section().title("Saved Connections");
        if self.connections.is_empty() {
            saved_sec = saved_sec.add(text::caption(
                "No saved connections yet. Use Quick Connect + Save or New Connection above.",
            ));
        } else {
            for c in &self.connections {
                let mut desc = format!("{} · {}", c.protocol.label(), c.endpoint());
                if !c.username.is_empty() {
                    desc.push_str(&format!(" · {}", c.username));
                }
                if let Some(ref sk) = c.secret_key {
                    desc.push_str(&format!(" · Secret: {sk}"));
                }
                let controls = row::with_children([
                    button::suggested("Connect")
                        .on_press(Message::ConnectSaved(c.id.clone()))
                        .into(),
                    button::standard("Edit")
                        .on_press(Message::OpenEditorFor(c.id.clone()))
                        .into(),
                    button::destructive("Delete")
                        .on_press(Message::DeleteConnection(c.id.clone()))
                        .into(),
                ])
                .spacing(spacing.space_xxs);
                saved_sec = saved_sec.add(
                    item::builder(c.name.clone())
                        .description(desc)
                        .control(controls),
                );
            }
        }
        out.push(saved_sec.into());

        // LAN Discovery section
        let mut lan_sec = section().title("On Your Network");
        let scan_label = if self.scanning_lan {
            "Scanning…"
        } else {
            "Scan Network"
        };
        lan_sec = lan_sec.add(
            item::builder("Discovered RDP & VNC hosts")
                .description("PengyOS desktops and VNC servers advertising over mDNS.")
                .control(
                    button::standard(scan_label)
                        .on_press_maybe((!self.scanning_lan).then_some(Message::ScanNetwork)),
                ),
        );
        for d in &self.discovered {
            let desc = format!("{} · {}:{}", d.protocol.label(), d.host, d.port);
            let controls = row::with_children([
                button::suggested("Connect")
                    .on_press(Message::ConnectDiscovered(d.clone()))
                    .into(),
                button::standard("Save")
                    .on_press(Message::SaveDiscovered(d.clone()))
                    .into(),
            ])
            .spacing(spacing.space_xxs);
            lan_sec = lan_sec.add(
                item::builder(d.name.clone())
                    .description(desc)
                    .control(controls),
            );
        }
        out.push(lan_sec.into());

        out
    }

    fn view_share_page(&self) -> Vec<Element<'_, Message>> {
        let mut out = vec![self.view_switch()];
        if let Some(s) = &self.server_state {
            out.push(self.view_server_connect(s));
        }
        out.push(self.view_server_password());
        out
    }

    fn view_switch(&self) -> Element<'_, Message> {
        let (title, about, on, can_turn_on) = match &self.server_state {
            None => ("Checking…".to_string(), String::new(), false, false),
            Some(s) => {
                let about = if !s.password_set {
                    "Set an RDP password below first.".to_string()
                } else if s.enabled {
                    "Other computers on your network can see this screen and use your mouse and keyboard, \
                     after giving your user name and the RDP password."
                        .to_string()
                } else {
                    "Turn it on to use this desktop from another computer: PengyOS Remote Desktop, \
                     Remote Desktop Connection on Windows, or Windows App on a Mac."
                        .to_string()
                };
                (s.headline(), about, s.enabled, s.password_set)
            }
        };
        let toggle = widget::toggler(on);
        let toggle = if !self.server_busy && (on || can_turn_on) {
            toggle.on_toggle(Message::ToggleServer)
        } else {
            toggle
        };
        section()
            .add(item::builder(title).description(about).control(toggle))
            .into()
    }

    fn view_server_connect<'a>(&'a self, s: &'a Status) -> Element<'a, Message> {
        let mut sec = section().title("Connecting to This Computer");
        sec = sec.add(item("Computer", text::body(s.connect_to().join("\n"))));
        sec = sec.add(item("User name", text::body(s.user.clone())));
        if let Some(fp) = s.fingerprint_lines() {
            sec = sec.add(
                column::with_children([
                    text::body("Certificate").into(),
                    text::caption(
                        "The other computer asks you to trust this one's certificate once. \
                         Its SHA-256 fingerprint should be:",
                    )
                    .into(),
                    text::monotext(fp).into(),
                ])
                .spacing(4),
            );
        }
        let ask: Element<'_, Message> = if s.consent_saved {
            item::builder("Permission")
                .description("You allowed sharing this screen. Connections no longer ask.")
                .control(
                    button::standard("Ask again")
                        .on_press_maybe((!self.server_busy).then_some(Message::ForgetConsent)),
                )
                .into()
        } else {
            text::caption("The first connection asks on this screen whether to allow it.").into()
        };
        sec = sec.add(ask);
        if s.enabled && !s.running() && !s.log.is_empty() {
            let label = if self.show_logs {
                "Hide diagnostics"
            } else {
                "Show diagnostics"
            };
            sec = sec.add(
                item::builder("Service status")
                    .description("Waiting for screen-sharing permission or a connection.")
                    .control(button::standard(label).on_press(Message::ToggleLogs)),
            );
            if self.show_logs {
                sec = sec.add(text::caption(s.log.join("\n")));
            }
        }
        sec.into()
    }

    fn view_server_password(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let set = self.server_state.as_ref().is_some_and(|s| s.password_set);
        let state = if set {
            "A password is set. Type a new one here to change it."
        } else {
            "Not set yet: nobody can connect until you set one."
        };
        let fields = column::with_children([
            text::body(state).into(),
            text::caption(
                "It is not your login password: it only opens remote desktop, so it can be one you are happy to type on another computer.",
            )
            .into(),
            widget::secure_input("New RDP password", self.server_password.as_str(), None, true)
                .on_input(Message::SetServerPassword)
                .into(),
            widget::secure_input("Again", self.server_password_again.as_str(), None, true)
                .on_input(Message::SetServerPasswordAgain)
                .on_submit(|_| Message::SaveServerPassword)
                .into(),
            row::with_children([button::standard("Set password")
                .on_press_maybe(
                    (!self.server_busy && !self.server_password.is_empty())
                        .then_some(Message::SaveServerPassword),
                )
                .into()])
            .into(),
        ])
        .spacing(spacing.space_xs);
        column::with_children([
            text::title4("RDP password").into(),
            container(fields).padding(spacing.space_s).into(),
        ])
        .spacing(spacing.space_xs)
        .into()
    }
}

// ---------------------------------------------------------------------------
// Interactive canvas overlay for exact mouse/wheel coordinate mapping
// ---------------------------------------------------------------------------

struct ViewportOverlay {
    rw: u32,
    rh: u32,
}

#[derive(Default)]
struct ViewportState {
    last_pos: Option<(u16, u16)>,
    last_sent: Option<std::time::Instant>,
}

impl Program<Message, cosmic::Theme, cosmic::Renderer> for ViewportOverlay {
    type State = ViewportState;

    fn update(
        &self,
        state: &mut Self::State,
        event: &Event,
        bounds: Rectangle,
        cursor: mouse::Cursor,
    ) -> Option<canvas::Action<Message>> {
        let pos: Point = cursor.position_in(bounds)?;
        let (rx, ry) = map_fit_coords(pos.x, pos.y, bounds.width, bounds.height, self.rw, self.rh)?;
        match event {
            Event::Mouse(mouse::Event::CursorMoved { .. }) => {
                let now = std::time::Instant::now();
                let due = state
                    .last_sent
                    .map(|t| now.duration_since(t) >= Duration::from_millis(16))
                    .unwrap_or(true);
                if state.last_pos != Some((rx, ry)) && due {
                    state.last_pos = Some((rx, ry));
                    state.last_sent = Some(now);
                    return Some(canvas::Action::publish(Message::ViewerMouseMove(rx, ry)));
                }
            }
            Event::Mouse(mouse::Event::ButtonPressed(btn)) => {
                let b = match btn {
                    mouse::Button::Left => MouseBtn::Left,
                    mouse::Button::Middle => MouseBtn::Middle,
                    mouse::Button::Right => MouseBtn::Right,
                    _ => return None,
                };
                return Some(canvas::Action::publish(Message::ViewerMouseButton(
                    b, true, rx, ry,
                )));
            }
            Event::Mouse(mouse::Event::ButtonReleased(btn)) => {
                let b = match btn {
                    mouse::Button::Left => MouseBtn::Left,
                    mouse::Button::Middle => MouseBtn::Middle,
                    mouse::Button::Right => MouseBtn::Right,
                    _ => return None,
                };
                return Some(canvas::Action::publish(Message::ViewerMouseButton(
                    b, false, rx, ry,
                )));
            }
            Event::Mouse(mouse::Event::WheelScrolled { delta }) => {
                let dy = match delta {
                    mouse::ScrollDelta::Lines { y, .. } => (*y * 120.0) as i16,
                    mouse::ScrollDelta::Pixels { y, .. } => (*y).clamp(-240.0, 240.0) as i16,
                };
                if dy != 0 {
                    return Some(canvas::Action::publish(Message::ViewerMouseWheel(
                        dy, rx, ry,
                    )));
                }
            }
            _ => {}
        }
        None
    }

    fn draw(
        &self,
        _state: &Self::State,
        _renderer: &cosmic::Renderer,
        _theme: &cosmic::Theme,
        _bounds: Rectangle,
        _cursor: mouse::Cursor,
    ) -> Vec<Geometry<cosmic::Renderer>> {
        vec![]
    }
}

fn translate_key(key: &Key, pressed: bool) -> Option<ClientInput> {
    match key {
        Key::Named(n) => {
            let name = match n {
                Named::Enter => "Enter",
                Named::Tab => "Tab",
                Named::Backspace => "Backspace",
                Named::Escape => "Escape",
                Named::Delete => "Delete",
                Named::Insert => "Insert",
                Named::Home => "Home",
                Named::End => "End",
                Named::PageUp => "PageUp",
                Named::PageDown => "PageDown",
                Named::ArrowLeft => "ArrowLeft",
                Named::ArrowUp => "ArrowUp",
                Named::ArrowRight => "ArrowRight",
                Named::ArrowDown => "ArrowDown",
                Named::Shift => "Shift",
                Named::Control => "Control",
                Named::Alt => "Alt",
                Named::Super => "Super",
                Named::F1 => "F1",
                Named::F2 => "F2",
                Named::F3 => "F3",
                Named::F4 => "F4",
                Named::F5 => "F5",
                Named::F6 => "F6",
                Named::F7 => "F7",
                Named::F8 => "F8",
                Named::F9 => "F9",
                Named::F10 => "F10",
                Named::F11 => "F11",
                Named::F12 => "F12",
                _ => return None,
            };
            Some(ClientInput::Key {
                scancode: named_key_to_scancode(name),
                keysym: named_key_to_keysym(name),
                ch: None,
                pressed,
            })
        }
        Key::Character(s) => {
            let ch = s.chars().next()?;
            Some(ClientInput::Key {
                scancode: None,
                keysym: Some(ch as u32),
                ch: Some(ch),
                pressed,
            })
        }
        Key::Unidentified => None,
    }
}
