extends Node
## Procedural retro/arcade sound synthesizer for PengyOS Godot games.
## Generates crisp 16-bit PCM AudioStreamWAV buffers in memory — zero asset
## files needed, zero import cache required on read-only /usr.

const SAMPLE_RATE := 22050

var muted := false
var _pool: Array[AudioStreamPlayer] = []
var _cache: Dictionary = {}
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		var app_name: String = str(ProjectSettings.get_setting("application/config/name", ""))
		if not app_name.is_empty():
			DisplayServer.window_set_title.call_deferred(app_name)
	_rng.seed = 0x50454E47
	for _i in 8:
		var p := AudioStreamPlayer.new()
		p.volume_db = -8.0
		add_child(p)
		_pool.append(p)

func _play_stream(stream: AudioStreamWAV, volume_db: float = -8.0, pitch: float = 1.0) -> void:
	if muted or DisplayServer.get_name() == "headless":
		return
	for p in _pool:
		if not p.playing:
			p.stream = stream
			p.volume_db = volume_db
			p.pitch_scale = pitch
			p.play()
			return
	# All voices busy: steal oldest
	var p := _pool[0]
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()

func _make_wave(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		var v := int(clampf(samples[i], -1.0, 1.0) * 32767.0)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	return wav

func _synth_sweep(f0: float, f1: float, dur: float, wave_type: String = "sine", vol: float = 0.5, noise_mix: float = 0.0) -> AudioStreamWAV:
	var n := maxi(1, int(dur * SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	for i in n:
		var t := float(i) / float(n)
		var freq := lerpf(f0, f1, t)
		phase += TAU * freq / float(SAMPLE_RATE)
		var s := 0.0
		match wave_type:
			"square":
				s = 1.0 if sin(phase) >= 0.0 else -1.0
			"tri":
				s = 2.0 / PI * asin(sin(phase))
			"saw":
				s = 2.0 * (fmod(phase / TAU, 1.0)) - 1.0
			"noise":
				s = _rng.randf_range(-1.0, 1.0)
			_:
				s = sin(phase)
		if noise_mix > 0.0:
			s = lerpf(s, _rng.randf_range(-1.0, 1.0), noise_mix)
		var env := minf(1.0, t * 25.0) * pow(1.0 - t, 1.6)
		out[i] = s * env * vol
	return _make_wave(out)

func _synth_notes(freqs: Array, note_dur: float, wave_type: String = "tri", vol: float = 0.45) -> AudioStreamWAV:
	var per := maxi(1, int(note_dur * SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(per * freqs.size())
	var idx := 0
	for f in freqs:
		var phase := 0.0
		for i in per:
			var t := float(i) / float(per)
			phase += TAU * float(f) / float(SAMPLE_RATE)
			var s := 0.0
			match wave_type:
				"square":
					s = 1.0 if sin(phase) >= 0.0 else -1.0
				"tri":
					s = 2.0 / PI * asin(sin(phase))
				_:
					s = sin(phase)
			var env := minf(1.0, t * 20.0) * pow(1.0 - t, 1.3)
			out[idx] = s * env * vol
			idx += 1
	return _make_wave(out)

func _cached(key: String, builder: Callable) -> AudioStreamWAV:
	if not _cache.has(key):
		_cache[key] = builder.call()
	return _cache[key]

func play_flap() -> void:
	var w := _cached("flap", func(): return _synth_sweep(260.0, 560.0, 0.09, "tri", 0.45, 0.08))
	_play_stream(w, -9.0, _rng.randf_range(0.95, 1.06))

func play_score(pitch: float = 1.0) -> void:
	var w := _cached("score", func(): return _synth_notes([587.33, 880.0], 0.075, "tri", 0.45))
	_play_stream(w, -8.0, pitch)

func play_click(pitch: float = 1.0) -> void:
	var w := _cached("click", func(): return _synth_sweep(520.0, 320.0, 0.04, "tri", 0.35))
	_play_stream(w, -10.0, pitch)

func play_move() -> void:
	var w := _cached("move", func(): return _synth_sweep(240.0, 300.0, 0.035, "sine", 0.28))
	_play_stream(w, -12.0, _rng.randf_range(0.96, 1.04))

func play_rotate() -> void:
	var w := _cached("rotate", func(): return _synth_sweep(380.0, 620.0, 0.055, "tri", 0.35))
	_play_stream(w, -10.0)

func play_drop() -> void:
	var w := _cached("drop", func(): return _synth_sweep(170.0, 58.0, 0.11, "tri", 0.55, 0.25))
	_play_stream(w, -6.0)

func play_line_clear(lines: int = 1) -> void:
	var key := "clear_%d" % clampi(lines, 1, 4)
	var w := _cached(key, func():
		match clampi(lines, 1, 4):
			1: return _synth_notes([523.25, 659.25], 0.07, "tri", 0.45)
			2: return _synth_notes([523.25, 659.25, 783.99], 0.07, "tri", 0.48)
			3: return _synth_notes([523.25, 659.25, 783.99, 987.77], 0.07, "square", 0.36)
			_: return _synth_notes([523.25, 659.25, 783.99, 1046.5, 1318.5], 0.08, "square", 0.38)
	)
	_play_stream(w, -7.0)

func play_laser() -> void:
	var w := _cached("laser", func(): return _synth_sweep(1100.0, 260.0, 0.09, "square", 0.30))
	_play_stream(w, -11.0, _rng.randf_range(0.95, 1.08))

func play_explosion() -> void:
	var w := _cached("boom", func(): return _synth_sweep(150.0, 32.0, 0.32, "noise", 0.60, 0.85))
	_play_stream(w, -5.0, _rng.randf_range(0.88, 1.12))

func play_hit() -> void:
	var w := _cached("hit", func(): return _synth_sweep(210.0, 75.0, 0.13, "square", 0.42, 0.35))
	_play_stream(w, -8.0, _rng.randf_range(0.9, 1.1))

func play_bounce(pitch: float = 1.0) -> void:
	var w := _cached("bounce", func(): return _synth_sweep(440.0, 520.0, 0.05, "square", 0.28))
	_play_stream(w, -10.0, pitch)

func play_powerup() -> void:
	var w := _cached("powerup", func(): return _synth_notes([440.0, 554.37, 659.25, 880.0], 0.065, "tri", 0.45))
	_play_stream(w, -7.0)

func play_win() -> void:
	var w := _cached("win", func(): return _synth_notes([523.25, 659.25, 783.99, 1046.5, 783.99, 1046.5], 0.09, "tri", 0.48))
	_play_stream(w, -6.0)

func play_lose() -> void:
	var w := _cached("lose", func(): return _synth_notes([392.0, 349.23, 311.13, 261.63], 0.11, "saw", 0.34))
	_play_stream(w, -7.0)

func play_thruster_puff() -> void:
	var w := _cached("thrust", func(): return _synth_sweep(120.0, 85.0, 0.08, "noise", 0.25, 0.9))
	_play_stream(w, -14.0, _rng.randf_range(0.9, 1.15))

func play_card() -> void:
	var w := _cached("card", func(): return _synth_sweep(900.0, 400.0, 0.04, "noise", 0.25, 0.7))
	_play_stream(w, -11.0, _rng.randf_range(0.92, 1.08))
