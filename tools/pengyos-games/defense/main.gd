extends Node2D
## Arctic Defense — Polar Tower Defense Strategy (Godot 4.8).
## 3 selectable maps, 4 upgradable towers (Lv1-Lv3), 20 handcrafted waves + Endless Mode.
## Controls:
##   1-4: Select Tower · Click Snow: Build · Click Tower: Inspect · Right-Click/Esc: Cancel
##   U: Upgrade · T: Target Priority · S: Sell · Space: Next Wave / Early Send
##   F: 1x/2x Speed · P: Pause · R: Restart · M: Mute · F11: Fullscreen · G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "defense"
const SLUG_WAVE := "defense_wave"

const FIELD_W := 1000.0
const FIELD_H := 660.0
const HUD_H := 48.0

const COLS := 16
const ROWS := 12
const TILE := 48.0
const GRID_X := 12.0
const GRID_Y := 58.0

const SIDE_X := 792.0
const SIDE_Y := 58.0
const SIDE_W := 196.0
const SIDE_H := 576.0

const START_GOLD := 160
const START_LIVES := 20
const MAX_WAVES := 20
const INTER_WAVE_WAIT := 12.0

enum State { TITLE, PLAYING, PAUSED, VICTORY, GAMEOVER }
enum TileType { SNOW, PATH, ROCK }
enum TargetMode { FIRST, STRONG, CLOSE }

const TARGET_LABELS: Array[String] = ["FIRST", "STRONG", "CLOSE"]

const MAPS: Array[Dictionary] = [
	{
		"name": "Glacier Bend",
		"sub": "Classic S-Curve · Intro",
		"accent": Color(0.32, 0.88, 1.0),
		"waypoints": [
			Vector2i(0, 2), Vector2i(12, 2), Vector2i(12, 5),
			Vector2i(3, 5), Vector2i(3, 9), Vector2i(15, 9),
		],
		"rocks": [Vector2i(14, 1), Vector2i(1, 7), Vector2i(14, 11), Vector2i(7, 0)],
	},
	{
		"name": "Twin Fjord",
		"sub": "Island Switchbacks · Tactical",
		"accent": Color(0.34, 0.96, 0.72),
		"waypoints": [
			Vector2i(0, 1), Vector2i(2, 1), Vector2i(2, 10),
			Vector2i(6, 10), Vector2i(6, 2), Vector2i(10, 2),
			Vector2i(10, 10), Vector2i(13, 10), Vector2i(13, 1), Vector2i(15, 1),
		],
		"rocks": [Vector2i(0, 11), Vector2i(8, 0), Vector2i(15, 11)],
	},
	{
		"name": "Frozen Spiral",
		"sub": "Grand Igloo Core · Expert",
		"accent": Color(0.76, 0.54, 1.0),
		"waypoints": [
			Vector2i(0, 1), Vector2i(14, 1), Vector2i(14, 10),
			Vector2i(1, 10), Vector2i(1, 3), Vector2i(12, 3),
			Vector2i(12, 8), Vector2i(3, 8), Vector2i(3, 5), Vector2i(9, 5),
		],
		"rocks": [Vector2i(0, 11), Vector2i(15, 0), Vector2i(15, 11)],
	},
]

const TOWER_ORDER: Array[String] = ["cannon", "cryo", "mortar", "tesla"]

const TOWER_DEFS: Dictionary = {
	"cannon": {
		"name": "Igloo Cannon",
		"short": "Cannon",
		"key": "1",
		"role": "Fast Snowball",
		"desc": "Snappy single-target snowball launcher with high fire rate.",
		"cost": 50,
		"upg": [40, 65],
		"dmg": [18.0, 32.0, 52.0],
		"rng": [148.0, 170.0, 194.0],
		"rate": [2.05, 2.55, 3.15],
		"col": Color(0.34, 0.84, 1.0),
	},
	"cryo": {
		"name": "Cryo Spire",
		"short": "Cryo",
		"key": "2",
		"role": "40-60% Frost Slow",
		"desc": "Frost pulse beam slows enemies in a chill radius and deals cold DPS.",
		"cost": 75,
		"upg": [55, 85],
		"dmg": [14.0, 24.0, 38.0],
		"rng": [138.0, 158.0, 178.0],
		"rate": [1.35, 1.55, 1.85],
		"slow": [0.40, 0.50, 0.60],
		"slow_dur": [2.3, 2.7, 3.2],
		"splash": [54.0, 68.0, 82.0],
		"col": Color(0.24, 0.96, 0.90),
	},
	"mortar": {
		"name": "Snowball Mortar",
		"short": "Mortar",
		"key": "3",
		"role": "Heavy AoE Splash",
		"desc": "Lobs explosive snow-shells with huge splash burst. Shreds swarms!",
		"cost": 100,
		"upg": [75, 115],
		"dmg": [44.0, 78.0, 130.0],
		"rng": [212.0, 238.0, 266.0],
		"rate": [0.64, 0.75, 0.88],
		"splash": [76.0, 92.0, 110.0],
		"col": Color(1.0, 0.72, 0.30),
	},
	"tesla": {
		"name": "Aurora Tesla",
		"short": "Tesla",
		"key": "4",
		"role": "Chain Armor-Pierce",
		"desc": "Instant chain lightning jumping 3-5 targets. Ignores boiler armor!",
		"cost": 130,
		"upg": [95, 145],
		"dmg": [34.0, 58.0, 96.0],
		"rng": [160.0, 180.0, 202.0],
		"rate": [1.08, 1.24, 1.44],
		"chains": [3, 4, 5],
		"jump_rng": [108.0, 124.0, 142.0],
		"col": Color(0.42, 1.0, 0.68),
	},
}

const ENEMY_DEFS: Dictionary = {
	"scout": {
		"name": "Scout Spark",
		"hp": 42.0, "spd": 86.0, "armor": 0.0, "gold": 8, "score": 25, "lives": 1, "r": 10.0,
		"col": Color(1.0, 0.56, 0.16), "trim": Color(1.0, 0.90, 0.42),
	},
	"bot": {
		"name": "Heat Bot",
		"hp": 86.0, "spd": 64.0, "armor": 0.0, "gold": 11, "score": 40, "lives": 1, "r": 12.0,
		"col": Color(0.95, 0.36, 0.16), "trim": Color(1.0, 0.76, 0.30),
	},
	"ember": {
		"name": "Fast Ember",
		"hp": 62.0, "spd": 126.0, "armor": 0.0, "gold": 12, "score": 50, "lives": 1, "r": 10.5,
		"col": Color(1.0, 0.24, 0.30), "trim": Color(1.0, 0.88, 0.38),
	},
	"boiler": {
		"name": "Armored Boiler",
		"hp": 235.0, "spd": 44.0, "armor": 0.36, "gold": 22, "score": 95, "lives": 2, "r": 15.0,
		"col": Color(0.76, 0.44, 0.22), "trim": Color(0.92, 0.74, 0.44),
	},
	"swarm": {
		"name": "Swarm Drone",
		"hp": 30.0, "spd": 98.0, "armor": 0.0, "gold": 5, "score": 18, "lives": 1, "r": 7.5,
		"col": Color(1.0, 0.48, 0.12), "trim": Color(1.0, 0.94, 0.55),
	},
	"boss": {
		"name": "Boss Furnace",
		"hp": 1150.0, "spd": 34.0, "armor": 0.25, "gold": 130, "score": 600, "lives": 5, "r": 21.0,
		"col": Color(0.86, 0.16, 0.14), "trim": Color(1.0, 0.82, 0.22),
	},
}

const WAVES: Array[Dictionary] = [
	{"name": "First Thaw", "groups": [{"t": "scout", "n": 10, "dt": 0.82, "hp": 1.0}]},
	{"name": "Heat Patrol", "groups": [{"t": "scout", "n": 7, "dt": 0.70, "hp": 1.05}, {"t": "bot", "n": 6, "dt": 0.95, "hp": 1.0}]},
	{"name": "Ember Rush", "groups": [{"t": "ember", "n": 11, "dt": 0.62, "hp": 1.0}, {"t": "bot", "n": 6, "dt": 0.85, "hp": 1.1}]},
	{"name": "Iron March", "groups": [{"t": "bot", "n": 8, "dt": 0.75, "hp": 1.15}, {"t": "boiler", "n": 4, "dt": 1.45, "hp": 1.0}]},
	{"name": "BOSS: Furnace Mk.I", "groups": [{"t": "scout", "n": 8, "dt": 0.52, "hp": 1.15}, {"t": "boss", "n": 1, "dt": 1.8, "hp": 1.0}, {"t": "bot", "n": 6, "dt": 0.75, "hp": 1.2}]},
	{"name": "Spark Swarm", "groups": [{"t": "swarm", "n": 24, "dt": 0.26, "hp": 1.05}, {"t": "ember", "n": 6, "dt": 0.65, "hp": 1.2}]},
	{"name": "Boiler Brigade", "groups": [{"t": "boiler", "n": 8, "dt": 1.20, "hp": 1.15}, {"t": "bot", "n": 10, "dt": 0.65, "hp": 1.25}]},
	{"name": "Scorch Sprint", "groups": [{"t": "ember", "n": 16, "dt": 0.48, "hp": 1.28}, {"t": "swarm", "n": 18, "dt": 0.24, "hp": 1.15}]},
	{"name": "Thermal Siege", "groups": [{"t": "boiler", "n": 10, "dt": 1.05, "hp": 1.32}, {"t": "bot", "n": 12, "dt": 0.58, "hp": 1.38}, {"t": "ember", "n": 10, "dt": 0.52, "hp": 1.32}]},
	{"name": "BOSS: Magma Core", "groups": [{"t": "swarm", "n": 16, "dt": 0.24, "hp": 1.25}, {"t": "boss", "n": 1, "dt": 2.0, "hp": 1.80}, {"t": "boiler", "n": 6, "dt": 1.10, "hp": 1.38}]},
	{"name": "Locust Sparks", "groups": [{"t": "swarm", "n": 36, "dt": 0.20, "hp": 1.35}, {"t": "ember", "n": 12, "dt": 0.45, "hp": 1.45}]},
	{"name": "Heavy Foundry", "groups": [{"t": "boiler", "n": 14, "dt": 0.92, "hp": 1.55}, {"t": "bot", "n": 14, "dt": 0.50, "hp": 1.60}]},
	{"name": "Blaze Blitz", "groups": [{"t": "ember", "n": 24, "dt": 0.38, "hp": 1.62}, {"t": "scout", "n": 16, "dt": 0.35, "hp": 1.70}]},
	{"name": "Iron & Fire", "groups": [{"t": "boiler", "n": 12, "dt": 0.85, "hp": 1.72}, {"t": "swarm", "n": 26, "dt": 0.20, "hp": 1.50}, {"t": "ember", "n": 12, "dt": 0.42, "hp": 1.72}]},
	{"name": "BOSS: Twin Furnaces", "groups": [{"t": "boss", "n": 2, "dt": 3.4, "hp": 2.20}, {"t": "bot", "n": 14, "dt": 0.48, "hp": 1.85}, {"t": "swarm", "n": 22, "dt": 0.20, "hp": 1.65}]},
	{"name": "Overheated Hive", "groups": [{"t": "swarm", "n": 46, "dt": 0.16, "hp": 1.75}, {"t": "boiler", "n": 14, "dt": 0.80, "hp": 1.95}]},
	{"name": "Inferno Express", "groups": [{"t": "ember", "n": 28, "dt": 0.34, "hp": 2.05}, {"t": "boiler", "n": 12, "dt": 0.82, "hp": 2.15}]},
	{"name": "Molten Phalanx", "groups": [{"t": "boiler", "n": 20, "dt": 0.72, "hp": 2.30}, {"t": "bot", "n": 22, "dt": 0.42, "hp": 2.35}]},
	{"name": "Solar Flare", "groups": [{"t": "ember", "n": 30, "dt": 0.30, "hp": 2.45}, {"t": "swarm", "n": 36, "dt": 0.16, "hp": 2.10}, {"t": "boiler", "n": 14, "dt": 0.72, "hp": 2.55}]},
	{"name": "FINAL BOSS: Grand Reactor", "groups": [{"t": "boss", "n": 1, "dt": 2.2, "hp": 3.85}, {"t": "boiler", "n": 16, "dt": 0.65, "hp": 2.70}, {"t": "boss", "n": 2, "dt": 3.2, "hp": 2.50}, {"t": "ember", "n": 24, "dt": 0.30, "hp": 2.65}]},
]

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var state: int = State.TITLE
var map_idx: int = 0
var endless_mode: bool = false
var speed_mult: float = 1.0

var gold: int = START_GOLD
var lives: int = START_LIVES
var wave: int = 0
var score: int = 0
var best_score: int = 0
var best_wave: int = 0
var total_kills: int = 0

var grid: Array[int] = []
var path_points: PackedVector2Array = PackedVector2Array()
var seg_lengths: PackedFloat32Array = PackedFloat32Array()
var total_path_len: float = 1.0
var entry_tile: Vector2i = Vector2i.ZERO
var igloo_tile: Vector2i = Vector2i.ZERO

var towers: Array[Dictionary] = []
var enemies: Array[Dictionary] = []
var projectiles: Array[Dictionary] = []
var beams: Array[Dictionary] = []
var shockwaves: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var snow_flakes: Array[Dictionary] = []

