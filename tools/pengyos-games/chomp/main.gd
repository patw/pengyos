extends Node2D
## Krill Chomp — Pac-Man-style arctic ice-maze arcade game (Godot 4.8).
## Classic 21x23 symmetrical glacier maze with 4 distinct Predator AIs
## (Polar Bear, Leopard Seal, Orca, Snow Fox), Aurora Power Orbs, warp tunnels,
## bonus Arctic Fish, buttery input-buffered controls, and procedural audio.
## Controls: Arrows / WASD / Gamepad to steer · Space / Enter: Start
## P / Esc: Pause · R / F2: Restart · M: Mute · F11: Fullscreen · G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "chomp"
const FIELD_W := 900.0
const FIELD_H := 680.0
const COLS := 21
const ROWS := 23
const TILE := 26.0
const MAZE_W := float(COLS) * TILE
const MAZE_H := float(ROWS) * TILE
const MAZE_X0 := (FIELD_W - MAZE_W) * 0.5
const MAZE_Y0 := 46.0

const TUNNEL_ROW := 10
const DEN_GATE_TILE := Vector2i(10, 9)
const DEN_ENTRY_TILE := Vector2i(10, 8)
const DEN_CENTER := Vector2(10.5, 10.5)
const BONUS_POS := Vector2(10.5, 13.5)
const PENGY_START := Vector2(10.5, 17.5)
const EXTRA_LIFE_SCORE := 10000

# Classic-proportioned symmetrical 21x23 icy maze (zero dead ends)
const MAZE_TEMPLATE: Array[String] = [
	"#####################",
	"#.........#.........#",
	"#.###.###.#.###.###.#",
	"#o###.###.#.###.###o#",
	"#...................#",
	"#.###.#.#####.#.###.#",
	"#.....#...#...#.....#",
	"#####.### # ###.#####",
	"#####.#       #.#####",
	"#####.# ##-## #.#####",
	"     .  #HHH#  .     ",
	"#####.# #HHH# #.#####",
	"#####.# ##### #.#####",
	"#####.#   B   #.#####",
	"#####.# ##### #.#####",
	"#.........#.........#",
	"#.###.###.#.###.###.#",
	"#o..#.....P.....#..o#",
	"###.#.#.#####.#.#.###",
	"#.....#...#...#.....#",
	"#.#######.#.#######.#",
	"#...................#",
	"#####################",
]

enum State { READY, PLAYING, DYING, LEVEL_CLEAR, PAUSED, OVER }
enum PredMode { IN_DEN, EXITING, ACTIVE, FRIGHTENED, EATEN, ENTERING }

const DIRS: Array[Vector2i] = [
	Vector2i(0, -1),  # Up
	Vector2i(-1, 0),  # Left
	Vector2i(0, 1),   # Down
	Vector2i(1, 0),   # Right
]

const BONUS_ITEMS: Array[Dictionary] = [
	{"name": "KRILL CLUSTER", "pts": 100, "col": Color(1.0, 0.52, 0.42), "accent": Color(1.0, 0.84, 0.62)},
	{"name": "SILVER SARDINE", "pts": 300, "col": Color(0.74, 0.90, 1.0), "accent": Color(0.32, 0.72, 1.0)},
	{"name": "FROST TROUT", "pts": 500, "col": Color(0.36, 0.94, 0.76), "accent": Color(0.86, 1.0, 0.94)},
	{"name": "AURORA SALMON", "pts": 700, "col": Color(1.0, 0.48, 0.68), "accent": Color(0.45, 0.94, 0.96)},
	{"name": "GLACIER COD", "pts": 1000, "col": Color(0.56, 0.68, 1.0), "accent": Color(1.0, 0.88, 0.42)},
	{"name": "GOLDEN SHRIMP", "pts": 2000, "col": Color(1.0, 0.82, 0.22), "accent": Color(1.0, 0.96, 0.72)},
]

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var state: int = State.READY
var score: int = 0
var best: int = 0
var level: int = 1
var lives: int = 3
var extra_life_awarded: bool = false

# Maze state: tiles holds base layout chars; pellets holds 0=none, 1=krill, 2=aurora orb
var tiles: Array[String] = []
var pellets: Array[PackedInt32Array] = []
var total_pellets: int = 0
var remaining_pellets: int = 0
var pellets_eaten_level: int = 0

# Pengy state
var pengy_pos: Vector2 = PENGY_START
var pengy_dir: Vector2i = Vector2i.ZERO
var pengy_next_dir: Vector2i = Vector2i.ZERO
var pengy_facing: Vector2i = Vector2i(-1, 0)
var mouth_phase: float = 0.0
var waka_toggle: bool = false
var dying_t: float = 0.0

# Predators & global AI wave state
var predators: Array[Dictionary] = []
var wave_idx: int = 0
var wave_t: float = 7.0
var is_scatter: bool = true
var fright_t: float = 0.0
var fright_dur: float = 7.5
var chomp_combo: int = 0
var chomp_freeze_t: float = 0.0

# Bonus fish state
var bonus_active: bool = false
var bonus_t: float = 0.0
var bonus_spawns_done: int = 0
var bonus_collected_count: int = 0

# Juice, animation & UI timers
var elapsed: float = 0.0
var level_clear_t: float = 0.0
var ready_banner_t: float = 0.0
var shake: float = 0.0
var flash_alpha: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0

var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var stars: Array[Dictionary] = []


