//! Playback engine (port of VideoController + ScrubController).
//!
//! Qt wrapped QMediaPlayer; this port runs the same job with FFmpeg streams:
//! a video thread decodes RGBA frames and paces them against a wall clock
//! (scaled by the playback rate), an audio thread pipes s16le PCM into ALSA
//! and is the position clock when audio is available. Pause/seek stop both
//! streams and restart them at the new position — audio is intentionally
//! "jumpy" on scrub, which the spec explicitly allows.

use std::process::Child;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use crate::audio::AlsaOut;
use crate::decode::{AudioStream, Frame, VideoStream};
use crate::probe::MediaInfo;

/// Shared state the UI reads (via the player's frames/tick subscription).
#[derive(Clone, Debug, Default)]
pub struct PlayerState {
    pub playing: bool,
    /// Current position in the source timeline, ms.
    pub position_ms: i64,
    /// Latest decoded frame (preview or playback).
    pub frame: Option<Frame>,
    /// Bumped every time `frame` changes, so the UI can detect new frames.
    pub frame_seq: u64,
    /// False when ALSA was unavailable (video-only playback).
    pub audio_ok: bool,
    /// Status/error line for the UI.
    pub status: String,
}

/// Rate/volume knobs shared with the worker threads.
#[derive(Clone, Copy, Debug)]
struct Knobs {
    rate: f32,
    volume: f32,
}

/// Handles for stopping the current playback session.
struct Session {
    running: Arc<AtomicBool>,
    /// ffmpeg children, registered by the worker threads right after spawn so
    /// `stop_session` can kill them and unblock the parked reads.
    video_child: Arc<Mutex<Option<Child>>>,
    audio_child: Arc<Mutex<Option<Child>>>,
    threads: Vec<std::thread::JoinHandle<()>>,
}

/// The playback engine. One per loaded clip; `load` swaps clips.
pub struct Player {
    info: Option<MediaInfo>,
    state: Arc<Mutex<PlayerState>>,
    knobs: Arc<Mutex<Knobs>>,
    session: Mutex<Option<Session>>,
    /// (instant, position) base for the wall clock when there is no audio.
    wall_base: Mutex<Option<(Instant, i64)>>,
    /// Width cap for decoded frames (UI preview size); 0 = native.
    preview_width: u32,
}

impl Default for Player {
    fn default() -> Self {
        Self::new()
    }
}

impl Player {
    pub fn new() -> Self {
        Self {
            info: None,
            state: Arc::new(Mutex::new(PlayerState::default())),
            knobs: Arc::new(Mutex::new(Knobs { rate: 1.0, volume: 1.0 })),
            session: Mutex::new(None),
            wall_base: Mutex::new(None),
            preview_width: 1280,
        }
    }

    pub fn set_preview_width(&mut self, w: u32) {
        self.preview_width = w;
    }

    pub fn info(&self) -> Option<&MediaInfo> {
        self.info.as_ref()
    }

