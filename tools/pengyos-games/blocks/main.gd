extends Node2D
## Glacier Blocks — Modern Guideline Falling Blocks (Godot 4.8).
## 7-bag randomizer, SRS wall kicks, Hold piece, Next 3 preview, Ghost shadow,
## lock delay, DAS/ARR auto-repeat, crystal shatter particles, combos & SFX.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "blocks"
const COLS := 10
const ROWS := 20
const DAS := 0.14
const ARR := 0.042
const LOCK_LIMIT := 0.45

enum State { PLAYING, PAUSED, OVER }

# Piece definitions: base 4x4 cell offsets for rotation 0
const SHAPES := {
	"I": [Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1), Vector2i(3, 1)],
	"O": [Vector2i(1, 0), Vector2i(2, 0), Vector2i(1, 1), Vector2i(2, 1)],
	"T": [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1)],
	"S": [Vector2i(1, 0), Vector2i(2, 0), Vector2i(0, 1), Vector2i(1, 1)],
	"Z": [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(2, 1)],
	"J": [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1)],
	"L": [Vector2i(2, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1)],
}

const COLORS := {
	"I": Color(0.24, 0.88, 0.98),
	"O": Color(0.99, 0.82, 0.24),
	"T": Color(0.72, 0.42, 0.98),
	"S": Color(0.32, 0.90, 0.56),
	"Z": Color(0.96, 0.34, 0.42),
	"J": Color(0.30, 0.56, 0.98),
	"L": Color(0.98, 0.58, 0.22),
}

const PIECE_NAMES := ["I", "O", "T", "S", "Z", "J", "L"]

var sfx: Node
var state: int = State.PLAYING
var board: Array = [] # ROWS x COLS of String ("" or piece key)
var bag: Array[String] = []
var queue: Array[String] = []

var cur_kind: String = ""
var cur_rot: int = 0
var cur_pos: Vector2i = Vector2i.ZERO
var hold_kind: String = ""
var hold_used: bool = false

var score: int = 0
var best: int = 0
var lines_cleared: int = 0
var level: int = 1
var combo: int = -1
var b2b: bool = false

var fall_accum: float = 0.0
var lock_timer: float = 0.0
var lock_resets: int = 0

var move_dir: int = 0
var das_timer: float = 0.0
var arr_timer: float = 0.0
var soft_dropping: bool = false

var particles: Array[Dictionary] = []
var callouts: Array[Dictionary] = []
var beam: Dictionary = {}
var clear_flash_rows: Array[int] = []
var clear_flash_t: float = 0.0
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
	_reset_game()
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_try_rotate(1)
	_try_move(Vector2i(-1, 0))
	_hold_piece()
	_hard_drop()
	assert(score > 0, "hard drop should award score")
	print("SMOKE_OK blocks score=%d piece=%s hold=%s" % [score, cur_kind, hold_kind])
	get_tree().quit(0)

func _reset_game() -> void:
	board.clear()
	for _r in ROWS:
		var row: Array[String] = []
		row.resize(COLS)
		row.fill("")
		board.append(row)
	bag.clear()
	queue.clear()
	for _i in 6:
		queue.append(_draw_from_bag())
	hold_kind = ""
	hold_used = false
	score = 0
	lines_cleared = 0
	level = 1
	combo = -1
	b2b = false
	fall_accum = 0.0
	lock_timer = 0.0
	lock_resets = 0
	particles.clear()
	callouts.clear()
	beam.clear()
	clear_flash_rows.clear()
	clear_flash_t = 0.0
	state = State.PLAYING
	_spawn_next()

func _draw_from_bag() -> String:
	if bag.is_empty():
		for p in PIECE_NAMES:
			bag.append(p)
		for i in range(bag.size() - 1, 0, -1):
			var j := _rng.randi_range(0, i)
			var tmp := bag[i]
			bag[i] = bag[j]
			bag[j] = tmp
	return bag.pop_back()

