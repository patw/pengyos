extends RefCounted
## Ice Rogue — Caves-of-Qud-inspired procedural vector icons for all monsters,
## items, dungeon features, traps, and the wandering merchant.
## Every icon scales cleanly to arbitrary tile sizes (map tiles & sidebar slots).

static func draw_monster(canvas: CanvasItem, c: Vector2, s: float, e: Dictionary, elapsed: float) -> void:
	var id: String = str(e.get("id", ""))
	var frozen: bool = int(e.get("frozen", 0)) > 0
	var col: Color = Color(0.55, 0.94, 1.0) if frozen else (e.get("col", Color.WHITE) as Color)
	var dark: Color = col.darkened(0.45)
	var hi: Color = col.lightened(0.35)
	var r: float = s * 0.42

	# Subtle dark backdrop medallion for crisp readability on any floor biome
	canvas.draw_circle(c, r * (1.12 if bool(e.get("boss", false)) else 0.96), Color(0.02, 0.04, 0.08, 0.58))

	match id:
		"bat":
			var flap: float = sin(elapsed * 14.0 + c.x * 0.1) * r * 0.22
			# Outspread bat wings
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(0.0, -r * 0.1),
				c + Vector2(-r * 1.05, -r * 0.55 + flap),
				c + Vector2(-r * 0.72, r * 0.35 + flap * 0.5),
				c + Vector2(-r * 0.22, r * 0.18),
				c + Vector2(r * 0.22, r * 0.18),
				c + Vector2(r * 0.72, r * 0.35 + flap * 0.5),
				c + Vector2(r * 1.05, -r * 0.55 + flap),
			]), PackedColorArray([col]))
			# Ears + head
			canvas.draw_circle(c + Vector2(0.0, -r * 0.05), r * 0.34, dark)
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.28, -r * 0.25), c + Vector2(-r * 0.18, -r * 0.70), c + Vector2(-r * 0.04, -r * 0.28),
			]), PackedColorArray([col]))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(r * 0.28, -r * 0.25), c + Vector2(r * 0.18, -r * 0.70), c + Vector2(r * 0.04, -r * 0.28),
			]), PackedColorArray([col]))
			canvas.draw_circle(c + Vector2(-r * 0.12, -r * 0.08), maxf(1.2, s * 0.055), Color(1.0, 0.36, 0.42))
			canvas.draw_circle(c + Vector2(r * 0.12, -r * 0.08), maxf(1.2, s * 0.055), Color(1.0, 0.36, 0.42))

		"slime", "slime_mini":
			var sc: float = 0.72 if id == "slime_mini" else 1.0
			var wob: float = sin(elapsed * 6.0 + c.y * 0.1) * r * 0.08
			var rr: float = r * sc
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-rr * 0.88, rr * 0.65),
				c + Vector2(-rr * 0.82, -rr * 0.15 + wob),
				c + Vector2(-rr * 0.42, -rr * 0.72 + wob),
				c + Vector2(rr * 0.42, -rr * 0.72 + wob),
				c + Vector2(rr * 0.82, -rr * 0.15 + wob),
				c + Vector2(rr * 0.88, rr * 0.65),
			]), PackedColorArray([col]))
			canvas.draw_circle(c + Vector2(-rr * 0.32, -rr * 0.32 + wob), rr * 0.20, Color(1.0, 1.0, 1.0, 0.45))
			canvas.draw_circle(c + Vector2(-rr * 0.28, rr * 0.05), maxf(1.3, s * 0.065 * sc), Color(0.04, 0.08, 0.12))
			canvas.draw_circle(c + Vector2(rr * 0.28, rr * 0.05), maxf(1.3, s * 0.065 * sc), Color(0.04, 0.08, 0.12))

		"wolf":
			# Arctic wolf head with pointed ears & snout
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.68, -r * 0.15),
				c + Vector2(-r * 0.58, -r * 0.88),
				c + Vector2(-r * 0.18, -r * 0.46),
				c + Vector2(r * 0.18, -r * 0.46),
				c + Vector2(r * 0.58, -r * 0.88),
				c + Vector2(r * 0.68, -r * 0.15),
				c + Vector2(r * 0.48, r * 0.45),
				c + Vector2(0.0, r * 0.78),
				c + Vector2(-r * 0.48, r * 0.45),
			]), PackedColorArray([col]))
			# Snout & nose
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.26, r * 0.12), c + Vector2(r * 0.26, r * 0.12), c + Vector2(0.0, r * 0.72),
			]), PackedColorArray([hi]))
			canvas.draw_circle(c + Vector2(0.0, r * 0.52), maxf(1.5, r * 0.16), Color(0.08, 0.10, 0.14))
			# Glowing ice-blue eyes
			canvas.draw_circle(c + Vector2(-r * 0.28, -r * 0.08), maxf(1.3, s * 0.065), Color(0.20, 0.88, 1.0))
			canvas.draw_circle(c + Vector2(r * 0.28, -r * 0.08), maxf(1.3, s * 0.065), Color(0.20, 0.88, 1.0))

		"imp":
			# Horned mischievous imp head
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.42, -r * 0.35), c + Vector2(-r * 0.72, -r * 0.96), c + Vector2(-r * 0.10, -r * 0.52),
			]), PackedColorArray([hi]))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(r * 0.42, -r * 0.35), c + Vector2(r * 0.72, -r * 0.96), c + Vector2(r * 0.10, -r * 0.52),
			]), PackedColorArray([hi]))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.64, -r * 0.22), c + Vector2(r * 0.64, -r * 0.22),
				c + Vector2(r * 0.48, r * 0.45), c + Vector2(0.0, r * 0.76), c + Vector2(-r * 0.48, r * 0.45),
			]), PackedColorArray([col]))
			# Sneaky yellow eyes + grin
			canvas.draw_circle(c + Vector2(-r * 0.26, -r * 0.04), maxf(1.3, s * 0.065), Color(1.0, 0.94, 0.32))
			canvas.draw_circle(c + Vector2(r * 0.26, -r * 0.04), maxf(1.3, s * 0.065), Color(1.0, 0.94, 0.32))
			canvas.draw_line(c + Vector2(-r * 0.28, r * 0.34), c + Vector2(r * 0.28, r * 0.34), Color(0.12, 0.04, 0.10), 1.6)

		"archer":
			# Hooded crystal marksman + drawn ice bow
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.10, -r * 0.85), c + Vector2(r * 0.34, -r * 0.22),
				c + Vector2(r * 0.24, r * 0.75), c + Vector2(-r * 0.64, r * 0.75), c + Vector2(-r * 0.52, -r * 0.22),
			]), PackedColorArray([dark]))
			canvas.draw_circle(c + Vector2(-r * 0.14, -r * 0.28), r * 0.30, col)
			# Drawn bow arc on right side
			canvas.draw_arc(c + Vector2(r * 0.20, r * 0.05), r * 0.62, -1.15, 1.15, 8, hi, 2.0)
			canvas.draw_line(c + Vector2(r * 0.45, -r * 0.52), c + Vector2(r * 0.45, r * 0.62), Color(0.90, 0.98, 1.0, 0.75), 1.0)
			canvas.draw_line(c + Vector2(-r * 0.05, r * 0.05), c + Vector2(r * 0.92, r * 0.05), Color.WHITE, 1.6)

		"viper":
			# Coiled S-shaped frost serpent with fangs
			var pts := PackedVector2Array([
				c + Vector2(-r * 0.65, r * 0.62),
				c + Vector2(r * 0.42, r * 0.55),
				c + Vector2(-r * 0.45, r * 0.05),
				c + Vector2(r * 0.38, -r * 0.45),
			])
			canvas.draw_polyline(pts, col, maxf(3.0, r * 0.42), true)
			canvas.draw_circle(c + Vector2(r * 0.40, -r * 0.50), r * 0.30, hi)
			canvas.draw_circle(c + Vector2(r * 0.48, -r * 0.58), maxf(1.2, s * 0.055), Color(1.0, 0.28, 0.26))
			canvas.draw_line(c + Vector2(r * 0.66, -r * 0.48), c + Vector2(r * 0.98, -r * 0.34), Color(1.0, 0.30, 0.36), 1.3)

		"golem":
			# Broad angular glacier monolith + glowing core
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.85, -r * 0.25), c + Vector2(-r * 0.52, -r * 0.86),
				c + Vector2(r * 0.52, -r * 0.86), c + Vector2(r * 0.85, -r * 0.25),
				c + Vector2(r * 0.72, r * 0.78), c + Vector2(-r * 0.72, r * 0.78),
			]), PackedColorArray([col]))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.54, -r * 0.46), Vector2(r * 1.08, r * 0.30)), dark)
			canvas.draw_circle(c + Vector2(-r * 0.26, -r * 0.32), maxf(1.4, s * 0.068), Color(0.95, 1.0, 1.0))
			canvas.draw_circle(c + Vector2(r * 0.26, -r * 0.32), maxf(1.4, s * 0.068), Color(0.95, 1.0, 1.0))
			canvas.draw_circle(c + Vector2(0.0, r * 0.24), r * 0.22, Color(0.24, 0.96, 1.0))

		"yeti":
			# Hulking horned arctic beast
			canvas.draw_circle(c + Vector2(0.0, r * 0.14), r * 0.76, col)
			canvas.draw_circle(c + Vector2(0.0, -r * 0.42), r * 0.48, hi)
			# Curved horns
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.34, -r * 0.68), c + Vector2(-r * 0.82, -r * 0.98), c + Vector2(-r * 0.54, -r * 0.42),
			]), PackedColorArray([Color(0.96, 0.94, 0.88)]))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(r * 0.34, -r * 0.68), c + Vector2(r * 0.82, -r * 0.98), c + Vector2(r * 0.54, -r * 0.42),
			]), PackedColorArray([Color(0.96, 0.94, 0.88)]))
			# Angry red eyes + fangs
			canvas.draw_circle(c + Vector2(-r * 0.20, -r * 0.45), maxf(1.4, s * 0.065), Color(1.0, 0.24, 0.22))
			canvas.draw_circle(c + Vector2(r * 0.20, -r * 0.45), maxf(1.4, s * 0.065), Color(1.0, 0.24, 0.22))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.24, -r * 0.18), Vector2(r * 0.48, r * 0.14)), Color(0.18, 0.08, 0.06))

		"lich":
			# Floating violet robed skull mage
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(0.0, -r * 0.45), c + Vector2(r * 0.72, r * 0.85), c + Vector2(-r * 0.72, r * 0.85),
			]), PackedColorArray([dark]))
			canvas.draw_circle(c + Vector2(0.0, -r * 0.34), r * 0.42, Color(0.92, 0.94, 1.0))
			# Crown spikes
			for sx in [-0.30, 0.0, 0.30]:
				canvas.draw_polygon(PackedVector2Array([
					c + Vector2(r * (sx - 0.12), -r * 0.64), c + Vector2(r * sx, -r * 0.98), c + Vector2(r * (sx + 0.12), -r * 0.64),
				]), PackedColorArray([col]))
			canvas.draw_circle(c + Vector2(-r * 0.16, -r * 0.34), maxf(1.4, s * 0.065), col)
			canvas.draw_circle(c + Vector2(r * 0.16, -r * 0.34), maxf(1.4, s * 0.065), col)

		"mimic":
			# Revealed toothy treasure chest!
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.76, -r * 0.66), Vector2(r * 1.52, r * 0.46)), Color(0.62, 0.38, 0.14))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.76, r * 0.08), Vector2(r * 1.52, r * 0.64)), Color(0.56, 0.34, 0.12))
			# Jaws + fangs + red tongue
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.68, -r * 0.22), Vector2(r * 1.36, r * 0.34)), Color(0.72, 0.10, 0.18))
			for tx in [-0.46, -0.15, 0.15, 0.46]:
				canvas.draw_polygon(PackedVector2Array([
					c + Vector2(r * (tx - 0.10), -r * 0.22), c + Vector2(r * tx, r * 0.06), c + Vector2(r * (tx + 0.10), -r * 0.22),
				]), PackedColorArray([Color.WHITE]))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.76, -r * 0.66), Vector2(r * 1.52, r * 1.38)), col, false, 1.5)

		"skeleton":
			canvas.draw_circle(c + Vector2(0.0, -r * 0.26), r * 0.44, col)
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.24, r * 0.08), Vector2(r * 0.48, r * 0.28)), col)
			canvas.draw_circle(c + Vector2(-r * 0.16, -r * 0.28), maxf(1.3, s * 0.06), Color(0.05, 0.08, 0.12))
			canvas.draw_circle(c + Vector2(r * 0.16, -r * 0.28), maxf(1.3, s * 0.06), Color(0.05, 0.08, 0.12))
			canvas.draw_line(c + Vector2(-r * 0.56, r * 0.56), c + Vector2(r * 0.56, r * 0.76), hi, 2.0)
			canvas.draw_line(c + Vector2(-r * 0.56, r * 0.76), c + Vector2(r * 0.56, r * 0.56), hi, 2.0)

		"wisp":
			var pulse: float = 0.88 + 0.16 * sin(elapsed * 10.0)
			canvas.draw_circle(c, r * 0.78 * pulse, Color(col.r, col.g, col.b, 0.35))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(0.0, -r * 0.92 * pulse), c + Vector2(r * 0.58, r * 0.22),
				c + Vector2(0.0, r * 0.76), c + Vector2(-r * 0.58, r * 0.22),
			]), PackedColorArray([col]))
			canvas.draw_circle(c + Vector2(0.0, r * 0.05), r * 0.32, Color(1.0, 0.95, 0.55))

		"thaw":
			# Boss: The Thaw — blazing volcanic demon crown!
			var br: float = s * 0.52
			var pulse: float = 0.92 + 0.10 * sin(elapsed * 7.0)
			canvas.draw_circle(c, br * 1.15 * pulse, Color(1.0, 0.32, 0.14, 0.28))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-br * 0.85, br * 0.72), c + Vector2(-br * 0.92, -br * 0.35),
				c + Vector2(-br * 0.45, -br * 0.98), c + Vector2(0.0, -br * 0.56),
				c + Vector2(br * 0.45, -br * 0.98), c + Vector2(br * 0.92, -br * 0.35),
				c + Vector2(br * 0.85, br * 0.72), c + Vector2(0.0, br * 0.92),
			]), PackedColorArray([col]))
			canvas.draw_circle(c + Vector2(0.0, br * 0.10), br * 0.45, Color(1.0, 0.74, 0.20))
			canvas.draw_circle(c + Vector2(-br * 0.28, -br * 0.15), maxf(2.0, s * 0.085), Color(1.0, 0.98, 0.72))
			canvas.draw_circle(c + Vector2(br * 0.28, -br * 0.15), maxf(2.0, s * 0.085), Color(1.0, 0.98, 0.72))

		"ally":
			# Loyal Emperor Penguin Knight with golden crest & cyan shield
			canvas.draw_circle(c, r * 0.78, Color(0.12, 0.20, 0.34))
			canvas.draw_circle(c + Vector2(0.0, r * 0.14), r * 0.46, Color.WHITE)
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.34, -r * 0.58), c + Vector2(0.0, -r * 0.96), c + Vector2(r * 0.34, -r * 0.58),
			]), PackedColorArray([Color(1.0, 0.86, 0.28)]))
			canvas.draw_circle(c + Vector2(r * 0.22, -r * 0.16), r * 0.18, Color(0.98, 0.62, 0.18))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.76, -r * 0.14), Vector2(r * 0.36, r * 0.58)), col)

		_:
			canvas.draw_circle(c, r * 0.78, col)

	if frozen:
		canvas.draw_rect(Rect2(c - Vector2(r * 0.85, r * 0.85), Vector2(r * 1.7, r * 1.7)), Color(0.65, 0.96, 1.0, 0.75), false, 1.6)

