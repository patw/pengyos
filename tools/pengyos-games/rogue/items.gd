extends RefCounted
## Ice Rogue — Item catalog, per-run randomized potion/scroll identification,
## blessed/uncursed/cursed equipment, wands, food, snowballs, and shop pricing.

const POTION_APPEARANCES: Array[Dictionary] = [
	{"adj": "Bubbling Cyan", "col": Color(0.32, 0.92, 1.0)},
	{"adj": "Swirling Violet", "col": Color(0.76, 0.48, 1.0)},
	{"adj": "Murky Amber", "col": Color(0.95, 0.68, 0.25)},
	{"adj": "Frosted Crimson", "col": Color(1.0, 0.36, 0.44)},
	{"adj": "Opalescent Silver", "col": Color(0.84, 0.90, 0.98)},
	{"adj": "Glowing Emerald", "col": Color(0.35, 0.96, 0.58)},
	{"adj": "Smoky Indigo", "col": Color(0.45, 0.55, 0.98)},
	{"adj": "Effervescent Gold", "col": Color(1.0, 0.88, 0.32)},
	{"adj": "Pale Teal", "col": Color(0.42, 0.88, 0.82)},
]

const POTION_EFFECTS: Array[Dictionary] = [
	{"id": "heal", "name": "Potion of Healing", "desc": "Restores 18 HP and cures poison.", "price": 32},
	{"id": "greater_heal", "name": "Elixir of Vitality", "desc": "Full heal and +4 permanent Max HP.", "price": 75},
	{"id": "haste", "name": "Potion of Haste", "desc": "Act twice per turn for 12 turns.", "price": 55},
	{"id": "strength", "name": "Potion of Frost Strength", "desc": "Permanent +2 ATK!", "price": 85},
	{"id": "invisibility", "name": "Potion of Shimmering", "desc": "Invisible for 14 turns; first hit deals 2x sneak crit.", "price": 60},
	{"id": "warmth", "name": "Thermal Cocoa", "desc": "Restores 55% Warmth and gentle HP regen.", "price": 30},
	{"id": "firebreath", "name": "Potion of Dragon's Thaw", "desc": "Blasts fiery steam at all foes within 3 tiles!", "price": 58},
	{"id": "confusion", "name": "Potion of Brain Freeze", "desc": "Staggers your senses for 8 turns!", "price": 22},
	{"id": "poison", "name": "Potion of Rime Venom", "desc": "Bitter venom that drains HP over 6 turns!", "price": 20},
]

const SCROLL_LABELS: Array[String] = [
	"GLACIES KRA", "BOREAL VEX", "NIX SOLUM", "FRIGUS ORB",
	"CRYO TAL", "VELUM AET", "THAW RUPT", "LUX MOR",
]

const SCROLL_EFFECTS: Array[Dictionary] = [
	{"id": "frost_nova", "name": "Scroll of Frost Nova", "desc": "Blasts and freezes nearby foes in a 4.5-tile radius.", "price": 48},
	{"id": "teleport", "name": "Scroll of Blink", "desc": "Teleports you to a random safe room on this floor.", "price": 38},
	{"id": "mapping", "name": "Scroll of Cartography", "desc": "Reveals the entire floor, secret doors, and traps.", "price": 45},
	{"id": "identify", "name": "Scroll of Identify", "desc": "Identifies every mystery potion, scroll, and cursed item in your pack.", "price": 42},
	{"id": "enchant", "name": "Scroll of Enchantment", "desc": "Upgrades equipped weapon or armor (+1) and lifts its curse.", "price": 72},
	{"id": "uncurse", "name": "Scroll of Remove Curse", "desc": "Lifts all curses on your gear and cures ailments.", "price": 40},
	{"id": "summon_ally", "name": "Scroll of Penguin Guard", "desc": "Summons a loyal Emperor Penguin knight to fight beside you.", "price": 65},
	{"id": "aggravate", "name": "Scroll of Reckoning", "desc": "Wakes every monster on the floor and lures them to you!", "price": 20},
]