func _cells_for(kind: String, rot: int) -> Array[Vector2i]:
	var base: Array = SHAPES[kind]
	var out: Array[Vector2i] = []
	var dim := 4 if kind == "I" else (4 if kind == "O" else 3)
	for c in base:
		var v: Vector2i = c
		if kind == "O":
			out.append(v)
			continue
		for _r in (rot % 4):
			v = Vector2i(dim - 1 - v.y, v.x)
		out.append(v)
	return out

func _fits(kind: String, rot: int, pos: Vector2i) -> bool:
	for c in _cells_for(kind, rot):
		var gx := pos.x + c.x
		var gy := pos.y + c.y
		if gx < 0 or gx >= COLS or gy >= ROWS:
			return false
		if gy >= 0 and board[gy][gx] != "":
			return false
	return true

func _spawn_next() -> void:
	cur_kind = queue.pop_front()
	queue.append(_draw_from_bag())
	cur_rot = 0
	cur_pos = Vector2i(3, 0)
	if not _fits(cur_kind, cur_rot, cur_pos):
		cur_pos.y = -1
	if not _fits(cur_kind, cur_rot, cur_pos):
		state = State.OVER
		sfx.play_lose()
		if score > best:
			best = score
			Shell.save_best(SLUG, best)
	hold_used = false
	fall_accum = 0.0
	lock_timer = 0.0
	lock_resets = 0

func _hold_piece() -> void:
	if state != State.PLAYING or hold_used:
		return
	sfx.play_click(1.15)
	if hold_kind.is_empty():
		hold_kind = cur_kind
		_spawn_next()
	else:
		var prev := hold_kind
		hold_kind = cur_kind
		cur_kind = prev
		cur_rot = 0
		cur_pos = Vector2i(3, 0)
		fall_accum = 0.0
		lock_timer = 0.0
		lock_resets = 0
	hold_used = true

func _try_move(delta: Vector2i) -> bool:
	if state != State.PLAYING:
		return false
	if _fits(cur_kind, cur_rot, cur_pos + delta):
		cur_pos += delta
		if delta.x != 0:
			sfx.play_move()
			if _on_ground() and lock_resets < 15:
				lock_timer = 0.0
				lock_resets += 1
		return true
	return false

func _try_rotate(dir: int) -> bool:
	if state != State.PLAYING:
		return false
	var next_rot := (cur_rot + dir + 4) % 4
	var kicks: Array[Vector2i] = [
		Vector2i(0, 0), Vector2i(-1, 0), Vector2i(1, 0),
		Vector2i(0, -1), Vector2i(-1, -1), Vector2i(1, -1),
		Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, 1),
	]
	for k in kicks:
		if _fits(cur_kind, next_rot, cur_pos + k):
			cur_rot = next_rot
			cur_pos += k
			sfx.play_rotate()
			if _on_ground() and lock_resets < 15:
				lock_timer = 0.0
				lock_resets += 1
			return true
	return false

func _on_ground() -> bool:
	return not _fits(cur_kind, cur_rot, cur_pos + Vector2i(0, 1))

func _ghost_y() -> int:
	var y := cur_pos.y
	while _fits(cur_kind, cur_rot, Vector2i(cur_pos.x, y + 1)):
		y += 1
	return y

func _hard_drop() -> void:
	if state != State.PLAYING:
		return
	var start_y := cur_pos.y
	var gy := _ghost_y()
	var dist := gy - start_y
	score += dist * 2
	var cells := _cells_for(cur_kind, cur_rot)
	var min_x := COLS
	var max_x := 0
	for c in cells:
		min_x = mini(min_x, cur_pos.x + c.x)
		max_x = maxi(max_x, cur_pos.x + c.x)
	beam = {"x0": min_x, "x1": max_x + 1, "y0": start_y, "y1": gy + 2, "t": 0.16, "col": COLORS[cur_kind]}
	cur_pos.y = gy
	shake = maxf(shake, 4.5)
	sfx.play_drop()
	_lock_piece()

