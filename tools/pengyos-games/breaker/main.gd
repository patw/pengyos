extends Node2D
## Glacier Breaker — Arkanoid-style arctic brick breaker (Godot 4.8).
## 8 handcrafted stages, armored/explosive/titanium/moving bricks, and 8 upgrades:
## Multiball, Twin Lasers, Wide Paddle, Piercing Fireball, Frost Magnet, Cryo Shield, Slow-Mo & 1UP.
## Controls: Mouse / Arrows / A-D / Gamepad to steer · Click / Space / A to launch & fire lasers
## P / Esc: Pause · R / F2: Restart · M: Mute · F11: Fullscreen · G: Remix in Godot

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "breaker"
const FIELD_W := 920.0
const FIELD_H := 640.0
const WALL_L := 36.0
const WALL_R := 884.0
const WALL_T := 56.0
const PADDLE_Y := 586.0
const PADDLE_H := 16.0
const BASE_PADDLE_W := 114.0
const WIDE_PADDLE_W := 178.0
const BALL_R := 8.0
const BASE_BALL_SPD := 410.0
const MAX_BALLS := 9

const BRICK_COLS := 12
const BRICK_W := 66.0
const BRICK_H := 24.0
const BRICK_GAP := 4.0
const GRID_X0 := 42.0
const GRID_Y0 := 88.0

enum State { READY, PLAYING, STAGE_CLEAR, PAUSED, OVER }

# Brick kinds:
# 1..5: normal colored ice crystals (1 HP)
# 6: armored glacier steel (2 HP, 3 HP on loop 2+)
# 7: nitro-ice explosive (1 HP, chain-detonates 3x3 neighbors!)
# 8: gold treasure crystal (2 HP, high score + high upgrade drop)
# 9: titanium indestructible bumper
# 10: moving patrol ice block (2 HP, slides horizontally)

const STAGES := [
	# 1. Aurora Wall — welcoming classic wall with armor & nitro introductions
	[
		"............",
		".5555555555.",
		".4446446444.",
		".3373333733.",
		".2222882222.",
		".1111111111.",
	],
	# 2. Penguin Crest — arctic emblem with armored flippers & golden crown
	[
		"....8888....",
		"...444444...",
		"..61144116..",
		"..61511516..",
		"..61177116..",
		"...222222...",
		"....3..3....",
	],
	# 3. Twin Citadels — dual fortresses with titanium gates & nitro cores
	[
		".6666..6666.",
		".5785..5875.",
		".4444..4444.",
		".3333..3333.",
		".9.22..22.9.",
		".1111..1111.",
	],
	# 4. Diamond Vault — glowing crystal prism guarding explosive core
	[
		".....88.....",
		"....6556....",
		"...447744...",
		"..33877833..",
		"...226622...",
		"....1111....",
		"..9......9..",
	],
	# 5. Glacier Gauntlet — bank-shot corridors over titanium shelves
	[
		"888888888888",
		"555575575555",
		"444444444444",
		"999..66..999",
		"222222222222",
		"..33399333..",
		".1111..1111.",
	],
	# 6. Nitro Chain — explosive checkerboard for massive combos
	[
		".6767676767.",
		".7474884747.",
		".6363773636.",
		".7272662727.",
		".1111111111.",
		"..M..99..M..",
	],
	# 7. Frost Bridges — shifting glacier patrols guarding layered tiers
	[
		"868686868686",
		".5575555755.",
		"..M......M..",
		".4464444644.",
		".3333773333.",
		"....M..M....",
		".1122222211.",
	],
	# 8. The Ice Fortress — grand citadel with titanium turrets & nitro weakpoints
	[
		"988888888889",
		"655768867556",
		"644447744446",
		"9..M....M..9",
		"336332233633",
		".2272222722.",
		"..91111119..",
	],
]

const POWERUP_META := {
	"multi": {"tag": "M", "name": "MULTIBALL!", "col": Color(0.28, 0.94, 1.0)},
	"laser": {"tag": "L", "name": "TWIN LASERS!", "col": Color(1.0, 0.36, 0.42)},
	"wide": {"tag": "W", "name": "WIDE PADDLE!", "col": Color(0.32, 0.96, 0.58)},
	"fire": {"tag": "F", "name": "MAGMA FIREBALL!", "col": Color(1.0, 0.58, 0.16)},
	"catch": {"tag": "C", "name": "FROST MAGNET!", "col": Color(0.76, 0.48, 1.0)},
	"shield": {"tag": "S", "name": "CRYO SHIELD!", "col": Color(0.42, 0.82, 1.0)},
	"slow": {"tag": "T", "name": "CRYO SLOW-MO!", "col": Color(1.0, 0.88, 0.32)},
	"life": {"tag": "+", "name": "EXTRA LIFE!", "col": Color(1.0, 0.46, 0.78)},
}

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var stage: int = 1
var lives: int = 3
var combo: int = 0

var paddle_x: float = FIELD_W * 0.5
var paddle_w: float = BASE_PADDLE_W
var target_paddle_w: float = BASE_PADDLE_W
var paddle_flash: float = 0.0

# Active upgrades
var laser_t: float = 0.0
var fire_t: float = 0.0
var wide_t: float = 0.0
var catch_t: float = 0.0
var slow_t: float = 0.0
var shield_hp: int = 0
var shield_flash: float = 0.0
var laser_cd: float = 0.0

var bricks: Array[Dictionary] = []
var balls: Array[Dictionary] = []
var lasers: Array[Dictionary] = []
var powerups: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var stars: Array[Dictionary] = []

