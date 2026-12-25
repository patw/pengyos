extends Node2D
## Glacier Pinball — Aurora-lit 2D Arctic Pinball Table (Godot 4.8)
## Sub-stepped 2D physics (8 sub-steps/frame), spring plunger with one-way arch gate,
## tapered arcade flippers with true surface-velocity transfer, 3 aurora pop bumpers,
## left/right slingshots, I-C-E drop targets -> 3-ball Aurora Multiball,
## P-E-N lane-shiftable rollovers -> 1x..5x Bonus Multiplier, left orbit spinner,
## left outlane Cryo Kickback, Ball Save (6s), and Table Nudge with Tilt warning.
##
## Controls:
##   Left Flipper: Left / A / Z / LMB   |   Right Flipper: Right / D / / / RMB
##   Plunger: Hold & release Space / Down (or drag plunger)
##   Nudge: Up / W / Shift              |   P / Esc: Pause · R: Restart · M: Mute
##   F11: Fullscreen                    |   G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "pinball"
const VIEW_W := 920.0
const VIEW_H := 680.0
const TABLE_X := 248.0
const TABLE_Y := 16.0
const TABLE_W := 424.0
const TABLE_H := 648.0
const PLAY_CX := 195.0

const SUBSTEPS := 8
const GRAVITY := 640.0
const BALL_R := 9.0
const MAX_BALL_SPEED := 1300.0
const MAX_BALLS := 3
const BALL_SAVE_DURATION := 6.0

const PLUNGER_X := 393.0
const PLUNGER_REST_Y := 602.0
const PLUNGER_PULL_MAX := 32.0

const FLIP_L_PIVOT := Vector2(116.0, 566.0)
const FLIP_R_PIVOT := Vector2(274.0, 566.0)
const FLIP_LEN := 66.0
const FLIP_R_BASE := 9.0
const FLIP_R_TIP := 6.0
const FLIP_L_REST := 0.4538     # +26 deg
const FLIP_L_UP := -0.5236      # -30 deg
const FLIP_R_REST := PI - 0.4538
const FLIP_R_UP := PI + 0.5236
const FLIP_UP_SPEED := 24.5
const FLIP_DOWN_SPEED := 14.5

enum State { TITLE, PLAYING, PAUSED, BONUS_TALLY, OVER }

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var state: int = State.TITLE
var score: int = 0
var best: int = 0
var ball_num: int = 1
var total_balls: int = 3
var multiplier: int = 1
var ball_bonus: int = 0
var multiball_active: bool = false
var multiball_banner_t: float = 0.0
var ball_save_t: float = 0.0
var skill_shot_ready: bool = false
var skill_shot_lane: int = 1

# Table geometry (table-local coordinates: 0..424 x 0..648)
var walls: Array[Dictionary] = []
var arch_pts: PackedVector2Array = PackedVector2Array()
var gate_a := Vector2(372.0, 134.0)
var gate_b := Vector2(398.0, 105.4)
var gate_normal := Vector2(-0.740, -0.673)
var gate_swing: float = 0.0

var bumpers: Array[Dictionary] = []
var slingshots: Array[Dictionary] = []
var drop_targets: Array[Dictionary] = []
var drop_reset_t: float = 0.0
var rollovers: Array[Dictionary] = []
var standup_target: Dictionary = {}

# Spinner state (upper-left orbit x=14..58, y=184)
var spinner_y: float = 184.0
var spinner_x0: float = 17.0
var spinner_x1: float = 55.0
var spinner_angle: float = 0.0
var spinner_vel: float = 0.0
var spinner_accum: float = 0.0
var spinner_ticks: int = 0
var spinner_flash: float = 0.0

# Cryo kickback (left outlane x=14..46)
var kickback_armed: bool = true
var kickback_flash: float = 0.0
var kickback_cd: float = 0.0

# Flippers
var left_pressed: bool = false
var right_pressed: bool = false
var left_mouse_flip: bool = false
var right_mouse_flip: bool = false
var left_angle: float = FLIP_L_REST
var right_angle: float = FLIP_R_REST
var left_omega: float = 0.0
var right_omega: float = 0.0
var left_trail_a: float = FLIP_L_REST
var right_trail_a: float = FLIP_R_REST

# Plunger
var plunger_pull: float = 0.0
var plunger_key_held: bool = false
var plunger_dragging: bool = false
var plunger_drag_start_y: float = 0.0
var plunger_flash: float = 0.0

# Nudge & Tilt
var tilt_meter: float = 0.0
var tilt_warnings: int = 0
var tilted: bool = false
var nudge_cd: float = 0.0
var nudge_offset := Vector2.ZERO
var tilt_flash: float = 0.0

# Active balls & FX
var balls: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var shockwaves: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var stars: Array[Dictionary] = []

var elapsed: float = 0.0
var shake: float = 0.0
var table_flash: float = 0.0
var table_flash_col := Color(0.35, 0.92, 1.0)
var bonus_tally_t: float = 0.0
var last_bonus_awarded: int = 0
var remix_notice: String = ""
var remix_timer: float = 0.0

# Cached viewport transform for accurate mouse mapping
var _draw_scale: float = 1.0
var _draw_origin := Vector2.ZERO


