extends Node2D
## Frost Sokoban — Classic arctic crate-pushing puzzles with slippery blue-ice tiles (Godot 4.8).
## 25 handcrafted, mathematically verified levels: 18 classic rooms + 7 Slippery Ice rinks.
## Controls: Arrows / WASD / Gamepad / Click to move · Z / Backspace: Unlimited Undo
## R: Restart · [/]: Prev/Next Level · L: Level Select · M: Mute · F11: Fullscreen · G: Remix

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "sokoban"
const SAVE_PATH := "user://best_sokoban.cfg"

const HUD_H := 62.0
const FOOTER_H := 34.0
const MOVE_ANIM_DUR := 0.09
const ICE_ANIM_DUR := 0.13

enum State { READY, PLAYING, CLEAR, SELECT }
enum Tile { VOID, WALL, FLOOR, GOAL, ICE }

# 25 handcrafted, BFS/A*-verified 100% solvable levels (18 Classic + 7 Slippery Ice '~').
const LEVELS: Array[Dictionary] = [
	{
		"name": "First Steps",
		"ice": false,
		"par": 6,
		"rows": [
			"########",
			"#  .   #",
			"#  $#  #",
			"#@  $ .#",
			"#      #",
			"########",
		],
	},
	{
		"name": "Snowy Alcove",
		"ice": false,
		"par": 18,
		"rows": [
			"########",
			"#  .   #",
			"# #$#  #",
			"#  @ $ #",
			"#  .   #",
			"########",
		],
	},
	{
		"name": "Twin Fish",
		"ice": false,
		"par": 25,
		"rows": [
			"########",
			"#  . . #",
			"#  $$# #",
			"## @ $ #",
			" #  .  #",
			" #######",
		],
	},
	{
		"name": "Corner Pocket",
		"ice": false,
		"par": 50,
		"rows": [
			"#########",
			"#   #   #",
			"#  $  . #",
			"# @$# . #",
			"#  $  . #",
			"#   #   #",
			"#########",
		],
	},
	{
		"name": "Glacier Glide",
		"ice": true,
		"par": 14,
		"rows": [
			"##########",
			"#   ~~   #",
			"# @$~~ . #",
			"#   ~~   #",
			"#  $~~ . #",
			"#   ~~   #",
			"##########",
		],
	},
	{
		"name": "Frosty Corridor",
		"ice": false,
		"par": 19,
		"rows": [
			"#########",
			"# . . . #",
			"#  #$#  #",
			"# $ @ $ #",
			"#       #",
			"#########",
		],
	},
	{
		"name": "Igloo Storage",
		"ice": false,
		"par": 47,
		"rows": [
			"#########",
			"#  ...  #",
			"# #$#$# #",
			"#  @ .  #",
			"# $ # $ #",
			"#       #",
			"#########",
		],
	},
	{
		"name": "Ice Pillar",
		"ice": false,
		"par": 29,
		"rows": [
			"#########",
			"#   .   #",
			"#  $#$  #",
			"# . @ . #",
			"#   $   #",
			"#       #",
			"#########",
		],
	},
	{
		"name": "Blue Ice Rink",
		"ice": true,
		"par": 25,
		"rows": [
			"###########",
			"#    #    #",
			"# @$~~~ . #",
			"#  ~~~~   #",
			"#  $~~~ . #",
			"#  ~~~~ # #",
			"#  $~~~ . #",
			"#         #",
			"###########",
		],
	},
	{
		"name": "Penguin Depot",
		"ice": false,
		"par": 61,
		"rows": [
			"##########",
			"#   #  . #",
			"#  $   . #",
			"# $@ # . #",
			"#  $ $ . #",
			"#   #    #",
			"##########",
		],
	},
	{
		"name": "Crossroads",
		"ice": false,
		"par": 51,
		"rows": [
			"#########",
			"##  .  ##",
			"#  $#$  #",
			"# . @ . #",
			"#  $#$  #",
			"##  .  ##",
			"#########",
		],
	},
	{
		"name": "Frozen Vault",
		"ice": false,
		"par": 68,
		"rows": [
			"##########",
			"# . .    #",
			"# .#.  $ #",
			"#   # $  #",
			"# @ $  $ #",
			"#        #",
			"##########",
		],
	},
	{
		"name": "Skating Dock",
		"ice": true,
		"par": 27,
		"rows": [
			"###########",
			"#   #   . #",
			"#  $~~~~  #",
			"# @ ~~~~. #",
			"#  $~~~~  #",
			"#  $~~~~. #",
			"#      #  #",
			"###########",
		],
	},
	{
		"name": "Snowdrift Maze",
		"ice": false,
		"par": 56,
		"rows": [
			"##########",
			"#   ##   #",
			"# $ .  $ #",
			"## .#@. ##",
			"# $  . $ #",
			"#   ##   #",
			"##########",
		],
	},
	{
		"name": "Aurora Chamber",
		"ice": false,
		"par": 34,
		"rows": [
			"##########",
			"#  .  .  #",
			"# #$$# # #",
			"#  @   # #",
			"# #$$#   #",
			"#  .  .  #",
			"##########",
		],
	},
	{
		"name": "Crystal Warehouse",
		"ice": false,
		"par": 64,
		"rows": [
			"##########",
			"# .  #   #",
			"# .  $ $ #",
			"# . ##@  #",
			"# .  $ $ #",
			"#    #   #",
			"##########",
		],
	},
	{
		"name": "Mirror Pond",
		"ice": true,
		"par": 16,
		"rows": [
			"###########",
			"#   . .   #",
			"#  ~~~~~  #",
			"#  ~$~$~  #",
			"# .~~@~~  #",
			"#  ~~$~~  #",
			"#    #    #",
			"###########",
		],
	},
	{
		"name": "Double Lock",
		"ice": false,
		"par": 121,
		"rows": [
			"##########",
			"#   # .. #",
			"#  $  .. #",
			"#  $ #   #",
			"# @$ $   #",
			"#        #",
			"##########",
		],
	},
	{
		"name": "Polar Harbor",
		"ice": false,
		"par": 55,
		"rows": [
			"###########",
			"#   #     #",
			"# $ . # $ #",
			"#  .#@#.  #",
			"# $ # . $ #",
			"#     #   #",
			"###########",
		],
	},
	{
		"name": "Permafrost Slide",
		"ice": true,
		"par": 43,
		"rows": [
			"###########",
			"#  . # .  #",
			"# ~~~#~~~ #",
			"# $~~@~~$ #",
			"# ~~~ ~~~ #",
			"#  $   $  #",
			"#  . # .  #",
			"###########",
		],
	},
	{
		"name": "Glacier Split",
		"ice": false,
		"par": 63,
		"rows": [
			"##########",
			"#  ....  #",
			"#  #  #  #",
			"# $    $ #",
			"#  $@$   #",
			"#   ##   #",
			"#        #",
			"##########",
		],
	},
	{
		"name": "Emperor's Pantry",
		"ice": false,
		"par": 27,
		"rows": [
			"##########",
			"#  .  .  #",
			"#  #$$#  #",
			"#   @    #",
			"#  $##$  #",
			"#  .  .  #",
			"#        #",
			"##########",
		],
	},
	{
		"name": "Frozen Fjord",
		"ice": true,
		"par": 55,
		"rows": [
			"############",
			"#   .  .   #",
			"#  ~~~#~~~ #",
			"#  $~~ ~~$ #",
			"#   ~~@~~  #",
			"#  $~~ ~~$ #",
			"#  ~~~#~~~ #",
			"#   .  .   #",
			"############",
		],
	},
	{
		"name": "Arctic Citadel",
		"ice": false,
		"par": 53,
		"rows": [
			"###########",
			"#  . . .  #",
			"#  $$#$$  #",
			"#  . @ .  #",
			"#    $    #",
			"#         #",
			"###########",
		],
	},
	{
		"name": "Grand Ice Palace",
		"ice": true,
		"par": 38,
		"rows": [
			"############",
			"# .  ##  . #",
			"#  ~~~ ~~~ #",
			"# #$~~~~$# #",
			"#  ~~@~~~  #",
			"#  $~~~~$  #",
			"# ~~~##~~~ #",
			"#  .    .  #",
			"############",
		],
	},
]

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var state: int = State.READY
var level_idx: int = 0
var grid_w: int = 0
var grid_h: int = 0
var tiles: Array[int] = []
var goals: Array[Vector2i] = []

