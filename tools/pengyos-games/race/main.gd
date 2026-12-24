extends Node2D
## Polar Position — Atari Pole Position pseudo-3D arctic grand prix racer (Godot 4.8).
## Left/Right or A/D: steer | Up/W: accelerate | Down/S: brake
## Shift / Space / E / Gamepad A: toggle LO/HI gear | R/F2: restart | M: mute | G: Remix.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "race"
const SEG_LEN := 200.0
const DRAW_DIST := 110
const TOTAL_SEGS := 640
const TOTAL_LAPS := 3
const MAX_LO_SPD := 215.0
const MAX_HI_SPD := 345.0

enum State { READY, RACING, FINISHED, TIME_UP }

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var lap: int = 1
var time_left: float = 55.0
var high_gear: bool = false

var track_z: float = 0.0
var player_x: float = 0.0  # -1.0 .. +1.0 is road, >1.0 is snowy shoulder
var speed: float = 0.0
var steer_vis: float = 0.0
var crash_t: float = 0.0
var sky_offset: float = 0.0
var shake: float = 0.0
var elapsed: float = 0.0
var engine_t: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0

# Track segments: [{curve, hill, prop_side, prop_kind}]
var segments: Array[Dictionary] = []
# Rival sled-racers: [{z, x, spd, col, name}]
var rivals: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var floaters: Array[Dictionary] = []

var _rng := RandomNumberGenerator.new()
var _font: Font

func _ready() -> void:
	Shell.apply_default_window_size()
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = SfxScript.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	_build_track()
	_reset_race(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_reset_race(true)
	speed = 180.0
	for _i in 25:
		_step_race(0.016)
	assert(segments.size() == TOTAL_SEGS, "track segments missing")
	assert(track_z > 0.0, "kart did not advance")
	print("SMOKE_OK race z=%.1f speed=%.1f rivals=%d" % [track_z, speed, rivals.size()])
	get_tree().quit(0)

func _build_track() -> void:
	segments.clear()
	for i in TOTAL_SEGS:
		var curve: float = 0.0
		var hill: float = 0.0
		if i >= 40 and i < 110:
			curve = 2.6 * sin(float(i - 40) / 70.0 * PI)
		elif i >= 140 and i < 230:
			curve = -3.4 * sin(float(i - 140) / 90.0 * PI)
			hill = 0.55 * sin(float(i - 140) / 45.0 * PI)
		elif i >= 260 and i < 350:
			curve = 3.8 * sin(float(i - 260) / 90.0 * PI)
		elif i >= 380 and i < 470:
			curve = -2.8 * sin(float(i - 380) / 90.0 * PI)
			hill = -0.45 * sin(float(i - 380) / 45.0 * PI)
		elif i >= 500 and i < 590:
			curve = 4.2 * sin(float(i - 500) / 90.0 * PI)
		var prop_side: int = 0
		var prop_kind: String = "tree"
		if i % 8 == 0:
			prop_side = -1 if (i / 8) % 2 == 0 else 1
			prop_kind = "sign" if i % 32 == 0 else "tree"
		segments.append({
			"curve": curve, "hill": hill,
			"prop_side": prop_side, "prop_kind": prop_kind,
		})

func _reset_race(start_now: bool) -> void:
	state = State.RACING if start_now else State.READY
	score = 0
	lap = 1
	time_left = 55.0
	high_gear = false
	track_z = 0.0
	player_x = 0.0
	speed = 0.0
	steer_vis = 0.0
	crash_t = 0.0
	sky_offset = 0.0
	particles.clear()
	floaters.clear()
	rivals.clear()
	var colors: Array[Color] = [
		Color(1.0, 0.34, 0.30), Color(0.98, 0.80, 0.24), Color(0.36, 0.94, 0.58),
		Color(0.84, 0.46, 1.0), Color(1.0, 0.56, 0.22), Color(0.45, 0.88, 1.0),
	]
	for i in 14:
		rivals.append({
			"z": float(i + 1) * (float(TOTAL_SEGS) * SEG_LEN / 15.0),
			"x": _rng.randf_range(-0.62, 0.62),
			"spd": _rng.randf_range(135.0, 235.0),
			"col": colors[i % colors.size()],
		})

func _spawn_snow_burst(pos: Vector2, col: Color, count: int = 18) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(60.0, 240.0)
		particles.append({
			"pos": pos, "vel": Vector2(cos(a), sin(a)) * s,
			"col": col, "life": _rng.randf_range(0.3, 0.7), "max_life": 0.7,
			"r": _rng.randf_range(2.5, 5.5),
		})

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			KEY_R, KEY_F2: _reset_race(true)
			KEY_SPACE, KEY_ENTER:
				if state != State.RACING:
					_reset_race(true)
				else:
					high_gear = not high_gear
					sfx.play_click(1.35 if high_gear else 0.85)
			KEY_SHIFT, KEY_E, KEY_X:
				if state == State.RACING:
					high_gear = not high_gear
					sfx.play_click(1.35 if high_gear else 0.85)
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]:
			if state != State.RACING:
				_reset_race(true)
			else:
				high_gear = not high_gear
				sfx.play_click(1.35 if high_gear else 0.85)
		elif event.button_index == JOY_BUTTON_BACK:
			_reset_race(true)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 26.0)
	var i: int = particles.size() - 1
	while i >= 0:
		particles[i]["life"] = float(particles[i]["life"]) - dt
		if float(particles[i]["life"]) <= 0.0:
			particles.remove_at(i)
		else:
			particles[i]["pos"] = (particles[i]["pos"] as Vector2) + (particles[i]["vel"] as Vector2) * dt
		i -= 1
	var fi: int = floaters.size() - 1
	while fi >= 0:
		floaters[fi]["life"] = float(floaters[fi]["life"]) - dt
		if float(floaters[fi]["life"]) <= 0.0:
			floaters.remove_at(fi)
		else:
			var fp: Vector2 = floaters[fi]["pos"]
			fp.y -= dt * 36.0
			floaters[fi]["pos"] = fp
		fi -= 1
	if state == State.RACING:
		_step_race(dt)
	queue_redraw()