func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Glacier Pinball")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	_init_stars()
	_build_table_geometry()
	_reset_game(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()


func _init_stars() -> void:
	stars.clear()
	for _i in 64:
		stars.append({
			"u": _rng.randf(),
			"v": _rng.randf(),
			"r": _rng.randf_range(0.8, 2.1),
			"phase": _rng.randf_range(0.0, TAU),
			"spd": _rng.randf_range(0.8, 2.6),
		})


func _build_table_geometry() -> void:
	walls.clear()
	arch_pts.clear()

	# Smooth elliptical top arch connecting left wall (14, 152) to right wall (410, 152)
	var cx: float = 212.0
	var cy: float = 152.0
	var rx: float = 198.0
	var ry: float = 136.0
	var arch_segs: int = 28
	for i in range(arch_segs + 1):
		var a: float = PI + (PI * float(i) / float(arch_segs))
		var pt := Vector2(cx + rx * cos(a), cy + ry * sin(a))
		arch_pts.append(pt)
	for i in range(arch_segs):
		_add_wall(arch_pts[i], arch_pts[i + 1], 3.5, 0.55)

	# Compute exact outer arch contact point for the one-way gate
	var gate_theta: float = -0.35
	gate_a = Vector2(372.0, 134.0)
	gate_b = Vector2(cx + rx * cos(gate_theta), cy + ry * sin(gate_theta))
	var g_dir: Vector2 = (gate_b - gate_a).normalized()
	gate_normal = Vector2(-g_dir.y, g_dir.x)
	if gate_normal.x > 0.0:
		gate_normal = -gate_normal

	# Outer right wall (plunger lane) & plunger bottom floor
	_add_wall(Vector2(410.0, 152.0), Vector2(410.0, 636.0), 3.5, 0.45)
	_add_wall(Vector2(376.0, 636.0), Vector2(410.0, 636.0), 3.5, 0.25)

	# Plunger lane divider wall (separates playfield x<=376 from plunger lane x=376..410)
	_add_wall(Vector2(376.0, 636.0), Vector2(376.0, 156.0), 3.5, 0.55)
	_add_wall(Vector2(376.0, 156.0), gate_a, 3.5, 0.55)

	# Outer left wall & left/right bottom drain funnels (symmetric around PLAY_CX = 195)
	_add_wall(Vector2(14.0, 152.0), Vector2(14.0, 532.0), 3.5, 0.55)
	_add_wall(Vector2(14.0, 532.0), Vector2(128.0, 618.0), 3.5, 0.40)
	_add_wall(Vector2(128.0, 618.0), Vector2(128.0, 658.0), 3.5, 0.30)

	_add_wall(Vector2(376.0, 532.0), Vector2(262.0, 618.0), 3.5, 0.40)
	_add_wall(Vector2(262.0, 618.0), Vector2(262.0, 658.0), 3.5, 0.30)

	# Left & Right Inlane / Outlane divider rails leading cleanly onto flipper pivots
	_add_wall(Vector2(46.0, 438.0), Vector2(46.0, 524.0), 3.5, 0.50)
	_add_wall(Vector2(46.0, 524.0), FLIP_L_PIVOT, 4.0, 0.25)

	_add_wall(Vector2(344.0, 438.0), Vector2(344.0, 524.0), 3.5, 0.50)
	_add_wall(Vector2(344.0, 524.0), FLIP_R_PIVOT, 4.0, 0.25)

	# Upper-left spinner orbit inner guide rail
	_add_wall(Vector2(74.0, 114.0), Vector2(60.0, 146.0), 3.5, 0.58)
	_add_wall(Vector2(60.0, 146.0), Vector2(58.0, 214.0), 3.5, 0.58)

	# Left drop-target backing rail (behind I-C-E drop targets)
	_add_wall(Vector2(18.0, 254.0), Vector2(44.0, 362.0), 3.5, 0.62)

	# Upper-right curved orbit guide rail
	_add_wall(Vector2(332.0, 168.0), Vector2(342.0, 224.0), 3.5, 0.58)
	_add_wall(Vector2(342.0, 224.0), Vector2(358.0, 272.0), 3.5, 0.58)

	# Upper Rollover Lanes ("P - E - N") divider fins
	var fin_xs: Array[float] = [141.0, 177.0, 213.0, 249.0]
	for fx in fin_xs:
		_add_wall(Vector2(fx, 66.0), Vector2(fx, 110.0), 3.5, 0.52)

	# 3 Glowing Pop Bumpers (Aurora Cyan, Magenta, Solar Gold)
	bumpers.clear()
	bumpers.append({
		"pos": Vector2(152.0, 194.0), "r": 23.0, "pts": 150,
		"col": Color(0.24, 0.90, 1.0), "pulse": 0.0, "pitch": 1.0,
	})
	bumpers.append({
		"pos": Vector2(242.0, 194.0), "r": 23.0, "pts": 200,
		"col": Color(1.0, 0.36, 0.80), "pulse": 0.0, "pitch": 1.18,
	})
	bumpers.append({
		"pos": Vector2(197.0, 266.0), "r": 24.0, "pts": 300,
		"col": Color(1.0, 0.84, 0.28), "pulse": 0.0, "pitch": 1.36,
	})

	# Left & Right Slingshots (active kicker face is a -> b)
	slingshots.clear()
	slingshots.append({
		"a": Vector2(78.0, 412.0),
		"b": Vector2(122.0, 514.0),
		"c": Vector2(78.0, 496.0),
		"col": Color(0.28, 0.92, 1.0),
		"flash": 0.0,
		"side": -1,
	})
	slingshots.append({
		"a": Vector2(312.0, 412.0),
		"b": Vector2(268.0, 514.0),
		"c": Vector2(312.0, 496.0),
		"col": Color(1.0, 0.38, 0.82),
		"flash": 0.0,
		"side": 1,
	})

	# 3-Bank Drop Targets ("I - C - E") facing inward along the left wall
	drop_targets.clear()
	var back_dir: Vector2 = (Vector2(44.0, 362.0) - Vector2(18.0, 254.0)).normalized()
	var face_n := Vector2(back_dir.y, -back_dir.x)
	var letters: Array[String] = ["I", "C", "E"]
	var t_colors: Array[Color] = [
		Color(0.32, 0.94, 1.0),
		Color(0.42, 1.0, 0.72),
		Color(0.76, 0.52, 1.0),
	]
	for idx in 3:
		var frac: float = 0.20 + float(idx) * 0.30
		var base_c: Vector2 = Vector2(18.0, 254.0).lerp(Vector2(44.0, 362.0), frac)
		var center: Vector2 = base_c + face_n * 10.5
		var half_v: Vector2 = back_dir * 12.0
		drop_targets.append({
			"letter": letters[idx],
			"a": center - half_v,
			"b": center + half_v,
			"center": center,
			"normal": face_n,
			"down": false,
			"flash": 0.0,
			"col": t_colors[idx],
		})

	# Right-side Glacier Standup Target (bonus + points!)
	standup_target = {
		"a": Vector2(360.0, 304.0),
		"b": Vector2(366.0, 342.0),
		"col": Color(0.38, 0.98, 0.78),
		"flash": 0.0,
	}

	# Upper Rollover Lanes ("P - E - N")
	rollovers.clear()
	var r_letters: Array[String] = ["P", "E", "N"]
	var r_xs: Array[float] = [159.0, 195.0, 231.0]
	for idx in 3:
		rollovers.append({
			"letter": r_letters[idx],
			"pos": Vector2(r_xs[idx], 88.0),
			"lit": false,
			"flash": 0.0,
			"cd": 0.0,
		})


func _add_wall(a: Vector2, b: Vector2, r: float = 3.5, bounce: float = 0.55) -> void:
	walls.append({"a": a, "b": b, "r": r, "bounce": bounce})


func _reset_game(start_immediately: bool) -> void:
	score = 0
	ball_num = 1
	multiplier = 1
	ball_bonus = 0
	multiball_active = false
	multiball_banner_t = 0.0
	ball_save_t = 0.0
	kickback_armed = true
	kickback_flash = 0.0
	kickback_cd = 0.0
	spinner_angle = 0.0
	spinner_vel = 0.0
	spinner_accum = 0.0
	spinner_ticks = 0
	spinner_flash = 0.0
	tilt_meter = 0.0
	tilt_warnings = 0
	tilted = false
	tilt_flash = 0.0
	nudge_cd = 0.0
	nudge_offset = Vector2.ZERO
	drop_reset_t = 0.0
	plunger_pull = 0.0
	plunger_key_held = false
	plunger_dragging = false
	left_pressed = false
	right_pressed = false
	left_mouse_flip = false
	right_mouse_flip = false
	left_angle = FLIP_L_REST
	right_angle = FLIP_R_REST
	left_trail_a = FLIP_L_REST
	right_trail_a = FLIP_R_REST
	particles.clear()
	shockwaves.clear()
	popups.clear()
	for dt in drop_targets:
		dt["down"] = false
		dt["flash"] = 0.0
	for ro in rollovers:
		ro["lit"] = false
		ro["flash"] = 0.0
		ro["cd"] = 0.0
	_spawn_plunger_ball()
	state = State.PLAYING if start_immediately else State.TITLE


func _spawn_plunger_ball() -> void:
	balls.clear()
	balls.append(_make_ball(Vector2(PLUNGER_X, PLUNGER_REST_Y - BALL_R), Vector2.ZERO, true))
	multiball_active = false
	ball_save_t = 0.0
	skill_shot_ready = true
	skill_shot_lane = _rng.randi_range(0, 2)
	tilted = false
	tilt_warnings = 0
	tilt_meter = 0.0


func _make_ball(pos: Vector2, vel: Vector2, in_plunger: bool) -> Dictionary:
	return {
		"pos": pos,
		"vel": vel,
		"in_plunger": in_plunger,
		"trail": [],
		"stuck_t": 0.0,
		"glow": Color(0.45, 0.94, 1.0),
	}


func _has_ball_in_plunger() -> bool:
	for b in balls:
		if bool(b["in_plunger"]):
			return true
	return false


func _launch_plunger(pull_amount: float) -> void:
	var launched: bool = false
	for b in balls:
		var bpos: Vector2 = b["pos"] as Vector2
		if bool(b["in_plunger"]) and bpos.y > 520.0:
			var clamped_pull: float = clampf(pull_amount, 0.08, 1.0)
			var spd: float = lerpf(930.0, 1255.0, clamped_pull) + _rng.randf_range(-14.0, 14.0)
			b["vel"] = Vector2(_rng.randf_range(-6.0, 6.0), -spd)
			b["pos"] = Vector2(PLUNGER_X, minf(bpos.y, PLUNGER_REST_Y - BALL_R - 2.0))
			launched = true
	if launched:
		plunger_flash = 1.0
		sfx.play_flap()
		_spawn_sparks(Vector2(PLUNGER_X, PLUNGER_REST_Y - 12.0), Color(0.45, 0.94, 1.0), 10, 180.0)


func _trigger_multiball() -> void:
	var was_multi: bool = multiball_active
	multiball_active = true
	multiball_banner_t = 3.2
	table_flash = 0.85
	table_flash_col = Color(0.32, 1.0, 0.88)
	shake = maxf(shake, 11.0)
	ball_save_t = maxf(ball_save_t, 8.0)

	# Re-arm left outlane Cryo Kickback!
	if not kickback_armed:
		kickback_armed = true
		kickback_flash = 1.0
		_add_popup(Vector2(42.0, 480.0), "KICKBACK ARMED!", Color(0.34, 0.96, 1.0))

	if was_multi:
		_add_score(5000, Vector2(PLAY_CX, 220.0), "AURORA JACKPOT! +5000")
	else:
		_add_score(2500, Vector2(PLAY_CX, 220.0), "AURORA MULTIBALL!")

	# Spawn extra glowing balls up to MAX_BALLS (3) from upper glacier vault
	var spawn_colors: Array[Color] = [
		Color(0.32, 0.96, 1.0),
		Color(1.0, 0.42, 0.84),
		Color(1.0, 0.86, 0.30),
	]
	var attempts: int = 0
	while balls.size() < MAX_BALLS and attempts < 4:
		var idx: int = balls.size()
		var sx: float = 110.0 + float(idx) * 85.0
		var sy: float = 136.0
		var sv := Vector2(_rng.randf_range(-190.0, 190.0), _rng.randf_range(-160.0, -40.0))
		var nb: Dictionary = _make_ball(Vector2(sx, sy), sv, false)
		nb["glow"] = spawn_colors[idx % spawn_colors.size()]
		balls.append(nb)
		_spawn_shockwave(Vector2(sx, sy), spawn_colors[idx % spawn_colors.size()], 44.0)
		_spawn_sparks(Vector2(sx, sy), spawn_colors[idx % spawn_colors.size()], 14, 240.0)
		attempts += 1

	sfx.play_win()


func _add_score(base_pts: int, table_pos: Vector2, label_override: String = "", col: Color = Color(0.95, 0.98, 1.0)) -> void:
	if tilted:
		return
	var multi_scale: int = 2 if multiball_active else 1
	var awarded: int = base_pts * multi_scale
	score += awarded
	ball_bonus += int(base_pts / 4)
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	var txt: String = label_override if not label_override.is_empty() else "+%d" % awarded
	_add_popup(table_pos, txt, col)


func _add_popup(table_pos: Vector2, text: String, col: Color) -> void:
	popups.append({
		"pos": table_pos,
		"text": text,
		"col": col,
		"life": 1.05,
		"max_life": 1.05,
	})


func _spawn_sparks(table_pos: Vector2, col: Color, count: int, speed: float = 200.0) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(speed * 0.35, speed)
		var life: float = _rng.randf_range(0.22, 0.55)
		particles.append({
			"pos": table_pos,
			"vel": Vector2(cos(a), sin(a)) * spd,
			"r": _rng.randf_range(1.6, 3.6),
			"col": col.lightened(_rng.randf_range(0.0, 0.35)),
			"life": life,
			"max_life": life,
		})


func _spawn_shockwave(table_pos: Vector2, col: Color, max_r: float = 40.0) -> void:
	shockwaves.append({
		"pos": table_pos,
		"r": 12.0,
		"max_r": max_r,
		"col": col,
		"life": 0.32,
		"max_life": 0.32,
	})


func _shift_rollovers(dir: int) -> void:
	if tilted or rollovers.size() < 3:
		return
	var l0: bool = bool(rollovers[0]["lit"])
	var l1: bool = bool(rollovers[1]["lit"])
	var l2: bool = bool(rollovers[2]["lit"])
	if dir < 0:
		rollovers[0]["lit"] = l1
		rollovers[1]["lit"] = l2
		rollovers[2]["lit"] = l0
	else:
		rollovers[0]["lit"] = l2
		rollovers[1]["lit"] = l0
		rollovers[2]["lit"] = l1


func _do_nudge(dir_x: float) -> void:
	if state != State.PLAYING or tilted or nudge_cd > 0.0:
		return
	var any_live: bool = false
	for b in balls:
		if not bool(b["in_plunger"]):
			any_live = true
			break
	if not any_live:
		return
	nudge_cd = 0.26
	tilt_meter += 1.0
	tilt_warnings += 1
	shake = maxf(shake, 7.5)
	var imp_x: float = dir_x * 95.0 if absf(dir_x) > 0.1 else _rng.randf_range(-75.0, 75.0)
	nudge_offset = Vector2(clampf(imp_x * 0.08, -7.0, 7.0), -6.5)
	for b in balls:
		if not bool(b["in_plunger"]):
			var v: Vector2 = b["vel"] as Vector2
			v += Vector2(imp_x, -118.0)
			if v.length() > MAX_BALL_SPEED:
				v = v.normalized() * MAX_BALL_SPEED
			b["vel"] = v
	sfx.play_drop()
	if tilt_warnings >= 3:
		tilted = true
		tilt_flash = 1.0
		ball_bonus = 0
		left_pressed = false
		right_pressed = false
		left_mouse_flip = false
		right_mouse_flip = false
		_add_popup(Vector2(PLAY_CX, 340.0), "TILT! FLIPPERS LOCKED", Color(1.0, 0.30, 0.36))
		sfx.play_lose()
	elif tilt_warnings == 2:
		tilt_flash = 0.75
		_add_popup(Vector2(PLAY_CX, 350.0), "DANGER! TILT WARNING!", Color(1.0, 0.62, 0.24))
	else:
		_add_popup(Vector2(PLAY_CX, 360.0), "NUDGE!", Color(0.55, 0.92, 1.0))


func _screen_to_table(screen_pos: Vector2) -> Vector2:
	var logical: Vector2 = (screen_pos - _draw_origin) / maxf(_draw_scale, 0.001)
	return logical - Vector2(TABLE_X, TABLE_Y)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.echo:
			return
		var code: Key = kev.keycode
		if kev.pressed:
			if code == KEY_F11:
				Shell.toggle_fullscreen()
				return
			if code == KEY_M:
				sfx.muted = not sfx.muted
				return
			if code == KEY_G:
				var dst: String = Shell.remix_in_godot(SLUG)
				remix_notice = "Opened Godot Editor copy at %s" % dst
				remix_timer = 4.5
				return
			if code == KEY_R:
				_reset_game(true)
				return
			if code == KEY_P or code == KEY_ESCAPE:
				if state == State.PLAYING:
					state = State.PAUSED
				elif state == State.PAUSED:
					state = State.PLAYING
				return

			if state == State.TITLE or state == State.OVER:
				if code == KEY_SPACE or code == KEY_ENTER or code == KEY_DOWN or code == KEY_A or code == KEY_D or code == KEY_LEFT or code == KEY_RIGHT:
					_reset_game(true)
					return

			if state != State.PLAYING:
				return

			if code == KEY_LEFT or code == KEY_A or code == KEY_Z:
				if not left_pressed and not tilted:
					sfx.play_click(0.95)
					_shift_rollovers(-1)
				left_pressed = true
			elif code == KEY_RIGHT or code == KEY_D or code == KEY_SLASH:
				if not right_pressed and not tilted:
					sfx.play_click(1.08)
					_shift_rollovers(1)
				right_pressed = true
			elif code == KEY_SPACE or code == KEY_DOWN or code == KEY_S:
				if _has_ball_in_plunger():
					plunger_key_held = true
			elif code == KEY_UP or code == KEY_W or code == KEY_SHIFT:
				var dx: float = 0.0
				if left_pressed and not right_pressed:
					dx = 1.0
				elif right_pressed and not left_pressed:
					dx = -1.0
				_do_nudge(dx)
		else:
			if code == KEY_LEFT or code == KEY_A or code == KEY_Z:
				left_pressed = false
			elif code == KEY_RIGHT or code == KEY_D or code == KEY_SLASH:
				right_pressed = false
			elif code == KEY_SPACE or code == KEY_DOWN or code == KEY_S:
				if plunger_key_held:
					plunger_key_held = false
					if state == State.PLAYING:
						_launch_plunger(plunger_pull)
					plunger_pull = 0.0

	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		var tpos: Vector2 = _screen_to_table(mb.position)
		if mb.pressed:
			if state == State.TITLE or state == State.OVER:
				if mb.button_index == MOUSE_BUTTON_LEFT:
					_reset_game(true)
				return
			if state == State.PAUSED:
				if mb.button_index == MOUSE_BUTTON_LEFT:
					state = State.PLAYING
				return
			if state != State.PLAYING:
				return

			if mb.button_index == MOUSE_BUTTON_LEFT:
				if _has_ball_in_plunger() and tpos.x >= 364.0 and tpos.x <= 426.0 and tpos.y >= 460.0 and tpos.y <= 650.0:
					plunger_dragging = true
					plunger_drag_start_y = tpos.y
					plunger_pull = 0.12
				else:
					if not left_mouse_flip and not tilted:
						sfx.play_click(0.95)
						_shift_rollovers(-1)
					left_mouse_flip = true
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				if not right_mouse_flip and not tilted:
					sfx.play_click(1.08)
					_shift_rollovers(1)
				right_mouse_flip = true
		else:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if plunger_dragging:
					plunger_dragging = false
					if state == State.PLAYING:
						_launch_plunger(plunger_pull)
					plunger_pull = 0.0
				left_mouse_flip = false
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				right_mouse_flip = false

	elif event is InputEventMouseMotion:
		if plunger_dragging and state == State.PLAYING:
			var mm: InputEventMouseMotion = event as InputEventMouseMotion
			var tpos: Vector2 = _screen_to_table(mm.position)
			var dy: float = tpos.y - plunger_drag_start_y
			plunger_pull = clampf(0.12 + dy / 58.0, 0.08, 1.0)


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.033)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	if state == State.PLAYING:
		_step_game(dt)
	elif state == State.BONUS_TALLY:
		_step_fx_only(dt)
		bonus_tally_t -= dt
		if bonus_tally_t <= 0.0:
			ball_num += 1
			multiplier = 1
			ball_bonus = 0
			if ball_num > total_balls:
				state = State.OVER
				sfx.play_lose()
			else:
				_spawn_plunger_ball()
				state = State.PLAYING
	else:
		_step_fx_only(dt)
	queue_redraw()


