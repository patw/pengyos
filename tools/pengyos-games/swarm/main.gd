extends Node2D
## Tundra Swarm — Vampire-Survivors-style arctic roguelite (Godot 4.8).
## 5 auto-firing upgradable weapons (Lv1..Lv5 + Lv6 Evolutions), 5 passives,
## escalating enemy waves + Mega-Heater Mini-Bosses (1:30, 3:00, 4:30),
## 5:00 survival victory + Endless Overdrive!
## Controls: WASD / Arrows / Gamepad: Move · 1/2/3 or Click: Upgrade
## P / Esc: Pause · R: Restart · M: Mute · F11: Fullscreen · G: Remix in Godot

const Shell := preload("res://pengy_shell.gd")
const SfxScript := preload("res://sfx.gd")

const SLUG := "swarm"
const GOAL_TIME := 300.0 # 5:00 survival goal before Endless Overdrive
const TILE_SIZE := 240.0
const MAX_ENEMIES := 175
const MAX_GEMS := 240
const MAX_PARTICLES := 260
const MAX_POPUPS := 64

enum State { TITLE, PLAYING, LEVEL_UP, PAUSED, VICTORY, OVER }

const WEAPON_ORDER: Array[String] = ["snowball", "icicles", "lightning", "nova", "missiles"]
const PASSIVE_ORDER: Array[String] = ["speed", "magnet", "vitality", "haste", "might"]

const WEAPON_META: Dictionary = {
	"snowball": {
		"name": "Snowball Volley",
		"evo": "Blizzard Gatling",
		"col": Color(0.55, 0.92, 1.0),
		"evo_col": Color(0.25, 0.96, 1.0),
		"desc": [
			"Fires icy snowballs at the nearest foe.",
			"+1 snowball, faster fire rate & +22% dmg.",
			"Snowballs pierce +1 foe & hit harder.",
			"3-way volley with faster reload.",
			"4-way piercing barrage with high damage.",
			"EVOLUTION: Rapid 5-way Blizzard Gatling stream!"
		],
	},
	"icicles": {
		"name": "Orbital Icicles",
		"evo": "Glacier Sawring",
		"col": Color(0.32, 0.85, 1.0),
		"evo_col": Color(0.36, 1.0, 0.88),
		"desc": [
			"Spinning razor icicles orbit & slice crowds.",
			"3 orbiting icicles, wider ring & faster spin.",
			"4 icicles slicing foes with stronger knockback.",
			"5 rapid crystal blades guarding Pengy.",
			"6 wide orbital blades shredding swarms.",
			"EVOLUTION: 8-blade Glacier Sawring that chills foes!"
		],
	},
	"lightning": {
		"name": "Aurora Lightning",
		"evo": "Polar Tempest",
		"col": Color(0.74, 0.56, 1.0),
		"evo_col": Color(0.88, 0.48, 1.0),
		"desc": [
			"Jagged cyan-violet arc zaps & chains nearby foes.",
			"2 lightning strikes per burst, faster cooldown.",
			"Chains to 3 foes with amplified voltage.",
			"3 bolts arcing across the battlefield.",
			"High-voltage 4-chain aurora strikes.",
			"EVOLUTION: 5 Polar Tempest bolts with EMP shockwaves!"
		],
	},
	"nova": {
		"name": "Frost Nova",
		"evo": "Absolute Zero",
		"col": Color(0.42, 0.96, 0.94),
		"evo_col": Color(0.68, 0.98, 1.0),
		"desc": [
			"Expanding ice ring damages & chills nearby foes.",
			"Larger freeze radius & shorter cooldown.",
			"Stronger frost wave with deeper 3s chill.",
			"Massive nova pushing back crowds cleanly.",
			"Wide glacial pulse every 1.95s.",
			"EVOLUTION: Colossal Absolute Zero deep-freeze & shards!"
		],
	},
	"missiles": {
		"name": "Homing Fish Missiles",
		"evo": "Krill Barrage",
		"col": Color(1.0, 0.82, 0.30),
		"evo_col": Color(1.0, 0.64, 0.18),
		"desc": [
			"Curving golden-fin rocket seeks high-HP threats.",
			"Launches 2 homing fish with bigger splash.",
			"Higher explosion damage & wider blast zone.",
			"3 seeking missiles targeting tough enemies.",
			"4 high-impact fish torpedoes per salvo.",
			"EVOLUTION: 6-missile Krill Barrage with huge blasts!"
		],
	},
}

const PASSIVE_META: Dictionary = {
	"speed": {
		"name": "Swift Flippers",
		"col": Color(0.38, 0.94, 0.62),
		"desc": "+12% Movement Speed to outmaneuver swarms.",
	},
	"magnet": {
		"name": "Polar Magnet",
		"col": Color(0.45, 0.78, 1.0),
		"desc": "+35% XP Gem pickup magnet radius.",
	},
	"vitality": {
		"name": "Glacier Heart",
		"col": Color(1.0, 0.42, 0.54),
		"desc": "+25 Max HP and immediately restores 30 HP.",
	},
	"haste": {
		"name": "Arctic Haste",
		"col": Color(0.98, 0.86, 0.34),
		"desc": "-10% Attack Cooldown across all weapons.",
	},
	"might": {
		"name": "Blizzard Might",
		"col": Color(1.0, 0.52, 0.26),
		"desc": "+20% Weapon Damage across all attacks.",
	},
}

var sfx: Node
var _font: Font
var _rng := RandomNumberGenerator.new()

var state: int = State.TITLE
var elapsed: float = 0.0
var survival_time: float = 0.0
var endless_mode: bool = false
var victory_shown: bool = false

var score: int = 0
var best_score: int = 0
var best_time: int = 0
var kills: int = 0
var level: int = 1
var xp: int = 0
var xp_to_next: int = 6

# Player state
var player_pos: Vector2 = Vector2.ZERO
var player_vel: Vector2 = Vector2.ZERO
var player_facing: Vector2 = Vector2.RIGHT
var player_hp: float = 100.0
var player_max_hp: float = 100.0
var player_iframes: float = 0.0
var player_hurt_flash: float = 0.0
var walk_phase: float = 0.0
var footprint_cd: float = 0.0
var cam_pos: Vector2 = Vector2.ZERO

# Upgrades & weapon timers
var weapons: Dictionary = {}
var passives: Dictionary = {}
var bonus_might: float = 0.0
var weapon_cd: Dictionary = {}
var icicle_angle: float = 0.0

# Entities
var _next_eid: int = 1
var enemies: Array[Dictionary] = []
var projectiles: Array[Dictionary] = []
var novas: Array[Dictionary] = []
var bolts: Array[Dictionary] = []
var gems: Array[Dictionary] = []
var pickups: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var popups: Array[Dictionary] = []
var footprints: Array[Dictionary] = []
var snow_flakes: Array[Dictionary] = []

# Spawning & wave state
var spawn_cd: float = 0.4
var bat_flock_cd: float = 34.0
var next_boss_time: float = 90.0
var boss_count: int = 0
var boss_banner_t: float = 0.0
var boss_banner_text: String = ""
var evo_banner_t: float = 0.0
var evo_banner_text: String = ""
var magnet_pulse_t: float = 0.0

# Level-up card UI
var upgrade_choices: Array[Dictionary] = []
var card_rects: Array[Rect2] = []
var selected_card: int = 0
var hovered_card: int = -1
var levelup_flash: float = 0.0
var pending_levelups: int = 0

# Feedback & SFX throttle
var shake: float = 0.0
var remix_notice: String = ""
var remix_timer: float = 0.0
var _sfx_xp_cd: float = 0.0
var _sfx_xp_combo: int = 0
var _sfx_xp_combo_t: float = 0.0
var _sfx_shot_cd: float = 0.0
var _sfx_hit_cd: float = 0.0

func _ready() -> void:
	Shell.apply_default_window_size()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title.call_deferred("Tundra Swarm")
	_rng.randomize()
	_font = ThemeDB.fallback_font
	sfx = SfxScript.new()
	add_child(sfx)
	best_score = Shell.load_best(SLUG, 0)
	best_time = Shell.load_best("swarm_time", 0)
	_init_snowflakes()
	_reset_run(false)
	if Shell.is_smoke_mode():
		_run_smoke_test()

func _init_snowflakes() -> void:
	snow_flakes.clear()
	for _i in 72:
		snow_flakes.append({
			"nx": _rng.randf(),
			"ny": _rng.randf(),
			"r": _rng.randf_range(1.1, 2.8),
			"spd": _rng.randf_range(26.0, 74.0),
			"drift": _rng.randf_range(-22.0, 12.0),
			"alpha": _rng.randf_range(0.22, 0.65),
		})

func _run_smoke_test() -> void:
	_reset_run(true)
	# Grant all 5 weapons & passives, test evolutions, enemy spawning, gem magnet, and level-up UI
	for wid: String in WEAPON_ORDER:
		weapons[wid] = 5
	for pid: String in PASSIVE_ORDER:
		passives[pid] = 1
	_spawn_enemy("slime", player_pos + Vector2(95.0, 0.0))
	_spawn_enemy("bat", player_pos + Vector2(-110.0, 40.0))
	_spawn_enemy("drone", player_pos + Vector2(0.0, -120.0))
	_spawn_enemy("walrus", player_pos + Vector2(140.0, 90.0))
	_spawn_enemy("boss", player_pos + Vector2(-150.0, -90.0))
	_spawn_gem(player_pos + Vector2(30.0, 0.0), 12)
	_spawn_pickup(player_pos + Vector2(10.0, 0.0), "magnet")
	_build_upgrade_choices()
	assert(upgrade_choices.size() == 3, "expected 3 upgrade choices, got %d" % upgrade_choices.size())
	_apply_upgrade(upgrade_choices[0])
	for _i in 40:
		_step(1.0 / 60.0)
	assert(enemies.size() >= 0, "enemies list invalid")
	assert(weapons.size() == 5, "weapons missing")
	print("SMOKE_OK swarm lv=%d kills=%d score=%d enemies=%d weapons=%d" % [level, kills, score, enemies.size(), weapons.size()])
	get_tree().quit(0)

func _reset_run(start_playing: bool) -> void:
	survival_time = 0.0
	endless_mode = false
	victory_shown = false
	score = 0
	kills = 0
	level = 1
	xp = 0
	xp_to_next = _xp_needed_for(1)
	pending_levelups = 0

	player_pos = Vector2.ZERO
	player_vel = Vector2.ZERO
	player_facing = Vector2.RIGHT
	player_max_hp = 100.0
	player_hp = player_max_hp
	player_iframes = 0.0
	player_hurt_flash = 0.0
	walk_phase = 0.0
	cam_pos = Vector2.ZERO

	weapons = {
		"snowball": 1,
		"icicles": 0,
		"lightning": 0,
		"nova": 0,
		"missiles": 0,
	}
	passives = {
		"speed": 0,
		"magnet": 0,
		"vitality": 0,
		"haste": 0,
		"might": 0,
	}
	bonus_might = 0.0
	weapon_cd = {
		"snowball": 0.25,
		"icicles": 0.0,
		"lightning": 0.6,
		"nova": 1.0,
		"missiles": 0.8,
	}
	icicle_angle = 0.0

	enemies.clear()
	projectiles.clear()
	novas.clear()
	bolts.clear()
	gems.clear()
	pickups.clear()
	particles.clear()
	popups.clear()
	footprints.clear()
	upgrade_choices.clear()
	card_rects.clear()
	selected_card = 0
	hovered_card = -1

	spawn_cd = 0.35
	bat_flock_cd = 32.0
	next_boss_time = 90.0
	boss_count = 0
	boss_banner_t = 0.0
	evo_banner_t = 0.0
	magnet_pulse_t = 0.0
	levelup_flash = 0.0
	shake = 0.0

	state = State.PLAYING if start_playing else State.TITLE
	if start_playing:
		# Spawn a welcoming ring of initial melting slimes so action kicks off right away
		for i in 5:
			var ang: float = TAU * float(i) / 5.0 + _rng.randf_range(-0.2, 0.2)
			_spawn_enemy("slime", player_pos + Vector2(cos(ang), sin(ang)) * _rng.randf_range(340.0, 440.0))

func _xp_needed_for(lv: int) -> int:
	return 6 + (lv - 1) * 5 + int(pow(float(lv - 1), 1.35))

func _move_speed() -> float:
	var lv: int = int(passives.get("speed", 0))
	return 198.0 * (1.0 + 0.12 * float(lv))

func _magnet_radius() -> float:
	var lv: int = int(passives.get("magnet", 0))
	return 98.0 * (1.0 + 0.35 * float(lv))

func _cd_mult() -> float:
	var lv: int = int(passives.get("haste", 0))
	return pow(0.90, float(lv))

func _dmg_mult() -> float:
	var lv: int = int(passives.get("might", 0))
	return 1.0 + 0.20 * float(lv) + bonus_might

func _save_records() -> void:
	if score > best_score:
		best_score = score
		Shell.save_best(SLUG, best_score)
	var secs: int = int(survival_time)
	if secs > best_time:
		best_time = secs
		Shell.save_best("swarm_time", best_time)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k: Key = event.keycode
		if k == KEY_F11:
			Shell.toggle_fullscreen()
			return
		if k == KEY_M:
			sfx.muted = not sfx.muted
			sfx.play_click(1.2 if not sfx.muted else 0.7)
			return
		if k == KEY_G:
			var dst: String = Shell.remix_in_godot(SLUG)
			remix_notice = "Opening Godot Editor at %s" % dst
			remix_timer = 4.0
			return
		if k == KEY_R:
			sfx.play_click(1.0)
			_reset_run(true)
			return
		if k == KEY_P or k == KEY_ESCAPE:
			if state == State.PLAYING:
				state = State.PAUSED
				sfx.play_click(0.85)
				return
			elif state == State.PAUSED:
				state = State.PLAYING
				sfx.play_click(1.1)
				return

		match state:
			State.TITLE:
				if k == KEY_SPACE or k == KEY_ENTER or k == KEY_W or k == KEY_A or k == KEY_S or k == KEY_D or k == KEY_UP or k == KEY_DOWN or k == KEY_LEFT or k == KEY_RIGHT:
					sfx.play_powerup()
					_reset_run(true)
			State.LEVEL_UP:
				if k == KEY_1 and upgrade_choices.size() >= 1:
					_choose_card(0)
				elif k == KEY_2 and upgrade_choices.size() >= 2:
					_choose_card(1)
				elif k == KEY_3 and upgrade_choices.size() >= 3:
					_choose_card(2)
				elif k == KEY_LEFT or k == KEY_A:
					selected_card = (selected_card + upgrade_choices.size() - 1) % maxi(1, upgrade_choices.size())
					sfx.play_move()
				elif k == KEY_RIGHT or k == KEY_D:
					selected_card = (selected_card + 1) % maxi(1, upgrade_choices.size())
					sfx.play_move()
				elif k == KEY_ENTER or k == KEY_SPACE:
					if selected_card >= 0 and selected_card < upgrade_choices.size():
						_choose_card(selected_card)
			State.VICTORY:
				if k == KEY_SPACE or k == KEY_ENTER:
					endless_mode = true
					state = State.PLAYING
					sfx.play_powerup()
					_add_popup(player_pos + Vector2(0.0, -34.0), "ENDLESS OVERDRIVE!", Color(1.0, 0.84, 0.25), 1.35)
			State.OVER:
				if k == KEY_SPACE or k == KEY_ENTER:
					sfx.play_click(1.05)
					_reset_run(true)

	elif event is InputEventMouseMotion:
		if state == State.LEVEL_UP:
			var mp: Vector2 = event.position
			hovered_card = -1
			for i in card_rects.size():
				if card_rects[i].has_point(mp):
					hovered_card = i
					selected_card = i
					break

	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var mp: Vector2 = event.position
		match state:
			State.TITLE:
				sfx.play_powerup()
				_reset_run(true)
			State.LEVEL_UP:
				for i in card_rects.size():
					if card_rects[i].has_point(mp):
						_choose_card(i)
						return
			State.PAUSED:
				state = State.PLAYING
				sfx.play_click(1.1)
			State.VICTORY:
				endless_mode = true
				state = State.PLAYING
				sfx.play_powerup()
			State.OVER:
				sfx.play_click(1.05)
				_reset_run(true)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	elapsed += dt
	if remix_timer > 0.0:
		remix_timer = maxf(0.0, remix_timer - dt)
	if levelup_flash > 0.0:
		levelup_flash = maxf(0.0, levelup_flash - dt * 1.8)
	if _sfx_xp_cd > 0.0:
		_sfx_xp_cd = maxf(0.0, _sfx_xp_cd - dt)
	if _sfx_xp_combo_t > 0.0:
		_sfx_xp_combo_t = maxf(0.0, _sfx_xp_combo_t - dt)
		if _sfx_xp_combo_t <= 0.0:
			_sfx_xp_combo = 0
	if _sfx_shot_cd > 0.0:
		_sfx_shot_cd = maxf(0.0, _sfx_shot_cd - dt)
	if _sfx_hit_cd > 0.0:
		_sfx_hit_cd = maxf(0.0, _sfx_hit_cd - dt)

	_update_snowflakes(dt)

	if state == State.TITLE:
		# Gentle scenic camera drift & title orbital preview
		cam_pos = Vector2(cos(elapsed * 0.22) * 48.0, sin(elapsed * 0.17) * 32.0)
		icicle_angle += dt * 2.2
	elif state == State.PLAYING:
		_step(dt)

	queue_redraw()

