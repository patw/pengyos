extends RefCounted
## Ice Rogue — Procedural 10-floor dungeon generator, biomes, terrain hazards,
## traps, special rooms (shops, shrines, vaults), symmetric FOV, and BFS pathing.

const MAP_W := 46
const MAP_H := 26
const MAX_FLOOR := 10
const FOV_R := 8

enum Tile {
	WALL,
	FLOOR,
	DOOR_CLOSED,
	DOOR_OPEN,
	DOOR_LOCKED,
	SECRET_DOOR,
	STAIRS_DOWN,
	STAIRS_UP,
	ICE_SLICK,
	ICE_CRACKED,
	WATER,
	SHRINE,
	SHOP_FLOOR,
}

const BIOMES := [
	{
		"name": "Glacial Caverns",
		"wall": Color(0.15, 0.29, 0.45),
		"wall_top": Color(0.24, 0.43, 0.62),
		"floor": Color(0.07, 0.13, 0.21),
		"accent": Color(0.45, 0.85, 1.0),
	},
	{
		"name": "Frozen Shipwreck",
		"wall": Color(0.24, 0.21, 0.18),
		"wall_top": Color(0.36, 0.31, 0.25),
		"floor": Color(0.11, 0.12, 0.15),
		"accent": Color(0.55, 0.80, 0.90),
	},
	{
		"name": "Crystal Vaults",
		"wall": Color(0.22, 0.17, 0.42),
		"wall_top": Color(0.36, 0.29, 0.64),
		"floor": Color(0.09, 0.08, 0.18),
		"accent": Color(0.75, 0.56, 1.0),
	},
	{
		"name": "The Thaw's Caldera",
		"wall": Color(0.30, 0.14, 0.13),
		"wall_top": Color(0.48, 0.22, 0.17),
		"floor": Color(0.13, 0.07, 0.08),
		"accent": Color(1.0, 0.46, 0.24),
	},
]

const DIRS_4: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
]

const DIRS_8: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1),
]

static func biome_for_floor(floor_num: int) -> Dictionary:
	if floor_num <= 3:
		return BIOMES[0]
	elif floor_num <= 6:
		return BIOMES[1]
	elif floor_num <= 9:
		return BIOMES[2]
	return BIOMES[3]

static func is_blocking_move(t: int) -> bool:
	return t == Tile.WALL or t == Tile.SECRET_DOOR or t == Tile.DOOR_LOCKED

static func is_blocking_sight(t: int) -> bool:
	return t == Tile.WALL or t == Tile.SECRET_DOOR or t == Tile.DOOR_CLOSED or t == Tile.DOOR_LOCKED

static func is_walkable_tile(t: int) -> bool:
	return not is_blocking_move(t)

static func in_bounds(p: Vector2i) -> bool:
	return p.x >= 0 and p.x < MAP_W and p.y >= 0 and p.y < MAP_H

