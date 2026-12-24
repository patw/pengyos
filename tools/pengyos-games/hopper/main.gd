extends Node2D
## Frost Hopper — Atari Frogger style arctic crossing (Godot 4.8).
## Dodge fat belly-sliding seals & snowplows on the tundra road, then hop ice floes
## and diving walruses past patrolling killer whales (orcas) into 5 cozy igloos!
## Arrows/WASD/Gamepad D-Pad: hop | R/F2: restart | M: mute | G: Remix in Godot.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "hopper"
const COLS := 13
const ROWS := 13  # 0: igloos, 1-5: orca river, 6: safe snowbank, 7-11: seal highway, 12: start bank
const CELL := 46.0
const BOARD_W := float(COLS) * CELL
const BOARD_H := float(ROWS) * CELL
const HUD_TOP := 44.0

const GOAL_COLS: Array[int] = [1, 4, 6, 8, 11]

enum State { READY, PLAYING, DYING, GAME_OVER }

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var lives: int = 4
var stage: int = 1
var time_left: float = 40.0
var highest_row_reached: int = 12

var px: float = 6.5 * CELL
var py: int = 12
var hop_t: float = 0.0
var hop_from: Vector2 = Vector2.ZERO
var facing: Vector2 = Vector2(0.0, -1.0)
var dying_t: float = 0.0
var death_kind: String = ""  # "squish", "chomp", "splash", "time"
var death_pos: Vector2 = Vector2.ZERO

var goals_filled: Array[bool] = [false, false, false, false, false]
var lanes: Array[Dictionary] = []  # per-row lane objects
var particles: Array[Dictionary] = []
var floaters: Array[Dictionary] = []
var shake: float = 0.0
var elapsed: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0

var _rng := RandomNumberGenerator.new()
var _font: Font

