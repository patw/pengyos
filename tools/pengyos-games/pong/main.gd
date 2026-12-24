extends Node2D
## Penguin Pong — Neon-Ice 1P AI or 2P Local Pong (Godot 4.8).
## 1P: W/S or Up/Down or Gamepad | 2P (press T): W/S vs Up/Down (or Gamepad 0 vs 1).
## 1/2/3: AI Difficulty | Space: serve/restart | P/Esc: pause | G: Remix in Godot.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "pong"
const W := 960.0
const H := 580.0
const WIN_SCORE := 11
const PADDLE_W := 16.0
const PADDLE_BASE_H := 104.0
const PUCK_R := 10.0

enum State { PLAYING, PAUSED, OVER }

var sfx: Node
var state: int = State.PLAYING
var two_player: bool = false
var ai_level: int = 1 # 0=Easy, 1=Medium, 2=Hard
var score_l: int = 0
var score_r: int = 0
var best_rally: int = 0
var rally: int = 0

var pad_l: float = H * 0.5
var pad_r: float = H * 0.5
var pad_l_v: float = 0.0
var pad_r_v: float = 0.0
var pad_l_h: float = PADDLE_BASE_H
var pad_r_h: float = PADDLE_BASE_H

var puck: Vector2 = Vector2(W * 0.5, H * 0.5)
var puck_v: Vector2 = Vector2(360.0, 120.0)
var serve_pause: float = 0.6
var trail: Array[Vector2] = []
var particles: Array[Dictionary] = []
var orb: Dictionary = {}
var orb_cd: float = 7.0
var shake: float = 0.0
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
	best_rally = Shell.load_best(SLUG, 0)
	_reset_match()
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	serve_pause = 0.0
	for _i in 30:
		_step(1.0 / 60.0)
	assert(puck.distance_to(Vector2(W * 0.5, H * 0.5)) > 1.0, "puck did not move")
	print("SMOKE_OK pong puck=(%.1f,%.1f) mode=%s" % [puck.x, puck.y, "2P" if two_player else "1P"])
	get_tree().quit(0)

func _reset_match() -> void:
	score_l = 0
	score_r = 0
	rally = 0
	pad_l = H * 0.5
	pad_r = H * 0.5
	pad_l_h = PADDLE_BASE_H
	pad_r_h = PADDLE_BASE_H
	particles.clear()
	orb.clear()
	orb_cd = 6.5
	state = State.PLAYING
	_serve(1 if _rng.randf() > 0.5 else -1)

func _serve(dir: int) -> void:
	puck = Vector2(W * 0.5, H * 0.5)
	var ang := _rng.randf_range(-0.42, 0.42)
	puck_v = Vector2(cos(ang) * float(dir), sin(ang)) * 390.0
	rally = 0
	trail.clear()
	serve_pause = 0.55

