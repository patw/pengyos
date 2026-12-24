extends Node2D
## Flappy Pengy — silky 60/120/144 Hz Godot 4.8 edition for PengyOS.
## Controls: Space / W / Up / Left Click / Gamepad A to flap.
## P / Esc / Start: pause | R: restart | M: mute | F11: fullscreen | G: Remix in Godot.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "floe"
const GRAVITY := 1260.0
const FLAP_VEL := -415.0
const MAX_FALL := 580.0
const PENGUIN_X_FRAC := 0.24
const PENGUIN_RADIUS := 17.0
const PILLAR_W := 66.0
const PILLAR_SPACING := 285.0
const FLOOR_H := 52.0

enum State { READY, PLAYING, PAUSED, DEAD }

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var elapsed: float = 0.0
var world_x: float = 0.0

var py: float = 250.0
var vy: float = 0.0
var tilt: float = 0.0
var squash: float = 1.0
var scarf_pts: Array[Vector2] = []

var pillars: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var snowflakes: Array[Dictionary] = []
var stars: Array[Dictionary] = []

var shake: float = 0.0
var flash_alpha: float = 0.0
var death_cause: String = ""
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
	_init_ambient()
	_reset_run(State.READY)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_flap()
	for _i in 30:
		_step(1.0 / 60.0)
	assert(world_x > 10.0, "world did not scroll")
	assert(pillars.size() > 0, "pillars not spawned")
	print("SMOKE_OK floe world_x=%.1f pillars=%d py=%.1f" % [world_x, pillars.size(), py])
	get_tree().quit(0)

func _vp() -> Vector2:
	var s := get_viewport_rect().size
	return Vector2(maxf(s.x, 480.0), maxf(s.y, 320.0))

func _init_ambient() -> void:
	stars.clear()
	for i in 70:
		stars.append({
			"x": _rng.randf(),
			"y": _rng.randf_range(0.03, 0.58),
			"r": _rng.randf_range(0.9, 2.2),
			"phase": _rng.randf_range(0.0, TAU),
			"spd": _rng.randf_range(1.2, 3.2),
		})
	snowflakes.clear()
	for i in 48:
		snowflakes.append({
			"x": _rng.randf(),
			"y": _rng.randf(),
			"r": _rng.randf_range(1.2, 3.2),
			"spd": _rng.randf_range(0.05, 0.16),
			"drift": _rng.randf_range(0.4, 1.4),
			"phase": _rng.randf_range(0.0, TAU),
		})

func _reset_run(target_state: int) -> void:
	var vp := _vp()
	state = target_state
	score = 0
	world_x = 0.0
	py = (vp.y - FLOOR_H) * 0.46
	vy = 0.0
	tilt = 0.0
	squash = 1.0
	shake = 0.0
	flash_alpha = 0.0
	death_cause = ""
	pillars.clear()
	particles.clear()
	popups.clear()
	scarf_pts.clear()
	var px := vp.x * PENGUIN_X_FRAC
	for i in 7:
		scarf_pts.append(Vector2(px - i * 6.0, py))
	var first_x := vp.x + 180.0
	for i in 5:
		_spawn_pillar(first_x + i * PILLAR_SPACING)

func _current_speed() -> float:
	return lerpf(210.0, 345.0, clampf(float(score) / 35.0, 0.0, 1.0))

func _current_gap() -> float:
	var play_h := _vp().y - FLOOR_H
	var max_gap := clampf(play_h * 0.34, 138.0, 185.0)
	var min_gap := clampf(play_h * 0.24, 108.0, 135.0)
	return lerpf(max_gap, min_gap, clampf(float(score) / 30.0, 0.0, 1.0))

func _spawn_pillar(x_pos: float) -> void:
	var vp := _vp()
	var play_h := vp.y - FLOOR_H
	var gap := _current_gap()
	var margin := 58.0
	var gap_y := _rng.randf_range(margin + gap * 0.5, maxf(margin + gap * 0.5 + 1.0, play_h - margin - gap * 0.5))
	var icicles: Array[float] = []
	for _i in 4:
		icicles.append(_rng.randf_range(8.0, 22.0))
	pillars.append({
		"x": x_pos,
		"gap_y": gap_y,
		"gap_h": gap,
		"scored": false,
		"icicles": icicles,
	})

