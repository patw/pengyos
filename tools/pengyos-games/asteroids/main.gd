extends Node2D
## Iceberg Blaster — 360-degree arctic aurora vector-arcade shooter (Godot 4.8).
## Pilot the Polar Starfighter, shatter faceted crystal icebergs, intercept
## Icebreaker UFOs, warp through hyperspace, and collect plasma & cryo power-ups.
## Controls: Left/Right or A/D Rotate · Up/W Thrust · Down/S Brake · Mouse Aim optional
## Space / J / Left-Click Fire · Shift / H Hyperspace Warp · Gamepad supported
## P / Esc: Pause · R / F2: Restart · M: Mute · F11: Fullscreen · G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "asteroids"
const FIELD_W := 960.0
const FIELD_H := 660.0

const SHIP_RADIUS := 15.0
const SHIP_ACCEL := 540.0
const SHIP_MAX_SPEED := 430.0
const SHIP_TURN_SPEED := 4.45
const SHIP_DRAG := 0.96
const SHIP_BRAKE_DRAG := 4.6

const WARP_COOLDOWN := 3.5
const POWERUP_DURATION := 12.0
const POWERUP_LIFETIME := 11.5
const EXTRA_LIFE_STEP := 10000

const BERG_RADII: Array[float] = [17.0, 30.0, 46.0]
const BERG_POINTS: Array[int] = [150, 100, 50]

enum State { TITLE, PLAYING, PAUSED, OVER }

var sfx: Node
var state: int = State.TITLE
var score: int = 0
var best: int = 0
var next_life_score: int = EXTRA_LIFE_STEP
var wave: int = 1
var lives: int = 3

var combo: int = 0
var combo_timer: float = 0.0
var wave_clear_timer: float = 0.0

# Player state
var ship_pos: Vector2 = Vector2(FIELD_W * 0.5, FIELD_H * 0.5)
var ship_vel: Vector2 = Vector2.ZERO
var ship_angle: float = -PI * 0.5
var ship_thrusting: bool = false
var ship_alive: bool = true
var ship_respawn_timer: float = 0.0
var ship_invuln: float = 0.0
var ship_warp_shimmer: float = 0.0
var fire_cd: float = 0.0
var warp_cd: float = 0.0
var thrust_sfx_cd: float = 0.0
var thrust_part_cd: float = 0.0

# Power-up buffs
var spread_timer: float = 0.0
var rapid_timer: float = 0.0
var has_shield: bool = false

# Optional mouse aim (yields immediately to keyboard/gamepad rotation)
var mouse_aim_active: bool = false
var mouse_field_pos: Vector2 = Vector2(FIELD_W * 0.5, FIELD_H * 0.35)
var _last_viewport_sc: float = 1.0
var _last_viewport_ox: float = 0.0
var _last_viewport_oy: float = 0.0

# Entities
var icebergs: Array[Dictionary] = []
var bullets: Array[Dictionary] = []
var ufos: Array[Dictionary] = []
var ufo_spawn_cd: float = 13.0
var powerups: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var shards: Array[Dictionary] = []
var rings: Array[Dictionary] = []
var novas: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var stars: Array[Dictionary] = []

# Juice & UI state
var shake: float = 0.0
var aurora_flash: float = 0.0
var elapsed: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0
var ufo_pulse_toggle: bool = false

var _rng := RandomNumberGenerator.new()
var _font: Font
var _next_berg_id: int = 1

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Iceberg Blaster")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	_build_stars()
	_setup_title_demo()
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _build_stars() -> void:
	stars.clear()
	for _i in 95:
		var layer: int = _rng.randi_range(0, 2)
		var r: float = 0.9 + float(layer) * 0.55 + _rng.randf_range(0.0, 0.35)
		var tint_roll: float = _rng.randf()
		var col: Color = Color(0.84, 0.96, 1.0)
		if tint_roll < 0.22:
			col = Color(0.55, 0.95, 0.88)
		elif tint_roll < 0.38:
			col = Color(0.76, 0.72, 1.0)
		stars.append({
			"x": _rng.randf() * FIELD_W,
			"y": _rng.randf() * FIELD_H,
			"r": r,
			"layer": layer,
			"phase": _rng.randf() * TAU,
			"spd": _rng.randf_range(1.4, 3.8),
			"col": col,
		})

func _setup_title_demo() -> void:
	state = State.TITLE
	icebergs.clear()
	bullets.clear()
	ufos.clear()
	powerups.clear()
	particles.clear()
	shards.clear()
	rings.clear()
	novas.clear()
	popups.clear()
	ship_pos = Vector2(FIELD_W * 0.5, FIELD_H * 0.56)
	ship_vel = Vector2.ZERO
	ship_angle = -PI * 0.5
	ship_alive = true
	ship_invuln = 0.0
	for i in 6:
		var tier: int = 2 if i < 4 else 1
		var p: Vector2 = _safe_spawn_point(ship_pos, 140.0)
		_spawn_iceberg(p, tier, i == 0)

func _run_smoke_test() -> void:
	_start_game()
	assert(icebergs.size() >= 4, "initial icebergs not spawned")
	_fire_player()
	assert(bullets.size() >= 1, "player bullet not spawned")
	_trigger_hyperspace()
	_trigger_aurora_nova(ship_pos)
	for _i in 24:
		_step(1.0 / 60.0)
	_spawn_ufo(false)
	for _i in 12:
		_step(1.0 / 60.0)
	print("SMOKE_OK asteroids wave=%d bergs=%d bullets=%d ufos=%d score=%d" % [wave, icebergs.size(), bullets.size(), ufos.size(), score])
	get_tree().quit(0)

func _start_game() -> void:
	score = 0
	next_life_score = EXTRA_LIFE_STEP
	wave = 1
	lives = 3
	combo = 0
	combo_timer = 0.0
	wave_clear_timer = 0.0
	spread_timer = 0.0
	rapid_timer = 0.0
	has_shield = false
	warp_cd = 0.0
	fire_cd = 0.0
	ship_pos = Vector2(FIELD_W * 0.5, FIELD_H * 0.5)
	ship_vel = Vector2.ZERO
	ship_angle = -PI * 0.5
	ship_alive = true
	ship_respawn_timer = 0.0
	ship_invuln = 2.0
	ship_warp_shimmer = 0.0
	ship_thrusting = false
	icebergs.clear()
	bullets.clear()
	ufos.clear()
	powerups.clear()
	particles.clear()
	shards.clear()
	rings.clear()
	novas.clear()
	popups.clear()
	shake = 0.0
	aurora_flash = 0.0
	ufo_spawn_cd = 12.0
	state = State.PLAYING
	_spawn_wave(wave)
	_add_ring(ship_pos, 10.0, 72.0, Color(0.38, 0.94, 1.0), 0.45, 2.5)
	_add_popup(Vector2(FIELD_W * 0.5, FIELD_H * 0.36), "WAVE 1 — LAUNCH!", Color(0.65, 0.98, 1.0), 1.35)
	sfx.play_powerup()

func _spawn_wave(w: int) -> void:
	var large_count: int = mini(4 + (w - 1), 9)
	var extra_med: int = 1 if w >= 4 else 0
	var crystal_idx: int = _rng.randi_range(0, large_count - 1)
	for i in large_count:
		var pos: Vector2 = _safe_spawn_point(ship_pos, 195.0)
		var is_crystal: bool = (i == crystal_idx) or (_rng.randf() < 0.16)
		_spawn_iceberg(pos, 2, is_crystal)
	for _j in extra_med:
		var pos: Vector2 = _safe_spawn_point(ship_pos, 185.0)
		_spawn_iceberg(pos, 1, _rng.randf() < 0.25)
	ufo_spawn_cd = maxf(6.5, 13.0 - float(w) * 0.8)

func _safe_spawn_point(avoid: Vector2, min_dist: float) -> Vector2:
	var best_pt: Vector2 = Vector2(80.0, 80.0)
	var best_d: float = -1.0
	for _attempt in 28:
		var candidate: Vector2 = Vector2(
			_rng.randf_range(44.0, FIELD_W - 44.0),
			_rng.randf_range(54.0, FIELD_H - 44.0)
		)
		var d: float = _wrapped_distance(candidate, avoid)
		if d >= min_dist:
			return candidate
		if d > best_d:
			best_d = d
			best_pt = candidate
	return best_pt

func _spawn_iceberg(pos: Vector2, tier: int, is_crystal: bool, inherited_vel: Vector2 = Vector2.ZERO) -> void:
	var base_r: float = BERG_RADII[clampi(tier, 0, 2)] * _rng.randf_range(0.92, 1.08)
	var verts: int = 11 if tier == 2 else (9 if tier == 1 else 7)
	var poly := PackedVector2Array()
	poly.resize(verts)
	var step_a: float = TAU / float(verts)
	for i in verts:
		var ang: float = float(i) * step_a + _rng.randf_range(-step_a * 0.24, step_a * 0.24)
		var rad: float = base_r * _rng.randf_range(0.74, 1.16)
		poly[i] = Vector2(cos(ang), sin(ang)) * rad

	var core_offset: Vector2 = Vector2(_rng.randf_range(-0.22, 0.22), _rng.randf_range(-0.22, 0.22)) * base_r
	var wave_boost: float = 1.0 + float(wave - 1) * 0.085
	var spd_min: float = (42.0 if tier == 2 else (78.0 if tier == 1 else 118.0)) * wave_boost
	var spd_max: float = (84.0 if tier == 2 else (138.0 if tier == 1 else 196.0)) * wave_boost
	var dir_ang: float = _rng.randf() * TAU
	var vel: Vector2 = Vector2(cos(dir_ang), sin(dir_ang)) * _rng.randf_range(spd_min, spd_max)
	if inherited_vel.length() > 1.0:
		vel = vel * 0.72 + inherited_vel * 0.45
	var max_hp: int = 3 if tier == 2 else 1
	var spin: float = _rng.randf_range(0.35, 1.15) * (1.0 if _rng.randf() > 0.5 else -1.0)
	if tier == 0:
		spin *= 1.65

	# Precompute a couple of crack endpoints for damaged large icebergs
	var cracks: Array[Vector2] = []
	for _c in 4:
		var idx: int = _rng.randi_range(0, verts - 1)
		cracks.append(poly[idx] * _rng.randf_range(0.78, 0.96))

	var berg_id: int = _next_berg_id
	_next_berg_id += 1
	icebergs.append({
		"id": berg_id,
		"pos": _wrap_pos(pos),
		"vel": vel,
		"angle": _rng.randf() * TAU,
		"spin": spin,
		"tier": tier,
		"r": base_r,
		"hp": max_hp,
		"max_hp": max_hp,
		"crystal": is_crystal,
		"hit_flash": 0.0,
		"poly": poly,
		"core": core_offset,
		"cracks": cracks,
	})