func _step_fx_only(dt: float) -> void:
	shake = maxf(0.0, shake - dt * 26.0)
	table_flash = maxf(0.0, table_flash - dt * 2.2)
	tilt_flash = maxf(0.0, tilt_flash - dt * 2.0)
	nudge_offset = nudge_offset.lerp(Vector2.ZERO, minf(1.0, dt * 16.0))
	for i in range(particles.size() - 1, -1, -1):
		var p: Dictionary = particles[i]
		p["life"] = float(p["life"]) - dt
		if float(p["life"]) <= 0.0:
			particles.remove_at(i)
		else:
			p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * dt
			p["vel"] = (p["vel"] as Vector2) * pow(0.95, dt * 60.0)
	for i in range(shockwaves.size() - 1, -1, -1):
		var sw: Dictionary = shockwaves[i]
		sw["life"] = float(sw["life"]) - dt
		if float(sw["life"]) <= 0.0:
			shockwaves.remove_at(i)
		else:
			var frac: float = 1.0 - float(sw["life"]) / float(sw["max_life"])
			sw["r"] = lerpf(12.0, float(sw["max_r"]), frac)
	for i in range(popups.size() - 1, -1, -1):
		var fl: Dictionary = popups[i]
		fl["life"] = float(fl["life"]) - dt
		if float(fl["life"]) <= 0.0:
			popups.remove_at(i)
		else:
			fl["pos"] = (fl["pos"] as Vector2) + Vector2(0.0, -30.0 * dt)


func _step_game(dt: float) -> void:
	_step_fx_only(dt)

	if plunger_key_held:
		plunger_pull = minf(1.0, plunger_pull + dt * 1.15)
	elif not plunger_dragging:
		plunger_pull = maxf(0.0, plunger_pull - dt * 6.0)

	plunger_flash = maxf(0.0, plunger_flash - dt * 3.5)
	gate_swing = maxf(0.0, gate_swing - dt * 4.0)
	kickback_flash = maxf(0.0, kickback_flash - dt * 2.6)
	kickback_cd = maxf(0.0, kickback_cd - dt)
	multiball_banner_t = maxf(0.0, multiball_banner_t - dt)
	nudge_cd = maxf(0.0, nudge_cd - dt)

	if not tilted and tilt_meter > 0.0:
		tilt_meter = maxf(0.0, tilt_meter - dt * 0.28)
		if tilt_meter <= 0.05:
			tilt_warnings = 0

	if ball_save_t > 0.0 and not _has_ball_in_plunger():
		ball_save_t = maxf(0.0, ball_save_t - dt)

	# Decay visual flashes on bumpers, slingshots, targets, rollovers
	for bmp in bumpers:
		bmp["pulse"] = maxf(0.0, float(bmp["pulse"]) - dt * 5.0)
	for sl in slingshots:
		sl["flash"] = maxf(0.0, float(sl["flash"]) - dt * 4.5)
	for targ in drop_targets:
		targ["flash"] = maxf(0.0, float(targ["flash"]) - dt * 4.0)
	standup_target["flash"] = maxf(0.0, float(standup_target["flash"]) - dt * 4.0)
	for ro in rollovers:
		ro["flash"] = maxf(0.0, float(ro["flash"]) - dt * 3.2)
		ro["cd"] = maxf(0.0, float(ro["cd"]) - dt)

	# Drop target auto-reset timer after all 3 knocked down
	if drop_reset_t > 0.0:
		drop_reset_t -= dt
		if drop_reset_t <= 0.0:
			for targ in drop_targets:
				targ["down"] = false
				targ["flash"] = 0.7
			sfx.play_rotate()

	# Update Spinner rotation & rapid score ticking
	if absf(spinner_vel) > 0.15:
		var d_spin: float = spinner_vel * dt
		spinner_angle += d_spin
		spinner_accum += absf(d_spin)
		spinner_vel *= pow(0.965, dt * 60.0)
		while spinner_accum >= PI:
			spinner_accum -= PI
			spinner_ticks += 1
			spinner_flash = 0.85
			if not tilted:
				var pts: int = 75 * multiplier
				score += pts * (2 if multiball_active else 1)
				ball_bonus += 25
				if score > best:
					best = score
					Shell.save_best(SLUG, best)
				sfx.play_click(clampf(0.95 + float(spinner_ticks % 12) * 0.06, 0.95, 1.75))
				_spawn_sparks(Vector2(36.0, spinner_y), Color(0.45, 0.96, 1.0), 3, 120.0)
				if spinner_ticks % 5 == 0:
					_add_popup(Vector2(62.0, spinner_y - 10.0), "SPIN x%d!" % spinner_ticks, Color(0.45, 0.96, 1.0))
	else:
		spinner_vel = 0.0
	spinner_flash = maxf(0.0, spinner_flash - dt * 4.0)

	# Sub-stepped physics loop (8 sub-steps per frame so balls NEVER tunnel!)
	var sub_dt: float = dt / float(SUBSTEPS)
	left_trail_a = lerpf(left_trail_a, left_angle, minf(1.0, dt * 22.0))
	right_trail_a = lerpf(right_trail_a, right_angle, minf(1.0, dt * 22.0))

	for _step in SUBSTEPS:
		_step_flippers(sub_dt)
		_step_balls(sub_dt)

	# Update ball trails & check drains
	for i in range(balls.size() - 1, -1, -1):
		var b: Dictionary = balls[i]
		var bp: Vector2 = b["pos"] as Vector2
		var tr: Array = b["trail"]
		tr.append(bp)
		if tr.size() > 11:
			tr.remove_at(0)
		if bp.y > TABLE_H - 6.0:
			_handle_ball_drain(i)


func _step_flippers(sub_dt: float) -> void:
	var l_active: bool = (left_pressed or left_mouse_flip) and not tilted
	var r_active: bool = (right_pressed or right_mouse_flip) and not tilted

	var l_target: float = FLIP_L_UP if l_active else FLIP_L_REST
	var l_spd: float = FLIP_UP_SPEED if l_active else FLIP_DOWN_SPEED
	var l_prev: float = left_angle
	left_angle = move_toward(left_angle, l_target, l_spd * sub_dt)
	left_omega = (left_angle - l_prev) / sub_dt

	var r_target: float = FLIP_R_UP if r_active else FLIP_R_REST
	var r_spd: float = FLIP_UP_SPEED if r_active else FLIP_DOWN_SPEED
	var r_prev: float = right_angle
	right_angle = move_toward(right_angle, r_target, r_spd * sub_dt)
	right_omega = (right_angle - r_prev) / sub_dt


