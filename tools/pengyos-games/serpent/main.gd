extends Node2D
## Frost Serpent — Neon-Arctic Deluxe Snake & Tron Ice-Cycles (Godot 4.8)
## Three modes selectable on the title screen (keys 1 / 2 / 3 or click cards):
##   1. 1P Frost Serpent — Smooth glowing ice-serpent, Silver Fish, Golden Krill,
##      Cryo Slow, Aurora Magnet/2x Score, linked Warp Portals, and symmetric Ice-Pillar stages.
##   2. 1P vs AI Ice-Cycles — Neon Tron Light-Cycles vs a flood-fill-aware AI (Best of 5).
##   3. 2P Local Ice-Cycles — Local 2-player Light-Cycles (WASD + LShift vs Arrows + RShift).
## Hotkeys: P / Esc Pause · R / F2 Restart · M Mute · F11 Fullscreen · G Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "serpent"

enum Mode { SNAKE_1P, TRON_AI, TRON_2P }
enum State { TITLE, COUNTDOWN, PLAYING, PAUSED, ROUND_OVER, GAME_OVER }

# 1P Frost Serpent grid constants
const SNAKE_COLS := 30
const SNAKE_ROWS := 20
const FISH_PER_STAGE := 10
const MAX_INPUT_QUEUE := 2

# Ice-Cycles (Tron) grid constants
const TRON_COLS := 48
const TRON_ROWS := 32
const TRON_WIN_ROUNDS := 3
const TRON_BASE_STEP := 0.078
const TRON_BOOST_STEP := 0.044

# Palette — neon-arctic theme
const COL_BG := Color(0.018, 0.038, 0.082)
const COL_ARENA := Color(0.025, 0.056, 0.118)
const COL_GRID := Color(0.11, 0.28, 0.44, 0.34)
const COL_BORDER := Color(0.32, 0.88, 1.0, 0.88)
const COL_CYAN := Color(0.18, 0.92, 1.0)
const COL_CYAN_GLOW := Color(0.18, 0.92, 1.0, 0.28)
const COL_MAGENTA := Color(1.0, 0.32, 0.72)
const COL_ORANGE := Color(1.0, 0.56, 0.18)
const COL_GOLD := Color(1.0, 0.86, 0.24)
const COL_AURORA := Color(0.32, 1.0, 0.72)
const COL_CRYO := Color(0.56, 0.84, 1.0)
const COL_PORTAL_A := Color(0.22, 0.76, 1.0)
const COL_PORTAL_B := Color(1.0, 0.58, 0.18)

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var mode: int = Mode.SNAKE_1P
var selected_mode: int = Mode.SNAKE_1P
var hovered_card: int = -1
var state: int = State.TITLE

# Dynamic responsive layout (recomputed from viewport every draw/input)
var _hud_h: float = 54.0
var _footer_h: float = 28.0
var _board_rect: Rect2 = Rect2(40.0, 60.0, 880.0, 560.0)
var _cell_size: float = 28.0
var _card_rects: Array[Rect2] = []

# Global visuals & notices
var elapsed: float = 0.0
var shake: float = 0.0
var flash_alpha: float = 0.0
var flash_col: Color = Color.WHITE
var remix_notice: String = ""
var remix_timer: float = 0.0
var stars: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var rings: Array[Dictionary] = []

# ==============================================================================
# 1P FROST SERPENT STATE
# ==============================================================================
var best_score: int = 0
var score: int = 0
var fish_eaten: int = 0
var stage: int = 1
var combo: int = 0
var combo_timer: float = 0.0

var snake_cells: Array[Vector2i] = []
var prev_snake_cells: Array[Vector2i] = []
var snake_dir: Vector2i = Vector2i(1, 0)
var snake_queue: Array[Vector2i] = []
var snake_grow: int = 0
var snake_accum: float = 0.0

var pillars: Dictionary = {}          # Vector2i -> true
var pending_pillars: Dictionary = {}  # Vector2i -> true (telegraphed during grace period)
var stage_grace_t: float = 0.0

var portal_a: Vector2i = Vector2i(6, 5)
var portal_b: Vector2i = Vector2i(23, 14)
var portal_cd: int = 0

var fish_pos: Vector2i = Vector2i(18, 10)
var krill_active: bool = false
var krill_pos: Vector2i = Vector2i.ZERO
var krill_timer: float = 0.0
var krill_max_time: float = 9.0

var powerup_active: bool = false
var powerup_kind: String = ""         # "slow" or "aurora"
var powerup_pos: Vector2i = Vector2i.ZERO
var powerup_timer: float = 0.0
var powerup_max_time: float = 11.0

var slow_t: float = 0.0
var aurora_t: float = 0.0
var next_powerup_toggle: bool = false
var snake_death_reason: String = ""

# ==============================================================================
# ICE-CYCLES (TRON) STATE
# ==============================================================================
var tron_grid: PackedByteArray = PackedByteArray()
var tron_round: int = 1
var p1_wins: int = 0
var p2_wins: int = 0
var countdown_t: float = 0.0
var round_over_t: float = 0.0
var round_banner: String = ""
var round_banner_col: Color = COL_CYAN
var match_winner: int = 0             # 1 = P1, 2 = P2/AI
var tron_round_elapsed: float = 0.0
var tron_fastest_round: float = 999.0

var p1_pos: Vector2i = Vector2i(10, 16)
var p1_prev: Vector2i = Vector2i(10, 16)
var p1_dir: Vector2i = Vector2i(1, 0)
var p1_queue: Array[Vector2i] = []
var p1_trail: Array[Vector2i] = []
var p1_boost: float = 1.0
var p1_boosting: bool = false
var p1_boost_locked: bool = false
var p1_accum: float = 0.0
var p1_alive: bool = true
var p1_puff_cd: float = 0.0

var p2_pos: Vector2i = Vector2i(37, 16)
var p2_prev: Vector2i = Vector2i(37, 16)
var p2_dir: Vector2i = Vector2i(-1, 0)
var p2_queue: Array[Vector2i] = []
var p2_trail: Array[Vector2i] = []
var p2_boost: float = 1.0
var p2_boosting: bool = false
var p2_boost_locked: bool = false
var p2_accum: float = 0.0
var p2_alive: bool = true
var p2_puff_cd: float = 0.0

# Reusable BFS flood-fill buffers for zero-allocation AI
var _bfs_seen: PackedInt32Array = PackedInt32Array()
var _bfs_queue: PackedInt32Array = PackedInt32Array()
var _bfs_stamp: int = 0

# Gamepad stick latch & Shift-side tracking so LShift vs RShift work independently in 2P!
var _pad0_stick_dir: Vector2i = Vector2i.ZERO
var _pad1_stick_dir: Vector2i = Vector2i.ZERO
var _lshift_down: bool = false
var _rshift_down: bool = false

# ==============================================================================
# LIFECYCLE
# ==============================================================================

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Frost Serpent")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)
	best_score = Shell.load_best(SLUG, 0)

	tron_grid.resize(TRON_COLS * TRON_ROWS)
	_bfs_seen.resize(TRON_COLS * TRON_ROWS)
	_bfs_queue.resize(TRON_COLS * TRON_ROWS)

	for _i in 72:
		stars.append({
			"u": _rng.randf(),
			"v": _rng.randf(),
			"spd": _rng.randf_range(0.012, 0.045),
			"r": _rng.randf_range(0.9, 2.2),
			"ph": _rng.randf() * TAU,
		})

	_init_snake_game()
	state = State.TITLE
	_update_layout()

	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	# 1. Test 1P Frost Serpent mode thoroughly
	_start_mode(Mode.SNAKE_1P)
	assert(state == State.PLAYING, "Snake mode did not enter PLAYING")
	assert(snake_cells.size() == 4, "Initial snake length != 4")
	assert(portal_a != portal_b, "Portals overlapped")
	_enqueue_snake_dir(Vector2i(0, -1))
	_enqueue_snake_dir(Vector2i(-1, 0))
	for _i in 35:
		_step(1.0 / 60.0)
	# Force eat fish & verify powerups/stage transition
	_on_eat_fish(fish_pos)
	_spawn_krill()
	_spawn_powerup()
	_advance_snake_stage()
	for _i in 15:
		_step(1.0 / 60.0)
	var s_len: int = snake_cells.size()
	var s_stage: int = stage
	var s_portals: int = 2 if (portal_a != portal_b) else 0
	assert(s_len >= 4, "Snake length invalid")
	assert(s_stage >= 2, "Stage advance failed")

	# 2. Test 1P vs AI Ice-Cycles mode + flood-fill AI + boost
	_start_mode(Mode.TRON_AI)
	countdown_t = 0.0
	state = State.PLAYING
	p1_boosting = true
	for _i in 35:
		_step(1.0 / 60.0)
	var t_p1: int = p1_trail.size()
	var t_ai: int = p2_trail.size()
	assert(t_p1 > 2, "Tron P1 did not move")
	assert(t_ai > 2, "Tron AI did not move")

	# 3. Test 2P Local Ice-Cycles mode
	_start_mode(Mode.TRON_2P)
	countdown_t = 0.0
	state = State.PLAYING
	_enqueue_tron_dir(1, Vector2i(0, -1))
	_enqueue_tron_dir(2, Vector2i(0, 1))
	for _i in 20:
		_step(1.0 / 60.0)
	assert(p1_trail.size() > 1 and p2_trail.size() > 1, "Tron 2P failed to step")

	print("SMOKE_OK serpent snake_len=%d stage=%d portals=%d tron_p1_trail=%d tron_ai_trail=%d" % [
		s_len, s_stage, s_portals, t_p1, t_ai
	])
	get_tree().quit(0)

# ==============================================================================
# LAYOUT & INPUT
# ==============================================================================

func _current_cols() -> int:
	return SNAKE_COLS if mode == Mode.SNAKE_1P else TRON_COLS

func _current_rows() -> int:
	return SNAKE_ROWS if mode == Mode.SNAKE_1P else TRON_ROWS

