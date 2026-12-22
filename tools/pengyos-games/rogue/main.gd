extends Node2D
## Ice Rogue — 5-floor roguelike dungeon crawl (Godot 4.8).
## Arrows/WASD/Gamepad: move & attack | Space/Enter: descend stairs / wait
## F / X: Cast Frost Nova scroll | R: New Run | M: Mute | G: Remix in Godot.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "rogue"
const MAP_W := 38
const MAP_H := 22
const MAX_FLOOR := 5
const FOV_R := 7

enum Tile { WALL, FLOOR, STAIRS }
enum State { PLAYING, WON, DEAD }

var sfx: Node
var state: int = State.PLAYING
var floor_num: int = 1
var best_gold: int = 0

var grid: Array = []
var seen: Array = []
var vis: Array = []

var p_pos: Vector2i = Vector2i(2, 2)
var p_draw: Vector2 = Vector2(2, 2)
var hp: int = 28
var max_hp: int = 28
var atk: int = 5
var def: int = 1
var xp: int = 0
var lvl: int = 1
var gold: int = 0
var novas: int = 1

var enemies: Array[Dictionary] = []
var items: Array[Dictionary] = []
var floaters: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var log_lines: Array[String] = []
var elapsed: float = 0.0
var shake: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0

var _rng := RandomNumberGenerator.new()
var _font: Font

func _ready() -> void:
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = SfxScript.new()
	add_child(sfx)
	best_gold = Shell.load_best(SLUG, 0)
	_new_run()
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_try_turn(Vector2i(1, 0))
	_try_turn(Vector2i(0, 1))
	assert(grid.size() == MAP_H, "dungeon map missing")
	assert(enemies.size() > 0, "enemies not spawned")
	print("SMOKE_OK rogue floor=%d hp=%d/%d enemies=%d" % [floor_num, hp, max_hp, enemies.size()])
	get_tree().quit(0)

func _log(msg: String) -> void:
	log_lines.append(msg)
	if log_lines.size() > 4:
		log_lines.remove_at(0)

func _new_run() -> void:
	state = State.PLAYING
	floor_num = 1
	hp = 28; max_hp = 28; atk = 5; def = 1; xp = 0; lvl = 1; gold = 0; novas = 1
	log_lines.clear()
	floaters.clear()
	particles.clear()
	_log("Descend 5 glacial floors and defeat The Thaw!")
	_generate_floor()

func _generate_floor() -> void:
	grid.clear(); seen.clear(); vis.clear()
	for _y in MAP_H:
		var r: Array[int] = []; r.resize(MAP_W); r.fill(Tile.WALL)
		var s: Array[bool] = []; s.resize(MAP_W); s.fill(false)
		var v: Array[bool] = []; v.resize(MAP_W); v.fill(false)
		grid.append(r); seen.append(s); vis.append(v)

	enemies.clear()
	items.clear()
	var rooms: Array[Rect2i] = []
	for _attempt in 40:
		var rw := _rng.randi_range(4, 9)
		var rh := _rng.randi_range(4, 7)
		var rx := _rng.randi_range(1, MAP_W - rw - 2)
		var ry := _rng.randi_range(1, MAP_H - rh - 2)
		var rect := Rect2i(rx, ry, rw, rh)
		var overlap := false
		for other in rooms:
			if rect.grow(1).intersects(other):
				overlap = true
				break
		if not overlap:
			rooms.append(rect)
			for y in range(ry, ry + rh):
				for x in range(rx, rx + rw):
					grid[y][x] = Tile.FLOOR
			if rooms.size() > 1:
				_carve_corridor(rooms[rooms.size() - 2].get_center(), rect.get_center())
		if rooms.size() >= 9:
			break

	p_pos = rooms[0].get_center()
	p_draw = Vector2(p_pos)

	var last_center := rooms[rooms.size() - 1].get_center()
	if floor_num < MAX_FLOOR:
		grid[last_center.y][last_center.x] = Tile.STAIRS
	else:
		enemies.append({
			"name": "The Thaw", "glyph": "T", "pos": last_center, "draw": Vector2(last_center),
			"hp": 42, "max_hp": 42, "atk": 9, "xp": 50, "boss": true, "col": Color(1.0, 0.36, 0.22), "frozen": 0,
		})

	# Populate rooms with enemies & loot
	for idx in range(1, rooms.size()):
		var rm := rooms[idx]
		var e_cnt := _rng.randi_range(1, 2)
		for _k in e_cnt:
			var ep := Vector2i(_rng.randi_range(rm.position.x, rm.end.x - 1), _rng.randi_range(rm.position.y, rm.end.y - 1))
			if ep != last_center and _enemy_at(ep) == -1:
				enemies.append(_make_enemy(ep))
		if _rng.randf() < 0.78:
			var ip := Vector2i(_rng.randi_range(rm.position.x, rm.end.x - 1), _rng.randi_range(rm.position.y, rm.end.y - 1))
			if ip != last_center:
				items.append(_make_item(ip))

	_recompute_fov()