static func generate_floor(floor_num: int, rng: RandomNumberGenerator, items_mod, monsters_mod, id_table: Dictionary) -> Dictionary:
	var grid: Array = []
	var seen: Array = []
	var vis: Array = []
	for _y in MAP_H:
		var r: Array[int] = []; r.resize(MAP_W); r.fill(Tile.WALL)
		var s: Array[bool] = []; s.resize(MAP_W); s.fill(false)
		var v: Array[bool] = []; v.resize(MAP_W); v.fill(false)
		grid.append(r); seen.append(s); vis.append(v)

	var rooms: Array[Rect2i] = []
	var max_rooms: int = 12 if floor_num < MAX_FLOOR else 8
	for _attempt in 95:
		var rw: int = rng.randi_range(4, 10)
		var rh: int = rng.randi_range(4, 7)
		var rx: int = rng.randi_range(1, MAP_W - rw - 2)
		var ry: int = rng.randi_range(1, MAP_H - rh - 2)
		var rect := Rect2i(rx, ry, rw, rh)
		var overlap := false
		for other in rooms:
			if rect.grow(1).intersects(other):
				overlap = true
				break
		if not overlap:
			rooms.append(rect)
			_carve_room(grid, rect, rng, rooms.size() == 1)
			if rooms.size() >= max_rooms:
				break

	# Fallback guarantee: at least 2 rooms
	if rooms.size() < 2:
		var r1 := Rect2i(2, 2, 7, 6)
		var r2 := Rect2i(MAP_W - 10, MAP_H - 9, 7, 6)
		rooms = [r1, r2]
		_carve_room(grid, r1, rng, true)
		_carve_room(grid, r2, rng, false)

	# Connect rooms with MST (nearest neighbor chain) + extra loops for flanking
	var connected: Array[int] = [0]
	var remaining: Array[int] = []
	for i in range(1, rooms.size()):
		remaining.append(i)
	var edges: Array[Vector2i] = []
	while not remaining.is_empty():
		var best_u: int = connected[0]
		var best_v_idx: int = 0
		var best_dist: float = 1e9
		for u in connected:
			var cu: Vector2 = Vector2(rooms[u].get_center())
			for vi in remaining.size():
				var v: int = remaining[vi]
				var d: float = cu.distance_squared_to(Vector2(rooms[v].get_center()))
				if d < best_dist:
					best_dist = d
					best_u = u
					best_v_idx = vi
		var v_room: int = remaining[best_v_idx]
		remaining.remove_at(best_v_idx)
		connected.append(v_room)
		edges.append(Vector2i(best_u, v_room))

	# Add 2-4 extra loops between nearby rooms
	var extra_loops: int = mini(4, maxi(1, rooms.size() / 3))
	for _l in extra_loops:
		var a: int = rng.randi_range(0, rooms.size() - 1)
		var b: int = rng.randi_range(0, rooms.size() - 1)
		if a != b and not edges.has(Vector2i(a, b)) and not edges.has(Vector2i(b, a)):
			edges.append(Vector2i(a, b))

	for edge in edges:
		_carve_corridor(grid, rooms[edge.x].get_center(), rooms[edge.y].get_center(), rng)

	# Place doors at clean corridor-to-room chokepoints
	var door_spots: Array[Vector2i] = _place_doors(grid, rooms, rng)

	# Pick start room (0) and farthest room for stairs/boss
	var start_pos: Vector2i = rooms[0].get_center()
	var far_idx: int = rooms.size() - 1
	var max_d: float = -1.0
	for i in range(1, rooms.size()):
		var d: float = Vector2(rooms[i].get_center()).distance_squared_to(Vector2(start_pos))
		if d > max_d:
			max_d = d
			far_idx = i
	var goal_pos: Vector2i = rooms[far_idx].get_center()

	# Place stairs
	if floor_num > 1:
		grid[start_pos.y][start_pos.x] = Tile.STAIRS_UP
	if floor_num < MAX_FLOOR:
		grid[goal_pos.y][goal_pos.x] = Tile.STAIRS_DOWN

	# Carve ice hazards (slick ice & cracked thin ice) in non-start rooms
	_place_ice_features(grid, rooms, start_pos, goal_pos, floor_num, rng)

	# Assign special rooms (shop, shrine, vault) from middle rooms
	var mid_rooms: Array[int] = []
	for i in range(1, rooms.size()):
		if i != far_idx:
			mid_rooms.append(i)
	_shuffle_ints(mid_rooms, rng)

	var enemies: Array[Dictionary] = []
	var items: Array[Dictionary] = []
	var traps: Array[Dictionary] = []
	var shop_room_idx: int = -1
	var shrine_room_idx: int = -1
	var vault_room_idx: int = -1
	var merchant_pos := Vector2i(-1, -1)

	# Wandering Penguin Merchant on floors 2, 4, 6, 8 (and 35% chance on others < 10)
	if not mid_rooms.is_empty() and floor_num < MAX_FLOOR and (floor_num in [2, 4, 6, 8] or rng.randf() < 0.35):
		shop_room_idx = mid_rooms.pop_back()
		var srm: Rect2i = rooms[shop_room_idx]
		for y in range(srm.position.y, srm.end.y):
			for x in range(srm.position.x, srm.end.x):
				if grid[y][x] == Tile.FLOOR or grid[y][x] == Tile.ICE_SLICK or grid[y][x] == Tile.ICE_CRACKED:
					grid[y][x] = Tile.SHOP_FLOOR
		merchant_pos = srm.get_center()
		# Place 4-5 priced shop items around the merchant
		var shop_spots: Array[Vector2i] = []
		for y in range(srm.position.y, srm.end.y):
			for x in range(srm.position.x, srm.end.x):
				var p := Vector2i(x, y)
				if p != merchant_pos and grid[y][x] == Tile.SHOP_FLOOR:
					shop_spots.append(p)
		_shuffle_v2i(shop_spots, rng)
		var stock_cnt: int = mini(5, shop_spots.size())
		for k in stock_cnt:
			var it: Dictionary = items_mod.make_shop_item(shop_spots[k], floor_num, rng, id_table)
			items.append(it)

	# Ice Shrine on ~48% of floors
	if not mid_rooms.is_empty() and rng.randf() < 0.48:
		shrine_room_idx = mid_rooms.pop_back()
		var sh_pos: Vector2i = rooms[shrine_room_idx].get_center()
		grid[sh_pos.y][sh_pos.x] = Tile.SHRINE

	# Secret / Locked Vault on ~55% of floors (if a mid room has only 1 entrance door)
	if not mid_rooms.is_empty() and floor_num >= 2 and rng.randf() < 0.55:
		for candidate in mid_rooms:
			var doors_for_room: Array[Vector2i] = _doors_touching_room(door_spots, rooms[candidate])
			if doors_for_room.size() == 1:
				vault_room_idx = candidate
				var vd: Vector2i = doors_for_room[0]
				if rng.randf() < 0.55:
					grid[vd.y][vd.x] = Tile.SECRET_DOOR
				else:
					grid[vd.y][vd.x] = Tile.DOOR_LOCKED
					# Drop an Ice Key in an accessible earlier room
					var key_room: Rect2i = rooms[0] if mid_rooms.size() < 2 else rooms[mid_rooms[0]]
					if key_room == rooms[vault_room_idx]:
						key_room = rooms[0]
					var kp: Vector2i = _random_floor_in_room(grid, key_room, [start_pos, goal_pos], rng)
					if kp != Vector2i(-1, -1):
						items.append(items_mod.make_key(kp))
				# Stock vault with 2-3 juicy items + a strong guardian
				var vrm: Rect2i = rooms[vault_room_idx]
				for _v in rng.randi_range(2, 3):
					var vp: Vector2i = _random_floor_in_room(grid, vrm, [start_pos, goal_pos], rng)
					if vp != Vector2i(-1, -1):
						items.append(items_mod.make_vault_item(vp, floor_num, rng, id_table))
				var gp: Vector2i = _random_floor_in_room(grid, vrm, [start_pos, goal_pos], rng)
				if gp != Vector2i(-1, -1):
					var guard: Dictionary = monsters_mod.make_monster(gp, mini(MAX_FLOOR, floor_num + 2), rng, false)
					guard["sleeping"] = true
					enemies.append(guard)
				break

	# Boss on Floor 10
	if floor_num == MAX_FLOOR:
		enemies.append(monsters_mod.make_boss(goal_pos))
		# Clear some space around boss & add caldera heat hazards
		var brm: Rect2i = rooms[far_idx]
		for y in range(brm.position.y, brm.end.y):
			for x in range(brm.position.x, brm.end.x):
				var p := Vector2i(x, y)
				if p != goal_pos and rng.randf() < 0.14:
					grid[y][x] = Tile.ICE_CRACKED

	# Populate regular rooms with monsters, loot, and mimics
	for idx in range(1, rooms.size()):
		if idx == shop_room_idx or idx == vault_room_idx:
			continue
		var rm: Rect2i = rooms[idx]
		var min_e: int = 1 if floor_num == 1 else 2
		var max_e: int = 2 if floor_num == 1 else (3 if floor_num <= 5 else 4)
		var e_cnt: int = rng.randi_range(min_e, max_e)
		if idx == far_idx and floor_num == MAX_FLOOR:
			e_cnt = 1
		for _k in e_cnt:
			var ep: Vector2i = _random_floor_in_room(grid, rm, [start_pos, goal_pos], rng)
			if ep != Vector2i(-1, -1) and not _has_enemy(enemies, ep):
				enemies.append(monsters_mod.make_monster(ep, floor_num, rng, true))
		# Loot in ~72% of rooms
		if rng.randf() < 0.72:
			var ip: Vector2i = _random_floor_in_room(grid, rm, [start_pos, goal_pos], rng)
			if ip != Vector2i(-1, -1):
				# Chance for a Treasure Mimic on Floor 3+!
				if floor_num >= 3 and rng.randf() < 0.16 and not _has_enemy(enemies, ip):
					enemies.append(monsters_mod.make_mimic(ip, floor_num, rng))
				else:
					items.append(items_mod.make_floor_item(ip, floor_num, rng, id_table))
		# Occasional bonus food/consumable
		if rng.randf() < 0.18:
			var fp: Vector2i = _random_floor_in_room(grid, rm, [start_pos, goal_pos], rng)
			if fp != Vector2i(-1, -1):
				items.append(items_mod.make_consumable(fp, floor_num, rng, id_table))

	# Always guarantee at least 1 food item per floor so hunger feels fair
	var food_room: Rect2i = rooms[rng.randi_range(1, rooms.size() - 1)]
	var food_pos: Vector2i = _random_floor_in_room(grid, food_room, [start_pos, goal_pos], rng)
	if food_pos != Vector2i(-1, -1):
		items.append(items_mod.make_food(food_pos, floor_num, rng))

	# Place hidden traps (3-6 per floor)
	var trap_kinds: Array[String] = ["spike", "teleport", "frost_dart", "alarm"]
	if floor_num < MAX_FLOOR:
		trap_kinds.append("pitfall")
	var trap_cnt: int = rng.randi_range(2 + floor_num / 3, 4 + floor_num / 2)
	for _t in trap_cnt:
		var trm: Rect2i = rooms[rng.randi_range(1, rooms.size() - 1)]
		if rooms.find(trm) == shop_room_idx:
			continue
		var tp: Vector2i = _random_floor_in_room(grid, trm, [start_pos, goal_pos, merchant_pos], rng)
		if tp != Vector2i(-1, -1) and grid[tp.y][tp.x] == Tile.FLOOR and not _has_trap(traps, tp):
			traps.append({
				"pos": tp,
				"kind": trap_kinds[rng.randi_range(0, trap_kinds.size() - 1)],
				"revealed": false,
				"triggered": false,
			})

	# Ensure at least 1 enemy exists even on rare edge rolls
	if enemies.is_empty():
		var ep: Vector2i = _random_floor_in_room(grid, rooms[far_idx], [start_pos], rng)
		if ep == Vector2i(-1, -1):
			ep = goal_pos
		enemies.append(monsters_mod.make_monster(ep, floor_num, rng, false))

	return {
		"floor_num": floor_num,
		"grid": grid,
		"seen": seen,
		"vis": vis,
		"rooms": rooms,
		"start_pos": start_pos,
		"goal_pos": goal_pos,
		"merchant_pos": merchant_pos,
		"shrine_used": false,
		"enemies": enemies,
		"items": items,
		"traps": traps,
	}

