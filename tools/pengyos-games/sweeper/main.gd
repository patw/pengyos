extends Node2D
## Snow Sweeper — Crisp arctic Minesweeper (Godot 4.8).
## Beginner (9x9, 10 mines), Intermediate (16x16, 40 mines), Expert (30x16, 99 mines).
## Guaranteed safe first click (3x3 clear zone), Flag -> ? -> Clear cycling,
## middle-click / satisfied-number chording, Pengy face expressions, LED counters,
## and full mouse + keyboard controls.
##
## Controls:
##   Left-Click / Space / Enter : Reveal tile (or chord on satisfied revealed number)
##   Right-Click / F            : Cycle Flag -> Question (?) -> Clear
##   Middle-Click / L+R Click   : Chord reveal around satisfied number
##   Arrows / WASD              : Move keyboard cursor
##   1 / 2 / 3                  : Beginner / Intermediate / Expert
##   R / F2 / Pengy Face        : Restart board
##   M: Mute · F11: Fullscreen · G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "sweeper"

enum State { READY, PLAYING, WON, LOST }

const CELL_HIDDEN := 0
const CELL_REVEALED := 1
const CELL_FLAGGED := 2
const CELL_QUESTION := 3

const DIFF_NAMES: Array[String] = ["beginner", "intermediate", "expert"]
const DIFF_LABELS: Array[String] = ["Beginner", "Intermediate", "Expert"]
const DIFF_SUBS: Array[String] = ["9×9 · 10", "16×16 · 40", "30×16 · 99"]
const DIFF_COLS: Array[int] = [9, 16, 30]
const DIFF_ROWS: Array[int] = [9, 16, 16]
const DIFF_MINES: Array[int] = [10, 40, 99]

const NUM_COLORS: Array[Color] = [
	Color(0.0, 0.0, 0.0, 0.0),      # 0 (unused)
	Color(0.30, 0.80, 1.00),        # 1: Ice Blue
	Color(0.26, 0.90, 0.52),        # 2: Aurora Mint
	Color(1.00, 0.36, 0.42),        # 3: Polar Coral
	Color(0.50, 0.58, 1.00),        # 4: Cobalt Periwinkle
	Color(1.00, 0.72, 0.22),        # 5: Amber Gold
	Color(0.19, 0.89, 0.83),        # 6: Arctic Teal
	Color(0.83, 0.48, 1.00),        # 7: Orchid Violet
	Color(0.86, 0.92, 0.97),        # 8: Frost Silver
]

# 7-segment bitmasks: bit 0=top, 1=top-right, 2=bot-right, 3=bot, 4=bot-left, 5=top-left, 6=mid
const SEG_MASKS: Dictionary = {
	"0": 0b0111111,
	"1": 0b0000110,
	"2": 0b1011011,
	"3": 0b1001111,
	"4": 0b1100110,
	"5": 0b1101101,
	"6": 0b1111101,
	"7": 0b0000111,
	"8": 0b1111111,
	"9": 0b1101111,
	"-": 0b1000000,
	" ": 0b0000000,
}

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var diff_idx: int = 0
var cols: int = 9
var rows: int = 9
var total_mines: int = 10

var state: State = State.READY
var mines := PackedByteArray()
var adj := PackedInt32Array()
var cell_state := PackedInt32Array()
var reveal_anim := PackedFloat32Array()
var triggered_mines: Array[int] = []

var flags_placed: int = 0
var revealed_count: int = 0
var elapsed_game: float = 0.0
var best_times: Array[int] = [9999, 9999, 9999]
var is_new_best: bool = false

# Interaction state
var hover_c: int = -1
var hover_r: int = -1
var cursor_c: int = 4
var cursor_r: int = 4
var using_keyboard: bool = false

var left_held: bool = false
var right_held: bool = false
var mid_held: bool = false
var chord_preview: bool = false
var face_pressed: bool = false
var hover_face: bool = false
var hover_diff: int = -1
var hover_replay: bool = false
var hover_mute: bool = false
var banner_dismissed: bool = false

# Visual juice & ambient
var anim_t: float = 0.0
var shake: float = 0.0
var flash_alpha: float = 0.0
var flash_color: Color = Color(1.0, 0.25, 0.30)
var remix_notice: String = ""
var remix_timer: float = 0.0
var hint_flash_c: int = -1
var hint_flash_r: int = -1
var hint_flash_t: float = 0.0

var particles: Array[Dictionary] = []
var snow: Array[Dictionary] = []

# Dynamic layout rects (recomputed on every draw/input from viewport size)
var layout_vp := Vector2(920.0, 640.0)
var tile_size: float = 48.0
var board_rect := Rect2()
var hud_panel_rect := Rect2()
var diff_rects: Array[Rect2] = [Rect2(), Rect2(), Rect2()]
var face_rect := Rect2()
var replay_rect := Rect2()
var mute_rect := Rect2()


func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Snow Sweeper")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	add_child(sfx)

	_load_all_best_times()
	_init_ambient_snow()
	_set_difficulty(0, false)

	if Shell.is_smoke_mode():
		_run_smoke_test()


func _run_smoke_test() -> void:
	# Verify all 3 difficulties build cleanly
	_set_difficulty(1, false)
	assert(cols == 16 and rows == 16 and total_mines == 40, "intermediate board mismatch")
	_set_difficulty(2, false)
	assert(cols == 30 and rows == 16 and total_mines == 99, "expert board mismatch")
	var exp_rev: int = _reveal_cell(15, 8)
	assert(exp_rev >= 9, "expert safe first click cascade failed")
	var exp_mine_cnt: int = 0
	for i in mines.size():
		if mines[i] == 1:
			exp_mine_cnt += 1
	assert(exp_mine_cnt == 99, "expert mine count mismatch: %d" % exp_mine_cnt)
	for dr in range(-1, 2):
		for dc in range(-1, 2):
			assert(mines[_idx(15 + dc, 8 + dr)] == 0, "expert first-click safe zone violated")

	# Verify Beginner safe first click, flagging cycle, and ticking
	_set_difficulty(0, false)
	assert(cols == 9 and rows == 9 and total_mines == 10, "beginner board mismatch")
	var rev: int = _reveal_cell(4, 4)
	assert(rev >= 9, "beginner safe first click failed: %d" % rev)
	assert(adj[_idx(4, 4)] == 0, "first click cell should have 0 adjacent mines")

	# Test flag cycle on an unrevealed cell
	var test_idx: int = -1
	for i in cell_state.size():
		if cell_state[i] == CELL_HIDDEN:
			test_idx = i
			break
	if test_idx >= 0:
		var tc: int = test_idx % cols
		var tr: int = test_idx / cols
		_cycle_flag(tc, tr)
		assert(cell_state[test_idx] == CELL_FLAGGED and flags_placed == 1, "flag set failed")
		_cycle_flag(tc, tr)
		assert(cell_state[test_idx] == CELL_QUESTION and flags_placed == 0, "question mark cycle failed")
		_cycle_flag(tc, tr)
		assert(cell_state[test_idx] == CELL_HIDDEN, "flag clear cycle failed")

	# Test chord reveal on a revealed numbered cell
	var chord_tested: bool = false
	for i in cell_state.size():
		if cell_state[i] == CELL_REVEALED and adj[i] > 0:
			var cc: int = i % cols
			var cr: int = i / cols
			for dr in range(-1, 2):
				for dc in range(-1, 2):
					if dc == 0 and dr == 0:
						continue
					var nc: int = cc + dc
					var nr: int = cr + dr
					if _in_bounds(nc, nr):
						var nid: int = _idx(nc, nr)
						if mines[nid] == 1 and cell_state[nid] != CELL_FLAGGED:
							_cycle_flag(nc, nr)
			_chord_reveal(cc, cr)
			assert(state != State.LOST, "safe chord should not detonate")
			chord_tested = true
			break

	# Step simulation ticks
	for _tick in 5:
		_step(1.0 / 60.0)

	print("SMOKE_OK sweeper beginner=9x9/10 intermediate=16x16/40 expert=30x16/99 revealed=%d exp_revealed=%d chord=%s" % [rev, exp_rev, str(chord_tested)])
	get_tree().quit(0)


func _init_ambient_snow() -> void:
	snow.clear()
	for _i in 56:
		snow.append({
			"nx": _rng.randf(),
			"ny": _rng.randf(),
			"spd": _rng.randf_range(0.018, 0.055),
			"drift": _rng.randf_range(-0.012, 0.018),
			"r": _rng.randf_range(1.1, 2.8),
			"alpha": _rng.randf_range(0.18, 0.52),
			"phase": _rng.randf_range(0.0, TAU),
		})


