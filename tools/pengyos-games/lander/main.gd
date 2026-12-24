extends Node2D
## Ice Lander — Newtonian Moon / Europa / Asteroid Probe Lander (Godot 4.8).
## Arrows/WASD or Gamepad stick+A/RT to rotate & thrust | 1/2/3: switch world | G: Remix.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "lander"
const W := 960.0
const H := 620.0
const SAFE_VY := 68.0
const SAFE_VX := 44.0
const SAFE_ANG := 0.26

enum State { FLYING, LANDED, CRASHED, PAUSED }

const BODIES := [
	{"name": "Moon", "g": 78.0, "thrust": 195.0, "col": Color(0.56, 0.60, 0.67), "hi": Color(0.76, 0.80, 0.86)},
	{"name": "Europa", "g": 108.0, "thrust": 240.0, "col": Color(0.45, 0.72, 0.86), "hi": Color(0.78, 0.94, 1.0)},
	{"name": "Asteroid", "g": 42.0, "thrust": 160.0, "col": Color(0.52, 0.44, 0.40), "hi": Color(0.74, 0.64, 0.56)},
]

var sfx: Node
var body_idx: int = 1
var state: int = State.FLYING
var score: int = 0
var best: int = 0
var stage: int = 1

var pos: Vector2 = Vector2(220.0, 95.0)
var vel: Vector2 = Vector2(55.0, 0.0)
var angle: float = 0.0 # 0 = upright
var fuel: float = 100.0
var thrusting: bool = false
var thrust_sfx_cd: float = 0.0
var outcome_msg: String = ""

var terrain: PackedVector2Array = PackedVector2Array()
var pads: Array[Dictionary] = [] # {x0, x1, y, mult}
var particles: Array[Dictionary] = []
var stars: Array[Dictionary] = []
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
	for _i in 80:
		stars.append({"x": _rng.randf() * W, "y": _rng.randf() * H * 0.78, "r": _rng.randf_range(0.8, 2.1), "p": _rng.randf_range(0, TAU)})
	_start_stage(true)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	for _i in 30:
		_step(1.0 / 60.0)
	assert(terrain.size() > 10, "terrain missing")
	assert(pads.size() == 3, "landing pads missing")
	print("SMOKE_OK lander body=%s pads=%d pos=(%.1f,%.1f)" % [BODIES[body_idx]["name"], pads.size(), pos.x, pos.y])
	get_tree().quit(0)

func _start_stage(reset_score: bool) -> void:
	if reset_score:
		score = 0
		stage = 1
	pos = Vector2(_rng.randf_range(120.0, 260.0), 86.0)
	vel = Vector2(_rng.randf_range(40.0, 72.0), 0.0)
	angle = 0.0
	fuel = 100.0
	thrusting = false
	outcome_msg = ""
	particles.clear()
	state = State.FLYING
	_generate_terrain()

func _generate_terrain() -> void:
	terrain.clear()
	pads.clear()
	var steps := 48
	var dx := W / float(steps)
	var pad_specs := [
		{"idx": _rng.randi_range(6, 12), "w": 5, "mult": 1},
		{"idx": _rng.randi_range(20, 26), "w": 4, "mult": 2},
		{"idx": _rng.randi_range(34, 40), "w": 3, "mult": 4},
	]
	var ys: Array[float] = []
	ys.resize(steps + 1)
	var y := _rng.randf_range(H * 0.62, H * 0.78)
	for i in range(steps + 1):
		y = clampf(y + _rng.randf_range(-46.0, 46.0), H * 0.44, H * 0.90)
		ys[i] = y
	for sp in pad_specs:
		var py: float = clampf(ys[sp["idx"]], H * 0.56, H * 0.88)
		for k in range(sp["idx"], mini(steps, sp["idx"] + sp["w"]) + 1):
			ys[k] = py
		pads.append({"x0": float(sp["idx"]) * dx, "x1": float(mini(steps, sp["idx"] + sp["w"])) * dx, "y": py, "mult": sp["mult"]})
	for i in range(steps + 1):
		terrain.append(Vector2(float(i) * dx, ys[i]))