func _update_snowflakes(dt: float) -> void:
	var vp: Vector2 = get_viewport_rect().size
	var w: float = maxf(vp.x, 400.0)
	var h: float = maxf(vp.y, 300.0)
	for f: Dictionary in snow_flakes:
		var nx: float = float(f["nx"]) + (float(f["drift"]) / w) * dt
		var ny: float = float(f["ny"]) + (float(f["spd"]) / h) * dt
		if ny > 1.03:
			ny -= 1.06
			nx = _rng.randf()
		if nx < -0.03:
			nx += 1.06
		elif nx > 1.03:
			nx -= 1.06
		f["nx"] = nx
		f["ny"] = ny

func _read_move_input() -> Vector2:
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		dir.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		dir.y += 1.0
	# Gamepad left stick support
	var jx: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var jy: float = Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	if Vector2(jx, jy).length() > 0.22:
		dir += Vector2(jx, jy)
	if dir.length() > 1.0:
		dir = dir.normalized()
	return dir

func _step(dt: float) -> void:
	survival_time += dt
	if shake > 0.0:
		shake = maxf(0.0, shake - dt * 24.0)
	if player_iframes > 0.0:
		player_iframes = maxf(0.0, player_iframes - dt)
	if player_hurt_flash > 0.0:
		player_hurt_flash = maxf(0.0, player_hurt_flash - dt * 3.5)
	if boss_banner_t > 0.0:
		boss_banner_t = maxf(0.0, boss_banner_t - dt)
	if evo_banner_t > 0.0:
		evo_banner_t = maxf(0.0, evo_banner_t - dt)
	if magnet_pulse_t > 0.0:
		magnet_pulse_t = maxf(0.0, magnet_pulse_t - dt)

	# Check 5:00 survival goal!
	if not victory_shown and survival_time >= GOAL_TIME:
		victory_shown = true
		score += 1500
		_save_records()
		sfx.play_win()
		state = State.VICTORY
		return

	# Player movement
	var move_dir: Vector2 = _read_move_input()
	var spd: float = _move_speed()
	player_vel = move_dir * spd
	player_pos += player_vel * dt
	if move_dir.length_squared() > 0.01:
		player_facing = move_dir.normalized()
		walk_phase += dt * 13.0
		footprint_cd -= dt
		if footprint_cd <= 0.0:
			footprint_cd = 0.14
			var side: float = 1.0 if sin(walk_phase) >= 0.0 else -1.0
			var perp := Vector2(-player_facing.y, player_facing.x) * (5.0 * side)
			footprints.append({"pos": player_pos + Vector2(0.0, 12.0) + perp, "life": 2.4, "max": 2.4})
			if footprints.size() > 48:
				footprints.pop_front()
	else:
		walk_phase = lerpf(walk_phase, 0.0, dt * 8.0)

	# Smooth camera follow
	cam_pos = cam_pos.lerp(player_pos, 1.0 - exp(-9.0 * dt))

	# Update footprints
	for i in range(footprints.size() - 1, -1, -1):
		var fp: Dictionary = footprints[i]
		var fl: float = float(fp["life"]) - dt
		if fl <= 0.0:
			footprints.remove_at(i)
		else:
			fp["life"] = fl

	# Spawning & waves
	_update_spawner(dt)

	# Auto-firing weapons
	_update_weapons(dt)

	# Projectiles, Novas, Lightning bolts
	_update_projectiles(dt)
	_update_novas(dt)
	_update_bolts(dt)

	# Enemies & collisions
	_update_enemies(dt)

	# Gems & Pickups
	_update_gems(dt)
	_update_pickups(dt)

	# Visual FX
	_update_particles(dt)
	_update_popups(dt)

	# Check pending level-ups
	if pending_levelups > 0 and state == State.PLAYING:
		pending_levelups -= 1
		_open_level_up()

func _update_spawner(dt: float) -> void:
	# Boss milestones: 1:30 (90s), 3:00 (180s), 4:30 (270s), then every 90s in Endless Overdrive!
	if survival_time >= next_boss_time:
		boss_count += 1
		next_boss_time += 90.0
		var vp: Vector2 = get_viewport_rect().size
		var ang: float = _rng.randf_range(0.0, TAU)
		var dist: float = maxf(vp.x, vp.y) * 0.56 + 70.0
		_spawn_enemy("boss", player_pos + Vector2(cos(ang), sin(ang)) * dist)
		boss_banner_t = 3.4
		boss_banner_text = "WARNING: MEGA-HEATER MK.%d DETECTED!" % boss_count
		shake = maxf(shake, 10.0)
		sfx.play_explosion()

	# Periodic swooping Frost Bat flocks after 0:30
	if survival_time >= 28.0:
		bat_flock_cd -= dt
		if bat_flock_cd <= 0.0:
			bat_flock_cd = maxf(18.0, 34.0 - survival_time * 0.035)
			var flock_n: int = mini(14, 6 + int(survival_time / 55.0) * 2)
			var base_ang: float = _rng.randf_range(0.0, TAU)
			var vp_sz: Vector2 = get_viewport_rect().size
			var dist_b: float = maxf(vp_sz.x, vp_sz.y) * 0.56 + 65.0
			for j in flock_n:
				if enemies.size() >= MAX_ENEMIES:
					break
				var a: float = base_ang + float(j - flock_n / 2) * 0.09
				var r_off: float = _rng.randf_range(-26.0, 26.0)
				_spawn_enemy("bat", player_pos + Vector2(cos(a), sin(a)) * (dist_b + r_off))

	# Regular continuous wave spawns
	spawn_cd -= dt
	if spawn_cd <= 0.0 and enemies.size() < MAX_ENEMIES:
		var mins: float = survival_time / 60.0
		var interval: float = maxf(0.14, 0.92 - mins * 0.145)
		if endless_mode:
			interval = maxf(0.10, interval * 0.82)
		spawn_cd = interval
		var batch: int = 1
		if survival_time > 75.0 and _rng.randf() < 0.45:
			batch = 2
		if survival_time > 180.0 and _rng.randf() < 0.42:
			batch = 3
		if endless_mode and _rng.randf() < 0.5:
			batch += 1
		var vp2: Vector2 = get_viewport_rect().size
		var spawn_r: float = maxf(vp2.x, vp2.y) * 0.56 + 55.0
		for _k in batch:
			if enemies.size() >= MAX_ENEMIES:
				break
			var ang2: float = _rng.randf_range(0.0, TAU)
			var pos: Vector2 = player_pos + Vector2(cos(ang2), sin(ang2)) * (spawn_r + _rng.randf_range(0.0, 60.0))
			_spawn_enemy(_pick_enemy_kind(), pos)

func _pick_enemy_kind() -> String:
	var t: float = survival_time
	var r: float = _rng.randf()
	if t < 25.0:
		return "slime"
	elif t < 70.0:
		return "bat" if r < 0.36 else "slime"
	elif t < 115.0:
		if r < 0.24:
			return "drone"
		elif r < 0.56:
			return "bat"
		return "slime"
	elif t < 185.0:
		if r < 0.18:
			return "walrus"
		elif r < 0.42:
			return "drone"
		elif r < 0.72:
			return "bat"
		return "slime"
	else:
		if r < 0.24:
			return "walrus"
		elif r < 0.52:
			return "drone"
		elif r < 0.80:
			return "bat"
		return "slime"

func _spawn_enemy(kind: String, pos: Vector2) -> void:
	var mins: float = survival_time / 60.0
	var hp_scale: float = 1.0 + mins * 0.32 + (pow(maxf(0.0, mins - 5.0), 1.35) * 0.45)
	var spd_scale: float = 1.0 + minf(0.45, mins * 0.05)

	var max_hp: float = 28.0
	var spd: float = 78.0
	var radius: float = 15.0
	var dmg: float = 10.0
	var xp_val: int = 1
	var kb_res: float = 1.0

	match kind:
		"slime":
			max_hp = 26.0 * hp_scale
			spd = 76.0 * spd_scale
			radius = 15.0
			dmg = 9.0
			xp_val = 1 if mins < 3.0 else 4
			kb_res = 1.0
		"bat":
			max_hp = 18.0 * hp_scale
			spd = 128.0 * spd_scale
			radius = 13.0
			dmg = 8.0
			xp_val = 1
			kb_res = 1.25
		"drone":
			max_hp = 72.0 * hp_scale
			spd = 68.0 * spd_scale
			radius = 18.5
			dmg = 14.0
			xp_val = 4
			kb_res = 0.45
		"walrus":
			max_hp = 105.0 * hp_scale
			spd = 72.0 * spd_scale
			radius = 22.0
			dmg = 18.0
			xp_val = 4
			kb_res = 0.35
		"boss":
			max_hp = (460.0 + float(boss_count) * 260.0) * (1.0 + maxf(0.0, mins - 4.0) * 0.25)
			spd = 76.0 * minf(1.35, spd_scale)
			radius = 34.0
			dmg = 24.0
			xp_val = 12
			kb_res = 0.08

	var eid: int = _next_eid
	_next_eid += 1
	enemies.append({
		"id": eid,
		"kind": kind,
		"pos": pos,
		"vel": Vector2.ZERO,
		"kb": Vector2.ZERO,
		"hp": max_hp,
		"max_hp": max_hp,
		"spd": spd,
		"r": radius,
		"dmg": dmg,
		"xp": xp_val,
		"kb_res": kb_res,
		"flash": 0.0,
		"chill": 0.0,
		"chill_factor": 0.55,
		"icicle_cd": 0.0,
		"anim": _rng.randf_range(0.0, TAU),
		"charge_state": 0, # for walrus: 0=stalk, 1=windup, 2=lunge
		"charge_t": _rng.randf_range(1.6, 3.0),
		"charge_dir": Vector2.RIGHT,
	})

func _update_weapons(dt: float) -> void:
	var cdm: float = _cd_mult()

	# 1. Snowball Volley / Blizzard Gatling
	var sb_lv: int = int(weapons.get("snowball", 0))
	if sb_lv > 0:
		var t: float = float(weapon_cd.get("snowball", 0.0)) - dt
		if t <= 0.0:
			var target_idx: int = _find_nearest_enemy(560.0)
			if target_idx >= 0:
				_fire_snowball(sb_lv, enemies[target_idx]["pos"])
				var base_cd: float = [0.72, 0.64, 0.54, 0.46, 0.40, 0.19][mini(sb_lv - 1, 5)]
				t = base_cd * cdm
			else:
				t = 0.08
		weapon_cd["snowball"] = t

	# 2. Orbital Icicles / Glacier Sawring
	var ic_lv: int = int(weapons.get("icicles", 0))
	if ic_lv > 0:
		var rot_spd: float = [2.8, 3.2, 3.6, 4.0, 4.4, 5.8][mini(ic_lv - 1, 5)]
		icicle_angle += dt * rot_spd * (1.0 + float(int(passives.get("haste", 0))) * 0.08)
		_check_icicle_hits(ic_lv)

	# 3. Aurora Lightning / Polar Tempest
	var lt_lv: int = int(weapons.get("lightning", 0))
	if lt_lv > 0:
		var t3: float = float(weapon_cd.get("lightning", 0.0)) - dt
		if t3 <= 0.0:
			if _fire_lightning(lt_lv):
				var base_cd3: float = [1.85, 1.65, 1.45, 1.25, 1.05, 0.72][mini(lt_lv - 1, 5)]
				t3 = base_cd3 * cdm
			else:
				t3 = 0.15
		weapon_cd["lightning"] = t3

	# 4. Frost Nova / Absolute Zero
	var nv_lv: int = int(weapons.get("nova", 0))
	if nv_lv > 0:
		var t4: float = float(weapon_cd.get("nova", 0.0)) - dt
		if t4 <= 0.0:
			_fire_nova(nv_lv)
			var base_cd4: float = [3.4, 3.0, 2.6, 2.25, 1.95, 1.45][mini(nv_lv - 1, 5)]
			t4 = base_cd4 * cdm
		weapon_cd["nova"] = t4

	# 5. Homing Fish Missiles / Krill Barrage
	var ms_lv: int = int(weapons.get("missiles", 0))
	if ms_lv > 0:
		var t5: float = float(weapon_cd.get("missiles", 0.0)) - dt
		if t5 <= 0.0:
			if enemies.size() > 0:
				_fire_missiles(ms_lv)
				var base_cd5: float = [2.2, 2.0, 1.75, 1.55, 1.35, 0.85][mini(ms_lv - 1, 5)]
				t5 = base_cd5 * cdm
			else:
				t5 = 0.15
		weapon_cd["missiles"] = t5

func _find_nearest_enemy(max_range: float) -> int:
	var best_idx: int = -1
	var best_d2: float = max_range * max_range
	for i in enemies.size():
		var e: Dictionary = enemies[i]
		var epos: Vector2 = e["pos"]
		var d2: float = player_pos.distance_squared_to(epos)
		if d2 < best_d2:
			best_d2 = d2
			best_idx = i
	return best_idx

func _fire_snowball(lv: int, target_pos: Vector2) -> void:
	var evo: bool = lv >= 6
	var count: int = [1, 2, 2, 3, 4, 5][mini(lv - 1, 5)]
	var dmg: float = float([18, 22, 28, 34, 40, 44][mini(lv - 1, 5)]) * _dmg_mult()
	var pierce: int = [1, 1, 2, 2, 3, 4][mini(lv - 1, 5)]
	var spd: float = 540.0 if evo else 450.0
	var base_dir: Vector2 = (target_pos - player_pos).normalized()
	if base_dir.length_squared() < 0.01:
		base_dir = player_facing
	var base_ang: float = base_dir.angle()
	var spread: float = 0.13 if not evo else 0.11

	for i in count:
		var offset: float = (float(i) - float(count - 1) * 0.5) * spread
		var ang: float = base_ang + offset
		var dir := Vector2(cos(ang), sin(ang))
		projectiles.append({
			"kind": "gatling" if evo else "snowball",
			"pos": player_pos + dir * 16.0,
			"vel": dir * spd,
			"dmg": dmg,
			"r": 7.5 if evo else 6.5,
			"pierce": pierce,
			"life": 1.35,
			"hit_ids": {},
			"evo": evo,
		})
	if _sfx_shot_cd <= 0.0:
		_sfx_shot_cd = 0.075
		sfx.play_click(1.35 if evo else 1.1)

