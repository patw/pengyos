//! Acoustic model: run the ONNX graph per chunk and stitch the utterance the way the reference does
//! (start-pause trim, end-token frames cut, 5 ms fades, 0.15 s between chunks).
use std::path::Path;

use tract_onnx::prelude::*;

pub const SAMPLE_RATE: usize = 24000;

type Plan = std::sync::Arc<TypedRunnableModel>;

pub struct Synth {
    plan: Plan,
    pub voices: Vec<(String, Vec<f32>, usize)>,
}

/// numpy's round(): half to even.
fn round_half_even(x: f64) -> i64 {
    let f = x.floor();
    let d = x - f;
    if d > 0.5 {
        (f + 1.0) as i64
    } else if d < 0.5 {
        f as i64
    } else if (f as i64) % 2 == 0 {
        f as i64
    } else {
        (f + 1.0) as i64
    }
}

extern "C" {
    /// glibc: hand freed heap pages back to the kernel.
    fn malloc_trim(pad: usize) -> i32;
}

/// Give freed heap pages back to the kernel, so what was dropped stops
/// counting against the process.
pub fn release_heap() {
    unsafe { malloc_trim(0) };
}

/// Threads for tract's matrix products: `threads` if set, else the machine's,
/// at most 8 (measured on a Ryzen 6800H: 8 and 16 run equally fast).
pub fn thread_count(threads: usize) -> usize {
    if threads > 0 {
        return threads;
    }
    std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1).min(8)
}

impl Synth {
    /// Load and optimise the model once for any token count. Takes ~3 s on a
    /// laptop; [`Synth::run`] then reuses the plan for every chunk.
    pub fn new(model: impl AsRef<Path>, voices: Vec<(String, Vec<f32>, usize)>, threads: usize) -> anyhow::Result<Synth> {
        if !model.as_ref().exists() {
            anyhow::bail!(crate::missing_model_message(&model.as_ref().display().to_string()));
        }
        let n = thread_count(threads);
        if n > 1 {
            tract_linalg::multithread::set_default_executor(tract_linalg::multithread::Executor::multithread(n));
        }
        let mut m = tract_onnx::onnx()
            .model_for_path(model.as_ref())
            .map_err(|e| anyhow::anyhow!("loading model {}: {e:#}", model.as_ref().display()))?;
        let tokens = m.symbols.sym("tokens");
        m.set_input_fact(0, InferenceFact::dt_shape(i64::datum_type(), tvec![1.to_dim(), tokens.to_dim()]))?;
        m.set_input_fact(1, InferenceFact::dt_shape(f32::datum_type(), tvec![1, 256]))?;
        m.set_input_fact(2, InferenceFact::dt_shape(f32::datum_type(), tvec![1]))?;
        let plan = m
            .into_typed()
            .and_then(|m| m.into_optimized())
            .and_then(|m| m.into_runnable())
            .map_err(|e| anyhow::anyhow!("preparing model: {e:#}"))?;
        // Parsing and optimising leave ~110 MB of freed heap that glibc keeps.
        unsafe { malloc_trim(0) };
        Ok(Synth { plan, voices })
    }

    fn run(&mut self, tokens: &[i64], style: &[f32], speed: f32) -> anyhow::Result<(Vec<f32>, Vec<i64>)> {
        let ids = tract_ndarray::Array2::from_shape_vec((1, tokens.len()), tokens.to_vec())?;
        let sty = tract_ndarray::Array2::from_shape_vec((1, style.len()), style.to_vec())?;
        let spd = tract_ndarray::Array1::from_vec(vec![speed]);
        let out = self
            .plan
            .run(tvec!(ids.into_tensor().into(), sty.into_tensor().into(), spd.into_tensor().into()))
            .map_err(|e| anyhow::anyhow!("run: {e:#}"))?;
        let wav = out[0].to_plain_array_view::<f32>()?.iter().copied().collect();
        // tract carries the durations as symbolic integers (TDim).
        let dur = out[1].cast_to::<i64>()?.to_plain_array_view::<i64>()?.iter().copied().collect();
        // The decoder's scratch (hundreds of MB for a long chunk) is freed now.
        unsafe { malloc_trim(0) };
        Ok((wav, dur))
    }

