//! Background helpers for `pengyos-gamepads`:
//!
//! 1. `--center-axes <event-node>` (`center_axes_for_device`): invoked by udev
//!    when a joystick `eventN` appears. Seeds unsigned 0..65535 stick axes that
//!    `hid-input` initialized at `0` (`-100%`) to their midpoint (`32768`) via
//!    `EVIOCSABS`, eliminating the "rotate both sticks on wake" dance on
//!    Bluetooth Xbox controllers.
//! 2. `--idle-daemon` (`run_idle_daemon`, feature `idle-daemon`): user systemd
//!    service that watches `/dev/input/js*` via `inotify` + `poll` (0% CPU when
//!    idle) and calls `org.freedesktop.ScreenSaver.Inhibit` / `UnInhibit` on
//!    the session D-Bus so `cosmic-idle` does not blank the screen or suspend
//!    while the user is gaming with a controller.

use std::fs::OpenOptions;
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

use crate::ioctl::{self, AbsInfo};

/// Inspect `STICK_AXES` on an evdev node and center any unsigned stick axis
/// that `hid-input` initialized to `0`. Returns the number of axes updated.
pub fn center_axes_for_device(path: &Path) -> Result<usize, String> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
        .open(path)
        .map_err(|e| format!("{}: {e}", path.display()))?;

    let fd = file.as_raw_fd();
    let mut updated = 0usize;

    for &code in &crate::STICK_AXES {
        let mut raw = AbsInfo::default();
        let rc = unsafe {
            libc::ioctl(
                fd,
                ioctl::eviocgabs(code) as libc::c_ulong,
                &mut raw as *mut AbsInfo,
            )
        };
        if rc != 0 {
            continue;
        }
        if let Some(centered) = crate::centered_abs_info(code, raw) {
            let rc = unsafe {
                libc::ioctl(
                    fd,
                    ioctl::eviocsabs(code) as libc::c_ulong,
                    &centered as *const AbsInfo,
                )
            };
            if rc == 0 {
                updated += 1;
            }
        }
    }

    Ok(updated)
}

#[cfg(feature = "idle-daemon")]
pub mod idle {
    use std::collections::BTreeMap;
    use std::ffi::CString;
    use std::fs::{File, OpenOptions};
    use std::io::Read;
    use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
    use std::os::unix::fs::OpenOptionsExt;
    use std::path::Path;
    use std::time::{Duration, Instant};

    use crate::ioctl::{decode_js_event, JS_EVENT_SIZE};
    use crate::{IdleAction, IdleTracker, IDLE_AXIS_THRESHOLD, IDLE_HOLD_SECS, INPUT_DIR};

    const APP_NAME: &str = "pengyos-gamepads";
    const INHIBIT_REASON: &str = "Gamepad input active";
    const SCREENSAVER_DEST: &str = "org.freedesktop.ScreenSaver";
    const SCREENSAVER_PATH: &str = "/org/freedesktop/ScreenSaver";
    const SCREENSAVER_IFACE: &str = "org.freedesktop.ScreenSaver";

    struct JsDevice {
        file: File,
        dev_id: u32,
    }

    struct ScreenSaverInhibitor {
        conn: Option<zbus::blocking::Connection>,
        cookie: Option<u32>,
    }

    impl ScreenSaverInhibitor {
        fn new() -> Self {
            Self {
                conn: None,
                cookie: None,
            }
        }

        fn ensure_conn(&mut self) -> Result<&zbus::blocking::Connection, String> {
            if self.conn.is_none() {
                let conn = zbus::blocking::Connection::session()
                    .map_err(|e| format!("session D-Bus connect failed: {e}"))?;
                self.conn = Some(conn);
            }
            Ok(self.conn.as_ref().unwrap())
        }