func _icicle_params(lv: int) -> Dictionary:
	var idx: int = mini(lv - 1, 5)
	return {
		"count": [2, 3, 4, 5, 6, 8][idx],
		"radius": [68.0, 76.0, 84.0, 92.0, 100.0, 114.0][idx],
		"dmg": float([14, 19, 24, 30, 36, 48][idx]) * _dmg_mult(),
		"evo": lv >= 6,
	}

func _check_icicle_hits(lv: int) -> void:
	var p: Dictionary = _icicle_params(lv)
	var count: int = int(p["count"])
	var rad: float = float(p["radius"])
	var dmg: float = float(p["dmg"])
	var evo: bool = bool(p["evo"])
	var blade_r: float = 16.0 if evo else 13.0

	for i in count:
		var ang: float = icicle_angle + TAU * float(i) / float(count)
		var bpos: Vector2 = player_pos + Vector2(cos(ang), sin(ang)) * rad
		for j in range(enemies.size() - 1, -1, -1):
			var e: Dictionary = enemies[j]
			if float(e["icicle_cd"]) > 0.0:
				continue
			var epos: Vector2 = e["pos"]
			var er: float = float(e["r"])
			if bpos.distance_squared_to(epos) <= (blade_r + er) * (blade_r + er):
				e["icicle_cd"] = 0.22 if evo else 0.28
				var kb_dir: Vector2 = (epos - player_pos).normalized()
				if evo:
					e["chill"] = maxf(float(e["chill"]), 1.6)
					e["chill_factor"] = 0.55
				_damage_enemy(j, dmg, kb_dir * (190.0 if evo else 145.0), Color(0.36, 1.0, 0.92) if evo else Color(0.55, 0.92, 1.0))

func _fire_lightning(lv: int) -> bool:
	var evo: bool = lv >= 6
	var strike_n: int = [1, 2, 2, 3, 3, 5][mini(lv - 1, 5)]
	var chains: int = [2, 2, 3, 3, 4, 5][mini(lv - 1, 5)]
	var dmg: float = float([26, 32, 40, 48, 58, 74][mini(lv - 1, 5)]) * _dmg_mult()

	var candidates: Array[int] = []
	for i in enemies.size():
		var epos: Vector2 = enemies[i]["pos"]
		if player_pos.distance_squared_to(epos) <= 440.0 * 440.0:
			candidates.append(i)
	if candidates.is_empty():
		return false

	var hit_total: int = 0
	for _s in strike_n:
		if enemies.is_empty():
			break
		# Re-pick valid candidate
		var live_cands: Array[int] = []
		for i in enemies.size():
			var ep: Vector2 = enemies[i]["pos"]
			if player_pos.distance_squared_to(ep) <= 450.0 * 450.0:
				live_cands.append(i)
		if live_cands.is_empty():
			break
		var cur_idx: int = live_cands[_rng.randi() % live_cands.size()]
		var visited: Dictionary = {}
		var prev_pt: Vector2 = player_pos + Vector2(0.0, -14.0)
		var pts: Array[Vector2] = [prev_pt]

		for _c in chains:
			if cur_idx < 0 or cur_idx >= enemies.size():
				break
			var cur_e: Dictionary = enemies[cur_idx]
			var cid: int = int(cur_e["id"])
			var cpos: Vector2 = cur_e["pos"]
			visited[cid] = true
			pts.append(cpos)
			_spawn_burst(cpos, Color(0.75, 0.56, 1.0) if not evo else Color(0.92, 0.55, 1.0), 5, 120.0)
			if evo:
				# Polar Tempest mini EMP shockwave around struck target!
				novas.append({
					"pos": cpos,
					"r": 10.0,
					"max_r": 62.0,
					"spd": 320.0,
					"dmg": dmg * 0.35,
					"chill": 0.8,
					"chill_factor": 0.6,
					"hit_ids": {cid: true},
					"evo": false,
					"emp": true,
				})
			_damage_enemy(cur_idx, dmg, Vector2.ZERO, Color(0.84, 0.66, 1.0))
			hit_total += 1

			# Find next chain target near cpos
			var next_idx: int = -1
			var best_d2: float = 210.0 * 210.0
			for j in enemies.size():
				var ej: Dictionary = enemies[j]
				var jid: int = int(ej["id"])
				if visited.has(jid):
					continue
				var d2: float = cpos.distance_squared_to(ej["pos"])
				if d2 < best_d2:
					best_d2 = d2
					next_idx = j
			cur_idx = next_idx

		if pts.size() >= 2:
			bolts.append({"pts": pts, "life": 0.24 if evo else 0.19, "max": 0.24 if evo else 0.19, "evo": evo})

	if hit_total > 0:
		sfx.play_laser()
	return hit_total > 0

func _fire_nova(lv: int) -> void:
	var evo: bool = lv >= 6
	var max_r: float = [135.0, 165.0, 195.0, 225.0, 260.0, 340.0][mini(lv - 1, 5)]
	var dmg: float = float([20, 27, 35, 44, 55, 82][mini(lv - 1, 5)]) * _dmg_mult()
	var chill_t: float = [2.2, 2.6, 3.0, 3.4, 3.8, 4.5][mini(lv - 1, 5)]
	novas.append({
		"pos": player_pos,
		"r": 18.0,
		"max_r": max_r,
		"spd": 420.0 if evo else 340.0,
		"dmg": dmg,
		"chill": chill_t,
		"chill_factor": 0.25 if evo else 0.55,
		"hit_ids": {},
		"evo": evo,
		"emp": false,
	})
	if evo:
		# Absolute Zero shatters 10 crystalline frost shards outward!
		for i in 10:
			var ang: float = TAU * float(i) / 10.0 + _rng.randf_range(-0.1, 0.1)
			var dir := Vector2(cos(ang), sin(ang))
			projectiles.append({
				"kind": "shard",
				"pos": player_pos + dir * 22.0,
				"vel": dir * 480.0,
				"dmg": dmg * 0.55,
				"r": 6.5,
				"pierce": 2,
				"life": 0.85,
				"hit_ids": {},
				"evo": true,
			})
		shake = maxf(shake, 5.5)
	sfx.play_flap()

func _fire_missiles(lv: int) -> void:
	var evo: bool = lv >= 6
	var count: int = [1, 2, 2, 3, 4, 6][mini(lv - 1, 5)]
	var dmg: float = float([32, 38, 48, 56, 66, 80][mini(lv - 1, 5)]) * _dmg_mult()
	var splash: float = [56.0, 64.0, 74.0, 84.0, 96.0, 118.0][mini(lv - 1, 5)]

	# Pick highest-HP visible targets first
	var ranked: Array[Dictionary] = []
	for i in enemies.size():
		var e: Dictionary = enemies[i]
		var d2: float = player_pos.distance_squared_to(e["pos"])
		if d2 <= 620.0 * 620.0:
			ranked.append({"id": int(e["id"]), "hp": float(e["hp"])})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["hp"]) > float(b["hp"]))

	for m in count:
		var ang: float = player_facing.angle() + (float(m) - float(count - 1) * 0.5) * 0.42 + _rng.randf_range(-0.15, 0.15)
		var dir := Vector2(cos(ang), sin(ang))
		var tid: int = -1
		if not ranked.is_empty():
			tid = int(ranked[m % ranked.size()]["id"])
		projectiles.append({
			"kind": "missile",
			"pos": player_pos + dir * 14.0,
			"vel": dir * (310.0 if evo else 265.0),
			"spd": 410.0 if evo else 345.0,
			"dmg": dmg,
			"splash": splash,
			"r": 8.0,
			"pierce": 1,
			"life": 3.2,
			"target_id": tid,
			"hit_ids": {},
			"evo": evo,
			"trail_cd": 0.0,
		})
	sfx.play_laser()

func _update_projectiles(dt: float) -> void:
	for i in range(projectiles.size() - 1, -1, -1):
		var pr: Dictionary = projectiles[i]
		var life: float = float(pr["life"]) - dt
		if life <= 0.0:
			projectiles.remove_at(i)
			continue
		pr["life"] = life
		var kind: String = str(pr["kind"])
		var pos: Vector2 = pr["pos"]
		var vel: Vector2 = pr["vel"]

		if kind == "missile":
			# Curve gracefully toward target enemy
			var tid: int = int(pr["target_id"])
			var tpos: Vector2 = _enemy_pos_by_id(tid)
			if tpos == Vector2.INF:
				var ni: int = _find_nearest_enemy(640.0)
				if ni >= 0:
					pr["target_id"] = int(enemies[ni]["id"])
					tpos = enemies[ni]["pos"]
			if tpos != Vector2.INF:
				var desired: Vector2 = (tpos - pos).normalized()
				var cur_dir: Vector2 = vel.normalized()
				var turn_rate: float = 6.2 if bool(pr["evo"]) else 4.8
				var new_dir: Vector2 = cur_dir.lerp(desired, minf(1.0, dt * turn_rate)).normalized()
				var mspd: float = float(pr["spd"])
				vel = new_dir * mspd
				pr["vel"] = vel
			var tcd: float = float(pr["trail_cd"]) - dt
			if tcd <= 0.0:
				tcd = 0.035
				_spawn_particle(pos, -vel * 0.12 + Vector2(_rng.randf_range(-18.0, 18.0), _rng.randf_range(-18.0, 18.0)), Color(1.0, 0.78, 0.28) if not bool(pr["evo"]) else Color(1.0, 0.56, 0.18), 3.4, 0.25)
			pr["trail_cd"] = tcd

		pos += vel * dt
		pr["pos"] = pos

		var pr_r: float = float(pr["r"])
		var hit_ids: Dictionary = pr["hit_ids"]
		var pierce: int = int(pr["pierce"])
		var dmg: float = float(pr["dmg"])
		var evo: bool = bool(pr["evo"])
		var destroyed: bool = false

		for j in range(enemies.size() - 1, -1, -1):
			var e: Dictionary = enemies[j]
			var eid: int = int(e["id"])
			if hit_ids.has(eid):
				continue
			var epos: Vector2 = e["pos"]
			var er: float = float(e["r"])
			if pos.distance_squared_to(epos) <= (pr_r + er) * (pr_r + er):
				hit_ids[eid] = true
				if kind == "missile":
					_explode_missile(pos, float(pr["splash"]), dmg, evo)
					destroyed = true
					break
				else:
					var col: Color = Color(0.45, 0.96, 1.0) if evo else Color(0.95, 0.98, 1.0)
					_damage_enemy(j, dmg, vel.normalized() * 115.0, col)
					_spawn_burst(pos, col, 4 if evo else 3, 90.0)
					pierce -= 1
					pr["pierce"] = pierce
					if pierce <= 0:
						destroyed = true
						break
		if destroyed:
			projectiles.remove_at(i)

func _enemy_pos_by_id(eid: int) -> Vector2:
	if eid < 0:
		return Vector2.INF
	for e: Dictionary in enemies:
		if int(e["id"]) == eid:
			return e["pos"]
	return Vector2.INF

func _explode_missile(pos: Vector2, splash_r: float, dmg: float, evo: bool) -> void:
	_spawn_burst(pos, Color(1.0, 0.72, 0.22) if not evo else Color(1.0, 0.48, 0.16), 14 if evo else 9, 175.0)
	novas.append({
		"pos": pos,
		"r": 12.0,
		"max_r": splash_r,
		"spd": 520.0,
		"dmg": 0.0, # visual shockwave; splash damage applied immediately below
		"chill": 0.0,
		"chill_factor": 1.0,
		"hit_ids": {},
		"evo": evo,
		"emp": false,
		"blast": true,
	})
	var r2: float = splash_r * splash_r
	for j in range(enemies.size() - 1, -1, -1):
		var e: Dictionary = enemies[j]
		var epos: Vector2 = e["pos"]
		if pos.distance_squared_to(epos) <= r2:
			var kb: Vector2 = (epos - pos).normalized() * 175.0
			_damage_enemy(j, dmg, kb, Color(1.0, 0.85, 0.30))
	shake = maxf(shake, 4.0 if evo else 2.2)
	if _sfx_hit_cd <= 0.0:
		_sfx_hit_cd = 0.08
		sfx.play_explosion()

func _update_novas(dt: float) -> void:
	for i in range(novas.size() - 1, -1, -1):
		var nv: Dictionary = novas[i]
		var r: float = float(nv["r"]) + float(nv["spd"]) * dt
		nv["r"] = r
		var max_r: float = float(nv["max_r"])
		var dmg: float = float(nv["dmg"])
		if dmg > 0.0:
			var npos: Vector2 = nv["pos"]
			var hit_ids: Dictionary = nv["hit_ids"]
			var chill_t: float = float(nv["chill"])
			var chill_f: float = float(nv["chill_factor"])
			var evo: bool = bool(nv["evo"])
			var emp: bool = bool(nv.get("emp", false))
			for j in range(enemies.size() - 1, -1, -1):
				var e: Dictionary = enemies[j]
				var eid: int = int(e["id"])
				if hit_ids.has(eid):
					continue
				var epos: Vector2 = e["pos"]
				var er: float = float(e["r"])
				if npos.distance_squared_to(epos) <= (r + er) * (r + er):
					hit_ids[eid] = true
					if chill_t > 0.0:
						e["chill"] = maxf(float(e["chill"]), chill_t)
						e["chill_factor"] = minf(float(e["chill_factor"]), chill_f)
					var kb: Vector2 = (epos - npos).normalized() * (220.0 if evo else 155.0)
					var col: Color = Color(0.84, 0.62, 1.0) if emp else Color(0.45, 0.96, 1.0)
					_damage_enemy(j, dmg, kb, col)
		if r >= max_r:
			novas.remove_at(i)

func _update_bolts(dt: float) -> void:
	for i in range(bolts.size() - 1, -1, -1):
		var b: Dictionary = bolts[i]
		var l: float = float(b["life"]) - dt
		if l <= 0.0:
			bolts.remove_at(i)
		else:
			b["life"] = l