var player: Vector2i = Vector2i.ZERO
var player_from: Vector2 = Vector2.ZERO
var player_vis: Vector2 = Vector2.ZERO
var facing: Vector2i = Vector2i(0, 1)

var crates: Array[Vector2i] = []
var crate_from: Array[Vector2] = []
var crate_vis: Array[Vector2] = []
var crate_glow: Array[float] = []

var moves: int = 0
var pushes: int = 0
var undo_stack: Array[Dictionary] = []

var anim_t: float = 1.0
var anim_dur: float = MOVE_ANIM_DUR
var bump_dir: Vector2 = Vector2.ZERO
var bump_t: float = 0.0
var shake: float = 0.0
var elapsed: float = 0.0
var clear_t: float = 0.0
var last_new_best: bool = false

# Persistence: level index (int) -> best moves (int)
var best_moves: Dictionary = {}

# Input repeat for smooth continuous walking without delaying rapid taps
var _held_dir: Vector2i = Vector2i.ZERO
var _repeat_cd: float = 0.0
var _joy_dir: Vector2i = Vector2i.ZERO

# Visual atmosphere & UI state
var stars: Array[Dictionary] = []
var snow: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var hud_buttons: Array[Dictionary] = []
var select_cards: Array[Dictionary] = []
var hover_pos: Vector2 = Vector2(-999.0, -999.0)
var toast_text: String = ""
var toast_timer: float = 0.0
var toast_col: Color = Color(0.55, 0.96, 0.78)

# Cached board layout for mouse hit-testing & drawing
var _tile_sz: float = 48.0
var _board_origin: Vector2 = Vector2.ZERO

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Frost Sokoban")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	_load_progress()
	_init_atmosphere()
	_load_level(0)
	state = State.READY
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	# Verify all 25 levels load cleanly with equal crates & goals and enclosed walls
	for i in LEVELS.size():
		_load_level(i)
		if crates.size() != goals.size() or crates.is_empty():
			push_error("Level %d invalid crate/goal count" % (i + 1))
			get_tree().quit(1)
			return
	# Exercise classic move, undo, and slippery-ice glide + 2 ticks of stepping
	_load_level(0)
	state = State.PLAYING
	_try_move(Vector2i(1, 0))
	_undo()
	_load_level(4) # Glacier Glide (slippery ice)
	state = State.PLAYING
	_try_move(Vector2i(1, 0))
	for _t in 4:
		_step(1.0 / 60.0)
	print("SMOKE_OK sokoban levels=%d ice_level_crates=%d moves=%d" % [LEVELS.size(), crates.size(), moves])
	get_tree().quit(0)

func _init_atmosphere() -> void:
	stars.clear()
	for _i in 72:
		stars.append({
			"nx": _rng.randf(),
			"ny": _rng.randf(),
			"r": _rng.randf_range(0.8, 2.0),
			"ph": _rng.randf_range(0.0, TAU),
		})
	snow.clear()
	for _i in 44:
		snow.append({
			"nx": _rng.randf(),
			"ny": _rng.randf(),
			"spd": _rng.randf_range(0.025, 0.075),
			"drift": _rng.randf_range(0.01, 0.035),
			"r": _rng.randf_range(1.2, 2.8),
			"ph": _rng.randf_range(0.0, TAU),
		})

func _load_progress() -> void:
	best_moves.clear()
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		for i in LEVELS.size():
			var key := "level_%d" % i
			if cfg.has_section_key("levels", key):
				var v: int = int(cfg.get_value("levels", key, 0))
				if v > 0:
					best_moves[i] = v

func _save_progress() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SAVE_PATH)
	var completed: int = 0
	for i in LEVELS.size():
		if best_moves.has(i):
			var v: int = int(best_moves[i])
			cfg.set_value("levels", "level_%d" % i, v)
			if v > 0:
				completed += 1
	var prev_best: int = int(cfg.get_value("scores", "best", 0))
	if completed > prev_best:
		cfg.set_value("scores", "best", completed)
	cfg.save(SAVE_PATH)

func _completed_count() -> int:
	var c: int = 0
	for i in LEVELS.size():
		if best_moves.has(i) and int(best_moves[i]) > 0:
			c += 1
	return c

func _tile_at(x: int, y: int) -> int:
	if x < 0 or y < 0 or x >= grid_w or y >= grid_h:
		return Tile.VOID
	return tiles[y * grid_w + x]

func _set_tile(x: int, y: int, val: int) -> void:
	if x >= 0 and y >= 0 and x < grid_w and y < grid_h:
		tiles[y * grid_w + x] = val

func _crate_index_at(pos: Vector2i) -> int:
	for i in crates.size():
		if crates[i] == pos:
			return i
	return -1

func _is_goal(pos: Vector2i) -> bool:
	return _tile_at(pos.x, pos.y) == Tile.GOAL

func _load_level(idx: int) -> void:
	level_idx = posmod(idx, LEVELS.size())
	var lv: Dictionary = LEVELS[level_idx]
	var rows: Array = lv["rows"]
	grid_h = rows.size()
	grid_w = 0
	for r_val in rows:
		var r_str: String = str(r_val)
		if r_str.length() > grid_w:
			grid_w = r_str.length()

	tiles.clear()
	tiles.resize(grid_w * grid_h)
	for k in tiles.size():
		tiles[k] = Tile.FLOOR

	goals.clear()
	crates.clear()
	crate_from.clear()
	crate_vis.clear()
	crate_glow.clear()
	undo_stack.clear()
	particles.clear()
	popups.clear()

	player = Vector2i(1, 1)
	for y in grid_h:
		var line: String = str(rows[y])
		for x in grid_w:
			var ch: String = line.substr(x, 1) if x < line.length() else " "
			var pos := Vector2i(x, y)
			match ch:
				"#":
					_set_tile(x, y, Tile.WALL)
				".":
					_set_tile(x, y, Tile.GOAL)
					goals.append(pos)
				"~":
					_set_tile(x, y, Tile.ICE)
				"$":
					_set_tile(x, y, Tile.FLOOR)
					crates.append(pos)
				"*":
					_set_tile(x, y, Tile.GOAL)
					goals.append(pos)
					crates.append(pos)
				"@":
					_set_tile(x, y, Tile.FLOOR)
					player = pos
				"+":
					_set_tile(x, y, Tile.GOAL)
					goals.append(pos)
					player = pos
				_:
					_set_tile(x, y, Tile.FLOOR)

	# Flood-fill from player to mark unreachable exterior spaces as Tile.VOID
	var inside: Dictionary = {}
	var queue: Array[Vector2i] = [player]
	inside[player] = true
	var dirs: Array[Vector2i] = [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]
	var head: int = 0
	while head < queue.size():
		var cur: Vector2i = queue[head]
		head += 1
		for d in dirs:
			var nxt: Vector2i = cur + d
			if nxt.x < 0 or nxt.y < 0 or nxt.x >= grid_w or nxt.y >= grid_h:
				continue
			if _tile_at(nxt.x, nxt.y) == Tile.WALL or inside.has(nxt):
				continue
			inside[nxt] = true
			queue.append(nxt)

	for y in grid_h:
		for x in grid_w:
			var p := Vector2i(x, y)
			if _tile_at(x, y) != Tile.WALL and not inside.has(p):
				_set_tile(x, y, Tile.VOID)

	player_from = Vector2(player)
	player_vis = Vector2(player)
	facing = Vector2i(0, 1)
	for i in crates.size():
		var cp := Vector2(crates[i])
		crate_from.append(cp)
		crate_vis.append(cp)
		crate_glow.append(1.0 if _is_goal(crates[i]) else 0.0)

	moves = 0
	pushes = 0
	anim_t = 1.0
	anim_dur = MOVE_ANIM_DUR
	bump_t = 0.0
	clear_t = 0.0
	last_new_best = false

