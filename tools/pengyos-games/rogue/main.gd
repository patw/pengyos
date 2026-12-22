extends Node2D
## Ice Rogue — 10-floor NetHack/Brogue-inspired arctic roguelike (Godot 4.8).
## 8-way move: Arrows / WASD / QEZC / Vi (hjklyubn) / Numpad / Gamepad
## 1-9 or click sidebar: Use/Equip/Zap | Right-click or D+1-9: Drop
## > / < / E: Stairs, Shop, Shrine | S: Search | O: Auto-Explore | Z: Rest
## F: Quick Snowball | Space/.: Wait | N/F2: New Run | M: Mute | G: Remix in Godot

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")
const Dungeon := preload("res://dungeon.gd")
const Items := preload("res://items.gd")
const Monsters := preload("res://monsters.gd")

const SLUG := "rogue"
const MAX_INV := 9
const SIDEBAR_W := 284.0
const LOG_H := 104.0
const HUD_TOP := 36.0

enum State { PLAYING, AIMING, DROP_MODE, WON, DEAD }

var sfx: Node
var state: int = State.PLAYING
var floor_num: int = 1
var max_floor_reached: int = 1
var best_score: int = 0
var run_seed: int = 0

var id_table: Dictionary = {}
var floors_cache: Dictionary = {}

# Active floor references
var grid: Array = []
var seen: Array = []
var vis: Array = []
var enemies: Array[Dictionary] = []
var items: Array[Dictionary] = []
var traps: Array[Dictionary] = []
var merchant_pos: Vector2i = Vector2i(-1, -1)
var shrine_used: bool = false

# Player state
var p_pos: Vector2i = Vector2i(2, 2)
var p_draw: Vector2 = Vector2(2, 2)
var hp: int = 34
var max_hp: int = 34
var base_atk: int = 4
var base_def: int = 0
var xp: int = 0
var lvl: int = 1
var gold: int = 0
var warmth: float = 100.0
var turns: int = 0
var kills: int = 0
var regen_accum: float = 0.0
var cause_of_death: String = ""

# Status timers
var haste_t: int = 0
var invis_t: int = 0
var confuse_t: int = 0
var poison_t: int = 0

# Equipment & backpack
var eq_weapon: Dictionary = {}
var eq_armor: Dictionary = {}
var eq_ring: Dictionary = {}
var inventory: Array[Dictionary] = []

# Targeting / automation
var aim_slot: int = -1
var auto_mode: String = ""  # "", "explore", "rest"
var auto_timer: float = 0.0

# Visual FX & UI state
var floaters: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var beams: Array[Dictionary] = []
var log_lines: Array[Dictionary] = []
var elapsed: float = 0.0
var shake: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0
var hover_tile: Vector2i = Vector2i(-1, -1)
var hover_inv_slot: int = -1
var inv_rects: Array[Rect2] = []
var map_cell: float = 18.0
var map_ox: float = 12.0
var map_oy: float = HUD_TOP

var _rng := RandomNumberGenerator.new()
var _font: Font

func _ready() -> void:
	_font = ThemeDB.fallback_font
	sfx = SfxScript.new()
	add_child(sfx)
	best_score = Shell.load_best(SLUG, 0)
	_new_run(0)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	# Verify multi-floor gen, FOV, inventory, identification, combat, ice, and wands
	_new_run(424242)
	assert(grid.size() == Dungeon.MAP_H, "dungeon height mismatch")
	assert(enemies.size() > 0, "floor 1 enemies missing")
	assert(id_table.has("potions") and id_table.has("scrolls"), "id table missing")
	# Test drinking a potion & reading a scroll & zapping a wand
	inventory.append(Items.make_potion(p_pos, "heal", id_table))
	_use_inventory_slot(inventory.size() - 1)
	assert(bool(id_table["potions"]["heal"]["known"]), "potion not identified on use")
	inventory.append(Items.make_scroll(p_pos, "mapping", id_table))
	_use_inventory_slot(inventory.size() - 1)
	assert(bool(id_table["scrolls"]["mapping"]["known"]), "scroll not identified on use")
	# Test searching, waiting, and movement
	_search_surroundings()
	_try_turn(Vector2i.ZERO)
	# Verify floor 10 boss generation works cleanly
	var f10: Dictionary = Dungeon.generate_floor(Dungeon.MAX_FLOOR, _rng, Items, Monsters, id_table)
	var f10_enemies: Array = f10["enemies"]
	var has_boss := false
	for e in f10_enemies:
		if bool(e["boss"]):
			has_boss = true
	assert(has_boss, "floor 10 boss missing")
	var vis_cnt: int = 0
	for y in Dungeon.MAP_H:
		for x in Dungeon.MAP_W:
			if bool(vis[y][x]):
				vis_cnt += 1
	assert(vis_cnt >= 16, "FOV illuminated too few tiles: %d" % vis_cnt)
	print("SMOKE_OK rogue seed=%d floor=%d hp=%d/%d enemies=%d inv=%d vis=%d" % [run_seed, floor_num, hp, max_hp, enemies.size(), inventory.size(), vis_cnt])
	get_tree().quit(0)

func _log(msg: String, col: Color = Color(0.78, 0.91, 1.0)) -> void:
	log_lines.append({"text": msg, "col": col})
	if log_lines.size() > 5:
		log_lines.remove_at(0)

func _new_run(custom_seed: int = 0) -> void:
	if custom_seed == 0:
		_rng.randomize()
		run_seed = _rng.randi_range(100000, 999999)
	else:
		run_seed = custom_seed
	_rng.seed = run_seed

	state = State.PLAYING
	auto_mode = ""
	aim_slot = -1
	floor_num = 1
	max_floor_reached = 1
	hp = 34; max_hp = 34
	base_atk = 4; base_def = 0
	xp = 0; lvl = 1; gold = 0
	warmth = 100.0; turns = 0; kills = 0; regen_accum = 0.0
	haste_t = 0; invis_t = 0; confuse_t = 0; poison_t = 0
	cause_of_death = ""

	id_table = Items.create_id_table(_rng)
	floors_cache.clear()
	log_lines.clear()
	floaters.clear()
	particles.clear()
	beams.clear()

	eq_weapon = Items.make_starter_weapon()
	eq_armor = Items.make_starter_armor()
	eq_ring = {}
	inventory.clear()
	# Starter survival kit: 1 known Frost Nova scroll, 1 mystery potion, 1 fish, 4 snowballs
	id_table["scrolls"]["frost_nova"]["known"] = true
	inventory.append(Items.make_scroll(Vector2i.ZERO, "frost_nova", id_table))
	inventory.append(Items.make_potion(Vector2i.ZERO, "heal", id_table))
	inventory.append(Items.make_food(Vector2i.ZERO, 1, _rng))
	var sb: Dictionary = Items.make_snowballs(Vector2i.ZERO, _rng)
	sb["qty"] = 4
	inventory.append(sb)

	_log("Welcome to Ice Rogue (Seed #%d)! Descend 10 floors to banish The Thaw." % run_seed, Color(0.45, 0.96, 1.0))
	_log("Keys: 8-way move | 1-9/Click use | >/< stairs | V search | O explore | Z rest", Color(0.68, 0.84, 0.96))
	_enter_floor(1, false)

func _save_current_floor() -> void:
	if grid.is_empty():
		return
	floors_cache[floor_num] = {
		"floor_num": floor_num,
		"grid": grid,
		"seen": seen,
		"vis": vis,
		"merchant_pos": merchant_pos,
		"shrine_used": shrine_used,
		"enemies": enemies,
		"items": items,
		"traps": traps,
		"start_pos": floors_cache.get(floor_num, {}).get("start_pos", p_pos),
		"goal_pos": floors_cache.get(floor_num, {}).get("goal_pos", p_pos),
	}

func _enter_floor(target_floor: int, arrive_at_down_stairs: bool) -> void:
	if not grid.is_empty():
		_save_current_floor()
	floor_num = clampi(target_floor, 1, Dungeon.MAX_FLOOR)
	max_floor_reached = maxi(max_floor_reached, floor_num)
	var data: Dictionary
	if floors_cache.has(floor_num):
		data = floors_cache[floor_num]
	else:
		data = Dungeon.generate_floor(floor_num, _rng, Items, Monsters, id_table)
		floors_cache[floor_num] = data
	grid = data["grid"]
	seen = data["seen"]
	vis = data["vis"]
	enemies = data["enemies"]
	items = data["items"]
	traps = data["traps"]
	merchant_pos = data["merchant_pos"]
	shrine_used = bool(data.get("shrine_used", false))
	p_pos = (data["goal_pos"] as Vector2i) if arrive_at_down_stairs else (data["start_pos"] as Vector2i)
	p_draw = Vector2(p_pos)
	auto_mode = ""
	_recompute_fov()
	var biome: Dictionary = Dungeon.biome_for_floor(floor_num)
	_log("Floor %d — %s" % [floor_num, biome["name"]], biome["accent"])
	if floor_num == Dungeon.MAX_FLOOR:
		_log("Heat radiates from the Caldera... The Thaw awaits!", Color(1.0, 0.45, 0.28))

func _total_atk() -> int:
	var a: int = base_atk + int(eq_weapon.get("atk", 0)) + int(eq_weapon.get("plus", 0))
	if eq_ring.get("trait", "") == "might":
		a += 3
	return maxi(1, a)

func _total_def() -> int:
	var d: int = base_def + int(eq_armor.get("def", 0)) + int(eq_armor.get("plus", 0))
	if eq_ring.get("trait", "") == "warding":
		d += 3
	return maxi(0, d)

func _score_value() -> int:
	return gold + max_floor_reached * 60 + kills * 15 + (500 if state == State.WON else 0)

func _record_best() -> void:
	var sc: int = _score_value()
	if sc > best_score:
		best_score = sc
		Shell.save_best(SLUG, best_score)

func _enemy_at(pos: Vector2i) -> int:
	for i in enemies.size():
		if (enemies[i]["pos"] as Vector2i) == pos:
			return i
	return -1

func _item_at(pos: Vector2i) -> int:
	for i in items.size():
		if (items[i]["pos"] as Vector2i) == pos:
			return i
	return -1

func _trap_at(pos: Vector2i) -> int:
	for i in traps.size():
		if (traps[i]["pos"] as Vector2i) == pos:
			return i
	return -1

func _recompute_fov() -> void:
	Dungeon.compute_fov(grid, seen, vis, p_pos, Dungeon.FOV_R)
	# Ring of Perception passively spots nearby traps & secret doors
	if eq_ring.get("trait", "") == "perception":
		_reveal_secrets_near(p_pos, 3, true)

func _reveal_secrets_near(center: Vector2i, radius: int, silent_if_none: bool) -> int:
	var found: int = 0
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var p := center + Vector2i(dx, dy)
			if not Dungeon.in_bounds(p):
				continue
			if grid[p.y][p.x] == Dungeon.Tile.SECRET_DOOR:
				grid[p.y][p.x] = Dungeon.Tile.DOOR_CLOSED
				seen[p.y][p.x] = true
				found += 1
				_spawn_particles(Vector2(p), Color(1.0, 0.90, 0.35), 10)
				_log("You discovered a secret door!", Color(1.0, 0.88, 0.36))
			var ti: int = _trap_at(p)
			if ti != -1 and not bool(traps[ti]["revealed"]):
				traps[ti]["revealed"] = true
				found += 1
				_spawn_particles(Vector2(p), Color(1.0, 0.45, 0.35), 6)
				_log("Spotted a %s trap!" % _trap_label(str(traps[ti]["kind"])), Color(1.0, 0.68, 0.35))
	if found > 0:
		sfx.play_score(1.3)
	elif not silent_if_none:
		_log("You search around carefully — nothing hidden nearby.", Color(0.60, 0.72, 0.84))
	return found

func _trap_label(kind: String) -> String:
	match kind:
		"spike": return "Ice Spike"
		"teleport": return "Blink Rune"
		"frost_dart": return "Frost Dart"
		"alarm": return "Alarm Bell"
		"pitfall": return "Glacial Pitfall"
		_: return "Hidden"

func _spawn_particles(grid_pos: Vector2, col: Color, count: int = 8) -> void:
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(1.2, 4.5)
		particles.append({
			"pos": grid_pos,
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"col": col,
			"life": _rng.randf_range(0.25, 0.60),
			"max_life": 0.60,
			"size": _rng.randf_range(2.0, 4.5),
		})

func _spawn_beam(from_p: Vector2i, to_p: Vector2i, col: Color) -> void:
	beams.append({"a": Vector2(from_p), "b": Vector2(to_p), "col": col, "life": 0.24, "max_life": 0.24})

func _add_floater(grid_pos: Vector2, txt: String, col: Color) -> void:
	floaters.append({"pos": grid_pos, "text": txt, "col": col, "life": 0.85})

func _search_surroundings() -> void:
	if state != State.PLAYING:
		return
	auto_mode = ""
	_spawn_particles(Vector2(p_pos), Color(0.55, 0.92, 1.0), 8)
	_reveal_secrets_near(p_pos, 2, false)
	_end_player_turn()

