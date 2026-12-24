extends RefCounted
## Shared PengyOS game utilities: high score storage, smoke-test flag detection,
## and one-click "Remix in Godot" (copies read-only /usr/share/pengyos-games/<slug>
## into ~/Games/<slug> and opens it in the Godot Editor).

static func is_smoke_mode() -> bool:
	return "--smoke" in OS.get_cmdline_user_args() or "--smoke" in OS.get_cmdline_args()

static func load_best(slug: String, default_val: int = 0) -> int:
	var cfg := ConfigFile.new()
	if cfg.load("user://best_%s.cfg" % slug) == OK:
		return int(cfg.get_value("scores", "best", default_val))
	return default_val

static func save_best(slug: String, value: int) -> void:
	var prev := load_best(slug, 0)
	if value <= prev:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("scores", "best", value)
	cfg.save("user://best_%s.cfg" % slug)

static func remix_in_godot(slug: String) -> String:
	var home := OS.get_environment("HOME")
	if home.is_empty():
		return "HOME not set"
	var src := "/usr/share/pengyos-games/%s" % slug
	if not DirAccess.dir_exists_absolute(src):
		src = ProjectSettings.globalize_path("res://").trim_suffix("/")
	var dst := "%s/Games/%s" % [home, slug]
	if not DirAccess.dir_exists_absolute(dst):
		DirAccess.make_dir_recursive_absolute(dst)
		_copy_dir(src, dst)
	var godot := OS.get_executable_path()
	if godot.is_empty():
		godot = "godot"
	OS.create_process(godot, ["--editor", "--path", dst])
	return dst

static func _copy_dir(src: String, dst: String) -> void:
	var d := DirAccess.open(src)
	if d == null:
		return
	d.list_dir_begin()
	var name := d.get_next()
	while not name.is_empty():
		if name != "." and name != ".." and name != ".godot":
			var s := src.path_join(name)
			var t := dst.path_join(name)
			if d.current_is_dir():
				DirAccess.make_dir_recursive_absolute(t)
				_copy_dir(s, t)
			else:
				var bytes := FileAccess.get_file_as_bytes(s)
				var f := FileAccess.open(t, FileAccess.WRITE)
				if f != null:
					f.store_buffer(bytes)
		name = d.get_next()
	d.list_dir_end()

static func apply_default_window_size() -> void:
	if is_smoke_mode() or DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)

static func toggle_fullscreen() -> void:
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
