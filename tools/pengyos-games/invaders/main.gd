extends Node2D
## Thaw Invaders — Multi-wave polar arcade shooter (Godot 4.8).
## Destructible ice shields, 3 enemy tiers + bonus UFO, Spread/Rapid/Repair power-ups.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "invaders"
const FIELD_W := 920.0
const FIELD_H := 640.0

enum State { PLAYING, PAUSED, OVER }

var sfx: Node
var state: int = State.PLAYING
var score: int = 0
var best: int = 0
var wave: int = 1
var lives: int = 3

var player_x: float = 460.0
var player_invuln: float = 0.0
var fire_cd: float = 0.0
var spread_timer: float = 0.0
var rapid_timer: float = 0.0

var enemies: Array[Dictionary] = []
var enemy_dir: float = 1.0
var enemy_fire_cd: float = 0.9
var ufo: Dictionary = {}
var ufo_cd: float = 11.0

var shields: Array[Dictionary] = []
var bullets: Array[Dictionary] = []
var powerups: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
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
	for _i in 65:
		stars.append({"x": _rng.randf() * FIELD_W, "y": _rng.randf() * FIELD_H, "spd": _rng.randf_range(12.0, 48.0), "r": _rng.randf_range(1.0, 2.2)})
	_reset_game()
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_fire_player()
	for _i in 30:
		_step(1.0 / 60.0)
	assert(enemies.size() > 0, "enemies not spawned")
	assert(shields.size() > 0, "shields not built")
	print("SMOKE_OK invaders wave=%d enemies=%d shields=%d" % [wave, enemies.size(), shields.size()])
	get_tree().quit(0)

func _reset_game() -> void:
	score = 0
	wave = 1
	lives = 3
	player_x = FIELD_W * 0.5
	player_invuln = 0.0
	spread_timer = 0.0
	rapid_timer = 0.0
	bullets.clear()
	powerups.clear()
	particles.clear()
	popups.clear()
	ufo.clear()
	ufo_cd = 10.0
	state = State.PLAYING
	_build_shields()
	_spawn_wave()

func _build_shields() -> void:
	shields.clear()
	var count := 4
	for i in count:
		var cx := 155.0 + i * 204.0
		var cy := FIELD_H - 122.0
		var blocks: Array[Vector2i] = []
		for r in 4:
			for c in 8:
				if r == 0 and (c == 0 or c == 7):
					continue
				if r == 3 and (c >= 2 and c <= 5):
					continue
				blocks.append(Vector2i(c, r))
		shields.append({"origin": Vector2(cx - 40.0, cy), "cell": 10.0, "blocks": blocks})

func _spawn_wave() -> void:
	enemies.clear()
	enemy_dir = 1.0
	var cols := 10
	var rows := 5
	for r in rows:
		var tier := 2 if r == 0 else (1 if r <= 2 else 0)
		var pts := 30 if tier == 2 else (20 if tier == 1 else 10)
		for c in cols:
			enemies.append({
				"pos": Vector2(130.0 + c * 68.0, 96.0 + r * 48.0),
				"tier": tier,
				"pts": pts,
				"phase": float(c) * 0.4 + float(r),
			})

func _fire_player() -> void:
	if fire_cd > 0.0 or state != State.PLAYING:
		return
	fire_cd = 0.14 if rapid_timer > 0.0 else 0.28
	sfx.play_laser()
	var base := Vector2(player_x, FIELD_H - 66.0)
	if spread_timer > 0.0:
		for vx in [-130.0, 0.0, 130.0]:
			bullets.append({"pos": base, "vel": Vector2(vx, -560.0), "enemy": false})
	else:
		bullets.append({"pos": base, "vel": Vector2(0.0, -580.0), "enemy": false})

