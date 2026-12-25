extends Node2D
## Igloo Climber — Single-screen arcade ice-ladder platformer (Godot 4.8).
## 4 handcrafted looping stages: Sloped Glacier, Twin Towers, Icicle Bridge, and Yeti Peak!
## Dodge rolling & bouncy snowballs, jump over hazards for +100 JUMP!, grab the Ice Pick
## Hammer to smash snowballs & wisps, collect Golden Fish, and rescue the summit penguin chick!
## Controls: Arrows / WASD / Gamepad to run & climb · Space / Z / X / A to jump
## P / Esc: Pause · R / F2: Restart · M: Mute · F11: Fullscreen · G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "climber"
const FIELD_W := 960.0
const FIELD_H := 660.0
const ARENA_L := 40.0
const ARENA_R := 920.0
const ARENA_T := 52.0
const ARENA_B := 624.0

# Player physics (tight, crisp arcade platformer feel)
const MAX_RUN_SPD := 218.0
const GROUND_ACCEL := 1750.0
const GROUND_DECEL := 2000.0
const AIR_ACCEL := 1250.0
const AIR_DECEL := 420.0
const GRAVITY := 1040.0
const JUMP_VEL := -392.0
const CLIMB_SPD := 152.0
const COYOTE_TIME := 0.10
const JUMP_BUF_TIME := 0.12
const HAMMER_DUR := 8.0
const PLAYER_HALF_W := 10.0
const PLAYER_H := 30.0

enum State { READY, PLAYING, DYING, STAGE_CLEAR, PAUSED, OVER }

const STAGE_NAMES := [
	"SLOPED GLACIER",
	"TWIN TOWERS",
	"ICICLE BRIDGE",
	"YETI PEAK",
]

var sfx: Node
var state: int = State.READY
var score: int = 0
var best: int = 0
var stage: int = 1
var lives: int = 3
var next_extra_life: int = 10000
var stage_bonus: int = 5000
var bonus_tick_t: float = 0.0

# Player state
var px: float = 120.0
var py: float = 600.0
var vx: float = 0.0
var vy: float = 0.0
var facing: int = 1
var on_ground: bool = false
var ground_plat_idx: int = -1
var on_ladder: bool = false
var ladder_idx: int = -1
var coyote_t: float = 0.0
var jump_buf_t: float = 0.0
var jump_held: bool = false
var invuln_t: float = 0.0
var hammer_t: float = 0.0
var hammer_phase: float = 0.0
var hammer_combo: int = 0
var walk_phase: float = 0.0
var climb_phase: float = 0.0
var climb_sfx_t: float = 0.0
var scarf_wave: float = 0.0
var death_t: float = 0.0
var stage_clear_t: float = 0.0
var spawn_pos: Vector2 = Vector2(120.0, 600.0)

# Summit igloo & baby chick
var summit_pos: Vector2 = Vector2(480.0, 126.0)
var chick_hop_t: float = 0.0

# Frost Yeti state
var yeti: Dictionary = {}

# Stage entities
var platforms: Array[Dictionary] = []
var ladders: Array[Dictionary] = []
var snowballs: Array[Dictionary] = []
var wisps: Array[Dictionary] = []
var icicles: Array[Dictionary] = []
var hammers: Array[Dictionary] = []
var fishes: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var snow_bg: Array[Dictionary] = []
var stars: Array[Dictionary] = []

# Timers & juice
var elapsed: float = 0.0
var shake: float = 0.0
var flash_alpha: float = 0.0
var flash_col: Color = Color(0.5, 0.95, 1.0)
var wisp_respawn_t: float = 0.0
var target_wisps: int = 0
var remix_notice: String = ""
var remix_timer: float = 0.0