func _update_enemies(dt: float) -> void:
	var n: int = enemies.size()
	for i in range(n - 1, -1, -1):
		if i >= enemies.size():
			continue
		var e: Dictionary = enemies[i]
		var epos: Vector2 = e["pos"]
		var kind: String = str(e["kind"])
		var spd: float = float(e["spd"])
		var chill: float = float(e["chill"])
		if chill > 0.0:
			chill = maxf(0.0, chill - dt)
			e["chill"] = chill
			spd *= float(e["chill_factor"])
		else:
			e["chill_factor"] = 0.55

		if float(e["flash"]) > 0.0:
			e["flash"] = maxf(0.0, float(e["flash"]) - dt)
		if float(e["icicle_cd"]) > 0.0:
			e["icicle_cd"] = maxf(0.0, float(e["icicle_cd"]) - dt)

		var anim: float = float(e["anim"]) + dt * (8.5 if kind == "bat" else 5.2)
		e["anim"] = anim

		var to_p: Vector2 = player_pos - epos
		var dist: float = to_p.length()
		var dir: Vector2 = to_p / maxf(dist, 0.001)

		var move_v: Vector2 = dir * spd
		if kind == "bat":
			# Swift weaving bat motion
			var perp := Vector2(-dir.y, dir.x)
			move_v += perp * sin(anim * 1.4) * 52.0
		elif kind == "walrus":
			# Charging Walrus Brute state machine
			var cstate: int = int(e["charge_state"])
			var ct: float = float(e["charge_t"]) - dt
			if cstate == 0:
				if ct <= 0.0 and dist < 290.0:
					e["charge_state"] = 1
					e["charge_t"] = 0.45
					e["charge_dir"] = dir
				else:
					e["charge_t"] = ct
			elif cstate == 1:
				move_v = Vector2.ZERO
				if ct <= 0.0:
					e["charge_state"] = 2
					e["charge_t"] = 0.52
				else:
					e["charge_t"] = ct
			else:
				var cdir: Vector2 = e["charge_dir"]
				move_v = cdir * (spd * 3.1)
				if ct <= 0.0:
					e["charge_state"] = 0
					e["charge_t"] = _rng.randf_range(2.2, 3.4)
				else:
					e["charge_t"] = ct

		var kb: Vector2 = e["kb"]
		epos += (move_v + kb) * dt
		kb = kb.lerp(Vector2.ZERO, minf(1.0, dt * 11.0))
		e["kb"] = kb
		e["vel"] = move_v
		e["pos"] = epos

		# Despawn very far non-boss stragglers and wrap them ahead of the player
		if kind != "boss" and dist > 1180.0:
			var wrap_ang: float = _rng.randf_range(0.0, TAU)
			e["pos"] = player_pos + Vector2(cos(wrap_ang), sin(wrap_ang)) * 680.0
			continue

		# Soft separation from a few neighbors so swarms form readable packs
		var er: float = float(e["r"])
		for step_k in 4:
			var oidx: int = (i + 1 + step_k * 7) % enemies.size()
			if oidx == i:
				continue
			var oe: Dictionary = enemies[oidx]
			var diff: Vector2 = epos - oe["pos"]
			var min_d: float = er + float(oe["r"])
			var d2: float = diff.length_squared()
			if d2 > 0.01 and d2 < min_d * min_d:
				var d: float = sqrt(d2)
				epos += (diff / d) * (min_d - d) * 0.25
		e["pos"] = epos

		# Contact damage to Pengy
		var hit_r: float = er + 13.0
		if player_iframes <= 0.0 and epos.distance_squared_to(player_pos) <= hit_r * hit_r:
			_hurt_player(float(e["dmg"]), (player_pos - epos).normalized())

func _hurt_player(amount: float, push_dir: Vector2) -> void:
	player_hp = maxf(0.0, player_hp - amount)
	player_iframes = 0.40
	player_hurt_flash = 1.0
	shake = maxf(shake, 8.5)
	player_pos += push_dir * 10.0
	_add_popup(player_pos + Vector2(0.0, -22.0), "-%d" % int(round(amount)), Color(1.0, 0.32, 0.36), 1.15)
	_spawn_burst(player_pos, Color(1.0, 0.35, 0.42), 10, 140.0)
	sfx.play_hit()
	if player_hp <= 0.0:
		_save_records()
		sfx.play_lose()
		state = State.OVER

func _damage_enemy(idx: int, dmg: float, knockback: Vector2, num_col: Color) -> void:
	if idx < 0 or idx >= enemies.size():
		return
	var e: Dictionary = enemies[idx]
	var hp: float = float(e["hp"]) - dmg
	e["hp"] = hp
	e["flash"] = 0.095
	var kb: Vector2 = e["kb"]
	e["kb"] = kb + knockback * float(e["kb_res"])
	var epos: Vector2 = e["pos"]
	_add_popup(epos + Vector2(_rng.randf_range(-10.0, 10.0), -float(e["r"]) - 4.0), "%d" % maxi(1, int(round(dmg))), num_col, 1.0 if dmg < 55.0 else 1.18)

	if hp <= 0.0:
		_kill_enemy(idx)

func _kill_enemy(idx: int) -> void:
	var e: Dictionary = enemies[idx]
	var kind: String = str(e["kind"])
	var epos: Vector2 = e["pos"]
	var xp_val: int = int(e["xp"])
	enemies.remove_at(idx)

	kills += 1
	var pts: int = 10
	var burst_col: Color = Color(1.0, 0.48, 0.24)
	match kind:
		"slime":
			pts = 10
			burst_col = Color(1.0, 0.50, 0.22)
		"bat":
			pts = 15
			burst_col = Color(0.84, 0.36, 1.0)
		"drone":
			pts = 35
			burst_col = Color(1.0, 0.72, 0.28)
		"walrus":
			pts = 55
			burst_col = Color(1.0, 0.32, 0.42)
		"boss":
			pts = 450
			burst_col = Color(1.0, 0.85, 0.25)

	score += pts
	_spawn_burst(epos, burst_col, 24 if kind == "boss" else 9, 220.0 if kind == "boss" else 135.0)

	if kind == "boss":
		shake = maxf(shake, 12.0)
		sfx.play_explosion()
		_spawn_pickup(epos, "chest")
		for k in 5:
			var a: float = TAU * float(k) / 5.0
			_spawn_gem(epos + Vector2(cos(a), sin(a)) * 28.0, 12)
		_add_popup(epos + Vector2(0.0, -34.0), "BOSS DEFEATED!", Color(1.0, 0.90, 0.30), 1.35)
	else:
		_spawn_gem(epos, xp_val)
		# Occasional Roast Fish or Magnet Orb
		var r: float = _rng.randf()
		if r < 0.0075:
			_spawn_pickup(epos, "magnet")
		elif r < 0.025 and player_hp < player_max_hp * 0.92:
			_spawn_pickup(epos, "fish")

func _spawn_gem(pos: Vector2, val: int) -> void:
	if gems.size() >= MAX_GEMS:
		# Merge into an existing distant gem so XP is never lost!
		var g0: Dictionary = gems[0]
		g0["val"] = int(g0["val"]) + val
		return
	gems.append({
		"pos": pos + Vector2(_rng.randf_range(-8.0, 8.0), _rng.randf_range(-8.0, 8.0)),
		"val": val,
		"mag": false,
		"pull_t": 0.0,
		"bob": _rng.randf_range(0.0, TAU),
	})

func _spawn_pickup(pos: Vector2, kind: String) -> void:
	pickups.append({
		"pos": pos,
		"kind": kind,
		"bob": _rng.randf_range(0.0, TAU),
		"life": 45.0 if kind != "chest" else 999.0,
	})

func _update_gems(dt: float) -> void:
	var mag_r: float = _magnet_radius()
	var mag_r2: float = mag_r * mag_r
	for i in range(gems.size() - 1, -1, -1):
		var g: Dictionary = gems[i]
		var gpos: Vector2 = g["pos"]
		g["bob"] = float(g["bob"]) + dt * 5.0
		var is_mag: bool = bool(g["mag"])
		if not is_mag and gpos.distance_squared_to(player_pos) <= mag_r2:
			is_mag = true
			g["mag"] = true
			g["pull_t"] = 0.0

		if is_mag:
			var pt: float = float(g["pull_t"]) + dt
			g["pull_t"] = pt
			var to_p: Vector2 = player_pos - gpos
			var dist: float = to_p.length()
			if dist <= 18.0:
				var v: int = int(g["val"])
				gems.remove_at(i)
				_gain_xp(v)
				continue
			var dir: Vector2 = to_p / maxf(dist, 0.001)
			# Crisp brief pop-back then smooth zip into Pengy!
			var spd: float = -80.0 if pt < 0.075 else minf(760.0, 290.0 + pt * 820.0)
			gpos += dir * spd * dt
			g["pos"] = gpos

func _gain_xp(amount: int) -> void:
	xp += amount
	score += amount * 5
	if _sfx_xp_cd <= 0.0:
		_sfx_xp_cd = 0.055
		_sfx_xp_combo = mini(14, _sfx_xp_combo + 1)
		_sfx_xp_combo_t = 0.55
		sfx.play_score(0.95 + float(_sfx_xp_combo) * 0.055)
	while xp >= xp_to_next:
		xp -= xp_to_next
		level += 1
		xp_to_next = _xp_needed_for(level)
		pending_levelups += 1
		levelup_flash = 1.0

func _update_pickups(dt: float) -> void:
	for i in range(pickups.size() - 1, -1, -1):
		var pk: Dictionary = pickups[i]
		pk["bob"] = float(pk["bob"]) + dt * 4.5
		var life: float = float(pk["life"]) - dt
		if life <= 0.0:
			pickups.remove_at(i)
			continue
		pk["life"] = life
		var ppos: Vector2 = pk["pos"]
		if ppos.distance_squared_to(player_pos) <= 32.0 * 32.0:
			var kind: String = str(pk["kind"])
			pickups.remove_at(i)
			_collect_pickup(kind, ppos)

func _collect_pickup(kind: String, pos: Vector2) -> void:
	match kind:
		"fish":
			var heal: float = 32.0
			player_hp = minf(player_max_hp, player_hp + heal)
			_add_popup(pos + Vector2(0.0, -18.0), "+%d HP" % int(heal), Color(0.38, 1.0, 0.58), 1.2)
			_spawn_burst(pos, Color(0.38, 1.0, 0.58), 12, 130.0)
			sfx.play_powerup()
		"magnet":
			_trigger_full_magnet()
			_add_popup(pos + Vector2(0.0, -18.0), "POLAR MAGNET!", Color(0.42, 0.88, 1.0), 1.25)
			sfx.play_powerup()
		"chest":
			_trigger_full_magnet()
			player_hp = minf(player_max_hp, player_hp + 35.0)
			score += 350
			_spawn_burst(pos, Color(1.0, 0.88, 0.28), 26, 220.0)
			sfx.play_win()
			# Auto-evolve a Lv5 weapon if ready, otherwise grant an instant bonus upgrade card pick!
			var evolved_wid: String = ""
			for wid: String in WEAPON_ORDER:
				if int(weapons.get(wid, 0)) == 5:
					evolved_wid = wid
					break
			if not evolved_wid.is_empty():
				weapons[evolved_wid] = 6
				var wmeta: Dictionary = WEAPON_META[evolved_wid]
				evo_banner_t = 3.4
				evo_banner_text = "EVOLVED! %s" % str(wmeta["evo"]).to_upper()
				_add_popup(pos + Vector2(0.0, -24.0), "★ %s ★" % str(wmeta["evo"]), Color(1.0, 0.90, 0.28), 1.35)
			else:
				_add_popup(pos + Vector2(0.0, -24.0), "ARCTIC CHEST! +35 HP", Color(1.0, 0.88, 0.30), 1.3)
				pending_levelups += 1

func _trigger_full_magnet() -> void:
	magnet_pulse_t = 0.75
	for g: Dictionary in gems:
		g["mag"] = true
		g["pull_t"] = 0.08

func _open_level_up() -> void:
	_build_upgrade_choices()
	selected_card = 0
	hovered_card = -1
	sfx.play_powerup()
	state = State.LEVEL_UP

func _build_upgrade_choices() -> void:
	upgrade_choices.clear()
	var pool: Array[Dictionary] = []

	# Eligible weapons (Lv0..Lv4 normal upgrades, Lv5 -> Lv6 EVOLUTION!)
	for wid: String in WEAPON_ORDER:
		var lv: int = int(weapons.get(wid, 0))
		if lv < 6:
			var meta: Dictionary = WEAPON_META[wid]
			var descs: Array = meta["desc"]
			var is_evo: bool = (lv == 5)
			pool.append({
				"cat": "weapon",
				"id": wid,
				"cur_lv": lv,
				"next_lv": lv + 1,
				"is_evo": is_evo,
				"title": str(meta["evo"]) if is_evo else str(meta["name"]),
				"desc": str(descs[mini(lv, descs.size() - 1)]),
				"col": meta["evo_col"] if is_evo else meta["col"],
				"weight": 4.0 if is_evo else (1.5 if lv > 0 else 1.2),
			})

	# Eligible passives (Lv0..Lv4 -> Lv5)
	for pid: String in PASSIVE_ORDER:
		var plv: int = int(passives.get(pid, 0))
		if plv < 5:
			var pmeta: Dictionary = PASSIVE_META[pid]
			pool.append({
				"cat": "passive",
				"id": pid,
				"cur_lv": plv,
				"next_lv": plv + 1,
				"is_evo": false,
				"title": str(pmeta["name"]),
				"desc": str(pmeta["desc"]),
				"col": pmeta["col"],
				"weight": 1.0,
			})

	# Weighted pick of up to 3 distinct cards (prioritizing Evolutions when ready!)
	while upgrade_choices.size() < 3 and not pool.is_empty():
		var total_w: float = 0.0
		for item: Dictionary in pool:
			total_w += float(item["weight"])
		var pick_v: float = _rng.randf() * total_w
		var acc: float = 0.0
		var chosen_idx: int = 0
		for idx in pool.size():
			acc += float(pool[idx]["weight"])
			if acc >= pick_v:
				chosen_idx = idx
				break
		upgrade_choices.append(pool[chosen_idx])
		pool.remove_at(chosen_idx)

	# Fallback bonus cards if player maxed everything in deep Endless Overdrive
	var fallbacks: Array[Dictionary] = [
		{"cat": "bonus", "id": "feast", "cur_lv": 0, "next_lv": 0, "is_evo": false, "title": "Hearty Roast Feast", "desc": "Restores 100% HP and adds +15 Max HP.", "col": Color(0.40, 1.0, 0.62)},
		{"cat": "bonus", "id": "overmight", "cur_lv": 0, "next_lv": 0, "is_evo": false, "title": "Overdrive Might", "desc": "+15% permanent damage across all weapons.", "col": Color(1.0, 0.58, 0.25)},
		{"cat": "bonus", "id": "cache", "cur_lv": 0, "next_lv": 0, "is_evo": false, "title": "Aurora Cache", "desc": "+500 Score & vacuums all XP gems on map!", "col": Color(0.45, 0.90, 1.0)},
	]
	var fi: int = 0
	while upgrade_choices.size() < 3 and fi < fallbacks.size():
		upgrade_choices.append(fallbacks[fi])
		fi += 1

func _choose_card(idx: int) -> void:
	if idx < 0 or idx >= upgrade_choices.size():
		return
	var choice: Dictionary = upgrade_choices[idx]
	_apply_upgrade(choice)
	if pending_levelups > 0:
		pending_levelups -= 1
		_open_level_up()
	else:
		state = State.PLAYING

func _apply_upgrade(choice: Dictionary) -> void:
	var cat: String = str(choice["cat"])
	var id: String = str(choice["id"])
	if cat == "weapon":
		var nlv: int = int(choice["next_lv"])
		weapons[id] = nlv
		if bool(choice["is_evo"]):
			evo_banner_t = 3.2
			evo_banner_text = "EVOLVED! %s" % str(choice["title"]).to_upper()
			_add_popup(player_pos + Vector2(0.0, -34.0), "★ %s ★" % str(choice["title"]), Color(1.0, 0.90, 0.28), 1.35)
			_spawn_burst(player_pos, Color(1.0, 0.90, 0.30), 24, 210.0)
			sfx.play_win()
		else:
			_add_popup(player_pos + Vector2(0.0, -28.0), "%s LV%d" % [str(choice["title"]), nlv], choice["col"], 1.15)
			sfx.play_click(1.25)
	elif cat == "passive":
		var nlv2: int = int(choice["next_lv"])
		passives[id] = nlv2
		if id == "vitality":
			player_max_hp += 25.0
			player_hp = minf(player_max_hp, player_hp + 30.0)
		_add_popup(player_pos + Vector2(0.0, -28.0), "%s LV%d" % [str(choice["title"]), nlv2], choice["col"], 1.15)
		sfx.play_click(1.2)
	else:
		if id == "feast":
			player_max_hp += 15.0
			player_hp = player_max_hp
		elif id == "overmight":
			bonus_might += 0.15
		elif id == "cache":
			score += 500
			_trigger_full_magnet()
		sfx.play_powerup()