func _spawn_ufo(force_hunter: bool = false) -> void:
	var is_hunter: bool = force_hunter or (wave >= 3 and _rng.randf() < minf(0.28 + float(wave - 3) * 0.12, 0.72))
	var from_left: bool = _rng.randf() > 0.5
	var y_spawn: float = _rng.randf_range(86.0, FIELD_H - 86.0)
	var spd: float = (172.0 if is_hunter else 118.0) + float(wave - 1) * 8.0
	ufos.append({
		"pos": Vector2(-28.0 if from_left else FIELD_W + 28.0, y_spawn),
		"vel": Vector2(spd if from_left else -spd, _rng.randf_range(-38.0, 38.0)),
		"hunter": is_hunter,
		"r": 16.0 if is_hunter else 24.0,
		"hp": 2 if is_hunter else 2,
		"pts": 1000 if is_hunter else 200,
		"fire_cd": 0.85 if is_hunter else 1.25,
		"drift_cd": _rng.randf_range(1.1, 2.2),
		"beacon_cd": 0.0,
		"hit_flash": 0.0,
		"life": 18.0,
	})
	_add_popup(
		Vector2(115.0 if from_left else FIELD_W - 115.0, y_spawn - 24.0),
		"HUNTER UFO!" if is_hunter else "ICEBREAKER UFO!",
		Color(1.0, 0.52, 0.86) if is_hunter else Color(1.0, 0.76, 0.34),
		1.25
	)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mm.relative.length() > 2.5:
			mouse_field_pos = _screen_to_field(mm.position)
			if state == State.PLAYING:
				mouse_aim_active = true
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			mouse_field_pos = _screen_to_field(mb.position)
			if state == State.TITLE or state == State.OVER:
				if mb.button_index == MOUSE_BUTTON_LEFT:
					_start_game()
			elif state == State.PLAYING:
				mouse_aim_active = true
				if mb.button_index == MOUSE_BUTTON_LEFT:
					_fire_player()
	elif event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo:
			match ke.keycode:
				KEY_F11:
					Shell.toggle_fullscreen()
					return
				KEY_M:
					sfx.muted = not sfx.muted
					return
				KEY_R, KEY_F2:
					_start_game()
					return
				KEY_G:
					if state != State.PLAYING:
						remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
						remix_timer = 4.5
					return
				KEY_P, KEY_ESCAPE:
					if state == State.PLAYING:
						state = State.PAUSED
					elif state == State.PAUSED:
						state = State.PLAYING
					return
				KEY_SPACE, KEY_ENTER, KEY_KP_ENTER, KEY_J:
					if state == State.TITLE or state == State.OVER:
						_start_game()
					elif state == State.PLAYING:
						_fire_player()
					return
				KEY_SHIFT, KEY_H:
					if state == State.PLAYING:
						_trigger_hyperspace()
					return
				KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_A, KEY_D, KEY_W:
					if state == State.TITLE:
						_start_game()
					mouse_aim_active = false
	elif event is InputEventJoypadButton:
		var jb := event as InputEventJoypadButton
		if jb.pressed:
			match jb.button_index:
				JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_RIGHT_SHOULDER:
					if state == State.TITLE or state == State.OVER:
						_start_game()
					elif state == State.PLAYING:
						_fire_player()
				JOY_BUTTON_B, JOY_BUTTON_LEFT_SHOULDER:
					if state == State.PLAYING:
						_trigger_hyperspace()
				JOY_BUTTON_START:
					if state == State.TITLE or state == State.OVER:
						_start_game()
					elif state == State.PLAYING:
						state = State.PAUSED
					elif state == State.PAUSED:
						state = State.PLAYING
				JOY_BUTTON_BACK:
					_start_game()

func _screen_to_field(screen_pos: Vector2) -> Vector2:
	var sc: float = maxf(_last_viewport_sc, 0.01)
	return Vector2(
		(screen_pos.x - _last_viewport_ox) / sc,
		(screen_pos.y - _last_viewport_oy) / sc
	)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 34.0)
	aurora_flash = maxf(0.0, aurora_flash - dt * 2.4)

	_update_visual_fx(dt)

	if state == State.TITLE:
		# Gentle ambient drift behind title card
		for b in icebergs:
			var b_pos: Vector2 = b["pos"]
			var b_vel: Vector2 = b["vel"]
			var b_ang: float = float(b["angle"])
			var b_spin: float = float(b["spin"])
			b["pos"] = _wrap_pos(b_pos + b_vel * dt * 0.55)
			b["angle"] = b_ang + b_spin * dt * 0.65
		return

	if state != State.PLAYING:
		return

	# Timers
	fire_cd = maxf(0.0, fire_cd - dt)
	warp_cd = maxf(0.0, warp_cd - dt)
	thrust_sfx_cd = maxf(0.0, thrust_sfx_cd - dt)
	thrust_part_cd = maxf(0.0, thrust_part_cd - dt)
	ship_invuln = maxf(0.0, ship_invuln - dt)
	ship_warp_shimmer = maxf(0.0, ship_warp_shimmer - dt)
	spread_timer = maxf(0.0, spread_timer - dt)
	rapid_timer = maxf(0.0, rapid_timer - dt)
	if combo_timer > 0.0:
		combo_timer = maxf(0.0, combo_timer - dt)
		if combo_timer <= 0.0:
			combo = 0

	_update_player(dt)
	_update_novas(dt)
	_update_icebergs(dt)
	_update_ufos(dt)
	_update_bullets(dt)
	_update_powerups(dt)
	_check_wave_clear(dt)

	if score > best:
		best = score
		Shell.save_best(SLUG, best)

func _update_visual_fx(dt: float) -> void:
	# Subtle star parallax with ship velocity
	var drift: Vector2 = -ship_vel * 0.035 if state == State.PLAYING else Vector2(-8.0, 5.0)
	for s in stars:
		var layer_mult: float = 0.35 + float(int(s["layer"])) * 0.35
		var sx: float = wrapf(float(s["x"]) + drift.x * layer_mult * dt, 0.0, FIELD_W)
		var sy: float = wrapf(float(s["y"]) + drift.y * layer_mult * dt, 0.0, FIELD_H)
		s["x"] = sx
		s["y"] = sy

	var i: int = particles.size() - 1
	while i >= 0:
		var pt: Dictionary = particles[i]
		var life: float = float(pt["life"]) - dt
		if life <= 0.0:
			particles.remove_at(i)
		else:
			var p_pos: Vector2 = pt["pos"]
			var p_vel: Vector2 = pt["vel"]
			pt["life"] = life
			pt["pos"] = p_pos + p_vel * dt
			pt["vel"] = p_vel * pow(0.32, dt)
		i -= 1

	i = shards.size() - 1
	while i >= 0:
		var sh: Dictionary = shards[i]
		var life: float = float(sh["life"]) - dt
		if life <= 0.0:
			shards.remove_at(i)
		else:
			var s_pos: Vector2 = sh["pos"]
			var s_vel: Vector2 = sh["vel"]
			sh["life"] = life
			sh["pos"] = s_pos + s_vel * dt
			sh["vel"] = s_vel * pow(0.52, dt)
			sh["angle"] = float(sh["angle"]) + float(sh["spin"]) * dt
		i -= 1

	i = rings.size() - 1
	while i >= 0:
		var rg: Dictionary = rings[i]
		var life: float = float(rg["life"]) - dt
		if life <= 0.0:
			rings.remove_at(i)
		else:
			rg["life"] = life
		i -= 1

	i = popups.size() - 1
	while i >= 0:
		var pp: Dictionary = popups[i]
		var life: float = float(pp["life"]) - dt
		if life <= 0.0:
			popups.remove_at(i)
		else:
			var pp_pos: Vector2 = pp["pos"]
			pp["life"] = life
			pp["pos"] = pp_pos + Vector2(0.0, -34.0 * dt)
		i -= 1