func _carve_corridor(a: Vector2i, b: Vector2i) -> void:
	var x := a.x
	while x != b.x:
		grid[a.y][x] = Tile.FLOOR
		x += 1 if b.x > x else -1
	var y := a.y
	while y != b.y:
		grid[y][b.x] = Tile.FLOOR
		y += 1 if b.y > y else -1
	grid[b.y][b.x] = Tile.FLOOR

func _make_enemy(pos: Vector2i) -> Dictionary:
	var roll := _rng.randi_range(0, mini(floor_num, 3))
	match roll:
		0: return {"name": "Frost Bat", "glyph": "b", "pos": pos, "draw": Vector2(pos), "hp": 8 + floor_num * 2, "max_hp": 8 + floor_num * 2, "atk": 3 + floor_num, "xp": 6, "boss": false, "col": Color(0.75, 0.62, 0.98), "frozen": 0}
		1: return {"name": "Snow Slime", "glyph": "s", "pos": pos, "draw": Vector2(pos), "hp": 11 + floor_num * 3, "max_hp": 11 + floor_num * 3, "atk": 4 + floor_num, "xp": 9, "boss": false, "col": Color(0.38, 0.90, 0.78), "frozen": 0}
		2: return {"name": "Ice Golem", "glyph": "G", "pos": pos, "draw": Vector2(pos), "hp": 16 + floor_num * 4, "max_hp": 16 + floor_num * 4, "atk": 5 + floor_num, "xp": 14, "boss": false, "col": Color(0.55, 0.85, 1.0), "frozen": 0}
		_: return {"name": "Yeti", "glyph": "Y", "pos": pos, "draw": Vector2(pos), "hp": 22 + floor_num * 4, "max_hp": 22 + floor_num * 4, "atk": 6 + floor_num, "xp": 18, "boss": false, "col": Color(0.95, 0.72, 0.36), "frozen": 0}

func _make_item(pos: Vector2i) -> Dictionary:
	var r := _rng.randf()
	if r < 0.35: return {"kind": "gold", "pos": pos, "val": _rng.randi_range(10, 28) * floor_num, "col": Color(1.0, 0.84, 0.25), "glyph": "$"}
	elif r < 0.65: return {"kind": "fish", "pos": pos, "val": 10 + floor_num * 2, "col": Color(0.38, 0.95, 0.62), "glyph": "+"}
	elif r < 0.78: return {"kind": "blade", "pos": pos, "val": 2, "col": Color(0.45, 0.92, 1.0), "glyph": "/"}
	elif r < 0.90: return {"kind": "shield", "pos": pos, "val": 1, "col": Color(0.62, 0.76, 1.0), "glyph": "]"}
	else: return {"kind": "nova", "pos": pos, "val": 1, "col": Color(0.88, 0.52, 1.0), "glyph": "*"}

func _enemy_at(pos: Vector2i) -> int:
	for i in enemies.size():
		if enemies[i]["pos"] == pos:
			return i
	return -1

func _recompute_fov() -> void:
	for y in MAP_H:
		for x in MAP_W:
			vis[y][x] = false
	for deg in range(0, 360, 4):
		var rad := deg_to_rad(float(deg))
		var dx := cos(rad)
		var dy := sin(rad)
		var rx := float(p_pos.x) + 0.5
		var ry := float(p_pos.y) + 0.5
		for _s in range(FOV_R * 2):
			var tx := int(floor(rx))
			var ty := int(floor(ry))
			if tx < 0 or tx >= MAP_W or ty < 0 or ty >= MAP_H:
				break
			vis[ty][tx] = true
			seen[ty][tx] = true
			if grid[ty][tx] == Tile.WALL:
				break
			rx += dx * 0.5
			ry += dy * 0.5