func _ready() -> void:
	Shell.apply_default_window_size()
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = SfxScript.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	_reset_game(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_reset_game(true)
	_try_hop(Vector2i(0, -1))
	for _i in 20:
		_step_game(0.016)
	assert(py == 11, "penguin failed to hop")
	assert(lanes.size() == 10, "expected 10 active lanes")
	print("SMOKE_OK hopper stage=%d py=%d score=%d" % [stage, py, score])
	get_tree().quit(0)

func _reset_game(start_now: bool) -> void:
	state = State.PLAYING if start_now else State.READY
	score = 0
	lives = 4
	stage = 1
	goals_filled = [false, false, false, false, false]
	particles.clear()
	floaters.clear()
	_build_lanes()
	_respawn_penguin()

func _respawn_penguin() -> void:
	px = 6.5 * CELL
	py = 12
	highest_row_reached = 12
	time_left = 40.0
	hop_t = 0.0
	facing = Vector2(0.0, -1.0)

func _build_lanes() -> void:
	lanes.clear()
	var spd_mul: float = 1.0 + float(stage - 1) * 0.16
	# River rows 1..5: ice floes, diving walrus pods, and killer whale (orca) hazards!
	# Each lane has platforms (safe) and optional orca (deadly swimmer in the gaps!)
	var river_specs: Array[Dictionary] = [
		{"row": 1, "dir": 1.0, "spd": 82.0, "kind": "floe", "w": 3.0, "cnt": 3, "orca": true},
		{"row": 2, "dir": -1.0, "spd": 96.0, "kind": "walrus", "w": 2.1, "cnt": 3, "orca": false},
		{"row": 3, "dir": 1.0, "spd": 118.0, "kind": "floe", "w": 3.6, "cnt": 2, "orca": true},
		{"row": 4, "dir": -1.0, "spd": 74.0, "kind": "walrus", "w": 2.4, "cnt": 3, "orca": false},
		{"row": 5, "dir": 1.0, "spd": 90.0, "kind": "floe", "w": 2.6, "cnt": 3, "orca": true},
	]
	for sp in river_specs:
		var objs: Array[Dictionary] = []
		var cnt: int = int(sp["cnt"])
		var span: float = (BOARD_W + 180.0) / float(cnt)
		var ow: float = float(sp["w"]) * CELL
		for k in cnt:
			objs.append({
				"x": float(k) * span, "w": ow, "kind": str(sp["kind"]),
				"dive_phase": float(k) * 2.1, "dives": (str(sp["kind"]) == "walrus" and k == 0),
				"has_fish": (int(sp["row"]) == 3 and k == 0),
			})
		# Add patrolling killer whales in the water gaps between floes!
		if bool(sp["orca"]):
			objs.append({
				"x": span * 0.55, "w": CELL * 1.45, "kind": "orca",
				"dive_phase": 0.0, "dives": false, "has_fish": false,
			})
		lanes.append({
			"row": int(sp["row"]), "zone": "river",
			"vx": float(sp["dir"]) * float(sp["spd"]) * spd_mul,
			"objs": objs,
		})

	# Road rows 7..11: Fat sliding seals, snowplows, toboggans, snowcats!
	var road_specs: Array[Dictionary] = [
		{"row": 7, "dir": -1.0, "spd": 115.0, "kind": "plow", "w": 2.3, "cnt": 2},
		{"row": 8, "dir": 1.0, "spd": 145.0, "kind": "toboggan", "w": 1.5, "cnt": 3},
		{"row": 9, "dir": -1.0, "spd": 88.0, "kind": "seal", "w": 2.2, "cnt": 3},
		{"row": 10, "dir": 1.0, "spd": 102.0, "kind": "seal", "w": 2.0, "cnt": 3},
		{"row": 11, "dir": -1.0, "spd": 80.0, "kind": "snowcat", "w": 1.7, "cnt": 3},
	]
	for sp in road_specs:
		var objs: Array[Dictionary] = []
		var cnt: int = int(sp["cnt"])
		var span: float = (BOARD_W + 180.0) / float(cnt)
		for k in cnt:
			objs.append({"x": float(k) * span + _rng.randf_range(0.0, 28.0), "w": float(sp["w"]) * CELL, "kind": str(sp["kind"])})
		lanes.append({
			"row": int(sp["row"]), "zone": "road",
			"vx": float(sp["dir"]) * float(sp["spd"]) * spd_mul,
			"objs": objs,
		})

func _spawn_particles(pos: Vector2, col: Color, count: int = 14) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(50.0, 200.0)
		particles.append({
			"pos": pos, "vel": Vector2(cos(a), sin(a)) * s,
			"col": col, "life": _rng.randf_range(0.25, 0.65), "max_life": 0.65,
			"r": _rng.randf_range(2.5, 5.0),
		})

func _add_score(pts: int, pos: Vector2) -> void:
	score += pts
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	if pts >= 50:
		floaters.append({"pos": pos, "text": "+%d" % pts, "col": Color(1.0, 0.90, 0.35), "life": 0.85})

func _try_hop(d: Vector2i) -> void:
	if state != State.PLAYING or hop_t > 0.04:
		return
	var nx: float = px + float(d.x) * CELL
	var ny: int = py + d.y
	if ny < 0 or ny >= ROWS or nx < CELL * 0.45 or nx > BOARD_W - CELL * 0.45:
		return
	hop_from = Vector2(px, float(py) * CELL + CELL * 0.5)
	px = nx
	py = ny
	hop_t = 0.11
	facing = Vector2(float(d.x), float(d.y))
	sfx.play_flap()
	if py < highest_row_reached:
		highest_row_reached = py
		_add_score(10, Vector2(px, float(py) * CELL))

	# Reached the igloo goal row!
	if py == 0:
		var landed_idx: int = -1
		for gi in GOAL_COLS.size():
			var gx: float = (float(GOAL_COLS[gi]) + 0.5) * CELL
			if absf(px - gx) < CELL * 0.85 and not goals_filled[gi]:
				landed_idx = gi
				break
		if landed_idx != -1:
			goals_filled[landed_idx] = true
			var bonus: int = 100 + int(time_left) * 10
			_add_score(bonus, Vector2(px, CELL * 0.6))
			sfx.play_powerup()
			_spawn_particles(Vector2(px, CELL * 0.5), Color(0.45, 0.98, 1.0), 18)
			var all_done: bool = true
			for f in goals_filled:
				if not f:
					all_done = false
					break
			if all_done:
				stage += 1
				_add_score(500, Vector2(BOARD_W * 0.5, BOARD_H * 0.4))
				sfx.play_win()
				goals_filled = [false, false, false, false, false]
				_build_lanes()
			_respawn_penguin()
		else:
			_kill_penguin("splash")

func _kill_penguin(kind: String) -> void:
	if state != State.PLAYING:
		return
	state = State.DYING
	dying_t = 1.1
	death_kind = kind
	death_pos = Vector2(px, float(py) * CELL + CELL * 0.5)
	shake = 9.0
	sfx.play_explosion()
	var col: Color = Color(0.42, 0.86, 1.0) if kind in ["splash", "chomp"] else Color(1.0, 0.42, 0.36)
	_spawn_particles(death_pos, col, 22)
	var label: String = "SQUISHED!" if kind == "squish" else ("CHOMPED BY ORCA!" if kind == "chomp" else ("FROZEN SPLASH!" if kind == "splash" else "TIME UP!"))
	floaters.append({"pos": death_pos + Vector2(-50.0, -18.0), "text": label, "col": Color(1.0, 0.46, 0.36), "life": 1.0})

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			KEY_R, KEY_F2: _reset_game(true)
			KEY_SPACE, KEY_ENTER:
				if state == State.READY or state == State.GAME_OVER:
					_reset_game(true)
			KEY_UP, KEY_W: _try_hop(Vector2i(0, -1))
			KEY_DOWN, KEY_S: _try_hop(Vector2i(0, 1))
			KEY_LEFT, KEY_A: _try_hop(Vector2i(-1, 0))
			KEY_RIGHT, KEY_D: _try_hop(Vector2i(1, 0))
	elif event is InputEventJoypadButton and event.pressed:
		if state == State.READY or state == State.GAME_OVER:
			if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]:
				_reset_game(true)
			return
		match event.button_index:
			JOY_BUTTON_DPAD_UP: _try_hop(Vector2i(0, -1))
			JOY_BUTTON_DPAD_DOWN: _try_hop(Vector2i(0, 1))
			JOY_BUTTON_DPAD_LEFT: _try_hop(Vector2i(-1, 0))
			JOY_BUTTON_DPAD_RIGHT: _try_hop(Vector2i(1, 0))
			JOY_BUTTON_BACK: _reset_game(true)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 26.0)
	hop_t = maxf(0.0, hop_t - dt)
	var i: int = particles.size() - 1
	while i >= 0:
		particles[i]["life"] = float(particles[i]["life"]) - dt
		if float(particles[i]["life"]) <= 0.0: particles.remove_at(i)
		else: particles[i]["pos"] = (particles[i]["pos"] as Vector2) + (particles[i]["vel"] as Vector2) * dt
		i -= 1
	var fi: int = floaters.size() - 1
	while fi >= 0:
		floaters[fi]["life"] = float(floaters[fi]["life"]) - dt
		if float(floaters[fi]["life"]) <= 0.0: floaters.remove_at(fi)
		else:
			var fp: Vector2 = floaters[fi]["pos"]
			fp.y -= dt * 36.0
			floaters[fi]["pos"] = fp
		fi -= 1

	if state == State.PLAYING:
		_step_game(dt)
	elif state == State.DYING:
		dying_t -= dt
		if dying_t <= 0.0:
			lives -= 1
			if lives <= 0:
				state = State.GAME_OVER
				sfx.play_lose()
			else:
				state = State.PLAYING
				_respawn_penguin()
	queue_redraw()