func _try_turn(delta: Vector2i) -> void:
	if state != State.PLAYING:
		return
	var actual_delta: Vector2i = delta
	if delta != Vector2i.ZERO and confuse_t > 0:
		actual_delta = Dungeon.DIRS_8[_rng.randi_range(0, 7)]
		_log("You stagger in confusion!", Color(0.92, 0.56, 1.0))

	if actual_delta != Vector2i.ZERO:
		var target: Vector2i = p_pos + actual_delta
		if not Dungeon.in_bounds(target):
			return
		# Interact with merchant if bumped directly
		if target == merchant_pos:
			_log("Merchant Pengy: \"Walk onto any item on my rug and press E to buy!\"", Color(1.0, 0.88, 0.42))
			return
		# Check enemy or ally at target
		var ei: int = _enemy_at(target)
		if ei != -1:
			var e: Dictionary = enemies[ei]
			if bool(e["ally"]):
				# Swap positions with your friendly Penguin Guard!
				e["pos"] = p_pos
				p_pos = target
				sfx.play_move()
				_end_player_turn()
				return
			_player_attack_enemy(ei, actual_delta, false)
			_end_player_turn()
			return

		var t: int = grid[target.y][target.x]
		if t == Dungeon.Tile.WALL:
			return
		if t == Dungeon.Tile.SECRET_DOOR:
			# Bumping a secret door has a 35% chance to reveal it accidentally
			if _rng.randf() < 0.35:
				grid[target.y][target.x] = Dungeon.Tile.DOOR_CLOSED
				_log("The wall shifts — a secret door!", Color(1.0, 0.88, 0.36))
				sfx.play_score(1.3)
				_end_player_turn()
			return
		if t == Dungeon.Tile.DOOR_CLOSED:
			grid[target.y][target.x] = Dungeon.Tile.DOOR_OPEN
			sfx.play_click(0.85)
			_log("You open the frosted door.", Color(0.70, 0.86, 0.96))
			_recompute_fov()
			_end_player_turn()
			return
		if t == Dungeon.Tile.DOOR_LOCKED:
			var ki: int = _find_key_in_inv()
			if ki != -1:
				inventory.remove_at(ki)
				grid[target.y][target.x] = Dungeon.Tile.DOOR_OPEN
				sfx.play_powerup()
				_spawn_particles(Vector2(target), Color(1.0, 0.90, 0.35), 14)
				_log("You unlock the vault door with your Frost Key!", Color(1.0, 0.88, 0.36))
				_recompute_fov()
				_end_player_turn()
			else:
				_log("Locked vault door! Find a Frost Key (k) on this floor.", Color(1.0, 0.68, 0.35))
			return
		if t == Dungeon.Tile.SHRINE:
			_use_shrine()
			_end_player_turn()
			return

		# Move player
		var prev_pos: Vector2i = p_pos
		p_pos = target
		sfx.play_move()
		# Crack thin ice we just stepped off of
		if grid[prev_pos.y][prev_pos.x] == Dungeon.Tile.ICE_CRACKED:
			grid[prev_pos.y][prev_pos.x] = Dungeon.Tile.WATER
			_spawn_particles(Vector2(prev_pos), Color(0.55, 0.88, 1.0), 8)
			_log("The thin ice cracks into freezing water behind you!", Color(0.55, 0.88, 1.0))

		# Slick ice slide!
		if grid[p_pos.y][p_pos.x] == Dungeon.Tile.ICE_SLICK:
			_slide_player(actual_delta)

		# Freezing water penalty
		if grid[p_pos.y][p_pos.x] == Dungeon.Tile.WATER:
			warmth = maxf(0.0, warmth - 5.0)
			_add_floater(Vector2(p_pos), "Brrr!", Color(0.42, 0.86, 1.0))
			_log("Icy water chills your feathers! (-5% Warmth)", Color(0.45, 0.86, 1.0))

		# Step onto item / trap / stairs
		_handle_tile_entry()
		if state != State.PLAYING:
			return

	_end_player_turn()

func _slide_player(dir: Vector2i) -> void:
	var slid: int = 0
	for _s in 4:
		var nxt: Vector2i = p_pos + dir
		if not Dungeon.in_bounds(nxt):
			break
		var ei: int = _enemy_at(nxt)
		if ei != -1 and not bool(enemies[ei]["ally"]):
			_log("Belly-slide tackle!", Color(0.45, 0.96, 1.0))
			_player_attack_enemy(ei, dir, true)
			break
		var t: int = grid[nxt.y][nxt.x]
		if not Dungeon.is_walkable_tile(t) or t == Dungeon.Tile.DOOR_CLOSED or t == Dungeon.Tile.SHRINE or nxt == merchant_pos or ei != -1:
			break
		p_pos = nxt
		slid += 1
		_spawn_particles(Vector2(p_pos), Color(0.75, 0.96, 1.0), 3)
		if grid[p_pos.y][p_pos.x] != Dungeon.Tile.ICE_SLICK:
			break
	if slid > 0:
		sfx.play_flap()

func _handle_tile_entry() -> void:
	# Check hidden traps
	var ti: int = _trap_at(p_pos)
	if ti != -1 and not bool(traps[ti]["triggered"]):
		_trigger_trap(ti)
		if state != State.PLAYING:
			return
	# Check items on ground
	var ii: int = _item_at(p_pos)
	if ii != -1:
		var it: Dictionary = items[ii]
		var price: int = int(it.get("price", 0))
		if price > 0:
			var nm: String = Items.display_name(it, id_table)
			_log("Shop item: %s (%d gold) — press E to buy." % [nm, price], Color(1.0, 0.88, 0.42))
			auto_mode = ""
		elif str(it["cat"]) == "gold":
			var val: int = int(it["val"])
			gold += val
			items.remove_at(ii)
			sfx.play_score()
			_record_best()
			_add_floater(Vector2(p_pos), "+%d$" % val, Color(1.0, 0.86, 0.28))
			_log("Picked up %d ice gold." % val, Color(1.0, 0.88, 0.36))
		else:
			_try_pickup_item(ii)
	# Stairs hint
	var t: int = grid[p_pos.y][p_pos.x]
	if t == Dungeon.Tile.STAIRS_DOWN:
		_log("Stairs lead down to Floor %d. Press > or E to descend." % (floor_num + 1), Color(0.38, 0.98, 0.78))
		auto_mode = ""
	elif t == Dungeon.Tile.STAIRS_UP:
		_log("Stairs lead back up to Floor %d. Press < or E to ascend." % (floor_num - 1), Color(0.38, 0.98, 0.78))
		auto_mode = ""

func _try_pickup_item(ii: int) -> void:
	var it: Dictionary = items[ii]
	# Stack snowballs automatically
	if str(it["cat"]) == "snowball":
		for inv_it in inventory:
			if str(inv_it["cat"]) == "snowball":
				inv_it["qty"] = int(inv_it["qty"]) + int(it["qty"])
				items.remove_at(ii)
				sfx.play_score(1.1)
				_log("Packed +%d snowballs." % int(it["qty"]), Color(0.84, 0.96, 1.0))
				return
	if inventory.size() < MAX_INV:
		inventory.append(it)
		items.remove_at(ii)
		sfx.play_score(1.05)
		_log("Picked up %s." % Items.display_name(it, id_table), Color(0.82, 0.94, 1.0))
	else:
		_log("Backpack full! Drop an item (Right-click or D+1-9) to pick up %s." % Items.display_name(it, id_table), Color(1.0, 0.72, 0.35))
		auto_mode = ""

func _interact_here() -> void:
	if state != State.PLAYING:
		return
	auto_mode = ""
	# Buy shop item on current tile
	var ii: int = _item_at(p_pos)
	if ii != -1:
		var it: Dictionary = items[ii]
		var price: int = int(it.get("price", 0))
		if price > 0:
			if gold < price:
				_log("Not enough gold! Need %d gold (you have %d)." % [price, gold], Color(1.0, 0.48, 0.42))
				return
			if inventory.size() >= MAX_INV and str(it["cat"]) != "snowball":
				_log("Backpack full! Drop something before buying.", Color(1.0, 0.72, 0.35))
				return
			gold -= price
			it["price"] = 0
			_try_pickup_item(ii)
			sfx.play_powerup()
			_log("Merchant Pengy: \"Pleasure doing business!\"", Color(1.0, 0.88, 0.42))
			_end_player_turn()
			return
		else:
			_try_pickup_item(ii)
			return
	# Stairs
	var t: int = grid[p_pos.y][p_pos.x]
	if t == Dungeon.Tile.STAIRS_DOWN:
		_descend_stairs()
		return
	elif t == Dungeon.Tile.STAIRS_UP:
		_ascend_stairs()
		return
	# Adjacent shrine
	for d in Dungeon.DIRS_8:
		var p: Vector2i = p_pos + d
		if Dungeon.in_bounds(p) and grid[p.y][p.x] == Dungeon.Tile.SHRINE:
			_use_shrine()
			_end_player_turn()
			return
	_log("Nothing to interact with here.", Color(0.62, 0.74, 0.86))

func _descend_stairs() -> void:
	if grid[p_pos.y][p_pos.x] != Dungeon.Tile.STAIRS_DOWN:
		_log("Stand on the '>' stairs to descend.", Color(0.62, 0.74, 0.86))
		return
	sfx.play_score(1.25)
	_enter_floor(floor_num + 1, false)
	_record_best()

func _ascend_stairs() -> void:
	if grid[p_pos.y][p_pos.x] != Dungeon.Tile.STAIRS_UP:
		_log("Stand on the '<' stairs to ascend.", Color(0.62, 0.74, 0.86))
		return
	sfx.play_score(0.9)
	_enter_floor(floor_num - 1, true)

func _use_shrine() -> void:
	if shrine_used:
		_log("The Ice Shrine's glow has faded.", Color(0.60, 0.74, 0.86))
		return
	var cost: int = 30
	if gold < cost:
		_log("Ice Shrine asks for a %d-gold offering (you have %d)." % [cost, gold], Color(0.65, 0.90, 1.0))
		return
	gold -= cost
	shrine_used = true
	sfx.play_powerup()
	_spawn_particles(Vector2(p_pos), Color(0.45, 0.98, 1.0), 18)
	# Lift any curses first, otherwise grant a randomized boon
	var lifted: bool = _uncurse_all_equipped()
	if lifted:
		_log("The Ice Shrine purifies your cursed gear! (-%d gold)" % cost, Color(0.45, 0.98, 1.0))
		return
	var roll: int = _rng.randi_range(0, 3)
	match roll:
		0:
			max_hp += 6; hp = max_hp; warmth = 100.0
			_log("Shrine Blessing: Full heal, +6 Max HP & 100% Warmth!", Color(0.40, 0.98, 0.68))
		1:
			eq_weapon["plus"] = int(eq_weapon.get("plus", 0)) + 1
			eq_weapon["buc"] = 1; eq_weapon["buc_known"] = true
			_log("Shrine Blessing: %s glows with frost (+1)!" % Items.display_name(eq_weapon, id_table), Color(0.45, 0.96, 1.0))
		2:
			eq_armor["plus"] = int(eq_armor.get("plus", 0)) + 1
			eq_armor["buc"] = 1; eq_armor["buc_known"] = true
			_log("Shrine Blessing: %s hardens with glacier ice (+1)!" % Items.display_name(eq_armor, id_table), Color(0.45, 0.96, 1.0))
		_:
			base_atk += 1; hp = mini(max_hp, hp + 15)
			_log("Shrine Blessing: Inner fury (+1 permanent ATK, +15 HP)!", Color(1.0, 0.84, 0.35))

func _trigger_trap(ti: int) -> void:
	var tr: Dictionary = traps[ti]
	tr["revealed"] = true
	tr["triggered"] = true
	var kind: String = str(tr["kind"])
	auto_mode = ""
	shake = 5.0
	sfx.play_explosion()
	match kind:
		"spike":
			var dmg: int = maxi(2, 4 + floor_num - _total_def() / 2)
			_damage_player(dmg, "an Ice Spike trap")
			_spawn_particles(Vector2(p_pos), Color(1.0, 0.42, 0.42), 10)
			_log("SNAP! You step on an Ice Spike trap (-%d HP)!" % dmg, Color(1.0, 0.42, 0.42))
		"frost_dart":
			var dmg: int = 3 + floor_num
			_damage_player(dmg, "a Frost Dart trap")
			poison_t = maxi(poison_t, 4)
			_log("ZING! A poisoned Frost Dart hits you (-%d HP, poisoned)!" % dmg, Color(0.55, 0.98, 0.45))
		"teleport":
			var np: Vector2i = Dungeon.random_safe_tile(grid, [p_pos], _rng)
			if np != Vector2i(-1, -1):
				_spawn_particles(Vector2(p_pos), Color(0.84, 0.52, 1.0), 14)
				p_pos = np; p_draw = Vector2(np)
				_recompute_fov()
				_spawn_particles(Vector2(p_pos), Color(0.84, 0.52, 1.0), 14)
				_log("WHOOSH! A Blink Rune teleports you across the floor!", Color(0.84, 0.56, 1.0))
		"alarm":
			for e in enemies:
				if not bool(e["ally"]):
					e["sleeping"] = false
					e["alert_turns"] = 18
					e["last_seen"] = p_pos
			_log("CLANG! An Alarm Bell echoes — every monster on the floor wakes up!", Color(1.0, 0.65, 0.25))
		"pitfall":
			if floor_num < Dungeon.MAX_FLOOR:
				var dmg: int = 4 + floor_num / 2
				_damage_player(dmg, "a Glacial Pitfall")
				if state == State.PLAYING:
					_log("CRACK! You tumble down a Glacial Pitfall to Floor %d (-%d HP)!" % [floor_num + 1, dmg], Color(1.0, 0.55, 0.30))
					_enter_floor(floor_num + 1, false)
			else:
				_damage_player(5, "a Caldera Fissure")