func _lock_piece() -> void:
	for c in _cells_for(cur_kind, cur_rot):
		var gx := cur_pos.x + c.x
		var gy := cur_pos.y + c.y
		if gy >= 0 and gy < ROWS and gx >= 0 and gx < COLS:
			board[gy][gx] = cur_kind

	# Check completed rows
	var full: Array[int] = []
	for r in ROWS:
		var ok := true
		for c in COLS:
			if board[r][c] == "":
				ok = false
				break
		if ok:
			full.append(r)

	if full.size() > 0:
		clear_flash_rows = full.duplicate()
		clear_flash_t = 0.18
		var layout := _board_rect()
		for r in full:
			for c in COLS:
				var col: Color = COLORS.get(board[r][c], Color.WHITE)
				var p := layout.position + Vector2((c + 0.5) * layout.size.x / COLS, (r + 0.5) * layout.size.y / ROWS)
				for _k in 4:
					particles.append({
						"pos": p,
						"vel": Vector2(_rng.randf_range(-190.0, 190.0), _rng.randf_range(-220.0, -40.0)),
						"r": _rng.randf_range(2.5, 5.5),
						"life": 0.55,
						"max_life": 0.55,
						"col": col.lightened(0.25),
					})
		# Collapse rows
		full.sort()
		for idx in range(full.size() - 1, -1, -1):
			board.remove_at(full[idx])
		for _k in full.size():
			var empty: Array[String] = []
			empty.resize(COLS)
			empty.fill("")
			board.push_front(empty)

		var n := full.size()
		lines_cleared += n
		level = 1 + lines_cleared / 10
		combo += 1
		var base_pts: int = [0, 100, 300, 500, 800][mini(n, 4)]
		var mult := 1.5 if (n == 4 and b2b) else 1.0
		b2b = (n == 4)
		var gained := int(round(base_pts * level * mult)) + maxi(0, combo) * 50 * level
		score += gained
		shake = maxf(shake, 4.0 + n * 2.5)
		sfx.play_line_clear(n)
		var label: String = ["", "SINGLE", "DOUBLE!", "TRIPLE!", "GLACIER TETRIS!"][mini(n, 4)]
		if combo > 0:
			label += "  ×%d" % (combo + 1)
		callouts.append({"text": label + "\n+%d" % gained, "life": 1.0, "max_life": 1.0, "y_off": 0.0})
	else:
		combo = -1

	if score > best:
		best = score
		Shell.save_best(SLUG, best)
	_spawn_next()