func _update_layout() -> void:
	var vp: Vector2 = get_viewport_rect().size
	if vp.x < 100.0 or vp.y < 100.0:
		vp = Vector2(960.0, 660.0)
	_hud_h = clampf(vp.y * 0.085, 50.0, 68.0)
	_footer_h = clampf(vp.y * 0.044, 26.0, 36.0)
	var pad_x: float = maxf(18.0, vp.x * 0.025)
	var pad_y: float = 10.0
	var avail_w: float = maxf(240.0, vp.x - pad_x * 2.0)
	var avail_h: float = maxf(180.0, vp.y - _hud_h - _footer_h - pad_y * 2.0)

	var cols: int = _current_cols()
	var rows: int = _current_rows()
	_cell_size = floorf(minf(avail_w / float(cols), avail_h / float(rows)))
	_cell_size = maxf(8.0, _cell_size)

	var bw: float = _cell_size * float(cols)
	var bh: float = _cell_size * float(rows)
	var bx: float = floorf((vp.x - bw) * 0.5)
	var by: float = floorf(_hud_h + pad_y + (avail_h - bh) * 0.5)
	_board_rect = Rect2(bx, by, bw, bh)

	# Compute title mode card rects dynamically
	_card_rects.clear()
	var total_w: float = clampf(vp.x * 0.84, 580.0, 860.0)
	var gap: float = 16.0
	var cw: float = (total_w - gap * 2.0) / 3.0
	var ch: float = clampf(vp.y * 0.30, 168.0, 218.0)
	var start_x: float = (vp.x - total_w) * 0.5
	var start_y: float = clampf(vp.y * 0.36, 195.0, vp.y - ch - 108.0)
	for i in 3:
		_card_rects.append(Rect2(start_x + float(i) * (cw + gap), start_y, cw, ch))

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if state == State.TITLE:
			hovered_card = -1
			for i in _card_rects.size():
				if _card_rects[i].has_point(mm.position):
					hovered_card = i
					selected_mode = i
					break
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if state == State.TITLE:
				for i in _card_rects.size():
					if _card_rects[i].has_point(mb.position):
						selected_mode = i
						_start_mode(i)
						return
			elif state == State.GAME_OVER:
				_start_mode(mode)
			elif state == State.ROUND_OVER:
				_advance_from_round_over()
		return

	if event is InputEventJoypadButton:
		var jb: InputEventJoypadButton = event as InputEventJoypadButton
		if not jb.pressed:
			return
		var dev: int = jb.device
		if state == State.TITLE:
			if jb.button_index == JOY_BUTTON_DPAD_LEFT:
				selected_mode = (selected_mode + 2) % 3
				sfx.play_click(0.95)
			elif jb.button_index == JOY_BUTTON_DPAD_RIGHT:
				selected_mode = (selected_mode + 1) % 3
				sfx.play_click(1.05)
			elif jb.button_index == JOY_BUTTON_A or jb.button_index == JOY_BUTTON_START:
				_start_mode(selected_mode)
			return
		if jb.button_index == JOY_BUTTON_START:
			if state == State.PLAYING:
				state = State.PAUSED
				sfx.play_click(0.8)
			elif state == State.PAUSED:
				state = State.PLAYING
				sfx.play_click(1.1)
			elif state == State.GAME_OVER:
				_start_mode(mode)
			elif state == State.ROUND_OVER:
				_advance_from_round_over()
			return
		if state == State.GAME_OVER and jb.button_index == JOY_BUTTON_A:
			_start_mode(mode)
			return
		if state == State.ROUND_OVER and jb.button_index == JOY_BUTTON_A:
			_advance_from_round_over()
			return
		if state == State.PLAYING or state == State.COUNTDOWN:
			var d := Vector2i.ZERO
			if jb.button_index == JOY_BUTTON_DPAD_UP: d = Vector2i(0, -1)
			elif jb.button_index == JOY_BUTTON_DPAD_DOWN: d = Vector2i(0, 1)
			elif jb.button_index == JOY_BUTTON_DPAD_LEFT: d = Vector2i(-1, 0)
			elif jb.button_index == JOY_BUTTON_DPAD_RIGHT: d = Vector2i(1, 0)
			if d != Vector2i.ZERO:
				if mode == Mode.SNAKE_1P:
					_enqueue_snake_dir(d)
				elif mode == Mode.TRON_2P and dev == 1:
					_enqueue_tron_dir(2, d)
				else:
					_enqueue_tron_dir(1, d)
		return

	if not (event is InputEventKey):
		return
	var ke: InputEventKey = event as InputEventKey
	# Track Left Shift vs Right Shift press/release independently for 2P Ice-Cycles Boost
	if ke.keycode == KEY_SHIFT:
		if ke.location == KEY_LOCATION_RIGHT:
			_rshift_down = ke.pressed
		elif ke.location == KEY_LOCATION_LEFT:
			_lshift_down = ke.pressed
		else:
			_lshift_down = ke.pressed
		return
	if not ke.pressed or ke.echo:
		return

	# Global PengyOS hotkeys
	if ke.keycode == KEY_F11:
		Shell.toggle_fullscreen()
		return
	if ke.keycode == KEY_M:
		sfx.muted = not sfx.muted
		sfx.play_click(1.15)
		return
	if ke.keycode == KEY_G:
		var dst: String = Shell.remix_in_godot(SLUG)
		remix_notice = "Opening Godot Editor at %s" % dst
		remix_timer = 4.5
		sfx.play_powerup()
		return
	if ke.keycode == KEY_F2 or (ke.keycode == KEY_R and state != State.TITLE):
		_start_mode(mode)
		return

	# Title screen navigation & instant mode select
	if state == State.TITLE:
		match ke.keycode:
			KEY_1, KEY_KP_1:
				selected_mode = Mode.SNAKE_1P
				_start_mode(Mode.SNAKE_1P)
			KEY_2, KEY_KP_2:
				selected_mode = Mode.TRON_AI
				_start_mode(Mode.TRON_AI)
			KEY_3, KEY_KP_3:
				selected_mode = Mode.TRON_2P
				_start_mode(Mode.TRON_2P)
			KEY_LEFT, KEY_A:
				selected_mode = (selected_mode + 2) % 3
				sfx.play_click(0.95)
			KEY_RIGHT, KEY_D:
				selected_mode = (selected_mode + 1) % 3
				sfx.play_click(1.05)
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_start_mode(selected_mode)
		return

	# Pause toggle
	if ke.keycode == KEY_P or ke.keycode == KEY_ESCAPE:
		if state == State.PLAYING:
			state = State.PAUSED
			sfx.play_click(0.82)
			return
		elif state == State.PAUSED:
			if ke.keycode == KEY_ESCAPE:
				_return_to_title()
			else:
				state = State.PLAYING
				sfx.play_click(1.12)
			return
		elif state == State.GAME_OVER or state == State.ROUND_OVER or state == State.COUNTDOWN:
			if ke.keycode == KEY_ESCAPE:
				_return_to_title()
			return

	if state == State.PAUSED:
		if ke.keycode == KEY_T or ke.keycode == KEY_TAB:
			_return_to_title()
		elif ke.keycode == KEY_SPACE or ke.keycode == KEY_ENTER:
			state = State.PLAYING
			sfx.play_click(1.12)
		return

	if state == State.ROUND_OVER:
		if ke.keycode == KEY_SPACE or ke.keycode == KEY_ENTER:
			_advance_from_round_over()
		return

	if state == State.GAME_OVER:
		match ke.keycode:
			KEY_SPACE, KEY_ENTER, KEY_KP_ENTER:
				_start_mode(mode)
			KEY_1, KEY_KP_1:
				selected_mode = Mode.SNAKE_1P
				_start_mode(Mode.SNAKE_1P)
			KEY_2, KEY_KP_2:
				selected_mode = Mode.TRON_AI
				_start_mode(Mode.TRON_AI)
			KEY_3, KEY_KP_3:
				selected_mode = Mode.TRON_2P
				_start_mode(Mode.TRON_2P)
			KEY_T, KEY_TAB:
				_return_to_title()
		return

	# Active gameplay controls (PLAYING or COUNTDOWN for pre-queuing)
	if state == State.PLAYING or state == State.COUNTDOWN:
		if mode == Mode.SNAKE_1P:
			match ke.keycode:
				KEY_W, KEY_UP: _enqueue_snake_dir(Vector2i(0, -1))
				KEY_S, KEY_DOWN: _enqueue_snake_dir(Vector2i(0, 1))
				KEY_A, KEY_LEFT: _enqueue_snake_dir(Vector2i(-1, 0))
				KEY_D, KEY_RIGHT: _enqueue_snake_dir(Vector2i(1, 0))
		elif mode == Mode.TRON_AI:
			match ke.keycode:
				KEY_W, KEY_UP: _enqueue_tron_dir(1, Vector2i(0, -1))
				KEY_S, KEY_DOWN: _enqueue_tron_dir(1, Vector2i(0, 1))
				KEY_A, KEY_LEFT: _enqueue_tron_dir(1, Vector2i(-1, 0))
				KEY_D, KEY_RIGHT: _enqueue_tron_dir(1, Vector2i(1, 0))
		else: # Mode.TRON_2P
			match ke.keycode:
				KEY_W: _enqueue_tron_dir(1, Vector2i(0, -1))
				KEY_S: _enqueue_tron_dir(1, Vector2i(0, 1))
				KEY_A: _enqueue_tron_dir(1, Vector2i(-1, 0))
				KEY_D: _enqueue_tron_dir(1, Vector2i(1, 0))
				KEY_UP: _enqueue_tron_dir(2, Vector2i(0, -1))
				KEY_DOWN: _enqueue_tron_dir(2, Vector2i(0, 1))
				KEY_LEFT: _enqueue_tron_dir(2, Vector2i(-1, 0))
				KEY_RIGHT: _enqueue_tron_dir(2, Vector2i(1, 0))

func _poll_gamepad_sticks() -> void:
	if state != State.PLAYING and state != State.COUNTDOWN:
		return
	var pads: Array[int] = Input.get_connected_joypads()
	if pads.is_empty():
		return
	var d0 := _read_stick_dir(pads[0])
	if d0 != Vector2i.ZERO and d0 != _pad0_stick_dir:
		if mode == Mode.SNAKE_1P:
			_enqueue_snake_dir(d0)
		else:
			_enqueue_tron_dir(1, d0)
	_pad0_stick_dir = d0

	if mode == Mode.TRON_2P and pads.size() >= 2:
		var d1 := _read_stick_dir(pads[1])
		if d1 != Vector2i.ZERO and d1 != _pad1_stick_dir:
			_enqueue_tron_dir(2, d1)
		_pad1_stick_dir = d1

func _read_stick_dir(dev: int) -> Vector2i:
	var ax: float = Input.get_joy_axis(dev, JOY_AXIS_LEFT_X)
	var ay: float = Input.get_joy_axis(dev, JOY_AXIS_LEFT_Y)
	if absf(ax) < 0.45 and absf(ay) < 0.45:
		return Vector2i.ZERO
	if absf(ax) > absf(ay):
		return Vector2i(1, 0) if ax > 0.0 else Vector2i(-1, 0)
	return Vector2i(0, 1) if ay > 0.0 else Vector2i(0, -1)

func _return_to_title() -> void:
	selected_mode = mode
	state = State.TITLE
	sfx.play_click(0.85)

func _start_mode(m: int) -> void:
	mode = m
	selected_mode = m
	particles.clear()
	popups.clear()
	rings.clear()
	shake = 0.0
	flash_alpha = 0.0
	_update_layout()
	sfx.play_click(1.2)
	if mode == Mode.SNAKE_1P:
		_init_snake_game()
		state = State.PLAYING
	else:
		_init_tron_match()

# ==============================================================================
# 1P FROST SERPENT LOGIC
# ==============================================================================

func _init_snake_game() -> void:
	score = 0
	fish_eaten = 0
	stage = 1
	combo = 0
	combo_timer = 0.0
	slow_t = 0.0
	aurora_t = 0.0
	next_powerup_toggle = false
	snake_death_reason = ""
	snake_grow = 0
	snake_accum = 0.0
	stage_grace_t = 0.0
	portal_cd = 0

	snake_cells.clear()
	prev_snake_cells.clear()
	snake_queue.clear()
	snake_dir = Vector2i(1, 0)
	for i in 4:
		var c := Vector2i(9 - i, 10)
		snake_cells.append(c)
		prev_snake_cells.append(c)

	pillars.clear()
	pending_pillars.clear()
	krill_active = false
	krill_timer = 0.0
	powerup_active = false
	powerup_timer = 0.0

	_place_portals_safe()
	_spawn_silver_fish()

func _enqueue_snake_dir(d: Vector2i) -> void:
	if snake_queue.size() >= MAX_INPUT_QUEUE:
		return
	var ref: Vector2i = snake_dir if snake_queue.is_empty() else snake_queue[snake_queue.size() - 1]
	if d == ref or d == -ref:
		return
	snake_queue.append(d)

func _snake_tick_interval() -> float:
	var base: float = maxf(0.068, 0.128 - float(stage - 1) * 0.009 - float(fish_eaten % FISH_PER_STAGE) * 0.0014)
	if slow_t > 0.0:
		base *= 1.48
	return base