func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Krill Chomp")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	for _i in 64:
		stars.append({
			"x": _rng.randf_range(0.0, FIELD_W),
			"y": _rng.randf_range(0.0, FIELD_H),
			"spd": _rng.randf_range(8.0, 26.0),
			"r": _rng.randf_range(0.8, 2.0),
			"phase": _rng.randf_range(0.0, TAU),
		})
	_reset_game(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()


func _run_smoke_test() -> void:
	# Verify maze dimensions, symmetry, and full BFS reachability
	assert(MAZE_TEMPLATE.size() == ROWS, "Unexpected row count")
	for r in ROWS:
		var row_s: String = MAZE_TEMPLATE[r]
		assert(row_s.length() == COLS, "Row %d length mismatch" % r)
		for c in COLS:
			assert(row_s.substr(c, 1) == row_s.substr(COLS - 1 - c, 1), "Asymmetry at (%d,%d)" % [c, r])
	# BFS reachability from Pengy start to every pellet
	var visited: Dictionary = {}
	var start_t := Vector2i(int(PENGY_START.x), int(PENGY_START.y))
	var queue: Array[Vector2i] = [start_t]
	visited[start_t] = true
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		for d in DIRS:
			var nx: int = cur.x + d.x
			var ny: int = cur.y + d.y
			if ny == TUNNEL_ROW:
				if nx < 0:
					nx = COLS - 1
				elif nx >= COLS:
					nx = 0
			var nt := Vector2i(nx, ny)
			if not visited.has(nt) and _is_pengy_walkable(nx, ny):
				visited[nt] = true
				queue.append(nt)
	var reachable_pellets: int = 0
	for r in ROWS:
		for c in COLS:
			if pellets[r][c] > 0:
				assert(visited.has(Vector2i(c, r)), "Unreachable pellet at (%d,%d)" % [c, r])
				reachable_pellets += 1
	assert(reachable_pellets == total_pellets and total_pellets > 100, "Pellet count mismatch")

	# Step game logic cleanly
	_reset_game(true)
	ready_banner_t = 0.0
	pengy_next_dir = Vector2i(-1, 0)
	for _i in 35:
		_step(1.0 / 60.0)
	# Test Aurora Power Orb trigger & frightened predator transition
	_trigger_aurora_orb(pengy_pos)
	for _i in 20:
		_step(1.0 / 60.0)
	assert(predators.size() == 4, "Predators not spawned")
	assert(fright_t > 0.0, "Frightened mode failed to activate")
	print("SMOKE_OK chomp level=%d pellets=%d remaining=%d score=%d predators=%d" % [level, total_pellets, remaining_pellets, score, predators.size()])
	get_tree().quit(0)


func _reset_game(start_immediately: bool) -> void:
	score = 0
	level = 1
	lives = 3
	extra_life_awarded = false
	bonus_collected_count = 0
	particles.clear()
	popups.clear()
	_build_level(level)
	state = State.PLAYING if start_immediately else State.READY
	ready_banner_t = 1.0 if start_immediately else 0.0


func _build_level(lvl: int) -> void:
	tiles.clear()
	pellets.clear()
	total_pellets = 0
	remaining_pellets = 0
	pellets_eaten_level = 0
	bonus_active = false
	bonus_t = 0.0
	bonus_spawns_done = 0
	for r in ROWS:
		var row_s: String = MAZE_TEMPLATE[r]
		tiles.append(row_s)
		var prow := PackedInt32Array()
		prow.resize(COLS)
		for c in COLS:
			var ch: String = row_s.substr(c, 1)
			if ch == ".":
				prow[c] = 1
				total_pellets += 1
			elif ch == "o":
				prow[c] = 2
				total_pellets += 1
			else:
				prow[c] = 0
		pellets.append(prow)
	remaining_pellets = total_pellets
	fright_dur = maxf(2.4, 7.6 - float(lvl - 1) * 0.85)
	_reset_round_positions()


func _reset_round_positions() -> void:
	pengy_pos = PENGY_START
	pengy_dir = Vector2i.ZERO
	pengy_next_dir = Vector2i.ZERO
	pengy_facing = Vector2i(-1, 0)
	mouth_phase = 0.0
	fright_t = 0.0
	chomp_combo = 0
	chomp_freeze_t = 0.0
	wave_idx = 0
	is_scatter = true
	wave_t = _wave_duration(0)
	_spawn_predators()


func _spawn_predators() -> void:
	var release_scale: float = maxf(0.35, 1.0 - float(level - 1) * 0.14)
	predators.clear()
	predators.append({
		"id": 0,
		"name": "POLAR BEAR",
		"role": "CHASER",
		"pos": Vector2(10.5, 8.5),
		"dir": Vector2i(-1, 0),
		"mode": PredMode.ACTIVE,
		"scatter": Vector2i(COLS - 2, -2),
		"body_col": Color(0.94, 0.97, 1.0),
		"trim_col": Color(1.0, 0.28, 0.34),
		"release_t": 0.0,
		"release_pellets": 0,
		"last_tile": Vector2i(-99, -99),
		"bob_phase": 0.0,
		"fright_immune": false,
	})
	predators.append({
		"id": 1,
		"name": "LEOPARD SEAL",
		"role": "AMBUSHER",
		"pos": Vector2(10.5, 10.5),
		"dir": Vector2i(0, -1),
		"mode": PredMode.EXITING,
		"scatter": Vector2i(1, -2),
		"body_col": Color(1.0, 0.66, 0.20),
		"trim_col": Color(0.92, 0.38, 0.12),
		"release_t": 0.0,
		"release_pellets": 0,
		"last_tile": Vector2i(-99, -99),
		"bob_phase": 1.2,
		"fright_immune": false,
	})
	predators.append({
		"id": 2,
		"name": "ORCA",
		"role": "FLANKER",
		"pos": Vector2(9.5, 10.8),
		"dir": Vector2i(0, -1),
		"mode": PredMode.IN_DEN,
		"scatter": Vector2i(COLS - 2, ROWS + 1),
		"body_col": Color(0.42, 0.36, 0.96),
		"trim_col": Color(0.34, 0.92, 1.0),
		"release_t": 2.8 * release_scale,
		"release_pellets": int(14.0 * release_scale),
		"last_tile": Vector2i(-99, -99),
		"bob_phase": 2.5,
		"fright_immune": false,
	})
	predators.append({
		"id": 3,
		"name": "SNOW FOX",
		"role": "SHY STALKER",
		"pos": Vector2(11.5, 10.8),
		"dir": Vector2i(0, 1),
		"mode": PredMode.IN_DEN,
		"scatter": Vector2i(1, ROWS + 1),
		"body_col": Color(1.0, 0.42, 0.78),
		"trim_col": Color(1.0, 0.86, 0.95),
		"release_t": 6.2 * release_scale,
		"release_pellets": int(34.0 * release_scale),
		"last_tile": Vector2i(-99, -99),
		"bob_phase": 4.1,
		"fright_immune": false,
	})


func _wave_duration(idx: int) -> float:
	var scatter_scale: float = maxf(0.45, 1.0 - float(level - 1) * 0.10)
	match idx:
		0: return 7.0 * scatter_scale
		1: return 20.0
		2: return 6.5 * scatter_scale
		3: return 20.0
		4: return 5.0 * scatter_scale
		5: return 20.0
		6: return 4.5 * scatter_scale
		_: return 99999.0


func _tile_char(c: int, r: int) -> String:
	if r < 0 or r >= ROWS:
		return "#"
	if c < 0 or c >= COLS:
		if r == TUNNEL_ROW:
			return " "
		return "#"
	return tiles[r].substr(c, 1)


func _is_pengy_walkable(c: int, r: int) -> bool:
	var ch: String = _tile_char(c, r)
	return ch != "#" and ch != "-" and ch != "H"


func _is_predator_walkable(c: int, r: int, allow_gate: bool) -> bool:
	var ch: String = _tile_char(c, r)
	if ch == "#":
		return false
	if ch == "-" or ch == "H":
		return allow_gate
	return true


func _is_wall_for_draw(c: int, r: int) -> bool:
	if r < 0 or r >= ROWS:
		return false
	if c < 0 or c >= COLS:
		if r == TUNNEL_ROW:
			return false
		if r >= 7 and r <= 14:
			return true
		return false
	return tiles[r].substr(c, 1) == "#"


func _pengy_speed() -> float:
	return minf(8.4, 6.2 + float(level - 1) * 0.30)


func _predator_base_speed() -> float:
	return minf(7.9, 5.45 + float(level - 1) * 0.34)


func _add_score(pts: int, tile_pos: Vector2, label: String = "", col: Color = Color(1.0, 0.92, 0.42)) -> void:
	score += pts
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	if not extra_life_awarded and score >= EXTRA_LIFE_SCORE:
		extra_life_awarded = true
		lives = mini(6, lives + 1)
		sfx.play_win()
		popups.append({
			"pos": Vector2(MAZE_X0 + MAZE_W * 0.5 - 52.0, MAZE_Y0 + MAZE_H * 0.42),
			"text": "1UP! EXTRA LIFE!",
			"col": Color(0.42, 1.0, 0.68),
			"life": 1.8,
		})
	if not label.is_empty():
		var px: Vector2 = _tile_to_field(tile_pos) + Vector2(-18.0, -10.0)
		popups.append({"pos": px, "text": label, "col": col, "life": 1.05})


func _spawn_particles(tile_pos: Vector2, col: Color, count: int = 12, spd_max: float = 180.0) -> void:
	var origin_p: Vector2 = _tile_to_field(tile_pos)
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(35.0, spd_max)
		var ml: float = _rng.randf_range(0.24, 0.54)
		particles.append({
			"pos": origin_p,
			"vel": Vector2(cos(a), sin(a)) * s,
			"r": _rng.randf_range(1.8, 4.6),
			"life": ml,
			"max_life": ml,
			"col": col,
		})


func _tile_to_field(tpos: Vector2) -> Vector2:
	return Vector2(MAZE_X0 + tpos.x * TILE, MAZE_Y0 + tpos.y * TILE)


func _queue_direction(d: Vector2i) -> void:
	if state == State.READY:
		state = State.PLAYING
		ready_banner_t = 0.0
	if state == State.PLAYING:
		pengy_next_dir = d


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		if not event.echo:
			match event.keycode:
				KEY_LEFT, KEY_A:
					_queue_direction(Vector2i(-1, 0))
				KEY_RIGHT, KEY_D:
					_queue_direction(Vector2i(1, 0))
				KEY_UP, KEY_W:
					_queue_direction(Vector2i(0, -1))
				KEY_DOWN, KEY_S:
					_queue_direction(Vector2i(0, 1))
				KEY_SPACE, KEY_ENTER:
					if state == State.READY:
						state = State.PLAYING
						ready_banner_t = 0.0
						pengy_next_dir = Vector2i(-1, 0)
					elif state == State.OVER:
						_reset_game(true)
						ready_banner_t = 0.0
					elif state == State.PAUSED:
						state = State.PLAYING
				KEY_P, KEY_ESCAPE:
					if state == State.PLAYING:
						state = State.PAUSED
					elif state == State.PAUSED:
						state = State.PLAYING
				KEY_R, KEY_F2:
					_reset_game(true)
					ready_banner_t = 0.5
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
			JOY_BUTTON_DPAD_LEFT:
				_queue_direction(Vector2i(-1, 0))
			JOY_BUTTON_DPAD_RIGHT:
				_queue_direction(Vector2i(1, 0))
			JOY_BUTTON_DPAD_UP:
				_queue_direction(Vector2i(0, -1))
			JOY_BUTTON_DPAD_DOWN:
				_queue_direction(Vector2i(0, 1))
			JOY_BUTTON_A:
				if state == State.READY:
					state = State.PLAYING
					ready_banner_t = 0.0
					pengy_next_dir = Vector2i(-1, 0)
				elif state == State.OVER:
					_reset_game(true)
					ready_banner_t = 0.0
			JOY_BUTTON_START:
				if state == State.PLAYING:
					state = State.PAUSED
				elif state == State.PAUSED:
					state = State.PLAYING
				elif state in [State.READY, State.OVER]:
					_reset_game(true)
					ready_banner_t = 0.0
			JOY_BUTTON_BACK:
				_reset_game(true)
				ready_banner_t = 0.5


func _poll_held_input() -> void:
	if state != State.PLAYING:
		return
	var held := Vector2i.ZERO
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		held = Vector2i(-1, 0)
	elif Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		held = Vector2i(1, 0)
	elif Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP):
		held = Vector2i(0, -1)
	elif Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN):
		held = Vector2i(0, 1)
	else:
		var ax: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
		var ay: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
		if absf(ax) > 0.38 or absf(ay) > 0.38:
			if absf(ax) >= absf(ay):
				held = Vector2i(1 if ax > 0.0 else -1, 0)
			else:
				held = Vector2i(0, 1 if ay > 0.0 else -1)
	if held != Vector2i.ZERO:
		pengy_next_dir = held


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_step(dt)
	queue_redraw()


