extends Node2D
## Frostbite Solitaire — Klondike Solitaire (Godot 4.8).
## Click or Drag cards, Double-Click auto-foundation, Z: Undo, D: Draw 1/3, H: Hint, A: Auto-complete, R: New Deal.

const SfxScript := preload("res://sfx.gd")
const Shell := preload("res://pengy_shell.gd")

const SLUG := "solitaire"
const SUITS := ["♠", "♥", "♣", "♦"]
const RANKS := ["", "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]

var sfx: Node
var draw_count: int = 3
var stock: Array[Dictionary] = []
var waste: Array[Dictionary] = []
var foundations: Array = [[], [], [], []]
var tableau: Array = [[], [], [], [], [], [], []]

var moves: int = 0
var score: int = 0
var best_wins: int = 0
var won: bool = false
var auto_completing: bool = false
var auto_cd: float = 0.0

var undo_stack: Array[Dictionary] = []
var dragging: Dictionary = {} # {src, idx, cards, offset, pos}
var last_click_t: float = 0.0
var last_click_key: String = ""
var hint_text: String = ""
var hint_timer: float = 0.0
var bounce_cards: Array[Dictionary] = []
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
	best_wins = Shell.load_best(SLUG, 0)
	_new_deal()
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _run_smoke_test() -> void:
	_draw_stock()
	_undo()
	var total := stock.size() + waste.size()
	for p in tableau: total += p.size()
	for f in foundations: total += f.size()
	assert(total == 52, "deck must preserve 52 cards")
	print("SMOKE_OK solitaire cards=%d draw=%d" % [total, draw_count])
	get_tree().quit(0)

func _is_red(suit: int) -> bool:
	return suit == 1 or suit == 3

func _new_deal() -> void:
	stock.clear(); waste.clear(); undo_stack.clear(); dragging.clear(); bounce_cards.clear()
	foundations = [[], [], [], []]
	tableau = [[], [], [], [], [], [], []]
	moves = 0; score = 0; won = false; auto_completing = false

	var deck: Array[Dictionary] = []
	for s in 4:
		for r in range(1, 14):
			deck.append({"suit": s, "rank": r, "up": false})
	for i in range(deck.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp := deck[i]; deck[i] = deck[j]; deck[j] = tmp

	for col in 7:
		for k in range(col + 1):
			var c: Dictionary = deck.pop_back()
			c["up"] = (k == col)
			tableau[col].append(c)
	while not deck.is_empty():
		stock.append(deck.pop_back())

func _push_undo() -> void:
	var snap := {
		"stock": stock.duplicate(true),
		"waste": waste.duplicate(true),
		"foundations": foundations.duplicate(true),
		"tableau": tableau.duplicate(true),
		"moves": moves,
		"score": score,
	}
	undo_stack.append(snap)
	if undo_stack.size() > 60:
		undo_stack.remove_at(0)

func _undo() -> void:
	if undo_stack.is_empty() or won:
		return
	var s: Dictionary = undo_stack.pop_back()
	stock = s["stock"]; waste = s["waste"]; foundations = s["foundations"]; tableau = s["tableau"]
	moves = s["moves"]; score = s["score"]
	sfx.play_click(0.85)

func _draw_stock() -> void:
	if won: return
	_push_undo()
	if stock.is_empty():
		if waste.is_empty(): return
		while not waste.is_empty():
			var c: Dictionary = waste.pop_back()
			c["up"] = false
			stock.append(c)
		score = maxi(0, score - 20)
	else:
		for _i in mini(draw_count, stock.size()):
			var c: Dictionary = stock.pop_back()
			c["up"] = true
			waste.append(c)
	moves += 1
	sfx.play_card()

func _can_foundation(card: Dictionary, fi: int) -> bool:
	var pile: Array = foundations[fi]
	if pile.is_empty():
		return card["rank"] == 1
	var top: Dictionary = pile[pile.size() - 1]
	return top["suit"] == card["suit"] and card["rank"] == top["rank"] + 1

func _can_tableau(card: Dictionary, col: int) -> bool:
	var pile: Array = tableau[col]
	if pile.is_empty():
		return card["rank"] == 13
	var top: Dictionary = pile[pile.size() - 1]
	return top["up"] and _is_red(top["suit"]) != _is_red(card["suit"]) and card["rank"] == top["rank"] - 1

func _try_auto_foundation(src: String, src_idx: int) -> bool:
	var card: Dictionary
	if src == "waste":
		if waste.is_empty(): return false
		card = waste[waste.size() - 1]
	elif src == "tab":
		var pile: Array = tableau[src_idx]
		if pile.is_empty(): return false
		card = pile[pile.size() - 1]
	else:
		return false
	for fi in 4:
		if _can_foundation(card, fi):
			_push_undo()
			if src == "waste": waste.pop_back()
			else:
				tableau[src_idx].pop_back()
				_flip_top(src_idx)
			foundations[fi].append(card)
			moves += 1
			score += 15
			sfx.play_score(1.0 + float(card["rank"]) * 0.03)
			_check_win()
			return true
	return false

func _flip_top(col: int) -> void:
	var pile: Array = tableau[col]
	if not pile.is_empty() and not pile[pile.size() - 1]["up"]:
		pile[pile.size() - 1]["up"] = true
		score += 5

func _all_revealed() -> bool:
	if not stock.is_empty() or not waste.is_empty():
		return false
	for col in 7:
		for c in tableau[col]:
			if not c["up"]:
				return false
	return true

func _check_win() -> void:
	var cnt := 0
	for f in foundations: cnt += f.size()
	if cnt == 52 and not won:
		won = true
		auto_completing = false
		best_wins += 1
		Shell.save_best(SLUG, best_wins)
		sfx.play_win()
		var vp := get_viewport_rect().size
		for fi in 4:
			bounce_cards.append({
				"pos": Vector2(vp.x * 0.55 + fi * 95.0, 96.0),
				"vel": Vector2(_rng.randf_range(-240, 240), _rng.randf_range(-260, -80)),
				"suit": fi, "rank": 13,
			})

func _show_hint() -> void:
	if not waste.is_empty():
		var w := waste[waste.size() - 1]
		for fi in 4:
			if _can_foundation(w, fi):
				hint_text = "Move %s%s from Waste to Foundation" % [RANKS[w["rank"]], SUITS[w["suit"]]]
				hint_timer = 3.0; return
		for col in 7:
			if _can_tableau(w, col):
				hint_text = "Move %s%s from Waste to Column %d" % [RANKS[w["rank"]], SUITS[w["suit"]], col + 1]
				hint_timer = 3.0; return
	for col in 7:
		var pile: Array = tableau[col]
		if pile.is_empty(): continue
		var top: Dictionary = pile[pile.size() - 1]
		for fi in 4:
			if _can_foundation(top, fi):
				hint_text = "Move %s%s to Foundation" % [RANKS[top["rank"]], SUITS[top["suit"]]]
				hint_timer = 3.0; return
		for i in pile.size():
			if not pile[i]["up"]: continue
			for dst in 7:
				if dst == col: continue
				if _can_tableau(pile[i], dst) and not (i == 0 and pile[i]["rank"] == 13 and tableau[dst].is_empty()):
					hint_text = "Move %s%s from Col %d to Col %d" % [RANKS[pile[i]["rank"]], SUITS[pile[i]["suit"]], col + 1, dst + 1]
					hint_timer = 3.0; return
	hint_text = "Draw from Stock (or press Z to Undo)"
	hint_timer = 3.0

func _layout() -> Dictionary:
	var vp := get_viewport_rect().size
	var cw := clampf((vp.x - 104.0) / 7.6, 72.0, 118.0)
	var ch := cw * 1.40
	var gap := (vp.x - cw * 7.0) / 8.0
	var top_y := 58.0
	var tab_y := top_y + ch + 26.0
	return {"cw": cw, "ch": ch, "gap": gap, "top_y": top_y, "tab_y": tab_y}

func _col_x(L: Dictionary, col: int) -> float:
	return L["gap"] + float(col) * (L["cw"] + L["gap"])

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_Z, KEY_U, KEY_BACKSPACE: _undo()
			KEY_D: draw_count = 1 if draw_count == 3 else 3; _new_deal()
			KEY_H: _show_hint()
			KEY_A:
				if _all_revealed() and not won: auto_completing = true
			KEY_SPACE:
				if won: _new_deal()
				else: _draw_stock()
			KEY_R, KEY_F2: _new_deal()
			KEY_M: sfx.muted = not sfx.muted
			KEY_F11: Shell.toggle_fullscreen()
			KEY_G: remix_notice = "Opened remix in Godot: %s" % Shell.remix_in_godot(SLUG); remix_timer = 4.0
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var L := _layout()
		if event.pressed:
			if won:
				_new_deal(); return
			_handle_mouse_down(event.position, L)
		elif not dragging.is_empty():
			_handle_mouse_up(event.position, L)
	elif event is InputEventMouseMotion and not dragging.is_empty():
		dragging["pos"] = event.position

func _handle_mouse_down(mp: Vector2, L: Dictionary) -> void:
	var cw: float = L["cw"]; var ch: float = L["ch"]; var top_y: float = L["top_y"]; var tab_y: float = L["tab_y"]
	# Stock click
	if Rect2(_col_x(L, 0), top_y, cw, ch).has_point(mp):
		_draw_stock(); return

	var now := Time.get_ticks_msec() / 1000.0

	# Waste top card
	if not waste.is_empty():
		var wx := _col_x(L, 1) + float(mini(2, waste.size() - 1)) * 18.0
		var wr := Rect2(wx, top_y, cw, ch)
		if wr.has_point(mp):
			if last_click_key == "waste" and now - last_click_t < 0.35:
				if _try_auto_foundation("waste", 0):
					last_click_key = ""; return
			last_click_key = "waste"; last_click_t = now
			dragging = {"src": "waste", "col": 0, "idx": waste.size() - 1, "cards": [waste[waste.size() - 1]], "offset": mp - wr.position, "pos": mp}
			return

	# Tableau stacks (scan top-down from bottommost card)
	for col in 7:
		var pile: Array = tableau[col]
		var cx := _col_x(L, col)
		for i in range(pile.size() - 1, -1, -1):
			if not pile[i]["up"]: continue
			var cy := tab_y + _card_y_offset(pile, i)
			var h := ch if i == pile.size() - 1 else 28.0
			var cr := Rect2(cx, cy, cw, h)
			if cr.has_point(mp):
				var key := "tab_%d_%d" % [col, i]
				if i == pile.size() - 1 and last_click_key == key and now - last_click_t < 0.35:
					if _try_auto_foundation("tab", col):
						last_click_key = ""; return
				last_click_key = key; last_click_t = now
				dragging = {"src": "tab", "col": col, "idx": i, "cards": pile.slice(i), "offset": mp - Vector2(cx, cy), "pos": mp}
				return

func _handle_mouse_up(mp: Vector2, L: Dictionary) -> void:
	var cw: float = L["cw"]; var ch: float = L["ch"]; var top_y: float = L["top_y"]; var tab_y: float = L["tab_y"]
	var cards: Array = dragging["cards"]
	var src: String = dragging["src"]
	var src_col: int = dragging["col"]
	var src_idx: int = dragging["idx"]
	var dropped := false

	# Drop onto foundation (single card only)
	if cards.size() == 1:
		for fi in 4:
			if Rect2(_col_x(L, 3 + fi), top_y, cw, ch).grow(12.0).has_point(mp) and _can_foundation(cards[0], fi):
				_push_undo()
				if src == "waste": waste.pop_back()
				else:
					tableau[src_col].pop_back()
					_flip_top(src_col)
				foundations[fi].append(cards[0])
				moves += 1; score += 15
				sfx.play_score(1.0 + float(cards[0]["rank"]) * 0.03)
				dropped = true
				break

	# Drop onto tableau column
	if not dropped:
		for col in 7:
			if src == "tab" and col == src_col: continue
			var cx := _col_x(L, col)
			var pile: Array = tableau[col]
			var target_y := tab_y + (_card_y_offset(pile, pile.size() - 1) if not pile.is_empty() else 0.0)
			if Rect2(cx, target_y, cw, ch + 40.0).grow(10.0).has_point(mp) and _can_tableau(cards[0], col):
				_push_undo()
				if src == "waste": waste.pop_back()
				else:
					tableau[src_col] = tableau[src_col].slice(0, src_idx)
					_flip_top(src_col)
				for c in cards:
					tableau[col].append(c)
				moves += 1; score += 5
				sfx.play_card()
				dropped = true
				break

	dragging.clear()
	if dropped:
		_check_win()
		if _all_revealed() and not won:
			auto_completing = true

func _card_y_offset(pile: Array, idx: int) -> float:
	var y := 0.0
	for i in idx:
		y += 26.0 if pile[i]["up"] else 13.0
	return y

func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	if hint_timer > 0.0: hint_timer = maxf(0.0, hint_timer - dt)
	if remix_timer > 0.0: remix_timer = maxf(0.0, remix_timer - dt)

	if auto_completing and not won:
		auto_cd -= dt
		if auto_cd <= 0.0:
			auto_cd = 0.08
			var moved := false
			for col in 7:
				if _try_auto_foundation("tab", col):
					moved = true; break
			if not moved:
				auto_completing = false

	var vp := get_viewport_rect().size
	for bc in bounce_cards:
		bc["vel"].y += 680.0 * dt
		bc["pos"] += bc["vel"] * dt
		if bc["pos"].y > vp.y - 90.0:
			bc["pos"].y = vp.y - 90.0
			bc["vel"].y = -absf(bc["vel"].y) * 0.78
		if bc["pos"].x < 20.0 or bc["pos"].x > vp.x - 100.0:
			bc["vel"].x = -bc["vel"].x
	queue_redraw()

func _draw() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.045, 0.145, 0.215))
	var L := _layout()
	var cw: float = L["cw"]; var ch: float = L["ch"]; var top_y: float = L["top_y"]; var tab_y: float = L["tab_y"]

	# Top bar
	draw_string(_font, Vector2(L["gap"], 30.0), "FROSTBITE SOLITAIRE   SCORE %d   MOVES %d   WINS %d   DRAW-%d [D]" % [score, moves, best_wins, draw_count], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE)
	draw_string(_font, Vector2(vp.x - 360.0, 30.0), "Z: Undo · H: Hint · R: Deal · G: Remix", HORIZONTAL_ALIGNMENT_RIGHT, 344.0, 13, Color(0.75, 0.90, 0.98, 0.85))

	# Stock
	var sr := Rect2(_col_x(L, 0), top_y, cw, ch)
	if stock.is_empty():
		_draw_slot(sr, "↻")
	else:
		_draw_card_back(sr)
		draw_string(_font, sr.position + Vector2(cw * 0.36, ch * 0.56), str(stock.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.85, 0.96, 1.0, 0.9))

	# Waste (fan up to 3)
	var start_w := maxi(0, waste.size() - 3)
	for i in range(start_w, waste.size()):
		if not dragging.is_empty() and dragging["src"] == "waste" and i == waste.size() - 1:
			continue
		var wx := _col_x(L, 1) + float(i - start_w) * 18.0
		_draw_card(Rect2(wx, top_y, cw, ch), waste[i])

	# Foundations
	for fi in 4:
		var fr := Rect2(_col_x(L, 3 + fi), top_y, cw, ch)
		if foundations[fi].is_empty():
			_draw_slot(fr, SUITS[fi])
		else:
			_draw_card(fr, foundations[fi][foundations[fi].size() - 1])

	# Tableau
	for col in 7:
		var cx := _col_x(L, col)
		var pile: Array = tableau[col]
		if pile.is_empty():
			_draw_slot(Rect2(cx, tab_y, cw, ch), "K")
		for i in pile.size():
			if not dragging.is_empty() and dragging["src"] == "tab" and dragging["col"] == col and i >= dragging["idx"]:
				break
			var cr := Rect2(cx, tab_y + _card_y_offset(pile, i), cw, ch)
			if pile[i]["up"]: _draw_card(cr, pile[i])
			else: _draw_card_back(cr)

	# Dragging stack on top
	if not dragging.is_empty():
		var base: Vector2 = dragging["pos"] - dragging["offset"]
		var cards: Array = dragging["cards"]
		for i in cards.size():
			_draw_card(Rect2(base + Vector2(0, float(i) * 26.0), Vector2(cw, ch)), cards[i])

	for bc in bounce_cards:
		_draw_card(Rect2(bc["pos"], Vector2(cw, ch)), {"suit": bc["suit"], "rank": bc["rank"], "up": true})

	if hint_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 26.0), hint_text, 15, Color(0.65, 1.0, 0.85))
	elif remix_timer > 0.0:
		_draw_centered(Vector2(vp.x * 0.5, vp.y - 26.0), remix_notice, 13, Color(0.55, 0.96, 0.78))

	if won:
		draw_rect(Rect2(vp.x * 0.5 - 230, vp.y * 0.36, 460, 118), Color(0.04, 0.10, 0.19, 0.92))
		draw_rect(Rect2(vp.x * 0.5 - 230, vp.y * 0.36, 460, 118), Color(0.45, 0.92, 1.0), false, 2.0)
		_draw_centered(Vector2(vp.x * 0.5, vp.y * 0.36 + 42), "YOU WON!", 28, Color.WHITE)
		_draw_centered(Vector2(vp.x * 0.5, vp.y * 0.36 + 76), "Score %d · Moves %d · Click or Space for new deal" % [score, moves], 14, Color(0.84, 0.96, 1.0))

