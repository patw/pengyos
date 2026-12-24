extends Node2D
## Glacier Raid — Atari River Raid style vertical arctic canyon flight (Godot 4.8).
## Left/Right or A/D: bank | Up/W: boost | Down/S: slow to refuel
## Space/Z/Gamepad A: fire cryo-bolt | R/F2: restart | M: mute | G: Remix in Godot.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "raid"
const WORLD_W := 860.0
const HUD_H := 78.0
const SLICE_H := 20.0
const SECTOR_LEN := 2800.0

enum State { READY, PLAYING, DYING, GAME_OVER }

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var lives: int = 3
var sector: int = 1
var fuel: float = 100.0
var dist_scrolled: float = 0.0
var next_bridge_dist: float = SECTOR_LEN

var px: float = WORLD_W * 0.5
var py: float = 510.0
var bank: float = 0.0
var speed: float = 195.0
var fire_cd: float = 0.0
var fuel_beep_t: float = 0.0
var dying_t: float = 0.0
var flash_t: float = 0.0
var shake: float = 0.0
var elapsed: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0

# River slices: [{y, left, right, island_l, island_r, is_bridge, bridge_alive}]
var slices: Array[Dictionary] = []
var cur_left: float = 170.0
var cur_right: float = 690.0
var target_left: float = 170.0
var target_right: float = 690.0
var island_slices_left: int = 0
var island_center: float = WORLD_W * 0.5
var island_half_w: float = 0.0
var bridge_spawned_for_sector: bool = false

var bullets: Array[Dictionary] = []
var entities: Array[Dictionary] = []  # tankers, choppers, jets, bergs, fuel depots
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
	_reset_game(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_reset_game(true)
	_fire()
	for _i in 20:
		_step_game(0.016)
	assert(slices.size() > 10, "river canyon slices missing")
	assert(dist_scrolled > 0.0, "canyon failed to scroll")
	print("SMOKE_OK raid score=%d fuel=%.1f slices=%d entities=%d" % [score, fuel, slices.size(), entities.size()])
	get_tree().quit(0)

func _reset_game(start_now: bool) -> void:
	state = State.PLAYING if start_now else State.READY
	score = 0
	lives = 3
	sector = 1
	fuel = 100.0
	dist_scrolled = 0.0
	next_bridge_dist = SECTOR_LEN
	_reset_sector_flight(false)

func _reset_sector_flight(keep_score: bool) -> void:
	if not keep_score:
		dist_scrolled = 0.0
		next_bridge_dist = SECTOR_LEN
	else:
		dist_scrolled = maxf(0.0, float(sector - 1) * SECTOR_LEN)
		next_bridge_dist = float(sector) * SECTOR_LEN
	px = WORLD_W * 0.5
	bank = 0.0
	speed = 195.0
	fuel = 100.0
	fire_cd = 0.0
	bridge_spawned_for_sector = false
	island_slices_left = 0
	cur_left = 180.0
	cur_right = WORLD_W - 180.0
	target_left = cur_left
	target_right = cur_right
	bullets.clear()
	entities.clear()
	particles.clear()
	floaters.clear()
	slices.clear()
	# Pre-fill visible river canyon from bottom to above top
	var y: float = 640.0
	while y >= -120.0:
		slices.append({
			"y": y, "left": cur_left, "right": cur_right,
			"island_l": 0.0, "island_r": 0.0,
			"is_bridge": false, "bridge_alive": false,
		})
		y -= SLICE_H

func _spawn_particles(pos: Vector2, col: Color, count: int = 12, spd: float = 180.0) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(spd * 0.3, spd)
		particles.append({
			"pos": pos, "vel": Vector2(cos(a), sin(a)) * s,
			"col": col, "life": _rng.randf_range(0.25, 0.65), "max_life": 0.65,
			"r": _rng.randf_range(2.2, 5.2),
		})

func _add_score(pts: int, pos: Vector2) -> void:
	var prev_10k: int = score / 5000
	score += pts
	if score / 5000 > prev_10k and lives < 5:
		lives += 1
		sfx.play_win()
		floaters.append({"pos": Vector2(px, py - 24.0), "text": "1UP!", "col": Color(0.42, 1.0, 0.72), "life": 1.1})
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	floaters.append({"pos": pos, "text": "+%d" % pts, "col": Color(1.0, 0.90, 0.35), "life": 0.75})

func _fire() -> void:
	if fire_cd > 0.0 or bullets.size() >= 3:
		return
	fire_cd = 0.16
	bullets.append({"pos": Vector2(px, py - 22.0), "vy": -620.0})
	sfx.play_laser()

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
					_fire()
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]:
			if state == State.READY or state == State.GAME_OVER:
				_reset_game(true)
			elif state == State.PLAYING:
				_fire()
		elif event.button_index == JOY_BUTTON_BACK:
			_reset_game(true)