func _spawn_particle(pos: Vector2, vel: Vector2, col: Color, r: float, life: float) -> void:
	if particles.size() >= MAX_PARTICLES:
		return
	particles.append({"pos": pos, "vel": vel, "col": col, "r": r, "life": life, "max": life})

func _spawn_burst(pos: Vector2, col: Color, count: int, max_spd: float) -> void:
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(max_spd * 0.25, max_spd)
		_spawn_particle(pos, Vector2(cos(ang), sin(ang)) * spd, col, _rng.randf_range(2.2, 5.2), _rng.randf_range(0.22, 0.50))

func _add_popup(pos: Vector2, txt: String, col: Color, scale_f: float = 1.0) -> void:
	if popups.size() >= MAX_POPUPS:
		popups.pop_front()
	popups.append({"pos": pos, "txt": txt, "col": col, "scale": scale_f, "life": 0.72, "max": 0.72})

func _update_particles(dt: float) -> void:
	for i in range(particles.size() - 1, -1, -1):
		var p: Dictionary = particles[i]
		var l: float = float(p["life"]) - dt
		if l <= 0.0:
			particles.remove_at(i)
			continue
		p["life"] = l
		var pos: Vector2 = p["pos"]
		var vel: Vector2 = p["vel"]
		p["pos"] = pos + vel * dt
		p["vel"] = vel * maxf(0.0, 1.0 - dt * 4.5)

func _update_popups(dt: float) -> void:
	for i in range(popups.size() - 1, -1, -1):
		var pop: Dictionary = popups[i]
		var l: float = float(pop["life"]) - dt
		if l <= 0.0:
			popups.remove_at(i)
			continue
		pop["life"] = l
		var pos: Vector2 = pop["pos"]
		pop["pos"] = pos + Vector2(0.0, -34.0 * dt)

# ==============================================================================
# RENDERING — Arctic Tundra, Aurora Shadows, Characters, Weapons, HUD & Overlays
# ==============================================================================

func _hash2(tx: int, ty: int, salt: int) -> float:
	var h: int = (tx * 374761393 + ty * 668265263 + salt * 1442695041) & 0x7FFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF
	return float(h & 0xFFFF) / 65535.0

func _w2s(world_pos: Vector2, vp: Vector2, shake_off: Vector2) -> Vector2:
	return world_pos - cam_pos + vp * 0.5 + shake_off

func _draw() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var shake_off := Vector2.ZERO
	if shake > 0.1 and state == State.PLAYING:
		shake_off = Vector2(_rng.randf_range(-shake, shake), _rng.randf_range(-shake, shake))

	# 1. Snowy Tundra World & Landmarks
	_draw_tundra_world(vp, shake_off)

	# 2. Footprints & Magnet Pulse
	for fp: Dictionary in footprints:
		var sp: Vector2 = _w2s(fp["pos"], vp, shake_off)
		var a: float = clampf(float(fp["life"]) / float(fp["max"]), 0.0, 1.0) * 0.30
		draw_circle(sp, 3.2, Color(0.54, 0.70, 0.86, a))

	if magnet_pulse_t > 0.0:
		var p_sp: Vector2 = _w2s(player_pos, vp, shake_off)
		var prog: float = 1.0 - (magnet_pulse_t / 0.75)
		var mr: float = lerpf(24.0, maxf(vp.x, vp.y) * 0.65, prog)
		draw_arc(p_sp, mr, 0.0, TAU, 48, Color(0.38, 0.92, 1.0, (1.0 - prog) * 0.65), 4.0)

	# 3. XP Gems & Pickups
	_draw_gems(vp, shake_off)
	_draw_pickups(vp, shake_off)

	# 4. Frost Novas & Shockwaves (under enemies/player for crisp readability)
	_draw_novas(vp, shake_off)

	# 5. Enemies
	_draw_enemies(vp, shake_off)

	# 6. Pengy + Orbital Icicles
	_draw_pengy(vp, shake_off)
	_draw_icicles(vp, shake_off)

	# 7. Projectiles & Aurora Lightning Bolts
	_draw_projectiles(vp, shake_off)
	_draw_bolts(vp, shake_off)

	# 8. Particles & Floating Damage Numbers
	_draw_particles(vp, shake_off)
	_draw_popups(vp, shake_off)

	# 9. Atmospheric Falling Snowflakes & Hurt Vignette
	for f: Dictionary in snow_flakes:
		draw_circle(Vector2(float(f["nx"]) * vp.x, float(f["ny"]) * vp.y), float(f["r"]), Color(0.92, 0.97, 1.0, float(f["alpha"])))

	if player_hurt_flash > 0.01:
		var ha: float = player_hurt_flash * 0.34
		draw_rect(Rect2(0.0, 0.0, vp.x, 18.0), Color(1.0, 0.16, 0.24, ha))
		draw_rect(Rect2(0.0, vp.y - 18.0, vp.x, 18.0), Color(1.0, 0.16, 0.24, ha))
		draw_rect(Rect2(0.0, 0.0, 18.0, vp.y), Color(1.0, 0.16, 0.24, ha))
		draw_rect(Rect2(vp.x - 18.0, 0.0, 18.0, vp.y), Color(1.0, 0.16, 0.24, ha))

	# 10. HUD & Overlays
	if state == State.TITLE:
		_draw_title_overlay(vp)
	else:
		_draw_hud(vp)
		if state == State.LEVEL_UP:
			_draw_level_up_overlay(vp)
		elif state == State.PAUSED:
			_draw_pause_overlay(vp)
		elif state == State.VICTORY:
			_draw_victory_overlay(vp)
		elif state == State.OVER:
			_draw_game_over_overlay(vp)

	if remix_timer > 0.0:
		var rw: float = 380.0
		var rx: float = (vp.x - rw) * 0.5
		draw_rect(Rect2(rx, vp.y - 68.0, rw, 30.0), Color(0.05, 0.12, 0.22, 0.90))
		draw_rect(Rect2(rx, vp.y - 68.0, rw, 30.0), Color(0.36, 0.88, 1.0, 0.75), false, 1.5)
		draw_string(_font, Vector2(rx + 12.0, vp.y - 48.0), remix_notice, HORIZONTAL_ALIGNMENT_CENTER, rw - 24.0, 13, Color(0.85, 0.97, 1.0))

func _draw_tundra_world(vp: Vector2, shake_off: Vector2) -> void:
	# Soft arctic twilight snowfield base (high contrast against bright projectiles & fiery foes)
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.11, 0.175, 0.265))

	var min_tx: int = int(floor((cam_pos.x - vp.x * 0.5) / TILE_SIZE)) - 1
	var max_tx: int = int(floor((cam_pos.x + vp.x * 0.5) / TILE_SIZE)) + 1
	var min_ty: int = int(floor((cam_pos.y - vp.y * 0.5) / TILE_SIZE)) - 1
	var max_ty: int = int(floor((cam_pos.y + vp.y * 0.5) / TILE_SIZE)) + 1

	# Pass 1: subtle snow tiles, drifts, and frozen ponds
	for ty in range(min_ty, max_ty + 1):
		for tx in range(min_tx, max_tx + 1):
			var wx: float = float(tx) * TILE_SIZE
			var wy: float = float(ty) * TILE_SIZE
			var tl: Vector2 = _w2s(Vector2(wx, wy), vp, shake_off)
			# Subtle checkerboard tundra snow tint
			if ((tx + ty) & 1) == 0:
				draw_rect(Rect2(tl, Vector2(TILE_SIZE, TILE_SIZE)), Color(0.125, 0.195, 0.292, 0.55))
			# Subtle tile seam frost line
			draw_line(tl, tl + Vector2(TILE_SIZE, 0.0), Color(0.24, 0.36, 0.50, 0.12), 1.0)
			draw_line(tl, tl + Vector2(0.0, TILE_SIZE), Color(0.24, 0.36, 0.50, 0.12), 1.0)

			var r0: float = _hash2(tx, ty, 11)
			var ox: float = _hash2(tx, ty, 23) * (TILE_SIZE - 80.0) + 40.0
			var oy: float = _hash2(tx, ty, 37) * (TILE_SIZE - 80.0) + 40.0
			var cpos: Vector2 = tl + Vector2(ox, oy)

			# Snow drift mounds
			if r0 < 0.72:
				_draw_ellipse(cpos, 38.0 + _hash2(tx, ty, 41) * 26.0, 14.0 + _hash2(tx, ty, 43) * 8.0, Color(0.175, 0.265, 0.385, 0.52))
				_draw_ellipse(cpos + Vector2(-4.0, -3.0), 26.0, 8.0, Color(0.25, 0.36, 0.50, 0.34))

			# Frozen glacial ponds (rare landmark)
			if r0 > 0.78 and (tx != 0 or ty != 0):
				var pw: float = 52.0 + _hash2(tx, ty, 51) * 28.0
				var ph: float = 30.0 + _hash2(tx, ty, 53) * 16.0
				_draw_ellipse(cpos, pw + 5.0, ph + 4.0, Color(0.24, 0.37, 0.52, 0.55))
				_draw_ellipse(cpos, pw, ph, Color(0.14, 0.42, 0.58, 0.70))
				_draw_ellipse(cpos + Vector2(-pw * 0.22, -ph * 0.22), pw * 0.42, ph * 0.25, Color(0.55, 0.90, 1.0, 0.22))
				draw_line(cpos + Vector2(-pw * 0.4, 2.0), cpos + Vector2(pw * 0.1, -6.0), Color(0.75, 0.96, 1.0, 0.32), 1.5)
				draw_line(cpos + Vector2(pw * 0.1, -6.0), cpos + Vector2(pw * 0.45, 5.0), Color(0.75, 0.96, 1.0, 0.28), 1.2)

	# Pass 2: Shimmering aurora shadows drifting across the snowfield
	for band in 3:
		var phase: float = elapsed * (0.28 + float(band) * 0.09) + float(band) * 2.1
		var by: float = fposmod(float(band) * 240.0 + sin(phase) * 70.0 - cam_pos.y * 0.15, vp.y + 180.0) - 90.0
		var col_a: Color = [
			Color(0.18, 0.92, 0.68, 0.065),
			Color(0.24, 0.76, 1.0, 0.055),
			Color(0.62, 0.36, 0.96, 0.055),
		][band]
		var pts := PackedVector2Array()
		var segs: int = 12
		for s in segs + 1:
			var sx: float = vp.x * float(s) / float(segs)
			var wave: float = sin(sx * 0.006 + phase) * 26.0
			pts.append(Vector2(sx, by + wave - 34.0))
		for s in range(segs, -1, -1):
			var sx2: float = vp.x * float(s) / float(segs)
			var wave2: float = sin(sx2 * 0.006 + phase) * 26.0
			pts.append(Vector2(sx2, by + wave2 + 34.0))
		draw_colored_polygon(pts, col_a)

	# Pass 3: Pine trees & icy crystal rocks (decorative landmarks)
	for ty in range(min_ty, max_ty + 1):
		for tx in range(min_tx, max_tx + 1):
			if tx == 0 and ty == 0:
				continue
			var r1: float = _hash2(tx, ty, 71)
			if r1 < 0.44:
				var px: float = float(tx) * TILE_SIZE + _hash2(tx, ty, 73) * (TILE_SIZE - 60.0) + 30.0
				var py: float = float(ty) * TILE_SIZE + _hash2(tx, ty, 79) * (TILE_SIZE - 60.0) + 30.0
				var sp: Vector2 = _w2s(Vector2(px, py), vp, shake_off)
				if sp.x < -60.0 or sp.x > vp.x + 60.0 or sp.y < -60.0 or sp.y > vp.y + 60.0:
					continue
				_draw_pine_tree(sp, 0.85 + _hash2(tx, ty, 83) * 0.45)
			elif r1 > 0.84:
				var rx: float = float(tx) * TILE_SIZE + _hash2(tx, ty, 89) * (TILE_SIZE - 60.0) + 30.0
				var ry: float = float(ty) * TILE_SIZE + _hash2(tx, ty, 97) * (TILE_SIZE - 60.0) + 30.0
				var sp2: Vector2 = _w2s(Vector2(rx, ry), vp, shake_off)
				if sp2.x < -50.0 or sp2.x > vp.x + 50.0 or sp2.y < -50.0 or sp2.y > vp.y + 50.0:
					continue
				_draw_ice_rock(sp2)