# Input edge tracking (supports gamepad A/B/Start too)
var _prev_jump_down: bool = false
var _prev_start_down: bool = false
var _rng := RandomNumberGenerator.new()
var _font: Font

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Igloo Climber")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	best = Shell.load_best(SLUG, 0)
	_init_background()
	_reset_game(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _init_background() -> void:
	stars.clear()
	for _i in 72:
		stars.append({
			"x": _rng.randf_range(0.0, FIELD_W),
			"y": _rng.randf_range(0.0, FIELD_H * 0.65),
			"r": _rng.randf_range(0.8, 2.0),
			"phase": _rng.randf_range(0.0, TAU),
		})
	snow_bg.clear()
	for _i in 46:
		snow_bg.append({
			"x": _rng.randf_range(0.0, FIELD_W),
			"y": _rng.randf_range(0.0, FIELD_H),
			"spd": _rng.randf_range(16.0, 44.0),
			"drift": _rng.randf_range(-14.0, 14.0),
			"r": _rng.randf_range(1.0, 2.4),
			"phase": _rng.randf_range(0.0, TAU),
		})

func _run_smoke_test() -> void:
	# Verify all 4 handcrafted stages build cleanly and step without error
	for s_idx in range(1, 5):
		_reset_game(true)
		stage = s_idx
		_build_stage(stage)
		assert(platforms.size() >= 5, "Stage %d missing platforms" % s_idx)
		assert(ladders.size() >= 4, "Stage %d missing ladders" % s_idx)
		assert(hammers.size() >= 1, "Stage %d missing hammer" % s_idx)
		assert(fishes.size() >= 3, "Stage %d missing fishes" % s_idx)
		# Trigger a jump, hammer pickup, and snowball spawn and step physics
		jump_buf_t = JUMP_BUF_TIME
		hammer_t = 2.0
		_spawn_yeti_projectile()
		for _tick in 25:
			_step(1.0 / 60.0)
	# Return to stage 1 and verify score/extra life logic
	_reset_game(true)
	_add_score(300, Vector2(px, py - 24.0), "+300 TEST")
	for _tick in 10:
		_step(1.0 / 60.0)
	print("SMOKE_OK climber stages=4 plats=%d ladders=%d snowballs=%d score=%d" % [
		platforms.size(), ladders.size(), snowballs.size(), score
	])
	get_tree().quit(0)

func _reset_game(start_immediately: bool) -> void:
	score = 0
	stage = 1
	lives = 3
	next_extra_life = 10000
	particles.clear()
	popups.clear()
	shake = 0.0
	flash_alpha = 0.0
	_build_stage(stage)
	state = State.PLAYING if start_immediately else State.READY

func _loop_index() -> int:
	return (stage - 1) / STAGE_NAMES.size()

func _stage_kind() -> int:
	return (stage - 1) % STAGE_NAMES.size()

func _speed_mult() -> float:
	return minf(1.55, 1.0 + float(_loop_index()) * 0.16 + float(_stage_kind()) * 0.03)

func _make_plat(x1: float, y1: float, x2: float, y2: float, moving: bool = false, move_axis: String = "x", move_amp: float = 0.0, move_spd: float = 0.0, move_phase: float = 0.0, kind: String = "girder") -> Dictionary:
	return {
		"x1": x1, "y1": y1, "x2": x2, "y2": y2,
		"base_x1": x1, "base_y1": y1, "base_x2": x2, "base_y2": y2,
		"moving": moving,
		"move_axis": move_axis,
		"move_amp": move_amp,
		"move_spd": move_spd,
		"move_phase": move_phase,
		"dx": 0.0,
		"dy": 0.0,
		"kind": kind,
	}

func _plat_y(p: Dictionary, x: float) -> float:
	var x1: float = float(p["x1"])
	var x2: float = float(p["x2"])
	var y1: float = float(p["y1"])
	var y2: float = float(p["y2"])
	var t: float = clampf((x - x1) / maxf(1.0, x2 - x1), 0.0, 1.0)
	return lerpf(y1, y2, t)

func _add_ladder_between(x: float, upper_idx: int, lower_idx: int) -> void:
	var up: Dictionary = platforms[upper_idx]
	var lo: Dictionary = platforms[lower_idx]
	var top_y: float = _plat_y(up, x)
	var bot_y: float = _plat_y(lo, x)
	ladders.append({
		"x": x,
		"top_y": top_y,
		"bot_y": bot_y,
	})

func _add_hammer(x: float, plat_idx: int) -> void:
	var p: Dictionary = platforms[plat_idx]
	var sy: float = _plat_y(p, x)
	hammers.append({
		"x": x,
		"y": sy - 26.0,
		"taken": false,
		"phase": _rng.randf_range(0.0, TAU),
	})

func _add_fish(x: float, plat_idx: int) -> void:
	var p: Dictionary = platforms[plat_idx]
	var sy: float = _plat_y(p, x)
	fishes.append({
		"x": x,
		"y": sy - 18.0,
		"taken": false,
		"phase": _rng.randf_range(0.0, TAU),
	})

func _build_stage(stage_num: int) -> void:
	platforms.clear()
	ladders.clear()
	snowballs.clear()
	wisps.clear()
	icicles.clear()
	hammers.clear()
	fishes.clear()
	stage_bonus = 5000
	bonus_tick_t = 0.0
	target_wisps = 0
	wisp_respawn_t = 2.0

	var sk: int = (stage_num - 1) % STAGE_NAMES.size()
	var spd_m: float = _speed_mult()

	if sk == 0:
		# STAGE 1: SLOPED GLACIER (Classic zigzag sloped ice beams + rolling snowballs & shortcut ladders)
		platforms.append(_make_plat(60.0, 604.0, 900.0, 586.0))   # 0: Tier 0 (slopes down-left)
		platforms.append(_make_plat(60.0, 492.0, 855.0, 512.0))   # 1: Tier 1 (slopes down-right)
		platforms.append(_make_plat(105.0, 418.0, 900.0, 398.0))  # 2: Tier 2 (slopes down-left)
		platforms.append(_make_plat(60.0, 300.0, 855.0, 320.0))   # 3: Tier 3 (slopes down-right)
		platforms.append(_make_plat(105.0, 224.0, 900.0, 208.0))  # 4: Tier 4 Yeti Ledge (slopes down-left)
		platforms.append(_make_plat(340.0, 126.0, 620.0, 126.0, false, "x", 0.0, 0.0, 0.0, "summit")) # 5: Summit

		_add_ladder_between(780.0, 1, 0)
		_add_ladder_between(370.0, 1, 0)
		_add_ladder_between(175.0, 2, 1)
		_add_ladder_between(540.0, 2, 1)
		_add_ladder_between(775.0, 3, 2)
		_add_ladder_between(410.0, 3, 2)
		_add_ladder_between(185.0, 4, 3)
		_add_ladder_between(610.0, 4, 3)
		_add_ladder_between(395.0, 5, 4)
		_add_ladder_between(565.0, 5, 4)

		_add_hammer(300.0, 1)
		_add_hammer(520.0, 3)
		_add_fish(115.0, 1)
		_add_fish(825.0, 2)
		_add_fish(295.0, 3)
		_add_fish(715.0, 4)

		spawn_pos = Vector2(120.0, _plat_y(platforms[0], 120.0))
		summit_pos = Vector2(480.0, 126.0)
		var yx: float = 825.0
		yeti = {
			"active": true,
			"boss": false,
			"x": yx,
			"y": _plat_y(platforms[4], yx),
			"base_x": yx,
			"facing": -1,
			"state": "idle",
			"timer": 1.1 / spd_m,
			"cd_min": 2.05 / spd_m,
			"cd_max": 3.05 / spd_m,
			"throw_dir": -1,
			"stun_t": 0.0,
			"anim_t": 0.0,
			"throws": 0,
		}
		# Start with one snowball already rolling on Tier 3 for immediate arcade excitement
		snowballs.append({
			"kind": "snowball",
			"x": 280.0,
			"y": _plat_y(platforms[3], 280.0) - 12.0,
			"vx": 152.0 * spd_m,
			"vy": 0.0,
			"r": 12.0,
			"rot": 0.0,
			"grounded": true,
			"plat_idx": 3,
			"dropping": false,
			"drop_bot": 0.0,
			"ladder_cd": 0.4,
			"bounces": 0,
			"squash": 0.0,
			"jumped_over": false,
			"trail": [],
		})

	elif sk == 1:
		# STAGE 2: TWIN TOWERS (Symmetrical frost towers + moving ice elevators & drifting frost-wisps)
		platforms.append(_make_plat(60.0, 602.0, 900.0, 602.0))   # 0: Ground
		platforms.append(_make_plat(60.0, 504.0, 315.0, 504.0))   # 1: Tier 1 Left
		platforms.append(_make_plat(645.0, 504.0, 900.0, 504.0))  # 2: Tier 1 Right
		platforms.append(_make_plat(410.0, 504.0, 550.0, 504.0, true, "x", 64.0, 1.45 * spd_m, 0.0, "moving")) # 3: Center Shuttle
		platforms.append(_make_plat(60.0, 404.0, 310.0, 404.0))   # 4: Tier 2 Left
		platforms.append(_make_plat(395.0, 404.0, 565.0, 404.0))  # 5: Tier 2 Center Island
		platforms.append(_make_plat(650.0, 404.0, 900.0, 404.0))  # 6: Tier 2 Right
		platforms.append(_make_plat(322.0, 385.0, 384.0, 385.0, true, "y", 104.0, 1.35 * spd_m, 0.0, "moving")) # 7: Left Elevator
		platforms.append(_make_plat(576.0, 385.0, 638.0, 385.0, true, "y", 104.0, 1.35 * spd_m, PI, "moving"))  # 8: Right Elevator
		platforms.append(_make_plat(60.0, 304.0, 310.0, 304.0))   # 9: Tier 3 Left
		platforms.append(_make_plat(395.0, 304.0, 565.0, 304.0))  # 10: Tier 3 Center Bridge
		platforms.append(_make_plat(650.0, 304.0, 900.0, 304.0))  # 11: Tier 3 Right
		platforms.append(_make_plat(110.0, 212.0, 850.0, 212.0))  # 12: Tier 4 Full Frost Deck
		platforms.append(_make_plat(350.0, 126.0, 610.0, 126.0, false, "x", 0.0, 0.0, 0.0, "summit")) # 13: Summit

		_add_ladder_between(135.0, 1, 0)
		_add_ladder_between(825.0, 2, 0)
		_add_ladder_between(255.0, 4, 1)
		_add_ladder_between(705.0, 6, 2)
		_add_ladder_between(130.0, 9, 4)
		_add_ladder_between(480.0, 10, 5)
		_add_ladder_between(830.0, 11, 6)
		_add_ladder_between(255.0, 12, 9)
		_add_ladder_between(705.0, 12, 11)
		_add_ladder_between(405.0, 13, 12)
		_add_ladder_between(555.0, 13, 12)

		_add_hammer(480.0, 5)
		_add_hammer(185.0, 9)
		_add_fish(95.0, 1)
		_add_fish(865.0, 2)
		_add_fish(480.0, 10)
		_add_fish(785.0, 12)

		spawn_pos = Vector2(480.0, 602.0)
		summit_pos = Vector2(480.0, 126.0)
		yeti = {
			"active": true,
			"boss": false,
			"x": 165.0,
			"y": 212.0,
			"base_x": 165.0,
			"facing": 1,
			"state": "idle",
			"timer": 2.2 / spd_m,
			"cd_min": 3.0 / spd_m,
			"cd_max": 4.2 / spd_m,
			"throw_dir": 1,
			"stun_t": 0.0,
			"anim_t": 0.0,
			"throws": 0,
		}
		target_wisps = mini(7, 4 + _loop_index())
		_spawn_wisp(180.0, 4, 1)
		_spawn_wisp(780.0, 6, -1)
		_spawn_wisp(480.0, 10, 1)
		_spawn_wisp(210.0, 1, -1)

	elif sk == 2:
		# STAGE 3: ICICLE BRIDGE (Segmented ice bridges with telegraphing falling icicles + rolling snowballs)
		platforms.append(_make_plat(60.0, 602.0, 440.0, 602.0))   # 0: Tier 0 Left
		platforms.append(_make_plat(500.0, 602.0, 900.0, 602.0))  # 1: Tier 0 Right
		platforms.append(_make_plat(60.0, 502.0, 290.0, 502.0))   # 2: Tier 1 Left
		platforms.append(_make_plat(350.0, 502.0, 610.0, 502.0))  # 3: Tier 1 Mid
		platforms.append(_make_plat(670.0, 502.0, 900.0, 502.0))  # 4: Tier 1 Right
		platforms.append(_make_plat(80.0, 404.0, 425.0, 404.0))   # 5: Tier 2 Left
		platforms.append(_make_plat(485.0, 404.0, 880.0, 404.0))  # 6: Tier 2 Right
		platforms.append(_make_plat(60.0, 306.0, 310.0, 306.0))   # 7: Tier 3 Left
		platforms.append(_make_plat(370.0, 306.0, 590.0, 306.0))  # 8: Tier 3 Mid
		platforms.append(_make_plat(650.0, 306.0, 900.0, 306.0))  # 9: Tier 3 Right
		platforms.append(_make_plat(85.0, 212.0, 875.0, 212.0))   # 10: Tier 4 Icicle Deck
		platforms.append(_make_plat(350.0, 126.0, 610.0, 126.0, false, "x", 0.0, 0.0, 0.0, "summit")) # 11: Summit

		_add_ladder_between(220.0, 2, 0)
		_add_ladder_between(545.0, 3, 1)
		_add_ladder_between(765.0, 4, 1)
		_add_ladder_between(145.0, 5, 2)
		_add_ladder_between(390.0, 5, 3)
		_add_ladder_between(815.0, 6, 4)
		_add_ladder_between(265.0, 7, 5)
		_add_ladder_between(535.0, 8, 6)
		_add_ladder_between(730.0, 9, 6)
		_add_ladder_between(225.0, 10, 7)
		_add_ladder_between(480.0, 10, 8)
		_add_ladder_between(815.0, 10, 9)
		_add_ladder_between(395.0, 11, 10)
		_add_ladder_between(565.0, 11, 10)

		_add_hammer(480.0, 3)
		_add_hammer(780.0, 9)
		_add_fish(845.0, 1)
		_add_fish(100.0, 2)
		_add_fish(665.0, 6)
		_add_fish(480.0, 8)

		# Hanging falling icicles across bridge undersides & cave ceiling
		var ic_spots: Array = [
			Vector2(180.0, 224.0), Vector2(340.0, 224.0), Vector2(495.0, 224.0),
			Vector2(655.0, 224.0), Vector2(790.0, 224.0),
			Vector2(280.0, 318.0), Vector2(615.0, 318.0),
			Vector2(455.0, 416.0), Vector2(150.0, 416.0),
		]
		for i in ic_spots.size():
			var sp: Vector2 = ic_spots[i]
			icicles.append({
				"x": sp.x,
				"base_y": sp.y,
				"y": sp.y,
				"vy": 0.0,
				"len": 26.0,
				"state": "hang",
				"timer": _rng.randf_range(0.8, 3.6) / spd_m,
				"shake_x": 0.0,
				"grow": 1.0,
				"jumped_over": false,
			})

		spawn_pos = Vector2(125.0, 602.0)
		summit_pos = Vector2(480.0, 126.0)
		yeti = {
			"active": true,
			"boss": false,
			"x": 135.0,
			"y": 212.0,
			"base_x": 135.0,
			"facing": 1,
			"state": "idle",
			"timer": 1.4 / spd_m,
			"cd_min": 2.3 / spd_m,
			"cd_max": 3.4 / spd_m,
			"throw_dir": 1,
			"stun_t": 0.0,
			"anim_t": 0.0,
			"throws": 0,
		}

	else:
		# STAGE 4: YETI PEAK (Grumpy Frost Yeti boss lobbing bouncy snowballs & blue turbo-snowballs!)
		platforms.append(_make_plat(60.0, 602.0, 900.0, 602.0))   # 0: Ground Arena
		platforms.append(_make_plat(60.0, 514.0, 445.0, 496.0))   # 1: Tier 1 Left Ridge (slopes down-left)
		platforms.append(_make_plat(515.0, 496.0, 900.0, 514.0))  # 2: Tier 1 Right Ridge (slopes down-right)
		platforms.append(_make_plat(60.0, 396.0, 310.0, 408.0))   # 3: Tier 2 Left Wing
		platforms.append(_make_plat(350.0, 404.0, 610.0, 404.0))  # 4: Tier 2 Center Bridge
		platforms.append(_make_plat(650.0, 408.0, 900.0, 396.0))  # 5: Tier 2 Right Wing
		platforms.append(_make_plat(100.0, 316.0, 450.0, 298.0))  # 6: Tier 3 Left Ramp
		platforms.append(_make_plat(510.0, 298.0, 860.0, 316.0))  # 7: Tier 3 Right Ramp
		platforms.append(_make_plat(150.0, 214.0, 810.0, 214.0))  # 8: Tier 4 Yeti Boss Throne
		platforms.append(_make_plat(240.0, 126.0, 720.0, 126.0, false, "x", 0.0, 0.0, 0.0, "summit")) # 9: Grand Summit

		_add_ladder_between(150.0, 1, 0)
		_add_ladder_between(810.0, 2, 0)
		_add_ladder_between(265.0, 3, 1)
		_add_ladder_between(400.0, 4, 1)
		_add_ladder_between(560.0, 4, 2)
		_add_ladder_between(695.0, 5, 2)
		_add_ladder_between(165.0, 6, 3)
		_add_ladder_between(795.0, 7, 5)
		_add_ladder_between(220.0, 8, 6)
		_add_ladder_between(740.0, 8, 7)
		_add_ladder_between(300.0, 9, 8)
		_add_ladder_between(660.0, 9, 8)

		_add_hammer(330.0, 1)
		_add_hammer(630.0, 7)
		_add_fish(855.0, 2)
		_add_fish(480.0, 4)
		_add_fish(380.0, 6)
		_add_fish(190.0, 8)

		spawn_pos = Vector2(115.0, 602.0)
		summit_pos = Vector2(480.0, 126.0)
		yeti = {
			"active": true,
			"boss": true,
			"x": 480.0,
			"y": 214.0,
			"base_x": 480.0,
			"facing": -1,
			"state": "idle",
			"timer": 1.0 / spd_m,
			"cd_min": 1.45 / spd_m,
			"cd_max": 2.25 / spd_m,
			"throw_dir": -1,
			"stun_t": 0.0,
			"anim_t": 0.0,
			"throws": 0,
		}

	_spawn_player()

func _spawn_player() -> void:
	px = spawn_pos.x
	py = spawn_pos.y
	vx = 0.0
	vy = 0.0
	facing = 1
	on_ground = true
	ground_plat_idx = 0
	on_ladder = false
	ladder_idx = -1
	coyote_t = 0.0
	jump_buf_t = 0.0
	invuln_t = 1.6
	hammer_t = 0.0
	hammer_phase = 0.0
	hammer_combo = 0
	_try_attach_ground()

func _spawn_wisp(x: float, plat_idx: int, dir: int) -> void:
	var p: Dictionary = platforms[plat_idx]
	var sy: float = _plat_y(p, x)
	wisps.append({
		"x": x,
		"y": sy - 16.0,
		"dir": dir,
		"spd": _rng.randf_range(86.0, 114.0) * _speed_mult(),
		"plat_idx": plat_idx,
		"climbing": false,
		"climb_dir": 0,
		"climb_target_y": 0.0,
		"ladder_cd": 1.2,
		"phase": _rng.randf_range(0.0, TAU),
		"jumped_over": false,
	})

func _add_score(pts: int, pos: Vector2, label: String = "", col: Color = Color(1.0, 0.94, 0.44)) -> void:
	score += pts
	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	if score >= next_extra_life:
		lives = mini(6, lives + 1)
		next_extra_life += 15000
		sfx.play_win()
		_spawn_popup(Vector2(px, py - 52.0), "1UP! EXTRA LIFE!", Color(0.42, 1.0, 0.68))
		_burst(Vector2(px, py - 18.0), Color(0.42, 1.0, 0.68), 20, 220.0)
	if not label.is_empty():
		_spawn_popup(pos, label, col)

func _spawn_popup(pos: Vector2, text: String, col: Color = Color(1.0, 0.94, 0.44)) -> void:
	popups.append({
		"pos": pos,
		"text": text,
		"col": col,
		"life": 1.05,
		"max_life": 1.05,
	})

func _burst(pos: Vector2, col: Color, count: int, max_spd: float) -> void:
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(max_spd * 0.25, max_spd)
		particles.append({
			"pos": pos,
			"vel": Vector2(cos(ang) * spd, sin(ang) * spd - 45.0),
			"col": col,
			"r": _rng.randf_range(2.0, 4.8),
			"life": _rng.randf_range(0.28, 0.65),
			"max_life": 0.65,
			"grav": 320.0,
		})

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var kc: int = event.keycode
		if kc == KEY_F11:
			Shell.toggle_fullscreen()
			return
		if kc == KEY_M:
			sfx.muted = not sfx.muted
			return
		if kc == KEY_G:
			var dst: String = Shell.remix_in_godot(SLUG)
			remix_notice = "Opening project in Godot Editor: %s" % dst
			remix_timer = 4.5
			return
		if kc == KEY_R or kc == KEY_F2:
			_reset_game(true)
			sfx.play_click(1.1)
			return
		if kc == KEY_P or kc == KEY_ESCAPE:
			if state == State.PLAYING:
				state = State.PAUSED
				sfx.play_click(0.9)
			elif state == State.PAUSED:
				state = State.PLAYING
				sfx.play_click(1.15)
			return
		if state == State.READY and (kc == KEY_SPACE or kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_Z):
			state = State.PLAYING
			sfx.play_powerup()
			return
		if state == State.OVER and (kc == KEY_SPACE or kc == KEY_ENTER or kc == KEY_KP_ENTER):
			_reset_game(true)
			sfx.play_powerup()
			return
		if state == State.STAGE_CLEAR and stage_clear_t < 2.0 and (kc == KEY_SPACE or kc == KEY_ENTER):
			_advance_stage()
			return
		if state == State.PLAYING and (kc == KEY_SPACE or kc == KEY_Z or kc == KEY_X or kc == KEY_J or kc == KEY_K or kc == KEY_SHIFT):
			jump_buf_t = JUMP_BUF_TIME

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.04)
	elapsed += dt
	chick_hop_t += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	if shake > 0.0:
		shake = maxf(0.0, shake - dt * 26.0)
	if flash_alpha > 0.0:
		flash_alpha = maxf(0.0, flash_alpha - dt * 2.8)

	# Gamepad Start / Jump edge detection
	var pad_start: bool = Input.is_joy_button_pressed(0, JOY_BUTTON_START)
	var pad_jump: bool = Input.is_joy_button_pressed(0, JOY_BUTTON_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_B)
	if pad_start and not _prev_start_down:
		if state == State.READY:
			state = State.PLAYING
			sfx.play_powerup()
		elif state == State.OVER:
			_reset_game(true)
			sfx.play_powerup()
		elif state == State.PLAYING:
			state = State.PAUSED
		elif state == State.PAUSED:
			state = State.PLAYING
	if pad_jump and not _prev_jump_down:
		if state == State.READY:
			state = State.PLAYING
			sfx.play_powerup()
		elif state == State.OVER:
			_reset_game(true)
			sfx.play_powerup()
		elif state == State.PLAYING:
			jump_buf_t = JUMP_BUF_TIME
	_prev_start_down = pad_start
	_prev_jump_down = pad_jump

	_step_ambient(dt)
	_step_particles_popups(dt)

	if state == State.PLAYING:
		_step(dt)
	elif state == State.DYING:
		death_t -= dt
		py += vy * dt
		vy += GRAVITY * 0.85 * dt
		if death_t <= 0.0:
			lives -= 1
			if lives <= 0:
				state = State.OVER
				sfx.play_lose()
				Shell.save_best(SLUG, score)
			else:
				_respawn_after_hit()
	elif state == State.STAGE_CLEAR:
		stage_clear_t -= dt
		if _rng.randf() < dt * 3.8:
			var fx: float = summit_pos.x + _rng.randf_range(-110.0, 110.0)
			var fy: float = summit_pos.y - _rng.randf_range(24.0, 74.0)
			var cols: Array[Color] = [
				Color(0.32, 0.96, 1.0),
				Color(1.0, 0.86, 0.28),
				Color(1.0, 0.44, 0.68),
				Color(0.40, 1.0, 0.66),
			]
			_burst(Vector2(fx, fy), cols[_rng.randi_range(0, cols.size() - 1)], 14, 190.0)
		if stage_clear_t <= 0.0:
			_advance_stage()

	queue_redraw()

