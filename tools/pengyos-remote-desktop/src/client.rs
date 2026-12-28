//! Live native RDP (IronRDP) and VNC (RFB 3.8 / `vnc-rs`) client sessions.
//!
//! Each session runs on a dedicated background thread with its own Tokio
//! runtime so network I/O and frame decoding never block the libcosmic UI.
//! Decoded RGBA frames are published into a lock-light [`FrameSlot`] that the
//! UI polls at ~30-60 Hz.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use tokio::net::TcpStream;
use tokio::sync::mpsc;

use crate::connections::{Connection, Protocol};

/// Latest decoded RGBA framebuffer snapshot.
#[derive(Clone)]
pub struct FrameSnapshot {
    pub seq: u64,
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

/// Shared latest-frame slot between the session worker thread and the UI.
pub struct FrameSlot {
    seq: AtomicU64,
    latest: Mutex<Option<FrameSnapshot>>,
}

impl Default for FrameSlot {
    fn default() -> Self {
        Self::new()
    }
}

impl FrameSlot {
    pub fn new() -> Self {
        Self {
            seq: AtomicU64::new(0),
            latest: Mutex::new(None),
        }
    }

    pub fn publish(&self, width: u32, height: u32, rgba: Vec<u8>) {
        if width == 0 || height == 0 || rgba.len() != (width as usize) * (height as usize) * 4 {
            return;
        }
        let seq = self.seq.fetch_add(1, Ordering::Relaxed) + 1;
        if let Ok(mut guard) = self.latest.lock() {
            *guard = Some(FrameSnapshot {
                seq,
                width,
                height,
                rgba,
            });
        }
    }

    pub fn take_newer(&self, last_seq: u64) -> Option<FrameSnapshot> {
        let guard = self.latest.lock().ok()?;
        let snap = guard.as_ref()?;
        if snap.seq <= last_seq {
            return None;
        }
        Some(snap.clone())
    }
}

/// Shared status updates from the worker thread to the UI.
#[derive(Clone, Debug)]
pub enum SessionState {
    Connecting(String),
    Connected { width: u32, height: u32, label: String },
    Disconnected(Option<String>),
}

/// Input commands sent from the UI to the live remote desktop session.
#[derive(Clone, Debug)]
pub enum ClientInput {
    MouseMove { x: u16, y: u16 },
    MouseButton { button: MouseBtn, pressed: bool, x: u16, y: u16 },
    MouseWheel { dy: i16, x: u16, y: u16 },
    /// Keyboard event: `scancode` is `(code, extended)` for RDP, `keysym` for VNC,
    /// `ch` is optional Unicode character fallback for RDP.
    Key {
        scancode: Option<(u8, bool)>,
        keysym: Option<u32>,
        ch: Option<char>,
        pressed: bool,
    },
    SendCtrlAltDel,
    Disconnect,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MouseBtn {
    Left,
    Middle,
    Right,
}

/// Handle to a running RDP or VNC client session. Dropping disconnects cleanly.
pub struct ClientSession {
    pub connection: Connection,
    pub frames: Arc<FrameSlot>,
    state: Arc<Mutex<SessionState>>,
    tx: mpsc::UnboundedSender<ClientInput>,
}

impl ClientSession {
    pub fn start(connection: Connection, password: String) -> Self {
        let frames = Arc::new(FrameSlot::new());
        let state = Arc::new(Mutex::new(SessionState::Connecting(format!(
            "Connecting to {} ({})…",
            connection.endpoint(),
            connection.protocol.label()
        ))));
        let (tx, rx) = mpsc::unbounded_channel();

        let frames_bg = Arc::clone(&frames);
        let state_bg = Arc::clone(&state);
        let conn_bg = connection.clone();

        thread::spawn(move || {
            let rt = match tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .enable_all()
                .build()
            {
                Ok(rt) => rt,
                Err(e) => {
                    set_state(&state_bg, SessionState::Disconnected(Some(format!("Runtime error: {e}"))));
                    return;
                }
            };
            rt.block_on(async move {
                let res = match conn_bg.protocol {
                    Protocol::Rdp => run_rdp(&conn_bg, password, frames_bg, Arc::clone(&state_bg), rx).await,
                    Protocol::Vnc => run_vnc(&conn_bg, password, frames_bg, Arc::clone(&state_bg), rx).await,
                };
                match res {
                    Ok(()) => set_state(&state_bg, SessionState::Disconnected(None)),
                    Err(e) => set_state(&state_bg, SessionState::Disconnected(Some(e))),
                }
            });
        });

        Self {
            connection,
            frames,
            state,
            tx,
        }
    }