func _terrain_y(x: float) -> float:
	var clamped := clampf(x, 0.0, W - 0.01)
	var dx := W / float(terrain.size() - 1)
	var i := int(clamped / dx)
	var t := (clamped - float(i) * dx) / dx
	return lerpf(terrain[i].y, terrain[mini(i + 1, terrain.size() - 1)].y, t)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: body_idx = 0; _start_stage(true)
			KEY_2: body_idx = 1; _start_stage(true)
			KEY_3: body_idx = 2; _start_stage(true)
			KEY_TAB: body_idx = (body_idx + 1) % BODIES.size(); _start_stage(true)
			KEY_SPACE, KEY_ENTER:
				if state == State.LANDED:
					stage += 1
					_start_stage(false)
				elif state == State.CRASHED:
					_start_stage(true)
			KEY_P, KEY_ESCAPE:
				if state == State.FLYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.FLYING
			KEY_R, KEY_F2: _start_stage(true)
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G:
				if state != State.FLYING:
					remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
					remix_timer = 4.0
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_A:
				if state == State.LANDED: stage += 1; _start_stage(false)
				elif state == State.CRASHED: _start_stage(true)
			JOY_BUTTON_START:
				if state == State.FLYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.FLYING
				elif state == State.LANDED: stage += 1; _start_stage(false)
				elif state == State.CRASHED: _start_stage(true)
			JOY_BUTTON_LEFT_SHOULDER: body_idx = (body_idx + BODIES.size() - 1) % BODIES.size(); _start_stage(true)
			JOY_BUTTON_RIGHT_SHOULDER: body_idx = (body_idx + 1) % BODIES.size(); _start_stage(true)

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	if remix_timer > 0.0: remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)

	var i := particles.size() - 1
	while i >= 0:
		particles[i]["life"] -= dt
		if particles[i]["life"] <= 0.0: particles.remove_at(i)
		else: particles[i]["pos"] += particles[i]["vel"] * dt
		i -= 1

	if state != State.FLYING:
		thrusting = false
		return

	var rot := 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		rot -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		rot += 1.0
	var ax := Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	if absf(ax) > 0.2: rot += ax
	angle = clampf(angle + clampf(rot, -1.0, 1.0) * 2.5 * dt, -1.35, 1.35)

	var want_thrust := Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_SPACE) \
		or Input.is_joy_button_pressed(0, JOY_BUTTON_A) or Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT) > 0.25
	thrusting = want_thrust and fuel > 0.0

	var body: Dictionary = BODIES[body_idx]
	vel.y += float(body["g"]) * dt
	if thrusting:
		var dir := Vector2(sin(angle), -cos(angle))
		vel += dir * float(body["thrust"]) * dt
		fuel = maxf(0.0, fuel - 14.5 * dt)
		thrust_sfx_cd -= dt
		if thrust_sfx_cd <= 0.0:
			sfx.play_thruster_puff()
			thrust_sfx_cd = 0.08
		var nozzle := pos - dir * 16.0
		for _k in 2:
			particles.append({
				"pos": nozzle,
				"vel": -dir * _rng.randf_range(120.0, 210.0) + Vector2(_rng.randf_range(-28, 28), _rng.randf_range(-28, 28)),
				"r": _rng.randf_range(2.2, 4.6), "life": 0.28, "max_life": 0.28,
				"col": Color(0.55, 0.92, 1.0) if _rng.randf() > 0.4 else Color(1.0, 0.78, 0.30),
			})

	pos += vel * dt
	if pos.x < 18.0: pos.x = W - 18.0
	elif pos.x > W - 18.0: pos.x = 18.0
	if pos.y < 18.0:
		pos.y = 18.0
		vel.y = maxf(vel.y, 0.0)

	# Ground contact
	var gy := _terrain_y(pos.x)
	if pos.y + 15.0 >= gy:
		pos.y = gy - 15.0
		var pad_hit: Dictionary = {}
		for p in pads:
			if pos.x - 10.0 >= p["x0"] and pos.x + 10.0 <= p["x1"]:
				pad_hit = p
				break
		if not pad_hit.is_empty() and absf(vel.y) <= SAFE_VY and absf(vel.x) <= SAFE_VX and absf(angle) <= SAFE_ANG:
			state = State.LANDED
			var mult: int = pad_hit["mult"]
			var gained := (100 + int(fuel * 2.0)) * mult
			score += gained
			if score > best:
				best = score
				Shell.save_best(SLUG, best)
			outcome_msg = "TOUCHDOWN ×%d  (+%d pts)" % [mult, gained]
			sfx.play_win()
			for _k in 22:
				var a := _rng.randf_range(-PI, 0.0)
				particles.append({"pos": pos + Vector2(0, 12), "vel": Vector2(cos(a), sin(a)) * _rng.randf_range(60, 200), "r": 3.5, "life": 0.7, "max_life": 0.7, "col": Color(0.45, 0.98, 0.72)})
		else:
			state = State.CRASHED
			shake = 12.0
			sfx.play_explosion()
			if pad_hit.is_empty(): outcome_msg = "Missed the landing pad"
			elif absf(vel.y) > SAFE_VY: outcome_msg = "Too fast vertically (%.0f m/s)" % vel.y
			elif absf(vel.x) > SAFE_VX: outcome_msg = "Too much lateral drift (%.0f m/s)" % absf(vel.x)
			else: outcome_msg = "Probe tilted too far (%.0f°)" % rad_to_deg(absf(angle))
			for _k in 32:
				var a := _rng.randf_range(0, TAU)
				particles.append({"pos": pos, "vel": Vector2(cos(a), sin(a)) * _rng.randf_range(50, 270), "r": _rng.randf_range(2.5, 6.0), "life": 0.85, "max_life": 0.85, "col": Color(1.0, 0.55, 0.18) if _rng.randf() > 0.35 else Color(1.0, 0.92, 0.4)})