func _step(dt: float) -> void:
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	flash_alpha = maxf(0.0, flash_alpha - dt * 2.8)

	# Ambient snow/stars drift
	for s in stars:
		s["y"] = float(s["y"]) + float(s["spd"]) * dt
		if float(s["y"]) > FIELD_H:
			s["y"] = 0.0
			s["x"] = _rng.randf_range(0.0, FIELD_W)

	# Particles & floating popups always update
	var pi: int = particles.size() - 1
	while pi >= 0:
		particles[pi]["life"] = float(particles[pi]["life"]) - dt
		if float(particles[pi]["life"]) <= 0.0:
			particles.remove_at(pi)
		else:
			particles[pi]["pos"] = (particles[pi]["pos"] as Vector2) + (particles[pi]["vel"] as Vector2) * dt
			particles[pi]["vel"] = (particles[pi]["vel"] as Vector2) * 0.94
		pi -= 1

	var fi: int = popups.size() - 1
	while fi >= 0:
		popups[fi]["life"] = float(popups[fi]["life"]) - dt
		if float(popups[fi]["life"]) <= 0.0:
			popups.remove_at(fi)
		else:
			var fp: Vector2 = popups[fi]["pos"]
			fp.y -= dt * 32.0
			popups[fi]["pos"] = fp
		fi -= 1

	if state == State.DYING:
		dying_t -= dt
		if dying_t <= 0.0:
			lives -= 1
			if lives <= 0:
				state = State.OVER
			else:
				_reset_round_positions()
				ready_banner_t = 1.0
				state = State.PLAYING
		return

	if state == State.LEVEL_CLEAR:
		level_clear_t -= dt
		if level_clear_t <= 0.0:
			level += 1
			_build_level(level)
			ready_banner_t = 1.1
			state = State.PLAYING
		return

	if state != State.PLAYING:
		return

	_poll_held_input()

	if ready_banner_t > 0.0:
		ready_banner_t = maxf(0.0, ready_banner_t - dt)
		return

	if chomp_freeze_t > 0.0:
		chomp_freeze_t = maxf(0.0, chomp_freeze_t - dt)
		return

	# Aurora Power Orb frightened timer & Scatter/Chase wave timer
	if fright_t > 0.0:
		fright_t = maxf(0.0, fright_t - dt)
		if fright_t <= 0.0:
			chomp_combo = 0
			for g in predators:
				if int(g["mode"]) == PredMode.FRIGHTENED:
					g["mode"] = PredMode.ACTIVE
				g["fright_immune"] = false
	else:
		wave_t -= dt
		if wave_t <= 0.0:
			wave_idx += 1
			is_scatter = (wave_idx % 2 == 0)
			wave_t = _wave_duration(wave_idx)
			for g in predators:
				if int(g["mode"]) == PredMode.ACTIVE:
					g["dir"] = -(g["dir"] as Vector2i)
					g["last_tile"] = Vector2i(-99, -99)

	# Bonus fish timer
	if bonus_active:
		bonus_t -= dt
		if bonus_t <= 0.0:
			bonus_active = false

	_step_pengy(dt)
	_check_collectibles()
	if state != State.PLAYING:
		return

	_step_predators(dt)
	_check_predator_collisions()


func _step_pengy(dt: float) -> void:
	var spd: float = _pengy_speed()
	var step_dist: float = spd * dt

	# Instant 180-degree reversal mid-corridor!
	if pengy_next_dir != Vector2i.ZERO and pengy_dir != Vector2i.ZERO and pengy_next_dir == -pengy_dir:
		pengy_dir = pengy_next_dir
		pengy_facing = pengy_dir

	var tc: int = int(floorf(pengy_pos.x))
	var tr: int = int(floorf(pengy_pos.y))
	var cx: float = float(tc) + 0.5
	var cy: float = float(tr) + 0.5

	# If stopped, try starting in buffered direction immediately
	if pengy_dir == Vector2i.ZERO and pengy_next_dir != Vector2i.ZERO:
		if _is_pengy_walkable(tc + pengy_next_dir.x, tr + pengy_next_dir.y):
			pengy_dir = pengy_next_dir
			pengy_facing = pengy_dir

	# Cornering & buffered perpendicular turn check
	if pengy_next_dir != Vector2i.ZERO and pengy_next_dir != pengy_dir:
		if _is_pengy_walkable(tc + pengy_next_dir.x, tr + pengy_next_dir.y):
			var can_turn := false
			if pengy_dir.x != 0:
				var dist_to_c: float = (cx - pengy_pos.x) * float(pengy_dir.x)
				if absf(pengy_pos.x - cx) <= 0.28 or (dist_to_c >= -0.02 and dist_to_c <= step_dist):
					can_turn = true
			elif pengy_dir.y != 0:
				var dist_to_c: float = (cy - pengy_pos.y) * float(pengy_dir.y)
				if absf(pengy_pos.y - cy) <= 0.28 or (dist_to_c >= -0.02 and dist_to_c <= step_dist):
					can_turn = true
			if can_turn:
				pengy_pos = Vector2(cx, cy)
				pengy_dir = pengy_next_dir
				pengy_facing = pengy_dir

	if pengy_dir == Vector2i.ZERO:
		return

	# Advance smoothly with center-lane snapping and clean wall stop
	var prev_pos: Vector2 = pengy_pos
	if pengy_dir.x != 0:
		pengy_pos.y = lerpf(pengy_pos.y, cy, minf(1.0, dt * 22.0))
		var target_x: float = pengy_pos.x + float(pengy_dir.x) * step_dist
		if not _is_pengy_walkable(tc + pengy_dir.x, tr):
			if (pengy_dir.x > 0 and target_x >= cx) or (pengy_dir.x < 0 and target_x <= cx):
				pengy_pos.x = cx
				pengy_dir = Vector2i.ZERO
			else:
				pengy_pos.x = target_x
		else:
			pengy_pos.x = target_x
	elif pengy_dir.y != 0:
		pengy_pos.x = lerpf(pengy_pos.x, cx, minf(1.0, dt * 22.0))
		var target_y: float = pengy_pos.y + float(pengy_dir.y) * step_dist
		if not _is_pengy_walkable(tc, tr + pengy_dir.y):
			if (pengy_dir.y > 0 and target_y >= cy) or (pengy_dir.y < 0 and target_y <= cy):
				pengy_pos.y = cy
				pengy_dir = Vector2i.ZERO
			else:
				pengy_pos.y = target_y
		else:
			pengy_pos.y = target_y

	# Warp tunnel wrap
	if pengy_pos.x < 0.0:
		pengy_pos.x += float(COLS)
	elif pengy_pos.x >= float(COLS):
		pengy_pos.x -= float(COLS)

	if pengy_pos.distance_squared_to(prev_pos) > 0.00001:
		mouth_phase += dt * 16.0


func _check_collectibles() -> void:
	var tc: int = clampi(int(floorf(pengy_pos.x)), 0, COLS - 1)
	var tr: int = clampi(int(floorf(pengy_pos.y)), 0, ROWS - 1)
	var item: int = pellets[tr][tc]
	if item > 0:
		pellets[tr][tc] = 0
		remaining_pellets -= 1
		pellets_eaten_level += 1
		if item == 1:
			_add_score(10, Vector2(float(tc) + 0.5, float(tr) + 0.5))
			waka_toggle = not waka_toggle
			sfx.play_click(0.86 if waka_toggle else 1.14)
			_spawn_particles(Vector2(float(tc) + 0.5, float(tr) + 0.5), Color(1.0, 0.56, 0.44), 4, 80.0)
		elif item == 2:
			_trigger_aurora_orb(Vector2(float(tc) + 0.5, float(tr) + 0.5))

		# Spawn bonus Arctic Fish twice per level (at 35% and 70% eaten)
		var pct: float = float(pellets_eaten_level) / float(maxi(1, total_pellets))
		if bonus_spawns_done == 0 and pct >= 0.35:
			bonus_spawns_done = 1
			bonus_active = true
			bonus_t = 10.5
			_spawn_particles(BONUS_POS, Color(1.0, 0.88, 0.35), 14, 140.0)
		elif bonus_spawns_done == 1 and pct >= 0.70:
			bonus_spawns_done = 2
			bonus_active = true
			bonus_t = 10.5
			_spawn_particles(BONUS_POS, Color(1.0, 0.88, 0.35), 14, 140.0)

		if remaining_pellets <= 0:
			state = State.LEVEL_CLEAR
			level_clear_t = 2.1
			bonus_active = false
			shake = 6.0
			sfx.play_win()
			_add_score(250 + level * 150, pengy_pos, "MAZE CLEAR +%d!" % (250 + level * 150), Color(0.42, 0.98, 1.0))
			_spawn_particles(pengy_pos, Color(0.42, 0.98, 1.0), 28, 260.0)
			return

	# Check Bonus Fish pickup
	if bonus_active and pengy_pos.distance_to(BONUS_POS) < 0.65:
		bonus_active = false
		bonus_collected_count += 1
		var bmeta: Dictionary = _current_bonus_meta()
		var bpts: int = int(bmeta["pts"])
		var bcol: Color = bmeta["col"]
		_add_score(bpts, BONUS_POS, "+%d %s!" % [bpts, str(bmeta["name"])], bcol)
		sfx.play_score(1.22)
		_spawn_particles(BONUS_POS, bcol, 20, 210.0)