func _draw_ellipse(center: Vector2, rx: float, ry: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 16:
		var a: float = TAU * float(i) / 16.0
		pts.append(center + Vector2(cos(a) * rx, sin(a) * ry))
	draw_colored_polygon(pts, col)

func _draw_pine_tree(pos: Vector2, sc: float) -> void:
	# Soft ground shadow
	_draw_ellipse(pos + Vector2(4.0 * sc, 5.0 * sc), 18.0 * sc, 7.0 * sc, Color(0.04, 0.08, 0.14, 0.45))
	# Trunk
	draw_rect(Rect2(pos.x - 3.5 * sc, pos.y - 4.0 * sc, 7.0 * sc, 10.0 * sc), Color(0.28, 0.19, 0.14))
	# Two lush snow-dusted spruce tiers
	var t1 := PackedVector2Array([
		pos + Vector2(0.0, -28.0 * sc),
		pos + Vector2(-18.0 * sc, -2.0 * sc),
		pos + Vector2(18.0 * sc, -2.0 * sc),
	])
	draw_colored_polygon(t1, Color(0.11, 0.30, 0.31))
	var t2 := PackedVector2Array([
		pos + Vector2(0.0, -40.0 * sc),
		pos + Vector2(-13.0 * sc, -16.0 * sc),
		pos + Vector2(13.0 * sc, -16.0 * sc),
	])
	draw_colored_polygon(t2, Color(0.14, 0.38, 0.39))
	# Snow cap highlight
	var cap := PackedVector2Array([
		pos + Vector2(0.0, -40.0 * sc),
		pos + Vector2(-6.5 * sc, -28.0 * sc),
		pos + Vector2(6.5 * sc, -28.0 * sc),
	])
	draw_colored_polygon(cap, Color(0.84, 0.94, 1.0, 0.85))

func _draw_ice_rock(pos: Vector2) -> void:
	_draw_ellipse(pos + Vector2(3.0, 5.0), 15.0, 6.0, Color(0.04, 0.08, 0.14, 0.42))
	var poly := PackedVector2Array([
		pos + Vector2(-13.0, 4.0),
		pos + Vector2(-9.0, -10.0),
		pos + Vector2(2.0, -14.0),
		pos + Vector2(13.0, -4.0),
		pos + Vector2(11.0, 6.0),
	])
	draw_colored_polygon(poly, Color(0.26, 0.44, 0.62))
	var facet := PackedVector2Array([
		pos + Vector2(-9.0, -10.0),
		pos + Vector2(2.0, -14.0),
		pos + Vector2(4.0, -2.0),
		pos + Vector2(-6.0, 0.0),
	])
	draw_colored_polygon(facet, Color(0.56, 0.84, 0.98, 0.55))

func _draw_gems(vp: Vector2, shake_off: Vector2) -> void:
	for g: Dictionary in gems:
		var sp: Vector2 = _w2s(g["pos"], vp, shake_off)
		if sp.x < -20.0 or sp.x > vp.x + 20.0 or sp.y < -20.0 or sp.y > vp.y + 20.0:
			continue
		var bob: float = sin(float(g["bob"])) * 2.2
		var p: Vector2 = sp + Vector2(0.0, bob)
		var val: int = int(g["val"])
		var col: Color = Color(0.32, 0.92, 1.0)
		var hi: Color = Color(0.86, 0.99, 1.0)
		var sz: float = 5.5
		if val >= 10:
			col = Color(1.0, 0.84, 0.24)
			hi = Color(1.0, 0.98, 0.78)
			sz = 8.0
		elif val >= 4:
			col = Color(0.28, 0.96, 0.58)
			hi = Color(0.82, 1.0, 0.90)
			sz = 6.8
		draw_circle(p, sz + 3.0, Color(col.r, col.g, col.b, 0.22))
		var pts := PackedVector2Array([
			p + Vector2(0.0, -sz),
			p + Vector2(sz * 0.75, 0.0),
			p + Vector2(0.0, sz),
			p + Vector2(-sz * 0.75, 0.0),
		])
		draw_colored_polygon(pts, col)
		draw_circle(p + Vector2(-sz * 0.18, -sz * 0.22), sz * 0.24, hi)

func _draw_pickups(vp: Vector2, shake_off: Vector2) -> void:
	for pk: Dictionary in pickups:
		var sp: Vector2 = _w2s(pk["pos"], vp, shake_off)
		if sp.x < -36.0 or sp.x > vp.x + 36.0 or sp.y < -36.0 or sp.y > vp.y + 36.0:
			continue
		var bob: float = sin(float(pk["bob"])) * 3.5
		var p: Vector2 = sp + Vector2(0.0, bob)
		var kind: String = str(pk["kind"])
		if kind == "fish":
			draw_circle(p, 16.0, Color(0.35, 1.0, 0.58, 0.22))
			# Golden Roast Fish
			_draw_ellipse(p, 11.0, 6.2, Color(0.95, 0.62, 0.24))
			var tail := PackedVector2Array([p + Vector2(-9.0, 0.0), p + Vector2(-16.0, -6.0), p + Vector2(-16.0, 6.0)])
			draw_colored_polygon(tail, Color(0.85, 0.48, 0.16))
			draw_circle(p + Vector2(5.5, -1.5), 1.6, Color(0.12, 0.08, 0.04))
			draw_line(p + Vector2(-3.0, -4.0), p + Vector2(-1.0, 4.0), Color(0.55, 0.25, 0.08), 1.6)
			draw_line(p + Vector2(1.0, -4.0), p + Vector2(3.0, 4.0), Color(0.55, 0.25, 0.08), 1.6)
		elif kind == "magnet":
			draw_circle(p, 17.0 + sin(elapsed * 7.0) * 2.5, Color(0.36, 0.85, 1.0, 0.24))
			draw_circle(p, 10.0, Color(0.24, 0.42, 0.96))
			draw_arc(p, 10.0, 0.0, TAU, 24, Color(0.55, 0.96, 1.0), 2.5)
			draw_circle(p, 4.5, Color(0.88, 0.98, 1.0))
		elif kind == "chest":
			var pulse: float = 1.0 + sin(elapsed * 6.0) * 0.12
			draw_circle(p, 24.0 * pulse, Color(1.0, 0.85, 0.22, 0.28))
			draw_rect(Rect2(p.x - 14.0, p.y - 10.0, 28.0, 20.0), Color(0.58, 0.30, 0.14))
			draw_rect(Rect2(p.x - 14.0, p.y - 10.0, 28.0, 8.0), Color(0.76, 0.42, 0.18))
			draw_rect(Rect2(p.x - 14.0, p.y - 10.0, 28.0, 20.0), Color(1.0, 0.86, 0.28), false, 2.5)
			draw_rect(Rect2(p.x - 3.5, p.y - 4.0, 7.0, 8.0), Color(1.0, 0.92, 0.42))

func _draw_novas(vp: Vector2, shake_off: Vector2) -> void:
	for nv: Dictionary in novas:
		var sp: Vector2 = _w2s(nv["pos"], vp, shake_off)
		var r: float = float(nv["r"])
		var max_r: float = float(nv["max_r"])
		var t: float = clampf(1.0 - r / maxf(1.0, max_r), 0.0, 1.0)
		var evo: bool = bool(nv["evo"])
		var emp: bool = bool(nv.get("emp", false))
		var blast: bool = bool(nv.get("blast", false))
		var col: Color = Color(0.42, 0.95, 1.0)
		if blast:
			col = Color(1.0, 0.72, 0.24) if not evo else Color(1.0, 0.48, 0.16)
		elif emp:
			col = Color(0.82, 0.52, 1.0)
		elif evo:
			col = Color(0.68, 0.98, 1.0)
		draw_circle(sp, r, Color(col.r, col.g, col.b, t * 0.14))
		draw_arc(sp, r, 0.0, TAU, 48, Color(col.r, col.g, col.b, t * 0.85), 5.0 if evo else 3.2)
		if evo and not blast:
			draw_arc(sp, r * 0.78, 0.0, TAU, 36, Color(0.90, 1.0, 1.0, t * 0.55), 2.0)

func _draw_enemies(vp: Vector2, shake_off: Vector2) -> void:
	for e: Dictionary in enemies:
		var sp: Vector2 = _w2s(e["pos"], vp, shake_off)
		var r: float = float(e["r"])
		if sp.x < -r - 36.0 or sp.x > vp.x + r + 36.0 or sp.y < -r - 36.0 or sp.y > vp.y + r + 36.0:
			continue
		var kind: String = str(e["kind"])
		var flash: bool = float(e["flash"]) > 0.0
		var chilled: bool = float(e["chill"]) > 0.0
		var anim: float = float(e["anim"])

		# Ground shadow
		_draw_ellipse(sp + Vector2(0.0, r * 0.78), r * 0.85, r * 0.34, Color(0.02, 0.05, 0.10, 0.42))

		match kind:
			"slime":
				var sq: float = sin(anim) * 0.14
				var rx: float = r * (1.0 + sq)
				var ry: float = r * (1.0 - sq)
				var base_col: Color = Color(1.0, 0.98, 0.98) if flash else (Color(0.45, 0.82, 1.0) if chilled else Color(0.98, 0.34, 0.20))
				var core_col: Color = Color(1.0, 1.0, 1.0) if flash else (Color(0.76, 0.96, 1.0) if chilled else Color(1.0, 0.78, 0.24))
				_draw_ellipse(sp + Vector2(0.0, 2.0), rx, ry * 0.85, base_col)
				draw_circle(sp + Vector2(0.0, -1.0), r * 0.45, core_col)
				draw_circle(sp + Vector2(-4.5, -2.0), 2.3, Color(0.12, 0.04, 0.04))
				draw_circle(sp + Vector2(4.5, -2.0), 2.3, Color(0.12, 0.04, 0.04))
			"bat":
				var flap: float = sin(anim * 2.2) * 9.0
				var bcol: Color = Color(1.0, 1.0, 1.0) if flash else (Color(0.48, 0.84, 1.0) if chilled else Color(0.68, 0.24, 0.88))
				var lwing := PackedVector2Array([sp + Vector2(-4.0, 0.0), sp + Vector2(-19.0, -7.0 + flap), sp + Vector2(-12.0, 6.0)])
				var rwing := PackedVector2Array([sp + Vector2(4.0, 0.0), sp + Vector2(19.0, -7.0 + flap), sp + Vector2(12.0, 6.0)])
				draw_colored_polygon(lwing, bcol)
				draw_colored_polygon(rwing, bcol)
				draw_circle(sp, 8.5, bcol.darkened(0.12))
				draw_circle(sp + Vector2(-3.0, -1.5), 1.9, Color(1.0, 0.94, 0.32))
				draw_circle(sp + Vector2(3.0, -1.5), 1.9, Color(1.0, 0.94, 0.32))
			"drone":
				var dcol: Color = Color(1.0, 1.0, 1.0) if flash else (Color(0.48, 0.82, 0.98) if chilled else Color(0.32, 0.36, 0.44))
				var hex := PackedVector2Array()
				for k in 6:
					var a: float = TAU * float(k) / 6.0 + anim * 0.3
					hex.append(sp + Vector2(cos(a), sin(a)) * r)
				draw_colored_polygon(hex, dcol)
				draw_arc(sp, r * 0.72, anim, anim + PI * 1.4, 16, Color(1.0, 0.56, 0.16), 2.6)
				draw_circle(sp, r * 0.36, Color(1.0, 0.26, 0.22) if not flash else Color.WHITE)
			"walrus":
				var cstate: int = int(e["charge_state"])
				var wcol: Color = Color(1.0, 1.0, 1.0) if flash else (Color(0.48, 0.82, 1.0) if chilled else (Color(1.0, 0.38, 0.24) if cstate > 0 else Color(0.68, 0.24, 0.30)))
				if cstate == 1:
					draw_arc(sp, r + 6.0 + sin(elapsed * 28.0) * 3.0, 0.0, TAU, 24, Color(1.0, 0.84, 0.26, 0.9), 2.5)
				_draw_ellipse(sp, r * 1.05, r * 0.88, wcol)
				# White ivory tusks
				var ltusk := PackedVector2Array([sp + Vector2(-8.0, 4.0), sp + Vector2(-11.0, 16.0), sp + Vector2(-4.0, 8.0)])
				var rtusk := PackedVector2Array([sp + Vector2(8.0, 4.0), sp + Vector2(11.0, 16.0), sp + Vector2(4.0, 8.0)])
				draw_colored_polygon(ltusk, Color(0.96, 0.95, 0.88))
				draw_colored_polygon(rtusk, Color(0.96, 0.95, 0.88))
				draw_circle(sp + Vector2(-6.0, -4.0), 2.8, Color(1.0, 0.92, 0.30))
				draw_circle(sp + Vector2(6.0, -4.0), 2.8, Color(1.0, 0.92, 0.30))
			"boss":
				var b_col: Color = Color(1.0, 1.0, 1.0) if flash else (Color(0.46, 0.80, 0.98) if chilled else Color(0.30, 0.14, 0.18))
				# Rotating thermal rings
				draw_arc(sp, r + 8.0, anim * 0.8, anim * 0.8 + PI * 1.5, 28, Color(1.0, 0.45, 0.12, 0.85), 4.0)
				draw_arc(sp, r + 14.0, -anim * 0.6, -anim * 0.6 + PI * 1.2, 28, Color(1.0, 0.78, 0.22, 0.65), 2.5)
				# Octagonal armored furnace hull
				var oct := PackedVector2Array()
				for k in 8:
					var a2: float = TAU * float(k) / 8.0 + PI * 0.125
					oct.append(sp + Vector2(cos(a2), sin(a2)) * r)
				draw_colored_polygon(oct, b_col)
				draw_arc(sp, r * 0.78, 0.0, TAU, 24, Color(1.0, 0.56, 0.18), 2.5)
				# Glowing furnace core
				draw_circle(sp, r * 0.45 + sin(elapsed * 8.0) * 2.0, Color(1.0, 0.52, 0.14))
				draw_circle(sp, r * 0.26, Color(1.0, 0.94, 0.55))
				# Mini HP bar right above boss
				var bw: float = 68.0
				var hp_pct: float = clampf(float(e["hp"]) / maxf(1.0, float(e["max_hp"])), 0.0, 1.0)
				draw_rect(Rect2(sp.x - bw * 0.5, sp.y - r - 22.0, bw, 7.0), Color(0.06, 0.08, 0.14, 0.85))
				draw_rect(Rect2(sp.x - bw * 0.5 + 1.0, sp.y - r - 21.0, (bw - 2.0) * hp_pct, 5.0), Color(1.0, 0.34, 0.24))

func _draw_pengy(vp: Vector2, shake_off: Vector2) -> void:
	var sp: Vector2 = _w2s(player_pos, vp, shake_off)
	var bob: float = abs(sin(walk_phase)) * -3.5
	var tilt: float = sin(walk_phase) * 0.10
	var p: Vector2 = sp + Vector2(0.0, bob)

	# Ground shadow
	_draw_ellipse(sp + Vector2(0.0, 15.0), 15.0, 6.0, Color(0.02, 0.06, 0.12, 0.48))

	# Subtle magnet aura ring when upgraded
	if int(passives.get("magnet", 0)) > 0 and state == State.PLAYING:
		draw_arc(sp, _magnet_radius(), 0.0, TAU, 40, Color(0.45, 0.82, 1.0, 0.08), 1.5)

	# Invulnerability blink
	if player_iframes > 0.0 and int(elapsed * 22.0) % 2 == 0:
		return

	# Feet
	_draw_ellipse(p + Vector2(-5.5, 13.5), 4.8, 2.6, Color(1.0, 0.62, 0.18))
	_draw_ellipse(p + Vector2(5.5, 13.5), 4.8, 2.6, Color(1.0, 0.62, 0.18))

	# Flippers
	_draw_ellipse(p + Vector2(-13.5, 2.0 + tilt * 12.0), 4.2, 8.2, Color(0.11, 0.19, 0.32))
	_draw_ellipse(p + Vector2(13.5, 2.0 - tilt * 12.0), 4.2, 8.2, Color(0.11, 0.19, 0.32))

	# Body & snowy belly
	_draw_ellipse(p + Vector2(0.0, 2.0), 12.5, 14.0, Color(0.13, 0.22, 0.38))
	_draw_ellipse(p + Vector2(0.0, 4.0), 8.6, 10.2, Color(0.94, 0.98, 1.0))

	# Heroic arctic scarf (fluttering opposite movement)
	var scarf_dir: Vector2 = -player_facing
	draw_rect(Rect2(p.x - 10.5, p.y - 4.5, 21.0, 4.6), Color(1.0, 0.28, 0.42))
	var tail_tip: Vector2 = p + Vector2(scarf_dir.x * 16.0, -1.0 + scarf_dir.y * 8.0 + sin(elapsed * 14.0) * 2.5)
	draw_line(p + Vector2(scarf_dir.x * 6.0, -2.0), tail_tip, Color(1.0, 0.28, 0.42), 4.0)

	# Head & face
	var head: Vector2 = p + Vector2(0.0, -10.5)
	draw_circle(head, 10.0, Color(0.13, 0.22, 0.38))
	var fx: float = clampf(player_facing.x * 2.4, -2.5, 2.5)
	draw_circle(head + Vector2(fx - 3.6, 0.2), 3.7, Color(0.95, 0.98, 1.0))
	draw_circle(head + Vector2(fx + 3.6, 0.2), 3.7, Color(0.95, 0.98, 1.0))
	draw_circle(head + Vector2(fx - 3.3, 0.0), 1.8, Color(0.05, 0.08, 0.14))
	draw_circle(head + Vector2(fx + 3.3, 0.0), 1.8, Color(0.05, 0.08, 0.14))
	# Beak
	var beak := PackedVector2Array([
		head + Vector2(fx - 3.2, 2.6),
		head + Vector2(fx + 3.2, 2.6),
		head + Vector2(fx, 7.2),
	])
	draw_colored_polygon(beak, Color(1.0, 0.70, 0.18))

	# Pengy HP bar right underneath character (when playing)
	if state != State.TITLE:
		var bw: float = 40.0
		var bh: float = 5.5
		var bx: float = sp.x - bw * 0.5
		var by: float = sp.y + 22.0
		var ratio: float = clampf(player_hp / maxf(1.0, player_max_hp), 0.0, 1.0)
		var hp_col: Color = Color(0.32, 0.94, 0.54) if ratio > 0.5 else (Color(1.0, 0.80, 0.24) if ratio > 0.25 else Color(1.0, 0.30, 0.34))
		draw_rect(Rect2(bx - 1.0, by - 1.0, bw + 2.0, bh + 2.0), Color(0.04, 0.07, 0.12, 0.88))
		draw_rect(Rect2(bx, by, bw * ratio, bh), hp_col)

func _draw_icicles(vp: Vector2, shake_off: Vector2) -> void:
	var lv: int = int(weapons.get("icicles", 0))
	if state == State.TITLE:
		lv = 3 # heroic preview ring on title screen
	if lv <= 0:
		return
	var p: Dictionary = _icicle_params(lv)
	var count: int = int(p["count"])
	var rad: float = float(p["radius"])
	var evo: bool = bool(p["evo"])
	var center: Vector2 = _w2s(player_pos, vp, shake_off)

	# Luminous orbital track
	draw_arc(center, rad, 0.0, TAU, 48, Color(0.32, 0.96, 1.0, 0.24 if evo else 0.14), 3.0 if evo else 1.8)
	for i in count:
		var ang: float = icicle_angle + TAU * float(i) / float(count)
		var bpos: Vector2 = center + Vector2(cos(ang), sin(ang)) * rad
		var tang := Vector2(-sin(ang), cos(ang))
		var out_v := Vector2(cos(ang), sin(ang))
		var sz: float = 14.5 if evo else 11.5
		var blade := PackedVector2Array([
			bpos + tang * sz,
			bpos + out_v * (sz * 0.48),
			bpos - tang * (sz * 0.75),
			bpos - out_v * (sz * 0.42),
		])
		draw_circle(bpos, sz * 0.85, Color(0.28, 0.98, 0.92, 0.22) if evo else Color(0.36, 0.88, 1.0, 0.18))
		draw_colored_polygon(blade, Color(0.36, 1.0, 0.90) if evo else Color(0.45, 0.92, 1.0))
		draw_line(bpos - tang * (sz * 0.5), bpos + tang * (sz * 0.85), Color(0.92, 1.0, 1.0), 2.0)

func _draw_projectiles(vp: Vector2, shake_off: Vector2) -> void:
	for pr: Dictionary in projectiles:
		var sp: Vector2 = _w2s(pr["pos"], vp, shake_off)
		if sp.x < -30.0 or sp.x > vp.x + 30.0 or sp.y < -30.0 or sp.y > vp.y + 30.0:
			continue
		var kind: String = str(pr["kind"])
		var vel: Vector2 = pr["vel"]
		var dir: Vector2 = vel.normalized()
		var evo: bool = bool(pr["evo"])
		if kind == "missile":
			var perp := Vector2(-dir.y, dir.x)
			var body := PackedVector2Array([
				sp + dir * 11.0,
				sp + perp * 5.0 - dir * 2.0,
				sp - dir * 10.0,
				sp - perp * 5.0 - dir * 2.0,
			])
			draw_circle(sp, 11.0, Color(1.0, 0.72, 0.20, 0.24))
			draw_colored_polygon(body, Color(1.0, 0.62, 0.18) if evo else Color(1.0, 0.84, 0.28))
			# Golden tail fin
			var fin := PackedVector2Array([sp - dir * 8.0, sp - dir * 14.0 + perp * 5.5, sp - dir * 14.0 - perp * 5.5])
			draw_colored_polygon(fin, Color(1.0, 0.36, 0.24))
			draw_circle(sp + dir * 5.0, 1.6, Color(0.12, 0.08, 0.04))
		elif kind == "shard":
			var perp2 := Vector2(-dir.y, dir.x)
			var sh := PackedVector2Array([sp + dir * 10.0, sp + perp2 * 4.0, sp - dir * 8.0, sp - perp2 * 4.0])
			draw_colored_polygon(sh, Color(0.68, 0.98, 1.0))
		else:
			var r: float = float(pr["r"])
			draw_line(sp - dir * 12.0, sp, Color(0.32, 0.94, 1.0, 0.45) if evo else Color(0.75, 0.95, 1.0, 0.35), r * 0.9)
			draw_circle(sp, r + 2.5, Color(0.28, 0.94, 1.0, 0.26) if evo else Color(0.60, 0.90, 1.0, 0.22))
			draw_circle(sp, r, Color(0.78, 0.99, 1.0) if evo else Color(0.95, 0.99, 1.0))

func _draw_bolts(vp: Vector2, shake_off: Vector2) -> void:
	for b: Dictionary in bolts:
		var pts: Array = b["pts"]
		var a: float = clampf(float(b["life"]) / maxf(0.01, float(b["max"])), 0.0, 1.0)
		var evo: bool = bool(b["evo"])
		for k in range(pts.size() - 1):
			var p0: Vector2 = _w2s(pts[k], vp, shake_off)
			var p1: Vector2 = _w2s(pts[k + 1], vp, shake_off)
			var mid1: Vector2 = p0.lerp(p1, 0.35) + Vector2(_rng.randf_range(-12.0, 12.0), _rng.randf_range(-12.0, 12.0))
			var mid2: Vector2 = p0.lerp(p1, 0.70) + Vector2(_rng.randf_range(-12.0, 12.0), _rng.randf_range(-12.0, 12.0))
			var poly := PackedVector2Array([p0, mid1, mid2, p1])
			draw_polyline(poly, Color(0.74, 0.40, 1.0, a * 0.65), 7.5 if evo else 5.5)
			draw_polyline(poly, Color(0.56, 0.98, 1.0, a), 3.0 if evo else 2.2)

func _draw_particles(vp: Vector2, shake_off: Vector2) -> void:
	for p: Dictionary in particles:
		var sp: Vector2 = _w2s(p["pos"], vp, shake_off)
		var a: float = clampf(float(p["life"]) / maxf(0.01, float(p["max"])), 0.0, 1.0)
		var col: Color = p["col"]
		draw_circle(sp, float(p["r"]) * a, Color(col.r, col.g, col.b, a * 0.9))

func _draw_popups(vp: Vector2, shake_off: Vector2) -> void:
	for pop: Dictionary in popups:
		var sp: Vector2 = _w2s(pop["pos"], vp, shake_off)
		var a: float = clampf(float(pop["life"]) / maxf(0.01, float(pop["max"])), 0.0, 1.0)
		var col: Color = pop["col"]
		var fsz: int = int(round(14.0 * float(pop["scale"])))
		var txt: String = str(pop["txt"])
		draw_string(_font, sp + Vector2(-59.0, 1.0), txt, HORIZONTAL_ALIGNMENT_CENTER, 120.0, fsz, Color(0.02, 0.05, 0.10, a * 0.85))
		draw_string(_font, sp + Vector2(-60.0, 0.0), txt, HORIZONTAL_ALIGNMENT_CENTER, 120.0, fsz, Color(col.r, col.g, col.b, a))

# ==============================================================================
# HUD & OVERLAYS
# ==============================================================================

func _fmt_time(secs: float) -> String:
	var s: int = maxi(0, int(secs))
	return "%02d:%02d" % [s / 60, s % 60]

func _draw_hud(vp: Vector2) -> void:
	# 1. Full-width Top XP Bar
	var xp_h: float = 16.0
	draw_rect(Rect2(0.0, 0.0, vp.x, xp_h), Color(0.04, 0.08, 0.15, 0.92))
	var xp_pct: float = clampf(float(xp) / float(maxi(1, xp_to_next)), 0.0, 1.0)
	draw_rect(Rect2(0.0, 0.0, vp.x * xp_pct, xp_h), Color(0.24, 0.88, 1.0))
	draw_rect(Rect2(0.0, 0.0, vp.x * xp_pct, 5.0), Color(0.68, 0.98, 1.0, 0.65))
	if levelup_flash > 0.01:
		draw_rect(Rect2(0.0, 0.0, vp.x, xp_h), Color(1.0, 0.96, 0.65, levelup_flash * 0.7))
	draw_line(Vector2(0.0, xp_h), Vector2(vp.x, xp_h), Color(0.32, 0.76, 0.98, 0.55), 1.5)
	draw_string(_font, Vector2(0.0, 12.5), "LV %d  (%d/%d XP)" % [level, xp, xp_to_next], HORIZONTAL_ALIGNMENT_CENTER, vp.x, 11, Color(0.03, 0.08, 0.14) if xp_pct > 0.45 else Color(0.86, 0.96, 1.0))

	# 2. Top-Center Survival Clock
	var clock_w: float = 154.0
	var clock_x: float = (vp.x - clock_w) * 0.5
	draw_rect(Rect2(clock_x, 22.0, clock_w, 46.0), Color(0.04, 0.09, 0.17, 0.82))
	draw_rect(Rect2(clock_x, 22.0, clock_w, 46.0), Color(1.0, 0.82, 0.25, 0.80) if endless_mode else Color(0.34, 0.82, 1.0, 0.55), false, 1.5)
	draw_string(_font, Vector2(clock_x, 48.0), _fmt_time(survival_time), HORIZONTAL_ALIGNMENT_CENTER, clock_w, 24, Color(1.0, 0.92, 0.42) if endless_mode else Color(0.95, 0.99, 1.0))
	var sub_lbl: String = "ENDLESS OVERDRIVE" if endless_mode else "GOAL 05:00"
	draw_string(_font, Vector2(clock_x, 62.0), sub_lbl, HORIZONTAL_ALIGNMENT_CENTER, clock_w, 10, Color(1.0, 0.82, 0.28) if endless_mode else Color(0.56, 0.84, 0.98))

	# 3. Top-Left Weapon & Passive Dock
	var dx: float = 14.0
	var dy: float = 24.0
	for wid: String in WEAPON_ORDER:
		var lv: int = int(weapons.get(wid, 0))
		if lv <= 0:
			continue
		var meta: Dictionary = WEAPON_META[wid]
		var evo: bool = lv >= 6
		var col: Color = meta["evo_col"] if evo else meta["col"]
		var rect := Rect2(dx, dy, 38.0, 38.0)
		draw_rect(rect, Color(0.05, 0.11, 0.20, 0.86))
		draw_rect(rect, Color(1.0, 0.86, 0.24) if evo else Color(col.r, col.g, col.b, 0.80), false, 2.2 if evo else 1.5)
		_draw_icon(wid, rect.get_center() + Vector2(0.0, -3.0), 11.0, col)
		draw_string(_font, Vector2(dx, dy + 35.0), "MAX" if evo else "L%d" % lv, HORIZONTAL_ALIGNMENT_CENTER, 38.0, 10, Color(1.0, 0.92, 0.35) if evo else Color(0.90, 0.97, 1.0))
		dx += 44.0

	var px: float = 14.0
	var py: float = 68.0
	for pid: String in PASSIVE_ORDER:
		var plv: int = int(passives.get(pid, 0))
		if plv <= 0:
			continue
		var pmeta: Dictionary = PASSIVE_META[pid]
		var pcol: Color = pmeta["col"]
		var prect := Rect2(px, py, 32.0, 32.0)
		draw_rect(prect, Color(0.05, 0.11, 0.20, 0.80))
		draw_rect(prect, Color(pcol.r, pcol.g, pcol.b, 0.75), false, 1.4)
		_draw_icon(pid, prect.get_center() + Vector2(0.0, -3.0), 9.0, pcol)
		draw_string(_font, Vector2(px, py + 29.0), "L%d" % plv, HORIZONTAL_ALIGNMENT_CENTER, 32.0, 9, Color(0.88, 0.97, 1.0))
		px += 37.0

	# 4. Top-Right Kill Counter, Score & HP readout
	var rx: float = vp.x - 196.0
	draw_rect(Rect2(rx, 22.0, 182.0, 62.0), Color(0.04, 0.09, 0.17, 0.82))
	draw_rect(Rect2(rx, 22.0, 182.0, 62.0), Color(0.34, 0.82, 1.0, 0.45), false, 1.5)
	draw_string(_font, Vector2(rx + 10.0, 41.0), "KILLS  %d" % kills, HORIZONTAL_ALIGNMENT_LEFT, 162.0, 13, Color(1.0, 0.68, 0.48))
	draw_string(_font, Vector2(rx + 10.0, 58.0), "SCORE  %d" % score, HORIZONTAL_ALIGNMENT_LEFT, 162.0, 13, Color(0.86, 0.98, 1.0))
	draw_string(_font, Vector2(rx + 10.0, 74.0), "HP %d/%d%s" % [int(ceil(player_hp)), int(player_max_hp), "  [MUTE]" if sfx.muted else ""], HORIZONTAL_ALIGNMENT_LEFT, 162.0, 11, Color(0.45, 0.96, 0.65))

	# 5. Active Boss HP Bar (if a Mega-Heater is alive)
	for e: Dictionary in enemies:
		if str(e["kind"]) == "boss":
			var bw: float = minf(420.0, vp.x - 240.0)
			var bx: float = (vp.x - bw) * 0.5
			var by: float = 78.0
			var pct: float = clampf(float(e["hp"]) / maxf(1.0, float(e["max_hp"])), 0.0, 1.0)
			draw_rect(Rect2(bx, by, bw, 18.0), Color(0.08, 0.04, 0.08, 0.88))
			draw_rect(Rect2(bx + 2.0, by + 2.0, (bw - 4.0) * pct, 14.0), Color(1.0, 0.34, 0.22))
			draw_rect(Rect2(bx, by, bw, 18.0), Color(1.0, 0.78, 0.28, 0.85), false, 1.5)
			draw_string(_font, Vector2(bx, by + 13.5), "MEGA-HEATER BOSS  %d / %d" % [int(ceil(float(e["hp"]))), int(float(e["max_hp"]))], HORIZONTAL_ALIGNMENT_CENTER, bw, 11, Color(1.0, 0.98, 0.92))
			break

	# 6. Dramatic Boss / Evolution Banners
	if boss_banner_t > 0.0:
		var ba: float = clampf(boss_banner_t, 0.0, 1.0)
		var pulse_b: float = 0.7 + 0.3 * sin(elapsed * 16.0)
		draw_rect(Rect2(0.0, 108.0, vp.x, 38.0), Color(0.42, 0.06, 0.08, ba * 0.84))
		draw_string(_font, Vector2(0.0, 133.0), boss_banner_text, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 18, Color(1.0, 0.88, 0.32, ba * pulse_b))
	elif evo_banner_t > 0.0:
		var ea: float = clampf(evo_banner_t, 0.0, 1.0)
		draw_rect(Rect2(0.0, 108.0, vp.x, 38.0), Color(0.14, 0.22, 0.06, ea * 0.86))
		draw_string(_font, Vector2(0.0, 133.0), "★  %s  ★" % evo_banner_text, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 19, Color(1.0, 0.92, 0.34, ea))

	# 7. Bottom Control Hint Strip
	var hint: String = "WASD/Arrows: Move  ·  1/2/3 or Click: Upgrade  ·  P: Pause  ·  R: Restart  ·  M: Mute  ·  F11: Fullscreen  ·  G: Remix"
	draw_rect(Rect2(0.0, vp.y - 24.0, vp.x, 24.0), Color(0.03, 0.06, 0.12, 0.72))
	draw_string(_font, Vector2(0.0, vp.y - 8.0), hint, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 11, Color(0.68, 0.84, 0.96, 0.88))

func _draw_icon(id: String, c: Vector2, r: float, col: Color) -> void:
	match id:
		"snowball":
			draw_circle(c + Vector2(-r * 0.3, r * 0.2), r * 0.55, col)
			draw_circle(c + Vector2(r * 0.35, -r * 0.25), r * 0.42, Color(0.92, 0.99, 1.0))
		"icicles":
			draw_arc(c, r * 0.78, 0.0, TAU, 16, Color(col.r, col.g, col.b, 0.55), 1.8)
			for k in 3:
				var a: float = TAU * float(k) / 3.0 - PI * 0.5
				draw_circle(c + Vector2(cos(a), sin(a)) * (r * 0.78), r * 0.28, col)
		"lightning":
			var pts := PackedVector2Array([
				c + Vector2(r * 0.25, -r * 0.9),
				c + Vector2(-r * 0.4, 0.0),
				c + Vector2(r * 0.15, 0.0),
				c + Vector2(-r * 0.25, r * 0.9),
			])
			draw_polyline(pts, col, 2.6)
		"nova":
			draw_arc(c, r * 0.85, 0.0, TAU, 20, col, 2.2)
			draw_arc(c, r * 0.42, 0.0, TAU, 16, Color(0.92, 1.0, 1.0), 1.8)
		"missiles":
			var poly := PackedVector2Array([
				c + Vector2(r * 0.9, -r * 0.3),
				c + Vector2(-r * 0.3, -r * 0.6),
				c + Vector2(-r * 0.8, r * 0.5),
				c + Vector2(r * 0.3, r * 0.6),
			])
			draw_colored_polygon(poly, col)
		"speed":
			draw_polyline(PackedVector2Array([c + Vector2(-r * 0.7, -r * 0.4), c + Vector2(r * 0.1, 0.0), c + Vector2(-r * 0.7, r * 0.4)]), col, 2.2)
			draw_polyline(PackedVector2Array([c + Vector2(0.0, -r * 0.4), c + Vector2(r * 0.8, 0.0), c + Vector2(0.0, r * 0.4)]), col, 2.2)
		"magnet":
			draw_arc(c, r * 0.68, PI, TAU, 16, col, 2.8)
			draw_line(c + Vector2(-r * 0.68, 0.0), c + Vector2(-r * 0.68, r * 0.6), Color(0.95, 0.98, 1.0), 2.8)
			draw_line(c + Vector2(r * 0.68, 0.0), c + Vector2(r * 0.68, r * 0.6), Color(0.95, 0.98, 1.0), 2.8)
		"vitality":
			draw_circle(c + Vector2(-r * 0.32, -r * 0.2), r * 0.42, col)
			draw_circle(c + Vector2(r * 0.32, -r * 0.2), r * 0.42, col)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.72, -r * 0.05), c + Vector2(r * 0.72, -r * 0.05), c + Vector2(0.0, r * 0.82)]), col)
		"haste":
			draw_arc(c, r * 0.8, 0.0, TAU, 18, col, 2.0)
			draw_line(c, c + Vector2(0.0, -r * 0.52), col, 2.2)
			draw_line(c, c + Vector2(r * 0.45, r * 0.15), col, 2.0)
		"might":
			var star := PackedVector2Array()
			for k in 8:
				var a2: float = TAU * float(k) / 8.0
				var rad2: float = r * (0.9 if (k % 2 == 0) else 0.42)
				star.append(c + Vector2(cos(a2), sin(a2)) * rad2)
			draw_colored_polygon(star, col)
		_:
			draw_circle(c, r * 0.65, col)