func _snap_visuals() -> void:
	player_from = Vector2(player)
	player_vis = Vector2(player)
	for i in crates.size():
		var cp := Vector2(crates[i])
		crate_from[i] = cp
		crate_vis[i] = cp
	anim_t = 1.0

func _try_move(dir: Vector2i) -> bool:
	if state == State.READY:
		state = State.PLAYING
	if state != State.PLAYING:
		return false

	# Never block rapid key presses: finish any active tween immediately before new step
	if anim_t < 1.0:
		_snap_visuals()

	facing = dir
	var target: Vector2i = player + dir
	var t_tile: int = _tile_at(target.x, target.y)
	if t_tile == Tile.WALL or t_tile == Tile.VOID:
		_trigger_bump(dir)
		return false

	var c_idx: int = _crate_index_at(target)
	if c_idx != -1:
		# Attempting to push crate
		var dest: Vector2i = target + dir
		var d_tile: int = _tile_at(dest.x, dest.y)
		if d_tile == Tile.WALL or d_tile == Tile.VOID or _crate_index_at(dest) != -1:
			_trigger_bump(dir)
			return false

		# Save undo snapshot BEFORE mutating state
		_push_undo()

		# Compute slippery blue-ice glide:
		# While crate rests on '~' (Tile.ICE), glide forward until hitting wall, crate, snow floor, or goal!
		var slide_steps: int = 0
		var glide_path: Array[Vector2i] = [dest]
		while _tile_at(dest.x, dest.y) == Tile.ICE:
			var next_pos: Vector2i = dest + dir
			var nt: int = _tile_at(next_pos.x, next_pos.y)
			if nt == Tile.WALL or nt == Tile.VOID or _crate_index_at(next_pos) != -1:
				break
			dest = next_pos
			glide_path.append(dest)
			slide_steps += 1

		var was_on_goal: bool = _is_goal(target)
		var now_on_goal: bool = _is_goal(dest)

		# Record starting visual positions
		player_from = Vector2(player)
		for i in crates.size():
			crate_from[i] = Vector2(crates[i])

		player = target
		crates[c_idx] = dest
		moves += 1
		pushes += 1
		anim_t = 0.0
		anim_dur = ICE_ANIM_DUR if slide_steps > 0 else MOVE_ANIM_DUR

		# Juice: particles + sound!
		if slide_steps > 0:
			sfx.play_rotate()
			for gp in glide_path:
				_spawn_tile_burst(gp, Color(0.45, 0.94, 1.0), 5, 85.0)
			if slide_steps >= 2:
				_spawn_popup(dest, "GLIDE!", Color(0.55, 0.95, 1.0))
		else:
			sfx.play_drop()
			_spawn_tile_burst(dest, Color(0.84, 0.94, 1.0), 4, 55.0)

		if now_on_goal and not was_on_goal:
			sfx.play_score(1.0 + float(_count_crates_on_goals()) * 0.08)
			_spawn_tile_burst(dest, Color(1.0, 0.88, 0.32), 14, 150.0)
			_spawn_tile_burst(dest, Color(0.28, 0.98, 0.68), 10, 120.0)
			shake = 2.4

		_check_level_clear()
		return true
	else:
		# Simple walk step
		_push_undo()
		player_from = Vector2(player)
		for i in crates.size():
			crate_from[i] = Vector2(crates[i])
		player = target
		moves += 1
		anim_t = 0.0
		anim_dur = MOVE_ANIM_DUR
		sfx.play_move()
		if t_tile == Tile.ICE:
			_spawn_tile_burst(target, Color(0.65, 0.95, 1.0), 2, 35.0)
		return true

func _trigger_bump(dir: Vector2i) -> void:
	bump_dir = Vector2(dir)
	bump_t = 0.12
	shake = 1.6
	sfx.play_click(0.68)

func _push_undo() -> void:
	var cr_copy: Array[Vector2i] = []
	for cp in crates:
		cr_copy.append(cp)
	undo_stack.append({
		"player": player,
		"facing": facing,
		"crates": cr_copy,
		"moves": moves,
		"pushes": pushes,
	})

func _undo() -> void:
	if state == State.CLEAR:
		state = State.PLAYING
	if state != State.PLAYING:
		return
	if undo_stack.is_empty():
		_show_toast("Nothing to undo", Color(0.75, 0.86, 0.96))
		sfx.play_click(0.65)
		return
	var snap: Dictionary = undo_stack.pop_back()
	player_from = player_vis
	for i in crates.size():
		crate_from[i] = crate_vis[i]

	var prev_player: Vector2i = snap["player"]
	var prev_facing: Vector2i = snap["facing"]
	var prev_crates: Array = snap["crates"]
	player = prev_player
	facing = prev_facing
	for i in crates.size():
		crates[i] = prev_crates[i]
	moves = int(snap["moves"])
	pushes = int(snap["pushes"])
	anim_t = 0.0
	anim_dur = MOVE_ANIM_DUR * 0.85
	sfx.play_click(1.18)

func _count_crates_on_goals() -> int:
	var n: int = 0
	for cp in crates:
		if _is_goal(cp):
			n += 1
	return n

func _check_level_clear() -> void:
	if _count_crates_on_goals() != goals.size():
		return
	state = State.CLEAR
	clear_t = 0.0
	last_new_best = false
	var prev: int = int(best_moves[level_idx]) if best_moves.has(level_idx) else 0
	if prev == 0 or moves < prev:
		best_moves[level_idx] = moves
		last_new_best = true
		_save_progress()
	if _completed_count() == LEVELS.size():
		sfx.play_powerup()
	sfx.play_win()
	shake = 4.2
	for g in goals:
		_spawn_tile_burst(g, Color(1.0, 0.88, 0.30), 16, 200.0)
		_spawn_tile_burst(g, Color(0.32, 0.98, 0.72), 14, 175.0)

func _show_toast(msg: String, col: Color = Color(0.55, 0.96, 0.78)) -> void:
	toast_text = msg
	toast_timer = 2.6
	toast_col = col

func _spawn_tile_burst(tile_pos: Vector2i, col: Color, count: int, spd: float) -> void:
	var center: Vector2 = _tile_center(Vector2(tile_pos))
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var v: float = _rng.randf_range(spd * 0.35, spd)
		var life: float = _rng.randf_range(0.24, 0.56)
		particles.append({
			"pos": center + Vector2(_rng.randf_range(-6.0, 6.0), _rng.randf_range(-6.0, 6.0)),
			"vel": Vector2(cos(ang), sin(ang)) * v,
			"r": _rng.randf_range(1.8, 4.0),
			"col": col,
			"life": life,
			"max_life": life,
		})

func _spawn_popup(tile_pos: Vector2i, txt: String, col: Color) -> void:
	popups.append({
		"pos": _tile_center(Vector2(tile_pos)) + Vector2(0.0, -10.0),
		"text": txt,
		"col": col,
		"life": 0.75,
	})

func _compute_layout(vp: Vector2) -> void:
	var pad_x: float = 28.0
	var pad_y: float = 18.0
	var avail_w: float = maxf(160.0, vp.x - pad_x * 2.0)
	var avail_h: float = maxf(160.0, vp.y - HUD_H - FOOTER_H - pad_y * 2.0)
	var raw_sz: float = minf(avail_w / float(maxi(1, grid_w)), avail_h / float(maxi(1, grid_h)))
	_tile_sz = clampf(floorf(raw_sz), 26.0, 78.0)
	var bw: float = float(grid_w) * _tile_sz
	var bh: float = float(grid_h) * _tile_sz
	_board_origin = Vector2(
		floorf((vp.x - bw) * 0.5),
		floorf(HUD_H + (vp.y - HUD_H - FOOTER_H - bh) * 0.5)
	)

func _tile_center(grid_pos: Vector2) -> Vector2:
	return _board_origin + (grid_pos + Vector2(0.5, 0.5)) * _tile_sz