func _flap() -> void:
	if state == State.READY:
		state = State.PLAYING
	elif state == State.DEAD:
		_reset_run(State.PLAYING)
	elif state != State.PLAYING:
		return
	vy = FLAP_VEL
	squash = 1.24
	sfx.play_flap()
	var px := _vp().x * PENGUIN_X_FRAC
	for _i in 6:
		particles.append({
			"pos": Vector2(px - 10.0, py + 6.0),
			"vel": Vector2(_rng.randf_range(-130.0, -40.0), _rng.randf_range(20.0, 110.0)),
			"r": _rng.randf_range(2.2, 4.8),
			"life": 0.38,
			"max_life": 0.38,
			"col": Color(0.86, 0.96, 1.0, 0.85),
		})

func _die(reason: String) -> void:
	if state == State.DEAD:
		return
	state = State.DEAD
	death_cause = reason
	shake = 12.0
	flash_alpha = 0.55
	sfx.play_hit()
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	var px := _vp().x * PENGUIN_X_FRAC
	for _i in 24:
		var ang := _rng.randf_range(0.0, TAU)
		var spd := _rng.randf_range(70.0, 280.0)
		particles.append({
			"pos": Vector2(px, py),
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"r": _rng.randf_range(2.5, 6.0),
			"life": 0.75,
			"max_life": 0.75,
			"col": Color(0.95, 0.98, 1.0, 1.0) if _rng.randf() > 0.35 else Color(0.96, 0.60, 0.16, 1.0),
		})

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE, KEY_W, KEY_UP, KEY_K:
				_flap()
			KEY_P, KEY_ESCAPE:
				if state == State.PLAYING:
					state = State.PAUSED
				elif state == State.PAUSED:
					state = State.PLAYING
			KEY_R, KEY_F2:
				_reset_run(State.READY)
			KEY_M:
				sfx.muted = not sfx.muted
			KEY_F11:
				Shell.toggle_fullscreen()
			KEY_G:
				if state == State.PAUSED or state == State.READY or state == State.DEAD:
					var dst := Shell.remix_in_godot(SLUG)
					remix_notice = "Opened remix in Godot: %s" % dst
					remix_timer = 4.0
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_flap()
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_DPAD_UP:
				_flap()
			JOY_BUTTON_START:
				if state == State.PLAYING:
					state = State.PAUSED
				elif state == State.PAUSED:
					state = State.PLAYING
				elif state == State.DEAD or state == State.READY:
					_flap()
			JOY_BUTTON_BACK:
				_reset_run(State.READY)

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 36.0)
	flash_alpha = maxf(0.0, flash_alpha - dt * 2.2)
	squash = lerpf(squash, 1.0, minf(1.0, dt * 12.0))

	# Ambient snow always drifts gently
	var snow_mul := 1.0 if state == State.PLAYING else 0.35
	for s in snowflakes:
		s["x"] -= s["spd"] * snow_mul * dt * 1.4
		s["y"] += s["spd"] * dt * 0.75
		if s["x"] < 0.0:
			s["x"] += 1.0
		if s["y"] > 1.0:
			s["y"] -= 1.0

	# Update particles
	var i := particles.size() - 1
	while i >= 0:
		var pt := particles[i]
		pt["life"] -= dt
		if pt["life"] <= 0.0:
			particles.remove_at(i)
		else:
			pt["pos"] += pt["vel"] * dt
			pt["vel"].y += 320.0 * dt
		i -= 1

	# Update score popups
	i = popups.size() - 1
	while i >= 0:
		var pp := popups[i]
		pp["life"] -= dt
		if pp["life"] <= 0.0:
			popups.remove_at(i)
		else:
			pp["pos"].y -= 48.0 * dt
		i -= 1

	var vp := _vp()
	var px := vp.x * PENGUIN_X_FRAC
	var play_h := vp.y - FLOOR_H

	if state == State.READY:
		world_x += 70.0 * dt
		py = play_h * 0.46 + sin(elapsed * 3.8) * 10.0
		tilt = sin(elapsed * 3.8) * 0.12
		_update_scarf(px, dt, 140.0)
		return

	if state != State.PLAYING:
		return

	var spd := _current_speed()
	world_x += spd * dt
	vy = minf(vy + GRAVITY * dt, MAX_FALL)
	py += vy * dt

	var target_tilt := clampf(vy / 460.0, -0.45, 1.15)
	tilt = lerpf(tilt, target_tilt, minf(1.0, dt * 12.0))
	_update_scarf(px, dt, spd)

	# Ceiling & floor check
	if py - PENGUIN_RADIUS <= 2.0:
		py = PENGUIN_RADIUS + 2.0
		_die("Clipped the sky ceiling")
		return
	if py + PENGUIN_RADIUS >= play_h:
		py = play_h - PENGUIN_RADIUS
		_die("Splashed on the glacier")
		return

	# Move pillars & check score / collision
	var rightmost := 0.0
	for p in pillars:
		p["x"] -= spd * dt
		rightmost = maxf(rightmost, p["x"])
		if not p["scored"] and p["x"] + PILLAR_W < px - PENGUIN_RADIUS:
			p["scored"] = true
			score += 1
			if score > best:
				best = score
				Shell.save_best(SLUG, best)
			sfx.play_score(1.0 + minf(float(score) * 0.012, 0.35))
			popups.append({"pos": Vector2(px + 20.0, py - 24.0), "text": "+1", "life": 0.65, "max_life": 0.65})

		# Forgiving circle-vs-rect collision
		var rx0: float = p["x"] + 3.0
		var rx1: float = p["x"] + PILLAR_W - 3.0
		var gap_top: float = p["gap_y"] - p["gap_h"] * 0.5
		var gap_bot: float = p["gap_y"] + p["gap_h"] * 0.5
		if _circle_hits_rect(Vector2(px, py), PENGUIN_RADIUS * 0.85, Rect2(rx0, 0.0, rx1 - rx0, gap_top)) or \
		   _circle_hits_rect(Vector2(px, py), PENGUIN_RADIUS * 0.85, Rect2(rx0, gap_bot, rx1 - rx0, play_h - gap_bot)):
			_die("Hit an ice pillar")
			return

	while pillars.size() > 0 and pillars[0]["x"] + PILLAR_W < -40.0:
		pillars.remove_at(0)
	while rightmost < vp.x + PILLAR_SPACING:
		rightmost += PILLAR_SPACING
		_spawn_pillar(rightmost)