static func _carve_room(grid: Array, rect: Rect2i, rng: RandomNumberGenerator, is_start: bool) -> void:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			grid[y][x] = Tile.FLOOR
	# Occasional decorative pillars in larger rooms (never on start room)
	if not is_start and rect.size.x >= 7 and rect.size.y >= 6 and rng.randf() < 0.32:
		grid[rect.position.y + 1][rect.position.x + 1] = Tile.WALL
		grid[rect.position.y + 1][rect.end.x - 2] = Tile.WALL
		grid[rect.end.y - 2][rect.position.x + 1] = Tile.WALL
		grid[rect.end.y - 2][rect.end.x - 2] = Tile.WALL

static func _carve_corridor(grid: Array, a: Vector2i, b: Vector2i, rng: RandomNumberGenerator) -> void:
	var horiz_first: bool = rng.randf() < 0.5
	var x: int = a.x
	var y: int = a.y
	if horiz_first:
		while x != b.x:
			if grid[y][x] == Tile.WALL:
				grid[y][x] = Tile.FLOOR
			x += 1 if b.x > x else -1
		while y != b.y:
			if grid[y][x] == Tile.WALL:
				grid[y][x] = Tile.FLOOR
			y += 1 if b.y > y else -1
	else:
		while y != b.y:
			if grid[y][x] == Tile.WALL:
				grid[y][x] = Tile.FLOOR
			y += 1 if b.y > y else -1
		while x != b.x:
			if grid[y][x] == Tile.WALL:
				grid[y][x] = Tile.FLOOR
			x += 1 if b.x > x else -1
	if grid[b.y][b.x] == Tile.WALL:
		grid[b.y][b.x] = Tile.FLOOR

