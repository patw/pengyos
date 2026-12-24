extends Node2D
## Icefloe 2048 — Smooth animated tile fusion puzzle (Godot 4.8).
## Controls: Arrows / WASD / Swipe / Gamepad D-pad | Z/U/B: Undo | R: Restart | M: Mute | G: Remix.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "merge"
const N := 4
const SLIDE_DUR := 0.11

var sfx: Node
var grid: Array = [] # N x N of int
var score: int = 0
var best: int = 0
var won: bool = false
var endless: bool = false
var game_over: bool = false

var undo_stack: Array[Dictionary] = []
var anim_tiles: Array[Dictionary] = [] # {from, to, val, merged, spawned}
var anim_t: float = 1.0
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []

var drag_start: Vector2 = Vector2.ZERO
var dragging: bool = false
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
	_slide(Vector2i(-1, 0))
	_slide(Vector2i(0, 1))
	_slide(Vector2i(1, 0))
	_undo()
	print("SMOKE_OK merge score=%d undo_depth=%d" % [score, undo_stack.size()])
	get_tree().quit(0)

func _reset_game() -> void:
	grid.clear()
	for _r in N:
		var row: Array[int] = [0, 0, 0, 0]
		grid.append(row)
	score = 0
	won = false
	endless = false
	game_over = false
	undo_stack.clear()
	anim_tiles.clear()
	particles.clear()
	popups.clear()
	_spawn_tile()
	_spawn_tile()
	anim_t = 1.0

func _clone_grid() -> Array:
	var out := []
	for r in N:
		out.append(grid[r].duplicate())
	return out

func _spawn_tile() -> Vector2i:
	var empties: Array[Vector2i] = []
	for r in N:
		for c in N:
			if grid[r][c] == 0:
				empties.append(Vector2i(c, r))
	if empties.is_empty():
		return Vector2i(-1, -1)
	var pick := empties[_rng.randi_range(0, empties.size() - 1)]
	grid[pick.y][pick.x] = 4 if _rng.randf() < 0.1 else 2
	return pick

func _undo() -> void:
	if undo_stack.is_empty():
		return
	var prev: Dictionary = undo_stack.pop_back()
	grid = prev["grid"]
	score = prev["score"]
	game_over = false
	anim_tiles.clear()
	anim_t = 1.0
	sfx.play_click(0.85)

func _slide(dir: Vector2i) -> void:
	if game_over:
		return
	var snap_grid := _clone_grid()
	var snap_score := score
	var moved := false
	var gained := 0
	var max_merge := 0
	var moves: Array[Dictionary] = []

	var xs := [0, 1, 2, 3] if dir.x <= 0 else [3, 2, 1, 0]
	var ys := [0, 1, 2, 3] if dir.y <= 0 else [3, 2, 1, 0]
	var merged_mark := [[false, false, false, false], [false, false, false, false], [false, false, false, false], [false, false, false, false]]

	for y in ys:
		for x in xs:
			var val: int = grid[y][x]
			if val == 0:
				continue
			var cx: int = x
			var cy: int = y
			var did_merge := false
			while true:
				var nx: int = cx + dir.x
				var ny: int = cy + dir.y
				if nx < 0 or nx >= N or ny < 0 or ny >= N:
					break
				if grid[ny][nx] == 0:
					grid[ny][nx] = val
					grid[cy][cx] = 0
					cx = nx
					cy = ny
					moved = true
				elif grid[ny][nx] == val and not merged_mark[ny][nx]:
					grid[ny][nx] = val * 2
					grid[cy][cx] = 0
					merged_mark[ny][nx] = true
					cx = nx
					cy = ny
					gained += val * 2
					max_merge = maxi(max_merge, val * 2)
					moved = true
					did_merge = true
					break
				else:
					break
			moves.append({"from": Vector2(x, y), "to": Vector2(cx, cy), "val": val * 2 if did_merge else val, "merged": did_merge, "spawned": false})

	if not moved:
		return

	undo_stack.append({"grid": snap_grid, "score": snap_score})
	if undo_stack.size() > 25:
		undo_stack.remove_at(0)

	score += gained
	if score > best:
		best = score
		Shell.save_best(SLUG, best)

	var sp := _spawn_tile()
	if sp.x >= 0:
		moves.append({"from": Vector2(sp.x, sp.y), "to": Vector2(sp.x, sp.y), "val": grid[sp.y][sp.x], "merged": false, "spawned": true})

	anim_tiles = moves
	anim_t = 0.0

	var br := _board_rect()
	if gained > 0:
		var pitch := 0.9 + log(float(max_merge)) / log(2.0) * 0.06
		sfx.play_score(clampf(pitch, 0.9, 1.8))
		popups.append({"pos": Vector2(br.end.x - 60.0, br.position.y - 24.0), "text": "+%d" % gained, "life": 0.75, "max_life": 0.75})
		for m in moves:
			if m["merged"]:
				var p := _cell_center(br, m["to"])
				var col := _tile_color(m["val"])
				for _k in 10:
					var a := _rng.randf_range(0.0, TAU)
					var s := _rng.randf_range(50.0, 175.0)
					particles.append({
						"pos": p, "vel": Vector2(cos(a), sin(a)) * s,
						"r": _rng.randf_range(2.5, 5.0), "life": 0.45, "max_life": 0.45,
						"col": col.lightened(0.35),
					})
	else:
		sfx.play_move()

	if not won and max_merge >= 2048:
		won = true
		sfx.play_win()

	if not _has_moves():
		game_over = true
		sfx.play_lose()