func _update_scarf(px: float, dt: float, spd: float) -> void:
	if scarf_pts.is_empty():
		return
	# Anchor right at the back of Pengy's wrapped neck scarf (rotated with Pengy's tilt)
	var neck_off := Vector2(-4.0, 4.0).rotated(tilt)
	scarf_pts[0] = Vector2(px, py) + neck_off
	for i in range(1, scarf_pts.size()):
		var target := scarf_pts[i - 1] + Vector2(-6.5, sin(elapsed * 14.0 - i * 0.85) * 2.0)
		scarf_pts[i].x -= spd * dt * 0.12
		scarf_pts[i] = scarf_pts[i].lerp(target, minf(1.0, dt * 26.0))

func _circle_hits_rect(c: Vector2, r: float, rect: Rect2) -> bool:
	if rect.size.y <= 0.0 or rect.size.x <= 0.0:
		return false
	var cx := clampf(c.x, rect.position.x, rect.end.x)
	var cy := clampf(c.y, rect.position.y, rect.end.y)
	return c.distance_squared_to(Vector2(cx, cy)) < r * r

func _medal_name(s: int) -> String:
	if s >= 50: return "Gold Medal"
	if s >= 30: return "Silver Medal"
	if s >= 15: return "Bronze Medal"
	if s >= 5: return "Ice Medal"
	return ""