func _update_player(dt: float) -> void:
	if not ship_alive:
		ship_respawn_timer -= dt
		if ship_respawn_timer <= 0.0:
			var center := Vector2(FIELD_W * 0.5, FIELD_H * 0.5)
			var clear_center: bool = _min_hazard_distance(center) > 105.0
			if clear_center or ship_respawn_timer < -1.2:
				ship_pos = center if clear_center else _safest_warp_point()
				ship_vel = Vector2.ZERO
				ship_angle = -PI * 0.5
				ship_alive = true
				ship_invuln = 2.6
				_add_ring(ship_pos, 8.0, 68.0, Color(0.45, 0.96, 1.0), 0.42, 2.5)
				sfx.play_powerup()
		return

	# Rotation input (keyboard + gamepad + optional mouse aim)
	var turn: float = 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		turn -= 1.0
		mouse_aim_active = false
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		turn += 1.0
		mouse_aim_active = false

	var joy_x: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var joy_y: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	var joy_vec := Vector2(joy_x, joy_y)
	var joy_thrust: bool = false
	if joy_vec.length() > 0.28:
		mouse_aim_active = false
		var target_a: float = joy_vec.angle()
		ship_angle = _rotate_toward(ship_angle, target_a, SHIP_TURN_SPEED * 1.45 * dt)
		joy_thrust = joy_vec.length() > 0.42
	elif absf(turn) > 0.01:
		ship_angle += turn * SHIP_TURN_SPEED * dt
	elif mouse_aim_active:
		var to_mouse: Vector2 = mouse_field_pos - ship_pos
		if to_mouse.length() > 8.0:
			ship_angle = _rotate_toward(ship_angle, to_mouse.angle(), SHIP_TURN_SPEED * 2.1 * dt)

	# Thrust & retro brake
	var thrust_key: bool = Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	ship_thrusting = thrust_key or joy_thrust
	if ship_thrusting:
		var fwd := Vector2(cos(ship_angle), sin(ship_angle))
		ship_vel += fwd * SHIP_ACCEL * dt
		if thrust_sfx_cd <= 0.0:
			sfx.play_thruster_puff()
			thrust_sfx_cd = 0.095
		if thrust_part_cd <= 0.0:
			thrust_part_cd = 0.025
			var rear: Vector2 = ship_pos - fwd * 14.0 + Vector2(_rng.randf_range(-3.0, 3.0), _rng.randf_range(-3.0, 3.0))
			var exhaust_v: Vector2 = -fwd * _rng.randf_range(110.0, 210.0) + ship_vel * 0.25
			var col: Color = Color(0.42, 0.96, 1.0) if _rng.randf() > 0.3 else Color(1.0, 0.92, 0.55)
			particles.append({
				"pos": rear,
				"vel": exhaust_v,
				"r": _rng.randf_range(2.0, 4.2),
				"life": 0.24,
				"max_life": 0.24,
				"col": col,
			})

	var braking: bool = Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S)
	var drag_rate: float = SHIP_BRAKE_DRAG if braking else SHIP_DRAG
	ship_vel *= exp(-drag_rate * dt)
	if ship_vel.length() > SHIP_MAX_SPEED:
		ship_vel = ship_vel.normalized() * SHIP_MAX_SPEED

	ship_pos = _wrap_pos(ship_pos + ship_vel * dt)

	# Continuous rapid fire while held
	var firing: bool = (
		Input.is_key_pressed(KEY_SPACE)
		or Input.is_key_pressed(KEY_J)
		or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		or Input.is_joy_button_pressed(0, JOY_BUTTON_A)
		or Input.is_joy_button_pressed(0, JOY_BUTTON_X)
		or Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER)
	)
	if firing:
		_fire_player()

func _fire_player() -> void:
	if not ship_alive or state != State.PLAYING or fire_cd > 0.0:
		return
	var is_rapid: bool = rapid_timer > 0.0
	fire_cd = 0.088 if is_rapid else 0.185
	var bolt_spd: float = 780.0 if is_rapid else 610.0
	var bolt_life: float = 0.95 if is_rapid else 1.05
	var fwd := Vector2(cos(ship_angle), sin(ship_angle))
	var nose: Vector2 = ship_pos + fwd * 18.0
	var angles: Array[float] = [0.0]
	if spread_timer > 0.0:
		angles = [-0.21, 0.0, 0.21]

	for off in angles:
		var a: float = ship_angle + off
		var dir := Vector2(cos(a), sin(a))
		bullets.append({
			"pos": _wrap_pos(nose),
			"vel": dir * bolt_spd + ship_vel * 0.22,
			"enemy": false,
			"rapid": is_rapid,
			"life": bolt_life,
			"max_life": bolt_life,
		})
	# Subtle crisp recoil
	ship_vel -= fwd * (9.0 if is_rapid else 14.0)
	sfx.play_laser()

func _trigger_hyperspace() -> void:
	if not ship_alive or warp_cd > 0.0:
		return
	var old_pos: Vector2 = ship_pos
	var dest: Vector2 = _safest_warp_point()
	_add_ring(old_pos, 6.0, 56.0, Color(0.55, 0.72, 1.0), 0.38, 2.6)
	_spawn_sparks(old_pos, Color(0.55, 0.85, 1.0), 16, 170.0)

	ship_pos = dest
	ship_vel *= 0.25
	warp_cd = WARP_COOLDOWN
	ship_warp_shimmer = 0.55
	ship_invuln = maxf(ship_invuln, 0.55)
	shake = maxf(shake, 4.0)

	_add_ring(dest, 52.0, 10.0, Color(0.45, 0.98, 1.0), 0.34, 2.8)
	_spawn_sparks(dest, Color(0.45, 0.98, 1.0), 18, 185.0)
	_add_popup(dest + Vector2(0.0, -24.0), "WARP!", Color(0.68, 0.96, 1.0), 0.75)
	sfx.play_rotate()
	sfx.play_flap()

func _safest_warp_point() -> Vector2:
	var best_pt: Vector2 = Vector2(FIELD_W * 0.5, FIELD_H * 0.5)
	var best_dist: float = -1.0
	for _i in 26:
		var cand := Vector2(
			_rng.randf_range(64.0, FIELD_W - 64.0),
			_rng.randf_range(76.0, FIELD_H - 64.0)
		)
		var d: float = _min_hazard_distance(cand)
		if d > best_dist:
			best_dist = d
			best_pt = cand
	return best_pt

func _min_hazard_distance(pt: Vector2) -> float:
	var min_d: float = 9999.0
	for berg in icebergs:
		var b_pos: Vector2 = berg["pos"]
		var b_r: float = float(berg["r"])
		var d: float = _wrapped_distance(pt, b_pos) - b_r
		if d < min_d:
			min_d = d
	for u in ufos:
		var u_pos: Vector2 = u["pos"]
		var u_r: float = float(u["r"])
		var d: float = _wrapped_distance(pt, u_pos) - u_r
		if d < min_d:
			min_d = d
	for b in bullets:
		if bool(b["enemy"]):
			var bp: Vector2 = b["pos"]
			var d: float = _wrapped_distance(pt, bp)
			if d < min_d:
				min_d = d
	return min_d

func _trigger_aurora_nova(origin: Vector2) -> void:
	novas.append({
		"pos": origin,
		"r": 14.0,
		"max_r": 355.0,
		"speed": 790.0,
		"hit_ids": {},
	})
	_add_ring(origin, 12.0, 355.0, Color(0.52, 1.0, 0.82), 0.52, 5.0)
	_add_ring(origin, 8.0, 290.0, Color(0.76, 0.54, 1.0), 0.44, 3.2)
	_spawn_sparks(origin, Color(0.48, 0.98, 0.84), 28, 300.0)
	aurora_flash = 0.85
	shake = maxf(shake, 11.0)
	ship_invuln = maxf(ship_invuln, 0.55)
	sfx.play_explosion()
	sfx.play_line_clear(3)

func _update_novas(dt: float) -> void:
	var i: int = novas.size() - 1
	while i >= 0:
		var nv: Dictionary = novas[i]
		var nr: float = float(nv["r"]) + float(nv["speed"]) * dt
		var max_r: float = float(nv["max_r"])
		nv["r"] = nr
		var origin: Vector2 = nv["pos"]

		# Clear enemy bullets touched by the wave
		var bi: int = bullets.size() - 1
		while bi >= 0:
			var b: Dictionary = bullets[bi]
			if bool(b["enemy"]):
				var bp: Vector2 = b["pos"]
				if _wrapped_distance(origin, bp) <= nr + 10.0:
					_spawn_sparks(bp, Color(0.65, 1.0, 0.88), 6, 120.0)
					bullets.remove_at(bi)
			bi -= 1

		# Shatter nearby icebergs (Small & Medium instantly shatter; Large takes heavy nova hit!)
		var ki: int = icebergs.size() - 1
		while ki >= 0:
			var berg: Dictionary = icebergs[ki]
			var b_pos: Vector2 = berg["pos"]
			var b_r: float = float(berg["r"])
			var dist: float = _wrapped_distance(origin, b_pos)
			if dist <= nr + b_r * 0.65:
				var tier: int = int(berg["tier"])
				if tier <= 1:
					_shatter_iceberg(ki, false)
				else:
					var hit_ids: Dictionary = nv["hit_ids"]
					var bid: int = int(berg["id"])
					if not hit_ids.has(bid):
						hit_ids[bid] = true
						var hp: int = int(berg["hp"]) - 2
						berg["hp"] = hp
						berg["hit_flash"] = 0.2
						var push_dir: Vector2 = _wrapped_delta(origin, b_pos).normalized()
						var b_vel: Vector2 = berg["vel"]
						berg["vel"] = b_vel + push_dir * 90.0
						if hp <= 0:
							_shatter_iceberg(ki, true)
						else:
							_spawn_ice_shards(b_pos, Color(0.65, 0.96, 1.0), 6)
							sfx.play_hit()
			ki -= 1

		# Damage UFOs inside nova
		var ui: int = ufos.size() - 1
		while ui >= 0:
			var u: Dictionary = ufos[ui]
			var u_pos: Vector2 = u["pos"]
			var u_r: float = float(u["r"])
			if _wrapped_distance(origin, u_pos) <= nr + u_r:
				_destroy_ufo(ui)
			ui -= 1

		if nr >= max_r:
			novas.remove_at(i)
		i -= 1