func _cast_nova() -> void:
	if state != State.PLAYING or novas <= 0:
		return
	novas -= 1
	sfx.play_powerup()
	shake = 7.0
	var hits := 0
	for i in range(enemies.size() - 1, -1, -1):
		var e := enemies[i]
		if Vector2(e["pos"]).distance_to(Vector2(p_pos)) <= 4.5:
			var dmg := 8 + lvl * 2
			e["hp"] -= dmg
			e["frozen"] = 3
			hits += 1
			floaters.append({"pos": Vector2(e["pos"]), "text": "-%d ❄" % dmg, "col": Color(0.55, 0.95, 1.0), "life": 0.9})
			if e["hp"] <= 0:
				_kill_enemy(i)
	_log("Frost Nova blasts %d foes!" % hits)
	_enemy_turn()

func _try_turn(delta: Vector2i) -> void:
	if state != State.PLAYING:
		return
	var target := p_pos + delta
	if delta != Vector2i.ZERO:
		if target.x < 0 or target.x >= MAP_W or target.y < 0 or target.y >= MAP_H or grid[target.y][target.x] == Tile.WALL:
			return
		var ei := _enemy_at(target)
		if ei != -1:
			var e := enemies[ei]
			var dmg := maxi(1, atk + _rng.randi_range(-1, 2))
			e["hp"] -= dmg
			sfx.play_hit()
			shake = 3.5
			floaters.append({"pos": Vector2(e["pos"]), "text": "-%d" % dmg, "col": Color(1.0, 0.85, 0.35), "life": 0.75})
			if e["hp"] <= 0:
				_kill_enemy(ei)
			else:
				_log("You strike %s for %d (%d HP left)." % [e["name"], dmg, e["hp"]])
		else:
			p_pos = target
			sfx.play_move()
			# Pick up items
			for i in range(items.size() - 1, -1, -1):
				if items[i]["pos"] == p_pos:
					_pickup(items[i])
					items.remove_at(i)
			if grid[p_pos.y][p_pos.x] == Tile.STAIRS:
				floor_num += 1
				sfx.play_score(1.2)
				_log("You descend to Floor %d..." % floor_num)
				_generate_floor()
				return
	_enemy_turn()
	_recompute_fov()

func _kill_enemy(idx: int) -> void:
	var e := enemies[idx]
	xp += int(e["xp"])
	gold += _rng.randi_range(8, 20) * floor_num
	if gold > best_gold: best_gold = gold; Shell.save_best(SLUG, best_gold)
	var is_boss: bool = e["boss"]
	_log("Defeated %s! (+%d XP)" % [e["name"], e["xp"]])
	enemies.remove_at(idx)
	if xp >= lvl * 20:
		xp -= lvl * 20
		lvl += 1
		max_hp += 6
		hp = mini(max_hp, hp + 8)
		atk += 2
		sfx.play_powerup()
		_log("Level up! Now Lv.%d (ATK %d, MaxHP %d)" % [lvl, atk, max_hp])
	if is_boss:
		state = State.WON
		sfx.play_win()
		_log("The Thaw is banished! Winter is saved!")

func _pickup(it: Dictionary) -> void:
	sfx.play_score()
	match it["kind"]:
		"gold":
			gold += it["val"]
			if gold > best_gold: best_gold = gold; Shell.save_best(SLUG, best_gold)
			_log("Found %d ice gold." % it["val"])
		"fish":
			hp = mini(max_hp, hp + it["val"])
			floaters.append({"pos": Vector2(p_pos), "text": "+%d HP" % it["val"], "col": Color(0.4, 0.96, 0.65), "life": 0.85})
			_log("Ate chilled fish (+%d HP)." % it["val"])
		"blade":
			atk += it["val"]
			_log("Equipped Frost Blade (+%d ATK)." % it["val"])
		"shield":
			def += it["val"]
			_log("Equipped Glacier Shield (+%d DEF)." % it["val"])
		"nova":
			novas += 1
			_log("Found a Frost Nova scroll! Press F to cast.")