func _step_balls(sub_dt: float) -> void:
	var plunger_top_y: float = PLUNGER_REST_Y + plunger_pull * PLUNGER_PULL_MAX

	for i in balls.size():
		var b: Dictionary = balls[i]
		var pos: Vector2 = b["pos"] as Vector2
		var vel: Vector2 = b["vel"] as Vector2
		var prev_y: float = pos.y

		# Gravity & light table rolling drag
		vel.y += GRAVITY * sub_dt
		vel *= pow(0.9965, sub_dt * 60.0)
		pos += vel * sub_dt

		# Plunger piston support when inside plunger lane
		if bool(b["in_plunger"]) and pos.x > 376.0:
			var rest_limit: float = plunger_top_y - BALL_R
			if pos.y > rest_limit:
				pos.y = rest_limit
				if vel.y > 0.0:
					vel.y = 0.0
				vel.x *= 0.85

		# Check if ball exited plunger lane past the one-way gate
		if bool(b["in_plunger"]):
			var side_d: float = (pos - gate_a).dot(gate_normal)
			if side_d > -BALL_R and pos.y < 145.0 and pos.x > 365.0:
				gate_swing = 1.0
			if side_d > BALL_R + 4.0 or pos.x < 360.0:
				b["in_plunger"] = false
				if ball_save_t <= 0.0 and not multiball_active:
					ball_save_t = BALL_SAVE_DURATION

		# 1. Static walls
		for w in walls:
			var res: Array = _collide_capsule(pos, vel, w["a"] as Vector2, w["b"] as Vector2, float(w["r"]), float(w["bounce"]))
			pos = res[0] as Vector2
			vel = res[1] as Vector2

		# 2. One-way top arch gate (solid once ball is in main playfield!)
		if not bool(b["in_plunger"]):
			var gres: Array = _collide_capsule(pos, vel, gate_a, gate_b, 3.5, 0.55)
			pos = gres[0] as Vector2
			vel = gres[1] as Vector2

		# 3. Pop Bumpers
		for bmp in bumpers:
			var bpos: Vector2 = bmp["pos"] as Vector2
			var br: float = float(bmp["r"])
			var diff: Vector2 = pos - bpos
			var dist: float = diff.length()
			var min_d: float = BALL_R + br
			if dist < min_d:
				var n: Vector2 = diff / maxf(dist, 0.0001)
				pos = bpos + n * min_d
				var vn: float = vel.dot(n)
				if vn < 0.0:
					vel -= 2.0 * vn * n
				if not tilted:
					var kick_spd: float = maxf(vel.length(), 540.0)
					vel = (n * 0.82 + vel.normalized() * 0.18).normalized() * kick_spd
					bmp["pulse"] = 1.0
					var pts: int = int(bmp["pts"])
					var col: Color = bmp["col"] as Color
					_add_score(pts, bpos + n * (br + 10.0), "", col)
					_spawn_shockwave(bpos, col, br + 24.0)
					_spawn_sparks(bpos + n * br, col, 9, 210.0)
					shake = maxf(shake, 3.2)
					sfx.play_score(float(bmp["pitch"]) + _rng.randf_range(-0.04, 0.04))
					skill_shot_ready = false

		# 4. Left & Right Slingshots
		for sl in slingshots:
			var sa: Vector2 = sl["a"] as Vector2
			var sb: Vector2 = sl["b"] as Vector2
			var sc: Vector2 = sl["c"] as Vector2
			# Active rubber kicker face a -> b
			var s_res: Array = _collide_capsule(pos, vel, sa, sb, 4.0, 0.65)
			pos = s_res[0] as Vector2
			vel = s_res[1] as Vector2
			if bool(s_res[2]) and not tilted:
				var kn: Vector2 = s_res[3] as Vector2
				var kick_dir: Vector2 = (kn + Vector2(0.0, -0.25)).normalized()
				vel = kick_dir * maxf(vel.length(), 560.0)
				sl["flash"] = 1.0
				var scol: Color = sl["col"] as Color
				_add_score(125, (sa + sb) * 0.5, "", scol)
				_spawn_sparks(pos, scol, 8, 190.0)
				shake = maxf(shake, 3.0)
				sfx.play_bounce(1.08 if int(sl["side"]) < 0 else 1.24)
			# Passive housing edges b -> c and c -> a
			var p1: Array = _collide_capsule(pos, vel, sb, sc, 3.5, 0.45)
			pos = p1[0] as Vector2
			vel = p1[1] as Vector2
			var p2: Array = _collide_capsule(pos, vel, sc, sa, 3.5, 0.45)
			pos = p2[0] as Vector2
			vel = p2[1] as Vector2

		# 5. 3-Bank Drop Targets ("I - C - E")
		var dropped_any: bool = false
		for targ in drop_targets:
			if bool(targ["down"]):
				continue
			var tres: Array = _collide_capsule(pos, vel, targ["a"] as Vector2, targ["b"] as Vector2, 4.5, 0.72)
			pos = tres[0] as Vector2
			vel = tres[1] as Vector2
			if bool(tres[2]) and not tilted:
				targ["down"] = true
				targ["flash"] = 1.0
				dropped_any = true
				var tcol: Color = targ["col"] as Color
				_add_score(350, (targ["center"] as Vector2) + Vector2(18.0, 0.0), "%s! +350" % str(targ["letter"]), tcol)
				_spawn_sparks(targ["center"] as Vector2, tcol, 12, 230.0)
				shake = maxf(shake, 4.0)
				sfx.play_hit()
		if dropped_any:
			var all_down: bool = true
			for targ in drop_targets:
				if not bool(targ["down"]):
					all_down = false
					break
			if all_down:
				drop_reset_t = 1.8
				_trigger_multiball()

		# 6. Right-side Glacier Standup Target
		var st_res: Array = _collide_capsule(pos, vel, standup_target["a"] as Vector2, standup_target["b"] as Vector2, 4.5, 0.80)
		pos = st_res[0] as Vector2
		vel = st_res[1] as Vector2
		if bool(st_res[2]) and not tilted and float(standup_target["flash"]) < 0.4:
			standup_target["flash"] = 1.0
			var stcol: Color = standup_target["col"] as Color
			_add_score(400, Vector2(334.0, 322.0), "GLACIER +400", stcol)
			_spawn_sparks(pos, stcol, 10, 210.0)
			sfx.play_rotate()

		# 7. Tapered Flippers with true surface-velocity impulse transfer
		var fl_res: Array = _collide_flipper(pos, vel, FLIP_L_PIVOT, left_angle, left_omega)
		pos = fl_res[0] as Vector2
		vel = fl_res[1] as Vector2
		var fr_res: Array = _collide_flipper(pos, vel, FLIP_R_PIVOT, right_angle, right_omega)
		pos = fr_res[0] as Vector2
		vel = fr_res[1] as Vector2

		# 8. Upper Rollover Lanes ("P - E - N") trigger check
		for r_idx in rollovers.size():
			var ro: Dictionary = rollovers[r_idx]
			if float(ro["cd"]) > 0.0:
				continue
			var rpos: Vector2 = ro["pos"] as Vector2
			if pos.distance_to(rpos) < 16.0:
				ro["cd"] = 0.42
				ro["flash"] = 1.0
				if not tilted:
					var was_lit: bool = bool(ro["lit"])
					ro["lit"] = true
					if skill_shot_ready and r_idx == skill_shot_lane:
						skill_shot_ready = false
						_add_score(1500, rpos + Vector2(0.0, -14.0), "SKILL SHOT! +1500", Color(1.0, 0.90, 0.34))
						_spawn_shockwave(rpos, Color(1.0, 0.90, 0.34), 38.0)
						sfx.play_powerup()
					else:
						skill_shot_ready = false
						_add_score(200 if not was_lit else 100, rpos, "", Color(0.45, 0.94, 1.0))
						sfx.play_score(1.25 + float(r_idx) * 0.14)
					_spawn_sparks(rpos, Color(0.45, 0.94, 1.0), 7, 150.0)
					# Check if all 3 P-E-N are lit!
					var all_lit: bool = true
					for check_ro in rollovers:
						if not bool(check_ro["lit"]):
							all_lit = false
							break
					if all_lit:
						multiplier = mini(5, multiplier + 1)
						for reset_ro in rollovers:
							reset_ro["lit"] = false
							reset_ro["flash"] = 1.0
						table_flash = 0.55
						table_flash_col = Color(1.0, 0.84, 0.30)
						_add_score(1000, Vector2(PLAY_CX, 64.0), "BONUS %dX! +1000" % multiplier, Color(1.0, 0.88, 0.32))
						sfx.play_line_clear(mini(4, multiplier))

		# 9. Left Orbit Spinner trigger (ball crossing spinner_y inside left orbit)
		if pos.x > 14.0 and pos.x < 58.0:
			var crossed_up: bool = prev_y >= spinner_y and pos.y < spinner_y
			var crossed_dn: bool = prev_y <= spinner_y and pos.y > spinner_y
			if crossed_up or crossed_dn:
				var spin_add: float = clampf(absf(vel.y) * 0.088, 12.0, 96.0)
				spinner_vel += spin_add if crossed_up else -spin_add
				spinner_flash = 1.0
				_spawn_sparks(Vector2(pos.x, spinner_y), Color(0.45, 0.96, 1.0), 6, 160.0)

		# 10. Left Outlane Cryo Kickback
		if kickback_armed and kickback_cd <= 0.0 and not tilted and not bool(b["in_plunger"]):
			if pos.x > 14.0 and pos.x < 46.0 and pos.y >= 508.0 and pos.y <= 544.0:
				kickback_armed = false
				kickback_flash = 1.0
				kickback_cd = 0.6
				pos.y = 502.0
				vel = Vector2(36.0, -900.0)
				_add_score(500, Vector2(46.0, 494.0), "CRYO KICKBACK!", Color(0.32, 0.98, 1.0))
				_spawn_shockwave(Vector2(30.0, 520.0), Color(0.32, 0.98, 1.0), 42.0)
				_spawn_sparks(Vector2(30.0, 520.0), Color(0.45, 0.98, 1.0), 16, 280.0)
				shake = maxf(shake, 6.5)
				sfx.play_laser()

		# Clamp maximum velocity & anti-stuck safeguard
		var spd: float = vel.length()
		if spd > MAX_BALL_SPEED:
			vel = vel * (MAX_BALL_SPEED / spd)

		if not bool(b["in_plunger"]):
			var cradling: bool = (left_pressed or left_mouse_flip or right_pressed or right_mouse_flip) and pos.y > 515.0
			if spd < 14.0 and not cradling:
				b["stuck_t"] = float(b["stuck_t"]) + sub_dt
				if float(b["stuck_t"]) > 2.2:
					vel += Vector2(_rng.randf_range(-55.0, 55.0), -85.0)
					b["stuck_t"] = 0.0
			else:
				b["stuck_t"] = 0.0

		b["pos"] = pos
		b["vel"] = vel

	# 11. Ball-Ball elastic collisions (Multiball!)
	for i in balls.size():
		for j in range(i + 1, balls.size()):
			var bi: Dictionary = balls[i]
			var bj: Dictionary = balls[j]
			var pi: Vector2 = bi["pos"] as Vector2
			var pj: Vector2 = bj["pos"] as Vector2
			var diff: Vector2 = pj - pi
			var dist: float = diff.length()
			var min_d: float = BALL_R * 2.0
			if dist < min_d and dist > 0.0001:
				var n: Vector2 = diff / dist
				var overlap: float = (min_d - dist) * 0.5
				pi -= n * overlap
				pj += n * overlap
				var vi: Vector2 = bi["vel"] as Vector2
				var vj: Vector2 = bj["vel"] as Vector2
				var rel_n: float = (vj - vi).dot(n)
				if rel_n < 0.0:
					var imp: float = -(1.0 + 0.85) * rel_n * 0.5
					vi -= n * imp
					vj += n * imp
					if absf(rel_n) > 90.0:
						sfx.play_click(1.4)
				bi["pos"] = pi
				bj["pos"] = pj
				bi["vel"] = vi
				bj["vel"] = vj