func _respawn_after_hit() -> void:
	# Clear hazards dangerously close to spawn point so respawn is always fair
	for i in range(snowballs.size() - 1, -1, -1):
		var sb: Dictionary = snowballs[i]
		if Vector2(float(sb["x"]), float(sb["y"])).distance_to(spawn_pos) < 220.0:
			snowballs.remove_at(i)
	for w in wisps:
		if Vector2(float(w["x"]), float(w["y"])).distance_to(spawn_pos) < 180.0:
			w["x"] = 480.0 if spawn_pos.x < 300.0 else 180.0
	_spawn_player()
	state = State.PLAYING

func _advance_stage() -> void:
	stage += 1
	_build_stage(stage)
	state = State.PLAYING

func _step_ambient(dt: float) -> void:
	for s in snow_bg:
		var nx: float = float(s["x"]) + (float(s["drift"]) + sin(elapsed * 1.1 + float(s["phase"])) * 10.0) * dt
		var ny: float = float(s["y"]) + float(s["spd"]) * dt
		if ny > FIELD_H + 8.0:
			ny = -6.0
			nx = _rng.randf_range(0.0, FIELD_W)
		if nx < -8.0:
			nx = FIELD_W + 6.0
		elif nx > FIELD_W + 8.0:
			nx = -6.0
		s["x"] = nx
		s["y"] = ny

func _step_particles_popups(dt: float) -> void:
	var pi: int = particles.size() - 1
	while pi >= 0:
		var pt: Dictionary = particles[pi]
		var life: float = float(pt["life"]) - dt
		if life <= 0.0:
			particles.remove_at(pi)
		else:
			var vel: Vector2 = pt["vel"]
			vel.y += float(pt["grav"]) * dt
			pt["vel"] = vel
			var pos: Vector2 = pt["pos"]
			pt["pos"] = pos + vel * dt
			pt["life"] = life
		pi -= 1

	var qi: int = popups.size() - 1
	while qi >= 0:
		var pop: Dictionary = popups[qi]
		var life: float = float(pop["life"]) - dt
		if life <= 0.0:
			popups.remove_at(qi)
		else:
			var pos: Vector2 = pop["pos"]
			pos.y -= 34.0 * dt
			pop["pos"] = pos
			pop["life"] = life
		qi -= 1

func _step(dt: float) -> void:
	# Stage bonus countdown
	bonus_tick_t += dt
	if bonus_tick_t >= 1.2:
		bonus_tick_t -= 1.2
		stage_bonus = maxi(500, stage_bonus - 100)

	# 1. Update moving platforms
	for p in platforms:
		if bool(p["moving"]):
			var old_x1: float = float(p["x1"])
			var old_y1: float = float(p["y1"])
			var off: float = sin(elapsed * float(p["move_spd"]) + float(p["move_phase"])) * float(p["move_amp"])
			if str(p["move_axis"]) == "x":
				p["x1"] = float(p["base_x1"]) + off
				p["x2"] = float(p["base_x2"]) + off
			else:
				p["y1"] = float(p["base_y1"]) + off
				p["y2"] = float(p["base_y2"]) + off
			p["dx"] = float(p["x1"]) - old_x1
			p["dy"] = float(p["y1"]) - old_y1
		else:
			p["dx"] = 0.0
			p["dy"] = 0.0

	# 2. Update timers
	if invuln_t > 0.0:
		invuln_t = maxf(0.0, invuln_t - dt)
	if coyote_t > 0.0:
		coyote_t = maxf(0.0, coyote_t - dt)
	if jump_buf_t > 0.0:
		jump_buf_t = maxf(0.0, jump_buf_t - dt)
	if hammer_t > 0.0:
		hammer_t = maxf(0.0, hammer_t - dt)
		hammer_phase += dt * 13.5
		if hammer_t <= 0.0:
			hammer_combo = 0

	# 3. Read player controls
	var move_x: float = 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_LEFT):
		move_x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_RIGHT):
		move_x += 1.0
	var ax: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	if absf(ax) > 0.25:
		move_x = clampf(move_x + ax, -1.0, 1.0)

	var move_y: float = 0.0
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_UP):
		move_y -= 1.0
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S) or Input.is_joy_button_pressed(0, JOY_BUTTON_DPAD_DOWN):
		move_y += 1.0
	var ay: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	if absf(ay) > 0.30:
		move_y = clampf(move_y + ay, -1.0, 1.0)

	var is_jump_down: bool = (
		Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_Z)
		or Input.is_key_pressed(KEY_X) or Input.is_key_pressed(KEY_J)
		or Input.is_key_pressed(KEY_K) or Input.is_key_pressed(KEY_SHIFT)
		or Input.is_joy_button_pressed(0, JOY_BUTTON_A)
		or Input.is_joy_button_pressed(0, JOY_BUTTON_B)
	)
	if jump_held and not is_jump_down and vy < -145.0:
		vy *= 0.56
	jump_held = is_jump_down

	if absf(move_x) > 0.12:
		facing = 1 if move_x > 0.0 else -1

	# 4. Step Pengy movement (ladder vs ground/air)
	_step_player(dt, move_x, move_y)
	if state != State.PLAYING:
		return

	# 5. Collectibles: Ice Pick Hammer & Golden Fish
	_step_collectibles()

	# 6. Check summit victory!
	if absf(px - summit_pos.x) < 46.0 and absf(py - summit_pos.y) < 34.0:
		_trigger_stage_clear()
		return

	# 7. Step Frost Yeti & projectiles
	_step_yeti(dt)
	_step_snowballs(dt)
	_step_wisps(dt)
	_step_icicles(dt)

func _step_player(dt: float, move_x: float, move_y: float) -> void:
	# Try grabbing a ladder
	if not on_ladder and absf(move_y) > 0.35:
		for i in ladders.size():
			var lad: Dictionary = ladders[i]
			var lx: float = float(lad["x"])
			var top_y: float = float(lad["top_y"])
			var bot_y: float = float(lad["bot_y"])
			if absf(px - lx) <= 18.0:
				if move_y < -0.35 and py > top_y + 2.0 and py <= bot_y + 18.0:
					on_ladder = true
					ladder_idx = i
					on_ground = false
					ground_plat_idx = -1
					vx = 0.0
					vy = 0.0
					break
				elif move_y > 0.35 and py >= top_y - 12.0 and py < bot_y - 2.0:
					on_ladder = true
					ladder_idx = i
					on_ground = false
					ground_plat_idx = -1
					vx = 0.0
					vy = 0.0
					py = maxf(py, top_y + 2.0)
					break

	if on_ladder:
		var lad: Dictionary = ladders[ladder_idx]
		var lx: float = float(lad["x"])
		var top_y: float = float(lad["top_y"])
		var bot_y: float = float(lad["bot_y"])
		px = lerpf(px, lx, minf(1.0, dt * 18.0))
		py += move_y * CLIMB_SPD * dt
		if absf(move_y) > 0.15:
			climb_phase += dt * 10.5
			climb_sfx_t -= dt
			if climb_sfx_t <= 0.0:
				climb_sfx_t = 0.22
				sfx.play_move()
		# Hop off ladder with Jump
		if jump_buf_t > 0.0:
			on_ladder = false
			ladder_idx = -1
			jump_buf_t = 0.0
			vy = JUMP_VEL * 0.88
			vx = move_x * MAX_RUN_SPD * 0.85
			sfx.play_flap()
			_burst(Vector2(px, py - 6.0), Color(0.75, 0.96, 1.0), 6, 95.0)
			return
		# Step off smoothly at ends or horizontally when near ends
		if py <= top_y:
			py = top_y
			on_ladder = false
			ladder_idx = -1
			_try_attach_ground()
		elif py >= bot_y:
			py = bot_y
			on_ladder = false
			ladder_idx = -1
			_try_attach_ground()
		elif absf(move_x) > 0.45 and (py <= top_y + 12.0 or py >= bot_y - 12.0):
			on_ladder = false
			ladder_idx = -1
			vx = move_x * MAX_RUN_SPD * 0.65
			_try_attach_ground()
		scarf_wave += dt * 5.0
		return

	# Carry player with moving platform if grounded
	if on_ground and ground_plat_idx >= 0 and ground_plat_idx < platforms.size():
		var gp: Dictionary = platforms[ground_plat_idx]
		px += float(gp["dx"])
		py += float(gp["dy"])

	# Horizontal acceleration / deceleration
	var target_vx: float = move_x * MAX_RUN_SPD
	var accel: float = GROUND_ACCEL if on_ground else AIR_ACCEL
	var decel: float = GROUND_DECEL if on_ground else AIR_DECEL
	if absf(move_x) > 0.08:
		vx = move_toward(vx, target_vx, accel * dt)
	else:
		vx = move_toward(vx, 0.0, decel * dt)

	# Execute buffered jump if grounded or within coyote window
	if jump_buf_t > 0.0 and (on_ground or coyote_t > 0.0):
		vy = JUMP_VEL
		on_ground = false
		ground_plat_idx = -1
		coyote_t = 0.0
		jump_buf_t = 0.0
		sfx.play_flap()
		_burst(Vector2(px, py - 2.0), Color(0.84, 0.96, 1.0), 7, 110.0)

	var prev_py: float = py
	px += vx * dt
	px = clampf(px, ARENA_L + PLAYER_HALF_W + 4.0, ARENA_R - PLAYER_HALF_W - 4.0)

	if on_ground:
		walk_phase += absf(vx) * dt * 0.085
		scarf_wave += (4.5 + absf(vx) * 0.035) * dt
		var stayed: bool = false
		if ground_plat_idx >= 0 and ground_plat_idx < platforms.size():
			var gp: Dictionary = platforms[ground_plat_idx]
			if px >= float(gp["x1"]) - 7.0 and px <= float(gp["x2"]) + 7.0:
				py = _plat_y(gp, px)
				stayed = true
		if not stayed:
			if not _try_attach_ground():
				on_ground = false
				ground_plat_idx = -1
				coyote_t = COYOTE_TIME
	else:
		scarf_wave += (7.0 + absf(vx) * 0.03) * dt
		vy = minf(680.0, vy + GRAVITY * dt)
		py += vy * dt
		if vy >= 0.0:
			var best_idx: int = -1
			var best_sy: float = 99999.0
			for i in platforms.size():
				var p: Dictionary = platforms[i]
				if px >= float(p["x1"]) - 7.0 and px <= float(p["x2"]) + 7.0:
					var sy: float = _plat_y(p, px)
					var dy_allow: float = maxf(0.0, float(p["dy"]))
					if prev_py <= sy + 11.0 + dy_allow and py >= sy - 2.0:
						if sy < best_sy:
							best_sy = sy
							best_idx = i
			if best_idx >= 0:
				var impact_vy: float = vy
				py = best_sy
				vy = 0.0
				on_ground = true
				ground_plat_idx = best_idx
				if impact_vy > 260.0:
					_burst(Vector2(px, py), Color(0.86, 0.96, 1.0), 5, 80.0)

	# Fell into glacial chasm
	if py > ARENA_B + 36.0:
		_kill_player()