var spawn_queue: Array[Dictionary] = []
var spawn_timer: float = 0.0
var wave_active: bool = false
var inter_wave_timer: float = 0.0
var current_wave_name: String = ""

var build_type: String = ""
var selected_tower_idx: int = -1
var hover_tile: Vector2i = Vector2i(-1, -1)
var mouse_local: Vector2 = Vector2.ZERO

var elapsed: float = 0.0
var shake: float = 0.0
var igloo_flash: float = 0.0
var banner_text: String = ""
var banner_sub: String = ""
var banner_timer: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0
var _next_enemy_id: int = 1
var _next_tower_id: int = 1

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Arctic Defense")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	best_score = Shell.load_best(SLUG, 0)
	best_wave = Shell.load_best(SLUG_WAVE, 0)
	_init_snow()
	_load_map(map_idx)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	# Verify all 3 maps build valid paths & snow tiles
	for mi in MAPS.size():
		_load_map(mi)
		assert(path_points.size() >= 2, "Map %d path invalid" % mi)
		assert(total_path_len > 200.0, "Map %d path too short" % mi)
	_start_new_game(0)
	gold = 999
	# Find 4 distinct buildable snow tiles near the path
	var spots: Array[Vector2i] = []
	for r in ROWS:
		for c in COLS:
			if _get_tile(c, r) == TileType.SNOW:
				spots.append(Vector2i(c, r))
			if spots.size() >= 4:
				break
		if spots.size() >= 4:
			break
	assert(spots.size() == 4, "Not enough snow tiles")
	for i in TOWER_ORDER.size():
		var ok: bool = _place_tower(spots[i], TOWER_ORDER[i])
		assert(ok, "Failed to place tower %s" % TOWER_ORDER[i])
	assert(towers.size() == 4, "Expected 4 towers")
	selected_tower_idx = 0
	var upg_ok: bool = _upgrade_selected_tower()
	assert(upg_ok, "Upgrade failed")
	_cycle_selected_target_mode()
	_start_next_wave(false)
	for _tick in 90:
		_step(1.0 / 60.0)
	var prev_gold: int = gold
	selected_tower_idx = 3
	_sell_selected_tower()
	assert(gold > prev_gold, "Sell refund failed")
	assert(towers.size() == 3, "Tower sell count mismatch")
	print("SMOKE_OK defense maps=%d towers=%d enemies=%d gold=%d wave=%d score=%d" % [MAPS.size(), towers.size(), enemies.size(), gold, wave, score])
	get_tree().quit(0)

func _init_snow() -> void:
	snow_flakes.clear()
	for _i in 64:
		snow_flakes.append({
			"x": _rng.randf_range(0.0, FIELD_W),
			"y": _rng.randf_range(0.0, FIELD_H),
			"r": _rng.randf_range(1.1, 2.8),
			"vy": _rng.randf_range(16.0, 44.0),
			"vx": _rng.randf_range(-16.0, -4.0),
			"phase": _rng.randf_range(0.0, TAU),
		})

func _viewport_origin() -> Vector2:
	var vp: Vector2 = get_viewport_rect().size
	return Vector2((vp.x - FIELD_W) * 0.5, (vp.y - FIELD_H) * 0.5)

func _tile_center(c: int, r: int) -> Vector2:
	return Vector2(GRID_X + (float(c) + 0.5) * TILE, GRID_Y + (float(r) + 0.5) * TILE)

func _get_tile(c: int, r: int) -> int:
	if c < 0 or c >= COLS or r < 0 or r >= ROWS:
		return TileType.ROCK
	return grid[r * COLS + c]

func _set_tile(c: int, r: int, t: int) -> void:
	if c >= 0 and c < COLS and r >= 0 and r < ROWS:
		grid[r * COLS + c] = t

func _tower_at(c: int, r: int) -> int:
	for i in towers.size():
		if int(towers[i]["col"]) == c and int(towers[i]["row"]) == r:
			return i
	return -1

func _load_map(idx: int) -> void:
	map_idx = clampi(idx, 0, MAPS.size() - 1)
	grid.clear()
	grid.resize(COLS * ROWS)
	for i in grid.size():
		grid[i] = TileType.SNOW

	var mdef: Dictionary = MAPS[map_idx]
	var wps: Array = mdef["waypoints"]
	var rocks: Array = mdef["rocks"]

	# Rasterize orthogonal path segments
	path_points = PackedVector2Array()
	var first_wp: Vector2i = wps[0]
	var last_wp: Vector2i = wps[wps.size() - 1]
	entry_tile = first_wp
	igloo_tile = last_wp
	path_points.append(Vector2(GRID_X - 8.0, _tile_center(first_wp.x, first_wp.y).y))

	for i in wps.size():
		var wp: Vector2i = wps[i]
		path_points.append(_tile_center(wp.x, wp.y))
		_set_tile(wp.x, wp.y, TileType.PATH)
		if i > 0:
			var prev: Vector2i = wps[i - 1]
			var cx: int = prev.x
			var cy: int = prev.y
			while cx != wp.x or cy != wp.y:
				if cx < wp.x: cx += 1
				elif cx > wp.x: cx -= 1
				if cy < wp.y: cy += 1
				elif cy > wp.y: cy -= 1
				_set_tile(cx, cy, TileType.PATH)

	for rk in rocks:
		var rpos: Vector2i = rk
		if _get_tile(rpos.x, rpos.y) == TileType.SNOW:
			_set_tile(rpos.x, rpos.y, TileType.ROCK)

	seg_lengths = PackedFloat32Array()
	total_path_len = 0.0
	for i in range(path_points.size() - 1):
		var d: float = path_points[i].distance_to(path_points[i + 1])
		seg_lengths.append(d)
		total_path_len += d
	total_path_len = maxf(1.0, total_path_len)

func _sample_path_pos(dist: float) -> Vector2:
	var rem: float = clampf(dist, 0.0, total_path_len)
	for i in seg_lengths.size():
		var sl: float = seg_lengths[i]
		if rem <= sl or i == seg_lengths.size() - 1:
			var frac: float = rem / maxf(0.001, sl)
			return path_points[i].lerp(path_points[i + 1], clampf(frac, 0.0, 1.0))
		rem -= sl
	return path_points[path_points.size() - 1]

func _sample_path_dir(dist: float) -> Vector2:
	var rem: float = clampf(dist, 0.0, total_path_len)
	for i in seg_lengths.size():
		var sl: float = seg_lengths[i]
		if rem <= sl or i == seg_lengths.size() - 1:
			var dv: Vector2 = path_points[i + 1] - path_points[i]
			return dv.normalized() if dv.length_squared() > 0.001 else Vector2.RIGHT
		rem -= sl
	return Vector2.RIGHT

func _start_new_game(chosen_map: int) -> void:
	_load_map(chosen_map)
	state = State.PLAYING
	endless_mode = false
	speed_mult = 1.0
	gold = START_GOLD
	lives = START_LIVES
	wave = 0
	score = 0
	total_kills = 0
	towers.clear()
	enemies.clear()
	projectiles.clear()
	beams.clear()
	shockwaves.clear()
	particles.clear()
	popups.clear()
	spawn_queue.clear()
	spawn_timer = 0.0
	wave_active = false
	inter_wave_timer = 0.0
	current_wave_name = ""
	build_type = "cannon"
	selected_tower_idx = -1
	shake = 0.0
	igloo_flash = 0.0
	_show_banner("DEFEND THE IGLOO!", "Place towers on snow tiles · Press SPACE to launch Wave 1", 2.8)
	sfx.play_powerup()

func _show_banner(title: String, sub: String, dur: float = 2.2) -> void:
	banner_text = title
	banner_sub = sub
	banner_timer = dur

func _add_score(pts: int) -> void:
	score += pts
	if score > best_score:
		best_score = score
		Shell.save_best(SLUG, best_score)

func _record_wave_best(w: int) -> void:
	if w > best_wave:
		best_wave = w
		Shell.save_best(SLUG_WAVE, best_wave)

func _spawn_particles(pos: Vector2, col: Color, count: int = 10, spd_max: float = 180.0, r_max: float = 4.2) -> void:
	for _i in count:
		var a: float = _rng.randf_range(0.0, TAU)
		var s: float = _rng.randf_range(28.0, spd_max)
		var ml: float = _rng.randf_range(0.22, 0.52)
		particles.append({
			"pos": pos,
			"vel": Vector2(cos(a), sin(a)) * s,
			"r": _rng.randf_range(1.6, r_max),
			"life": ml,
			"max_life": ml,
			"col": col,
		})

func _add_popup(pos: Vector2, text: String, col: Color) -> void:
	popups.append({"pos": pos, "text": text, "col": col, "life": 0.95})

func _get_wave_spec(w_num: int) -> Dictionary:
	if w_num >= 1 and w_num <= WAVES.size():
		return WAVES[w_num - 1]
	# Procedural Endless Mode wave (Wave 21+)
	var extra: int = w_num - MAX_WAVES
	var scale: float = 2.85 * pow(1.16, float(extra))
	var groups: Array[Dictionary] = []
	var wname: String = "Endless Assault %d" % w_num
	if w_num % 5 == 0:
		wname = "ENDLESS BOSS: Reactor #%d" % (w_num / 5)
		groups.append({"t": "boss", "n": 2 + extra / 5, "dt": 2.6, "hp": scale * 1.15})
		groups.append({"t": "boiler", "n": 14 + extra * 2, "dt": 0.62, "hp": scale})
		groups.append({"t": "ember", "n": 20 + extra * 2, "dt": 0.30, "hp": scale})
	elif w_num % 3 == 0:
		wname = "Endless Swarm %d" % w_num
		groups.append({"t": "swarm", "n": 40 + extra * 4, "dt": 0.14, "hp": scale * 0.92})
		groups.append({"t": "ember", "n": 22 + extra * 2, "dt": 0.28, "hp": scale})
		groups.append({"t": "boiler", "n": 12 + extra, "dt": 0.68, "hp": scale})
	else:
		groups.append({"t": "boiler", "n": 14 + extra * 2, "dt": 0.66, "hp": scale})
		groups.append({"t": "bot", "n": 20 + extra * 2, "dt": 0.36, "hp": scale})
		groups.append({"t": "ember", "n": 18 + extra * 2, "dt": 0.30, "hp": scale})
	return {"name": wname, "groups": groups}

func _can_send_wave() -> bool:
	if state != State.PLAYING:
		return false
	if wave == 0:
		return true
	if not endless_mode and wave >= MAX_WAVES:
		return false
	if not wave_active:
		return true
	# Allow early send once current wave finishes spawning!
	return spawn_queue.is_empty()

func _early_send_bonus() -> int:
	if wave == 0:
		return 0
	if wave_active and spawn_queue.is_empty():
		return 14 + wave * 3
	if not wave_active and inter_wave_timer > 0.4:
		return 8 + wave * 2 + int(ceil(inter_wave_timer * 2.0))
	return 0

func _start_next_wave(award_early_bonus: bool = true) -> void:
	if not _can_send_wave():
		return
	var bonus: int = _early_send_bonus() if award_early_bonus else 0
	if bonus > 0:
		gold += bonus
		_add_score(bonus * 4)
		_add_popup(Vector2(GRID_X + 180.0, GRID_Y + 34.0), "+%dg EARLY SEND!" % bonus, Color(1.0, 0.90, 0.32))
		sfx.play_score(1.18)
	else:
		sfx.play_powerup()

	wave += 1
	_record_wave_best(wave)
	var spec: Dictionary = _get_wave_spec(wave)
	current_wave_name = str(spec["name"])
	var groups: Array = spec["groups"]
	var t_off: float = 0.15
	for g in groups:
		var etype: String = str(g["t"])
		var cnt: int = int(g["n"])
		var dt_gap: float = float(g["dt"])
		var hp_mult: float = float(g["hp"])
		for _i in cnt:
			spawn_queue.append({"t": etype, "delay": t_off, "hp_mult": hp_mult})
			t_off = dt_gap
		t_off = 0.85

	wave_active = true
	inter_wave_timer = 0.0
	var is_boss: bool = current_wave_name.contains("BOSS")
	_show_banner("WAVE %d — %s" % [wave, current_wave_name], "Brace for thermal assault!" if not is_boss else "WARNING: Heavy Boss Furnace approaching!", 2.4)
	if is_boss:
		shake = maxf(shake, 5.5)

func _spawn_enemy(etype: String, hp_mult: float) -> void:
	var edef: Dictionary = ENEMY_DEFS[etype]
	var max_hp: float = float(edef["hp"]) * hp_mult
	var start_pos: Vector2 = _sample_path_pos(0.0)
	enemies.append({
		"id": _next_enemy_id,
		"type": etype,
		"hp": max_hp,
		"max_hp": max_hp,
		"spd": float(edef["spd"]),
		"armor": float(edef["armor"]),
		"gold": int(edef["gold"]),
		"score": int(edef["score"]),
		"lives": int(edef["lives"]),
		"r": float(edef["r"]),
		"dist": 0.0,
		"pos": start_pos,
		"dir": _sample_path_dir(0.0),
		"slow_amt": 0.0,
		"slow_t": 0.0,
		"flash": 0.0,
		"wobble": _rng.randf_range(0.0, TAU),
	})
	_next_enemy_id += 1