func _is_cell_occupied_snake(c: Vector2i, include_pending: bool = true) -> bool:
	if c.x < 0 or c.x >= SNAKE_COLS or c.y < 0 or c.y >= SNAKE_ROWS:
		return true
	if pillars.has(c):
		return true
	if include_pending and pending_pillars.has(c):
		return true
	for sc in snake_cells:
		if sc == c:
			return true
	return false

func _is_cell_free_for_item(c: Vector2i) -> bool:
	if _is_cell_occupied_snake(c, true):
		return false
	if c == portal_a or c == portal_b:
		return false
	if c == fish_pos:
		return false
	if krill_active and c == krill_pos:
		return false
	if powerup_active and c == powerup_pos:
		return false
	return true

func _find_random_free_snake_cell(margin: int = 1) -> Vector2i:
	for _try in 160:
		var c := Vector2i(
			_rng.randi_range(margin, SNAKE_COLS - 1 - margin),
			_rng.randi_range(margin, SNAKE_ROWS - 1 - margin)
		)
		if _is_cell_free_for_item(c):
			return c
	# Deterministic fallback scan
	for y in range(1, SNAKE_ROWS - 1):
		for x in range(1, SNAKE_COLS - 1):
			var c := Vector2i(x, y)
			if _is_cell_free_for_item(c):
				return c
	return Vector2i(SNAKE_COLS / 2, SNAKE_ROWS / 2)

func _place_portals_safe() -> void:
	# Place linked Blue & Orange portals well inside arena, away from edges, pillars, and snake
	var candidates_left: Array[Vector2i] = []
	var candidates_right: Array[Vector2i] = []
	for y in range(3, SNAKE_ROWS - 3):
		for x in range(3, SNAKE_COLS - 3):
			var c := Vector2i(x, y)
			if not _is_portal_cell_safe(c):
				continue
			if x < SNAKE_COLS / 2 - 2:
				candidates_left.append(c)
			elif x > SNAKE_COLS / 2 + 2:
				candidates_right.append(c)

	if not candidates_left.is_empty() and not candidates_right.is_empty():
		portal_a = candidates_left[_rng.randi_range(0, candidates_left.size() - 1)]
		portal_b = candidates_right[_rng.randi_range(0, candidates_right.size() - 1)]
	else:
		portal_a = Vector2i(5, 4)
		portal_b = Vector2i(SNAKE_COLS - 6, SNAKE_ROWS - 5)

func _is_portal_cell_safe(c: Vector2i) -> bool:
	if _is_cell_occupied_snake(c, true):
		return false
	# Ensure all 4 cardinal neighbors are clear of pillars & pending pillars so exits are never trapped
	for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: Vector2i = c + off
		if pillars.has(n) or pending_pillars.has(n):
			return false
	# Keep clear of snake head immediate area
	if not snake_cells.is_empty():
		var h: Vector2i = snake_cells[0]
		if absi(c.x - h.x) + absi(c.y - h.y) <= 3:
			return false
	return true

func _spawn_silver_fish() -> void:
	fish_pos = _find_random_free_snake_cell(1)

func _spawn_krill() -> void:
	krill_pos = _find_random_free_snake_cell(2)
	krill_active = true
	krill_timer = krill_max_time
	_spawn_ring(_cell_center(krill_pos), COL_GOLD, _cell_size * 0.25, _cell_size * 1.4, 0.45)

func _spawn_powerup() -> void:
	powerup_pos = _find_random_free_snake_cell(2)
	powerup_kind = "aurora" if next_powerup_toggle else "slow"
	next_powerup_toggle = not next_powerup_toggle
	powerup_active = true
	powerup_timer = powerup_max_time
	var col: Color = COL_AURORA if powerup_kind == "aurora" else COL_CRYO
	_spawn_ring(_cell_center(powerup_pos), col, _cell_size * 0.25, _cell_size * 1.5, 0.5)

func _build_stage_pillar_pattern(stage_num: int) -> Array[Vector2i]:
	var pts: Array[Vector2i] = []
	var pattern: int = (stage_num - 1) % 6
	match pattern:
		0:
			# Open stage (or high-loop diamond sentinels)
			if stage_num > 1:
				for p in [Vector2i(14, 5), Vector2i(15, 5), Vector2i(14, 14), Vector2i(15, 14),
						Vector2i(8, 9), Vector2i(8, 10), Vector2i(21, 9), Vector2i(21, 10)]:
					pts.append(p)
		1:
			# Stage 2: 4 symmetric corner glacier chevrons
			for dx in [4, 5]:
				pts.append(Vector2i(dx, 3))
				pts.append(Vector2i(SNAKE_COLS - 1 - dx, 3))
				pts.append(Vector2i(dx, SNAKE_ROWS - 4))
				pts.append(Vector2i(SNAKE_COLS - 1 - dx, SNAKE_ROWS - 4))
			pts.append(Vector2i(4, 4))
			pts.append(Vector2i(SNAKE_COLS - 5, 4))
			pts.append(Vector2i(4, SNAKE_ROWS - 5))
			pts.append(Vector2i(SNAKE_COLS - 5, SNAKE_ROWS - 5))
		2:
			# Stage 3: Twin horizontal frost rails (top & bottom symmetric)
			for x in range(10, 20):
				if x == 14 or x == 15:
					continue
				pts.append(Vector2i(x, 5))
				pts.append(Vector2i(x, SNAKE_ROWS - 6))
		3:
			# Stage 4: Four symmetric mid-field ice pillars (open central crossroads)
			for cx in [9, 20]:
				for cy in [6, 13]:
					pts.append(Vector2i(cx, cy))
					pts.append(Vector2i(cx + (1 if cx == 9 else -1), cy))
					pts.append(Vector2i(cx, cy + (1 if cy == 6 else -1)))
		4:
			# Stage 5: Vertical frost gates + outer diamonds
			for y in range(6, 14):
				if y == 9 or y == 10:
					continue
				pts.append(Vector2i(8, y))
				pts.append(Vector2i(SNAKE_COLS - 9, y))
			for x in [14, 15]:
				pts.append(Vector2i(x, 3))
				pts.append(Vector2i(x, SNAKE_ROWS - 4))
		_:
			# Stage 6: Arctic Citadel symmetric pillars with wide corridors
			for x in range(6, 11):
				pts.append(Vector2i(x, 4))
				pts.append(Vector2i(SNAKE_COLS - 1 - x, 4))
				pts.append(Vector2i(x, SNAKE_ROWS - 5))
				pts.append(Vector2i(SNAKE_COLS - 1 - x, SNAKE_ROWS - 5))
			for y in [8, 9, 10, 11]:
				pts.append(Vector2i(14, y))
				pts.append(Vector2i(15, y))
	return pts

func _is_pillar_placement_safe(c: Vector2i) -> bool:
	if snake_cells.is_empty():
		return true
	for sc in snake_cells:
		if sc == c:
			return false
	var head: Vector2i = snake_cells[0]
	if absi(c.x - head.x) + absi(c.y - head.y) <= 3:
		return false
	# Keep forward runway of 5 tiles clear!
	for step_i in range(1, 6):
		if head + snake_dir * step_i == c:
			return false
	# Never block portals or portal exit neighbors
	if absi(c.x - portal_a.x) + absi(c.y - portal_a.y) <= 1:
		return false
	if absi(c.x - portal_b.x) + absi(c.y - portal_b.y) <= 1:
		return false
	return true

func _advance_snake_stage() -> void:
	stage += 1
	pillars.clear()
	pending_pillars.clear()
	var planned: Array[Vector2i] = _build_stage_pillar_pattern(stage)
	for p in planned:
		if _is_pillar_placement_safe(p):
			pending_pillars[p] = true
	stage_grace_t = 1.35
	_place_portals_safe()
	# Relocate collectibles if they landed on pending pillars
	if pending_pillars.has(fish_pos):
		_spawn_silver_fish()
	if krill_active and pending_pillars.has(krill_pos):
		krill_pos = _find_random_free_snake_cell(2)
	if powerup_active and pending_pillars.has(powerup_pos):
		powerup_pos = _find_random_free_snake_cell(2)

	sfx.play_win()
	flash_col = COL_CYAN
	flash_alpha = 0.25
	var bonus: int = 100 * stage
	_add_snake_score(bonus, _board_rect.position + _board_rect.size * 0.5, "STAGE %d! +%d" % [stage, bonus], COL_AURORA)

func _solidify_pending_pillars() -> void:
	for k in pending_pillars.keys():
		var c: Vector2i = k as Vector2i
		# Final safety check so nothing ever materializes on top of the snake!
		if _is_pillar_placement_safe(c):
			pillars[c] = true
			_spawn_particles(_cell_center(c), COL_CRYO, 4, 70.0)
	pending_pillars.clear()
	sfx.play_click(0.75)

func _add_snake_score(pts: int, world_pos: Vector2, label: String, col: Color) -> void:
	score += pts
	if score > best_score:
		best_score = score
		Shell.save_best(SLUG, best_score)
	_spawn_popup(world_pos, label, col)

func _on_eat_fish(pos: Vector2i) -> void:
	fish_eaten += 1
	snake_grow += 1
	combo = mini(combo + 1, 10)
	combo_timer = 4.2
	var mult: int = 2 if aurora_t > 0.0 else 1
	var combo_bonus: int = (combo - 1) * 2
	var pts: int = (10 + combo_bonus) * mult
	var tag: String = "+%d" % pts
	if mult > 1:
		tag = "+%d (2x!)" % pts
	elif combo >= 3:
		tag = "+%d x%d" % [pts, combo]
	_add_snake_score(pts, _cell_center(pos), tag, COL_AURORA if mult > 1 else Color(0.84, 0.96, 1.0))
	_spawn_particles(_cell_center(pos), Color(0.78, 0.95, 1.0), 12, 145.0)
	sfx.play_score(1.0 + float(mini(combo, 8)) * 0.045)

	if fish_eaten % FISH_PER_STAGE == 0:
		_advance_snake_stage()

	_spawn_silver_fish()

	if not krill_active and fish_eaten % 3 == 0:
		_spawn_krill()
	if not powerup_active and fish_eaten % 4 == 0:
		_spawn_powerup()

func _on_eat_krill(pos: Vector2i) -> void:
	krill_active = false
	krill_timer = 0.0
	combo = mini(combo + 2, 10)
	combo_timer = 5.0
	var mult: int = 2 if aurora_t > 0.0 else 1
	var pts: int = (50 + combo * 5) * mult
	_add_snake_score(pts, _cell_center(pos), "KRILL +%d!" % pts, COL_GOLD)
	_spawn_particles(_cell_center(pos), COL_GOLD, 22, 210.0)
	_spawn_ring(_cell_center(pos), COL_GOLD, _cell_size * 0.3, _cell_size * 2.2, 0.45)
	sfx.play_powerup()

func _on_eat_powerup(pos: Vector2i) -> void:
	var kind: String = powerup_kind
	powerup_active = false
	powerup_timer = 0.0
	if kind == "slow":
		slow_t = 8.0
		_spawn_popup(_cell_center(pos), "CRYO SLOW!", COL_CRYO)
		_spawn_particles(_cell_center(pos), COL_CRYO, 18, 170.0)
		_spawn_ring(_cell_center(pos), COL_CRYO, _cell_size * 0.3, _cell_size * 2.4, 0.5)
	else:
		aurora_t = 10.0
		_spawn_popup(_cell_center(pos), "AURORA 2x MAGNET!", COL_AURORA)
		_spawn_particles(_cell_center(pos), COL_AURORA, 22, 190.0)
		_spawn_ring(_cell_center(pos), COL_AURORA, _cell_size * 0.3, _cell_size * 2.6, 0.55)
	flash_col = COL_AURORA if kind == "aurora" else COL_CRYO
	flash_alpha = 0.22
	sfx.play_powerup()