func _has_moves() -> bool:
	for r in N:
		for c in N:
			if grid[r][c] == 0:
				return true
			if c + 1 < N and grid[r][c] == grid[r][c + 1]:
				return true
			if r + 1 < N and grid[r][c] == grid[r + 1][c]:
				return true
	return false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if won and not endless and event.keycode in [KEY_SPACE, KEY_ENTER]:
			endless = true
			return
		match event.keycode:
			KEY_LEFT, KEY_A: _slide(Vector2i(-1, 0))
			KEY_RIGHT, KEY_D: _slide(Vector2i(1, 0))
			KEY_UP, KEY_W: _slide(Vector2i(0, -1))
			KEY_DOWN, KEY_S: _slide(Vector2i(0, 1))
			KEY_Z, KEY_U, KEY_BACKSPACE: _undo()
			KEY_R, KEY_F2: _reset_game()
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G:
				remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG)
				remix_timer = 4.0
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			drag_start = event.position
			dragging = true
		elif dragging:
			dragging = false
			var d: Vector2 = event.position - drag_start
			if d.length() >= 32.0:
				if absf(d.x) > absf(d.y):
					_slide(Vector2i(1 if d.x > 0 else -1, 0))
				else:
					_slide(Vector2i(0, 1 if d.y > 0 else -1))
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_DPAD_LEFT: _slide(Vector2i(-1, 0))
			JOY_BUTTON_DPAD_RIGHT: _slide(Vector2i(1, 0))
			JOY_BUTTON_DPAD_UP: _slide(Vector2i(0, -1))
			JOY_BUTTON_DPAD_DOWN: _slide(Vector2i(0, 1))
			JOY_BUTTON_B: _undo()
			JOY_BUTTON_A:
				if won and not endless: endless = true
				elif game_over: _reset_game()
			JOY_BUTTON_START, JOY_BUTTON_BACK: _reset_game()

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	if anim_t < 1.0:
		anim_t = minf(1.0, anim_t + dt / SLIDE_DUR)
	var i := particles.size() - 1
	while i >= 0:
		particles[i]["life"] -= dt
		if particles[i]["life"] <= 0.0: particles.remove_at(i)
		else: particles[i]["pos"] += particles[i]["vel"] * dt
		i -= 1
	i = popups.size() - 1
	while i >= 0:
		popups[i]["life"] -= dt
		if popups[i]["life"] <= 0.0: popups.remove_at(i)
		else: popups[i]["pos"].y -= 38.0 * dt
		i -= 1
	queue_redraw()

func _board_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var side := floorf(minf(vp.x - 48.0, vp.y - 168.0))
	side = maxf(side, 240.0)
	return Rect2((vp.x - side) * 0.5, 118.0 + (vp.y - 168.0 - side) * 0.5, side, side)

func _cell_center(br: Rect2, cell: Vector2) -> Vector2:
	var pad := 12.0
	var inner := (br.size.x - pad * (N + 1)) / float(N)
	return br.position + Vector2(pad + cell.x * (inner + pad) + inner * 0.5, pad + cell.y * (inner + pad) + inner * 0.5)

func _tile_color(v: int) -> Color:
	match v:
		2: return Color(0.79, 0.90, 0.96)
		4: return Color(0.62, 0.84, 0.95)
		8: return Color(0.36, 0.74, 0.94)
		16: return Color(0.22, 0.58, 0.92)
		32: return Color(0.24, 0.44, 0.88)
		64: return Color(0.22, 0.80, 0.64)
		128: return Color(0.18, 0.72, 0.52)
		256: return Color(0.42, 0.36, 0.88)
		512: return Color(0.62, 0.32, 0.88)
		1024: return Color(0.84, 0.30, 0.72)
		2048: return Color(0.96, 0.76, 0.22)
		_: return Color(0.98, 0.46, 0.24)