func _draw_slot(r: Rect2, label: String) -> void:
	draw_rect(r, Color(0.03, 0.10, 0.16, 0.6))
	draw_rect(r, Color(0.45, 0.78, 0.92, 0.38), false, 1.8)
	_draw_centered(r.get_center() + Vector2(0, 8), label, 24, Color(0.55, 0.82, 0.94, 0.45))

func _draw_card_back(r: Rect2) -> void:
	draw_rect(Rect2(r.position + Vector2(3, 3), r.size), Color(0, 0, 0, 0.28))
	draw_rect(r, Color(0.88, 0.95, 0.99))
	draw_rect(r.grow(-5.0), Color(0.14, 0.36, 0.58))
	draw_rect(r.grow(-9.0), Color(0.35, 0.72, 0.92, 0.45), false, 1.5)

func _draw_card(r: Rect2, card: Dictionary) -> void:
	draw_rect(Rect2(r.position + Vector2(3, 3), r.size), Color(0, 0, 0, 0.30))
	draw_rect(r, Color(0.97, 0.99, 1.0))
	draw_rect(r, Color(0.55, 0.70, 0.82), false, 1.2)
	var col := Color(0.84, 0.16, 0.22) if _is_red(card["suit"]) else Color(0.09, 0.14, 0.22)
	var rk: String = RANKS[card["rank"]]
	var st: String = SUITS[card["suit"]]
	draw_string(_font, r.position + Vector2(7, 20), "%s%s" % [rk, st], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, col)
	_draw_centered(r.get_center() + Vector2(0, 14), st, int(r.size.x * 0.42), col)

func _draw_centered(pos_c: Vector2, txt: String, sz: int, col: Color) -> void:
	var w := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
	draw_string(_font, Vector2(pos_c.x - w * 0.5, pos_c.y), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