func _place_tower(cell: Vector2i, ttype: String) -> bool:
	if not TOWER_DEFS.has(ttype):
		return false
	if _get_tile(cell.x, cell.y) != TileType.SNOW:
		return false
	if _tower_at(cell.x, cell.y) != -1:
		return false
	var tdef: Dictionary = TOWER_DEFS[ttype]
	var cost: int = int(tdef["cost"])
	if gold < cost:
		sfx.play_hit()
		_add_popup(_tile_center(cell.x, cell.y) - Vector2(30.0, 14.0), "Need %dg!" % cost, Color(1.0, 0.45, 0.45))
		return false
	gold -= cost
	var center: Vector2 = _tile_center(cell.x, cell.y)
	towers.append({
		"id": _next_tower_id,
		"type": ttype,
		"col": cell.x,
		"row": cell.y,
		"pos": center,
		"level": 0,
		"spent": cost,
		"cd": 0.08,
		"angle": 0.0,
		"recoil": 0.0,
		"target_mode": TargetMode.FIRST,
		"kills": 0,
		"damage": 0.0,
		"pulse": 0.0,
	})
	_next_tower_id += 1
	selected_tower_idx = towers.size() - 1
	_spawn_particles(center, tdef["col"] as Color, 14, 130.0, 3.8)
	_add_popup(center - Vector2(20.0, 16.0), "-%dg" % cost, Color(0.75, 0.94, 1.0))
	sfx.play_drop()
	return true

func _tower_upgrade_cost(t: Dictionary) -> int:
	var lvl: int = int(t["level"])
	if lvl >= 2:
		return -1
	var tdef: Dictionary = TOWER_DEFS[str(t["type"])]
	var upgs: Array = tdef["upg"]
	return int(upgs[lvl])

func _tower_stat(t: Dictionary, key: String, lvl_override: int = -1) -> float:
	var tdef: Dictionary = TOWER_DEFS[str(t["type"])]
	var lvl: int = int(t["level"]) if lvl_override < 0 else clampi(lvl_override, 0, 2)
	var arr: Array = tdef[key]
	return float(arr[lvl])

func _upgrade_selected_tower() -> bool:
	if selected_tower_idx < 0 or selected_tower_idx >= towers.size():
		return false
	var t: Dictionary = towers[selected_tower_idx]
	var cost: int = _tower_upgrade_cost(t)
	if cost < 0:
		return false
	if gold < cost:
		sfx.play_hit()
		_add_popup((t["pos"] as Vector2) - Vector2(30.0, 18.0), "Need %dg!" % cost, Color(1.0, 0.45, 0.45))
		return false
	gold -= cost
	t["level"] = int(t["level"]) + 1
	t["spent"] = int(t["spent"]) + cost
	t["pulse"] = 1.0
	var pos: Vector2 = t["pos"]
	var tdef: Dictionary = TOWER_DEFS[str(t["type"])]
	_spawn_particles(pos, Color(1.0, 0.92, 0.40), 18, 160.0, 4.4)
	_spawn_particles(pos, tdef["col"] as Color, 12, 140.0, 3.6)
	_add_popup(pos - Vector2(24.0, 20.0), "LV %d!" % (int(t["level"]) + 1), Color(1.0, 0.92, 0.35))
	sfx.play_powerup()
	return true

func _cycle_selected_target_mode() -> void:
	if selected_tower_idx < 0 or selected_tower_idx >= towers.size():
		return
	var t: Dictionary = towers[selected_tower_idx]
	t["target_mode"] = (int(t["target_mode"]) + 1) % 3
	sfx.play_click(1.15)

func _sell_selected_tower() -> void:
	if selected_tower_idx < 0 or selected_tower_idx >= towers.size():
		return
	var t: Dictionary = towers[selected_tower_idx]
	var refund: int = int(round(float(t["spent"]) * 0.70))
	var pos: Vector2 = t["pos"]
	gold += refund
	towers.remove_at(selected_tower_idx)
	selected_tower_idx = -1
	_spawn_particles(pos, Color(1.0, 0.86, 0.32), 14, 130.0, 3.8)
	_add_popup(pos - Vector2(22.0, 14.0), "+%dg" % refund, Color(1.0, 0.88, 0.35))
	sfx.play_score(0.88)

func _find_enemy_by_id(eid: int) -> int:
	for i in enemies.size():
		if int(enemies[i]["id"]) == eid:
			return i
	return -1

func _pick_target(t: Dictionary) -> int:
	var tpos: Vector2 = t["pos"]
	var rng_sq: float = _tower_stat(t, "rng")
	rng_sq = rng_sq * rng_sq
	var mode: int = int(t["target_mode"])
	var best_idx: int = -1
	var best_metric: float = -1e18
	for i in enemies.size():
		var e: Dictionary = enemies[i]
		var epos: Vector2 = e["pos"]
		var d2: float = tpos.distance_squared_to(epos)
		if d2 > rng_sq:
			continue
		var metric: float = 0.0
		match mode:
			TargetMode.FIRST:
				metric = float(e["dist"])
			TargetMode.STRONG:
				metric = float(e["hp"]) * 10000.0 + float(e["dist"])
			TargetMode.CLOSE:
				metric = -d2
		if metric > best_metric:
			best_metric = metric
			best_idx = i
	return best_idx

func _damage_enemy(e_idx: int, raw_dmg: float, pierce_armor: bool, src_tower_id: int) -> bool:
	if e_idx < 0 or e_idx >= enemies.size():
		return false
	var e: Dictionary = enemies[e_idx]
	var armor: float = float(e["armor"])
	var dmg: float = raw_dmg if pierce_armor else raw_dmg * (1.0 - armor)
	e["hp"] = float(e["hp"]) - dmg
	e["flash"] = 0.14

	if src_tower_id > 0:
		for tw in towers:
			if int(tw["id"]) == src_tower_id:
				tw["damage"] = float(tw["damage"]) + dmg
				break

	if float(e["hp"]) <= 0.0:
		var epos: Vector2 = e["pos"]
		var etype: String = str(e["type"])
		var edef: Dictionary = ENEMY_DEFS[etype]
		var reward: int = int(e["gold"])
		var pts: int = int(e["score"])
		gold += reward
		total_kills += 1
		_add_score(pts)
		if src_tower_id > 0:
			for tw in towers:
				if int(tw["id"]) == src_tower_id:
					tw["kills"] = int(tw["kills"]) + 1
					break
		var is_boss: bool = (etype == "boss")
		_spawn_particles(epos, edef["col"] as Color, 28 if is_boss else 10, 260.0 if is_boss else 160.0, 5.5 if is_boss else 3.6)
		_spawn_particles(epos, edef["trim"] as Color, 16 if is_boss else 5, 200.0 if is_boss else 130.0, 4.0 if is_boss else 2.8)
		_add_popup(epos - Vector2(14.0, 12.0), "+%dg" % reward, Color(1.0, 0.90, 0.36))
		if is_boss:
			shake = maxf(shake, 9.0)
			shockwaves.append({"pos": epos, "r": 12.0, "max_r": 96.0, "col": Color(1.0, 0.62, 0.22), "life": 0.45, "max_life": 0.45})
			sfx.play_explosion()
		else:
			sfx.play_bounce(clampf(0.95 + _rng.randf_range(-0.1, 0.25), 0.85, 1.35))
		enemies.remove_at(e_idx)
		return true
	return false

func _apply_chill(e: Dictionary, slow_amt: float, slow_dur: float) -> void:
	e["slow_amt"] = maxf(float(e["slow_amt"]), slow_amt)
	e["slow_t"] = maxf(float(e["slow_t"]), slow_dur)

