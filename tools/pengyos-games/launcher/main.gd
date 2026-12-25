extends Node2D
## Pengy Games Hub — Browse, launch, or remix all 14 PengyOS Godot games + Godot 4.8 Editor.

const Shell := preload("res://pengy_shell.gd")

const GAMES := [
	{"slug": "floe", "title": "Flappy Pengy", "sub": "Aurora parallax arcade flapper", "col": Color(0.24, 0.84, 0.94)},
	{"slug": "blocks", "title": "Glacier Blocks", "sub": "7-bag SRS falling blocks + Hold", "col": Color(0.42, 0.62, 0.98)},
	{"slug": "merge", "title": "Icefloe 2048", "sub": "Sliding ice tiles + Undo", "col": Color(0.24, 0.84, 0.64)},
	{"slug": "invaders", "title": "Thaw Invaders", "sub": "Shields, UFOs & power-ups", "col": Color(0.98, 0.44, 0.36)},
	{"slug": "lander", "title": "Ice Lander", "sub": "Moon, Europa & Asteroid lander", "col": Color(0.98, 0.76, 0.26)},
	{"slug": "pong", "title": "Penguin Pong", "sub": "1P AI or 2P local neon hockey", "col": Color(0.68, 0.46, 0.98)},
	{"slug": "rogue", "title": "Ice Rogue", "sub": "10-floor roguelike, potions & traps", "col": Color(0.94, 0.38, 0.68)},
	{"slug": "solitaire", "title": "Frostbite Solitaire", "sub": "Klondike Draw 1/3 + drag", "col": Color(0.32, 0.78, 0.86)},
	{"slug": "raid", "title": "Glacier Raid", "sub": "Arctic canyon flight & fuel depots", "col": Color(0.28, 0.78, 0.98)},
	{"slug": "race", "title": "Polar Position", "sub": "Pseudo-3D snow grand prix racer", "col": Color(0.98, 0.46, 0.26)},
	{"slug": "hopper", "title": "Frost Hopper", "sub": "Dodge fat seals & orcas to igloos", "col": Color(0.36, 0.92, 0.66)},
	{"slug": "revenge", "title": "Pengy's Revenge", "sub": "Neutral zone & Zorlon Ice Cannon", "col": Color(0.84, 0.48, 1.0)},
	{"slug": "command", "title": "Igloo Command", "sub": "Defend 6 igloos with cryo-silos", "col": Color(1.0, 0.78, 0.28)},
	{"slug": "breaker", "title": "Glacier Breaker", "sub": "Arkanoid bricks, lasers & multiball", "col": Color(0.32, 0.92, 1.0)},
]

var selected: int = 0
var hover_idx: int = -1
var notice: String = ""
var _font: Font

func _ready() -> void:
	Shell.apply_default_window_size()
	_font = ThemeDB.fallback_font
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Pengy Games")
	if Shell.is_smoke_mode():
		print("SMOKE_OK launcher games=%d" % GAMES.size())
		get_tree().quit(0)

func _launch(slug: String, remix: bool = false) -> void:
	if remix:
		var dst := Shell.remix_in_godot(slug)
		notice = "Opened %s in Godot Editor (%s)" % [slug, dst]
		return
	var exe := "/usr/bin/pengy-%s" % slug
	if FileAccess.file_exists(exe):
		OS.create_process(exe, [])
	else:
		var godot := OS.get_executable_path()
		var base := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
		OS.create_process(godot, ["--rendering-driver", "opengl3", "--path", base.path_join(slug)])
	notice = "Launched %s" % slug

func _open_godot_editor() -> void:
	var godot := OS.get_executable_path()
	if godot.is_empty(): godot = "godot"
	OS.create_process(godot, ["--project-manager"])
	notice = "Opened Godot Engine Project Manager"

func _card_rect(idx: int) -> Rect2:
	var vp := get_viewport_rect().size
	var cols := 4
	var rows := ceili(float(GAMES.size()) / float(cols))
	var pad := 14.0
	var top := 102.0
	var cw := (vp.x - pad * (cols + 1)) / float(cols)
	var ch := (vp.y - top - pad * (rows + 1) - 24.0) / float(rows)
	var r := idx / cols
	var c := idx % cols
	return Rect2(pad + c * (cw + pad), top + r * (ch + pad), cw, ch)

