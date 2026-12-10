//! Timeline math + marker state tests (port of test_timeline.cpp's pure half).

use pengyos_vidclip::timeline::*;

fn mk(in_ms: i64, out_ms: i64) -> Markers {
    Markers { in_ms, out_ms }
}

// --- Pure geometry ---

#[test]
fn position_for_ms_endpoints() {
    assert_eq!(position_for_ms(0, 1000, 400.0), 0.0);
    assert_eq!(position_for_ms(1000, 1000, 400.0), 400.0);
}

#[test]
fn position_for_ms_midpoint() {
    assert_eq!(position_for_ms(500, 1000, 400.0), 200.0);
    assert_eq!(position_for_ms(250, 1000, 400.0), 100.0);
    // 33.3% of 400 = 133.2 -> 133
    assert_eq!(position_for_ms(333, 1000, 400.0), 133.0);
}

#[test]
fn position_for_ms_clamps_and_degenerate() {
    assert_eq!(position_for_ms(-500, 1000, 400.0), 0.0);
    assert_eq!(position_for_ms(5000, 1000, 400.0), 400.0);
    assert_eq!(position_for_ms(1234, 0, 400.0), 0.0); // no duration
    assert_eq!(position_for_ms(1234, 1000, 0.0), 0.0); // no width
}

#[test]
fn ms_for_position_endpoints() {
    assert_eq!(ms_for_position(0.0, 1000, 400.0), 0);
    // x is clamped to width-1: 399 * 1000/400 = 997.5 -> 998
    assert_eq!(ms_for_position(400.0, 1000, 400.0), 998);
    assert_eq!(ms_for_position(5000.0, 1000, 400.0), 998);
    assert_eq!(ms_for_position(-10.0, 1000, 400.0), 0);
}

#[test]
fn ms_for_position_roundtrip() {
    let duration = 30000; // 30 s
    let width = 800.0;
    let tol = duration / 800 + 2;
    for ms in [1000, 5000, 15000, 20000, 29999] {
        let x = position_for_ms(ms, duration, width);
        let back = ms_for_position(x, duration, width);
        assert!(
            (back - ms).abs() <= tol,
            "roundtrip {ms} -> {x} -> {back}"
        );
    }
}

#[test]
fn clamp_marker_bounds() {
    assert_eq!(clamp_marker(500, 1000), 500);
    assert_eq!(clamp_marker(-5, 1000), 0);
    assert_eq!(clamp_marker(9999, 1000), 1000);
    assert_eq!(clamp_marker(777, 0), 0);
}

#[test]
fn resolve_in_follows_out() {
    // IN below OUT: no change
    assert_eq!(resolve_in(1000, 2000, 10000), mk(1000, 2000));
    // IN past OUT pushes OUT
    assert_eq!(resolve_in(3000, 2000, 10000), mk(3000, 3000));
    // IN beyond duration clamps, OUT follows to clamp
    assert_eq!(resolve_in(99999, 2000, 10000), mk(10000, 10000));
    // Negative IN clamps to 0
    assert_eq!(resolve_in(-1, 500, 10000), mk(0, 500));
}

#[test]
fn resolve_out_follows_in() {
    assert_eq!(resolve_out(9000, 1000, 10000), mk(1000, 9000));
    // OUT before IN pulls IN
    assert_eq!(resolve_out(500, 1000, 10000), mk(500, 500));
    assert_eq!(resolve_out(-1, 1000, 10000), mk(0, 0));
}

#[test]
fn resolve_clamps_both() {
    assert_eq!(resolve_in(15000, -20, 10000), mk(10000, 10000));
    assert_eq!(resolve_out(20000, 15000, 10000), mk(10000, 10000));
    assert_eq!(resolve_in(-5, 15000, 10000), mk(0, 10000));
}

// --- Frame snapping ---

#[test]
fn snap_to_frame_unknown_fps_noop() {
    assert_eq!(snap_to_frame(1234, 0.0), 1234);
    assert_eq!(snap_to_frame(1234, -5.0), 1234);
}

#[test]
fn snap_to_frame_whole_frames() {
    // fps=25 -> frame period 40 ms.
    assert_eq!(snap_to_frame(0, 25.0), 0);
    assert_eq!(snap_to_frame(19, 25.0), 0); // < half frame
    assert_eq!(snap_to_frame(21, 25.0), 40); // > half frame
    assert_eq!(snap_to_frame(40, 25.0), 40);
    assert_eq!(snap_to_frame(59, 25.0), 40);
    assert_eq!(snap_to_frame(61, 25.0), 80);
    assert_eq!(snap_to_frame(99, 25.0), 80);
    assert_eq!(snap_to_frame(101, 25.0), 120);
}

#[test]
fn snap_to_frame_real_world_30fps() {
    // fps=30 -> frame period ~33.33 ms.
    assert_eq!(snap_to_frame(0, 30.0), 0);
    assert_eq!(snap_to_frame(16, 30.0), 0);
    assert_eq!(snap_to_frame(33, 30.0), 33);
    assert_eq!(snap_to_frame(49, 30.0), 33);
    assert_eq!(snap_to_frame(51, 30.0), 67);
    assert_eq!(snap_to_frame(66, 30.0), 67);
    assert_eq!(snap_to_frame(84, 30.0), 100);
}

#[test]
fn nearest_frame_ms_matches_snap() {
    assert_eq!(nearest_frame_ms(51, 30.0), 67);
    assert_eq!(nearest_frame_ms(51, 0.0), 51);
}

// --- TimelineModel state machine ---

#[test]
fn model_default_full_range() {
    let m = TimelineModel::new();
    assert_eq!(m.duration_ms, 0);
    assert_eq!(m.markers, mk(0, 0));
}