    /// style row for a token sequence: one row per input length.
    pub fn style_for(&self, voice: &str, len: usize) -> Vec<f32> {
        let (_, data, cols) = self
            .voices
            .iter()
            .find(|(k, _, _)| k == voice)
            .unwrap_or_else(|| panic!("no voice {voice}"));
        let cols = *cols;
        let row = (len.min(data.len() / cols.max(1))).saturating_sub(1);
        data[row * cols..(row + 1) * cols].to_vec()
    }

    /// Cut the leading pause (unless `keep_start`) and the end-token frames,
    /// then apply 5 ms fades, as the reference does.
    fn trim(wav: Vec<f32>, dur: &[i64], keep_start: bool) -> Vec<f32> {
        if dur.is_empty() {
            return wav;
        }
        let w: Vec<f32> = wav.iter().map(|v| v.clamp(-1.0, 1.0)).collect();
        let total: i64 = dur.iter().sum();
        let len = w.len();
        let spf = round_half_even(len as f64 / (total.max(1)) as f64).max(1) as usize;
        let lead = if keep_start { 0 } else { (dur[0].max(1) - 1) as usize * spf };
        let trail = (dur[dur.len() - 1].max(1) - 1) as usize * spf;
        let mut w = w;
        if lead + trail + spf < len {
            let end = if trail > 0 { len - trail } else { len };
            let start = lead.min(end);
            w = w[start..end].to_vec();
        }
        let f = (120usize).min(w.len() / 8);
        if f > 1 {
            for i in 0..f {
                w[i] *= i as f32 / (f - 1) as f32;
            }
            for i in 0..f {
                let idx = w.len() - 1 - i;
                w[idx] *= i as f32 / (f - 1) as f32;
            }
        }
        w
    }

    /// One chunk's audio, trimmed and faded like [`Synth::synthesize`] does,
    /// for callers that stream chunk by chunk (the speech-dispatcher module).
    pub fn render_chunk(&mut self, tokens: &[i64], voice: &str, speed: f32, first: bool) -> anyhow::Result<Vec<f32>> {
        let style = self.style_for(voice, tokens.len());
        let (wav, dur) = self.run(tokens, &style, speed)?;
        Ok(Self::trim(wav, &dur, first))
    }

    /// Every chunk, each followed by its pause (none after the last).
    pub fn synthesize(&mut self, chunks: &[(Vec<i64>, usize)], voice: &str, speed: f32) -> anyhow::Result<Vec<f32>> {
        let mut out: Vec<f32> = Vec::new();
        let mut gap = 0;
        for (i, (tok, gap_after)) in chunks.iter().enumerate() {
            out.extend(std::iter::repeat_n(0.0f32, gap));
            out.extend(self.render_chunk(tok, voice, speed, i == 0)?);
            gap = *gap_after;
        }
        Ok(out)
    }
}

pub mod wav {
    /// Write 16-bit PCM mono; libsndfile's scaling is x*32768 clamped to i16.
    pub fn write(path: &str, samples: &[f32], rate: usize) -> std::io::Result<()> {
        let data_len = samples.len() * 2;
        let mut buf: Vec<u8> = Vec::with_capacity(44 + data_len);
        buf.extend_from_slice(b"RIFF");
        buf.extend_from_slice(&((36 + data_len) as u32).to_le_bytes());
        buf.extend_from_slice(b"WAVEfmt ");
        buf.extend_from_slice(&16u32.to_le_bytes());
        buf.extend_from_slice(&1u16.to_le_bytes()); // PCM
        buf.extend_from_slice(&1u16.to_le_bytes()); // mono
        buf.extend_from_slice(&(rate as u32).to_le_bytes());
        buf.extend_from_slice(&(rate as u32 * 2).to_le_bytes());
        buf.extend_from_slice(&2u16.to_le_bytes());
        buf.extend_from_slice(&16u16.to_le_bytes());
        buf.extend_from_slice(b"data");
        buf.extend_from_slice(&(data_len as u32).to_le_bytes());
        for s in samples {
            let v = (s.clamp(-1.0, 1.0) * 32768.0).round();
            let v = v.clamp(-32768.0, 32767.0) as i16;
            buf.extend_from_slice(&v.to_le_bytes());
        }
        std::fs::write(path, buf)
    }
}