func _editor_btn_rect() -> Rect2:
	var vp := get_viewport_rect().size
	return Rect2(vp.x - 246.0, 26.0, 228.0, 44.0)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_RIGHT, KEY_D: selected = (selected + 1) % GAMES.size()
			KEY_LEFT, KEY_A: selected = (selected + GAMES.size() - 1) % GAMES.size()
			KEY_DOWN, KEY_S: selected = (selected + 4) % GAMES.size()
			KEY_UP, KEY_W: selected = (selected + GAMES.size() - 4) % GAMES.size()
			KEY_ENTER, KEY_SPACE: _launch(GAMES[selected]["slug"], false)
			KEY_G: _launch(GAMES[selected]["slug"], true)
			KEY_E: _open_godot_editor()
	elif event is InputEventMouseMotion:
		hover_idx = -1
		for i in GAMES.size():
			if _card_rect(i).has_point(event.position):
				hover_idx = i; selected = i; break
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _editor_btn_rect().has_point(event.position):
			_open_godot_editor(); return
		for i in GAMES.size():
			var cr := _card_rect(i)
			if cr.has_point(event.position):
				var remix_r := Rect2(cr.position.x + 12.0, cr.end.y - 38.0, cr.size.x - 24.0, 26.0)
				if remix_r.has_point(event.position):
					_launch(GAMES[i]["slug"], true)
				else:
					_launch(GAMES[i]["slug"], false)
				return
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_DPAD_RIGHT: selected = (selected + 1) % GAMES.size()
			JOY_BUTTON_DPAD_LEFT: selected = (selected + GAMES.size() - 1) % GAMES.size()
			JOY_BUTTON_DPAD_DOWN: selected = (selected + 4) % GAMES.size()
			JOY_BUTTON_DPAD_UP: selected = (selected + GAMES.size() - 4) % GAMES.size()
			JOY_BUTTON_A: _launch(GAMES[selected]["slug"], false)
			JOY_BUTTON_Y: _launch(GAMES[selected]["slug"], true)

func _process(_delta: float) -> void:
	queue_redraw()

func _draw() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.03, 0.06, 0.125))
	draw_string(_font, Vector2(20, 48), "PENGY GAMES", HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Color.WHITE)
	draw_string(_font, Vector2(20, 74), "Powered by Godot 4.8 · Click a game to play, or Remix in Godot to mod it live", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.72, 0.88, 0.98))

	var eb := _editor_btn_rect()
	draw_rect(eb, Color(0.20, 0.56, 0.86))
	draw_rect(eb, Color(0.55, 0.90, 1.0), false, 1.8)
	draw_string(_font, eb.position + Vector2(18, 28), "Open Godot Editor [E]", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE)

	for i in GAMES.size():
		var g: Dictionary = GAMES[i]
		var r := _card_rect(i)
		var is_sel := (i == selected)
		draw_rect(r, Color(0.06, 0.12, 0.22) if not is_sel else Color(0.09, 0.18, 0.30))
		draw_rect(r, g["col"] if is_sel else Color(g["col"].r, g["col"].g, g["col"].b, 0.45), false, 2.5 if is_sel else 1.5)
		draw_rect(Rect2(r.position, Vector2(r.size.x, 6.0)), g["col"])
		draw_string(_font, r.position + Vector2(12, 34), g["title"], HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color.WHITE)
		draw_string(_font, r.position + Vector2(12, 56), g["sub"], HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 24.0, 12, Color(0.78, 0.90, 0.98, 0.88))
		var rr := Rect2(r.position.x + 12.0, r.end.y - 34.0, r.size.x - 24.0, 24.0)
		draw_rect(rr, Color(0.12, 0.24, 0.36))
		draw_rect(rr, Color(0.45, 0.80, 0.96, 0.5), false, 1.0)
		draw_string(_font, rr.position + Vector2(10, 17), "Remix in Godot [G]", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.86, 0.96, 1.0))

	if not notice.is_empty():
		draw_string(_font, Vector2(20, vp.y - 12), notice, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.55, 0.96, 0.78))
