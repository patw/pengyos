extends Node2D
## Polar FreeCell — Open-information FreeCell Solitaire for PengyOS (Godot 4.8).
## Drag-and-drop or click-to-move with full Supermove support, safe auto-foundation,
## unlimited Undo, Hint highlights, deterministic Deal #, and waterfall win cascade.

const Shell := preload("res://pengy_shell.gd")
const Sfx := preload("res://sfx.gd")

const SLUG := "freecell"
const SUITS: Array[String] = ["♠", "♥", "♣", "♦"]
const RANKS: Array[String] = ["", "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]
const MAX_DEAL_NUMBER := 999999

const COL_BG_TOP := Color(0.024, 0.092, 0.145)
const COL_BG_BOT := Color(0.042, 0.160, 0.210)
const COL_HUD_BG := Color(0.018, 0.064, 0.104, 0.92)
const COL_RED := Color(0.84, 0.14, 0.22)
const COL_BLACK := Color(0.08, 0.12, 0.20)
const COL_ICE := Color(0.45, 0.88, 1.0)
const COL_GOLD := Color(1.0, 0.84, 0.34)
const COL_MINT := Color(0.46, 0.96, 0.78)

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

# Game state: each slot is an Array of card Dictionaries {"suit": int, "rank": int}
var deal_number: int = 1
var freecells: Array = [[], [], [], []]
var foundations: Array = [[], [], [], []]
var cascades: Array = [[], [], [], [], [], [], [], []]

var moves: int = 0
var elapsed_time: float = 0.0
var timer_started: bool = false
var wins: int = 0
var won: bool = false
var paused: bool = false
var show_title: bool = true
var auto_foundation_enabled: bool = true
var auto_pending: bool = false
var auto_cd: float = 0.0

# Unlimited undo stack
var undo_stack: Array[Dictionary] = []

# Selection & drag state
var selected: Dictionary = {} # {"zone": "fc"|"cas", "idx": int, "card_idx": int, "cards": Array}
var drag_candidate: Dictionary = {} # mouse pressed before drag threshold
var dragging: Dictionary = {} # active drag {"zone", "idx", "card_idx", "cards", "offset", "pos"}
var hover_pos: Vector2 = Vector2(500.0, 330.0)
var hovered_btn: String = ""
var last_click_t: float = 0.0
var last_click_key: String = ""

# Animations, feedback & visual juice
var flying_cards: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var shake_timer: float = 0.0
var shake_strength: float = 0.0
var status_text: String = ""
var status_color: Color = COL_ICE
var status_timer: float = 0.0
var anim_time: float = 0.0

# Hint highlight state
var hint_data: Dictionary = {}
var hint_timer: float = 0.0

# Victory waterfall cascade state
var waterfall_queue: Array[Dictionary] = []
var waterfall_active: Array[Dictionary] = []
var waterfall_trails: Array[Dictionary] = []
var waterfall_spawn_cd: float = 0.0

# Cached HUD button rects (updated on draw/input)
var _hud_buttons: Dictionary = {}

# Cached StyleBoxFlat styles for crisp rounded cards, slots, and pills
var _sb_card: StyleBoxFlat
var _sb_card_sel: StyleBoxFlat
var _sb_card_drag: StyleBoxFlat
var _sb_card_hint: StyleBoxFlat
var _sb_slot: StyleBoxFlat
var _sb_slot_hi: StyleBoxFlat
var _sb_slot_hint: StyleBoxFlat
var _sb_btn: StyleBoxFlat
var _sb_btn_hover: StyleBoxFlat
var _sb_btn_on: StyleBoxFlat
var _sb_panel: StyleBoxFlat

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Polar FreeCell")
	_font = ThemeDB.fallback_font
	_rng.randomize()
	sfx = Sfx.new()
	add_child(sfx)
	wins = Shell.load_best(SLUG, 0)
	_init_styles()
	_start_new_deal(_rng.randi_range(1, MAX_DEAL_NUMBER))
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _init_styles() -> void:
	_sb_card = _make_style(Color(0.978, 0.990, 1.0), Color(0.62, 0.76, 0.86), 1, 7, 5, Color(0.0, 0.04, 0.08, 0.34), Vector2(2.0, 3.0))
	_sb_card_sel = _make_style(Color(0.86, 0.965, 1.0), Color(0.26, 0.88, 1.0), 2, 7, 8, Color(0.18, 0.78, 1.0, 0.38), Vector2(0.0, 2.0))
	_sb_card_drag = _make_style(Color(0.99, 0.996, 1.0), Color(0.38, 0.90, 1.0), 2, 7, 14, Color(0.0, 0.04, 0.10, 0.50), Vector2(5.0, 8.0))
	_sb_card_hint = _make_style(Color(1.0, 0.985, 0.90), COL_GOLD, 3, 7, 10, Color(1.0, 0.82, 0.24, 0.45), Vector2(0.0, 2.0))

	_sb_slot = _make_style(Color(0.020, 0.078, 0.122, 0.56), Color(0.42, 0.78, 0.92, 0.36), 2, 8, 0, Color.TRANSPARENT, Vector2.ZERO)
	_sb_slot_hi = _make_style(Color(0.08, 0.25, 0.34, 0.68), Color(0.40, 0.94, 1.0, 0.92), 2, 8, 8, Color(0.32, 0.88, 1.0, 0.28), Vector2.ZERO)
	_sb_slot_hint = _make_style(Color(0.18, 0.24, 0.16, 0.65), COL_GOLD, 3, 8, 10, Color(1.0, 0.84, 0.30, 0.38), Vector2.ZERO)

	_sb_btn = _make_style(Color(0.06, 0.18, 0.26, 0.92), Color(0.38, 0.74, 0.88, 0.42), 1, 6, 0, Color.TRANSPARENT, Vector2.ZERO)
	_sb_btn_hover = _make_style(Color(0.10, 0.29, 0.40, 0.96), Color(0.55, 0.92, 1.0, 0.85), 1, 6, 0, Color.TRANSPARENT, Vector2.ZERO)
	_sb_btn_on = _make_style(Color(0.08, 0.30, 0.32, 0.95), Color(0.44, 0.96, 0.78, 0.80), 1, 6, 0, Color.TRANSPARENT, Vector2.ZERO)
	_sb_panel = _make_style(Color(0.026, 0.088, 0.140, 0.94), Color(0.45, 0.90, 1.0, 0.82), 2, 12, 18, Color(0.0, 0.03, 0.08, 0.60), Vector2(0.0, 8.0))

func _make_style(bg: Color, border: Color, bw: int, rad: int, sh_sz: int, sh_col: Color, sh_off: Vector2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(rad)
	sb.shadow_size = sh_sz
	sb.shadow_color = sh_col
	sb.shadow_offset = sh_off
	sb.anti_aliasing = true
	return sb

func _run_smoke_test() -> void:
	show_title = false
	_start_new_deal(424242)
	var first_col_0: Array = cascades[0]
	var first_col_4: Array = cascades[4]
	assert(first_col_0.size() == 7, "col 0 must have 7 cards")
	assert(first_col_4.size() == 6, "col 4 must have 6 cards")
	var total: int = _count_all_cards()
	assert(total == 52, "deck must contain 52 cards")
	var snap_card: Dictionary = first_col_0[0]
	var snap_suit: int = int(snap_card["suit"])
	var snap_rank: int = int(snap_card["rank"])
	# Verify deterministic restart
	_restart_same_deal()
	var after_col_0: Array = cascades[0]
	var after_card: Dictionary = after_col_0[0]
	assert(int(after_card["suit"]) == snap_suit and int(after_card["rank"]) == snap_rank, "restart must reproduce exact deal")
	# Verify supermove math: 4 empty freecells, 0 empty cascades => 5
	var sm_nonempty: int = _max_supermove(false)
	assert(sm_nonempty == 5, "initial supermove limit should be 5")
	# Perform a move to freecell, tick twice, undo, verify 52 cards preserved
	var moved: bool = _execute_move("cas", 0, 6, "fc", 0, false)
	assert(moved, "moving top cascade card to empty freecell must succeed")
	_process(0.016)
	_process(0.016)
	_undo()
	assert(_count_all_cards() == 52, "undo must preserve 52 cards")
	var fc0: Array = freecells[0]
	assert(fc0.is_empty(), "undo must clear freecell 0")
	var _hint: Dictionary = _find_best_hint()
	print("SMOKE_OK freecell deal=%d cards=%d max_super=%d" % [deal_number, _count_all_cards(), sm_nonempty])
	get_tree().quit(0)

func _count_all_cards() -> int:
	var n: int = 0
	for i in 4:
		var fc: Array = freecells[i]
		n += fc.size()
		var fp: Array = foundations[i]
		n += fp.size()
	for c in 8:
		var cp: Array = cascades[c]
		n += cp.size()
	return n

func _is_red(suit: int) -> bool:
	return suit == 1 or suit == 3

func _start_new_deal(num: int) -> void:
	deal_number = clampi(num, 1, MAX_DEAL_NUMBER)
	_deal_current_number()

func _restart_same_deal() -> void:
	_deal_current_number()
	_set_status("Restarted Deal #%d" % deal_number, COL_ICE, 2.0)

func _deal_current_number() -> void:
	freecells = [[], [], [], []]
	foundations = [[], [], [], []]
	cascades = [[], [], [], [], [], [], [], []]
	undo_stack.clear()
	selected.clear()
	drag_candidate.clear()
	dragging.clear()
	flying_cards.clear()
	particles.clear()
	hint_data.clear()
	hint_timer = 0.0
	waterfall_queue.clear()
	waterfall_active.clear()
	waterfall_trails.clear()
	moves = 0
	elapsed_time = 0.0
	timer_started = false
	won = false
	paused = false
	auto_pending = false
	auto_cd = 0.0

	var deck: Array[Dictionary] = []
	for s in 4:
		for r in range(1, 14):
			deck.append({"suit": s, "rank": r})

	# Deterministic Fisher-Yates shuffle keyed solely by deal_number
	var deal_rng := RandomNumberGenerator.new()
	deal_rng.seed = int(deal_number) * 2654435761 + 1013904223
	for i in range(deck.size() - 1, 0, -1):
		var j: int = deal_rng.randi_range(0, i)
		var tmp: Dictionary = deck[i]
		deck[i] = deck[j]
		deck[j] = tmp

	# Round-robin deal: cols 0..3 get 7 cards, cols 4..7 get 6 cards
	for idx in deck.size():
		var col: int = idx % 8
		var pile: Array = cascades[col]
		pile.append(deck[idx])

func _set_status(msg: String, col: Color = COL_ICE, dur: float = 2.4) -> void:
	status_text = msg
	status_color = col
	status_timer = dur

func _trigger_shake(strength: float = 4.0, dur: float = 0.14) -> void:
	shake_strength = strength
	shake_timer = dur

func _push_undo() -> void:
	var snap: Dictionary = {
		"freecells": freecells.duplicate(true),
		"foundations": foundations.duplicate(true),
		"cascades": cascades.duplicate(true),
		"moves": moves,
	}
	undo_stack.append(snap)

func _undo() -> void:
	if undo_stack.is_empty() or won or paused:
		if undo_stack.is_empty() and not won:
			_set_status("Nothing to undo", Color(0.75, 0.86, 0.95), 1.4)
		return
	var snap: Dictionary = undo_stack.pop_back()
	freecells = snap["freecells"]
	foundations = snap["foundations"]
	cascades = snap["cascades"]
	moves = int(snap["moves"])
	selected.clear()
	dragging.clear()
	drag_candidate.clear()
	flying_cards.clear()
	hint_data.clear()
	hint_timer = 0.0
	auto_pending = false
	sfx.play_click(0.82)
	_set_status("Undid last move", COL_ICE, 1.2)

func _empty_freecell_count() -> int:
	var cnt: int = 0
	for i in 4:
		var fc: Array = freecells[i]
		if fc.is_empty():
			cnt += 1
	return cnt

func _empty_cascade_count() -> int:
	var cnt: int = 0
	for col in 8:
		var pile: Array = cascades[col]
		if pile.is_empty():
			cnt += 1
	return cnt

func _max_supermove(dst_is_empty_cascade: bool) -> int:
	var empty_fc: int = _empty_freecell_count()
	var empty_cas: int = _empty_cascade_count()
	if dst_is_empty_cascade:
		empty_cas = maxi(0, empty_cas - 1)
	return (1 + empty_fc) * (1 << empty_cas)

func _is_valid_run(pile: Array, start_idx: int) -> bool:
	if start_idx < 0 or start_idx >= pile.size():
		return false
	for i in range(start_idx, pile.size() - 1):
		var c0: Dictionary = pile[i]
		var c1: Dictionary = pile[i + 1]
		if _is_red(int(c0["suit"])) == _is_red(int(c1["suit"])):
			return false
		if int(c1["rank"]) != int(c0["rank"]) - 1:
			return false
	return true

func _can_foundation(card: Dictionary, fi: int) -> bool:
	var suit: int = int(card["suit"])
	var rank: int = int(card["rank"])
	if suit != fi:
		return false
	var pile: Array = foundations[fi]
	if pile.is_empty():
		return rank == 1
	var top: Dictionary = pile[pile.size() - 1]
	return rank == int(top["rank"]) + 1

func _can_stack_on_card(moving_top: Dictionary, target_bottom: Dictionary) -> bool:
	return _is_red(int(moving_top["suit"])) != _is_red(int(target_bottom["suit"])) and int(moving_top["rank"]) == int(target_bottom["rank"]) - 1

func _can_cascade_drop(cards: Array, dst_col: int) -> Dictionary:
	if cards.is_empty():
		return {"ok": false, "reason": ""}
	var pile: Array = cascades[dst_col]
	var dst_empty: bool = pile.is_empty()
	if not dst_empty:
		var top: Dictionary = pile[pile.size() - 1]
		var first_card: Dictionary = cards[0]
		if not _can_stack_on_card(first_card, top):
			return {"ok": false, "reason": ""}
	var limit: int = _max_supermove(dst_empty)
	if cards.size() > limit:
		var where_txt: String = "into empty column" if dst_empty else "with current free cells"
		return {"ok": false, "reason": "Supermove limit: max %d card%s %s" % [limit, "" if limit == 1 else "s", where_txt]}
	return {"ok": true, "reason": ""}

func _is_safe_auto_foundation(card: Dictionary) -> bool:
	var suit: int = int(card["suit"])
	var rank: int = int(card["rank"])
	if not _can_foundation(card, suit):
		return false
	if rank <= 2:
		return true
	# Opposite-color foundation ranks
	var opp_a: int = 0 if _is_red(suit) else 1
	var opp_b: int = 2 if _is_red(suit) else 3
	var pile_a: Array = foundations[opp_a]
	var pile_b: Array = foundations[opp_b]
	var rank_a: int = 0 if pile_a.is_empty() else int(pile_a[pile_a.size() - 1]["rank"])
	var rank_b: int = 0 if pile_b.is_empty() else int(pile_b[pile_b.size() - 1]["rank"])
	var min_opp: int = mini(rank_a, rank_b)
	return rank <= min_opp + 1

func _execute_move(src_zone: String, src_idx: int, src_card_idx: int, dst_zone: String, dst_idx: int, animate: bool = true, is_auto: bool = false) -> bool:
	if won or paused:
		return false
	if src_zone == dst_zone and src_idx == dst_idx:
		return false

	var cards: Array = []
	if src_zone == "fc":
		var fc: Array = freecells[src_idx]
		if fc.is_empty():
			return false
		cards = [fc[0]]
	elif src_zone == "cas":
		var cp: Array = cascades[src_idx]
		if src_card_idx < 0 or src_card_idx >= cp.size():
			return false
		if not _is_valid_run(cp, src_card_idx):
			return false
		cards = cp.slice(src_card_idx)
	else:
		return false

	# Validate destination
	if dst_zone == "fc":
		if cards.size() != 1:
			return false
		var dst_fc: Array = freecells[dst_idx]
		if not dst_fc.is_empty():
			return false
	elif dst_zone == "found":
		if cards.size() != 1:
			return false
		var c0: Dictionary = cards[0]
		if not _can_foundation(c0, dst_idx):
			return false
	elif dst_zone == "cas":
		var chk: Dictionary = _can_cascade_drop(cards, dst_idx)
		if not bool(chk["ok"]):
			var reason: String = str(chk["reason"])
			if not reason.is_empty():
				_set_status(reason, COL_GOLD, 2.2)
				_trigger_shake(3.5, 0.12)
				sfx.play_click(0.62)
			return false
	else:
		return false

	# Compute source card screen positions before mutating state
	var L: Dictionary = _layout()
	var from_positions: Array[Vector2] = []
	if animate:
		for k in cards.size():
			from_positions.append(_card_screen_pos(L, src_zone, src_idx, src_card_idx + k))

	if not is_auto:
		_push_undo()
		moves += 1
		if not timer_started:
			timer_started = true

	# Remove from source
	if src_zone == "fc":
		var sfc: Array = freecells[src_idx]
		sfc.pop_back()
	elif src_zone == "cas":
		var scp: Array = cascades[src_idx]
		cascades[src_idx] = scp.slice(0, src_card_idx)

	# Add to destination & queue flight animations
	var dst_start_idx: int = 0
	if dst_zone == "fc":
		var dfc: Array = freecells[dst_idx]
		dst_start_idx = dfc.size()
		dfc.append(cards[0])
	elif dst_zone == "found":
		var dfp: Array = foundations[dst_idx]
		dst_start_idx = dfp.size()
		dfp.append(cards[0])
	elif dst_zone == "cas":
		var dcp: Array = cascades[dst_idx]
		dst_start_idx = dcp.size()
		for c in cards:
			dcp.append(c)

	if animate:
		for k in cards.size():
			var to_pos: Vector2 = _card_screen_pos(L, dst_zone, dst_idx, dst_start_idx + k)
			var fly_dur: float = 0.15 if dst_zone == "found" else 0.12
			flying_cards.append({
				"card": cards[k],
				"from": from_positions[k],
				"to": to_pos,
				"t": 0.0,
				"dur": fly_dur,
				"dst_zone": dst_zone,
				"dst_idx": dst_idx,
				"dst_card_idx": dst_start_idx + k,
			})

	# Audio & sparkles
	if dst_zone == "found":
		var fc0: Dictionary = cards[0]
		var rk: int = int(fc0["rank"])
		sfx.play_score(0.95 + float(rk) * 0.032)
		if not animate:
			var fpos: Vector2 = _card_screen_pos(L, "found", dst_idx, dst_start_idx)
			_spawn_sparkles(fpos + Vector2(float(L["cw"]) * 0.5, float(L["ch"]) * 0.5), 10, COL_ICE)
	else:
		sfx.play_card()

	selected.clear()
	hint_data.clear()
	hint_timer = 0.0

	if not is_auto:
		auto_pending = auto_foundation_enabled
		auto_cd = 0.10

	_check_win()
	return true

func _try_quick_send(src_zone: String, src_idx: int, allow_cascade_from_fc: bool = true) -> bool:
	var card: Dictionary = {}
	var card_idx: int = 0
	if src_zone == "fc":
		var fc: Array = freecells[src_idx]
		if fc.is_empty():
			return false
		card = fc[0]
		card_idx = 0
	elif src_zone == "cas":
		var cp: Array = cascades[src_idx]
		if cp.is_empty():
			return false
		card_idx = cp.size() - 1
		card = cp[card_idx]
	else:
		return false

	# 1. Try matching foundation
	var suit: int = int(card["suit"])
	if _can_foundation(card, suit):
		return _execute_move(src_zone, src_idx, card_idx, "found", suit, true, false)

	# 2. If from cascade, try first empty free cell
	if src_zone == "cas":
		for i in 4:
			var fc_slot: Array = freecells[i]
			if fc_slot.is_empty():
				return _execute_move(src_zone, src_idx, card_idx, "fc", i, true, false)

	# 3. If from free cell, try legal non-empty cascade, else empty cascade
	if src_zone == "fc" and allow_cascade_from_fc:
		for col in 8:
			var pile: Array = cascades[col]
			if not pile.is_empty() and _can_stack_on_card(card, pile[pile.size() - 1]):
				return _execute_move("fc", src_idx, 0, "cas", col, true, false)
		for col in 8:
			var pile: Array = cascades[col]
			if pile.is_empty():
				return _execute_move("fc", src_idx, 0, "cas", col, true, false)

	_set_status("No open Free Cell or Foundation for %s%s" % [RANKS[int(card["rank"])], SUITS[suit]], COL_GOLD, 1.8)
	sfx.play_click(0.65)
	return false

func _step_safe_auto_foundation() -> bool:
	# Check free cells first
	for i in 4:
		var fc: Array = freecells[i]
		if not fc.is_empty():
			var c: Dictionary = fc[0]
			if _is_safe_auto_foundation(c):
				return _execute_move("fc", i, 0, "found", int(c["suit"]), true, true)
	# Then check bottom of each cascade
	for col in 8:
		var cp: Array = cascades[col]
		if not cp.is_empty():
			var idx: int = cp.size() - 1
			var c: Dictionary = cp[idx]
			if _is_safe_auto_foundation(c):
				return _execute_move("cas", col, idx, "found", int(c["suit"]), true, true)
	return false

func _check_win() -> void:
	if won:
		return
	var total_f: int = 0
	for i in 4:
		var fp: Array = foundations[i]
		total_f += fp.size()
	if total_f == 52:
		won = true
		auto_pending = false
		selected.clear()
		dragging.clear()
		drag_candidate.clear()
		wins += 1
		Shell.save_best(SLUG, wins)
		sfx.play_win()
		_setup_waterfall()

func _setup_waterfall() -> void:
	waterfall_queue.clear()
	waterfall_active.clear()
	waterfall_trails.clear()
	waterfall_spawn_cd = 0.22
	# Queue Kings down to Aces across all 4 foundations
	for r in range(13, 0, -1):
		for fi in 4:
			waterfall_queue.append({"suit": fi, "rank": r, "fi": fi})

func _spawn_sparkles(center: Vector2, count: int, base_col: Color) -> void:
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(55.0, 190.0)
		particles.append({
			"pos": center + Vector2(_rng.randf_range(-10.0, 10.0), _rng.randf_range(-10.0, 10.0)),
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"life": _rng.randf_range(0.32, 0.62),
			"max_life": 0.62,
			"size": _rng.randf_range(2.2, 4.8),
			"col": base_col.lerp(Color.WHITE, _rng.randf_range(0.15, 0.65)),
		})

func _find_best_hint() -> Dictionary:
	var best: Dictionary = {}
	var best_score: int = -999

	# 1. Any card to Foundation
	for i in 4:
		var fc: Array = freecells[i]
		if not fc.is_empty():
			var c: Dictionary = fc[0]
			var s: int = int(c["suit"])
			if _can_foundation(c, s):
				var sc: int = 1000 - int(c["rank"]) * 5
				if sc > best_score:
					best_score = sc
					best = {"src_zone": "fc", "src_idx": i, "src_card_idx": 0, "dst_zone": "found", "dst_idx": s, "card": c}
	for col in 8:
		var cp: Array = cascades[col]
		if not cp.is_empty():
			var idx: int = cp.size() - 1
			var c: Dictionary = cp[idx]
			var s: int = int(c["suit"])
			if _can_foundation(c, s):
				var sc: int = 1000 - int(c["rank"]) * 5
				if sc > best_score:
					best_score = sc
					best = {"src_zone": "cas", "src_idx": col, "src_card_idx": idx, "dst_zone": "found", "dst_idx": s, "card": c}

	if not best.is_empty():
		return best

	# 2. Free cell to non-empty cascade
	for i in 4:
		var fc: Array = freecells[i]
		if fc.is_empty():
			continue
		var c: Dictionary = fc[0]
		for dst in 8:
			var dp: Array = cascades[dst]
			if not dp.is_empty() and _can_stack_on_card(c, dp[dp.size() - 1]):
				var sc: int = 520 + int(c["rank"]) * 3
				if sc > best_score:
					best_score = sc
					best = {"src_zone": "fc", "src_idx": i, "src_card_idx": 0, "dst_zone": "cas", "dst_idx": dst, "card": c}

	# 3. Cascade stack to non-empty cascade (productive moves only)
	for col in 8:
		var cp: Array = cascades[col]
		if cp.is_empty():
			continue
		for idx in range(cp.size() - 1, -1, -1):
			if not _is_valid_run(cp, idx):
				break
			var cards: Array = cp.slice(idx)
			var c0: Dictionary = cards[0]
			var already_ordered_above: bool = idx > 0 and _can_stack_on_card(c0, cp[idx - 1])
			for dst in 8:
				if dst == col:
					continue
				var dp: Array = cascades[dst]
				if dp.is_empty():
					continue
				var chk: Dictionary = _can_cascade_drop(cards, dst)
				if not bool(chk["ok"]):
					continue
				if already_ordered_above:
					continue # Avoid splitting an already valid run onto an equivalent rank
				var sc: int = 380 + cards.size() * 14
				if idx == 0:
					sc += 110 # Frees an entire cascade column!
				else:
					var uncovered: Dictionary = cp[idx - 1]
					if _can_foundation(uncovered, int(uncovered["suit"])):
						sc += 160
				if sc > best_score:
					best_score = sc
					best = {"src_zone": "cas", "src_idx": col, "src_card_idx": idx, "dst_zone": "cas", "dst_idx": dst, "card": c0}

	# 4. Uncover buried card into an empty cascade (never move whole column to empty column)
	for col in 8:
		var cp: Array = cascades[col]
		if cp.size() <= 1:
			continue
		for idx in range(cp.size() - 1, 0, -1):
			if not _is_valid_run(cp, idx):
				break
			var cards: Array = cp.slice(idx)
			var c0: Dictionary = cards[0]
			for dst in 8:
				var dp: Array = cascades[dst]
				if not dp.is_empty():
					continue
				var chk: Dictionary = _can_cascade_drop(cards, dst)
				if not bool(chk["ok"]):
					continue
				var uncovered: Dictionary = cp[idx - 1]
				var sc: int = 240 + cards.size() * 8
				if _can_foundation(uncovered, int(uncovered["suit"])):
					sc += 140
				if int(c0["rank"]) == 13:
					sc += 35 # Kings love empty columns
				if sc > best_score:
					best_score = sc
					best = {"src_zone": "cas", "src_idx": col, "src_card_idx": idx, "dst_zone": "cas", "dst_idx": dst, "card": c0}
				break

	# 5. Move from Free Cell to empty cascade (if still nothing better)
	if best.is_empty():
		for i in 4:
			var fc: Array = freecells[i]
			if fc.is_empty():
				continue
			for dst in 8:
				var dp: Array = cascades[dst]
				if dp.is_empty():
					best = {"src_zone": "fc", "src_idx": i, "src_card_idx": 0, "dst_zone": "cas", "dst_idx": dst, "card": fc[0]}
					best_score = 180
					break
			if not best.is_empty():
				break

	# 6. Move top cascade card to an open Free Cell (prefer uncovering a foundation card)
	if best.is_empty():
		var open_fc: int = -1
		for i in 4:
			var fc: Array = freecells[i]
			if fc.is_empty():
				open_fc = i
				break
		if open_fc != -1:
			for col in 8:
				var cp: Array = cascades[col]
				if cp.is_empty():
					continue
				var idx: int = cp.size() - 1
				var c: Dictionary = cp[idx]
				var sc: int = 100
				if idx > 0:
					var prev: Dictionary = cp[idx - 1]
					if _can_foundation(prev, int(prev["suit"])):
						sc += 90
					if int(prev["rank"]) <= 3:
						sc += 45
				else:
					sc += 60 # Empties a cascade
				if sc > best_score:
					best_score = sc
					best = {"src_zone": "cas", "src_idx": col, "src_card_idx": idx, "dst_zone": "fc", "dst_idx": open_fc, "card": c}

	return best

func _show_hint() -> void:
	if won or paused:
		return
	var h: Dictionary = _find_best_hint()
	if h.is_empty():
		hint_data.clear()
		hint_timer = 0.0
		_set_status("No legal moves left — press Z to Undo or R to Restart", COL_GOLD, 3.2)
		sfx.play_click(0.65)
		return
	hint_data = h
	hint_timer = 3.0
	var card: Dictionary = h["card"]
	var label: String = "%s%s" % [RANKS[int(card["rank"])], SUITS[int(card["suit"])]]
	var dst_zone: String = str(h["dst_zone"])
	var dst_idx: int = int(h["dst_idx"])
	var dst_txt: String = ""
	if dst_zone == "found":
		dst_txt = "Foundation %s" % SUITS[dst_idx]
	elif dst_zone == "fc":
		dst_txt = "Free Cell %d" % (dst_idx + 1)
	else:
		dst_txt = "Column %d" % (dst_idx + 1)
	_set_status("Hint: Move %s → %s" % [label, dst_txt], COL_GOLD, 3.0)
	sfx.play_powerup()

# =============================================================================
# DYNAMIC LAYOUT GEOMETRY
# =============================================================================

func _layout() -> Dictionary:
	var vp: Vector2 = get_viewport_rect().size
	var hud_h: float = 48.0
	var footer_h: float = 28.0
	var side_pad: float = clampf(vp.x * 0.025, 16.0, 44.0)
	var max_board_w: float = minf(vp.x - side_pad * 2.0, 1280.0)
	var cw_from_w: float = (max_board_w) / 9.85
	var cw_from_h: float = (vp.y - hud_h - footer_h - 60.0) / 4.35
	var cw: float = clampf(minf(cw_from_w, cw_from_h), 68.0, 120.0)
	var ch: float = cw * 1.38
	var top_gap: float = clampf(cw * 0.12, 8.0, 16.0)
	var center_w: float = clampf(cw * 0.92, 74.0, 118.0)
	var board_w: float = cw * 8.0 + top_gap * 6.0 + center_w + top_gap * 2.0
	if board_w > vp.x - 24.0:
		var scale_f: float = (vp.x - 24.0) / board_w
		cw *= scale_f
		ch *= scale_f
		top_gap *= scale_f
		center_w *= scale_f
		board_w = cw * 8.0 + top_gap * 8.0 + center_w
	var board_x: float = (vp.x - board_w) * 0.5
	var top_y: float = hud_h + clampf((vp.y - hud_h) * 0.026, 12.0, 24.0)
	var cas_y: float = top_y + ch + clampf((vp.y - hud_h) * 0.032, 18.0, 30.0)
	var cas_gap: float = (board_w - cw * 8.0) / 7.0
	var avail_cas_h: float = maxf(ch + 40.0, vp.y - cas_y - footer_h - 14.0)
	var emblem_x: float = board_x + cw * 4.0 + top_gap * 4.0
	return {
		"vp": vp,
		"hud_h": hud_h,
		"cw": cw,
		"ch": ch,
		"top_gap": top_gap,
		"center_w": center_w,
		"board_x": board_x,
		"board_w": board_w,
		"top_y": top_y,
		"cas_y": cas_y,
		"cas_gap": cas_gap,
		"avail_cas_h": avail_cas_h,
		"emblem_rect": Rect2(emblem_x, top_y, center_w, ch),
	}

func _fc_rect(L: Dictionary, idx: int) -> Rect2:
	var x: float = float(L["board_x"]) + float(idx) * (float(L["cw"]) + float(L["top_gap"]))
	return Rect2(x, float(L["top_y"]), float(L["cw"]), float(L["ch"]))

func _found_rect(L: Dictionary, idx: int) -> Rect2:
	var right_start: float = float(L["board_x"]) + float(L["board_w"]) - (float(L["cw"]) * 4.0 + float(L["top_gap"]) * 3.0)
	var x: float = right_start + float(idx) * (float(L["cw"]) + float(L["top_gap"]))
	return Rect2(x, float(L["top_y"]), float(L["cw"]), float(L["ch"]))

func _cas_x(L: Dictionary, col: int) -> float:
	return float(L["board_x"]) + float(col) * (float(L["cw"]) + float(L["cas_gap"]))

func _cas_step(L: Dictionary, pile_size: int) -> float:
	var ch: float = float(L["ch"])
	var base_step: float = clampf(ch * 0.255, 22.0, 34.0)
	if pile_size <= 1:
		return base_step
	var avail: float = float(L["avail_cas_h"]) - ch
	var fitted: float = avail / float(pile_size - 1)
	return clampf(minf(base_step, fitted), 15.0, base_step)

func _card_screen_pos(L: Dictionary, zone: String, idx: int, card_idx: int) -> Vector2:
	if zone == "fc":
		return _fc_rect(L, idx).position
	if zone == "found":
		return _found_rect(L, idx).position
	var pile: Array = cascades[idx]
	var step: float = _cas_step(L, maxi(pile.size(), card_idx + 1))
	return Vector2(_cas_x(L, idx), float(L["cas_y"]) + float(card_idx) * step)

func _compute_hud_buttons(L: Dictionary) -> Dictionary:
	var vp: Vector2 = L["vp"]
	var btn_h: float = 28.0
	var y: float = 10.0
	var items: Array = [
		{"id": "mute", "label": "MUTE" if sfx.muted else "SFX", "w": 52.0},
		{"id": "new", "label": "New [N]", "w": 68.0},
		{"id": "restart", "label": "Restart [R]", "w": 84.0},
		{"id": "auto", "label": "Auto:ON [A]" if auto_foundation_enabled else "Auto:OFF [A]", "w": 96.0},
		{"id": "hint", "label": "Hint [H]", "w": 68.0},
		{"id": "undo", "label": "Undo [Z]", "w": 72.0},
	]
	var out: Dictionary = {}
	var rx: float = vp.x - 12.0
	for it in items:
		var bw: float = float(it["w"])
		rx -= bw
		out[str(it["id"])] = {"rect": Rect2(rx, y, bw, btn_h), "label": str(it["label"])}
		rx -= 6.0
	return out

# =============================================================================
# INPUT HANDLING
# =============================================================================

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke: InputEventKey = event
		if show_title and (ke.keycode == KEY_SPACE or ke.keycode == KEY_ENTER or ke.keycode == KEY_KP_ENTER):
			show_title = false
			sfx.play_card()
			return
		match ke.keycode:
			KEY_Z, KEY_U, KEY_BACKSPACE:
				show_title = false
				_undo()
			KEY_H:
				show_title = false
				_show_hint()
			KEY_A:
				show_title = false
				_toggle_auto_foundation()
			KEY_R:
				show_title = false
				_restart_same_deal()
				sfx.play_card()
			KEY_N, KEY_F2:
				show_title = false
				_start_new_deal(_rng.randi_range(1, MAX_DEAL_NUMBER))
				sfx.play_powerup()
				_set_status("Dealt Polar FreeCell #%d" % deal_number, COL_MINT, 2.2)
			KEY_SPACE:
				if won:
					_start_new_deal(_rng.randi_range(1, MAX_DEAL_NUMBER))
					sfx.play_powerup()
			KEY_P:
				if not won and not show_title:
					paused = not paused
					sfx.play_click(1.0 if paused else 1.15)
			KEY_M:
				sfx.muted = not sfx.muted
				_set_status("Sound Muted" if sfx.muted else "Sound Enabled", COL_ICE, 1.5)
			KEY_F11:
				Shell.toggle_fullscreen()
			KEY_G:
				var dst: String = Shell.remix_in_godot(SLUG)
				_set_status("Opened remix in Godot: %s" % dst, COL_MINT, 4.0)
			KEY_ESCAPE:
				if paused:
					paused = false
				else:
					selected.clear()
		return

	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		hover_pos = mm.position
		var L: Dictionary = _layout()
		_hud_buttons = _compute_hud_buttons(L)
		hovered_btn = ""
		for bid in _hud_buttons.keys():
			var binfo: Dictionary = _hud_buttons[bid]
			var brect: Rect2 = binfo["rect"]
			if brect.has_point(mm.position):
				hovered_btn = str(bid)
				break
		if not drag_candidate.is_empty() and dragging.is_empty():
			var start_p: Vector2 = drag_candidate["start_pos"]
			if start_p.distance_to(mm.position) > 5.0:
				dragging = drag_candidate.duplicate()
				dragging["pos"] = mm.position
				selected.clear()
		elif not dragging.is_empty():
			dragging["pos"] = mm.position
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		hover_pos = mb.position
		var L: Dictionary = _layout()
		_hud_buttons = _compute_hud_buttons(L)

		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if show_title:
				show_title = false
			if won or paused:
				return
			_handle_right_click(mb.position, L)
			return

		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				# HUD buttons work even when title/win/pause are visible
				if _try_click_hud(mb.position):
					return
				if show_title:
					show_title = false
					sfx.play_card()
					# If click was on the title card itself, just dismiss; otherwise let click play!
					var vp: Vector2 = L["vp"]
					var t_rect := Rect2(vp.x * 0.5 - 245.0, vp.y * 0.34, 490.0, 210.0)
					if t_rect.has_point(mb.position):
						return
				if paused:
					paused = false
					sfx.play_click(1.1)
					return
				if won:
					_start_new_deal(_rng.randi_range(1, MAX_DEAL_NUMBER))
					sfx.play_powerup()
					return
				_handle_left_down(mb.position, L)
			else:
				_handle_left_up(mb.position, L)

func _toggle_auto_foundation() -> void:
	auto_foundation_enabled = not auto_foundation_enabled
	sfx.play_click(1.15 if auto_foundation_enabled else 0.85)
	if auto_foundation_enabled:
		auto_pending = true
		auto_cd = 0.05
		_set_status("Safe Auto-Foundation: ON", COL_MINT, 1.8)
	else:
		auto_pending = false
		_set_status("Safe Auto-Foundation: OFF", COL_ICE, 1.8)

func _try_click_hud(mp: Vector2) -> bool:
	for bid in _hud_buttons.keys():
		var binfo: Dictionary = _hud_buttons[bid]
		var brect: Rect2 = binfo["rect"]
		if brect.has_point(mp):
			show_title = false
			var id_s: String = str(bid)
			if id_s == "undo":
				_undo()
			elif id_s == "hint":
				_show_hint()
			elif id_s == "auto":
				_toggle_auto_foundation()
			elif id_s == "restart":
				_restart_same_deal()
				sfx.play_card()
			elif id_s == "new":
				_start_new_deal(_rng.randi_range(1, MAX_DEAL_NUMBER))
				sfx.play_powerup()
				_set_status("Dealt Polar FreeCell #%d" % deal_number, COL_MINT, 2.2)
			elif id_s == "mute":
				sfx.muted = not sfx.muted
				_set_status("Sound Muted" if sfx.muted else "Sound Enabled", COL_ICE, 1.5)
			return true
	return false

func _hit_test_card(mp: Vector2, L: Dictionary) -> Dictionary:
	var cw: float = float(L["cw"])
	var ch: float = float(L["ch"])

	# Free cells
	for i in 4:
		var r: Rect2 = _fc_rect(L, i)
		if r.has_point(mp):
			var fc: Array = freecells[i]
			return {"zone": "fc", "idx": i, "card_idx": 0 if not fc.is_empty() else -1, "rect": r, "has_card": not fc.is_empty()}

	# Foundations
	for i in 4:
		var r: Rect2 = _found_rect(L, i)
		if r.has_point(mp):
			var fp: Array = foundations[i]
			return {"zone": "found", "idx": i, "card_idx": fp.size() - 1, "rect": r, "has_card": not fp.is_empty()}

	# Cascades (scan from bottommost/frontmost card upward)
	var cas_y: float = float(L["cas_y"])
	for col in 8:
		var cx: float = _cas_x(L, col)
		var pile: Array = cascades[col]
		if pile.is_empty():
			var er := Rect2(cx, cas_y, cw, ch)
			if er.has_point(mp):
				return {"zone": "cas", "idx": col, "card_idx": -1, "rect": er, "has_card": false}
			continue
		var step: float = _cas_step(L, pile.size())
		for i in range(pile.size() - 1, -1, -1):
			var cy: float = cas_y + float(i) * step
			var h: float = ch if i == pile.size() - 1 else step
			var cr := Rect2(cx, cy, cw, h)
			if cr.has_point(mp):
				return {"zone": "cas", "idx": col, "card_idx": i, "rect": Rect2(cx, cy, cw, ch), "has_card": true}
		# Generous below-column hit zone for clicking to place on a cascade
		var last_y: float = cas_y + float(pile.size() - 1) * step
		var ext_r := Rect2(cx, last_y, cw, ch + 40.0)
		if ext_r.has_point(mp):
			return {"zone": "cas", "idx": col, "card_idx": pile.size() - 1, "rect": Rect2(cx, last_y, cw, ch), "has_card": true}

	return {}

func _handle_right_click(mp: Vector2, L: Dictionary) -> void:
	var hit: Dictionary = _hit_test_card(mp, L)
	if hit.is_empty() or not bool(hit["has_card"]):
		selected.clear()
		return
	var zone: String = str(hit["zone"])
	var idx: int = int(hit["idx"])
	if zone == "fc":
		_try_quick_send("fc", idx, true)
	elif zone == "cas":
		var cp: Array = cascades[idx]
		if not cp.is_empty():
			_try_quick_send("cas", idx, false)

func _handle_left_down(mp: Vector2, L: Dictionary) -> void:
	var hit: Dictionary = _hit_test_card(mp, L)
	var now: float = float(Time.get_ticks_msec()) / 1000.0

	if hit.is_empty():
		selected.clear()
		drag_candidate.clear()
		return

	var zone: String = str(hit["zone"])
	var idx: int = int(hit["idx"])
	var card_idx: int = int(hit["card_idx"])
	var has_card: bool = bool(hit["has_card"])
	var hit_rect: Rect2 = hit["rect"]

	# If we already have a selection, check if clicking a valid destination first!
	if not selected.is_empty():
		var sel_zone: String = str(selected["zone"])
		var sel_idx: int = int(selected["idx"])
		var sel_card_idx: int = int(selected["card_idx"])
		var same_card: bool = (sel_zone == zone and sel_idx == idx and sel_card_idx == card_idx)
		if same_card:
			# Double-click quick send?
			var key_same: String = "%s_%d_%d" % [zone, idx, card_idx]
			var is_top_card: bool = (zone == "fc") or (zone == "cas" and card_idx == (cascades[idx] as Array).size() - 1)
			if is_top_card and last_click_key == key_same and now - last_click_t < 0.38:
				last_click_key = ""
				selected.clear()
				_try_quick_send(zone, idx, true)
				return
			# Allow dragging the already selected card, or deselect on clean click up
			drag_candidate = {
				"zone": sel_zone,
				"idx": sel_idx,
				"card_idx": sel_card_idx,
				"cards": selected["cards"],
				"offset": mp - hit_rect.position,
				"start_pos": mp,
				"was_selected": true,
			}
			last_click_key = key_same
			last_click_t = now
			return

		# Attempt click-to-move selected card(s) to clicked destination
		var target_found_idx: int = idx
		if zone == "found":
			var scards: Array = selected["cards"]
			if scards.size() == 1:
				var c0: Dictionary = scards[0]
				var c_suit: int = int(c0["suit"])
				if _can_foundation(c0, c_suit) and (idx == c_suit or (foundations[idx] as Array).is_empty()):
					target_found_idx = c_suit
			if _execute_move(sel_zone, sel_idx, sel_card_idx, "found", target_found_idx, true, false):
				return
		elif zone == "fc" and not has_card:
			if _execute_move(sel_zone, sel_idx, sel_card_idx, "fc", idx, true, false):
				return
		elif zone == "cas":
			if _execute_move(sel_zone, sel_idx, sel_card_idx, "cas", idx, true, false):
				return

	# Otherwise, try picking up / selecting the clicked card or valid run
	if not has_card or zone == "found":
		selected.clear()
		drag_candidate.clear()
		return

	var cards_to_pick: Array = []
	if zone == "fc":
		var fc: Array = freecells[idx]
		cards_to_pick = [fc[0]]
	elif zone == "cas":
		var cp: Array = cascades[idx]
		if not _is_valid_run(cp, card_idx):
			# Clicking a blocked card subtly reminds player
			_set_status("Only alternating-color descending runs can move together", Color(0.75, 0.88, 0.98), 1.8)
			sfx.play_click(0.65)
			selected.clear()
			return
		var run_len: int = cp.size() - card_idx
		var max_pick: int = _max_supermove(false)
		if run_len > max_pick:
			_set_status("Supermove limit: max %d cards (need more open cells/columns)" % max_pick, COL_GOLD, 2.2)
			_trigger_shake(3.0, 0.10)
			sfx.play_click(0.62)
			selected.clear()
			return
		cards_to_pick = cp.slice(card_idx)

	var click_key: String = "%s_%d_%d" % [zone, idx, card_idx]
	var is_top: bool = (zone == "fc") or (zone == "cas" and card_idx == (cascades[idx] as Array).size() - 1)
	if is_top and last_click_key == click_key and now - last_click_t < 0.38:
		last_click_key = ""
		selected.clear()
		drag_candidate.clear()
		_try_quick_send(zone, idx, true)
		return

	last_click_key = click_key
	last_click_t = now
	drag_candidate = {
		"zone": zone,
		"idx": idx,
		"card_idx": card_idx,
		"cards": cards_to_pick,
		"offset": mp - hit_rect.position,
		"start_pos": mp,
		"was_selected": false,
	}

func _handle_left_up(mp: Vector2, L: Dictionary) -> void:
	if not dragging.is_empty():
		_finish_drag_drop(L)
		dragging.clear()
		drag_candidate.clear()
		return

	if not drag_candidate.is_empty():
		var was_sel: bool = bool(drag_candidate["was_selected"])
		if was_sel:
			selected.clear()
			sfx.play_click(0.88)
		else:
			selected = {
				"zone": str(drag_candidate["zone"]),
				"idx": int(drag_candidate["idx"]),
				"card_idx": int(drag_candidate["card_idx"]),
				"cards": drag_candidate["cards"],
			}
			sfx.play_move()
		drag_candidate.clear()

func _find_best_drop_target(L: Dictionary) -> Dictionary:
	if dragging.is_empty():
		return {}
	var cw: float = float(L["cw"])
	var ch: float = float(L["ch"])
	var base: Vector2 = dragging["pos"] - dragging["offset"]
	var drag_rect := Rect2(base, Vector2(cw, ch))
	var cards: Array = dragging["cards"]
	var src_zone: String = str(dragging["zone"])
	var src_idx: int = int(dragging["idx"])

	var best: Dictionary = {}
	var best_area: float = 0.0

	# Check Foundations (single card)
	if cards.size() == 1:
		var c0: Dictionary = cards[0]
		var suit: int = int(c0["suit"])
		for fi in 4:
			var fr: Rect2 = _found_rect(L, fi).grow(12.0)
			var inter: Rect2 = drag_rect.intersection(fr)
			var area: float = inter.get_area()
			if area > best_area:
				# Allow dropping onto matching suit foundation, or any empty foundation if Ace
				if _can_foundation(c0, fi):
					best_area = area
					best = {"zone": "found", "idx": fi}
				elif int(c0["rank"]) == 1 and (foundations[fi] as Array).is_empty() and _can_foundation(c0, suit):
					best_area = area
					best = {"zone": "found", "idx": suit}

	# Check Free Cells (single card)
	if cards.size() == 1:
		for i in 4:
			if src_zone == "fc" and src_idx == i:
				continue
			var fc: Array = freecells[i]
			if not fc.is_empty():
				continue
			var fcr: Rect2 = _fc_rect(L, i).grow(12.0)
			var area: float = drag_rect.intersection(fcr).get_area()
			if area > best_area:
				best_area = area
				best = {"zone": "fc", "idx": i}

	# Check Cascades
	var cas_y: float = float(L["cas_y"])
	for col in 8:
		if src_zone == "cas" and src_idx == col:
			continue
		var pile: Array = cascades[col]
		var cx: float = _cas_x(L, col)
		var step: float = _cas_step(L, maxi(1, pile.size()))
		var target_y: float = cas_y if pile.is_empty() else cas_y + float(pile.size() - 1) * step
		var cr := Rect2(cx - 8.0, target_y - 10.0, cw + 16.0, ch + 52.0)
		var area: float = drag_rect.intersection(cr).get_area()
		if area > best_area:
			var chk: Dictionary = _can_cascade_drop(cards, col)
			if bool(chk["ok"]):
				best_area = area
				best = {"zone": "cas", "idx": col}
			elif not str(chk["reason"]).is_empty() and best.is_empty():
				# Remember supermove limit reason if player specifically aimed at this column
				best = {"zone": "cas_blocked", "idx": col, "reason": str(chk["reason"])}

	return best

func _finish_drag_drop(L: Dictionary) -> void:
	var target: Dictionary = _find_best_drop_target(L)
	if target.is_empty():
		return
	var tz: String = str(target["zone"])
	if tz == "cas_blocked":
		_set_status(str(target["reason"]), COL_GOLD, 2.2)
		_trigger_shake(3.5, 0.12)
		sfx.play_click(0.62)
		return
	_execute_move(str(dragging["zone"]), int(dragging["idx"]), int(dragging["card_idx"]), tz, int(target["idx"]), false, false)

# =============================================================================
# SIMULATION UPDATE
# =============================================================================

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	anim_time += dt

	if timer_started and not won and not paused and not show_title:
		elapsed_time += dt

	if status_timer > 0.0:
		status_timer = maxf(0.0, status_timer - dt)
	if hint_timer > 0.0:
		hint_timer = maxf(0.0, hint_timer - dt)
		if hint_timer <= 0.0:
			hint_data.clear()
	if shake_timer > 0.0:
		shake_timer = maxf(0.0, shake_timer - dt)

	# Update flying card animations
	var f_idx: int = flying_cards.size() - 1
	while f_idx >= 0:
		var fc: Dictionary = flying_cards[f_idx]
		var nt: float = float(fc["t"]) + dt
		fc["t"] = nt
		if nt >= float(fc["dur"]):
			if str(fc["dst_zone"]) == "found":
				var L: Dictionary = _layout()
				var to_p: Vector2 = fc["to"]
				_spawn_sparkles(to_p + Vector2(float(L["cw"]) * 0.5, float(L["ch"]) * 0.5), 9, COL_ICE)
			flying_cards.remove_at(f_idx)
		f_idx -= 1

	# Safe Auto-Foundation step
	if auto_foundation_enabled and auto_pending and not won and not paused and dragging.is_empty():
		auto_cd -= dt
		if auto_cd <= 0.0:
			if _step_safe_auto_foundation():
				auto_cd = 0.085
			else:
				auto_pending = false

	# Update particles
	var p_idx: int = particles.size() - 1
	while p_idx >= 0:
		var pt: Dictionary = particles[p_idx]
		var life: float = float(pt["life"]) - dt
		pt["life"] = life
		if life <= 0.0:
			particles.remove_at(p_idx)
		else:
			var vel: Vector2 = pt["vel"]
			vel.y += 220.0 * dt
			pt["vel"] = vel
			pt["pos"] = (pt["pos"] as Vector2) + vel * dt
		p_idx -= 1

	# Victory waterfall cascade simulation
	if won and flying_cards.is_empty():
		var L: Dictionary = _layout()
		var vp: Vector2 = L["vp"]
		var cw: float = float(L["cw"])
		var ch: float = float(L["ch"])
		waterfall_spawn_cd -= dt
		if waterfall_spawn_cd <= 0.0 and not waterfall_queue.is_empty():
			waterfall_spawn_cd = 0.34
			var nxt: Dictionary = waterfall_queue.pop_front()
			var fi: int = int(nxt["fi"])
			var start_r: Rect2 = _found_rect(L, fi)
			var vx: float = _rng.randf_range(-310.0, -110.0)
			if _rng.randf() < 0.25:
				vx = _rng.randf_range(90.0, 210.0)
			waterfall_active.append({
				"pos": start_r.position,
				"vel": Vector2(vx, _rng.randf_range(-210.0, -50.0)),
				"suit": int(nxt["suit"]),
				"rank": int(nxt["rank"]),
				"trail_cd": 0.0,
			})
			_spawn_sparkles(start_r.get_center(), 8, COL_GOLD)

		var w_idx: int = waterfall_active.size() - 1
		while w_idx >= 0:
			var wc: Dictionary = waterfall_active[w_idx]
			var vel: Vector2 = wc["vel"]
			var pos: Vector2 = wc["pos"]
			vel.y += 980.0 * dt
			pos += vel * dt
			if pos.y + ch > vp.y - 6.0:
				pos.y = vp.y - ch - 6.0
				vel.y = -absf(vel.y) * 0.80
				if absf(vel.y) < 110.0:
					vel.y = -240.0
			wc["vel"] = vel
			wc["pos"] = pos
			var tcd: float = float(wc["trail_cd"]) - dt
			if tcd <= 0.0:
				wc["trail_cd"] = 0.026
				waterfall_trails.append({"pos": pos, "suit": int(wc["suit"]), "rank": int(wc["rank"])})
				if waterfall_trails.size() > 360:
					waterfall_trails.remove_at(0)
			else:
				wc["trail_cd"] = tcd

			if pos.x < -cw - 40.0 or pos.x > vp.x + 40.0:
				waterfall_active.remove_at(w_idx)
			w_idx -= 1

	queue_redraw()

# =============================================================================
# RENDERING
# =============================================================================

func _is_card_in_flight(zone: String, idx: int, card_idx: int) -> bool:
	for fc in flying_cards:
		if str(fc["dst_zone"]) == zone and int(fc["dst_idx"]) == idx and int(fc["dst_card_idx"]) == card_idx:
			return true
	return false

func _draw() -> void:
	var L: Dictionary = _layout()
	var vp: Vector2 = L["vp"]
	var cw: float = float(L["cw"])
	var ch: float = float(L["ch"])
	var hud_h: float = float(L["hud_h"])
	_hud_buttons = _compute_hud_buttons(L)

	# 1. Arctic felt table backdrop with soft aurora ribbons
	_draw_arctic_table(vp, hud_h)

	# Subtle screen shake offset for playfield only
	var shake_off := Vector2.ZERO
	if shake_timer > 0.0:
		var mag: float = shake_strength * (shake_timer / 0.14)
		shake_off = Vector2(_rng.randf_range(-mag, mag), _rng.randf_range(-mag, mag))
	draw_set_transform(shake_off, 0.0, Vector2.ONE)

	# Determine drop target highlight while dragging
	var drop_target: Dictionary = _find_best_drop_target(L) if not dragging.is_empty() else {}

	# 2. Top Row: 4 Free Cells (left) + Center Penguin Emblem + 4 Foundations (right)
	for i in 4:
		var r: Rect2 = _fc_rect(L, i)
		var is_drop_hi: bool = str(drop_target.get("zone", "")) == "fc" and int(drop_target.get("idx", -1)) == i
		var is_hint_dst: bool = hint_timer > 0.0 and str(hint_data.get("dst_zone", "")) == "fc" and int(hint_data.get("dst_idx", -1)) == i
		_draw_freecell_slot(r, is_drop_hi, is_hint_dst)
		var fc: Array = freecells[i]
		if not fc.is_empty():
			var hidden_drag: bool = not dragging.is_empty() and str(dragging["zone"]) == "fc" and int(dragging["idx"]) == i
			if not hidden_drag and not _is_card_in_flight("fc", i, 0):
				var is_sel: bool = not selected.is_empty() and str(selected["zone"]) == "fc" and int(selected["idx"]) == i
				var is_hint_src: bool = hint_timer > 0.0 and str(hint_data.get("src_zone", "")) == "fc" and int(hint_data.get("src_idx", -1)) == i
				_draw_card(r, fc[0], is_sel, false, is_hint_src)

	# Center Pengy Emblem + Supermove Badge
	_draw_pengy_emblem(L["emblem_rect"])

	# Foundations
	for fi in 4:
		var r: Rect2 = _found_rect(L, fi)
		var is_drop_hi: bool = str(drop_target.get("zone", "")) == "found" and int(drop_target.get("idx", -1)) == fi
		var is_hint_dst: bool = hint_timer > 0.0 and str(hint_data.get("dst_zone", "")) == "found" and int(hint_data.get("dst_idx", -1)) == fi
		_draw_foundation_slot(r, fi, is_drop_hi, is_hint_dst)
		var fp: Array = foundations[fi]
		if not fp.is_empty() and not won:
			var top_idx: int = fp.size() - 1
			if _is_card_in_flight("found", fi, top_idx):
				if top_idx >= 1:
					_draw_card(r, fp[top_idx - 1], false, false, false)
			else:
				_draw_card(r, fp[top_idx], false, false, false)
		elif won:
			# Show remaining cards beneath launched waterfall cards
			var top_rank: int = 0
			for q in waterfall_queue:
				if int(q["fi"]) == fi:
					top_rank = maxi(top_rank, int(q["rank"]))
			if top_rank > 0:
				_draw_card(r, {"suit": fi, "rank": top_rank}, false, false, false)

	# 3. Bottom Area: 8 Cascades
	var cas_y: float = float(L["cas_y"])
	for col in 8:
		var cx: float = _cas_x(L, col)
		var pile: Array = cascades[col]
		var is_drop_hi: bool = str(drop_target.get("zone", "")) == "cas" and int(drop_target.get("idx", -1)) == col
		var is_hint_dst: bool = hint_timer > 0.0 and str(hint_data.get("dst_zone", "")) == "cas" and int(hint_data.get("dst_idx", -1)) == col
		_draw_cascade_slot(Rect2(cx, cas_y, cw, ch), is_drop_hi and pile.is_empty(), is_hint_dst and pile.is_empty())

		var step: float = _cas_step(L, pile.size())
		for i in pile.size():
			if not dragging.is_empty() and str(dragging["zone"]) == "cas" and int(dragging["idx"]) == col and i >= int(dragging["card_idx"]):
				break
			if _is_card_in_flight("cas", col, i):
				continue
			var cr := Rect2(cx, cas_y + float(i) * step, cw, ch)
			var is_sel: bool = not selected.is_empty() and str(selected["zone"]) == "cas" and int(selected["idx"]) == col and i >= int(selected["card_idx"])
			var is_hint_src: bool = hint_timer > 0.0 and str(hint_data.get("src_zone", "")) == "cas" and int(hint_data.get("src_idx", -1)) == col and i >= int(hint_data.get("src_card_idx", 999))
			var is_last: bool = (i == pile.size() - 1)
			_draw_card(cr, pile[i], is_sel, false, is_hint_src or (is_hint_dst and is_last))
			if is_drop_hi and is_last:
				draw_style_box(_sb_slot_hi, cr.grow(2.0))

	# 4. Flying card animations
	for fc in flying_cards:
		var t_norm: float = clampf(float(fc["t"]) / maxf(0.001, float(fc["dur"])), 0.0, 1.0)
		var ease_t: float = 1.0 - pow(1.0 - t_norm, 3.0)
		var p0: Vector2 = fc["from"]
		var p1: Vector2 = fc["to"]
		var pos: Vector2 = p0.lerp(p1, ease_t)
		var arc_y: float = -sin(t_norm * PI) * 24.0
		_draw_card(Rect2(pos + Vector2(0.0, arc_y), Vector2(cw, ch)), fc["card"], false, true, false)

	# 5. Dragged ghost stack on top
	if not dragging.is_empty():
		var base: Vector2 = (dragging["pos"] as Vector2) - (dragging["offset"] as Vector2)
		var dcards: Array = dragging["cards"]
		var dstep: float = clampf(ch * 0.24, 22.0, 32.0)
		for i in dcards.size():
			_draw_card(Rect2(base + Vector2(0.0, float(i) * dstep), Vector2(cw, ch)), dcards[i], false, true, false)

	# 6. Victory waterfall trails & active bouncing cards
	if won:
		for tr in waterfall_trails:
			var tpos: Vector2 = tr["pos"]
			_draw_card(Rect2(tpos, Vector2(cw, ch)), tr, false, false, false)
		for wc in waterfall_active:
			var wpos: Vector2 = wc["pos"]
			_draw_card(Rect2(wpos, Vector2(cw, ch)), wc, false, true, false)

	# 7. Ice/aurora sparkles
	for pt in particles:
		var alpha: float = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		var col: Color = pt["col"]
		col.a = alpha
		var sz: float = float(pt["size"]) * (0.4 + 0.6 * alpha)
		draw_circle(pt["pos"], sz, col)

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 8. Top HUD bar & Footer
	_draw_hud(L)
	_draw_footer(L)

	# 9. Overlays (Title, Pause, Victory)
	if paused:
		_draw_pause_overlay(vp)
	elif won:
		_draw_victory_overlay(vp)
	elif show_title:
		_draw_title_overlay(vp)

func _draw_arctic_table(vp: Vector2, hud_h: float) -> void:
	# Multi-band vertical gradient for deep aurora teal-navy felt
	var bands: int = 16
	var bh: float = vp.y / float(bands)
	for i in bands:
		var t: float = float(i) / float(bands - 1)
		var col: Color = COL_BG_TOP.lerp(COL_BG_BOT, t)
		draw_rect(Rect2(0.0, float(i) * bh, vp.x, bh + 1.0), col)

	# Subtle drifting northern aurora bands behind top playfield
	for b in 2:
		var pts := PackedVector2Array()
		var base_y: float = hud_h + 44.0 + float(b) * 48.0
		var segs: int = 22
		for s in segs + 1:
			var u: float = float(s) / float(segs)
			var x: float = u * vp.x
			var wave: float = sin(u * 4.5 + anim_time * (0.38 + float(b) * 0.16) + float(b) * 2.1) * 24.0
			pts.append(Vector2(x, base_y + wave))
		var col_a: Color = Color(0.24, 0.90, 0.80, 0.045) if b == 0 else Color(0.28, 0.72, 1.0, 0.040)
		draw_polyline(pts, col_a, 34.0, true)

	# Soft table vignette edges
	draw_rect(Rect2(0.0, vp.y - 42.0, vp.x, 42.0), Color(0.012, 0.045, 0.075, 0.45))

func _draw_freecell_slot(r: Rect2, highlighted: bool, hinted: bool) -> void:
	if hinted:
		draw_style_box(_sb_slot_hint, r)
	elif highlighted:
		draw_style_box(_sb_slot_hi, r)
	else:
		draw_style_box(_sb_slot, r)
	var c: Vector2 = r.get_center()
	# Subtle snowflake/crown octagon accent inside empty free cell
	var rad: float = minf(r.size.x, r.size.y) * 0.18
	var ic := Color(0.55, 0.88, 1.0, 0.22)
	for k in 3:
		var ang: float = float(k) * PI / 3.0
		var d := Vector2(cos(ang), sin(ang)) * rad
		draw_line(c - d, c + d, ic, 1.4, true)
	_draw_centered(Vector2(c.x, r.position.y + r.size.y - 10.0), "FREE", clampi(int(r.size.x * 0.12), 9, 12), Color(0.56, 0.85, 0.96, 0.34))

func _draw_foundation_slot(r: Rect2, fi: int, highlighted: bool, hinted: bool) -> void:
	if hinted:
		draw_style_box(_sb_slot_hint, r)
	elif highlighted:
		draw_style_box(_sb_slot_hi, r)
	else:
		draw_style_box(_sb_slot, r)
	var suit_col: Color = Color(0.95, 0.38, 0.45, 0.36) if _is_red(fi) else Color(0.62, 0.88, 1.0, 0.36)
	var sym_sz: int = clampi(int(r.size.x * 0.42), 24, 48)
	_draw_centered(r.get_center() + Vector2(0.0, float(sym_sz) * 0.34), SUITS[fi], sym_sz, suit_col)

func _draw_cascade_slot(r: Rect2, highlighted: bool, hinted: bool) -> void:
	if hinted:
		draw_style_box(_sb_slot_hint, r)
	elif highlighted:
		draw_style_box(_sb_slot_hi, r)
	else:
		draw_rect(r, Color(0.020, 0.080, 0.125, 0.24))
		draw_rect(r, Color(0.45, 0.80, 0.94, 0.18), false, 1.2)

func _draw_pengy_emblem(r: Rect2) -> void:
	var c: Vector2 = Vector2(r.get_center().x, r.position.y + r.size.y * 0.40)
	var rad: float = minf(r.size.x * 0.40, r.size.y * 0.30)

	# Frosted medallion ring
	draw_circle(c, rad + 4.0, Color(0.03, 0.12, 0.19, 0.78))
	draw_arc(c, rad + 4.0, 0.0, TAU, 36, Color(0.45, 0.90, 1.0, 0.55), 1.8, true)

	# Minimalist procedural Pengy head & body
	var body_r: float = rad * 0.76
	draw_circle(c + Vector2(0.0, rad * 0.10), body_r, Color(0.09, 0.16, 0.24))
	draw_circle(c + Vector2(0.0, rad * 0.22), body_r * 0.64, Color(0.92, 0.97, 1.0))

	# Eyes tracking cursor or dragged card!
	var look_target: Vector2 = dragging["pos"] if not dragging.is_empty() else hover_pos
	var look_dir: Vector2 = (look_target - c).normalized() * (rad * 0.07)
	var eye_y: float = c.y - rad * 0.16
	var eye_dx: float = rad * 0.24
	for side in [-1.0, 1.0]:
		var ec := Vector2(c.x + side * eye_dx, eye_y)
		draw_circle(ec, rad * 0.16, Color.WHITE)
		draw_circle(ec + look_dir, rad * 0.08, Color(0.05, 0.09, 0.15))

	# Cute amber beak
	var beak := PackedVector2Array([
		Vector2(c.x - rad * 0.14, c.y + rad * 0.02),
		Vector2(c.x + rad * 0.14, c.y + rad * 0.02),
		Vector2(c.x, c.y + rad * 0.18),
	])
	draw_colored_polygon(beak, Color(1.0, 0.68, 0.18))

	# Supermove power badge underneath Pengy
	var sm: int = _max_supermove(false)
	var badge_y: float = r.position.y + r.size.y * 0.84
	_draw_centered(Vector2(c.x, badge_y), "STACK ×%d" % sm, clampi(int(r.size.x * 0.145), 10, 13), COL_MINT)
	_draw_centered(Vector2(c.x, badge_y + 15.0), "#%d" % deal_number, clampi(int(r.size.x * 0.125), 9, 12), Color(0.70, 0.88, 0.96, 0.78))

func _draw_card(r: Rect2, card: Dictionary, is_selected: bool, is_lifted: bool, is_hinted: bool) -> void:
	var sb: StyleBoxFlat = _sb_card
	if is_lifted:
		sb = _sb_card_drag
	elif is_hinted:
		sb = _sb_card_hint
	elif is_selected:
		sb = _sb_card_sel
	draw_style_box(sb, r)

	var suit: int = int(card["suit"])
	var rank: int = int(card["rank"])
	var col: Color = COL_RED if _is_red(suit) else COL_BLACK
	var rk: String = RANKS[rank]
	var st: String = SUITS[suit]

	# Subtle inner court-card frost frame for J, Q, K and Ace accent
	if rank >= 11:
		var inner := Rect2(r.position.x + r.size.x * 0.16, r.position.y + r.size.y * 0.24, r.size.x * 0.68, r.size.y * 0.54)
		var tint: Color = Color(0.95, 0.22, 0.30, 0.09) if _is_red(suit) else Color(0.14, 0.45, 0.68, 0.10)
		draw_rect(inner, tint)
		draw_rect(inner, Color(col.r, col.g, col.b, 0.24), false, 1.0)
	elif rank == 1:
		var inner_a := Rect2(r.position.x + r.size.x * 0.20, r.position.y + r.size.y * 0.26, r.size.x * 0.60, r.size.y * 0.50)
		draw_rect(inner_a, Color(0.32, 0.80, 0.96, 0.10))

	# Top-left bold rank + suit (always legible in tight cascades)
	var top_sz: int = clampi(int(r.size.x * 0.20), 14, 22)
	var pad_x: float = maxf(5.0, r.size.x * 0.075)
	var pad_y: float = float(top_sz) + maxf(2.0, r.size.y * 0.025)
	draw_string(_font, r.position + Vector2(pad_x, pad_y), rk, HORIZONTAL_ALIGNMENT_LEFT, -1, top_sz, col)
	var rk_w: float = _font.get_string_size(rk, HORIZONTAL_ALIGNMENT_LEFT, -1, top_sz).x
	draw_string(_font, r.position + Vector2(pad_x + rk_w + 2.0, pad_y), st, HORIZONTAL_ALIGNMENT_LEFT, -1, top_sz - 1, col)

	# Top-right subtle suit pip (extra fast cascade scanning)
	var mini_sz: int = clampi(int(r.size.x * 0.16), 11, 17)
	var mini_w: float = _font.get_string_size(st, HORIZONTAL_ALIGNMENT_LEFT, -1, mini_sz).x
	draw_string(_font, Vector2(r.position.x + r.size.x - mini_w - pad_x, r.position.y + float(mini_sz) + 4.0), st, HORIZONTAL_ALIGNMENT_LEFT, -1, mini_sz, Color(col.r, col.g, col.b, 0.72))

	# Large crisp center emblem
	var center_sz: int = clampi(int(r.size.x * 0.44), 26, 52)
	var center_pos: Vector2 = r.get_center() + Vector2(0.0, float(center_sz) * 0.36)
	if rank >= 11:
		# Court letter + suit badge
		var court_sz: int = clampi(int(r.size.x * 0.34), 22, 40)
		_draw_centered(r.get_center() + Vector2(0.0, float(court_sz) * 0.12), rk, court_sz, col)
		_draw_centered(r.get_center() + Vector2(0.0, float(court_sz) * 0.74), st, clampi(int(r.size.x * 0.22), 14, 24), col)
	else:
		_draw_centered(center_pos, st, center_sz, col)

	# Bottom-right corner rank + suit
	var bot_txt: String = "%s%s" % [rk, st]
	var bot_sz: int = clampi(int(r.size.x * 0.155), 11, 16)
	var bot_w: float = _font.get_string_size(bot_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, bot_sz).x
	draw_string(_font, Vector2(r.position.x + r.size.x - bot_w - pad_x, r.position.y + r.size.y - 6.0), bot_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, bot_sz, Color(col.r, col.g, col.b, 0.78))

func _draw_hud(L: Dictionary) -> void:
	var vp: Vector2 = L["vp"]
	var hud_h: float = float(L["hud_h"])
	draw_rect(Rect2(0.0, 0.0, vp.x, hud_h), COL_HUD_BG)
	draw_line(Vector2(0.0, hud_h), Vector2(vp.x, hud_h), Color(0.42, 0.84, 0.98, 0.30), 1.5)

	var mins: int = int(elapsed_time) / 60
	var secs: int = int(elapsed_time) % 60
	var time_s: String = "%02d:%02d" % [mins, secs]

	var x: float = 14.0
	draw_string(_font, Vector2(x, 30.0), "POLAR FREECELL", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, COL_ICE)
	x += 136.0
	var info_s: String = "Deal #%d  ·  Moves %d  ·  %s  ·  Wins %d" % [deal_number, moves, time_s, wins]
	draw_string(_font, Vector2(x, 30.0), info_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.88, 0.96, 1.0))

	# Interactive HUD pill buttons
	for bid in _hud_buttons.keys():
		var binfo: Dictionary = _hud_buttons[bid]
		var brect: Rect2 = binfo["rect"]
		var lbl: String = str(binfo["label"])
		var id_s: String = str(bid)
		var sb: StyleBoxFlat = _sb_btn
		if hovered_btn == id_s:
			sb = _sb_btn_hover
		elif id_s == "auto" and auto_foundation_enabled:
			sb = _sb_btn_on
		draw_style_box(sb, brect)
		var tcol: Color = Color.WHITE if hovered_btn == id_s else Color(0.86, 0.96, 1.0)
		if id_s == "undo" and undo_stack.is_empty():
			tcol = Color(0.55, 0.68, 0.76, 0.55)
		_draw_centered(Vector2(brect.get_center().x, brect.position.y + 19.0), lbl, 12, tcol)

func _draw_footer(L: Dictionary) -> void:
	var vp: Vector2 = L["vp"]
	var y: float = vp.y - 11.0
	if status_timer > 0.0:
		var alpha: float = clampf(status_timer / 0.4, 0.0, 1.0)
		var col: Color = status_color
		col.a = alpha
		_draw_centered(Vector2(vp.x * 0.5, y), status_text, 14, col)
	else:
		var hints: String = "Drag or Click to Move  ·  Double / Right-Click: Quick Send  ·  P: Pause  ·  F11: Fullscreen  ·  G: Remix"
		_draw_centered(Vector2(vp.x * 0.5, y), hints, 12, Color(0.68, 0.86, 0.96, 0.68))

func _draw_title_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.012, 0.045, 0.080, 0.52))
	var panel := Rect2(vp.x * 0.5 - 245.0, vp.y * 0.32, 490.0, 218.0)
	draw_style_box(_sb_panel, panel)
	var cx: float = vp.x * 0.5
	_draw_centered(Vector2(cx, panel.position.y + 46.0), "POLAR FREECELL", 30, Color.WHITE)
	_draw_centered(Vector2(cx, panel.position.y + 76.0), "Open-Information Arctic Solitaire  ·  Deal #%d" % deal_number, 14, COL_ICE)
	_draw_centered(Vector2(cx, panel.position.y + 114.0), "Build all 4 suit foundations from Ace to King.", 14, Color(0.88, 0.96, 1.0))
	_draw_centered(Vector2(cx, panel.position.y + 136.0), "Drag stacks with automatic Supermoves, or Right-Click to quick-send.", 13, Color(0.76, 0.90, 0.98))
	var pulse: float = 0.72 + 0.28 * sin(anim_time * 3.8)
	_draw_centered(Vector2(cx, panel.position.y + 184.0), "Click anywhere or press SPACE to Play", 16, Color(COL_MINT.r, COL_MINT.g, COL_MINT.b, pulse))