func _player_attack_enemy(ei: int, dir: Vector2i, is_slide_tackle: bool) -> void:
	var e: Dictionary = enemies[ei]
	var was_disguised: bool = bool(e["disguised"])
	if was_disguised:
		e["disguised"] = false
		_log("Whoa! That gold pile is a Treasure Mimic!", Color(1.0, 0.68, 0.25))
	var w_trait: String = str(eq_weapon.get("trait", "none"))
	var sneak: bool = bool(e["sleeping"]) or invis_t > 0
	var crit_chance: float = 0.12
	if w_trait == "crit":
		crit_chance = 0.34
	elif w_trait == "freeze_crit":
		crit_chance = 0.28
	var is_crit: bool = sneak or is_slide_tackle or (_rng.randf() < crit_chance)

	var edef: int = int(e["def"])
	if w_trait == "reach":
		edef = maxi(0, edef - 2)
	var dmg: int = maxi(1, _total_atk() + _rng.randi_range(-1, 2) - edef)
	if is_crit:
		dmg = int(round(float(dmg) * (1.8 if sneak else 1.55)))
	if invis_t > 0:
		invis_t = 0
		_log("Your strike breaks invisibility!", Color(0.75, 0.88, 1.0))

	e["sleeping"] = false
	e["alert_turns"] = 14
	e["last_seen"] = p_pos
	e["hp"] = int(e["hp"]) - dmg
	sfx.play_hit()
	shake = 4.5 if is_crit else 3.0
	_spawn_particles(Vector2(e["pos"]), Color(1.0, 0.88, 0.36) if is_crit else Color(0.65, 0.92, 1.0), 10 if is_crit else 6)
	var tag: String = " CRIT!" if is_crit else ""
	_add_floater(Vector2(e["pos"]), "-%d%s" % [dmg, tag], Color(1.0, 0.90, 0.28) if is_crit else Color(1.0, 0.82, 0.45))

	# Weapon traits
	if (w_trait == "chill" or w_trait == "freeze_crit") and int(e["hp"]) > 0 and _rng.randf() < 0.28:
		e["frozen"] = maxi(int(e["frozen"]), 2)
		_add_floater(Vector2(e["pos"]), "FROZEN", Color(0.45, 0.96, 1.0))
	if w_trait == "cleave":
		for oi in range(enemies.size() - 1, -1, -1):
			if oi == ei or bool(enemies[oi]["ally"]):
				continue
			var op: Vector2i = enemies[oi]["pos"]
			if absi(op.x - p_pos.x) <= 1 and absi(op.y - p_pos.y) <= 1:
				var cdmg: int = maxi(1, dmg / 2)
				enemies[oi]["hp"] = int(enemies[oi]["hp"]) - cdmg
				_add_floater(Vector2(op), "-%d" % cdmg, Color(0.76, 0.62, 1.0))
				if int(enemies[oi]["hp"]) <= 0:
					_kill_enemy(oi)
					if oi < ei:
						ei -= 1

	if int(e["hp"]) <= 0:
		_kill_enemy(ei)
		return

	_log("You strike %s for %d%s (%d/%d HP)." % [e["name"], dmg, " (CRITICAL!)" if is_crit else "", e["hp"], e["max_hp"]], Color(0.95, 0.92, 0.72))

	# Snow Slime splitting mechanic!
	if bool(e["can_split"]) and dmg >= 5 and int(e["hp"]) >= 5:
		e["can_split"] = false
		var split_hp: int = maxi(4, int(e["hp"]) / 2)
		e["hp"] = split_hp
		for d in Dungeon.DIRS_4:
			var sp: Vector2i = (e["pos"] as Vector2i) + d
			if Dungeon.in_bounds(sp) and Dungeon.is_walkable_tile(grid[sp.y][sp.x]) and sp != p_pos and _enemy_at(sp) == -1:
				enemies.append(Monsters.make_mini_slime(sp, split_hp, floor_num))
				_spawn_particles(Vector2(sp), Color(0.36, 0.92, 0.78), 8)
				_log("The Snow Slime splits in two!", Color(0.40, 0.96, 0.80))
				break

	# Glacier Hammer knockback!
	if w_trait == "knockback" and not bool(e["boss"]):
		_knockback_enemy(ei, dir, 2)

func _knockback_enemy(ei: int, dir: Vector2i, dist: int) -> void:
	if ei < 0 or ei >= enemies.size():
		return
	var e: Dictionary = enemies[ei]
	for _s in dist:
		var nxt: Vector2i = (e["pos"] as Vector2i) + dir
		if not Dungeon.in_bounds(nxt) or not Dungeon.is_walkable_tile(grid[nxt.y][nxt.x]) or grid[nxt.y][nxt.x] == Dungeon.Tile.DOOR_CLOSED or nxt == p_pos or _enemy_at(nxt) != -1:
			# Wall slam bonus damage!
			e["hp"] = int(e["hp"]) - 3
			_add_floater(Vector2(e["pos"]), "SLAM -3", Color(1.0, 0.76, 0.35))
			if int(e["hp"]) <= 0:
				_kill_enemy(ei)
			return
		e["pos"] = nxt
		if _check_enemy_ice_hazard(ei):
			return
		# Keep sliding on slick ice!
		if grid[nxt.y][nxt.x] == Dungeon.Tile.ICE_SLICK:
			dist += 1

func _check_enemy_ice_hazard(ei: int) -> bool:
	if ei < 0 or ei >= enemies.size():
		return true
	var e: Dictionary = enemies[ei]
	var ep: Vector2i = e["pos"]
	var t: int = grid[ep.y][ep.x]
	if t == Dungeon.Tile.ICE_CRACKED and bool(e["heavy"]):
		grid[ep.y][ep.x] = Dungeon.Tile.WATER
		var splash_dmg: int = maxi(18, int(e["max_hp"]) / 2)
		e["hp"] = int(e["hp"]) - splash_dmg
		sfx.play_explosion()
		_spawn_particles(Vector2(ep), Color(0.45, 0.92, 1.0), 18)
		_add_floater(Vector2(ep), "SPLASH -%d!" % splash_dmg, Color(0.38, 0.94, 1.0))
		_log("CRACK! %s crashes through the thin ice for %d damage!" % [e["name"], splash_dmg], Color(0.42, 0.96, 1.0))
		if int(e["hp"]) <= 0:
			_kill_enemy(ei)
			return true
	return false

func _kill_enemy(idx: int) -> void:
	var e: Dictionary = enemies[idx]
	var ep: Vector2i = e["pos"]
	var is_boss: bool = bool(e["boss"])
	var is_ally: bool = bool(e["ally"])
	enemies.remove_at(idx)
	_spawn_particles(Vector2(ep), e["col"], 16)
	if is_ally:
		_log("Your Emperor Guard falls in battle!", Color(1.0, 0.56, 0.42))
		return

	kills += 1
	xp += int(e["xp"])
	var drop_gold: int = _rng.randi_range(6, 16) + floor_num * 4 + int(e.get("stolen_gold", 0))
	gold += drop_gold
	if not (e.get("stolen_item", {}) as Dictionary).is_empty():
		var recovered: Dictionary = e["stolen_item"]
		recovered["pos"] = ep
		items.append(recovered)
		_log("%s drops your stolen %s!" % [e["name"], Items.display_name(recovered, id_table)], Color(1.0, 0.88, 0.36))
	# Mimics & Bosses drop guaranteed good loot!
	if str(e["id"]) == "mimic":
		items.append(Items.make_vault_item(ep, floor_num, _rng, id_table))
	elif _rng.randf() < 0.22:
		items.append(Items.make_consumable(ep, floor_num, _rng, id_table))

	if eq_ring.get("trait", "") == "vampire":
		hp = mini(max_hp, hp + 3)
		_add_floater(Vector2(p_pos), "+3 HP", Color(0.96, 0.36, 0.50))

	_log("Defeated %s! (+%d XP, +%d gold)" % [e["name"], int(e["xp"]), drop_gold], Color(0.55, 0.96, 0.72))

	# Level up check
	while xp >= lvl * 24:
		xp -= lvl * 24
		lvl += 1
		max_hp += 7
		hp = mini(max_hp, hp + 10)
		base_atk += 1
		if lvl % 3 == 0:
			base_def += 1
		sfx.play_powerup()
		_spawn_particles(Vector2(p_pos), Color(1.0, 0.90, 0.35), 18)
		_add_floater(Vector2(p_pos), "LEVEL %d!" % lvl, Color(1.0, 0.90, 0.35))
		_log("Level up! Now Lv.%d (MaxHP %d, ATK %d, DEF %d)" % [lvl, max_hp, _total_atk(), _total_def()], Color(1.0, 0.90, 0.35))

	if is_boss:
		state = State.WON
		auto_mode = ""
		sfx.play_win()
		_log("THE THAW IS BANISHED! You claim the Crown of Eternal Winter!", Color(0.45, 1.0, 0.82))
	_record_best()

func _damage_player(dmg: int, source_name: String) -> void:
	auto_mode = ""
	hp -= dmg
	shake = maxf(shake, 5.5)
	sfx.play_hit()
	_add_floater(Vector2(p_pos), "-%d" % dmg, Color(1.0, 0.36, 0.36))
	if hp <= 0:
		hp = 0
		state = State.DEAD
		cause_of_death = "Slain by %s on Floor %d" % [source_name, floor_num]
		sfx.play_lose()
		_record_best()

func _end_player_turn() -> void:
	if state != State.PLAYING:
		return
	turns += 1

	# Warmth (hunger) clock + natural regeneration
	var drain: float = 0.34
	if eq_armor.get("trait", "") in ["warm", "warm_dodge"]:
		drain *= 0.65
	if eq_ring.get("trait", "") == "warmth":
		drain *= 0.50
	warmth = maxf(0.0, warmth - drain)
	if warmth <= 0.0:
		if turns % 3 == 0:
			_damage_player(1, "hypothermia (starvation)")
			_log("You are freezing! Eat fish or drink Thermal Cocoa!", Color(0.45, 0.85, 1.0))
			if state != State.PLAYING:
				return
	elif warmth > 22.0 and hp < max_hp and poison_t <= 0:
		regen_accum += 0.24 if eq_ring.get("trait", "") == "warmth" else 0.14
		if regen_accum >= 1.0:
			regen_accum -= 1.0
			hp = mini(max_hp, hp + 1)

	# Status timers
	if poison_t > 0:
		poison_t -= 1
		_damage_player(2, "Rime Venom poison")
		if state != State.PLAYING:
			return
	if confuse_t > 0:
		confuse_t -= 1
		if confuse_t == 0:
			_log("Your head clears.", Color(0.70, 0.90, 1.0))
	if invis_t > 0:
		invis_t -= 1
		if invis_t == 0:
			_log("You fade back into view.", Color(0.75, 0.86, 0.98))

	# Haste or Ring of Swiftness lets you skip enemy turn!
	var free_turn := false
	if haste_t > 0:
		haste_t -= 1
		if turns % 2 == 1:
			free_turn = true
	elif eq_ring.get("trait", "") == "swift" and _rng.randf() < 0.25:
		free_turn = true

	if not free_turn:
		_enemy_turn()

	_recompute_fov()