func _load_all_best_times() -> void:
	var cfg := ConfigFile.new()
	var has_cfg: bool = (cfg.load("user://best_sweeper.cfg") == OK)
	for i in DIFF_NAMES.size():
		var dname: String = DIFF_NAMES[i]
		var val: int = 9999
		if has_cfg:
			val = int(cfg.get_value("best_times", dname, 9999))
		if val >= 9999:
			var shell_val: int = Shell.load_best("sweeper_" + dname, 0)
			if shell_val > 0 and shell_val < 10000:
				val = 10000 - shell_val
		best_times[i] = val


func _save_best_time(di: int, secs: int) -> bool:
	if secs >= best_times[di]:
		return false
	best_times[di] = secs
	if Shell.is_smoke_mode():
		return true
	var dname: String = DIFF_NAMES[di]
	var cfg := ConfigFile.new()
	cfg.load("user://best_sweeper.cfg")
	cfg.set_value("best_times", dname, secs)
	cfg.save("user://best_sweeper.cfg")
	Shell.save_best("sweeper_" + dname, maxi(1, 10000 - secs))
	return true


func _idx(c: int, r: int) -> int:
	return r * cols + c


func _in_bounds(c: int, r: int) -> bool:
	return c >= 0 and c < cols and r >= 0 and r < rows


func _set_difficulty(di: int, play_sound: bool = true) -> void:
	diff_idx = clampi(di, 0, DIFF_NAMES.size() - 1)
	cols = DIFF_COLS[diff_idx]
	rows = DIFF_ROWS[diff_idx]
	total_mines = DIFF_MINES[diff_idx]
	_reset_board(play_sound)


func _reset_board(play_sound: bool = true) -> void:
	var n: int = cols * rows
	mines.resize(n)
	mines.fill(0)
	adj.resize(n)
	adj.fill(0)
	cell_state.resize(n)
	cell_state.fill(CELL_HIDDEN)
	reveal_anim.resize(n)
	reveal_anim.fill(0.0)
	triggered_mines.clear()

	state = State.READY
	flags_placed = 0
	revealed_count = 0
	elapsed_game = 0.0
	is_new_best = false
	banner_dismissed = false
	left_held = false
	right_held = false
	mid_held = false
	chord_preview = false
	face_pressed = false
	particles.clear()
	shake = 0.0
	flash_alpha = 0.0

	cursor_c = cols / 2
	cursor_r = rows / 2
	if play_sound and sfx != null:
		sfx.play_click(1.05)
	queue_redraw()


func _generate_mines(safe_c: int, safe_r: int) -> void:
	var n: int = cols * rows
	mines.fill(0)
	adj.fill(0)

	var candidates: PackedInt32Array = PackedInt32Array()
	for r in rows:
		for c in cols:
			if absi(c - safe_c) <= 1 and absi(r - safe_r) <= 1:
				continue
			candidates.append(_idx(c, r))

	# Fisher-Yates shuffle
	for i in range(candidates.size() - 1, 0, -1):
		var j: int = _rng.randi_range(0, i)
		var tmp: int = candidates[i]
		candidates[i] = candidates[j]
		candidates[j] = tmp

	var to_place: int = mini(total_mines, candidates.size())
	for i in to_place:
		mines[candidates[i]] = 1

	# Compute neighbor mine counts
	for r in rows:
		for c in cols:
			var id: int = _idx(c, r)
			if mines[id] == 1:
				continue
			var cnt: int = 0
			for dr in range(-1, 2):
				for dc in range(-1, 2):
					if dc == 0 and dr == 0:
						continue
					var nc: int = c + dc
					var nr: int = r + dr
					if _in_bounds(nc, nr) and mines[_idx(nc, nr)] == 1:
						cnt += 1
			adj[id] = cnt


func _reveal_cell(c: int, r: int) -> int:
	if not _in_bounds(c, r):
		return 0
	if state == State.WON or state == State.LOST:
		return 0
	var start_id: int = _idx(c, r)
	if cell_state[start_id] == CELL_FLAGGED or cell_state[start_id] == CELL_REVEALED:
		return 0

	if state == State.READY:
		_generate_mines(c, r)
		state = State.PLAYING
		elapsed_game = 0.0

	if mines[start_id] == 1:
		_trigger_loss([start_id])
		return 0

	var newly_revealed: int = _flood_reveal_from([start_id])
	if newly_revealed > 0:
		_play_reveal_feedback(c, r, newly_revealed)
		_check_win()
	queue_redraw()
	return newly_revealed


func _flood_reveal_from(start_ids: Array[int]) -> int:
	var q_idx := PackedInt32Array()
	var q_dist := PackedInt32Array()
	var head: int = 0
	var newly_revealed: int = 0

	for sid in start_ids:
		if cell_state[sid] == CELL_REVEALED or cell_state[sid] == CELL_FLAGGED:
			continue
		if mines[sid] == 1:
			continue
		cell_state[sid] = CELL_REVEALED
		reveal_anim[sid] = 0.0
		revealed_count += 1
		newly_revealed += 1
		q_idx.append(sid)
		q_dist.append(0)

	while head < q_idx.size():
		var u: int = q_idx[head]
		var d: int = q_dist[head]
		head += 1

		var uc: int = u % cols
		var ur: int = u / cols

		# Spawn occasional ice shard particles for visual crispness
		if newly_revealed <= 14 or (head % 3 == 0 and particles.size() < 120):
			_spawn_ice_chips(uc, ur, 2 if newly_revealed > 8 else 5)

		if adj[u] != 0:
			continue

		for dr in range(-1, 2):
			for dc in range(-1, 2):
				if dc == 0 and dr == 0:
					continue
				var nc: int = uc + dc
				var nr: int = ur + dr
				if not _in_bounds(nc, nr):
					continue
				var nid: int = _idx(nc, nr)
				if cell_state[nid] == CELL_REVEALED or cell_state[nid] == CELL_FLAGGED:
					continue
				if mines[nid] == 1:
					continue
				cell_state[nid] = CELL_REVEALED
				reveal_anim[nid] = -minf(0.28, float(d + 1) * 0.018)
				revealed_count += 1
				newly_revealed += 1
				q_idx.append(nid)
				q_dist.append(d + 1)

	return newly_revealed


func _chord_reveal(c: int, r: int) -> int:
	if state != State.PLAYING or not _in_bounds(c, r):
		return 0
	var id: int = _idx(c, r)
	if cell_state[id] != CELL_REVEALED or adj[id] <= 0:
		return 0

	var flag_cnt: int = 0
	var to_open: Array[int] = []
	for dr in range(-1, 2):
		for dc in range(-1, 2):
			if dc == 0 and dr == 0:
				continue
			var nc: int = c + dc
			var nr: int = r + dr
			if not _in_bounds(nc, nr):
				continue
			var nid: int = _idx(nc, nr)
			if cell_state[nid] == CELL_FLAGGED:
				flag_cnt += 1
			elif cell_state[nid] == CELL_HIDDEN or cell_state[nid] == CELL_QUESTION:
				to_open.append(nid)

	if flag_cnt != adj[id]:
		hint_flash_c = c
		hint_flash_r = r
		hint_flash_t = 0.25
		if sfx != null:
			sfx.play_click(0.68)
		queue_redraw()
		return 0

	if to_open.is_empty():
		return 0

	var hit_mines: Array[int] = []
	var safe_starts: Array[int] = []
	for nid in to_open:
		if mines[nid] == 1:
			hit_mines.append(nid)
		else:
			safe_starts.append(nid)

	if not hit_mines.is_empty():
		# Reveal safe neighbors from the chord as well, then detonate mines
		if not safe_starts.is_empty():
			_flood_reveal_from(safe_starts)
		_trigger_loss(hit_mines)
		return 0

	var newly_revealed: int = _flood_reveal_from(safe_starts)
	if newly_revealed > 0:
		_play_reveal_feedback(c, r, newly_revealed)
		_check_win()
	queue_redraw()
	return newly_revealed


func _cycle_flag(c: int, r: int) -> void:
	if not _in_bounds(c, r):
		return
	if state == State.WON or state == State.LOST:
		return
	var id: int = _idx(c, r)
	if cell_state[id] == CELL_REVEALED:
		return

	match cell_state[id]:
		CELL_HIDDEN:
			cell_state[id] = CELL_FLAGGED
			flags_placed += 1
			_spawn_flag_puff(c, r)
			if sfx != null:
				sfx.play_click(1.28)
		CELL_FLAGGED:
			cell_state[id] = CELL_QUESTION
			flags_placed -= 1
			if sfx != null:
				sfx.play_click(0.90)
		CELL_QUESTION:
			cell_state[id] = CELL_HIDDEN
			if sfx != null:
				sfx.play_click(0.75)
	queue_redraw()


func _play_reveal_feedback(_c: int, _r: int, count: int) -> void:
	if sfx == null:
		return
	if count >= 28:
		sfx.play_line_clear(3)
	elif count >= 12:
		sfx.play_line_clear(2)
	elif count >= 5:
		sfx.play_score(1.0 + minf(0.25, float(count) * 0.015))
	else:
		sfx.play_card()