static func draw_merchant(canvas: CanvasItem, c: Vector2, s: float) -> void:
	var r: float = s * 0.42
	canvas.draw_circle(c, r * 1.08, Color(1.0, 0.84, 0.30, 0.24))
	# Penguin body
	canvas.draw_circle(c + Vector2(0.0, r * 0.08), r * 0.74, Color(0.14, 0.18, 0.28))
	canvas.draw_circle(c + Vector2(0.0, r * 0.20), r * 0.44, Color.WHITE)
	# Golden merchant hat
	canvas.draw_rect(Rect2(c + Vector2(-r * 0.66, -r * 0.56), Vector2(r * 1.32, r * 0.22)), Color(1.0, 0.82, 0.24))
	canvas.draw_rect(Rect2(c + Vector2(-r * 0.42, -r * 0.92), Vector2(r * 0.84, r * 0.40)), Color(0.92, 0.66, 0.16))
	canvas.draw_circle(c + Vector2(r * 0.20, -r * 0.08), r * 0.16, Color(0.98, 0.60, 0.18))

static func draw_item(canvas: CanvasItem, c: Vector2, s: float, it: Dictionary, draw_glow: bool = true) -> void:
	var cat: String = str(it.get("cat", ""))
	var col: Color = it.get("col", Color.WHITE)
	var r: float = s * 0.38
	if draw_glow:
		canvas.draw_circle(c, r * 0.95, Color(col.r, col.g, col.b, 0.22))

	match cat:
		"potion":
			# Round glass potion flask + cork + colored liquid
			canvas.draw_circle(c + Vector2(0.0, r * 0.22), r * 0.58, col)
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.20, -r * 0.58), Vector2(r * 0.40, r * 0.44)), Color(0.84, 0.94, 1.0))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.24, -r * 0.78), Vector2(r * 0.48, r * 0.22)), Color(0.72, 0.48, 0.26))
			canvas.draw_circle(c + Vector2(-r * 0.20, r * 0.08), r * 0.16, Color(1.0, 1.0, 1.0, 0.65))

		"scroll":
			# Rolled parchment scroll with ribbon seal
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.62, -r * 0.54), Vector2(r * 1.24, r * 1.08)), col)
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.72, -r * 0.66), Vector2(r * 1.44, r * 0.24)), col.lightened(0.25))
			canvas.draw_rect(Rect2(c + Vector2(-r * 0.72, r * 0.42), Vector2(r * 1.44, r * 0.24)), col.darkened(0.22))
			canvas.draw_line(c + Vector2(-r * 0.40, -r * 0.14), c + Vector2(r * 0.40, -r * 0.14), Color(0.42, 0.30, 0.16), 1.2)
			canvas.draw_circle(c + Vector2(0.0, r * 0.16), r * 0.18, Color(0.92, 0.26, 0.28))

		"weapon":
			# Diagonal gleaming blade + crossguard + hilt
			canvas.draw_line(c + Vector2(-r * 0.65, r * 0.65), c + Vector2(r * 0.72, -r * 0.72), col, maxf(2.4, r * 0.34), true)
			canvas.draw_line(c + Vector2(-r * 0.46, r * 0.05), c + Vector2(r * 0.05, r * 0.46), Color(1.0, 0.86, 0.36), maxf(2.0, r * 0.26), true)
			canvas.draw_circle(c + Vector2(-r * 0.66, r * 0.66), maxf(1.5, r * 0.18), Color(0.75, 0.52, 0.26))

		"armor":
			# Shield / arctic parka breastplate
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.68, -r * 0.66), c + Vector2(r * 0.68, -r * 0.66),
				c + Vector2(r * 0.62, r * 0.16), c + Vector2(0.0, r * 0.82), c + Vector2(-r * 0.62, r * 0.16),
			]), PackedColorArray([col]))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(-r * 0.42, -r * 0.42), c + Vector2(r * 0.42, -r * 0.42),
				c + Vector2(r * 0.36, r * 0.08), c + Vector2(0.0, r * 0.48), c + Vector2(-r * 0.36, r * 0.08),
			]), PackedColorArray([col.lightened(0.28)]))

		"ring":
			# Gleaming gold/gem ring
			canvas.draw_arc(c + Vector2(0.0, r * 0.12), r * 0.48, 0.0, TAU, 16, Color(1.0, 0.86, 0.34), maxf(2.0, r * 0.24))
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(0.0, -r * 0.76), c + Vector2(r * 0.30, -r * 0.36),
				c + Vector2(0.0, -r * 0.12), c + Vector2(-r * 0.30, -r * 0.36),
			]), PackedColorArray([col]))

		"wand":
			# Diagonal magic wand with glowing star tip
			canvas.draw_line(c + Vector2(-r * 0.68, r * 0.68), c + Vector2(r * 0.45, -r * 0.45), Color(0.74, 0.54, 0.30), maxf(2.2, r * 0.28), true)
			canvas.draw_circle(c + Vector2(r * 0.52, -r * 0.52), r * 0.30, col)
			canvas.draw_circle(c + Vector2(r * 0.52, -r * 0.52), r * 0.14, Color.WHITE)

		"food":
			# Cute arctic fish silhouette
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(r * 0.78, 0.0), c + Vector2(r * 0.18, -r * 0.48),
				c + Vector2(-r * 0.46, -r * 0.14), c + Vector2(-r * 0.84, -r * 0.46),
				c + Vector2(-r * 0.68, 0.0), c + Vector2(-r * 0.84, r * 0.46),
				c + Vector2(-r * 0.46, r * 0.14), c + Vector2(r * 0.18, r * 0.48),
			]), PackedColorArray([col]))
			canvas.draw_circle(c + Vector2(r * 0.38, -r * 0.08), maxf(1.2, r * 0.14), Color(0.06, 0.10, 0.16))

		"gold":
			# Stacked shiny gold coins
			canvas.draw_circle(c + Vector2(-r * 0.24, r * 0.22), r * 0.42, Color(0.86, 0.66, 0.14))
			canvas.draw_circle(c + Vector2(r * 0.20, -r * 0.12), r * 0.44, Color(1.0, 0.86, 0.26))
			canvas.draw_circle(c + Vector2(r * 0.12, -r * 0.22), r * 0.16, Color(1.0, 0.98, 0.76))

		"key":
			# Golden skeleton key
			canvas.draw_arc(c + Vector2(-r * 0.44, 0.0), r * 0.34, 0.0, TAU, 12, col, maxf(1.8, r * 0.22))
			canvas.draw_line(c + Vector2(-r * 0.10, 0.0), c + Vector2(r * 0.78, 0.0), col, maxf(1.8, r * 0.22))
			canvas.draw_line(c + Vector2(r * 0.42, 0.0), c + Vector2(r * 0.42, r * 0.34), col, maxf(1.6, r * 0.18))
			canvas.draw_line(c + Vector2(r * 0.68, 0.0), c + Vector2(r * 0.68, r * 0.30), col, maxf(1.6, r * 0.18))

		"snowball":
			canvas.draw_circle(c + Vector2(-r * 0.30, r * 0.22), r * 0.34, col)
			canvas.draw_circle(c + Vector2(r * 0.32, r * 0.22), r * 0.34, col.darkened(0.08))
			canvas.draw_circle(c + Vector2(0.0, -r * 0.28), r * 0.36, Color.WHITE)

		_:
			canvas.draw_circle(c, r * 0.55, col)

