extends Node2D
## Lightweight vector effects, rendered without external textures or particles.
var kind = "impact"
var tint = Color(1.0, 0.55, 0.16)
var radius = 60.0
var destination = Vector2.ZERO
var progress = 0.0:
	set(value):
		progress = value
		queue_redraw()

func _draw():
	var fade = 1.0 - progress
	if kind == "trail":
		var tip = destination * progress
		var tail = destination * maxf(0.0, progress - 0.28)
		draw_line(tail, tip, Color(tint, 0.18), 22.0, true)
		draw_line(tail, tip, tint, 7.0, true)
		draw_line(tail, tip, Color(1, 0.96, 0.85), 2.5, true)
		draw_circle(tip, 5.0, Color(1, 0.95, 0.8))
		return
	var extent = radius * (0.15 + progress * 1.3)
	if kind == "ring":
		draw_arc(Vector2.ZERO, extent, 0, TAU, 64, Color(tint, fade), maxf(1.0, 5.0 * fade), true)
		draw_arc(Vector2.ZERO, extent * 0.72, 0, TAU, 64, Color(tint, fade * 0.4), 2.0, true)
		return
	# A sharp central flash followed by radial debris and a shockwave.
	draw_arc(Vector2.ZERO, extent, 0, TAU, 48, Color(tint, fade * 0.65), maxf(1.0, 7.0 * fade), true)
	for i in range(14):
		var angle = float(i) * TAU / 14.0 + 0.17
		var direction = Vector2.from_angle(angle)
		var length = radius * (0.4 + float(i % 4) * 0.17)
		var start = direction * length * progress
		var end = direction * length * (progress + 0.18 * fade)
		draw_line(start, end, Color(tint, fade), maxf(1.0, 4.0 * fade), true)
	if progress < 0.3:
		var flash = 1.0 - progress / 0.3
		draw_line(Vector2(-radius * flash, 0), Vector2(radius * flash, 0), Color(1, 0.96, 0.84, flash), 4.0, true)
		draw_line(Vector2(0, -radius * flash * 0.65), Vector2(0, radius * flash * 0.65), Color(1, 0.96, 0.84, flash), 3.0, true)