func _check_win() -> void:
	if state != State.PLAYING:
		return
	if revealed_count >= cols * rows - total_mines:
		_trigger_win()


func _trigger_win() -> void:
	state = State.WON
	banner_dismissed = false
	# Auto-flag all remaining mines cleanly
	for i in mines.size():
		if mines[i] == 1 and cell_state[i] != CELL_FLAGGED:
			cell_state[i] = CELL_FLAGGED
			flags_placed += 1

	var final_secs: int = clampi(int(ceil(elapsed_game)), 1, 999)
	is_new_best = _save_best_time(diff_idx, final_secs)

	flash_color = Color(0.28, 0.95, 0.72)
	flash_alpha = 0.28
	_spawn_win_confetti()
	if sfx != null:
		sfx.play_win()
	queue_redraw()


func _trigger_loss(hit_ids: Array[int]) -> void:
	state = State.LOST
	banner_dismissed = false
	triggered_mines = hit_ids.duplicate()
	shake = 12.0
	flash_color = Color(1.0, 0.20, 0.28)
	flash_alpha = 0.36

	for hid in hit_ids:
		var hc: int = hid % cols
		var hr: int = hid / cols
		_spawn_mine_blast(hc, hr)

	if sfx != null:
		sfx.play_explosion()
	queue_redraw()


func _cell_center(c: int, r: int) -> Vector2:
	return Vector2(
		board_rect.position.x + (float(c) + 0.5) * tile_size,
		board_rect.position.y + (float(r) + 0.5) * tile_size
	)


func _spawn_ice_chips(c: int, r: int, count: int) -> void:
	if board_rect.size.x <= 1.0:
		return
	var pos: Vector2 = _cell_center(c, r)
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(35.0, 125.0)
		particles.append({
			"x": pos.x + _rng.randf_range(-tile_size * 0.25, tile_size * 0.25),
			"y": pos.y + _rng.randf_range(-tile_size * 0.25, tile_size * 0.25),
			"vx": cos(ang) * spd,
			"vy": sin(ang) * spd - 25.0,
			"g": 260.0,
			"life": _rng.randf_range(0.24, 0.48),
			"max_life": 0.48,
			"sz": _rng.randf_range(2.0, 4.5),
			"col": Color(0.68, 0.90, 1.0) if _rng.randf() > 0.3 else Color(0.95, 0.99, 1.0),
			"kind": 0,
		})


func _spawn_flag_puff(c: int, r: int) -> void:
	if board_rect.size.x <= 1.0:
		return
	var pos: Vector2 = _cell_center(c, r)
	for _i in 7:
		var ang: float = _rng.randf_range(-PI * 0.9, -PI * 0.1)
		var spd: float = _rng.randf_range(30.0, 95.0)
		particles.append({
			"x": pos.x,
			"y": pos.y,
			"vx": cos(ang) * spd,
			"vy": sin(ang) * spd,
			"g": 180.0,
			"life": _rng.randf_range(0.22, 0.42),
			"max_life": 0.42,
			"sz": _rng.randf_range(2.2, 4.2),
			"col": Color(1.0, 0.52, 0.24) if _rng.randf() > 0.45 else Color(0.90, 0.97, 1.0),
			"kind": 0,
		})


func _spawn_mine_blast(c: int, r: int) -> void:
	if board_rect.size.x <= 1.0:
		return
	var pos: Vector2 = _cell_center(c, r)
	for _i in 34:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(55.0, 290.0)
		var roll: float = _rng.randf()
		var col: Color = Color(1.0, 0.28, 0.32)
		if roll < 0.35:
			col = Color(0.32, 0.92, 1.0)
		elif roll < 0.65:
			col = Color(1.0, 0.72, 0.26)
		particles.append({
			"x": pos.x,
			"y": pos.y,
			"vx": cos(ang) * spd,
			"vy": sin(ang) * spd,
			"g": 210.0,
			"life": _rng.randf_range(0.35, 0.85),
			"max_life": 0.85,
			"sz": _rng.randf_range(2.8, 6.2),
			"col": col,
			"kind": 0,
		})


func _spawn_win_confetti() -> void:
	var vp: Vector2 = layout_vp
	var palette: Array[Color] = [
		Color(0.30, 0.85, 1.0),
		Color(0.28, 0.94, 0.60),
		Color(1.0, 0.78, 0.24),
		Color(1.0, 0.42, 0.56),
		Color(0.76, 0.52, 1.0),
		Color(0.94, 0.98, 1.0),
	]
	for _i in 110:
		var sx: float = _rng.randf_range(vp.x * 0.12, vp.x * 0.88)
		var sy: float = _rng.randf_range(hud_panel_rect.position.y, board_rect.position.y + board_rect.size.y * 0.35)
		var col_i: int = _rng.randi_range(0, palette.size() - 1)
		particles.append({
			"x": sx,
			"y": sy,
			"vx": _rng.randf_range(-160.0, 160.0),
			"vy": _rng.randf_range(-260.0, -40.0),
			"g": _rng.randf_range(160.0, 290.0),
			"life": _rng.randf_range(1.4, 2.8),
			"max_life": 2.8,
			"sz": _rng.randf_range(3.5, 7.2),
			"col": palette[col_i],
			"kind": 1,
			"spin": _rng.randf_range(0.0, TAU),
			"spin_spd": _rng.randf_range(-9.0, 9.0),
		})


func _compute_layout(vp: Vector2) -> void:
	layout_vp = vp
	var margin_x: float = clampf(vp.x * 0.025, 16.0, 36.0)
	var top_bar_h: float = 42.0
	var hud_h: float = 56.0
	var hud_gap: float = 10.0
	var bottom_h: float = 30.0
	var top_total: float = 8.0 + top_bar_h + 6.0 + hud_h + hud_gap

	var avail_w: float = maxf(240.0, vp.x - margin_x * 2.0 - 16.0)
	var avail_h: float = maxf(180.0, vp.y - top_total - bottom_h - 14.0)

	var raw_tile: float = minf(avail_w / float(cols), avail_h / float(rows))
	tile_size = floor(clampf(raw_tile, 15.0, 58.0))

	var bw: float = tile_size * float(cols)
	var bh: float = tile_size * float(rows)

	var bx: float = floor((vp.x - bw) * 0.5)
	var extra_v: float = maxf(0.0, avail_h - bh)
	var by: float = floor(top_total + extra_v * 0.35)
	board_rect = Rect2(bx, by, bw, bh)

	# HUD panel width matches board or nice minimum so title + difficulty pills + mute fit cleanly
	var hud_w: float = clampf(maxf(bw + 16.0, 620.0), 420.0, vp.x - margin_x * 2.0)
	var hud_x: float = floor((vp.x - hud_w) * 0.5)
	var hud_y: float = by - hud_gap - hud_h
	hud_panel_rect = Rect2(hud_x, hud_y, hud_w, hud_h)

	# Face button centered in HUD panel
	var face_sz: float = 42.0
	face_rect = Rect2(
		floor(hud_x + (hud_w - face_sz) * 0.5),
		floor(hud_y + (hud_h - face_sz) * 0.5),
		face_sz,
		face_sz
	)

	# Difficulty pills centered on top bar above HUD panel
	var pill_y: float = hud_y - 6.0 - top_bar_h + 6.0
	var pill_h: float = 30.0
	var pill_w: float = clampf((hud_w - 256.0) / 3.0, 102.0, 148.0)
	var pill_gap: float = 8.0
	var pills_total: float = pill_w * 3.0 + pill_gap * 2.0
	var pills_x: float = floor((vp.x - pills_total) * 0.5)
	for i in 3:
		diff_rects[i] = Rect2(pills_x + float(i) * (pill_w + pill_gap), pill_y, pill_w, pill_h)

	# Mute pill on far right of top bar
	mute_rect = Rect2(hud_x + hud_w - 74.0, pill_y, 74.0, pill_h)

	# Replay button inside win/lose banner
	var banner_w: float = clampf(maxf(bw * 0.78, 360.0), 330.0, minf(520.0, vp.x - 32.0))
	var banner_x: float = floor((vp.x - banner_w) * 0.5)
	var banner_y: float = floor(board_rect.position.y + board_rect.size.y - 66.0)
	if board_rect.size.y < 240.0:
		banner_y = floor(board_rect.position.y + (board_rect.size.y - 54.0) * 0.5)
	replay_rect = Rect2(banner_x + banner_w - 132.0, banner_y + 11.0, 118.0, 32.0)


func _screen_to_cell(pos: Vector2) -> Vector2i:
	if not board_rect.has_point(pos):
		return Vector2i(-1, -1)
	var c: int = int(floor((pos.x - board_rect.position.x) / tile_size))
	var r: int = int(floor((pos.y - board_rect.position.y) / tile_size))
	if not _in_bounds(c, r):
		return Vector2i(-1, -1)
	return Vector2i(c, r)