func _fire_tower(t: Dictionary, target_idx: int) -> void:
	var ttype: String = str(t["type"])
	var tpos: Vector2 = t["pos"]
	var tid: int = int(t["id"])
	var e: Dictionary = enemies[target_idx]
	var epos: Vector2 = e["pos"]
	var dmg: float = _tower_stat(t, "dmg")
	t["angle"] = (epos - tpos).angle()
	t["recoil"] = 1.0

	match ttype:
		"cannon":
			var muzzle: Vector2 = tpos + Vector2(cos(float(t["angle"])), sin(float(t["angle"]))) * 15.0
			projectiles.append({
				"kind": "snowball",
				"pos": muzzle,
				"target_id": int(e["id"]),
				"target_pos": epos,
				"spd": 540.0,
				"dmg": dmg,
				"twin": int(t["level"]) >= 2,
				"src_id": tid,
				"trail": [],
			})
			sfx.play_flap()

		"cryo":
			var slow_amt: float = _tower_stat(t, "slow")
			var slow_dur: float = _tower_stat(t, "slow_dur")
			var splash_r: float = _tower_stat(t, "splash")
			var pts := PackedVector2Array([tpos + Vector2(0.0, -8.0), epos])
			beams.append({
				"kind": "cryo",
				"pts": pts,
				"col": Color(0.28, 0.96, 1.0),
				"life": 0.22,
				"max_life": 0.22,
			})
			shockwaves.append({
				"pos": epos,
				"r": 8.0,
				"max_r": splash_r,
				"col": Color(0.36, 0.96, 1.0),
				"life": 0.28,
				"max_life": 0.28,
			})
			_spawn_particles(epos, Color(0.55, 0.98, 1.0), 8, 110.0, 3.0)
			var sr2: float = splash_r * splash_r
			var ei: int = enemies.size() - 1
			while ei >= 0:
				var oe: Dictionary = enemies[ei]
				var opos: Vector2 = oe["pos"]
				if opos.distance_squared_to(epos) <= sr2:
					_apply_chill(oe, slow_amt, slow_dur)
					_damage_enemy(ei, dmg if int(oe["id"]) == int(e["id"]) else dmg * 0.72, false, tid)
				ei -= 1
			sfx.play_click(1.38)

		"mortar":
			# Predict slightly ahead along the path for super satisfying hits!
			var flight_dur: float = 0.54
			var eff_spd: float = float(e["spd"]) * (1.0 - (float(e["slow_amt"]) if float(e["slow_t"]) > 0.0 else 0.0))
			var lead_pos: Vector2 = _sample_path_pos(float(e["dist"]) + eff_spd * flight_dur * 0.75)
			projectiles.append({
				"kind": "mortar",
				"start": tpos + Vector2(0.0, -6.0),
				"pos": tpos + Vector2(0.0, -6.0),
				"target_pos": lead_pos,
				"t": 0.0,
				"dur": flight_dur,
				"arc_h": 62.0 + float(int(t["level"])) * 10.0,
				"dmg": dmg,
				"splash": _tower_stat(t, "splash"),
				"src_id": tid,
			})
			sfx.play_thruster_puff()

		"tesla":
			var max_chains: int = int(_tower_stat(t, "chains"))
			var jump_r: float = _tower_stat(t, "jump_rng")
			var jump_r2: float = jump_r * jump_r
			var hit_ids: Array[int] = []
			var chain_nodes: Array[Vector2] = [tpos + Vector2(0.0, -14.0)]
			var curr_idx: int = target_idx
			var curr_dmg: float = dmg

			for _hop in max_chains:
				if curr_idx < 0 or curr_idx >= enemies.size():
					break
				var ce: Dictionary = enemies[curr_idx]
				var cid: int = int(ce["id"])
				var cpos: Vector2 = ce["pos"]
				hit_ids.append(cid)
				chain_nodes.append(cpos)
				_spawn_particles(cpos, Color(0.45, 1.0, 0.78), 7, 135.0, 3.0)
				_damage_enemy(curr_idx, curr_dmg, true, tid)
				curr_dmg *= 0.85

				# Find closest unhit neighbor within jump range
				var next_idx: int = -1
				var best_d2: float = jump_r2
				for k in enemies.size():
					var ne: Dictionary = enemies[k]
					if int(ne["id"]) in hit_ids:
						continue
					var d2: float = cpos.distance_squared_to(ne["pos"] as Vector2)
					if d2 <= best_d2:
						best_d2 = d2
						next_idx = k
				curr_idx = next_idx

			# Build jagged electric polyline
			var jagged := PackedVector2Array()
			for ni in range(chain_nodes.size() - 1):
				var p0: Vector2 = chain_nodes[ni]
				var p1: Vector2 = chain_nodes[ni + 1]
				var segs: int = 4
				var perp: Vector2 = (p1 - p0).normalized().orthogonal()
				jagged.append(p0)
				for s in range(1, segs):
					var frac: float = float(s) / float(segs)
					var mid: Vector2 = p0.lerp(p1, frac) + perp * _rng.randf_range(-8.5, 8.5)
					jagged.append(mid)
				jagged.append(p1)

			beams.append({
				"kind": "tesla",
				"pts": jagged,
				"col": Color(0.36, 1.0, 0.72),
				"life": 0.21,
				"max_life": 0.21,
			})
			sfx.play_laser()

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(raw_dt: float) -> void:
	elapsed += raw_dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - raw_dt)
	if banner_timer > 0.0:
		banner_timer = maxf(0.0, banner_timer - raw_dt)
	shake = maxf(0.0, shake - raw_dt * 26.0)
	igloo_flash = maxf(0.0, igloo_flash - raw_dt * 2.2)

	# Gentle arctic snowfall always animates
	for fl in snow_flakes:
		var fx: float = float(fl["x"]) + (float(fl["vx"]) + sin(elapsed * 1.4 + float(fl["phase"])) * 9.0) * raw_dt
		var fy: float = float(fl["y"]) + float(fl["vy"]) * raw_dt
		if fy > FIELD_H + 4.0:
			fy = -4.0
			fx = _rng.randf_range(0.0, FIELD_W)
		if fx < -4.0:
			fx = FIELD_W + 4.0
		elif fx > FIELD_W + 4.0:
			fx = -4.0
		fl["x"] = fx
		fl["y"] = fy

	if state != State.PLAYING:
		return

	var dt: float = raw_dt * speed_mult

	# Wave spawning & inter-wave countdown
	if wave_active:
		if not spawn_queue.is_empty():
			spawn_timer -= dt
			while not spawn_queue.is_empty() and spawn_timer <= 0.0:
				var item: Dictionary = spawn_queue[0]
				spawn_queue.remove_at(0)
				_spawn_enemy(str(item["t"]), float(item["hp_mult"]))
				if not spawn_queue.is_empty():
					spawn_timer += float(spawn_queue[0]["delay"])
		elif enemies.is_empty():
			# Wave cleared!
			wave_active = false
			var clear_bonus: int = 20 + wave * 5
			gold += clear_bonus
			_add_score(120 + wave * 45)
			_add_popup(Vector2(GRID_X + float(COLS) * TILE * 0.5 - 65.0, GRID_Y + 60.0), "WAVE %d CLEAR! +%dg" % [wave, clear_bonus], Color(0.45, 1.0, 0.72))
			sfx.play_line_clear(mini(4, 1 + wave / 5))
			if not endless_mode and wave >= MAX_WAVES:
				state = State.VICTORY
				_add_score(lives * 100)
				sfx.play_win()
				return
			inter_wave_timer = INTER_WAVE_WAIT
	elif wave > 0:
		inter_wave_timer -= dt
		if inter_wave_timer <= 0.0:
			_start_next_wave(false)

	# Step enemies
	var ei: int = enemies.size() - 1
	while ei >= 0:
		var e: Dictionary = enemies[ei]
		e["flash"] = maxf(0.0, float(e["flash"]) - dt)
		var slow_t: float = float(e["slow_t"])
		var slow_factor: float = 1.0
		if slow_t > 0.0:
			slow_t = maxf(0.0, slow_t - dt)
			e["slow_t"] = slow_t
			if slow_t > 0.0:
				slow_factor = 1.0 - float(e["slow_amt"])
			else:
				e["slow_amt"] = 0.0
		var ndist: float = float(e["dist"]) + float(e["spd"]) * slow_factor * dt
		e["dist"] = ndist
		e["pos"] = _sample_path_pos(ndist)
		e["dir"] = _sample_path_dir(ndist)

		if ndist >= total_path_len:
			var dmg_lives: int = int(e["lives"])
			lives = maxi(0, lives - dmg_lives)
			igloo_flash = 1.0
			shake = maxf(shake, 8.0)
			var ig_pos: Vector2 = _tile_center(igloo_tile.x, igloo_tile.y)
			_spawn_particles(ig_pos, Color(1.0, 0.34, 0.24), 16, 180.0, 4.4)
			_add_popup(ig_pos - Vector2(22.0, 22.0), "-%d LIFE!" % dmg_lives, Color(1.0, 0.36, 0.36))
			enemies.remove_at(ei)
			if lives <= 0:
				state = State.GAMEOVER
				sfx.play_lose()
				return
			else:
				sfx.play_hit()
		ei -= 1

	# Step towers
	for t in towers:
		t["cd"] = maxf(0.0, float(t["cd"]) - dt)
		t["recoil"] = maxf(0.0, float(t["recoil"]) - dt * 5.0)
		t["pulse"] = maxf(0.0, float(t["pulse"]) - dt * 2.5)
		if float(t["cd"]) <= 0.0:
			var target_idx: int = _pick_target(t)
			if target_idx >= 0:
				_fire_tower(t, target_idx)
				t["cd"] = 1.0 / maxf(0.1, _tower_stat(t, "rate"))

	# Step projectiles
	var pi: int = projectiles.size() - 1
	while pi >= 0:
		var pr: Dictionary = projectiles[pi]
		var kind: String = str(pr["kind"])
		if kind == "snowball":
			var tidx: int = _find_enemy_by_id(int(pr["target_id"]))
			var tpos: Vector2 = enemies[tidx]["pos"] if tidx >= 0 else (pr["target_pos"] as Vector2)
			pr["target_pos"] = tpos
			var ppos: Vector2 = pr["pos"]
			var trail: Array = pr["trail"]
			trail.append(ppos)
			if trail.size() > 6:
				trail.remove_at(0)
			var delta_v: Vector2 = tpos - ppos
			var step_d: float = float(pr["spd"]) * dt
			if delta_v.length() <= step_d + 8.0:
				if tidx >= 0:
					_damage_enemy(tidx, float(pr["dmg"]), false, int(pr["src_id"]))
				_spawn_particles(tpos, Color(0.84, 0.96, 1.0), 6, 110.0, 2.8)
				projectiles.remove_at(pi)
			else:
				pr["pos"] = ppos + delta_v.normalized() * step_d
		elif kind == "mortar":
			var pt: float = float(pr["t"]) + dt
			pr["t"] = pt
			var dur: float = float(pr["dur"])
			var frac: float = clampf(pt / dur, 0.0, 1.0)
			var start_p: Vector2 = pr["start"]
			var end_p: Vector2 = pr["target_pos"]
			pr["pos"] = start_p.lerp(end_p, frac)
			if frac >= 1.0:
				var splash_r: float = float(pr["splash"])
				var sr2: float = splash_r * splash_r
				var dmg: float = float(pr["dmg"])
				var src_id: int = int(pr["src_id"])
				var k: int = enemies.size() - 1
				while k >= 0:
					var oe: Dictionary = enemies[k]
					var d2: float = (oe["pos"] as Vector2).distance_squared_to(end_p)
					if d2 <= sr2:
						var falloff: float = lerpf(1.0, 0.55, sqrt(d2) / maxf(1.0, splash_r))
						_damage_enemy(k, dmg * falloff, false, src_id)
					k -= 1
				shockwaves.append({
					"pos": end_p,
					"r": 10.0,
					"max_r": splash_r,
					"col": Color(0.76, 0.94, 1.0),
					"life": 0.34,
					"max_life": 0.34,
				})
				_spawn_particles(end_p, Color(0.92, 0.98, 1.0), 14, 195.0, 4.2)
				_spawn_particles(end_p, Color(1.0, 0.78, 0.34), 8, 145.0, 3.2)
				shake = maxf(shake, 3.2)
				sfx.play_explosion()
				projectiles.remove_at(pi)
		pi -= 1

	# Step beams, shockwaves, particles, popups
	var bi: int = beams.size() - 1
	while bi >= 0:
		beams[bi]["life"] = float(beams[bi]["life"]) - dt
		if float(beams[bi]["life"]) <= 0.0:
			beams.remove_at(bi)
		bi -= 1

	var si: int = shockwaves.size() - 1
	while si >= 0:
		var sw: Dictionary = shockwaves[si]
		var l: float = float(sw["life"]) - dt
		sw["life"] = l
		if l <= 0.0:
			shockwaves.remove_at(si)
		else:
			var frac: float = 1.0 - l / float(sw["max_life"])
			sw["r"] = lerpf(8.0, float(sw["max_r"]), 1.0 - pow(1.0 - frac, 2.0))
		si -= 1

	var pti: int = particles.size() - 1
	while pti >= 0:
		var p: Dictionary = particles[pti]
		p["life"] = float(p["life"]) - raw_dt
		if float(p["life"]) <= 0.0:
			particles.remove_at(pti)
		else:
			p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * raw_dt
			p["vel"] = (p["vel"] as Vector2) * 0.92
		pti -= 1

	var fi: int = popups.size() - 1
	while fi >= 0:
		var fl: Dictionary = popups[fi]
		fl["life"] = float(fl["life"]) - raw_dt
		if float(fl["life"]) <= 0.0:
			popups.remove_at(fi)
		else:
			var fp: Vector2 = fl["pos"]
			fp.y -= raw_dt * 32.0
			fl["pos"] = fp
		fi -= 1

# ---------------------------------------------------------------------------
# UI Rects (shared between input hit-testing and _draw)
# ---------------------------------------------------------------------------
func _btn_wave_rect() -> Rect2:
	return Rect2(604.0, 9.0, 174.0, 30.0)

func _btn_speed_rect() -> Rect2:
	return Rect2(786.0, 9.0, 62.0, 30.0)

func _btn_pause_rect() -> Rect2:
	return Rect2(856.0, 9.0, 66.0, 30.0)

func _btn_mute_rect() -> Rect2:
	return Rect2(930.0, 9.0, 58.0, 30.0)

func _tower_card_rect(idx: int) -> Rect2:
	return Rect2(SIDE_X + 8.0, SIDE_Y + 30.0 + float(idx) * 62.0, SIDE_W - 16.0, 56.0)

func _btn_upgrade_rect() -> Rect2:
	return Rect2(SIDE_X + 10.0, SIDE_Y + 432.0, SIDE_W - 20.0, 36.0)

func _btn_target_rect() -> Rect2:
	return Rect2(SIDE_X + 10.0, SIDE_Y + 476.0, SIDE_W - 20.0, 34.0)

func _btn_sell_rect() -> Rect2:
	return Rect2(SIDE_X + 10.0, SIDE_Y + 518.0, SIDE_W - 20.0, 34.0)

func _title_map_rect(idx: int) -> Rect2:
	return Rect2(194.0 + float(idx) * 208.0, 308.0, 196.0, 108.0)

func _title_play_rect() -> Rect2:
	return Rect2(376.0, 444.0, 248.0, 46.0)

func _overlay_btn_primary_rect() -> Rect2:
	return Rect2(268.0, 386.0, 218.0, 44.0)

func _overlay_btn_secondary_rect() -> Rect2:
	return Rect2(514.0, 386.0, 218.0, 44.0)

func _update_hover(lpos: Vector2) -> void:
	mouse_local = lpos
	var gx: int = int(floor((lpos.x - GRID_X) / TILE))
	var gy: int = int(floor((lpos.y - GRID_Y) / TILE))
	if gx >= 0 and gx < COLS and gy >= 0 and gy < ROWS and lpos.x >= GRID_X and lpos.y >= GRID_Y:
		hover_tile = Vector2i(gx, gy)
	else:
		hover_tile = Vector2i(-1, -1)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_update_hover(event.position - _viewport_origin())
	elif event is InputEventMouseButton and event.pressed:
		var lpos: Vector2 = event.position - _viewport_origin()
		_update_hover(lpos)
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if state == State.PLAYING:
				if not build_type.is_empty() or selected_tower_idx != -1:
					build_type = ""
					selected_tower_idx = -1
					sfx.play_click(0.85)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_handle_left_click(lpos)
	elif event is InputEventKey and event.pressed and not event.echo:
		_handle_key(event.keycode)

func _handle_left_click(lpos: Vector2) -> void:
	if state == State.TITLE:
		for i in MAPS.size():
			if _title_map_rect(i).has_point(lpos):
				_load_map(i)
				sfx.play_click(1.1)
				return
		if _title_play_rect().has_point(lpos):
			_start_new_game(map_idx)
		return

	if state == State.VICTORY:
		if _overlay_btn_primary_rect().has_point(lpos):
			endless_mode = true
			state = State.PLAYING
			inter_wave_timer = 4.0
			_show_banner("ENDLESS MODE UNLOCKED!", "Survive as many waves as you can!", 2.5)
			sfx.play_powerup()
		elif _overlay_btn_secondary_rect().has_point(lpos):
			state = State.TITLE
			sfx.play_click(1.0)
		return

	if state == State.GAMEOVER:
		if _overlay_btn_primary_rect().has_point(lpos):
			_start_new_game(map_idx)
		elif _overlay_btn_secondary_rect().has_point(lpos):
			state = State.TITLE
			sfx.play_click(1.0)
		return

	if state == State.PAUSED:
		if _btn_pause_rect().has_point(lpos) or _overlay_btn_primary_rect().has_point(lpos):
			state = State.PLAYING
			sfx.play_click(1.1)
		elif _overlay_btn_secondary_rect().has_point(lpos):
			state = State.TITLE
			sfx.play_click(0.95)
		return

	# Top HUD buttons
	if _btn_wave_rect().has_point(lpos):
		_start_next_wave(true)
		return
	if _btn_speed_rect().has_point(lpos):
		speed_mult = 2.0 if speed_mult < 1.5 else 1.0
		sfx.play_click(1.25 if speed_mult > 1.5 else 0.92)
		return
	if _btn_pause_rect().has_point(lpos):
		state = State.PAUSED
		sfx.play_click(0.9)
		return
	if _btn_mute_rect().has_point(lpos):
		sfx.muted = not sfx.muted
		return

	# Right sidebar tower build cards
	for i in TOWER_ORDER.size():
		if _tower_card_rect(i).has_point(lpos):
			var ttype: String = TOWER_ORDER[i]
			if build_type == ttype:
				build_type = ""
			else:
				build_type = ttype
				selected_tower_idx = -1
			sfx.play_click(1.12)
			return

	# Inspector buttons when a placed tower is selected
	if selected_tower_idx >= 0 and selected_tower_idx < towers.size():
		if _btn_upgrade_rect().has_point(lpos):
			_upgrade_selected_tower()
			return
		if _btn_target_rect().has_point(lpos):
			_cycle_selected_target_mode()
			return
		if _btn_sell_rect().has_point(lpos):
			_sell_selected_tower()
			return

	# Tactical grid clicks
	if hover_tile.x >= 0:
		var existing: int = _tower_at(hover_tile.x, hover_tile.y)
		if existing >= 0:
			selected_tower_idx = existing
			build_type = ""
			sfx.play_click(1.08)
		elif not build_type.is_empty():
			if _place_tower(hover_tile, build_type):
				# Keep build cursor active if player can still afford another of the same tower!
				var cost: int = int((TOWER_DEFS[build_type] as Dictionary)["cost"])
				if gold >= cost:
					selected_tower_idx = -1
				else:
					build_type = ""
		else:
			selected_tower_idx = -1