func _draw() -> void:
	var vp := _vp()
	var play_h := vp.y - FLOOR_H
	var off := Vector2.ZERO
	if shake > 0.1:
		off = Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake))
	draw_set_transform(off, 0.0, Vector2.ONE)

	# 1. Polar night sky gradient
	var sky_bands := 20
	var top_c := Color(0.024, 0.055, 0.133)
	var bot_c := Color(0.082, 0.275, 0.388)
	for i in sky_bands:
		var t := float(i) / float(sky_bands - 1)
		draw_rect(Rect2(0, play_h * float(i) / sky_bands, vp.x, play_h / sky_bands + 1.5), top_c.lerp(bot_c, t))

	# 2. Twinkling stars (very slow parallax)
	for s in stars:
		var sx := fposmod(s["x"] * vp.x - world_x * 0.03, vp.x)
		var sy: float = s["y"] * play_h
		var tw := 0.35 + 0.55 * (sin(elapsed * s["spd"] + s["phase"]) * 0.5 + 0.5)
		draw_circle(Vector2(sx, sy), s["r"], Color(0.92, 0.97, 1.0, tw))

	# 3. Swaying Aurora Borealis ribbons
	_draw_aurora(vp, play_h, 0.0, 0.20, Color(0.24, 0.95, 0.64, 0.19))
	_draw_aurora(vp, play_h, 2.1, 0.28, Color(0.38, 0.62, 1.0, 0.15))

	# 4. Distant mountain parallax (0.14x speed)
	_draw_ridge(vp, play_h, world_x * 0.14, 260.0, 0.62, 0.80, Color(0.085, 0.195, 0.305))
	# 5. Mid-ground drifting glacier ridges (0.34x speed)
	_draw_ridge(vp, play_h, world_x * 0.34, 175.0, 0.74, 0.89, Color(0.135, 0.315, 0.445))

	# 6. Ice pillars with specular bevel + snow cap + icicles
	for p in pillars:
		_draw_pillar(p, play_h)

	# 7. Scrolling glacier floor
	draw_rect(Rect2(0, play_h, vp.x, FLOOR_H), Color(0.84, 0.93, 0.98))
	draw_rect(Rect2(0, play_h, vp.x, 7.0), Color(0.96, 0.99, 1.0))
	var tile_w := 48.0
	var floor_shift := fposmod(world_x, tile_w)
	var fx := -floor_shift
	while fx < vp.x + tile_w:
		var pts := PackedVector2Array([
			Vector2(fx, play_h + 7.0),
			Vector2(fx + 22.0, play_h + 7.0),
			Vector2(fx + 8.0, play_h + FLOOR_H),
			Vector2(fx - 14.0, play_h + FLOOR_H),
		])
		draw_colored_polygon(pts, Color(0.72, 0.86, 0.95, 0.55))
		fx += tile_w

	# 8. Foreground drifting snow
	for s in snowflakes:
		var sx: float = float(s["x"]) * vp.x
		var sy: float = float(s["y"]) * play_h
		draw_circle(Vector2(sx, sy), float(s["r"]), Color(1.0, 1.0, 1.0, 0.45))

	# 9. Cozy striped arctic scarf tail + Penguin (with wrapped neck collar!)
	var px := vp.x * PENGUIN_X_FRAC
	if scarf_pts.size() >= 2:
		var scarf_teal := Color(0.16, 0.78, 0.90)
		var scarf_gold := Color(0.98, 0.80, 0.24)
		for i in range(scarf_pts.size() - 1):
			var w := lerpf(6.5, 4.2, float(i) / float(scarf_pts.size()))
			var seg_col := scarf_teal if (i % 2 == 0) else scarf_gold
			draw_line(scarf_pts[i], scarf_pts[i + 1], seg_col, w, true)
		# Little scarf fringe tassels at the trailing tip
		var tip := scarf_pts[scarf_pts.size() - 1]
		var prev_p := scarf_pts[scarf_pts.size() - 2]
		var dir_t := (tip - prev_p).normalized()
		var perp := Vector2(-dir_t.y, dir_t.x)
		for f_off in [-2.0, 0.0, 2.0]:
			draw_line(tip + perp * f_off, tip + dir_t * 5.0 + perp * f_off * 1.2, scarf_gold, 1.6, true)
	_draw_penguin(Vector2(px, py))

	# 10. Particles & score popups
	for pt in particles:
		var a := clampf(pt["life"] / pt["max_life"], 0.0, 1.0)
		var c: Color = pt["col"]
		c.a *= a
		draw_circle(pt["pos"], pt["r"] * (0.4 + 0.6 * a), c)
	for pp in popups:
		var a := clampf(pp["life"] / pp["max_life"], 0.0, 1.0)
		_draw_centered_text(pp["pos"], pp["text"], 22, Color(0.65, 1.0, 0.82, a))

	# Reset shake for HUD
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	if flash_alpha > 0.01:
		draw_rect(Rect2(Vector2.ZERO, vp), Color(1.0, 1.0, 1.0, flash_alpha))

	# HUD
	_draw_centered_text(Vector2(vp.x * 0.5, 58.0), str(score), 44, Color(1.0, 1.0, 1.0, 0.95))
	var hud_right := "Best %d  ·  %s" % [best, "Muted" if sfx.muted else "Sound On"]
	draw_string(_font, Vector2(vp.x - 220.0, 28.0), hud_right, HORIZONTAL_ALIGNMENT_RIGHT, 204.0, 14, Color(0.85, 0.94, 1.0, 0.78))

	if remix_timer > 0.0:
		_draw_centered_text(Vector2(vp.x * 0.5, vp.y - 18.0), remix_notice, 14, Color(0.55, 0.96, 0.78))

	# Overlay cards
	if state == State.READY:
		_draw_card(vp, "FLAPPY PENGY", "Space / Click / Gamepad A to flap  ·  M: Sound  ·  G: Remix in Godot")
	elif state == State.PAUSED:
		_draw_card(vp, "PAUSED", "Esc / Start to resume  ·  R: Restart  ·  G: Remix in Godot")
	elif state == State.DEAD:
		var medal := _medal_name(score)
		var sub := "%s · Score %d · Best %d%s\nSpace / Click / A to fly again · G: Remix in Godot" % [
			death_cause, score, best, (" · " + medal) if not medal.is_empty() else ""
		]
		_draw_card(vp, "GAME OVER", sub)

