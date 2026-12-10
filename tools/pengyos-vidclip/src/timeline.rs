//! Scrubber math and marker state (port of TimelineWidget).
//!
//! All ms<->pixel mapping, frame snapping and IN/OUT follow semantics are pure
//! helpers plus a small [`TimelineModel`] state machine, so they are fully
//! unit-testable without a window.

/// A consistent IN/OUT pair (always IN <= OUT, clamped to [0, duration]).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub struct Markers {
    pub in_ms: i64,
    pub out_ms: i64,
}

/// Radius (px) around a marker handle that counts as a handle grab.
pub const HIT_RADIUS: f32 = 6.0;
/// Default track height (px).
pub const DEFAULT_HEIGHT: f32 = 64.0;

/// What a press on the track grabbed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Grab {
    In,
    Out,
    Track,
}

/// Clamp an arbitrary ms value to [0, duration_ms] (0 when duration <= 0).
pub fn clamp_marker(ms: i64, duration_ms: i64) -> i64 {
    if duration_ms <= 0 {
        return 0;
    }
    ms.clamp(0, duration_ms)
}

/// Snap ms to the nearest whole frame at `fps` (frames/sec). Returns ms
/// unchanged when `fps <= 0` (unknown rate). Rounding is half-away-from-zero,
/// matching Qt's `qRound64`.
pub fn snap_to_frame(ms: i64, fps: f64) -> i64 {
    if fps <= 0.0 {
        return ms;
    }
    let frame_ms = 1000.0 / fps;
    let frame = (ms as f64 / frame_ms).round() as i64;
    (frame as f64 * frame_ms).round() as i64
}

/// ms -> pixel x on a track `width` px wide for a clip of `duration_ms`.
pub fn position_for_ms(ms: i64, duration_ms: i64, width: f32) -> f32 {
    if duration_ms <= 0 || width <= 0.0 {
        return 0.0;
    }
    let clamped = clamp_marker(ms, duration_ms);
    (clamped as f64 * width as f64 / duration_ms as f64).round() as f32
}

/// pixel x -> ms on a track `width` px wide for a clip of `duration_ms`.
pub fn ms_for_position(x: f32, duration_ms: i64, width: f32) -> i64 {
    if duration_ms <= 0 || width <= 0.0 {
        return 0;
    }
    let clamped = x.clamp(0.0, width - 1.0);
    (clamped as f64 * duration_ms as f64 / width as f64).round() as i64
}

/// Resolve a new IN position against the current OUT (IN pushes OUT out).
pub fn resolve_in(in_ms: i64, out_ms: i64, duration_ms: i64) -> Markers {
    let mut m = Markers {
        in_ms: clamp_marker(in_ms, duration_ms),
        out_ms: clamp_marker(out_ms, duration_ms),
    };
    if m.in_ms > m.out_ms {
        m.out_ms = m.in_ms;
    }
    m
}

/// Resolve a new OUT position against the current IN (OUT pulls IN in).
pub fn resolve_out(out_ms: i64, in_ms: i64, duration_ms: i64) -> Markers {
    let mut m = Markers {
        out_ms: clamp_marker(out_ms, duration_ms),
        in_ms: clamp_marker(in_ms, duration_ms),
    };
    if m.out_ms < m.in_ms {
        m.in_ms = m.out_ms;
    }
    m
}

/// Map a millisecond offset to a whole-frame offset given `fps`, rounding to
/// the nearest frame (pure helper exposed for tests; mirrors
/// ScrubPreview::nearestFrameMs).
pub fn nearest_frame_ms(ms: i64, fps: f64) -> i64 {
    snap_to_frame(ms, fps)
}

/// Headless timeline state: duration, frame rate, markers, playhead and the
/// current drag. Mirrors TimelineWidget's state + setters; the GUI layer feeds
/// it mouse events and renders from it.
#[derive(Clone, Debug)]
pub struct TimelineModel {
    pub duration_ms: i64,
    /// 0.0 = unknown frame rate (no snapping).
    pub fps: f64,
    pub markers: Markers,
    pub playhead_ms: i64,
    pub drag: Option<Grab>,
}

impl Default for TimelineModel {
    fn default() -> Self {
        Self {
            duration_ms: 0,
            fps: 0.0,
            markers: Markers::default(),
            playhead_ms: 0,
            drag: None,
        }
    }
}

impl TimelineModel {
    pub fn new() -> Self {
        Self::default()
    }

    /// Set the clip duration; resets markers to the full range.
    pub fn set_duration(&mut self, ms: i64) {
        self.duration_ms = ms.max(0);
        self.playhead_ms = clamp_marker(self.playhead_ms, self.duration_ms);
        self.markers = Markers {
            in_ms: 0,
            out_ms: self.duration_ms,
        };
    }