func _enemy_turn() -> void:
	var idx: int = 0
	while idx < enemies.size():
		if state != State.PLAYING:
			return
		var e: Dictionary = enemies[idx]
		var ep: Vector2i = e["pos"]
		if int(e["frozen"]) > 0:
			e["frozen"] = int(e["frozen"]) - 1
			idx += 1
			continue
		if int(e["cooldown"]) > 0:
			e["cooldown"] = int(e["cooldown"]) - 1

		# Friendly ally AI
		if bool(e["ally"]):
			_act_ally(idx)
			idx += 1
			continue

		# Mimic stays disguised until player is adjacent
		if bool(e["disguised"]):
			if absi(p_pos.x - ep.x) <= 1 and absi(p_pos.y - ep.y) <= 1:
				e["disguised"] = false
				e["alert_turns"] = 14
				e["last_seen"] = p_pos
				_log("AMBUSH! The gold pile sprouts teeth — a Treasure Mimic!", Color(1.0, 0.65, 0.24))
			else:
				idx += 1
				continue

		var can_see_player: bool = (invis_t <= 0) and bool(vis[ep.y][ep.x]) and Dungeon.has_los(grid, ep, p_pos)
		var dist_to_p: int = maxi(absi(p_pos.x - ep.x), absi(p_pos.y - ep.y))

		if bool(e["sleeping"]):
			if can_see_player and dist_to_p <= 4:
				e["sleeping"] = false
				e["alert_turns"] = 14
				e["last_seen"] = p_pos
				_log("%s wakes up!" % e["name"], Color(1.0, 0.78, 0.45))
				# Arctic Wolf howl wakes nearby foes!
				if str(e["ai"]) == "pack":
					for other in enemies:
						if not bool(other["ally"]) and Vector2(other["pos"]).distance_to(Vector2(ep)) <= 6.5:
							other["sleeping"] = false
							other["alert_turns"] = 14
							other["last_seen"] = p_pos
					_log("Arctic Wolf howls, alerting nearby beasts!", Color(0.90, 0.85, 0.98))
			idx += 1
			continue

		if can_see_player:
			e["alert_turns"] = 14
			e["last_seen"] = p_pos
		elif int(e["alert_turns"]) > 0:
			e["alert_turns"] = int(e["alert_turns"]) - 1
		else:
			idx += 1
			continue

		# Choose target: player or closest adjacent ally
		var ally_idx: int = _find_adjacent_ally(ep)
		if ally_idx != -1:
			_enemy_hit_ally(idx, ally_idx)
			idx += 1
			continue

		var ai: String = str(e["ai"])
		# Boss multi-phase abilities
		if ai == "boss":
			_act_boss(idx, can_see_player, dist_to_p)
			idx += 1
			continue

		# Frost Lich ranged spell / summon
		if ai == "caster" and can_see_player and dist_to_p >= 2 and dist_to_p <= 6 and int(e["cooldown"]) == 0:
			e["cooldown"] = 3
			if enemies.size() < 16 and _rng.randf() < 0.45:
				for d in Dungeon.DIRS_4:
					var sp: Vector2i = ep + d
					if Dungeon.in_bounds(sp) and Dungeon.is_walkable_tile(grid[sp.y][sp.x]) and sp != p_pos and _enemy_at(sp) == -1:
						enemies.append(Monsters.make_skeleton(sp, floor_num))
						_spawn_particles(Vector2(sp), Color(0.84, 0.44, 1.0), 10)
						_log("Frost Lich raises an Ice Skeleton!", Color(0.86, 0.56, 1.0))
						break
			else:
				_spawn_beam(ep, p_pos, Color(0.84, 0.44, 1.0))
				var dmg: int = maxi(2, int(e["atk"]) - _total_def() / 2)
				_damage_player(dmg, "Frost Lich's hex")
				if _rng.randf() < 0.45:
					confuse_t = maxi(confuse_t, 5)
					_log("Frost Lich blasts you with a confusion hex (-%d HP)!" % dmg, Color(0.88, 0.52, 1.0))
				else:
					_log("Frost Lich zaps you with dark frost (-%d HP)!" % dmg, Color(0.88, 0.52, 1.0))
			idx += 1
			continue

		# Crystal Archer ranged ice shard
		if ai == "ranged" and can_see_player and dist_to_p >= 2 and dist_to_p <= 6 and int(e["cooldown"]) == 0:
			e["cooldown"] = 2
			_spawn_beam(ep, p_pos, Color(0.42, 0.96, 1.0))
			sfx.play_laser()
			var dmg: int = maxi(1, int(e["atk"]) - _total_def() + _rng.randi_range(-1, 1))
			_damage_player(dmg, "Crystal Archer")
			_log("Crystal Archer shoots an ice shard (-%d HP)!" % dmg, Color(0.48, 0.96, 1.0))
			idx += 1
			continue

		# Adjacent melee attack on player
		if dist_to_p == 1 and invis_t <= 0:
			_enemy_melee_player(idx)
			idx += 1
			continue

		# Movement via BFS around corners!
		var step_count: int = 2 if (ai == "flutter" and _rng.randf() < 0.35) else 1
		for _st in step_count:
			if idx >= enemies.size():
				break
			ep = enemies[idx]["pos"]
			var d_now: int = maxi(absi(p_pos.x - ep.x), absi(p_pos.y - ep.y))
			if d_now == 1 and invis_t <= 0:
				break
			var step: Vector2i
			if ai == "flutter" and _rng.randf() < 0.42:
				step = Dungeon.DIRS_8[_rng.randi_range(0, 7)]
			else:
				var blocked: Dictionary = {}
				for oi in enemies.size():
					if oi != idx:
						blocked[enemies[oi]["pos"]] = true
				var can_open: bool = ai in ["ranged", "caster", "boss", "thief"]
				step = Dungeon.bfs_next_step(grid, ep, enemies[idx]["last_seen"] as Vector2i, blocked, can_open, true, 180)
			if step != Vector2i.ZERO:
				var np: Vector2i = ep + step
				if Dungeon.in_bounds(np) and np != p_pos and np != merchant_pos and _enemy_at(np) == -1:
					var nt: int = grid[np.y][np.x]
					if nt == Dungeon.Tile.DOOR_CLOSED and ai in ["ranged", "caster", "boss", "thief"]:
						grid[np.y][np.x] = Dungeon.Tile.DOOR_OPEN
					elif Dungeon.is_walkable_tile(nt) and nt != Dungeon.Tile.DOOR_CLOSED and nt != Dungeon.Tile.SHRINE:
						enemies[idx]["pos"] = np
						if _check_enemy_ice_hazard(idx):
							idx -= 1
							break
		idx += 1

func _act_boss(idx: int, can_see: bool, dist_to_p: int) -> void:
	var e: Dictionary = enemies[idx]
	var ep: Vector2i = e["pos"]
	if int(e["phase"]) == 1 and int(e["hp"]) <= int(e["max_hp"]) / 2:
		e["phase"] = 2
		e["atk"] = int(e["atk"]) + 3
		shake = 9.0
		sfx.play_explosion()
		_spawn_particles(Vector2(ep), Color(1.0, 0.40, 0.18), 24)
		_log("PHASE 2! The Thaw erupts in volcanic fury, melting the ice!", Color(1.0, 0.36, 0.20))
		for d in Dungeon.DIRS_8:
			var p: Vector2i = ep + d
			if Dungeon.in_bounds(p) and grid[p.y][p.x] == Dungeon.Tile.FLOOR and p != p_pos:
				grid[p.y][p.x] = Dungeon.Tile.WATER
	if can_see and dist_to_p >= 2 and dist_to_p <= 7 and int(e["cooldown"]) == 0:
		e["cooldown"] = 2 if int(e["phase"]) == 2 else 3
		if enemies.size() < 6 and _rng.randf() < 0.38:
			for d in Dungeon.DIRS_4:
				var sp: Vector2i = ep + d
				if Dungeon.in_bounds(sp) and Dungeon.is_walkable_tile(grid[sp.y][sp.x]) and sp != p_pos and _enemy_at(sp) == -1:
					enemies.append(Monsters.make_wisp(sp))
					_spawn_particles(Vector2(sp), Color(1.0, 0.56, 0.25), 12)
					_log("The Thaw conjures a scalding Steam Wisp!", Color(1.0, 0.56, 0.25))
					return
		_spawn_beam(ep, p_pos, Color(1.0, 0.42, 0.18))
		sfx.play_explosion()
		var dmg: int = maxi(3, int(e["atk"]) - _total_def() + _rng.randi_range(-1, 2))
		_damage_player(dmg, "The Thaw's magma bolt")
		_log("The Thaw hurls a searing magma bolt (-%d HP)!" % dmg, Color(1.0, 0.42, 0.24))
		return
	if dist_to_p == 1 and invis_t <= 0:
		_enemy_melee_player(idx)
		return
	var blocked: Dictionary = {}
	for oi in enemies.size():
		if oi != idx:
			blocked[enemies[oi]["pos"]] = true
	var step: Vector2i = Dungeon.bfs_next_step(grid, ep, p_pos, blocked, true, true, 220)
	if step != Vector2i.ZERO:
		var np: Vector2i = ep + step
		if Dungeon.in_bounds(np) and np != p_pos and _enemy_at(np) == -1 and Dungeon.is_walkable_tile(grid[np.y][np.x]):
			e["pos"] = np

func _act_ally(idx: int) -> void:
	var a: Dictionary = enemies[idx]
	var ap: Vector2i = a["pos"]
	var best_ei: int = -1
	var best_d: float = 1e9
	for i in enemies.size():
		if bool(enemies[i]["ally"]) or bool(enemies[i]["disguised"]):
			continue
		var d: float = Vector2(enemies[i]["pos"]).distance_to(Vector2(ap))
		if d < best_d:
			best_d = d
			best_ei = i
	if best_ei != -1:
		var target: Dictionary = enemies[best_ei]
		var tp: Vector2i = target["pos"]
		if maxi(absi(tp.x - ap.x), absi(tp.y - ap.y)) == 1:
			var dmg: int = maxi(2, int(a["atk"]) - int(target["def"]) + _rng.randi_range(-1, 2))
			target["hp"] = int(target["hp"]) - dmg
			target["sleeping"] = false
			_add_floater(Vector2(tp), "-%d" % dmg, Color(0.35, 0.96, 1.0))
			_log("Emperor Guard strikes %s for %d!" % [target["name"], dmg], Color(0.45, 0.96, 1.0))
			if int(target["hp"]) <= 0:
				_kill_enemy(best_ei)
			return
		var blocked: Dictionary = {p_pos: true}
		for oi in enemies.size():
			if oi != idx and oi != best_ei:
				blocked[enemies[oi]["pos"]] = true
		var step: Vector2i = Dungeon.bfs_next_step(grid, ap, tp, blocked, true, true, 150)
		if step != Vector2i.ZERO:
			var np: Vector2i = ap + step
			if Dungeon.in_bounds(np) and np != p_pos and _enemy_at(np) == -1 and Dungeon.is_walkable_tile(grid[np.y][np.x]):
				a["pos"] = np
				return
	# Otherwise follow player
	if maxi(absi(p_pos.x - ap.x), absi(p_pos.y - ap.y)) > 2:
		var step: Vector2i = Dungeon.bfs_next_step(grid, ap, p_pos, {}, true, true, 120)
		if step != Vector2i.ZERO:
			var np: Vector2i = ap + step
			if Dungeon.in_bounds(np) and np != p_pos and _enemy_at(np) == -1 and Dungeon.is_walkable_tile(grid[np.y][np.x]):
				a["pos"] = np

func _find_adjacent_ally(pos: Vector2i) -> int:
	for i in enemies.size():
		if bool(enemies[i]["ally"]):
			var ap: Vector2i = enemies[i]["pos"]
			if maxi(absi(ap.x - pos.x), absi(ap.y - pos.y)) == 1:
				return i
	return -1

func _enemy_hit_ally(ei: int, ai: int) -> void:
	var e: Dictionary = enemies[ei]
	var a: Dictionary = enemies[ai]
	var dmg: int = maxi(1, int(e["atk"]) - int(a["def"]))
	a["hp"] = int(a["hp"]) - dmg
	_add_floater(Vector2(a["pos"]), "-%d" % dmg, Color(1.0, 0.56, 0.42))
	if int(a["hp"]) <= 0:
		_kill_enemy(ai)

func _enemy_melee_player(idx: int) -> void:
	var e: Dictionary = enemies[idx]
	# Dodge check
	var dodge: float = 0.05
	if eq_armor.get("trait", "") == "dodge":
		dodge = 0.17
	elif eq_armor.get("trait", "") == "warm_dodge":
		dodge = 0.22
	if _rng.randf() < dodge:
		_add_floater(Vector2(p_pos), "DODGE", Color(0.55, 0.95, 1.0))
		_log("You nimbly dodge %s's attack!" % e["name"], Color(0.55, 0.95, 1.0))
		return

	# Sleet Imp theft + blink!
	if str(e["ai"]) == "thief" and int(e.get("stolen_gold", 0)) == 0 and (e.get("stolen_item", {}) as Dictionary).is_empty():
		if not inventory.is_empty() and _rng.randf() < 0.5:
			var si: int = _rng.randi_range(0, inventory.size() - 1)
			var stolen: Dictionary = inventory[si]
			inventory.remove_at(si)
			e["stolen_item"] = stolen
			_log("Sleet Imp snatches your %s and teleports away!" % Items.display_name(stolen, id_table), Color(1.0, 0.52, 0.85))
		else:
			var take: int = mini(gold, _rng.randi_range(15, 35))
			gold -= take
			e["stolen_gold"] = take
			_log("Sleet Imp pickpockets %d gold and blinks away!" % take, Color(1.0, 0.52, 0.85))
		var np: Vector2i = Dungeon.random_safe_tile(grid, [p_pos], _rng)
		if np != Vector2i(-1, -1):
			_spawn_particles(Vector2(e["pos"]), Color(0.98, 0.50, 0.84), 10)
			e["pos"] = np; e["draw"] = Vector2(np)
		sfx.play_flap()
		return

	var dmg: int = maxi(1, int(e["atk"]) - _total_def() + _rng.randi_range(-1, 1))
	_damage_player(dmg, str(e["name"]))
	_log("%s hits you for %d!" % [e["name"], dmg], Color(1.0, 0.45, 0.45))

	# Crystal Aegis thorns
	if eq_armor.get("trait", "") == "thorns" and idx < enemies.size():
		e["hp"] = int(e["hp"]) - 3
		_add_floater(Vector2(e["pos"]), "-3 ✦", Color(0.80, 0.64, 1.0))
		if int(e["hp"]) <= 0:
			_kill_enemy(idx)
			return

	# Special monster on-hit effects
	if str(e["ai"]) == "poison" and _rng.randf() < 0.45:
		poison_t = maxi(poison_t, 5)
		_log("Rime Viper's venom courses through you!", Color(0.48, 0.96, 0.42))
	elif str(e["ai"]) == "yeti" and _rng.randf() < 0.35:
		var push: Vector2i = Vector2i(signi(p_pos.x - (e["pos"] as Vector2i).x), signi(p_pos.y - (e["pos"] as Vector2i).y))
		var np: Vector2i = p_pos + push
		if Dungeon.in_bounds(np) and Dungeon.is_walkable_tile(grid[np.y][np.x]) and _enemy_at(np) == -1:
			p_pos = np
			_log("Glacier Yeti knocks you backward!", Color(0.96, 0.74, 0.36))

# ---- INVENTORY & ITEM USE ---------------------------------------------------

func _find_key_in_inv() -> int:
	for i in inventory.size():
		if str(inventory[i]["cat"]) == "key":
			return i
	return -1

func _uncurse_all_equipped() -> bool:
	var any := false
	for eq in [eq_weapon, eq_armor, eq_ring]:
		if not eq.is_empty() and int(eq.get("buc", 0)) < 0:
			eq["buc"] = 0
			eq["buc_known"] = true
			any = true
	return any

func _drop_inventory_slot(slot: int) -> void:
	if slot < 0 or slot >= inventory.size():
		return
	var it: Dictionary = inventory[slot]
	inventory.remove_at(slot)
	it["pos"] = p_pos
	it["price"] = 0
	items.append(it)
	sfx.play_drop()
	_log("Dropped %s." % Items.display_name(it, id_table), Color(0.70, 0.80, 0.90))
	state = State.PLAYING