func _process(delta: float) -> void:
	_step(delta)
	queue_redraw()


func _step(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	anim_t += dt

	if state == State.PLAYING:
		elapsed_game = minf(999.0, elapsed_game + dt)

	if shake > 0.0:
		shake = maxf(0.0, shake - dt * 28.0)

	if flash_alpha > 0.0:
		flash_alpha = maxf(0.0, flash_alpha - dt * 1.1)

	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)

	if hint_flash_t > 0.0:
		hint_flash_t = maxf(0.0, hint_flash_t - dt)

	# Advance tile reveal pop-in animations
	for i in reveal_anim.size():
		if cell_state[i] == CELL_REVEALED and reveal_anim[i] < 1.0:
			reveal_anim[i] = minf(1.0, reveal_anim[i] + dt * 5.8)

	# Ambient snowfall
	for i in snow.size():
		var s: Dictionary = snow[i]
		var ny: float = float(s["ny"]) + float(s["spd"]) * dt
		var nx: float = float(s["nx"]) + (float(s["drift"]) + sin(anim_t * 0.9 + float(s["phase"])) * 0.008) * dt
		if ny > 1.03:
			ny = -0.03
			nx = _rng.randf()
		if nx < -0.03:
			nx = 1.03
		elif nx > 1.03:
			nx = -0.03
		s["nx"] = nx
		s["ny"] = ny

	# Update particles
	var i_p: int = particles.size() - 1
	while i_p >= 0:
		var p: Dictionary = particles[i_p]
		var life: float = float(p["life"]) - dt
		if life <= 0.0:
			particles.remove_at(i_p)
		else:
			p["life"] = life
			var vx: float = float(p["vx"])
			var vy: float = float(p["vy"]) + float(p["g"]) * dt
			if int(p["kind"]) == 1:
				vx *= (1.0 - dt * 0.9)
				p["spin"] = float(p["spin"]) + float(p["spin_spd"]) * dt
			p["vx"] = vx
			p["vy"] = vy
			p["x"] = float(p["x"]) + vx * dt
			p["y"] = float(p["y"]) + vy * dt
		i_p -= 1


func _input(event: InputEvent) -> void:
	_compute_layout(get_viewport_rect().size)

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var mpos: Vector2 = mm.position
		var cell: Vector2i = _screen_to_cell(mpos)
		hover_c = cell.x
		hover_r = cell.y
		if hover_c >= 0:
			using_keyboard = false
			cursor_c = hover_c
			cursor_r = hover_r
		hover_face = face_rect.has_point(mpos)
		hover_mute = mute_rect.has_point(mpos)
		hover_diff = -1
		for i in 3:
			if diff_rects[i].has_point(mpos):
				hover_diff = i
				break
		hover_replay = (state == State.WON or state == State.LOST) and (not banner_dismissed) and replay_rect.has_point(mpos)
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var mpos: Vector2 = mb.position
		var cell: Vector2i = _screen_to_cell(mpos)
		hover_c = cell.x
		hover_r = cell.y
		if hover_c >= 0:
			using_keyboard = false
			cursor_c = hover_c
			cursor_r = hover_r

		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				# Check UI buttons first
				if face_rect.has_point(mpos):
					face_pressed = true
					return
				if mute_rect.has_point(mpos):
					sfx.muted = not sfx.muted
					if not sfx.muted:
						sfx.play_click(1.1)
					return
				for i in 3:
					if diff_rects[i].has_point(mpos):
						_set_difficulty(i, true)
						return
				if (state == State.WON or state == State.LOST) and (not banner_dismissed) and replay_rect.has_point(mpos):
					_reset_board(true)
					return

				if hover_c >= 0 and (state == State.READY or state == State.PLAYING):
					left_held = true
					var hid: int = _idx(hover_c, hover_r)
					if right_held or (cell_state[hid] == CELL_REVEALED and adj[hid] > 0):
						chord_preview = true
			else:
				if face_pressed:
					face_pressed = false
					if face_rect.has_point(mpos):
						_reset_board(true)
					return
				var was_left: bool = left_held
				var was_chord: bool = chord_preview
				left_held = false
				if not right_held and not mid_held:
					chord_preview = false
				if was_left and hover_c >= 0 and (state == State.READY or state == State.PLAYING):
					var hid: int = _idx(hover_c, hover_r)
					if was_chord or (cell_state[hid] == CELL_REVEALED and adj[hid] > 0):
						_chord_reveal(hover_c, hover_r)
					else:
						_reveal_cell(hover_c, hover_r)

		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				right_held = true
				if left_held:
					chord_preview = true
				elif hover_c >= 0 and (state == State.READY or state == State.PLAYING):
					_cycle_flag(hover_c, hover_r)
			else:
				var was_chord_r: bool = chord_preview and left_held
				right_held = false
				if not mid_held:
					chord_preview = false
				if was_chord_r and hover_c >= 0 and state == State.PLAYING:
					_chord_reveal(hover_c, hover_r)

		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed:
				mid_held = true
				if hover_c >= 0 and state == State.PLAYING:
					chord_preview = true
			else:
				var was_mid: bool = mid_held
				mid_held = false
				if not (left_held and right_held):
					chord_preview = false
				if was_mid and hover_c >= 0 and state == State.PLAYING:
					_chord_reveal(hover_c, hover_r)
		return

	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed:
			return
		match ke.keycode:
			KEY_1:
				_set_difficulty(0, true)
			KEY_2:
				_set_difficulty(1, true)
			KEY_3:
				_set_difficulty(2, true)
			KEY_R, KEY_F2:
				_reset_board(true)
			KEY_M:
				sfx.muted = not sfx.muted
				if not sfx.muted:
					sfx.play_click(1.1)
			KEY_F11:
				Shell.toggle_fullscreen()
			KEY_G:
				var dst: String = Shell.remix_in_godot(SLUG)
				remix_notice = "Opening Godot remix in %s" % dst
				remix_timer = 4.0
			KEY_ESCAPE:
				if state == State.WON or state == State.LOST:
					banner_dismissed = not banner_dismissed
			KEY_LEFT, KEY_A:
				using_keyboard = true
				cursor_c = maxi(0, cursor_c - 1)
				sfx.play_move()
			KEY_RIGHT, KEY_D:
				using_keyboard = true
				cursor_c = mini(cols - 1, cursor_c + 1)
				sfx.play_move()
			KEY_UP, KEY_W:
				using_keyboard = true
				cursor_r = maxi(0, cursor_r - 1)
				sfx.play_move()
			KEY_DOWN, KEY_S:
				using_keyboard = true
				cursor_r = mini(rows - 1, cursor_r + 1)
				sfx.play_move()
			KEY_SPACE, KEY_ENTER, KEY_KP_ENTER:
				if state == State.WON or state == State.LOST:
					_reset_board(true)
				else:
					var tc: int = cursor_c
					var tr: int = cursor_r
					if not using_keyboard and _in_bounds(hover_c, hover_r):
						tc = hover_c
						tr = hover_r
					if _in_bounds(tc, tr):
						var tid: int = _idx(tc, tr)
						if cell_state[tid] == CELL_REVEALED and adj[tid] > 0:
							_chord_reveal(tc, tr)
						else:
							_reveal_cell(tc, tr)
			KEY_F:
				var fc: int = cursor_c
				var fr: int = cursor_r
				if not using_keyboard and _in_bounds(hover_c, hover_r):
					fc = hover_c
					fr = hover_r
				if _in_bounds(fc, fr):
					_cycle_flag(fc, fr)


func _is_cell_depressed(c: int, r: int) -> bool:
	if state != State.READY and state != State.PLAYING:
		return false
	if not _in_bounds(hover_c, hover_r):
		return false
	var id: int = _idx(c, r)
	if cell_state[id] == CELL_REVEALED or cell_state[id] == CELL_FLAGGED:
		return false
	if chord_preview or mid_held or (left_held and right_held):
		return absi(c - hover_c) <= 1 and absi(r - hover_r) <= 1
	if left_held:
		return c == hover_c and r == hover_r
	return false


func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	_compute_layout(vp)

	_draw_background(vp)

	# Apply subtle screen shake only to the board + HUD assembly
	var shake_off := Vector2.ZERO
	if shake > 0.1:
		shake_off = Vector2(
			_rng.randf_range(-shake, shake),
			_rng.randf_range(-shake, shake)
		)
	draw_set_transform(shake_off, 0.0, Vector2.ONE)

	_draw_top_bar()
	_draw_hud_panel()
	_draw_board()

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	_draw_particles()

	if flash_alpha > 0.005:
		draw_rect(Rect2(Vector2.ZERO, vp), Color(flash_color.r, flash_color.g, flash_color.b, flash_alpha))

	if (state == State.WON or state == State.LOST) and not banner_dismissed:
		_draw_result_banner(vp)

	_draw_footer(vp)

	if remix_timer > 0.0 and not remix_notice.is_empty():
		_draw_toast(vp, remix_notice)