func _trigger_aurora_orb(orb_pos: Vector2) -> void:
	_add_score(50, orb_pos, "AURORA POWER!", Color(0.45, 0.96, 1.0))
	sfx.play_powerup()
	fright_t = fright_dur
	chomp_combo = 0
	flash_alpha = 0.28
	shake = 5.0
	_spawn_particles(orb_pos, Color(0.38, 0.96, 1.0), 20, 220.0)
	_spawn_particles(orb_pos, Color(0.88, 0.45, 1.0), 12, 170.0)
	for g in predators:
		g["fright_immune"] = false
		var m: int = int(g["mode"])
		if m == PredMode.ACTIVE or m == PredMode.FRIGHTENED:
			g["mode"] = PredMode.FRIGHTENED
			g["dir"] = -(g["dir"] as Vector2i)
			g["last_tile"] = Vector2i(-99, -99)


func _current_bonus_meta() -> Dictionary:
	var idx: int = mini(level - 1, BONUS_ITEMS.size() - 1)
	return BONUS_ITEMS[idx]


func _step_predators(dt: float) -> void:
	var base_spd: float = _predator_base_speed()
	for g in predators:
		g["bob_phase"] = float(g["bob_phase"]) + dt * 5.0
		var mode: int = int(g["mode"])
		var pos: Vector2 = g["pos"]

		if mode == PredMode.IN_DEN:
			g["release_t"] = float(g["release_t"]) - dt
			pos.y = 10.65 + sin(float(g["bob_phase"])) * 0.28
			g["pos"] = pos
			if float(g["release_t"]) <= 0.0 or pellets_eaten_level >= int(g["release_pellets"]):
				g["mode"] = PredMode.EXITING
			continue

		if mode == PredMode.EXITING:
			var exit_spd: float = base_spd * 0.68
			if absf(pos.x - DEN_CENTER.x) > 0.06:
				pos.x = move_toward(pos.x, DEN_CENTER.x, exit_spd * dt)
				g["dir"] = Vector2i(1 if DEN_CENTER.x > pos.x else -1, 0)
			else:
				pos.x = DEN_CENTER.x
				pos.y = move_toward(pos.y, 8.5, exit_spd * dt)
				g["dir"] = Vector2i(0, -1)
				if pos.y <= 8.51:
					pos = Vector2(10.5, 8.5)
					g["last_tile"] = Vector2i(10, 8)
					g["dir"] = Vector2i(-1, 0) if (int(g["id"]) % 2 == 0) else Vector2i(1, 0)
					if fright_t > 0.0 and not bool(g["fright_immune"]):
						g["mode"] = PredMode.FRIGHTENED
					else:
						g["mode"] = PredMode.ACTIVE
			g["pos"] = pos
			continue

		if mode == PredMode.ENTERING:
			var enter_spd: float = base_spd * 1.65
			pos.x = move_toward(pos.x, DEN_CENTER.x, enter_spd * dt)
			pos.y = move_toward(pos.y, DEN_CENTER.y, enter_spd * dt)
			g["dir"] = Vector2i(0, 1)
			if pos.distance_to(DEN_CENTER) <= 0.08:
				pos = DEN_CENTER
				g["mode"] = PredMode.EXITING
				g["fright_immune"] = true
				_spawn_particles(pos, g["body_col"], 10, 110.0)
			g["pos"] = pos
			continue

		# Speed modulation for ACTIVE / FRIGHTENED / EATEN
		var spd: float = base_spd
		var tr_now: int = int(floorf(pos.y))
		var tc_now: int = int(floorf(pos.x))
		var in_tunnel: bool = (tr_now == TUNNEL_ROW and (tc_now <= 3 or tc_now >= COLS - 4))
		if mode == PredMode.EATEN:
			spd = base_spd * 1.92
		elif mode == PredMode.FRIGHTENED:
			spd = base_spd * (0.48 if in_tunnel else 0.58)
		else:
			if int(g["id"]) == 0 and remaining_pellets <= 24:
				spd *= 1.07  # Polar Bear speeds up slightly as "Cruise Elroy" near end!
			if in_tunnel:
				spd *= 0.55

		var step_dist: float = spd * dt
		var dir: Vector2i = g["dir"]
		if dir == Vector2i.ZERO:
			dir = Vector2i(-1, 0)
			g["dir"] = dir

		# Check EATEN arrival at den entrance
		if mode == PredMode.EATEN and pos.distance_to(Vector2(10.5, 8.5)) <= maxf(0.18, step_dist * 1.15):
			g["pos"] = Vector2(10.5, 8.5)
			g["mode"] = PredMode.ENTERING
			g["dir"] = Vector2i(0, 1)
			continue

		var cur_tile := Vector2i(tc_now, tr_now)
		var center := Vector2(float(tc_now) + 0.5, float(tr_now) + 0.5)
		var dist_along: float = (center - pos).dot(Vector2(float(dir.x), float(dir.y)))
		var last_tile: Vector2i = g["last_tile"]

		if cur_tile != last_tile and dist_along >= -0.04 and dist_along <= step_dist + 0.04:
			# Reached tile center: choose next turn
			pos = center
			g["last_tile"] = cur_tile
			var next_d: Vector2i = _choose_predator_dir(g, cur_tile)
			g["dir"] = next_d
			var rem: float = maxf(0.0, step_dist - maxf(0.0, dist_along))
			pos += Vector2(float(next_d.x), float(next_d.y)) * rem
		else:
			# Snap perpendicular axis toward center lane and advance
			if dir.x != 0:
				pos.y = lerpf(pos.y, center.y, minf(1.0, dt * 18.0))
			else:
				pos.x = lerpf(pos.x, center.x, minf(1.0, dt * 18.0))
			pos += Vector2(float(dir.x), float(dir.y)) * step_dist

		# Warp tunnel wrap
		if pos.x < 0.0:
			pos.x += float(COLS)
			g["last_tile"] = Vector2i(-99, -99)
		elif pos.x >= float(COLS):
			pos.x -= float(COLS)
			g["last_tile"] = Vector2i(-99, -99)

		# Safety clamp against wall clipping
		var ntc: int = int(floorf(pos.x))
		var ntr: int = int(floorf(pos.y))
		if not _is_predator_walkable(ntc, ntr, false):
			pos = center
			g["last_tile"] = Vector2i(-99, -99)
			g["dir"] = _choose_predator_dir(g, cur_tile)

		g["pos"] = pos


func _choose_predator_dir(g: Dictionary, tile: Vector2i) -> Vector2i:
	var cur_dir: Vector2i = g["dir"]
	var rev_dir: Vector2i = -cur_dir
	var candidates: Array[Vector2i] = []
	for d in DIRS:
		if d == rev_dir:
			continue
		if _is_predator_walkable(tile.x + d.x, tile.y + d.y, false):
			candidates.append(d)
	if candidates.is_empty():
		if _is_predator_walkable(tile.x + rev_dir.x, tile.y + rev_dir.y, false):
			return rev_dir
		return cur_dir
	if candidates.size() == 1:
		return candidates[0]

	var mode: int = int(g["mode"])
	if mode == PredMode.FRIGHTENED:
		return candidates[_rng.randi_range(0, candidates.size() - 1)]

	var target: Vector2i = _predator_target_tile(g)
	var target_v := Vector2(float(target.x) + 0.5, float(target.y) + 0.5)
	var best_dir: Vector2i = candidates[0]
	var best_d2: float = 1e12
	for d in candidates:
		var cand_v := Vector2(float(tile.x + d.x) + 0.5, float(tile.y + d.y) + 0.5)
		var d2: float = cand_v.distance_squared_to(target_v)
		if d2 < best_d2:
			best_d2 = d2
			best_dir = d
	return best_dir