func _draw_aurora(vp: Vector2, play_h: float, phase: float, base_y: float, col: Color) -> void:
	var steps := 44
	var pts := PackedVector2Array()
	for s in range(steps + 1):
		var x := vp.x * float(s) / float(steps)
		var y := play_h * (base_y + 0.055 * sin(float(s) * 0.24 + elapsed * 0.9 + phase))
		pts.append(Vector2(x, y))
	for s in range(steps, -1, -1):
		var x := vp.x * float(s) / float(steps)
		var y := play_h * (base_y + 0.13 + 0.05 * cos(float(s) * 0.29 + elapsed * 0.7 + phase))
		pts.append(Vector2(x, y))
	draw_colored_polygon(pts, col)

func _draw_ridge(vp: Vector2, play_h: float, scroll: float, span: float, peak_y: float, valley_y: float, col: Color) -> void:
	var shift := fposmod(scroll, span)
	var pts := PackedVector2Array()
	pts.append(Vector2(-span, play_h))
	var x := -shift - span
	var up := true
	while x < vp.x + span * 2.0:
		var y := play_h * (peak_y if up else valley_y)
		pts.append(Vector2(x, y))
		x += span * 0.5
		up = not up
	pts.append(Vector2(vp.x + span, play_h))
	draw_colored_polygon(pts, col)

func _draw_pillar(p: Dictionary, play_h: float) -> void:
	var x: float = p["x"]
	var gap_top: float = p["gap_y"] - p["gap_h"] * 0.5
	var gap_bot: float = p["gap_y"] + p["gap_h"] * 0.5
	var ice := Color(0.73, 0.90, 0.97)
	var ice_dark := Color(0.45, 0.72, 0.86)
	var highlight := Color(1.0, 1.0, 1.0, 0.55)
	var cap_col := Color(0.92, 0.98, 1.0)

	# Top pillar
	if gap_top > 0.0:
		draw_rect(Rect2(x, 0.0, PILLAR_W, gap_top), ice)
		draw_rect(Rect2(x + PILLAR_W * 0.62, 0.0, PILLAR_W * 0.38, gap_top), ice_dark)
		draw_rect(Rect2(x + PILLAR_W * 0.12, 0.0, PILLAR_W * 0.14, gap_top), highlight)
		draw_rect(Rect2(x - 6.0, gap_top - 16.0, PILLAR_W + 12.0, 16.0), cap_col)
		draw_rect(Rect2(x - 6.0, gap_top - 16.0, PILLAR_W + 12.0, 16.0), ice_dark, false, 1.5)
		# Hanging icicles
		var ics: Array = p["icicles"]
		for j in ics.size():
			var ix := x + 8.0 + j * ((PILLAR_W - 16.0) / maxf(1.0, float(ics.size() - 1)))
			var ih: float = ics[j]
			draw_colored_polygon(PackedVector2Array([
				Vector2(ix - 4.0, gap_top),
				Vector2(ix + 4.0, gap_top),
				Vector2(ix, gap_top + ih),
			]), Color(0.86, 0.96, 1.0, 0.82))

	# Bottom pillar
	var bh := play_h - gap_bot
	if bh > 0.0:
		draw_rect(Rect2(x, gap_bot, PILLAR_W, bh), ice)
		draw_rect(Rect2(x + PILLAR_W * 0.62, gap_bot, PILLAR_W * 0.38, bh), ice_dark)
		draw_rect(Rect2(x + PILLAR_W * 0.12, gap_bot, PILLAR_W * 0.14, bh), highlight)
		draw_rect(Rect2(x - 6.0, gap_bot, PILLAR_W + 12.0, 16.0), cap_col)
		draw_rect(Rect2(x - 6.0, gap_bot, PILLAR_W + 12.0, 16.0), ice_dark, false, 1.5)