func _generate_next_slice(new_y: float) -> void:
	var remaining_to_bridge: float = next_bridge_dist - dist_scrolled
	var is_bridge_zone: bool = remaining_to_bridge < 260.0 and not bridge_spawned_for_sector

	if is_bridge_zone:
		island_slices_left = 0
		target_left = 290.0
		target_right = WORLD_W - 290.0
	else:
		if absf(cur_left - target_left) < 10.0 and absf(cur_right - target_right) < 10.0:
			var min_w: float = maxf(210.0, 340.0 - float(sector) * 18.0)
			var w: float = _rng.randf_range(min_w, 580.0)
			var cx: float = _rng.randf_range(70.0 + w * 0.5, WORLD_W - 70.0 - w * 0.5)
			target_left = cx - w * 0.5
			target_right = cx + w * 0.5
		# Start a mid-river ice island when canyon is wide enough
		if island_slices_left <= 0 and (cur_right - cur_left) > 430.0 and remaining_to_bridge > 420.0 and _rng.randf() < 0.045:
			island_slices_left = _rng.randi_range(12, 24)
			island_center = (cur_left + cur_right) * 0.5 + _rng.randf_range(-35.0, 35.0)
			island_half_w = 18.0

	cur_left = move_toward(cur_left, target_left, 16.0)
	cur_right = move_toward(cur_right, target_right, 16.0)

	var il: float = 0.0
	var ir: float = 0.0
	if island_slices_left > 0:
		island_slices_left -= 1
		var target_hw: float = 55.0 if island_slices_left > 4 else 0.0
		island_half_w = move_toward(island_half_w, target_hw, 12.0)
		if island_half_w > 12.0:
			il = maxf(cur_left + 95.0, island_center - island_half_w)
			ir = minf(cur_right - 95.0, island_center + island_half_w)
			if ir - il < 20.0:
				il = 0.0; ir = 0.0

	var make_bridge: bool = false
	if remaining_to_bridge <= 0.0 and not bridge_spawned_for_sector:
		make_bridge = true
		bridge_spawned_for_sector = true
		cur_left = 290.0; cur_right = WORLD_W - 290.0
		il = 0.0; ir = 0.0

	slices.append({
		"y": new_y, "left": cur_left, "right": cur_right,
		"island_l": il, "island_r": ir,
		"is_bridge": make_bridge, "bridge_alive": make_bridge,
	})

	if make_bridge:
		return

	# Spawn fuel depots and enemies in navigable water channel
	var spawn_x: float = _pick_channel_x(cur_left, cur_right, il, ir)
	if spawn_x < 0.0:
		return
	var roll: float = _rng.randf()
	# Always make sure fuel appears frequently enough!
	var fuel_bias: float = 0.11 if fuel < 48.0 else 0.065
	if roll < fuel_bias:
		entities.append({
			"kind": "fuel", "pos": Vector2(spawn_x, new_y), "vx": 0.0,
			"w": 36.0, "h": 46.0, "hp": 1, "pts": 80,
		})
	elif roll < fuel_bias + 0.06 + minf(0.08, float(sector) * 0.012):
		var eroll: float = _rng.randf()
		var dir: float = 1.0 if _rng.randf() < 0.5 else -1.0
		if eroll < 0.36:
			entities.append({
				"kind": "tanker", "pos": Vector2(spawn_x, new_y),
				"vx": dir * (58.0 + float(sector) * 10.0), "w": 52.0, "h": 22.0, "hp": 1, "pts": 30,
			})
		elif eroll < 0.68:
			entities.append({
				"kind": "chopper", "pos": Vector2(spawn_x, new_y),
				"vx": dir * (105.0 + float(sector) * 14.0), "w": 38.0, "h": 24.0, "hp": 1, "pts": 60,
			})
		elif eroll < 0.86:
			entities.append({
				"kind": "berg", "pos": Vector2(spawn_x, new_y),
				"vx": 0.0, "w": 42.0, "h": 34.0, "hp": 2, "pts": 50,
			})
		else:
			# Fast jet swooping straight across the whole canyon!
			var jx: float = 10.0 if dir > 0.0 else WORLD_W - 10.0
			entities.append({
				"kind": "jet", "pos": Vector2(jx, new_y),
				"vx": dir * (250.0 + float(sector) * 20.0), "w": 40.0, "h": 20.0, "hp": 1, "pts": 100,
			})