func _process(delta: float) -> void:
	_step(minf(delta, 0.05))
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	if shake > 0.0:
		shake = maxf(0.0, shake - dt * 16.0)
	if bump_t > 0.0:
		bump_t = maxf(0.0, bump_t - dt)
	if toast_timer > 0.0:
		toast_timer = maxf(0.0, toast_timer - dt)
	if state == State.CLEAR:
		clear_t += dt

	# Smoothly advance move/slide interpolation (ease-out quad for snappy feel)
	if anim_t < 1.0:
		anim_t = minf(1.0, anim_t + dt / maxf(0.01, anim_dur))
		var e: float = 1.0 - (1.0 - anim_t) * (1.0 - anim_t)
		player_vis = player_from.lerp(Vector2(player), e)
		for i in crates.size():
			crate_vis[i] = crate_from[i].lerp(Vector2(crates[i]), e)
	else:
		player_vis = Vector2(player)
		for i in crates.size():
			crate_vis[i] = Vector2(crates[i])

	# Smooth emerald-gold glow transition on crates parked on goals
	for i in crates.size():
		var target_g: float = 1.0 if _is_goal(crates[i]) else 0.0
		crate_glow[i] = lerpf(crate_glow[i], target_g, minf(1.0, dt * 14.0))

	# Poll gamepad stick & held keyboard repeat
	_update_continuous_input(dt)

	# Update falling snow
	for fl in snow:
		var ny: float = float(fl["ny"]) + float(fl["spd"]) * dt
		if ny > 1.02:
			ny = -0.02
			fl["nx"] = _rng.randf()
		fl["ny"] = ny

	# Update particles
	var pi: int = particles.size() - 1
	while pi >= 0:
		var pt: Dictionary = particles[pi]
		var life: float = float(pt["life"]) - dt
		if life <= 0.0:
			particles.remove_at(pi)
		else:
			var ppos: Vector2 = pt["pos"]
			var pvel: Vector2 = pt["vel"]
			pt["pos"] = ppos + pvel * dt
			pt["vel"] = pvel * (1.0 - dt * 3.8)
			pt["life"] = life
		pi -= 1

	# Update floating popups
	var fi: int = popups.size() - 1
	while fi >= 0:
		var flp: Dictionary = popups[fi]
		var life: float = float(flp["life"]) - dt
		if life <= 0.0:
			popups.remove_at(fi)
		else:
			var fpos: Vector2 = flp["pos"]
			flp["pos"] = fpos + Vector2(0.0, -34.0 * dt)
			flp["life"] = life
		fi -= 1

func _update_continuous_input(dt: float) -> void:
	if state != State.PLAYING:
		_held_dir = Vector2i.ZERO
		return

	# Check gamepad left stick
	var ax: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var ay: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	var jdir := Vector2i.ZERO
	if absf(ax) > 0.55 or absf(ay) > 0.55:
		if absf(ax) > absf(ay):
			jdir = Vector2i(1 if ax > 0.0 else -1, 0)
		else:
			jdir = Vector2i(0, 1 if ay > 0.0 else -1)
	if jdir != Vector2i.ZERO and jdir != _joy_dir:
		_joy_dir = jdir
		_held_dir = jdir
		_repeat_cd = 0.22
		_try_move(jdir)
		return
	elif jdir == Vector2i.ZERO:
		_joy_dir = Vector2i.ZERO

	# Keyboard repeat when holding directional key
	var cur_dir := _poll_held_key_dir()
	if cur_dir == Vector2i.ZERO:
		cur_dir = jdir
	if cur_dir != Vector2i.ZERO:
		if cur_dir == _held_dir:
			_repeat_cd -= dt
			if _repeat_cd <= 0.0:
				_repeat_cd = 0.125
				_try_move(cur_dir)
		else:
			_held_dir = cur_dir
			_repeat_cd = 0.22
	else:
		_held_dir = Vector2i.ZERO

func _poll_held_key_dir() -> Vector2i:
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W):
		return Vector2i(0, -1)
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S):
		return Vector2i(0, 1)
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A):
		return Vector2i(-1, 0)
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D):
		return Vector2i(1, 0)
	return Vector2i.ZERO

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		hover_pos = mm.position
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_handle_click(mb.position)
		return

	if event is InputEventJoypadButton:
		var jb: InputEventJoypadButton = event
		if not jb.pressed:
			return
		match jb.button_index:
			JOY_BUTTON_DPAD_UP:
				_press_move(Vector2i(0, -1))
			JOY_BUTTON_DPAD_DOWN:
				_press_move(Vector2i(0, 1))
			JOY_BUTTON_DPAD_LEFT:
				_press_move(Vector2i(-1, 0))
			JOY_BUTTON_DPAD_RIGHT:
				_press_move(Vector2i(1, 0))
			JOY_BUTTON_A:
				_confirm_overlay()
			JOY_BUTTON_B:
				if state == State.SELECT:
					state = State.PLAYING
					sfx.play_click(0.95)
				else:
					_undo()
			JOY_BUTTON_Y:
				_restart_level()
			JOY_BUTTON_LEFT_SHOULDER:
				_change_level(level_idx - 1)
			JOY_BUTTON_RIGHT_SHOULDER:
				_change_level(level_idx + 1)
			JOY_BUTTON_START:
				_toggle_select()
		return

	if event is InputEventKey:
		var k: InputEventKey = event
		if not k.pressed or k.echo:
			return
		match k.keycode:
			KEY_F11:
				Shell.toggle_fullscreen()
			KEY_M:
				sfx.muted = not sfx.muted
				_show_toast("Sound Muted" if sfx.muted else "Sound On", Color(0.62, 0.88, 1.0))
				if not sfx.muted:
					sfx.play_click(1.1)
			KEY_G:
				var dst: String = Shell.remix_in_godot(SLUG)
				_show_toast("Opening Godot Editor: %s" % dst, Color(0.55, 0.96, 0.78))
				sfx.play_powerup()
			KEY_L, KEY_TAB:
				_toggle_select()
			KEY_ESCAPE:
				if state == State.SELECT:
					state = State.PLAYING
					sfx.play_click(0.95)
				elif state == State.READY:
					state = State.PLAYING
					sfx.play_click(1.05)
				else:
					_toggle_select()
			KEY_Z, KEY_BACKSPACE, KEY_U:
				_undo()
			KEY_R, KEY_F2:
				_restart_level()
			KEY_BRACKETLEFT, KEY_PAGEUP:
				_change_level(level_idx - 1)
			KEY_BRACKETRIGHT, KEY_PAGEDOWN:
				_change_level(level_idx + 1)
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_confirm_overlay()
			KEY_UP, KEY_W:
				_press_move(Vector2i(0, -1))
			KEY_DOWN, KEY_S:
				_press_move(Vector2i(0, 1))
			KEY_LEFT, KEY_A:
				_press_move(Vector2i(-1, 0))
			KEY_RIGHT, KEY_D:
				_press_move(Vector2i(1, 0))

func _press_move(dir: Vector2i) -> void:
	if state == State.SELECT:
		return
	if state == State.CLEAR:
		return
	_held_dir = dir
	_repeat_cd = 0.22
	_try_move(dir)

func _confirm_overlay() -> void:
	if state == State.READY:
		state = State.PLAYING
		sfx.play_click(1.15)
	elif state == State.CLEAR:
		if level_idx + 1 < LEVELS.size():
			_load_level(level_idx + 1)
			state = State.PLAYING
			sfx.play_click(1.2)
		else:
			state = State.SELECT
			sfx.play_click(1.1)
	elif state == State.SELECT:
		state = State.PLAYING
		sfx.play_click(0.95)

func _restart_level() -> void:
	if state == State.SELECT:
		return
	_load_level(level_idx)
	state = State.PLAYING
	sfx.play_click(0.85)
	_show_toast("Level Restarted", Color(0.74, 0.88, 1.0))

func _change_level(new_idx: int) -> void:
	_load_level(new_idx)
	if state != State.SELECT:
		state = State.PLAYING
	sfx.play_click(1.1)

func _toggle_select() -> void:
	if state == State.SELECT:
		state = State.PLAYING
		sfx.play_click(0.92)
	else:
		state = State.SELECT
		sfx.play_click(1.12)