func _try_attach_ground() -> bool:
	var best_idx: int = -1
	var best_diff: float = 16.0
	for i in platforms.size():
		var p: Dictionary = platforms[i]
		if px >= float(p["x1"]) - 7.0 and px <= float(p["x2"]) + 7.0:
			var sy: float = _plat_y(p, px)
			var diff: float = absf(sy - py)
			if diff < best_diff:
				best_diff = diff
				best_idx = i
	if best_idx >= 0:
		ground_plat_idx = best_idx
		py = _plat_y(platforms[best_idx], px)
		vy = 0.0
		on_ground = true
		return true
	return false

func _step_collectibles() -> void:
	var pcenter := Vector2(px, py - 15.0)
	for hm in hammers:
		if bool(hm["taken"]):
			continue
		var hp := Vector2(float(hm["x"]), float(hm["y"]))
		if pcenter.distance_to(hp) < 26.0:
			hm["taken"] = true
			hammer_t = HAMMER_DUR
			hammer_phase = 0.0
			hammer_combo = 0
			flash_col = Color(1.0, 0.86, 0.28)
			flash_alpha = 0.22
			shake = 5.0
			sfx.play_powerup()
			_burst(hp, Color(1.0, 0.88, 0.30), 18, 200.0)
			_add_score(150, hp + Vector2(0.0, -14.0), "ICE HAMMER!", Color(1.0, 0.88, 0.28))

	for f in fishes:
		if bool(f["taken"]):
			continue
		var fp := Vector2(float(f["x"]), float(f["y"]))
		if pcenter.distance_to(fp) < 24.0:
			f["taken"] = true
			sfx.play_score(1.38)
			_burst(fp, Color(1.0, 0.84, 0.22), 12, 150.0)
			_add_score(250, fp + Vector2(0.0, -10.0), "+250 FISH!", Color(1.0, 0.88, 0.32))

func _hammer_hit_check(pos: Vector2, rad: float) -> bool:
	if hammer_t <= 0.0 or on_ladder:
		return false
	var front := Vector2(px + float(facing) * 23.0, py - 18.0)
	var top := Vector2(px + float(facing) * 8.0, py - 34.0)
	return pos.distance_to(front) <= rad + 22.0 or pos.distance_to(top) <= rad + 18.0

func _check_jump_over(haz: Dictionary, hx: float, hy: float, bonus_pts: int, tag: String) -> void:
	if bool(haz["jumped_over"]) or on_ground or on_ladder or hammer_t > 0.0:
		return
	if absf(px - hx) < 22.0 and py < hy - 2.0 and (hy - py) < 74.0:
		haz["jumped_over"] = true
		sfx.play_score(1.24)
		_burst(Vector2(px, py + 4.0), Color(0.55, 0.96, 1.0), 8, 120.0)
		_add_score(bonus_pts, Vector2(px, py - 38.0), tag, Color(0.58, 0.98, 1.0))

func _step_yeti(dt: float) -> void:
	if yeti.is_empty() or not bool(yeti["active"]):
		return
	yeti["anim_t"] = float(yeti["anim_t"]) + dt
	var stun_t: float = float(yeti["stun_t"])
	if stun_t > 0.0:
		yeti["stun_t"] = maxf(0.0, stun_t - dt)
		return

	var is_boss: bool = bool(yeti["boss"])
	if is_boss:
		# Subtle intimidating boss sway on Tier 4 throne
		var bx: float = float(yeti["base_x"]) + sin(elapsed * 1.15) * 34.0
		yeti["x"] = bx

	# Check player collision or hammer bonk on Yeti
	var yx: float = float(yeti["x"])
	var yy: float = float(yeti["y"])
	var y_center := Vector2(yx, yy - (28.0 if is_boss else 22.0))
	var p_center := Vector2(px, py - 15.0)
	if _hammer_hit_check(y_center, 28.0 if is_boss else 22.0):
		yeti["stun_t"] = 4.5
		yeti["state"] = "idle"
		yeti["timer"] = 1.4
		shake = 9.0
		flash_col = Color(0.45, 0.94, 1.0)
		flash_alpha = 0.20
		sfx.play_explosion()
		_burst(y_center, Color(0.68, 0.96, 1.0), 22, 240.0)
		_add_score(500, y_center + Vector2(0.0, -34.0), "+500 YETI BONK!", Color(1.0, 0.88, 0.30))
		return
	elif invuln_t <= 0.0 and p_center.distance_to(y_center) < (28.0 if is_boss else 22.0):
		_kill_player()
		return

	# Throw state machine: idle -> windup (0.48s) -> throw!
	var st: String = str(yeti["state"])
	var t: float = float(yeti["timer"]) - dt
	if st == "idle":
		if t <= 0.0:
			yeti["state"] = "windup"
			yeti["timer"] = 0.45
			if is_boss:
				# Boss alternates throwing left & right, biasing toward player
				var dir: int = -1 if px < yx else 1
				if _rng.randf() < 0.32:
					dir = -dir
				yeti["throw_dir"] = dir
				yeti["facing"] = dir
		else:
			yeti["timer"] = t
	elif st == "windup":
		if t <= 0.0:
			_spawn_yeti_projectile()
			yeti["state"] = "throw"
			yeti["timer"] = 0.24
		else:
			yeti["timer"] = t
	else:
		if t <= 0.0:
			yeti["state"] = "idle"
			yeti["timer"] = _rng.randf_range(float(yeti["cd_min"]), float(yeti["cd_max"]))
		else:
			yeti["timer"] = t

func _spawn_yeti_projectile() -> void:
	if yeti.is_empty() or not bool(yeti["active"]):
		return
	var max_balls: int = 8 + _loop_index() * 2
	if snowballs.size() >= max_balls:
		return

	var yx: float = float(yeti["x"])
	var yy: float = float(yeti["y"])
	var dir: int = int(yeti["throw_dir"])
	var is_boss: bool = bool(yeti["boss"])
	var spd_m: float = _speed_mult()
	var throws: int = int(yeti["throws"]) + 1
	yeti["throws"] = throws

	var kind: String = "snowball"
	var vx_init: float = float(dir) * 150.0 * spd_m
	var vy_init: float = 0.0
	var r: float = 12.0
	var bounces: int = 0
	var grounded: bool = true

	if is_boss:
		if throws % 3 == 0:
			kind = "turbo"
			vx_init = float(dir) * 218.0 * spd_m
			vy_init = -165.0
			r = 13.0
			bounces = 1
			grounded = false
		else:
			kind = "bouncy"
			vx_init = float(dir) * _rng.randf_range(148.0, 212.0) * spd_m
			vy_init = _rng.randf_range(-245.0, -185.0)
			r = 13.0
			bounces = 2
			grounded = false
	else:
		# Occasional blue turbo-snowball on Stage 1/3 for extra spice
		if throws % 5 == 0 and _stage_kind() != 1:
			kind = "turbo"
			vx_init = float(dir) * 208.0 * spd_m
			r = 12.5

	var sx: float = yx + float(dir) * 24.0
	var sy: float = yy - (30.0 if not grounded else r)
	var p_idx: int = _find_platform_under(sx, yy + 4.0)
	snowballs.append({
		"kind": kind,
		"x": sx,
		"y": sy,
		"vx": vx_init,
		"vy": vy_init,
		"r": r,
		"rot": 0.0,
		"grounded": grounded,
		"plat_idx": p_idx,
		"dropping": false,
		"drop_bot": 0.0,
		"ladder_cd": 0.45,
		"bounces": bounces,
		"squash": 0.0,
		"jumped_over": false,
		"trail": [],
	})
	sfx.play_drop()
	_burst(Vector2(sx, sy), Color(0.55, 0.90, 1.0) if kind == "turbo" else Color(0.92, 0.98, 1.0), 6, 90.0)

func _find_platform_under(x: float, y: float) -> int:
	var best_idx: int = -1
	var best_diff: float = 24.0
	for i in platforms.size():
		var p: Dictionary = platforms[i]
		if x >= float(p["x1"]) - 4.0 and x <= float(p["x2"]) + 4.0:
			var sy: float = _plat_y(p, x)
			var d: float = absf(sy - y)
			if d < best_diff:
				best_diff = d
				best_idx = i
	return best_idx

func _step_snowballs(dt: float) -> void:
	var spd_m: float = _speed_mult()
	var p_center := Vector2(px, py - 15.0)
	var i: int = snowballs.size() - 1
	while i >= 0:
		var sb: Dictionary = snowballs[i]
		var kind: String = str(sb["kind"])
		var sx: float = float(sb["x"])
		var sy: float = float(sb["y"])
		var svx: float = float(sb["vx"])
		var svy: float = float(sb["vy"])
		var r: float = float(sb["r"])
		var trail: Array = sb["trail"]

		sb["squash"] = maxf(0.0, float(sb["squash"]) - dt * 2.4)
		sb["ladder_cd"] = maxf(0.0, float(sb["ladder_cd"]) - dt)

		if kind == "turbo" or kind == "bouncy":
			trail.append(Vector2(sx, sy))
			if trail.size() > (9 if kind == "turbo" else 5):
				trail.remove_at(0)

		if bool(sb["dropping"]):
			sy += svy * dt
			sb["rot"] = float(sb["rot"]) + dt * 9.0
			if sy >= float(sb["drop_bot"]) - r:
				sy = float(sb["drop_bot"]) - r
				sb["dropping"] = false
				sb["grounded"] = true
				sb["vy"] = 0.0
				sb["ladder_cd"] = 0.75
				var np: int = _find_platform_under(sx, sy + r)
				sb["plat_idx"] = np
				svx = _roll_vel_for_plat(np, kind, svx, spd_m)
				sb["vx"] = svx
				sfx.play_bounce(0.75)
		elif bool(sb["grounded"]):
			sx += svx * dt
			sb["rot"] = float(sb["rot"]) + (svx * dt) / maxf(4.0, r)
			var p_idx: int = int(sb["plat_idx"])
			var still_on: bool = false
			if p_idx >= 0 and p_idx < platforms.size():
				var p: Dictionary = platforms[p_idx]
				if sx >= float(p["x1"]) - 4.0 and sx <= float(p["x2"]) + 4.0:
					sy = _plat_y(p, sx) - r
					still_on = true
			if not still_on:
				sb["grounded"] = false
				sb["plat_idx"] = -1
				svx *= 0.68
				sb["vx"] = svx
				svy = 0.0
				sb["vy"] = svy
			else:
				# Chance to tumble down a ladder it passes over!
				if float(sb["ladder_cd"]) <= 0.0:
					for lad in ladders:
						var lx: float = float(lad["x"])
						var top_y: float = float(lad["top_y"])
						if absf(sx - lx) < 5.0 and absf((sy + r) - top_y) < 10.0:
							var chance: float = 0.38 if kind == "turbo" else 0.24
							if py > top_y + 20.0:
								chance += 0.14
							sb["ladder_cd"] = 0.55
							if _rng.randf() < chance:
								sb["dropping"] = true
								sb["grounded"] = false
								sx = lx
								sb["drop_bot"] = float(lad["bot_y"])
								sb["vy"] = (225.0 if kind == "turbo" else 165.0) * spd_m
							break
		else:
			var prev_bot: float = sy + r
			svy = minf(620.0, svy + 860.0 * dt)
			sx += svx * dt
			sy += svy * dt
			sb["rot"] = float(sb["rot"]) + (svx * dt) / maxf(4.0, r)

			# Bounce gently off side arena walls if bouncy
			if sx - r < ARENA_L + 4.0 and svx < 0.0 and int(sb["bounces"]) > 0:
				sx = ARENA_L + 4.0 + r
				svx = absf(svx) * 0.85
			elif sx + r > ARENA_R - 4.0 and svx > 0.0 and int(sb["bounces"]) > 0:
				sx = ARENA_R - 4.0 - r
				svx = -absf(svx) * 0.85

			if svy > 0.0:
				for pi in platforms.size():
					var p: Dictionary = platforms[pi]
					if sx >= float(p["x1"]) - 3.0 and sx <= float(p["x2"]) + 3.0:
						var surf_y: float = _plat_y(p, sx)
						if prev_bot <= surf_y + 12.0 and (sy + r) >= surf_y - 2.0:
							sy = surf_y - r
							var b_left: int = int(sb["bounces"])
							if b_left > 0:
								sb["bounces"] = b_left - 1
								svy = -258.0
								sb["squash"] = 0.35
								sfx.play_bounce(1.1 if kind == "turbo" else 0.9)
								_burst(Vector2(sx, surf_y), Color(0.84, 0.96, 1.0), 5, 85.0)
							else:
								sb["grounded"] = true
								sb["plat_idx"] = pi
								svy = 0.0
								svx = _roll_vel_for_plat(pi, kind, svx, spd_m)
							break
			sb["vx"] = svx
			sb["vy"] = svy

		sb["x"] = sx
		sb["y"] = sy

		# Despawn if out of arena bounds
		if sx < ARENA_L - 28.0 or sx > ARENA_R + 28.0 or sy > ARENA_B + 32.0:
			snowballs.remove_at(i)
			i -= 1
			continue

		var pos := Vector2(sx, sy)
		# Hammer smash check!
		if _hammer_hit_check(pos, r):
			hammer_combo += 1
			var pts: int = (400 if kind == "turbo" else 300) + mini(300, (hammer_combo - 1) * 100)
			shake = 6.5
			sfx.play_explosion()
			_burst(pos, Color(0.40, 0.92, 1.0) if kind == "turbo" else Color(0.88, 0.97, 1.0), 18, 230.0)
			_add_score(pts, pos + Vector2(0.0, -14.0), "+%d SMASH!" % pts, Color(0.45, 0.98, 1.0))
			snowballs.remove_at(i)
			i -= 1
			continue

		# Jump-over bonus check!
		if kind == "turbo":
			_check_jump_over(sb, sx, sy, 200, "+200 TURBO JUMP!")
		else:
			_check_jump_over(sb, sx, sy, 100, "+100 JUMP!")

		# Player hit check
		if invuln_t <= 0.0 and p_center.distance_to(pos) < r + 9.0:
			_kill_player()
			return

		i -= 1