func _pick_channel_x(l: float, r: float, il: float, ir: float) -> float:
	if ir > il:
		var use_left: bool = _rng.randf() < 0.5
		if use_left and il - l > 75.0:
			return _rng.randf_range(l + 38.0, il - 38.0)
		elif r - ir > 75.0:
			return _rng.randf_range(ir + 38.0, r - 38.0)
		return -1.0
	if r - l < 90.0:
		return -1.0
	return _rng.randf_range(l + 44.0, r - 44.0)

func _slice_at_y(target_y: float) -> Dictionary:
	var best_s: Dictionary = {}
	var best_d: float = 1e9
	for s in slices:
		var d: float = absf(float(s["y"]) - target_y)
		if d < best_d:
			best_d = d
			best_s = s
	return best_s

func _kill_player(reason: String) -> void:
	if state != State.PLAYING:
		return
	state = State.DYING
	dying_t = 1.35
	shake = 12.0
	sfx.play_explosion()
	_spawn_particles(Vector2(px, py), Color(1.0, 0.58, 0.22), 28, 250.0)
	_spawn_particles(Vector2(px, py), Color(0.55, 0.94, 1.0), 16, 190.0)
	floaters.append({"pos": Vector2(px - 40.0, py - 24.0), "text": reason, "col": Color(1.0, 0.42, 0.36), "life": 1.2})

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	flash_t = maxf(0.0, flash_t - dt)
	_step_particles(dt)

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
				_reset_sector_flight(true)
	queue_redraw()

func _step_particles(dt: float) -> void:
	var i: int = particles.size() - 1
	while i >= 0:
		particles[i]["life"] = float(particles[i]["life"]) - dt
		if float(particles[i]["life"]) <= 0.0:
			particles.remove_at(i)
		else:
			var p: Vector2 = particles[i]["pos"]
			var v: Vector2 = particles[i]["vel"]
			particles[i]["pos"] = p + v * dt
			particles[i]["vel"] = v * 0.94
		i -= 1
	var fi: int = floaters.size() - 1
	while fi >= 0:
		floaters[fi]["life"] = float(floaters[fi]["life"]) - dt
		if float(floaters[fi]["life"]) <= 0.0:
			floaters.remove_at(fi)
		else:
			var fp: Vector2 = floaters[fi]["pos"]
			fp.y -= dt * 42.0
			floaters[fi]["pos"] = fp
		fi -= 1