func _update_icebergs(dt: float) -> void:
	for i in range(icebergs.size() - 1, -1, -1):
		var berg: Dictionary = icebergs[i]
		var b_pos: Vector2 = berg["pos"]
		var b_vel: Vector2 = berg["vel"]
		var b_ang: float = float(berg["angle"])
		var b_spin: float = float(berg["spin"])
		var hf: float = float(berg["hit_flash"])
		b_pos = _wrap_pos(b_pos + b_vel * dt)
		berg["pos"] = b_pos
		berg["angle"] = b_ang + b_spin * dt
		if hf > 0.0:
			berg["hit_flash"] = maxf(0.0, hf - dt)

		# Ship collision check
		if ship_alive and ship_invuln <= 0.0:
			var b_r: float = float(berg["r"])
			if _wrapped_distance(ship_pos, b_pos) < b_r * 0.84 + SHIP_RADIUS * 0.82:
				_hit_player(b_pos)
				if state != State.PLAYING:
					return

func _update_ufos(dt: float) -> void:
	if ufos.is_empty() and wave_clear_timer <= 0.0 and not icebergs.is_empty():
		ufo_spawn_cd -= dt
		if ufo_spawn_cd <= 0.0:
			_spawn_ufo(false)
			ufo_spawn_cd = maxf(9.0, 17.5 - float(wave) * 0.9) + _rng.randf_range(0.0, 5.0)

	var i: int = ufos.size() - 1
	while i >= 0:
		var u: Dictionary = ufos[i]
		var u_pos: Vector2 = u["pos"]
		var u_vel: Vector2 = u["vel"]
		var is_hunter: bool = bool(u["hunter"])
		var u_r: float = float(u["r"])

		u_pos += u_vel * dt
		u_pos.y = wrapf(u_pos.y, 0.0, FIELD_H)
		u["pos"] = u_pos
		u["life"] = float(u["life"]) - dt
		if float(u["hit_flash"]) > 0.0:
			u["hit_flash"] = maxf(0.0, float(u["hit_flash"]) - dt)

		# Vertical course shifts
		var d_cd: float = float(u["drift_cd"]) - dt
		if d_cd <= 0.0:
			d_cd = _rng.randf_range(0.85, 1.75) if is_hunter else _rng.randf_range(1.4, 2.5)
			var vy_range: float = 135.0 if is_hunter else 78.0
			u_vel.y = _rng.randf_range(-vy_range, vy_range)
			u["vel"] = u_vel
		u["drift_cd"] = d_cd

		# Signature pulsing UFO sound
		var b_cd: float = float(u["beacon_cd"]) - dt
		if b_cd <= 0.0:
			b_cd = 0.27 if is_hunter else 0.44
			ufo_pulse_toggle = not ufo_pulse_toggle
			var pitch: float = (1.58 if ufo_pulse_toggle else 1.24) if is_hunter else (0.94 if ufo_pulse_toggle else 0.74)
			sfx.play_click(pitch)
		u["beacon_cd"] = b_cd

		# Firing
		var f_cd: float = float(u["fire_cd"]) - dt
		if f_cd <= 0.0 and ship_alive:
			f_cd = maxf(0.75, 1.25 - float(wave) * 0.06) if is_hunter else maxf(1.2, 1.8 - float(wave) * 0.05)
			var shoot_ang: float = _rng.randf() * TAU
			if is_hunter:
				var to_ship: Vector2 = _wrapped_delta(u_pos, ship_pos)
				var spread_err: float = maxf(0.09, 0.24 - float(wave) * 0.02)
				shoot_ang = to_ship.angle() + _rng.randf_range(-spread_err, spread_err)
			var spd: float = 345.0 if is_hunter else 275.0
			bullets.append({
				"pos": u_pos + Vector2(cos(shoot_ang), sin(shoot_ang)) * (u_r + 4.0),
				"vel": Vector2(cos(shoot_ang), sin(shoot_ang)) * spd,
				"enemy": true,
				"rapid": false,
				"life": 2.1,
				"max_life": 2.1,
			})
			sfx.play_bounce(0.72 if is_hunter else 0.56)
		u["fire_cd"] = f_cd

		# Ship collision with UFO
		if ship_alive and ship_invuln <= 0.0 and _wrapped_distance(ship_pos, u_pos) < u_r + SHIP_RADIUS * 0.85:
			_hit_player(u_pos)
			_destroy_ufo(i)
			i -= 1
			continue

		# Leave screen when done crossing
		if u_pos.x < -55.0 or u_pos.x > FIELD_W + 55.0 or float(u["life"]) <= 0.0:
			ufos.remove_at(i)
		i -= 1

func _update_bullets(dt: float) -> void:
	var i: int = bullets.size() - 1
	while i >= 0:
		var b: Dictionary = bullets[i]
		var b_pos: Vector2 = b["pos"]
		var b_vel: Vector2 = b["vel"]
		var life: float = float(b["life"]) - dt
		b_pos = _wrap_pos(b_pos + b_vel * dt)
		b["pos"] = b_pos
		b["life"] = life

		var remove: bool = life <= 0.0
		var is_enemy: bool = bool(b["enemy"])

		if not remove and not is_enemy:
			# Check UFO hits first
			for ui in range(ufos.size() - 1, -1, -1):
				var u: Dictionary = ufos[ui]
				var u_pos: Vector2 = u["pos"]
				var u_r: float = float(u["r"])
				if _wrapped_distance(b_pos, u_pos) < u_r + 5.0:
					var uhp: int = int(u["hp"]) - 1
					u["hp"] = uhp
					u["hit_flash"] = 0.16
					remove = true
					if uhp <= 0:
						_destroy_ufo(ui)
					else:
						_spawn_sparks(b_pos, Color(1.0, 0.82, 0.35), 8, 170.0)
						sfx.play_hit()
					break

			# Check iceberg hits
			if not remove:
				for ki in range(icebergs.size() - 1, -1, -1):
					var berg: Dictionary = icebergs[ki]
					var k_pos: Vector2 = berg["pos"]
					var k_r: float = float(berg["r"])
					if _wrapped_distance(b_pos, k_pos) < k_r * 0.94 + 4.0:
						var hp: int = int(berg["hp"]) - 1
						berg["hp"] = hp
						berg["hit_flash"] = 0.14
						# Slight tactile knockback on hit
						var k_vel: Vector2 = berg["vel"]
						berg["vel"] = k_vel + b_vel.normalized() * 14.0
						remove = true
						if hp <= 0:
							_shatter_iceberg(ki, true)
						else:
							_spawn_ice_shards(b_pos, Color(0.75, 0.96, 1.0), 5)
							_spawn_sparks(b_pos, Color(0.55, 0.95, 1.0), 6, 150.0)
							sfx.play_hit()
						break
		elif not remove and is_enemy:
			# Enemy bullet vs player
			if ship_alive and ship_invuln <= 0.0:
				if _wrapped_distance(b_pos, ship_pos) < SHIP_RADIUS + 4.0:
					remove = true
					_hit_player(b_pos)
					if state != State.PLAYING:
						return
			# Enemy bullet can also crack icebergs for dynamic chaos
			if not remove:
				for ki in range(icebergs.size() - 1, -1, -1):
					var berg: Dictionary = icebergs[ki]
					var k_pos: Vector2 = berg["pos"]
					var k_r: float = float(berg["r"])
					if _wrapped_distance(b_pos, k_pos) < k_r * 0.86:
						_spawn_sparks(b_pos, Color(1.0, 0.45, 0.45), 5, 120.0)
						remove = true
						break

		if remove:
			bullets.remove_at(i)
		i -= 1

func _shatter_iceberg(idx: int, allow_split: bool) -> void:
	var berg: Dictionary = icebergs[idx]
	var pos: Vector2 = berg["pos"]
	var vel: Vector2 = berg["vel"]
	var tier: int = int(berg["tier"])
	var is_crystal: bool = bool(berg["crystal"])
	icebergs.remove_at(idx)

	var base_pts: int = BERG_POINTS[clampi(tier, 0, 2)]
	if is_crystal:
		base_pts += 75
	_award_points(base_pts, pos, is_crystal)

	var col: Color = Color(1.0, 0.86, 0.36) if is_crystal else Color(0.58, 0.94, 1.0)
	_spawn_ice_shards(pos, col, 12 if tier == 2 else (9 if tier == 1 else 7))
	_spawn_sparks(pos, col, 14 if tier == 2 else 10, 220.0)
	_add_ring(pos, float(berg["r"]) * 0.4, float(berg["r"]) * 1.45, col, 0.34, 2.2)
	shake = maxf(shake, 5.5 if tier == 2 else (3.5 if tier == 1 else 2.0))
	if tier == 2:
		sfx.play_explosion()
	else:
		sfx.play_hit()

	if is_crystal:
		_spawn_powerup(pos)
	elif tier <= 1 and _rng.randf() < 0.06:
		_spawn_powerup(pos)

	if allow_split and tier > 0:
		var child_tier: int = tier - 1
		var split_ang: float = _rng.randf() * TAU
		for side in [-1.0, 1.0]:
			var off_dir := Vector2(cos(split_ang + side * 1.2), sin(split_ang + side * 1.2))
			var child_pos: Vector2 = pos + off_dir * (12.0 + float(child_tier) * 6.0)
			var child_crystal: bool = (not is_crystal) and child_tier == 1 and _rng.randf() < 0.14
			_spawn_iceberg(child_pos, child_tier, child_crystal, vel + off_dir * 45.0)