func _draw_penguin(pos: Vector2) -> void:
	var sx := 2.0 - squash
	var sy := squash
	draw_set_transform(pos, tilt, Vector2(sx, sy))
	var navy := Color(0.11, 0.15, 0.22)
	var belly := Color(0.96, 0.98, 1.0)
	_draw_ellipse(Vector2.ZERO, 22.0, 17.0, navy)
	_draw_ellipse(Vector2(4.0, 2.5), 14.0, 12.0, belly)
	# Cozy knitted scarf collar wrapped snugly around Pengy's neck!
	var scarf_teal := Color(0.16, 0.78, 0.90)
	var scarf_gold := Color(0.98, 0.80, 0.24)
	draw_line(Vector2(-7.0, 4.0), Vector2(14.0, 1.5), scarf_teal, 6.2, true)
	draw_line(Vector2(0.0, 3.2), Vector2(5.5, 2.5), scarf_gold, 6.2, true)
	draw_circle(Vector2(-6.0, 4.0), 3.6, scarf_teal)
	# Wing
	var wing_y := sin(elapsed * 20.0) * 5.0 if state != State.DEAD else 2.0
	draw_colored_polygon(PackedVector2Array([
		Vector2(-6.0, -1.0),
		Vector2(-21.0, 4.0 + wing_y),
		Vector2(-4.0, 9.0),
	]), Color(0.18, 0.24, 0.34))
	# Beak
	draw_colored_polygon(PackedVector2Array([
		Vector2(17.0, -4.0),
		Vector2(29.0, -1.0),
		Vector2(17.0, 3.0),
	]), Color(0.96, 0.60, 0.16))
	# Eye
	draw_circle(Vector2(11.0, -6.5), 4.2, Color.WHITE)
	if state == State.DEAD:
		draw_line(Vector2(8.5, -9.0), Vector2(13.5, -4.0), navy, 2.0)
		draw_line(Vector2(13.5, -9.0), Vector2(8.5, -4.0), navy, 2.0)
	else:
		draw_circle(Vector2(12.2, -6.5), 2.1, navy)
		draw_circle(Vector2(13.0, -7.3), 0.7, Color.WHITE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_ellipse(center: Vector2, rx: float, ry: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 24:
		var a := TAU * float(i) / 24.0
		pts.append(center + Vector2(cos(a) * rx, sin(a) * ry))
	draw_colored_polygon(pts, col)

func _draw_centered_text(pos: Vector2, txt: String, size: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var line := lines[idx]
		var w := _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var p := Vector2(pos.x - w * 0.5, pos.y + idx * (size + 8))
		draw_string(_font, p + Vector2(1.5, 1.5), line, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0, 0, 0, col.a * 0.55))
		draw_string(_font, p, line, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)

func _draw_card(vp: Vector2, title: String, subtitle: String) -> void:
	var cw := minf(vp.x * 0.78, 600.0)
	var ch := 126.0
	var rect := Rect2((vp.x - cw) * 0.5, vp.y * 0.34, cw, ch)
	draw_rect(rect, Color(0.03, 0.08, 0.16, 0.84))
	draw_rect(rect, Color(0.42, 0.82, 0.96, 0.65), false, 2.0)
	_draw_centered_text(Vector2(vp.x * 0.5, rect.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered_text(Vector2(vp.x * 0.5, rect.position.y + 76.0), subtitle, 15, Color(0.84, 0.94, 1.0, 0.92))