        fn call_inhibit(&mut self) -> Result<u32, String> {
            let conn = self.ensure_conn()?;
            let reply = conn
                .call_method(
                    Some(SCREENSAVER_DEST),
                    SCREENSAVER_PATH,
                    Some(SCREENSAVER_IFACE),
                    "Inhibit",
                    &(APP_NAME, INHIBIT_REASON),
                )
                .map_err(|e| format!("ScreenSaver.Inhibit failed: {e}"))?;
            reply
                .body()
                .deserialize::<u32>()
                .map_err(|e| format!("ScreenSaver.Inhibit bad reply: {e}"))
        }

        fn inhibit(&mut self) {
            if self.cookie.is_some() {
                return;
            }
            match self.call_inhibit() {
                Ok(cookie) => {
                    self.cookie = Some(cookie);
                }
                Err(_) => {
                    // Session bus or cosmic-idle may have restarted; drop cached
                    // connection and retry once.
                    self.conn = None;
                    if let Ok(cookie) = self.call_inhibit() {
                        self.cookie = Some(cookie);
                    }
                }
            }
        }

        fn uninhibit(&mut self) {
            let Some(cookie) = self.cookie.take() else {
                return;
            };
            if let Some(conn) = &self.conn {
                let _ = conn.call_method(
                    Some(SCREENSAVER_DEST),
                    SCREENSAVER_PATH,
                    Some(SCREENSAVER_IFACE),
                    "UnInhibit",
                    &(cookie,),
                );
            }
        }

        fn apply(&mut self, action: IdleAction) {
            match action {
                IdleAction::None => {}
                IdleAction::Inhibit => self.inhibit(),
                IdleAction::UnInhibit => self.uninhibit(),
            }
        }
    }

    impl Drop for ScreenSaverInhibitor {
        fn drop(&mut self) {
            self.uninhibit();
        }
    }