func _destroy_ufo(idx: int) -> void:
	var u: Dictionary = ufos[idx]
	var pos: Vector2 = u["pos"]
	var pts: int = int(u["pts"])
	var is_hunter: bool = bool(u["hunter"])
	ufos.remove_at(idx)

	_award_points(pts, pos, true)
	var col: Color = Color(1.0, 0.44, 0.85) if is_hunter else Color(1.0, 0.78, 0.28)
	_spawn_sparks(pos, col, 24, 260.0)
	_spawn_ice_shards(pos, Color(0.75, 0.96, 1.0), 8)
	_add_ring(pos, 10.0, 68.0, col, 0.42, 3.0)
	shake = maxf(shake, 8.5)
	sfx.play_explosion()
	sfx.play_score(1.25 if is_hunter else 1.0)
	if _rng.randf() < 0.55:
		_spawn_powerup(pos)

func _award_points(base_pts: int, pos: Vector2, highlight: bool = false) -> void:
	combo = mini(combo + 1, 5)
	combo_timer = 2.4
	var mult: int = maxi(1, combo)
	var gained: int = base_pts * mult
	score += gained
	var label: String = "+%d" % gained if mult <= 1 else "+%d x%d" % [gained, mult]
	var col: Color = Color(1.0, 0.92, 0.45) if (highlight or mult >= 3) else Color(0.78, 0.98, 1.0)
	_add_popup(pos, label, col, 0.85)

	if score >= next_life_score:
		next_life_score += EXTRA_LIFE_STEP
		if lives < 5:
			lives += 1
			_add_popup(ship_pos + Vector2(0.0, -28.0), "1UP! EXTRA SHIP", Color(0.45, 1.0, 0.72), 1.4)
			sfx.play_win()

func _spawn_powerup(pos: Vector2) -> void:
	var kinds: Array[String] = ["spread", "rapid", "shield", "nova"]
	var kind: String = kinds[_rng.randi_range(0, kinds.size() - 1)]
	var ang: float = _rng.randf() * TAU
	powerups.append({
		"pos": _wrap_pos(pos),
		"vel": Vector2(cos(ang), sin(ang)) * _rng.randf_range(26.0, 52.0),
		"kind": kind,
		"life": POWERUP_LIFETIME,
		"phase": _rng.randf() * TAU,
	})

func _update_powerups(dt: float) -> void:
	var i: int = powerups.size() - 1
	while i >= 0:
		var pu: Dictionary = powerups[i]
		var p_pos: Vector2 = pu["pos"]
		var p_vel: Vector2 = pu["vel"]
		var life: float = float(pu["life"]) - dt
		p_pos = _wrap_pos(p_pos + p_vel * dt)
		pu["pos"] = p_pos
		pu["life"] = life

		if ship_alive and _wrapped_distance(ship_pos, p_pos) < SHIP_RADIUS + 16.0:
			var kind: String = str(pu["kind"])
			sfx.play_powerup()
			match kind:
				"spread":
					spread_timer = POWERUP_DURATION
					_add_popup(p_pos, "SPREAD SHOT!", Color(0.36, 0.94, 1.0), 1.15)
					_add_ring(p_pos, 6.0, 48.0, Color(0.36, 0.94, 1.0), 0.35, 2.5)
				"rapid":
					rapid_timer = POWERUP_DURATION
					_add_popup(p_pos, "RAPID LASER!", Color(1.0, 0.84, 0.28), 1.15)
					_add_ring(p_pos, 6.0, 48.0, Color(1.0, 0.84, 0.28), 0.35, 2.5)
				"shield":
					if has_shield:
						score += 250
						_add_popup(p_pos, "SHIELD BOOST +250", Color(0.40, 0.98, 0.74), 1.15)
					else:
						has_shield = true
						_add_popup(p_pos, "CRYO SHIELD!", Color(0.40, 0.98, 0.74), 1.15)
					_add_ring(ship_pos, 10.0, 56.0, Color(0.40, 0.98, 0.74), 0.38, 2.8)
				"nova":
					_add_popup(p_pos, "AURORA NOVA!", Color(0.84, 0.54, 1.0), 1.25)
					_trigger_aurora_nova(ship_pos)
			powerups.remove_at(i)
		elif life <= 0.0:
			powerups.remove_at(i)
		i -= 1

func _hit_player(source_pos: Vector2) -> void:
	if has_shield:
		# Cryo Shield absorbs the hit with shattering ring + radial knockback!
		has_shield = false
		ship_invuln = 1.25
		shake = maxf(shake, 9.0)
		_add_ring(ship_pos, 16.0, 125.0, Color(0.45, 1.0, 0.88), 0.42, 4.0)
		_spawn_ice_shards(ship_pos, Color(0.55, 0.98, 1.0), 14)
		_spawn_sparks(ship_pos, Color(0.45, 1.0, 0.85), 18, 230.0)
		_add_popup(ship_pos + Vector2(0.0, -24.0), "SHIELD SHATTER!", Color(0.50, 1.0, 0.88), 1.0)
		sfx.play_hit()
		sfx.play_bounce(1.35)
		# Radial knockback pushing nearby icebergs away
		for berg in icebergs:
			var b_pos: Vector2 = berg["pos"]
			var delta_v: Vector2 = _wrapped_delta(ship_pos, b_pos)
			var dist: float = delta_v.length()
			if dist > 0.1 and dist < 175.0:
				var b_vel: Vector2 = berg["vel"]
				berg["vel"] = b_vel + delta_v.normalized() * 190.0
		var away: Vector2 = _wrapped_delta(source_pos, ship_pos).normalized()
		ship_vel += away * 120.0
		return

	lives -= 1
	ship_alive = false
	ship_respawn_timer = 1.15
	combo = 0
	combo_timer = 0.0
	shake = 13.0
	aurora_flash = 0.45
	_spawn_sparks(ship_pos, Color(1.0, 0.56, 0.34), 28, 280.0)
	_spawn_ice_shards(ship_pos, Color(0.62, 0.95, 1.0), 12)
	_add_ring(ship_pos, 8.0, 88.0, Color(1.0, 0.52, 0.34), 0.5, 3.5)
	sfx.play_explosion()

	if lives <= 0:
		state = State.OVER
		sfx.play_lose()
		if score > best:
			best = score
			Shell.save_best(SLUG, best)

func _check_wave_clear(dt: float) -> void:
	if icebergs.is_empty() and ufos.is_empty():
		if wave_clear_timer <= 0.0:
			var bonus: int = 250 * wave
			score += bonus
			wave_clear_timer = 1.75
			aurora_flash = 0.5
			_add_popup(Vector2(FIELD_W * 0.5, FIELD_H * 0.42), "WAVE %d CLEAR!  +%d" % [wave, bonus], Color(0.55, 1.0, 0.82), 1.65)
			sfx.play_win()
		else:
			wave_clear_timer -= dt
			if wave_clear_timer <= 0.0:
				wave += 1
				_spawn_wave(wave)
				_add_popup(Vector2(FIELD_W * 0.5, FIELD_H * 0.38), "WAVE %d" % wave, Color(0.62, 0.96, 1.0), 1.25)

func _spawn_sparks(pos: Vector2, col: Color, count: int, max_spd: float) -> void:
	for _i in count:
		var a: float = _rng.randf() * TAU
		var s: float = _rng.randf_range(45.0, max_spd)
		var ml: float = _rng.randf_range(0.28, 0.62)
		particles.append({
			"pos": pos,
			"vel": Vector2(cos(a), sin(a)) * s,
			"r": _rng.randf_range(1.8, 4.4),
			"life": ml,
			"max_life": ml,
			"col": col,
		})

func _spawn_ice_shards(pos: Vector2, col: Color, count: int) -> void:
	for _i in count:
		var a: float = _rng.randf() * TAU
		var s: float = _rng.randf_range(55.0, 210.0)
		var sz: float = _rng.randf_range(4.0, 9.5)
		var ml: float = _rng.randf_range(0.45, 0.9)
		shards.append({
			"pos": pos,
			"vel": Vector2(cos(a), sin(a)) * s,
			"angle": _rng.randf() * TAU,
			"spin": _rng.randf_range(-7.5, 7.5),
			"sz": sz,
			"life": ml,
			"max_life": ml,
			"col": col,
		})

func _add_ring(pos: Vector2, r0: float, r1: float, col: Color, dur: float, width: float) -> void:
	rings.append({
		"pos": pos,
		"r0": r0,
		"r1": r1,
		"col": col,
		"life": dur,
		"max_life": dur,
		"width": width,
	})

func _add_popup(pos: Vector2, text: String, col: Color, dur: float = 0.95) -> void:
	popups.append({
		"pos": Vector2(clampf(pos.x, 70.0, FIELD_W - 70.0), clampf(pos.y, 64.0, FIELD_H - 40.0)),
		"text": text,
		"col": col,
		"life": dur,
		"max_life": dur,
	})

func _wrap_pos(p: Vector2) -> Vector2:
	return Vector2(wrapf(p.x, 0.0, FIELD_W), wrapf(p.y, 0.0, FIELD_H))

func _wrapped_delta(from_p: Vector2, to_p: Vector2) -> Vector2:
	var dx: float = to_p.x - from_p.x
	var dy: float = to_p.y - from_p.y
	if dx > FIELD_W * 0.5:
		dx -= FIELD_W
	elif dx < -FIELD_W * 0.5:
		dx += FIELD_W
	if dy > FIELD_H * 0.5:
		dy -= FIELD_H
	elif dy < -FIELD_H * 0.5:
		dy += FIELD_H
	return Vector2(dx, dy)