static func _place_doors(grid: Array, rooms: Array[Rect2i], rng: RandomNumberGenerator) -> Array[Vector2i]:
	var placed: Array[Vector2i] = []
	for rm in rooms:
		# Check perimeter cells immediately outside each room
		for x in range(rm.position.x, rm.end.x):
			_try_place_door(grid, Vector2i(x, rm.position.y - 1), true, placed, rng)
			_try_place_door(grid, Vector2i(x, rm.end.y), true, placed, rng)
		for y in range(rm.position.y, rm.end.y):
			_try_place_door(grid, Vector2i(rm.position.x - 1, y), false, placed, rng)
			_try_place_door(grid, Vector2i(rm.end.x, y), false, placed, rng)
	return placed

static func _try_place_door(grid: Array, p: Vector2i, horiz_walls: bool, placed: Array[Vector2i], rng: RandomNumberGenerator) -> void:
	if p.x <= 1 or p.x >= MAP_W - 2 or p.y <= 1 or p.y >= MAP_H - 2:
		return
	if grid[p.y][p.x] != Tile.FLOOR:
		return
	# Don't place adjacent doors
	for d in DIRS_4:
		var np: Vector2i = p + d
		if grid[np.y][np.x] in [Tile.DOOR_CLOSED, Tile.DOOR_OPEN, Tile.DOOR_LOCKED, Tile.SECRET_DOOR]:
			return
	var valid := false
	if horiz_walls:
		valid = (grid[p.y][p.x - 1] == Tile.WALL and grid[p.y][p.x + 1] == Tile.WALL
			and grid[p.y - 1][p.x] == Tile.FLOOR and grid[p.y + 1][p.x] == Tile.FLOOR)
	else:
		valid = (grid[p.y - 1][p.x] == Tile.WALL and grid[p.y + 1][p.x] == Tile.WALL
			and grid[p.y][p.x - 1] == Tile.FLOOR and grid[p.y][p.x + 1] == Tile.FLOOR)
	if valid and rng.randf() < 0.62:
		grid[p.y][p.x] = Tile.DOOR_CLOSED if rng.randf() < 0.78 else Tile.DOOR_OPEN
		placed.append(p)

