extends RefCounted
## Ice Rogue — Distinct monster roster, sleeping/alert state, Mimics, Splitting
## Slimes, Thieving Imps, Crystal Archers, Frost Liches, Allies & Multi-Phase Boss.

const CATALOG: Array[Dictionary] = [
	{
		"id": "bat", "name": "Frost Bat", "glyph": "b", "min_f": 1, "max_f": 5,
		"hp": 10, "hp_s": 3, "atk": 5, "atk_s": 1, "def": 0, "xp": 7,
		"ai": "flutter", "heavy": false, "col": Color(0.76, 0.62, 0.98),
		"desc": "Erratic winged pest; flutters unpredictably and sometimes acts twice.",
	},
	{
		"id": "slime", "name": "Snow Slime", "glyph": "s", "min_f": 1, "max_f": 6,
		"hp": 16, "hp_s": 4, "atk": 6, "atk_s": 1, "def": 0, "xp": 10,
		"ai": "split", "heavy": false, "col": Color(0.36, 0.92, 0.78),
		"desc": "Gelatinous slush; splits into two smaller slimes when struck hard!",
	},
	{
		"id": "wolf", "name": "Arctic Wolf", "glyph": "w", "min_f": 1, "max_f": 6,
		"hp": 15, "hp_s": 4, "atk": 7, "atk_s": 1, "def": 0, "xp": 11,
		"ai": "pack", "heavy": false, "col": Color(0.84, 0.89, 0.96),
		"desc": "Howls to wake nearby monsters when it spots you.",
	},
	{
		"id": "imp", "name": "Sleet Imp", "glyph": "i", "min_f": 2, "max_f": 8,
		"hp": 14, "hp_s": 3, "atk": 6, "atk_s": 1, "def": 1, "xp": 15,
		"ai": "thief", "heavy": false, "col": Color(0.98, 0.50, 0.84),
		"desc": "Mischievous thief: steals gold or an item and blinks across the floor!",
	},
	{
		"id": "archer", "name": "Crystal Archer", "glyph": "a", "min_f": 3, "max_f": 9,
		"hp": 18, "hp_s": 4, "atk": 8, "atk_s": 1, "def": 1, "xp": 18,
		"ai": "ranged", "heavy": false, "col": Color(0.42, 0.95, 1.0),
		"desc": "Keeps its distance and fires razor ice shards down corridors.",
	},
	{
		"id": "viper", "name": "Rime Viper", "glyph": "v", "min_f": 4, "max_f": 9,
		"hp": 20, "hp_s": 4, "atk": 8, "atk_s": 1, "def": 1, "xp": 19,
		"ai": "poison", "heavy": false, "col": Color(0.48, 0.96, 0.42),
		"desc": "Venomous ice serpent whose fangs inflict lingering poison.",
	},
	{
		"id": "golem", "name": "Ice Golem", "glyph": "G", "min_f": 4, "max_f": 10,
		"hp": 32, "hp_s": 5, "atk": 11, "atk_s": 1, "def": 3, "xp": 24,
		"ai": "brute", "heavy": true, "col": Color(0.55, 0.84, 1.0),
		"desc": "Armored monolith (Heavy — breaks straight through cracked thin ice!).",
	},
	{
		"id": "yeti", "name": "Glacier Yeti", "glyph": "Y", "min_f": 5, "max_f": 10,
		"hp": 38, "hp_s": 6, "atk": 12, "atk_s": 2, "def": 2, "xp": 30,
		"ai": "yeti", "heavy": true, "col": Color(0.96, 0.74, 0.36),
		"desc": "Towering beast with knockback smash (Heavy — sinks in thin ice!).",
	},
	{
		"id": "lich", "name": "Frost Lich", "glyph": "L", "min_f": 7, "max_f": 10,
		"hp": 34, "hp_s": 5, "atk": 11, "atk_s": 2, "def": 2, "xp": 38,
		"ai": "caster", "heavy": false, "col": Color(0.84, 0.44, 1.0),
		"desc": "Arcane horror that confuses foes and raises Ice Skeletons.",
	},
]

static func make_monster(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, can_sleep: bool = true) -> Dictionary:
	var pool: Array[Dictionary] = []
	for m in CATALOG:
		if floor_num >= int(m["min_f"]) and floor_num <= int(m["max_f"]):
			pool.append(m)
	if pool.is_empty():
		pool.append(CATALOG[0])
	var tpl: Dictionary = pool[rng.randi_range(0, pool.size() - 1)]
	return _instantiate(tpl, pos, floor_num, can_sleep and rng.randf() < 0.24)

static func make_by_id(id: String, pos: Vector2i, floor_num: int) -> Dictionary:
	for m in CATALOG:
		if m["id"] == id:
			return _instantiate(m, pos, floor_num, false)
	return _instantiate(CATALOG[0], pos, floor_num, false)

static func _instantiate(tpl: Dictionary, pos: Vector2i, floor_num: int, sleeping: bool) -> Dictionary:
	var depth: int = maxi(0, floor_num - int(tpl["min_f"]))
	var mhp: int = int(tpl["hp"]) + depth * int(tpl["hp_s"])
	return {
		"id": tpl["id"],
		"name": tpl["name"],
		"glyph": tpl["glyph"],
		"pos": pos,
		"draw": Vector2(pos),
		"hp": mhp,
		"max_hp": mhp,
		"atk": int(tpl["atk"]) + roundi(float(depth * int(tpl["atk_s"])) * 0.85),
		"def": int(tpl["def"]),
		"xp": int(tpl["xp"]) + depth * 3,
		"ai": tpl["ai"],
		"heavy": bool(tpl["heavy"]),
		"boss": false,
		"ally": false,
		"disguised": false,
		"sleeping": sleeping,
		"alert_turns": 0,
		"last_seen": pos,
		"frozen": 0,
		"stolen_gold": 0,
		"stolen_item": {},
		"can_split": (tpl["ai"] == "split"),
		"cooldown": 0,
		"phase": 1,
		"col": tpl["col"],
		"desc": tpl["desc"],
	}