func _roll_vel_for_plat(plat_idx: int, kind: String, prev_vx: float, spd_m: float) -> float:
	var spd: float = (212.0 if kind == "turbo" else 152.0) * spd_m
	if plat_idx >= 0 and plat_idx < platforms.size():
		var p: Dictionary = platforms[plat_idx]
		var dy: float = float(p["y2"]) - float(p["y1"])
		if dy > 2.0:
			return spd
		elif dy < -2.0:
			return -spd
	# Flat platform: roll toward player or continue direction
	if absf(prev_vx) > 20.0:
		return spd if prev_vx > 0.0 else -spd
	return spd if px >= 480.0 else -spd

func _step_wisps(dt: float) -> void:
	if target_wisps > 0 and wisps.size() < target_wisps:
		wisp_respawn_t -= dt
		if wisp_respawn_t <= 0.0:
			wisp_respawn_t = 3.2
			var spawn_plats: Array[int] = [4, 6, 9, 11]
			var pi: int = spawn_plats[_rng.randi_range(0, spawn_plats.size() - 1)]
			if pi < platforms.size():
				var p: Dictionary = platforms[pi]
				var mx: float = (float(p["x1"]) + float(p["x2"])) * 0.5
				_spawn_wisp(mx, pi, 1 if _rng.randf() < 0.5 else -1)

	var p_center := Vector2(px, py - 15.0)
	var i: int = wisps.size() - 1
	while i >= 0:
		var w: Dictionary = wisps[i]
		var wx: float = float(w["x"])
		var wy: float = float(w["y"])
		w["ladder_cd"] = maxf(0.0, float(w["ladder_cd"]) - dt)

		if bool(w["climbing"]):
			var cdir: int = int(w["climb_dir"])
			wy += float(cdir) * 86.0 * _speed_mult() * dt
			var target_y: float = float(w["climb_target_y"])
			if (cdir < 0 and wy <= target_y) or (cdir > 0 and wy >= target_y):
				wy = target_y
				w["climbing"] = false
				w["ladder_cd"] = 1.6
				var np: int = _find_platform_under(wx, wy + 16.0)
				if np >= 0:
					w["plat_idx"] = np
				w["dir"] = 1 if px > wx else -1
		else:
			var pi: int = int(w["plat_idx"])
			if pi >= 0 and pi < platforms.size():
				var p: Dictionary = platforms[pi]
				var dir: int = int(w["dir"])
				wx += float(dir) * float(w["spd"]) * dt
				if wx < float(p["x1"]) + 14.0:
					wx = float(p["x1"]) + 14.0
					w["dir"] = 1
				elif wx > float(p["x2"]) - 14.0:
					wx = float(p["x2"]) - 14.0
					w["dir"] = -1
				wy = _plat_y(p, wx) - 16.0
				# Consider climbing a ladder toward Pengy
				if float(w["ladder_cd"]) <= 0.0:
					for lad in ladders:
						var lx: float = float(lad["x"])
						var top_y: float = float(lad["top_y"])
						var bot_y: float = float(lad["bot_y"])
						if absf(wx - lx) < 6.0:
							if absf((wy + 16.0) - bot_y) < 10.0 and top_y > 160.0 and py < wy - 20.0 and _rng.randf() < 0.45:
								w["climbing"] = true
								w["climb_dir"] = -1
								w["climb_target_y"] = top_y - 16.0
								wx = lx
								break
							elif absf((wy + 16.0) - top_y) < 10.0 and py > wy + 20.0 and _rng.randf() < 0.45:
								w["climbing"] = true
								w["climb_dir"] = 1
								w["climb_target_y"] = bot_y - 16.0
								wx = lx
								break
		w["x"] = wx
		w["y"] = wy
		var bob_y: float = wy + sin(elapsed * 6.5 + float(w["phase"])) * 4.5
		var pos := Vector2(wx, bob_y)

		if _hammer_hit_check(pos, 12.0):
			hammer_combo += 1
			var pts: int = 300 + mini(300, (hammer_combo - 1) * 100)
			shake = 6.0
			sfx.play_explosion()
			_burst(pos, Color(0.32, 0.96, 1.0), 18, 220.0)
			_add_score(pts, pos + Vector2(0.0, -14.0), "+%d SMASH!" % pts, Color(0.45, 0.98, 1.0))
			wisps.remove_at(i)
			i -= 1
			continue

		_check_jump_over(w, wx, bob_y, 100, "+100 JUMP!")

		if invuln_t <= 0.0 and p_center.distance_to(pos) < 19.0:
			_kill_player()
			return

		i -= 1

func _step_icicles(dt: float) -> void:
	var spd_m: float = _speed_mult()
	var p_center := Vector2(px, py - 15.0)
	for ic in icicles:
		var st: String = str(ic["state"])
		var ix: float = float(ic["x"])
		var iy: float = float(ic["y"])
		var ilen: float = float(ic["len"])

		if st == "hang":
			var t: float = float(ic["timer"]) - dt
			# Trigger faster when Pengy passes below!
			if absf(px - ix) < 56.0 and py > iy and py - iy < 220.0:
				t -= dt * 2.2
			if t <= 0.0:
				ic["state"] = "warn"
				ic["timer"] = 0.95 / minf(1.3, spd_m)
				sfx.play_click(1.65)
			else:
				ic["timer"] = t
		elif st == "warn":
			var t: float = float(ic["timer"]) - dt
			ic["shake_x"] = sin(elapsed * 58.0) * 3.0
			if _rng.randf() < dt * 8.0:
				particles.append({
					"pos": Vector2(ix + _rng.randf_range(-4.0, 4.0), iy + ilen),
					"vel": Vector2(0.0, 35.0),
					"col": Color(0.68, 0.96, 1.0),
					"r": 1.8,
					"life": 0.30,
					"max_life": 0.30,
					"grav": 260.0,
				})
			if t <= 0.0:
				ic["state"] = "fall"
				ic["shake_x"] = 0.0
				ic["vy"] = 60.0
			else:
				ic["timer"] = t
		elif st == "fall":
			var ivy: float = minf(560.0, float(ic["vy"]) + 760.0 * dt)
			iy += ivy * dt
			ic["vy"] = ivy
			ic["y"] = iy
			var tip_pos := Vector2(ix, iy + ilen * 0.55)
			if _hammer_hit_check(tip_pos, 12.0):
				sfx.play_hit()
				_burst(tip_pos, Color(0.65, 0.96, 1.0), 14, 210.0)
				_add_score(300, tip_pos, "+300 SHATTER!", Color(0.50, 0.98, 1.0))
				ic["state"] = "regrow"
				ic["timer"] = 2.6
				ic["grow"] = 0.0
				ic["y"] = float(ic["base_y"])
				continue
			if invuln_t <= 0.0 and absf(p_center.x - ix) < 13.0 and absf(p_center.y - tip_pos.y) < 19.0:
				_kill_player()
				return
			if iy + ilen >= ARENA_B:
				_burst(Vector2(ix, ARENA_B), Color(0.70, 0.95, 1.0), 10, 145.0)
				sfx.play_click(0.85)
				ic["state"] = "regrow"
				ic["timer"] = _rng.randf_range(2.2, 3.6) / spd_m
				ic["grow"] = 0.0
				ic["y"] = float(ic["base_y"])
		else: # regrow
			var g: float = minf(1.0, float(ic["grow"]) + dt * 0.55)
			ic["grow"] = g
			var t: float = float(ic["timer"]) - dt
			ic["timer"] = t
			if t <= 0.0 and g >= 1.0:
				ic["state"] = "hang"
				ic["timer"] = _rng.randf_range(1.6, 3.8) / spd_m

func _kill_player() -> void:
	if state != State.PLAYING:
		return
	state = State.DYING
	death_t = 1.15
	vy = -260.0
	vx = 0.0
	on_ladder = false
	hammer_t = 0.0
	shake = 10.0
	flash_col = Color(1.0, 0.34, 0.40)
	flash_alpha = 0.30
	sfx.play_hit()
	_burst(Vector2(px, py - 15.0), Color(0.92, 0.98, 1.0), 20, 220.0)
	_burst(Vector2(px, py - 15.0), Color(1.0, 0.38, 0.42), 10, 180.0)

func _trigger_stage_clear() -> void:
	state = State.STAGE_CLEAR
	stage_clear_t = 2.6
	vx = 0.0
	vy = 0.0
	on_ladder = false
	hammer_t = 0.0
	snowballs.clear()
	wisps.clear()
	if not yeti.is_empty():
		yeti["stun_t"] = 4.0
	sfx.play_win()
	flash_col = Color(0.35, 0.98, 0.86)
	flash_alpha = 0.24
	_add_score(stage_bonus, summit_pos + Vector2(0.0, -54.0), "SUMMIT BONUS +%d!" % stage_bonus, Color(0.45, 1.0, 0.78))
	_burst(summit_pos + Vector2(0.0, -24.0), Color(1.0, 0.88, 0.32), 26, 240.0)

# ==============================================================================
# PROCEDURAL 2D RENDERING
# ==============================================================================