const WEAPONS: Array[Dictionary] = [
	{"id": "dagger", "name": "Icicle Dagger", "atk": 3, "trait": "crit", "min_f": 1, "col": Color(0.55, 0.94, 1.0), "price": 45, "desc": "Swift blade with 30% critical strike chance."},
	{"id": "sword", "name": "Frostbite Sword", "atk": 5, "trait": "chill", "min_f": 1, "col": Color(0.42, 0.86, 1.0), "price": 65, "desc": "Reliable edge; 25% chance to freeze foes 1 turn."},
	{"id": "hammer", "name": "Glacier Hammer", "atk": 6, "trait": "knockback", "min_f": 2, "col": Color(0.68, 0.84, 0.98), "price": 85, "desc": "Heavy maul that knocks foes back 2 tiles (great on ice!)."},
	{"id": "spear", "name": "Harpoon Spear", "atk": 5, "trait": "reach", "min_f": 3, "col": Color(0.52, 0.96, 0.84), "price": 80, "desc": "Piercing spear with bonus accuracy and armor shred."},
	{"id": "halberd", "name": "Aurora Halberd", "atk": 8, "trait": "cleave", "min_f": 5, "col": Color(0.75, 0.62, 1.0), "price": 120, "desc": "Sweeping polearm that splashes 50% damage to adjacent foes."},
	{"id": "permafrost", "name": "Permafrost Blade", "atk": 10, "trait": "freeze_crit", "min_f": 7, "col": Color(0.35, 1.0, 0.92), "price": 170, "desc": "Legendary frost steel: high crits + freezing strikes."},
]

const ARMORS: Array[Dictionary] = [
	{"id": "parka", "name": "Down Parka", "def": 1, "trait": "warm", "min_f": 1, "col": Color(0.62, 0.78, 0.96), "price": 38, "desc": "Cozy insulated coat; slows warmth drain."},
	{"id": "sealhide", "name": "Sealhide Vest", "def": 2, "trait": "dodge", "min_f": 1, "col": Color(0.52, 0.74, 0.88), "price": 58, "desc": "Supple armor with +12% dodge chance."},
	{"id": "iceplate", "name": "Iceplate Mail", "def": 4, "trait": "none", "min_f": 3, "col": Color(0.58, 0.88, 1.0), "price": 95, "desc": "Solid carved glacier plating."},
	{"id": "crystal_aegis", "name": "Crystal Aegis", "def": 5, "trait": "thorns", "min_f": 5, "col": Color(0.80, 0.64, 1.0), "price": 135, "desc": "Reflects 3 shard damage to melee attackers."},
	{"id": "emperor_cloak", "name": "Emperor's Mantle", "def": 6, "trait": "warm_dodge", "min_f": 7, "col": Color(0.96, 0.84, 0.42), "price": 175, "desc": "Royal arctic mantle: high DEF, dodge, and warmth."},
]

const RINGS: Array[Dictionary] = [
	{"id": "perception", "name": "Ring of Perception", "trait": "perception", "col": Color(0.95, 0.85, 0.35), "price": 75, "desc": "Automatically reveals nearby hidden traps and secret doors."},
	{"id": "warmth", "name": "Ring of Hearthfire", "trait": "warmth", "col": Color(1.0, 0.56, 0.28), "price": 70, "desc": "Halves warmth drain and speeds natural HP regeneration."},
	{"id": "vampire", "name": "Ring of Bloodice", "trait": "vampire", "col": Color(0.96, 0.34, 0.48), "price": 90, "desc": "Drains +3 HP from every defeated enemy."},
	{"id": "haste", "name": "Ring of Swiftness", "trait": "swift", "col": Color(0.40, 0.96, 0.82), "price": 95, "desc": "25% chance each turn to act for free (enemies skip turn)."},
	{"id": "might", "name": "Ring of Might", "trait": "might", "col": Color(1.0, 0.70, 0.32), "price": 85, "desc": "Grants +3 ATK while worn."},
	{"id": "protection", "name": "Ring of Warding", "trait": "warding", "col": Color(0.55, 0.80, 1.0), "price": 85, "desc": "Grants +3 DEF while worn."},
]

const WANDS: Array[Dictionary] = [
	{"id": "frostbolt", "name": "Wand of Frostbolt", "charges": 6, "col": Color(0.45, 0.95, 1.0), "price": 68, "desc": "Zaps a freezing bolt down a line (range 7)."},
	{"id": "knockback", "name": "Wand of Gust", "charges": 6, "col": Color(0.75, 0.92, 1.0), "price": 62, "desc": "Blasts a target 4 tiles away — deadly near thin ice!"},
	{"id": "blink", "name": "Wand of Blink", "charges": 5, "col": Color(0.84, 0.56, 1.0), "price": 72, "desc": "Teleports a monster away, or blinks you to an open tile."},
	{"id": "digging", "name": "Wand of Digging", "charges": 5, "col": Color(0.92, 0.72, 0.36), "price": 65, "desc": "Carves a tunnel up to 5 tiles through solid walls."},
	{"id": "polymorph", "name": "Wand of Polymorph", "charges": 4, "col": Color(0.98, 0.48, 0.84), "price": 74, "desc": "Transforms a non-boss monster into a random creature!"},
]