func _draw_background(vp: Vector2) -> void:
	# Deep arctic gradient sky
	var bands: int = 12
	var top_col := Color(0.022, 0.052, 0.115)
	var mid_col := Color(0.038, 0.095, 0.195)
	var bot_col := Color(0.052, 0.132, 0.250)
	var bh: float = ceil(vp.y / float(bands)) + 1.0
	for i in bands:
		var t: float = float(i) / float(bands - 1)
		var col: Color = top_col.lerp(mid_col, t * 2.0) if t < 0.5 else mid_col.lerp(bot_col, (t - 0.5) * 2.0)
		draw_rect(Rect2(0.0, float(i) * (vp.y / float(bands)), vp.x, bh), col)

	# Subtle animated aurora ribbons
	_draw_aurora_ribbon(vp, 0.14, 48.0, 0.42, Color(0.14, 0.85, 0.68, 0.075))
	_draw_aurora_ribbon(vp, 0.24, 62.0, -0.31, Color(0.24, 0.62, 1.0, 0.065))
	_draw_aurora_ribbon(vp, 0.34, 40.0, 0.25, Color(0.56, 0.36, 0.96, 0.045))

	# Ambient falling snowflakes
	for i in snow.size():
		var s: Dictionary = snow[i]
		var sx: float = float(s["nx"]) * vp.x
		var sy: float = float(s["ny"]) * vp.y
		var sr: float = float(s["r"])
		var sa: float = float(s["alpha"])
		draw_circle(Vector2(sx, sy), sr, Color(0.84, 0.95, 1.0, sa))


func _draw_aurora_ribbon(vp: Vector2, y_frac: float, height: float, speed: float, col: Color) -> void:
	var segs: int = 18
	var pts := PackedVector2Array()
	pts.resize((segs + 1) * 2)
	var base_y: float = vp.y * y_frac
	for i in segs + 1:
		var u: float = float(i) / float(segs)
		var x: float = u * vp.x
		var wave: float = sin(u * 5.2 + anim_t * speed) * 24.0 + cos(u * 2.7 - anim_t * speed * 0.7) * 14.0
		var thick: float = height * (0.65 + 0.35 * sin(u * 4.0 + anim_t * 0.5))
		pts[i] = Vector2(x, base_y + wave - thick * 0.5)
		pts[(segs + 1) * 2 - 1 - i] = Vector2(x, base_y + wave + thick * 0.5)
	draw_colored_polygon(pts, col)


func _draw_top_bar() -> void:
	# Game Title on the left aligned with HUD panel
	var title_x: float = hud_panel_rect.position.x + 2.0
	var title_y: float = diff_rects[0].position.y + 21.0
	if diff_rects[0].position.x - title_x >= 104.0:
		draw_string(_font, Vector2(title_x, title_y), "SNOW SWEEPER", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.76, 0.93, 1.0))

	# 3 Difficulty pill buttons
	for i in 3:
		var r: Rect2 = diff_rects[i]
		var active: bool = (i == diff_idx)
		var hov: bool = (i == hover_diff)
		var fill_col: Color = Color(0.14, 0.38, 0.62, 0.95) if active else (Color(0.10, 0.22, 0.38, 0.92) if hov else Color(0.06, 0.13, 0.24, 0.85))
		var rim_col: Color = Color(0.45, 0.88, 1.0, 0.95) if active else (Color(0.36, 0.68, 0.92, 0.65) if hov else Color(0.20, 0.36, 0.54, 0.65))
		_draw_rounded_box(r, fill_col, rim_col, 1.5)

		var label_str: String = "%d·%s" % [i + 1, DIFF_LABELS[i]]
		var sub_str: String = DIFF_SUBS[i]
		var fsize: int = 12 if r.size.x >= 122.0 else 11
		var text_col: Color = Color(0.95, 0.99, 1.0) if active else Color(0.72, 0.86, 0.96)
		_draw_centered_text(Rect2(r.position.x, r.position.y + 1.0, r.size.x, r.size.y * 0.58), label_str, fsize, text_col)
		_draw_centered_text(Rect2(r.position.x, r.position.y + r.size.y * 0.50, r.size.x, r.size.y * 0.46), sub_str, 9, Color(0.55, 0.78, 0.94, 0.9) if active else Color(0.48, 0.66, 0.82, 0.78))

	# Mute toggle button on the right
	var mfill: Color = Color(0.18, 0.14, 0.24, 0.90) if sfx.muted else (Color(0.10, 0.22, 0.38, 0.92) if hover_mute else Color(0.06, 0.13, 0.24, 0.85))
	var mrim: Color = Color(1.0, 0.44, 0.48, 0.75) if sfx.muted else Color(0.28, 0.54, 0.76, 0.65)
	_draw_rounded_box(mute_rect, mfill, mrim, 1.5)
	_draw_centered_text(mute_rect, "MUTE" if sfx.muted else "SFX ON", 11, Color(1.0, 0.58, 0.62) if sfx.muted else Color(0.74, 0.92, 1.0))


func _draw_hud_panel() -> void:
	# Drop shadow
	draw_rect(Rect2(hud_panel_rect.position + Vector2(0.0, 4.0), hud_panel_rect.size), Color(0.0, 0.02, 0.06, 0.48))
	_draw_rounded_box(hud_panel_rect, Color(0.075, 0.155, 0.275, 0.96), Color(0.36, 0.68, 0.92, 0.68), 2.0)

	# Inner top ice sheen
	draw_line(
		hud_panel_rect.position + Vector2(6.0, 2.0),
		Vector2(hud_panel_rect.end.x - 6.0, hud_panel_rect.position.y + 2.0),
		Color(0.72, 0.92, 1.0, 0.35),
		1.5
	)

	# Remaining mines LED counter (left)
	var led_w: float = 84.0
	var led_h: float = 38.0
	var led_y: float = hud_panel_rect.position.y + (hud_panel_rect.size.y - led_h) * 0.5
	var mines_rect := Rect2(hud_panel_rect.position.x + 12.0, led_y, led_w, led_h)
	var mines_rem: int = total_mines - flags_placed
	_draw_led_display(mines_rect, mines_rem, "MINES")

	# Best time badge (between mines counter and face button, if room)
	var left_space: float = face_rect.position.x - mines_rect.end.x
	if left_space >= 74.0:
		var best_val: int = best_times[diff_idx]
		var best_str: String = "%ds" % best_val if best_val < 9999 else "--"
		var b_rect := Rect2(mines_rect.end.x + 8.0, led_y + 2.0, left_space - 16.0, led_h - 4.0)
		_draw_centered_text(Rect2(b_rect.position.x, b_rect.position.y, b_rect.size.x, 14.0), "BEST", 10, Color(0.55, 0.78, 0.94, 0.85))
		_draw_centered_text(Rect2(b_rect.position.x, b_rect.position.y + 13.0, b_rect.size.x, 20.0), best_str, 15, Color(1.0, 0.84, 0.38))

	# Clickable Pengy face button (center)
	_draw_pengy_face(face_rect)

	# Progress / Status text (between face button and timer, if room)
	var timer_rect := Rect2(hud_panel_rect.end.x - 12.0 - led_w, led_y, led_w, led_h)
	var right_space: float = timer_rect.position.x - face_rect.end.x
	if right_space >= 74.0:
		var s_rect := Rect2(face_rect.end.x + 8.0, led_y + 2.0, right_space - 16.0, led_h - 4.0)
		var safe_total: int = cols * rows - total_mines
		var pct: int = int(floor(100.0 * float(revealed_count) / float(maxi(1, safe_total))))
		var status_lbl: String = "CLEARED"
		var status_val: String = "%d%%" % pct
		var status_col: Color = Color(0.56, 0.88, 1.0)
		if state == State.READY:
			status_lbl = "SAFE 1ST"
			status_val = "READY"
			status_col = Color(0.42, 0.94, 0.74)
		elif state == State.WON:
			status_lbl = "VICTORY"
			status_val = "100%"
			status_col = Color(0.32, 0.96, 0.62)
		elif state == State.LOST:
			status_lbl = "DETONATED"
			status_val = "BOOM!"
			status_col = Color(1.0, 0.42, 0.48)
		_draw_centered_text(Rect2(s_rect.position.x, s_rect.position.y, s_rect.size.x, 14.0), status_lbl, 10, Color(0.55, 0.78, 0.94, 0.85))
		_draw_centered_text(Rect2(s_rect.position.x, s_rect.position.y + 13.0, s_rect.size.x, 20.0), status_val, 14, status_col)

	# Elapsed timer LED counter (right)
	var disp_secs: int = clampi(int(floor(elapsed_game)), 0, 999)
	if state == State.WON and disp_secs == 0:
		disp_secs = 1
	_draw_led_display(timer_rect, disp_secs, "TIME")


