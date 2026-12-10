//! ALSA PCM output via runtime dlopen (the Qt original used QAudioOutput).
//!
//! The PengyOS dev guest ships no ALSA headers, but every desktop has
//! `libasound.so.2` (PipeWire's ALSA plugin), so we `dlopen` it at runtime
//! with `libloading` and call the handful of stable PCM functions we need.
//! No build-time audio dependency; when the library or device is missing,
//! [`AlsaOut::open`] returns `Err` and the player degrades to video-only.

use std::ffi::CString;
use std::os::raw::{c_char, c_int, c_uint, c_void};

use libloading::{Library, Symbol};

// ALSA constants (include/alsa/asoundlib.h).
const SND_PCM_STREAM_PLAYBACK: c_int = 0;
const SND_PCM_ACCESS_RW_INTERLEAVED: c_uint = 3;
// Native-endian s16: byte-identical to S16_LE on the x86-64/aarch64 targets
// PengyOS runs, and always accepted by the device (no 0x20000000 endianness
// constant needed).
const SND_PCM_FORMAT_S16: c_uint = 2;
const EPIPE: c_int = 32;

type OpenFn =
    unsafe extern "C" fn(*mut *mut c_void, *const c_char, c_int, c_int) -> c_int;
type SetParamsFn =
    unsafe extern "C" fn(*mut c_void, c_uint, c_uint, c_uint, c_uint, c_int, c_uint) -> c_int;
type WriteiFn = unsafe extern "C" fn(*mut c_void, *const c_void, usize) -> isize;
type RecoverFn = unsafe extern "C" fn(*mut c_void, c_int, c_int) -> c_int;
type DrainFn = unsafe extern "C" fn(*mut c_void) -> c_int;
type CloseFn = unsafe extern "C" fn(*mut c_void) -> c_int;

/// An open ALSA playback PCM handle: s16le interleaved at a fixed rate and
/// channel count. The fn pointers are copied out of the loaded library, so
/// the struct owns everything (no self-reference).
pub struct AlsaOut {
    _lib: Library,
    writei: WriteiFn,
    recover: RecoverFn,
    drain: DrainFn,
    close: CloseFn,
    pcm: *mut c_void,
    pub sample_rate: u32,
    pub channels: u32,
}

// The raw PCM pointer is only touched inside &mut self methods.
unsafe impl Send for AlsaOut {}

/// Copy a C fn pointer out of the library (the `Library` outlives every
/// caller, and the signatures match asoundlib.h exactly).
///
/// # Safety
/// `name` must be the NUL-terminated ASCII name of a C function with type `T`.
unsafe fn symbol_of<T: Copy>(lib: &Library, name: &[u8]) -> Result<T, String> {
    let sym: Symbol<T> = unsafe {
        lib.get::<T>(name)
            .map_err(|e| format!("alsa symbol {} missing: {e}", String::from_utf8_lossy(name)))?
    };
    Ok(*sym)
}

impl AlsaOut {
    /// Open the default playback device at `sample_rate` Hz / `channels`
    /// channels, s16le interleaved.
    pub fn open(sample_rate: u32, channels: u32) -> Result<Self, String> {
        let lib = unsafe { Library::new("libasound.so.2") }
            .map_err(|e| format!("libasound.so.2 not available: {e}"))?;

        // Safety: names are ASCII C symbols; types match asoundlib.h.
        let open: OpenFn = unsafe { symbol_of(&lib, b"snd_pcm_open\0")? };
        let set_params: SetParamsFn = unsafe { symbol_of(&lib, b"snd_pcm_set_params\0")? };
        let writei: WriteiFn = unsafe { symbol_of(&lib, b"snd_pcm_writei\0")? };
        let recover: RecoverFn = unsafe { symbol_of(&lib, b"snd_pcm_recover\0")? };
        let drain: DrainFn = unsafe { symbol_of(&lib, b"snd_pcm_drain\0")? };
        let close: CloseFn = unsafe { symbol_of(&lib, b"snd_pcm_close\0")? };

        let name = CString::new("default").map_err(|e| e.to_string())?;
        let mut pcm: *mut c_void = std::ptr::null_mut();
        // Safety: valid C string, playback stream, non-blocking mode 0.
        let err = unsafe { open(&mut pcm, name.as_c_str().as_ptr(), SND_PCM_STREAM_PLAYBACK, 0) };
        if err < 0 || pcm.is_null() {
            return Err(format!("snd_pcm_open failed: {err}"));
        }

        // Safety: pcm is a valid handle from a successful open. NOTE the
        // argument order: set_params(pcm, format, access, CHANNELS, RATE,
        // soft_resample, latency) — channels comes before rate (alsa-lib
        // pcm.c:8822; the first version of this call had them swapped and
        // ALSA read the 48000 Hz rate as a channel count).
        let err = unsafe {
            set_params(
                pcm,
                SND_PCM_FORMAT_S16,
                SND_PCM_ACCESS_RW_INTERLEAVED,
                channels,
                sample_rate,
                1,      // soft resample
                200_000, // 200 ms latency budget
            )
        };
        if err < 0 {
            // Safety: pcm valid.
            unsafe { close(pcm) };
            return Err(format!("snd_pcm_set_params failed: {err}"));
        }

        Ok(Self {
            _lib: lib,
            writei,
            recover,
            drain,
            close,
            pcm,
            sample_rate,
            channels,
        })
    }

    /// Write interleaved s16le **bytes**; returns the number of *frames*
    /// written. Recovers from underruns (-EPIPE) by retrying once.
    pub fn write_bytes(&mut self, bytes: &[u8]) -> Result<usize, String> {
        if bytes.is_empty() {
            return Ok(0);
        }
        let frame_bytes = 2 * self.channels as usize;
        let frames = bytes.len() / frame_bytes;
        // Safety: pcm valid for the handle's lifetime; buffer outlives the call.
        let n = unsafe {
            (self.writei)(self.pcm, bytes.as_ptr() as *const c_void, frames)
        };
        let written = if n == -EPIPE as isize {
            // Safety: pcm valid.
            let r = unsafe { (self.recover)(self.pcm, -EPIPE, 0) };
            if r < 0 {
                return Err(format!("snd_pcm_recover failed: {r}"));
            }
            // Safety: retry the write after recovery.
            let n2 = unsafe {
                (self.writei)(self.pcm, bytes.as_ptr() as *const c_void, frames)
            };
            if n2 < 0 {
                return Err(format!("snd_pcm_writei after recover failed: {n2}"));
            }
            n2
        } else if n < 0 {
            return Err(format!("snd_pcm_writei failed: {n}"));
        } else {
            n
        };
        Ok(written as usize)
    }

    /// Wait for pending audio to drain.
    pub fn drain(&mut self) {
        // Safety: pcm valid.
        unsafe {
            (self.drain)(self.pcm);
        }
    }
}

impl Drop for AlsaOut {
    fn drop(&mut self) {
        // Safety: pcm valid for the handle's lifetime.
        unsafe {
            (self.drain)(self.pcm);
            (self.close)(self.pcm);
        }
    }
}