    pub fn send(&self, input: ClientInput) {
        let _ = self.tx.send(input);
    }

    pub fn state(&self) -> SessionState {
        self.state
            .lock()
            .map(|s| s.clone())
            .unwrap_or(SessionState::Disconnected(None))
    }

    pub fn disconnect(&self) {
        let _ = self.tx.send(ClientInput::Disconnect);
    }
}

impl Drop for ClientSession {
    fn drop(&mut self) {
        self.disconnect();
    }
}

fn set_state(slot: &Arc<Mutex<SessionState>>, st: SessionState) {
    if let Ok(mut g) = slot.lock() {
        *g = st;
    }
}

// ---------------------------------------------------------------------------
// VNC (RFB 3.8 via vnc-rs)
// ---------------------------------------------------------------------------

async fn run_vnc(
    conn: &Connection,
    password: String,
    frames: Arc<FrameSlot>,
    state: Arc<Mutex<SessionState>>,
    mut rx: mpsc::UnboundedReceiver<ClientInput>,
) -> Result<(), String> {
    use vnc::{
        ClientKeyEvent, ClientMouseEvent, PixelFormat, VncConnector, VncEncoding, VncEvent,
        X11Event,
    };

    let addr = conn.socket_addr();
    let tcp = TcpStream::connect(&addr)
        .await
        .map_err(|e| format!("Could not connect to {addr}: {e}"))?;

    let pw = password.clone();
    let mut connector = VncConnector::new(tcp)
        .set_auth_method(async move { Ok(pw) })
        .add_encoding(VncEncoding::Tight)
        .add_encoding(VncEncoding::Zrle)
        .add_encoding(VncEncoding::CopyRect)
        .add_encoding(VncEncoding::Raw)
        .add_encoding(VncEncoding::DesktopSizePseudo)
        .allow_shared(true)
        .set_pixel_format(PixelFormat::rgba());

    if !conn.username.is_empty() && !password.is_empty() {
        connector = connector.set_ard_credentials(conn.username.clone(), password);
    }

    let vnc = connector
        .build()
        .map_err(|e| format!("VNC setup failed: {e}"))?
        .try_start()
        .await
        .map_err(|e| format!("VNC handshake/auth failed: {e}"))?
        .finish()
        .map_err(|e| format!("VNC connection failed: {e}"))?;

    let mut width: u32 = conn.width as u32;
    let mut height: u32 = conn.height as u32;
    let mut fb: Vec<u8> = vec![0u8; (width as usize) * (height as usize) * 4];
    let mut buttons_mask: u8 = 0;

    set_state(
        &state,
        SessionState::Connected {
            width,
            height,
            label: format!("VNC · {}", conn.endpoint()),
        },
    );

    let _ = vnc.input(X11Event::FullRefresh).await;
    let mut refresh_tick = tokio::time::interval(std::time::Duration::from_millis(33));

    loop {
        tokio::select! {
            _ = refresh_tick.tick() => {
                if vnc.input(X11Event::Refresh).await.is_err() {
                    break;
                }
            }
            cmd = rx.recv() => {
                let Some(cmd) = cmd else { break; };
                match cmd {
                    ClientInput::Disconnect => {
                        let _ = vnc.close().await;
                        return Ok(());
                    }
                    ClientInput::MouseMove { x, y } => {
                        let _ = vnc.input(X11Event::PointerEvent(ClientMouseEvent {
                            position_x: x,
                            position_y: y,
                            bottons: buttons_mask,
                        })).await;
                    }
                    ClientInput::MouseButton { button, pressed, x, y } => {
                        let bit = match button {
                            MouseBtn::Left => 1 << 0,
                            MouseBtn::Middle => 1 << 1,
                            MouseBtn::Right => 1 << 2,
                        };
                        if pressed {
                            buttons_mask |= bit;
                        } else {
                            buttons_mask &= !bit;
                        }
                        let _ = vnc.input(X11Event::PointerEvent(ClientMouseEvent {
                            position_x: x,
                            position_y: y,
                            bottons: buttons_mask,
                        })).await;
                    }
                    ClientInput::MouseWheel { dy, x, y } => {
                        let bit = if dy > 0 { 1 << 3 } else { 1 << 4 };
                        let _ = vnc.input(X11Event::PointerEvent(ClientMouseEvent {
                            position_x: x,
                            position_y: y,
                            bottons: buttons_mask | bit,
                        })).await;
                        let _ = vnc.input(X11Event::PointerEvent(ClientMouseEvent {
                            position_x: x,
                            position_y: y,
                            bottons: buttons_mask,
                        })).await;
                    }
                    ClientInput::Key { keysym, ch, pressed, .. } => {
                        let sym = keysym.or_else(|| ch.map(|c| c as u32));
                        if let Some(keycode) = sym {
                            let _ = vnc.input(X11Event::KeyEvent(ClientKeyEvent {
                                keycode,
                                down: pressed,
                            })).await;
                        }
                    }
                    ClientInput::SendCtrlAltDel => {
                        for &(code, down) in &[
                            (0xffe3u32, true),
                            (0xffe9, true),
                            (0xffff, true),
                            (0xffff, false),
                            (0xffe9, false),
                            (0xffe3, false),
                        ] {
                            let _ = vnc.input(X11Event::KeyEvent(ClientKeyEvent { keycode: code, down })).await;
                        }
                    }
                }
            }
            ev = vnc.poll_event() => {
                match ev {
                    Ok(Some(VncEvent::SetResolution(screen))) => {
                        width = screen.width as u32;
                        height = screen.height as u32;
                        fb = vec![0u8; (width as usize) * (height as usize) * 4];
                        set_state(
                            &state,
                            SessionState::Connected {
                                width,
                                height,
                                label: format!("VNC · {} ({width}×{height})", conn.endpoint()),
                            },
                        );
                    }
                    Ok(Some(VncEvent::DesktopUpdate(upd))) => {
                        if let Some(layout) = upd.layout {
                            if layout.width as u32 != width || layout.height as u32 != height {
                                width = layout.width as u32;
                                height = layout.height as u32;
                                fb = vec![0u8; (width as usize) * (height as usize) * 4];
                                set_state(
                                    &state,
                                    SessionState::Connected {
                                        width,
                                        height,
                                        label: format!("VNC · {} ({width}×{height})", conn.endpoint()),
                                    },
                                );
                            }
                        }
                    }
                    Ok(Some(VncEvent::RawImage(rect, data))) => {
                        blit_rgba(&mut fb, width, height, rect.x as u32, rect.y as u32, rect.width as u32, rect.height as u32, &data);
                        frames.publish(width, height, fb.clone());
                    }
                    Ok(Some(VncEvent::Copy(dst, src))) => {
                        copy_rgba(&mut fb, width, height, src.x as u32, src.y as u32, dst.x as u32, dst.y as u32, dst.width as u32, dst.height as u32);
                        frames.publish(width, height, fb.clone());
                    }
                    Ok(Some(VncEvent::Error(e))) => {
                        return Err(format!("VNC error: {e}"));
                    }
                    Ok(Some(_)) => {}
                    Ok(None) => {
                        tokio::time::sleep(std::time::Duration::from_millis(4)).await;
                    }
                    Err(e) => {
                        return Err(format!("VNC disconnected: {e}"));
                    }
                }
            }
        }
    }
    Ok(())
}

fn blit_rgba(fb: &mut [u8], fw: u32, fh: u32, x: u32, y: u32, w: u32, h: u32, src: &[u8]) {
    if fw == 0 || fh == 0 || w == 0 || h == 0 {
        return;
    }
    let row_bytes = (w as usize) * 4;
    for row in 0..h {
        let dy = y + row;
        if dy >= fh {
            break;
        }
        let max_w = (fw.saturating_sub(x)).min(w) as usize;
        if max_w == 0 {
            continue;
        }
        let s_off = (row as usize) * row_bytes;
        let d_off = ((dy * fw + x) as usize) * 4;
        let n = max_w * 4;
        if s_off + n <= src.len() && d_off + n <= fb.len() {
            fb[d_off..d_off + n].copy_from_slice(&src[s_off..s_off + n]);
            // Ensure alpha channel is opaque so iced displays every pixel cleanly.
            for px in fb[d_off..d_off + n].chunks_exact_mut(4) {
                px[3] = 255;
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn copy_rgba(fb: &mut [u8], fw: u32, fh: u32, sx: u32, sy: u32, dx: u32, dy: u32, w: u32, h: u32) {
    if fw == 0 || fh == 0 || w == 0 || h == 0 {
        return;
    }
    let mut tmp = vec![0u8; (w as usize) * (h as usize) * 4];
    for row in 0..h {
        if sy + row >= fh {
            break;
        }
        let max_w = (fw.saturating_sub(sx)).min(w) as usize;
        let s_off = (((sy + row) * fw + sx) as usize) * 4;
        let t_off = (row as usize) * (w as usize) * 4;
        let n = max_w * 4;
        if s_off + n <= fb.len() && t_off + n <= tmp.len() {
            tmp[t_off..t_off + n].copy_from_slice(&fb[s_off..s_off + n]);
        }
    }
    blit_rgba(fb, fw, fh, dx, dy, w, h, &tmp);
}

// ---------------------------------------------------------------------------
// RDP (IronRDP 0.19 + ironrdp-tokio + ironrdp-tls rustls-ring)
// ---------------------------------------------------------------------------

struct NoopNetworkClient;

impl ironrdp_tokio::NetworkClient for NoopNetworkClient {
    async fn send(
        &mut self,
        _network_request: &ironrdp::connector::sspi::generator::NetworkRequest,
    ) -> ironrdp::connector::ConnectorResult<Vec<u8>> {
        Err(ironrdp::connector::general_err!(
            "External KDC/network auth not supported"
        ))
    }
}

async fn run_rdp(
    conn: &Connection,
    password: String,
    frames: Arc<FrameSlot>,
    state: Arc<Mutex<SessionState>>,
    mut rx: mpsc::UnboundedReceiver<ClientInput>,
) -> Result<(), String> {
    use ironrdp::connector::connection_activation::{
        ConnectionActivationSequence, ConnectionActivationState,
    };
    use ironrdp::connector::{self, ClientConnector, Config, Credentials, DesktopSize, Sequence as _, ServerName};
    use ironrdp::core::WriteBuf;
    use ironrdp::graphics::image_processing::PixelFormat;
    use ironrdp::input::{Database, MouseButton as RdpMouseButton, MousePosition, Operation, Scancode, WheelRotations};
    use ironrdp::pdu::gcc;
    use ironrdp::pdu::rdp::capability_sets::{BitmapCodecs, MajorPlatformType, RailSupportLevel};
    use ironrdp::pdu::rdp::client_info::{PerformanceFlags, TimezoneInfo};
    use ironrdp::session::image::DecodedImage;
    use ironrdp::session::{ActiveStageBuilder, ActiveStageOutput};
    use ironrdp_tokio::{FramedWrite as _, TokioFramed};

    let addr = conn.socket_addr();
    let tcp = TcpStream::connect(&addr)
        .await
        .map_err(|e| format!("Could not connect to {addr}: {e}"))?;
    let local_addr = tcp
        .local_addr()
        .map_err(|e| format!("Could not inspect local socket: {e}"))?;

    let req_w = conn.width.max(640);
    let req_h = conn.height.max(480);

    #[allow(deprecated)]
    let config = Config {
        desktop_size: DesktopSize {
            width: req_w,
            height: req_h,
        },
        monitor_layout: None,
        desktop_scale_factor: 100,
        desktop_physical_size: None,
        desktop_orientation: None,
        device_scale_factor: None,
        monitor_extended_layout: None,
        relative_mouse_input: false,
        enable_tls: true,
        enable_credssp: true,
        enable_standard_rdp_security: false,
        credentials: Credentials::UsernamePassword {
            username: conn.username.clone(),
            password,
        },
        domain: (!conn.domain.is_empty()).then(|| conn.domain.clone()),
        client_build: 0,
        client_name: "pengyos".into(),
        keyboard_type: gcc::KeyboardType(4), // IBM enhanced (101/102-key)
        keyboard_subtype: 0,
        keyboard_functional_keys_count: 12,
        keyboard_layout: 0x0000_0409,
        connection_type: gcc::ConnectionType::Lan,
        ime_file_name: String::new(),
        bitmap: Some(connector::BitmapConfig {
            lossy_compression: true,
            color_depth: 32,
            codecs: BitmapCodecs::default(),
            drawing_orders: false,
        }),
        dig_product_id: String::new(),
        client_dir: "C:\\Windows\\System32\\mstscax.dll".into(),
        alternate_shell: String::new(),
        work_dir: String::new(),
        remote_application_mode: false,
        rail_support_level: RailSupportLevel::empty(),
        platform: MajorPlatformType::UNIX,
        hardware_id: None,
        request_data: None,
        autologon: !conn.username.is_empty(),
        enable_audio_playback: false,
        enable_audio_capture: false,
        redirect_multiple_audio_devices: false,
        audio_playback_mode: Some(connector::AudioPlaybackMode::Disabled),
        performance_flags: PerformanceFlags::default(),
        license_cache: None,
        timezone_info: TimezoneInfo::default(),
        dynamic_time_zone: None,
        compression_type: None,
        enable_server_pointer: false,
        pointer_software_rendering: false,
        multitransport_flags: None,
        support_dyn_vc_gfx_protocol: false,
        rdp_version: gcc::RdpVersion::V5_PLUS,
    };

    let mut framed = TokioFramed::new(tcp);
    let mut connector = ClientConnector::new(config.clone(), local_addr);

    let should_upgrade = ironrdp_tokio::connect_begin(&mut framed, &mut connector)
        .await
        .map_err(|e| format!("RDP negotiation failed: {}", e.report()))?;

    let initial_stream = framed.into_inner_no_leftover();
    let (tls_stream, server_cert) = ironrdp_tls::upgrade(initial_stream, &conn.host)
        .await
        .map_err(|e| format!("RDP TLS handshake failed: {e}"))?;

    let server_public_key = ironrdp_tls::extract_tls_server_public_key(&server_cert)
        .ok_or_else(|| "Server TLS certificate missing public key".to_string())?
        .to_vec();

    let upgraded = ironrdp_tokio::mark_as_upgraded(should_upgrade, &mut connector);
    let mut framed = TokioFramed::new(tls_stream);
    let mut net_client = NoopNetworkClient;

    let outcome = ironrdp_tokio::connect_finalize(
        upgraded,
        connector,
        &mut framed,
        &mut net_client,
        ServerName::new(&conn.host),
        server_public_key,
        None,
    )
    .await
    .map_err(|e| format!("RDP authentication/setup failed: {}", e.report()))?;

    let conn_result = match outcome {
        connector::ConnectionOutcome::Connected(res) => res,
        connector::ConnectionOutcome::Redirected(_) => {
            return Err("Server requested an RDP session redirect (not yet supported).".into());
        }
    };

    let io_channel_id = conn_result.io_channel_id;
    let user_channel_id = conn_result.user_channel_id;
    let width = conn_result.desktop_size.width;
    let height = conn_result.desktop_size.height;
    let mut image = DecodedImage::new(PixelFormat::RgbA32, width, height);

    let mut active_stage = ActiveStageBuilder {
        static_channels: conn_result.static_channels,
        user_channel_id,
        io_channel_id,
        message_channel_id: conn_result.message_channel_id,
        share_id: conn_result.share_id,
        compression_type: conn_result.compression_type,
        enable_server_pointer: false,
        pointer_software_rendering: false,
    }
    .build();

    let mut input_db = Database::new();

    set_state(
        &state,
        SessionState::Connected {
            width: width as u32,
            height: height as u32,
            label: format!("RDP · {} ({width}×{height})", conn.endpoint()),
        },
    );

    // Nudge the remote pointer slightly on connect so an idle/sleeping Wayland
    // or Windows desktop wakes up and emits its first frame immediately.
    let wake_events = input_db.apply(vec![Operation::MouseMove(MousePosition { x: 1, y: 1 })]);
    if let Ok(outputs) = active_stage.process_fastpath_input(&mut image, &wake_events) {
        for out in outputs {
            if let ActiveStageOutput::ResponseFrame(frame) = out {
                let _ = framed.write_all(&frame).await;
            }
        }
    }

    let mut dirty = false;
    let mut publish_tick = tokio::time::interval(std::time::Duration::from_millis(33));
    publish_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

    loop {
        tokio::select! {
            _ = publish_tick.tick() => {
                if dirty {
                    dirty = false;
                    let mut buf = image.data().to_vec();
                    // Force opaque alpha so translucent Wayland surfaces (like COSMIC
                    // Applications) never bleed/flash through to the black backdrop.
                    for px in buf.chunks_exact_mut(4) {
                        px[3] = 255;
                    }
                    frames.publish(
                        image.width() as u32,
                        image.height() as u32,
                        buf,
                    );
                }
            }
            cmd = rx.recv() => {
                let Some(cmd) = cmd else { break; };
                let ops: Vec<Operation> = match cmd {
                    ClientInput::Disconnect => {
                        if let Ok(outputs) = active_stage.graceful_shutdown() {
                            for out in outputs {
                                if let ActiveStageOutput::ResponseFrame(frame) = out {
                                    let _ = framed.write_all(&frame).await;
                                }
                            }
                        }
                        return Ok(());
                    }
                    ClientInput::MouseMove { x, y } => {
                        vec![Operation::MouseMove(MousePosition { x, y })]
                    }
                    ClientInput::MouseButton { button, pressed, x, y } => {
                        let b = match button {
                            MouseBtn::Left => RdpMouseButton::Left,
                            MouseBtn::Middle => RdpMouseButton::Middle,
                            MouseBtn::Right => RdpMouseButton::Right,
                        };
                        vec![
                            Operation::MouseMove(MousePosition { x, y }),
                            if pressed {
                                Operation::MouseButtonPressed(b)
                            } else {
                                Operation::MouseButtonReleased(b)
                            },
                        ]
                    }
                    ClientInput::MouseWheel { dy, x, y } => {
                        vec![
                            Operation::MouseMove(MousePosition { x, y }),
                            Operation::WheelRotations(WheelRotations {
                                is_vertical: true,
                                rotation_units: dy,
                            }),
                        ]
                    }
                    ClientInput::Key { scancode, ch, pressed, .. } => {
                        if let Some((code, extended)) = scancode {
                            let sc = Scancode::from_u8(extended, code);
                            vec![if pressed {
                                Operation::KeyPressed(sc)
                            } else {
                                Operation::KeyReleased(sc)
                            }]
                        } else if let Some(c) = ch {
                            vec![if pressed {
                                Operation::UnicodeKeyPressed(c)
                            } else {
                                Operation::UnicodeKeyReleased(c)
                            }]
                        } else {
                            Vec::new()
                        }
                    }
                    ClientInput::SendCtrlAltDel => {
                        let ctrl = Scancode::from_u8(false, 0x1d);
                        let alt = Scancode::from_u8(false, 0x38);
                        let del = Scancode::from_u8(true, 0x53);
                        vec![
                            Operation::KeyPressed(ctrl),
                            Operation::KeyPressed(alt),
                            Operation::KeyPressed(del),
                            Operation::KeyReleased(del),
                            Operation::KeyReleased(alt),
                            Operation::KeyReleased(ctrl),
                        ]
                    }
                };
                if !ops.is_empty() {
                    let events = input_db.apply(ops);
                    if let Ok(outputs) = active_stage.process_fastpath_input(&mut image, &events) {
                        for out in outputs {
                            if let ActiveStageOutput::ResponseFrame(frame) = out {
                                framed
                                    .write_all(&frame)
                                    .await
                                    .map_err(|e| format!("RDP write failed: {e}"))?;
                            }
                        }
                    }
                }
            }
            pdu = framed.read_pdu() => {
                let (action, payload) = pdu.map_err(|e| format!("RDP connection closed: {e}"))?;
                let outputs = active_stage
                    .process(&mut image, action, &payload, None)
                    .map_err(|e| format!("RDP protocol error: {}", e.report()))?;
                let mut frame_complete = false;
                for out in outputs {
                    match out {
                        ActiveStageOutput::ResponseFrame(frame) => {
                            framed
                                .write_all(&frame)
                                .await
                                .map_err(|e| format!("RDP write failed: {e}"))?;
                        }
                        ActiveStageOutput::GraphicsUpdate(rect) => {
                            dirty = true;
                            if rect.bottom + 1 >= image.height() {
                                frame_complete = true;
                            }
                        }
                        ActiveStageOutput::DeactivateAll => {
                            let mut activation = ConnectionActivationSequence::new(
                                config.clone(),
                                io_channel_id,
                                user_channel_id,
                            );
                            let mut write_buf = WriteBuf::new();
                            while !activation.state().is_terminal() {
                                ironrdp_tokio::single_sequence_step(
                                    &mut framed,
                                    &mut activation,
                                    &mut write_buf,
                                )
                                .await
                                .map_err(|e| format!("RDP reactivation failed: {}", e.report()))?;
                            }
                            if let ConnectionActivationState::Finalized {
                                desktop_size,
                                share_id,
                                static_channel_chunk_size,
                                ..
                            } = activation.connection_activation_state()
                            {
                                image = DecodedImage::new(
                                    PixelFormat::RgbA32,
                                    desktop_size.width,
                                    desktop_size.height,
                                );
                                active_stage.reactivate(
                                    io_channel_id,
                                    user_channel_id,
                                    share_id,
                                    false,
                                    false,
                                    static_channel_chunk_size,
                                );
                                set_state(
                                    &state,
                                    SessionState::Connected {
                                        width: desktop_size.width as u32,
                                        height: desktop_size.height as u32,
                                        label: format!(
                                            "RDP · {} ({}×{})",
                                            conn.endpoint(),
                                            desktop_size.width,
                                            desktop_size.height
                                        ),
                                    },
                                );
                                // Wake an idle/sleeping remote screen after reactivation too.
                                let wake_events = input_db.apply(vec![
                                    Operation::MouseMove(MousePosition { x: 2, y: 2 }),
                                ]);
                                if let Ok(wake_out) =
                                    active_stage.process_fastpath_input(&mut image, &wake_events)
                                {
                                    for wout in wake_out {
                                        if let ActiveStageOutput::ResponseFrame(frame) = wout {
                                            let _ = framed.write_all(&frame).await;
                                        }
                                    }
                                }
                            }
                        }
                        ActiveStageOutput::Terminate(_) => {
                            return Ok(());
                        }
                        _ => {}
                    }
                }
                if frame_complete && dirty {
                    dirty = false;
                    let mut buf = image.data().to_vec();
                    for px in buf.chunks_exact_mut(4) {
                        px[3] = 255;
                    }
                    frames.publish(
                        image.width() as u32,
                        image.height() as u32,
                        buf,
                    );
                }
            }
        }
    }

    Ok(())
}