static func draw_trap(canvas: CanvasItem, c: Vector2, s: float, kind: String, triggered: bool) -> void:
	var r: float = s * 0.34
	var tc: Color = Color(0.50, 0.54, 0.58) if triggered else Color(1.0, 0.40, 0.32)
	if kind == "teleport":
		tc = Color(0.50, 0.48, 0.56) if triggered else Color(0.82, 0.48, 1.0)
		canvas.draw_arc(c, r * 0.85, 0.0, TAU, 12, tc, 1.8)
		canvas.draw_circle(c, r * 0.30, tc)
	elif kind == "pitfall":
		canvas.draw_circle(c, r * 0.88, Color(0.04, 0.06, 0.10))
		canvas.draw_arc(c, r * 0.88, 0.0, TAU, 12, tc, 1.6)
	else:
		# Jagged metallic spikes
		for sx in [-0.55, 0.0, 0.55]:
			canvas.draw_polygon(PackedVector2Array([
				c + Vector2(r * (sx - 0.25), r * 0.65),
				c + Vector2(r * sx, -r * 0.72),
				c + Vector2(r * (sx + 0.25), r * 0.65),
			]), PackedColorArray([tc]))

static func draw_stairs(canvas: CanvasItem, rect: Rect2, down: bool) -> void:
	var s: float = rect.size.x
	var p: Vector2 = rect.position
	var bg: Color = Color(0.06, 0.22, 0.30) if down else Color(0.08, 0.24, 0.34)
	var step_col: Color = Color(0.38, 0.98, 0.78) if down else Color(0.55, 0.92, 1.0)
	canvas.draw_rect(rect, bg)
	for i in 4:
		var t0: float = float(i) * 0.22 + 0.08
		var y: float = p.y + s * t0
		var x0: float = p.x + s * (t0 if down else (0.74 - float(i) * 0.20))
		var w: float = s * (0.86 - t0) if down else s * (0.20 + float(i) * 0.20)
		canvas.draw_rect(Rect2(x0, y, w, maxf(2.0, s * 0.14)), step_col.darkened(float(i) * 0.14))
	canvas.draw_rect(rect, Color(step_col.r, step_col.g, step_col.b, 0.55), false, 1.2)

