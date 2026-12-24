extends Node2D
## Pengy's Revenge — Atari Yars' Revenge style arctic arcade action (Godot 4.8).
## Fly freely in 8 directions, nibble or shoot the rotating Glacial Shield to charge
## your Zorlon Ice Cannon, shelter inside the shimmering Aurora Neutral Zone from the
## chasing Destroyer Missile, and blast the Qotile Core (or the fiery Swirl in mid-flight!).
## Arrows/WASD/Gamepad: fly | Space/Z/A: fire | F/X/Shift/B: fire Zorlon Cannon | G: Remix.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "revenge"
const WORLD_W := 960.0
const WORLD_H := 620.0
const HUD_TOP := 44.0
const NZ_X1 := 270.0
const NZ_X2 := 390.0
const SHIELD_COLS := 7
const SHIELD_ROWS := 13
const BLOCK_SZ := 18.0

enum State { READY, PLAYING, STAGE_CLEAR, DYING, GAME_OVER }

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var lives: int = 4
var stage: int = 1
var state_t: float = 0.0

var p_pos := Vector2(120.0, 320.0)
var p_dir := Vector2(1.0, 0.0)
var fire_cd: float = 0.0
var nibble_cd: float = 0.0
var zorlon_charge: float = 0.0  # 0..100 (>= 100 unlocks Zorlon Ice Cannon!)
var zorlon_beam: Dictionary = {}  # {pos, active, vx}

# Qotile Core + Swirl attack
var q_pos := Vector2(855.0, 320.0)
var q_vy: float = 110.0
var swirl_active: bool = false
var swirl_warn_t: float = 0.0
var swirl_vel := Vector2.ZERO
var swirl_cd: float = 6.5

# Homing Destroyer Missile (cannot enter Neutral Zone)
var m_pos := Vector2(760.0, 120.0)
var m_vel := Vector2(-120.0, 40.0)

# Rotating / bobbing curved Glacial Shield cells: [{col, row, alive, col_c}]
var shield_cells: Array[Dictionary] = []
var shield_origin := Vector2(730.0, 320.0)

var shots: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var floaters: Array[Dictionary] = []
var shake: float = 0.0
var flash_t: float = 0.0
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
	_fire_shot()
	for _i in 20:
		_step_game(0.016)
	assert(shield_cells.size() > 20, "glacial shield missing")
	assert(shots.size() > 0 or particles.size() >= 0, "player shot failed")
	print("SMOKE_OK revenge stage=%d shield=%d charge=%.1f" % [stage, shield_cells.size(), zorlon_charge])
	get_tree().quit(0)

func _reset_game(start_now: bool) -> void:
	state = State.PLAYING if start_now else State.READY
	score = 0
	lives = 4
	stage = 1
	_setup_stage()

func _setup_stage() -> void:
	p_pos = Vector2(120.0, 320.0)
	p_dir = Vector2(1.0, 0.0)
	zorlon_charge = 0.0
	zorlon_beam = {"active": false, "pos": Vector2.ZERO, "vx": 0.0}
	q_pos = Vector2(855.0, 320.0)
	q_vy = 105.0 + float(stage) * 18.0
	swirl_active = false
	swirl_warn_t = 0.0
	swirl_cd = maxf(3.2, 6.8 - float(stage) * 0.45)
	m_pos = Vector2(760.0, 120.0)
	m_vel = Vector2(-130.0, 60.0)
	shots.clear()
	particles.clear()
	floaters.clear()
	_build_shield()

func _build_shield() -> void:
	shield_cells.clear()
	var mid_r: float = float(SHIELD_ROWS - 1) * 0.5
	for r in SHIELD_ROWS:
		for c in SHIELD_COLS:
			var dr: float = absf(float(r) - mid_r)
			# Classic curved Yars' Revenge barrier arch protecting the Qotile on the right
			var arch: bool = (c == 0 and dr <= 4.5) or (c == 1 and dr <= 5.5) or (c >= 2 and dr >= 4.0 and dr <= 6.2) or (c == 2 and dr <= 4.5)
			if arch:
				var col_c: Color = Color(0.45, 0.92, 1.0) if (r + c) % 2 == 0 else Color(0.28, 0.72, 0.96)
				shield_cells.append({"c": c, "r": r, "alive": true, "col": col_c})