## Build a fresh randomized per-run identification mapping for potions & scrolls.
static func create_id_table(rng: RandomNumberGenerator) -> Dictionary:
	var p_apps: Array[Dictionary] = POTION_APPEARANCES.duplicate()
	for i in range(p_apps.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Dictionary = p_apps[i]
		p_apps[i] = p_apps[j]
		p_apps[j] = tmp

	var s_labs: Array[String] = SCROLL_LABELS.duplicate()
	for i in range(s_labs.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: String = s_labs[i]
		s_labs[i] = s_labs[j]
		s_labs[j] = tmp

	var potions: Dictionary = {}
	for i in POTION_EFFECTS.size():
		var eff: Dictionary = POTION_EFFECTS[i]
		var app: Dictionary = p_apps[i]
		potions[eff["id"]] = {
			"adj": app["adj"],
			"col": app["col"],
			"name": eff["name"],
			"desc": eff["desc"],
			"price": eff["price"],
			"known": false,
		}

	var scrolls: Dictionary = {}
	for i in SCROLL_EFFECTS.size():
		var eff: Dictionary = SCROLL_EFFECTS[i]
		scrolls[eff["id"]] = {
			"label": s_labs[i],
			"name": eff["name"],
			"desc": eff["desc"],
			"price": eff["price"],
			"known": false,
		}

	return {"potions": potions, "scrolls": scrolls}

static func display_name(it: Dictionary, id_table: Dictionary) -> String:
	var cat: String = it["cat"]
	var prefix: String = ""
	if it.get("buc_known", false):
		var buc: int = int(it.get("buc", 0))
		if buc > 0:
			prefix = "Blessed "
		elif buc < 0:
			prefix = "Cursed "
	match cat:
		"potion":
			var info: Dictionary = id_table["potions"][it["effect"]]
			if info["known"]:
				return "%s%s" % [prefix, info["name"]]
			return "%s Potion" % info["adj"]
		"scroll":
			var info: Dictionary = id_table["scrolls"][it["effect"]]
			if info["known"]:
				return "%s%s" % [prefix, info["name"]]
			return "Scroll \"%s\"" % info["label"]
		"weapon", "armor":
			var plus: int = int(it.get("plus", 0))
			var p_str: String = ("+%d " % plus) if plus > 0 else (("%d " % plus) if plus < 0 else "")
			return "%s%s%s" % [prefix, p_str, it["name"]]
		"ring":
			return "%s%s" % [prefix, it["name"]]
		"wand":
			return "%s (%d)" % [it["name"], int(it["charges"])]
		"snowball":
			return "Ice Snowballs x%d" % int(it["qty"])
		_:
			return str(it["name"])

static func description_of(it: Dictionary, id_table: Dictionary) -> String:
	var cat: String = it["cat"]
	match cat:
		"potion":
			var info: Dictionary = id_table["potions"][it["effect"]]
			return str(info["desc"]) if info["known"] else "Unidentified potion — drink to discover its effect!"
		"scroll":
			var info: Dictionary = id_table["scrolls"][it["effect"]]
			return str(info["desc"]) if info["known"] else "Unidentified scroll — read to learn its magic!"
		_:
			return str(it.get("desc", ""))

static func make_starter_weapon() -> Dictionary:
	return {
		"cat": "weapon", "id": "starter", "name": "Carved Ice Dirk", "glyph": "/",
		"atk": 3, "plus": 0, "trait": "none", "buc": 0, "buc_known": true,
		"col": Color(0.68, 0.88, 0.98), "price": 0, "pos": Vector2i.ZERO,
		"desc": "Your trusty starter dirk.",
	}

static func make_starter_armor() -> Dictionary:
	return {
		"cat": "armor", "id": "tunic", "name": "Penguin Scarf", "glyph": "]",
		"def": 1, "plus": 0, "trait": "none", "buc": 0, "buc_known": true,
		"col": Color(0.55, 0.82, 0.96), "price": 0, "pos": Vector2i.ZERO,
		"desc": "A warm knitted scarf.",
	}

static func make_scroll(pos: Vector2i, effect_id: String, id_table: Dictionary) -> Dictionary:
	var info: Dictionary = id_table["scrolls"][effect_id]
	return {
		"cat": "scroll", "effect": effect_id, "glyph": "?",
		"col": Color(0.94, 0.86, 0.56), "pos": pos, "price": 0,
		"base_price": int(info["price"]), "buc": 0, "buc_known": false,
	}

static func make_potion(pos: Vector2i, effect_id: String, id_table: Dictionary) -> Dictionary:
	var info: Dictionary = id_table["potions"][effect_id]
	return {
		"cat": "potion", "effect": effect_id, "glyph": "!",
		"col": info["col"], "pos": pos, "price": 0,
		"base_price": int(info["price"]), "buc": 0, "buc_known": false,
	}

static func make_food(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator) -> Dictionary:
	var salmon: bool = rng.randf() < (0.28 + floor_num * 0.04)
	if salmon:
		return {
			"cat": "food", "name": "Smoked Salmon", "glyph": "%", "val": 14, "warmth": 48.0,
			"col": Color(1.0, 0.58, 0.42), "pos": pos, "price": 0, "base_price": 34,
			"desc": "Hearty salmon: restores +48% Warmth and +14 HP.",
		}
	return {
		"cat": "food", "name": "Chilled Fish", "glyph": "%", "val": 8, "warmth": 32.0,
		"col": Color(0.38, 0.95, 0.64), "pos": pos, "price": 0, "base_price": 20,
		"desc": "Crisp arctic fish: restores +32% Warmth and +8 HP.",
	}

static func make_key(pos: Vector2i) -> Dictionary:
	return {
		"cat": "key", "name": "Frost Key", "glyph": "k",
		"col": Color(1.0, 0.90, 0.35), "pos": pos, "price": 0, "base_price": 35,
		"desc": "Unlocks a sealed glacier vault door.",
	}

static func make_snowballs(pos: Vector2i, rng: RandomNumberGenerator) -> Dictionary:
	return {
		"cat": "snowball", "name": "Ice Snowballs", "glyph": "*", "qty": rng.randi_range(3, 6),
		"col": Color(0.84, 0.96, 1.0), "pos": pos, "price": 0, "base_price": 18,
		"desc": "Throw in a direction to deal ranged damage and chill enemies.",
	}

static func make_gold(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator) -> Dictionary:
	var val: int = rng.randi_range(12, 26) + floor_num * rng.randi_range(5, 11)
	return {
		"cat": "gold", "name": "%d Ice Gold" % val, "glyph": "$", "val": val,
		"col": Color(1.0, 0.84, 0.25), "pos": pos, "price": 0,
		"desc": "Glittering arctic coins — spend at the Penguin Merchant or Ice Shrines!",
	}

static func make_weapon(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, lucky: bool = false) -> Dictionary:
	var pool: Array[Dictionary] = []
	for w in WEAPONS:
		if int(w["min_f"]) <= floor_num + (2 if lucky else 0):
			pool.append(w)
	var base: Dictionary = pool[rng.randi_range(0, pool.size() - 1)]
	var buc: int = _roll_buc(rng, lucky)
	var plus: int = 0
	if buc > 0:
		plus = rng.randi_range(1, 2 + floor_num / 4)
	elif buc < 0:
		plus = -1
	elif rng.randf() < 0.35 + floor_num * 0.04:
		plus = rng.randi_range(1, 1 + floor_num / 4)
	return {
		"cat": "weapon", "id": base["id"], "name": base["name"], "glyph": "/",
		"atk": int(base["atk"]), "plus": plus, "trait": base["trait"],
		"buc": buc, "buc_known": false, "col": base["col"], "pos": pos,
		"price": 0, "base_price": int(base["price"]) + maxi(0, plus) * 20, "desc": base["desc"],
	}

static func make_armor(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, lucky: bool = false) -> Dictionary:
	var pool: Array[Dictionary] = []
	for a in ARMORS:
		if int(a["min_f"]) <= floor_num + (2 if lucky else 0):
			pool.append(a)
	var base: Dictionary = pool[rng.randi_range(0, pool.size() - 1)]
	var buc: int = _roll_buc(rng, lucky)
	var plus: int = 0
	if buc > 0:
		plus = rng.randi_range(1, 2)
	elif buc < 0:
		plus = -1
	elif rng.randf() < 0.30 + floor_num * 0.04:
		plus = 1
	return {
		"cat": "armor", "id": base["id"], "name": base["name"], "glyph": "]",
		"def": int(base["def"]), "plus": plus, "trait": base["trait"],
		"buc": buc, "buc_known": false, "col": base["col"], "pos": pos,
		"price": 0, "base_price": int(base["price"]) + maxi(0, plus) * 20, "desc": base["desc"],
	}

static func make_ring(pos: Vector2i, rng: RandomNumberGenerator, lucky: bool = false) -> Dictionary:
	var base: Dictionary = RINGS[rng.randi_range(0, RINGS.size() - 1)]
	var buc: int = _roll_buc(rng, lucky)
	return {
		"cat": "ring", "id": base["id"], "name": base["name"], "glyph": "=",
		"trait": base["trait"], "buc": buc, "buc_known": false,
		"col": base["col"], "pos": pos, "price": 0, "base_price": int(base["price"]), "desc": base["desc"],
	}

static func make_wand(pos: Vector2i, rng: RandomNumberGenerator) -> Dictionary:
	var base: Dictionary = WANDS[rng.randi_range(0, WANDS.size() - 1)]
	var ch: int = int(base["charges"]) + rng.randi_range(-1, 2)
	return {
		"cat": "wand", "id": base["id"], "name": base["name"], "glyph": "-",
		"charges": maxi(2, ch), "col": base["col"], "pos": pos,
		"price": 0, "base_price": int(base["price"]), "desc": base["desc"],
	}

static func _roll_buc(rng: RandomNumberGenerator, lucky: bool) -> int:
	if lucky:
		return 1 if rng.randf() < 0.45 else 0
	var r: float = rng.randf()
	if r < 0.14:
		return -1
	elif r < 0.28:
		return 1
	return 0

static func make_consumable(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, id_table: Dictionary) -> Dictionary:
	var r: float = rng.randf()
	if r < 0.40:
		var eff: Dictionary = POTION_EFFECTS[rng.randi_range(0, POTION_EFFECTS.size() - 1)]
		return make_potion(pos, eff["id"], id_table)
	elif r < 0.74:
		var eff: Dictionary = SCROLL_EFFECTS[rng.randi_range(0, SCROLL_EFFECTS.size() - 1)]
		return make_scroll(pos, eff["id"], id_table)
	elif r < 0.88:
		return make_food(pos, floor_num, rng)
	return make_snowballs(pos, rng)

static func make_floor_item(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, id_table: Dictionary) -> Dictionary:
	var r: float = rng.randf()
	if r < 0.24:
		return make_gold(pos, floor_num, rng)
	elif r < 0.46:
		var eff: Dictionary = POTION_EFFECTS[rng.randi_range(0, POTION_EFFECTS.size() - 1)]
		return make_potion(pos, eff["id"], id_table)
	elif r < 0.65:
		var eff: Dictionary = SCROLL_EFFECTS[rng.randi_range(0, SCROLL_EFFECTS.size() - 1)]
		return make_scroll(pos, eff["id"], id_table)
	elif r < 0.74:
		return make_weapon(pos, floor_num, rng, false)
	elif r < 0.83:
		return make_armor(pos, floor_num, rng, false)
	elif r < 0.90:
		return make_wand(pos, rng)
	elif r < 0.95:
		return make_ring(pos, rng, false)
	return make_snowballs(pos, rng)

static func make_vault_item(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, id_table: Dictionary) -> Dictionary:
	var r: float = rng.randf()
	if r < 0.28:
		return make_weapon(pos, floor_num + 1, rng, true)
	elif r < 0.52:
		return make_armor(pos, floor_num + 1, rng, true)
	elif r < 0.72:
		return make_ring(pos, rng, true)
	elif r < 0.88:
		return make_wand(pos, rng)
	return make_potion(pos, "greater_heal", id_table)

static func make_shop_item(pos: Vector2i, floor_num: int, rng: RandomNumberGenerator, id_table: Dictionary) -> Dictionary:
	var r: float = rng.randf()
	var it: Dictionary
	if r < 0.24:
		it = make_potion(pos, ["heal", "greater_heal", "haste", "strength", "invisibility"][rng.randi_range(0, 4)], id_table)
	elif r < 0.48:
		it = make_scroll(pos, ["identify", "enchant", "uncurse", "mapping", "frost_nova", "summon_ally"][rng.randi_range(0, 5)], id_table)
	elif r < 0.66:
		it = make_weapon(pos, floor_num + 1, rng, true)
	elif r < 0.80:
		it = make_armor(pos, floor_num + 1, rng, true)
	elif r < 0.90:
		it = make_wand(pos, rng)
	else:
		it = make_food(pos, floor_num, rng)
	it["buc"] = maxi(0, int(it.get("buc", 0)))  # Honest merchant never sells cursed goods!
	it["buc_known"] = true
	it["price"] = maxi(18, int(it.get("base_price", 40)))
	return it