func _handle_key(keycode: int) -> void:
	match keycode:
		KEY_F11:
			Shell.toggle_fullscreen()
		KEY_M:
			sfx.muted = not sfx.muted
		KEY_G:
			if state != State.PLAYING:
				remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
				remix_timer = 4.0
		KEY_R:
			if state != State.TITLE:
				_start_new_game(map_idx)
		KEY_P:
			if state == State.PLAYING:
				state = State.PAUSED
			elif state == State.PAUSED:
				state = State.PLAYING
		KEY_ESCAPE:
			if state == State.PLAYING:
				if not build_type.is_empty() or selected_tower_idx != -1:
					build_type = ""
					selected_tower_idx = -1
					sfx.play_click(0.85)
				else:
					state = State.PAUSED
			elif state == State.PAUSED:
				state = State.PLAYING
		KEY_SPACE, KEY_ENTER:
			if state == State.TITLE:
				_start_new_game(map_idx)
			elif state == State.PLAYING:
				_start_next_wave(true)
			elif state == State.VICTORY:
				endless_mode = true
				state = State.PLAYING
				inter_wave_timer = 4.0
				_show_banner("ENDLESS MODE UNLOCKED!", "Survive as many waves as you can!", 2.5)
				sfx.play_powerup()
			elif state == State.GAMEOVER:
				_start_new_game(map_idx)
		KEY_F:
			if state == State.PLAYING:
				speed_mult = 2.0 if speed_mult < 1.5 else 1.0
				sfx.play_click(1.25 if speed_mult > 1.5 else 0.92)
		KEY_1:
			if state == State.TITLE:
				_load_map(0)
				sfx.play_click(1.05)
			elif state == State.PLAYING:
				build_type = TOWER_ORDER[0]
				selected_tower_idx = -1
				sfx.play_click(1.1)
		KEY_2:
			if state == State.TITLE:
				_load_map(1)
				sfx.play_click(1.05)
			elif state == State.PLAYING:
				build_type = TOWER_ORDER[1]
				selected_tower_idx = -1
				sfx.play_click(1.1)
		KEY_3:
			if state == State.TITLE:
				_load_map(2)
				sfx.play_click(1.05)
			elif state == State.PLAYING:
				build_type = TOWER_ORDER[2]
				selected_tower_idx = -1
				sfx.play_click(1.1)
		KEY_4:
			if state == State.PLAYING:
				build_type = TOWER_ORDER[3]
				selected_tower_idx = -1
				sfx.play_click(1.1)
		KEY_U:
			if state == State.PLAYING:
				_upgrade_selected_tower()
		KEY_T:
			if state == State.PLAYING:
				_cycle_selected_target_mode()
		KEY_S:
			if state == State.PLAYING:
				_sell_selected_tower()

# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------
func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var origin: Vector2 = _viewport_origin()
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.12 else Vector2.ZERO
	var base: Vector2 = origin + sh

	# Deep polar sky backdrop
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.022, 0.045, 0.095))
	# Soft drifting Aurora Borealis ribbons across viewport top
	for a in 2:
		var apts := PackedVector2Array()
		for i in 18:
			var x: float = float(i) / 17.0 * vp.x
			var y: float = 28.0 + float(a) * 32.0 + sin(float(i) * 0.45 + elapsed * (0.65 + float(a) * 0.25)) * 16.0
			apts.append(Vector2(x, y))
		draw_polyline(apts, Color(0.20, 0.92, 0.72, 0.08) if a == 0 else Color(0.36, 0.64, 1.0, 0.07), 26.0)

	# Draw battlefield grid & path
	_draw_grid(base)
	_draw_path_landmarks(base)
	_draw_build_preview(base)
	_draw_towers(base)
	_draw_enemies(base)
	_draw_projectiles_and_fx(base)
	_draw_snow(origin)

	# Boss HP bar across top of grid when a Boss Furnace is active
	_draw_boss_bar(origin)

	# Floating wave banner
	if banner_timer > 0.0 and state == State.PLAYING:
		var ba: float = clampf(banner_timer * 1.4, 0.0, 1.0)
		var br := Rect2(origin.x + GRID_X + 124.0, origin.y + GRID_Y + 18.0, 520.0, 56.0)
		draw_rect(br, Color(0.03, 0.08, 0.16, 0.88 * ba))
		draw_rect(br, Color(0.42, 0.92, 1.0, 0.85 * ba), false, 1.8)
		_draw_centered(Vector2(br.position.x + br.size.x * 0.5, br.position.y + 24.0), banner_text, 18, Color(1.0, 0.96, 0.85, ba))
		_draw_centered(Vector2(br.position.x + br.size.x * 0.5, br.position.y + 44.0), banner_sub, 12, Color(0.75, 0.92, 1.0, ba))

	# HUD & Right Sidebar
	_draw_hud(origin, vp)
	_draw_sidebar(origin)

	# Bottom control hint bar
	var hint: String = "1-4: Tower · Click Snow: Build · Click Tower: Upgrade(U)/Target(T)/Sell(S) · Space: Next Wave · F: 2x · P: Pause · R: Restart · F11: Fullscreen"
	if remix_timer > 0.0:
		hint = remix_notice
	_draw_centered(Vector2(origin.x + FIELD_W * 0.5, origin.y + FIELD_H - 7.0), hint, 11, Color(0.62, 0.80, 0.94, 0.88))

	# Overlays
	match state:
		State.TITLE:
			_draw_title_overlay(origin, vp)
		State.PAUSED:
			_draw_pause_overlay(origin, vp)
		State.VICTORY:
			_draw_end_overlay(origin, vp, true)
		State.GAMEOVER:
			_draw_end_overlay(origin, vp, false)

func _draw_grid(base: Vector2) -> void:
	# Frame around tactical map
	var board_r := Rect2(base.x + GRID_X - 3.0, base.y + GRID_Y - 3.0, float(COLS) * TILE + 6.0, float(ROWS) * TILE + 6.0)
	draw_rect(board_r, Color(0.08, 0.18, 0.30))
	draw_rect(board_r, Color(0.36, 0.82, 1.0, 0.55), false, 2.0)

	for r in ROWS:
		for c in COLS:
			var tile: int = _get_tile(c, r)
			var rx: float = base.x + GRID_X + float(c) * TILE
			var ry: float = base.y + GRID_Y + float(r) * TILE
			var rect := Rect2(rx, ry, TILE, TILE)

			if tile == TileType.SNOW or tile == TileType.ROCK:
				var checker: bool = ((c + r) % 2 == 0)
				var snow_col: Color = Color(0.76, 0.89, 0.97) if checker else Color(0.71, 0.85, 0.95)
				draw_rect(rect, snow_col)
				# Subtle crisp snow bevel + frost glint
				draw_rect(Rect2(rx, ry, TILE, 2.0), Color(0.92, 0.98, 1.0, 0.55))
				draw_rect(rect, Color(0.56, 0.74, 0.88, 0.45), false, 1.0)
				if (c * 7 + r * 13) % 5 == 0:
					draw_circle(Vector2(rx + 14.0, ry + 16.0), 1.6, Color(0.96, 1.0, 1.0, 0.7))
				if tile == TileType.ROCK:
					# Scenic translucent glacier crystal cluster
					var cc := Vector2(rx + TILE * 0.5, ry + TILE * 0.5)
					var poly := PackedVector2Array([
						cc + Vector2(-16.0, 10.0), cc + Vector2(-12.0, -10.0),
						cc + Vector2(0.0, -17.0), cc + Vector2(14.0, -6.0),
						cc + Vector2(15.0, 12.0), cc + Vector2(-4.0, 16.0),
					])
					draw_colored_polygon(poly, Color(0.24, 0.52, 0.74))
					var hi := PackedVector2Array([
						cc + Vector2(-12.0, -10.0), cc + Vector2(0.0, -17.0),
						cc + Vector2(6.0, -2.0), cc + Vector2(-6.0, 2.0),
					])
					draw_colored_polygon(hi, Color(0.58, 0.88, 1.0, 0.78))
					draw_polyline(poly, Color(0.84, 0.97, 1.0, 0.75), 1.4, true)
			else:
				# Recessed icy glacier road
				draw_rect(rect, Color(0.11, 0.28, 0.46))
				draw_rect(Rect2(rx + 2.0, ry + 2.0, TILE - 4.0, TILE - 4.0), Color(0.15, 0.36, 0.58))
				# Soft ice sheen diagonal
				draw_line(Vector2(rx + 8.0, ry + 12.0), Vector2(rx + 22.0, ry + 6.0), Color(0.46, 0.82, 1.0, 0.22), 2.0)

	# Glowing directional centerline chevrons along the path
	var step_d: float = 52.0
	var offset_d: float = fmod(elapsed * 26.0, step_d)
	var d: float = offset_d + 16.0
	while d < total_path_len - 20.0:
		var p: Vector2 = base + _sample_path_pos(d)
		var dir: Vector2 = _sample_path_dir(d)
		var perp: Vector2 = dir.orthogonal()
		var tip: Vector2 = p + dir * 5.0
		var lwing: Vector2 = p - dir * 4.0 + perp * 5.0
		var rwing: Vector2 = p - dir * 4.0 - perp * 5.0
		draw_polyline(PackedVector2Array([lwing, tip, rwing]), Color(0.55, 0.92, 1.0, 0.42), 1.8)
		d += step_d

func _draw_path_landmarks(base: Vector2) -> void:
	# Entry thermal rift portal
	var ent: Vector2 = base + _tile_center(entry_tile.x, entry_tile.y) - Vector2(14.0, 0.0)
	var pulse: float = 0.82 + 0.18 * sin(elapsed * 6.0)
	draw_circle(ent, 17.0 * pulse, Color(1.0, 0.36, 0.14, 0.28))
	draw_circle(ent, 11.0, Color(0.95, 0.32, 0.12, 0.78))
	draw_circle(ent, 5.5, Color(1.0, 0.88, 0.42))

	# Grand Igloo Sanctuary at path end!
	var ig: Vector2 = base + _tile_center(igloo_tile.x, igloo_tile.y)
	var dome_col: Color = Color(0.94, 0.98, 1.0).lerp(Color(1.0, 0.32, 0.32), clampf(igloo_flash, 0.0, 1.0))
	draw_circle(ig + Vector2(0.0, 3.0), 21.0, Color(0.05, 0.14, 0.25, 0.45))
	# Igloo dome (upper arc polygon)
	var dome_pts := PackedVector2Array()
	for i in 13:
		var ang: float = PI + float(i) / 12.0 * PI
		dome_pts.append(ig + Vector2(cos(ang) * 19.0, sin(ang) * 18.0 + 7.0))
	dome_pts.append(ig + Vector2(19.0, 11.0))
	dome_pts.append(ig + Vector2(-19.0, 11.0))
	draw_colored_polygon(dome_pts, dome_col)
	draw_polyline(dome_pts, Color(0.42, 0.78, 0.96), 1.6, true)
	# Warm glowing sanctuary doorway
	draw_rect(Rect2(ig.x - 5.5, ig.y + 1.0, 11.0, 10.0), Color(0.20, 0.12, 0.06))
	draw_circle(ig + Vector2(0.0, 1.0), 5.5, Color(1.0, 0.78, 0.26))
	draw_rect(Rect2(ig.x - 4.0, ig.y + 1.0, 8.0, 9.0), Color(1.0, 0.76, 0.28, 0.85))
	# Pengy flag atop Grand Igloo
	draw_line(ig + Vector2(0.0, -11.0), ig + Vector2(0.0, -23.0), Color(0.86, 0.94, 1.0), 2.0)
	var wave_f: float = sin(elapsed * 7.0) * 2.0
	var flag_pts := PackedVector2Array([
		ig + Vector2(0.0, -23.0),
		ig + Vector2(13.0, -20.0 + wave_f),
		ig + Vector2(0.0, -15.0),
	])
	draw_colored_polygon(flag_pts, Color(0.24, 0.96, 0.78))