func _gravity_interval() -> float:
	return maxf(0.06, 0.78 * pow(0.84, float(level - 1)))

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if event.pressed and not event.echo:
			match event.keycode:
				KEY_LEFT, KEY_A:
					move_dir = -1
					das_timer = 0.0
					arr_timer = 0.0
					_try_move(Vector2i(-1, 0))
				KEY_RIGHT, KEY_D:
					move_dir = 1
					das_timer = 0.0
					arr_timer = 0.0
					_try_move(Vector2i(1, 0))
				KEY_DOWN, KEY_S:
					soft_dropping = true
				KEY_UP, KEY_X, KEY_W:
					_try_rotate(1)
				KEY_Z, KEY_Q:
					_try_rotate(-1)
				KEY_SPACE:
					if state == State.OVER:
						_reset_game()
					else:
						_hard_drop()
				KEY_C, KEY_SHIFT:
					_hold_piece()
				KEY_P, KEY_ESCAPE:
					if state == State.PLAYING:
						state = State.PAUSED
					elif state == State.PAUSED:
						state = State.PLAYING
				KEY_R, KEY_F2:
					_reset_game()
				KEY_M:
					sfx.muted = not sfx.muted
				KEY_F11:
					Shell.toggle_fullscreen()
				KEY_G:
					if state != State.PLAYING:
						remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
						remix_timer = 4.0
		elif not event.pressed:
			if event.keycode in [KEY_LEFT, KEY_A] and move_dir == -1:
				move_dir = 0
			elif event.keycode in [KEY_RIGHT, KEY_D] and move_dir == 1:
				move_dir = 0
			elif event.keycode in [KEY_DOWN, KEY_S]:
				soft_dropping = false
	elif event is InputEventJoypadButton:
		if event.pressed:
			match event.button_index:
				JOY_BUTTON_DPAD_LEFT:
					move_dir = -1; das_timer = 0.0; arr_timer = 0.0; _try_move(Vector2i(-1, 0))
				JOY_BUTTON_DPAD_RIGHT:
					move_dir = 1; das_timer = 0.0; arr_timer = 0.0; _try_move(Vector2i(1, 0))
				JOY_BUTTON_DPAD_DOWN:
					soft_dropping = true
				JOY_BUTTON_DPAD_UP, JOY_BUTTON_Y:
					if state == State.OVER: _reset_game()
					else: _hard_drop()
				JOY_BUTTON_A:
					if state == State.OVER: _reset_game()
					else: _try_rotate(1)
				JOY_BUTTON_B, JOY_BUTTON_X:
					_try_rotate(-1)
				JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER:
					_hold_piece()
				JOY_BUTTON_START:
					if state == State.PLAYING: state = State.PAUSED
					elif state == State.PAUSED: state = State.PLAYING
					elif state == State.OVER: _reset_game()
				JOY_BUTTON_BACK:
					_reset_game()
		else:
			if event.button_index == JOY_BUTTON_DPAD_LEFT and move_dir == -1: move_dir = 0
			elif event.button_index == JOY_BUTTON_DPAD_RIGHT and move_dir == 1: move_dir = 0
			elif event.button_index == JOY_BUTTON_DPAD_DOWN: soft_dropping = false

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	clear_flash_t = maxf(0.0, clear_flash_t - dt)
	if not beam.is_empty():
		beam["t"] -= dt
		if beam["t"] <= 0.0:
			beam.clear()

	# Particles
	var i := particles.size() - 1
	while i >= 0:
		particles[i]["life"] -= dt
		if particles[i]["life"] <= 0.0:
			particles.remove_at(i)
		else:
			particles[i]["pos"] += particles[i]["vel"] * dt
			particles[i]["vel"].y += 460.0 * dt
		i -= 1
	i = callouts.size() - 1
	while i >= 0:
		callouts[i]["life"] -= dt
		if callouts[i]["life"] <= 0.0:
			callouts.remove_at(i)
		else:
			callouts[i]["y_off"] -= 36.0 * dt
		i -= 1

	if state == State.PLAYING:
		# DAS / ARR horizontal repeat
		if move_dir != 0:
			das_timer += dt
			if das_timer >= DAS:
				arr_timer += dt
				while arr_timer >= ARR:
					arr_timer -= ARR
					_try_move(Vector2i(move_dir, 0))

		var interval := _gravity_interval()
		if soft_dropping:
			interval = minf(interval, 0.045)
		fall_accum += dt
		if fall_accum >= interval:
			fall_accum = 0.0
			if _try_move(Vector2i(0, 1)):
				if soft_dropping:
					score += 1
				lock_timer = 0.0
			else:
				pass

		if _on_ground():
			lock_timer += dt
			if lock_timer >= LOCK_LIMIT:
				sfx.play_click(0.8)
				_lock_piece()
		else:
			lock_timer = 0.0

	queue_redraw()

func _board_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var cell := floorf(minf((vp.y - 56.0) / float(ROWS), (vp.x - 360.0) / float(COLS)))
	cell = maxf(cell, 18.0)
	var bw := cell * COLS
	var bh := cell * ROWS
	return Rect2((vp.x - bw) * 0.5, (vp.y - bh) * 0.5, bw, bh)