func _wrapped_distance(a: Vector2, b: Vector2) -> float:
	return _wrapped_delta(a, b).length()

func _rotate_toward(curr: float, target: float, max_step: float) -> float:
	var diff: float = wrapf(target - curr, -PI, PI)
	return curr + clampf(diff, -max_step, max_step)

func _wrap_draw_offsets(pos: Vector2, margin: float) -> Array[Vector2]:
	var xs: Array[float] = [0.0]
	var ys: Array[float] = [0.0]
	if pos.x < margin:
		xs.append(FIELD_W)
	elif pos.x > FIELD_W - margin:
		xs.append(-FIELD_W)
	if pos.y < margin:
		ys.append(FIELD_H)
	elif pos.y > FIELD_H - margin:
		ys.append(-FIELD_H)
	var out: Array[Vector2] = []
	for ox in xs:
		for oy in ys:
			out.append(Vector2(ox, oy))
	return out

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var sc: float = minf(vp.x / FIELD_W, vp.y / FIELD_H)
	var ox: float = (vp.x - FIELD_W * sc) * 0.5
	var oy: float = (vp.y - FIELD_H * sc) * 0.5
	_last_viewport_sc = sc
	_last_viewport_ox = ox
	_last_viewport_oy = oy

	var sh_off := Vector2.ZERO
	if shake > 0.15:
		sh_off = Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) * sc

	# Outer letterbox deep arctic night
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.012, 0.025, 0.062))
	draw_set_transform(Vector2(ox, oy) + sh_off, 0.0, Vector2(sc, sc))

	# Playfield background + aurora ribbons + twinkling stars
	draw_rect(Rect2(0.0, 0.0, FIELD_W, FIELD_H), Color(0.018, 0.036, 0.086))
	_draw_aurora_background()
	_draw_stars()

	if aurora_flash > 0.01:
		draw_rect(Rect2(0.0, 0.0, FIELD_W, FIELD_H), Color(0.45, 0.95, 0.92, aurora_flash * 0.18))

	# Expanding shockwave rings
	for rg in rings:
		var a: float = clampf(float(rg["life"]) / float(rg["max_life"]), 0.0, 1.0)
		var r_now: float = lerpf(float(rg["r1"]), float(rg["r0"]), a)
		var r_pos: Vector2 = rg["pos"]
		var r_col: Color = rg["col"]
		r_col.a = a * 0.85
		draw_arc(r_pos, r_now, 0.0, TAU, 44, r_col, float(rg["width"]) * (0.45 + 0.55 * a), true)

	# Icebergs (with seamless edge-wrap ghosts)
	for berg in icebergs:
		var b_pos: Vector2 = berg["pos"]
		var b_r: float = float(berg["r"])
		for off in _wrap_draw_offsets(b_pos, b_r + 12.0):
			_draw_iceberg(berg, b_pos + off)

	# Power-ups
	for pu in powerups:
		var p_pos: Vector2 = pu["pos"]
		for off in _wrap_draw_offsets(p_pos, 22.0):
			_draw_powerup(pu, p_pos + off)

	# UFOs
	for u in ufos:
		_draw_ufo(u)

	# Bullets
	for b in bullets:
		_draw_bullet(b)

	# Player Polar Starfighter
	if ship_alive and state != State.OVER:
		var blink_on: bool = (ship_invuln <= 0.0) or (fmod(elapsed, 0.14) > 0.055)
		if blink_on:
			for off in _wrap_draw_offsets(ship_pos, 28.0):
				_draw_ship(ship_pos + off)

	# Mouse aim reticle (subtle cyan cross when actively aiming with mouse)
	if state == State.PLAYING and mouse_aim_active and ship_alive:
		if mouse_field_pos.x >= 0.0 and mouse_field_pos.x <= FIELD_W and mouse_field_pos.y >= 0.0 and mouse_field_pos.y <= FIELD_H:
			var rc := Color(0.45, 0.95, 1.0, 0.42)
			draw_arc(mouse_field_pos, 9.0, 0.0, TAU, 20, rc, 1.4, true)
			draw_line(mouse_field_pos + Vector2(-13.0, 0.0), mouse_field_pos + Vector2(-5.0, 0.0), rc, 1.3)
			draw_line(mouse_field_pos + Vector2(5.0, 0.0), mouse_field_pos + Vector2(13.0, 0.0), rc, 1.3)
			draw_line(mouse_field_pos + Vector2(0.0, -13.0), mouse_field_pos + Vector2(0.0, -5.0), rc, 1.3)
			draw_line(mouse_field_pos + Vector2(0.0, 5.0), mouse_field_pos + Vector2(0.0, 13.0), rc, 1.3)

	# Ice shards & glowing sparks
	for sh in shards:
		var a: float = clampf(float(sh["life"]) / float(sh["max_life"]), 0.0, 1.0)
		var sp: Vector2 = sh["pos"]
		var ang: float = float(sh["angle"])
		var sz: float = float(sh["sz"]) * (0.45 + 0.55 * a)
		var col: Color = sh["col"]
		col.a = a * 0.9
		var pts := PackedVector2Array([
			sp + Vector2(cos(ang), sin(ang)) * sz,
			sp + Vector2(cos(ang + 2.2), sin(ang + 2.2)) * (sz * 0.65),
			sp + Vector2(cos(ang + 4.3), sin(ang + 4.3)) * (sz * 0.78),
		])
		draw_colored_polygon(pts, col)
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[0]]), Color(0.92, 0.99, 1.0, a * 0.85), 1.1)

	for pt in particles:
		var a: float = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		var pt_pos: Vector2 = pt["pos"]
		var col: Color = pt["col"]
		col.a = a
		draw_circle(pt_pos, float(pt["r"]) * a, col)

	# Score popups
	for pp in popups:
		var a: float = clampf(float(pp["life"]) / float(pp["max_life"]), 0.0, 1.0)
		var pp_pos: Vector2 = pp["pos"]
		var col: Color = pp["col"]
		col.a = a
		_draw_centered(pp_pos, str(pp["text"]), 16, col)

	# Crisp arctic arena boundary glow
	draw_rect(Rect2(1.0, 1.0, FIELD_W - 2.0, FIELD_H - 2.0), Color(0.28, 0.76, 0.98, 0.36), false, 2.0)

	# HUD & Overlays
	_draw_hud()
	if state == State.TITLE:
		_draw_title_overlay()
	elif state == State.PAUSED:
		_draw_overlay("PAUSED", "P / Esc / Start to resume  ·  R: Restart  ·  M: Mute  ·  G: Remix in Godot")
	elif state == State.OVER:
		_draw_overlay(
			"STARFIGHTER LOST",
			"Final Score %d  ·  Best %d  ·  Wave %d\nSpace / Click / A to launch again  ·  G: Remix in Godot" % [score, best, wave]
		)

func _draw_aurora_background() -> void:
	# Two soft undulating aurora borealis ribbons across the arctic night sky
	var segs: int = 18
	var dx: float = FIELD_W / float(segs)
	for ribbon in 2:
		var base_y: float = 112.0 if ribbon == 0 else 188.0
		var thick: float = 68.0 if ribbon == 0 else 52.0
		var freq: float = 0.0085 if ribbon == 0 else 0.011
		var spd: float = 0.55 if ribbon == 0 else -0.42
		var col: Color = Color(0.16, 0.92, 0.72, 0.075) if ribbon == 0 else Color(0.46, 0.42, 0.98, 0.065)
		for s in segs:
			var x0: float = float(s) * dx
			var x1: float = x0 + dx + 1.0
			var y0: float = base_y + sin(x0 * freq + elapsed * spd + float(ribbon) * 2.1) * 34.0 + cos(x0 * 0.004 - elapsed * 0.3) * 16.0
			var y1: float = base_y + sin(x1 * freq + elapsed * spd + float(ribbon) * 2.1) * 34.0 + cos(x1 * 0.004 - elapsed * 0.3) * 16.0
			var quad := PackedVector2Array([
				Vector2(x0, y0),
				Vector2(x1, y1),
				Vector2(x1, y1 + thick),
				Vector2(x0, y0 + thick),
			])
			draw_colored_polygon(quad, col)

func _draw_stars() -> void:
	for s in stars:
		var tw: float = 0.45 + 0.55 * (0.5 + 0.5 * sin(elapsed * float(s["spd"]) + float(s["phase"])))
		var col: Color = s["col"]
		col.a = tw * (0.42 + float(int(s["layer"])) * 0.22)
		draw_circle(Vector2(float(s["x"]), float(s["y"])), float(s["r"]), col)