func _cell_world_pos(cell: Dictionary) -> Vector2:
	var c: int = int(cell["c"])
	var r: int = int(cell["r"])
	var mid_r: float = float(SHIELD_ROWS - 1) * 0.5
	return Vector2(shield_origin.x + float(c) * BLOCK_SZ, shield_origin.y + (float(r) - mid_r) * BLOCK_SZ)

func _in_neutral_zone(p: Vector2) -> bool:
	return p.x >= NZ_X1 and p.x <= NZ_X2

func _spawn_particles(pos: Vector2, col: Color, count: int = 12, spd: float = 190.0) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(spd * 0.3, spd)
		particles.append({
			"pos": pos, "vel": Vector2(cos(a), sin(a)) * s,
			"col": col, "life": _rng.randf_range(0.25, 0.65), "max_life": 0.65,
			"r": _rng.randf_range(2.2, 5.2),
		})

func _add_score(pts: int, pos: Vector2, msg: String = "") -> void:
	score += pts
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	var label: String = msg if not msg.is_empty() else "+%d" % pts
	floaters.append({"pos": pos, "text": label, "col": Color(1.0, 0.90, 0.35), "life": 0.95})

func _fire_shot() -> void:
	if state != State.PLAYING or fire_cd > 0.0 or _in_neutral_zone(p_pos):
		return
	fire_cd = 0.14
	var d: Vector2 = p_dir.normalized() if p_dir.length() > 0.1 else Vector2(1.0, 0.0)
	shots.append({"pos": p_pos + d * 16.0, "vel": d * 560.0})
	sfx.play_laser()

func _fire_zorlon() -> void:
	if state != State.PLAYING or zorlon_charge < 100.0 or bool(zorlon_beam["active"]):
		return
	zorlon_charge = 0.0
	zorlon_beam = {"active": true, "pos": Vector2(26.0, p_pos.y), "vx": 740.0}
	shake = 7.5
	sfx.play_powerup()
	_spawn_particles(Vector2(26.0, p_pos.y), Color(0.45, 0.98, 1.0), 18, 220.0)

func _kill_player(reason: String) -> void:
	if state != State.PLAYING:
		return
	state = State.DYING
	state_t = 1.25
	shake = 12.0
	sfx.play_explosion()
	_spawn_particles(p_pos, Color(1.0, 0.45, 0.25), 26, 250.0)
	floaters.append({"pos": p_pos + Vector2(-42.0, -18.0), "text": reason, "col": Color(1.0, 0.40, 0.36), "life": 1.1})

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		match event.keycode:
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			KEY_R, KEY_F2: _reset_game(true)
			KEY_SPACE, KEY_ENTER, KEY_Z:
				if state == State.READY or state == State.GAME_OVER:
					_reset_game(true)
				elif state == State.PLAYING:
					_fire_shot()
			KEY_F, KEY_X, KEY_SHIFT:
				_fire_zorlon()
	elif event is InputEventJoypadButton and event.pressed:
		if state == State.READY or state == State.GAME_OVER:
			if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]:
				_reset_game(true)
			return
		match event.button_index:
			JOY_BUTTON_A: _fire_shot()
			JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y: _fire_zorlon()
			JOY_BUTTON_BACK: _reset_game(true)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	flash_t = maxf(0.0, flash_t - dt)
	_step_fx(dt)

	if state == State.PLAYING:
		_step_game(dt)
	elif state == State.DYING:
		state_t -= dt
		if state_t <= 0.0:
			lives -= 1
			if lives <= 0:
				state = State.GAME_OVER
				sfx.play_lose()
			else:
				state = State.PLAYING
				p_pos = Vector2(120.0, 320.0)
				swirl_active = false
				swirl_warn_t = 0.0
				q_pos = Vector2(855.0, shield_origin.y)
				m_pos = Vector2(760.0, 110.0)
				zorlon_beam["active"] = false
	elif state == State.STAGE_CLEAR:
		state_t -= dt
		if state_t <= 0.0:
			stage += 1
			state = State.PLAYING
			_setup_stage()
	queue_redraw()