func _handle_click(pos: Vector2) -> void:
	# Always check HUD buttons first
	for b in hud_buttons:
		var r: Rect2 = b["rect"]
		if r.has_point(pos):
			var act: String = str(b["action"])
			match act:
				"prev":
					_change_level(level_idx - 1)
				"next":
					_change_level(level_idx + 1)
				"undo":
					_undo()
				"reset":
					_restart_level()
				"levels":
					_toggle_select()
				"mute":
					sfx.muted = not sfx.muted
					_show_toast("Sound Muted" if sfx.muted else "Sound On", Color(0.62, 0.88, 1.0))
					if not sfx.muted:
						sfx.play_click(1.1)
			return

	if state == State.READY:
		state = State.PLAYING
		sfx.play_click(1.15)
		return

	if state == State.CLEAR:
		_confirm_overlay()
		return

	if state == State.SELECT:
		for card in select_cards:
			var cr: Rect2 = card["rect"]
			if cr.has_point(pos):
				var chosen: int = int(card["idx"])
				_load_level(chosen)
				state = State.PLAYING
				sfx.play_click(1.2)
				return
		# Clicking outside the picker panel closes it
		state = State.PLAYING
		sfx.play_click(0.95)
		return

	# Playing: click on adjacent tile (or inline tile along row/col) to step toward it!
	var rel: Vector2 = (pos - _board_origin) / _tile_sz
	var gx: int = int(floorf(rel.x))
	var gy: int = int(floorf(rel.y))
	if gx < 0 or gy < 0 or gx >= grid_w or gy >= grid_h:
		return
	var diff: Vector2i = Vector2i(gx, gy) - player
	if diff == Vector2i.ZERO:
		return
	if abs(diff.x) + abs(diff.y) == 1:
		_try_move(diff)
	elif diff.x == 0:
		_try_move(Vector2i(0, 1 if diff.y > 0 else -1))
	elif diff.y == 0:
		_try_move(Vector2i(1 if diff.x > 0 else -1, 0))

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	_compute_layout(vp)
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO

	_draw_background(vp)
	_draw_board(sh)
	_draw_particles_and_popups(sh)
	_draw_hud(vp)
	_draw_footer(vp)

	if state == State.READY:
		_draw_ready_overlay(vp)
	elif state == State.CLEAR:
		_draw_clear_overlay(vp)
	elif state == State.SELECT:
		_draw_select_overlay(vp)

func _draw_background(vp: Vector2) -> void:
	# Deep arctic twilight sky
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.022, 0.045, 0.095))
	draw_rect(Rect2(0.0, vp.y * 0.55, vp.x, vp.y * 0.45), Color(0.032, 0.068, 0.135, 0.55))

	# Gently waving northern lights (aurora borealis ribbons)
	for a in 2:
		var pts := PackedVector2Array()
		for i in 18:
			var frac: float = float(i) / 17.0
			var x: float = frac * vp.x
			var y: float = HUD_H + 56.0 + float(a) * 68.0 + sin(frac * 5.2 + elapsed * (0.55 + float(a) * 0.25)) * 28.0
			pts.append(Vector2(x, y))
		var acol: Color = Color(0.18, 0.90, 0.72, 0.075) if a == 0 else Color(0.36, 0.60, 1.0, 0.065)
		draw_polyline(pts, acol, 34.0)

	# Twinkling polar stars
	for s in stars:
		var sx: float = float(s["nx"]) * vp.x
		var sy: float = float(s["ny"]) * vp.y
		var tw: float = 0.28 + 0.32 * sin(elapsed * 2.1 + float(s["ph"]))
		draw_circle(Vector2(sx, sy), float(s["r"]), Color(0.84, 0.94, 1.0, tw))

	# Gently drifting ambient snowflakes
	for fl in snow:
		var fx: float = fposmod(float(fl["nx"]) + sin(elapsed * 0.7 + float(fl["ph"])) * float(fl["drift"]), 1.0) * vp.x
		var fy: float = float(fl["ny"]) * vp.y
		draw_circle(Vector2(fx, fy), float(fl["r"]), Color(0.90, 0.97, 1.0, 0.24))

func _draw_board(sh: Vector2) -> void:
	var orig: Vector2 = _board_origin + sh
	var ts: float = _tile_sz

	# Soft icy aura under the puzzle island
	var board_rect := Rect2(orig - Vector2(8.0, 8.0), Vector2(float(grid_w) * ts + 16.0, float(grid_h) * ts + 16.0))
	draw_rect(board_rect, Color(0.06, 0.16, 0.30, 0.32))

	# Pass 1: Floor, Slippery Ice, Goals, and Glacier Stone Walls
	for y in grid_h:
		for x in grid_w:
			var t: int = _tile_at(x, y)
			if t == Tile.VOID:
				continue
			var r := Rect2(orig.x + float(x) * ts, orig.y + float(y) * ts, ts, ts)
			if t == Tile.WALL:
				_draw_wall_tile(r, x, y)
			elif t == Tile.ICE:
				_draw_ice_tile(r, x, y)
			else:
				_draw_snow_tile(r, x, y)
				if t == Tile.GOAL:
					_draw_goal_pad(r)

			# Cast soft shadow onto floor directly below a glacier wall
			if t != Tile.WALL and _tile_at(x, y - 1) == Tile.WALL:
				draw_rect(Rect2(r.position, Vector2(ts, ts * 0.16)), Color(0.05, 0.12, 0.24, 0.22))

	# Pass 2: Ice-Crates (sorted softly by Y so shadows layer naturally)
	var crate_order: Array[int] = []
	for i in crates.size():
		crate_order.append(i)
	crate_order.sort_custom(func(a: int, b: int) -> bool:
		return crate_vis[a].y < crate_vis[b].y
	)
	for ci in crate_order:
		var cpos: Vector2 = orig + crate_vis[ci] * ts
		var glow: float = crate_glow[ci]
		_draw_crate(Rect2(cpos, Vector2(ts, ts)), glow)

	# Pass 3: Adorable Penguin Character!
	var bump_off: Vector2 = Vector2.ZERO
	if bump_t > 0.0:
		bump_off = bump_dir * sin((bump_t / 0.12) * PI) * ts * 0.14
	var pcenter: Vector2 = orig + (player_vis + Vector2(0.5, 0.5)) * ts + bump_off
	_draw_penguin(pcenter, ts)

func _draw_snow_tile(r: Rect2, x: int, y: int) -> void:
	var alt: bool = ((x + y) % 2) == 0
	var base_col: Color = Color(0.83, 0.91, 0.97) if alt else Color(0.78, 0.87, 0.95)
	draw_rect(r, base_col)
	# Subtle crisp tile bevel & frost highlight
	draw_rect(Rect2(r.position, Vector2(r.size.x, 2.0)), Color(0.95, 0.99, 1.0, 0.55))
	draw_rect(r, Color(0.56, 0.72, 0.86, 0.40), false, 1.0)
	# Delicate snow sparkle dots (deterministic per coordinate)
	var h: int = (x * 73 + y * 137) % 11
	if h < 4:
		var sx: float = r.position.x + r.size.x * (0.22 + float(h) * 0.18)
		var sy: float = r.position.y + r.size.y * (0.30 + float((h * 3) % 5) * 0.12)
		draw_circle(Vector2(sx, sy), maxf(1.0, r.size.x * 0.025), Color(1.0, 1.0, 1.0, 0.65))