func _draw_iceberg(berg: Dictionary, pos: Vector2) -> void:
	var poly: PackedVector2Array = berg["poly"]
	var ang: float = float(berg["angle"])
	var is_crystal: bool = bool(berg["crystal"])
	var hf: float = float(berg["hit_flash"])
	var hp: int = int(berg["hp"])
	var max_hp: int = int(berg["max_hp"])
	var core_local: Vector2 = berg["core"]

	var n: int = poly.size()
	var world_pts := PackedVector2Array()
	world_pts.resize(n)
	var ca: float = cos(ang)
	var sa: float = sin(ang)
	for i in n:
		var lp: Vector2 = poly[i]
		world_pts[i] = pos + Vector2(lp.x * ca - lp.y * sa, lp.x * sa + lp.y * ca)
	var core_w: Vector2 = pos + Vector2(core_local.x * ca - core_local.y * sa, core_local.x * sa + core_local.y * ca)

	var fill_base: Color = Color(0.28, 0.22, 0.06, 0.72) if is_crystal else Color(0.06, 0.20, 0.38, 0.74)
	var facet_lit: Color = Color(0.95, 0.78, 0.28, 0.34) if is_crystal else Color(0.45, 0.90, 1.0, 0.24)
	var facet_dark: Color = Color(0.18, 0.11, 0.03, 0.35) if is_crystal else Color(0.02, 0.08, 0.20, 0.38)
	var rim_glow: Color = Color(1.0, 0.82, 0.28, 0.42) if is_crystal else Color(0.32, 0.88, 1.0, 0.38)
	var rim_core: Color = Color(1.0, 0.94, 0.62, 0.98) if is_crystal else Color(0.76, 0.97, 1.0, 0.96)

	if hf > 0.01:
		fill_base = fill_base.lerp(Color(0.92, 0.99, 1.0, 0.9), minf(1.0, hf * 6.0))
		rim_core = Color.WHITE

	draw_colored_polygon(world_pts, fill_base)

	# Internal crystal facets radiating from offset crystal core
	for i in n:
		var p0: Vector2 = world_pts[i]
		var p1: Vector2 = world_pts[(i + 1) % n]
		var tri := PackedVector2Array([core_w, p0, p1])
		if i % 3 == 0:
			draw_colored_polygon(tri, facet_lit)
		elif i % 3 == 1:
			draw_colored_polygon(tri, facet_dark)
		if i % 2 == 0:
			var fcol: Color = Color(1.0, 0.90, 0.55, 0.45) if is_crystal else Color(0.68, 0.95, 1.0, 0.38)
			draw_line(core_w, p0, fcol, 1.15, true)

	# Glowing crystal core gem on golden icebergs
	if is_crystal:
		var pulse: float = 0.75 + 0.25 * sin(elapsed * 7.0)
		draw_circle(core_w, float(berg["r"]) * 0.28 * pulse, Color(1.0, 0.85, 0.32, 0.35))
		draw_circle(core_w, float(berg["r"]) * 0.13, Color(1.0, 0.96, 0.72, 0.95))

	# Damage fracture cracks on chipped Large icebergs
	if hp < max_hp:
		var cracks: Array = berg["cracks"]
		var show_cracks: int = mini(cracks.size(), (max_hp - hp) * 2)
		for ci in show_cracks:
			var cp: Vector2 = cracks[ci]
			var cw: Vector2 = pos + Vector2(cp.x * ca - cp.y * sa, cp.x * sa + cp.y * ca)
			draw_line(core_w, cw, Color(0.94, 0.99, 1.0, 0.88), 1.6, true)

	# Double-pass icy rim glow
	var closed := PackedVector2Array()
	closed.resize(n + 1)
	for i in n:
		closed[i] = world_pts[i]
	closed[n] = world_pts[0]
	draw_polyline(closed, rim_glow, 4.6, true)
	draw_polyline(closed, rim_core, 1.9, true)

func _draw_ship(pos: Vector2) -> void:
	var ca: float = cos(ship_angle)
	var sa: float = sin(ship_angle)
	var rot := func(v: Vector2) -> Vector2:
		return pos + Vector2(v.x * ca - v.y * sa, v.x * sa + v.y * ca)

	# Thruster exhaust plume
	if ship_thrusting:
		var flicker: float = _rng.randf_range(0.82, 1.24)
		var outer_plume := PackedVector2Array([
			rot.call(Vector2(-10.0, -5.5)),
			rot.call(Vector2(-26.0 * flicker, 0.0)),
			rot.call(Vector2(-10.0, 5.5)),
		])
		var inner_plume := PackedVector2Array([
			rot.call(Vector2(-10.0, -3.2)),
			rot.call(Vector2(-18.5 * flicker, 0.0)),
			rot.call(Vector2(-10.0, 3.2)),
		])
		draw_colored_polygon(outer_plume, Color(0.28, 0.90, 1.0, 0.58))
		draw_colored_polygon(inner_plume, Color(1.0, 0.94, 0.65, 0.95))

	# Penguin-winged Polar Starfighter vector hull
	var hull := PackedVector2Array([
		rot.call(Vector2(20.0, 0.0)),
		rot.call(Vector2(4.0, -7.5)),
		rot.call(Vector2(-12.0, -15.5)),
		rot.call(Vector2(-15.0, -10.5)),
		rot.call(Vector2(-8.5, -5.0)),
		rot.call(Vector2(-12.0, 0.0)),
		rot.call(Vector2(-8.5, 5.0)),
		rot.call(Vector2(-15.0, 10.5)),
		rot.call(Vector2(-12.0, 15.5)),
		rot.call(Vector2(4.0, 7.5)),
	])
	var hull_closed := PackedVector2Array()
	hull_closed.resize(hull.size() + 1)
	for i in hull.size():
		hull_closed[i] = hull[i]
	hull_closed[hull.size()] = hull[0]

	var wing_col: Color = Color(0.10, 0.24, 0.44, 0.92)
	var glow_col: Color = Color(0.32, 0.92, 1.0, 0.45)
	var line_col: Color = Color(0.84, 0.98, 1.0, 1.0)
	if ship_warp_shimmer > 0.0:
		glow_col = Color(0.76, 0.62, 1.0, 0.65)
		line_col = Color(0.95, 0.90, 1.0, 1.0)
	elif rapid_timer > 0.0:
		glow_col = Color(1.0, 0.82, 0.30, 0.5)

	draw_colored_polygon(hull, wing_col)
	draw_polyline(hull_closed, glow_col, 4.4, true)
	draw_polyline(hull_closed, line_col, 2.0, true)

	# Sleek penguin fuselage stripe & warm amber cockpit visor
	var stripe := PackedVector2Array([
		rot.call(Vector2(14.0, 0.0)),
		rot.call(Vector2(-3.0, -4.5)),
		rot.call(Vector2(-7.0, 0.0)),
		rot.call(Vector2(-3.0, 4.5)),
	])
	draw_colored_polygon(stripe, Color(0.68, 0.96, 1.0, 0.42))
	draw_circle(rot.call(Vector2(3.5, 0.0)), 3.6, Color(1.0, 0.72, 0.22))
	draw_circle(rot.call(Vector2(4.5, 0.0)), 1.6, Color(1.0, 0.96, 0.76))

	# Cryo Shield energy barrier
	if has_shield:
		var pulse: float = 0.78 + 0.22 * sin(elapsed * 8.0)
		var sr: float = 24.5 + sin(elapsed * 5.0) * 1.2
		draw_circle(pos, sr, Color(0.35, 0.96, 0.82, 0.12 * pulse))
		draw_arc(pos, sr, 0.0, TAU, 30, Color(0.45, 1.0, 0.88, 0.82 * pulse), 2.4, true)
		draw_arc(pos, sr - 3.5, elapsed * 2.0, elapsed * 2.0 + PI * 1.1, 18, Color(0.85, 1.0, 0.98, 0.65), 1.4, true)

	# Respawn invulnerability subtle halo
	elif ship_invuln > 0.0:
		draw_arc(pos, 22.0, 0.0, TAU, 24, Color(0.45, 0.90, 1.0, 0.38), 1.5, true)

func _draw_ufo(u: Dictionary) -> void:
	var p: Vector2 = u["pos"]
	var is_hunter: bool = bool(u["hunter"])
	var hf: float = float(u["hit_flash"])
	var sc_u: float = 0.72 if is_hunter else 1.05
	var rim_col: Color = Color(1.0, 0.42, 0.82) if is_hunter else Color(1.0, 0.78, 0.28)
	var body_col: Color = Color(0.28, 0.08, 0.26, 0.9) if is_hunter else Color(0.26, 0.16, 0.06, 0.9)
	if hf > 0.01:
		rim_col = Color.WHITE
		body_col = Color(1.0, 0.92, 0.85, 0.9)

	var saucer := PackedVector2Array([
		p + Vector2(-24.0, 2.0) * sc_u,
		p + Vector2(-12.0, -7.0) * sc_u,
		p + Vector2(12.0, -7.0) * sc_u,
		p + Vector2(24.0, 2.0) * sc_u,
		p + Vector2(13.0, 10.0) * sc_u,
		p + Vector2(-13.0, 10.0) * sc_u,
	])
	var saucer_closed := PackedVector2Array()
	saucer_closed.resize(saucer.size() + 1)
	for i in saucer.size():
		saucer_closed[i] = saucer[i]
	saucer_closed[saucer.size()] = saucer[0]

	draw_colored_polygon(saucer, body_col)
	draw_polyline(saucer_closed, Color(rim_col.r, rim_col.g, rim_col.b, 0.38), 4.5, true)
	draw_polyline(saucer_closed, rim_col, 2.0, true)
	draw_line(p + Vector2(-22.0, 2.0) * sc_u, p + Vector2(22.0, 2.0) * sc_u, Color(1.0, 0.95, 0.82, 0.72), 1.4)

	# Glass dome
	var dome := PackedVector2Array([
		p + Vector2(-10.0, -7.0) * sc_u,
		p + Vector2(-5.5, -14.5) * sc_u,
		p + Vector2(5.5, -14.5) * sc_u,
		p + Vector2(10.0, -7.0) * sc_u,
	])
	draw_colored_polygon(dome, Color(0.36, 0.95, 1.0, 0.55))
	draw_polyline(dome, Color(0.84, 0.99, 1.0, 0.9), 1.6, true)

	# Sweeping beacon lights
	var blink_idx: int = int(floor(elapsed * (9.0 if is_hunter else 5.5))) % 3
	for bi in 3:
		var bx: float = (-10.0 + float(bi) * 10.0) * sc_u
		var active: bool = (bi == blink_idx)
		var lcol: Color = Color(1.0, 0.96, 0.72) if active else Color(rim_col.r, rim_col.g, rim_col.b, 0.45)
		draw_circle(p + Vector2(bx, 5.5 * sc_u), (3.4 if active else 2.2) * sc_u, lcol)