func _sparks(at: Vector2, col: Color, n: int = 12) -> void:
	for _i in n:
		var a := _rng.randf_range(0, TAU)
		particles.append({"pos": at, "vel": Vector2(cos(a), sin(a)) * _rng.randf_range(70, 240), "r": _rng.randf_range(2.0, 4.5), "life": 0.42, "max_life": 0.42, "col": col})

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_T: two_player = not two_player; _reset_match()
			KEY_1: ai_level = 0; two_player = false; _reset_match()
			KEY_2: ai_level = 1; two_player = false; _reset_match()
			KEY_3: ai_level = 2; two_player = false; _reset_match()
			KEY_P, KEY_ESCAPE:
				if state == State.PLAYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.PLAYING
			KEY_R, KEY_F2: _reset_match()
			KEY_SPACE:
				if state == State.OVER: _reset_match()
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G:
				if state != State.PLAYING:
					remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
					remix_timer = 4.0
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_START:
				if state == State.PLAYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.PLAYING
				elif state == State.OVER: _reset_match()
			JOY_BUTTON_A:
				if state == State.OVER: _reset_match()
			JOY_BUTTON_Y:
				two_player = not two_player; _reset_match()

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	if remix_timer > 0.0: remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	pad_l_h = lerpf(pad_l_h, PADDLE_BASE_H, dt * 0.25)
	pad_r_h = lerpf(pad_r_h, PADDLE_BASE_H, dt * 0.25)

	var i := particles.size() - 1
	while i >= 0:
		particles[i]["life"] -= dt
		if particles[i]["life"] <= 0.0: particles.remove_at(i)
		else: particles[i]["pos"] += particles[i]["vel"] * dt
		i -= 1

	if state != State.PLAYING:
		return

	# Left paddle (1P uses W/S or Up/Down + Pad 0; 2P uses W/S + Pad 0)
	var in_l := 0.0
	if Input.is_key_pressed(KEY_W) or (not two_player and Input.is_key_pressed(KEY_UP)) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP):
		in_l -= 1.0
	if Input.is_key_pressed(KEY_S) or (not two_player and Input.is_key_pressed(KEY_DOWN)) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN):
		in_l += 1.0
	var ay0 := Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	if absf(ay0) > 0.2: in_l += ay0
	var prev_l := pad_l
	pad_l = clampf(pad_l + clampf(in_l, -1.0, 1.0) * 480.0 * dt, pad_l_h * 0.5 + 16.0, H - pad_l_h * 0.5 - 16.0)
	pad_l_v = (pad_l - prev_l) / maxf(dt, 0.001)

	# Right paddle (2P or AI)
	var prev_r := pad_r
	if two_player:
		var in_r := 0.0
		if Input.is_key_pressed(KEY_UP) or Input.is_joy_button_pressed(1, JOY_BUTTON_DPAD_UP): in_r -= 1.0
		if Input.is_key_pressed(KEY_DOWN) or Input.is_joy_button_pressed(1, JOY_BUTTON_DPAD_DOWN): in_r += 1.0
		var ay1 := Input.get_joy_axis(1, JOY_AXIS_LEFT_Y)
		if absf(ay1) > 0.2: in_r += ay1
		pad_r = clampf(pad_r + clampf(in_r, -1.0, 1.0) * 480.0 * dt, pad_r_h * 0.5 + 16.0, H - pad_r_h * 0.5 - 16.0)
	else:
		var ai_spd: float = [270.0, 390.0, 520.0][ai_level]
		var target_y := puck.y if puck_v.x > 0.0 else H * 0.5
		var diff := target_y - pad_r
		if absf(diff) > 10.0:
			pad_r += signf(diff) * minf(absf(diff), ai_spd * dt)
		pad_r = clampf(pad_r, pad_r_h * 0.5 + 16.0, H - pad_r_h * 0.5 - 16.0)
	pad_r_v = (pad_r - prev_r) / maxf(dt, 0.001)

	if serve_pause > 0.0:
		serve_pause = maxf(0.0, serve_pause - dt)
		return

	puck += puck_v * dt
	trail.append(puck)
	if trail.size() > 14:
		trail.remove_at(0)

	# Power-up orb in center zone
	if orb.is_empty():
		orb_cd -= dt
		if orb_cd <= 0.0:
			orb = {"pos": Vector2(_rng.randf_range(W * 0.35, W * 0.65), _rng.randf_range(110.0, H - 110.0)), "kind": "big" if _rng.randf() > 0.45 else "turbo"}
			orb_cd = _rng.randf_range(8.0, 14.0)
	elif puck.distance_to(orb["pos"]) < PUCK_R + 14.0:
		sfx.play_powerup()
		if orb["kind"] == "big":
			if puck_v.x > 0.0: pad_l_h = 152.0
			else: pad_r_h = 152.0
		else:
			puck_v *= 1.22
		_sparks(orb["pos"], Color(0.45, 1.0, 0.80), 16)
		orb.clear()

	# Top / bottom walls
	if puck.y - PUCK_R <= 16.0:
		puck.y = 16.0 + PUCK_R
		puck_v.y = absf(puck_v.y)
		sfx.play_bounce(0.85)
		_sparks(puck, Color(0.55, 0.88, 1.0), 6)
	elif puck.y + PUCK_R >= H - 16.0:
		puck.y = H - 16.0 - PUCK_R
		puck_v.y = -absf(puck_v.y)
		sfx.play_bounce(0.85)
		_sparks(puck, Color(0.55, 0.88, 1.0), 6)

	# Paddle hits
	var lx := 42.0
	var rx := W - 42.0
	if puck_v.x < 0.0 and puck.x - PUCK_R <= lx + PADDLE_W * 0.5 and puck.x > lx - PADDLE_W and absf(puck.y - pad_l) <= pad_l_h * 0.5 + PUCK_R:
		var rel := clampf((puck.y - pad_l) / (pad_l_h * 0.5), -1.0, 1.0)
		var spd := minf(puck_v.length() * 1.06 + 14.0, 860.0)
		var ang := rel * 0.92
		puck_v = Vector2(cos(ang), sin(ang)) * spd + Vector2(0.0, pad_l_v * 0.14)
		puck.x = lx + PADDLE_W * 0.5 + PUCK_R
		rally += 1
		if rally > best_rally: best_rally = rally; Shell.save_best(SLUG, best_rally)
		sfx.play_bounce(1.0 + minf(float(rally) * 0.03, 0.5))
		_sparks(puck, Color(0.38, 0.92, 1.0), 12)
		shake = 3.5
	elif puck_v.x > 0.0 and puck.x + PUCK_R >= rx - PADDLE_W * 0.5 and puck.x < rx + PADDLE_W and absf(puck.y - pad_r) <= pad_r_h * 0.5 + PUCK_R:
		var rel := clampf((puck.y - pad_r) / (pad_r_h * 0.5), -1.0, 1.0)
		var spd := minf(puck_v.length() * 1.06 + 14.0, 860.0)
		var ang := rel * 0.92
		puck_v = Vector2(-cos(ang), sin(ang)) * spd + Vector2(0.0, pad_r_v * 0.14)
		puck.x = rx - PADDLE_W * 0.5 - PUCK_R
		rally += 1
		if rally > best_rally: best_rally = rally; Shell.save_best(SLUG, best_rally)
		sfx.play_bounce(1.0 + minf(float(rally) * 0.03, 0.5))
		_sparks(puck, Color(1.0, 0.62, 0.28), 12)
		shake = 3.5

	# Goals
	if puck.x < -20.0:
		score_r += 1
		shake = 8.0
		_sparks(Vector2(18, puck.y), Color(1.0, 0.55, 0.25), 24)
		sfx.play_score(0.85)
		if score_r >= WIN_SCORE:
			state = State.OVER
			sfx.play_lose() if not two_player else sfx.play_win()
		else:
			_serve(-1)
	elif puck.x > W + 20.0:
		score_l += 1
		shake = 8.0
		_sparks(Vector2(W - 18, puck.y), Color(0.38, 0.96, 0.82), 24)
		sfx.play_score(1.15)
		if score_l >= WIN_SCORE:
			state = State.OVER
			sfx.play_win()
		else:
			_serve(1)