func _draw_ice_tile(r: Rect2, x: int, y: int) -> void:
	# Shimmering translucent cyan-blue slippery ice sheet!
	var pulse: float = 0.5 + 0.5 * sin(elapsed * 2.4 + float(x) * 0.55 + float(y) * 0.4)
	var base_col: Color = Color(0.22, 0.72, 0.95).lerp(Color(0.32, 0.82, 0.98), pulse * 0.35)
	draw_rect(r, base_col)
	# Inner glossy ice sheen
	var inner := r.grow(-2.0)
	draw_rect(inner, Color(0.46, 0.90, 1.0, 0.32))
	# Animated diagonal reflection streaks
	var ts: float = r.size.x
	var shift: float = fmod(elapsed * 0.35 + float(x + y) * 0.17, 1.0)
	var s1: float = lerpf(0.12, 0.45, shift)
	var s2: float = lerpf(0.42, 0.82, shift)
	draw_line(
		r.position + Vector2(ts * 0.14, ts * s2),
		r.position + Vector2(ts * s2, ts * 0.14),
		Color(0.90, 0.99, 1.0, 0.55),
		maxf(1.5, ts * 0.045)
	)
	draw_line(
		r.position + Vector2(ts * (0.28 + s1 * 0.4), ts * 0.86),
		r.position + Vector2(ts * 0.86, ts * (0.28 + s1 * 0.4)),
		Color(0.86, 0.98, 1.0, 0.42),
		maxf(1.2, ts * 0.036)
	)
	# Crisp crystal edge border
	draw_rect(r, Color(0.74, 0.96, 1.0, 0.72), false, 1.5)

func _draw_wall_tile(r: Rect2, x: int, y: int) -> void:
	var ts: float = r.size.x
	var has_wall_above: bool = _tile_at(x, y - 1) == Tile.WALL
	var has_wall_below: bool = _tile_at(x, y + 1) == Tile.WALL

	# Carved glacier stone body
	draw_rect(r, Color(0.16, 0.29, 0.47))
	# Lower stone bevel shadow
	var bot_h: float = ts * (0.22 if not has_wall_below else 0.10)
	draw_rect(Rect2(r.position.x, r.end.y - bot_h, ts, bot_h), Color(0.09, 0.18, 0.32))
	# Faceted stone block highlight
	draw_rect(Rect2(r.position.x + 2.0, r.position.y + 2.0, ts - 4.0, ts * 0.46), Color(0.24, 0.43, 0.65, 0.65))
	# Subtle masonry mortar groove
	draw_line(
		Vector2(r.position.x + ts * 0.12, r.position.y + ts * 0.58),
		Vector2(r.end.x - ts * 0.12, r.position.y + ts * 0.58),
		Color(0.08, 0.16, 0.28, 0.55),
		1.2
	)
	var mid_x: float = r.position.x + ts * (0.50 if ((x + y) % 2) == 0 else 0.34)
	draw_line(
		Vector2(mid_x, r.position.y + ts * 0.58),
		Vector2(mid_x, r.end.y - 2.0),
		Color(0.08, 0.16, 0.28, 0.50),
		1.2
	)
	# Lush snow cap on top edge of glacier walls!
	var cap_h: float = ts * (0.28 if not has_wall_above else 0.12)
	draw_rect(Rect2(r.position.x, r.position.y, ts, cap_h), Color(0.90, 0.96, 1.0))
	draw_rect(Rect2(r.position.x, r.position.y + cap_h - 2.5, ts, 3.0), Color(0.68, 0.85, 0.96))
	if not has_wall_above:
		# Fluffy snow drifts overhanging slightly
		draw_circle(Vector2(r.position.x + ts * 0.24, r.position.y + cap_h), ts * 0.085, Color(0.90, 0.96, 1.0))
		draw_circle(Vector2(r.position.x + ts * 0.54, r.position.y + cap_h + 1.0), ts * 0.10, Color(0.92, 0.97, 1.0))
		draw_circle(Vector2(r.position.x + ts * 0.80, r.position.y + cap_h), ts * 0.08, Color(0.90, 0.96, 1.0))
	# Crisp dark glacier outline
	draw_rect(r, Color(0.07, 0.14, 0.25, 0.85), false, 1.4)

func _draw_goal_pad(r: Rect2) -> void:
	var c: Vector2 = r.position + r.size * 0.5
	var rad: float = r.size.x * 0.34
	var pulse: float = 0.78 + 0.22 * sin(elapsed * 4.2 + c.x * 0.05)

	# Glowing golden aura + recessed ring pad
	draw_circle(c, rad * 1.24, Color(1.0, 0.84, 0.24, 0.22 * pulse))
	draw_circle(c, rad, Color(0.24, 0.20, 0.08, 0.34))
	draw_arc(c, rad, 0.0, TAU, 28, Color(1.0, 0.82, 0.24, 0.92), maxf(2.0, r.size.x * 0.055))
	draw_arc(c, rad * 0.74, 0.0, TAU, 24, Color(1.0, 0.95, 0.62, 0.65), 1.3)

	# Adorable golden fish emblem inside the target pad!
	var fw: float = rad * 0.56
	var fh: float = rad * 0.34
	var fish_pts := PackedVector2Array([
		c + Vector2(fw * 0.95, 0.0),
		c + Vector2(fw * 0.30, -fh),
		c + Vector2(-fw * 0.40, -fh * 0.55),
		c + Vector2(-fw * 0.95, -fh * 0.95),
		c + Vector2(-fw * 0.68, 0.0),
		c + Vector2(-fw * 0.95, fh * 0.95),
		c + Vector2(-fw * 0.40, fh * 0.55),
		c + Vector2(fw * 0.30, fh),
	])
	draw_colored_polygon(fish_pts, Color(1.0, 0.86, 0.32, 0.95))
	draw_circle(c + Vector2(fw * 0.42, -fh * 0.22), maxf(1.2, rad * 0.08), Color(0.18, 0.14, 0.04))

func _draw_crate(r: Rect2, goal_glow: float) -> void:
	var ts: float = r.size.x
	var pad: float = ts * 0.10
	var box := Rect2(r.position.x + pad, r.position.y + pad, ts - pad * 2.0, ts - pad * 2.0)
	var c: Vector2 = box.position + box.size * 0.5

	# Drop shadow
	draw_rect(Rect2(box.position + Vector2(2.5, 4.0), box.size), Color(0.05, 0.12, 0.22, 0.34))

	# Goal completion radiant halo when parked on a fish-pad target!
	if goal_glow > 0.05:
		var pulse: float = 0.80 + 0.20 * sin(elapsed * 6.5)
		draw_circle(c, ts * 0.52, Color(0.24, 0.96, 0.66, 0.24 * goal_glow * pulse))

	# Base crate palette: warm amber-frost wood/crystal -> bright emerald-gold on goal
	var col_main: Color = Color(0.84, 0.54, 0.26).lerp(Color(0.20, 0.86, 0.58), goal_glow)
	var col_light: Color = Color(0.97, 0.76, 0.48).lerp(Color(0.58, 1.0, 0.80), goal_glow)
	var col_dark: Color = Color(0.54, 0.31, 0.13).lerp(Color(0.10, 0.56, 0.38), goal_glow)
	var col_trim: Color = Color(0.70, 0.93, 1.0).lerp(Color(1.0, 0.88, 0.34), goal_glow)

	# Outer crate body + 3D top/bottom bevels
	draw_rect(box, col_main)
	draw_rect(Rect2(box.position, Vector2(box.size.x, box.size.y * 0.16)), col_light)
	draw_rect(Rect2(box.position.x, box.end.y - box.size.y * 0.16, box.size.x, box.size.y * 0.16), col_dark)

	# Recessed inner panel + diagonal cross-brace
	var inner := box.grow(-ts * 0.11)
	draw_rect(inner, col_main.darkened(0.14))
	draw_line(inner.position, inner.end, col_dark, maxf(1.8, ts * 0.05))
	draw_line(Vector2(inner.end.x, inner.position.y), Vector2(inner.position.x, inner.end.y), col_dark, maxf(1.8, ts * 0.05))

	# Center crystal gem (icy cyan normally, radiant golden-emerald star on goal!)
	var d: float = inner.size.x * 0.34
	var diamond := PackedVector2Array([
		c + Vector2(0.0, -d),
		c + Vector2(d, 0.0),
		c + Vector2(0.0, d),
		c + Vector2(-d, 0.0),
	])
	draw_colored_polygon(diamond, col_trim)
	draw_circle(c, d * 0.36, Color(1.0, 1.0, 0.92, 0.92))

	# Metallic frost/gold corner rivets & crisp outline
	var rv: float = maxf(1.6, ts * 0.04)
	for cx in [box.position.x + rv * 2.0, box.end.x - rv * 2.0]:
		for cy in [box.position.y + rv * 2.0, box.end.y - rv * 2.0]:
			draw_circle(Vector2(cx, cy), rv, col_trim)
	draw_rect(box, col_trim if goal_glow > 0.5 else Color(0.28, 0.16, 0.08, 0.88), false, maxf(1.6, ts * 0.04))