func _draw_build_preview(base: Vector2) -> void:
	if state != State.PLAYING:
		return
	# Selected existing tower range circle
	if selected_tower_idx >= 0 and selected_tower_idx < towers.size():
		var st: Dictionary = towers[selected_tower_idx]
		var sp: Vector2 = base + (st["pos"] as Vector2)
		var sr: float = _tower_stat(st, "rng")
		var tcol: Color = (TOWER_DEFS[str(st["type"])] as Dictionary)["col"]
		draw_circle(sp, sr, Color(tcol.r, tcol.g, tcol.b, 0.10))
		draw_arc(sp, sr, 0.0, TAU, 48, Color(tcol.r, tcol.g, tcol.b, 0.65), 1.8)
		var tile_r := Rect2(base.x + GRID_X + float(int(st["col"])) * TILE, base.y + GRID_Y + float(int(st["row"])) * TILE, TILE, TILE)
		draw_rect(tile_r, Color(1.0, 0.95, 0.45, 0.92), false, 2.4)

	# Hover tile build preview
	if not build_type.is_empty() and hover_tile.x >= 0:
		var tdef: Dictionary = TOWER_DEFS[build_type]
		var cost: int = int(tdef["cost"])
		var valid: bool = (_get_tile(hover_tile.x, hover_tile.y) == TileType.SNOW) and (_tower_at(hover_tile.x, hover_tile.y) == -1) and (gold >= cost)
		var center: Vector2 = base + _tile_center(hover_tile.x, hover_tile.y)
		var rng_arr: Array = tdef["rng"]
		var rng_v: float = float(rng_arr[0])
		var col: Color = Color(0.28, 0.96, 0.56) if valid else Color(1.0, 0.30, 0.30)
		draw_circle(center, rng_v, Color(col.r, col.g, col.b, 0.12))
		draw_arc(center, rng_v, 0.0, TAU, 48, Color(col.r, col.g, col.b, 0.72), 1.8)
		var hr := Rect2(base.x + GRID_X + float(hover_tile.x) * TILE, base.y + GRID_Y + float(hover_tile.y) * TILE, TILE, TILE)
		draw_rect(hr, Color(col.r, col.g, col.b, 0.24))
		draw_rect(hr, col, false, 2.2)
		_draw_tower_sprite(center, build_type, 0, 0.0, 0.0, 0.68)

func _draw_towers(base: Vector2) -> void:
	for t in towers:
		var pos: Vector2 = base + (t["pos"] as Vector2)
		var ttype: String = str(t["type"])
		var lvl: int = int(t["level"])
		var ang: float = float(t["angle"])
		var rec: float = float(t["recoil"])
		if float(t["pulse"]) > 0.0:
			var pr: float = lerpf(16.0, 36.0, 1.0 - float(t["pulse"]))
			draw_arc(pos, pr, 0.0, TAU, 28, Color(1.0, 0.92, 0.42, float(t["pulse"])), 2.5)
		_draw_tower_sprite(pos, ttype, lvl, ang, rec, 1.0)
		# Level star pips along bottom of tile
		for s in lvl + 1:
			var sx: float = pos.x + (float(s) - float(lvl) * 0.5) * 9.0
			draw_circle(Vector2(sx, pos.y + 18.0), 3.0, Color(1.0, 0.88, 0.25))
			draw_circle(Vector2(sx, pos.y + 18.0), 1.4, Color.WHITE)

func _draw_tower_sprite(pos: Vector2, ttype: String, lvl: int, ang: float, recoil: float, alpha: float) -> void:
	# Snow foundation pad
	draw_circle(pos + Vector2(0.0, 3.0), 18.0, Color(0.06, 0.14, 0.24, 0.35 * alpha))
	draw_circle(pos, 16.5, Color(0.20, 0.36, 0.54, alpha))
	draw_arc(pos, 16.5, 0.0, TAU, 24, Color(0.70, 0.92, 1.0, 0.75 * alpha), 1.5)
	if lvl >= 1:
		draw_arc(pos, 18.5, 0.0, TAU, 24, Color(0.45, 0.95, 1.0, 0.55 * alpha), 1.4)
	if lvl >= 2:
		draw_arc(pos, 20.5, 0.0, TAU, 24, Color(1.0, 0.88, 0.32, 0.75 * alpha), 1.6)

	var dir := Vector2(cos(ang), sin(ang))
	var perp := dir.orthogonal()

	match ttype:
		"cannon":
			# Rotating Igloo Cannon dome + barrel(s)
			var back: float = recoil * 4.0
			if lvl >= 2:
				for side in [-4.5, 4.5]:
					var b0: Vector2 = pos + perp * side + dir * (4.0 - back)
					var b1: Vector2 = pos + perp * side + dir * (20.0 - back)
					draw_line(b0, b1, Color(0.18, 0.42, 0.64, alpha), 5.0)
					draw_line(b0, b1, Color(0.74, 0.96, 1.0, alpha), 2.2)
			else:
				var b0: Vector2 = pos + dir * (4.0 - back)
				var b1: Vector2 = pos + dir * (19.0 + float(lvl) * 2.0 - back)
				draw_line(b0, b1, Color(0.16, 0.38, 0.60, alpha), 7.0)
				draw_line(b0, b1, Color(0.74, 0.96, 1.0, alpha), 3.0)
			draw_circle(pos, 11.5, Color(0.92, 0.98, 1.0, alpha))
			draw_arc(pos, 11.5, 0.0, TAU, 20, Color(0.32, 0.80, 1.0, alpha), 1.8)
			draw_circle(pos + Vector2(-2.5, -2.5), 4.0, Color(0.45, 0.88, 1.0, 0.75 * alpha))

		"cryo":
			# Faceted Cyan Cryo Crystal Spire + orbiting frost shards
			var glow: float = 0.72 + 0.28 * sin(elapsed * 5.0)
			draw_circle(pos, 14.0 * glow, Color(0.22, 0.94, 0.92, 0.22 * alpha))
			var gem := PackedVector2Array([
				pos + Vector2(0.0, -16.0), pos + Vector2(11.0, -2.0),
				pos + Vector2(7.0, 12.0), pos + Vector2(-7.0, 12.0),
				pos + Vector2(-11.0, -2.0),
			])
			draw_colored_polygon(gem, Color(0.24, 0.88, 0.96, alpha))
			var inner := PackedVector2Array([
				pos + Vector2(0.0, -12.0), pos + Vector2(5.5, -1.0),
				pos + Vector2(0.0, 7.0), pos + Vector2(-5.5, -1.0),
			])
			draw_colored_polygon(inner, Color(0.84, 1.0, 1.0, alpha))
			var shards: int = 2 + lvl
			for s in shards:
				var sa: float = elapsed * 2.4 + float(s) * TAU / float(shards)
				var sp: Vector2 = pos + Vector2(cos(sa) * 14.0, sin(sa) * 14.0)
				draw_circle(sp, 2.8, Color(0.72, 1.0, 1.0, 0.9 * alpha))

		"mortar":
			# Fortified Snowball Mortar artillery bunker
			var back: float = recoil * 5.0
			draw_rect(Rect2(pos.x - 12.0, pos.y - 10.0, 24.0, 20.0), Color(0.26, 0.34, 0.44, alpha))
			draw_rect(Rect2(pos.x - 12.0, pos.y - 10.0, 24.0, 20.0), Color(1.0, 0.74, 0.30, 0.85 * alpha), false, 1.8)
			var b0: Vector2 = pos - dir * (4.0 + back)
			var b1: Vector2 = pos + dir * (16.0 - back)
			draw_line(b0, b1, Color(0.14, 0.20, 0.28, alpha), 12.0)
			draw_line(b0, b1, Color(0.95, 0.74, 0.34, alpha), 6.0)
			draw_circle(b1, 5.2, Color(0.90, 0.98, 1.0, alpha))

		"tesla":
			# Tall Aurora Tesla Spire with coil rings and crackling orb
			var spire := PackedVector2Array([
				pos + Vector2(-8.0, 12.0), pos + Vector2(8.0, 12.0),
				pos + Vector2(4.0, -10.0), pos + Vector2(-4.0, -10.0),
			])
			draw_colored_polygon(spire, Color(0.14, 0.24, 0.40, alpha))
			draw_polyline(spire, Color(0.42, 0.96, 0.76, alpha), 1.4, true)
			# Coil rings
			draw_line(pos + Vector2(-9.0, 4.0), pos + Vector2(9.0, 4.0), Color(0.36, 1.0, 0.74, alpha), 2.5)
			draw_line(pos + Vector2(-7.0, -2.0), pos + Vector2(7.0, -2.0), Color(0.42, 0.88, 1.0, alpha), 2.5)
			if lvl >= 1:
				draw_line(pos + Vector2(-6.0, -7.0), pos + Vector2(6.0, -7.0), Color(0.76, 0.54, 1.0, alpha), 2.2)
			var orb_p: Vector2 = pos + Vector2(0.0, -13.0)
			var gp: float = 0.82 + 0.18 * sin(elapsed * 11.0)
			draw_circle(orb_p, 10.0 * gp, Color(0.34, 1.0, 0.74, 0.28 * alpha))
			draw_circle(orb_p, 5.5, Color(0.45, 1.0, 0.82, alpha))
			draw_circle(orb_p, 2.5, Color(1.0, 1.0, 1.0, alpha))

func _draw_enemies(base: Vector2) -> void:
	for e in enemies:
		var pos: Vector2 = base + (e["pos"] as Vector2)
		var etype: String = str(e["type"])
		var edef: Dictionary = ENEMY_DEFS[etype]
		var r: float = float(e["r"])
		var col: Color = edef["col"]
		var trim: Color = edef["trim"]
		var chilled: bool = float(e["slow_t"]) > 0.0
		if chilled:
			col = col.lerp(Color(0.32, 0.90, 1.0), 0.46)
			trim = trim.lerp(Color(0.80, 0.98, 1.0), 0.55)
		if float(e["flash"]) > 0.0:
			col = col.lerp(Color.WHITE, minf(1.0, float(e["flash"]) * 6.0))

		var bob: float = sin(elapsed * 8.0 + float(e["wobble"])) * 1.6
		var p: Vector2 = pos + Vector2(0.0, bob)
		draw_circle(pos + Vector2(0.0, r * 0.65), r * 0.85, Color(0.02, 0.06, 0.14, 0.36))

		match etype:
			"scout":
				var dpts := PackedVector2Array([
					p + Vector2(0.0, -r), p + Vector2(r, 0.0),
					p + Vector2(0.0, r), p + Vector2(-r, 0.0),
				])
				draw_colored_polygon(dpts, col)
				draw_circle(p, r * 0.45, trim)
			"bot":
				var br := Rect2(p.x - r, p.y - r * 0.85, r * 2.0, r * 1.7)
				draw_rect(br, col)
				draw_rect(br, trim, false, 1.6)
				draw_rect(Rect2(p.x - 7.0, p.y - 3.5, 14.0, 5.5), Color(0.18, 0.05, 0.02))
				draw_circle(p + Vector2(-3.2, -0.8), 2.0, Color(1.0, 0.92, 0.42))
				draw_circle(p + Vector2(3.2, -0.8), 2.0, Color(1.0, 0.92, 0.42))
			"ember":
				var dir: Vector2 = e["dir"]
				var perp: Vector2 = dir.orthogonal()
				var epts := PackedVector2Array([
					p + dir * (r * 1.35),
					p - dir * (r * 0.85) + perp * (r * 0.85),
					p - dir * (r * 0.45),
					p - dir * (r * 0.85) - perp * (r * 0.85),
				])
				draw_colored_polygon(epts, col)
				draw_circle(p + dir * 2.0, 3.8, trim)
			"boiler":
				draw_circle(p, r, Color(0.28, 0.24, 0.26))
				draw_circle(p, r - 2.5, col)
				draw_arc(p, r, 0.0, TAU, 20, trim, 2.4)
				# Rivets & furnace grate
				for ang_i in 6:
					var ra: float = float(ang_i) * TAU / 6.0
					draw_circle(p + Vector2(cos(ra), sin(ra)) * (r - 4.0), 1.8, trim)
				draw_rect(Rect2(p.x - 6.0, p.y - 4.0, 12.0, 8.0), Color(0.18, 0.06, 0.02))
				draw_rect(Rect2(p.x - 4.5, p.y - 2.5, 9.0, 5.0), Color(1.0, 0.62, 0.16))
			"swarm":
				var spts := PackedVector2Array([
					p + Vector2(0.0, -r), p + Vector2(r * 0.95, r * 0.8), p + Vector2(-r * 0.95, r * 0.8),
				])
				draw_colored_polygon(spts, col)
				draw_circle(p + Vector2(0.0, 1.0), 2.4, trim)
			"boss":
				var pulse: float = 0.85 + 0.15 * sin(elapsed * 7.0)
				draw_circle(p, r * 1.28 * pulse, Color(1.0, 0.30, 0.10, 0.24))
				var bRect := Rect2(p.x - r, p.y - r * 0.88, r * 2.0, r * 1.76)
				draw_rect(bRect, Color(0.24, 0.16, 0.18))
				draw_rect(Rect2(bRect.position + Vector2(3.0, 3.0), bRect.size - Vector2(6.0, 6.0)), col)
				draw_rect(bRect, trim, false, 2.6)
				# Twin smokestacks
				draw_rect(Rect2(p.x - 14.0, p.y - r - 6.0, 7.0, 9.0), Color(0.28, 0.28, 0.32))
				draw_rect(Rect2(p.x + 7.0, p.y - r - 6.0, 7.0, 9.0), Color(0.28, 0.28, 0.32))
				# Glowing magma furnace grille
				draw_rect(Rect2(p.x - 12.0, p.y - 4.0, 24.0, 11.0), Color(0.16, 0.04, 0.02))
				draw_rect(Rect2(p.x - 10.0, p.y - 2.0, 20.0, 7.0), Color(1.0, 0.72, 0.18))
				for gx in [-5.0, 0.0, 5.0]:
					draw_line(p + Vector2(gx, -4.0), p + Vector2(gx, 7.0), Color(0.24, 0.12, 0.10), 1.6)

		if chilled:
			draw_arc(p, r + 2.5, 0.0, TAU, 16, Color(0.55, 0.98, 1.0, 0.78), 1.6)

		# Enemy HP bar
		var hp_frac: float = clampf(float(e["hp"]) / maxf(1.0, float(e["max_hp"])), 0.0, 1.0)
		if hp_frac < 0.999 or etype == "boss":
			var bw: float = maxf(22.0, r * 2.2)
			var bh: float = 4.5 if etype == "boss" else 3.5
			var bx: float = p.x - bw * 0.5
			var by: float = p.y - r - 9.0
			draw_rect(Rect2(bx - 1.0, by - 1.0, bw + 2.0, bh + 2.0), Color(0.03, 0.06, 0.12, 0.85))
			var hcol: Color = Color(0.28, 0.96, 0.56) if hp_frac > 0.55 else (Color(1.0, 0.80, 0.24) if hp_frac > 0.25 else Color(1.0, 0.30, 0.28))
			draw_rect(Rect2(bx, by, bw * hp_frac, bh), hcol)

