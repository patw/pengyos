extends Node2D
## Igloo Command — Atari Missile Command style arctic defense (Godot 4.8).
## Protect 6 cozy penguin igloo villages from Thaw Fireballs, splitting MIRV bombs,
## and Heat Zeppelins using 3 snow-cannon cryo-silos!
## Mouse Aim + Left-Click (or Arrows/WASD + Space/1/2/3/A): fire cryo-interceptor
## R/F2: restart | M: mute | G: Remix in Godot.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "command"
const WORLD_W := 960.0
const WORLD_H := 640.0
const GROUND_Y := 575.0
const HUD_TOP := 40.0

enum State { READY, PLAYING, WAVE_TALLY, GAME_OVER }

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var wave: int = 1
var next_bonus_igloo: int = 8000
var tally_t: float = 0.0
var tally_msg: String = ""

var crosshair := Vector2(WORLD_W * 0.5, WORLD_H * 0.42)
var silos: Array[Dictionary] = []   # 3 snow-cannon silos [{x, ammo, alive, spd}]
var igloos: Array[Dictionary] = []  # 6 penguin igloo villages [{x, alive}]

var enemies: Array[Dictionary] = []      # incoming thaw fireballs / MIRVs
var interceptors: Array[Dictionary] = [] # player cryo-missiles
var blasts: Array[Dictionary] = []       # expanding cryo-shockwave domes
var zeppelins: Array[Dictionary] = []    # bonus high-altitude heat bombers
var particles: Array[Dictionary] = []
var floaters: Array[Dictionary] = []

var wave_to_spawn: int = 0
var spawn_t: float = 0.0
var zep_t: float = 8.0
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
	_fire_from_best_silo(Vector2(480.0, 260.0))
	for _i in 25:
		_step_game(0.016)
	assert(igloos.size() == 6, "expected 6 igloos")
	assert(silos.size() == 3, "expected 3 silos")
	print("SMOKE_OK command wave=%d igloos=%d interceptors=%d" % [wave, _alive_igloos(), interceptors.size()])
	get_tree().quit(0)

func _reset_game(start_now: bool) -> void:
	state = State.PLAYING if start_now else State.READY
	score = 0
	wave = 1
	next_bonus_igloo = 8000
	igloos.clear()
	for ix in [175.0, 265.0, 355.0, 605.0, 695.0, 785.0]:
		igloos.append({"x": ix, "alive": true})
	_start_wave()

func _start_wave() -> void:
	silos = [
		{"x": 75.0, "ammo": 10, "alive": true, "spd": 480.0},
		{"x": 480.0, "ammo": 10, "alive": true, "spd": 640.0},
		{"x": 885.0, "ammo": 10, "alive": true, "spd": 480.0},
	]
	enemies.clear()
	interceptors.clear()
	blasts.clear()
	zeppelins.clear()
	wave_to_spawn = 10 + wave * 4
	spawn_t = 0.6
	zep_t = maxf(4.5, 9.5 - float(wave) * 0.6)

func _alive_igloos() -> int:
	var c: int = 0
	for ig in igloos:
		if bool(ig["alive"]): c += 1
	return c

func _spawn_particles(pos: Vector2, col: Color, count: int = 12, spd: float = 170.0) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(spd * 0.3, spd)
		particles.append({
			"pos": pos, "vel": Vector2(cos(a), sin(a)) * s,
			"col": col, "life": _rng.randf_range(0.25, 0.70), "max_life": 0.70,
			"r": _rng.randf_range(2.2, 5.0),
		})

func _add_score(pts: int, pos: Vector2) -> void:
	score += pts
	if score >= next_bonus_igloo:
		next_bonus_igloo += 8000
		for ig in igloos:
			if not bool(ig["alive"]):
				ig["alive"] = true
				sfx.play_win()
				floaters.append({"pos": Vector2(float(ig["x"]) - 36.0, GROUND_Y - 38.0), "text": "IGLOO REBUILT!", "col": Color(0.42, 1.0, 0.76), "life": 1.4})
				break
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	if pos != Vector2.ZERO:
		floaters.append({"pos": pos, "text": "+%d" % pts, "col": Color(1.0, 0.90, 0.35), "life": 0.8})