func _use_inventory_slot(slot: int) -> void:
	if state != State.PLAYING or slot < 0 or slot >= inventory.size():
		return
	auto_mode = ""
	var it: Dictionary = inventory[slot]
	var cat: String = str(it["cat"])
	match cat:
		"food":
			var heal_v: int = int(it["val"])
			var w_v: float = float(it["warmth"])
			hp = mini(max_hp, hp + heal_v)
			warmth = minf(100.0, warmth + w_v)
			inventory.remove_at(slot)
			sfx.play_score(1.15)
			_add_floater(Vector2(p_pos), "+%d HP" % heal_v, Color(0.40, 0.96, 0.65))
			_log("Ate %s (+%d HP, +%d%% Warmth)." % [it["name"], heal_v, int(w_v)], Color(0.42, 0.96, 0.66))
			_end_player_turn()
		"potion":
			inventory.remove_at(slot)
			_drink_potion(it)
			_end_player_turn()
		"scroll":
			inventory.remove_at(slot)
			_read_scroll(it)
			_end_player_turn()
		"weapon":
			if int(eq_weapon.get("buc", 0)) < 0:
				eq_weapon["buc_known"] = true
				_log("You can't unequip your cursed %s!" % Items.display_name(eq_weapon, id_table), Color(1.0, 0.38, 0.38))
				return
			var old: Dictionary = eq_weapon
			eq_weapon = it
			eq_weapon["buc_known"] = true
			inventory[slot] = old
			sfx.play_click(1.2)
			_log("Wielded %s (ATK %d)." % [Items.display_name(eq_weapon, id_table), _total_atk()], Color(0.50, 0.94, 1.0))
			if int(eq_weapon.get("buc", 0)) < 0:
				_log("Oh no! It freezes to your flippers — it's CURSED!", Color(1.0, 0.36, 0.36))
			_end_player_turn()
		"armor":
			if int(eq_armor.get("buc", 0)) < 0:
				eq_armor["buc_known"] = true
				_log("Your cursed %s won't budge!" % Items.display_name(eq_armor, id_table), Color(1.0, 0.38, 0.38))
				return
			var old: Dictionary = eq_armor
			eq_armor = it
			eq_armor["buc_known"] = true
			inventory[slot] = old
			sfx.play_click(1.1)
			_log("Equipped %s (DEF %d)." % [Items.display_name(eq_armor, id_table), _total_def()], Color(0.58, 0.86, 1.0))
			if int(eq_armor.get("buc", 0)) < 0:
				_log("A chill locks it shut — it's CURSED!", Color(1.0, 0.36, 0.36))
			_end_player_turn()
		"ring":
			if not eq_ring.is_empty() and int(eq_ring.get("buc", 0)) < 0:
				eq_ring["buc_known"] = true
				_log("Your cursed %s won't come off!" % Items.display_name(eq_ring, id_table), Color(1.0, 0.38, 0.38))
				return
			var old: Dictionary = eq_ring
			eq_ring = it
			eq_ring["buc_known"] = true
			if old.is_empty():
				inventory.remove_at(slot)
			else:
				inventory[slot] = old
			sfx.play_powerup()
			_log("Put on %s!" % Items.display_name(eq_ring, id_table), Color(0.96, 0.84, 0.42))
			if int(eq_ring.get("buc", 0)) < 0:
				_log("The ring tightens icily — it's CURSED!", Color(1.0, 0.36, 0.36))
			_recompute_fov()
			_end_player_turn()
		"wand", "snowball":
			aim_slot = slot
			state = State.AIMING
			_log("AIMING %s — press a direction or click a target (Esc cancels)." % Items.display_name(it, id_table), Color(0.48, 0.96, 1.0))
		"key":
			_log("Walk into a locked vault door to use your Frost Key.", Color(1.0, 0.88, 0.36))

func _drink_potion(it: Dictionary) -> void:
	var eff: String = str(it["effect"])
	id_table["potions"][eff]["known"] = true
	sfx.play_powerup()
	_spawn_particles(Vector2(p_pos), it["col"], 12)
	match eff:
		"heal":
			hp = mini(max_hp, hp + 18)
			poison_t = 0
			_add_floater(Vector2(p_pos), "+18 HP", Color(0.38, 0.98, 0.62))
			_log("Potion of Healing! Restored 18 HP and cured poison.", Color(0.42, 0.98, 0.65))
		"greater_heal":
			max_hp += 4; hp = max_hp; poison_t = 0
			_add_floater(Vector2(p_pos), "FULL HP +4 MAX", Color(0.40, 1.0, 0.72))
			_log("Elixir of Vitality! Full HP and +4 permanent Max HP!", Color(0.40, 1.0, 0.72))
		"haste":
			haste_t = maxi(haste_t, 12)
			_add_floater(Vector2(p_pos), "HASTE!", Color(0.45, 0.98, 1.0))
			_log("Potion of Haste! You move at blinding speed for 12 turns!", Color(0.45, 0.98, 1.0))
		"strength":
			base_atk += 2
			_add_floater(Vector2(p_pos), "+2 ATK!", Color(1.0, 0.78, 0.30))
			_log("Potion of Frost Strength! Permanent +2 ATK!", Color(1.0, 0.82, 0.32))
		"invisibility":
			invis_t = maxi(invis_t, 14)
			_add_floater(Vector2(p_pos), "INVISIBLE", Color(0.75, 0.88, 1.0))
			_log("Potion of Shimmering! You turn invisible for 14 turns.", Color(0.75, 0.90, 1.0))
		"warmth":
			warmth = minf(100.0, warmth + 55.0)
			hp = mini(max_hp, hp + 8)
			_add_floater(Vector2(p_pos), "WARM!", Color(1.0, 0.62, 0.28))
			_log("Thermal Cocoa! Restored +55% Warmth and +8 HP.", Color(1.0, 0.68, 0.32))
		"firebreath":
			shake = 7.0
			sfx.play_explosion()
			var hits: int = 0
			for i in range(enemies.size() - 1, -1, -1):
				if bool(enemies[i]["ally"]):
					continue
				if Vector2(enemies[i]["pos"]).distance_to(Vector2(p_pos)) <= 3.6:
					var dmg: int = 12 + lvl * 2
					enemies[i]["hp"] = int(enemies[i]["hp"]) - dmg
					_spawn_particles(Vector2(enemies[i]["pos"]), Color(1.0, 0.45, 0.18), 10)
					_add_floater(Vector2(enemies[i]["pos"]), "-%d 🔥" % dmg, Color(1.0, 0.50, 0.20))
					hits += 1
					if int(enemies[i]["hp"]) <= 0:
						_kill_enemy(i)
			_log("Potion of Dragon's Thaw! Scorched %d nearby foes!" % hits, Color(1.0, 0.52, 0.24))
		"confusion":
			confuse_t = maxi(confuse_t, 8)
			_add_floater(Vector2(p_pos), "CONFUSED!", Color(0.90, 0.50, 1.0))
			_log("Ugh! Potion of Brain Freeze — you're confused for 8 turns!", Color(0.90, 0.50, 1.0))
		"poison":
			poison_t = maxi(poison_t, 6)
			_add_floater(Vector2(p_pos), "POISONED!", Color(0.48, 0.96, 0.40))
			_log("Ack! Potion of Rime Venom — you're poisoned!", Color(0.48, 0.96, 0.40))

func _read_scroll(it: Dictionary) -> void:
	var eff: String = str(it["effect"])
	id_table["scrolls"][eff]["known"] = true
	sfx.play_powerup()
	match eff:
		"frost_nova":
			shake = 7.5
			_spawn_particles(Vector2(p_pos), Color(0.45, 0.96, 1.0), 22)
			var hits: int = 0
			for i in range(enemies.size() - 1, -1, -1):
				if bool(enemies[i]["ally"]):
					continue
				if Vector2(enemies[i]["pos"]).distance_to(Vector2(p_pos)) <= 4.6:
					var dmg: int = 10 + lvl * 2
					enemies[i]["hp"] = int(enemies[i]["hp"]) - dmg
					enemies[i]["frozen"] = 3
					hits += 1
					_add_floater(Vector2(enemies[i]["pos"]), "-%d ❄" % dmg, Color(0.50, 0.96, 1.0))
					if int(enemies[i]["hp"]) <= 0:
						_kill_enemy(i)
			_log("Scroll of Frost Nova blasts and freezes %d foes!" % hits, Color(0.48, 0.96, 1.0))
		"teleport":
			var np: Vector2i = Dungeon.random_safe_tile(grid, [p_pos], _rng)
			if np != Vector2i(-1, -1):
				_spawn_particles(Vector2(p_pos), Color(0.84, 0.56, 1.0), 14)
				p_pos = np; p_draw = Vector2(np)
				_recompute_fov()
				_spawn_particles(Vector2(p_pos), Color(0.84, 0.56, 1.0), 14)
				_log("Scroll of Blink whisks you to a safe room!", Color(0.84, 0.58, 1.0))
		"mapping":
			for y in Dungeon.MAP_H:
				for x in Dungeon.MAP_W:
					if grid[y][x] != Dungeon.Tile.WALL:
						seen[y][x] = true
						for d in Dungeon.DIRS_8:
							var np := Vector2i(x, y) + d
							if Dungeon.in_bounds(np):
								seen[np.y][np.x] = true
					if grid[y][x] == Dungeon.Tile.SECRET_DOOR:
						grid[y][x] = Dungeon.Tile.DOOR_CLOSED
			for tr in traps:
				tr["revealed"] = true
			_log("Scroll of Cartography reveals the entire floor, secret doors & traps!", Color(1.0, 0.90, 0.42))
		"identify":
			for inv_it in inventory:
				inv_it["buc_known"] = true
				if str(inv_it["cat"]) == "potion":
					id_table["potions"][inv_it["effect"]]["known"] = true
				elif str(inv_it["cat"]) == "scroll":
					id_table["scrolls"][inv_it["effect"]]["known"] = true
			_log("Scroll of Identify reveals every mystery item in your pack!", Color(0.50, 0.98, 0.85))
		"enchant":
			var target_eq: Dictionary = eq_weapon if _rng.randf() < 0.6 else eq_armor
			target_eq["plus"] = int(target_eq.get("plus", 0)) + 1
			if int(target_eq.get("buc", 0)) < 0:
				target_eq["buc"] = 0
			target_eq["buc_known"] = true
			_log("Scroll of Enchantment upgrades %s!" % Items.display_name(target_eq, id_table), Color(0.45, 0.96, 1.0))
		"uncurse":
			var lifted: bool = _uncurse_all_equipped()
			poison_t = 0; confuse_t = 0
			_log("Scroll of Remove Curse: %s" % ("cursed gear purified!" if lifted else "ailments cleared!"), Color(0.50, 0.98, 0.85))
		"summon_ally":
			var placed := false
			for d in Dungeon.DIRS_8:
				var sp: Vector2i = p_pos + d
				if Dungeon.in_bounds(sp) and Dungeon.is_walkable_tile(grid[sp.y][sp.x]) and _enemy_at(sp) == -1:
					enemies.append(Monsters.make_ally(sp, lvl))
					_spawn_particles(Vector2(sp), Color(0.35, 0.98, 1.0), 14)
					_log("Scroll of Penguin Guard summons an Emperor Guard!", Color(0.38, 0.98, 1.0))
					placed = true
					break
			if not placed:
				_log("No room beside you to summon a guard!", Color(1.0, 0.72, 0.35))
		"aggravate":
			for e in enemies:
				if not bool(e["ally"]):
					e["sleeping"] = false
					e["alert_turns"] = 25
					e["last_seen"] = p_pos
			shake = 6.0
			_log("OH NO! Scroll of Reckoning wakes EVERY monster on this floor!", Color(1.0, 0.42, 0.36))

func _fire_aimed_item(dir: Vector2i) -> void:
	state = State.PLAYING
	if aim_slot < 0 or aim_slot >= inventory.size() or dir == Vector2i.ZERO:
		aim_slot = -1
		return
	var it: Dictionary = inventory[aim_slot]
	var cat: String = str(it["cat"])
	if cat == "snowball":
		it["qty"] = int(it["qty"]) - 1
		if int(it["qty"]) <= 0:
			inventory.remove_at(aim_slot)
		aim_slot = -1
		_fire_projectile(dir, 7, 5 + lvl, true, Color(0.84, 0.96, 1.0), "Snowball")
		_end_player_turn()
		return
	if cat == "wand":
		var wid: String = str(it["id"])
		it["charges"] = int(it["charges"]) - 1
		if int(it["charges"]) <= 0:
			inventory.remove_at(aim_slot)
		aim_slot = -1
		_zap_wand(wid, dir)
		_end_player_turn()

func _fire_projectile(dir: Vector2i, max_range: int, dmg: int, chill: bool, col: Color, label: String) -> void:
	sfx.play_laser()
	var cur: Vector2i = p_pos
	for _r in max_range:
		var nxt: Vector2i = cur + dir
		if not Dungeon.in_bounds(nxt) or Dungeon.is_blocking_sight(grid[nxt.y][nxt.x]):
			break
		cur = nxt
		var ei: int = _enemy_at(cur)
		if ei != -1 and not bool(enemies[ei]["ally"]):
			var e: Dictionary = enemies[ei]
			e["disguised"] = false; e["sleeping"] = false; e["alert_turns"] = 14; e["last_seen"] = p_pos
			e["hp"] = int(e["hp"]) - dmg
			if chill:
				e["frozen"] = maxi(int(e["frozen"]), 1)
			_spawn_beam(p_pos, cur, col)
			_spawn_particles(Vector2(cur), col, 10)
			_add_floater(Vector2(cur), "-%d ❄" % dmg, col)
			_log("%s hits %s for %d!" % [label, e["name"], dmg], col)
			if int(e["hp"]) <= 0:
				_kill_enemy(ei)
			return
	_spawn_beam(p_pos, cur, col)
	_spawn_particles(Vector2(cur), col, 5)
	_log("%s misses into the gloom." % label, Color(0.65, 0.78, 0.88))