func _draw() -> void:
	var vp := get_viewport_rect().size
	var off := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	draw_set_transform(off, 0.0, Vector2.ONE)

	# Background gradient
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.035, 0.067, 0.125))
	for i in 12:
		var t := float(i) / 11.0
		draw_rect(Rect2(0, vp.y * float(i) / 12.0, vp.x, vp.y / 12.0 + 1.0),
			Color(0.032, 0.062, 0.125).lerp(Color(0.068, 0.155, 0.245), t))

	var br := _board_rect()
	var cell := br.size.x / float(COLS)

	# Board frame & subtle grid
	draw_rect(br.grow(6.0), Color(0.02, 0.04, 0.09, 0.92))
	draw_rect(br.grow(6.0), Color(0.32, 0.68, 0.88, 0.65), false, 2.0)
	for c in range(1, COLS):
		var x := br.position.x + c * cell
		draw_line(Vector2(x, br.position.y), Vector2(x, br.end.y), Color(1, 1, 1, 0.05), 1.0)
	for r in range(1, ROWS):
		var y := br.position.y + r * cell
		draw_line(Vector2(br.position.x, y), Vector2(br.end.x, y), Color(1, 1, 1, 0.05), 1.0)

	# Hard drop light beam
	if not beam.is_empty():
		var a: float = (beam["t"] / 0.16) * 0.28
		var bc: Color = beam["col"]
		bc.a = a
		draw_rect(Rect2(
			br.position.x + beam["x0"] * cell,
			br.position.y + maxi(0, beam["y0"]) * cell,
			(beam["x1"] - beam["x0"]) * cell,
			(beam["y1"] - maxi(0, beam["y0"])) * cell
		), bc)

	# Locked blocks
	for r in ROWS:
		for c in COLS:
			var k: String = board[r][c]
			if k != "":
				_draw_block(br.position + Vector2(c * cell, r * cell), cell, COLORS[k], 1.0)

	# Line clear flash
	if clear_flash_t > 0.0:
		var fa := (clear_flash_t / 0.18) * 0.75
		for r in clear_flash_rows:
			draw_rect(Rect2(br.position.x, br.position.y + r * cell, br.size.x, cell), Color(0.85, 0.98, 1.0, fa))

	# Ghost piece & active piece
	if state != State.OVER and not cur_kind.is_empty():
		var gy := _ghost_y()
		var col: Color = COLORS[cur_kind]
		for c in _cells_for(cur_kind, cur_rot):
			var gx := cur_pos.x + c.x
			var ry := gy + c.y
			if ry >= 0:
				var rect := Rect2(br.position + Vector2(gx * cell + 2, ry * cell + 2), Vector2(cell - 4, cell - 4))
				draw_rect(rect, Color(col.r, col.g, col.b, 0.16))
				draw_rect(rect, Color(col.r, col.g, col.b, 0.55), false, 1.5)
		for c in _cells_for(cur_kind, cur_rot):
			var gx := cur_pos.x + c.x
			var ry := cur_pos.y + c.y
			if ry >= 0:
				_draw_block(br.position + Vector2(gx * cell, ry * cell), cell, col, 1.0)

	# Left panel: HOLD + Stats
	var panel_w := 148.0
	var lx := br.position.x - panel_w - 22.0
	_draw_panel(Rect2(lx, br.position.y, panel_w, 114.0), "HOLD  [C]")
	if not hold_kind.is_empty():
		_draw_mini_piece(hold_kind, Vector2(lx + panel_w * 0.5, br.position.y + 68.0), 20.0, 0.45 if hold_used else 1.0)

	_draw_panel(Rect2(lx, br.position.y + 132.0, panel_w, 224.0), "STATS")
	_draw_stat(lx + 14.0, br.position.y + 178.0, "SCORE", str(score))
	_draw_stat(lx + 14.0, br.position.y + 228.0, "BEST", str(best))
	_draw_stat(lx + 14.0, br.position.y + 278.0, "LEVEL", str(level))
	_draw_stat(lx + 14.0, br.position.y + 328.0, "LINES", str(lines_cleared))

	# Right panel: NEXT 3 + Controls
	var rx := br.end.x + 22.0
	_draw_panel(Rect2(rx, br.position.y, panel_w, 268.0), "NEXT")
	for idx in mini(3, queue.size()):
		_draw_mini_piece(queue[idx], Vector2(rx + panel_w * 0.5, br.position.y + 72.0 + idx * 72.0), 20.0, 1.0)

	_draw_panel(Rect2(rx, br.position.y + 286.0, panel_w, 184.0), "CONTROLS")
	var hints := ["← →  Move", "↑ / X  Rotate", "Space  Drop", "C / LB  Hold", "P / Esc  Pause", "M  Sound"]
	for idx in hints.size():
		draw_string(_font, Vector2(rx + 12.0, br.position.y + 330.0 + idx * 22.0), hints[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.78, 0.90, 0.98, 0.85))

	# Particles & Callouts
	for pt in particles:
		var a := clampf(pt["life"] / pt["max_life"], 0.0, 1.0)
		var c: Color = pt["col"]
		c.a = a
		draw_circle(pt["pos"], pt["r"] * a, c)
	for co in callouts:
		var a := clampf(co["life"] / co["max_life"], 0.0, 1.0)
		_draw_centered(br.get_center() + Vector2(0, co["y_off"]), co["text"], 22, Color(0.70, 0.98, 1.0, a))

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 14.0), remix_notice, 13, Color(0.55, 0.96, 0.78))

	if state == State.PAUSED:
		_draw_overlay(vp, "PAUSED", "Esc / Start to resume · R: Restart · G: Remix in Godot")
	elif state == State.OVER:
		_draw_overlay(vp, "GAME OVER", "Score %d · Best %d · Level %d\nSpace / A to play again · G: Remix in Godot" % [score, best, level])