static func _doors_touching_room(doors: Array[Vector2i], rm: Rect2i) -> Array[Vector2i]:
	var res: Array[Vector2i] = []
	var grown: Rect2i = rm.grow(1)
	for d in doors:
		if grown.has_point(d) and not rm.has_point(d):
			res.append(d)
	return res

static func _place_ice_features(grid: Array, rooms: Array[Rect2i], start_pos: Vector2i, goal_pos: Vector2i, floor_num: int, rng: RandomNumberGenerator) -> void:
	for idx in range(1, rooms.size()):
		var rm: Rect2i = rooms[idx]
		var roll: float = rng.randf()
		if roll < 0.38:
			# Slick ice sheet across part of the room
			var sx: int = rng.randi_range(rm.position.x, maxi(rm.position.x, rm.end.x - 3))
			var sy: int = rng.randi_range(rm.position.y, maxi(rm.position.y, rm.end.y - 3))
			var sw: int = rng.randi_range(2, mini(4, rm.end.x - sx))
			var sh: int = rng.randi_range(2, mini(3, rm.end.y - sy))
			for y in range(sy, sy + sh):
				for x in range(sx, sx + sw):
					var p := Vector2i(x, y)
					if grid[y][x] == Tile.FLOOR and p != start_pos and p != goal_pos:
						grid[y][x] = Tile.ICE_SLICK
		elif roll < 0.62:
			# Cracked thin ice over freezing water (lure heavy foes here!)
			var cx: int = rng.randi_range(rm.position.x + 1, maxi(rm.position.x + 1, rm.end.x - 2))
			var cy: int = rng.randi_range(rm.position.y + 1, maxi(rm.position.y + 1, rm.end.y - 2))
			for d in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]:
				var p := Vector2i(cx + d.x, cy + d.y)
				if rm.has_point(p) and grid[p.y][p.x] == Tile.FLOOR and p != start_pos and p != goal_pos:
					if rng.randf() < (0.72 if floor_num < MAX_FLOOR else 0.55):
						grid[p.y][p.x] = Tile.ICE_CRACKED