func _collide_capsule(pos: Vector2, vel: Vector2, a: Vector2, b: Vector2, cap_r: float, bounce: float) -> Array:
	var ab: Vector2 = b - a
	var len_sq: float = ab.length_squared()
	var t: float = 0.0
	if len_sq > 0.0001:
		t = clampf((pos - a).dot(ab) / len_sq, 0.0, 1.0)
	var closest: Vector2 = a + ab * t
	var diff: Vector2 = pos - closest
	var dist: float = diff.length()
	var min_d: float = BALL_R + cap_r
	if dist < min_d:
		var n: Vector2 = diff / maxf(dist, 0.0001)
		pos = closest + n * min_d
		var vn: float = vel.dot(n)
		if vn < 0.0:
			vel -= (1.0 + bounce) * vn * n
			return [pos, vel, true, n]
	return [pos, vel, false, Vector2.ZERO]


func _collide_flipper(pos: Vector2, vel: Vector2, pivot: Vector2, angle: float, omega: float) -> Array:
	var dir := Vector2(cos(angle), sin(angle))
	var tip: Vector2 = pivot + dir * FLIP_LEN
	var ab: Vector2 = tip - pivot
	var len_sq: float = ab.length_squared()
	var t: float = clampf((pos - pivot).dot(ab) / maxf(len_sq, 0.0001), 0.0, 1.0)
	var closest: Vector2 = pivot + ab * t
	var seg_r: float = lerpf(FLIP_R_BASE, FLIP_R_TIP, t)
	var diff: Vector2 = pos - closest
	var dist: float = diff.length()
	var min_d: float = BALL_R + seg_r
	if dist < min_d:
		var n: Vector2 = diff / maxf(dist, 0.0001)
		pos = closest + n * min_d
		# True rotational surface velocity at contact distance r_arm = t * FLIP_LEN
		var r_arm: float = t * FLIP_LEN
		var tangent := Vector2(-sin(angle), cos(angle))
		var v_surf: Vector2 = tangent * (omega * r_arm)
		var v_rel: Vector2 = vel - v_surf
		var vn: float = v_rel.dot(n)
		if vn < 0.0:
			var active_swing: bool = v_surf.dot(n) > 25.0
			var restitution: float = 0.48 if active_swing else 0.24
			vel -= (1.0 + restitution) * vn * n
			if active_swing:
				# Transfer crisp aiming velocity & tangential english
				var tang_dir := Vector2(-n.y, n.x)
				vel += tang_dir * (v_surf.dot(tang_dir) * 0.22)
				# Ensure snappy minimum upward punch from a clean mid/tip hit
				if vel.length() < 420.0 + r_arm * 5.2:
					vel = vel.normalized() * (420.0 + r_arm * 5.2)
				_spawn_sparks(closest + n * seg_r, Color(0.55, 0.96, 1.0), 5, 150.0)
	return [pos, vel]


func _handle_ball_drain(idx: int) -> void:
	balls.remove_at(idx)
	if balls.size() > 0:
		if balls.size() == 1:
			multiball_active = false
		return

	# Last ball drained! Check 6-second Ball Save first!
	if ball_save_t > 0.0 and not tilted:
		ball_save_t = 0.0
		var nb: Dictionary = _make_ball(Vector2(PLUNGER_X, PLUNGER_REST_Y - BALL_R), Vector2(0.0, -1080.0), true)
		balls.append(nb)
		table_flash = 0.65
		table_flash_col = Color(0.32, 0.96, 1.0)
		_add_popup(Vector2(PLAY_CX, 540.0), "BALL SAVED!", Color(0.36, 0.98, 1.0))
		sfx.play_powerup()
		return

	# Award End-of-Ball Bonus unless TILTED
	if tilted:
		last_bonus_awarded = 0
	else:
		last_bonus_awarded = ball_bonus * multiplier
		score += last_bonus_awarded
		if score > best:
			best = score
			Shell.save_best(SLUG, best)
		if last_bonus_awarded > 0:
			sfx.play_line_clear(mini(4, multiplier))
		else:
			sfx.play_lose()

	bonus_tally_t = 1.65
	state = State.BONUS_TALLY


func _run_smoke_test() -> void:
	_reset_game(true)
	assert(walls.size() >= 30, "table walls missing")
	assert(bumpers.size() == 3, "expected 3 pop bumpers")
	assert(slingshots.size() == 2, "expected 2 slingshots")
	assert(drop_targets.size() == 3, "expected 3 drop targets")
	assert(rollovers.size() == 3, "expected 3 rollovers")
	# Launch ball from plunger and step physics to confirm it exits plunger lane cleanly
	_launch_plunger(0.85)
	var exited_plunger: bool = false
	for tick in 90:
		if tick == 45:
			left_pressed = true
		elif tick == 55:
			left_pressed = false
			right_pressed = true
		elif tick == 65:
			right_pressed = false
		_step_game(1.0 / 60.0)
		if balls.size() > 0 and not bool(balls[0]["in_plunger"]):
			exited_plunger = true
	assert(exited_plunger, "ball failed to exit plunger lane through one-way gate")
	# Verify multiball spawns 3 active balls cleanly
	_trigger_multiball()
	for _i in 10:
		_step_game(1.0 / 60.0)
	assert(balls.size() == 3, "multiball did not spawn 3 balls: %d" % balls.size())
	print("SMOKE_OK pinball walls=%d bumpers=%d balls=%d score=%d" % [walls.size(), bumpers.size(), balls.size(), score])
	get_tree().quit(0)


# ==============================================================================
# PROCEDURAL RENDERING
# ==============================================================================

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	_draw_scale = minf(vp.x / VIEW_W, vp.y / VIEW_H)
	_draw_origin = (vp - Vector2(VIEW_W, VIEW_H) * _draw_scale) * 0.5

	# 1. Full-viewport Arctic Night & Aurora Borealis background
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_draw_backdrop(vp)

	# 2. Scaled logical 920x680 scene
	var shake_v := Vector2.ZERO
	if shake > 0.1:
		shake_v = Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) * 0.45
	draw_set_transform(_draw_origin, 0.0, Vector2(_draw_scale, _draw_scale))

	_draw_left_panel()
	_draw_right_panel()

	# Pinball Table with subtle nudge/shake offset
	var t_off := Vector2(TABLE_X, TABLE_Y) + shake_v + nudge_offset
	_draw_table(t_off)

	if remix_timer > 0.0:
		_draw_centered(Vector2(VIEW_W * 0.5, VIEW_H - 6.0), remix_notice, 12, Color(0.55, 0.98, 0.80))

	# 3. Overlays (Title, Paused, Bonus Tally, Game Over)
	if state == State.TITLE:
		_draw_overlay(
			"GLACIER PINBALL",
			"Hold & release Space / Down (or drag plunger) to launch!\nLeft Flipper: A / Z / Left / LMB  ·  Right Flipper: D / / / Right / RMB\nDrop I-C-E for 3-Ball Aurora Multiball · Light P-E-N for 5X Bonus!",
			"Press SPACE or CLICK to Play"
		)
	elif state == State.PAUSED:
		_draw_overlay(
			"PAUSED",
			"Press P / Esc to resume · R to restart · M to mute\nF11: Fullscreen · G: Remix in Godot",
			"Click or Press P to Resume"
		)
	elif state == State.BONUS_TALLY:
		var msg: String = "TILT — BONUS FORFEITED!" if tilted else "Base Bonus %d × %dX Multiplier = +%d" % [ball_bonus, multiplier, last_bonus_awarded]
		var sub: String = "Preparing Ball %d of %d..." % [ball_num + 1, total_balls] if ball_num < total_balls else "Finalizing score..."
		_draw_overlay("BALL %d COMPLETE" % ball_num, msg, sub)
	elif state == State.OVER:
		_draw_overlay(
			"GAME OVER",
			"Final Score: %07d   ·   Best: %07d\nSpinner Ticks: %d   ·   Press G to Remix in Godot" % [score, best, spinner_ticks],
			"Press SPACE or CLICK to Play Again"
		)

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_backdrop(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.018, 0.036, 0.082))
	# Animated Aurora Borealis ribbons
	var bands: Array[Dictionary] = [
		{"y": 0.16, "amp": 26.0, "freq": 0.0042, "spd": 0.7, "col": Color(0.16, 0.88, 0.76, 0.085), "h": 90.0},
		{"y": 0.28, "amp": 32.0, "freq": 0.0034, "spd": -0.55, "col": Color(0.24, 0.66, 1.0, 0.075), "h": 110.0},
		{"y": 0.22, "amp": 22.0, "freq": 0.0052, "spd": 0.9, "col": Color(0.86, 0.28, 0.84, 0.065), "h": 80.0},
	]
	for bnd in bands:
		var pts := PackedVector2Array()
		var steps: int = 24
		var base_y: float = vp.y * float(bnd["y"])
		var amp: float = float(bnd["amp"])
		var freq: float = float(bnd["freq"])
		var spd: float = float(bnd["spd"])
		var bh: float = float(bnd["h"])
		for i in range(steps + 1):
			var x: float = vp.x * float(i) / float(steps)
			var y: float = base_y + sin(x * freq + elapsed * spd) * amp
			pts.append(Vector2(x, y))
		for i in range(steps, -1, -1):
			var x: float = vp.x * float(i) / float(steps)
			var y: float = base_y + sin(x * freq + elapsed * spd + 0.9) * amp + bh
			pts.append(Vector2(x, y))
		draw_colored_polygon(pts, bnd["col"] as Color)

	# Twinkling polar stars
	for s in stars:
		var sx: float = float(s["u"]) * vp.x
		var sy: float = float(s["v"]) * vp.y
		var tw: float = 0.35 + 0.65 * (0.5 + 0.5 * sin(elapsed * float(s["spd"]) + float(s["phase"])))
		draw_circle(Vector2(sx, sy), float(s["r"]), Color(0.78, 0.94, 1.0, tw * 0.55))


func _draw_panel_box(rect: Rect2, accent: Color) -> void:
	draw_rect(rect, Color(0.032, 0.064, 0.135, 0.92))
	draw_rect(Rect2(rect.position, Vector2(rect.size.x, 4.0)), accent)
	draw_rect(rect, Color(accent.r, accent.g, accent.b, 0.45), false, 1.6)