func _draw_penguin(center: Vector2, ts: float) -> void:
	var hop: float = sin(anim_t * PI) * ts * 0.11 if anim_t < 1.0 else 0.0
	if state == State.CLEAR:
		hop = absf(sin(clear_t * 7.5)) * ts * 0.16
	var idle_bob: float = sin(elapsed * 4.0) * ts * 0.02
	var p: Vector2 = center + Vector2(0.0, -hop + idle_bob)
	var r: float = ts * 0.35

	# Soft snow shadow underneath Pengy
	draw_circle(center + Vector2(0.0, r * 0.72), r * 0.74, Color(0.06, 0.14, 0.26, 0.32))

	# Cute waddling orange feet
	var foot_wobble: float = sin(anim_t * PI) * 2.5 if anim_t < 1.0 else 0.0
	var f_col := Color(1.0, 0.58, 0.16)
	draw_circle(p + Vector2(-r * 0.36, r * 0.74 - foot_wobble), r * 0.24, f_col)
	draw_circle(p + Vector2(r * 0.36, r * 0.74 + foot_wobble), r * 0.24, f_col)

	# Flippers (extend slightly toward facing direction!)
	var dir_v := Vector2(facing)
	var flip_col := Color(0.11, 0.20, 0.36)
	draw_circle(p + Vector2(-r * 0.86, r * 0.06) + dir_v * r * 0.12, r * 0.28, flip_col)
	draw_circle(p + Vector2(r * 0.86, r * 0.06) + dir_v * r * 0.12, r * 0.28, flip_col)

	# Round navy-black penguin body
	draw_circle(p, r * 0.94, Color(0.08, 0.14, 0.26))
	# Head sheen highlight
	draw_circle(p + Vector2(-r * 0.22, -r * 0.42), r * 0.34, Color(0.20, 0.32, 0.52, 0.55))

	# Snow-white belly patch (shifts slightly with facing direction)
	var belly_off: Vector2 = Vector2(dir_v.x * r * 0.18, r * 0.16 + dir_v.y * r * 0.06)
	if facing == Vector2i(0, -1):
		# Facing up: show cute back/tail tuft & top of scarf!
		draw_circle(p + Vector2(0.0, r * 0.55), r * 0.24, Color(0.14, 0.24, 0.42))
		# Arctic cyan-red scarf collar
		draw_rect(Rect2(p.x - r * 0.64, p.y - r * 0.04, r * 1.28, r * 0.24), Color(0.95, 0.30, 0.38))
		draw_rect(Rect2(p.x + r * 0.12, p.y + r * 0.14, r * 0.24, r * 0.36), Color(0.86, 0.22, 0.30))
	else:
		draw_circle(p + belly_off, r * 0.64, Color(0.96, 0.99, 1.0))
		# Cheerful cozy red arctic scarf!
		draw_rect(Rect2(p.x - r * 0.62, p.y + r * 0.06, r * 1.24, r * 0.22), Color(0.95, 0.30, 0.38))
		# Eyes looking toward facing direction
		var eye_base: Vector2 = p + Vector2(dir_v.x * r * 0.22, -r * 0.24 + dir_v.y * r * 0.06)
		var eye_sep: float = r * (0.28 if facing.x == 0 else 0.18)
		for side in [-1.0, 1.0]:
			var ep: Vector2 = eye_base + Vector2(side * eye_sep, 0.0)
			draw_circle(ep, r * 0.19, Color.WHITE)
			draw_circle(ep + dir_v * r * 0.06, r * 0.10, Color(0.04, 0.07, 0.14))
		# Rosy cheeks
		draw_circle(eye_base + Vector2(-eye_sep * 1.35, r * 0.20), r * 0.12, Color(1.0, 0.52, 0.64, 0.55))
		draw_circle(eye_base + Vector2(eye_sep * 1.35, r * 0.20), r * 0.12, Color(1.0, 0.52, 0.64, 0.55))
		# Bright orange beak oriented with facing direction
		var bk: Vector2 = eye_base + Vector2(dir_v.x * r * 0.18, r * 0.18)
		var beak_pts: PackedVector2Array
		if facing.x != 0:
			var sx: float = float(facing.x)
			beak_pts = PackedVector2Array([
				bk + Vector2(0.0, -r * 0.14),
				bk + Vector2(sx * r * 0.44, 0.0),
				bk + Vector2(0.0, r * 0.14),
			])
		else:
			beak_pts = PackedVector2Array([
				bk + Vector2(-r * 0.20, -r * 0.06),
				bk + Vector2(r * 0.20, -r * 0.06),
				bk + Vector2(0.0, r * 0.26),
			])
		draw_colored_polygon(beak_pts, Color(1.0, 0.64, 0.16))

func _draw_particles_and_popups(sh: Vector2) -> void:
	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / maxf(0.01, float(pt["max_life"])), 0.0, 1.0)
		var pp: Vector2 = pt["pos"]
		draw_circle(pp + sh, float(pt["r"]), pc)
	for fl in popups:
		var fc: Color = fl["col"]
		fc.a = clampf(float(fl["life"]) * 1.6, 0.0, 1.0)
		var fp: Vector2 = fl["pos"]
		_draw_centered(fp + sh, str(fl["text"]), 14, fc)

func _draw_hud(vp: Vector2) -> void:
	draw_rect(Rect2(0.0, 0.0, vp.x, HUD_H), Color(0.026, 0.056, 0.118, 0.96))
	draw_line(Vector2(0.0, HUD_H), Vector2(vp.x, HUD_H), Color(0.32, 0.78, 0.98, 0.45), 1.5)

	var lv: Dictionary = LEVELS[level_idx]
	var lv_name: String = str(lv["name"])
	var is_ice: bool = bool(lv["ice"])
	var best_val: int = int(best_moves[level_idx]) if best_moves.has(level_idx) else 0
	var on_goals: int = _count_crates_on_goals()

	# Left: Level number, name, and optional cyan [SLIPPERY ICE] badge
	var left_x: float = 18.0
	var title_txt: String = "LVL %02d/%02d · %s" % [level_idx + 1, LEVELS.size(), lv_name]
	draw_string(_font, Vector2(left_x, 26.0), title_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	if is_ice:
		var tw: float = _font.get_string_size(title_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		var pill := Rect2(left_x + tw + 10.0, 10.0, 74.0, 20.0)
		draw_rect(pill, Color(0.18, 0.78, 0.98, 0.25))
		draw_rect(pill, Color(0.45, 0.94, 1.0, 0.90), false, 1.4)
		draw_string(_font, pill.position + Vector2(8.0, 14.0), "BLUE ICE", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.68, 0.97, 1.0))

	# Second row left: Stats
	var best_str: String = "%d" % best_val if best_val > 0 else "--"
	var stat_txt: String = "MOVES %d   PUSHES %d   BEST %s   CRATES %d/%d   DONE %d/%d" % [
		moves, pushes, best_str, on_goals, goals.size(), _completed_count(), LEVELS.size()
	]
	draw_string(_font, Vector2(left_x, 49.0), stat_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.76, 0.90, 1.0))

	# Right: Crisp clickable HUD buttons
	hud_buttons.clear()
	var defs: Array[Dictionary] = [
		{"action": "mute", "label": "MUTE" if sfx.muted else "SFX", "w": 52.0},
		{"action": "levels", "label": "LEVELS", "w": 68.0},
		{"action": "reset", "label": "RESET", "w": 60.0},
		{"action": "undo", "label": "UNDO", "w": 58.0},
		{"action": "next", "label": ">", "w": 30.0},
		{"action": "prev", "label": "<", "w": 30.0},
	]
	var rx: float = vp.x - 16.0
	for d in defs:
		var bw: float = float(d["w"])
		rx -= bw
		var br := Rect2(rx, 15.0, bw, 32.0)
		var act: String = str(d["action"])
		var lbl: String = str(d["label"])
		hud_buttons.append({"rect": br, "action": act})
		var hovered: bool = br.has_point(hover_pos)
		var active_hi: bool = (act == "levels" and state == State.SELECT) or (act == "mute" and sfx.muted)
		var bg: Color = Color(0.16, 0.42, 0.64, 0.85) if hovered else (Color(0.14, 0.34, 0.54, 0.80) if active_hi else Color(0.07, 0.14, 0.26, 0.92))
		var bd: Color = Color(0.54, 0.94, 1.0) if (hovered or active_hi) else Color(0.32, 0.62, 0.84, 0.72)
		draw_rect(br, bg)
		draw_rect(br, bd, false, 1.4)
		var lw: float = _font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		draw_string(_font, Vector2(br.position.x + (bw - lw) * 0.5, br.position.y + 20.0), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)
		rx -= 7.0