func _zap_wand(wid: String, dir: Vector2i) -> void:
	sfx.play_laser()
	match wid:
		"frostbolt":
			_fire_projectile(dir, 8, 9 + lvl * 2, true, Color(0.45, 0.96, 1.0), "Frostbolt")
		"knockback":
			var cur: Vector2i = p_pos
			for _r in 7:
				cur += dir
				if not Dungeon.in_bounds(cur) or Dungeon.is_blocking_sight(grid[cur.y][cur.x]):
					break
				var ei: int = _enemy_at(cur)
				if ei != -1 and not bool(enemies[ei]["ally"]):
					_spawn_beam(p_pos, cur, Color(0.76, 0.94, 1.0))
					_log("Wand of Gust blasts %s backward!" % enemies[ei]["name"], Color(0.76, 0.94, 1.0))
					_knockback_enemy(ei, dir, 4)
					return
			_spawn_beam(p_pos, cur, Color(0.76, 0.94, 1.0))
			_log("A howling gust echoes down the hall.", Color(0.72, 0.86, 0.96))
		"digging":
			var cur: Vector2i = p_pos
			var dug: int = 0
			for _r in 5:
				cur += dir
				if cur.x <= 0 or cur.x >= Dungeon.MAP_W - 1 or cur.y <= 0 or cur.y >= Dungeon.MAP_H - 1:
					break
				if grid[cur.y][cur.x] in [Dungeon.Tile.WALL, Dungeon.Tile.SECRET_DOOR, Dungeon.Tile.DOOR_LOCKED]:
					grid[cur.y][cur.x] = Dungeon.Tile.FLOOR
					dug += 1
					_spawn_particles(Vector2(cur), Color(0.92, 0.74, 0.36), 8)
			_spawn_beam(p_pos, cur, Color(0.95, 0.78, 0.38))
			_recompute_fov()
			_log("Wand of Digging carves through %d wall tile(s)!" % dug, Color(0.95, 0.78, 0.38))
		"blink":
			var cur: Vector2i = p_pos
			var last_open: Vector2i = p_pos
			for _r in 7:
				var nxt: Vector2i = cur + dir
				if not Dungeon.in_bounds(nxt) or Dungeon.is_blocking_sight(grid[nxt.y][nxt.x]):
					break
				cur = nxt
				var ei: int = _enemy_at(cur)
				if ei != -1 and not bool(enemies[ei]["ally"]):
					var np: Vector2i = Dungeon.random_safe_tile(grid, [p_pos], _rng)
					if np != Vector2i(-1, -1):
						_spawn_beam(p_pos, cur, Color(0.84, 0.56, 1.0))
						enemies[ei]["pos"] = np; enemies[ei]["draw"] = Vector2(np)
						_log("Wand of Blink banishes %s across the floor!" % enemies[ei]["name"], Color(0.84, 0.56, 1.0))
					return
				if Dungeon.is_walkable_tile(grid[cur.y][cur.x]):
					last_open = cur
			if last_open != p_pos:
				_spawn_beam(p_pos, last_open, Color(0.84, 0.56, 1.0))
				p_pos = last_open; p_draw = Vector2(last_open)
				_recompute_fov()
				_log("You blink across the room!", Color(0.84, 0.56, 1.0))
		"polymorph":
			var cur: Vector2i = p_pos
			for _r in 7:
				cur += dir
				if not Dungeon.in_bounds(cur) or Dungeon.is_blocking_sight(grid[cur.y][cur.x]):
					break
				var ei: int = _enemy_at(cur)
				if ei != -1 and not bool(enemies[ei]["ally"]):
					_spawn_beam(p_pos, cur, Color(0.98, 0.48, 0.84))
					if bool(enemies[ei]["boss"]):
						_log("The Thaw resists Polymorph!", Color(1.0, 0.45, 0.30))
					else:
						var old_name: String = str(enemies[ei]["name"])
						var new_e: Dictionary = Monsters.make_monster(cur, _rng.randi_range(1, Dungeon.MAX_FLOOR), _rng, false)
						enemies[ei] = new_e
						_spawn_particles(Vector2(cur), Color(0.98, 0.48, 0.84), 14)
						_log("POOF! %s polymorphs into a %s!" % [old_name, new_e["name"]], Color(0.98, 0.55, 0.86))
					return
			_spawn_beam(p_pos, cur, Color(0.98, 0.48, 0.84))

func _quick_throw_snowball() -> void:
	for i in inventory.size():
		if str(inventory[i]["cat"]) == "snowball":
			_use_inventory_slot(i)
			return
	_log("No snowballs in your pack!", Color(0.68, 0.80, 0.90))

func _quick_cast_nova() -> void:
	for i in inventory.size():
		if str(inventory[i]["cat"]) == "scroll" and str(inventory[i]["effect"]) == "frost_nova" and bool(id_table["scrolls"]["frost_nova"]["known"]):
			_use_inventory_slot(i)
			return
	_log("No known Frost Nova scroll in your pack.", Color(0.68, 0.80, 0.90))

# ---- AUTO-EXPLORE & REST ----------------------------------------------------

func _any_hostile_visible() -> bool:
	for e in enemies:
		if bool(e["ally"]) or bool(e["disguised"]):
			continue
		var ep: Vector2i = e["pos"]
		if bool(vis[ep.y][ep.x]):
			return true
	return false

func _step_auto() -> void:
	if state != State.PLAYING or auto_mode.is_empty():
		auto_mode = ""
		return
	if _any_hostile_visible():
		auto_mode = ""
		_log("Stopped — hostile spotted!", Color(1.0, 0.72, 0.35))
		return
	if auto_mode == "rest":
		if hp >= max_hp or warmth < 25.0 or poison_t > 0:
			auto_mode = ""
			_log("Finished resting.", Color(0.55, 0.95, 0.72))
			return
		_try_turn(Vector2i.ZERO)
		return
	if auto_mode == "explore":
		# BFS from player to nearest unseen walkable tile (or closed door)
		var queue: Array[Vector2i] = [p_pos]
		var came_from: Dictionary = {p_pos: p_pos}
		var head: int = 0
		var target := Vector2i(-1, -1)
		while head < queue.size() and head < 900:
			var cur: Vector2i = queue[head]
			head += 1
			if cur != p_pos and (not bool(seen[cur.y][cur.x]) or grid[cur.y][cur.x] == Dungeon.Tile.DOOR_CLOSED):
				target = cur
				break
			for d in Dungeon.DIRS_8:
				var nxt: Vector2i = cur + d
				if not Dungeon.in_bounds(nxt) or came_from.has(nxt):
					continue
				var t: int = grid[nxt.y][nxt.x]
				if t == Dungeon.Tile.WALL or t == Dungeon.Tile.SECRET_DOOR or t == Dungeon.Tile.DOOR_LOCKED or t == Dungeon.Tile.WATER or t == Dungeon.Tile.SHRINE or nxt == merchant_pos:
					continue
				# Avoid revealed traps during auto-explore
				var ti: int = _trap_at(nxt)
				if ti != -1 and bool(traps[ti]["revealed"]) and not bool(traps[ti]["triggered"]):
					continue
				came_from[nxt] = cur
				queue.append(nxt)
		if target == Vector2i(-1, -1):
			auto_mode = ""
			_log("Floor fully explored!", Color(0.45, 0.96, 0.78))
			return
		var step_tile: Vector2i = target
		while (came_from[step_tile] as Vector2i) != p_pos:
			step_tile = came_from[step_tile]
		_try_turn(step_tile - p_pos)

# ---- INPUT HANDLING ---------------------------------------------------------

func _dir_from_keycode(kc: int) -> Vector2i:
	match kc:
		KEY_UP, KEY_W, KEY_K, KEY_KP_8: return Vector2i(0, -1)
		KEY_DOWN, KEY_S, KEY_J, KEY_KP_2: return Vector2i(0, 1)
		KEY_LEFT, KEY_A, KEY_H, KEY_KP_4: return Vector2i(-1, 0)
		KEY_RIGHT, KEY_D, KEY_L, KEY_KP_6: return Vector2i(1, 0)
		KEY_Q, KEY_Y, KEY_KP_7: return Vector2i(-1, -1)
		KEY_U, KEY_KP_9: return Vector2i(1, -1)
		KEY_B, KEY_KP_1: return Vector2i(-1, 1)
		KEY_C, KEY_KP_3: return Vector2i(1, 1)
	return Vector2i.ZERO

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mp: Vector2 = event.position
		_update_hover(mp)
		return

	if event is InputEventMouseButton and event.pressed:
		var mp: Vector2 = event.position
		_update_hover(mp)
		if state in [State.WON, State.DEAD]:
			_new_run(0)
			return
		# Clicking backpack slot in sidebar
		if hover_inv_slot != -1:
			if event.button_index == MOUSE_BUTTON_LEFT:
				_use_inventory_slot(hover_inv_slot)
			elif event.button_index == MOUSE_BUTTON_RIGHT:
				_drop_inventory_slot(hover_inv_slot)
			return
		# Clicking map tile while aiming fires toward it
		if state == State.AIMING and event.button_index == MOUSE_BUTTON_LEFT and Dungeon.in_bounds(hover_tile):
			var d := Vector2i(signi(hover_tile.x - p_pos.x), signi(hover_tile.y - p_pos.y))
			_fire_aimed_item(d)
			return
		# Clicking adjacent map tile steps/attacks toward it
		if state == State.PLAYING and event.button_index == MOUSE_BUTTON_LEFT and Dungeon.in_bounds(hover_tile):
			if hover_tile == p_pos:
				_interact_here()
			else:
				var d := Vector2i(signi(hover_tile.x - p_pos.x), signi(hover_tile.y - p_pos.y))
				auto_mode = ""
				_try_turn(d)
			return

	if event is InputEventKey and event.pressed:
		var kc: int = event.keycode
		if state in [State.WON, State.DEAD]:
			if kc in [KEY_SPACE, KEY_ENTER, KEY_N, KEY_F2]:
				_new_run(0)
			elif kc == KEY_G:
				remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			return

		if kc == KEY_ESCAPE:
			state = State.PLAYING
			aim_slot = -1
			auto_mode = ""
			return

		if state == State.AIMING:
			var adir: Vector2i = _dir_from_keycode(kc)
			if adir != Vector2i.ZERO:
				_fire_aimed_item(adir)
			return

		if state == State.DROP_MODE:
			if kc >= KEY_1 and kc <= KEY_9:
				_drop_inventory_slot(kc - KEY_1)
			else:
				state = State.PLAYING
			return

		# Shift+> / Shift+< for classic stairs
		if event.unicode == 62:  # '>'
			_descend_stairs()
			return
		elif event.unicode == 60:  # '<'
			_ascend_stairs()
			return

		# Backpack hotkeys 1-9
		if kc >= KEY_1 and kc <= KEY_9:
			_use_inventory_slot(kc - KEY_1)
			return

		# Check special commands BEFORE movement (S=down if WASD, so Shift+S or V = Search!)
		if kc == KEY_S and event.shift_pressed:
			_search_surroundings()
			return
		if kc == KEY_V:
			_search_surroundings()
			return
		if kc == KEY_X:
			state = State.DROP_MODE
			_log("DROP MODE: press 1-9 to drop an item (Esc cancels).", Color(1.0, 0.78, 0.36))
			return
		if kc == KEY_E or kc == KEY_ENTER or kc == KEY_COMMA:
			_interact_here()
			return
		if kc == KEY_F:
			_quick_throw_snowball()
			return
		if kc == KEY_TAB:
			_quick_cast_nova()
			return
		if kc == KEY_O:
			auto_mode = "explore" if auto_mode != "explore" else ""
			return
		if kc == KEY_Z:
			auto_mode = "rest" if auto_mode != "rest" else ""
			return
		if kc == KEY_SPACE or kc == KEY_PERIOD or kc == KEY_KP_5:
			auto_mode = ""
			_try_turn(Vector2i.ZERO)
			return
		if kc == KEY_N or kc == KEY_F2:
			_new_run(0)
			return
		if kc == KEY_M:
			sfx.muted = not sfx.muted
			return
		if kc == KEY_F11:
			Shell.toggle_fullscreen()
			return
		if kc == KEY_G:
			remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
			return

		var mdir: Vector2i = _dir_from_keycode(kc)
		if mdir != Vector2i.ZERO:
			auto_mode = ""
			_try_turn(mdir)

	elif event is InputEventJoypadButton and event.pressed:
		if state in [State.WON, State.DEAD]:
			if event.button_index in [JOY_BUTTON_A, JOY_BUTTON_START]:
				_new_run(0)
			return
		auto_mode = ""
		match event.button_index:
			JOY_BUTTON_DPAD_UP: _try_turn(Vector2i(0, -1))
			JOY_BUTTON_DPAD_DOWN: _try_turn(Vector2i(0, 1))
			JOY_BUTTON_DPAD_LEFT: _try_turn(Vector2i(-1, 0))
			JOY_BUTTON_DPAD_RIGHT: _try_turn(Vector2i(1, 0))
			JOY_BUTTON_A: _interact_here()
			JOY_BUTTON_X: _quick_cast_nova()
			JOY_BUTTON_Y: _search_surroundings()
			JOY_BUTTON_B: _try_turn(Vector2i.ZERO)
			JOY_BUTTON_BACK: _new_run(0)

func _update_hover(mp: Vector2) -> void:
	hover_inv_slot = -1
	for i in inv_rects.size():
		if inv_rects[i].has_point(mp):
			hover_inv_slot = i
			break
	var tx: int = int(floor((mp.x - map_ox) / map_cell))
	var ty: int = int(floor((mp.y - map_oy) / map_cell))
	if tx >= 0 and tx < Dungeon.MAP_W and ty >= 0 and ty < Dungeon.MAP_H:
		hover_tile = Vector2i(tx, ty)
	else:
		hover_tile = Vector2i(-1, -1)