static func make_mimic(pos: Vector2i, floor_num: int, _rng: RandomNumberGenerator) -> Dictionary:
	var mhp: int = 22 + floor_num * 5
	return {
		"id": "mimic", "name": "Treasure Mimic", "glyph": "m",
		"pos": pos, "draw": Vector2(pos),
		"hp": mhp, "max_hp": mhp, "atk": 8 + floor_num, "def": 2, "xp": 26 + floor_num * 3,
		"ai": "mimic", "heavy": false, "boss": false, "ally": false,
		"disguised": true, "sleeping": false, "alert_turns": 0, "last_seen": pos,
		"frozen": 0, "stolen_gold": 0, "stolen_item": {}, "can_split": false,
		"cooldown": 0, "phase": 1, "col": Color(1.0, 0.72, 0.24),
		"desc": "A toothy chest disguised as gold! Drops guaranteed treasure.",
	}

static func make_skeleton(pos: Vector2i, floor_num: int) -> Dictionary:
	var mhp: int = 12 + floor_num * 2
	return {
		"id": "skeleton", "name": "Ice Skeleton", "glyph": "k",
		"pos": pos, "draw": Vector2(pos),
		"hp": mhp, "max_hp": mhp, "atk": 7 + floor_num / 2, "def": 1, "xp": 8,
		"ai": "melee", "heavy": false, "boss": false, "ally": false,
		"disguised": false, "sleeping": false, "alert_turns": 10, "last_seen": pos,
		"frozen": 0, "stolen_gold": 0, "stolen_item": {}, "can_split": false,
		"cooldown": 0, "phase": 1, "col": Color(0.86, 0.93, 1.0),
		"desc": "Brittle frost-animated bones summoned by a Lich.",
	}

static func make_wisp(pos: Vector2i) -> Dictionary:
	return {
		"id": "wisp", "name": "Steam Wisp", "glyph": "f",
		"pos": pos, "draw": Vector2(pos),
		"hp": 18, "max_hp": 18, "atk": 10, "def": 0, "xp": 12,
		"ai": "flutter", "heavy": false, "boss": false, "ally": false,
		"disguised": false, "sleeping": false, "alert_turns": 12, "last_seen": pos,
		"frozen": 0, "stolen_gold": 0, "stolen_item": {}, "can_split": false,
		"cooldown": 0, "phase": 1, "col": Color(1.0, 0.56, 0.26),
		"desc": "Scalding spirit spawned by The Thaw.",
	}

static func make_boss(pos: Vector2i) -> Dictionary:
	return {
		"id": "thaw", "name": "The Thaw", "glyph": "T",
		"pos": pos, "draw": Vector2(pos),
		"hp": 165, "max_hp": 165, "atk": 17, "def": 4, "xp": 150,
		"ai": "boss", "heavy": false, "boss": true, "ally": false,
		"disguised": false, "sleeping": false, "alert_turns": 20, "last_seen": pos,
		"frozen": 0, "stolen_gold": 0, "stolen_item": {}, "can_split": false,
		"cooldown": 0, "phase": 1, "col": Color(1.0, 0.34, 0.20),
		"desc": "Lord of the Caldera: fires magma bolts, summons Steam Wisps, and enrages below 50% HP!",
	}

static func make_ally(pos: Vector2i, player_lvl: int) -> Dictionary:
	var mhp: int = 24 + player_lvl * 5
	return {
		"id": "ally", "name": "Emperor Guard", "glyph": "P",
		"pos": pos, "draw": Vector2(pos),
		"hp": mhp, "max_hp": mhp, "atk": 6 + player_lvl * 2, "def": 2, "xp": 0,
		"ai": "ally", "heavy": false, "boss": false, "ally": true,
		"disguised": false, "sleeping": false, "alert_turns": 0, "last_seen": pos,
		"frozen": 0, "stolen_gold": 0, "stolen_item": {}, "can_split": false,
		"cooldown": 0, "phase": 1, "col": Color(0.32, 0.96, 1.0),
		"desc": "Loyal Emperor Penguin knight who fights enemies alongside you!",
	}

static func make_mini_slime(pos: Vector2i, parent_hp: int, floor_num: int) -> Dictionary:
	var mhp: int = maxi(5, parent_hp)
	return {
		"id": "slime_mini", "name": "Slushlet", "glyph": "s",
		"pos": pos, "draw": Vector2(pos),
		"hp": mhp, "max_hp": mhp, "atk": 4 + floor_num / 2, "def": 0, "xp": 5,
		"ai": "melee", "heavy": false, "boss": false, "ally": false,
		"disguised": false, "sleeping": false, "alert_turns": 10, "last_seen": pos,
		"frozen": 0, "stolen_gold": 0, "stolen_item": {}, "can_split": false,
		"cooldown": 0, "phase": 1, "col": Color(0.45, 0.96, 0.86),
		"desc": "Split off from a larger Snow Slime.",
	}