func _step_snake_tick() -> void:
	if not snake_queue.is_empty():
		var nxt_dir: Vector2i = snake_queue[0]
		snake_queue.remove_at(0)
		if nxt_dir != -snake_dir:
			snake_dir = nxt_dir

	var head: Vector2i = snake_cells[0]
	var nxt: Vector2i = head + snake_dir

	# Snapshot previous positions for smooth interpolation
	prev_snake_cells.clear()
	for sc in snake_cells:
		prev_snake_cells.append(sc)

	# Wall collision
	if nxt.x < 0 or nxt.x >= SNAKE_COLS or nxt.y < 0 or nxt.y >= SNAKE_ROWS:
		_kill_snake("Crashed into the glacier wall!")
		return

	# Pillar collision
	if pillars.has(nxt):
		_kill_snake("Shattered against an ice pillar!")
		return

	# Check warp portal!
	var warped := false
	var warp_from := nxt
	if portal_cd > 0:
		portal_cd -= 1
	if portal_cd == 0 and (nxt == portal_a or nxt == portal_b):
		var dest: Vector2i = portal_b if nxt == portal_a else portal_a
		if not _snake_body_occupies(dest, snake_grow == 0):
			nxt = dest
			warped = true
			portal_cd = 2

	# Self collision (ignore tail cell if not growing, since tail vacates)
	if _snake_body_occupies(nxt, snake_grow == 0):
		_kill_snake("Tangled in your own frost tail!")
		return

	# Advance serpent
	snake_cells.insert(0, nxt)
	if snake_grow > 0:
		snake_grow -= 1
		# Duplicate tail in prev_snake_cells so interpolation indices align
		prev_snake_cells.append(prev_snake_cells[prev_snake_cells.size() - 1])
	else:
		snake_cells.pop_back()

	if warped:
		_spawn_particles(_cell_center(warp_from), COL_PORTAL_A if warp_from == portal_a else COL_PORTAL_B, 14, 150.0)
		_spawn_particles(_cell_center(nxt), COL_PORTAL_B if warp_from == portal_a else COL_PORTAL_A, 14, 150.0)
		_spawn_ring(_cell_center(warp_from), COL_PORTAL_A, _cell_size * 0.2, _cell_size * 1.6, 0.35)
		_spawn_ring(_cell_center(nxt), COL_PORTAL_B, _cell_size * 0.2, _cell_size * 1.8, 0.4)
		sfx.play_rotate()

	# Check direct pickups & Aurora Magnet pull (radius 2 when aurora_t > 0!)
	var mag_r: int = 2 if aurora_t > 0.0 else 0
	if _chebyshev(nxt, fish_pos) <= mag_r:
		if nxt != fish_pos:
			_spawn_magnet_arc(_cell_center(fish_pos), _cell_center(nxt), COL_AURORA)
		_on_eat_fish(fish_pos)
	if krill_active and _chebyshev(nxt, krill_pos) <= mag_r:
		if nxt != krill_pos:
			_spawn_magnet_arc(_cell_center(krill_pos), _cell_center(nxt), COL_GOLD)
		_on_eat_krill(krill_pos)
	if powerup_active and _chebyshev(nxt, powerup_pos) <= mag_r:
		if nxt != powerup_pos:
			_spawn_magnet_arc(_cell_center(powerup_pos), _cell_center(nxt), COL_CRYO)
		_on_eat_powerup(powerup_pos)

func _snake_body_occupies(c: Vector2i, ignore_tail: bool) -> bool:
	var limit: int = snake_cells.size() - (1 if ignore_tail else 0)
	for i in limit:
		if snake_cells[i] == c:
			return true
	return false

func _chebyshev(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))

func _kill_snake(reason: String) -> void:
	snake_death_reason = reason
	state = State.GAME_OVER
	shake = 11.0
	flash_col = Color(1.0, 0.36, 0.44)
	flash_alpha = 0.35
	if not snake_cells.is_empty():
		_spawn_particles(_cell_center(snake_cells[0]), COL_CYAN, 28, 250.0)
		_spawn_ring(_cell_center(snake_cells[0]), COL_CYAN, _cell_size * 0.3, _cell_size * 3.0, 0.55)
	sfx.play_explosion()
	sfx.play_lose()

# ==============================================================================
# ICE-CYCLES (TRON) LOGIC & FLOOD-FILL AI
# ==============================================================================

func _init_tron_match() -> void:
	p1_wins = 0
	p2_wins = 0
	tron_round = 1
	match_winner = 0
	tron_fastest_round = 999.0
	_init_tron_round()

func _init_tron_round() -> void:
	tron_grid.fill(0)
	particles.clear()
	popups.clear()
	rings.clear()
	tron_round_elapsed = 0.0

	p1_pos = Vector2i(10, TRON_ROWS / 2)
	p1_prev = p1_pos
	p1_dir = Vector2i(1, 0)
	p1_queue.clear()
	p1_trail.clear()
	p1_trail.append(p1_pos)
	p1_boost = 1.0
	p1_boosting = false
	p1_boost_locked = false
	p1_accum = 0.0
	p1_alive = true
	p1_puff_cd = 0.0
	tron_grid[_tron_idx(p1_pos)] = 1

	p2_pos = Vector2i(TRON_COLS - 11, TRON_ROWS / 2)
	p2_prev = p2_pos
	p2_dir = Vector2i(-1, 0)
	p2_queue.clear()
	p2_trail.clear()
	p2_trail.append(p2_pos)
	p2_boost = 1.0
	p2_boosting = false
	p2_boost_locked = false
	p2_accum = 0.0
	p2_alive = true
	p2_puff_cd = 0.0
	tron_grid[_tron_idx(p2_pos)] = 2

	countdown_t = 0.95
	state = State.COUNTDOWN

func _tron_idx(c: Vector2i) -> int:
	return c.y * TRON_COLS + c.x

func _tron_in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.x < TRON_COLS and c.y >= 0 and c.y < TRON_ROWS

func _tron_is_free(c: Vector2i) -> bool:
	return _tron_in_bounds(c) and tron_grid[_tron_idx(c)] == 0

func _enqueue_tron_dir(player: int, d: Vector2i) -> void:
	var q: Array[Vector2i] = p1_queue if player == 1 else p2_queue
	var cur: Vector2i = p1_dir if player == 1 else p2_dir
	if q.size() >= MAX_INPUT_QUEUE:
		return
	var ref: Vector2i = cur if q.is_empty() else q[q.size() - 1]
	if d == ref or d == -ref:
		return
	q.append(d)

func _poll_tron_boost_inputs(dt: float) -> void:
	# Player 1 boost: Left Shift (or Q/E, or Space in 1P vs AI, or Gamepad 0 A/RB)
	var p1_want: bool = _lshift_down or Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_E)
	if mode == Mode.TRON_AI:
		p1_want = p1_want or _rshift_down or Input.is_key_pressed(KEY_SPACE)

	var pads: Array[int] = Input.get_connected_joypads()
	if not pads.is_empty():
		if Input.is_joy_button_pressed(pads[0], JOY_BUTTON_A) or Input.is_joy_button_pressed(pads[0], JOY_BUTTON_RIGHT_SHOULDER):
			p1_want = true

	p1_boosting = _update_boost_meter(1, p1_want, dt)

	if mode == Mode.TRON_2P:
		var p2_want: bool = _rshift_down or Input.is_key_pressed(KEY_SLASH) or Input.is_key_pressed(KEY_KP_0) or Input.is_key_pressed(KEY_ENTER)
		if pads.size() >= 2:
			if Input.is_joy_button_pressed(pads[1], JOY_BUTTON_A) or Input.is_joy_button_pressed(pads[1], JOY_BUTTON_RIGHT_SHOULDER):
				p2_want = true
		p2_boosting = _update_boost_meter(2, p2_want, dt)
	else:
		# AI boost intent is computed by AI heuristic!
		var ai_want: bool = _ai_wants_boost()
		p2_boosting = _update_boost_meter(2, ai_want, dt)

func _update_boost_meter(player: int, want: bool, dt: float) -> bool:
	var energy: float = p1_boost if player == 1 else p2_boost
	var locked: bool = p1_boost_locked if player == 1 else p2_boost_locked
	var active := false

	if locked and energy >= 0.28:
		locked = false

	if want and not locked and energy > 0.04:
		active = true
		energy = maxf(0.0, energy - 0.56 * dt)
		if energy <= 0.04:
			locked = true
			active = false
	else:
		energy = minf(1.0, energy + 0.24 * dt)

	if player == 1:
		p1_boost = energy
		p1_boost_locked = locked
		if active:
			p1_puff_cd -= dt
			if p1_puff_cd <= 0.0:
				p1_puff_cd = 0.14
				sfx.play_thruster_puff()
				_spawn_particles(_cell_center(p1_pos), COL_CYAN, 3, 95.0)
	else:
		p2_boost = energy
		p2_boost_locked = locked
		if active:
			p2_puff_cd -= dt
			if p2_puff_cd <= 0.0:
				p2_puff_cd = 0.14
				sfx.play_thruster_puff()
				_spawn_particles(_cell_center(p2_pos), COL_MAGENTA, 3, 95.0)
	return active

func _ai_wants_boost() -> bool:
	if p2_boost < 0.45 or p2_boost_locked:
		return false
	var dist: int = absi(p2_pos.x - p1_pos.x) + absi(p2_pos.y - p1_pos.y)
	if dist < 4 or dist > 14:
		return false
	# Only boost when straight ahead is safely open for at least 4 cells
	for k in range(1, 5):
		if not _tron_is_free(p2_pos + p2_dir * k):
			return false
	return true

func _ai_choose_tron_dir() -> Vector2i:
	var left_dir := Vector2i(p2_dir.y, -p2_dir.x)
	var right_dir := Vector2i(-p2_dir.y, p2_dir.x)
	var candidates: Array[Vector2i] = [p2_dir, left_dir, right_dir]

	var best_dir: Vector2i = p2_dir
	var best_score: float = -1e9
	var p1_next: Vector2i = p1_pos + p1_dir

	for d in candidates:
		var nxt: Vector2i = p2_pos + d
		if not _tron_is_free(nxt):
			continue
		var space: int = _tron_flood_fill(nxt, 170)
		var open_n: int = 0
		for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if _tron_is_free(nxt + off):
				open_n += 1

		var sc: float = float(space) * 2.4 + float(open_n) * 4.5
		# Slight momentum preference to avoid jittery zig-zags
		if d == p2_dir:
			sc += 2.6
		# Avoid suicidal head-on tie if another strong path exists
		if nxt == p1_next:
			sc -= 95.0
		# Mild wall-hugging penalty early, aggressive cutoff bonus when AI has ample space
		var edge_d: int = mini(mini(nxt.x, TRON_COLS - 1 - nxt.x), mini(nxt.y, TRON_ROWS - 1 - nxt.y))
		sc += minf(float(edge_d), 4.0) * 1.4
		if space >= 85:
			var target: Vector2i = p1_pos + p1_dir * 4
			var dist_cut: int = absi(nxt.x - target.x) + absi(nxt.y - target.y)
			sc -= float(dist_cut) * 0.45
		# Tiny tie-breaker jitter so games feel organic
		sc += _rng.randf_range(-0.35, 0.35)

		if sc > best_score:
			best_score = sc
			best_dir = d

	return best_dir