func _step_race(dt: float) -> void:
	time_left = maxf(0.0, time_left - dt)
	if time_left <= 0.0:
		state = State.TIME_UP
		sfx.play_lose()
		return

	if crash_t > 0.0:
		crash_t = maxf(0.0, crash_t - dt)
		speed = maxf(0.0, speed - 360.0 * dt)
		return

	var steer: float = 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		steer -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		steer += 1.0
	var ax: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	if absf(ax) > 0.2:
		steer = clampf(steer + ax, -1.0, 1.0)
	steer_vis = lerpf(steer_vis, steer, minf(1.0, dt * 12.0))

	var gas: bool = Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP) or Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER)
	var brake: bool = Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN)

	var max_s: float = MAX_HI_SPD if high_gear else MAX_LO_SPD
	# Auto-downshift if bogged down in HI gear, auto-upshift hint at top of LO
	var accel: float = (130.0 if (not high_gear or speed > 130.0) else 52.0)
	if gas:
		speed = minf(max_s, speed + accel * dt)
	elif brake:
		speed = maxf(0.0, speed - 290.0 * dt)
	else:
		speed = maxf(0.0, speed - 68.0 * dt)

	# Off-road snowbank drag
	var offroad: bool = absf(player_x) > 1.05
	if offroad and speed > 115.0:
		speed = maxf(115.0, speed - 220.0 * dt)
		shake = maxf(shake, 2.5)

	var track_len: float = float(TOTAL_SEGS) * SEG_LEN
	var prev_z: float = track_z
	track_z += speed * 26.0 * dt
	score += int(speed * dt * 1.4)
	if score > best:
		best = score
		Shell.save_best(SLUG, best)

	# Lap crossing!
	if track_z >= track_len:
		track_z -= track_len
		lap += 1
		if lap > TOTAL_LAPS:
			var bonus: int = int(time_left) * 100
			score += bonus
			if score > best:
				best = score; Shell.save_best(SLUG, best)
			state = State.FINISHED
			sfx.play_win()
			return
		time_left = minf(75.0, time_left + 32.0)
		sfx.play_powerup()
		floaters.append({"pos": Vector2(400.0, 220.0), "text": "LAP %d! +32s" % lap, "col": Color(0.45, 1.0, 0.78), "life": 1.4})

	# Centrifugal curve pull + steering
	var cur_seg_idx: int = int(floor(track_z / SEG_LEN)) % TOTAL_SEGS
	var seg_curve: float = float(segments[cur_seg_idx]["curve"])
	var spd_ratio: float = speed / MAX_HI_SPD
	player_x += steer * (1.85 * clampf(spd_ratio + 0.15, 0.0, 1.0)) * dt
	player_x -= seg_curve * spd_ratio * spd_ratio * 0.42 * dt
	player_x = clampf(player_x, -2.1, 2.1)
	sky_offset += seg_curve * spd_ratio * 28.0 * dt

	# Engine hum tick
	if speed > 25.0:
		engine_t -= dt
		if engine_t <= 0.0:
			engine_t = lerpf(0.16, 0.055, spd_ratio)
			sfx.play_thruster_puff()

	# Advance rivals & check collisions
	var vp: Vector2 = get_viewport_rect().size
	for r in rivals:
		var rz: float = float(r["z"]) + float(r["spd"]) * 26.0 * dt
		if rz >= track_len:
			rz -= track_len
		r["z"] = rz
		var dz: float = rz - track_z
		if dz < -track_len * 0.5: dz += track_len
		elif dz > track_len * 0.5: dz -= track_len
		if absf(dz) < 170.0 and absf(float(r["x"]) - player_x) < 0.30:
			crash_t = 0.85
			speed = 0.0
			shake = 11.0
			sfx.play_explosion()
			_spawn_snow_burst(Vector2(vp.x * 0.5, vp.y * 0.80), Color(1.0, 0.55, 0.22), 22)
			floaters.append({"pos": Vector2(vp.x * 0.5 - 45.0, vp.y * 0.65), "text": "SPINOUT!", "col": Color(1.0, 0.40, 0.32), "life": 0.9})
			r["z"] = fmod(rz + 900.0, track_len)
			break
		# Overtake score bonus when passing a rival
		if prev_z < rz and track_z >= rz:
			score += 150
			sfx.play_score(1.2)
			floaters.append({"pos": Vector2(vp.x * 0.5 - 40.0, vp.y * 0.62), "text": "PASS +150!", "col": Color(1.0, 0.90, 0.36), "life": 0.75})

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var horizon_y: float = vp.y * 0.44 + sh.y

	# 1. Arctic twilight sky + aurora ribbon + parallax snowy mountain peaks
	draw_rect(Rect2(0.0, 0.0, vp.x, horizon_y + 4.0), Color(0.03, 0.07, 0.17))
	for a in 3:
		var pts := PackedVector2Array()
		for i in 24:
			var x: float = float(i) / 23.0 * vp.x
			var ay: float = 48.0 + float(a) * 28.0 + sin(x * 0.008 + elapsed * (0.9 + float(a) * 0.3) - sky_offset * 0.01) * 18.0
			pts.append(Vector2(x, ay))
		var acol: Color = Color(0.24, 0.92, 0.72, 0.18) if a == 0 else (Color(0.38, 0.68, 1.0, 0.15) if a == 1 else Color(0.72, 0.42, 0.98, 0.12))
		draw_polyline(pts, acol, 16.0)
	# Distant snowy alpine range
	var m_pts := PackedVector2Array([Vector2(0.0, horizon_y)])
	for i in 18:
		var mx: float = float(i) * (vp.x / 17.0)
		var peak: float = 34.0 + absf(sin(float(i) * 1.3 + sky_offset * 0.006)) * 68.0
		m_pts.append(Vector2(mx, horizon_y - peak))
	m_pts.append(Vector2(vp.x, horizon_y))
	draw_polygon(m_pts, PackedColorArray([Color(0.12, 0.24, 0.40)]))

	# Snowfield ground below horizon
	draw_rect(Rect2(0.0, horizon_y, vp.x, vp.y - horizon_y), Color(0.78, 0.89, 0.96))

	# 2. Smooth C1-continuous pseudo-3D scanline road projection!
	# Anchoring z_depth >= 0.45 and initializing dx/dy with -seg_pct prevents
	# any per-segment jump or track blur during cornering and keeps rivals rock-steady.
	var base_idx: int = int(floor(track_z / SEG_LEN)) % TOTAL_SEGS
	var seg_pct: float = fmod(track_z, SEG_LEN) / SEG_LEN
	var road_h: float = vp.y - horizon_y
	const CURVE_MUL := 0.012
	const HILL_MUL := 0.018
	var base_seg: Dictionary = segments[base_idx]
	var dx: float = -float(base_seg["curve"]) * seg_pct * CURVE_MUL
	var cam_x: float = 0.0
	var dy: float = -float(base_seg["hill"]) * seg_pct * HILL_MUL
	var cam_y: float = 0.0
	var projected: Array[Dictionary] = []
	var prev_y: float = vp.y + 80.0

	for n in range(0, DRAW_DIST + 1):
		var sidx: int = (base_idx + n) % TOTAL_SEGS
		var seg: Dictionary = segments[sidx]
		var z_depth: float = 1.45 + float(n) - seg_pct
		var scale: float = 1.0 / z_depth
		var raw_y: float = horizon_y + scale * road_h * 1.38 - cam_y * scale * road_h * 1.25
		var sy: float = minf(raw_y, prev_y)
		var clip_y: float = prev_y
		prev_y = sy
		var half_road: float = maxf(2.0, scale * vp.x * 0.72)
		var cx: float = vp.x * 0.5 + sh.x + (cam_x - player_x * 1.15) * half_road
		projected.append({
			"idx": sidx, "n": n, "y": sy, "raw_y": raw_y, "clip_y": clip_y,
			"cx": cx, "rw": half_road, "scale": scale,
			"prop_side": int(seg["prop_side"]), "prop_kind": str(seg["prop_kind"]),
		})
		dx += float(seg["curve"]) * CURVE_MUL
		cam_x += dx
		dy += float(seg["hill"]) * HILL_MUL
		cam_y += dy

	# Collect visible rival sled-karts with smooth sub-segment interpolation!
	var track_len: float = float(TOTAL_SEGS) * SEG_LEN
	var rivals_by_seg: Dictionary = {}
	for r in rivals:
		var dz: float = float(r["z"]) - track_z
		if dz < 0.0:
			dz += track_len
		var fseg: float = dz / SEG_LEN
		var i0: int = int(floor(fseg))
		var frac: float = fseg - float(i0)
		if i0 >= 0 and i0 + 1 < projected.size():
			var p0: Dictionary = projected[i0]
			var p1: Dictionary = projected[i0 + 1]
			var rx_c: float = lerpf(float(p0["cx"]), float(p1["cx"]), frac)
			var rw_c: float = lerpf(float(p0["rw"]), float(p1["rw"]), frac)
			var ry_c: float = lerpf(float(p0["raw_y"]), float(p1["raw_y"]), frac)
			var clip_c: float = lerpf(float(p0["clip_y"]), float(p1["clip_y"]), frac)
			if ry_c <= clip_c + 4.0 and ry_c <= vp.y + 50.0:
				var entry: Dictionary = {
					"fseg": fseg, "rx": rx_c + float(r["x"]) * rw_c,
					"ry": ry_c, "rw": clampf(rw_c * 0.30, 8.0, 108.0), "col": r["col"],
				}
				if not rivals_by_seg.has(i0):
					rivals_by_seg[i0] = []
				(rivals_by_seg[i0] as Array).append(entry)

	# Draw road strips, roadside props, and rival cars cleanly far-to-near!
	for pi in range(projected.size() - 1, 0, -1):
		var far: Dictionary = projected[pi]
		var near: Dictionary = projected[pi - 1]
		var y1: float = clampf(float(far["y"]), horizon_y - 24.0, vp.y + 40.0)
		var y2: float = clampf(float(near["y"]), horizon_y - 24.0, vp.y + 40.0)
		if y2 > y1:
			var sidx: int = int(near["idx"])
			var stripe: bool = (sidx / 3) % 2 == 0
			# Snowfield banding for speed sensation
			var snow_c: Color = Color(0.76, 0.88, 0.96) if stripe else Color(0.84, 0.93, 0.98)
			draw_rect(Rect2(0.0, y1, vp.x, y2 - y1 + 1.0), snow_c)

			var cx1: float = float(far["cx"]); var w1: float = float(far["rw"])
			var cx2: float = float(near["cx"]); var w2: float = float(near["rw"])
			# Red & white Atari snowbank curbs
			var curb_c: Color = Color(0.95, 0.24, 0.24) if stripe else Color(0.98, 0.98, 1.0)
			var cw1: float = w1 * 1.14; var cw2: float = w2 * 1.14
			draw_polygon(PackedVector2Array([
				Vector2(cx1 - cw1, y1), Vector2(cx1 + cw1, y1),
				Vector2(cx2 + cw2, y2), Vector2(cx2 - cw2, y2),
			]), PackedColorArray([curb_c]))
			# Icy asphalt road surface (checkered finish strip at segment 0..4!)
			var road_c: Color = Color(0.96, 0.96, 0.98) if sidx < 4 else (Color(0.20, 0.24, 0.32) if stripe else Color(0.24, 0.28, 0.36))
			draw_polygon(PackedVector2Array([
				Vector2(cx1 - w1, y1), Vector2(cx1 + w1, y1),
				Vector2(cx2 + w2, y2), Vector2(cx2 - w2, y2),
			]), PackedColorArray([road_c]))
			# Dashed lane divider lines
			if stripe and sidx >= 4:
				for lane_off in [-0.33, 0.33]:
					var lx1: float = cx1 + w1 * lane_off; var lx2: float = cx2 + w2 * lane_off
					var dw1: float = maxf(1.0, w1 * 0.025); var dw2: float = maxf(1.5, w2 * 0.025)
					draw_polygon(PackedVector2Array([
						Vector2(lx1 - dw1, y1), Vector2(lx1 + dw1, y1),
						Vector2(lx2 + dw2, y2), Vector2(lx2 - dw2, y2),
					]), PackedColorArray([Color(0.92, 0.95, 1.0, 0.78)]))

			# Roadside pine trees & PengyOS billboards
			var pside: int = int(far["prop_side"])
			if pside != 0:
				var sc: float = float(far["scale"])
				var px_p: float = cx1 + float(pside) * (w1 * 1.55)
				var ph: float = clampf(sc * 420.0, 8.0, 175.0)
				if str(far["prop_kind"]) == "sign":
					var sw: float = ph * 1.1
					draw_rect(Rect2(px_p - sw * 0.5, y1 - ph * 0.9, sw, ph * 0.55), Color(0.08, 0.22, 0.38))
					draw_rect(Rect2(px_p - sw * 0.5, y1 - ph * 0.9, sw, ph * 0.55), Color(0.45, 0.92, 1.0), false, 2.0)
					draw_rect(Rect2(px_p - 3.0, y1 - ph * 0.35, 6.0, ph * 0.35), Color(0.42, 0.46, 0.52))
				else:
					draw_polygon(PackedVector2Array([
						Vector2(px_p, y1 - ph), Vector2(px_p + ph * 0.38, y1 - ph * 0.22),
						Vector2(px_p - ph * 0.38, y1 - ph * 0.22),
					]), PackedColorArray([Color(0.10, 0.36, 0.28)]))
					draw_polygon(PackedVector2Array([
						Vector2(px_p, y1 - ph), Vector2(px_p + ph * 0.20, y1 - ph * 0.62),
						Vector2(px_p - ph * 0.20, y1 - ph * 0.62),
					]), PackedColorArray([Color(0.92, 0.97, 1.0)]))
					draw_rect(Rect2(px_p - ph * 0.07, y1 - ph * 0.22, ph * 0.14, ph * 0.22), Color(0.32, 0.22, 0.14))

		# Draw rivals in this segment slice (far-to-near inside slice)
		var seg_key: int = pi - 1
		if rivals_by_seg.has(seg_key):
			var bucket: Array = rivals_by_seg[seg_key]
			bucket.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["fseg"]) > float(b["fseg"]))
			for vr in bucket:
				var rx: float = float(vr["rx"])
				var ry: float = float(vr["ry"])
				var rw: float = float(vr["rw"])
				var rh: float = rw * 0.54
				var rcol: Color = vr["col"]
				# Ground shadow
				draw_rect(Rect2(rx - rw * 0.52, ry - rh * 0.10, rw * 1.04, rh * 0.14), Color(0.03, 0.06, 0.12, 0.45))
				# Rear tires
				draw_rect(Rect2(rx - rw * 0.56, ry - rh * 0.50, rw * 0.22, rh * 0.50), Color(0.08, 0.10, 0.14))
				draw_rect(Rect2(rx + rw * 0.34, ry - rh * 0.50, rw * 0.22, rh * 0.50), Color(0.08, 0.10, 0.14))
				# F1 chassis + rear wing
				draw_polygon(PackedVector2Array([
					Vector2(rx - rw * 0.38, ry - rh * 0.18), Vector2(rx + rw * 0.38, ry - rh * 0.18),
					Vector2(rx + rw * 0.24, ry - rh * 0.86), Vector2(rx - rw * 0.24, ry - rh * 0.86),
				]), PackedColorArray([rcol]))
				draw_rect(Rect2(rx - rw * 0.46, ry - rh * 0.58, rw * 0.92, rh * 0.18), rcol.lightened(0.28))
				# Driver helmet
				draw_circle(Vector2(rx, ry - rh * 0.92), maxf(2.0, rw * 0.15), Color(0.10, 0.15, 0.24))
				draw_circle(Vector2(rx, ry - rh * 0.94), maxf(1.2, rw * 0.09), Color(0.85, 0.95, 1.0, 0.7))

	# 4. Player Penguin Grand Prix F1 Sled-Kart!
	var kx: float = vp.x * 0.5 + steer_vis * 24.0 + sh.x
	var ky: float = vp.y * 0.86 + sin(elapsed * 22.0) * (1.2 if speed > 40.0 else 0.0) + sh.y
	var spin_off: float = sin(crash_t * 28.0) * 18.0 if crash_t > 0.0 else 0.0
	kx += spin_off
	# Ground shadow
	draw_rect(Rect2(kx - 60.0, ky + 4.0, 120.0, 10.0), Color(0.04, 0.08, 0.15, 0.45))
	# Wide rear tires with rolling tread band
	draw_rect(Rect2(kx - 58.0, ky - 24.0, 24.0, 34.0), Color(0.08, 0.10, 0.14))
	draw_rect(Rect2(kx + 34.0, ky - 24.0, 24.0, 34.0), Color(0.08, 0.10, 0.14))
	var tread_y: float = fmod(track_z * 0.08, 12.0)
	draw_rect(Rect2(kx - 56.0, ky - 22.0 + tread_y, 20.0, 3.0), Color(0.18, 0.22, 0.28))
	draw_rect(Rect2(kx + 36.0, ky - 22.0 + tread_y, 20.0, 3.0), Color(0.18, 0.22, 0.28))
	# Sleek cyan F1 chassis & engine cowling
	draw_polygon(PackedVector2Array([
		Vector2(kx - 36.0, ky - 12.0), Vector2(kx + 36.0, ky - 12.0),
		Vector2(kx + 24.0, ky - 46.0), Vector2(kx - 24.0, ky - 46.0),
	]), PackedColorArray([Color(0.16, 0.70, 0.96)]))
	draw_polygon(PackedVector2Array([
		Vector2(kx - 16.0, ky - 14.0), Vector2(kx + 16.0, ky - 14.0),
		Vector2(kx + 11.0, ky - 44.0), Vector2(kx - 11.0, ky - 44.0),
	]), PackedColorArray([Color(0.92, 0.97, 1.0)]))
	# Rear spoiler wing + endplates
	draw_rect(Rect2(kx - 48.0, ky - 34.0, 96.0, 11.0), Color(0.95, 0.98, 1.0))
	draw_rect(Rect2(kx - 48.0, ky - 30.0, 96.0, 4.0), Color(0.18, 0.72, 0.96))
	draw_rect(Rect2(kx - 50.0, ky - 36.0, 5.0, 15.0), Color(0.12, 0.20, 0.34))
	draw_rect(Rect2(kx + 45.0, ky - 36.0, 5.0, 15.0), Color(0.12, 0.20, 0.34))
	# Diffuser & twin tail/exhaust lights (glow bright when braking!)
	draw_rect(Rect2(kx - 18.0, ky - 12.0, 36.0, 12.0), Color(0.12, 0.18, 0.28))
	var braking_vis: bool = Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S)
	var tail_col: Color = Color(1.0, 0.25, 0.22) if braking_vis else Color(0.55, 0.16, 0.16)
	draw_circle(Vector2(kx - 10.0, ky - 6.0), 3.2, tail_col)
	draw_circle(Vector2(kx + 10.0, ky - 6.0), 3.2, tail_col)
	# Penguin driver helmet + visor (no weird red stick!)
	draw_circle(Vector2(kx + steer_vis * 3.0, ky - 49.0), 13.0, Color(0.10, 0.16, 0.26))
	draw_rect(Rect2(kx + steer_vis * 3.0 - 9.0, ky - 55.0, 18.0, 6.0), Color(0.45, 0.92, 1.0, 0.72))
	draw_circle(Vector2(kx + steer_vis * 3.0, ky - 59.0), 3.5, Color(0.96, 0.62, 0.18))

	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle(pt["pos"], float(pt["r"]), pc)
	for fl in floaters:
		draw_string(_font, fl["pos"], str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, fl["col"])

	# 5. Atari arcade HUD bar
	draw_rect(Rect2(0.0, 0.0, vp.x, 54.0), Color(0.03, 0.06, 0.12, 0.90))
	var gear_str: String = "HI" if high_gear else "LO"
	var gear_col: Color = Color(1.0, 0.48, 0.26) if high_gear else Color(0.42, 0.96, 0.74)
	draw_string(_font, Vector2(18.0, 33.0), "TIME %02d   LAP %d/%d   SPEED %03d KM/H   SCORE %06d   BEST %06d" % [
		int(ceil(time_left)), mini(lap, TOTAL_LAPS), TOTAL_LAPS, int(speed), score, best
	], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	draw_rect(Rect2(vp.x - 126.0, 6.0, 110.0, 42.0), Color(0.09, 0.14, 0.24))
	draw_rect(Rect2(vp.x - 126.0, 6.0, 110.0, 42.0), gear_col, false, 2.0)
	draw_string(_font, Vector2(vp.x - 114.0, 25.0), "GEAR: %s" % gear_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, gear_col)
	draw_string(_font, Vector2(vp.x - 112.0, 42.0), "Press Space", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.76, 0.88, 0.98, 0.90))

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 10.0), remix_notice, 12, Color(0.55, 0.96, 0.78))
	if state == State.READY:
		_draw_overlay(vp, "POLAR POSITION", "3-Lap Arctic Grand Prix · Shift LO -> HI gear above 160 KM/H!\nArrows/WASD: Drive · Shift/Space/A: Toggle Gear · G: Remix")
	elif state == State.FINISHED:
		_draw_overlay(vp, "CHECKERED FLAG!", "Grand Prix Complete! · Score %d (Best %d)\nSpace / Enter / A to race again · G: Remix in Godot" % [score, best])
	elif state == State.TIME_UP:
		_draw_overlay(vp, "TIME EXPIRED", "Reached Lap %d/%d · Score %d (Best %d)\nSpace / Enter / A to try again · G: Remix in Godot" % [lap, TOTAL_LAPS, score, best])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.66))
	var r := Rect2(vp.x * 0.5 - 280.0, vp.y * 0.28, 560.0, 146.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.88, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