func _enemy_turn() -> void:
	for e in enemies:
		if e["frozen"] > 0:
			e["frozen"] -= 1
			continue
		var ep: Vector2i = e["pos"]
		if not vis[ep.y][ep.x]:
			continue
		var d := p_pos - ep
		if abs(d.x) + abs(d.y) == 1:
			var dmg := maxi(1, int(e["atk"]) - def + _rng.randi_range(-1, 1))
			hp -= dmg
			shake = 5.0
			sfx.play_hit()
			floaters.append({"pos": Vector2(p_pos), "text": "-%d" % dmg, "col": Color(1.0, 0.36, 0.36), "life": 0.8})
			_log("%s hits you for %d!" % [e["name"], dmg])
			if hp <= 0:
				hp = 0
				state = State.DEAD
				sfx.play_lose()
				return
		else:
			var step := Vector2i(signi(d.x), 0) if abs(d.x) >= abs(d.y) else Vector2i(0, signi(d.y))
			var np := ep + step
			if np != p_pos and grid[np.y][np.x] != Tile.WALL and _enemy_at(np) == -1:
				e["pos"] = np

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		if state != State.PLAYING:
			if event.keycode in [KEY_SPACE, KEY_ENTER, KEY_R, KEY_F2]: _new_run()
			elif event.keycode == KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			return
		match event.keycode:
			KEY_UP, KEY_W, KEY_K: _try_turn(Vector2i(0, -1))
			KEY_DOWN, KEY_S, KEY_J: _try_turn(Vector2i(0, 1))
			KEY_LEFT, KEY_A, KEY_H: _try_turn(Vector2i(-1, 0))
			KEY_RIGHT, KEY_D, KEY_L: _try_turn(Vector2i(1, 0))
			KEY_SPACE, KEY_PERIOD: _try_turn(Vector2i.ZERO)
			KEY_F: _cast_nova()
			KEY_R, KEY_F2: _new_run()
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
	elif event is InputEventJoypadButton and event.pressed:
		if state != State.PLAYING:
			if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]: _new_run()
			return
		match event.button_index:
			JOY_BUTTON_DPAD_UP: _try_turn(Vector2i(0, -1))
			JOY_BUTTON_DPAD_DOWN: _try_turn(Vector2i(0, 1))
			JOY_BUTTON_DPAD_LEFT: _try_turn(Vector2i(-1, 0))
			JOY_BUTTON_DPAD_RIGHT: _try_turn(Vector2i(1, 0))
			JOY_BUTTON_X, JOY_BUTTON_Y: _cast_nova()
			JOY_BUTTON_A: _try_turn(Vector2i.ZERO)
			JOY_BUTTON_BACK: _new_run()

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0: remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 26.0)
	p_draw = p_draw.lerp(Vector2(p_pos), minf(1.0, dt * 18.0))
	for e in enemies:
		e["draw"] = (e["draw"] as Vector2).lerp(Vector2(e["pos"]), minf(1.0, dt * 16.0))
	var i := floaters.size() - 1
	while i >= 0:
		floaters[i]["life"] -= dt
		if floaters[i]["life"] <= 0.0: floaters.remove_at(i)
		else: floaters[i]["pos"].y -= dt * 1.4
		i -= 1
	queue_redraw()