func _predator_target_tile(g: Dictionary) -> Vector2i:
	var mode: int = int(g["mode"])
	if mode == PredMode.EATEN:
		return DEN_ENTRY_TILE
	if is_scatter:
		return g["scatter"]

	var p_tile := Vector2i(int(floorf(pengy_pos.x)), int(floorf(pengy_pos.y)))
	var id: int = int(g["id"])
	match id:
		0:
			# Polar Bear: Direct chaser targeting Pengy's exact tile
			return p_tile
		1:
			# Leopard Seal: Ambusher targeting 4 tiles ahead of Pengy's facing direction
			return p_tile + pengy_facing * 4
		2:
			# Orca: Flanker using vector reflection from Polar Bear & Pengy
			var pivot: Vector2i = p_tile + pengy_facing * 2
			var bear_pos: Vector2 = predators[0]["pos"]
			var bear_tile := Vector2i(int(floorf(bear_pos.x)), int(floorf(bear_pos.y)))
			return pivot + (pivot - bear_tile)
		_:
			# Snow Fox: Chases when > 6 tiles away, retreats to scatter corner when <= 6 tiles
			var gpos: Vector2 = g["pos"]
			if gpos.distance_to(pengy_pos) > 6.0:
				return p_tile
			return g["scatter"]


func _check_predator_collisions() -> void:
	for g in predators:
		var mode: int = int(g["mode"])
		if mode != PredMode.ACTIVE and mode != PredMode.FRIGHTENED:
			continue
		var gpos: Vector2 = g["pos"]
		if pengy_pos.distance_to(gpos) < 0.62:
			if mode == PredMode.FRIGHTENED:
				# Chomp predator! 200 -> 400 -> 800 -> 1600
				chomp_combo = mini(4, chomp_combo + 1)
				var pts: int = 200 * (1 << (chomp_combo - 1))
				g["mode"] = PredMode.EATEN
				g["last_tile"] = Vector2i(-99, -99)
				chomp_freeze_t = 0.28
				shake = 8.0
				flash_alpha = 0.22
				sfx.play_line_clear(chomp_combo)
				_add_score(pts, gpos, "+%d!" % pts, Color(0.45, 0.96, 1.0))
				_spawn_particles(gpos, Color(0.35, 0.88, 1.0), 22, 230.0)
				_spawn_particles(gpos, Color.WHITE, 10, 150.0)
			else:
				# Caught by predator!
				state = State.DYING
				dying_t = 1.15
				shake = 12.0
				flash_alpha = 0.32
				sfx.play_lose()
				_spawn_particles(pengy_pos, Color(0.65, 0.94, 1.0), 26, 230.0)
				_spawn_particles(pengy_pos, Color(1.0, 0.62, 0.16), 12, 160.0)
				return


func _viewport_origin() -> Vector2:
	var vp: Vector2 = get_viewport_rect().size
	return Vector2((vp.x - FIELD_W) * 0.5, (vp.y - FIELD_H) * 0.5)


func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var origin: Vector2 = _viewport_origin()
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var base: Vector2 = origin + sh

	# Deep polar night sky
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.014, 0.032, 0.074))

	# Gentle animated aurora curtains across the whole viewport
	for a in 2:
		var pts := PackedVector2Array()
		for i in 18:
			var ax: float = float(i) / 17.0 * vp.x
			var ay: float = 95.0 + float(a) * 80.0 + sin(float(i) * 0.45 + elapsed * (0.55 + float(a) * 0.25)) * 28.0
			pts.append(Vector2(ax, ay))
		var acol: Color = Color(0.18, 0.92, 0.72, 0.06) if a == 0 else Color(0.48, 0.36, 1.0, 0.055)
		draw_polyline(pts, acol, 36.0)

	# Twinkling snow/stars
	for s in stars:
		var tw: float = 0.35 + 0.30 * sin(elapsed * 2.4 + float(s["phase"]))
		draw_circle(origin + Vector2(float(s["x"]), float(s["y"])), float(s["r"]), Color(0.84, 0.95, 1.0, tw))

	# Maze backdrop plate
	var maze_rect := Rect2(base.x + MAZE_X0, base.y + MAZE_Y0, MAZE_W, MAZE_H)
	draw_rect(maze_rect, Color(0.020, 0.048, 0.105, 0.96))

	# Subtle warp tunnel energy chevrons
	_draw_warp_tunnel_glow(base)

	# Glowing double-lined neon-cyan glacier walls + frost gate
	_draw_maze_walls(base)

	# Krill pellets & pulsing rainbow Aurora Power Orbs
	_draw_pellets(base)

	# Bonus Arctic Fish
	if bonus_active:
		_draw_bonus_fish(base)

	# Pengy
	_draw_pengy(base)

	# Predators (4 distinct arctic predators!)
	for g in predators:
		_draw_predator(base, g)

	# Particles & floating score popups
	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle(base + (pt["pos"] as Vector2), float(pt["r"]), pc)
	for fl in popups:
		var fc: Color = fl["col"]
		fc.a = clampf(float(fl["life"]) * 1.4, 0.0, 1.0)
		draw_string(_font, base + (fl["pos"] as Vector2), str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, fc)

	# Screen flash on power orb / chomp
	if flash_alpha > 0.01:
		draw_rect(maze_rect, Color(0.45, 0.96, 1.0, flash_alpha))

	# Side panels, Top Header & Bottom Control Bar
	_draw_hud(origin, vp)

	# Ready banner inside maze
	if state == State.PLAYING and ready_banner_t > 0.0:
		var bpos: Vector2 = base + _tile_to_field(BONUS_POS) + Vector2(0.0, 6.0)
		_draw_centered(bpos, "READY!", 20, Color(1.0, 0.90, 0.28))

	# State Overlays
	if state == State.READY:
		_draw_overlay(vp, "KRILL CHOMP", "Chomp every glowing krill pellet in the arctic ice maze!\nGrab Aurora Power Orbs to turn Polar Bear, Leopard Seal, Orca & Snow Fox blue.\nArrows / WASD / Gamepad to move · Space to start")
	elif state == State.PAUSED:
		_draw_overlay(vp, "PAUSED", "Press P / Esc to resume · R to restart · M to mute\nF11: Fullscreen · G: Remix in Godot")
	elif state == State.LEVEL_CLEAR:
		_draw_overlay(vp, "MAZE %d CLEARED!" % level, "Aurora rising — advancing to Level %d..." % (level + 1))
	elif state == State.OVER:
		_draw_overlay(vp, "GAME OVER", "Final Score %d (Best %d) · Reached Level %d\nPress Space / Enter / A to play again · G: Remix in Godot" % [score, best, level])


func _draw_warp_tunnel_glow(base: Vector2) -> void:
	var ty: float = base.y + MAZE_Y0 + (float(TUNNEL_ROW) + 0.5) * TILE
	var pulse: float = 0.45 + 0.30 * sin(elapsed * 4.5)
	var col := Color(0.26, 0.92, 1.0, 0.24 * pulse)
	for side in [-1.0, 1.0]:
		var ex: float = base.x + MAZE_X0 + (4.0 if side < 0.0 else MAZE_W - 4.0)
		draw_circle(Vector2(ex, ty), 13.0, col)
		var dir_x: float = -side * 5.0
		draw_line(Vector2(ex + dir_x, ty - 6.0), Vector2(ex - dir_x, ty), Color(0.62, 0.96, 1.0, 0.55 * pulse), 2.0)
		draw_line(Vector2(ex + dir_x, ty + 6.0), Vector2(ex - dir_x, ty), Color(0.62, 0.96, 1.0, 0.55 * pulse), 2.0)


func _draw_maze_walls(base: Vector2) -> void:
	var clear_flash: bool = (state == State.LEVEL_CLEAR and int(elapsed * 9.0) % 2 == 0)
	var fill_col: Color = Color(0.06, 0.22, 0.40, 0.82) if not clear_flash else Color(0.28, 0.58, 0.78, 0.85)
	var glow_col: Color = Color(0.18, 0.82, 1.0, 0.20) if not clear_flash else Color(0.75, 1.0, 1.0, 0.35)
	var outer_col: Color = Color(0.24, 0.88, 1.0, 0.95) if not clear_flash else Color(0.94, 0.99, 1.0, 1.0)
	var inner_col: Color = Color(0.68, 0.95, 1.0, 0.62) if not clear_flash else Color(0.55, 1.0, 0.86, 0.85)

	# Subtle glacier interior fill
	for r in ROWS:
		for c in COLS:
			if tiles[r].substr(c, 1) == "#":
				var rx: float = base.x + MAZE_X0 + float(c) * TILE
				var ry: float = base.y + MAZE_Y0 + float(r) * TILE
				draw_rect(Rect2(rx + 2.5, ry + 2.5, TILE - 5.0, TILE - 5.0), fill_col)

	# Outer neon glow + crisp outer cyan wall line (inset d=3.0) + inner frost double-line (inset d=6.5)
	_draw_wall_contour_pass(base, 3.0, glow_col, 6.2)
	_draw_wall_contour_pass(base, 3.0, outer_col, 2.3)
	_draw_wall_contour_pass(base, 6.5, inner_col, 1.2)

	# Frost gate at DEN_GATE_TILE (10, 9)
	var gx: float = base.x + MAZE_X0 + float(DEN_GATE_TILE.x) * TILE
	var gy: float = base.y + MAZE_Y0 + (float(DEN_GATE_TILE.y) + 0.5) * TILE
	var gpulse: float = 0.75 + 0.25 * sin(elapsed * 6.0)
	draw_line(Vector2(gx - 2.0, gy), Vector2(gx + TILE + 2.0, gy), Color(1.0, 0.52, 0.84, 0.35 * gpulse), 8.0)
	draw_line(Vector2(gx - 2.0, gy), Vector2(gx + TILE + 2.0, gy), Color(1.0, 0.78, 0.94, 0.95), 3.0)
	draw_line(Vector2(gx, gy), Vector2(gx + TILE, gy), Color.WHITE, 1.2)


