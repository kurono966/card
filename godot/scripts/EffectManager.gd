extends Node
## Scene-owned, nonblocking effects. Animations never delay game rules.
signal effect_completed

const Visual = preload("res://scripts/ImpactVisual.gd")
const HIT_COLOR = Color(1.0, 0.48, 0.13)
var shake_target: Control
var overlay: CanvasLayer
var effects_root: Control
var shake_tween: Tween
var shake_origin = Vector2.ZERO
var banner: PanelContainer
var number_serial = 0
var last_hit_audio_ms = -1000
var shake_strength = 0.0

func _ready():
	overlay = CanvasLayer.new()
	overlay.layer = 50
	add_child(overlay)
	effects_root = Control.new()
	effects_root.name = "Effects"
	effects_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	effects_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(effects_root)

func _exit_tree():
	if is_instance_valid(shake_target) and shake_tween and shake_tween.is_valid():
		shake_tween.kill()
		shake_target.position = shake_origin

func _own(node: Node) -> void:
	# Bound simultaneous effects during board-wide damage.
	if effects_root.get_child_count() >= 96:
		effects_root.get_child(0).queue_free()
	if node is Control: node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	effects_root.add_child(node)

func _finish(node) -> void:
	if is_instance_valid(node): node.queue_free()
	effect_completed.emit()

func _visual(position: Vector2, kind: String, color: Color, radius: float, duration: float, delay: float = 0.0):
	var visual = Visual.new()
	visual.kind = kind
	visual.tint = color
	visual.radius = radius
	visual.position = position
	visual.visible = delay <= 0.0
	_own(visual)
	var tween = create_tween()
	if delay > 0.0:
		tween.tween_interval(delay)
		tween.tween_callback(visual.show)
	tween.tween_property(visual, "progress", 1.0, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_callback(_finish.bind(visual))
	return visual

func shake_screen(intensity: float = 8.0, duration: float = 0.24):
	if not is_instance_valid(shake_target): return
	var strength = clampf(intensity, 0.0, 14.0)
	if shake_tween and shake_tween.is_valid():
		strength = maxf(strength, shake_strength)
		shake_tween.kill()
		shake_target.position = shake_origin
	else:
		shake_origin = shake_target.position
	shake_strength = strength
	shake_tween = create_tween()
	shake_tween.tween_method(func(t: float):
		if is_instance_valid(shake_target):
			var wave = Vector2(sin(t * 93.0), cos(t * 117.0) * 0.55)
			shake_target.position = shake_origin + wave * strength * (1.0 - t), 0.0, 1.0, duration)
	shake_tween.tween_callback(func():
		if is_instance_valid(shake_target): shake_target.position = shake_origin)

func flash_screen(color: Color = Color(1, 0.25, 0.08, 0.12), duration: float = 0.16):
	var wash = ColorRect.new()
	wash.color = color
	wash.size = get_viewport().get_visible_rect().size
	_own(wash)
	var tween = create_tween()
	tween.tween_property(wash, "modulate:a", 0.0, duration)
	tween.tween_callback(_finish.bind(wash))

func _label(text: String, size: int, color: Color) -> Label:
	var label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.025, 0.02, 0.025, 0.95))
	label.add_theme_constant_override("outline_size", 7)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func show_damage_number(position: Vector2, amount: int, is_healing: bool = false, delay: float = 0.0):
	if amount <= 0: return
	var heavy = amount >= 5 and not is_healing
	var color = Color(0.4, 1, 0.68) if is_healing else (Color(1, 0.78, 0.35) if heavy else Color(1, 0.9, 0.79))
	var label = _label(("+" if is_healing else "−") + str(amount), 66 if heavy else 46, color)
	label.size = Vector2(180, 96)
	label.pivot_offset = label.size / 2
	number_serial += 1
	label.position = position - label.size / 2 + Vector2((number_serial % 3 - 1) * 18, -12)
	label.scale = Vector2(1.7, 1.7) if heavy else Vector2(1.35, 1.35)
	label.modulate.a = 0.0
	_own(label)
	var tween = create_tween()
	if delay > 0.0: tween.tween_interval(delay)
	tween.tween_property(label, "modulate:a", 1.0, 0.025)
	tween.parallel().tween_property(label, "scale", Vector2.ONE, 0.13).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_interval(0.16 if heavy else 0.08)
	tween.tween_property(label, "position:y", label.position.y - 64, 0.65).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(label, "modulate:a", 0.0, 0.65).set_ease(Tween.EASE_IN)
	tween.tween_callback(_finish.bind(label))

func show_hit_effect(position: Vector2, amount: int, delay: float = 0.0):
	if amount <= 0: return
	_visual(position, "impact", HIT_COLOR, clampf(38.0 + amount * 6, 42, 105), 0.38, delay)
	var tween = create_tween()
	if delay > 0.0: tween.tween_interval(delay)
	tween.tween_callback(func():
		shake_screen(clampf(3.0 + amount * 1.4, 4, 13), 0.18 if amount < 5 else 0.3)
		if amount >= 5: flash_screen(Color(1, 0.38, 0.12, 0.12), 0.13)
		var now = Time.get_ticks_msec()
		if now - last_hit_audio_ms > 55:
			last_hit_audio_ms = now
			AudioManager.play("damage"))