func _fire_from_silo(silo_idx: int, target: Vector2) -> void:
	if state != State.PLAYING or silo_idx < 0 or silo_idx >= silos.size():
		return
	var s: Dictionary = silos[silo_idx]
	if not bool(s["alive"]) or int(s["ammo"]) <= 0:
		return
	s["ammo"] = int(s["ammo"]) - 1
	var start := Vector2(float(s["x"]), GROUND_Y - 18.0)
	var clamped_t := Vector2(clampf(target.x, 16.0, WORLD_W - 16.0), clampf(target.y, HUD_TOP + 12.0, GROUND_Y - 24.0))
	interceptors.append({
		"start": start, "pos": start, "target": clamped_t,
		"spd": float(s["spd"]),
	})
	sfx.play_laser()

func _fire_from_best_silo(target: Vector2) -> void:
	var best_i: int = -1
	var best_d: float = 1e9
	for i in silos.size():
		var s: Dictionary = silos[i]
		if bool(s["alive"]) and int(s["ammo"]) > 0:
			var d: float = absf(float(s["x"]) - target.x)
			if d < best_d:
				best_d = d
				best_i = i
	if best_i != -1:
		_fire_from_silo(best_i, target)
	else:
		sfx.play_click(0.5)

func _spawn_enemy_missile(origin_override: Vector2 = Vector2(-1.0, -1.0), can_split_override: bool = true) -> void:
	var targets: Array[float] = []
	for ig in igloos:
		if bool(ig["alive"]): targets.append(float(ig["x"]))
	for s in silos:
		if bool(s["alive"]): targets.append(float(s["x"]))
	if targets.is_empty():
		return
	var tx: float = targets[_rng.randi_range(0, targets.size() - 1)]
	var start: Vector2 = origin_override if origin_override.x >= 0.0 else Vector2(_rng.randf_range(40.0, WORLD_W - 40.0), HUD_TOP)
	var spd: float = (58.0 + float(wave) * 11.0) * _rng.randf_range(0.82, 1.25)
	var mirv: bool = can_split_override and wave >= 2 and _rng.randf() < minf(0.38, 0.14 + float(wave) * 0.04)
	enemies.append({
		"start": start, "pos": start, "target": Vector2(tx, GROUND_Y),
		"spd": spd, "mirv": mirv, "split_y": _rng.randf_range(160.0, 320.0),
	})

func _unhandled_input(event: InputEvent) -> void:
	var vp: Vector2 = get_viewport_rect().size
	var ox: float = (vp.x - WORLD_W) * 0.5
	var oy: float = (vp.y - WORLD_H) * 0.5

	if event is InputEventMouseMotion:
		crosshair = Vector2(clampf(event.position.x - ox, 16.0, WORLD_W - 16.0), clampf(event.position.y - oy, HUD_TOP + 12.0, GROUND_Y - 24.0))
	elif event is InputEventMouseButton and event.pressed:
		crosshair = Vector2(clampf(event.position.x - ox, 16.0, WORLD_W - 16.0), clampf(event.position.y - oy, HUD_TOP + 12.0, GROUND_Y - 24.0))
		if state == State.READY or state == State.GAME_OVER:
			_reset_game(true)
		elif state == State.PLAYING and event.button_index == MOUSE_BUTTON_LEFT:
			_fire_from_best_silo(crosshair)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			KEY_R, KEY_F2: _reset_game(true)
			KEY_SPACE, KEY_ENTER:
				if state == State.READY or state == State.GAME_OVER:
					_reset_game(true)
				elif state == State.PLAYING:
					_fire_from_best_silo(crosshair)
			KEY_1, KEY_Z: _fire_from_silo(0, crosshair)
			KEY_2, KEY_X: _fire_from_silo(1, crosshair)
			KEY_3, KEY_C: _fire_from_silo(2, crosshair)
	elif event is InputEventJoypadButton and event.pressed:
		if state == State.READY or state == State.GAME_OVER:
			if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]:
				_reset_game(true)
			return
		match event.button_index:
			JOY_BUTTON_A: _fire_from_best_silo(crosshair)
			JOY_BUTTON_LEFT_SHOULDER: _fire_from_silo(0, crosshair)
			JOY_BUTTON_Y: _fire_from_silo(1, crosshair)
			JOY_BUTTON_RIGHT_SHOULDER: _fire_from_silo(2, crosshair)
			JOY_BUTTON_BACK: _reset_game(true)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 26.0)
	_step_fx(dt)

	if state == State.PLAYING:
		_step_game(dt)
	elif state == State.WAVE_TALLY:
		tally_t -= dt
		if tally_t <= 0.0:
			wave += 1
			state = State.PLAYING
			_start_wave()
	queue_redraw()