func _draw_led_display(r: Rect2, value: int, _label: String) -> void:
	# Recessed dark housing
	draw_rect(r, Color(0.025, 0.042, 0.075))
	draw_rect(r, Color(0.24, 0.45, 0.68, 0.55), false, 1.5)
	draw_line(r.position + Vector2(1.0, 1.0), Vector2(r.end.x - 1.0, r.position.y + 1.0), Color(0.0, 0.0, 0.0, 0.7), 1.5)

	var clamped: int = clampi(value, -99, 999)
	var text: String = ""
	if clamped < 0:
		text = "-%02d" % absi(clamped)
	else:
		text = "%03d" % clamped

	var pad_x: float = 8.0
	var pad_y: float = 6.0
	var digit_gap: float = 6.0
	var dw: float = (r.size.x - pad_x * 2.0 - digit_gap * 2.0) / 3.0
	var dh: float = r.size.y - pad_y * 2.0

	for i in 3:
		var dx: float = r.position.x + pad_x + float(i) * (dw + digit_gap)
		var dy: float = r.position.y + pad_y
		var ch: String = text.substr(i, 1)
		_draw_seven_seg(Rect2(dx, dy, dw, dh), ch)


func _draw_seven_seg(r: Rect2, ch: String) -> void:
	var mask: int = int(SEG_MASKS.get(ch, 0))
	var t: float = maxf(2.2, r.size.x * 0.16)
	var x0: float = r.position.x
	var y0: float = r.position.y
	var x1: float = r.end.x
	var y1: float = r.end.y
	var ym: float = (y0 + y1) * 0.5
	var g: float = 1.2

	var segs: Array[Rect2] = [
		Rect2(x0 + t * 0.5 + g, y0, r.size.x - t - g * 2.0, t),                          # 0: top
		Rect2(x1 - t, y0 + t * 0.5 + g, t, (ym - y0) - t * 0.5 - g * 1.5),               # 1: top-right
		Rect2(x1 - t, ym + g * 0.8, t, (y1 - ym) - t * 0.5 - g * 1.5),                   # 2: bot-right
		Rect2(x0 + t * 0.5 + g, y1 - t, r.size.x - t - g * 2.0, t),                      # 3: bot
		Rect2(x0, ym + g * 0.8, t, (y1 - ym) - t * 0.5 - g * 1.5),                       # 4: bot-left
		Rect2(x0, y0 + t * 0.5 + g, t, (ym - y0) - t * 0.5 - g * 1.5),                   # 5: top-left
		Rect2(x0 + t * 0.5 + g, ym - t * 0.5, r.size.x - t - g * 2.0, t),                # 6: mid
	]

	var off_col := Color(0.24, 0.04, 0.06, 0.38)
	var glow_col := Color(1.0, 0.16, 0.22, 0.28)
	var on_col := Color(1.0, 0.28, 0.34, 1.0)

	for bit in 7:
		var sr: Rect2 = segs[bit]
		if (mask & (1 << bit)) != 0:
			draw_rect(sr.grow(1.2), glow_col)
			draw_rect(sr, on_col)
		else:
			draw_rect(sr, off_col)


func _draw_pengy_face(r: Rect2) -> void:
	var pressed: bool = face_pressed
	var bg: Color = Color(0.18, 0.38, 0.60) if hover_face else Color(0.14, 0.30, 0.48)
	if pressed:
		bg = Color(0.09, 0.19, 0.32)

	# Beveled ice button
	draw_rect(r, bg)
	var hi: Color = Color(0.06, 0.13, 0.24) if pressed else Color(0.72, 0.92, 1.0, 0.85)
	var lo: Color = Color(0.68, 0.88, 1.0, 0.7) if pressed else Color(0.05, 0.11, 0.20, 0.95)
	draw_line(r.position, Vector2(r.end.x, r.position.y), hi, 2.5)
	draw_line(r.position, Vector2(r.position.x, r.end.y), hi, 2.5)
	draw_line(Vector2(r.position.x, r.end.y), r.end, lo, 2.5)
	draw_line(Vector2(r.end.x, r.position.y), r.end, lo, 2.5)

	var c: Vector2 = r.get_center() + (Vector2(0.0, 1.5) if pressed else Vector2.ZERO)
	var rad: float = r.size.x * 0.36

	# Penguin head silhouette (dark slate-navy)
	draw_circle(c, rad, Color(0.09, 0.14, 0.24))
	# Subtle crown sheen
	draw_arc(c, rad - 1.5, -PI * 0.82, -PI * 0.18, 14, Color(0.32, 0.50, 0.74, 0.75), 1.6)

	# White penguin face mask (twin overlapping ovals/circles)
	draw_circle(c + Vector2(-rad * 0.28, rad * 0.12), rad * 0.48, Color(0.95, 0.98, 1.0))
	draw_circle(c + Vector2(rad * 0.28, rad * 0.12), rad * 0.48, Color(0.95, 0.98, 1.0))
	draw_circle(c + Vector2(0.0, rad * 0.34), rad * 0.52, Color(0.95, 0.98, 1.0))

	# Rosy cheeks
	draw_circle(c + Vector2(-rad * 0.52, rad * 0.28), rad * 0.15, Color(1.0, 0.58, 0.68, 0.55))
	draw_circle(c + Vector2(rad * 0.52, rad * 0.28), rad * 0.15, Color(1.0, 0.58, 0.68, 0.55))

	var is_o_face: bool = (state == State.READY or state == State.PLAYING) and (left_held or mid_held) and _in_bounds(hover_c, hover_r)

	if state == State.LOST:
		# Dizzy X-eyes
		var ex: float = rad * 0.32
		var ey: float = -rad * 0.10
		var xr: float = rad * 0.17
		for side in [-1.0, 1.0]:
			var ec := c + Vector2(side * ex, ey)
			draw_line(ec + Vector2(-xr, -xr), ec + Vector2(xr, xr), Color(0.95, 0.20, 0.26), 2.2)
			draw_line(ec + Vector2(xr, -xr), ec + Vector2(-xr, xr), Color(0.95, 0.20, 0.26), 2.2)
		# Sad/shocked beak
		var bk := PackedVector2Array([
			c + Vector2(-rad * 0.24, rad * 0.26),
			c + Vector2(rad * 0.24, rad * 0.26),
			c + Vector2(0.0, rad * 0.52),
		])
		draw_colored_polygon(bk, Color(1.0, 0.54, 0.16))
		draw_arc(c + Vector2(0.0, rad * 0.72), rad * 0.24, -PI * 0.85, -PI * 0.15, 10, Color(0.18, 0.12, 0.16), 1.6)

	elif state == State.WON:
		# Cool reflective sunglasses!
		var gw: float = rad * 0.44
		var gh: float = rad * 0.28
		var gy: float = c.y - rad * 0.22
		var gl := Rect2(c.x - rad * 0.54, gy, gw, gh)
		var gr := Rect2(c.x + rad * 0.10, gy, gw, gh)
		draw_line(Vector2(c.x - rad * 0.78, gy + 2.0), Vector2(c.x + rad * 0.78, gy + 2.0), Color(0.06, 0.08, 0.14), 2.2)
		draw_rect(gl, Color(0.05, 0.10, 0.18))
		draw_rect(gr, Color(0.05, 0.10, 0.18))
		draw_rect(gl, Color(0.32, 0.88, 1.0), false, 1.2)
		draw_rect(gr, Color(0.32, 0.88, 1.0), false, 1.2)
		# Diagonal lens sheen
		draw_line(gl.position + Vector2(2.0, gh - 1.5), gl.position + Vector2(gw - 2.0, 1.5), Color(0.75, 0.96, 1.0, 0.75), 1.4)
		draw_line(gr.position + Vector2(2.0, gh - 1.5), gr.position + Vector2(gw - 2.0, 1.5), Color(0.75, 0.96, 1.0, 0.75), 1.4)
		# Cheerful orange beak + grin
		var bk := PackedVector2Array([
			c + Vector2(-rad * 0.26, rad * 0.20),
			c + Vector2(rad * 0.26, rad * 0.20),
			c + Vector2(0.0, rad * 0.48),
		])
		draw_colored_polygon(bk, Color(1.0, 0.62, 0.14))
		draw_arc(c + Vector2(0.0, rad * 0.28), rad * 0.30, PI * 0.15, PI * 0.85, 10, Color(0.14, 0.20, 0.30), 1.5)

	elif is_o_face:
		# Wide eyes + surprised open O-beak!
		for side in [-1.0, 1.0]:
			var ec := c + Vector2(side * rad * 0.32, -rad * 0.12)
			draw_circle(ec, rad * 0.16, Color(0.07, 0.10, 0.16))
			draw_circle(ec + Vector2(-1.0, -1.0), rad * 0.06, Color.WHITE)
		# Open O beak
		draw_circle(c + Vector2(0.0, rad * 0.34), rad * 0.23, Color(1.0, 0.56, 0.14))
		draw_circle(c + Vector2(0.0, rad * 0.34), rad * 0.13, Color(0.38, 0.08, 0.12))

	else:
		# Happy Pengy!
		for side in [-1.0, 1.0]:
			var ec := c + Vector2(side * rad * 0.32, -rad * 0.10)
			draw_circle(ec, rad * 0.14, Color(0.07, 0.10, 0.16))
			draw_circle(ec + Vector2(-1.0, -1.0), rad * 0.05, Color.WHITE)
		var bk := PackedVector2Array([
			c + Vector2(-rad * 0.25, rad * 0.18),
			c + Vector2(rad * 0.25, rad * 0.18),
			c + Vector2(0.0, rad * 0.45),
		])
		draw_colored_polygon(bk, Color(1.0, 0.60, 0.14))