func _draw_pause_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.015, 0.055, 0.095, 0.84))
	var panel := Rect2(vp.x * 0.5 - 190.0, vp.y * 0.38, 380.0, 126.0)
	draw_style_box(_sb_panel, panel)
	var cx: float = vp.x * 0.5
	_draw_centered(Vector2(cx, panel.position.y + 50.0), "PAUSED", 28, COL_ICE)
	_draw_centered(Vector2(cx, panel.position.y + 88.0), "Click or press P to Resume", 15, Color(0.86, 0.96, 1.0))

func _draw_victory_overlay(vp: Vector2) -> void:
	var panel := Rect2(vp.x * 0.5 - 235.0, vp.y * 0.28, 470.0, 152.0)
	draw_style_box(_sb_panel, panel)
	var cx: float = vp.x * 0.5
	var mins: int = int(elapsed_time) / 60
	var secs: int = int(elapsed_time) % 60
	_draw_centered(Vector2(cx, panel.position.y + 48.0), "POLAR VICTORY!", 30, COL_GOLD)
	_draw_centered(Vector2(cx, panel.position.y + 84.0), "Deal #%d  ·  %d Moves  ·  %02d:%02d  ·  Wins: %d" % [deal_number, moves, mins, secs, wins], 14, Color.WHITE)
	var pulse: float = 0.75 + 0.25 * sin(anim_time * 4.2)
	_draw_centered(Vector2(cx, panel.position.y + 124.0), "Click or press SPACE / N for a New Deal", 15, Color(COL_MINT.r, COL_MINT.g, COL_MINT.b, pulse))

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var w: float = _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
	draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