func _step_fx(dt: float) -> void:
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

func _step_game(dt: float) -> void:
	# Keyboard / gamepad crosshair movement
	var mv := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT): mv.x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT): mv.x += 1.0
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP): mv.y -= 1.0
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN): mv.y += 1.0
	var ax := Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if ax.length() > 0.25: mv = ax
	if mv.length() > 0.05:
		crosshair += mv.normalized() * 440.0 * dt
		crosshair.x = clampf(crosshair.x, 16.0, WORLD_W - 16.0)
		crosshair.y = clampf(crosshair.y, HUD_TOP + 12.0, GROUND_Y - 24.0)

	# Spawn incoming wave missiles
	if wave_to_spawn > 0:
		spawn_t -= dt
		if spawn_t <= 0.0:
			var burst: int = mini(wave_to_spawn, _rng.randi_range(1, mini(3, 1 + wave / 2)))
			for _b in burst:
				_spawn_enemy_missile()
				wave_to_spawn -= 1
			spawn_t = maxf(0.65, 1.9 - float(wave) * 0.12)

	# Occasional high-altitude Thaw Zeppelin bomber
	if wave >= 2 and wave_to_spawn > 0:
		zep_t -= dt
		if zep_t <= 0.0:
			zep_t = _rng.randf_range(7.0, 12.0)
			var dir: float = 1.0 if _rng.randf() < 0.5 else -1.0
			zeppelins.append({
				"pos": Vector2(-30.0 if dir > 0.0 else WORLD_W + 30.0, _rng.randf_range(95.0, 210.0)),
				"vx": dir * (78.0 + float(wave) * 8.0), "drop_t": 2.2,
			})

	# Update player interceptors -> detonate into Cryo-Shockwave Domes!
	var ii: int = interceptors.size() - 1
	while ii >= 0:
		var it: Dictionary = interceptors[ii]
		var ip: Vector2 = it["pos"]
		var tgt: Vector2 = it["target"]
		var step: float = float(it["spd"]) * dt
		if ip.distance_to(tgt) <= step:
			blasts.append({"pos": tgt, "r": 6.0, "max_r": 54.0, "growing": true, "col": Color(0.45, 0.96, 1.0)})
			sfx.play_explosion()
			_spawn_particles(tgt, Color(0.55, 0.98, 1.0), 10, 140.0)
			interceptors.remove_at(ii)
		else:
			it["pos"] = ip + (tgt - ip).normalized() * step
		ii -= 1

	# Update expanding/shrinking Cryo-Shockwave Domes
	var bi: int = blasts.size() - 1
	while bi >= 0:
		var b: Dictionary = blasts[bi]
		if bool(b["growing"]):
			b["r"] = float(b["r"]) + 115.0 * dt
			if float(b["r"]) >= float(b["max_r"]):
				b["growing"] = false
		else:
			b["r"] = float(b["r"]) - 82.0 * dt
			if float(b["r"]) <= 2.0:
				blasts.remove_at(bi)
		bi -= 1

	# Update Thaw Zeppelins
	var zi: int = zeppelins.size() - 1
	while zi >= 0:
		var z: Dictionary = zeppelins[zi]
		var zp: Vector2 = z["pos"]
		zp.x += float(z["vx"]) * dt
		z["pos"] = zp
		z["drop_t"] = float(z["drop_t"]) - dt
		if float(z["drop_t"]) <= 0.0 and zp.x > 60.0 and zp.x < WORLD_W - 60.0:
			z["drop_t"] = 2.6
			_spawn_enemy_missile(zp, false)
		var killed: bool = false
		for b in blasts:
			if zp.distance_to(b["pos"]) < float(b["r"]) + 20.0:
				killed = true
				blasts.append({"pos": zp, "r": 8.0, "max_r": 62.0, "growing": true, "col": Color(1.0, 0.72, 0.25)})
				sfx.play_explosion()
				_add_score(250, zp)
				break
		if killed or zp.x < -60.0 or zp.x > WORLD_W + 60.0:
			zeppelins.remove_at(zi)
		zi -= 1

	# Update incoming Thaw Fireballs & MIRV splits!
	var ei: int = enemies.size() - 1
	while ei >= 0:
		var e: Dictionary = enemies[ei]
		var ep: Vector2 = e["pos"]
		var tgt: Vector2 = e["target"]
		var step: float = float(e["spd"]) * dt
		# MIRV mid-air split!
		if bool(e["mirv"]) and ep.y >= float(e["split_y"]):
			e["mirv"] = false
			for _k in 2:
				_spawn_enemy_missile(ep, false)
			_spawn_particles(ep, Color(1.0, 0.56, 0.22), 8, 120.0)
		# Check interception by any Cryo-Blast!
		var intercepted: bool = false
		for b in blasts:
			if ep.distance_to(b["pos"]) <= float(b["r"]) + 6.0:
				intercepted = true
				blasts.append({"pos": ep, "r": 6.0, "max_r": 46.0, "growing": true, "col": Color(0.50, 0.98, 1.0)})
				sfx.play_score(1.15)
				_add_score(25 * mini(6, wave), ep)
				break
		if intercepted:
			enemies.remove_at(ei)
			ei -= 1
			continue
		if ep.distance_to(tgt) <= step:
			# Ground impact — check igloos & silos!
			blasts.append({"pos": tgt, "r": 8.0, "max_r": 42.0, "growing": true, "col": Color(1.0, 0.36, 0.20)})
			shake = 9.0
			sfx.play_explosion()
			_spawn_particles(tgt, Color(1.0, 0.45, 0.20), 18, 210.0)
			for ig in igloos:
				if bool(ig["alive"]) and absf(float(ig["x"]) - tgt.x) < 28.0:
					ig["alive"] = false
					floaters.append({"pos": Vector2(tgt.x - 32.0, GROUND_Y - 30.0), "text": "IGLOO LOST!", "col": Color(1.0, 0.38, 0.32), "life": 1.0})
			for s in silos:
				if bool(s["alive"]) and absf(float(s["x"]) - tgt.x) < 32.0:
					s["alive"] = false
					s["ammo"] = 0
					floaters.append({"pos": Vector2(tgt.x - 32.0, GROUND_Y - 30.0), "text": "SILO HIT!", "col": Color(1.0, 0.60, 0.28), "life": 1.0})
			enemies.remove_at(ei)
		else:
			e["pos"] = ep + (tgt - ep).normalized() * step
		ei -= 1

	# Check Game Over or Wave Clear!
	if _alive_igloos() <= 0:
		state = State.GAME_OVER
		sfx.play_lose()
		return
	if wave_to_spawn <= 0 and enemies.is_empty() and zeppelins.is_empty() and blasts.is_empty():
		var rem_ammo: int = 0
		for s in silos:
			if bool(s["alive"]): rem_ammo += int(s["ammo"])
		var ig_bonus: int = _alive_igloos() * 100 * mini(6, wave)
		var am_bonus: int = rem_ammo * 5 * mini(6, wave)
		_add_score(ig_bonus + am_bonus, Vector2.ZERO)
		tally_msg = "WAVE %d CLEARED!\nSurviving Igloos: %d (+%d)   ·   Leftover Cryo-Bolts: %d (+%d)" % [wave, _alive_igloos(), ig_bonus, rem_ammo, am_bonus]
		tally_t = 2.6
		state = State.WAVE_TALLY
		sfx.play_win()

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var ox: float = (vp.x - WORLD_W) * 0.5
	var oy: float = (vp.y - WORLD_H) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var base := Vector2(ox, oy) + sh

	# Arctic aurora night sky
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.04, 0.105))
	var aur := PackedVector2Array()
	for i in 24:
		var ax: float = base.x + float(i) / 23.0 * WORLD_W
		var ay: float = base.y + 110.0 + sin(float(i) * 0.45 + elapsed * 1.1) * 26.0
		aur.append(Vector2(ax, ay))
	draw_polyline(aur, Color(0.24, 0.94, 0.72, 0.14), 22.0)

	# Snowy arctic horizon hills & ground
	draw_rect(Rect2(base.x, base.y + GROUND_Y, WORLD_W, WORLD_H - GROUND_Y), Color(0.76, 0.88, 0.96))
	draw_line(Vector2(base.x, base.y + GROUND_Y), Vector2(base.x + WORLD_W, base.y + GROUND_Y), Color(0.95, 0.98, 1.0), 3.0)

	# Draw 6 Penguin Igloo Villages
	for ig in igloos:
		var ix: float = base.x + float(ig["x"])
		var iy: float = base.y + GROUND_Y
		if bool(ig["alive"]):
			draw_circle(Vector2(ix, iy - 4.0), 22.0, Color(0.86, 0.95, 1.0))
			draw_rect(Rect2(ix - 22.0, iy - 4.0, 44.0, 8.0), Color(0.86, 0.95, 1.0))
			# Warm glowing igloo doorway
			draw_circle(Vector2(ix, iy - 1.0), 8.0, Color(1.0, 0.80, 0.32))
		else:
			# Melted puddle rubble
			draw_rect(Rect2(ix - 20.0, iy - 4.0, 40.0, 6.0), Color(0.18, 0.34, 0.50))

	# Draw 3 Snow-Cannon Cryo-Silos + visual ammo pyramid
	for si in silos.size():
		var s: Dictionary = silos[si]
		var sx: float = base.x + float(s["x"])
		var sy: float = base.y + GROUND_Y
		if bool(s["alive"]):
			draw_polygon(PackedVector2Array([
				Vector2(sx - 30.0, sy), Vector2(sx - 14.0, sy - 24.0),
				Vector2(sx + 14.0, sy - 24.0), Vector2(sx + 30.0, sy),
			]), PackedColorArray([Color(0.32, 0.68, 0.92)]))
			var ammo: int = int(s["ammo"])
			draw_string(_font, Vector2(sx - 8.0, sy + 20.0), "%d" % ammo, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.08, 0.16, 0.28))
			for a in ammo:
				var col_a: int = a % 5
				var row_a: int = a / 5
				draw_circle(Vector2(sx - 12.0 + float(col_a) * 6.0, sy - 6.0 - float(row_a) * 6.0), 2.3, Color(1.0, 0.92, 0.38))
		else:
			draw_rect(Rect2(sx - 24.0, sy - 6.0, 48.0, 8.0), Color(0.45, 0.22, 0.20))

	# Incoming Thaw Fireballs (fiery trails!)
	for e in enemies:
		var st: Vector2 = (e["start"] as Vector2) + base
		var ep: Vector2 = (e["pos"] as Vector2) + base
		draw_line(st, ep, Color(1.0, 0.36, 0.22, 0.72), 2.0)
		draw_circle(ep, 4.5, Color(1.0, 0.88, 0.34))

	# Thaw Zeppelins
	for z in zeppelins:
		var zp: Vector2 = (z["pos"] as Vector2) + base
		draw_rect(Rect2(zp.x - 24.0, zp.y - 10.0, 48.0, 20.0), Color(0.95, 0.38, 0.24))
		draw_circle(Vector2(zp.x - 24.0, zp.y), 10.0, Color(0.95, 0.38, 0.24))
		draw_circle(Vector2(zp.x + 24.0, zp.y), 10.0, Color(0.95, 0.38, 0.24))
		draw_rect(Rect2(zp.x - 10.0, zp.y + 10.0, 20.0, 6.0), Color(0.24, 0.28, 0.36))

	# Player Cryo-Interceptors + target X markers
	for it in interceptors:
		var st: Vector2 = (it["start"] as Vector2) + base
		var ip: Vector2 = (it["pos"] as Vector2) + base
		var tgt: Vector2 = (it["target"] as Vector2) + base
		draw_line(st, ip, Color(0.42, 0.94, 1.0, 0.78), 2.0)
		draw_circle(ip, 3.8, Color.WHITE)
		draw_line(tgt + Vector2(-5.0, -5.0), tgt + Vector2(5.0, 5.0), Color(0.42, 0.96, 1.0, 0.65), 1.5)
		draw_line(tgt + Vector2(5.0, -5.0), tgt + Vector2(-5.0, 5.0), Color(0.42, 0.96, 1.0, 0.65), 1.5)

	# Cryo-Shockwave Domes
	for b in blasts:
		var bp: Vector2 = (b["pos"] as Vector2) + base
		var r: float = float(b["r"])
		var col: Color = b["col"]
		draw_circle(bp, r, Color(col.r, col.g, col.b, 0.55))
		draw_circle(bp, r * 0.65, Color(1.0, 1.0, 1.0, 0.65))

	# Aiming Crosshair
	if state == State.PLAYING:
		var ch: Vector2 = crosshair + base
		draw_circle(ch, 11.0, Color(0.45, 0.98, 1.0, 0.85), false, 1.8)
		draw_line(ch + Vector2(-16.0, 0.0), ch + Vector2(16.0, 0.0), Color(0.45, 0.98, 1.0, 0.85), 1.5)
		draw_line(ch + Vector2(0.0, -16.0), ch + Vector2(0.0, 16.0), Color(0.45, 0.98, 1.0, 0.85), 1.5)

	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle((pt["pos"] as Vector2) + base, float(pt["r"]), pc)
	for fl in floaters:
		draw_string(_font, (fl["pos"] as Vector2) + base, str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, fl["col"])

	# Top HUD
	draw_rect(Rect2(0.0, 0.0, vp.x, HUD_TOP), Color(0.03, 0.06, 0.12))
	draw_string(_font, Vector2(ox + 16.0, 26.0), "SCORE %06d   BEST %06d   WAVE %d   IGLOOS %d/6" % [score, best, wave, _alive_igloos()], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	draw_string(_font, Vector2(ox + WORLD_W - 255.0, 26.0), "Mouse/Arrows: Aim · Click/Space: Fire", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.68, 0.86, 0.96))

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 10.0), remix_notice, 12, Color(0.55, 0.96, 0.78))
	if state == State.READY:
		_draw_overlay(vp, "IGLOO COMMAND", "Defend 6 penguin igloo villages from Thaw Fireballs & MIRV bombs!\nAim with Mouse + Left-Click (or Arrows/WASD + Space / 1-2-3)\nBonus Igloo rebuilt every 8,000 pts · G: Remix in Godot")
	elif state == State.WAVE_TALLY:
		_draw_overlay(vp, "WAVE COMPLETE!", tally_msg)
	elif state == State.GAME_OVER:
		_draw_overlay(vp, "THE THAW PREVAILED", "All Igloos Melted on Wave %d · Score %d (Best %d)\nClick / Space / A to defend again · G: Remix in Godot" % [wave, score, best])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.66))
	var r := Rect2(vp.x * 0.5 - 295.0, vp.y * 0.28, 590.0, 148.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.88, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