func _viewport_origin() -> Vector2:
	var vp: Vector2 = get_viewport_rect().size
	return Vector2((vp.x - FIELD_W) * 0.5, (vp.y - FIELD_H) * 0.5)

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var origin: Vector2 = _viewport_origin()
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var base: Vector2 = origin + sh

	# 1. Full-viewport deep polar night sky
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.020, 0.042, 0.095))
	# Subtle horizon gradient band
	draw_rect(Rect2(0.0, vp.y * 0.55, vp.x, vp.y * 0.45), Color(0.032, 0.072, 0.148, 0.55))

	# Full-width animated Aurora Borealis ribbons
	for a in 3:
		var pts := PackedVector2Array()
		var segs: int = 22
		for i in segs:
			var fx: float = float(i) / float(segs - 1) * vp.x
			var fy: float = base.y + 72.0 + float(a) * 52.0 + sin(float(i) * 0.45 + elapsed * (0.65 + float(a) * 0.28) + float(a) * 1.4) * 24.0
			pts.append(Vector2(fx, fy))
		var acol := Color(0.18, 0.92, 0.72, 0.08) if a == 0 else (Color(0.32, 0.68, 1.0, 0.07) if a == 1 else Color(0.62, 0.42, 0.98, 0.055))
		draw_polyline(pts, acol, 28.0 - float(a) * 4.0)

	# Distant arctic mountain range silhouettes across viewport
	var m_base_y: float = base.y + ARENA_B
	var mt1 := PackedVector2Array([
		Vector2(0.0, m_base_y),
		Vector2(vp.x * 0.14, m_base_y - 170.0),
		Vector2(vp.x * 0.28, m_base_y - 75.0),
		Vector2(vp.x * 0.44, m_base_y - 210.0),
		Vector2(vp.x * 0.60, m_base_y - 95.0),
		Vector2(vp.x * 0.78, m_base_y - 190.0),
		Vector2(vp.x * 0.92, m_base_y - 110.0),
		Vector2(vp.x, m_base_y - 140.0),
		Vector2(vp.x, vp.y),
		Vector2(0.0, vp.y),
	])
	draw_colored_polygon(mt1, Color(0.032, 0.068, 0.138, 0.75))

	# Twinkling stars & falling snow
	for st in stars:
		var tw: float = 0.35 + 0.45 * (0.5 + 0.5 * sin(elapsed * 2.2 + float(st["phase"])))
		draw_circle(base + Vector2(float(st["x"]), float(st["y"])), float(st["r"]), Color(0.84, 0.95, 1.0, tw))
	for sn in snow_bg:
		draw_circle(base + Vector2(float(sn["x"]), float(sn["y"])), float(sn["r"]), Color(0.86, 0.96, 1.0, 0.34))

	# 2. Arena frame
	var arena_rect := Rect2(base.x + ARENA_L, base.y + ARENA_T, ARENA_R - ARENA_L, ARENA_B - ARENA_T)
	draw_rect(arena_rect, Color(0.026, 0.056, 0.120, 0.72))
	draw_rect(arena_rect, Color(0.32, 0.74, 0.96, 0.55), false, 2.0)

	# 3. Platforms (cyan ice-girders)
	for p in platforms:
		_draw_platform(base, p)

	# 4. Frosty ice ladders
	for lad in ladders:
		_draw_ladder(base, lad)

	# 5. Summit glowing igloo & cheering baby penguin chick
	_draw_summit_igloo(base)
	_draw_baby_chick(base)

	# 6. Collectibles (Ice Pick Hammers & Golden Fish)
	for hm in hammers:
		if not bool(hm["taken"]):
			_draw_hammer_pickup(base, hm)
	for f in fishes:
		if not bool(f["taken"]):
			_draw_golden_fish(base, f)

	# 7. Frost Yeti
	_draw_yeti(base)

	# 8. Hazards: Icicles, Wisps, Snowballs
	for ic in icicles:
		_draw_icicle(base, ic)
	for w in wisps:
		_draw_wisp(base, w)
	for sb in snowballs:
		_draw_snowball(base, sb)

	# 9. Animated Pengy
	_draw_pengy(base)

	# 10. Particles & Floating score popups
	for pt in particles:
		var a: float = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		var c: Color = pt["col"]
		c.a = a
		var ppos: Vector2 = pt["pos"]
		draw_circle(base + ppos, float(pt["r"]) * (0.4 + 0.6 * a), c)

	for pop in popups:
		var a: float = clampf(float(pop["life"]) / float(pop["max_life"]), 0.0, 1.0)
		var c: Color = pop["col"]
		c.a = a
		var ppos: Vector2 = pop["pos"]
		var txt: String = str(pop["text"])
		draw_string(_font, base + ppos + Vector2(-float(txt.length()) * 4.2 + 1.0, 1.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.0, 0.0, 0.0, a * 0.75))
		draw_string(_font, base + ppos + Vector2(-float(txt.length()) * 4.2, 0.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, c)

	# Screen flash
	if flash_alpha > 0.01:
		var fc := flash_col
		fc.a = flash_alpha
		draw_rect(arena_rect, fc)

	# 11. HUD & bottom control bar (anchored to unshaken origin)
	_draw_hud(origin)

	# 12. Overlays (Title / Pause / Stage Clear / Game Over)
	if state == State.READY:
		_draw_title_overlay(origin)
	elif state == State.PAUSED:
		_draw_modal(origin, "PAUSED", "Press P or Esc to resume climbing", "R: Restart   ·   M: Mute   ·   F11: Fullscreen")
	elif state == State.STAGE_CLEAR:
		var next_name: String = STAGE_NAMES[stage % STAGE_NAMES.size()]
		_draw_banner(origin, "SUMMIT REACHED!", "Stage Bonus +%d  ·  Next: %s" % [stage_bonus, next_name], Color(0.38, 1.0, 0.80))
	elif state == State.OVER:
		var best_tag: String = "NEW HIGH SCORE!" if score > 0 and score >= best else "BEST: %d" % best
		_draw_modal(origin, "GAME OVER", "FINAL SCORE: %d   ·   STAGE %d   ·   %s" % [score, stage, best_tag], "Press SPACE or R to climb again")

	if remix_timer > 0.0:
		var ra: float = clampf(remix_timer, 0.0, 1.0)
		draw_rect(Rect2(origin.x + 170.0, origin.y + 62.0, 620.0, 30.0), Color(0.06, 0.16, 0.30, 0.92 * ra))
		draw_string(_font, Vector2(origin.x + 186.0, origin.y + 82.0), remix_notice, HORIZONTAL_ALIGNMENT_LEFT, 590, 13, Color(0.65, 0.95, 1.0, ra))

func _draw_platform(base: Vector2, p: Dictionary) -> void:
	var x1: float = float(p["x1"])
	var y1: float = float(p["y1"])
	var x2: float = float(p["x2"])
	var y2: float = float(p["y2"])
	var h: float = 12.0
	var kind: String = str(p["kind"])

	var body_col := Color(0.14, 0.56, 0.82)
	var cap_col := Color(0.76, 0.96, 1.0)
	var truss_col := Color(0.05, 0.22, 0.40)
	if kind == "moving":
		body_col = Color(0.24, 0.72, 0.88)
		cap_col = Color(0.92, 0.99, 1.0)
		truss_col = Color(0.09, 0.32, 0.50)
	elif kind == "summit":
		body_col = Color(0.22, 0.68, 0.88)
		cap_col = Color(0.95, 0.99, 1.0)
		truss_col = Color(0.08, 0.30, 0.48)

	var poly := PackedVector2Array([
		base + Vector2(x1, y1),
		base + Vector2(x2, y2),
		base + Vector2(x2, y2 + h),
		base + Vector2(x1, y1 + h),
	])
	draw_colored_polygon(poly, body_col)

	# Diagonal girder truss lattice
	var length: float = x2 - x1
	var steps: int = maxi(2, int(length / 18.0))
	var truss_pts := PackedVector2Array()
	for i in steps + 1:
		var t: float = float(i) / float(steps)
		var gx: float = lerpf(x1, x2, t)
		var gy: float = lerpf(y1, y2, t) + (h - 2.0 if i % 2 == 0 else 2.5)
		truss_pts.append(base + Vector2(gx, gy))
	draw_polyline(truss_pts, truss_col, 2.0)

	# Bottom rim & bright snowy ice top cap
	draw_line(base + Vector2(x1, y1 + h), base + Vector2(x2, y2 + h), Color(0.07, 0.28, 0.48), 2.0)
	draw_line(base + Vector2(x1, y1 + 1.5), base + Vector2(x2, y2 + 1.5), cap_col, 3.2)

	# Glowing chevron lights on moving elevators
	if kind == "moving":
		var mx: float = (x1 + x2) * 0.5
		var my: float = (y1 + y2) * 0.5 + h * 0.5
		draw_circle(base + Vector2(mx - 12.0, my), 2.4, Color(1.0, 0.88, 0.34))
		draw_circle(base + Vector2(mx + 12.0, my), 2.4, Color(1.0, 0.88, 0.34))

func _draw_ladder(base: Vector2, lad: Dictionary) -> void:
	var lx: float = float(lad["x"])
	var top_y: float = float(lad["top_y"])
	var bot_y: float = float(lad["bot_y"])
	var half: float = 11.0
	var rail_col := Color(0.46, 0.88, 1.0, 0.92)
	var rung_col := Color(0.86, 0.98, 1.0, 0.95)
	draw_line(base + Vector2(lx - half, top_y), base + Vector2(lx - half, bot_y), rail_col, 3.2)
	draw_line(base + Vector2(lx + half, top_y), base + Vector2(lx + half, bot_y), rail_col, 3.2)
	var y: float = top_y + 10.0
	while y < bot_y - 4.0:
		draw_line(base + Vector2(lx - half + 1.0, y), base + Vector2(lx + half - 1.0, y), rung_col, 2.4)
		y += 13.0

func _draw_summit_igloo(base: Vector2) -> void:
	var ix: float = summit_pos.x - 24.0
	var iy: float = summit_pos.y
	# Warm glow halo behind igloo
	var pulse: float = 0.22 + 0.08 * sin(elapsed * 3.5)
	draw_circle(base + Vector2(ix, iy - 16.0), 42.0, Color(1.0, 0.86, 0.36, pulse))
	# Dome silhouette (semi-circle polygon)
	var dome := PackedVector2Array()
	var r: float = 34.0
	for i in 17:
		var ang: float = PI + float(i) / 16.0 * PI
		dome.append(base + Vector2(ix + cos(ang) * r, iy + sin(ang) * (r * 0.92)))
	draw_colored_polygon(dome, Color(0.80, 0.95, 1.0))
	# Highlight inner dome
	var dome_hi := PackedVector2Array()
	for i in 15:
		var ang: float = PI + float(i) / 14.0 * PI
		dome_hi.append(base + Vector2(ix - 2.0 + cos(ang) * (r - 5.0), iy + sin(ang) * ((r - 5.0) * 0.88)))
	draw_colored_polygon(dome_hi, Color(0.94, 0.99, 1.0))
	# Ice brick horizontal seam lines
	draw_line(base + Vector2(ix - 31.0, iy - 11.0), base + Vector2(ix + 31.0, iy - 11.0), Color(0.45, 0.80, 0.96, 0.65), 1.6)
	draw_line(base + Vector2(ix - 22.0, iy - 21.0), base + Vector2(ix + 22.0, iy - 21.0), Color(0.45, 0.80, 0.96, 0.65), 1.6)
	# Warm glowing doorway
	var door := PackedVector2Array()
	for i in 11:
		var ang: float = PI + float(i) / 10.0 * PI
		door.append(base + Vector2(ix + cos(ang) * 11.0, iy + sin(ang) * 15.0))
	draw_colored_polygon(door, Color(1.0, 0.78, 0.24))
	var door_in := PackedVector2Array()
	for i in 11:
		var ang: float = PI + float(i) / 10.0 * PI
		door_in.append(base + Vector2(ix + cos(ang) * 7.5, iy + sin(ang) * 11.5))
	draw_colored_polygon(door_in, Color(1.0, 0.96, 0.70))

func _draw_baby_chick(base: Vector2) -> void:
	var hop: float = absf(sin(chick_hop_t * (8.5 if state == State.STAGE_CLEAR else 4.8))) * (12.0 if state == State.STAGE_CLEAR else 5.0)
	var cx: float = summit_pos.x + 30.0
	var cy: float = summit_pos.y - hop
	# Tiny fuzzy gray-blue penguin chick
	draw_circle(base + Vector2(cx, cy - 9.0), 8.5, Color(0.56, 0.72, 0.88))
	draw_circle(base + Vector2(cx, cy - 8.0), 5.6, Color(0.95, 0.98, 1.0))
	# Waving little flippers
	var wave: float = sin(elapsed * 14.0) * 5.0
	draw_line(base + Vector2(cx - 7.0, cy - 10.0), base + Vector2(cx - 13.0, cy - 14.0 + wave), Color(0.45, 0.62, 0.80), 3.0)
	draw_line(base + Vector2(cx + 7.0, cy - 10.0), base + Vector2(cx + 13.0, cy - 14.0 - wave), Color(0.45, 0.62, 0.80), 3.0)
	# Eyes & tiny orange beak
	draw_circle(base + Vector2(cx - 3.0, cy - 11.0), 1.4, Color(0.06, 0.10, 0.18))
	draw_circle(base + Vector2(cx + 3.0, cy - 11.0), 1.4, Color(0.06, 0.10, 0.18))
	var beak := PackedVector2Array([
		base + Vector2(cx - 2.5, cy - 8.5),
		base + Vector2(cx + 2.5, cy - 8.5),
		base + Vector2(cx, cy - 5.5),
	])
	draw_colored_polygon(beak, Color(1.0, 0.62, 0.16))
	# Feet
	draw_circle(base + Vector2(cx - 3.5, cy - 1.5), 2.2, Color(1.0, 0.62, 0.16))
	draw_circle(base + Vector2(cx + 3.5, cy - 1.5), 2.2, Color(1.0, 0.62, 0.16))
	# Floating speech/heart cue
	if state == State.STAGE_CLEAR:
		var hy: float = cy - 26.0 - fmod(elapsed * 22.0, 14.0)
		draw_circle(base + Vector2(cx - 3.0, hy), 3.6, Color(1.0, 0.38, 0.56))
		draw_circle(base + Vector2(cx + 3.0, hy), 3.6, Color(1.0, 0.38, 0.56))
		draw_colored_polygon(PackedVector2Array([
			base + Vector2(cx - 6.4, hy + 1.0),
			base + Vector2(cx + 6.4, hy + 1.0),
			base + Vector2(cx, hy + 8.5),
		]), Color(1.0, 0.38, 0.56))
	elif sin(elapsed * 2.4) > 0.35:
		draw_string(_font, base + Vector2(cx - 14.0, cy - 24.0), "PEEP!", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.94, 0.55, 0.9))

func _draw_hammer_pickup(base: Vector2, hm: Dictionary) -> void:
	var bob: float = sin(elapsed * 4.5 + float(hm["phase"])) * 4.0
	var pos: Vector2 = base + Vector2(float(hm["x"]), float(hm["y"]) + bob)
	var pulse: float = 0.25 + 0.12 * sin(elapsed * 7.0)
	draw_circle(pos, 18.0, Color(1.0, 0.86, 0.24, pulse))
	# Wooden handle
	draw_line(pos + Vector2(-8.0, 10.0), pos + Vector2(6.0, -6.0), Color(0.76, 0.46, 0.22), 4.0)
	# Golden glowing mallet head + icy pick tip
	var head := PackedVector2Array([
		pos + Vector2(-4.0, -13.0),
		pos + Vector2(13.0, -2.0),
		pos + Vector2(8.0, 5.0),
		pos + Vector2(-9.0, -6.0),
	])
	draw_colored_polygon(head, Color(1.0, 0.84, 0.22))
	draw_polyline(head, Color(1.0, 0.98, 0.78), 1.6)
	# Ice crystal pick spike
	draw_colored_polygon(PackedVector2Array([
		pos + Vector2(10.0, -4.0),
		pos + Vector2(18.0, 2.0),
		pos + Vector2(8.0, 3.0),
	]), Color(0.55, 0.96, 1.0))