func _explode(pos: Vector2, col: Color, n: int = 14) -> void:
	for _i in n:
		var a := _rng.randf_range(0.0, TAU)
		var s := _rng.randf_range(60.0, 240.0)
		particles.append({"pos": pos, "vel": Vector2(cos(a), sin(a)) * s, "r": _rng.randf_range(2.0, 5.0), "life": 0.5, "max_life": 0.5, "col": col})

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_P, KEY_ESCAPE:
				if state == State.PLAYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.PLAYING
			KEY_R, KEY_F2:
				_reset_game()
			KEY_SPACE:
				if state == State.OVER: _reset_game()
				else: _fire_player()
			KEY_M:
				sfx.muted = not sfx.muted
			KEY_F11:
				Shell.toggle_fullscreen()
			KEY_G:
				if state != State.PLAYING:
					remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
					remix_timer = 4.0
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_RIGHT_SHOULDER:
				if state == State.OVER: _reset_game()
				else: _fire_player()
			JOY_BUTTON_START:
				if state == State.PLAYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.PLAYING
				elif state == State.OVER: _reset_game()
			JOY_BUTTON_BACK:
				_reset_game()

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	if remix_timer > 0.0: remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 32.0)

	for s in stars:
		s["y"] += s["spd"] * dt
		if s["y"] > FIELD_H:
			s["y"] = 0.0
			s["x"] = _rng.randf() * FIELD_W

	var i := particles.size() - 1
	while i >= 0:
		particles[i]["life"] -= dt
		if particles[i]["life"] <= 0.0: particles.remove_at(i)
		else: particles[i]["pos"] += particles[i]["vel"] * dt
		i -= 1
	i = popups.size() - 1
	while i >= 0:
		popups[i]["life"] -= dt
		if popups[i]["life"] <= 0.0: popups.remove_at(i)
		else: popups[i]["pos"].y -= 42.0 * dt
		i -= 1

	if state != State.PLAYING:
		return

	fire_cd = maxf(0.0, fire_cd - dt)
	player_invuln = maxf(0.0, player_invuln - dt)
	spread_timer = maxf(0.0, spread_timer - dt)
	rapid_timer = maxf(0.0, rapid_timer - dt)

	# Smooth keyboard + gamepad movement
	var move := 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		move -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		move += 1.0
	var axis := Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	if absf(axis) > 0.2:
		move += axis
	player_x = clampf(player_x + clampf(move, -1.0, 1.0) * 390.0 * dt, 38.0, FIELD_W - 38.0)

	if Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_A):
		_fire_player()

	# Formation motion (accelerates as fewer enemies remain)
	var ratio := 1.0 - float(enemies.size()) / 50.0
	var e_spd := (56.0 + float(wave - 1) * 16.0) * (1.0 + ratio * 2.1)
	var hit_edge := false
	for e in enemies:
		e["pos"].x += enemy_dir * e_spd * dt
		if (enemy_dir > 0.0 and e["pos"].x > FIELD_W - 42.0) or (enemy_dir < 0.0 and e["pos"].x < 42.0):
			hit_edge = true
	if hit_edge:
		enemy_dir = -enemy_dir
		for e in enemies:
			e["pos"].y += 20.0
			if e["pos"].y >= FIELD_H - 135.0:
				_game_over()
				return

	# Enemy firing
	enemy_fire_cd -= dt
	if enemy_fire_cd <= 0.0 and enemies.size() > 0:
		enemy_fire_cd = maxf(0.32, 1.05 - float(wave) * 0.08)
		var shooter := enemies[_rng.randi_range(0, enemies.size() - 1)]
		bullets.append({"pos": shooter["pos"] + Vector2(0, 16), "vel": Vector2(0, 270.0 + float(wave) * 18.0), "enemy": true})

	# Bonus UFO
	if ufo.is_empty():
		ufo_cd -= dt
		if ufo_cd <= 0.0:
			var from_left := _rng.randf() > 0.5
			ufo = {"pos": Vector2(-30.0 if from_left else FIELD_W + 30.0, 56.0), "vx": 165.0 if from_left else -165.0}
			ufo_cd = _rng.randf_range(13.0, 20.0)
	else:
		ufo["pos"].x += ufo["vx"] * dt
		if ufo["pos"].x < -60.0 or ufo["pos"].x > FIELD_W + 60.0:
			ufo.clear()

	# Bullets
	i = bullets.size() - 1
	while i >= 0:
		var b := bullets[i]
		b["pos"] += b["vel"] * dt
		var remove: bool = float(b["pos"].y) < -10.0 or float(b["pos"].y) > FIELD_H + 10.0

		# Hit shields
		if not remove:
			for sh in shields:
				var cell: float = sh["cell"]
				var orig: Vector2 = sh["origin"]
				var blks: Array = sh["blocks"]
				for k in range(blks.size() - 1, -1, -1):
					var r := Rect2(orig + Vector2(blks[k].x, blks[k].y) * cell, Vector2(cell, cell))
					if r.grow(2.0).has_point(b["pos"]):
						blks.remove_at(k)
						_explode(b["pos"], Color(0.68, 0.92, 1.0), 5)
						remove = true
						break
				if remove:
					break

		# Player shot vs enemies / UFO
		if not remove and not b["enemy"]:
			if not ufo.is_empty() and b["pos"].distance_to(ufo["pos"]) < 26.0:
				score += 150
				_explode(ufo["pos"], Color(1.0, 0.84, 0.30), 22)
				popups.append({"pos": ufo["pos"], "text": "+150 UFO!", "life": 0.9, "max_life": 0.9})
				sfx.play_explosion()
				shake = 7.0
				_maybe_drop_powerup(ufo["pos"], 1.0)
				ufo.clear()
				remove = true
			if not remove:
				for k in range(enemies.size() - 1, -1, -1):
					var e := enemies[k]
					if absf(b["pos"].x - e["pos"].x) < 20.0 and absf(b["pos"].y - e["pos"].y) < 15.0:
						score += int(e["pts"])
						_explode(e["pos"], _tier_color(e["tier"]), 12)
						sfx.play_hit()
						_maybe_drop_powerup(e["pos"], 0.09)
						enemies.remove_at(k)
						remove = true
						break
		elif not remove and b["enemy"] and player_invuln <= 0.0:
			if absf(b["pos"].x - player_x) < 22.0 and absf(b["pos"].y - (FIELD_H - 52.0)) < 16.0:
				remove = true
				lives -= 1
				player_invuln = 1.6
				shake = 10.0
				_explode(Vector2(player_x, FIELD_H - 52.0), Color(0.98, 0.45, 0.35), 24)
				sfx.play_explosion()
				if lives <= 0:
					_game_over()
					return

		if remove:
			bullets.remove_at(i)
		i -= 1

	# Powerups
	i = powerups.size() - 1
	while i >= 0:
		var pu := powerups[i]
		pu["pos"].y += 125.0 * dt
		if pu["pos"].distance_to(Vector2(player_x, FIELD_H - 52.0)) < 28.0:
			sfx.play_powerup()
			match pu["kind"]:
				"spread":
					spread_timer = 9.0
					popups.append({"pos": pu["pos"], "text": "SPREAD SHOT!", "life": 1.0, "max_life": 1.0})
				"rapid":
					rapid_timer = 9.0
					popups.append({"pos": pu["pos"], "text": "RAPID LASER!", "life": 1.0, "max_life": 1.0})
				_:
					_build_shields()
					lives = mini(lives + 1, 5)
					popups.append({"pos": pu["pos"], "text": "ICE SHIELDS +1!", "life": 1.0, "max_life": 1.0})
			powerups.remove_at(i)
		elif pu["pos"].y > FIELD_H + 20.0:
			powerups.remove_at(i)
		i -= 1

	if score > best:
		best = score
		Shell.save_best(SLUG, best)

	if enemies.is_empty():
		wave += 1
		sfx.play_win()
		popups.append({"pos": Vector2(FIELD_W * 0.5, FIELD_H * 0.42), "text": "WAVE %d" % wave, "life": 1.2, "max_life": 1.2})
		_spawn_wave()