func _draw_board() -> void:
	# Outer arctic bezel frame
	var frame := board_rect.grow(8.0)
	draw_rect(Rect2(frame.position + Vector2(0.0, 6.0), frame.size), Color(0.0, 0.02, 0.06, 0.55))
	_draw_rounded_box(frame, Color(0.08, 0.17, 0.30, 0.96), Color(0.42, 0.78, 0.98, 0.72), 2.0)

	# Inner sunken well border
	draw_rect(board_rect.grow(2.0), Color(0.035, 0.065, 0.12))

	for r in rows:
		for c in cols:
			_draw_tile(c, r)

	# Keyboard cursor highlight
	if using_keyboard and _in_bounds(cursor_c, cursor_r):
		var cr := Rect2(
			board_rect.position.x + float(cursor_c) * tile_size,
			board_rect.position.y + float(cursor_r) * tile_size,
			tile_size,
			tile_size
		)
		var pulse: float = 0.72 + 0.28 * sin(anim_t * 6.5)
		draw_rect(cr.grow(-1.0), Color(0.32, 0.96, 1.0, pulse), false, 2.5)


func _draw_tile(c: int, r: int) -> void:
	var id: int = _idx(c, r)
	var st: int = cell_state[id]
	var is_mine: bool = (mines[id] == 1)
	var rect := Rect2(
		board_rect.position.x + float(c) * tile_size,
		board_rect.position.y + float(r) * tile_size,
		tile_size,
		tile_size
	)
	var chk: bool = ((c + r) % 2 == 0)
	var is_hov: bool = (c == hover_c and r == hover_r and not using_keyboard)

	# On LOSS: reveal unflagged mines and mark wrong flags
	if state == State.LOST:
		if is_mine and st != CELL_FLAGGED:
			var is_trig: bool = (id in triggered_mines)
			_draw_revealed_base(rect, chk, is_trig)
			_draw_cryo_mine(rect, is_trig)
			return
		elif st == CELL_FLAGGED and not is_mine:
			_draw_unrevealed_ice(rect, chk, false, false)
			_draw_flag(rect, id, true)
			return

	if st == CELL_REVEALED:
		var anim: float = clampf(reveal_anim[id], 0.0, 1.0)
		if anim <= 0.0:
			# Still waiting for cascade ripple wave
			_draw_unrevealed_ice(rect, chk, false, false)
			return

		_draw_revealed_base(rect, chk, false)
		# Crisp frost-dissolve flash during pop-in
		if anim < 1.0:
			var fa: float = (1.0 - anim) * 0.45
			draw_rect(rect.grow(-1.0), Color(0.56, 0.90, 1.0, fa))

		# Chord mismatch warning pulse
		if hint_flash_t > 0.0 and c == hint_flash_c and r == hint_flash_r:
			draw_rect(rect.grow(-1.0), Color(1.0, 0.75, 0.25, hint_flash_t * 1.4))

		var n: int = adj[id]
		if n > 0:
			_draw_tile_number(rect, n, anim)
	else:
		var depressed: bool = _is_cell_depressed(c, r)
		_draw_unrevealed_ice(rect, chk, is_hov, depressed)
		if st == CELL_FLAGGED:
			_draw_flag(rect, id, false)
		elif st == CELL_QUESTION:
			_draw_question_mark(rect)


func _draw_revealed_base(rect: Rect2, chk: bool, triggered: bool) -> void:
	var base: Color
	if triggered:
		var pulse: float = 0.85 + 0.15 * sin(anim_t * 9.0)
		base = Color(0.76 * pulse, 0.14, 0.20)
	else:
		base = Color(0.075, 0.125, 0.205) if chk else Color(0.088, 0.142, 0.230)
	draw_rect(rect, base)
	draw_rect(rect, Color(0.15, 0.24, 0.37, 0.72), false, 1.0)


func _draw_unrevealed_ice(rect: Rect2, chk: bool, hovered: bool, depressed: bool) -> void:
	if depressed:
		draw_rect(rect, Color(0.12, 0.22, 0.36))
		draw_rect(rect, Color(0.24, 0.46, 0.68, 0.75), false, 1.0)
		return

	var base: Color = Color(0.23, 0.44, 0.66) if chk else Color(0.20, 0.40, 0.62)
	if hovered and (state == State.READY or state == State.PLAYING):
		base = base.lightened(0.16)

	var bev: float = clampf(tile_size * 0.10, 2.0, 4.2)
	draw_rect(rect, base)

	# Top & Left frost highlight polygons
	var hi_col := Color(0.66, 0.88, 1.0, 0.82 if not hovered else 0.95)
	var lo_col := Color(0.07, 0.16, 0.29, 0.92)
	var p0 := rect.position
	var p1 := Vector2(rect.end.x, rect.position.y)
	var p2 := rect.end
	var p3 := Vector2(rect.position.x, rect.end.y)
	var i0 := p0 + Vector2(bev, bev)
	var i1 := p1 + Vector2(-bev, bev)
	var i2 := p2 + Vector2(-bev, -bev)
	var i3 := p3 + Vector2(bev, -bev)

	draw_colored_polygon(PackedVector2Array([p0, p1, i1, i0]), hi_col)
	draw_colored_polygon(PackedVector2Array([p0, i0, i3, p3]), hi_col.darkened(0.08))
	draw_colored_polygon(PackedVector2Array([p3, i3, i2, p2]), lo_col)
	draw_colored_polygon(PackedVector2Array([p1, p2, i2, i1]), lo_col.lightened(0.06))

	# Subtle ice crystal diagonal specular highlight
	if tile_size >= 22.0:
		var sheen_col := Color(0.86, 0.96, 1.0, 0.20)
		draw_line(
			Vector2(i0.x + 2.0, i0.y + (i3.y - i0.y) * 0.42),
			Vector2(i0.x + (i1.x - i0.x) * 0.42, i0.y + 2.0),
			sheen_col,
			maxf(1.2, tile_size * 0.06)
		)

	if hovered and (state == State.READY or state == State.PLAYING):
		draw_rect(rect.grow(-0.8), Color(0.55, 0.95, 1.0, 0.62), false, 1.5)