func _draw_left_panel() -> void:
	var r := Rect2(16.0, 18.0, 218.0, 644.0)
	_draw_panel_box(r, Color(0.28, 0.90, 1.0))

	# Header
	_draw_centered(Vector2(125.0, 50.0), "GLACIER", 22, Color(0.55, 0.95, 1.0))
	_draw_centered(Vector2(125.0, 74.0), "PINBALL", 22, Color(1.0, 0.55, 0.88))
	draw_line(Vector2(34.0, 88.0), Vector2(216.0, 88.0), Color(0.28, 0.86, 1.0, 0.35), 1.5)

	# Score Box
	var sb := Rect2(28.0, 104.0, 194.0, 76.0)
	draw_rect(sb, Color(0.02, 0.04, 0.09, 0.95))
	draw_rect(sb, Color(0.32, 0.90, 1.0, 0.5), false, 1.2)
	draw_string(_font, Vector2(38.0, 124.0), "SCORE", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.58, 0.86, 1.0))
	draw_string(_font, Vector2(38.0, 158.0), "%07d" % score, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color.WHITE)

	# Best Box
	var bb := Rect2(28.0, 192.0, 194.0, 56.0)
	draw_rect(bb, Color(0.02, 0.04, 0.09, 0.90))
	draw_rect(bb, Color(1.0, 0.82, 0.30, 0.42), false, 1.2)
	draw_string(_font, Vector2(38.0, 211.0), "HIGH SCORE", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.86, 0.42))
	draw_string(_font, Vector2(38.0, 237.0), "%07d" % best, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(1.0, 0.94, 0.68))

	# Ball Counter
	draw_string(_font, Vector2(34.0, 276.0), "BALL  %d / %d" % [mini(ball_num, total_balls), total_balls], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.84, 0.95, 1.0))
	for i in total_balls:
		var bx: float = 52.0 + float(i) * 34.0
		var by: float = 300.0
		var remaining: bool = (i + 1) >= ball_num
		if remaining:
			draw_circle(Vector2(bx, by), 10.5, Color(0.32, 0.90, 1.0, 0.25))
			draw_circle(Vector2(bx, by), 8.0, Color(0.86, 0.96, 1.0))
			draw_circle(Vector2(bx - 2.5, by - 2.5), 2.5, Color.WHITE)
		else:
			draw_circle(Vector2(bx, by), 7.5, Color(0.14, 0.20, 0.32))
			draw_arc(Vector2(bx, by), 7.5, 0.0, TAU, 18, Color(0.32, 0.44, 0.62, 0.5), 1.2)

	# Bonus Multiplier (1x .. 5x)
	draw_string(_font, Vector2(34.0, 342.0), "BONUS MULTIPLIER", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.62, 0.88, 1.0))
	for m in range(1, 6):
		var mx: float = 32.0 + float(m - 1) * 38.0
		var mr := Rect2(mx, 352.0, 33.0, 28.0)
		var active: bool = m <= multiplier
		var mcol: Color = Color(1.0, 0.84, 0.28) if m == multiplier else Color(0.26, 0.88, 0.96)
		draw_rect(mr, Color(mcol.r, mcol.g, mcol.b, 0.28 if active else 0.06))
		draw_rect(mr, mcol if active else Color(0.24, 0.36, 0.52, 0.45), false, 1.5)
		_draw_centered(Vector2(mx + 16.5, 371.0), "%dX" % m, 13, Color.WHITE if active else Color(0.42, 0.54, 0.70))

	# Status Badges: Multiball, Ball Save, Tilt
	var status_y: float = 408.0
	# Multiball Indicator
	var mb_r := Rect2(28.0, status_y, 194.0, 44.0)
	if multiball_active:
		var pulse: float = 0.65 + 0.35 * sin(elapsed * 12.0)
		draw_rect(mb_r, Color(0.95, 0.28, 0.78, 0.28 * pulse))
		draw_rect(mb_r, Color(1.0, 0.52, 0.90, 0.95), false, 2.0)
		_draw_centered(Vector2(125.0, status_y + 19.0), "AURORA MULTIBALL!", 13, Color(1.0, 0.95, 0.70))
		_draw_centered(Vector2(125.0, status_y + 35.0), "%d BALLS · 2X SCORING" % balls.size(), 11, Color(0.55, 0.98, 1.0))
	else:
		draw_rect(mb_r, Color(0.02, 0.05, 0.11, 0.85))
		draw_rect(mb_r, Color(0.26, 0.42, 0.64, 0.4), false, 1.2)
		_draw_centered(Vector2(125.0, status_y + 19.0), "MULTIBALL LOCK", 12, Color(0.52, 0.70, 0.88))
		_draw_centered(Vector2(125.0, status_y + 35.0), "Drop I-C-E Targets", 11, Color(0.42, 0.60, 0.78))

	# Ball Save Indicator
	var bs_y: float = status_y + 56.0
	var bs_r := Rect2(28.0, bs_y, 194.0, 38.0)
	if ball_save_t > 0.0:
		var bpulse: float = 0.65 + 0.35 * sin(elapsed * 14.0)
		draw_rect(bs_r, Color(0.24, 0.92, 0.72, 0.25 * bpulse))
		draw_rect(bs_r, Color(0.36, 1.0, 0.78), false, 1.8)
		_draw_centered(Vector2(125.0, bs_y + 24.0), "BALL SAVE  %.1fs" % ball_save_t, 13, Color(0.84, 1.0, 0.92))
	else:
		draw_rect(bs_r, Color(0.02, 0.05, 0.11, 0.85))
		draw_rect(bs_r, Color(0.24, 0.36, 0.54, 0.35), false, 1.2)
		_draw_centered(Vector2(125.0, bs_y + 24.0), "BALL SAVE READY" if _has_ball_in_plunger() else "BALL SAVE OFF", 12, Color(0.46, 0.62, 0.78))

	# Tilt Warning Meter
	var ty: float = bs_y + 54.0
	draw_string(_font, Vector2(34.0, ty), "TILT SENSOR", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.48, 0.52) if tilted else Color(0.62, 0.84, 1.0))
	for w in 3:
		var wr := Rect2(32.0 + float(w) * 63.0, ty + 10.0, 56.0, 14.0)
		var lit: bool = w < tilt_warnings or tilted
		var wcol: Color = Color(1.0, 0.28, 0.34) if (w == 2 or tilted) else Color(1.0, 0.70, 0.22)
		draw_rect(wr, wcol if lit else Color(0.10, 0.16, 0.26))
		draw_rect(wr, Color(wcol.r, wcol.g, wcol.b, 0.6), false, 1.2)
	if tilted:
		_draw_centered(Vector2(125.0, ty + 46.0), "TILTED!", 16, Color(1.0, 0.32, 0.38))

	# Sound status footer
	var snd_txt: String = "AUDIO: MUTED (M)" if sfx.muted else "AUDIO: ON (M)"
	_draw_centered(Vector2(125.0, 646.0), snd_txt, 11, Color(0.55, 0.76, 0.94))