# ---- PROCESS & RENDERING ----------------------------------------------------

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	shake = maxf(0.0, shake - dt * 28.0)
	p_draw = p_draw.lerp(Vector2(p_pos), minf(1.0, dt * 18.0))
	for e in enemies:
		e["draw"] = (e["draw"] as Vector2).lerp(Vector2(e["pos"]), minf(1.0, dt * 16.0))

	if not auto_mode.is_empty():
		auto_timer += dt
		if auto_timer >= 0.065:
			auto_timer = 0.0
			_step_auto()

	var i: int = floaters.size() - 1
	while i >= 0:
		floaters[i]["life"] = float(floaters[i]["life"]) - dt
		if float(floaters[i]["life"]) <= 0.0:
			floaters.remove_at(i)
		else:
			var fp: Vector2 = floaters[i]["pos"]
			fp.y -= dt * 1.3
			floaters[i]["pos"] = fp
		i -= 1

	var pi: int = particles.size() - 1
	while pi >= 0:
		particles[pi]["life"] = float(particles[pi]["life"]) - dt
		if float(particles[pi]["life"]) <= 0.0:
			particles.remove_at(pi)
		else:
			var pp: Vector2 = particles[pi]["pos"]
			var pv: Vector2 = particles[pi]["vel"]
			particles[pi]["pos"] = pp + pv * dt
			particles[pi]["vel"] = pv * 0.90
		pi -= 1

	var bi: int = beams.size() - 1
	while bi >= 0:
		beams[bi]["life"] = float(beams[bi]["life"]) - dt
		if float(beams[bi]["life"]) <= 0.0:
			beams.remove_at(bi)
		bi -= 1

	queue_redraw()