func _tron_flood_fill(start: Vector2i, limit: int) -> int:
	if not _tron_is_free(start):
		return 0
	_bfs_stamp += 1
	if _bfs_stamp > 1000000:
		_bfs_seen.fill(0)
		_bfs_stamp = 1
	var stamp: int = _bfs_stamp
	var head_i: int = 0
	var tail_i: int = 0
	var s_idx: int = _tron_idx(start)
	_bfs_seen[s_idx] = stamp
	_bfs_queue[tail_i] = s_idx
	tail_i += 1
	var count: int = 0

	while head_i < tail_i and count < limit:
		var idx: int = _bfs_queue[head_i]
		head_i += 1
		count += 1
		var cx: int = idx % TRON_COLS
		var cy: int = idx / TRON_COLS

		if cx > 0:
			var ni: int = idx - 1
			if tron_grid[ni] == 0 and _bfs_seen[ni] != stamp:
				_bfs_seen[ni] = stamp
				_bfs_queue[tail_i] = ni
				tail_i += 1
		if cx + 1 < TRON_COLS:
			var ni: int = idx + 1
			if tron_grid[ni] == 0 and _bfs_seen[ni] != stamp:
				_bfs_seen[ni] = stamp
				_bfs_queue[tail_i] = ni
				tail_i += 1
		if cy > 0:
			var ni: int = idx - TRON_COLS
			if tron_grid[ni] == 0 and _bfs_seen[ni] != stamp:
				_bfs_seen[ni] = stamp
				_bfs_queue[tail_i] = ni
				tail_i += 1
		if cy + 1 < TRON_ROWS:
			var ni: int = idx + TRON_COLS
			if tron_grid[ni] == 0 and _bfs_seen[ni] != stamp:
				_bfs_seen[ni] = stamp
				_bfs_queue[tail_i] = ni
				tail_i += 1
	return count

func _step_tron(dt: float) -> void:
	tron_round_elapsed += dt
	_poll_tron_boost_inputs(dt)

	var step1: float = TRON_BOOST_STEP if p1_boosting else TRON_BASE_STEP
	var step2: float = TRON_BOOST_STEP if p2_boosting else TRON_BASE_STEP
	p1_accum += dt
	p2_accum += dt

	var move1: bool = p1_accum >= step1
	var move2: bool = p2_accum >= step2
	if not move1 and not move2:
		return

	var next1: Vector2i = p1_pos
	var next2: Vector2i = p2_pos
	if move1:
		p1_accum -= step1
		if not p1_queue.is_empty():
			var qd: Vector2i = p1_queue[0]
			p1_queue.remove_at(0)
			if qd != -p1_dir:
				p1_dir = qd
		p1_prev = p1_pos
		next1 = p1_pos + p1_dir

	if move2:
		p2_accum -= step2
		if mode == Mode.TRON_AI:
			p2_dir = _ai_choose_tron_dir()
		elif not p2_queue.is_empty():
			var qd2: Vector2i = p2_queue[0]
			p2_queue.remove_at(0)
			if qd2 != -p2_dir:
				p2_dir = qd2
		p2_prev = p2_pos
		next2 = p2_pos + p2_dir

	var p1_crashed := false
	var p2_crashed := false

	# Simultaneous head-on collision check
	if move1 and move2 and next1 == next2:
		p1_crashed = true
		p2_crashed = true
	else:
		if move1 and not _tron_is_free(next1):
			p1_crashed = true
		if move2 and not _tron_is_free(next2):
			p2_crashed = true

	if move1 and not p1_crashed:
		p1_pos = next1
		p1_trail.append(p1_pos)
		tron_grid[_tron_idx(p1_pos)] = 1
	if move2 and not p2_crashed:
		p2_pos = next2
		p2_trail.append(p2_pos)
		tron_grid[_tron_idx(p2_pos)] = 2

	if p1_crashed or p2_crashed:
		_finish_tron_round(p1_crashed, p2_crashed)

func _finish_tron_round(p1_crashed: bool, p2_crashed: bool) -> void:
	shake = 13.0
	sfx.play_explosion()
	if p1_crashed:
		p1_alive = false
		_spawn_particles(_cell_center(p1_pos), COL_CYAN, 30, 280.0)
		_spawn_ring(_cell_center(p1_pos), COL_CYAN, _cell_size * 0.4, _cell_size * 4.5, 0.55)
	if p2_crashed:
		p2_alive = false
		_spawn_particles(_cell_center(p2_pos), COL_MAGENTA, 30, 280.0)
		_spawn_ring(_cell_center(p2_pos), COL_MAGENTA, _cell_size * 0.4, _cell_size * 4.5, 0.55)

	var p2_name: String = "FROST AI" if mode == Mode.TRON_AI else "PLAYER 2"
	if p1_crashed and p2_crashed:
		round_banner = "HEAD-ON COLLISION — DRAW!"
		round_banner_col = COL_GOLD
		flash_col = COL_GOLD
		flash_alpha = 0.28
		sfx.play_hit()
	elif p2_crashed:
		p1_wins += 1
		tron_fastest_round = minf(tron_fastest_round, tron_round_elapsed)
		round_banner = "CYAN (P1) WINS ROUND %d!" % tron_round
		round_banner_col = COL_CYAN
		flash_col = COL_CYAN
		flash_alpha = 0.25
		sfx.play_score(1.15)
	else:
		p2_wins += 1
		tron_fastest_round = minf(tron_fastest_round, tron_round_elapsed)
		round_banner = "%s WINS ROUND %d!" % [p2_name, tron_round]
		round_banner_col = COL_MAGENTA
		flash_col = COL_MAGENTA
		flash_alpha = 0.25
		sfx.play_hit()

	if p1_wins >= TRON_WIN_ROUNDS or p2_wins >= TRON_WIN_ROUNDS:
		match_winner = 1 if p1_wins >= TRON_WIN_ROUNDS else 2
		state = State.GAME_OVER
		if match_winner == 1 or mode == Mode.TRON_2P:
			sfx.play_win()
		else:
			sfx.play_lose()
	else:
		round_over_t = 1.65
		state = State.ROUND_OVER

func _advance_from_round_over() -> void:
	tron_round += 1
	_init_tron_round()

# ==============================================================================
# UPDATE LOOP
# ==============================================================================

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_step(dt)
	queue_redraw()

func _step(dt: float) -> void:
	elapsed += dt
	_update_layout()
	_poll_gamepad_sticks()

	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	if shake > 0.0:
		shake = maxf(0.0, shake - 28.0 * dt)
	if flash_alpha > 0.0:
		flash_alpha = maxf(0.0, flash_alpha - 1.2 * dt)

	# Ambient star drift
	for s in stars:
		var nv: float = float(s["v"]) + float(s["spd"]) * dt
		if nv > 1.0:
			nv -= 1.0
			s["u"] = _rng.randf()
		s["v"] = nv

	# Step particles
	var pi: int = particles.size() - 1
	while pi >= 0:
		var pt: Dictionary = particles[pi]
		var life: float = float(pt["life"]) - dt
		if life <= 0.0:
			particles.remove_at(pi)
		else:
			pt["life"] = life
			var vel: Vector2 = pt["vel"] as Vector2
			pt["pos"] = (pt["pos"] as Vector2) + vel * dt
			pt["vel"] = vel * (1.0 - 2.6 * dt)
		pi -= 1

	# Step expanding shockwave rings
	var ri: int = rings.size() - 1
	while ri >= 0:
		var rg: Dictionary = rings[ri]
		var life: float = float(rg["life"]) - dt
		if life <= 0.0:
			rings.remove_at(ri)
		else:
			rg["life"] = life
		ri -= 1

	# Step floating score popups
	var fi: int = popups.size() - 1
	while fi >= 0:
		var fl: Dictionary = popups[fi]
		var life: float = float(fl["life"]) - dt
		if life <= 0.0:
			popups.remove_at(fi)
		else:
			fl["life"] = life
			var p: Vector2 = fl["pos"] as Vector2
			p.y -= 34.0 * dt
			fl["pos"] = p
		fi -= 1

	if state == State.COUNTDOWN:
		countdown_t -= dt
		if countdown_t <= 0.0:
			countdown_t = 0.0
			state = State.PLAYING
			sfx.play_powerup()
		return

	if state == State.ROUND_OVER:
		round_over_t -= dt
		if round_over_t <= 0.0:
			_advance_from_round_over()
		return

	if state != State.PLAYING:
		return

	if mode == Mode.SNAKE_1P:
		_step_snake_frame(dt)
	else:
		_step_tron(dt)

func _step_snake_frame(dt: float) -> void:
	if combo_timer > 0.0:
		combo_timer -= dt
		if combo_timer <= 0.0:
			combo = 0
	if slow_t > 0.0:
		slow_t = maxf(0.0, slow_t - dt)
	if aurora_t > 0.0:
		aurora_t = maxf(0.0, aurora_t - dt)

	if krill_active:
		krill_timer -= dt
		if krill_timer <= 0.0:
			krill_active = false
	if powerup_active:
		powerup_timer -= dt
		if powerup_timer <= 0.0:
			powerup_active = false

	if stage_grace_t > 0.0:
		stage_grace_t -= dt
		if stage_grace_t <= 0.0:
			stage_grace_t = 0.0
			_solidify_pending_pillars()

	var interval: float = _snake_tick_interval()
	snake_accum += dt
	while snake_accum >= interval and state == State.PLAYING:
		snake_accum -= interval
		_step_snake_tick()
		interval = _snake_tick_interval()

# ==============================================================================
# VFX HELPERS
# ==============================================================================

func _cell_center(c: Vector2i) -> Vector2:
	return _board_rect.position + Vector2((float(c.x) + 0.5) * _cell_size, (float(c.y) + 0.5) * _cell_size)

func _spawn_particles(pos: Vector2, col: Color, count: int, spd: float) -> void:
	for _i in count:
		var ang: float = _rng.randf() * TAU
		var mag: float = _rng.randf_range(spd * 0.25, spd)
		var ml: float = _rng.randf_range(0.28, 0.65)
		particles.append({
			"pos": pos,
			"vel": Vector2(cos(ang), sin(ang)) * mag,
			"col": col.lightened(_rng.randf_range(-0.1, 0.35)),
			"r": _rng.randf_range(2.0, 4.6),
			"life": ml,
			"max_life": ml,
		})

func _spawn_ring(pos: Vector2, col: Color, r0: float, r1: float, dur: float) -> void:
	rings.append({
		"pos": pos,
		"col": col,
		"r0": r0,
		"r1": r1,
		"life": dur,
		"max_life": dur,
	})

func _spawn_popup(pos: Vector2, txt: String, col: Color) -> void:
	popups.append({
		"pos": pos,
		"text": txt,
		"col": col,
		"life": 1.05,
	})

func _spawn_magnet_arc(from_pos: Vector2, to_pos: Vector2, col: Color) -> void:
	for i in 6:
		var t: float = float(i + 1) / 7.0
		var p: Vector2 = from_pos.lerp(to_pos, t)
		particles.append({
			"pos": p,
			"vel": (to_pos - from_pos).normalized() * 60.0,
			"col": col,
			"r": 2.8,
			"life": 0.26,
			"max_life": 0.26,
		})