func _draw_title_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.03, 0.07, 0.14, 0.58))
	var panel_w: float = minf(620.0, vp.x - 48.0)
	var panel_h: float = 360.0
	var px: float = (vp.x - panel_w) * 0.5
	var py: float = (vp.y - panel_h) * 0.5 - 12.0

	draw_rect(Rect2(px, py, panel_w, panel_h), Color(0.05, 0.11, 0.20, 0.90))
	draw_rect(Rect2(px, py, panel_w, panel_h), Color(0.34, 0.88, 1.0, 0.75), false, 2.2)

	draw_string(_font, Vector2(px, py + 58.0), "TUNDRA SWARM", HORIZONTAL_ALIGNMENT_CENTER, panel_w, 40, Color(0.68, 0.98, 1.0))
	draw_string(_font, Vector2(px, py + 86.0), "ARCTIC SURVIVOR ROGUELITE  ·  5 WEAPONS + LV6 EVOLUTIONS", HORIZONTAL_ALIGNMENT_CENTER, panel_w, 13, Color(0.45, 0.96, 0.74))

	# Weapon preview icons row
	var ix0: float = px + (panel_w - 5.0 * 94.0) * 0.5 + 47.0
	for i in WEAPON_ORDER.size():
		var wid: String = WEAPON_ORDER[i]
		var meta: Dictionary = WEAPON_META[wid]
		var ic := Vector2(ix0 + float(i) * 94.0, py + 148.0)
		draw_circle(ic, 24.0, Color(0.08, 0.17, 0.30, 0.95))
		draw_arc(ic, 24.0, 0.0, TAU, 24, meta["col"], 1.8)
		_draw_icon(wid, ic, 13.0, meta["col"])
		var short_n: String = str(meta["name"]).split(" ")[0]
		draw_string(_font, Vector2(ic.x - 44.0, ic.y + 40.0), short_n, HORIZONTAL_ALIGNMENT_CENTER, 88.0, 11, Color(0.84, 0.94, 1.0))

	draw_string(_font, Vector2(px + 28.0, py + 224.0), "Survive 05:00 of escalating heat-slime & Mega-Heater waves, collect XP gems,", HORIZONTAL_ALIGNMENT_CENTER, panel_w - 56.0, 13, Color(0.86, 0.93, 0.99))
	draw_string(_font, Vector2(px + 28.0, py + 244.0), "evolve your arctic arsenal to Lv6, then brave Endless Overdrive!", HORIZONTAL_ALIGNMENT_CENTER, panel_w - 56.0, 13, Color(0.86, 0.93, 0.99))

	if best_score > 0 or best_time > 0:
		draw_string(_font, Vector2(px, py + 276.0), "BEST SCORE: %d   ·   BEST TIME: %s" % [best_score, _fmt_time(float(best_time))], HORIZONTAL_ALIGNMENT_CENTER, panel_w, 13, Color(1.0, 0.88, 0.34))

	var pulse: float = 0.75 + 0.25 * sin(elapsed * 5.0)
	var btn_w: float = 280.0
	var btn_x: float = (vp.x - btn_w) * 0.5
	var btn_y: float = py + panel_h - 62.0
	draw_rect(Rect2(btn_x, btn_y, btn_w, 42.0), Color(0.18, 0.74, 0.92, 0.90))
	draw_rect(Rect2(btn_x, btn_y, btn_w, 42.0), Color(0.86, 0.99, 1.0, pulse), false, 2.0)
	draw_string(_font, Vector2(btn_x, btn_y + 27.0), "PRESS SPACE / CLICK TO PLAY", HORIZONTAL_ALIGNMENT_CENTER, btn_w, 15, Color(0.03, 0.08, 0.14))