func _draw() -> void:
	var vp := get_viewport_rect().size
	var sc := minf(vp.x / W, vp.y / H)
	var ox := (vp.x - W * sc) * 0.5
	var oy := (vp.y - H * sc) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.015, 0.025, 0.055))
	draw_set_transform(Vector2(ox, oy) + sh, 0.0, Vector2(sc, sc))

	draw_rect(Rect2(0, 0, W, H), Color(0.02, 0.035, 0.075))
	for s in stars:
		var tw := 0.4 + 0.5 * (sin(elapsed * 2.0 + s["p"]) * 0.5 + 0.5)
		draw_circle(Vector2(s["x"], s["y"]), s["r"], Color(0.92, 0.96, 1.0, tw))

	# Terrain polygon
	var body: Dictionary = BODIES[body_idx]
	var poly := PackedVector2Array(terrain)
	poly.append(Vector2(W, H))
	poly.append(Vector2(0, H))
	draw_colored_polygon(poly, body["col"])
	draw_polyline(terrain, body["hi"], 2.0, true)

	# Landing pads
	for p in pads:
		var c := Color(0.35, 0.95, 0.65) if p["mult"] == 1 else (Color(1.0, 0.82, 0.25) if p["mult"] == 2 else Color(1.0, 0.42, 0.62))
		draw_rect(Rect2(p["x0"], p["y"] - 3.0, p["x1"] - p["x0"], 6.0), c)
		_draw_centered(Vector2((p["x0"] + p["x1"]) * 0.5, p["y"] + 20.0), "×%d" % p["mult"], 14, c)

	# Particles
	for pt in particles:
		var a := clampf(pt["life"] / pt["max_life"], 0.0, 1.0)
		var c: Color = pt["col"]; c.a = a
		draw_circle(pt["pos"], pt["r"] * a, c)

	# Probe
	if state != State.CRASHED:
		draw_set_transform(Vector2(ox, oy) + sh + pos * sc, angle, Vector2(sc, sc))
		# Legs
		draw_line(Vector2(-8, 7), Vector2(-13, 15), Color(0.75, 0.85, 0.95), 2.2)
		draw_line(Vector2(8, 7), Vector2(13, 15), Color(0.75, 0.85, 0.95), 2.2)
		# Hull
		draw_colored_polygon(PackedVector2Array([Vector2(0, -14), Vector2(11, 2), Vector2(8, 9), Vector2(-8, 9), Vector2(-11, 2)]), Color(0.90, 0.96, 1.0))
		draw_circle(Vector2(0, -3), 4.5, Color(0.24, 0.72, 0.96))
		if thrusting:
			var fl := _rng.randf_range(16.0, 26.0)
			draw_colored_polygon(PackedVector2Array([Vector2(-5, 10), Vector2(5, 10), Vector2(0, 10 + fl)]), Color(0.45, 0.92, 1.0))
		draw_set_transform(Vector2(ox, oy) + sh, 0.0, Vector2(sc, sc))

	# Telemetry HUD
	var alt := maxf(0.0, _terrain_y(pos.x) - pos.y - 15.0)
	draw_string(_font, Vector2(16, 26), "WORLD: %s [1/2/3]   STAGE %d   SCORE %d   BEST %d" % [body["name"], stage, score, best], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE)
	var vy_col := Color(0.4, 0.95, 0.65) if absf(vel.y) <= SAFE_VY else Color(1.0, 0.42, 0.42)
	var vx_col := Color(0.4, 0.95, 0.65) if absf(vel.x) <= SAFE_VX else Color(1.0, 0.42, 0.42)
	var ang_col := Color(0.4, 0.95, 0.65) if absf(angle) <= SAFE_ANG else Color(1.0, 0.78, 0.30)
	draw_string(_font, Vector2(16, 48), "ALT %4.0fm" % alt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.8, 0.9, 1.0))
	draw_string(_font, Vector2(115, 48), "V-SPD %+4.0f" % vel.y, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, vy_col)
	draw_string(_font, Vector2(235, 48), "H-SPD %+4.0f" % vel.x, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, vx_col)
	draw_string(_font, Vector2(355, 48), "TILT %+3.0f°" % rad_to_deg(angle), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, ang_col)
	# Fuel bar
	draw_string(_font, Vector2(W - 210, 26), "FUEL", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.75, 0.9, 1.0))
	draw_rect(Rect2(W - 165, 14, 145, 14), Color(0.10, 0.18, 0.28))
	draw_rect(Rect2(W - 165, 14, 145 * clampf(fuel / 100.0, 0.0, 1.0), 14), Color(0.32, 0.90, 0.72) if fuel > 25.0 else Color(1.0, 0.38, 0.35))

	if remix_timer > 0.0:
		_draw_centered(Vector2(W * 0.5, H - 10), remix_notice, 12, Color(0.55, 0.96, 0.78))

	if state == State.PAUSED:
		_draw_overlay("PAUSED", "Esc / Start to resume · R: Restart · G: Remix in Godot")
	elif state == State.LANDED:
		_draw_overlay("PROBE LANDED!", "%s\nSpace / A for Stage %d · G: Remix in Godot" % [outcome_msg, stage + 1])
	elif state == State.CRASHED:
		_draw_overlay("PROBE LOST", "%s · Score %d · Best %d\nSpace / A to retry · G: Remix in Godot" % [outcome_msg, score, best])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var w := _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(title: String, sub: String) -> void:
	draw_rect(Rect2(0, 0, W, H), Color(0.01, 0.03, 0.07, 0.62))
	var r := Rect2(W * 0.5 - 260, H * 0.34, 520, 124)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.85, 0.98, 0.75), false, 2.0)
	_draw_centered(Vector2(W * 0.5, r.position.y + 42), title, 28, Color.WHITE)
	_draw_centered(Vector2(W * 0.5, r.position.y + 76), sub, 14, Color(0.84, 0.94, 1.0))