var stage_clear_t: float = 0.0
var shake: float = 0.0
var elapsed: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0
var _using_mouse: bool = false

var _rng := RandomNumberGenerator.new()
var _font: Font

func _ready() -> void:
	Shell.apply_default_window_size()
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = SfxScript.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	for _i in 68:
		stars.append({
			"x": _rng.randf_range(WALL_L, WALL_R),
			"y": _rng.randf_range(WALL_T, FIELD_H),
			"spd": _rng.randf_range(10.0, 38.0),
			"r": _rng.randf_range(0.9, 2.1),
		})
	_reset_game(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_reset_game(true)
	_launch_or_fire()
	_apply_powerup("multi")
	_apply_powerup("laser")
	_apply_powerup("shield")
	_launch_or_fire()
	for _i in 45:
		_step(1.0 / 60.0)
	assert(bricks.size() > 0, "bricks not spawned")
	assert(balls.size() >= 3, "multiball failed: %d" % balls.size())
	assert(shield_hp > 0, "shield not active")
	print("SMOKE_OK breaker stage=%d bricks=%d balls=%d score=%d" % [stage, bricks.size(), balls.size(), score])
	get_tree().quit(0)

func _reset_game(start_immediately: bool) -> void:
	score = 0
	stage = 1
	lives = 3
	combo = 0
	_clear_upgrades()
	lasers.clear()
	powerups.clear()
	particles.clear()
	popups.clear()
	paddle_x = FIELD_W * 0.5
	paddle_w = BASE_PADDLE_W
	target_paddle_w = BASE_PADDLE_W
	_build_stage(stage)
	_spawn_stuck_ball()
	state = State.PLAYING if start_immediately else State.READY

func _clear_upgrades() -> void:
	laser_t = 0.0
	fire_t = 0.0
	wide_t = 0.0
	catch_t = 0.0
	slow_t = 0.0
	shield_hp = 0
	target_paddle_w = BASE_PADDLE_W

func _ball_speed_for_stage() -> float:
	var loop_bonus: float = float((stage - 1) / STAGES.size()) * 55.0
	var spd: float = minf(620.0, BASE_BALL_SPD + float(stage - 1) * 16.0 + loop_bonus)
	if slow_t > 0.0:
		spd *= 0.70
	return spd

func _spawn_stuck_ball() -> void:
	balls.clear()
	balls.append({
		"pos": Vector2(paddle_x, PADDLE_Y - PADDLE_H * 0.5 - BALL_R - 1.0),
		"vel": Vector2.ZERO,
		"stuck": true,
		"stuck_off": 0.0,
		"trail": [],
	})

func _build_stage(stage_num: int) -> void:
	bricks.clear()
	var layout: Array = STAGES[(stage_num - 1) % STAGES.size()]
	var loop_idx: int = (stage_num - 1) / STAGES.size()
	for r in layout.size():
		var row_str: String = layout[r]
		for c in mini(BRICK_COLS, row_str.length()):
			var ch: String = row_str.substr(c, 1)
			if ch == ".":
				continue
			var kind: int = 1
			var hp: int = 1
			var pts: int = 50
			var vx: float = 0.0
			match ch:
				"1": kind = 1; hp = 1; pts = 40
				"2": kind = 2; hp = 1; pts = 50
				"3": kind = 3; hp = 1; pts = 60
				"4": kind = 4; hp = 1; pts = 70
				"5": kind = 5; hp = 1; pts = 80
				"6": kind = 6; hp = 2 + mini(2, loop_idx); pts = 120
				"7": kind = 7; hp = 1; pts = 110
				"8": kind = 8; hp = 2; pts = 200
				"9": kind = 9; hp = 999; pts = 0
				"M": kind = 10; hp = 2; pts = 140; vx = (92.0 + float(loop_idx) * 20.0) * (1.0 if (r + c) % 2 == 0 else -1.0)
				_: continue
			var bx: float = GRID_X0 + float(c) * (BRICK_W + BRICK_GAP)
			var by: float = GRID_Y0 + float(r) * (BRICK_H + BRICK_GAP)
			bricks.append({
				"x": bx, "y": by, "w": BRICK_W, "h": BRICK_H,
				"kind": kind, "hp": hp, "max_hp": hp, "pts": pts,
				"vx": vx, "flash": 0.0, "row": r, "col": c,
			})

func _brick_color(kind: int) -> Color:
	match kind:
		1: return Color(0.24, 0.86, 0.96)   # Glacier cyan
		2: return Color(0.32, 0.92, 0.64)   # Aurora mint
		3: return Color(0.46, 0.66, 1.0)    # Arctic blue
		4: return Color(0.74, 0.48, 1.0)    # Twilight violet
		5: return Color(1.0, 0.46, 0.62)    # Polar coral
		6: return Color(0.64, 0.76, 0.88)   # Armored glacier steel
		7: return Color(1.0, 0.42, 0.22)    # Nitro-ice explosive
		8: return Color(1.0, 0.82, 0.24)    # Gold treasure crystal
		9: return Color(0.38, 0.44, 0.54)   # Titanium bumper
		10: return Color(0.36, 0.96, 0.86)  # Moving patrol crystal
		_: return Color.WHITE

func _add_score(pts: int, pos: Vector2, label_override: String = "") -> void:
	score += pts
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	var txt: String = label_override if not label_override.is_empty() else "+%d" % pts
	popups.append({"pos": pos, "text": txt, "col": Color(1.0, 0.92, 0.42), "life": 0.80})

func _explode(pos: Vector2, col: Color, count: int = 12, spd_max: float = 220.0) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(45.0, spd_max)
		particles.append({
			"pos": pos,
			"vel": Vector2(cos(a), sin(a)) * s,
			"r": _rng.randf_range(2.0, 5.2),
			"life": _rng.randf_range(0.28, 0.56),
			"max_life": 0.56,
			"col": col,
		})

func _maybe_drop_powerup(pos: Vector2, kind: int) -> void:
	var chance: float = 0.46 if kind in [6, 8, 10] else 0.24
	if _rng.randf() > chance:
		return
	var roll: float = _rng.randf()
	var ptype: String
	if roll < 0.20:
		ptype = "multi"
	elif roll < 0.39:
		ptype = "laser"
	elif roll < 0.56:
		ptype = "wide"
	elif roll < 0.71:
		ptype = "fire"
	elif roll < 0.82:
		ptype = "catch"
	elif roll < 0.91:
		ptype = "shield"
	elif roll < 0.97:
		ptype = "slow"
	else:
		ptype = "life"
	powerups.append({
		"pos": pos,
		"vy": 152.0,
		"type": ptype,
		"phase": _rng.randf_range(0.0, TAU),
	})

func _apply_powerup(ptype: String) -> void:
	sfx.play_powerup()
	paddle_flash = 0.35
	var meta: Dictionary = POWERUP_META[ptype]
	popups.append({
		"pos": Vector2(paddle_x - 42.0, PADDLE_Y - 30.0),
		"text": str(meta["name"]),
		"col": meta["col"],
		"life": 1.15,
	})
	_explode(Vector2(paddle_x, PADDLE_Y), meta["col"], 16, 200.0)
	match ptype:
		"multi":
			var new_balls: Array[Dictionary] = []
			var spd: float = _ball_speed_for_stage()
			for b in balls:
				if balls.size() + new_balls.size() >= MAX_BALLS:
					break
				var bpos: Vector2 = b["pos"]
				var base_v: Vector2 = b["vel"]
				if bool(b["stuck"]) or base_v.length() < 10.0:
					b["stuck"] = false
					base_v = Vector2(0.0, -spd)
					b["vel"] = base_v
				for ang in [-0.36, 0.36]:
					if balls.size() + new_balls.size() >= MAX_BALLS:
						break
					var nv: Vector2 = base_v.rotated(ang).normalized() * spd
					if absf(nv.y) < spd * 0.28:
						nv.y = -spd * 0.45
						nv = nv.normalized() * spd
					new_balls.append({"pos": bpos, "vel": nv, "stuck": false, "stuck_off": 0.0, "trail": []})
			balls.append_array(new_balls)
		"laser":
			laser_t = 14.0
		"wide":
			wide_t = 16.0
			target_paddle_w = WIDE_PADDLE_W
		"fire":
			fire_t = 10.0
		"catch":
			catch_t = 16.0
		"shield":
			shield_hp = mini(3, shield_hp + 2)
			shield_flash = 0.4
		"slow":
			slow_t = 10.0
			var target_spd: float = _ball_speed_for_stage()
			for b in balls:
				if not bool(b["stuck"]) and (b["vel"] as Vector2).length() > 1.0:
					b["vel"] = (b["vel"] as Vector2).normalized() * target_spd
		"life":
			lives = mini(6, lives + 1)
	_add_score(75, Vector2(paddle_x + 28.0, PADDLE_Y - 12.0))

func _launch_or_fire() -> void:
	if state == State.READY or state == State.OVER:
		_reset_game(true)
		_release_stuck_balls()
		return
	if state != State.PLAYING:
		return
	var released: bool = _release_stuck_balls()
	if not released and laser_t > 0.0 and laser_cd <= 0.0:
		laser_cd = 0.22
		sfx.play_laser()
		var half: float = paddle_w * 0.5 - 10.0
		lasers.append({"pos": Vector2(paddle_x - half, PADDLE_Y - 14.0), "vy": -660.0})
		lasers.append({"pos": Vector2(paddle_x + half, PADDLE_Y - 14.0), "vy": -660.0})

func _release_stuck_balls() -> bool:
	var any := false
	var spd: float = _ball_speed_for_stage()
	for b in balls:
		if bool(b["stuck"]):
			b["stuck"] = false
			var frac: float = clampf(float(b["stuck_off"]) / maxf(24.0, paddle_w * 0.5), -0.85, 0.85)
			var ang: float = frac * 0.95
			if absf(ang) < 0.08:
				ang = _rng.randf_range(-0.22, 0.22)
			b["vel"] = Vector2(sin(ang), -cos(ang)) * spd
			any = true
	if any:
		sfx.play_bounce(1.15)
	return any

func _hit_brick(idx: int, dmg: int, from_explosion: bool = false) -> void:
	if idx < 0 or idx >= bricks.size():
		return
	var br: Dictionary = bricks[idx]
	var kind: int = int(br["kind"])
	if kind == 9 and not from_explosion:
		# Indestructible titanium bumper sparks
		br["flash"] = 0.22
		sfx.play_click(0.75)
		_explode(Vector2(float(br["x"]) + float(br["w"]) * 0.5, float(br["y"]) + float(br["h"]) * 0.5), Color(0.85, 0.92, 1.0), 5, 130.0)
		return
	if kind == 9:
		return

	br["hp"] = int(br["hp"]) - dmg
	br["flash"] = 0.18
	var center := Vector2(float(br["x"]) + float(br["w"]) * 0.5, float(br["y"]) + float(br["h"]) * 0.5)
	if int(br["hp"]) > 0:
		sfx.play_click(1.0 + float(int(br["max_hp"]) - int(br["hp"])) * 0.18)
		_explode(center, _brick_color(kind), 6, 140.0)
		return

	# Brick shattered!
	var pts: int = int(br["pts"])
	var col: Color = _brick_color(kind)
	bricks.remove_at(idx)
	combo += 1
	var mult: int = mini(5, 1 + combo / 4)
	var awarded: int = pts * mult
	var tag: String = "+%d x%d!" % [awarded, mult] if mult > 1 else "+%d" % awarded
	_add_score(awarded, center - Vector2(18.0, 0.0), tag)
	_explode(center, col, 16 if kind == 7 else 11, 260.0 if kind == 7 else 200.0)
	_maybe_drop_powerup(center, kind)

	if kind == 7:
		# Nitro-Ice explosive chain reaction (3x3 radius)!
		shake = maxf(shake, 8.5)
		sfx.play_explosion()
		_explode(center, Color(1.0, 0.85, 0.35), 24, 320.0)
		var bi: int = bricks.size() - 1
		while bi >= 0:
			var nb: Dictionary = bricks[bi]
			var nc := Vector2(float(nb["x"]) + float(nb["w"]) * 0.5, float(nb["y"]) + float(nb["h"]) * 0.5)
			if nc.distance_to(center) <= 94.0:
				_hit_brick(bi, 3, true)
				bi = mini(bi, bricks.size())
			bi -= 1
	else:
		shake = maxf(shake, 2.2)
		sfx.play_bounce(clampf(0.95 + float(combo) * 0.035, 0.95, 1.85))

func _count_breakable_bricks() -> int:
	var n: int = 0
	for br in bricks:
		if int(br["kind"]) != 9:
			n += 1
	return n

func _viewport_origin() -> Vector2:
	var vp: Vector2 = get_viewport_rect().size
	return Vector2((vp.x - FIELD_W) * 0.5, (vp.y - FIELD_H) * 0.5)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_using_mouse = true
		var local_x: float = event.position.x - _viewport_origin().x
		var half: float = paddle_w * 0.5
		paddle_x = clampf(local_x, WALL_L + half, WALL_R - half)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_launch_or_fire()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_P, KEY_ESCAPE:
				if state == State.PLAYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.PLAYING
			KEY_R, KEY_F2:
				_reset_game(true)
			KEY_SPACE, KEY_ENTER:
				_launch_or_fire()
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
				_launch_or_fire()
			JOY_BUTTON_START:
				if state == State.PLAYING: state = State.PAUSED
				elif state == State.PAUSED: state = State.PLAYING
				elif state in [State.READY, State.OVER]: _reset_game(true)
			JOY_BUTTON_BACK:
				_reset_game(true)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	paddle_flash = maxf(0.0, paddle_flash - dt)
	shield_flash = maxf(0.0, shield_flash - dt)
	laser_cd = maxf(0.0, laser_cd - dt)

	for s in stars:
		s["y"] = float(s["y"]) + float(s["spd"]) * dt
		if float(s["y"]) > FIELD_H:
			s["y"] = WALL_T
			s["x"] = _rng.randf_range(WALL_L, WALL_R)

	# Particles & floating popups always animate
	var pi: int = particles.size() - 1
	while pi >= 0:
		particles[pi]["life"] = float(particles[pi]["life"]) - dt
		if float(particles[pi]["life"]) <= 0.0:
			particles.remove_at(pi)
		else:
			particles[pi]["pos"] = (particles[pi]["pos"] as Vector2) + (particles[pi]["vel"] as Vector2) * dt
			particles[pi]["vel"] = (particles[pi]["vel"] as Vector2) * 0.95
		pi -= 1

	var fi: int = popups.size() - 1
	while fi >= 0:
		popups[fi]["life"] = float(popups[fi]["life"]) - dt
		if float(popups[fi]["life"]) <= 0.0:
			popups.remove_at(fi)
		else:
			var fp: Vector2 = popups[fi]["pos"]
			fp.y -= dt * 36.0
			popups[fi]["pos"] = fp
		fi -= 1

	if state == State.STAGE_CLEAR:
		stage_clear_t -= dt
		if stage_clear_t <= 0.0:
			stage += 1
			combo = 0
			lasers.clear()
			powerups.clear()
			_build_stage(stage)
			_spawn_stuck_ball()
			state = State.PLAYING
		return

	if state != State.PLAYING:
		return

	# Upgrade timers
	if laser_t > 0.0: laser_t = maxf(0.0, laser_t - dt)
	if fire_t > 0.0: fire_t = maxf(0.0, fire_t - dt)
	if catch_t > 0.0: catch_t = maxf(0.0, catch_t - dt)
	if wide_t > 0.0:
		wide_t = maxf(0.0, wide_t - dt)
		target_paddle_w = WIDE_PADDLE_W if wide_t > 0.0 else BASE_PADDLE_W
	if slow_t > 0.0:
		var was_slow: bool = true
		slow_t = maxf(0.0, slow_t - dt)
		if was_slow and slow_t <= 0.0:
			var norm_spd: float = _ball_speed_for_stage()
			for b in balls:
				if not bool(b["stuck"]) and (b["vel"] as Vector2).length() > 1.0:
					b["vel"] = (b["vel"] as Vector2).normalized() * norm_spd

	paddle_w = lerpf(paddle_w, target_paddle_w, minf(1.0, dt * 10.0))

	# Keyboard / Gamepad paddle steering
	var move: float = 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		move -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		move += 1.0
	var axis: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	if absf(axis) > 0.2:
		move = clampf(move + axis, -1.0, 1.0)
	if absf(move) > 0.01:
		_using_mouse = false
		paddle_x += move * 580.0 * dt
	var half: float = paddle_w * 0.5
	paddle_x = clampf(paddle_x, WALL_L + half, WALL_R - half)

	# Hold Space or Left Mouse with Twin Lasers for smooth auto-fire
	if laser_t > 0.0 and (Input.is_key_pressed(KEY_SPACE) or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or Input.is_joy_button_pressed(0, JOY_BUTTON_A)):
		var has_stuck := false
		for b in balls:
			if bool(b["stuck"]):
				has_stuck = true
		if not has_stuck:
			_launch_or_fire()

	# Move patrolling bricks & decay hit flash
	for br in bricks:
		br["flash"] = maxf(0.0, float(br["flash"]) - dt)
		var vx: float = float(br["vx"])
		if absf(vx) > 0.1:
			var nx: float = float(br["x"]) + vx * dt
			var bw: float = float(br["w"])
			if nx < WALL_L + 6.0:
				nx = WALL_L + 6.0
				br["vx"] = absf(vx)
			elif nx + bw > WALL_R - 6.0:
				nx = WALL_R - 6.0 - bw
				br["vx"] = -absf(vx)
			else:
				# Bounce off neighboring bricks in same row
				for other in bricks:
					if other == br or absf(float(other["y"]) - float(br["y"])) > 4.0:
						continue
					var ox: float = float(other["x"])
					var ow: float = float(other["w"])
					if nx < ox + ow + 2.0 and nx + bw > ox - 2.0:
						br["vx"] = -vx
						nx = float(br["x"])
						break
			br["x"] = nx

	# Step twin lasers
	var li: int = lasers.size() - 1
	while li >= 0:
		var lp: Vector2 = lasers[li]["pos"]
		lp.y += float(lasers[li]["vy"]) * dt
		lasers[li]["pos"] = lp
		var hit_any := false
		if lp.y < WALL_T:
			hit_any = true
		else:
			for bi in range(bricks.size() - 1, -1, -1):
				var br: Dictionary = bricks[bi]
				if lp.x >= float(br["x"]) and lp.x <= float(br["x"]) + float(br["w"]) and lp.y >= float(br["y"]) and lp.y <= float(br["y"]) + float(br["h"]):
					_hit_brick(bi, 1, false)
					hit_any = true
					break
		if hit_any:
			lasers.remove_at(li)
		li -= 1

	# Step falling power-up capsules
	var ui: int = powerups.size() - 1
	while ui >= 0:
		var pu: Dictionary = powerups[ui]
		var pp: Vector2 = pu["pos"]
		pp.y += float(pu["vy"]) * dt
		pu["pos"] = pp
		if absf(pp.y - PADDLE_Y) < 20.0 and absf(pp.x - paddle_x) < paddle_w * 0.5 + 18.0:
			_apply_powerup(str(pu["type"]))
			powerups.remove_at(ui)
		elif pp.y > FIELD_H + 24.0:
			powerups.remove_at(ui)
		ui -= 1

	# Step balls (sub-stepped for crisp anti-tunneling collision!)
	var target_spd: float = _ball_speed_for_stage()
	var bi_idx: int = balls.size() - 1
	while bi_idx >= 0:
		var b: Dictionary = balls[bi_idx]
		if bool(b["stuck"]):
			var off: float = clampf(float(b["stuck_off"]), -paddle_w * 0.42, paddle_w * 0.42)
			b["stuck_off"] = off
			b["pos"] = Vector2(paddle_x + off, PADDLE_Y - PADDLE_H * 0.5 - BALL_R - 1.0)
			bi_idx -= 1
			continue

		var pos: Vector2 = b["pos"]
		var vel: Vector2 = b["vel"]
		if vel.length() > 1.0:
			vel = vel.normalized() * target_spd
		var trail: Array = b["trail"]
		trail.append(pos)
		if trail.size() > (12 if fire_t > 0.0 else 7):
			trail.remove_at(0)

		var substeps: int = 3
		var sub_dt: float = dt / float(substeps)
		var lost_ball := false
		for _s in substeps:
			pos += vel * sub_dt

			# Walls
			if pos.x - BALL_R < WALL_L:
				pos.x = WALL_L + BALL_R
				vel.x = absf(vel.x)
				sfx.play_bounce(0.88)
			elif pos.x + BALL_R > WALL_R:
				pos.x = WALL_R - BALL_R
				vel.x = -absf(vel.x)
				sfx.play_bounce(0.88)
			if pos.y - BALL_R < WALL_T:
				pos.y = WALL_T + BALL_R
				vel.y = absf(vel.y)
				sfx.play_bounce(0.92)

			# Paddle collision
			if vel.y > 0.0 and pos.y + BALL_R >= PADDLE_Y - PADDLE_H * 0.5 and pos.y - BALL_R <= PADDLE_Y + PADDLE_H * 0.5:
				if pos.x >= paddle_x - paddle_w * 0.5 - BALL_R and pos.x <= paddle_x + paddle_w * 0.5 + BALL_R:
					combo = 0
					paddle_flash = 0.14
					if catch_t > 0.0:
						b["stuck"] = true
						b["stuck_off"] = clampf(pos.x - paddle_x, -paddle_w * 0.42, paddle_w * 0.42)
						pos = Vector2(paddle_x + float(b["stuck_off"]), PADDLE_Y - PADDLE_H * 0.5 - BALL_R - 1.0)
						vel = Vector2.ZERO
						sfx.play_click(1.2)
						break
					else:
						var rel: float = clampf((pos.x - paddle_x) / (paddle_w * 0.5), -1.0, 1.0)
						var ang: float = rel * 1.12
						vel = Vector2(sin(ang), -cos(ang)) * target_spd
						pos.y = PADDLE_Y - PADDLE_H * 0.5 - BALL_R - 0.5
						sfx.play_bounce(1.05)

			# Bottom cryo shield or pit
			if pos.y + BALL_R >= FIELD_H - 12.0:
				if shield_hp > 0:
					shield_hp -= 1
					shield_flash = 0.45
					pos.y = FIELD_H - 12.0 - BALL_R
					vel.y = -absf(vel.y)
					sfx.play_powerup()
					_explode(Vector2(pos.x, FIELD_H - 12.0), Color(0.45, 0.92, 1.0), 14, 190.0)
				elif pos.y - BALL_R > FIELD_H + 10.0:
					lost_ball = true
					break

			# Brick collisions
			for k in range(bricks.size() - 1, -1, -1):
				var br: Dictionary = bricks[k]
				var rx: float = float(br["x"])
				var ry: float = float(br["y"])
				var rw: float = float(br["w"])
				var rh: float = float(br["h"])
				var closest := Vector2(clampf(pos.x, rx, rx + rw), clampf(pos.y, ry, ry + rh))
				var diff: Vector2 = pos - closest
				if diff.length_squared() <= BALL_R * BALL_R:
					var is_titanium: bool = (int(br["kind"]) == 9)
					var piercing: bool = (fire_t > 0.0) and not is_titanium
					if not piercing:
						var cx: float = rx + rw * 0.5
						var cy: float = ry + rh * 0.5
						var ox: float = (rw * 0.5 + BALL_R) - absf(pos.x - cx)
						var oy: float = (rh * 0.5 + BALL_R) - absf(pos.y - cy)
						if ox < oy:
							vel.x = absf(vel.x) if pos.x > cx else -absf(vel.x)
							pos.x += ox if pos.x > cx else -ox
						else:
							vel.y = absf(vel.y) if pos.y > cy else -absf(vel.y)
							pos.y += oy if pos.y > cy else -oy
						# Guard against near-horizontal stall
						if absf(vel.y) < target_spd * 0.24:
							vel.y = (1.0 if vel.y >= 0.0 else -1.0) * target_spd * 0.26
							vel = vel.normalized() * target_spd
					_hit_brick(k, 3 if piercing else 1, false)
					if not piercing:
						break

		if lost_ball:
			balls.remove_at(bi_idx)
		else:
			b["pos"] = pos
			b["vel"] = vel
		bi_idx -= 1

	# Check life loss
	if balls.is_empty():
		lives -= 1
		combo = 0
		shake = 9.0
		_clear_upgrades()
		if lives <= 0:
			state = State.OVER
			sfx.play_lose()
		else:
			sfx.play_hit()
			_spawn_stuck_ball()
		return

	# Check stage clear
	if _count_breakable_bricks() == 0:
		state = State.STAGE_CLEAR
		stage_clear_t = 1.9
		sfx.play_win()
		_add_score(400 + stage * 100, Vector2(FIELD_W * 0.5 - 60.0, FIELD_H * 0.45), "STAGE CLEAR +%d!" % (400 + stage * 100))
		_explode(Vector2(FIELD_W * 0.5, FIELD_H * 0.40), Color(0.45, 0.98, 1.0), 28, 300.0)

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var origin: Vector2 = _viewport_origin()
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var base: Vector2 = origin + sh

	# Deep polar background
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.020, 0.040, 0.088))

	# Aurora shimmer inside arena
	var arena := Rect2(base.x + WALL_L, base.y + WALL_T, WALL_R - WALL_L, FIELD_H - WALL_T - 8.0)
	draw_rect(arena, Color(0.028, 0.062, 0.132))
	for a in 2:
		var pts := PackedVector2Array()
		for i in 16:
			var x: float = arena.position.x + float(i) / 15.0 * arena.size.x
			var y: float = arena.position.y + 72.0 + float(a) * 58.0 + sin(float(i) * 0.55 + elapsed * (0.8 + float(a) * 0.35)) * 22.0
			pts.append(Vector2(x, y))
		draw_polyline(pts, Color(0.20, 0.88, 0.72, 0.08) if a == 0 else Color(0.38, 0.62, 1.0, 0.07), 24.0)

	for s in stars:
		draw_circle(base + Vector2(float(s["x"]), float(s["y"])), float(s["r"]), Color(0.84, 0.94, 1.0, 0.45))

	# Arena ice walls (left, right, top)
	var wall_col := Color(0.24, 0.58, 0.82)
	var wall_hi := Color(0.62, 0.92, 1.0, 0.78)
	draw_rect(Rect2(base.x + WALL_L - 8.0, base.y + WALL_T - 8.0, 8.0, FIELD_H - WALL_T), wall_col)
	draw_rect(Rect2(base.x + WALL_R, base.y + WALL_T - 8.0, 8.0, FIELD_H - WALL_T), wall_col)
	draw_rect(Rect2(base.x + WALL_L - 8.0, base.y + WALL_T - 8.0, WALL_R - WALL_L + 16.0, 8.0), wall_col)
	draw_rect(Rect2(base.x + WALL_L, base.y + WALL_T, WALL_R - WALL_L, FIELD_H - WALL_T - 8.0), wall_hi, false, 1.8)

	# Cryo Safety Shield across bottom pit
	if shield_hp > 0:
		var sy: float = base.y + FIELD_H - 12.0
		var sa: float = 0.55 + 0.25 * sin(elapsed * 8.0) + shield_flash
		var scol := Color(0.38, 0.94, 1.0, clampf(sa, 0.3, 1.0)) if shield_hp >= 2 else Color(1.0, 0.72, 0.30, clampf(sa, 0.3, 1.0))
		draw_rect(Rect2(base.x + WALL_L + 2.0, sy - 3.0, WALL_R - WALL_L - 4.0, 6.0), scol)
		draw_line(Vector2(base.x + WALL_L + 2.0, sy), Vector2(base.x + WALL_R - 2.0, sy), Color.WHITE, 1.5)

	# Draw Bricks
	for br in bricks:
		var r := Rect2(base.x + float(br["x"]), base.y + float(br["y"]), float(br["w"]), float(br["h"]))
		var kind: int = int(br["kind"])
		var col: Color = _brick_color(kind)
		if float(br["flash"]) > 0.0:
			col = col.lerp(Color.WHITE, minf(1.0, float(br["flash"]) * 5.0))
		draw_rect(r, col)
		# Crisp beveled glacier highlight & bottom shadow
		draw_rect(Rect2(r.position, Vector2(r.size.x, 4.0)), col.lightened(0.32))
		draw_rect(Rect2(r.position + Vector2(0.0, r.size.y - 4.0), Vector2(r.size.x, 4.0)), col.darkened(0.34))
		draw_rect(r, Color(0.04, 0.09, 0.16, 0.65), false, 1.2)

		if kind == 7:
			# Pulsing Nitro-Ice explosive core!
			var pulse: float = 0.72 + 0.28 * sin(elapsed * 10.0)
			var cc: Vector2 = r.position + r.size * 0.5
			draw_circle(cc, 6.5 * pulse, Color(1.0, 0.90, 0.32))
			draw_circle(cc, 3.2, Color.WHITE)
		elif kind == 9:
			# Titanium rivets
			for rx in [r.position.x + 7.0, r.end.x - 7.0]:
				draw_circle(Vector2(rx, r.position.y + r.size.y * 0.5), 2.5, Color(0.75, 0.84, 0.92))
		elif kind == 10:
			# Patrol arrows
			var cc: Vector2 = r.position + r.size * 0.5
			draw_line(cc + Vector2(-12.0, 0.0), cc + Vector2(12.0, 0.0), Color(0.05, 0.16, 0.22), 2.0)
		elif int(br["hp"]) < int(br["max_hp"]):
			# Visible glacier fracture cracks on damaged armored/gold bricks
			var mid: Vector2 = r.position + r.size * 0.5
			draw_line(r.position + Vector2(12.0, 2.0), mid, Color(0.08, 0.14, 0.22), 1.8)
			draw_line(mid, r.position + Vector2(r.size.x - 14.0, r.size.y - 2.0), Color(0.08, 0.14, 0.22), 1.8)
			draw_line(mid, r.position + Vector2(r.size.x - 20.0, 4.0), Color(0.08, 0.14, 0.22), 1.4)

	# Draw Falling Upgrade Capsules
	for pu in powerups:
		var pp: Vector2 = base + (pu["pos"] as Vector2)
		var meta: Dictionary = POWERUP_META[str(pu["type"])]
		var col: Color = meta["col"]
		var glow: float = 0.75 + 0.25 * sin(elapsed * 9.0 + float(pu["phase"]))
		draw_circle(pp, 18.0, Color(col.r, col.g, col.b, 0.20 * glow))
		var cap := Rect2(pp.x - 19.0, pp.y - 10.0, 38.0, 20.0)
		draw_rect(cap, col.darkened(0.12))
		draw_rect(Rect2(cap.position, Vector2(cap.size.x, 5.0)), col.lightened(0.35))
		draw_rect(cap, Color.WHITE, false, 1.5)
		draw_string(_font, pp + Vector2(-5.0, 5.0), str(meta["tag"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.04, 0.08, 0.14))

	# Draw Twin Lasers
	for l in lasers:
		var lp: Vector2 = base + (l["pos"] as Vector2)
		draw_rect(Rect2(lp.x - 2.5, lp.y - 12.0, 5.0, 18.0), Color(1.0, 0.42, 0.45))
		draw_rect(Rect2(lp.x - 1.0, lp.y - 12.0, 2.0, 16.0), Color(1.0, 0.94, 0.86))

	# Draw Paddle (arctic hover-sled with optional Twin Laser pods / Magnet glow / Wide trim)
	var px: float = base.x + paddle_x
	var py: float = base.y + PADDLE_Y
	var half: float = paddle_w * 0.5
	var p_col := Color(0.32, 0.84, 1.0)
	if wide_t > 0.0: p_col = Color(0.34, 0.94, 0.62)
	if catch_t > 0.0: p_col = Color(0.78, 0.52, 1.0)
	if laser_t > 0.0: p_col = Color(1.0, 0.46, 0.44)
	if paddle_flash > 0.0:
		p_col = p_col.lerp(Color.WHITE, minf(1.0, paddle_flash * 3.0))

	if catch_t > 0.0:
		draw_rect(Rect2(px - half + 4.0, py - PADDLE_H * 0.5 - 4.0, paddle_w - 8.0, 4.0), Color(0.84, 0.62, 1.0, 0.65 + 0.25 * sin(elapsed * 12.0)))

	draw_rect(Rect2(px - half, py - PADDLE_H * 0.5, paddle_w, PADDLE_H), p_col)
	draw_rect(Rect2(px - half + 8.0, py - PADDLE_H * 0.5 + 2.0, paddle_w - 16.0, 5.0), p_col.lightened(0.38))
	draw_rect(Rect2(px - half, py - PADDLE_H * 0.5, 10.0, PADDLE_H), Color(0.92, 0.96, 1.0))
	draw_rect(Rect2(px + half - 10.0, py - PADDLE_H * 0.5, 10.0, PADDLE_H), Color(0.92, 0.96, 1.0))
	# Cute Pengy emblem center gem on paddle
	draw_circle(Vector2(px, py), 5.5, Color(0.10, 0.16, 0.28))
	draw_circle(Vector2(px, py + 1.0), 3.0, Color.WHITE)
	draw_circle(Vector2(px, py - 1.5), 1.8, Color(1.0, 0.62, 0.16))

	if laser_t > 0.0:
		# Mounted twin ice-laser cannons!
		for side in [-1.0, 1.0]:
			var cx: float = px + side * (half - 10.0)
			draw_rect(Rect2(cx - 4.0, py - PADDLE_H * 0.5 - 9.0, 8.0, 10.0), Color(0.96, 0.98, 1.0))
			draw_rect(Rect2(cx - 2.0, py - PADDLE_H * 0.5 - 12.0, 4.0, 5.0), Color(1.0, 0.34, 0.38))

	# Draw Balls + Trails
	var is_fire: bool = fire_t > 0.0
	for b in balls:
		var trail: Array = b["trail"]
		for ti in trail.size():
			var frac: float = float(ti + 1) / float(maxi(1, trail.size()))
			var tc: Color = Color(1.0, 0.48, 0.14, frac * 0.52) if is_fire else Color(0.45, 0.92, 1.0, frac * 0.35)
			draw_circle(base + (trail[ti] as Vector2), BALL_R * frac * 0.92, tc)
		var bp: Vector2 = base + (b["pos"] as Vector2)
		if is_fire:
			draw_circle(bp, BALL_R * 1.45, Color(1.0, 0.45, 0.12, 0.35))
			draw_circle(bp, BALL_R, Color(1.0, 0.62, 0.18))
			draw_circle(bp, BALL_R * 0.52, Color(1.0, 0.96, 0.72))
		else:
			draw_circle(bp, BALL_R * 1.32, Color(0.42, 0.92, 1.0, 0.25))
			draw_circle(bp, BALL_R, Color(0.92, 0.98, 1.0))
			draw_circle(bp + Vector2(-2.2, -2.2), BALL_R * 0.32, Color.WHITE)

	# Particles & Popups
	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle(base + (pt["pos"] as Vector2), float(pt["r"]), pc)
	for fl in popups:
		var fc: Color = fl["col"]
		fc.a = clampf(float(fl["life"]) * 1.5, 0.0, 1.0)
		draw_string(_font, base + (fl["pos"] as Vector2), str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, fc)

	# Top HUD
	draw_rect(Rect2(0.0, 0.0, vp.x, origin.y + WALL_T - 10.0), Color(0.022, 0.044, 0.095))
	var hud_y: float = maxf(26.0, origin.y + 30.0)
	draw_string(_font, Vector2(origin.x + WALL_L, hud_y), "SCORE %06d   BEST %06d   STAGE %d   LIVES %d" % [score, best, stage, lives], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)

	# Active upgrade pills on top-right of HUD
	var pills: Array[Dictionary] = []
	if laser_t > 0.0: pills.append({"txt": "LASER %.0fs" % laser_t, "col": POWERUP_META["laser"]["col"]})
	if fire_t > 0.0: pills.append({"txt": "FIRE %.0fs" % fire_t, "col": POWERUP_META["fire"]["col"]})
	if wide_t > 0.0: pills.append({"txt": "WIDE %.0fs" % wide_t, "col": POWERUP_META["wide"]["col"]})
	if catch_t > 0.0: pills.append({"txt": "CATCH %.0fs" % catch_t, "col": POWERUP_META["catch"]["col"]})
	if slow_t > 0.0: pills.append({"txt": "SLOW %.0fs" % slow_t, "col": POWERUP_META["slow"]["col"]})
	if shield_hp > 0: pills.append({"txt": "SHIELD x%d" % shield_hp, "col": POWERUP_META["shield"]["col"]})
	var pill_x: float = origin.x + WALL_R
	for p in pills:
		var tw: float = _font.get_string_size(str(p["txt"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 14.0
		pill_x -= tw + 6.0
		var pr := Rect2(pill_x, hud_y - 16.0, tw, 22.0)
		var pc: Color = p["col"]
		draw_rect(pr, Color(pc.r, pc.g, pc.b, 0.22))
		draw_rect(pr, pc, false, 1.4)
		draw_string(_font, pr.position + Vector2(7.0, 15.0), str(p["txt"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, pc)

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 10.0), remix_notice, 12, Color(0.55, 0.96, 0.78))

	# Overlays
	if state == State.READY:
		_draw_overlay(vp, "GLACIER BREAKER", "Smash 8 arctic brick fortresses with multiball, twin lasers,\nmagma fireballs, frost magnet catch, cryo shields & nitro chains!\nMouse / Arrows / Gamepad to steer · Click / Space to launch & fire")
	elif state == State.PAUSED:
		_draw_overlay(vp, "PAUSED", "Press P / Esc to resume · R to restart · G: Remix in Godot")
	elif state == State.STAGE_CLEAR:
		_draw_overlay(vp, "STAGE %d CLEARED!" % stage, "Get ready for Stage %d..." % (stage + 1))
	elif state == State.OVER:
		_draw_overlay(vp, "GAME OVER", "Score %d (Best %d) · Reached Stage %d\nClick / Space / A to play again · G: Remix in Godot" % [score, best, stage])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.66))
	var r := Rect2(vp.x * 0.5 - 295.0, vp.y * 0.30, 590.0, 154.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.38, 0.92, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