func _draw_block(pos: Vector2, size: float, col: Color, alpha: float) -> void:
	var c := Color(col.r, col.g, col.b, alpha)
	var r := Rect2(pos + Vector2(1.5, 1.5), Vector2(size - 3.0, size - 3.0))
	draw_rect(r, c)
	# Top/left crystalline highlight
	draw_rect(Rect2(r.position, Vector2(r.size.x, 3.5)), c.lightened(0.42))
	draw_rect(Rect2(r.position, Vector2(3.5, r.size.y)), c.lightened(0.28))
	# Bottom/right bevel shadow
	draw_rect(Rect2(Vector2(r.position.x, r.end.y - 3.5), Vector2(r.size.x, 3.5)), c.darkened(0.32))
	draw_rect(Rect2(Vector2(r.end.x - 3.5, r.position.y), Vector2(3.5, r.size.y)), c.darkened(0.25))

func _draw_mini_piece(kind: String, center: Vector2, sz: float, alpha: float) -> void:
	var cells := _cells_for(kind, 0)
	var mn := Vector2(99, 99)
	var mx := Vector2(-99, -99)
	for c in cells:
		mn = Vector2(minf(mn.x, c.x), minf(mn.y, c.y))
		mx = Vector2(maxf(mx.x, c.x + 1), maxf(mx.y, c.y + 1))
	var dims := (mx - mn) * sz
	var origin := center - dims * 0.5
	for c in cells:
		_draw_block(origin + (Vector2(c.x, c.y) - mn) * sz, sz, COLORS[kind], alpha)

func _draw_panel(rect: Rect2, title: String) -> void:
	draw_rect(rect, Color(0.05, 0.11, 0.19, 0.85))
	draw_rect(rect, Color(0.32, 0.68, 0.88, 0.45), false, 1.5)
	draw_string(_font, rect.position + Vector2(12.0, 22.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.68, 0.88, 0.98))

func _draw_stat(x: float, y: float, label: String, val: String) -> void:
	draw_string(_font, Vector2(x, y), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.60, 0.78, 0.90))
	draw_string(_font, Vector2(x, y + 20.0), val, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)

func _draw_centered(pos: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var w := _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		var p := Vector2(pos.x - w * 0.5, pos.y + idx * (sz + 8))
		draw_string(_font, p + Vector2(1.5, 1.5), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, Color(0, 0, 0, col.a * 0.6))
		draw_string(_font, p, lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.62))
	var cw := minf(vp.x * 0.8, 520.0)
	var rect := Rect2((vp.x - cw) * 0.5, vp.y * 0.36, cw, 124.0)
	draw_rect(rect, Color(0.04, 0.09, 0.18, 0.94))
	draw_rect(rect, Color(0.42, 0.82, 0.96, 0.75), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, rect.position.y + 42.0), title, 28, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, rect.position.y + 76.0), sub, 14, Color(0.84, 0.94, 1.0))