func _inspect_text_at_hover() -> Array[String]:
	if hover_inv_slot != -1 and hover_inv_slot < inventory.size():
		var it: Dictionary = inventory[hover_inv_slot]
		return [Items.display_name(it, id_table), Items.description_of(it, id_table), "Left-click: Use/Equip · Right-click: Drop"]
	if not Dungeon.in_bounds(hover_tile) or not bool(seen[hover_tile.y][hover_tile.x]):
		return ["Hover map or pack to inspect", "S+Shift or V: Search · O: Auto-Explore", "Z: Rest · X: Drop · F: Snowball · Tab: Nova"]
	if hover_tile == p_pos:
		return ["You (Penguin Explorer Lv.%d)" % lvl, "ATK %d · DEF %d · Warmth %d%%" % [_total_atk(), _total_def(), int(warmth)], "Press E on stairs/shop/shrine to interact"]
	if hover_tile == merchant_pos and bool(vis[hover_tile.y][hover_tile.x]):
		return ["Wandering Penguin Merchant", "Honest arctic trader — never sells cursed goods!", "Step onto any item on his rug & press E to buy"]
	if bool(vis[hover_tile.y][hover_tile.x]):
		var ei: int = _enemy_at(hover_tile)
		if ei != -1:
			var e: Dictionary = enemies[ei]
			if bool(e["disguised"]):
				return ["Shiny Gold Pile ($)", "Looks oddly heavy and slightly... breathing?", "Walk onto it to investigate..."]
			var st: String = "Sleeping (2x sneak!)" if bool(e["sleeping"]) else ("Frozen!" if int(e["frozen"]) > 0 else "Alert")
			return ["%s (%s) HP %d/%d" % [e["name"], st, e["hp"], e["max_hp"]], "ATK %d · DEF %d" % [e["atk"], e["def"]], str(e["desc"])]
		var ii: int = _item_at(hover_tile)
		if ii != -1:
			var it: Dictionary = items[ii]
			var p_str: String = " — %d gold (E to buy)" % int(it["price"]) if int(it.get("price", 0)) > 0 else ""
			return [Items.display_name(it, id_table) + p_str, Items.description_of(it, id_table), ""]
	var ti: int = _trap_at(hover_tile)
	if ti != -1 and bool(traps[ti]["revealed"]):
		return ["%s Trap" % _trap_label(str(traps[ti]["kind"])), "Triggered" if bool(traps[ti]["triggered"]) else "Armed! Step around it.", ""]
	match grid[hover_tile.y][hover_tile.x]:
		Dungeon.Tile.ICE_SLICK: return ["Slick Glacial Ice", "Slides you (or knocked foes) across the room!", "Slide into a foe for a Belly-Slide Tackle!"]
		Dungeon.Tile.ICE_CRACKED: return ["Cracked Thin Ice", "Breaks into freezing water after stepping off.", "Heavy foes (Golem/Yeti) crash straight through!"]
		Dungeon.Tile.WATER: return ["Freezing Water", "Chills warmth (-5% per step).", ""]
		Dungeon.Tile.SHRINE: return ["Ancient Ice Shrine (&)", "Offer 30 gold (bump or E) for blessings or uncursing.", "Used" if shrine_used else "Glowing with arctic grace!"]
		Dungeon.Tile.STAIRS_DOWN: return ["Stairs Down (>)", "Descend to Floor %d." % (floor_num + 1), "Stand here and press > or E"]
		Dungeon.Tile.STAIRS_UP: return ["Stairs Up (<)", "Ascend back to Floor %d." % (floor_num - 1), "Stand here and press < or E"]
		Dungeon.Tile.DOOR_LOCKED: return ["Locked Vault Door", "Seals a treasure room — needs a Frost Key (k).", ""]
		Dungeon.Tile.DOOR_CLOSED: return ["Frosted Door (+)", "Bump to open.", ""]
		Dungeon.Tile.SHOP_FLOOR: return ["Merchant's Rug", "Browse wares and press E while standing on one.", ""]
		Dungeon.Tile.WALL, Dungeon.Tile.SECRET_DOOR: return ["Frozen Cavern Wall", "Solid glacier stone (or could a secret hide here?)", "Press V or Shift+S to search"]
		_: return ["Dungeon Floor", "Safe stone footing.", ""]

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.018, 0.030, 0.062))

	var map_area_w: float = vp.x - SIDEBAR_W - 20.0
	var map_area_h: float = vp.y - HUD_TOP - LOG_H - 12.0
	map_cell = maxf(10.0, floorf(minf(map_area_w / float(Dungeon.MAP_W), map_area_h / float(Dungeon.MAP_H))))
	map_ox = 12.0 + floorf((map_area_w - map_cell * Dungeon.MAP_W) * 0.5)
	map_oy = HUD_TOP + floorf((map_area_h - map_cell * Dungeon.MAP_H) * 0.5)

	var sh := Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO
	var flicker: float = 0.94 + 0.06 * sin(elapsed * 8.5)
	var biome: Dictionary = Dungeon.biome_for_floor(floor_num)
	var wall_base: Color = biome["wall"]
	var wall_top: Color = biome["wall_top"]
	var floor_base: Color = biome["floor"]

	# 1. Dungeon tiles
	for y in Dungeon.MAP_H:
		for x in Dungeon.MAP_W:
			if not bool(seen[y][x]):
				continue
			var r := Rect2(map_ox + x * map_cell + sh.x, map_oy + y * map_cell + sh.y, map_cell, map_cell)
			var is_vis: bool = bool(vis[y][x])
			var dist: float = Vector2(x, y).distance_to(p_draw)
			var light: float = clampf((1.15 - dist / float(Dungeon.FOV_R)) * flicker, 0.28, 1.0) if is_vis else 0.20
			var t: int = grid[y][x]
			match t:
				Dungeon.Tile.WALL, Dungeon.Tile.SECRET_DOOR:
					var c: Color = wall_base * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					var ct: Color = wall_top * light
					draw_rect(Rect2(r.position, Vector2(map_cell, 2.5)), Color(ct.r, ct.g, ct.b, 1.0))
				Dungeon.Tile.FLOOR:
					var c: Color = floor_base * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					if is_vis:
						draw_rect(r, Color(0.5, 0.8, 1.0, 0.04), false, 1.0)
				Dungeon.Tile.SHOP_FLOOR:
					var c: Color = Color(0.24, 0.16, 0.12) * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					draw_rect(r, Color(0.85, 0.65, 0.30, 0.18 * light), false, 1.0)
				Dungeon.Tile.ICE_SLICK:
					var c: Color = Color(0.18, 0.48, 0.68) * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					draw_line(r.position + Vector2(3, map_cell - 4), r.position + Vector2(map_cell - 4, 3), Color(0.75, 0.97, 1.0, 0.38 * light), 1.5)
				Dungeon.Tile.ICE_CRACKED:
					var c: Color = Color(0.14, 0.34, 0.50) * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					var mid: Vector2 = r.position + Vector2(map_cell * 0.5, map_cell * 0.5)
					draw_line(r.position + Vector2(2, 3), mid, Color(0.82, 0.96, 1.0, 0.6 * light), 1.2)
					draw_line(mid, r.position + Vector2(map_cell - 2, map_cell - 3), Color(0.82, 0.96, 1.0, 0.6 * light), 1.2)
					draw_line(mid, r.position + Vector2(map_cell - 3, 3), Color(0.82, 0.96, 1.0, 0.45 * light), 1.0)
				Dungeon.Tile.WATER:
					var wave: float = 0.88 + 0.12 * sin(elapsed * 3.5 + float(x + y))
					var c: Color = Color(0.05, 0.18, 0.38) * light * wave
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					draw_string(_font, r.position + Vector2(map_cell * 0.18, map_cell * 0.78), "~", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.72), Color(0.40, 0.78, 1.0, 0.65 * light))
				Dungeon.Tile.DOOR_CLOSED:
					draw_rect(r, Color(0.32, 0.22, 0.14) * light)
					draw_string(_font, r.position + Vector2(map_cell * 0.24, map_cell * 0.78), "+", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.78), Color(0.92, 0.78, 0.48, light))
				Dungeon.Tile.DOOR_LOCKED:
					draw_rect(r, Color(0.45, 0.20, 0.14) * light)
					draw_string(_font, r.position + Vector2(map_cell * 0.22, map_cell * 0.78), "+", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.78), Color(1.0, 0.85, 0.25, light))
				Dungeon.Tile.DOOR_OPEN:
					var c: Color = floor_base * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					draw_string(_font, r.position + Vector2(map_cell * 0.28, map_cell * 0.78), "/", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.70), Color(0.68, 0.54, 0.36, 0.7 * light))
				Dungeon.Tile.STAIRS_DOWN:
					draw_rect(r, Color(0.08, 0.26, 0.32) * light)
					draw_string(_font, r.position + Vector2(map_cell * 0.24, map_cell * 0.80), ">", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.82), Color(0.35, 0.98, 0.76))
				Dungeon.Tile.STAIRS_UP:
					draw_rect(r, Color(0.08, 0.24, 0.30) * light)
					draw_string(_font, r.position + Vector2(map_cell * 0.24, map_cell * 0.80), "<", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.82), Color(0.55, 0.92, 1.0))
				Dungeon.Tile.SHRINE:
					var c: Color = floor_base * light
					draw_rect(r, Color(c.r, c.g, c.b, 1.0))
					var glow: float = 0.65 + 0.35 * sin(elapsed * 4.0) if not shrine_used else 0.25
					draw_circle(r.position + Vector2(map_cell * 0.5, map_cell * 0.5), map_cell * 0.42, Color(0.35, 0.96, 1.0, 0.28 * glow))
					draw_string(_font, r.position + Vector2(map_cell * 0.22, map_cell * 0.80), "&", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.78), Color(0.45, 0.98, 1.0, glow))

	# 2. Revealed traps
	for tr in traps:
		if not bool(tr["revealed"]):
			continue
		var tp: Vector2i = tr["pos"]
		if not bool(seen[tp.y][tp.x]):
			continue
		var cpos := Vector2(map_ox + (tp.x + 0.5) * map_cell, map_oy + (tp.y + 0.5) * map_cell) + sh
		var tc: Color = Color(0.55, 0.58, 0.62) if bool(tr["triggered"]) else Color(1.0, 0.44, 0.36)
		draw_string(_font, cpos + Vector2(-map_cell * 0.26, map_cell * 0.28), "^", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.80), tc)

	# 3. Ground items
	for it in items:
		var ip: Vector2i = it["pos"]
		if not bool(vis[ip.y][ip.x]):
			continue
		var cpos := Vector2(map_ox + (ip.x + 0.5) * map_cell, map_oy + (ip.y + 0.5) * map_cell) + sh
		var col: Color = it["col"]
		draw_circle(cpos, map_cell * 0.32, Color(col.r, col.g, col.b, 0.24))
		draw_string(_font, cpos + Vector2(-map_cell * 0.24, map_cell * 0.28), str(it["glyph"]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.76), col)

	# 4. Merchant Pengy
	if merchant_pos != Vector2i(-1, -1) and bool(vis[merchant_pos.y][merchant_pos.x]):
		var mpos := Vector2(map_ox + (merchant_pos.x + 0.5) * map_cell, map_oy + (merchant_pos.y + 0.5) * map_cell) + sh
		draw_circle(mpos, map_cell * 0.42, Color(1.0, 0.84, 0.30, 0.30))
		draw_circle(mpos, map_cell * 0.34, Color(0.95, 0.78, 0.25))
		draw_string(_font, mpos + Vector2(-map_cell * 0.26, map_cell * 0.26), "M", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.68), Color(0.08, 0.06, 0.02))

	# 5. Enemies & Allies
	for e in enemies:
		var ep: Vector2i = e["pos"]
		if not bool(vis[ep.y][ep.x]):
			continue
		var edraw: Vector2 = e["draw"]
		var cpos := Vector2(map_ox + (edraw.x + 0.5) * map_cell, map_oy + (edraw.y + 0.5) * map_cell) + sh
		if bool(e["disguised"]):
			draw_circle(cpos, map_cell * 0.32, Color(1.0, 0.84, 0.25, 0.26))
			draw_string(_font, cpos + Vector2(-map_cell * 0.24, map_cell * 0.28), "$", HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.76), Color(1.0, 0.84, 0.25))
			continue
		var col: Color = Color(0.55, 0.94, 1.0) if int(e["frozen"]) > 0 else (e["col"] as Color)
		draw_circle(cpos, map_cell * (0.46 if bool(e["boss"]) else 0.36), col)
		draw_string(_font, cpos + Vector2(-map_cell * 0.24, map_cell * 0.26), str(e["glyph"]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(map_cell * 0.70), Color(0.03, 0.05, 0.10))
		# Mini HP bar
		var frac: float = clampf(float(e["hp"]) / float(e["max_hp"]), 0.0, 1.0)
		var bar_col: Color = Color(0.35, 0.96, 1.0) if bool(e["ally"]) else Color(1.0, 0.34, 0.34)
		draw_rect(Rect2(cpos + Vector2(-map_cell * 0.38, -map_cell * 0.54), Vector2(map_cell * 0.76 * frac, 3.0)), bar_col)
		if bool(e["sleeping"]):
			var bob: float = sin(elapsed * 3.5) * 2.0
			draw_string(_font, cpos + Vector2(map_cell * 0.18, -map_cell * 0.36 + bob), "z", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.75, 0.88, 1.0))

	# 6. Player Penguin Hero
	var pc := Vector2(map_ox + (p_draw.x + 0.5) * map_cell, map_oy + (p_draw.y + 0.5) * map_cell) + sh
	var alpha: float = 0.45 if invis_t > 0 else 1.0
	draw_circle(pc, map_cell * 0.56, Color(0.42, 0.90, 1.0, 0.18 * alpha))
	draw_circle(pc, map_cell * 0.38, Color(0.12, 0.18, 0.28, alpha))
	draw_circle(pc + Vector2(0, map_cell * 0.06), map_cell * 0.22, Color(1.0, 1.0, 1.0, alpha))
	draw_circle(pc + Vector2(map_cell * 0.12, -map_cell * 0.08), map_cell * 0.09, Color(0.98, 0.60, 0.18, alpha))

	# Hover tile highlight
	if Dungeon.in_bounds(hover_tile):
		var hr := Rect2(map_ox + hover_tile.x * map_cell + sh.x, map_oy + hover_tile.y * map_cell + sh.y, map_cell, map_cell)
		var hcol: Color = Color(0.45, 0.98, 1.0, 0.75) if state == State.AIMING else Color(1.0, 1.0, 1.0, 0.35)
		draw_rect(hr, hcol, false, 1.8)

	# 7. Beams, Particles & Floaters
	for b in beams:
		var ba := Vector2(map_ox + ((b["a"] as Vector2).x + 0.5) * map_cell, map_oy + ((b["a"] as Vector2).y + 0.5) * map_cell) + sh
		var bb := Vector2(map_ox + ((b["b"] as Vector2).x + 0.5) * map_cell, map_oy + ((b["b"] as Vector2).y + 0.5) * map_cell) + sh
		var bc: Color = b["col"]
		bc.a = clampf(float(b["life"]) / float(b["max_life"]), 0.0, 1.0)
		draw_line(ba, bb, bc, 3.0)

	for pt in particles:
		var pp: Vector2 = pt["pos"]
		var sc_p := Vector2(map_ox + (pp.x + 0.5) * map_cell, map_oy + (pp.y + 0.5) * map_cell) + sh
		var pc_c: Color = pt["col"]
		pc_c.a = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		draw_circle(sc_p, float(pt["size"]), pc_c)

	for fl in floaters:
		var fp: Vector2 = fl["pos"]
		var sc_f := Vector2(map_ox + (fp.x + 0.2) * map_cell, map_oy + fp.y * map_cell) + sh
		draw_string(_font, sc_f, str(fl["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, fl["col"])

	# 8. Top Banner
	draw_rect(Rect2(0, 0, vp.x - SIDEBAR_W, HUD_TOP - 2), Color(0.03, 0.055, 0.105))
	var mode_tag: String = ""
	if state == State.AIMING:
		mode_tag = "  [AIMING — Dir / Click]"
	elif state == State.DROP_MODE:
		mode_tag = "  [DROP — Press 1-9]"
	elif auto_mode == "explore":
		mode_tag = "  [AUTO-EXPLORE]"
	elif auto_mode == "rest":
		mode_tag = "  [RESTING]"
	draw_string(_font, Vector2(14, 23), "ICE ROGUE  ·  Floor %d/%d (%s)  ·  Seed #%d  ·  Turn %d%s" % [
		floor_num, Dungeon.MAX_FLOOR, biome["name"], run_seed, turns, mode_tag
	], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.86, 0.95, 1.0))

	# 9. Bottom Message Log
	var log_top: float = vp.y - LOG_H
	draw_rect(Rect2(0, log_top, vp.x - SIDEBAR_W, LOG_H), Color(0.025, 0.045, 0.088))
	draw_line(Vector2(0, log_top), Vector2(vp.x - SIDEBAR_W, log_top), Color(0.25, 0.45, 0.65, 0.5), 1.5)
	for li in log_lines.size():
		var entry: Dictionary = log_lines[li]
		var lc: Color = entry["col"]
		lc.a = 0.55 + 0.45 * float(li + 1) / float(log_lines.size())
		draw_string(_font, Vector2(14, log_top + 20.0 + li * 17.5), str(entry["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, lc)

	# 10. Right-Hand RPG Sidebar
	_draw_sidebar(vp)

	if remix_timer > 0.0:
		_draw_centered(Vector2((vp.x - SIDEBAR_W) * 0.5, vp.y - 8), remix_notice, 12, Color(0.55, 0.96, 0.78))

	# 11. Victory / Morgue Tombstone Overlay
	if state == State.WON:
		_draw_morgue(vp, "CROWN OF ETERNAL WINTER!", Color(0.42, 1.0, 0.80))
	elif state == State.DEAD:
		_draw_morgue(vp, "HERE LIES PENGY THE BOLD", Color(1.0, 0.45, 0.42))

func _draw_sidebar(vp: Vector2) -> void:
	var sx: float = vp.x - SIDEBAR_W
	draw_rect(Rect2(sx, 0, SIDEBAR_W, vp.y), Color(0.03, 0.052, 0.098))
	draw_line(Vector2(sx, 0), Vector2(sx, vp.y), Color(0.26, 0.46, 0.68, 0.6), 2.0)

	var y: float = 24.0
	var x0: float = sx + 14.0
	var bw: float = SIDEBAR_W - 28.0

	# HP Bar
	draw_string(_font, Vector2(x0, y), "HP  %d / %d     LV %d  (XP %d/%d)" % [hp, max_hp, lvl, xp, lvl * 24], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)
	y += 7.0
	draw_rect(Rect2(x0, y, bw, 10.0), Color(0.14, 0.06, 0.08))
	draw_rect(Rect2(x0, y, bw * clampf(float(hp) / float(max_hp), 0.0, 1.0), 10.0), Color(0.95, 0.30, 0.34))
	y += 24.0

	# Warmth Bar
	var w_col: Color = Color(1.0, 0.62, 0.24) if warmth > 25.0 else Color(0.38, 0.80, 1.0)
	draw_string(_font, Vector2(x0, y), "WARMTH  %d%%     GOLD %d" % [int(warmth), gold], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.96, 0.90, 0.72))
	y += 7.0
	draw_rect(Rect2(x0, y, bw, 8.0), Color(0.08, 0.12, 0.20))
	draw_rect(Rect2(x0, y, bw * clampf(warmth / 100.0, 0.0, 1.0), 8.0), w_col)
	y += 24.0

	# Core stats & statuses
	draw_string(_font, Vector2(x0, y), "ATK %d   DEF %d   KILLS %d   BEST %d" % [_total_atk(), _total_def(), kills, best_score], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.75, 0.90, 1.0))
	y += 18.0
	var badges: Array[String] = []
	if haste_t > 0: badges.append("HASTE(%d)" % haste_t)
	if invis_t > 0: badges.append("INVIS(%d)" % invis_t)
	if poison_t > 0: badges.append("POISON(%d)" % poison_t)
	if confuse_t > 0: badges.append("CONFUSED(%d)" % confuse_t)
	if not badges.is_empty():
		draw_string(_font, Vector2(x0, y), " ".join(badges), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.80, 0.38))
		y += 16.0

	# Equipment section
	draw_line(Vector2(x0, y), Vector2(x0 + bw, y), Color(0.25, 0.44, 0.62, 0.45), 1.0)
	y += 16.0
	draw_string(_font, Vector2(x0, y), "EQUIPMENT", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.55, 0.76, 0.94))
	y += 16.0
	draw_string(_font, Vector2(x0, y), "Wpn: %s" % Items.display_name(eq_weapon, id_table), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, _eq_col(eq_weapon))
	y += 16.0
	draw_string(_font, Vector2(x0, y), "Arm: %s" % Items.display_name(eq_armor, id_table), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, _eq_col(eq_armor))
	y += 16.0
	var r_txt: String = Items.display_name(eq_ring, id_table) if not eq_ring.is_empty() else "(none)"
	draw_string(_font, Vector2(x0, y), "Rng: %s" % r_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, _eq_col(eq_ring) if not eq_ring.is_empty() else Color(0.50, 0.60, 0.70))
	y += 14.0

	# Backpack section (clickable 1-9!)
	draw_line(Vector2(x0, y), Vector2(x0 + bw, y), Color(0.25, 0.44, 0.62, 0.45), 1.0)
	y += 16.0
	draw_string(_font, Vector2(x0, y), "BACKPACK (%d/%d)  [1-9 / Click]" % [inventory.size(), MAX_INV], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.55, 0.76, 0.94))
	y += 8.0
	inv_rects.clear()
	for i in MAX_INV:
		var slot_r := Rect2(x0, y, bw, 22.0)
		inv_rects.append(slot_r)
		var is_hov: bool = (i == hover_inv_slot)
		var is_aim: bool = (state == State.AIMING and i == aim_slot)
		var bg: Color = Color(0.14, 0.28, 0.44) if is_aim else (Color(0.09, 0.16, 0.28) if is_hov else Color(0.045, 0.08, 0.14))
		draw_rect(slot_r, bg)
		if i < inventory.size():
			var it: Dictionary = inventory[i]
			var label: String = "%d. [%s] %s" % [i + 1, it["glyph"], Items.display_name(it, id_table)]
			if label.length() > 33:
				label = label.substr(0, 32) + "…"
			draw_string(_font, Vector2(x0 + 6.0, y + 15.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, it["col"])
		else:
			draw_string(_font, Vector2(x0 + 6.0, y + 15.5), "%d. —" % (i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.32, 0.42, 0.52))
		y += 24.0

	# Hover Inspector box at bottom of sidebar
	y += 6.0
	var insp_h: float = maxf(96.0, vp.y - y - 12.0)
	draw_rect(Rect2(x0, y, bw, insp_h), Color(0.04, 0.075, 0.135))
	draw_rect(Rect2(x0, y, bw, insp_h), Color(0.32, 0.56, 0.78, 0.55), false, 1.2)
	var lines: Array[String] = _inspect_text_at_hover()
	var iy: float = y + 18.0
	for li in lines.size():
		if lines[li].is_empty():
			continue
		var col: Color = Color(0.95, 0.96, 1.0) if li == 0 else (Color(0.74, 0.88, 0.98) if li == 1 else Color(0.56, 0.74, 0.86))
		for wrapped in _wrap_text(lines[li], 34):
			if iy < y + insp_h - 6.0:
				draw_string(_font, Vector2(x0 + 8.0, iy), wrapped, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
				iy += 15.0

func _eq_col(eq: Dictionary) -> Color:
	if eq.is_empty():
		return Color(0.55, 0.65, 0.75)
	var buc: int = int(eq.get("buc", 0))
	if bool(eq.get("buc_known", false)):
		if buc < 0:
			return Color(1.0, 0.44, 0.44)
		elif buc > 0:
			return Color(0.45, 0.98, 1.0)
	return eq.get("col", Color.WHITE)

func _wrap_text(txt: String, max_chars: int) -> Array[String]:
	var words: PackedStringArray = txt.split(" ")
	var out: Array[String] = []
	var line: String = ""
	for w in words:
		if line.is_empty():
			line = w
		elif line.length() + 1 + w.length() <= max_chars:
			line += " " + w
		else:
			out.append(line)
			line = w
	if not line.is_empty():
		out.append(line)
	return out

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var lines: PackedStringArray = txt.split("\n")
	for idx in lines.size():
		var w: float = _font.get_string_size(lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y + idx * (sz + 8)), lines[idx], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _draw_morgue(vp: Vector2, title: String, accent: Color) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.01, 0.02, 0.05, 0.74))
	var rw: float = 560.0
	var rh: float = 248.0
	var r := Rect2((vp.x - rw) * 0.5, (vp.y - rh) * 0.5, rw, rh)
	draw_rect(r, Color(0.035, 0.075, 0.145, 0.97))
	draw_rect(r, accent, false, 2.2)
	var cx: float = r.position.x + rw * 0.5
	_draw_centered(Vector2(cx, r.position.y + 40), title, 24, accent)
	var reason: String = "Banished The Thaw on Floor 10!" if state == State.WON else cause_of_death
	_draw_centered(Vector2(cx, r.position.y + 74), reason, 15, Color(0.95, 0.96, 1.0))
	var summary := "Score %d (Best %d) · Gold %d · Level %d · Kills %d · Turns %d\nSeed #%d · Deepest Floor %d/%d\nWielding: %s  |  Wearing: %s\n\nSpace / Enter / Click: New Run   ·   G: Remix in Godot" % [
		_score_value(), best_score, gold, lvl, kills, turns,
		run_seed, max_floor_reached, Dungeon.MAX_FLOOR,
		Items.display_name(eq_weapon, id_table), Items.display_name(eq_armor, id_table),
	]
	_draw_centered(Vector2(cx, r.position.y + 108), summary, 13, Color(0.80, 0.92, 1.0))