# ==============================================================================
# RENDERING
# ==============================================================================

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO

	# 1. Deep Polar Midnight Backdrop + Aurora Ribbons + Snow/Star Dust
	draw_rect(Rect2(Vector2.ZERO, vp), COL_BG)
	_draw_aurora_backdrop(vp)

	# 2. Arena + High-Contrast Frosted Grid
	var arena := Rect2(_board_rect.position + sh, _board_rect.size)
	_draw_arena_grid(arena)

	# 3. Mode-specific World Rendering
	if state == State.TITLE:
		_draw_title_demo_serpent(arena)
	elif mode == Mode.SNAKE_1P:
		_draw_snake_world(sh)
	else:
		_draw_tron_world(sh)

	# 4. Particles, Shockwave Rings & Floating Popups
	for rg in rings:
		var ml: float = maxf(0.001, float(rg["max_life"]))
		var frac: float = 1.0 - float(rg["life"]) / ml
		var rad: float = lerpf(float(rg["r0"]), float(rg["r1"]), frac)
		var rc: Color = rg["col"] as Color
		rc.a = (1.0 - frac) * 0.85
		draw_arc((rg["pos"] as Vector2) + sh, rad, 0.0, TAU, 28, rc, 2.5)

	for pt in particles:
		var pc: Color = pt["col"] as Color
		pc.a = clampf(float(pt["life"]) / maxf(0.001, float(pt["max_life"])), 0.0, 1.0)
		draw_circle((pt["pos"] as Vector2) + sh, float(pt["r"]), pc)

	for fl in popups:
		var fc: Color = fl["col"] as Color
		fc.a = clampf(float(fl["life"]) * 1.4, 0.0, 1.0)
		_draw_centered((fl["pos"] as Vector2) + sh, str(fl["text"]), 14, fc)

	# Screen flash overlay
	if flash_alpha > 0.01:
		draw_rect(arena, Color(flash_col.r, flash_col.g, flash_col.b, flash_alpha))

	# 5. Top HUD & Bottom Controls Footer
	_draw_hud(vp)
	_draw_footer(vp)

	# 6. State Overlays (Title, Countdown, Pause, Round Over, Game Over)
	if state == State.TITLE:
		_draw_title_overlay(vp)
	elif state == State.COUNTDOWN:
		_draw_countdown_overlay(arena)
	elif state == State.PAUSED:
		_draw_simple_overlay(vp, "PAUSED", "P / Space: Resume  ·  R: Restart  ·  Esc: Title Screen  ·  G: Remix in Godot", COL_CYAN)
	elif state == State.ROUND_OVER:
		_draw_simple_overlay(vp, round_banner, "Score  P1 %d  —  %d %s\nNext round starting... (Space / Enter to continue)" % [
			p1_wins, p2_wins, "AI" if mode == Mode.TRON_AI else "P2"
		], round_banner_col)
	elif state == State.GAME_OVER:
		_draw_game_over_overlay(vp)

func _draw_aurora_backdrop(vp: Vector2) -> void:
	for a in 3:
		var pts := PackedVector2Array()
		for i in 18:
			var x: float = float(i) / 17.0 * vp.x
			var base_y: float = vp.y * (0.18 + float(a) * 0.24)
			var wave: float = sin(float(i) * 0.48 + elapsed * (0.55 + float(a) * 0.25) + float(a) * 1.7) * 34.0
			pts.append(Vector2(x, base_y + wave))
		var col := Color(0.14, 0.88, 0.72, 0.055)
		if a == 1:
			col = Color(0.24, 0.54, 1.0, 0.05)
		elif a == 2:
			col = Color(0.68, 0.24, 0.84, 0.04)
		draw_polyline(pts, col, 42.0)

	for s in stars:
		var sx: float = float(s["u"]) * vp.x
		var sy: float = float(s["v"]) * vp.y
		var tw: float = 0.30 + 0.35 * sin(elapsed * 2.4 + float(s["ph"]))
		draw_circle(Vector2(sx, sy), float(s["r"]), Color(0.80, 0.94, 1.0, tw))

func _draw_arena_grid(arena: Rect2) -> void:
	draw_rect(arena, COL_ARENA)

	# Subtle aurora pulse sweeping across grid
	var pulse_x: float = arena.position.x + fmod(elapsed * 95.0, arena.size.x + 240.0) - 120.0
	var strip_l: float = maxf(arena.position.x, pulse_x - 70.0)
	var strip_r: float = minf(arena.end.x, pulse_x + 70.0)
	if strip_r > strip_l:
		var pulse_col := Color(0.24, 0.92, 0.82, 0.045) if aurora_t <= 0.0 else Color(0.32, 1.0, 0.74, 0.11)
		draw_rect(Rect2(strip_l, arena.position.y, strip_r - strip_l, arena.size.y), pulse_col)

	var cols: int = _current_cols()
	var rows: int = _current_rows()
	var grid_col := COL_GRID
	if aurora_t > 0.0:
		grid_col = Color(0.24, 0.72, 0.62, 0.40)
	elif slow_t > 0.0:
		grid_col = Color(0.42, 0.68, 0.96, 0.42)

	for c in range(1, cols):
		var x: float = arena.position.x + float(c) * _cell_size
		draw_line(Vector2(x, arena.position.y), Vector2(x, arena.end.y), grid_col, 1.0)
	for r in range(1, rows):
		var y: float = arena.position.y + float(r) * _cell_size
		draw_line(Vector2(arena.position.x, y), Vector2(arena.end.x, y), grid_col, 1.0)

	# Glowing neon border
	var border_col: Color = COL_BORDER
	if mode == Mode.SNAKE_1P:
		if aurora_t > 0.0:
			border_col = COL_AURORA
		elif slow_t > 0.0:
			border_col = COL_CRYO
	draw_rect(arena.grow(4.0), Color(border_col.r, border_col.g, border_col.b, 0.18), false, 6.0)
	draw_rect(arena, border_col, false, 2.2)

func _draw_title_demo_serpent(arena: Rect2) -> void:
	# Ambient animated neon serpent coiling smoothly behind title cards
	var segs: int = 24
	var pts := PackedVector2Array()
	for i in segs:
		var t: float = elapsed * 1.4 - float(i) * 0.16
		var px: float = arena.position.x + arena.size.x * (0.5 + 0.36 * cos(t * 0.68))
		var py: float = arena.position.y + arena.size.y * (0.54 + 0.30 * sin(t * 1.05))
		pts.append(Vector2(px, py))
	for i in range(segs - 1, -1, -1):
		var frac: float = 1.0 - float(i) / float(segs)
		var rad: float = lerpf(4.0, 12.0, frac)
		var col: Color = Color(0.10, 0.56, 0.78).lerp(COL_CYAN, frac)
		draw_circle(pts[i], rad * 1.45, Color(col.r, col.g, col.b, 0.16))
		draw_circle(pts[i], rad, col)

func _draw_snake_world(sh: Vector2) -> void:
	# 1. Pending telegraphed ice pillars (stage transition grace)
	if not pending_pillars.is_empty():
		var pulse: float = 0.25 + 0.25 * sin(elapsed * 14.0)
		for k in pending_pillars.keys():
			var c: Vector2i = k as Vector2i
			var r := Rect2(_board_rect.position + sh + Vector2(float(c.x) * _cell_size, float(c.y) * _cell_size), Vector2(_cell_size, _cell_size)).grow(-2.0)
			draw_rect(r, Color(0.55, 0.90, 1.0, pulse))
			draw_rect(r, Color(0.85, 0.98, 1.0, 0.7), false, 1.4)

	# 2. Solid symmetric ice pillars
	for k in pillars.keys():
		var c: Vector2i = k as Vector2i
		var r := Rect2(_board_rect.position + sh + Vector2(float(c.x) * _cell_size, float(c.y) * _cell_size), Vector2(_cell_size, _cell_size)).grow(-1.5)
		draw_rect(r, Color(0.28, 0.66, 0.90))
		draw_rect(Rect2(r.position, Vector2(r.size.x, r.size.y * 0.28)), Color(0.76, 0.95, 1.0, 0.85))
		draw_rect(Rect2(r.position + Vector2(0.0, r.size.y * 0.76), Vector2(r.size.x, r.size.y * 0.24)), Color(0.12, 0.30, 0.50))
		draw_rect(r, Color(0.82, 0.96, 1.0, 0.85), false, 1.3)
		# Crisp crystal diagonal glint
		draw_line(r.position + Vector2(4.0, r.size.y - 4.0), r.position + Vector2(r.size.x - 4.0, 4.0), Color(0.92, 0.99, 1.0, 0.45), 1.4)

	# 3. Linked Warp Portals (Blue & Orange spinning vortexes)
	_draw_portal(_cell_center(portal_a) + sh, COL_PORTAL_A, 1.0)
	_draw_portal(_cell_center(portal_b) + sh, COL_PORTAL_B, -1.0)

	# 4. Silver Fish collectible
	_draw_fish(_cell_center(fish_pos) + sh, false, 1.0)

	# 5. Timed Golden Krill collectible
	if krill_active:
		var k_frac: float = clampf(krill_timer / krill_max_time, 0.0, 1.0)
		_draw_fish(_cell_center(krill_pos) + sh, true, k_frac)

	# 6. Power-up collectible (Cryo Slow or Aurora 2x Magnet)
	if powerup_active:
		_draw_powerup_item(_cell_center(powerup_pos) + sh, powerup_kind, clampf(powerup_timer / powerup_max_time, 0.0, 1.0))

	# 7. Smoothly interpolated Frost Serpent!
	_draw_frost_serpent(sh)

func _draw_portal(pos: Vector2, col: Color, spin_dir: float) -> void:
	var r: float = _cell_size * 0.44
	var pulse: float = 0.88 + 0.12 * sin(elapsed * 7.0)
	draw_circle(pos, r * 1.45 * pulse, Color(col.r, col.g, col.b, 0.16))
	draw_circle(pos, r * 0.95, Color(0.03, 0.08, 0.16))
	draw_arc(pos, r * 0.95, 0.0, TAU, 24, col, 2.6)
	for arm in 3:
		var a0: float = elapsed * 3.4 * spin_dir + float(arm) * (TAU / 3.0)
		draw_arc(pos, r * 0.62, a0, a0 + 1.15, 10, col.lightened(0.42), 2.0)
	draw_circle(pos, r * 0.24 * pulse, Color.WHITE)

func _draw_fish(pos: Vector2, is_golden: bool, timer_frac: float) -> void:
	var bob: float = sin(elapsed * 6.0 + (2.0 if is_golden else 0.0)) * (_cell_size * 0.08)
	var p: Vector2 = pos + Vector2(0.0, bob)
	var s: float = _cell_size * (0.44 if is_golden else 0.36)
	var col: Color = COL_GOLD if is_golden else Color(0.76, 0.93, 1.0)
	var fin: Color = Color(1.0, 0.58, 0.14) if is_golden else Color(0.36, 0.78, 0.98)

	# Glow + radial timer ring for Golden Krill
	draw_circle(p, s * 1.55, Color(col.r, col.g, col.b, 0.22 if is_golden else 0.15))
	if is_golden:
		draw_arc(pos, _cell_size * 0.56, -PI * 0.5, -PI * 0.5 + TAU * timer_frac, 24, COL_GOLD, 2.2)

	# Tail fin
	var tail := PackedVector2Array([
		p + Vector2(-s * 0.65, 0.0),
		p + Vector2(-s * 1.25, -s * 0.55),
		p + Vector2(-s * 1.25, s * 0.55),
	])
	draw_colored_polygon(tail, fin)

	# Fish body (sleek diamond/ellipse approximation)
	var body := PackedVector2Array([
		p + Vector2(s * 0.95, 0.0),
		p + Vector2(s * 0.25, -s * 0.58),
		p + Vector2(-s * 0.75, 0.0),
		p + Vector2(s * 0.25, s * 0.58),
	])
	draw_colored_polygon(body, col)
	draw_circle(p + Vector2(s * 0.15, -s * 0.14), s * 0.25, Color(1.0, 1.0, 1.0, 0.65))
	# Cute eye
	draw_circle(p + Vector2(s * 0.45, -s * 0.10), maxf(1.6, s * 0.16), Color(0.05, 0.09, 0.18))