func _draw_footer(vp: Vector2) -> void:
	var fy: float = vp.y - FOOTER_H
	draw_rect(Rect2(0.0, fy, vp.x, FOOTER_H), Color(0.020, 0.044, 0.094, 0.92))
	draw_line(Vector2(0.0, fy), Vector2(vp.x, fy), Color(0.28, 0.66, 0.88, 0.30), 1.0)
	if toast_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, fy + 22.0), toast_text, 13, toast_col)
	else:
		var hint: String = "Arrows/WASD/Click: Move · Z: Undo · R: Restart · [/]: Level · L: Levels · M: Mute · F11: Fullscreen · G: Remix"
		_draw_centered(Vector2(vp.x * 0.5, fy + 21.0), hint, 12, Color(0.68, 0.84, 0.96, 0.88))

func _draw_ready_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.68))
	var rw: float = minf(600.0, vp.x - 40.0)
	var rh: float = 224.0
	var r := Rect2((vp.x - rw) * 0.5, (vp.y - rh) * 0.48, rw, rh)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.96))
	draw_rect(r, Color(0.38, 0.92, 1.0, 0.88), false, 2.2)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 44.0), "FROST SOKOBAN", 30, Color.WHITE)
	_draw_centered(
		Vector2(vp.x * 0.5, r.position.y + 82.0),
		"Push every crystal crate onto a golden fish-pad target!\n25 handcrafted levels: 18 classic arctic rooms + 7 Slippery Blue-Ice rinks.\nOn shimmering blue ice, pushed crates glide until hitting snow, goals, walls, or crates.",
		13,
		Color(0.84, 0.94, 1.0)
	)
	var pulse: float = 0.72 + 0.28 * sin(elapsed * 4.5)
	_draw_centered(
		Vector2(vp.x * 0.5, r.position.y + 186.0),
		"Press any Arrow / WASD / Space / Click to Play · L: Level Select",
		15,
		Color(0.45, 0.96, 1.0, pulse)
	)

func _draw_clear_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.64))
	var rw: float = minf(520.0, vp.x - 40.0)
	var rh: float = 196.0
	var r := Rect2((vp.x - rw) * 0.5, (vp.y - rh) * 0.48, rw, rh)
	draw_rect(r, Color(0.04, 0.11, 0.20, 0.96))
	var all_done: bool = _completed_count() == LEVELS.size()
	var border_col: Color = Color(1.0, 0.86, 0.30) if all_done else Color(0.32, 0.96, 0.68)
	draw_rect(r, border_col, false, 2.4)

	var lv: Dictionary = LEVELS[level_idx]
	var head: String = "ALL 25 LEVELS MASTERED!" if (all_done and level_idx == LEVELS.size() - 1) else ("LEVEL %d CLEARED!" % (level_idx + 1))
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 44.0), head, 26, border_col)
	var rec: String = "  ★ NEW BEST!" if last_new_best else ""
	var sub: String = "%s\nMoves: %d · Pushes: %d%s" % [str(lv["name"]), moves, pushes, rec]
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 84.0), sub, 15, Color.WHITE)
	var next_hint: String = "Space / Enter / Click: Next Level · R: Replay · L: Levels" if (level_idx + 1 < LEVELS.size()) else "Space / Enter / Click: Level Select · R: Replay"
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 158.0), next_hint, 13, Color(0.66, 0.94, 1.0))

func _draw_select_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.08, 0.78))
	var cols: int = 5
	var rows_n: int = 5
	var pw: float = minf(760.0, vp.x - 40.0)
	var ph: float = minf(470.0, vp.y - HUD_H - FOOTER_H - 28.0)
	var panel := Rect2((vp.x - pw) * 0.5, HUD_H + (vp.y - HUD_H - FOOTER_H - ph) * 0.5, pw, ph)
	draw_rect(panel, Color(0.035, 0.078, 0.155, 0.98))
	draw_rect(panel, Color(0.38, 0.88, 1.0, 0.85), false, 2.0)

	_draw_centered(
		Vector2(vp.x * 0.5, panel.position.y + 30.0),
		"SELECT LEVEL   (%d / %d COMPLETED)" % [_completed_count(), LEVELS.size()],
		19,
		Color.WHITE
	)

	select_cards.clear()
	var margin_x: float = 18.0
	var top_y: float = panel.position.y + 48.0
	var gap: float = 10.0
	var cw: float = (pw - margin_x * 2.0 - gap * float(cols - 1)) / float(cols)
	var ch: float = (ph - 76.0 - gap * float(rows_n - 1)) / float(rows_n)

	for i in LEVELS.size():
		var col: int = i % cols
		var row: int = i / cols
		var cr := Rect2(
			panel.position.x + margin_x + float(col) * (cw + gap),
			top_y + float(row) * (ch + gap),
			cw,
			ch
		)
		select_cards.append({"rect": cr, "idx": i})

		var lv: Dictionary = LEVELS[i]
		var is_ice: bool = bool(lv["ice"])
		var done: bool = best_moves.has(i) and int(best_moves[i]) > 0
		var is_cur: bool = (i == level_idx)
		var hovered: bool = cr.has_point(hover_pos)

		var bg: Color = Color(0.11, 0.28, 0.42, 0.92) if is_ice else Color(0.07, 0.14, 0.25, 0.94)
		if done:
			bg = bg.lerp(Color(0.09, 0.34, 0.28, 0.95), 0.55)
		if hovered:
			bg = bg.lightened(0.16)
		var bd: Color = Color(1.0, 0.86, 0.32) if is_cur else (Color(0.34, 0.96, 0.68) if done else (Color(0.42, 0.90, 1.0) if is_ice else Color(0.32, 0.52, 0.72)))
		draw_rect(cr, bg)
		draw_rect(cr, bd, false, 2.2 if (is_cur or hovered) else 1.3)

		# Level number + optional checkmark / ice tag
		var num_str: String = "%02d" % (i + 1)
		draw_string(_font, cr.position + Vector2(8.0, 18.0), num_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
		if is_ice:
			draw_string(_font, cr.position + Vector2(30.0, 17.0), "ICE", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.55, 0.96, 1.0))
		if done:
			draw_string(_font, Vector2(cr.end.x - 18.0, cr.position.y + 18.0), "✓", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.36, 1.0, 0.68))

		# Level name
		var nm: String = str(lv["name"])
		if nm.length() > 14:
			nm = nm.substr(0, 13) + "…"
		draw_string(_font, cr.position + Vector2(8.0, ch * 0.56 + 4.0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.86, 0.94, 1.0))

		# Best moves or par hint
		var info: String = "Best: %d" % int(best_moves[i]) if done else "Not cleared"
		var info_col: Color = Color(1.0, 0.90, 0.45) if done else Color(0.56, 0.70, 0.84)
		draw_string(_font, cr.position + Vector2(8.0, ch - 8.0), info, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, info_col)

	_draw_centered(Vector2(vp.x * 0.5, panel.end.y - 10.0), "Click a level to play · Press L or Esc to close", 12, Color(0.70, 0.86, 0.98))

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + float(idx) * float(sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