func _draw_wall_contour_pass(base: Vector2, d: float, col: Color, width: float) -> void:
	for r in ROWS:
		for c in COLS:
			if tiles[r].substr(c, 1) != "#":
				continue
			var x0: float = base.x + MAZE_X0 + float(c) * TILE
			var y0: float = base.y + MAZE_Y0 + float(r) * TILE
			var x1: float = x0 + TILE
			var y1: float = y0 + TILE

			var w_n: bool = _is_wall_for_draw(c, r - 1)
			var w_s: bool = _is_wall_for_draw(c, r + 1)
			var w_w: bool = _is_wall_for_draw(c - 1, r)
			var w_e: bool = _is_wall_for_draw(c + 1, r)

			if not w_n:
				var sx: float = x0 if w_w else x0 + d
				var ex: float = x1 if w_e else x1 - d
				draw_line(Vector2(sx, y0 + d), Vector2(ex, y0 + d), col, width)
			if not w_s:
				var sx: float = x0 if w_w else x0 + d
				var ex: float = x1 if w_e else x1 - d
				draw_line(Vector2(sx, y1 - d), Vector2(ex, y1 - d), col, width)
			if not w_w:
				var sy: float = y0 if w_n else y0 + d
				var ey: float = y1 if w_s else y1 - d
				draw_line(Vector2(x0 + d, sy), Vector2(x0 + d, ey), col, width)
			if not w_e:
				var sy: float = y0 if w_n else y0 + d
				var ey: float = y1 if w_s else y1 - d
				draw_line(Vector2(x1 - d, sy), Vector2(x1 - d, ey), col, width)

			# Concave inner-corner elbows so double-lines connect with zero gaps
			if w_n and w_w and not _is_wall_for_draw(c - 1, r - 1):
				draw_line(Vector2(x0 + d, y0), Vector2(x0 + d, y0 + d), col, width)
				draw_line(Vector2(x0 + d, y0 + d), Vector2(x0, y0 + d), col, width)
			if w_n and w_e and not _is_wall_for_draw(c + 1, r - 1):
				draw_line(Vector2(x1 - d, y0), Vector2(x1 - d, y0 + d), col, width)
				draw_line(Vector2(x1 - d, y0 + d), Vector2(x1, y0 + d), col, width)
			if w_s and w_w and not _is_wall_for_draw(c - 1, r + 1):
				draw_line(Vector2(x0 + d, y1), Vector2(x0 + d, y1 - d), col, width)
				draw_line(Vector2(x0 + d, y1 - d), Vector2(x0, y1 - d), col, width)
			if w_s and w_e and not _is_wall_for_draw(c + 1, r + 1):
				draw_line(Vector2(x1 - d, y1), Vector2(x1 - d, y1 - d), col, width)
				draw_line(Vector2(x1 - d, y1 - d), Vector2(x1, y1 - d), col, width)


func _draw_pellets(base: Vector2) -> void:
	for r in ROWS:
		var prow: PackedInt32Array = pellets[r]
		for c in COLS:
			var kind: int = prow[c]
			if kind == 0:
				continue
			var p: Vector2 = base + _tile_to_field(Vector2(float(c) + 0.5, float(r) + 0.5))
			if kind == 1:
				# Small glowing pink-orange krill pellet
				var shimmer: float = 0.85 + 0.15 * sin(elapsed * 5.0 + float(c + r) * 0.4)
				draw_circle(p, 5.0, Color(1.0, 0.45, 0.36, 0.18 * shimmer))
				draw_circle(p, 3.0, Color(1.0, 0.56, 0.42))
				draw_circle(p + Vector2(-0.8, -0.8), 1.2, Color(1.0, 0.88, 0.78))
			elif kind == 2:
				# Pulsing rainbow Aurora Power Orb
				var pulse: float = 0.84 + 0.22 * sin(elapsed * 7.5 + float(c) * 0.5)
				var hue: float = fmod(elapsed * 0.38 + float(c + r) * 0.08, 1.0)
				var aura_col: Color = Color.from_hsv(hue, 0.78, 1.0, 0.32)
				var core_col: Color = Color.from_hsv(fmod(hue + 0.12, 1.0), 0.62, 1.0, 1.0)
				draw_circle(p, 11.5 * pulse, aura_col)
				draw_circle(p, 7.2 * pulse, core_col)
				draw_circle(p, 3.8 * pulse, Color.WHITE)
				# Rotating diamond sparkle cross
				var ang: float = elapsed * 2.6
				for k in 4:
					var a: float = ang + float(k) * (PI * 0.5)
					var dir_v := Vector2(cos(a), sin(a))
					draw_line(p + dir_v * 4.5, p + dir_v * (9.5 * pulse), Color(1.0, 1.0, 1.0, 0.75), 1.3)


func _draw_bonus_fish(base: Vector2) -> void:
	if bonus_t < 2.2 and int(elapsed * 10.0) % 2 == 0:
		return
	var bmeta: Dictionary = _current_bonus_meta()
	var col: Color = bmeta["col"]
	var accent: Color = bmeta["accent"]
	var p: Vector2 = base + _tile_to_field(BONUS_POS) + Vector2(0.0, sin(elapsed * 5.0) * 2.5)
	draw_circle(p, 14.0, Color(col.r, col.g, col.b, 0.24))
	_draw_fish_icon(p, 1.0, col, accent)


func _draw_fish_icon(p: Vector2, sc: float, col: Color, accent: Color) -> void:
	# Cute arctic fish / golden shrimp emblem
	var tail := PackedVector2Array([
		p + Vector2(-5.5, 0.0) * sc,
		p + Vector2(-11.0, -5.5) * sc,
		p + Vector2(-11.0, 5.5) * sc,
	])
	draw_colored_polygon(tail, accent)
	var body := PackedVector2Array([
		p + Vector2(9.5, 0.0) * sc,
		p + Vector2(4.0, -6.2) * sc,
		p + Vector2(-3.5, -5.2) * sc,
		p + Vector2(-7.5, 0.0) * sc,
		p + Vector2(-3.5, 5.2) * sc,
		p + Vector2(4.0, 6.2) * sc,
	])
	draw_colored_polygon(body, col)
	draw_circle(p + Vector2(4.2, -1.6) * sc, 1.8 * sc, Color(0.05, 0.10, 0.18))
	draw_circle(p + Vector2(4.6, -2.0) * sc, 0.6 * sc, Color.WHITE)