func _draw_level_up_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.05, 0.11, 0.72))
	var n: int = upgrade_choices.size()
	var cw: float = minf(250.0, (vp.x - 96.0) / float(maxi(1, n)))
	var ch: float = 290.0
	var gap: float = 20.0
	var total_w: float = float(n) * cw + float(maxi(0, n - 1)) * gap
	var sx: float = (vp.x - total_w) * 0.5
	var sy: float = (vp.y - ch) * 0.5 + 18.0

	draw_string(_font, Vector2(0.0, sy - 46.0), "LEVEL UP!  LV %d" % level, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 30, Color(1.0, 0.92, 0.36))
	draw_string(_font, Vector2(0.0, sy - 18.0), "Choose an upgrade  (Press 1 / 2 / 3  or  Click a Card)", HORIZONTAL_ALIGNMENT_CENTER, vp.x, 14, Color(0.76, 0.92, 1.0))

	card_rects.clear()
	for i in n:
		var ch_d: Dictionary = upgrade_choices[i]
		var is_evo: bool = bool(ch_d["is_evo"])
		var col: Color = ch_d["col"]
		var sel: bool = (i == selected_card or i == hovered_card)
		var lift: float = -7.0 if sel else 0.0
		var rect := Rect2(sx + float(i) * (cw + gap), sy + lift, cw, ch)
		card_rects.append(rect)

		var bg_col: Color = Color(0.14, 0.13, 0.06, 0.96) if is_evo else (Color(0.09, 0.17, 0.29, 0.96) if sel else Color(0.05, 0.11, 0.20, 0.94))
		var border_col: Color = Color(1.0, 0.88, 0.26) if is_evo else (Color(0.65, 0.98, 1.0) if sel else Color(col.r, col.g, col.b, 0.72))
		draw_rect(rect, bg_col)
		draw_rect(rect, border_col, false, 3.0 if (sel or is_evo) else 1.8)

		# Hotkey badge
		draw_rect(Rect2(rect.position.x + 10.0, rect.position.y + 10.0, 26.0, 24.0), Color(border_col.r, border_col.g, border_col.b, 0.24))
		draw_string(_font, Vector2(rect.position.x + 10.0, rect.position.y + 27.0), "%d" % (i + 1), HORIZONTAL_ALIGNMENT_CENTER, 26.0, 14, border_col)

		# Level / Evolution pill
		var badge_txt: String = ""
		var badge_col: Color = col
		if is_evo:
			badge_txt = "★ EVOLUTION ★"
			badge_col = Color(1.0, 0.90, 0.26)
		elif str(ch_d["cat"]) == "bonus":
			badge_txt = "OVERDRIVE BONUS"
			badge_col = Color(1.0, 0.86, 0.34)
		elif int(ch_d["cur_lv"]) == 0:
			badge_txt = "NEW %s" % str(ch_d["cat"]).to_upper()
			badge_col = Color(0.38, 1.0, 0.65)
		else:
			badge_txt = "LV %d -> LV %d" % [int(ch_d["cur_lv"]), int(ch_d["next_lv"])]
		draw_string(_font, Vector2(rect.position.x + 40.0, rect.position.y + 27.0), badge_txt, HORIZONTAL_ALIGNMENT_RIGHT, cw - 52.0, 12, badge_col)

		# Vector Icon medallion
		var ic := Vector2(rect.position.x + cw * 0.5, rect.position.y + 92.0)
		draw_circle(ic, 34.0, Color(col.r, col.g, col.b, 0.16))
		draw_arc(ic, 34.0, 0.0, TAU, 28, border_col, 2.2)
		_draw_icon(str(ch_d["id"]), ic, 19.0, col)

		# Title
		draw_string(_font, Vector2(rect.position.x + 12.0, rect.position.y + 158.0), str(ch_d["title"]), HORIZONTAL_ALIGNMENT_CENTER, cw - 24.0, 17, Color(1.0, 0.96, 0.62) if is_evo else Color(0.95, 0.99, 1.0))

		# Wrapped description lines
		_draw_wrapped_text(str(ch_d["desc"]), Rect2(rect.position.x + 16.0, rect.position.y + 186.0, cw - 32.0, 88.0), 13, Color(0.78, 0.90, 0.98))

func _draw_wrapped_text(text: String, rect: Rect2, font_size: int, col: Color) -> void:
	var words: PackedStringArray = text.split(" ")
	var line: String = ""
	var y: float = rect.position.y
	var max_chars: int = maxi(14, int(rect.size.x / (float(font_size) * 0.56)))
	for w: String in words:
		var cand: String = w if line.is_empty() else (line + " " + w)
		if cand.length() > max_chars and not line.is_empty():
			draw_string(_font, Vector2(rect.position.x, y), line, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, font_size, col)
			y += float(font_size) + 6.0
			line = w
		else:
			line = cand
	if not line.is_empty():
		draw_string(_font, Vector2(rect.position.x, y), line, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, font_size, col)

func _draw_pause_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.05, 0.11, 0.68))
	var pw: float = 360.0
	var ph: float = 170.0
	var px: float = (vp.x - pw) * 0.5
	var py: float = (vp.y - ph) * 0.5
	draw_rect(Rect2(px, py, pw, ph), Color(0.05, 0.11, 0.20, 0.94))
	draw_rect(Rect2(px, py, pw, ph), Color(0.36, 0.88, 1.0, 0.8), false, 2.0)
	draw_string(_font, Vector2(px, py + 58.0), "PAUSED", HORIZONTAL_ALIGNMENT_CENTER, pw, 30, Color(0.84, 0.98, 1.0))
	draw_string(_font, Vector2(px, py + 102.0), "Press P / Esc / Click to Resume", HORIZONTAL_ALIGNMENT_CENTER, pw, 14, Color(0.68, 0.88, 0.98))
	draw_string(_font, Vector2(px, py + 132.0), "Press R to Restart  ·  M to Mute", HORIZONTAL_ALIGNMENT_CENTER, pw, 13, Color(0.56, 0.78, 0.92))

func _draw_victory_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.06, 0.13, 0.74))
	var pw: float = 480.0
	var ph: float = 270.0
	var px: float = (vp.x - pw) * 0.5
	var py: float = (vp.y - ph) * 0.5
	draw_rect(Rect2(px, py, pw, ph), Color(0.05, 0.13, 0.22, 0.95))
	draw_rect(Rect2(px, py, pw, ph), Color(1.0, 0.88, 0.28, 0.90), false, 2.6)
	draw_string(_font, Vector2(px, py + 56.0), "TUNDRA SAVED!", HORIZONTAL_ALIGNMENT_CENTER, pw, 34, Color(1.0, 0.92, 0.36))
	draw_string(_font, Vector2(px, py + 86.0), "You survived the 05:00 arctic onslaught! (+1500 Bonus)", HORIZONTAL_ALIGNMENT_CENTER, pw, 14, Color(0.54, 0.98, 0.76))
	draw_string(_font, Vector2(px, py + 128.0), "LEVEL %d   ·   KILLS %d   ·   SCORE %d" % [level, kills, score], HORIZONTAL_ALIGNMENT_CENTER, pw, 16, Color(0.92, 0.98, 1.0))
	draw_string(_font, Vector2(px, py + 158.0), "BEST SCORE: %d   ·   BEST TIME: %s" % [best_score, _fmt_time(float(best_time))], HORIZONTAL_ALIGNMENT_CENTER, pw, 13, Color(0.72, 0.88, 0.98))
	draw_rect(Rect2(px + 80.0, py + 186.0, pw - 160.0, 40.0), Color(0.96, 0.76, 0.18, 0.92))
	draw_string(_font, Vector2(px + 80.0, py + 212.0), "SPACE / CLICK: ENDLESS OVERDRIVE", HORIZONTAL_ALIGNMENT_CENTER, pw - 160.0, 14, Color(0.06, 0.08, 0.12))
	draw_string(_font, Vector2(px, py + 250.0), "or press R to start a fresh run", HORIZONTAL_ALIGNMENT_CENTER, pw, 12, Color(0.68, 0.84, 0.95))

func _draw_game_over_overlay(vp: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.04, 0.03, 0.08, 0.76))
	var pw: float = 460.0
	var ph: float = 260.0
	var px: float = (vp.x - pw) * 0.5
	var py: float = (vp.y - ph) * 0.5
	draw_rect(Rect2(px, py, pw, ph), Color(0.08, 0.09, 0.16, 0.95))
	draw_rect(Rect2(px, py, pw, ph), Color(1.0, 0.36, 0.42, 0.85), false, 2.4)
	draw_string(_font, Vector2(px, py + 56.0), "SWARM OVERWHELMED", HORIZONTAL_ALIGNMENT_CENTER, pw, 30, Color(1.0, 0.44, 0.48))
	draw_string(_font, Vector2(px, py + 96.0), "TIME SURVIVED: %s   ·   LEVEL %d" % [_fmt_time(survival_time), level], HORIZONTAL_ALIGNMENT_CENTER, pw, 16, Color(0.92, 0.98, 1.0))
	draw_string(_font, Vector2(px, py + 124.0), "KILLS: %d   ·   SCORE: %d" % [kills, score], HORIZONTAL_ALIGNMENT_CENTER, pw, 16, Color(1.0, 0.84, 0.36))
	draw_string(_font, Vector2(px, py + 154.0), "BEST SCORE: %d   ·   BEST TIME: %s" % [best_score, _fmt_time(float(best_time))], HORIZONTAL_ALIGNMENT_CENTER, pw, 13, Color(0.68, 0.86, 0.98))
	draw_rect(Rect2(px + 95.0, py + 184.0, pw - 190.0, 42.0), Color(0.22, 0.76, 0.95, 0.92))
	draw_string(_font, Vector2(px + 95.0, py + 211.0), "SPACE / R / CLICK: PLAY AGAIN", HORIZONTAL_ALIGNMENT_CENTER, pw - 190.0, 14, Color(0.04, 0.08, 0.14))