func _draw() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.035, 0.07))
	var hud_top := 42.0
	var log_h := 88.0
	var cell := floorf(minf((vp.x - 24.0) / float(MAP_W), (vp.y - hud_top - log_h - 12.0) / float(MAP_H)))
	cell = maxf(cell, 12.0)
	var ox := (vp.x - cell * MAP_W) * 0.5
	var oy := hud_top
	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var flicker := 0.94 + 0.06 * sin(elapsed * 9.0)

	# Dungeon tiles
	for y in MAP_H:
		for x in MAP_W:
			if not seen[y][x]:
				continue
			var r := Rect2(ox + x * cell + sh.x, oy + y * cell + sh.y, cell, cell)
			var is_vis: bool = vis[y][x]
			var dist := Vector2(x, y).distance_to(p_draw)
			var light := clampf((1.15 - dist / float(FOV_R)) * flicker, 0.25, 1.0) if is_vis else 0.18
			match grid[y][x]:
				Tile.WALL:
					var c := Color(0.16, 0.30, 0.46) * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					draw_rect(Rect2(r.position, Vector2(cell, 2.0)), Color(c.r + 0.08, c.g + 0.12, c.b + 0.16, 1.0))
				Tile.FLOOR:
					var c := Color(0.08, 0.14, 0.22) * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					if is_vis:
						draw_rect(r, Color(0.4, 0.75, 0.95, 0.05), false, 1.0)
				Tile.STAIRS:
					draw_rect(r, Color(0.10, 0.24, 0.34))
					draw_string(_font, r.position + Vector2(cell * 0.28, cell * 0.78), ">", HORIZONTAL_ALIGNMENT_LEFT, -1, int(cell * 0.78), Color(0.35, 0.98, 0.78))

	# Items
	for it in items:
		var ip: Vector2i = it["pos"]
		if not vis[ip.y][ip.x]: continue
		var cpos := Vector2(ox + (ip.x + 0.5) * cell, oy + (ip.y + 0.5) * cell) + sh
		draw_circle(cpos, cell * 0.32, Color(it["col"].r, it["col"].g, it["col"].b, 0.25))
		draw_string(_font, cpos + Vector2(-cell * 0.22, cell * 0.26), it["glyph"], HORIZONTAL_ALIGNMENT_LEFT, -1, int(cell * 0.72), it["col"])

	# Enemies
	for e in enemies:
		var ep: Vector2i = e["pos"]
		if not vis[ep.y][ep.x]: continue
		var cpos := Vector2(ox + (e["draw"].x + 0.5) * cell, oy + (e["draw"].y + 0.5) * cell) + sh
		var col: Color = Color(0.55, 0.92, 1.0) if e["frozen"] > 0 else e["col"]
		draw_circle(cpos, cell * (0.44 if e["boss"] else 0.36), col)
		draw_string(_font, cpos + Vector2(-cell * 0.22, cell * 0.25), e["glyph"], HORIZONTAL_ALIGNMENT_LEFT, -1, int(cell * 0.68), Color(0.03, 0.06, 0.12))
		# Mini HP bar
		var frac := clampf(float(e["hp"]) / float(e["max_hp"]), 0.0, 1.0)
		draw_rect(Rect2(cpos + Vector2(-cell * 0.38, -cell * 0.52), Vector2(cell * 0.76 * frac, 3.0)), Color(1.0, 0.35, 0.35))

	# Player penguin hero
	var pc := Vector2(ox + (p_draw.x + 0.5) * cell, oy + (p_draw.y + 0.5) * cell) + sh
	draw_circle(pc, cell * 0.52, Color(0.45, 0.88, 1.0, 0.18))
	draw_circle(pc, cell * 0.38, Color(0.14, 0.20, 0.30))
	draw_circle(pc + Vector2(0, cell * 0.06), cell * 0.22, Color.WHITE)
	draw_circle(pc + Vector2(cell * 0.12, -cell * 0.08), cell * 0.09, Color(0.96, 0.60, 0.18))

	for fl in floaters:
		var fp := Vector2(ox + (fl["pos"].x + 0.5) * cell, oy + fl["pos"].y * cell) + sh
		draw_string(_font, fp, fl["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, fl["col"])

	# Top HUD
	draw_string(_font, Vector2(16, 26), "FLOOR %d/%d   HP %d/%d   LV %d   ATK %d   DEF %d   NOVA [F]: %d   GOLD %d (Best %d)" % [
		floor_num, MAX_FLOOR, hp, max_hp, lvl, atk, def, novas, gold, best_gold
	], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)

	# Bottom log
	var ly := oy + MAP_H * cell + 16.0
	for idx in log_lines.size():
		draw_string(_font, Vector2(18, ly + idx * 17.0), log_lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.75, 0.90, 1.0, 0.6 + 0.4 * float(idx + 1) / float(log_lines.size())))

	if remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 10), remix_notice, 12, Color(0.55, 0.96, 0.78))

	if state == State.WON:
		_draw_overlay(vp, "THE THAW IS DEFEATED!", "Victory on Floor 5 · Gold %d · Level %d\nSpace / A to play again · G: Remix in Godot" % [gold, lvl])
	elif state == State.DEAD:
		_draw_overlay(vp, "FALLEN ON FLOOR %d" % floor_num, "Gold %d (Best %d) · Level %d\nSpace / A to try again · G: Remix in Godot" % [gold, best_gold, lvl])

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines := txt.split("\n")
	for idx in lines.size():
		var w := _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_overlay(vp: Vector2, title: String, sub: String) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.03, 0.07, 0.68))
	var r := Rect2(vp.x * 0.5 - 250, vp.y * 0.35, 500, 122)
	draw_rect(r, Color(0.04, 0.09, 0.18, 0.95))
	draw_rect(r, Color(0.45, 0.85, 0.98, 0.75), false, 2.0)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 42), title, 26, Color.WHITE)
	_draw_centered(Vector2(vp.x * 0.5, r.position.y + 76), sub, 14, Color(0.84, 0.94, 1.0))