func _draw_golden_fish(base: Vector2, f: Dictionary) -> void:
	var bob: float = sin(elapsed * 5.0 + float(f["phase"])) * 3.5
	var pos: Vector2 = base + Vector2(float(f["x"]), float(f["y"]) + bob)
	draw_circle(pos, 13.0, Color(1.0, 0.84, 0.24, 0.18))
	# Tail fin
	draw_colored_polygon(PackedVector2Array([
		pos + Vector2(-7.0, 0.0),
		pos + Vector2(-13.0, -5.5),
		pos + Vector2(-13.0, 5.5),
	]), Color(1.0, 0.72, 0.16))
	# Fish body
	draw_colored_polygon(PackedVector2Array([
		pos + Vector2(-8.0, 0.0),
		pos + Vector2(-1.0, -6.5),
		pos + Vector2(8.0, -3.0),
		pos + Vector2(11.0, 0.0),
		pos + Vector2(8.0, 3.5),
		pos + Vector2(-1.0, 6.5),
	]), Color(1.0, 0.86, 0.24))
	# Specular glint & eye
	draw_circle(pos + Vector2(5.5, -1.5), 1.4, Color(0.10, 0.14, 0.22))
	draw_line(pos + Vector2(-3.0, -3.0), pos + Vector2(3.0, -3.5), Color(1.0, 0.98, 0.80), 1.5)

func _draw_yeti(base: Vector2) -> void:
	if yeti.is_empty() or not bool(yeti["active"]):
		return
	var is_boss: bool = bool(yeti["boss"])
	var sc: float = 1.24 if is_boss else 0.96
	var yx: float = float(yeti["x"])
	var yy: float = float(yeti["y"])
	var face: float = float(int(yeti["facing"]))
	var st: String = str(yeti["state"])
	var stun_t: float = float(yeti["stun_t"])
	var breathe: float = sin(elapsed * 4.2) * 2.0 * sc
	var pos: Vector2 = base + Vector2(yx, yy)

	# Shaggy legs
	draw_circle(pos + Vector2(-11.0 * sc, -7.0 * sc), 8.0 * sc, Color(0.62, 0.82, 0.96))
	draw_circle(pos + Vector2(11.0 * sc, -7.0 * sc), 8.0 * sc, Color(0.62, 0.82, 0.96))
	# Broad shaggy torso
	draw_circle(pos + Vector2(0.0, -24.0 * sc + breathe * 0.5), 21.0 * sc, Color(0.76, 0.91, 1.0))
	draw_circle(pos + Vector2(0.0, -21.0 * sc + breathe * 0.5), 14.0 * sc, Color(0.56, 0.78, 0.95))
	# Arms (raise during windup, swing forward on throw, beat chest on idle!)
	var arm_up: float = -16.0 * sc if st == "windup" else (sin(elapsed * 7.5) * 4.0 * sc)
	var arm_fwd: float = face * 10.0 * sc if st == "throw" else 0.0
	draw_line(pos + Vector2(-18.0 * sc, -28.0 * sc), pos + Vector2(-26.0 * sc + arm_fwd, -16.0 * sc + arm_up), Color(0.72, 0.89, 1.0), 8.5 * sc)
	draw_line(pos + Vector2(18.0 * sc, -28.0 * sc), pos + Vector2(26.0 * sc + arm_fwd, -16.0 * sc + arm_up), Color(0.72, 0.89, 1.0), 8.5 * sc)
	# Holding snowball overhead during windup!
	if st == "windup" and stun_t <= 0.0:
		var hold_col := Color(0.45, 0.92, 1.0) if (is_boss and (int(yeti["throws"]) + 1) % 3 == 0) else Color(0.94, 0.99, 1.0)
		draw_circle(pos + Vector2(face * 8.0 * sc, -50.0 * sc), 10.5 * sc, hold_col)

	# Head & icy horns
	var head_p: Vector2 = pos + Vector2(0.0, -42.0 * sc + breathe)
	draw_colored_polygon(PackedVector2Array([
		head_p + Vector2(-12.0 * sc, -6.0 * sc),
		head_p + Vector2(-19.0 * sc, -18.0 * sc),
		head_p + Vector2(-5.0 * sc, -11.0 * sc),
	]), Color(0.36, 0.82, 1.0))
	draw_colored_polygon(PackedVector2Array([
		head_p + Vector2(12.0 * sc, -6.0 * sc),
		head_p + Vector2(19.0 * sc, -18.0 * sc),
		head_p + Vector2(5.0 * sc, -11.0 * sc),
	]), Color(0.36, 0.82, 1.0))
	draw_circle(head_p, 13.5 * sc, Color(0.84, 0.95, 1.0))
	# Face mask
	draw_circle(head_p + Vector2(face * 2.0, 1.0), 9.5 * sc, Color(0.30, 0.48, 0.68))

	# Expressive eyes & grumpy eyebrows
	var eye_col := Color(1.0, 0.86, 0.22) if is_boss else Color(0.46, 0.96, 1.0)
	if stun_t > 0.0:
		# Dizzy X eyes & orbiting stars
		for ex in [-4.0, 4.0]:
			var ep: Vector2 = head_p + Vector2(ex * sc + face * 2.0, -2.0 * sc)
			draw_line(ep + Vector2(-2.5, -2.5), ep + Vector2(2.5, 2.5), Color(1.0, 0.94, 0.50), 1.8)
			draw_line(ep + Vector2(-2.5, 2.5), ep + Vector2(2.5, -2.5), Color(1.0, 0.94, 0.50), 1.8)
		for k in 3:
			var ang: float = elapsed * 5.0 + float(k) * TAU / 3.0
			draw_circle(head_p + Vector2(cos(ang) * 16.0 * sc, -16.0 * sc + sin(ang) * 4.5), 3.0, Color(1.0, 0.90, 0.28))
	else:
		draw_circle(head_p + Vector2((-4.2 + face * 1.5) * sc, -2.0 * sc), 2.5 * sc, eye_col)
		draw_circle(head_p + Vector2((4.2 + face * 1.5) * sc, -2.0 * sc), 2.5 * sc, eye_col)
		# Angry V-eyebrows
		draw_line(head_p + Vector2(-8.0 * sc, -6.5 * sc), head_p + Vector2(-1.0 * sc, -4.0 * sc), Color(0.12, 0.22, 0.36), 2.5)
		draw_line(head_p + Vector2(8.0 * sc, -6.5 * sc), head_p + Vector2(1.0 * sc, -4.0 * sc), Color(0.12, 0.22, 0.36), 2.5)
		# Fang grin
		draw_line(head_p + Vector2(-5.0 * sc, 4.5 * sc), head_p + Vector2(5.0 * sc, 4.5 * sc), Color(0.10, 0.18, 0.30), 2.4)
		draw_circle(head_p + Vector2(-3.0 * sc, 5.2 * sc), 1.5 * sc, Color(1.0, 1.0, 1.0))
		draw_circle(head_p + Vector2(3.0 * sc, 5.2 * sc), 1.5 * sc, Color(1.0, 1.0, 1.0))

func _draw_snowball(base: Vector2, sb: Dictionary) -> void:
	var kind: String = str(sb["kind"])
	var pos: Vector2 = base + Vector2(float(sb["x"]), float(sb["y"]))
	var r: float = float(sb["r"])
	var rot: float = float(sb["rot"])
	var sq: float = float(sb["squash"])

	# Trail for turbo & bouncy snowballs
	var trail: Array = sb["trail"]
	for ti in trail.size():
		var tp: Vector2 = trail[ti]
		var frac: float = float(ti + 1) / float(maxi(1, trail.size()))
		var tcol := Color(0.26, 0.86, 1.0, frac * 0.38) if kind == "turbo" else Color(0.75, 0.95, 1.0, frac * 0.22)
		draw_circle(base + tp, r * (0.35 + 0.55 * frac), tcol)

	# Outer body
	if kind == "turbo":
		draw_circle(pos, r + 4.0, Color(0.24, 0.84, 1.0, 0.28))
		draw_circle(pos, r, Color(0.28, 0.84, 1.0))
		draw_circle(pos + Vector2(-2.0, -2.0), r * 0.76, Color(0.76, 0.97, 1.0))
	elif kind == "bouncy":
		var rx: float = r * (1.0 + sq * 0.5)
		var ry: float = r * (1.0 - sq * 0.4)
		var poly := PackedVector2Array()
		for k in 14:
			var a: float = float(k) / 14.0 * TAU
			poly.append(pos + Vector2(cos(a) * rx, sin(a) * ry))
		draw_colored_polygon(poly, Color(0.78, 0.96, 1.0))
		draw_circle(pos + Vector2(-1.5, -1.5), r * 0.65, Color(0.95, 1.0, 1.0))
	else:
		draw_circle(pos, r, Color(0.72, 0.90, 0.98))
		draw_circle(pos + Vector2(-1.8, -1.8), r * 0.82, Color(0.94, 0.99, 1.0))

	# Rotating spin lines so player sees lively rolling motion!
	var spin_col := Color(0.08, 0.46, 0.78) if kind == "turbo" else Color(0.36, 0.68, 0.88)
	for k in 2:
		var a0: float = rot + float(k) * PI
		var p1: Vector2 = pos + Vector2(cos(a0), sin(a0)) * (r * 0.25)
		var p2: Vector2 = pos + Vector2(cos(a0 + 0.95), sin(a0 + 0.95)) * (r * 0.76)
		draw_line(p1, p2, spin_col, 2.0)

func _draw_wisp(base: Vector2, w: Dictionary) -> void:
	var bob_y: float = float(w["y"]) + sin(elapsed * 6.5 + float(w["phase"])) * 4.5
	var pos: Vector2 = base + Vector2(float(w["x"]), bob_y)
	# Outer frost aura
	draw_circle(pos, 16.0, Color(0.24, 0.92, 1.0, 0.22))
	# Flame teardrop silhouette
	var sway: float = sin(elapsed * 12.0 + float(w["phase"])) * 3.0
	var flame := PackedVector2Array([
		pos + Vector2(sway, -16.0),
		pos + Vector2(10.0, -2.0),
		pos + Vector2(8.0, 9.0),
		pos + Vector2(0.0, 12.0),
		pos + Vector2(-8.0, 9.0),
		pos + Vector2(-10.0, -2.0),
	])
	draw_colored_polygon(flame, Color(0.24, 0.86, 1.0))
	draw_circle(pos + Vector2(0.0, 2.0), 6.5, Color(0.84, 0.99, 1.0))
	# Glowing eyes
	var dir: float = float(int(w["dir"]))
	draw_circle(pos + Vector2(-3.0 + dir * 2.0, 1.0), 1.8, Color(0.06, 0.16, 0.34))
	draw_circle(pos + Vector2(3.0 + dir * 2.0, 1.0), 1.8, Color(0.06, 0.16, 0.34))

func _draw_icicle(base: Vector2, ic: Dictionary) -> void:
	var st: String = str(ic["state"])
	var g: float = float(ic["grow"]) if st == "regrow" else 1.0
	if g <= 0.08:
		return
	var ix: float = float(ic["x"]) + float(ic["shake_x"])
	var iy: float = float(ic["y"])
	var ilen: float = float(ic["len"]) * g
	var w: float = 7.5 * g
	var pos: Vector2 = base + Vector2(ix, iy)
	var col := Color(0.56, 0.92, 1.0)
	if st == "warn":
		col = Color(0.95, 1.0, 1.0) if int(elapsed * 22.0) % 2 == 0 else Color(0.32, 0.94, 1.0)
		draw_circle(pos + Vector2(0.0, ilen * 0.5), 14.0, Color(0.45, 0.95, 1.0, 0.25))
	draw_colored_polygon(PackedVector2Array([
		pos + Vector2(-w, 0.0),
		pos + Vector2(w, 0.0),
		pos + Vector2(0.0, ilen),
	]), col)
	draw_line(pos + Vector2(-w * 0.35, 1.0), pos + Vector2(0.0, ilen * 0.85), Color(0.95, 1.0, 1.0, 0.85), 1.5)