func _maybe_drop_powerup(pos: Vector2, chance: float) -> void:
	if _rng.randf() > chance:
		return
	var kinds := ["spread", "rapid", "shield"]
	powerups.append({"pos": pos, "kind": kinds[_rng.randi_range(0, kinds.size() - 1)]})

func _game_over() -> void:
	state = State.OVER
	sfx.play_lose()
	if score > best:
		best = score
		Shell.save_best(SLUG, best)

func _tier_color(tier: int) -> Color:
	match tier:
		2: return Color(0.98, 0.42, 0.36)
		1: return Color(0.98, 0.72, 0.24)
		_: return Color(0.36, 0.92, 0.72)

func _draw() -> void:
	var vp := get_viewport_rect().size
	var sc := minf(vp.x / FIELD_W, vp.y / FIELD_H)
	var ox := (vp.x - FIELD_W * sc) * 0.5
	var oy := (vp.y - FIELD_H * sc) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.018, 0.035, 0.082))
	draw_set_transform(Vector2(ox, oy) + sh, 0.0, Vector2(sc, sc))

	draw_rect(Rect2(0, 0, FIELD_W, FIELD_H), Color(0.025, 0.047, 0.105))
	for s in stars:
		draw_circle(Vector2(s["x"], s["y"]), s["r"], Color(0.85, 0.94, 1.0, 0.48))

	# Shields
	for sh_obj in shields:
		var cell: float = sh_obj["cell"]
		var orig: Vector2 = sh_obj["origin"]
		for blk in sh_obj["blocks"]:
			var r := Rect2(orig + Vector2(blk.x, blk.y) * cell, Vector2(cell - 1.0, cell - 1.0))
			draw_rect(r, Color(0.55, 0.88, 0.98))

	# UFO
	if not ufo.is_empty():
		var p: Vector2 = ufo["pos"]
		draw_colored_polygon(PackedVector2Array([p + Vector2(-24, 4), p + Vector2(-12, -10), p + Vector2(12, -10), p + Vector2(24, 4), p + Vector2(14, 10), p + Vector2(-14, 10)]), Color(1.0, 0.78, 0.22))
		draw_circle(p + Vector2(0, -4), 6.0, Color(0.35, 0.95, 1.0))

	# Enemies
	for e in enemies:
		var p: Vector2 = e["pos"]
		var c := _tier_color(e["tier"])
		var bob := sin(elapsed * 7.0 + e["phase"]) * 3.0
		draw_rect(Rect2(p + Vector2(-15, -10 + bob), Vector2(30, 20)), c)
		draw_rect(Rect2(p + Vector2(-9, -4 + bob), Vector2(6, 5)), Color(0.04, 0.08, 0.16))
		draw_rect(Rect2(p + Vector2(3, -4 + bob), Vector2(6, 5)), Color(0.04, 0.08, 0.16))
		draw_line(p + Vector2(-12, 10 + bob), p + Vector2(-16, 15 - bob), c, 3.0)
		draw_line(p + Vector2(12, 10 + bob), p + Vector2(16, 15 - bob), c, 3.0)

	# Powerups
	for pu in powerups:
		var p: Vector2 = pu["pos"]
		var col := Color(0.35, 0.92, 1.0) if pu["kind"] == "spread" else (Color(1.0, 0.82, 0.25) if pu["kind"] == "rapid" else Color(0.38, 0.96, 0.62))
		draw_circle(p, 11.0, col)
		draw_circle(p, 7.0, Color(0.05, 0.10, 0.18))
		var ch := "S" if pu["kind"] == "spread" else ("R" if pu["kind"] == "rapid" else "+")
		draw_string(_font, p + Vector2(-4, 5), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)

	# Player ship
	if state != State.OVER and (player_invuln <= 0.0 or fmod(elapsed, 0.14) > 0.07):
		var px := Vector2(player_x, FIELD_H - 50.0)
		draw_colored_polygon(PackedVector2Array([px + Vector2(0, -18), px + Vector2(22, 12), px + Vector2(8, 8), px + Vector2(-8, 8), px + Vector2(-22, 12)]), Color(0.75, 0.94, 1.0))
		draw_circle(px + Vector2(0, -2), 5.0, Color(0.96, 0.60, 0.18))

	# Bullets
	for b in bullets:
		var col := Color(1.0, 0.36, 0.42) if b["enemy"] else Color(0.45, 0.96, 1.0)
		draw_rect(Rect2(b["pos"] - Vector2(2.5, 8.0), Vector2(5.0, 16.0)), col)

	for pt in particles:
		var a := clampf(pt["life"] / pt["max_life"], 0.0, 1.0)
		var c: Color = pt["col"]; c.a = a
		draw_circle(pt["pos"], pt["r"] * a, c)
	for pp in popups:
		var a := clampf(pp["life"] / pp["max_life"], 0.0, 1.0)
		_draw_centered(pp["pos"], pp["text"], 18, Color(0.85, 0.98, 1.0, a))

	# HUD
	draw_string(_font, Vector2(18, 28), "SCORE %d   BEST %d   WAVE %d" % [score, best, wave], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	var buffs := ""
	if spread_timer > 0.0: buffs += " [SPREAD %.0fs]" % spread_timer
	if rapid_timer > 0.0: buffs += " [RAPID %.0fs]" % rapid_timer
	draw_string(_font, Vector2(FIELD_W - 260, 28), "LIVES %d%s" % [lives, buffs], HORIZONTAL_ALIGNMENT_RIGHT, 242.0, 15, Color(0.72, 0.94, 1.0))
	draw_line(Vector2(0, FIELD_H - 22), Vector2(FIELD_W, FIELD_H - 22), Color(0.32, 0.68, 0.88, 0.35), 2.0)

	if remix_timer > 0.0:
		_draw_centered(Vector2(FIELD_W * 0.5, FIELD_H - 8.0), remix_notice, 12, Color(0.55, 0.96, 0.78))

	if state == State.PAUSED:
		_draw_overlay("PAUSED", "Esc / Start to resume · R: Restart · G: Remix in Godot")
	elif state == State.OVER:
		_draw_overlay("ICE MELTED!", "Score %d · Best %d · Wave %d\nSpace / A to play again · G: Remix in Godot" % [score, best, wave])

func _draw_centered(pos: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var w := _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos.x - w * 0.5, pos.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(title: String, sub: String) -> void:
	draw_rect(Rect2(0, 0, FIELD_W, FIELD_H), Color(0.01, 0.03, 0.07, 0.65))
	var r := Rect2(FIELD_W * 0.5 - 250, FIELD_H * 0.36, 500, 122)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.85, 0.98, 0.75), false, 2.0)
	_draw_centered(Vector2(FIELD_W * 0.5, r.position.y + 42), title, 28, Color.WHITE)
	_draw_centered(Vector2(FIELD_W * 0.5, r.position.y + 76), sub, 14, Color(0.84, 0.94, 1.0))