    fn is_js_name(name: &str) -> bool {
        let Some(rest) = name.strip_prefix("js") else {
            return false;
        };
        !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit())
    }

    fn sync_js_devices(
        devices: &mut BTreeMap<String, JsDevice>,
        tracker: &mut IdleTracker,
        inhibitor: &mut ScreenSaverInhibitor,
        next_id: &mut u32,
    ) {
        let mut present = std::collections::BTreeSet::new();
        if let Ok(entries) = std::fs::read_dir(INPUT_DIR) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().to_string();
                if is_js_name(&name) {
                    present.insert(name);
                }
            }
        }

        // Drop vanished devices.
        let gone: Vec<String> = devices
            .keys()
            .filter(|k| !present.contains(*k))
            .cloned()
            .collect();
        for name in gone {
            if let Some(dev) = devices.remove(&name) {
                inhibitor.apply(tracker.on_disconnect(dev.dev_id));
            }
        }

        // Open newly-appeared devices.
        for name in present {
            if devices.contains_key(&name) {
                continue;
            }
            let path = Path::new(INPUT_DIR).join(&name);
            match OpenOptions::new()
                .read(true)
                .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
                .open(&path)
            {
                Ok(file) => {
                    let dev_id = *next_id;
                    *next_id = next_id.wrapping_add(1).max(1);
                    tracker.on_connect(dev_id);
                    devices.insert(name, JsDevice { file, dev_id });
                }
                Err(_) => {
                    // EACCES while udev is still applying 0660 input group, or
                    // ENOENT if unplugged mid-scan — IN_ATTRIB / IN_CREATE will
                    // wake us once ready.
                }
            }
        }
    }

    fn drain_inotify(fd: RawFd) {
        let mut buf = [0u8; 4096];
        loop {
            let n = unsafe { libc::read(fd, buf.as_mut_ptr().cast(), buf.len()) };
            if n <= 0 {
                break;
            }
        }
    }

    /// Run the gamepad idle-inhibit daemon forever (until killed by systemd).
    pub fn run_idle_daemon() -> Result<(), String> {
        let raw_ifd = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
        if raw_ifd < 0 {
            return Err(format!(
                "inotify_init1 failed: {}",
                std::io::Error::last_os_error()
            ));
        }
        let inotify_fd = unsafe { OwnedFd::from_raw_fd(raw_ifd) };

        let c_dir = CString::new(INPUT_DIR).map_err(|e| e.to_string())?;
        let wd = unsafe {
            libc::inotify_add_watch(
                inotify_fd.as_raw_fd(),
                c_dir.as_ptr(),
                libc::IN_CREATE | libc::IN_DELETE | libc::IN_ATTRIB,
            )
        };
        if wd < 0 {
            return Err(format!(
                "inotify_add_watch({INPUT_DIR}) failed: {}",
                std::io::Error::last_os_error()
            ));
        }

        let mut tracker = IdleTracker::new(Duration::from_secs(IDLE_HOLD_SECS), IDLE_AXIS_THRESHOLD);
        let mut inhibitor = ScreenSaverInhibitor::new();
        let mut devices: BTreeMap<String, JsDevice> = BTreeMap::new();
        let mut next_id: u32 = 1;

        sync_js_devices(&mut devices, &mut tracker, &mut inhibitor, &mut next_id);

        loop {
            let mut pollfds: Vec<libc::pollfd> = Vec::with_capacity(1 + devices.len());
            pollfds.push(libc::pollfd {
                fd: inotify_fd.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            });
            let names: Vec<String> = devices.keys().cloned().collect();
            for name in &names {
                let fd = devices[name].file.as_raw_fd();
                pollfds.push(libc::pollfd {
                    fd,
                    events: libc::POLLIN,
                    revents: 0,
                });
            }

            // Block indefinitely when not inhibited (zero wakeups, 0% CPU).
            // Poll every 5s while inhibited so we release promptly after 60s.
            let timeout_ms: libc::c_int = if tracker.is_inhibited() { 5_000 } else { -1 };
            let rc = unsafe {
                libc::poll(pollfds.as_mut_ptr(), pollfds.len() as libc::nfds_t, timeout_ms)
            };
            if rc < 0 {
                let err = std::io::Error::last_os_error();
                if err.raw_os_error() == Some(libc::EINTR) {
                    continue;
                }
                return Err(format!("poll failed: {err}"));
            }

            let now = Instant::now();

            if pollfds[0].revents & libc::POLLIN != 0 {
                drain_inotify(inotify_fd.as_raw_fd());
                sync_js_devices(&mut devices, &mut tracker, &mut inhibitor, &mut next_id);
            }

            let mut disconnected: Vec<String> = Vec::new();
            for (idx, name) in names.iter().enumerate() {
                let revents = pollfds[idx + 1].revents;
                if revents == 0 {
                    continue;
                }
                if revents & (libc::POLLERR | libc::POLLHUP | libc::POLLNVAL) != 0 {
                    disconnected.push(name.clone());
                    continue;
                }
                if revents & libc::POLLIN != 0 {
                    let Some(dev) = devices.get_mut(name) else {
                        continue;
                    };
                    let mut buf = [0u8; JS_EVENT_SIZE * 64];
                    loop {
                        match dev.file.read(&mut buf) {
                            Ok(0) => {
                                disconnected.push(name.clone());
                                break;
                            }
                            Ok(n) => {
                                for chunk in buf[..n].chunks_exact(JS_EVENT_SIZE) {
                                    if let Some(ev) = decode_js_event(chunk) {
                                        let action = tracker.on_event(dev.dev_id, ev, now);
                                        inhibitor.apply(action);
                                    }
                                }
                            }
                            Err(e) if e.raw_os_error() == Some(libc::EAGAIN) => break,
                            Err(_) => {
                                disconnected.push(name.clone());
                                break;
                            }
                        }
                    }
                }
            }

            for name in disconnected {
                if let Some(dev) = devices.remove(&name) {
                    inhibitor.apply(tracker.on_disconnect(dev.dev_id));
                }
            }

            inhibitor.apply(tracker.on_tick(now));
        }
    }
}