func _is_walrus_submerged(o: Dictionary) -> bool:
	if not bool(o.get("dives", false)):
		return false
	return sin(elapsed * 1.45 + float(o["dive_phase"])) < -0.62

func _step_game(dt: float) -> void:
	time_left = maxf(0.0, time_left - dt)
	if time_left <= 0.0:
		_kill_penguin("time")
		return

	var on_platform: bool = false
	var ride_vx: float = 0.0

	for lane in lanes:
		var vx: float = float(lane["vx"])
		var row: int = int(lane["row"])
		var zone: String = str(lane["zone"])
		var objs: Array = lane["objs"]
		for o in objs:
			var ox: float = float(o["x"]) + vx * dt
			var ow: float = float(o["w"])
			if vx > 0.0 and ox > BOARD_W + 90.0:
				ox = -ow - 90.0
			elif vx < 0.0 and ox + ow < -90.0:
				ox = BOARD_W + 90.0
			o["x"] = ox

			if py == row:
				var pad: float = 8.0 if zone == "road" else 4.0
				if px > ox - pad and px < ox + ow + pad:
					if zone == "road":
						_kill_penguin("squish")
						return
					elif str(o["kind"]) == "orca":
						_kill_penguin("chomp")
						return
					elif not _is_walrus_submerged(o):
						on_platform = true
						ride_vx = vx
						if bool(o.get("has_fish", false)):
							o["has_fish"] = false
							sfx.play_score(1.4)
							_add_score(200, Vector2(px, float(py) * CELL))

	if py >= 1 and py <= 5:
		if not on_platform:
			_kill_penguin("splash")
			return
		px += ride_vx * dt
		if px < 8.0 or px > BOARD_W - 8.0:
			_kill_penguin("splash")
			return

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var ox: float = (vp.x - BOARD_W) * 0.5
	var oy: float = HUD_TOP + (vp.y - HUD_TOP - BOARD_H) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var base := Vector2(ox, oy) + sh

	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.025, 0.06, 0.12))

	# 1. Zones: Goal bank (row 0), Orca River (rows 1-5), Safe snowbank (row 6), Seal Ice Highway (rows 7-11), Start bank (row 12)
	draw_rect(Rect2(base.x, base.y, BOARD_W, CELL), Color(0.14, 0.34, 0.48))
	draw_rect(Rect2(base.x, base.y + CELL, BOARD_W, CELL * 5.0), Color(0.04, 0.19, 0.36))
	draw_rect(Rect2(base.x, base.y + CELL * 6.0, BOARD_W, CELL), Color(0.76, 0.88, 0.96))
	draw_rect(Rect2(base.x, base.y + CELL * 7.0, BOARD_W, CELL * 5.0), Color(0.15, 0.19, 0.27))
	draw_rect(Rect2(base.x, base.y + CELL * 12.0, BOARD_W, CELL), Color(0.76, 0.88, 0.96))

	# Water ripples & icy lane dashes
	for r in range(1, 6):
		var wy: float = base.y + (float(r) + 0.5) * CELL
		for wx in range(0, COLS, 2):
			var rx: float = base.x + fmod(float(wx) * CELL + elapsed * (22.0 if r % 2 == 0 else -22.0) + BOARD_W, BOARD_W)
			draw_line(Vector2(rx, wy), Vector2(rx + 24.0, wy), Color(0.35, 0.72, 0.95, 0.22), 2.0)
	for r in range(8, 12):
		var ly: float = base.y + float(r) * CELL
		for x in range(0, int(BOARD_W), 36):
			draw_line(Vector2(base.x + float(x), ly), Vector2(base.x + float(x) + 18.0, ly), Color(0.82, 0.90, 0.98, 0.28), 2.0)

	# 2. Five cozy Igloo homes on row 0
	for gi in GOAL_COLS.size():
		var gx: float = base.x + (float(GOAL_COLS[gi]) + 0.5) * CELL
		var gy: float = base.y + CELL * 0.55
		draw_circle(Vector2(gx, gy + 4.0), 21.0, Color(0.82, 0.93, 1.0))
		draw_rect(Rect2(gx - 21.0, gy + 4.0, 42.0, 14.0), Color(0.82, 0.93, 1.0))
		draw_circle(Vector2(gx, gy + 8.0), 9.0, Color(0.08, 0.16, 0.26))
		if goals_filled[gi]:
			# Happy rescued penguin peeking out of the igloo!
			draw_circle(Vector2(gx, gy + 4.0), 10.0, Color(0.12, 0.18, 0.28))
			draw_circle(Vector2(gx, gy + 6.0), 6.0, Color.WHITE)
			draw_circle(Vector2(gx, gy + 2.0), 3.0, Color(1.0, 0.62, 0.16))

	# 3. Draw lane objects (ice floes, diving walruses, killer whales, fat seals, snowplows, toboggans)
	for lane in lanes:
		var row: int = int(lane["row"])
		var vx: float = float(lane["vx"])
		var dir: float = 1.0 if vx >= 0.0 else -1.0
		var cy: float = base.y + (float(row) + 0.5) * CELL
		for o in lane["objs"]:
			var x: float = base.x + float(o["x"])
			var w: float = float(o["w"])
			var kind: String = str(o["kind"])
			match kind:
				"floe":
					draw_rect(Rect2(x + 2.0, cy - 16.0, w - 4.0, 32.0), Color(0.76, 0.94, 1.0))
					draw_rect(Rect2(x + 6.0, cy - 12.0, w - 12.0, 22.0), Color(0.92, 0.98, 1.0))
					if bool(o.get("has_fish", false)):
						draw_circle(Vector2(x + w * 0.5, cy), 8.0, Color(1.0, 0.84, 0.24))
				"walrus":
					var sub: bool = _is_walrus_submerged(o)
					var warn: bool = bool(o.get("dives", false)) and sin(elapsed * 1.45 + float(o["dive_phase"])) < -0.25
					var col: Color = Color(0.28, 0.48, 0.68, 0.35) if sub else (Color(0.68, 0.52, 0.44) if not warn else Color(0.86, 0.52, 0.40))
					draw_rect(Rect2(x + 4.0, cy - 14.0, w - 8.0, 28.0), col)
					if not sub:
						# Cute ivory tusks!
						var hx: float = x + w - 12.0 if dir > 0.0 else x + 12.0
						draw_line(Vector2(hx, cy + 2.0), Vector2(hx, cy + 12.0), Color.WHITE, 2.5)
						draw_line(Vector2(hx - 5.0 * dir, cy + 2.0), Vector2(hx - 5.0 * dir, cy + 12.0), Color.WHITE, 2.5)
				"orca":
					# Killer Whale! Rounded streamlined marine silhouette, white belly/eyepatch & tall curved dorsal fin
					var cx: float = x + w * 0.5
					var hw: float = w * 0.46
					var tail_w: float = sin(elapsed * 8.0 + x * 0.05) * 2.5
					# Rounded streamlined body polygon (smooth curved snout + tapered tail stock)
					var body_pts := PackedVector2Array([
						Vector2(cx + hw * dir, cy + 1.0),
						Vector2(cx + hw * 0.88 * dir, cy - 7.5),
						Vector2(cx + hw * 0.48 * dir, cy - 12.0),
						Vector2(cx - hw * 0.05 * dir, cy - 12.5),
						Vector2(cx - hw * 0.52 * dir, cy - 9.0),
						Vector2(cx - hw * 0.86 * dir, cy - 4.0 + tail_w * 0.5),
						Vector2(cx - hw * 0.96 * dir, cy + tail_w),
						Vector2(cx - hw * 0.86 * dir, cy + 4.5 + tail_w * 0.5),
						Vector2(cx - hw * 0.48 * dir, cy + 9.5),
						Vector2(cx + hw * 0.10 * dir, cy + 12.0),
						Vector2(cx + hw * 0.62 * dir, cy + 11.0),
						Vector2(cx + hw * 0.92 * dir, cy + 6.5),
					])
					draw_polygon(body_pts, PackedColorArray([Color(0.05, 0.07, 0.12)]))
					# Rounded tail flukes
					draw_polygon(PackedVector2Array([
						Vector2(cx - hw * 0.86 * dir, cy + tail_w),
						Vector2(cx - (hw + 8.0) * dir, cy - 9.0 + tail_w),
						Vector2(cx - (hw + 4.0) * dir, cy + tail_w),
						Vector2(cx - (hw + 8.0) * dir, cy + 9.0 + tail_w),
					]), PackedColorArray([Color(0.06, 0.09, 0.15)]))
					# Curved white chin/belly + flank sweep
					draw_polygon(PackedVector2Array([
						Vector2(cx + hw * 0.78 * dir, cy + 4.5),
						Vector2(cx + hw * 0.25 * dir, cy + 4.0),
						Vector2(cx - hw * 0.28 * dir, cy + 2.5),
						Vector2(cx - hw * 0.45 * dir, cy + 8.5),
						Vector2(cx + hw * 0.12 * dir, cy + 11.2),
						Vector2(cx + hw * 0.62 * dir, cy + 10.2),
					]), PackedColorArray([Color(0.95, 0.98, 1.0)]))
					# Iconic rounded white eyepatch + eye
					draw_circle(Vector2(cx + hw * 0.52 * dir, cy - 4.5), 4.2, Color(0.96, 0.98, 1.0))
					draw_circle(Vector2(cx + hw * 0.60 * dir, cy - 3.5), 1.6, Color(0.05, 0.07, 0.12))
					# Sleek curved dorsal fin
					draw_polygon(PackedVector2Array([
						Vector2(cx + hw * 0.12 * dir, cy - 11.5),
						Vector2(cx - hw * 0.08 * dir, cy - 23.0),
						Vector2(cx - hw * 0.22 * dir, cy - 24.5),
						Vector2(cx - hw * 0.20 * dir, cy - 11.5),
					]), PackedColorArray([Color(0.05, 0.07, 0.12)]))
					# Subtle chomping mouth pulse
					if int(elapsed * 5.0) % 2 == 0:
						draw_circle(Vector2(cx + hw * 0.86 * dir, cy + 4.0), 3.6, Color(0.94, 0.34, 0.38))
				"seal":
					# LONG FAT BELLY-SLIDING SEAL! Streamlined elongated seal body, hind flippers, side flipper & cute face
					var cx: float = x + w * 0.5
					var hw: float = w * 0.47
					var wobble: float = sin(elapsed * 8.5 + x * 0.04) * 1.6
					var seal_top := Color(0.46, 0.53, 0.61)
					var seal_mid := Color(0.56, 0.63, 0.70)
					var seal_belly := Color(0.74, 0.79, 0.85)
					# Trailing V-shaped hind tail flippers at the back
					draw_polygon(PackedVector2Array([
						Vector2(cx - hw * 0.76 * dir, cy + 1.0 + wobble),
						Vector2(cx - (hw + 6.0) * dir, cy - 7.5 + wobble),
						Vector2(cx - (hw + 2.0) * dir, cy + 1.5 + wobble),
						Vector2(cx - (hw + 6.0) * dir, cy + 9.5 + wobble),
					]), PackedColorArray([Color(0.35, 0.41, 0.49)]))
					# Long plump tapered seal body
					var body_s := PackedVector2Array([
						Vector2(cx + hw * 0.78 * dir, cy - 2.0 + wobble),
						Vector2(cx + hw * 0.46 * dir, cy - 12.5 + wobble),
						Vector2(cx - hw * 0.05 * dir, cy - 14.0 + wobble),
						Vector2(cx - hw * 0.52 * dir, cy - 10.5 + wobble),
						Vector2(cx - hw * 0.84 * dir, cy - 4.0 + wobble),
						Vector2(cx - hw * 0.84 * dir, cy + 5.5 + wobble),
						Vector2(cx - hw * 0.44 * dir, cy + 12.5 + wobble),
						Vector2(cx + hw * 0.16 * dir, cy + 14.0 + wobble),
						Vector2(cx + hw * 0.68 * dir, cy + 11.5 + wobble),
					])
					draw_polygon(body_s, PackedColorArray([seal_top]))
					# Lighter spotted/plump belly highlight
					draw_polygon(PackedVector2Array([
						Vector2(cx + hw * 0.56 * dir, cy + 2.0 + wobble),
						Vector2(cx - hw * 0.52 * dir, cy + 3.0 + wobble),
						Vector2(cx - hw * 0.36 * dir, cy + 11.2 + wobble),
						Vector2(cx + hw * 0.18 * dir, cy + 12.8 + wobble),
						Vector2(cx + hw * 0.58 * dir, cy + 10.0 + wobble),
					]), PackedColorArray([seal_belly]))
					# Cute side flipper resting along the flank
					draw_polygon(PackedVector2Array([
						Vector2(cx + hw * 0.36 * dir, cy + 3.0 + wobble),
						Vector2(cx + hw * 0.05 * dir, cy + 14.5 + wobble),
						Vector2(cx - hw * 0.08 * dir, cy + 10.5 + wobble),
						Vector2(cx + hw * 0.18 * dir, cy + 2.0 + wobble),
					]), PackedColorArray([Color(0.36, 0.42, 0.50)]))
					# Raised rounded seal head + snout facing travel direction
					var hx: float = cx + hw * 0.72 * dir
					var hy: float = cy - 4.5 + wobble
					draw_circle(Vector2(hx, hy), 10.5, seal_mid)
					draw_circle(Vector2(hx + 6.5 * dir, hy + 2.5), 6.2, seal_belly)
					# Single clean side-profile glossy eye (with white glint) + dark nose + whiskers!
					draw_circle(Vector2(hx + 2.5 * dir, hy - 2.5), 2.8, Color(0.05, 0.07, 0.10))
					draw_circle(Vector2(hx + 3.3 * dir, hy - 3.3), 0.9, Color.WHITE)
					draw_circle(Vector2(hx + 11.0 * dir, hy + 1.2), 2.6, Color(0.08, 0.09, 0.12))
					for wy in [-1.0, 2.0, 5.0]:
						draw_line(
							Vector2(hx + 8.0 * dir, hy + 2.5 + wy * 0.4),
							Vector2(hx + 16.0 * dir, hy + 2.0 + wy),
							Color(0.92, 0.95, 0.98, 0.78), 1.0
						)
				"plow":
					draw_rect(Rect2(x + 8.0, cy - 16.0, w - 16.0, 32.0), Color(0.96, 0.72, 0.16))
					draw_rect(Rect2(x + (w - 14.0 if dir > 0.0 else 0.0), cy - 19.0, 14.0, 38.0), Color(0.84, 0.88, 0.94))
					draw_circle(Vector2(x + w * 0.5, cy), 4.0, Color(1.0, 0.35, 0.18) if int(elapsed * 8.0) % 2 == 0 else Color(1.0, 0.90, 0.35))
				"toboggan":
					draw_rect(Rect2(x + 4.0, cy - 11.0, w - 8.0, 22.0), Color(0.88, 0.28, 0.26))
					draw_line(Vector2(x + 4.0, cy + 12.0), Vector2(x + w - 4.0, cy + 12.0), Color(0.92, 0.96, 1.0), 3.0)
				"snowcat":
					draw_rect(Rect2(x + 4.0, cy - 15.0, w - 8.0, 30.0), Color(0.32, 0.74, 0.94))
					draw_rect(Rect2(x + 10.0, cy - 10.0, w - 20.0, 12.0), Color(0.10, 0.20, 0.32))

	# 4. Player Penguin (with animated hop arc & squash/stretch!)
	if state != State.DYING:
		var target_pos := Vector2(px, float(py) * CELL + CELL * 0.5)
		var t: float = 1.0 - (hop_t / 0.11) if hop_t > 0.0 else 1.0
		var draw_p: Vector2 = hop_from.lerp(target_pos, t) + base
		var hop_arc: float = sin(t * PI) * 12.0 if hop_t > 0.0 else 0.0
		draw_circle(draw_p + Vector2(0.0, 8.0), 13.0, Color(0.0, 0.0, 0.0, 0.25))
		var p_body := draw_p - Vector2(0.0, hop_arc)
		draw_circle(p_body, 15.0, Color(0.11, 0.16, 0.25))
		draw_circle(p_body + Vector2(0.0, 2.5), 9.5, Color.WHITE)
		draw_circle(p_body + facing * 8.0, 4.0, Color(1.0, 0.62, 0.16))
		draw_circle(p_body + Vector2(-4.0, -5.0), 2.2, Color.WHITE)
		draw_circle(p_body + Vector2(4.0, -5.0), 2.2, Color.WHITE)
	elif death_kind == "squish":
		# Comical flattened penguin pancake!
		var dp: Vector2 = death_pos + base
		draw_rect(Rect2(dp.x - 22.0, dp.y - 6.0, 44.0, 12.0), Color(0.14, 0.20, 0.30))
		draw_rect(Rect2(dp.x - 12.0, dp.y - 3.0, 24.0, 6.0), Color.WHITE)

	# Mask left/right margins so off-board wrapping seals, orcas, and floes clip cleanly at the board edges
	if base.x > 0.0:
		draw_rect(Rect2(0.0, 0.0, base.x, vp.y), Color(0.025, 0.06, 0.12))
	if base.x + BOARD_W < vp.x:
		draw_rect(Rect2(base.x + BOARD_W, 0.0, vp.x - (base.x + BOARD_W), vp.y), Color(0.025, 0.06, 0.12))

	# Frame border around board
	draw_rect(Rect2(base.x, base.y, BOARD_W, BOARD_H), Color(0.42, 0.84, 1.0, 0.65), false, 2.0)

	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle((pt["pos"] as Vector2) + base, float(pt["r"]), pc)
	for fl in floaters:
		draw_string(_font, (fl["pos"] as Vector2) + base, str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, fl["col"])

	# Top HUD
	draw_rect(Rect2(0.0, 0.0, vp.x, HUD_TOP), Color(0.03, 0.06, 0.12))
	draw_string(_font, Vector2(ox, 28.0), "SCORE %05d   BEST %05d   STAGE %d   LIVES %d" % [score, best, stage, lives], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	# Timer bar
	var tx: float = ox + BOARD_W - 180.0
	draw_rect(Rect2(tx, 14.0, 180.0, 16.0), Color(0.08, 0.14, 0.22))
	var tcol: Color = Color(1.0, 0.34, 0.30) if time_left < 10.0 else Color(0.38, 0.96, 0.68)
	draw_rect(Rect2(tx, 14.0, 180.0 * clampf(time_left / 40.0, 0.0, 1.0), 16.0), tcol)

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 10.0), remix_notice, 12, Color(0.55, 0.96, 0.78))
	if state == State.READY:
		_draw_overlay(vp, "FROST HOPPER", "Dodge fat sliding seals & snowplows on the tundra highway,\nthen hop ice floes past patrolling killer whales into 5 igloos!\nArrows / WASD / D-Pad to hop · G: Remix in Godot")
	elif state == State.GAME_OVER:
		_draw_overlay(vp, "GAME OVER", "Score %d (Best %d) · Stage %d\nSpace / Enter / A to hop again · G: Remix in Godot" % [score, best, stage])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.68))
	var r := Rect2(vp.x * 0.5 - 285.0, vp.y * 0.30, 570.0, 152.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.88, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