func _draw() -> void:
	var vp := get_viewport_rect().size
	var sc := minf(vp.x / W, vp.y / H)
	var ox := (vp.x - W * sc) * 0.5
	var oy := (vp.y - H * sc) * 0.5
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.018, 0.038, 0.085))
	draw_set_transform(Vector2(ox, oy) + sh, 0.0, Vector2(sc, sc))

	# Ice rink
	draw_rect(Rect2(0, 14, W, H - 28), Color(0.035, 0.075, 0.155))
	draw_rect(Rect2(0, 14, W, H - 28), Color(0.35, 0.78, 0.96, 0.55), false, 3.0)
	# Center line & faceoff circle
	for y in range(28, int(H - 28), 24):
		draw_rect(Rect2(W * 0.5 - 2.0, float(y), 4.0, 12.0), Color(0.45, 0.80, 0.96, 0.30))
	draw_arc(Vector2(W * 0.5, H * 0.5), 68.0, 0.0, TAU, 48, Color(0.45, 0.80, 0.96, 0.26), 2.0)

	# Powerup orb
	if not orb.is_empty():
		var c := Color(0.35, 0.98, 0.70) if orb["kind"] == "big" else Color(1.0, 0.80, 0.25)
		draw_circle(orb["pos"], 14.0, Color(c.r, c.g, c.b, 0.25))
		draw_circle(orb["pos"], 9.0, c)

	# Puck trail & puck
	for idx in trail.size():
		var t := float(idx + 1) / float(trail.size())
		draw_circle(trail[idx], PUCK_R * t * 0.9, Color(0.45, 0.94, 1.0, t * 0.35))
	draw_circle(puck, PUCK_R, Color.WHITE)
	draw_circle(puck, PUCK_R - 3.0, Color(0.65, 0.96, 1.0))

	# Paddles
	draw_rect(Rect2(42.0 - PADDLE_W * 0.5, pad_l - pad_l_h * 0.5, PADDLE_W, pad_l_h), Color(0.35, 0.90, 1.0))
	draw_rect(Rect2(W - 42.0 - PADDLE_W * 0.5, pad_r - pad_r_h * 0.5, PADDLE_W, pad_r_h), Color(1.0, 0.62, 0.26))

	for pt in particles:
		var a := clampf(pt["life"] / pt["max_life"], 0.0, 1.0)
		var c: Color = pt["col"]; c.a = a
		draw_circle(pt["pos"], pt["r"] * a, c)

	# Scores & HUD
	_draw_centered(Vector2(W * 0.35, 76.0), str(score_l), 48, Color(0.55, 0.94, 1.0, 0.9))
	_draw_centered(Vector2(W * 0.65, 76.0), str(score_r), 48, Color(1.0, 0.74, 0.42, 0.9))
	var mode_txt := "2P LOCAL" if two_player else ("1P vs AI (%s)" % ["Easy", "Medium", "Hard"][ai_level])
	_draw_centered(Vector2(W * 0.5, H - 4.0), "%s · T: 1P/2P · 1/2/3: AI · Rally %d (Best %d) · G: Remix" % [mode_txt, rally, best_rally], 12, Color(0.75, 0.88, 0.98, 0.82))

	if remix_timer > 0.0:
		_draw_centered(Vector2(W * 0.5, 36.0), remix_notice, 13, Color(0.55, 0.96, 0.78))

	if state == State.PAUSED:
		_draw_overlay("PAUSED", "Esc / Start to resume · R: Restart · G: Remix in Godot")
	elif state == State.OVER:
		var winner := "LEFT PENGUIN WINS!" if score_l >= WIN_SCORE else ("RIGHT PENGUIN WINS!" if two_player else "CPU PENGUIN WINS!")
		_draw_overlay(winner, "%d – %d · Best Rally %d\nSpace / A to play again · G: Remix in Godot" % [score_l, score_r, best_rally])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var w := _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(title: String, sub: String) -> void:
	draw_rect(Rect2(0, 0, W, H), Color(0.01, 0.03, 0.07, 0.62))
	var r := Rect2(W * 0.5 - 250, H * 0.34, 500, 122)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.85, 0.98, 0.75), false, 2.0)
	_draw_centered(Vector2(W * 0.5, r.position.y + 42), title, 28, Color.WHITE)
	_draw_centered(Vector2(W * 0.5, r.position.y + 76), sub, 14, Color(0.84, 0.94, 1.0))