    /// Lock the shared state. A poisoned lock (a worker panicked) still hands
    /// out the last known state rather than taking the app down.
    pub fn state(&self) -> MutexGuard<'_, PlayerState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn playing(&self) -> bool {
        self.state().playing
    }

    pub fn position(&self) -> i64 {
        self.state().position_ms
    }

    /// Load a clip: stop any session, reset state.
    pub fn load(&mut self, info: MediaInfo) {
        self.stop_session();
        self.info = Some(info);
        let mut st = self.state();
        *st = PlayerState {
            playing: false,
            position_ms: 0,
            frame: None,
            frame_seq: 0,
            audio_ok: false,
            status: String::new(),
        };
        *self.wall_base.lock().unwrap() = None;
    }

    /// Start (or resume) playback from the current position.
    pub fn play(&mut self) {
        let Some(info) = self.info.clone() else {
            return;
        };
        if self.state().playing {
            return;
        }
        let start_ms = self.state().position_ms;
        self.start_session(&info, start_ms);
    }

    /// Pause: stop the streams, keep the position.
    pub fn pause(&mut self) {
        if !self.state().playing {
            return;
        }
        let pos = self.current_position();
        self.stop_session();
        let mut st = self.state();
        st.playing = false;
        st.position_ms = pos;
    }

    pub fn play_pause(&mut self) {
        if self.state().playing {
            self.pause();
        } else {
            self.play();
        }
    }

    /// Seek: stop the session and restart at `ms` (staying paused if paused).
    pub fn seek(&mut self, ms: i64) {
        let Some(info) = self.info.clone() else {
            return;
        };
        let dur = info.duration_ms();
        let target = if dur > 0 { ms.clamp(0, dur) } else { ms.max(0) };
        let was_playing = self.state().playing;
        self.stop_session();
        {
            let mut st = self.state();
            st.position_ms = target;
            st.frame = None;
        }
        *self.wall_base.lock().unwrap() = None;
        if was_playing {
            self.start_session(&info, target);
        }
    }

    /// Change playback rate (restarts the session if playing).
    pub fn set_rate(&mut self, rate: f32) {
        {
            let mut k = self.knobs.lock().unwrap();
            k.rate = rate.clamp(0.25, 4.0);
        }
        if self.state().playing {
            let pos = self.current_position();
            if let Some(info) = self.info.clone() {
                self.stop_session();
                self.start_session(&info, pos);
            }
        }
    }

    pub fn rate(&self) -> f32 {
        self.knobs.lock().unwrap().rate
    }

    /// Change playback volume (linear 0..1; restarts the audio stream).
    pub fn set_volume(&mut self, volume: f32) {
        {
            let mut k = self.knobs.lock().unwrap();
            k.volume = volume.clamp(0.0, 1.0);
        }
        if self.state().playing {
            let pos = self.current_position();
            if let Some(info) = self.info.clone() {
                self.stop_session();
                self.start_session(&info, pos);
            }
        }
    }

    /// Current position: the audio thread's clock when audio is up, else the
    /// wall clock scaled by rate (set at session start).
    fn current_position(&self) -> i64 {
        let st = self.state();
        if st.playing && !st.audio_ok {
            if let Ok(g) = self.wall_base.lock() {
                if let Some((t0, base)) = g.as_ref() {
                    let rate = self.knobs.lock().map(|k| k.rate).unwrap_or(1.0) as f64;
                    let elapsed = t0.elapsed().as_secs_f64() * 1000.0 * rate;
                    return (*base as f64 + elapsed) as i64;
                }
            }
        }
        st.position_ms
    }

    /// One-shot "nearest frame" decode for instant scrub previews (port of
    /// ScrubController::scrub's preview leg). Call from a worker thread.
    pub fn scrub_preview(&self, ms: i64) -> Result<Frame, String> {
        let info = self
            .info
            .as_ref()
            .ok_or_else(|| "no clip loaded".to_string())?;
        crate::decode::decode_frame(&info.file_path, ms, info, self.preview_width)
    }

    // --- session management ------------------------------------------------

    fn start_session(&mut self, info: &MediaInfo, start_ms: i64) {
        let running = Arc::new(AtomicBool::new(true));
        let video_child: Arc<Mutex<Option<Child>>> = Arc::new(Mutex::new(None));
        let audio_child: Arc<Mutex<Option<Child>>> = Arc::new(Mutex::new(None));

        let state = Arc::clone(&self.state);
        let knobs = Arc::clone(&self.knobs);
        let preview_width = self.preview_width;

        // --- video thread ---
        let v_running = Arc::clone(&running);
        let v_child = Arc::clone(&video_child);
        let v_state = Arc::clone(&state);
        let v_knobs = Arc::clone(&knobs);
        let v_info = info.clone();
        let v_thread = std::thread::spawn(move || {
            let mut stream = match VideoStream::spawn(&v_info.file_path, start_ms, &v_info, preview_width)
            {
                Ok(s) => s,
                Err(e) => {
                    if let Ok(mut st) = v_state.lock() {
                        st.status = e;
                    }
                    return;
                }
            };
            // Register the child so stop_session can kill it and unblock the
            // read parked below.
            if let Ok(mut slot) = v_child.lock() {
                *slot = stream.take_child();
            }
            let fps = if v_info.fps > 0.0 { v_info.fps } else { 30.0 };
            let frame_ms = 1000.0 / fps;
            let mut next = Instant::now();
            while v_running.load(Ordering::Relaxed) {
                let rate = v_knobs.lock().map(|k| k.rate).unwrap_or(1.0) as f64;
                match stream.read_frame() {
                    Ok(Some(f)) => {
                        if let Ok(mut st) = v_state.lock() {
                            st.frame = Some(f);
                            st.frame_seq += 1;
                        }
                    }
                    Ok(None) => {
                        // End of clip: stop playback at the end.
                        if let Ok(mut st) = v_state.lock() {
                            st.playing = false;
                            st.status = "end of clip".into();
                        }
                        v_running.store(false, Ordering::Relaxed);
                        return;
                    }
                    Err(e) => {
                        if let Ok(mut st) = v_state.lock() {
                            st.status = e;
                        }
                        return;
                    }
                }
                let step = Duration::from_secs_f64(frame_ms / 1000.0 / rate);
                next += step;
                let now = Instant::now();
                if next > now {
                    std::thread::sleep(next - now);
                } else {
                    next = now; // fell behind: resync
                }
            }
        });

        // --- audio thread ---
        let a_running = Arc::clone(&running);
        let a_child = Arc::clone(&audio_child);
        let a_state = Arc::clone(&state);
        let a_knobs = Arc::clone(&knobs);
        let a_info = info.clone();
        let a_thread = std::thread::spawn(move || {
            if !a_info.has_audio() {
                return;
            }
            let (playback_rate, volume) = a_knobs
                .lock()
                .map(|k| (k.rate as f64, k.volume))
                .unwrap_or((1.0, 1.0));
            let mut stream = match AudioStream::spawn(
                &a_info.file_path,
                start_ms,
                &a_info,
                volume,
                playback_rate,
            ) {
                Ok(s) => s,
                Err(_) => {
                    // No audio: video-only playback, wall clock positions.
                    if let Ok(mut st) = a_state.lock() {
                        st.audio_ok = false;
                    }
                    return;
                }
            };
            let sample_rate = stream.sample_rate;
            let channels = stream.channels;
            let mut alsa = match AlsaOut::open(sample_rate, channels) {
                Ok(a) => {
                    if let Ok(mut st) = a_state.lock() {
                        st.audio_ok = true;
                    }
                    a
                }
                Err(e) => {
                    if let Ok(mut st) = a_state.lock() {
                        st.audio_ok = false;
                        st.status = format!("audio output unavailable: {e}");
                    }
                    return;
                }
            };
            if let Ok(mut slot) = a_child.lock() {
                *slot = stream.take_child();
            }
            let dur_ms = a_info.duration_ms();
            let mut buf = vec![0u8; 8192];
            let mut written_frames: u64 = 0;
            while a_running.load(Ordering::Relaxed) {
                match stream.read_chunk(&mut buf) {
                    Ok(0) => {
                        // End of clip.
                        if let Ok(mut st) = a_state.lock() {
                            st.playing = false;
                            st.status = "end of clip".into();
                        }
                        a_running.store(false, Ordering::Relaxed);
                        return;
                    }
                    Ok(n) => match alsa.write_bytes(&buf[..n]) {
                        Ok(frames) => {
                            written_frames += frames as u64;
                            // Output seconds -> source-timeline seconds:
                            // atempo makes output duration = input / rate, so
                            // input seconds = output seconds * rate.
                            let out_sec =
                                written_frames as f64 / sample_rate as f64;
                            let pos = start_ms
                                + (out_sec * 1000.0 * playback_rate) as i64;
                            if let Ok(mut st) = a_state.lock() {
                                st.position_ms = if dur_ms > 0 {
                                    pos.min(dur_ms)
                                } else {
                                    pos
                                };
                            }
                        }
                        Err(e) => {
                            if let Ok(mut st) = a_state.lock() {
                                st.audio_ok = false;
                                st.status = e;
                            }
                            return;
                        }
                    },
                    Err(e) => {
                        if let Ok(mut st) = a_state.lock() {
                            st.status = e;
                        }
                        return;
                    }
                }
            }
        });

        // Wall-clock base for position (used when there is no audio clock).
        *self.wall_base.lock().unwrap() = Some((Instant::now(), start_ms));

        {
            let mut st = self.state();
            st.playing = true;
            st.status.clear();
        }

        *self.session.lock().unwrap() = Some(Session {
            running,
            video_child,
            audio_child,
            threads: vec![v_thread, a_thread],
        });
    }

    fn stop_session(&mut self) {
        let session = self.session.lock().unwrap().take();
        let Some(session) = session else { return };
        session.running.store(false, Ordering::Relaxed);
        // Kill the ffmpeg children first: that unblocks the threads parked in
        // read (their pipes see EOF/EPIPE), so the joins below return.
        for slot in [&session.video_child, &session.audio_child] {
            if let Ok(mut c) = slot.lock() {
                if let Some(child) = c.as_mut() {
                    let _ = child.kill();
                    let _ = child.wait();
                }
            }
        }
        for t in session.threads {
            let _ = t.join();
        }
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        self.stop_session();
    }
}