func _draw_powerup_item(pos: Vector2, kind: String, timer_frac: float) -> void:
	var col: Color = COL_AURORA if kind == "aurora" else COL_CRYO
	var r: float = _cell_size * 0.42
	var pulse: float = 0.88 + 0.14 * sin(elapsed * 8.0)
	draw_circle(pos, r * 1.65 * pulse, Color(col.r, col.g, col.b, 0.22))
	draw_arc(pos, _cell_size * 0.56, -PI * 0.5, -PI * 0.5 + TAU * timer_frac, 24, col, 2.0)

	if kind == "slow":
		# Snowflake crystal icon
		for i in 3:
			var ang: float = elapsed * 0.9 + float(i) * (PI / 3.0)
			var dv := Vector2(cos(ang), sin(ang)) * r
			draw_line(pos - dv, pos + dv, Color.WHITE, 2.2)
		draw_circle(pos, r * 0.30, col)
	else:
		# Aurora 2x diamond prism
		var pts := PackedVector2Array([
			pos + Vector2(0.0, -r),
			pos + Vector2(r * 0.85, 0.0),
			pos + Vector2(0.0, r),
			pos + Vector2(-r * 0.85, 0.0),
		])
		draw_colored_polygon(pts, col)
		draw_polyline(pts, Color.WHITE, 1.5)
		_draw_centered(pos + Vector2(0.0, 4.5), "2x", 11, Color(0.02, 0.10, 0.14))

func _draw_frost_serpent(sh: Vector2) -> void:
	var n: int = snake_cells.size()
	if n == 0:
		return
	var interval: float = _snake_tick_interval()
	var alpha: float = clampf(snake_accum / maxf(0.001, interval), 0.0, 1.0)

	# Compute interpolated world centers for every segment (portal-safe!)
	var centers: Array[Vector2] = []
	for i in n:
		var curr: Vector2i = snake_cells[i]
		var prev: Vector2i = prev_snake_cells[i] if i < prev_snake_cells.size() else curr
		var p: Vector2 = _cell_center(curr)
		if absi(curr.x - prev.x) + absi(curr.y - prev.y) == 1:
			p = _cell_center(prev).lerp(p, alpha)
		centers.append(p + sh)

	var base_head_col: Color = COL_AURORA if aurora_t > 0.0 else (COL_CRYO if slow_t > 0.0 else COL_CYAN)
	var base_tail_col: Color = Color(0.10, 0.62, 0.56) if aurora_t > 0.0 else Color(0.08, 0.42, 0.72)

	# Draw Aurora Magnet aura around head when active
	if aurora_t > 0.0:
		var mag_pulse: float = 0.85 + 0.15 * sin(elapsed * 10.0)
		draw_arc(centers[0], _cell_size * 2.15 * mag_pulse, 0.0, TAU, 32, Color(COL_AURORA.r, COL_AURORA.g, COL_AURORA.b, 0.35), 2.0)

	# Draw connecting body segments from tail to head so head overlaps cleanly
	for i in range(n - 1, 0, -1):
		var frac: float = 1.0 - float(i) / float(maxi(1, n))
		var seg_r: float = _cell_size * lerpf(0.24, 0.44, pow(frac, 0.65))
		var col: Color = base_tail_col.lerp(base_head_col, frac)
		var p_curr: Vector2 = centers[i]
		var p_next: Vector2 = centers[i - 1]
		var dist_sq: float = p_curr.distance_squared_to(p_next)

		# Only connect consecutive segments if they didn't split across a warp portal
		if dist_sq < (_cell_size * 2.2) * (_cell_size * 2.2):
			draw_line(p_curr, p_next, Color(col.r, col.g, col.b, 0.24), seg_r * 2.65)
			draw_line(p_curr, p_next, col, seg_r * 1.92)
			draw_line(p_curr, p_next, col.lightened(0.45), seg_r * 0.52)

		draw_circle(p_curr, seg_r * 1.32, Color(col.r, col.g, col.b, 0.22))
		draw_circle(p_curr, seg_r, col)
		draw_circle(p_curr, seg_r * 0.38, col.lightened(0.55))

	# Draw Frost-Dragon / Penguin-Crowned Serpent Head
	var hp: Vector2 = centers[0]
	var hr: float = _cell_size * 0.48
	var fwd := Vector2(float(snake_dir.x), float(snake_dir.y))
	var perp := Vector2(-fwd.y, fwd.x)

	# Outer head aura
	draw_circle(hp, hr * 1.55, Color(base_head_col.r, base_head_col.g, base_head_col.b, 0.26))

	# Frost crest horns on back of head
	for side in [-1.0, 1.0]:
		var horn := PackedVector2Array([
			hp - fwd * (hr * 0.25) + perp * (side * hr * 0.48),
			hp - fwd * (hr * 1.08) + perp * (side * hr * 0.92),
			hp - fwd * (hr * 0.72) + perp * (side * hr * 0.25),
		])
		draw_colored_polygon(horn, base_head_col.lightened(0.45))

	# Cute frost breath / tongue flicker when near food
	var near_food: bool = _chebyshev(snake_cells[0], fish_pos) <= 3 or (krill_active and _chebyshev(snake_cells[0], krill_pos) <= 3)
	if near_food or sin(elapsed * 8.0) > 0.75:
		var t_tip: Vector2 = hp + fwd * (hr * 1.48)
		draw_line(hp + fwd * (hr * 0.8), t_tip, Color(0.86, 0.98, 1.0), 2.0)
		draw_line(t_tip, t_tip + fwd * (hr * 0.25) + perp * (hr * 0.22), Color(0.86, 0.98, 1.0), 1.5)
		draw_line(t_tip, t_tip + fwd * (hr * 0.25) - perp * (hr * 0.22), Color(0.86, 0.98, 1.0), 1.5)

	# Main head & snout
	draw_circle(hp, hr, base_head_col)
	draw_circle(hp + fwd * (hr * 0.24), hr * 0.76, base_head_col.lightened(0.25))
	draw_circle(hp + fwd * (hr * 0.12), hr * 0.52, Color(0.90, 0.99, 1.0, 0.75))

	# Expressive glowing eyes
	var eye_r: float = maxf(2.4, hr * (0.28 if near_food else 0.23))
	for side in [-1.0, 1.0]:
		var ep: Vector2 = hp + fwd * (hr * 0.30) + perp * (side * hr * 0.46)
		draw_circle(ep, eye_r * 1.25, Color(0.03, 0.10, 0.20))
		draw_circle(ep + fwd * (eye_r * 0.25), eye_r * 0.55, Color.WHITE)

# ==============================================================================
# ICE-CYCLES (TRON) RENDERING
# ==============================================================================

func _draw_tron_world(sh: Vector2) -> void:
	_draw_tron_cycle(p1_trail, p1_prev, p1_pos, p1_dir, p1_accum, p1_boosting, p1_alive, COL_CYAN, Color(0.76, 0.99, 1.0), sh)
	_draw_tron_cycle(p2_trail, p2_prev, p2_pos, p2_dir, p2_accum, p2_boosting, p2_alive, COL_MAGENTA, Color(1.0, 0.84, 0.58), sh)

func _draw_tron_cycle(trail: Array[Vector2i], prev_c: Vector2i, curr_c: Vector2i, dir: Vector2i, accum: float, boosting: bool, alive: bool, col: Color, core_col: Color, sh: Vector2) -> void:
	if trail.is_empty():
		return
	var step_int: float = TRON_BOOST_STEP if boosting else TRON_BASE_STEP
	var frac: float = clampf(accum / maxf(0.001, step_int), 0.0, 1.0) if (state == State.PLAYING and alive) else 1.0

	var pts := PackedVector2Array()
	for i in trail.size():
		if i == trail.size() - 1 and trail.size() > 1 and state == State.PLAYING and alive:
			pts.append(_cell_center(prev_c).lerp(_cell_center(curr_c), frac) + sh)
		else:
			pts.append(_cell_center(trail[i]) + sh)

	var beam_w: float = maxf(3.0, _cell_size * 0.36)
	if pts.size() >= 2:
		# Outer neon wall bloom
		draw_polyline(pts, Color(col.r, col.g, col.b, 0.26), beam_w * 2.8)
		# Main light-wall beam
		draw_polyline(pts, col, beam_w * 1.15)
		# Razor-bright white-tinted core
		draw_polyline(pts, core_col, beam_w * 0.42)

	# Light-cycle sleek nose craft
	var hp: Vector2 = pts[pts.size() - 1]
	if alive:
		var fwd := Vector2(float(dir.x), float(dir.y))
		var perp := Vector2(-fwd.y, fwd.x)
		var r: float = maxf(5.5, _cell_size * 0.52)
		if boosting:
			draw_circle(hp - fwd * (r * 0.6), r * 1.45, Color(col.r, col.g, col.b, 0.35))
			draw_circle(hp - fwd * (r * 0.9), r * 0.65, Color(1.0, 0.95, 0.72, 0.9))
		draw_circle(hp, r * 1.35, Color(col.r, col.g, col.b, 0.24))
		var ship := PackedVector2Array([
			hp + fwd * (r * 1.15),
			hp - fwd * (r * 0.75) + perp * (r * 0.72),
			hp - fwd * (r * 0.42),
			hp - fwd * (r * 0.75) - perp * (r * 0.72),
		])
		draw_colored_polygon(ship, col)
		draw_polyline(ship, Color.WHITE, 1.4)
		draw_circle(hp + fwd * (r * 0.22), r * 0.28, Color.WHITE)

		# During countdown, draw pulsing directional guide chevrons
		if state == State.COUNTDOWN:
			var cp: float = 0.5 + 0.5 * sin(elapsed * 14.0)
			for k in range(1, 4):
				var ap: Vector2 = hp + fwd * (_cell_size * (float(k) * 1.15 + 0.4))
				var c_col := Color(col.r, col.g, col.b, (0.95 - float(k) * 0.22) * cp)
				draw_line(ap - fwd * 5.0 + perp * 5.0, ap, c_col, 2.2)
				draw_line(ap - fwd * 5.0 - perp * 5.0, ap, c_col, 2.2)

# ==============================================================================
# HUD, FOOTER & OVERLAYS
# ==============================================================================