func _draw_pengy(base: Vector2) -> void:
	if invuln_t > 0.0 and int(elapsed * 18.0) % 2 == 0 and state == State.PLAYING:
		return

	var pos: Vector2 = base + Vector2(px, py)
	var face: float = float(facing)

	if state == State.DYING:
		# Tumble spin
		var spin: float = (1.15 - death_t) * 12.0
		var c: Vector2 = pos + Vector2(0.0, -15.0)
		draw_circle(c, 11.5, Color(0.11, 0.22, 0.42))
		draw_circle(c + Vector2(cos(spin) * 3.0, sin(spin) * 3.0), 7.5, Color(0.94, 0.98, 1.0))
		draw_circle(c + Vector2(cos(spin + 1.2) * 8.0, sin(spin + 1.2) * 8.0), 3.0, Color(1.0, 0.58, 0.14))
		return

	if on_ladder:
		# Cute back-facing climbing pose with alternating flippers & feet!
		var step_l: float = sin(climb_phase) * 4.5
		var step_r: float = -step_l
		# Feet stepping on rungs
		draw_circle(pos + Vector2(-5.0, -3.0 + step_l), 3.5, Color(1.0, 0.56, 0.14))
		draw_circle(pos + Vector2(5.0, -3.0 + step_r), 3.5, Color(1.0, 0.56, 0.14))
		# Body back
		draw_circle(pos + Vector2(0.0, -15.0), 10.5, Color(0.10, 0.21, 0.40))
		draw_circle(pos + Vector2(0.0, -24.0), 8.2, Color(0.10, 0.21, 0.40))
		# Reaching flippers
		draw_line(pos + Vector2(-8.0, -17.0), pos + Vector2(-12.5, -24.0 + step_r), Color(0.16, 0.30, 0.54), 4.0)
		draw_line(pos + Vector2(8.0, -17.0), pos + Vector2(12.5, -24.0 + step_l), Color(0.16, 0.30, 0.54), 4.0)
		# Red scarf around neck + fluttering tail
		draw_rect(Rect2(pos.x - 8.5, pos.y - 20.5, 17.0, 4.0), Color(1.0, 0.28, 0.34))
		var tail_sw: float = sin(scarf_wave) * 3.0
		draw_line(pos + Vector2(2.0, -18.5), pos + Vector2(6.0 + tail_sw, -10.5), Color(1.0, 0.28, 0.34), 3.5)
		return

	# Waddling orange feet
	var waddle: float = sin(walk_phase) * 4.5 if (on_ground and absf(vx) > 12.0) else 0.0
	var jump_tuck: float = -3.0 if not on_ground else 0.0
	draw_circle(pos + Vector2(-4.5 + waddle, -2.5 + jump_tuck), 3.6, Color(1.0, 0.56, 0.14))
	draw_circle(pos + Vector2(4.5 - waddle, -2.5 + jump_tuck), 3.6, Color(1.0, 0.56, 0.14))

	# Fluttering red-orange arctic scarf trailing behind Pengy
	var s1: Vector2 = pos + Vector2(-face * 6.0, -18.5)
	var s2: Vector2 = pos + Vector2(-face * 15.0, -17.5 + sin(scarf_wave) * 3.0)
	var s3: Vector2 = pos + Vector2(-face * 22.0, -14.0 + cos(scarf_wave * 1.2) * 3.8)
	draw_line(s1, s2, Color(1.0, 0.28, 0.34), 4.2)
	draw_line(s2, s3, Color(1.0, 0.40, 0.30), 3.4)

	# Plump penguin torso & snow-white belly
	draw_circle(pos + Vector2(0.0, -14.5), 10.6, Color(0.10, 0.21, 0.40))
	draw_circle(pos + Vector2(face * 2.5, -13.5), 7.2, Color(0.95, 0.99, 1.0))

	# Head
	var head: Vector2 = pos + Vector2(0.0, -24.5)
	draw_circle(head, 8.6, Color(0.10, 0.21, 0.40))
	# Scarf collar
	draw_rect(Rect2(pos.x - 8.5, pos.y - 20.5, 17.0, 3.8), Color(1.0, 0.28, 0.34))

	# Expressive eye & orange beak
	draw_circle(head + Vector2(face * 3.4, -1.2), 2.4, Color(1.0, 1.0, 1.0))
	draw_circle(head + Vector2(face * 4.2, -1.2), 1.3, Color(0.05, 0.08, 0.16))
	draw_circle(head + Vector2(face * 1.2, 2.2), 1.5, Color(1.0, 0.55, 0.62, 0.55))
	draw_colored_polygon(PackedVector2Array([
		head + Vector2(face * 6.5, -1.5),
		head + Vector2(face * 13.5, 1.0),
		head + Vector2(face * 6.5, 3.5),
	]), Color(1.0, 0.58, 0.14))

	# Flipper
	var flip_ang: float = -5.0 if not on_ground else sin(walk_phase) * 3.0
	draw_line(pos + Vector2(-face * 3.0, -15.5), pos + Vector2(-face * 9.5, -10.5 + flip_ang), Color(0.16, 0.32, 0.56), 4.0)

	# Swinging Ice Pick Hammer!
	if hammer_t > 0.0:
		var blink_off: bool = hammer_t < 1.8 and int(elapsed * 16.0) % 2 == 0
		var swing: float = sin(hammer_phase) # -1 (overhead) to +1 (smashing forward!)
		var pivot: Vector2 = pos + Vector2(face * 5.0, -20.0)
		var ang: float = (-PI * 0.52 if face > 0.0 else -PI * 0.48) + face * (0.78 + swing * 0.78)
		var tip: Vector2 = pivot + Vector2(cos(ang), sin(ang)) * 28.0
		# Motion-blur swing arc
		var arc_col := Color(1.0, 0.88, 0.26, 0.32 if not blink_off else 0.14)
		draw_circle(pivot + Vector2(face * 18.0, -2.0), 16.0, arc_col)
		# Handle
		draw_line(pivot, tip, Color(0.76, 0.46, 0.22), 3.8)
		# Hammer head perpendicular to handle
		var perp := Vector2(-sin(ang), cos(ang))
		var hcol := Color(1.0, 0.86, 0.24) if not blink_off else Color(1.0, 0.98, 0.75)
		draw_line(tip - perp * 9.0, tip + perp * 9.0, hcol, 7.5)
		# Ice crystal pick spike on forward end
		draw_circle(tip + perp * (9.5 * face), 3.5, Color(0.55, 0.97, 1.0))

func _draw_hud(origin: Vector2) -> void:
	# Top translucent HUD bar
	draw_rect(Rect2(origin.x + ARENA_L, origin.y + 6.0, ARENA_R - ARENA_L, 40.0), Color(0.032, 0.072, 0.148, 0.90))
	draw_rect(Rect2(origin.x + ARENA_L, origin.y + 6.0, ARENA_R - ARENA_L, 40.0), Color(0.30, 0.72, 0.96, 0.48), false, 1.5)

	var y_lbl: float = origin.y + 21.0
	var y_val: float = origin.y + 40.0
	draw_string(_font, Vector2(origin.x + 56.0, y_lbl), "SCORE", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.56, 0.82, 0.98))
	draw_string(_font, Vector2(origin.x + 56.0, y_val), "%06d" % score, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(0.95, 0.99, 1.0))

	draw_string(_font, Vector2(origin.x + 178.0, y_lbl), "BEST", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.56, 0.82, 0.98))
	draw_string(_font, Vector2(origin.x + 178.0, y_val), "%06d" % best, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(1.0, 0.88, 0.36))

	var sname: String = STAGE_NAMES[_stage_kind()]
	var st_title: String = "STAGE %d · %s" % [stage, sname]
	draw_string(_font, Vector2(origin.x + 318.0, origin.y + 32.0), st_title, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.45, 0.95, 1.0))

	# Stage Bonus box
	draw_string(_font, Vector2(origin.x + 625.0, y_lbl), "BONUS", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.56, 0.82, 0.98))
	var bcol := Color(0.46, 1.0, 0.78) if stage_bonus > 1500 else Color(1.0, 0.62, 0.30)
	draw_string(_font, Vector2(origin.x + 625.0, y_val), "%04d" % stage_bonus, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, bcol)

	# Hammer meter (when active) or Lives mini-Pengy icons
	if hammer_t > 0.0:
		draw_string(_font, Vector2(origin.x + 712.0, y_lbl), "ICE HAMMER", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.88, 0.32))
		var frac: float = clampf(hammer_t / HAMMER_DUR, 0.0, 1.0)
		draw_rect(Rect2(origin.x + 712.0, origin.y + 26.0, 108.0, 12.0), Color(0.10, 0.18, 0.30))
		draw_rect(Rect2(origin.x + 712.0, origin.y + 26.0, 108.0 * frac, 12.0), Color(1.0, 0.84, 0.24))
		draw_rect(Rect2(origin.x + 712.0, origin.y + 26.0, 108.0, 12.0), Color(1.0, 0.96, 0.72), false, 1.2)
	else:
		draw_string(_font, Vector2(origin.x + 725.0, y_lbl), "LIVES", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.56, 0.82, 0.98))
		for li in mini(lives, 5):
			var lx: float = origin.x + 733.0 + float(li) * 20.0
			var ly: float = origin.y + 34.0
			draw_circle(Vector2(lx, ly), 6.5, Color(0.12, 0.26, 0.48))
			draw_circle(Vector2(lx + 1.5, ly + 0.5), 4.0, Color(0.95, 0.99, 1.0))
			draw_circle(Vector2(lx + 5.5, ly - 1.5), 1.8, Color(1.0, 0.58, 0.14))

	if sfx.muted:
		draw_string(_font, Vector2(origin.x + 855.0, origin.y + 32.0), "MUTED", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.54, 0.54))

	# Bottom control hint strip
	var hint: String = "ARROWS / WASD: Run & Climb   ·   SPACE / Z: Jump   ·   P: Pause   ·   R: Restart   ·   M: Mute   ·   F11: Fullscreen   ·   G: Remix"
	draw_string(_font, Vector2(origin.x + 56.0, origin.y + 648.0), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.56, 0.78, 0.94, 0.82))

func _draw_title_overlay(origin: Vector2) -> void:
	var card := Rect2(origin.x + 170.0, origin.y + 152.0, 620.0, 316.0)
	draw_rect(card, Color(0.025, 0.062, 0.135, 0.92))
	draw_rect(card, Color(0.38, 0.88, 1.0, 0.85), false, 2.4)

	draw_string(_font, Vector2(card.position.x + 20.0, origin.y + 210.0), "IGLOO CLIMBER", HORIZONTAL_ALIGNMENT_CENTER, 580, 40, Color(0.62, 0.96, 1.0))
	draw_string(_font, Vector2(card.position.x + 20.0, origin.y + 240.0), "Climb 4 glacial stages & rescue the summit penguin chick!", HORIZONTAL_ALIGNMENT_CENTER, 580, 15, Color(0.88, 0.96, 1.0))

	draw_string(_font, Vector2(origin.x + 212.0, origin.y + 280.0), "• Leap over rolling snowballs for +100 JUMP! (Turbo +200)", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.76, 0.92, 1.0))
	draw_string(_font, Vector2(origin.x + 212.0, origin.y + 306.0), "• Grab the glowing Ice Hammer to smash hazards & bonk the Yeti!", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1.0, 0.88, 0.36))
	draw_string(_font, Vector2(origin.x + 212.0, origin.y + 332.0), "• Collect Golden Fish (+250) & beat the Stage Bonus timer!", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.52, 0.98, 0.80))
	draw_string(_font, Vector2(card.position.x + 20.0, origin.y + 366.0), "Arrows / WASD: Run & Climb  ·  Space / Z: Jump  ·  Gamepad supported", HORIZONTAL_ALIGNMENT_CENTER, 580, 13, Color(0.62, 0.82, 0.96))

	var pulse: float = 0.65 + 0.35 * sin(elapsed * 5.0)
	draw_string(_font, Vector2(card.position.x + 20.0, origin.y + 422.0), "PRESS SPACE OR ENTER TO CLIMB", HORIZONTAL_ALIGNMENT_CENTER, 580, 19, Color(1.0, 0.94, 0.42, pulse))
	if best > 0:
		draw_string(_font, Vector2(card.position.x + 20.0, origin.y + 450.0), "HIGH SCORE: %d" % best, HORIZONTAL_ALIGNMENT_CENTER, 580, 14, Color(0.72, 0.90, 1.0))

func _draw_modal(origin: Vector2, title: String, sub1: String, sub2: String) -> void:
	var card := Rect2(origin.x + 210.0, origin.y + 225.0, 540.0, 175.0)
	draw_rect(card, Color(0.025, 0.060, 0.132, 0.93))
	draw_rect(card, Color(0.38, 0.88, 1.0, 0.85), false, 2.2)
	draw_string(_font, Vector2(origin.x + 230.0, origin.y + 286.0), title, HORIZONTAL_ALIGNMENT_CENTER, 500, 34, Color(0.66, 0.96, 1.0))
	draw_string(_font, Vector2(origin.x + 230.0, origin.y + 328.0), sub1, HORIZONTAL_ALIGNMENT_CENTER, 500, 15, Color(0.95, 0.98, 1.0))
	draw_string(_font, Vector2(origin.x + 230.0, origin.y + 364.0), sub2, HORIZONTAL_ALIGNMENT_CENTER, 500, 14, Color(1.0, 0.90, 0.40))

func _draw_banner(origin: Vector2, title: String, sub: String, col: Color) -> void:
	var card := Rect2(origin.x + 220.0, origin.y + 250.0, 520.0, 112.0)
	draw_rect(card, Color(0.025, 0.068, 0.140, 0.90))
	draw_rect(card, col, false, 2.4)
	draw_string(_font, Vector2(origin.x + 230.0, origin.y + 300.0), title, HORIZONTAL_ALIGNMENT_CENTER, 500, 30, col)
	draw_string(_font, Vector2(origin.x + 230.0, origin.y + 336.0), sub, HORIZONTAL_ALIGNMENT_CENTER, 500, 15, Color(0.95, 0.99, 1.0))