#[test]
fn model_set_duration_resets_markers() {
    let mut m = TimelineModel::new();
    m.set_in_point(5000);
    m.set_duration(10000);
    assert_eq!(m.markers.in_ms, 0);
    assert_eq!(m.markers.out_ms, 10000);

    // Negative duration clamps to 0.
    m.set_duration(-5);
    assert_eq!(m.duration_ms, 0);
    assert_eq!(m.markers.out_ms, 0);
}

#[test]
fn model_set_in_out_follow() {
    let mut m = TimelineModel::new();
    m.set_duration(10000);

    let (v, out) = m.set_in_point(3000);
    assert_eq!(v, 3000);
    assert_eq!(out, None); // OUT untouched
    assert_eq!(m.markers, mk(3000, 10000));

    m.set_out_point(4000);
    assert_eq!(m.markers, mk(3000, 4000));

    // Push IN past OUT: OUT follows.
    let (v, out) = m.set_in_point(9000);
    assert_eq!(v, 9000);
    assert_eq!(out, Some(9000));
    assert_eq!(m.markers, mk(9000, 9000));

    // Pull OUT before IN: IN follows.
    let (v, in_ms) = m.set_out_point(2000);
    assert_eq!(v, 2000);
    assert_eq!(in_ms, Some(2000));
    assert_eq!(m.markers, mk(2000, 2000));
}

#[test]
fn model_set_playhead_clamps_and_snaps() {
    let mut m = TimelineModel::new();
    m.set_duration(1000);
    m.set_playhead(123);
    assert_eq!(m.playhead_ms, 123);
    m.set_playhead(99999);
    assert_eq!(m.playhead_ms, 1000);
    m.set_playhead(-10);
    assert_eq!(m.playhead_ms, 0);

    // With a frame rate: snapping applies.
    m.set_duration(10000);
    m.set_frame_rate(25.0); // 40 ms/frame
    m.set_playhead(5002);
    assert_eq!(m.playhead_ms, 5000); // 125.05 -> frame 125
    m.set_playhead(5021);
    assert_eq!(m.playhead_ms, 5040); // 125.525 -> frame 126
}

#[test]
fn model_set_frame_rate_resnaps_existing() {
    let mut m = TimelineModel::new();
    m.set_duration(10000);
    m.set_playhead(5022);
    m.set_in_point(5010);
    m.set_out_point(9010);
    m.set_frame_rate(25.0);
    assert_eq!(m.playhead_ms, 5040); // 125.55 -> frame 126
    assert_eq!(m.markers.in_ms, 5000); // 125.25 -> frame 125
    assert_eq!(m.markers.out_ms, 9000); // 225.25 -> frame 225
    assert!(m.markers.in_ms <= m.markers.out_ms);
}

#[test]
fn model_set_frame_rate_clamps_negative() {
    let mut m = TimelineModel::new();
    m.set_frame_rate(-3.0);
    assert_eq!(m.fps, 0.0);
}

#[test]
fn model_grab_target_out_wins_on_overlap() {
    let mut m = TimelineModel::new();
    m.set_duration(10000);
    // Width 400: IN at 2500 -> x=100, OUT at 5000 -> x=200.
    m.set_in_point(2500);
    m.set_out_point(5000);
    assert_eq!(m.grab_target(100.0, 400.0), Some(Grab::In));
    assert_eq!(m.grab_target(200.0, 400.0), Some(Grab::Out));
    assert_eq!(m.grab_target(300.0, 400.0), Some(Grab::Track));
    // Both markers at the same x: OUT wins (Qt semantics).
    m.set_in_point(5000);
    assert_eq!(m.grab_target(200.0, 400.0), Some(Grab::Out));
    // No duration: no grabs.
    let empty = TimelineModel::new();
    assert_eq!(empty.grab_target(200.0, 400.0), None);
}

#[test]
fn model_press_and_drag_flow() {
    let mut m = TimelineModel::new();
    m.set_duration(10000);
    // No frame rate set (like the Qt widget interaction tests): values pass
    // through unsnapped, so the pixel math is exact.

    // Press on the track at x=201 of 400 -> 5025 ms.
    let scrub = m.press(201.0, 400.0);
    assert_eq!(scrub, Some(5025));
    assert_eq!(m.playhead_ms, 5025);
    assert_eq!(m.drag, Some(Grab::Track));

    // Drag moves the playhead again.
    let r = m.move_drag(100.0, 400.0);
    assert_eq!(r, Some(DragResult::Scrub(2500)));
    assert_eq!(m.playhead_ms, 2500);

    // Release ends the drag.
    m.release();
    assert_eq!(m.drag, None);

    // Press without duration is ignored.
    let mut empty = TimelineModel::new();
    assert_eq!(empty.press(200.0, 400.0), None);
}

#[test]
fn model_marker_drag_follows() {
    let mut m = TimelineModel::new();
    m.set_duration(10000);
    m.set_in_point(2500); // x = 100
    m.set_out_point(5000); // x = 200

    // Grab the IN handle and drag to x=350 (8750 ms) -> OUT follows.
    assert_eq!(m.press(100.0, 400.0), None); // handle grab, not a scrub
    assert_eq!(m.drag, Some(Grab::In));
    let r = m.move_drag(350.0, 400.0);
    match r {
        Some(DragResult::In { ms, out }) => {
            assert_eq!(ms, 8750);
            assert_eq!(out, Some(8750));
        }
        other => panic!("expected In drag, got {other:?}"),
    }
    assert_eq!(m.markers, mk(8750, 8750));
}