func _draw_projectiles_and_fx(base: Vector2) -> void:
	# Expanding shockwaves
	for sw in shockwaves:
		var sp: Vector2 = base + (sw["pos"] as Vector2)
		var col: Color = sw["col"]
		var a: float = clampf(float(sw["life"]) / float(sw["max_life"]), 0.0, 1.0)
		draw_circle(sp, float(sw["r"]), Color(col.r, col.g, col.b, a * 0.14))
		draw_arc(sp, float(sw["r"]), 0.0, TAU, 32, Color(col.r, col.g, col.b, a * 0.85), 2.4)

	# Beams & Chain Lightning
	for bm in beams:
		var pts_local: PackedVector2Array = bm["pts"]
		var pts := PackedVector2Array()
		for pt in pts_local:
			pts.append(base + pt)
		var a: float = clampf(float(bm["life"]) / float(bm["max_life"]), 0.0, 1.0)
		var col: Color = bm["col"]
		if str(bm["kind"]) == "tesla":
			draw_polyline(pts, Color(col.r, col.g, col.b, a * 0.45), 7.5)
			draw_polyline(pts, Color(0.45, 0.96, 1.0, a * 0.85), 3.6)
			draw_polyline(pts, Color(1.0, 1.0, 1.0, a), 1.6)
		else:
			draw_polyline(pts, Color(col.r, col.g, col.b, a * 0.42), 8.0)
			draw_polyline(pts, Color(0.86, 1.0, 1.0, a), 2.4)

	# Projectiles
	for pr in projectiles:
		var kind: String = str(pr["kind"])
		if kind == "snowball":
			var trail: Array = pr["trail"]
			for ti in trail.size():
				var frac: float = float(ti + 1) / float(maxi(1, trail.size()))
				draw_circle(base + (trail[ti] as Vector2), 3.4 * frac, Color(0.62, 0.94, 1.0, frac * 0.45))
			var pp: Vector2 = base + (pr["pos"] as Vector2)
			draw_circle(pp, 4.6, Color(0.95, 0.99, 1.0))
			draw_arc(pp, 4.6, 0.0, TAU, 12, Color(0.42, 0.88, 1.0), 1.3)
		elif kind == "mortar":
			var frac: float = clampf(float(pr["t"]) / float(pr["dur"]), 0.0, 1.0)
			var ground_p: Vector2 = base + (pr["pos"] as Vector2)
			var lift: float = sin(frac * PI) * float(pr["arc_h"])
			var air_p: Vector2 = ground_p + Vector2(0.0, -lift)
			# Ground shadow + target reticle hint
			draw_circle(ground_p, 5.5, Color(0.02, 0.06, 0.14, 0.35))
			var shell_r: float = 6.2 + sin(frac * PI) * 2.8
			draw_circle(air_p, shell_r + 2.5, Color(1.0, 0.78, 0.32, 0.35))
			draw_circle(air_p, shell_r, Color(0.95, 0.99, 1.0))
			draw_arc(air_p, shell_r, 0.0, TAU, 16, Color(1.0, 0.72, 0.25), 1.8)

	# Particles
	for pt in particles:
		var pc: Color = pt["col"]
		pc.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle(base + (pt["pos"] as Vector2), float(pt["r"]), pc)

	# Floating popups
	for fl in popups:
		var fc: Color = fl["col"]
		fc.a = clampf(float(fl["life"]) * 1.4, 0.0, 1.0)
		draw_string(_font, base + (fl["pos"] as Vector2), str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, fc)

func _draw_snow(origin: Vector2) -> void:
	for fl in snow_flakes:
		draw_circle(origin + Vector2(float(fl["x"]), float(fl["y"])), float(fl["r"]), Color(0.90, 0.97, 1.0, 0.32))

func _draw_boss_bar(origin: Vector2) -> void:
	var boss_hp: float = 0.0
	var boss_max: float = 0.0
	for e in enemies:
		if str(e["type"]) == "boss":
			boss_hp += maxf(0.0, float(e["hp"]))
			boss_max += float(e["max_hp"])
	if boss_max <= 0.0:
		return
	var r := Rect2(origin.x + GRID_X + 184.0, origin.y + GRID_Y + 8.0, 400.0, 22.0)
	draw_rect(r, Color(0.08, 0.04, 0.06, 0.88))
	var frac: float = clampf(boss_hp / boss_max, 0.0, 1.0)
	draw_rect(Rect2(r.position.x + 2.0, r.position.y + 2.0, (r.size.x - 4.0) * frac, r.size.y - 4.0), Color(0.96, 0.26, 0.20))
	draw_rect(r, Color(1.0, 0.78, 0.30), false, 1.6)
	_draw_centered(Vector2(r.position.x + r.size.x * 0.5, r.position.y + 15.0), "BOSS FURNACE  %d / %d" % [int(ceil(boss_hp)), int(boss_max)], 12, Color.WHITE)

func _draw_hud(origin: Vector2, vp: Vector2) -> void:
	draw_rect(Rect2(0.0, 0.0, vp.x, origin.y + HUD_H), Color(0.028, 0.058, 0.118, 0.96))
	draw_line(Vector2(0.0, origin.y + HUD_H), Vector2(vp.x, origin.y + HUD_H), Color(0.32, 0.74, 0.96, 0.45), 1.5)

	var y: float = origin.y + 30.0
	var mdef: Dictionary = MAPS[map_idx]
	draw_string(_font, Vector2(origin.x + 14.0, y), "ARCTIC DEFENSE", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.54, 0.94, 1.0))
	draw_string(_font, Vector2(origin.x + 162.0, y), str(mdef["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.74, 0.86, 0.96))

	# Wave indicator
	var w_txt: String = "ENDLESS W%d" % wave if endless_mode else "WAVE %02d/%d" % [wave, MAX_WAVES]
	draw_string(_font, Vector2(origin.x + 266.0, y), w_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)

	# Fish-Gold pill
	var gx: float = origin.x + 372.0
	draw_circle(Vector2(gx + 6.0, y - 5.0), 6.0, Color(1.0, 0.82, 0.24))
	draw_colored_polygon(PackedVector2Array([Vector2(gx + 10.0, y - 5.0), Vector2(gx + 16.0, y - 9.0), Vector2(gx + 16.0, y - 1.0)]), Color(1.0, 0.72, 0.16))
	draw_string(_font, Vector2(gx + 21.0, y), "%dg" % gold, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1.0, 0.90, 0.40))

	# Igloo Hearts counter
	var lx: float = origin.x + 448.0
	var lcol: Color = Color(1.0, 0.36, 0.46) if lives > 5 else Color(1.0, 0.22, 0.22)
	draw_circle(Vector2(lx + 4.0, y - 7.0), 4.2, lcol)
	draw_circle(Vector2(lx + 10.0, y - 7.0), 4.2, lcol)
	draw_colored_polygon(PackedVector2Array([Vector2(lx, y - 5.5), Vector2(lx + 14.0, y - 5.5), Vector2(lx + 7.0, y + 1.5)]), lcol)
	draw_string(_font, Vector2(lx + 20.0, y), "%d" % lives, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE)

	# Score
	draw_string(_font, Vector2(origin.x + 506.0, y), "PTS %d" % score, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.76, 0.90, 1.0))

	# Interactive HUD Buttons
	var can_send: bool = _can_send_wave()
	var early_b: int = _early_send_bonus()
	var w_lbl: String = "START WAVE 1 [Spc]" if wave == 0 else ("SEND +%dg [Spc]" % early_b if early_b > 0 else ("NEXT WAVE [Spc]" if can_send else "WAVE ACTIVE..."))
	var w_col: Color = Color(0.20, 0.82, 0.56) if can_send else Color(0.16, 0.24, 0.34)
	_draw_button(origin, _btn_wave_rect(), w_lbl, w_col, can_send)
	_draw_button(origin, _btn_speed_rect(), "2x [F]" if speed_mult > 1.5 else "1x [F]", Color(0.88, 0.62, 0.18) if speed_mult > 1.5 else Color(0.20, 0.44, 0.68), true)
	_draw_button(origin, _btn_pause_rect(), "PLAY" if state == State.PAUSED else "PAUSE", Color(0.22, 0.42, 0.64), true)
	_draw_button(origin, _btn_mute_rect(), "MUTE" if sfx.muted else "SFX", Color(0.56, 0.26, 0.30) if sfx.muted else Color(0.18, 0.46, 0.58), true)

func _draw_button(origin: Vector2, r_local: Rect2, label: String, col: Color, enabled: bool) -> void:
	var r := Rect2(origin + r_local.position, r_local.size)
	var hov: bool = r_local.has_point(mouse_local) and enabled
	var fill: Color = col.lightened(0.14) if hov else col
	if not enabled:
		fill = Color(0.12, 0.18, 0.26)
	draw_rect(r, fill)
	draw_rect(r, col.lightened(0.45) if enabled else Color(0.28, 0.36, 0.46), false, 1.6)
	_draw_centered(Vector2(r.position.x + r.size.x * 0.5, r.position.y + r.size.y * 0.5 + 4.5), label, 12, Color.WHITE if enabled else Color(0.55, 0.65, 0.75))

func _draw_sidebar(origin: Vector2) -> void:
	var panel := Rect2(origin.x + SIDE_X, origin.y + SIDE_Y, SIDE_W, SIDE_H)
	draw_rect(panel, Color(0.036, 0.076, 0.148, 0.96))
	draw_rect(panel, Color(0.32, 0.76, 0.96, 0.55), false, 1.8)

	draw_string(_font, origin + Vector2(SIDE_X + 12.0, SIDE_Y + 20.0), "BUILD TOWERS (1-4)", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.54, 0.92, 1.0))

	# 4 Tower Cards
	for i in TOWER_ORDER.size():
		var tid: String = TOWER_ORDER[i]
		var tdef: Dictionary = TOWER_DEFS[tid]
		var cost: int = int(tdef["cost"])
		var afford: bool = gold >= cost
		var active: bool = (build_type == tid)
		var cr_local: Rect2 = _tower_card_rect(i)
		var cr := Rect2(origin + cr_local.position, cr_local.size)
		var hov: bool = cr_local.has_point(mouse_local)
		var tcol: Color = tdef["col"]

		var bg: Color = Color(0.08, 0.17, 0.28) if not active else Color(0.12, 0.28, 0.42)
		if hov and not active:
			bg = bg.lightened(0.08)
		draw_rect(cr, bg)
		draw_rect(cr, tcol if active else (Color(0.34, 0.60, 0.80, 0.65) if afford else Color(0.45, 0.24, 0.26, 0.6)), false, 2.2 if active else 1.2)

		# Mini tower emblem on left of card
		_draw_tower_sprite(cr.position + Vector2(24.0, 28.0), tid, 0, -0.35, 0.0, 1.0 if afford else 0.48)
		draw_string(_font, cr.position + Vector2(48.0, 20.0), "[%s] %s" % [str(tdef["key"]), str(tdef["short"])], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE if afford else Color(0.65, 0.70, 0.76))
		draw_string(_font, cr.position + Vector2(48.0, 36.0), str(tdef["role"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, tcol.lightened(0.15) if afford else Color(0.50, 0.58, 0.66))
		draw_string(_font, cr.position + Vector2(48.0, 50.0), "%dg" % cost, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.90, 0.36) if afford else Color(1.0, 0.42, 0.42))

	# Divider between Build & Inspector
	var div_y: float = origin.y + SIDE_Y + 286.0
	draw_line(Vector2(origin.x + SIDE_X + 8.0, div_y), Vector2(origin.x + SIDE_X + SIDE_W - 8.0, div_y), Color(0.32, 0.72, 0.94, 0.45), 1.4)

	# Bottom section: Tower Inspector OR Build Details OR Wave Intel
	if selected_tower_idx >= 0 and selected_tower_idx < towers.size():
		_draw_tower_inspector(origin, towers[selected_tower_idx])
	elif not build_type.is_empty():
		_draw_build_info(origin, build_type)
	else:
		_draw_wave_intel(origin)

func _draw_tower_inspector(origin: Vector2, t: Dictionary) -> void:
	var tid: String = str(t["type"])
	var tdef: Dictionary = TOWER_DEFS[tid]
	var lvl: int = int(t["level"])
	var tcol: Color = tdef["col"]
	var x0: float = origin.x + SIDE_X + 12.0
	var y0: float = origin.y + SIDE_Y + 306.0

	draw_string(_font, Vector2(x0, y0), "%s" % str(tdef["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, tcol)
	draw_string(_font, Vector2(x0, y0 + 18.0), "LEVEL %d / 3   KILLS: %d" % [lvl + 1, int(t["kills"])], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.90, 0.40))

	var dmg: float = _tower_stat(t, "dmg")
	var rng: float = _tower_stat(t, "rng")
	var rate: float = _tower_stat(t, "rate")
	var next_lvl: int = mini(2, lvl + 1)

	var dmg_txt: String = "DMG: %.0f" % dmg
	var rng_txt: String = "RNG: %.0f" % rng
	var spd_txt: String = "SPD: %.2f/s" % rate
	if lvl < 2:
		dmg_txt += " -> %.0f" % _tower_stat(t, "dmg", next_lvl)
		rng_txt += " -> %.0f" % _tower_stat(t, "rng", next_lvl)
		spd_txt += " -> %.2f" % _tower_stat(t, "rate", next_lvl)

	draw_string(_font, Vector2(x0, y0 + 40.0), dmg_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.90, 0.96, 1.0))
	draw_string(_font, Vector2(x0, y0 + 58.0), rng_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.90, 0.96, 1.0))
	draw_string(_font, Vector2(x0, y0 + 76.0), spd_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.90, 0.96, 1.0))

	var sp_txt: String = ""
	if tid == "cryo":
		sp_txt = "SLOW: %d%%" % int(round(_tower_stat(t, "slow") * 100.0))
		if lvl < 2:
			sp_txt += " -> %d%%" % int(round(_tower_stat(t, "slow", next_lvl) * 100.0))
	elif tid == "mortar":
		sp_txt = "SPLASH: %.0fpx" % _tower_stat(t, "splash")
		if lvl < 2:
			sp_txt += " -> %.0f" % _tower_stat(t, "splash", next_lvl)
	elif tid == "tesla":
		sp_txt = "CHAIN: %d targets" % int(_tower_stat(t, "chains"))
		if lvl < 2:
			sp_txt += " -> %d" % int(_tower_stat(t, "chains", next_lvl))
	else:
		sp_txt = "TWIN BARREL" if lvl >= 2 else "Lv3 unlocks Twin Cannon"
	draw_string(_font, Vector2(x0, y0 + 94.0), sp_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, tcol.lightened(0.2))
	draw_string(_font, Vector2(x0, y0 + 112.0), "Total DMG: %d" % int(t["damage"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.68, 0.82, 0.94))

	# Buttons: Upgrade, Target Priority, Sell
	var upg_cost: int = _tower_upgrade_cost(t)
	if upg_cost >= 0:
		var can_upg: bool = gold >= upg_cost
		_draw_button(origin, _btn_upgrade_rect(), "[U] UPGRADE (%dg)" % upg_cost, Color(0.18, 0.72, 0.44), can_upg)
	else:
		_draw_button(origin, _btn_upgrade_rect(), "MAX LEVEL (LV 3)", Color(0.32, 0.38, 0.48), false)

	var tmode: int = int(t["target_mode"])
	_draw_button(origin, _btn_target_rect(), "[T] TARGET: %s" % TARGET_LABELS[tmode], Color(0.22, 0.46, 0.74), true)

	var refund: int = int(round(float(t["spent"]) * 0.70))
	_draw_button(origin, _btn_sell_rect(), "[S] SELL (+%dg)" % refund, Color(0.68, 0.28, 0.24), true)

func _draw_build_info(origin: Vector2, tid: String) -> void:
	var tdef: Dictionary = TOWER_DEFS[tid]
	var tcol: Color = tdef["col"]
	var x0: float = origin.x + SIDE_X + 12.0
	var y0: float = origin.y + SIDE_Y + 308.0
	draw_string(_font, Vector2(x0, y0), "PLACING: %s" % str(tdef["short"]).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, tcol)
	var dmg_a: Array = tdef["dmg"]
	var rng_a: Array = tdef["rng"]
	var rate_a: Array = tdef["rate"]
	draw_string(_font, Vector2(x0, y0 + 24.0), "DMG: %.0f   SPD: %.2f/s" % [float(dmg_a[0]), float(rate_a[0])], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)
	draw_string(_font, Vector2(x0, y0 + 42.0), "RANGE: %.0fpx   COST: %dg" % [float(rng_a[0]), int(tdef["cost"])], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.90, 0.40))
	_draw_wrapped(Vector2(x0, y0 + 68.0), str(tdef["desc"]), SIDE_W - 24.0, 12, Color(0.78, 0.90, 0.98))
	_draw_wrapped(Vector2(x0, y0 + 150.0), "Click any snow tile to deploy. Right-click or Esc to cancel.", SIDE_W - 24.0, 11, Color(0.56, 0.80, 0.94))