func _draw_hud(vp: Vector2) -> void:
	draw_rect(Rect2(0.0, 0.0, vp.x, _hud_h), Color(0.014, 0.030, 0.066, 0.94))
	draw_line(Vector2(0.0, _hud_h), Vector2(vp.x, _hud_h), Color(0.24, 0.72, 0.96, 0.45), 1.5)

	var left_x: float = _board_rect.position.x
	var right_x: float = _board_rect.end.x
	var mid_y: float = _hud_h * 0.62

	if state == State.TITLE:
		draw_string(_font, Vector2(left_x, mid_y), "FROST SERPENT", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, COL_CYAN)
		var best_str: String = "SNAKE BEST %05d" % best_score
		var bw: float = _font.get_string_size(best_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		draw_string(_font, Vector2(right_x - bw, mid_y), best_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, COL_GOLD)
		return

	if mode == Mode.SNAKE_1P:
		var info: String = "SCORE %05d   BEST %05d   STAGE %d   FISH %d/%d" % [
			score, best_score, stage, fish_eaten % FISH_PER_STAGE, FISH_PER_STAGE
		]
		draw_string(_font, Vector2(left_x, mid_y), info, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)

		# Active power-up & combo pills on right
		var rx: float = right_x
		if sfx.muted:
			rx = _draw_hud_pill(rx, mid_y, "MUTED", Color(1.0, 0.45, 0.45))
		if aurora_t > 0.0:
			rx = _draw_hud_pill(rx, mid_y, "AURORA 2x %.1fs" % aurora_t, COL_AURORA)
		if slow_t > 0.0:
			rx = _draw_hud_pill(rx, mid_y, "CRYO SLOW %.1fs" % slow_t, COL_CRYO)
		if combo >= 2:
			rx = _draw_hud_pill(rx, mid_y, "COMBO x%d" % combo, COL_GOLD)
		if stage_grace_t > 0.0:
			_draw_hud_pill(rx, mid_y, "ICE PILLARS FORMING!", COL_CRYO)
	else:
		# Ice-Cycles Best-of-5 Scoreboard + Dual Turbo Boost Meters!
		var p2_label: String = "AI" if mode == Mode.TRON_AI else "P2"
		draw_string(_font, Vector2(left_x, mid_y - 4.0), "P1 CYAN", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, COL_CYAN)
		_draw_boost_bar(Rect2(left_x, mid_y + 4.0, 128.0, 9.0), p1_boost, p1_boosting, p1_boost_locked, COL_CYAN)

		# Center round pips (Best of 5 -> first to 3)
		var cx: float = vp.x * 0.5
		_draw_centered(Vector2(cx, mid_y - 9.0), "ICE-CYCLES  ·  ROUND %d  (FIRST TO %d)" % [tron_round, TRON_WIN_ROUNDS], 13, Color(0.84, 0.94, 1.0))
		for i in TRON_WIN_ROUNDS:
			var px1: float = cx - 34.0 - float(i) * 18.0
			var filled1: bool = i < p1_wins
			draw_circle(Vector2(px1, mid_y + 9.0), 5.5, COL_CYAN if filled1 else Color(0.15, 0.26, 0.38))
			draw_arc(Vector2(px1, mid_y + 9.0), 5.5, 0.0, TAU, 16, COL_CYAN, 1.2)

			var px2: float = cx + 34.0 + float(i) * 18.0
			var filled2: bool = i < p2_wins
			draw_circle(Vector2(px2, mid_y + 9.0), 5.5, COL_MAGENTA if filled2 else Color(0.28, 0.14, 0.26))
			draw_arc(Vector2(px2, mid_y + 9.0), 5.5, 0.0, TAU, 16, COL_MAGENTA, 1.2)
		_draw_centered(Vector2(cx, mid_y + 13.0), "%d - %d" % [p1_wins, p2_wins], 13, Color.WHITE)

		var p2_txt: String = "%s MAGENTA" % p2_label
		var p2_w: float = _font.get_string_size(p2_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		draw_string(_font, Vector2(right_x - p2_w, mid_y - 4.0), p2_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, COL_MAGENTA)
		_draw_boost_bar(Rect2(right_x - 128.0, mid_y + 4.0, 128.0, 9.0), p2_boost, p2_boosting, p2_boost_locked, COL_MAGENTA)

func _draw_hud_pill(right_x: float, mid_y: float, txt: String, col: Color) -> float:
	var tw: float = _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 16.0
	var pr := Rect2(right_x - tw, mid_y - 16.0, tw, 22.0)
	draw_rect(pr, Color(col.r, col.g, col.b, 0.20))
	draw_rect(pr, col, false, 1.3)
	draw_string(_font, pr.position + Vector2(8.0, 15.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)
	return pr.position.x - 8.0

func _draw_boost_bar(rect: Rect2, val: float, active: bool, locked: bool, col: Color) -> void:
	draw_rect(rect, Color(0.06, 0.12, 0.22))
	var fill_col: Color = Color(0.65, 0.35, 0.35) if locked else (col.lightened(0.45) if active else col)
	draw_rect(Rect2(rect.position, Vector2(rect.size.x * clampf(val, 0.0, 1.0), rect.size.y)), fill_col)
	draw_rect(rect, Color(col.r, col.g, col.b, 0.75), false, 1.1)

func _draw_footer(vp: Vector2) -> void:
	var fy: float = vp.y - 9.0
	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, fy), remix_notice, 12, COL_AURORA)
		return
	var hint: String = ""
	if state == State.TITLE:
		hint = "1 / 2 / 3 or Click Card to Play  ·  M: Mute  ·  F11: Fullscreen  ·  G: Remix in Godot"
	elif mode == Mode.SNAKE_1P:
		hint = "WASD / Arrows / Gamepad: Steer  ·  Portals Warp!  ·  P: Pause  ·  R: Restart  ·  M: Mute  ·  F11: Fullscreen  ·  G: Remix"
	elif mode == Mode.TRON_AI:
		hint = "WASD / Arrows: Steer  ·  Shift / Space: Turbo Boost  ·  P: Pause  ·  R: Restart  ·  Esc: Title  ·  F11: Fullscreen"
	else:
		hint = "P1: WASD + LShift Boost  ·  P2: Arrows + RShift Boost  ·  P: Pause  ·  R: Restart  ·  Esc: Title"
	_draw_centered(Vector2(vp.x * 0.5, fy), hint, 12, Color(0.68, 0.84, 0.96, 0.85))

func _draw_title_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(0.0, _hud_h, vp.x, vp.y - _hud_h), Color(0.01, 0.025, 0.06, 0.62))

	var title_y: float = clampf(vp.y * 0.20, 108.0, 165.0)
	_draw_centered(Vector2(vp.x * 0.5 + 2.0, title_y + 2.0), "FROST SERPENT", 42, Color(0.05, 0.35, 0.55, 0.8))
	_draw_centered(Vector2(vp.x * 0.5, title_y), "FROST SERPENT", 42, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, title_y + 32.0), "NEON-ARCTIC ARCADE SNAKE  &  TRON ICE-CYCLES", 15, COL_CYAN)

	var cards: Array[Dictionary] = [
		{
			"key": "1",
			"title": "FROST SERPENT",
			"sub": "1P DELUXE SNAKE",
			"desc": "Silver Fish, Golden Krill,\nCryo Slow, Aurora 2x Magnet,\nWarp Portals & Ice Pillars",
			"col": COL_CYAN,
		},
		{
			"key": "2",
			"title": "ICE-CYCLES vs AI",
			"sub": "1P TRON ARENA (BO5)",
			"desc": "Outsmart a flood-fill AI!\nLeave neon ice-walls & trigger\nTurbo Boost for sharp cutoffs",
			"col": COL_AURORA,
		},
		{
			"key": "3",
			"title": "2P ICE-CYCLES",
			"sub": "LOCAL MULTIPLAYER (BO5)",
			"desc": "P1 Cyan (WASD + LShift)\nvs P2 Magenta (Arrows + RShift)\nFirst to 3 rounds wins!",
			"col": COL_MAGENTA,
		},
	]

	for i in mini(3, _card_rects.size()):
		var r: Rect2 = _card_rects[i]
		var info: Dictionary = cards[i]
		var col: Color = info["col"] as Color
		var is_sel: bool = (i == selected_mode)
		var is_hov: bool = (i == hovered_card)
		var pulse: float = 0.78 + 0.22 * sin(elapsed * 5.0)

		if is_sel or is_hov:
			draw_rect(r.grow(4.0), Color(col.r, col.g, col.b, 0.20 * pulse))
		draw_rect(r, Color(0.035, 0.082, 0.165, 0.96) if is_sel else Color(0.025, 0.058, 0.120, 0.92))
		draw_rect(Rect2(r.position, Vector2(r.size.x, 5.0)), col)
		draw_rect(r, col if is_sel else Color(col.r, col.g, col.b, 0.45), false, 2.4 if is_sel else 1.4)

		# Key badge
		var badge := Rect2(r.position.x + 12.0, r.position.y + 14.0, 26.0, 24.0)
		draw_rect(badge, Color(col.r, col.g, col.b, 0.24))
		draw_rect(badge, col, false, 1.4)
		_draw_centered(badge.position + Vector2(13.0, 17.0), str(info["key"]), 14, col)

		var cx: float = r.position.x + r.size.x * 0.5
		_draw_centered(Vector2(cx, r.position.y + 56.0), str(info["title"]), 18, Color.WHITE)
		_draw_centered(Vector2(cx, r.position.y + 77.0), str(info["sub"]), 12, col)
		_draw_centered(Vector2(cx, r.position.y + 104.0), str(info["desc"]), 12, Color(0.82, 0.92, 1.0))

		if is_sel:
			_draw_centered(Vector2(cx, r.end.y - 14.0), "PRESS ENTER OR CLICK", 12, col.lightened(0.3))

	if not _card_rects.is_empty():
		var below_y: float = _card_rects[0].end.y + 30.0
		_draw_centered(Vector2(vp.x * 0.5, below_y), "Use 1 / 2 / 3, Left / Right + Space, or Click a Mode Card to Start", 14, Color(0.86, 0.95, 1.0))

func _draw_countdown_overlay(arena: Rect2) -> void:
	var cx: float = arena.position.x + arena.size.x * 0.5
	var cy: float = arena.position.y + arena.size.y * 0.44
	var box := Rect2(cx - 190.0, cy - 42.0, 380.0, 84.0)
	draw_rect(box, Color(0.025, 0.062, 0.135, 0.90))
	draw_rect(box, COL_CYAN, false, 2.0)
	var num: int = maxi(1, int(ceilf(countdown_t * 3.0)))
	_draw_centered(Vector2(cx, cy - 6.0), "ROUND %d  —  GET READY!" % tron_round, 20, Color.WHITE)
	_draw_centered(Vector2(cx, cy + 24.0), "%d" % num, 26, COL_GOLD)

func _draw_game_over_overlay(vp: Vector2) -> void:
	if mode == Mode.SNAKE_1P:
		var title: String = "GAME OVER"
		var sub: String = "%s\nScore %d  (Best %d)  ·  Stage %d  ·  Fish %d\nSpace / Enter / R: Play Again  ·  1 / 2 / 3: Switch Mode  ·  Esc: Title" % [
			snake_death_reason, score, best_score, stage, fish_eaten
		]
		_draw_simple_overlay(vp, title, sub, COL_CYAN)
	else:
		var p2_name: String = "FROST AI" if mode == Mode.TRON_AI else "PLAYER 2"
		var win_title: String = "CYAN (P1) WINS THE MATCH!" if match_winner == 1 else "%s WINS THE MATCH!" % p2_name
		var win_col: Color = COL_CYAN if match_winner == 1 else COL_MAGENTA
		var fast_str: String = "%.1fs" % tron_fastest_round if tron_fastest_round < 900.0 else "--"
		var sub: String = "Final Score: P1 %d  —  %d %s  ·  Fastest Round: %s\nSpace / Enter / R: Rematch  ·  1 / 2 / 3: Switch Mode  ·  Esc: Title" % [
			p1_wins, p2_wins, p2_name, fast_str
		]
		_draw_simple_overlay(vp, win_title, sub, win_col)

func _draw_simple_overlay(vp: Vector2, title: String, sub: String, accent: Color) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.028, 0.068, 0.66))
	var w: float = clampf(vp.x * 0.64, 480.0, 660.0)
	var h: float = 166.0
	var r := Rect2((vp.x - w) * 0.5, vp.y * 0.34, w, h)
	draw_rect(r, Color(0.032, 0.075, 0.155, 0.96))
	draw_rect(Rect2(r.position, Vector2(r.size.x, 5.0)), accent)
	draw_rect(r, accent, false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 46.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 84.0), sub, 14, Color(0.85, 0.94, 1.0))

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + float(idx) * float(sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