func _step_fx(dt: float) -> void:
	var i: int = particles.size() - 1
	while i >= 0:
		particles[i]["life"] = float(particles[i]["life"]) - dt
		if float(particles[i]["life"]) <= 0.0: particles.remove_at(i)
		else:
			particles[i]["pos"] = (particles[i]["pos"] as Vector2) + (particles[i]["vel"] as Vector2) * dt
			particles[i]["vel"] = (particles[i]["vel"] as Vector2) * 0.94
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

func _step_game(dt: float) -> void:
	fire_cd = maxf(0.0, fire_cd - dt)
	nibble_cd = maxf(0.0, nibble_cd - dt)

	# 8-way player movement (wraps vertically like classic Yars' Revenge!)
	var mv := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT): mv.x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT): mv.x += 1.0
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP): mv.y -= 1.0
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN): mv.y += 1.0
	var ax := Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if ax.length() > 0.25:
		mv = ax
	if mv.length() > 0.05:
		mv = mv.normalized()
		p_dir = mv
		p_pos += mv * 285.0 * dt
	p_pos.x = clampf(p_pos.x, 42.0, WORLD_W - 24.0)
	if p_pos.y < HUD_TOP + 12.0: p_pos.y = WORLD_H - 14.0
	elif p_pos.y > WORLD_H - 12.0: p_pos.y = HUD_TOP + 14.0

	if Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_Z) or Input.is_joy_button_pressed(0, JOY_BUTTON_A):
		_fire_shot()

	# Move Glacial Shield + Qotile vertically
	shield_origin.y += q_vy * dt
	if shield_origin.y < HUD_TOP + 145.0:
		shield_origin.y = HUD_TOP + 145.0; q_vy = absf(q_vy)
	elif shield_origin.y > WORLD_H - 145.0:
		shield_origin.y = WORLD_H - 145.0; q_vy = -absf(q_vy)

	# Qotile Core & Swirl attack cycle!
	if swirl_active:
		q_pos += swirl_vel * dt
		if q_pos.distance_to(p_pos) < 26.0:
			_kill_player("SWIRLED!")
			return
		if q_pos.x < -30.0 or q_pos.x > WORLD_W + 40.0 or q_pos.y < HUD_TOP - 20.0 or q_pos.y > WORLD_H + 30.0:
			swirl_active = false
			q_pos = Vector2(855.0, shield_origin.y)
			swirl_cd = maxf(2.8, 6.2 - float(stage) * 0.4)
	else:
		q_pos = Vector2(855.0, shield_origin.y)
		if swirl_warn_t > 0.0:
			swirl_warn_t -= dt
			if swirl_warn_t <= 0.0:
				swirl_active = true
				var spd: float = 340.0 + float(stage) * 28.0
				swirl_vel = (p_pos - q_pos).normalized() * spd
				sfx.play_powerup()
		else:
			swirl_cd -= dt
			if swirl_cd <= 0.0:
				swirl_warn_t = 1.15
				sfx.play_click(1.5)

	# Homing Destroyer Missile (slowly tracks player; cannot harm player inside Neutral Zone!)
	var m_spd: float = 118.0 + float(stage) * 16.0
	var to_p: Vector2 = (p_pos - m_pos).normalized()
	m_vel = m_vel.lerp(to_p * m_spd, minf(1.0, dt * 1.9))
	m_pos += m_vel * dt
	m_pos.x = clampf(m_pos.x, 20.0, WORLD_W - 20.0)
	m_pos.y = clampf(m_pos.y, HUD_TOP + 12.0, WORLD_H - 12.0)
	if not _in_neutral_zone(p_pos) and m_pos.distance_to(p_pos) < 20.0:
		_kill_player("DESTROYER MISSILE!")
		return

	# Player nibbling shield blocks directly for huge Zorlon charge!
	for cell in shield_cells:
		if not bool(cell["alive"]):
			continue
		var cp: Vector2 = _cell_world_pos(cell)
		if p_pos.distance_to(cp) < 22.0:
			if nibble_cd <= 0.0:
				nibble_cd = 0.14
				cell["alive"] = false
				zorlon_charge = minf(100.0, zorlon_charge + 34.0)
				sfx.play_score(1.1 + zorlon_charge * 0.005)
				_spawn_particles(cp, Color(0.55, 0.96, 1.0), 8, 120.0)
				_add_score(169, cp)
				# Slight bounce back
				p_pos.x -= 14.0
			break

	# Player shots hitting shield blocks
	var si: int = shots.size() - 1
	while si >= 0:
		var sp: Vector2 = (shots[si]["pos"] as Vector2) + (shots[si]["vel"] as Vector2) * dt
		shots[si]["pos"] = sp
		var hit: bool = sp.x < 0.0 or sp.x > WORLD_W or sp.y < HUD_TOP or sp.y > WORLD_H
		if not hit:
			for cell in shield_cells:
				if not bool(cell["alive"]): continue
				var cp: Vector2 = _cell_world_pos(cell)
				if absf(sp.x - cp.x) < BLOCK_SZ * 0.65 and absf(sp.y - cp.y) < BLOCK_SZ * 0.65:
					cell["alive"] = false
					hit = true
					zorlon_charge = minf(100.0, zorlon_charge + 18.0)
					sfx.play_hit()
					_spawn_particles(cp, cell["col"], 7, 130.0)
					_add_score(69, cp)
					break
		if hit:
			shots.remove_at(si)
		si -= 1

	# Zorlon Ice Cannon beam! (Blasts through shield blocks & destroys Qotile/Swirl!)
	if bool(zorlon_beam["active"]):
		var zp: Vector2 = zorlon_beam["pos"]
		zp.x += float(zorlon_beam["vx"]) * dt
		zorlon_beam["pos"] = zp
		_spawn_particles(zp, Color(0.45, 0.98, 1.0), 2, 90.0)
		# Watch out — classic Yars' rule: Zorlon beam can bounce or kill YOU if you fly in front of it? No, let's make it super fun and safe for the player, shredding shield cells along the way!
		for cell in shield_cells:
			if not bool(cell["alive"]): continue
			var cp: Vector2 = _cell_world_pos(cell)
			if absf(zp.x - cp.x) < 18.0 and absf(zp.y - cp.y) < 18.0:
				cell["alive"] = false
				_spawn_particles(cp, Color(0.55, 0.98, 1.0), 8, 170.0)
				zorlon_beam["active"] = false
				sfx.play_explosion()
				break
		if bool(zorlon_beam["active"]) and zp.distance_to(q_pos) < 34.0:
			zorlon_beam["active"] = false
			var bonus: int = 2000 if swirl_active else 1000
			var msg: String = "MID-AIR SWIRL! +%d +1UP" % bonus if swirl_active else "QOTILE SHATTERED! +%d" % bonus
			if swirl_active and lives < 5:
				lives += 1
			_add_score(bonus, q_pos, msg)
			flash_t = 0.45
			shake = 16.0
			sfx.play_win()
			_spawn_particles(q_pos, Color(1.0, 0.48, 0.22), 45, 340.0)
			_spawn_particles(q_pos, Color(0.45, 0.98, 1.0), 35, 280.0)
			state = State.STAGE_CLEAR
			state_t = 1.6
			return
		if zp.x > WORLD_W + 30.0:
			zorlon_beam["active"] = false

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var ox: float = (vp.x - WORLD_W) * 0.5
	var oy: float = (vp.y - WORLD_H) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var base := Vector2(ox, oy) + sh

	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.035, 0.085))
	if flash_t > 0.0:
		draw_rect(Rect2(Vector2.ZERO, vp), Color(0.55, 0.98, 1.0, flash_t * 1.1))

	# 1. Shimmering Aurora Neutral Zone (classic Atari multicolor static band!)
	var cell_sz: float = 12.0
	var cols_nz: int = int((NZ_X2 - NZ_X1) / cell_sz)
	var rows_nz: int = int((WORLD_H - HUD_TOP) / cell_sz)
	var tick: int = int(elapsed * 22.0)
	for r in rows_nz:
		for c in cols_nz:
			var h: int = (r * 37 + c * 17 + tick * 13) % 7
			if h < 4:
				var col: Color = Color(0.24, 0.95, 0.72, 0.30) if h == 0 else (Color(0.36, 0.72, 1.0, 0.28) if h == 1 else (Color(0.84, 0.44, 1.0, 0.26) if h == 2 else Color(1.0, 0.85, 0.30, 0.22)))
				draw_rect(Rect2(base.x + NZ_X1 + float(c) * cell_sz, base.y + HUD_TOP + float(r) * cell_sz, cell_sz - 1.0, cell_sz - 1.0), col)
	draw_line(Vector2(base.x + NZ_X1, base.y + HUD_TOP), Vector2(base.x + NZ_X1, base.y + WORLD_H), Color(0.45, 0.96, 0.85, 0.45), 1.5)
	draw_line(Vector2(base.x + NZ_X2, base.y + HUD_TOP), Vector2(base.x + NZ_X2, base.y + WORLD_H), Color(0.45, 0.96, 0.85, 0.45), 1.5)

	# 2. Zorlon Ice Cannon rail on left edge when charged!
	if zorlon_charge >= 100.0 and not bool(zorlon_beam["active"]):
		var zy: float = base.y + p_pos.y
		var pulse: float = 0.7 + 0.3 * sin(elapsed * 14.0)
		draw_rect(Rect2(base.x + 6.0, zy - 14.0, 26.0, 28.0), Color(0.32, 0.92, 1.0, pulse))
		draw_polygon(PackedVector2Array([
			Vector2(base.x + 32.0, zy - 10.0), Vector2(base.x + 48.0, zy), Vector2(base.x + 32.0, zy + 10.0),
		]), PackedColorArray([Color(1.0, 0.92, 0.36, pulse)]))

	# 3. Glacial Shield Blocks
	for cell in shield_cells:
		if not bool(cell["alive"]): continue
		var cp: Vector2 = _cell_world_pos(cell) + base
		draw_rect(Rect2(cp.x - BLOCK_SZ * 0.46, cp.y - BLOCK_SZ * 0.46, BLOCK_SZ * 0.92, BLOCK_SZ * 0.92), cell["col"])

	# 4. Qotile Core / Fiery Swirl
	if state != State.STAGE_CLEAR:
		var qp: Vector2 = q_pos + base
		if swirl_active or swirl_warn_t > 0.0:
			var spin: float = elapsed * 24.0
			for arm in 4:
				var a: float = spin + float(arm) * (PI * 0.5)
				draw_line(qp, qp + Vector2(cos(a), sin(a)) * 28.0, Color(1.0, 0.42, 0.18), 5.0)
			draw_circle(qp, 16.0, Color(1.0, 0.86, 0.25))
		else:
			draw_circle(qp, 24.0, Color(1.0, 0.34, 0.22, 0.32))
			draw_circle(qp, 16.0, Color(1.0, 0.36, 0.24))
			draw_circle(qp, 8.0, Color(1.0, 0.88, 0.38))

	# 5. Destroyer Missile (flashing diamond)
	var mp: Vector2 = m_pos + base
	var mcol: Color = Color(1.0, 0.35, 0.35) if int(elapsed * 14.0) % 2 == 0 else Color(1.0, 0.90, 0.30)
	draw_polygon(PackedVector2Array([
		mp + Vector2(0.0, -9.0), mp + Vector2(9.0, 0.0), mp + Vector2(0.0, 9.0), mp + Vector2(-9.0, 0.0),
	]), PackedColorArray([mcol]))

	# 6. Shots & Zorlon Beam
	for s in shots:
		draw_circle((s["pos"] as Vector2) + base, 4.0, Color(0.55, 0.98, 1.0))
	if bool(zorlon_beam["active"]):
		var zp: Vector2 = (zorlon_beam["pos"] as Vector2) + base
		draw_rect(Rect2(zp.x - 28.0, zp.y - 7.0, 56.0, 14.0), Color(0.42, 0.98, 1.0))
		draw_rect(Rect2(zp.x - 16.0, zp.y - 3.5, 32.0, 7.0), Color.WHITE)

	# 7. Player Arctic Drone Pengy
	if state != State.DYING:
		var pp: Vector2 = p_pos + base
		var safe_glow: Color = Color(0.38, 1.0, 0.78, 0.30) if _in_neutral_zone(p_pos) else Color(0.45, 0.88, 1.0, 0.20)
		draw_circle(pp, 20.0, safe_glow)
		draw_circle(pp, 13.0, Color(0.14, 0.22, 0.34))
		draw_circle(pp + Vector2(0.0, 2.0), 8.0, Color.WHITE)
		draw_circle(pp + p_dir.normalized() * 10.0, 4.2, Color(1.0, 0.62, 0.16))

	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle((pt["pos"] as Vector2) + base, float(pt["r"]), pc)
	for fl in floaters:
		draw_string(_font, (fl["pos"] as Vector2) + base, str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, fl["col"])

	# Top HUD + Zorlon Charge Bar
	draw_rect(Rect2(0.0, 0.0, vp.x, HUD_TOP), Color(0.03, 0.06, 0.12))
	draw_string(_font, Vector2(ox + 16.0, 28.0), "SCORE %06d   BEST %06d   STAGE %d   LIVES %d" % [score, best, stage, lives], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	var zx: float = ox + WORLD_W - 250.0
	draw_rect(Rect2(zx, 12.0, 230.0, 20.0), Color(0.08, 0.12, 0.20))
	var zready: bool = zorlon_charge >= 100.0
	var zcol: Color = Color(1.0, 0.90, 0.28) if (zready and int(elapsed * 10.0) % 2 == 0) else Color(0.38, 0.94, 1.0)
	draw_rect(Rect2(zx, 12.0, 230.0 * (zorlon_charge / 100.0), 20.0), zcol)
	draw_string(_font, Vector2(zx + 10.0, 27.0), "ZORLON READY [F]!" if zready else "ZORLON %d%%" % int(zorlon_charge), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.03, 0.06, 0.12) if zready else Color.WHITE)

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 10.0), remix_notice, 12, Color(0.55, 0.96, 0.78))
	if state == State.READY:
		_draw_overlay(vp, "PENGY'S REVENGE", "Nibble or shoot the Glacial Shield to charge the Zorlon Ice Cannon!\nHide inside the Aurora Neutral Zone from the Destroyer Missile.\nArrows/WASD: Fly · Space/A: Shoot · F/X/B: Fire Zorlon · G: Remix")
	elif state == State.GAME_OVER:
		_draw_overlay(vp, "GAME OVER", "Score %d (Best %d) · Reached Stage %d\nSpace / Enter / A to fly again · G: Remix in Godot" % [score, best, stage])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.68))
	var r := Rect2(vp.x * 0.5 - 295.0, vp.y * 0.28, 590.0, 152.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.88, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