func _draw_bullet(b: Dictionary) -> void:
	var p: Vector2 = b["pos"]
	var v: Vector2 = b["vel"]
	var dir: Vector2 = v.normalized()
	var is_enemy: bool = bool(b["enemy"])
	var is_rapid: bool = bool(b["rapid"])
	var tail_len: float = 11.0 if is_enemy else (18.0 if is_rapid else 13.0)
	var glow_col: Color = Color(1.0, 0.28, 0.42, 0.55) if is_enemy else (Color(1.0, 0.84, 0.28, 0.55) if is_rapid else Color(0.30, 0.92, 1.0, 0.55))
	var core_col: Color = Color(1.0, 0.85, 0.88) if is_enemy else (Color(1.0, 0.98, 0.76) if is_rapid else Color(0.90, 0.99, 1.0))

	draw_line(p - dir * tail_len, p + dir * 2.5, glow_col, 5.2, true)
	draw_line(p - dir * (tail_len * 0.72), p + dir * 2.5, core_col, 2.2, true)
	draw_circle(p + dir * 2.0, 2.6, core_col)

func _draw_powerup(pu: Dictionary, pos: Vector2) -> void:
	var life: float = float(pu["life"])
	if life < 3.0 and fmod(elapsed, 0.22) < 0.10:
		return
	var kind: String = str(pu["kind"])
	var bob: float = sin(elapsed * 5.0 + float(pu["phase"])) * 2.5
	var p: Vector2 = pos + Vector2(0.0, bob)
	var col: Color = Color(0.36, 0.94, 1.0)
	var letter: String = "S"
	match kind:
		"rapid":
			col = Color(1.0, 0.84, 0.28)
			letter = "R"
		"shield":
			col = Color(0.38, 0.98, 0.72)
			letter = "B"
		"nova":
			col = Color(0.84, 0.54, 1.0)
			letter = "N"

	var halo_r: float = 15.0 + sin(elapsed * 6.5 + float(pu["phase"])) * 2.2
	draw_arc(p, halo_r, 0.0, TAU, 24, Color(col.r, col.g, col.b, 0.45), 1.8, true)
	draw_circle(p, 12.0, col)
	draw_circle(p, 8.8, Color(0.04, 0.09, 0.18))
	draw_string(_font, p + Vector2(-4.5, 5.0), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, col)

func _draw_hud() -> void:
	# Top HUD translucent bar
	draw_rect(Rect2(0.0, 0.0, FIELD_W, 42.0), Color(0.015, 0.032, 0.075, 0.72))
	draw_line(Vector2(0.0, 42.0), Vector2(FIELD_W, 42.0), Color(0.32, 0.78, 0.98, 0.28), 1.5)

	var score_txt: String = "SCORE %d    BEST %d    WAVE %d" % [score, best, wave]
	draw_string(_font, Vector2(18.0, 27.0), score_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.94, 0.99, 1.0))

	if combo >= 2 and state == State.PLAYING:
		var c_col: Color = Color(1.0, 0.88, 0.34) if combo >= 4 else Color(0.45, 0.98, 0.82)
		draw_string(_font, Vector2(318.0, 27.0), "COMBO x%d" % combo, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, c_col)

	# Active power-up badges in top-center
	var bx: float = 428.0
	if spread_timer > 0.0:
		_draw_hud_pill(bx, 10.0, "S SPREAD %.0fs" % ceilf(spread_timer), Color(0.36, 0.94, 1.0))
		bx += 108.0
	if rapid_timer > 0.0:
		_draw_hud_pill(bx, 10.0, "R RAPID %.0fs" % ceilf(rapid_timer), Color(1.0, 0.84, 0.28))
		bx += 102.0
	if has_shield:
		_draw_hud_pill(bx, 10.0, "B SHIELD", Color(0.38, 0.98, 0.72))

	# Hyperspace Warp readiness meter (top-right)
	var warp_ready: float = clampf(1.0 - warp_cd / WARP_COOLDOWN, 0.0, 1.0)
	var wx: float = FIELD_W - 224.0
	var w_col: Color = Color(0.45, 0.96, 1.0) if warp_ready >= 0.999 else Color(0.42, 0.62, 0.84)
	draw_string(_font, Vector2(wx, 26.0), "WARP", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, w_col)
	draw_rect(Rect2(wx + 42.0, 16.0, 52.0, 9.0), Color(0.08, 0.16, 0.30))
	draw_rect(Rect2(wx + 42.0, 16.0, 52.0 * warp_ready, 9.0), w_col)
	draw_rect(Rect2(wx + 42.0, 16.0, 52.0, 9.0), Color(0.55, 0.90, 1.0, 0.5), false, 1.0)

	# Mini Starfighter life icons
	var lx0: float = FIELD_W - 108.0
	for li in lives:
		var lp := Vector2(lx0 + float(li) * 20.0, 21.0)
		var mini := PackedVector2Array([
			lp + Vector2(0.0, -8.0),
			lp + Vector2(6.5, 6.5),
			lp + Vector2(0.0, 3.5),
			lp + Vector2(-6.5, 6.5),
		])
		draw_colored_polygon(mini, Color(0.72, 0.96, 1.0))

	if sfx.muted:
		draw_string(_font, Vector2(FIELD_W - 62.0, 58.0), "[MUTE]", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.58, 0.54))

	# Bottom subtle control bar
	draw_rect(Rect2(0.0, FIELD_H - 24.0, FIELD_W, 24.0), Color(0.014, 0.030, 0.072, 0.65))
	var hint: String = "A/D or ←/→ Rotate · W/↑ Thrust · Space/Click Fire · Shift/H Warp · P Pause · R Restart · M Mute · F11 Full · G Remix"
	if remix_timer > 0.0:
		_draw_centered(Vector2(FIELD_W * 0.5, FIELD_H - 7.0), remix_notice, 12, Color(0.50, 0.98, 0.78))
	else:
		_draw_centered(Vector2(FIELD_W * 0.5, FIELD_H - 7.0), hint, 11, Color(0.68, 0.86, 0.98, 0.78))

func _draw_hud_pill(x: float, y: float, label: String, col: Color) -> void:
	var w: float = _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 14.0
	var r := Rect2(x, y, w, 22.0)
	draw_rect(r, Color(col.r * 0.16, col.g * 0.18, col.b * 0.24, 0.9))
	draw_rect(r, Color(col.r, col.g, col.b, 0.75), false, 1.4)
	draw_string(_font, Vector2(x + 7.0, y + 15.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)

func _draw_title_overlay() -> void:
	draw_rect(Rect2(0.0, 0.0, FIELD_W, FIELD_H), Color(0.01, 0.025, 0.065, 0.48))
	var card := Rect2(FIELD_W * 0.5 - 300.0, FIELD_H * 0.22, 600.0, 290.0)
	draw_rect(card, Color(0.032, 0.072, 0.155, 0.90))
	draw_rect(card, Color(0.38, 0.90, 1.0, 0.78), false, 2.2)

	_draw_centered(Vector2(FIELD_W * 0.5, card.position.y + 52.0), "ICEBERG BLASTER", 36, Color(0.84, 0.98, 1.0))
	_draw_centered(Vector2(FIELD_W * 0.5, card.position.y + 82.0), "360° ARCTIC AURORA VECTOR SHOOTER", 14, Color(0.45, 0.95, 0.86))

	var info := "Shatter drifting crystal icebergs & hostile Icebreaker UFOs!\nGolden Crystal Cores drop power-ups:  [S] Spread  ·  [R] Rapid  ·  [B] Cryo Shield  ·  [N] Aurora Nova"
	_draw_centered(Vector2(FIELD_W * 0.5, card.position.y + 122.0), info, 13, Color(0.84, 0.94, 1.0))

	var ctrls := "Rotate: ←/→ or A/D (or Mouse Aim)   ·   Thrust: ↑/W   ·   Brake: ↓/S\nFire: Space / J / Left-Click   ·   Hyperspace Warp: Shift / H"
	_draw_centered(Vector2(FIELD_W * 0.5, card.position.y + 178.0), ctrls, 13, Color(0.66, 0.88, 0.98))

	var pulse: float = 0.65 + 0.35 * sin(elapsed * 5.0)
	_draw_centered(Vector2(FIELD_W * 0.5, card.position.y + 242.0), "PRESS SPACE, CLICK, OR MOVE TO LAUNCH", 17, Color(0.48, 1.0, 0.88, pulse))
	if best > 0:
		_draw_centered(Vector2(FIELD_W * 0.5, card.position.y + 270.0), "HIGH SCORE: %d" % best, 13, Color(1.0, 0.86, 0.38))

func _draw_overlay(title: String, sub: String) -> void:
	draw_rect(Rect2(0.0, 0.0, FIELD_W, FIELD_H), Color(0.01, 0.028, 0.070, 0.66))
	var r := Rect2(FIELD_W * 0.5 - 290.0, FIELD_H * 0.35, 580.0, 138.0)
	draw_rect(r, Color(0.036, 0.082, 0.175, 0.94))
	draw_rect(r, Color(0.42, 0.88, 1.0, 0.78), false, 2.2)
	_draw_centered(Vector2(FIELD_W * 0.5, r.position.y + 46.0), title, 30, Color.WHITE)
	_draw_centered(Vector2(FIELD_W * 0.5, r.position.y + 82.0), sub, 14, Color(0.84, 0.95, 1.0))

func _draw_centered(pos: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos.x - w * 0.5, pos.y + float(idx) * float(sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