func _draw_pengy(base: Vector2) -> void:
	var p: Vector2 = base + _tile_to_field(pengy_pos)
	var r: float = TILE * 0.45
	var angle: float = atan2(float(pengy_facing.y), float(pengy_facing.x))
	var chomp_open: float = 0.12 + 0.42 * (0.5 + 0.5 * sin(mouth_phase))
	if pengy_dir == Vector2i.ZERO and state == State.PLAYING:
		chomp_open = 0.22

	if state == State.DYING:
		var prog: float = clampf(1.0 - dying_t / 1.15, 0.0, 1.0)
		var shrink: float = maxf(0.0, 1.0 - prog)
		if shrink <= 0.02:
			return
		angle += prog * TAU * 2.2
		r *= shrink
		chomp_open = 0.25 + prog * 1.1

	# Subtle frost aura
	draw_circle(p, r * 1.32, Color(0.38, 0.90, 1.0, 0.14))

	# Oriented Pengy body (chomp arc with dark penguin back + snowy belly + directional opening orange beak!)
	var flip_y: float = -1.0 if pengy_facing.x < 0 else 1.0
	var segs: int = 20
	var start_a: float = angle + chomp_open
	var end_a: float = angle + TAU - chomp_open
	var body_pts := PackedVector2Array([p])
	for i in range(segs + 1):
		var a: float = lerpf(start_a, end_a, float(i) / float(segs))
		body_pts.append(p + Vector2(cos(a), sin(a)) * r)
	draw_colored_polygon(body_pts, Color(0.10, 0.18, 0.34))

	# Crisp penguin head rim highlight
	var rim_pts := PackedVector2Array()
	for i in range(segs + 1):
		var a: float = lerpf(start_a, end_a, float(i) / float(segs))
		rim_pts.append(p + Vector2(cos(a), sin(a)) * r)
	draw_polyline(rim_pts, Color(0.45, 0.86, 1.0, 0.85), 1.6)

	# White belly/cheek patch rotated with Pengy
	var fwd := Vector2(cos(angle), sin(angle))
	var up_v := Vector2(-sin(angle), cos(angle)) * flip_y
	var belly_center: Vector2 = p - fwd * (r * 0.14) + up_v * (r * 0.24)
	draw_circle(belly_center, r * 0.56, Color(0.94, 0.98, 1.0))

	# Animated little flapping flippers
	var flap: float = sin(mouth_phase * 0.75) * 2.5
	var fpos: Vector2 = p - fwd * (r * 0.22) + up_v * (r * 0.72 + flap * 0.35)
	draw_circle(fpos, r * 0.26, Color(0.14, 0.26, 0.46))

	# Upper & lower bright orange beak jaws opening/closing smoothly!
	var jaw_u := Vector2(cos(angle - chomp_open * 0.85), sin(angle - chomp_open * 0.85))
	var jaw_l := Vector2(cos(angle + chomp_open * 0.85), sin(angle + chomp_open * 0.85))
	var beak_u := PackedVector2Array([
		p + fwd * (r * 0.12),
		p + jaw_u * (r * 1.16),
		p + (fwd * 0.75 - up_v * 0.35 * flip_y).normalized() * (r * 0.62),
	])
	var beak_l := PackedVector2Array([
		p + fwd * (r * 0.12),
		p + jaw_l * (r * 1.12),
		p + (fwd * 0.75 + up_v * 0.35 * flip_y).normalized() * (r * 0.62),
	])
	draw_colored_polygon(beak_u, Color(1.0, 0.60, 0.14))
	draw_colored_polygon(beak_l, Color(0.96, 0.46, 0.10))

	# Expressive glossy eye
	var eye_p: Vector2 = p + fwd * (r * 0.18) - up_v * (r * 0.42)
	draw_circle(eye_p, r * 0.24, Color.WHITE)
	draw_circle(eye_p + fwd * (r * 0.08), r * 0.13, Color(0.05, 0.09, 0.18))
	draw_circle(eye_p + fwd * (r * 0.03) - up_v * (r * 0.05), r * 0.05, Color.WHITE)


func _draw_predator(base: Vector2, g: Dictionary) -> void:
	var p: Vector2 = base + _tile_to_field(g["pos"] as Vector2)
	var mode: int = int(g["mode"])
	var dir: Vector2i = g["dir"]
	var id: int = int(g["id"])
	var r: float = TILE * 0.44

	if mode == PredMode.EATEN or mode == PredMode.ENTERING:
		# Glowing eyes racing back to the den!
		draw_circle(p, r * 0.95, Color(0.35, 0.92, 1.0, 0.18))
		_draw_predator_eyes(p, dir, r, true)
		return

	var is_fright: bool = (mode == PredMode.FRIGHTENED)
	var flash_white: bool = is_fright and fright_t < 2.2 and (int(elapsed * 10.0) % 2 == 0)
	var body_col: Color = g["body_col"]
	var trim_col: Color = g["trim_col"]
	if is_fright:
		body_col = Color(0.92, 0.97, 1.0) if flash_white else Color(0.16, 0.50, 1.0)
		trim_col = Color(0.30, 0.72, 1.0) if flash_white else Color(0.54, 0.90, 1.0)

	var bob: float = sin(elapsed * 8.0 + float(id) * 1.4) * 1.2
	var center: Vector2 = p + Vector2(0.0, bob)

	# Soft ambient glow
	draw_circle(center, r * 1.25, Color(body_col.r, body_col.g, body_col.b, 0.18))

	# Distinct ear / fin silhouettes per predator species
	if id == 0:
		# Polar Bear: rounded fluffy bear ears
		draw_circle(center + Vector2(-r * 0.68, -r * 0.72), r * 0.34, body_col)
		draw_circle(center + Vector2(r * 0.68, -r * 0.72), r * 0.34, body_col)
		draw_circle(center + Vector2(-r * 0.68, -r * 0.72), r * 0.17, trim_col.lerp(body_col, 0.5))
		draw_circle(center + Vector2(r * 0.68, -r * 0.72), r * 0.17, trim_col.lerp(body_col, 0.5))
	elif id == 2:
		# Orca: sleek dorsal crest
		var fin := PackedVector2Array([
			center + Vector2(-3.0, -r * 0.72),
			center + Vector2(1.0, -r * 1.28),
			center + Vector2(5.0, -r * 0.65),
		])
		draw_colored_polygon(fin, body_col)
	elif id == 3:
		# Snow Fox: tall pointed fox ears
		var ear_l := PackedVector2Array([
			center + Vector2(-r * 0.85, -r * 0.35),
			center + Vector2(-r * 0.68, -r * 1.25),
			center + Vector2(-r * 0.18, -r * 0.75),
		])
		var ear_r := PackedVector2Array([
			center + Vector2(r * 0.85, -r * 0.35),
			center + Vector2(r * 0.68, -r * 1.25),
			center + Vector2(r * 0.18, -r * 0.75),
		])
		draw_colored_polygon(ear_l, body_col)
		draw_colored_polygon(ear_r, body_col)

	# Classic rounded arcade dome + wavy bottom skirt
	draw_circle(center + Vector2(0.0, -r * 0.10), r * 0.92, body_col)
	draw_rect(Rect2(center.x - r * 0.92, center.y - r * 0.10, r * 1.84, r * 0.82), body_col)
	# Animated 3-bump arcade feet skirt
	var wave_off: float = sin(elapsed * 14.0 + float(id)) * 1.4
	for k in 3:
		var fx: float = center.x + (float(k) - 1.0) * (r * 0.62)
		var fy: float = center.y + r * 0.72 + (wave_off if k % 2 == 0 else -wave_off)
		draw_circle(Vector2(fx, fy), r * 0.31, body_col)

	if is_fright:
		# Startled eyes + shivering zig-zag frost mouth
		var eye_col: Color = Color(0.14, 0.32, 0.78) if flash_white else Color(0.95, 0.99, 1.0)
		draw_circle(center + Vector2(-r * 0.34, -r * 0.18), 2.5, eye_col)
		draw_circle(center + Vector2(r * 0.34, -r * 0.18), 2.5, eye_col)
		var mouth := PackedVector2Array()
		for m in 5:
			var mx: float = center.x - r * 0.56 + float(m) * (r * 0.28)
			var my: float = center.y + r * 0.34 + (2.0 if m % 2 == 0 else -2.0)
			mouth.append(Vector2(mx, my))
		draw_polyline(mouth, eye_col, 1.7)
	else:
		# Species-specific cute markings
		if id == 0:
			# Polar Bear red scarf + dark nose
			draw_rect(Rect2(center.x - r * 0.86, center.y + r * 0.30, r * 1.72, 3.6), trim_col)
			draw_circle(center + Vector2(0.0, r * 0.08), 2.2, Color(0.12, 0.16, 0.24))
		elif id == 1:
			# Leopard Seal whiskers & warm muzzle
			draw_circle(center + Vector2(0.0, r * 0.16), r * 0.34, Color(1.0, 0.88, 0.64))
			draw_circle(center + Vector2(0.0, r * 0.06), 1.9, Color(0.24, 0.14, 0.08))
			draw_line(center + Vector2(-r * 0.82, r * 0.18), center + Vector2(-r * 0.36, r * 0.16), trim_col, 1.2)
			draw_line(center + Vector2(r * 0.82, r * 0.18), center + Vector2(r * 0.36, r * 0.16), trim_col, 1.2)
		elif id == 2:
			# Orca cyan-white eye patches & belly blaze
			draw_circle(center + Vector2(-r * 0.44, -r * 0.32), r * 0.25, trim_col)
			draw_circle(center + Vector2(r * 0.44, -r * 0.32), r * 0.25, trim_col)
			draw_circle(center + Vector2(0.0, r * 0.34), r * 0.36, Color(0.92, 0.98, 1.0))
		elif id == 3:
			# Snow Fox cream cheeks & cute nose
			draw_circle(center + Vector2(-r * 0.38, r * 0.24), r * 0.28, trim_col)
			draw_circle(center + Vector2(r * 0.38, r * 0.24), r * 0.28, trim_col)
			draw_circle(center + Vector2(0.0, r * 0.10), 1.9, Color(0.20, 0.08, 0.18))
		_draw_predator_eyes(center, dir, r, false)