func _step_game(dt: float) -> void:
	fire_cd = maxf(0.0, fire_cd - dt)
	var move_x: float = 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		move_x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		move_x += 1.0
	var axis_x: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	if absf(axis_x) > 0.25:
		move_x = clampf(move_x + axis_x, -1.0, 1.0)

	var throttle: float = 0.0
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP):
		throttle += 1.0
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN):
		throttle -= 1.0
	if Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_Z) or Input.is_joy_button_pressed(0, JOY_BUTTON_A):
		_fire()

	var base_spd: float = 195.0 + float(sector - 1) * 18.0
	var target_spd: float = base_spd * (1.65 if throttle > 0.0 else (0.58 if throttle < 0.0 else 1.0))
	speed = lerpf(speed, target_spd, minf(1.0, dt * 8.0))
	px = clampf(px + move_x * 290.0 * dt, 30.0, WORLD_W - 30.0)
	bank = lerpf(bank, move_x, minf(1.0, dt * 12.0))

	# Scroll canyon & generate new slices at top
	var dy: float = speed * dt
	dist_scrolled += dy
	var min_y: float = 1e9
	for s in slices:
		s["y"] = float(s["y"]) + dy
		if float(s["y"]) < min_y:
			min_y = float(s["y"])
	var si: int = slices.size() - 1
	while si >= 0:
		if float(slices[si]["y"]) > 700.0:
			slices.remove_at(si)
		si -= 1
	while min_y > -100.0:
		min_y -= SLICE_H
		_generate_next_slice(min_y)

	# Fuel consumption + low-fuel warning beep
	fuel = maxf(0.0, fuel - (5.6 + (1.8 if throttle > 0.0 else 0.0)) * dt)
	if fuel <= 0.0:
		_kill_player("OUT OF FUEL!")
		return
	if fuel < 25.0:
		fuel_beep_t -= dt
		if fuel_beep_t <= 0.0:
			fuel_beep_t = 0.42
			sfx.play_click(1.6)

	# Check player collision against riverbanks, island, and unbroken bridges
	var ps: Dictionary = _slice_at_y(py)
	if not ps.is_empty():
		var pl: float = float(ps["left"])
		var pr: float = float(ps["right"])
		var il: float = float(ps["island_l"])
		var ir: float = float(ps["island_r"])
		if px - 14.0 < pl or px + 14.0 > pr:
			_kill_player("CANYON WALL!")
			return
		if ir > il and px + 12.0 > il and px - 12.0 < ir:
			_kill_player("ICE ISLAND!")
			return
		if bool(ps["bridge_alive"]) and absf(float(ps["y"]) - py) < 20.0:
			_kill_player("ICE BRIDGE!")
			return

	# Move bullets & check hits on bridges, canyon walls, and entities
	var bi: int = bullets.size() - 1
	while bi >= 0:
		var bp: Vector2 = bullets[bi]["pos"]
		bp.y += float(bullets[bi]["vy"]) * dt
		bullets[bi]["pos"] = bp
		var remove_b: bool = bp.y < -20.0
		if not remove_b:
			var bs: Dictionary = _slice_at_y(bp.y)
			if not bs.is_empty():
				if bool(bs["bridge_alive"]) and absf(float(bs["y"]) - bp.y) < 18.0:
					bs["bridge_alive"] = false
					remove_b = true
					sector += 1
					next_bridge_dist = dist_scrolled + SECTOR_LEN
					bridge_spawned_for_sector = false
					flash_t = 0.25
					shake = 10.0
					sfx.play_explosion()
					_spawn_particles(Vector2(WORLD_W * 0.5, float(bs["y"])), Color(1.0, 0.72, 0.25), 32, 260.0)
					_add_score(500, Vector2(WORLD_W * 0.5, float(bs["y"]) - 12.0))
					floaters.append({"pos": Vector2(WORLD_W * 0.5 - 55.0, float(bs["y"]) - 36.0), "text": "SECTOR %d!" % sector, "col": Color(0.45, 0.98, 1.0), "life": 1.3})
				elif bp.x < float(bs["left"]) or bp.x > float(bs["right"]) or (float(bs["island_r"]) > float(bs["island_l"]) and bp.x > float(bs["island_l"]) and bp.x < float(bs["island_r"])):
					remove_b = true
					_spawn_particles(bp, Color(0.70, 0.92, 1.0), 4, 90.0)
		if not remove_b:
			for ei in range(entities.size() - 1, -1, -1):
				var e: Dictionary = entities[ei]
				var ep: Vector2 = e["pos"]
				if absf(bp.x - ep.x) < float(e["w"]) * 0.55 and absf(bp.y - ep.y) < float(e["h"]) * 0.55:
					remove_b = true
					e["hp"] = int(e["hp"]) - 1
					if int(e["hp"]) <= 0:
						sfx.play_explosion()
						shake = maxf(shake, 4.5)
						_spawn_particles(ep, Color(1.0, 0.58, 0.24) if str(e["kind"]) != "berg" else Color(0.65, 0.96, 1.0), 14, 170.0)
						_add_score(int(e["pts"]), ep)
						entities.remove_at(ei)
					else:
						sfx.play_hit()
						_spawn_particles(ep, Color(0.75, 0.96, 1.0), 6, 110.0)
					break
		if remove_b:
			bullets.remove_at(bi)
		bi -= 1

	# Move entities, bounce tankers/choppers off canyon walls, check refuel / crash
	var refueling: bool = false
	var ei2: int = entities.size() - 1
	while ei2 >= 0:
		var e: Dictionary = entities[ei2]
		var ep: Vector2 = e["pos"]
		ep.y += dy
		ep.x += float(e["vx"]) * dt
		var kind: String = str(e["kind"])
		if kind == "tanker" or kind == "chopper":
			var es: Dictionary = _slice_at_y(ep.y)
			if not es.is_empty():
				var halfw: float = float(e["w"]) * 0.5 + 8.0
				if ep.x - halfw < float(es["left"]):
					ep.x = float(es["left"]) + halfw
					e["vx"] = absf(float(e["vx"]))
				elif ep.x + halfw > float(es["right"]):
					ep.x = float(es["right"]) - halfw
					e["vx"] = -absf(float(e["vx"]))
				elif float(es["island_r"]) > float(es["island_l"]):
					if ep.x + halfw > float(es["island_l"]) and ep.x - halfw < float(es["island_r"]):
						e["vx"] = -float(e["vx"])
						ep.x += float(e["vx"]) * dt * 2.0
		e["pos"] = ep

		# Player interaction
		if absf(px - ep.x) < float(e["w"]) * 0.5 + 12.0 and absf(py - ep.y) < float(e["h"]) * 0.5 + 14.0:
			if kind == "fuel":
				refueling = true
				fuel = minf(100.0, fuel + 48.0 * dt)
			else:
				_kill_player("CRASHED!")
				return

		if ep.y > 670.0 or ep.x < -80.0 or ep.x > WORLD_W + 80.0:
			entities.remove_at(ei2)
		ei2 -= 1

	if refueling:
		if int(elapsed * 14.0) % 2 == 0 and fuel < 99.0:
			sfx.play_score(0.85 + fuel * 0.008)
			_spawn_particles(Vector2(px, py + 8.0), Color(0.38, 0.98, 0.72), 2, 70.0)

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var ox: float = (vp.x - WORLD_W) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO

	# Deep arctic fjord water
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.03, 0.14, 0.28))
	if flash_t > 0.0:
		draw_rect(Rect2(Vector2.ZERO, vp), Color(0.75, 0.96, 1.0, flash_t * 1.4))

	# Subtle animated water shimmer lines
	var wave_off: float = fmod(dist_scrolled, 48.0)
	for wy in range(-1, 16):
		var ly: float = float(wy) * 48.0 + wave_off
		draw_line(Vector2(ox + 80.0, ly), Vector2(ox + WORLD_W - 80.0, ly), Color(0.20, 0.52, 0.78, 0.12), 2.0)

	# Draw snowy canyon walls, islands, and ice bridges
	for s in slices:
		var sy: float = float(s["y"]) + sh.y
		var l: float = float(s["left"])
		var r: float = float(s["right"])
		var il: float = float(s["island_l"])
		var ir: float = float(s["island_r"])
		# Left snowbank + glacier cliff edge
		draw_rect(Rect2(0.0, sy, ox + l + sh.x, SLICE_H + 1.5), Color(0.80, 0.90, 0.97))
		draw_rect(Rect2(ox + l - 10.0 + sh.x, sy, 10.0, SLICE_H + 1.5), Color(0.42, 0.68, 0.86))
		# Right snowbank + glacier cliff edge
		draw_rect(Rect2(ox + r + sh.x, sy, vp.x - (ox + r) + 40.0, SLICE_H + 1.5), Color(0.80, 0.90, 0.97))
		draw_rect(Rect2(ox + r + sh.x, sy, 10.0, SLICE_H + 1.5), Color(0.42, 0.68, 0.86))
		# Mid-river island
		if ir > il:
			draw_rect(Rect2(ox + il + sh.x, sy, ir - il, SLICE_H + 1.5), Color(0.76, 0.88, 0.96))
			draw_rect(Rect2(ox + il + sh.x, sy, 6.0, SLICE_H + 1.5), Color(0.42, 0.68, 0.86))
			draw_rect(Rect2(ox + ir - 6.0 + sh.x, sy, 6.0, SLICE_H + 1.5), Color(0.42, 0.68, 0.86))
		# Bridge road + span
		if bool(s["is_bridge"]):
			# Road approaches on both banks
			draw_rect(Rect2(0.0, sy - 6.0, ox + l + sh.x, 32.0), Color(0.24, 0.28, 0.36))
			draw_rect(Rect2(ox + r + sh.x, sy - 6.0, vp.x - (ox + r) + 40.0, 32.0), Color(0.24, 0.28, 0.36))
			if bool(s["bridge_alive"]):
				draw_rect(Rect2(ox + l + sh.x, sy - 6.0, r - l, 32.0), Color(0.95, 0.56, 0.20))
				draw_rect(Rect2(ox + l + sh.x, sy + 6.0, r - l, 6.0), Color(1.0, 0.92, 0.38))

	# Draw entities
	for e in entities:
		var p: Vector2 = (e["pos"] as Vector2) + Vector2(ox, 0.0) + sh
		var kind: String = str(e["kind"])
		match kind:
			"fuel":
				var r := Rect2(p.x - 18.0, p.y - 23.0, 36.0, 46.0)
				draw_rect(r, Color(0.95, 0.36, 0.28))
				draw_rect(Rect2(r.position.x, r.position.y + 11.0, 36.0, 12.0), Color(0.96, 0.96, 0.98))
				draw_rect(Rect2(r.position.x, r.position.y + 34.0, 36.0, 12.0), Color(0.96, 0.96, 0.98))
				draw_string(_font, Vector2(p.x - 12.0, p.y + 4.0), "FUEL", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.08, 0.14, 0.24))
			"tanker":
				draw_rect(Rect2(p.x - 26.0, p.y - 9.0, 52.0, 18.0), Color(0.86, 0.28, 0.30))
				draw_rect(Rect2(p.x - 12.0, p.y - 14.0, 20.0, 10.0), Color(0.92, 0.94, 0.98))
				draw_rect(Rect2(p.x - 22.0, p.y + 4.0, 44.0, 5.0), Color(0.16, 0.22, 0.32))
			"chopper":
				draw_circle(p, 11.0, Color(0.32, 0.88, 0.64))
				var spin: float = 18.0 * sin(elapsed * 32.0)
				draw_line(Vector2(p.x - spin, p.y - 12.0), Vector2(p.x + spin, p.y - 12.0), Color(0.95, 0.98, 1.0), 3.0)
				draw_line(Vector2(p.x - 14.0, p.y + 10.0), Vector2(p.x + 14.0, p.y + 10.0), Color(0.75, 0.85, 0.92), 2.0)
			"jet":
				var d: float = 1.0 if float(e["vx"]) >= 0.0 else -1.0
				draw_polygon(PackedVector2Array([
					Vector2(p.x + 20.0 * d, p.y),
					Vector2(p.x - 16.0 * d, p.y - 10.0),
					Vector2(p.x - 10.0 * d, p.y),
					Vector2(p.x - 16.0 * d, p.y + 10.0),
				]), PackedColorArray([Color(1.0, 0.78, 0.24)]))
			"berg":
				draw_polygon(PackedVector2Array([
					Vector2(p.x, p.y - 18.0), Vector2(p.x + 20.0, p.y + 4.0),
					Vector2(p.x + 12.0, p.y + 16.0), Vector2(p.x - 16.0, p.y + 14.0),
					Vector2(p.x - 20.0, p.y - 2.0),
				]), PackedColorArray([Color(0.68, 0.95, 1.0)]))

	# Bullets
	for b in bullets:
		var bp: Vector2 = (b["pos"] as Vector2) + Vector2(ox, 0.0) + sh
		draw_rect(Rect2(bp.x - 2.5, bp.y - 10.0, 5.0, 18.0), Color(0.45, 0.98, 1.0))

	# Player Pengy Arctic Jet-Biplane
	if state != State.DYING:
		var pp := Vector2(ox + px, py) + sh
		var wing_w: float = 24.0 - absf(bank) * 5.0
		# Thruster flame
		var flen: float = 8.0 + (speed / 35.0) + sin(elapsed * 40.0) * 3.0
		draw_polygon(PackedVector2Array([
			Vector2(pp.x - 4.0, pp.y + 16.0), Vector2(pp.x + 4.0, pp.y + 16.0),
			Vector2(pp.x, pp.y + 16.0 + flen),
		]), PackedColorArray([Color(0.45, 0.94, 1.0)]))
		# Wings
		draw_polygon(PackedVector2Array([
			Vector2(pp.x, pp.y - 18.0), Vector2(pp.x + wing_w, pp.y + 8.0),
			Vector2(pp.x + wing_w, pp.y + 14.0), Vector2(pp.x, pp.y + 8.0),
			Vector2(pp.x - wing_w, pp.y + 14.0), Vector2(pp.x - wing_w, pp.y + 8.0),
		]), PackedColorArray([Color(0.95, 0.97, 1.0)]))
		# Fuselage & penguin pilot cockpit
		draw_rect(Rect2(pp.x - 6.0, pp.y - 20.0, 12.0, 34.0), Color(0.14, 0.22, 0.34))
		draw_circle(Vector2(pp.x, pp.y - 4.0), 5.5, Color(0.32, 0.88, 1.0))
		draw_circle(Vector2(pp.x, pp.y - 6.0), 2.5, Color(1.0, 0.62, 0.16))

	# Particles & floaters
	for pt in particles:
		var col: Color = pt["col"]
		col.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle((pt["pos"] as Vector2) + Vector2(ox, 0.0) + sh, float(pt["r"]), col)
	for fl in floaters:
		draw_string(_font, (fl["pos"] as Vector2) + Vector2(ox, 0.0), str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, fl["col"])

	# Classic Atari bottom cockpit dashboard HUD
	var hy: float = vp.y - HUD_H
	draw_rect(Rect2(0.0, hy, vp.x, HUD_H), Color(0.08, 0.10, 0.16))
	draw_line(Vector2(0.0, hy), Vector2(vp.x, hy), Color(0.45, 0.85, 1.0), 2.5)
	draw_string(_font, Vector2(ox + 20.0, hy + 28.0), "SCORE %06d   BEST %06d" % [score, best], HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1.0, 0.92, 0.38))
	draw_string(_font, Vector2(ox + 20.0, hy + 56.0), "SECTOR %d   LIVES %d" % [sector, lives], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.76, 0.92, 1.0))

	# Classic needle Fuel Gauge on right side of HUD
	var gx: float = ox + WORLD_W - 290.0
	var gw: float = 250.0
	draw_rect(Rect2(gx, hy + 18.0, gw, 38.0), Color(0.04, 0.06, 0.10))
	draw_rect(Rect2(gx, hy + 18.0, gw, 38.0), Color(0.85, 0.88, 0.92), false, 2.0)
	var fcol: Color = Color(1.0, 0.28, 0.26) if (fuel < 25.0 and int(elapsed * 8.0) % 2 == 0) else Color(0.98, 0.84, 0.28)
	draw_string(_font, Vector2(gx + 8.0, hy + 43.0), "E", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1.0, 0.36, 0.30))
	draw_string(_font, Vector2(gx + gw * 0.46, hy + 43.0), "1/2", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.75, 0.84, 0.92))
	draw_string(_font, Vector2(gx + gw - 20.0, hy + 43.0), "F", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.40, 0.98, 0.65))
	var nx: float = gx + 28.0 + (gw - 56.0) * (fuel / 100.0)
	draw_rect(Rect2(nx - 4.0, hy + 22.0, 8.0, 30.0), fcol)

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, hy - 10.0), remix_notice, 12, Color(0.55, 0.96, 0.78))
	if state == State.READY:
		_draw_overlay(vp, "GLACIER RAID", "Bank through the icy fjord · Blast bridges & polar tankers\nFly slowly over FUEL depots to refuel!\nArrows/WASD: Fly · Space/A: Fire · G: Remix in Godot")
	elif state == State.GAME_OVER:
		_draw_overlay(vp, "MISSION OVER", "Score %d (Best %d) · Reached Sector %d\nPress Space / Enter / A to fly again · G: Remix in Godot" % [score, best, sector])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.66))
	var r := Rect2(vp.x * 0.5 - 270.0, vp.y * 0.30, 540.0, 152.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.88, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