func _draw_wave_intel(origin: Vector2) -> void:
	var x0: float = origin.x + SIDE_X + 12.0
	var y0: float = origin.y + SIDE_Y + 308.0
	var next_w: int = wave + 1
	var spec: Dictionary = _get_wave_spec(next_w)
	draw_string(_font, Vector2(x0, y0), "NEXT WAVE #%d" % next_w, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.54, 0.94, 1.0))
	draw_string(_font, Vector2(x0, y0 + 20.0), str(spec["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.88, 0.36))
	var groups: Array = spec["groups"]
	var gy: float = y0 + 44.0
	for g in groups:
		var etype: String = str(g["t"])
		var edef: Dictionary = ENEMY_DEFS[etype]
		draw_circle(Vector2(x0 + 6.0, gy - 4.0), 4.5, edef["col"] as Color)
		draw_string(_font, Vector2(x0 + 16.0, gy), "%dx %s" % [int(g["n"]), str(edef["name"])], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.88, 0.94, 1.0))
		gy += 20.0
	if not wave_active and wave > 0 and inter_wave_timer > 0.0:
		draw_string(_font, Vector2(x0, y0 + 166.0), "Auto-send in %.0fs" % ceil(inter_wave_timer), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.45, 1.0, 0.72))
	draw_string(_font, Vector2(x0, y0 + 198.0), "BEST SCORE: %d" % best_score, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.68, 0.84, 0.96))
	draw_string(_font, Vector2(x0, y0 + 216.0), "BEST WAVE:  %d" % best_wave, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.68, 0.84, 0.96))
	draw_string(_font, Vector2(x0, y0 + 236.0), "KILLS:      %d" % total_kills, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.68, 0.84, 0.96))

func _draw_title_overlay(origin: Vector2, vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.015, 0.036, 0.082, 0.72))
	var card := Rect2(origin.x + 150.0, origin.y + 114.0, 700.0, 424.0)
	draw_rect(card, Color(0.038, 0.082, 0.168, 0.96))
	draw_rect(card, Color(0.38, 0.92, 1.0, 0.85), false, 2.2)

	_draw_centered(Vector2(origin.x + 500.0, card.position.y + 46.0), "ARCTIC DEFENSE", 34, Color.WHITE)
	_draw_centered(Vector2(origin.x + 500.0, card.position.y + 76.0), "Polar Tower Defense · 4 Upgradable Towers · 20 Waves + Endless Mode", 14, Color(0.56, 0.94, 1.0))
	_draw_centered(Vector2(origin.x + 500.0, card.position.y + 104.0), "Defend the Grand Igloo from Heat Bots, Armored Boilers & Boss Furnaces!", 13, Color(0.82, 0.92, 1.0))

	# Best stats strip
	if best_score > 0 or best_wave > 0:
		_draw_centered(Vector2(origin.x + 500.0, card.position.y + 132.0), "HIGH SCORE: %d   ·   BEST WAVE: %d" % [best_score, best_wave], 13, Color(1.0, 0.90, 0.36))

	_draw_centered(Vector2(origin.x + 500.0, origin.y + 294.0), "SELECT BATTLEFIELD MAP (1-3)", 13, Color(0.68, 0.90, 1.0))

	for i in MAPS.size():
		var mdef: Dictionary = MAPS[i]
		var mr_local: Rect2 = _title_map_rect(i)
		var mr := Rect2(origin + mr_local.position, mr_local.size)
		var sel: bool = (i == map_idx)
		var hov: bool = mr_local.has_point(mouse_local)
		var acc: Color = mdef["accent"]
		draw_rect(mr, Color(0.09, 0.20, 0.34) if sel else (Color(0.07, 0.14, 0.25) if hov else Color(0.05, 0.11, 0.20)))
		draw_rect(mr, acc if sel else Color(0.30, 0.52, 0.72, 0.7), false, 2.6 if sel else 1.4)

		# Mini map path preview inside card!
		var wps: Array = mdef["waypoints"]
		var mpts := PackedVector2Array()
		for wp in wps:
			var v: Vector2i = wp
			mpts.append(Vector2(mr.position.x + 22.0 + float(v.x) / 15.0 * (mr.size.x - 44.0), mr.position.y + 16.0 + float(v.y) / 11.0 * 44.0))
		draw_polyline(mpts, acc, 3.0)
		draw_circle(mpts[0], 3.5, Color(1.0, 0.42, 0.18))
		draw_circle(mpts[mpts.size() - 1], 4.0, Color.WHITE)

		_draw_centered(Vector2(mr.position.x + mr.size.x * 0.5, mr.position.y + 80.0), "%d. %s" % [i + 1, str(mdef["name"])], 14, Color.WHITE if sel else Color(0.84, 0.92, 1.0))
		_draw_centered(Vector2(mr.position.x + mr.size.x * 0.5, mr.position.y + 98.0), str(mdef["sub"]), 11, acc)

	_draw_button(origin, _title_play_rect(), "DEPLOY DEFENSES  [SPACE]", Color(0.18, 0.78, 0.54), true)
	_draw_centered(Vector2(origin.x + 500.0, card.position.y + card.size.y - 16.0), "F11: Fullscreen · M: Mute · G: Remix in Godot", 12, Color(0.62, 0.80, 0.94))

func _draw_pause_overlay(origin: Vector2, vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.68))
	var r := Rect2(origin.x + 220.0, origin.y + 210.0, 560.0, 246.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.96))
	draw_rect(r, Color(0.38, 0.92, 1.0, 0.85), false, 2.0)
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 54.0), "PAUSED", 30, Color.WHITE)
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 96.0), "Wave %d · Score %d · Gold %dg · Lives %d" % [wave, score, gold, lives], 14, Color(0.82, 0.94, 1.0))
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 128.0), "P / Esc: Resume · R: Restart · G: Remix in Godot", 13, Color(0.62, 0.84, 0.98))
	_draw_button(origin, _overlay_btn_primary_rect(), "RESUME BATTLE", Color(0.20, 0.76, 0.52), true)
	_draw_button(origin, _overlay_btn_secondary_rect(), "CHANGE MAP", Color(0.26, 0.44, 0.68), true)

func _draw_end_overlay(origin: Vector2, vp: Vector2, won: bool) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.72))
	var r := Rect2(origin.x + 200.0, origin.y + 190.0, 600.0, 272.0)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.96))
	var border_col: Color = Color(0.36, 1.0, 0.72) if won else Color(1.0, 0.36, 0.32)
	draw_rect(r, border_col, false, 2.4)
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 52.0), "ARCTIC SANCTUARY SAVED!" if won else "IGLOO OVERRUN!", 28, border_col)
	var sub: String = "All 20 waves defeated on %s!" % str((MAPS[map_idx] as Dictionary)["name"]) if won else "Defeated on Wave %d (%s)" % [wave, str((MAPS[map_idx] as Dictionary)["name"])]
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 88.0), sub, 15, Color.WHITE)
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 124.0), "Score: %d (Best %d)   ·   Best Wave: %d   ·   Kills: %d" % [score, best_score, best_wave, total_kills], 13, Color(1.0, 0.90, 0.38))
	_draw_centered(Vector2(origin.x + 500.0, r.position.y + 154.0), "Ready to push further in Endless Mode?" if won else "Adjust tower placement & cryo slows, then strike back!", 13, Color(0.76, 0.90, 1.0))
	_draw_button(origin, _overlay_btn_primary_rect(), "ENDLESS MODE [SPACE]" if won else "RETRY MAP [SPACE]", Color(0.20, 0.78, 0.54), true)
	_draw_button(origin, _overlay_btn_secondary_rect(), "SELECT MAP", Color(0.26, 0.44, 0.68), true)

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + float(idx) * float(sz + 6)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_wrapped(pos: Vector2, txt: String, max_w: float, sz: int, col: Color) -> void:
	var words: PackedStringArray = txt.split(" ")
	var line: String = ""
	var y: float = pos.y
	for w in words:
		var cand: String = w if line.is_empty() else "%s %s" % [line, w]
		if _font.get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x > max_w and not line.is_empty():
			draw_string(_font, Vector2(pos.x, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
			y += float(sz + 5)
			line = w
		else:
			line = cand
	if not line.is_empty():
		draw_string(_font, Vector2(pos.x, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
