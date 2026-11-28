//! The portal session the daemon holds: RemoteDesktop (keyboard + pointer) with
//! a ScreenCast of one monitor, its PipeWire stream kept running so the latest
//! frame is always at hand, and the Notify* calls for input.
//!
//! The capture loop is adapted from tools/pengyos-rdp-server (run_pipewire),
//! without the cursor metadata: the cursor is painted into the frames, so a
//! screenshot shows where the pointer is.

use std::os::fd::OwnedFd;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use anyhow::{anyhow, Context, Result};
use ashpd::desktop::remote_desktop::{Axis, DeviceType, KeyState, RemoteDesktop, SelectDevicesOptions};
use ashpd::desktop::screencast::{CursorMode, Screencast, SelectSourcesOptions, SourceType};
use ashpd::desktop::{PersistMode, Session};
use ashpd::enumflags2::BitFlags;
use pipewire as pw;
use pw::spa;

use crate::proto::Layout;

pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub stride: usize,
    pub layout: Layout,
    pub data: Vec<u8>,
    pub at: Instant,
}

type Latest = Arc<Mutex<Option<Arc<Frame>>>>;

pub struct Live {
    rd: RemoteDesktop,
    session: Session<RemoteDesktop>,
    node: u32,
    pub size: (i32, i32),
    latest: Latest,
    quit: pw::channel::Sender<()>,
}

pub fn token_path() -> PathBuf {
    crate::state_dir().join("restore-token")
}

/// Open the session. With a stored grant it starts without asking; without
/// one, COSMIC shows its dialog and this waits (up to the portal's own limit)
/// for the person's answer.
pub async fn start() -> Result<Live> {
    let rd = RemoteDesktop::new().await?;
    let sc = Screencast::new().await?;
    let token = std::fs::read_to_string(token_path()).ok().map(|t| t.trim().to_string());
    let session = rd.create_session(Default::default()).await?;
    let r = async {
        rd.select_devices(
            &session,
            SelectDevicesOptions::default()
                .set_devices(DeviceType::Keyboard | DeviceType::Pointer)
                .set_persist_mode(PersistMode::ExplicitlyRevoked)
                .set_restore_token(token.as_deref()),
        )
        .await?;
        sc.select_sources(
            &session,
            SelectSourcesOptions::default()
                .set_cursor_mode(CursorMode::Embedded)
                .set_sources(BitFlags::from(SourceType::Monitor))
                .set_multiple(false),
        )
        .await?;
        let started = rd.start(&session, None, Default::default()).await?.response()?;
        // The token is spent by every start: keep the new one, or the next start asks again.
        if let Some(t) = started.restore_token() {
            crate::write_private(&token_path(), t)?;
        }
        eprintln!("portal: devices {:?}", started.devices());
        let Some(stream) = started.streams().first().cloned() else {
            // COSMIC's dialog takes Allow with no screen picked, and stores a grant for
            // the keyboard and pointer only (behobasement, 2026-11-28). It is no use
            // here: drop it, so the next allow asks again.
            if let Ok(t) = std::fs::read_to_string(token_path()) {
                crate::forget_grant(t.trim());
            }
            return Err(anyhow!(
                "the grant shares no screen: COSMIC's question was answered without picking one. \
                 Run `pengyos-screen allow` again and click the screen's picture before Allow"
            ));
        };
        let fd = sc.open_pipe_wire_remote(&session, Default::default()).await?;
        anyhow::Ok((stream.pipe_wire_node_id(), stream.size().unwrap_or((1920, 1080)), fd))
    }
    .await;
    let (node, size, fd) = match r {
        Ok(v) => v,
        Err(e) => {
            let _ = session.close().await;
            return Err(e);
        }
    };
    let latest: Latest = Arc::new(Mutex::new(None));
    let (quit, quit_rx) = pw::channel::channel();
    {
        let latest = latest.clone();
        std::thread::spawn(move || {
            if let Err(e) = capture(fd, node, latest, quit_rx) {
                eprintln!("pipewire: {e:#}");
            }
        });
    }
    eprintln!("portal: session open, stream node {node}, {}x{}", size.0, size.1);
    let live = Live { rd, session, node, size, latest, quit };
    live.prime().await;
    Ok(live)
}