    /// Set the frame rate; re-snaps the already-set values to the new grid.
    /// Negative rates clamp to 0 (unknown).
    pub fn set_frame_rate(&mut self, fps: f64) {
        let next = fps.max(0.0);
        if (next - self.fps).abs() < f64::EPSILON {
            return;
        }
        self.fps = next;
        self.playhead_ms = snap_to_frame(clamp_marker(self.playhead_ms, self.duration_ms), self.fps);
        let mut m = resolve_out(self.markers.out_ms, self.markers.in_ms, self.duration_ms);
        m.in_ms = snap_to_frame(m.in_ms, self.fps);
        m.out_ms = snap_to_frame(m.out_ms, self.fps);
        if m.in_ms > m.out_ms {
            m.out_ms = m.in_ms;
        }
        self.markers = m;
    }

    pub fn set_playhead(&mut self, ms: i64) {
        self.playhead_ms = snap_to_frame(clamp_marker(ms, self.duration_ms), self.fps);
    }

    /// Set IN; returns (in, Some(out)) when OUT was pushed as a consequence.
    pub fn set_in_point(&mut self, ms: i64) -> (i64, Option<i64>) {
        let snapped = snap_to_frame(ms, self.fps);
        let old_out = self.markers.out_ms;
        let next = resolve_in(snapped, self.markers.out_ms, self.duration_ms);
        self.markers = next;
        let out_changed = (next.out_ms != old_out).then_some(next.out_ms);
        (next.in_ms, out_changed)
    }

    /// Set OUT; returns (out, Some(in)) when IN was pulled as a consequence.
    pub fn set_out_point(&mut self, ms: i64) -> (i64, Option<i64>) {
        let snapped = snap_to_frame(ms, self.fps);
        let old_in = self.markers.in_ms;
        let next = resolve_out(snapped, self.markers.in_ms, self.duration_ms);
        self.markers = next;
        let in_changed = (next.in_ms != old_in).then_some(next.in_ms);
        (next.out_ms, in_changed)
    }

    /// Back to the full range [0, duration].
    pub fn clear_markers(&mut self) {
        self.markers = Markers {
            in_ms: 0,
            out_ms: self.duration_ms,
        };
    }

    pub fn in_x(&self, width: f32) -> f32 {
        position_for_ms(self.markers.in_ms, self.duration_ms, width)
    }

    pub fn out_x(&self, width: f32) -> f32 {
        position_for_ms(self.markers.out_ms, self.duration_ms, width)
    }

    pub fn playhead_x(&self, width: f32) -> f32 {
        position_for_ms(self.playhead_ms, self.duration_ms, width)
    }

    /// Decide what a press at pixel `x` grabs (OUT wins on overlap, mirroring
    /// the Qt widget). `None` when no duration is loaded.
    pub fn grab_target(&self, x: f32, width: f32) -> Option<Grab> {
        if self.duration_ms <= 0 {
            return None;
        }
        if (x - self.out_x(width)).abs() <= HIT_RADIUS {
            Some(Grab::Out)
        } else if (x - self.in_x(width)).abs() <= HIT_RADIUS {
            Some(Grab::In)
        } else {
            Some(Grab::Track)
        }
    }

    /// Press handler: returns the scrub target when the track itself was
    /// grabbed (mirrors `mousePressEvent` + `scrubAt`).
    pub fn press(&mut self, x: f32, width: f32) -> Option<i64> {
        let grab = self.grab_target(x, width)?;
        self.drag = Some(grab);
        match grab {
            Grab::Track => {
                self.scrub_at(x, width);
                Some(self.playhead_ms)
            }
            _ => None,
        }
    }

    /// Move handler while a drag is active. Returns the new marker position
    /// (In/Out) or the scrub target (Track).
    pub fn move_drag(&mut self, x: f32, width: f32) -> Option<DragResult> {
        match self.drag? {
            Grab::In => {
                let ms = ms_for_position(x, self.duration_ms, width);
                let (v, out) = self.set_in_point(ms);
                Some(DragResult::In { ms: v, out })
            }
            Grab::Out => {
                let ms = ms_for_position(x, self.duration_ms, width);
                let (v, in_ms) = self.set_out_point(ms);
                Some(DragResult::Out { ms: v, in_ms })
            }
            Grab::Track => {
                self.scrub_at(x, width);
                Some(DragResult::Scrub(self.playhead_ms))
            }
        }
    }

    pub fn release(&mut self) {
        self.drag = None;
    }

    /// Move the playhead to pixel x and return the actually-set (clamped +
    /// frame-snapped) position, mirroring `scrubAt`.
    fn scrub_at(&mut self, x: f32, width: f32) {
        self.set_playhead(ms_for_position(x, self.duration_ms, width));
    }
}

/// Result of dragging a marker or the track.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DragResult {
    /// IN moved to `ms`; `out` is Some when OUT followed.
    In { ms: i64, out: Option<i64> },
    /// OUT moved to `ms`; `in_ms` is Some when IN followed.
    Out { ms: i64, in_ms: Option<i64> },
    /// The playhead moved to `ms`.
    Scrub(i64),
}