func _draw() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.043, 0.082, 0.145))
	var br := _board_rect()

	# Header
	draw_string(_font, Vector2(br.position.x, 52.0), "ICEFLOE 2048", HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Color.WHITE)
	draw_string(_font, Vector2(br.position.x, 76.0), "Arrows/Swipe · Z: Undo · R: New · G: Remix", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.70, 0.86, 0.96, 0.85))

	_draw_score_box(Rect2(br.end.x - 210.0, 24.0, 98.0, 56.0), "SCORE", str(score))
	_draw_score_box(Rect2(br.end.x - 102.0, 24.0, 102.0, 56.0), "BEST", str(best))

	# Board container
	draw_rect(br, Color(0.08, 0.15, 0.24))
	draw_rect(br, Color(0.32, 0.66, 0.86, 0.45), false, 2.0)

	var pad := 12.0
	var inner := (br.size.x - pad * (N + 1)) / float(N)
	for r in N:
		for c in N:
			var pos := br.position + Vector2(pad + c * (inner + pad), pad + r * (inner + pad))
			draw_rect(Rect2(pos, Vector2(inner, inner)), Color(0.12, 0.21, 0.33))

	# Tiles (animated or static)
	var ease_t := 1.0 - pow(1.0 - anim_t, 3.0)
	if anim_t < 1.0 and not anim_tiles.is_empty():
		for m in anim_tiles:
			var cpos := (m["from"] as Vector2).lerp(m["to"] as Vector2, ease_t)
			var sc := 1.0
			if m["spawned"]:
				sc = ease_t
			elif m["merged"]:
				sc = 1.0 + sin(anim_t * PI) * 0.14
			_draw_tile(_cell_center(br, cpos), inner * sc, m["val"])
	else:
		for r in N:
			for c in N:
				if grid[r][c] > 0:
					_draw_tile(_cell_center(br, Vector2(c, r)), inner, grid[r][c])

	for pt in particles:
		var a := clampf(pt["life"] / pt["max_life"], 0.0, 1.0)
		var c: Color = pt["col"]
		c.a = a
		draw_circle(pt["pos"], pt["r"] * a, c)
	for pp in popups:
		var a := clampf(pp["life"] / pp["max_life"], 0.0, 1.0)
		draw_string(_font, pp["pos"], pp["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(0.62, 1.0, 0.84, a))

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 14.0), remix_notice, 13, Color(0.55, 0.96, 0.78))

	if won and not endless:
		_draw_overlay(vp, "2048 REACHED!", "Space / A to keep going · R for a new game")
	elif game_over:
		_draw_overlay(vp, "FROZEN SOLID", "Final Score %d · Best %d\nZ to Undo · R for a new game" % [score, best])

func _draw_tile(center: Vector2, sz: float, val: int) -> void:
	if sz < 4.0:
		return
	var col := _tile_color(val)
	var rect := Rect2(center - Vector2(sz, sz) * 0.5, Vector2(sz, sz))
	draw_rect(rect, col)
	draw_rect(Rect2(rect.position, Vector2(sz, 4.0)), col.lightened(0.35))
	draw_rect(Rect2(Vector2(rect.position.x, rect.end.y - 4.0), Vector2(sz, 4.0)), col.darkened(0.25))
	var txt := str(val)
	var fsz := int(sz * (0.40 if txt.length() <= 2 else (0.32 if txt.length() == 3 else 0.25)))
	var tc := Color(0.08, 0.16, 0.24) if val <= 4 else Color.WHITE
	var tsize := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz)
	draw_string(_font, center + Vector2(-tsize.x * 0.5, tsize.y * 0.32), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, tc)

func _draw_score_box(r: Rect2, label: String, val: String) -> void:
	draw_rect(r, Color(0.08, 0.16, 0.26))
	draw_rect(r, Color(0.35, 0.72, 0.90, 0.4), false, 1.5)
	_draw_centered(Vector2(r.get_center().x, r.position.y + 18.0), label, 11, Color(0.68, 0.86, 0.96))
	_draw_centered(Vector2(r.get_center().x, r.position.y + 44.0), val, 20, Color.WHITE)

func _draw_centered(pos: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var w := _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos.x - w * 0.5, pos.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.04, 0.08, 0.65))
	var cw := minf(vp.x * 0.82, 460.0)
	var rect := Rect2((vp.x - cw) * 0.5, vp.y * 0.40, cw, 118.0)
	draw_rect(rect, Color(0.05, 0.11, 0.20, 0.95))
	draw_rect(rect, Color(0.45, 0.85, 0.98, 0.75), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, rect.position.y + 42.0), title, 26, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, rect.position.y + 74.0), sub, 14, Color(0.84, 0.94, 1.0))