static func draw_shrine(canvas: CanvasItem, rect: Rect2, used: bool, elapsed: float) -> void:
	var c: Vector2 = rect.position + rect.size * 0.5
	var r: float = rect.size.x * 0.42
	var glow: float = (0.65 + 0.35 * sin(elapsed * 4.0)) if not used else 0.25
	canvas.draw_circle(c, r * 1.08, Color(0.35, 0.96, 1.0, 0.24 * glow))
	# Pedestal + glowing frost crystal
	canvas.draw_rect(Rect2(c + Vector2(-r * 0.62, r * 0.36), Vector2(r * 1.24, r * 0.42)), Color(0.52, 0.68, 0.82))
	canvas.draw_polygon(PackedVector2Array([
		c + Vector2(0.0, -r * 0.92), c + Vector2(r * 0.42, -r * 0.12),
		c + Vector2(r * 0.28, r * 0.36), c + Vector2(-r * 0.28, r * 0.36),
		c + Vector2(-r * 0.42, -r * 0.12),
	]), PackedColorArray([Color(0.45, 0.98, 1.0, glow)]))

static func draw_door(canvas: CanvasItem, rect: Rect2, locked: bool, open: bool, light: float) -> void:
	var s: float = rect.size.x
	var p: Vector2 = rect.position
	if open:
		canvas.draw_rect(Rect2(p.x + s * 0.12, p.y + s * 0.08, s * 0.18, s * 0.84), Color(0.52, 0.36, 0.20) * light)
		return
	var wood: Color = (Color(0.48, 0.20, 0.14) if locked else Color(0.42, 0.28, 0.16)) * light
	canvas.draw_rect(Rect2(p.x + s * 0.12, p.y + s * 0.08, s * 0.76, s * 0.84), wood)
	canvas.draw_rect(Rect2(p.x + s * 0.12, p.y + s * 0.08, s * 0.76, s * 0.84), Color(0.75, 0.60, 0.36, light), false, 1.2)
	if locked:
		# Golden padlock icon
		var c: Vector2 = p + rect.size * 0.5
		canvas.draw_rect(Rect2(c.x - s * 0.16, c.y - s * 0.02, s * 0.32, s * 0.26), Color(1.0, 0.86, 0.26))
		canvas.draw_arc(Vector2(c.x, c.y - s * 0.04), s * 0.11, PI, TAU, 8, Color(1.0, 0.86, 0.26), 1.5)
	else:
		canvas.draw_circle(p + Vector2(s * 0.70, s * 0.52), maxf(1.5, s * 0.08), Color(0.95, 0.82, 0.42))