impl Live {
    /// The first event each new libei device sends is lost: cosmic-portal starts
    /// the device emulating on it, and cosmic-comp drops that event (behobasement,
    /// 2026-11-28: in a fresh session `key f` never arrived and `key g` right
    /// after it did; the first click of a session did nothing). So each device
    /// sends one event that does nothing visible first: a Shift tap and a pointer
    /// move of 0,0.
    async fn prime(&self) {
        let _ = self.key(42, true).await;
        let _ = self.key(42, false).await;
        let _ = self.rd.notify_pointer_motion(&self.session, 0.0, 0.0, Default::default()).await;
        tokio::time::sleep(Duration::from_millis(150)).await;
    }

    pub async fn close(self) {
        let _ = self.quit.send(());
        let _ = self.session.close().await;
    }

    pub fn latest(&self) -> Option<Arc<Frame>> {
        self.latest.lock().unwrap().clone()
    }

    /// The latest frame, waiting up to `wait` for the first one. Frames come on
    /// damage only, so on a still screen the latest one is still the picture.
    pub async fn frame(&self, wait: Duration) -> Option<Arc<Frame>> {
        let until = Instant::now() + wait;
        loop {
            if let Some(f) = self.latest.lock().unwrap().clone() {
                return Some(f);
            }
            if Instant::now() >= until {
                return None;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
    }

    pub async fn motion(&self, x: f64, y: f64) -> Result<()> {
        let (w, h) = self.size;
        if x < 0.0 || y < 0.0 || x >= w as f64 || y >= h as f64 {
            return Err(anyhow!("{x},{y} is off the screen ({w}x{h}; 0,0 is top left)"));
        }
        self.rd.notify_pointer_motion_absolute(&self.session, self.node, x, y, Default::default()).await?;
        Ok(())
    }

    pub async fn button(&self, button: i32, pressed: bool) -> Result<()> {
        self.rd.notify_pointer_button(&self.session, button, state(pressed), Default::default()).await?;
        Ok(())
    }

    pub async fn scroll(&self, steps: i32) -> Result<()> {
        self.rd.notify_pointer_axis_discrete(&self.session, Axis::Vertical, steps, Default::default()).await?;
        Ok(())
    }

    pub async fn key(&self, code: i32, pressed: bool) -> Result<()> {
        self.rd.notify_keyboard_keycode(&self.session, code, state(pressed), Default::default()).await?;
        Ok(())
    }

    pub async fn keysym(&self, sym: i32, pressed: bool) -> Result<()> {
        self.rd.notify_keyboard_keysym(&self.session, sym, state(pressed), Default::default()).await?;
        Ok(())
    }
}

fn state(pressed: bool) -> KeyState {
    if pressed { KeyState::Pressed } else { KeyState::Released }
}

fn layout(f: spa::param::video::VideoFormat) -> Option<Layout> {
    use spa::param::video::VideoFormat as V;
    Some(match f {
        V::RGBA => Layout::Rgba,
        V::RGBx => Layout::Rgbx,
        V::BGRA => Layout::Bgra,
        V::BGRx => Layout::Bgrx,
        _ => return None,
    })
}

fn capture(fd: OwnedFd, node: u32, latest: Latest, quit: pw::channel::Receiver<()>) -> Result<()> {
    let mainloop = pw::main_loop::MainLoopRc::new(None)?;
    let context = pw::context::ContextRc::new(&mainloop, None)?;
    let core = context.connect_fd_rc(fd, None)?;
    let stream = pw::stream::StreamRc::new(
        core,
        "pengyos-screen",
        pw::properties::properties! {
            *pw::keys::MEDIA_TYPE => "Video",
            *pw::keys::MEDIA_CATEGORY => "Capture",
            *pw::keys::MEDIA_ROLE => "Screen",
        },
    )?;
    let _listener = stream
        .add_local_listener_with_user_data(spa::param::video::VideoInfoRaw::default())
        .state_changed(|_, _, old, new| eprintln!("pipewire: {old:?} -> {new:?}"))
        .param_changed(|_, info, id, param| {
            if let Some(param) = param {
                if id == spa::param::ParamType::Format.as_raw() && info.parse(param).is_ok() {
                    eprintln!("pipewire: format {:?} {}x{}", info.format(), info.size().width, info.size().height);
                }
            }
        })
        .process(move |stream, info| {
            let Some(mut buffer) = stream.dequeue_buffer() else { return };
            let datas = buffer.datas_mut();
            let Some(d) = datas.first_mut() else { return };
            let (offset, size, stride) = {
                let c = d.chunk();
                (c.offset() as usize, c.size() as usize, c.stride())
            };
            let (w, h) = (info.size().width, info.size().height);
            if size == 0 || stride <= 0 || w == 0 || h == 0 {
                return;
            }
            let Some(layout) = layout(info.format()) else { return };
            let Some(bytes) = d.data() else { return };
            let end = (offset + stride as usize * h as usize).min(bytes.len());
            let frame = Frame {
                width: w,
                height: h,
                stride: stride as usize,
                layout,
                data: bytes[offset..end].to_vec(),
                at: Instant::now(),
            };
            *latest.lock().unwrap() = Some(Arc::new(frame));
        })
        .register()?;

    use spa::param::video::VideoFormat;
    let obj = spa::pod::object!(
        spa::utils::SpaTypes::ObjectParamFormat,
        spa::param::ParamType::EnumFormat,
        spa::pod::property!(spa::param::format::FormatProperties::MediaType, Id, spa::param::format::MediaType::Video),
        spa::pod::property!(spa::param::format::FormatProperties::MediaSubtype, Id, spa::param::format::MediaSubtype::Raw),
        spa::pod::property!(
            spa::param::format::FormatProperties::VideoFormat,
            Choice,
            Enum,
            Id,
            // cosmic-portal offers SHM as RGBA (the other formats with modifiers are dmabuf).
            VideoFormat::RGBA,
            VideoFormat::RGBA,
            VideoFormat::RGBx,
            VideoFormat::BGRA,
            VideoFormat::BGRx
        ),
        spa::pod::property!(
            spa::param::format::FormatProperties::VideoSize,
            Choice,
            Range,
            Rectangle,
            spa::utils::Rectangle { width: 1920, height: 1080 },
            spa::utils::Rectangle { width: 1, height: 1 },
            spa::utils::Rectangle { width: 8192, height: 8192 }
        ),
        spa::pod::property!(
            spa::param::format::FormatProperties::VideoFramerate,
            Choice,
            Range,
            Fraction,
            spa::utils::Fraction { num: 30, denom: 1 },
            spa::utils::Fraction { num: 0, denom: 1 },
            spa::utils::Fraction { num: 240, denom: 1 }
        ),
    );
    let values: Vec<u8> = spa::pod::serialize::PodSerializer::serialize(std::io::Cursor::new(Vec::new()), &spa::pod::Value::Object(obj))
        .map_err(|e| anyhow!("pod: {e:?}"))?
        .0
        .into_inner();
    let mut params = [spa::pod::Pod::from_bytes(&values).context("pod bytes")?];
    stream.connect(
        spa::utils::Direction::Input,
        Some(node),
        pw::stream::StreamFlags::AUTOCONNECT | pw::stream::StreamFlags::MAP_BUFFERS,
        &mut params,
    )?;
    let ml = mainloop.clone();
    let _quit = quit.attach(mainloop.loop_(), move |()| ml.quit());
    mainloop.run();
    eprintln!("pipewire: stream stopped");
    Ok(())
}