func play_card_effect(position: Vector2, color: Color = Color(0.9, 0.73, 0.4)):
	_visual(position, "ring", color, 60, 0.36)
	_visual(position, "impact", Color(color, 0.7), 38, 0.25)

func play_mana_charge_effect(position: Vector2, color: Color):
	_visual(position, "ring", color, 38, 0.48)
	_visual(position, "ring", Color(0.78, 0.94, 1.0, 0.8), 22, 0.34, 0.04)
	var label = _label("+1 MANA", 20, Color(0.82, 0.94, 1.0))
	label.size = Vector2(160, 34)
	label.position = position + Vector2(-80, -22)
	label.modulate.a = 0.0
	_own(label)
	var tween = create_tween()
	tween.tween_property(label, "modulate:a", 1.0, 0.1)
	tween.parallel().tween_property(label, "position:y", label.position.y - 36.0, 0.52).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, "modulate:a", 0.0, 0.22)
	tween.tween_callback(_finish.bind(label))

func create_attack_trail(start_pos: Vector2, end_pos: Vector2, color: Color = HIT_COLOR):
	var trail = Visual.new()
	trail.kind = "trail"
	trail.tint = color
	trail.position = start_pos
	trail.destination = end_pos - start_pos
	trail.modulate.a = 0.0
	_own(trail)
	var tween = create_tween()
	# Short anticipation, then a fast strike.
	tween.tween_property(trail, "modulate:a", 1.0, 0.035)
	tween.tween_property(trail, "progress", 1.0, 0.085).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	tween.tween_property(trail, "modulate:a", 0.0, 0.06)
	tween.tween_callback(_finish.bind(trail))

func show_buff_effect(position: Vector2, color: Color = Color(0.35, 0.85, 1)):
	_visual(position, "ring", color, 50, 0.5)
	_visual(position, "ring", Color(color, 0.45), 72, 0.7, 0.06)

func show_combo_effect(position: Vector2, combo_count: int):
	var label = _label(str(combo_count) + " COMBO", 36, Color(1, 0.78, 0.38))
	label.size = Vector2(280, 60)
	label.position = position - label.size / 2
	_own(label)
	var tween = create_tween()
	tween.tween_interval(0.4)
	tween.tween_property(label, "modulate:a", 0.0, 0.3)
	tween.tween_callback(_finish.bind(label))

func _banner(text: String, color: Color, large: bool = false):
	if is_instance_valid(banner): banner.queue_free()
	banner = PanelContainer.new()
	var panel = banner
	panel.size = Vector2(520 if large else 380, 100 if large else 65)
	var screen = get_viewport().get_visible_rect().size
	panel.position = (screen - panel.size) / 2 + Vector2(-35, -10 if large else -40)
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.03, 0.045, 0.94)
	style.border_width_top = 2
	style.border_width_bottom = 4
	style.border_color = color
	style.shadow_color = Color(color, 0.22)
	style.shadow_size = 18
	panel.add_theme_stylebox_override("panel", style)
	panel.add_child(_label(text, 48 if large else 30, color))
	panel.modulate.a = 0.0
	_own(panel)
	var tween = create_tween()
	tween.tween_property(panel, "position:x", panel.position.x + 35, 0.16).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(panel, "modulate:a", 1.0, 0.08)
	tween.tween_interval(0.65 if large else 0.45)
	tween.tween_property(panel, "modulate:a", 0.0, 0.2)
	tween.tween_callback(_finish.bind(panel))

func show_turn_change_effect(is_your_turn: bool):
	_banner("YOUR TURN" if is_your_turn else "OPPONENT TURN", Color(0.5, 0.78, 1) if is_your_turn else Color(1, 0.48, 0.32))

func show_phase_change_effect(phase_name: String):
	# A single banner slot prevents turn and phase messages overlapping.
	var names = {"MAIN PHASE 1": "メイン①", "DECLARE ATTACKERS": "攻撃宣言", "DECLARE BLOCKERS": "ブロック宣言", "MAIN PHASE 2": "メイン②", "END PHASE": "ターン終了"}
	_banner(names.get(phase_name, phase_name), Color(0.85, 0.78, 0.62))

func show_match_result(won: bool, drawn: bool = false):
	var color = Color(0.94, 0.74, 0.32) if won else Color(0.65, 0.7, 0.8)
	_banner("DRAW" if drawn else ("VICTORY" if won else "DEFEAT"), color, true)
	AudioManager.play("victory" if won else "game_over")
	if won: show_buff_effect(get_viewport().get_visible_rect().size / 2, color)