func _draw_tile_number(rect: Rect2, n: int, anim: float) -> void:
	var fsize: int = int(clampf(tile_size * 0.62, 11.0, 34.0))
	var s: String = str(n)
	var col: Color = NUM_COLORS[clampi(n, 1, 8)]
	col.a = clampf(anim * 1.4, 0.0, 1.0)
	var sz: Vector2 = _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
	var asc: float = _font.get_ascent(fsize)
	var tx: float = rect.position.x + (rect.size.x - sz.x) * 0.5
	var ty: float = rect.position.y + (rect.size.y + asc * 0.72) * 0.5
	# Crisp dark shadow + bold double-draw for unmistakable readability
	draw_string(_font, Vector2(tx + 1.2, ty + 1.5), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.02, 0.04, 0.08, 0.78 * col.a))
	draw_string(_font, Vector2(tx, ty), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
	draw_string(_font, Vector2(tx + 0.6, ty), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)


func _draw_flag(rect: Rect2, cell_id: int, is_wrong: bool) -> void:
	var cx: float = rect.position.x + rect.size.x * 0.5
	var cy: float = rect.position.y + rect.size.y * 0.5
	var s: float = rect.size.x
	var flutter: float = sin(anim_t * 4.2 + float(cell_id) * 0.7) * (s * 0.035)

	# Snow mound base
	var base_w: float = s * 0.42
	var base_h: float = maxf(2.4, s * 0.10)
	var base_y: float = cy + s * 0.25
	draw_rect(Rect2(cx - base_w * 0.5, base_y, base_w, base_h), Color(0.86, 0.95, 1.0))

	# Metallic pole
	var pole_x: float = cx - s * 0.08
	var pole_top: float = cy - s * 0.30
	draw_line(Vector2(pole_x, pole_top), Vector2(pole_x, base_y + 1.0), Color(0.95, 0.98, 1.0), maxf(1.8, s * 0.075))
	draw_circle(Vector2(pole_x, pole_top), maxf(1.4, s * 0.055), Color(1.0, 0.84, 0.40))

	# Crisp orange pennant
	var tip := Vector2(pole_x + s * 0.40, pole_top + s * 0.14 + flutter)
	var pennant := PackedVector2Array([
		Vector2(pole_x + 1.0, pole_top + 0.5),
		tip,
		Vector2(pole_x + 1.0, pole_top + s * 0.29),
	])
	draw_colored_polygon(pennant, Color(1.0, 0.40, 0.16))
	# Bright top highlight strip on pennant
	var hi_pennant := PackedVector2Array([
		Vector2(pole_x + 1.0, pole_top + 0.5),
		tip,
		Vector2(pole_x + 1.0, pole_top + s * 0.13),
	])
	draw_colored_polygon(hi_pennant, Color(1.0, 0.66, 0.28, 0.85))

	# Wrong flag X overlay on game over
	if is_wrong:
		var m: float = s * 0.18
		draw_line(rect.position + Vector2(m, m), rect.end - Vector2(m, m), Color(1.0, 0.18, 0.24), maxf(2.4, s * 0.10))
		draw_line(Vector2(rect.end.x - m, rect.position.y + m), Vector2(rect.position.x + m, rect.end.y - m), Color(1.0, 0.18, 0.24), maxf(2.4, s * 0.10))


func _draw_question_mark(rect: Rect2) -> void:
	var fsize: int = int(clampf(tile_size * 0.60, 11.0, 32.0))
	var sz: Vector2 = _font.get_string_size("?", HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
	var asc: float = _font.get_ascent(fsize)
	var tx: float = rect.position.x + (rect.size.x - sz.x) * 0.5
	var ty: float = rect.position.y + (rect.size.y + asc * 0.72) * 0.5
	draw_string(_font, Vector2(tx + 1.0, ty + 1.5), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.03, 0.08, 0.16, 0.75))
	draw_string(_font, Vector2(tx, ty), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1.0, 0.88, 0.42))


func _draw_cryo_mine(rect: Rect2, triggered: bool) -> void:
	var c: Vector2 = rect.get_center()
	var r: float = rect.size.x * 0.24
	var spike_len: float = rect.size.x * 0.36
	var sw: float = maxf(1.6, rect.size.x * 0.075)

	# Glow halo
	var glow_col: Color = Color(1.0, 0.42, 0.20, 0.35) if triggered else Color(0.28, 0.88, 1.0, 0.22)
	draw_circle(c, spike_len * 1.05, glow_col)

	# 8 radial cryo spikes
	var spike_col: Color = Color(1.0, 0.88, 0.78) if triggered else Color(0.76, 0.92, 1.0)
	for i in 4:
		var ang: float = float(i) * PI * 0.25
		var d := Vector2(cos(ang), sin(ang)) * spike_len
		draw_line(c - d, c + d, spike_col, sw)

	# Dark cryo-steel mine body
	draw_circle(c, r, Color(0.08, 0.12, 0.20))
	draw_arc(c, r, 0.0, TAU, 18, Color(0.52, 0.86, 1.0, 0.85) if not triggered else Color(1.0, 0.74, 0.38), 1.4)

	# Glowing inner core
	var core_col: Color = Color(1.0, 0.45, 0.18) if triggered else Color(0.28, 0.92, 1.0)
	draw_circle(c, r * 0.48, core_col)
	# Crisp specular dot
	draw_circle(c + Vector2(-r * 0.34, -r * 0.34), maxf(1.3, r * 0.22), Color(1.0, 1.0, 1.0, 0.92))


func _draw_particles() -> void:
	for i in particles.size():
		var p: Dictionary = particles[i]
		var px: float = float(p["x"])
		var py: float = float(p["y"])
		var sz: float = float(p["sz"])
		var alpha: float = clampf(float(p["life"]) / float(p["max_life"]), 0.0, 1.0)
		var col: Color = p["col"]
		col.a = alpha
		if int(p["kind"]) == 1:
			# Spinning confetti flake
			var sp: float = float(p["spin"])
			var w: float = sz * (0.45 + 0.55 * absf(cos(sp)))
			var h: float = sz * 0.55
			draw_rect(Rect2(px - w * 0.5, py - h * 0.5, w, h), col)
		else:
			draw_rect(Rect2(px - sz * 0.5, py - sz * 0.5, sz, sz), col)


func _draw_result_banner(vp: Vector2) -> void:
	var banner_w: float = clampf(maxf(board_rect.size.x * 0.78, 360.0), 330.0, minf(520.0, vp.x - 32.0))
	var banner_h: float = 54.0
	var bx: float = floor((vp.x - banner_w) * 0.5)
	var by: float = floor(board_rect.position.y + board_rect.size.y - 66.0)
	if board_rect.size.y < 240.0:
		by = floor(board_rect.position.y + (board_rect.size.y - banner_h) * 0.5)
	var br := Rect2(bx, by, banner_w, banner_h)

	var won: bool = (state == State.WON)
	var bg: Color = Color(0.05, 0.16, 0.22, 0.94) if won else Color(0.20, 0.06, 0.10, 0.94)
	var rim: Color = Color(0.30, 0.96, 0.68, 0.95) if won else Color(1.0, 0.34, 0.40, 0.95)

	draw_rect(Rect2(br.position + Vector2(0.0, 4.0), br.size), Color(0.0, 0.0, 0.0, 0.52))
	_draw_rounded_box(br, bg, rim, 2.0)

	var headline: String
	var subline: String
	if won:
		var secs: int = clampi(int(ceil(elapsed_game)), 1, 999)
		headline = "BOARD CLEARED!  %ds%s" % [secs, "  ★ NEW BEST!" if is_new_best else ""]
		subline = "%s · All %d cryo-mines flagged  (Esc hides banner)" % [DIFF_LABELS[diff_idx], total_mines]
	else:
		headline = "CRYO-MINE DETONATED!"
		subline = "Wrong flags marked ✕ · Click Pengy or press R  (Esc hides)"

	draw_string(_font, Vector2(bx + 16.0, by + 24.0), headline, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.82, 1.0, 0.90) if won else Color(1.0, 0.80, 0.82))
	draw_string(_font, Vector2(bx + 16.0, by + 42.0), subline, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.72, 0.88, 0.96, 0.90))

	# Play Again button
	var btn_fill: Color = Color(0.18, 0.58, 0.46) if won else Color(0.72, 0.20, 0.26)
	if hover_replay:
		btn_fill = btn_fill.lightened(0.18)
	_draw_rounded_box(replay_rect, btn_fill, Color(0.92, 0.98, 1.0, 0.85), 1.5)
	_draw_centered_text(replay_rect, "Play Again [R]" if won else "Try Again [R]", 12, Color.WHITE)


func _draw_footer(vp: Vector2) -> void:
	var bar_h: float = 28.0
	var bar_r := Rect2(0.0, vp.y - bar_h, vp.x, bar_h)
	draw_rect(bar_r, Color(0.025, 0.055, 0.11, 0.82))
	draw_line(Vector2(0.0, vp.y - bar_h), Vector2(vp.x, vp.y - bar_h), Color(0.24, 0.46, 0.70, 0.45), 1.0)

	var hint: String = "L-Click/Space: Reveal & Chord · R-Click/F: Flag/? · M-Click: Chord · 1-3: Difficulty · R: Restart · M: Mute · F11: Fullscreen · G: Remix"
	if state == State.READY:
		hint = "First click is ALWAYS SAFE! · " + hint
	_draw_centered_text(bar_r, hint, 11, Color(0.64, 0.82, 0.95, 0.90))


func _draw_toast(vp: Vector2, msg: String) -> void:
	var a: float = clampf(remix_timer, 0.0, 1.0)
	var w: float = minf(vp.x - 40.0, 540.0)
	var r := Rect2((vp.x - w) * 0.5, 10.0, w, 30.0)
	_draw_rounded_box(r, Color(0.07, 0.18, 0.30, 0.94 * a), Color(0.40, 0.88, 1.0, 0.85 * a), 1.5)
	_draw_centered_text(r, msg, 12, Color(0.88, 0.98, 1.0, a))


func _draw_rounded_box(r: Rect2, fill: Color, border: Color, bw: float = 1.5) -> void:
	draw_rect(r, fill)
	draw_rect(r, border, false, bw)


func _draw_centered_text(r: Rect2, text: String, fsize: int, col: Color) -> void:
	var sz: Vector2 = _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
	var asc: float = _font.get_ascent(fsize)
	var x: float = r.position.x + (r.size.x - sz.x) * 0.5
	var y: float = r.position.y + (r.size.y + asc * 0.72) * 0.5
	draw_string(_font, Vector2(x, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