func _draw_predator_eyes(center: Vector2, dir: Vector2i, r: float, glowing: bool) -> void:
	var look := Vector2(float(dir.x), float(dir.y)) * (r * 0.14)
	for sx in [-1.0, 1.0]:
		var ep: Vector2 = center + Vector2(sx * r * 0.34, -r * 0.22)
		draw_circle(ep, r * 0.26, Color(0.86, 0.99, 1.0) if glowing else Color.WHITE)
		draw_circle(ep + look, r * 0.14, Color(0.10, 0.72, 1.0) if glowing else Color(0.06, 0.10, 0.24))


func _draw_hud(origin: Vector2, vp: Vector2) -> void:
	# Top header bar
	draw_rect(Rect2(0.0, 0.0, vp.x, origin.y + 38.0), Color(0.018, 0.042, 0.092, 0.92))
	draw_line(Vector2(0.0, origin.y + 38.0), Vector2(vp.x, origin.y + 38.0), Color(0.24, 0.84, 1.0, 0.32), 1.2)
	var hy: float = maxf(24.0, origin.y + 26.0)
	draw_string(_font, Vector2(origin.x + 18.0, hy), "KRILL CHOMP", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(0.42, 0.95, 1.0))
	_draw_centered(Vector2(origin.x + FIELD_W * 0.5, hy), "SCORE %06d     HIGH %06d     LEVEL %d" % [score, best, level], 16, Color.WHITE)
	var mute_txt: String = "SFX: OFF (M)" if sfx.muted else "SFX: ON (M)"
	var mw: float = _font.get_string_size(mute_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	draw_string(_font, Vector2(origin.x + FIELD_W - 18.0 - mw, hy), mute_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.70, 0.86, 0.96))

	# Left arcade side panel
	var lx: float = origin.x + 14.0
	var ly: float = origin.y + MAZE_Y0
	var pw: float = MAZE_X0 - 26.0
	var lpanel := Rect2(lx, ly, pw, 290.0)
	draw_rect(lpanel, Color(0.028, 0.064, 0.132, 0.85))
	draw_rect(lpanel, Color(0.24, 0.78, 1.0, 0.35), false, 1.4)

	draw_string(_font, Vector2(lx + 12.0, ly + 26.0), "LIVES", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.58, 0.86, 1.0))
	for i in lives:
		var lp := Vector2(lx + 24.0 + float(i % 4) * 30.0, ly + 50.0 + float(i / 4) * 26.0)
		draw_circle(lp, 9.0, Color(0.12, 0.22, 0.40))
		draw_circle(lp + Vector2(1.0, 1.5), 5.0, Color(0.95, 0.98, 1.0))
		var bk := PackedVector2Array([lp + Vector2(6.0, -2.0), lp + Vector2(12.0, 0.0), lp + Vector2(6.0, 2.5)])
		draw_colored_polygon(bk, Color(1.0, 0.58, 0.14))
		draw_circle(lp + Vector2(2.5, -2.5), 1.6, Color.WHITE)

	# Krill progress bar
	draw_string(_font, Vector2(lx + 12.0, ly + 104.0), "KRILL LEFT: %d" % remaining_pellets, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.76, 0.62))
	var bar_w: float = pw - 24.0
	var frac: float = 1.0 - float(remaining_pellets) / float(maxi(1, total_pellets))
	draw_rect(Rect2(lx + 12.0, ly + 112.0, bar_w, 10.0), Color(0.06, 0.14, 0.26))
	draw_rect(Rect2(lx + 12.0, ly + 112.0, bar_w * frac, 10.0), Color(1.0, 0.54, 0.42))
	draw_rect(Rect2(lx + 12.0, ly + 112.0, bar_w, 10.0), Color(0.35, 0.82, 1.0, 0.45), false, 1.0)

	# Bonus Fish card
	var bmeta: Dictionary = _current_bonus_meta()
	draw_string(_font, Vector2(lx + 12.0, ly + 154.0), "BONUS CATCH", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.58, 0.86, 1.0))
	_draw_fish_icon(Vector2(lx + 32.0, ly + 178.0), 1.15, bmeta["col"], bmeta["accent"])
	draw_string(_font, Vector2(lx + 54.0, ly + 176.0), "+%d" % int(bmeta["pts"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1.0, 0.90, 0.40))
	draw_string(_font, Vector2(lx + 54.0, ly + 192.0), str(bmeta["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.84, 0.92, 1.0))
	if bonus_active:
		draw_string(_font, Vector2(lx + 12.0, ly + 218.0), "SPAWNED! %.0fs" % bonus_t, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.42, 1.0, 0.72))

	# Extra life milestone
	var el_txt: String = "1UP EARNED!" if extra_life_awarded else "1UP AT 10,000"
	var el_col: Color = Color(0.42, 1.0, 0.68) if extra_life_awarded else Color(0.62, 0.76, 0.90)
	draw_string(_font, Vector2(lx + 12.0, ly + 258.0), el_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, el_col)
	draw_string(_font, Vector2(lx + 12.0, ly + 276.0), "WARP TUNNELS: ROW 10", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.48, 0.84, 0.96))

	# Right arcade side panel — 4 Predator Cast + Aurora Power bar
	var rx: float = origin.x + MAZE_X0 + MAZE_W + 12.0
	var ry: float = origin.y + MAZE_Y0
	var rpanel := Rect2(rx, ry, pw, 290.0)
	draw_rect(rpanel, Color(0.028, 0.064, 0.132, 0.85))
	draw_rect(rpanel, Color(0.24, 0.78, 1.0, 0.35), false, 1.4)
	draw_string(_font, Vector2(rx + 12.0, ry + 26.0), "PREDATORS", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.58, 0.86, 1.0))

	for idx in predators.size():
		var g: Dictionary = predators[idx]
		var gy: float = ry + 54.0 + float(idx) * 46.0
		var bcol: Color = g["body_col"]
		var tcol: Color = g["trim_col"]
		draw_circle(Vector2(rx + 24.0, gy), 9.0, bcol)
		draw_circle(Vector2(rx + 24.0, gy), 9.0, tcol, false, 1.6)
		draw_circle(Vector2(rx + 21.0, gy - 2.0), 2.0, Color(0.05, 0.10, 0.22))
		draw_circle(Vector2(rx + 27.0, gy - 2.0), 2.0, Color(0.05, 0.10, 0.22))
		draw_string(_font, Vector2(rx + 40.0, gy - 1.0), str(g["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
		draw_string(_font, Vector2(rx + 40.0, gy + 13.0), str(g["role"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, tcol)

	# Aurora Power countdown bar when frightened active
	if fright_t > 0.0:
		var pfrac: float = clampf(fright_t / maxf(0.1, fright_dur), 0.0, 1.0)
		var fcol: Color = Color(0.35, 0.94, 1.0) if fright_t > 2.2 else Color(1.0, 0.72, 0.32)
		draw_string(_font, Vector2(rx + 12.0, ry + 246.0), "AURORA POWER %.1fs" % fright_t, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, fcol)
		draw_rect(Rect2(rx + 12.0, ry + 256.0, bar_w, 12.0), Color(0.06, 0.14, 0.26))
		draw_rect(Rect2(rx + 12.0, ry + 256.0, bar_w * pfrac, 12.0), fcol)
		draw_rect(Rect2(rx + 12.0, ry + 256.0, bar_w, 12.0), Color.WHITE, false, 1.0)
	else:
		var mode_lbl: String = "MODE: SCATTER" if is_scatter else "MODE: CHASE!"
		var mode_col: Color = Color(0.45, 0.92, 0.78) if is_scatter else Color(1.0, 0.48, 0.46)
		draw_string(_font, Vector2(rx + 12.0, ry + 256.0), mode_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, mode_col)
		draw_string(_font, Vector2(rx + 12.0, ry + 274.0), "ORBS TURN THEM BLUE!", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.68, 0.84, 0.96))

	# Bottom control bar
	var foot_y: float = origin.y + FIELD_H - 12.0
	_draw_centered(Vector2(origin.x + FIELD_W * 0.5, foot_y), "ARROWS / WASD / GAMEPAD: MOVE  ·  P: PAUSE  ·  R: RESTART  ·  M: MUTE  ·  F11: FULLSCREEN  ·  G: REMIX", 11, Color(0.62, 0.80, 0.94, 0.85))

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 26.0), remix_notice, 12, Color(0.48, 0.98, 0.76))


func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + float(idx) * float(sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)


func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.68))
	var r := Rect2(vp.x * 0.5 - 305.0, vp.y * 0.30, 610.0, 158.0)
	draw_rect(r, Color(0.035, 0.082, 0.168, 0.96))
	draw_rect(r, Color(0.34, 0.92, 1.0, 0.88), false, 2.2)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 78.0), sub, 14, Color(0.84, 0.94, 1.0))