static func _random_floor_in_room(grid: Array, rm: Rect2i, avoid: Array, rng: RandomNumberGenerator) -> Vector2i:
	for _attempt in 24:
		var p := Vector2i(rng.randi_range(rm.position.x, rm.end.x - 1), rng.randi_range(rm.position.y, rm.end.y - 1))
		if p in avoid:
			continue
		var t: int = grid[p.y][p.x]
		if t == Tile.FLOOR or t == Tile.ICE_SLICK or t == Tile.SHOP_FLOOR:
			return p
	return Vector2i(-1, -1)

static func _has_enemy(enemies: Array[Dictionary], p: Vector2i) -> bool:
	for e in enemies:
		if (e["pos"] as Vector2i) == p:
			return true
	return false

static func _has_trap(traps: Array[Dictionary], p: Vector2i) -> bool:
	for t in traps:
		if (t["pos"] as Vector2i) == p:
			return true
	return false

static func _shuffle_ints(arr: Array[int], rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: int = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp

static func _shuffle_v2i(arr: Array[Vector2i], rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Vector2i = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp

## High-precision recursive octant shadowcasting FOV (clean walls, zero corner bleed).
static func compute_fov(grid: Array, seen: Array, vis: Array, origin: Vector2i, radius: int = FOV_R) -> void:
	for y in MAP_H:
		for x in MAP_W:
			vis[y][x] = false
	if not in_bounds(origin):
		return
	vis[origin.y][origin.x] = true
	seen[origin.y][origin.x] = true
	const MULT := [
		[1, 0, 0, -1, -1, 0, 0, 1],
		[0, 1, -1, 0, 0, -1, 1, 0],
		[0, 1, 1, 0, 0, -1, -1, 0],
		[1, 0, 0, 1, -1, 0, 0, -1],
	]
	for oct in 8:
		_cast_light(grid, seen, vis, origin.x, origin.y, 1, 1.0, 0.0, radius,
			MULT[0][oct], MULT[1][oct], MULT[2][oct], MULT[3][oct])

static func _cast_light(grid: Array, seen: Array, vis: Array, cx: int, cy: int, row: int, start_slope: float, end_slope: float, radius: int, xx: int, xy: int, yx: int, yy: int) -> void:
	if start_slope < end_slope:
		return
	var r2: int = radius * radius
	var next_start: float = start_slope
	for j in range(row, radius + 1):
		var dx: int = -j - 1
		var dy: int = -j
		var blocked := false
		while dx <= 0:
			dx += 1
			var mx: int = cx + dx * xx + dy * xy
			var my: int = cy + dx * yx + dy * yy
			var l_slope: float = (float(dx) - 0.5) / (float(dy) + 0.5)
			var r_slope: float = (float(dx) + 0.5) / (float(dy) - 0.5)
			if start_slope < r_slope:
				continue
			elif end_slope > l_slope:
				break
			if mx >= 0 and mx < MAP_W and my >= 0 and my < MAP_H:
				if dx * dx + dy * dy <= r2:
					vis[my][mx] = true
					seen[my][mx] = true
				var is_wall: bool = is_blocking_sight(grid[my][mx])
				if blocked:
					if is_wall:
						next_start = r_slope
					else:
						blocked = false
						start_slope = next_start
				else:
					if is_wall and j < radius:
						blocked = true
						_cast_light(grid, seen, vis, cx, cy, j + 1, start_slope, l_slope, radius, xx, xy, yx, yy)
						next_start = r_slope
		if blocked:
			break

## BFS shortest next-step from `start` toward `goal` (max_dist keeps it instant).
static func bfs_next_step(grid: Array, start: Vector2i, goal: Vector2i, blocked_set: Dictionary, can_open_doors: bool = false, allow_diag: bool = true, max_nodes: int = 240) -> Vector2i:
	if start == goal:
		return Vector2i.ZERO
	var queue: Array[Vector2i] = [start]
	var came_from: Dictionary = {start: start}
	var head: int = 0
	var dirs: Array[Vector2i] = DIRS_8 if allow_diag else DIRS_4
	var found := false
	while head < queue.size() and head < max_nodes:
		var cur: Vector2i = queue[head]
		head += 1
		if cur == goal:
			found = true
			break
		for d in dirs:
			var nxt: Vector2i = cur + d
			if not in_bounds(nxt) or came_from.has(nxt):
				continue
			if nxt != goal:
				var t: int = grid[nxt.y][nxt.x]
				if t == Tile.WALL or t == Tile.SECRET_DOOR or t == Tile.DOOR_LOCKED:
					continue
				if t == Tile.DOOR_CLOSED and not can_open_doors:
					continue
				if blocked_set.has(nxt):
					continue
			came_from[nxt] = cur
			queue.append(nxt)
	if not found:
		return Vector2i.ZERO
	var step_tile: Vector2i = goal
	while came_from.has(step_tile) and (came_from[step_tile] as Vector2i) != start:
		step_tile = came_from[step_tile]
	return step_tile - start

## Check whether a straight Bresenham line has clear line-of-sight between two tiles.
static func has_los(grid: Array, a: Vector2i, b: Vector2i) -> bool:
	var pts: Array[Vector2i] = line_points(a, b)
	for i in range(1, pts.size() - 1):
		var p: Vector2i = pts[i]
		if not in_bounds(p) or is_blocking_sight(grid[p.y][p.x]):
			return false
	return true

static func line_points(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var pts: Array[Vector2i] = []
	var x0: int = a.x
	var y0: int = a.y
	var x1: int = b.x
	var y1: int = b.y
	var dx: int = absi(x1 - x0)
	var dy: int = -absi(y1 - y0)
	var sx: int = 1 if x0 < x1 else -1
	var sy: int = 1 if y0 < y1 else -1
	var err: int = dx + dy
	while true:
		pts.append(Vector2i(x0, y0))
		if x0 == x1 and y0 == y1:
			break
		var e2: int = 2 * err
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy
	return pts

## Random walkable tile anywhere on the floor (for Teleport / Blink / Imp escape).
static func random_safe_tile(grid: Array, avoid: Array, rng: RandomNumberGenerator) -> Vector2i:
	for _i in 200:
		var p := Vector2i(rng.randi_range(1, MAP_W - 2), rng.randi_range(1, MAP_H - 2))
		if p in avoid:
			continue
		var t: int = grid[p.y][p.x]
		if t == Tile.FLOOR or t == Tile.ICE_SLICK or t == Tile.SHOP_FLOOR:
			return p
	return Vector2i(-1, -1)