func _draw_right_panel() -> void:
	var r := Rect2(686.0, 18.0, 218.0, 644.0)
	_draw_panel_box(r, Color(1.0, 0.42, 0.82))

	_draw_centered(Vector2(795.0, 48.0), "MISSIONS", 16, Color(1.0, 0.62, 0.90))
	draw_line(Vector2(704.0, 60.0), Vector2(886.0, 60.0), Color(1.0, 0.42, 0.82, 0.35), 1.5)

	# 1. I - C - E Drop Targets
	draw_string(_font, Vector2(702.0, 84.0), "I-C-E DROP TARGETS", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.55, 0.95, 1.0))
	for idx in drop_targets.size():
		var targ: Dictionary = drop_targets[idx]
		var down: bool = bool(targ["down"])
		var col: Color = targ["col"] as Color
		var bx: float = 706.0 + float(idx) * 60.0
		var tr := Rect2(bx, 94.0, 50.0, 30.0)
		draw_rect(tr, Color(col.r, col.g, col.b, 0.35 if down else 0.08))
		draw_rect(tr, col if down else Color(col.r, col.g, col.b, 0.5), false, 1.6)
		_draw_centered(Vector2(bx + 25.0, 114.0), str(targ["letter"]), 15, Color.WHITE if down else Color(0.55, 0.74, 0.88))
	draw_string(_font, Vector2(704.0, 140.0), "Complete -> Multiball + Kickback", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.54, 0.78, 0.92))

	# 2. P - E - N Rollover Lanes
	draw_string(_font, Vector2(702.0, 174.0), "P-E-N ROLLOVERS", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.88, 0.42))
	for idx in rollovers.size():
		var ro: Dictionary = rollovers[idx]
		var lit: bool = bool(ro["lit"])
		var bx: float = 706.0 + float(idx) * 60.0
		var rr := Rect2(bx, 184.0, 50.0, 30.0)
		var rcol := Color(1.0, 0.86, 0.30)
		draw_rect(rr, Color(rcol.r, rcol.g, rcol.b, 0.34 if lit else 0.07))
		draw_rect(rr, rcol if lit else Color(0.36, 0.50, 0.68, 0.5), false, 1.6)
		_draw_centered(Vector2(bx + 25.0, 204.0), str(ro["letter"]), 15, Color.WHITE if lit else Color(0.52, 0.68, 0.84))
	draw_string(_font, Vector2(704.0, 230.0), "Flippers shift lights -> +1X Bonus", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.54, 0.78, 0.92))

	# 3. Cryo Kickback & Spinner Stats
	var kb_r := Rect2(700.0, 252.0, 190.0, 44.0)
	if kickback_armed:
		draw_rect(kb_r, Color(0.24, 0.88, 1.0, 0.22))
		draw_rect(kb_r, Color(0.34, 0.96, 1.0), false, 1.6)
		_draw_centered(Vector2(795.0, 272.0), "CRYO KICKBACK: ARMED", 12, Color(0.76, 0.98, 1.0))
		_draw_centered(Vector2(795.0, 288.0), "Left Outlane Auto-Save", 10, Color(0.52, 0.90, 1.0))
	else:
		draw_rect(kb_r, Color(0.02, 0.05, 0.11, 0.85))
		draw_rect(kb_r, Color(0.28, 0.38, 0.54, 0.4), false, 1.2)
		_draw_centered(Vector2(795.0, 272.0), "CRYO KICKBACK: OFF", 12, Color(0.50, 0.64, 0.78))
		_draw_centered(Vector2(795.0, 288.0), "Clear I-C-E to Re-Arm", 10, Color(0.42, 0.56, 0.70))

	# Spinner & End-of-Ball Bonus Box
	var st_r := Rect2(700.0, 308.0, 190.0, 64.0)
	draw_rect(st_r, Color(0.02, 0.04, 0.09, 0.90))
	draw_rect(st_r, Color(0.36, 0.86, 1.0, 0.35), false, 1.2)
	draw_string(_font, Vector2(710.0, 330.0), "SPINNER TICKS:", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.60, 0.86, 1.0))
	draw_string(_font, Vector2(822.0, 330.0), "%d" % spinner_ticks, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
	draw_string(_font, Vector2(710.0, 356.0), "BALL BONUS:", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.84, 0.36))
	draw_string(_font, Vector2(802.0, 356.0), "%d ×%d" % [ball_bonus, multiplier], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1.0, 0.92, 0.56))

	# Controls Cheat Sheet
	draw_line(Vector2(704.0, 394.0), Vector2(886.0, 394.0), Color(0.36, 0.78, 1.0, 0.32), 1.4)
	_draw_centered(Vector2(795.0, 416.0), "CONTROLS", 14, Color(0.64, 0.94, 1.0))
	var ctrl_lines: Array[Array] = [
		["Left Flipper", "A / Z / Left / LMB"],
		["Right Flipper", "D / / / Right / RMB"],
		["Plunger", "Hold Space / Down"],
		["Mouse Plunger", "Drag Right Lane"],
		["Table Nudge", "W / Up / Shift"],
		["Pause / Resume", "P / Esc"],
		["Restart Game", "R"],
		["Mute / Full", "M  /  F11"],
		["Remix in Godot", "G"],
	]
	var cy: float = 440.0
	for cl in ctrl_lines:
		draw_string(_font, Vector2(702.0, cy), str(cl[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.64, 0.80, 0.96))
		draw_string(_font, Vector2(794.0, cy), str(cl[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.95, 0.98, 1.0))
		cy += 23.0


func _draw_table(off: Vector2) -> void:
	# Outer cabinet frame & glow
	var cab_r := Rect2(off - Vector2(5.0, 5.0), Vector2(TABLE_W + 10.0, TABLE_H + 10.0))
	draw_rect(cab_r, Color(0.05, 0.11, 0.22))
	var border_col: Color = Color(1.0, 0.42, 0.82) if multiball_active else Color(0.28, 0.88, 1.0)
	if tilted:
		border_col = Color(1.0, 0.28, 0.34)
	draw_rect(cab_r, border_col, false, 2.5)

	# Playfield dark-ice interior polygon following the top arch
	var bg_poly := PackedVector2Array()
	for pt in arch_pts:
		bg_poly.append(off + pt)
	bg_poly.append(off + Vector2(410.0, 636.0))
	bg_poly.append(off + Vector2(376.0, 636.0))
	bg_poly.append(off + Vector2(376.0, 532.0))
	bg_poly.append(off + Vector2(262.0, 618.0))
	bg_poly.append(off + Vector2(262.0, 646.0))
	bg_poly.append(off + Vector2(128.0, 646.0))
	bg_poly.append(off + Vector2(128.0, 618.0))
	bg_poly.append(off + Vector2(14.0, 532.0))
	draw_colored_polygon(bg_poly, Color(0.032, 0.068, 0.142))

	# Subtle glacier playfield flash on multiball / multiplier boost
	if table_flash > 0.01:
		draw_colored_polygon(bg_poly, Color(table_flash_col.r, table_flash_col.g, table_flash_col.b, table_flash * 0.22))
	if tilt_flash > 0.01:
		draw_colored_polygon(bg_poly, Color(1.0, 0.20, 0.26, tilt_flash * 0.26))

	# Playfield aurora decals, shot arrows & central glacier crest
	_draw_playfield_decals(off)

	# Rollover lanes ("P - E - N")
	for idx in rollovers.size():
		var ro: Dictionary = rollovers[idx]
		var rp: Vector2 = off + (ro["pos"] as Vector2)
		var lit: bool = bool(ro["lit"])
		var fl: float = float(ro["flash"])
		var is_skill: bool = skill_shot_ready and idx == skill_shot_lane
		var col: Color = Color(1.0, 0.88, 0.30) if (lit or is_skill) else Color(0.28, 0.64, 0.88)
		var glow_a: float = 0.36 if lit else (0.28 + 0.22 * sin(elapsed * 12.0) if is_skill else 0.08)
		glow_a += fl * 0.45
		draw_circle(rp, 13.0, Color(col.r, col.g, col.b, clampf(glow_a, 0.0, 0.9)))
		draw_arc(rp, 11.0, 0.0, TAU, 20, col if (lit or is_skill) else Color(0.32, 0.56, 0.78, 0.55), 1.6)
		_draw_centered(rp + Vector2(0.0, 5.0), str(ro["letter"]), 13, Color.WHITE if (lit or is_skill) else Color(0.62, 0.84, 0.98))

	# Left Orbit Spinner
	_draw_spinner(off)

	# Left Outlane Cryo Kickback pad
	_draw_kickback(off)

	# 3-Bank Drop Targets ("I - C - E")
	for targ in drop_targets:
		var ta: Vector2 = off + (targ["a"] as Vector2)
		var tb: Vector2 = off + (targ["b"] as Vector2)
		var tc: Vector2 = off + (targ["center"] as Vector2)
		var down: bool = bool(targ["down"])
		var col: Color = targ["col"] as Color
		var fl: float = float(targ["flash"])
		if down:
			draw_line(ta, tb, Color(col.r, col.g, col.b, 0.22), 3.0)
			draw_circle(tc + Vector2(14.0, 0.0), 6.0, Color(col.r, col.g, col.b, 0.55))
		else:
			var c_use: Color = col.lerp(Color.WHITE, fl)
			draw_line(ta, tb, Color(c_use.r, c_use.g, c_use.b, 0.35), 11.0)
			draw_line(ta, tb, c_use, 6.5)
			draw_line(ta, tb, Color.WHITE, 2.0)
			_draw_centered(tc + Vector2(18.0, 4.0), str(targ["letter"]), 12, c_use)

	# Right-side Glacier Standup Target
	var sta: Vector2 = off + (standup_target["a"] as Vector2)
	var stb: Vector2 = off + (standup_target["b"] as Vector2)
	var stcol: Color = (standup_target["col"] as Color).lerp(Color.WHITE, float(standup_target["flash"]))
	draw_line(sta, stb, Color(stcol.r, stcol.g, stcol.b, 0.35), 11.0)
	draw_line(sta, stb, stcol, 6.0)
	draw_line(sta, stb, Color.WHITE, 2.0)

	# Slingshots
	for sl in slingshots:
		var sa: Vector2 = off + (sl["a"] as Vector2)
		var sb: Vector2 = off + (sl["b"] as Vector2)
		var sc: Vector2 = off + (sl["c"] as Vector2)
		var fl: float = float(sl["flash"])
		var scol: Color = (sl["col"] as Color).lerp(Color.WHITE, fl)
		draw_colored_polygon(PackedVector2Array([sa, sb, sc]), Color(0.08, 0.17, 0.32))
		draw_line(sb, sc, Color(0.45, 0.72, 0.92), 3.5)
		draw_line(sc, sa, Color(0.45, 0.72, 0.92), 3.5)
		# Active rubber band face
		draw_line(sa, sb, Color(scol.r, scol.g, scol.b, 0.36 + fl * 0.5), 10.0)
		draw_line(sa, sb, scol, 4.8)
		draw_line(sa, sb, Color.WHITE, 1.6)
		for corner in [sa, sb, sc]:
			draw_circle(corner, 4.5, Color(0.86, 0.96, 1.0))

	# Metallic Walls & Chrome Rails
	for w in walls:
		var wa: Vector2 = off + (w["a"] as Vector2)
		var wb: Vector2 = off + (w["b"] as Vector2)
		draw_line(wa, wb, Color(0.24, 0.80, 1.0, 0.22), 8.0)
		draw_line(wa, wb, Color(0.56, 0.86, 1.0), 4.2)
		draw_line(wa, wb, Color(0.92, 0.98, 1.0, 0.8), 1.4)
		draw_circle(wa, 2.6, Color(0.82, 0.96, 1.0))
		draw_circle(wb, 2.6, Color(0.82, 0.96, 1.0))

	# One-Way Top Arch Gate Wire
	var ga: Vector2 = off + gate_a
	var gb: Vector2 = off + gate_b
	var g_swung_b: Vector2 = ga + (gb - ga).rotated(-gate_swing * 0.55)
	draw_line(ga, g_swung_b, Color(1.0, 0.82, 0.32, 0.9), 3.0)
	draw_circle(ga, 4.0, Color(1.0, 0.88, 0.45))

	# 3 Glowing Pop Bumpers
	for bmp in bumpers:
		var bp: Vector2 = off + (bmp["pos"] as Vector2)
		var pulse: float = float(bmp["pulse"])
		var br: float = float(bmp["r"]) * (1.0 + pulse * 0.16)
		var col: Color = bmp["col"] as Color
		var lit_col: Color = col.lerp(Color.WHITE, pulse * 0.75)
		draw_circle(bp, br + 10.0 + pulse * 8.0, Color(col.r, col.g, col.b, 0.20 + pulse * 0.35))
		draw_circle(bp, br, col.darkened(0.25))
		draw_circle(bp, br * 0.82, lit_col)
		draw_circle(bp, br * 0.46, Color(0.06, 0.12, 0.24))
		draw_arc(bp, br, 0.0, TAU, 28, Color.WHITE, 2.2)
		# Snowflake star spokes inside bumper
		for k in 6:
			var a: float = elapsed * 0.8 + float(k) * PI / 3.0
			draw_line(bp + Vector2(cos(a), sin(a)) * (br * 0.48), bp + Vector2(cos(a), sin(a)) * (br * 0.80), Color(1.0, 1.0, 1.0, 0.75), 1.6)
		_draw_centered(bp + Vector2(0.0, 4.0), str(int(bmp["pts"])), 10, Color.WHITE)

	# Spring Plunger & Compression Gauge
	_draw_plunger(off)

	# Flippers (with crisp glow + afterimage trail)
	_draw_flipper(off + FLIP_L_PIVOT, left_angle, left_trail_a, Color(0.28, 0.92, 1.0))
	_draw_flipper(off + FLIP_R_PIVOT, right_angle, right_trail_a, Color(1.0, 0.42, 0.84))

	# Shockwaves
	for sw in shockwaves:
		var swc: Color = sw["col"] as Color
		swc.a = clampf(float(sw["life"]) / float(sw["max_life"]), 0.0, 1.0) * 0.85
		draw_arc(off + (sw["pos"] as Vector2), float(sw["r"]), 0.0, TAU, 28, swc, 2.6)

	# Pinballs + Motion Trails
	for b in balls:
		var glow: Color = b["glow"] as Color
		var trail: Array = b["trail"]
		for ti in trail.size():
			var frac: float = float(ti + 1) / float(maxi(1, trail.size()))
			var tp: Vector2 = off + (trail[ti] as Vector2)
			draw_circle(tp, BALL_R * frac * 0.86, Color(glow.r, glow.g, glow.b, frac * 0.34))
		var bp: Vector2 = off + (b["pos"] as Vector2)
		draw_circle(bp, BALL_R + 4.5, Color(glow.r, glow.g, glow.b, 0.30 if multiball_active else 0.20))
		# Metallic chrome-ice pinball shading
		draw_circle(bp, BALL_R, Color(0.46, 0.64, 0.80))
		draw_circle(bp + Vector2(-1.0, -1.0), BALL_R * 0.86, Color(0.86, 0.95, 1.0))
		draw_circle(bp + Vector2(-2.8, -2.8), BALL_R * 0.36, Color.WHITE)
		draw_arc(bp, BALL_R, 0.0, TAU, 20, Color(0.95, 0.99, 1.0, 0.75), 1.1)

	# Particles
	for pt in particles:
		var pc: Color = pt["col"] as Color
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle(off + (pt["pos"] as Vector2), float(pt["r"]), pc)

	# Floating Popups
	for fl in popups:
		var fc: Color = fl["col"] as Color
		fc.a = clampf(float(fl["life"]) * 1.4, 0.0, 1.0)
		_draw_centered(off + (fl["pos"] as Vector2), str(fl["text"]), 13, fc)

	# Celebratory Aurora Multiball banner across upper playfield
	if multiball_banner_t > 0.0:
		var ba: float = clampf(multiball_banner_t, 0.0, 1.0)
		var bpulse: float = 0.72 + 0.28 * sin(elapsed * 16.0)
		var br := Rect2(off.x + 48.0, off.y + 324.0, 294.0, 44.0)
		draw_rect(br, Color(0.06, 0.04, 0.16, 0.88 * ba))
		draw_rect(br, Color(1.0, 0.48, 0.88, ba * bpulse), false, 2.2)
		_draw_centered(off + Vector2(PLAY_CX, 344.0), "AURORA MULTIBALL!", 17, Color(1.0, 0.94, 0.56, ba))
		_draw_centered(off + Vector2(PLAY_CX, 360.0), "3 BALLS · 2X SCORING · KICKBACK ARMED", 10, Color(0.48, 0.98, 1.0, ba))

	# Pulsing launch cue when ball rests on plunger during active play
	if state == State.PLAYING and _has_ball_in_plunger() and plunger_pull < 0.04:
		var lp: float = 0.55 + 0.45 * sin(elapsed * 6.0)
		var cue_r := Rect2(off.x + 114.0, off.y + 468.0, 162.0, 28.0)
		draw_rect(cue_r, Color(0.03, 0.08, 0.18, 0.82 * lp))
		draw_rect(cue_r, Color(0.36, 0.94, 1.0, 0.75 * lp), false, 1.4)
		_draw_centered(off + Vector2(PLAY_CX, 486.0), "HOLD SPACE / DRAG PLUNGER", 10, Color(0.84, 0.98, 1.0, lp))


func _draw_playfield_decals(off: Vector2) -> void:
	# Subtle icy lane stripes & aurora crest in center playfield
	var crest_c: Vector2 = off + Vector2(PLAY_CX, 372.0)
	var crest_glow: float = 0.14 + 0.08 * sin(elapsed * 3.0)
	if multiball_active:
		crest_glow = 0.28 + 0.15 * sin(elapsed * 10.0)
	var crest_col: Color = Color(1.0, 0.45, 0.85, crest_glow) if multiball_active else Color(0.28, 0.88, 1.0, crest_glow)
	draw_circle(crest_c, 52.0, crest_col)
	draw_arc(crest_c, 52.0, 0.0, TAU, 36, Color(crest_col.r, crest_col.g, crest_col.b, crest_glow * 2.2), 1.8)
	draw_arc(crest_c, 34.0, 0.0, TAU, 28, Color(0.45, 0.96, 0.88, crest_glow * 1.8), 1.4)
	# Geometric crystal star inside crest
	for k in 6:
		var a: float = float(k) * PI / 3.0 + elapsed * 0.18
		draw_line(crest_c, crest_c + Vector2(cos(a), sin(a)) * 42.0, Color(0.65, 0.95, 1.0, crest_glow * 1.6), 1.4)
	_draw_centered(crest_c + Vector2(0.0, 5.0), "2X" if multiball_active else "%dX" % multiplier, 16, Color(0.82, 0.96, 1.0, 0.55))

	# Glowing chevron shot arrows pointing to Spinner, I-C-E, and Right Standup
	_draw_chevron_arrow(off + Vector2(36.0, 232.0), Vector2(0.0, -1.0), Color(0.32, 0.96, 1.0, 0.55))
	_draw_chevron_arrow(off + Vector2(68.0, 314.0), Vector2(-0.95, -0.25), Color(0.42, 1.0, 0.72, 0.55))
	_draw_chevron_arrow(off + Vector2(326.0, 322.0), Vector2(1.0, 0.0), Color(1.0, 0.48, 0.84, 0.50))

	# Ball Save shield icon between flippers!
	var save_c: Vector2 = off + Vector2(PLAY_CX, 542.0)
	if ball_save_t > 0.0:
		var sp: float = 0.55 + 0.45 * sin(elapsed * 14.0)
		draw_circle(save_c, 16.0, Color(0.28, 0.98, 0.80, 0.25 * sp))
		draw_arc(save_c, 13.0, 0.0, TAU, 20, Color(0.42, 1.0, 0.84, sp), 2.0)
		_draw_centered(save_c + Vector2(0.0, 4.0), "SAVE", 9, Color(0.92, 1.0, 0.96))
	else:
		draw_arc(save_c, 11.0, 0.0, TAU, 20, Color(0.25, 0.42, 0.62, 0.28), 1.2)
		_draw_centered(save_c + Vector2(0.0, 4.0), "SAVE", 8, Color(0.36, 0.54, 0.74, 0.38))

	# Plunger lane subtle label
	_draw_centered(off + Vector2(PLUNGER_X, 535.0), "PULL", 9, Color(0.50, 0.80, 0.96, 0.55))


func _draw_chevron_arrow(pos: Vector2, dir: Vector2, col: Color) -> void:
	var d: Vector2 = dir.normalized()
	var side := Vector2(-d.y, d.x)
	var tip: Vector2 = pos + d * 8.0
	var b1: Vector2 = pos - d * 6.0 + side * 7.0
	var b2: Vector2 = pos - d * 6.0 - side * 7.0
	draw_colored_polygon(PackedVector2Array([tip, b1, b2]), col)


func _draw_spinner(off: Vector2) -> void:
	var sx0: float = off.x + spinner_x0
	var sx1: float = off.x + spinner_x1
	var sy: float = off.y + spinner_y
	var half_h: float = maxf(2.0, absf(cos(spinner_angle)) * 10.0)
	var col: Color = Color(0.36, 0.96, 1.0).lerp(Color.WHITE, spinner_flash)
	draw_line(Vector2(sx0 - 3.0, sy), Vector2(sx1 + 3.0, sy), Color(0.76, 0.90, 1.0), 2.0)
	var vr := Rect2(sx0 + 3.0, sy - half_h, (sx1 - sx0) - 6.0, half_h * 2.0)
	draw_rect(vr, Color(col.r, col.g, col.b, 0.45 + spinner_flash * 0.4))
	draw_rect(vr, col, false, 1.6)


func _draw_kickback(off: Vector2) -> void:
	var kc: Vector2 = off + Vector2(30.0, 524.0)
	if kickback_armed:
		var pulse: float = 0.6 + 0.4 * sin(elapsed * 7.5)
		draw_rect(Rect2(kc.x - 11.0, kc.y - 4.0, 22.0, 8.0), Color(0.28, 0.96, 1.0, 0.85))
		draw_circle(kc - Vector2(0.0, 14.0), 9.0, Color(0.28, 0.96, 1.0, 0.25 * pulse))
		_draw_chevron_arrow(kc - Vector2(0.0, 16.0), Vector2(0.0, -1.0), Color(0.55, 1.0, 1.0, 0.85 * pulse))
	else:
		draw_rect(Rect2(kc.x - 11.0, kc.y - 3.0, 22.0, 6.0), Color(0.18, 0.28, 0.42, 0.7))
	if kickback_flash > 0.01:
		draw_rect(Rect2(kc.x - 10.0, kc.y - 95.0, 20.0, 95.0), Color(0.45, 1.0, 1.0, kickback_flash * 0.55))


func _draw_plunger(off: Vector2) -> void:
	var px: float = off.x + PLUNGER_X
	var top_y: float = off.y + PLUNGER_REST_Y + plunger_pull * PLUNGER_PULL_MAX
	var bot_y: float = off.y + 636.0
	# Plunger head plate
	var head_col: Color = Color(0.92, 0.98, 1.0).lerp(Color(0.32, 0.98, 1.0), plunger_flash)
	draw_rect(Rect2(px - 12.0, top_y, 24.0, 6.0), head_col)
	# Center shaft
	draw_line(Vector2(px, top_y + 6.0), Vector2(px, bot_y), Color(0.65, 0.80, 0.94), 3.2)
	# Coiled spring
	var coils: int = 7
	var prev_pt := Vector2(px, top_y + 6.0)
	for c in range(1, coils + 1):
		var frac: float = float(c) / float(coils)
		var cy: float = lerpf(top_y + 6.0, bot_y - 2.0, frac)
		var cx: float = px + (8.0 if c % 2 == 1 else -8.0)
		var next_pt := Vector2(cx, cy)
		var sc: Color = Color(0.38, 0.92, 1.0).lerp(Color(1.0, 0.36, 0.62), plunger_pull)
		draw_line(prev_pt, next_pt, sc, 2.0)
		prev_pt = next_pt
	# Pull knob below floor
	draw_circle(Vector2(px, bot_y + 5.0), 6.5, Color(1.0, 0.34, 0.56))
	draw_circle(Vector2(px - 1.5, bot_y + 3.5), 2.0, Color(1.0, 0.85, 0.92))
	# Side power compression meter
	if plunger_pull > 0.02 or _has_ball_in_plunger():
		var bar_h: float = 52.0
		var bar_r := Rect2(off.x + 413.0, off.y + 580.0, 6.0, bar_h)
		draw_rect(bar_r, Color(0.08, 0.14, 0.24))
		var fill_h: float = bar_h * plunger_pull
		var fc: Color = Color(0.30, 0.95, 1.0).lerp(Color(1.0, 0.34, 0.64), plunger_pull)
		draw_rect(Rect2(bar_r.position.x, bar_r.position.y + (bar_h - fill_h), bar_r.size.x, fill_h), fc)


func _draw_flipper(pivot: Vector2, angle: float, trail_angle: float, col: Color) -> void:
	var dir := Vector2(cos(angle), sin(angle))
	var tip: Vector2 = pivot + dir * FLIP_LEN
	var perp := Vector2(-dir.y, dir.x)

	# Motion afterimage glow on fast flip
	if absf(angle - trail_angle) > 0.04:
		var tdir := Vector2(cos(trail_angle), sin(trail_angle))
		var ttip: Vector2 = pivot + tdir * FLIP_LEN
		draw_line(pivot, ttip, Color(col.r, col.g, col.b, 0.24), 13.0)

	# Tapered quad polygon for arcade flipper shape
	var poly := PackedVector2Array([
		pivot + perp * FLIP_R_BASE,
		tip + perp * FLIP_R_TIP,
		tip - perp * FLIP_R_TIP,
		pivot - perp * FLIP_R_BASE,
	])
	var use_col: Color = col.darkened(0.45) if tilted else col
	draw_colored_polygon(poly, use_col)
	draw_circle(pivot, FLIP_R_BASE, use_col)
	draw_circle(tip, FLIP_R_TIP, use_col)

	# Bright inner chrome core
	var inner := PackedVector2Array([
		pivot + perp * (FLIP_R_BASE * 0.50),
		tip + perp * (FLIP_R_TIP * 0.45),
		tip - perp * (FLIP_R_TIP * 0.45),
		pivot - perp * (FLIP_R_BASE * 0.50),
	])
	draw_colored_polygon(inner, Color(0.92, 0.98, 1.0, 0.85))
	draw_circle(pivot, 4.2, Color(0.08, 0.14, 0.26))
	draw_arc(pivot, 4.2, 0.0, TAU, 16, Color.WHITE, 1.2)


func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + float(idx) * float(sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)


func _draw_overlay(title: String, body: String, cta: String) -> void:
	draw_rect(Rect2(0.0, 0.0, VIEW_W, VIEW_H), Color(0.01, 0.025, 0.06, 0.68))
	var box := Rect2(VIEW_W * 0.5 - 295.0, VIEW_H * 0.30, 590.0, 198.0)
	draw_rect(box, Color(0.036, 0.078, 0.165, 0.96))
	draw_rect(box, Color(0.34, 0.92, 1.0, 0.90), false, 2.2)
	draw_rect(Rect2(box.position, Vector2(box.size.x, 4.0)), Color(1.0, 0.44, 0.84))
	_draw_centered(Vector2(VIEW_W * 0.5, box.position.y + 46.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(VIEW_W * 0.5, box.position.y + 84.0), body, 13, Color(0.82, 0.94, 1.0))
	var pulse: float = 0.72 + 0.28 * sin(elapsed * 5.0)
	_draw_centered(Vector2(VIEW_W * 0.5, box.position.y + 168.0), cta, 15, Color(0.42, 0.98, 0.88, pulse))
