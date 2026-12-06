extends Control

const Keywords = preload("res://scripts/CardKeywords.gd")
var state_badge: Label

signal hover_started(card_data)
signal hover_ended
signal poison_insect_clicked(card_instance_id)
signal clicked(card_data)

# Simple in-script image cache to avoid repeated loads
var IMAGE_CACHE = {}
var source_texture: Texture2D

@onready var name_label = $MainPanel/HeaderPanel/Name
@onready var cost_label = $MainPanel/CostBG/Cost
@onready var stats_label = $MainPanel/StatsLabel
@onready var image_rect = $MainPanel/ImageClip/Image
@onready var description_label = $MainPanel/DescPanel/Description
@onready var main_panel = $MainPanel

var card_data = {} :
	set(value):
		card_data = value
		if is_inside_tree():
			_update_ui_elements()

var blink_time = 0.0
var is_attacking = false
var hover_tween = null
var target_scale = 1.0

func _ready():
	state_badge = Label.new()
	state_badge.name = "StateBadge"
	state_badge.position = Vector2(8, 84)
	state_badge.size = Vector2(144, 24)
	state_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	state_badge.add_theme_font_size_override("font_size", 12)
	state_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	state_badge.z_index = 5
	var badge_style = StyleBoxFlat.new()
	badge_style.bg_color = Color(0.025, 0.035, 0.055, 0.94)
	badge_style.set_corner_radius_all(5)
	state_badge.add_theme_stylebox_override("normal", badge_style)
	add_child(state_badge)
	image_rect.resized.connect(_apply_image_focus)
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	gui_input.connect(_on_gui_input)

	call_deferred("_update_pivot_offset")
	call_deferred("_update_main_panel_pivot")
	# Ensure children don't block mouse events for drag and drop
	for child in get_children():
		if child is Control:
			child.mouse_filter = Control.MOUSE_FILTER_IGNORE
			for grandchild in child.get_children():
				if grandchild is Control:
					grandchild.mouse_filter = Control.MOUSE_FILTER_IGNORE

func _process(delta):
	if is_attacking:
		blink_time += delta * 5.0
		var blink_alpha = (sin(blink_time) + 1.0) / 2.0 * 0.5 + 0.5
		modulate = Color(blink_alpha, blink_alpha, blink_alpha, 1.0)

func setup(_data):
	card_data = _data
	_update_ui_elements()

func _update_pivot_offset():
	pivot_offset = size / 2

func _update_main_panel_pivot():
	main_panel.pivot_offset = main_panel.size / 2

func _apply_tap_rotation():
	var target_rotation = 0
	if card_data.get("is_tapped", false):
		target_rotation = 90
	rotation_degrees = 0
	main_panel.rotation_degrees = target_rotation

func _update_ui_elements():
	if card_data.is_empty(): return
	name_label.text = card_data.get("name", "Unknown")
	cost_label.text = str(card_data.get("mana_cost", 0))
	description_label.text = Keywords.summary(card_data)

	# エコーカードはATK/DEFを持たない
	var is_echo = card_data.get("card_type", "entity") == "echo"
	if is_echo:
		stats_label.visible = false
	else:
		stats_label.visible = true
		stats_label.text = str(card_data.get("attack", 0)) + " / " + str(card_data.get("defense", 0))

	var img_url = card_data.get("image_url", "")
	if img_url != "":
		if IMAGE_CACHE.has(img_url):
			image_rect.texture = IMAGE_CACHE[img_url]
		elif ResourceLoader.exists(img_url):
			var tex = load(img_url)
			if tex:
				IMAGE_CACHE[img_url] = tex
				image_rect.texture = tex
			else:
				image_rect.texture = null
		else:
			image_rect.texture = null
	else:
		image_rect.texture = null

	source_texture = image_rect.texture
	_apply_image_focus()

	# Check if this card is attacking
	is_attacking = GameManager.attacking_creatures.has(card_data.get("instance_id", ""))

	# Visual feedback for attacking/blocked
	if is_attacking:
		# Attacking cards will blink in _process
		pass
	elif card_data.get("is_tapped", false):
		modulate = Color(0.5, 0.5, 0.5)
	else:
		modulate = Color(1, 1, 1)
	_update_pivot_offset()
	_apply_tap_rotation()
	_update_state_badge()

# --- Mouse Over ---
func _on_mouse_entered():
	hover_started.emit(card_data)
	# Gradually scale up
	if hover_tween and hover_tween.is_valid():
		hover_tween.kill()
	hover_tween = create_tween()
	hover_tween.set_parallel(true)
	hover_tween.set_ease(Tween.EASE_OUT)
	hover_tween.set_trans(Tween.TRANS_BACK)
	target_scale = 1.15
	hover_tween.tween_property(self, "scale", Vector2(target_scale, target_scale), 0.2)
	# Also scale z_index to bring to front
	z_index = 10

func _on_gui_input(event):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			# 毒虫の能力発動：クリックでマナゾーン選択UIを表示
			if card_data.get("effect", "") == "mana_to_grave_buff":
				if get_parent().name == "Board":
					var my_id = multiplayer.get_unique_id()
					if card_data.owner_id == my_id and not card_data.get("mana_to_grave_used", false):
						if GameManager.current_phase == GameManager.Phase.MAIN_PHASE_1 or GameManager.current_phase == GameManager.Phase.MAIN_PHASE_2:
							poison_insect_clicked.emit(card_data.instance_id)
							return

			# Emit a general clicked event for other left-clicks
			clicked.emit(card_data)

func _on_mouse_exited():
	hover_ended.emit()
	# Gradually scale down
	if hover_tween and hover_tween.is_valid():
		hover_tween.kill()
	hover_tween = create_tween()
	hover_tween.set_parallel(true)
	hover_tween.set_ease(Tween.EASE_OUT)
	hover_tween.set_trans(Tween.TRANS_BACK)
	target_scale = 1.0
	hover_tween.tween_property(self, "scale", Vector2(target_scale, target_scale), 0.2)
	# Reset z_index
	z_index = 0

# --- Drag and Drop ---
func _get_drag_data(_at_position):
	# Check if it's our turn and the card is in hand or we are declaring blockers
	var my_id = multiplayer.get_unique_id()
	if GameManager.turn_player_id != my_id and GameManager.current_phase != GameManager.Phase.DECLARE_BLOCKERS:
		return null

	# Hand:
	var is_in_hand = get_parent().name == "Hand"
	if is_in_hand:
		var is_echo = card_data.get("card_type", "entity") == "echo"
		var card_timing = card_data.get("timing", "")
		var is_block_phase = GameManager.current_phase == GameManager.Phase.DECLARE_BLOCKERS

		# Allow dragging blocker-timing echoes even if it's not our turn during blocker declaration phase
		if is_echo and card_timing == "declare_blockers" and is_block_phase:
			pass # Allowed
		else:
			if GameManager.turn_player_id != my_id: return null
			if GameManager.current_phase != GameManager.Phase.MAIN_PHASE_1 and GameManager.current_phase != GameManager.Phase.MAIN_PHASE_2:
				return null

	# Field: Only for blocking or main-phase graft/mana_to_grave activation
	var is_on_board = get_parent().name == "Board"
	if is_on_board:
		if int(card_data.get("owner_id", -1)) != my_id: return null
		if GameManager.current_phase == GameManager.Phase.DECLARE_BLOCKERS:
			if card_data.get("abilities", []).has("不防"): return null
			if card_data.get("is_tapped", false): return null # Cannot block with tapped creature
			if int(GameManager.get_active_player_id()) != my_id: return null
		elif GameManager.current_phase == GameManager.Phase.MAIN_PHASE_1 or GameManager.current_phase == GameManager.Phase.MAIN_PHASE_2:
			if card_data.owner_id != my_id: return null
			if not card_data.get("abilities", []).has("接木") and card_data.get("effect", "") != "mana_to_grave_buff":
				return null
			if card_data.get("effect", "") == "mana_to_grave_buff" and card_data.get("mana_to_grave_used", false):
				return null
		else:
			return null

	# Create a preview
	var preview = self.duplicate()
	preview.modulate.a = 0.5
	set_drag_preview(preview)

	return {"type": "card", "data": card_data, "source_node": self}

func _can_drop_data(_at_position, data):
	if data is Dictionary and data.get("type") == "card":
		# Blocking logic: drop a card on an opponent's attacking creature
		if GameManager.current_phase == GameManager.Phase.DECLARE_BLOCKERS:
			var target_card = card_data
			var source_card = data.get("data")

			# Target must be an attacker
			if GameManager.attacking_creatures.has(target_card.instance_id):
				# Source must be our creature on board
				if data.get("source_node").get_parent().name == "Board" and int(source_card.get("owner_id", -1)) == multiplayer.get_unique_id() and int(GameManager.get_active_player_id()) == multiplayer.get_unique_id() and Keywords.block_reason(target_card, source_card).is_empty():
					# Highlight only a legal block.
					modulate = Color(1.5, 1.5, 1.5)
					return true
		# Graft activation: own graft creature on board can drop onto another own board card during MAIN_PHASE_1
		if GameManager.current_phase == GameManager.Phase.MAIN_PHASE_1:
			var target_card = card_data
			var source_card = data.get("data")
			if data.get("source_node").get_parent().name == "Board" and source_card.get("abilities", []).has("接木"):
				if source_card.owner_id == target_card.owner_id and source_card.instance_id != target_card.instance_id:
					modulate = Color(1.5, 1.5, 1.5)
					return true
		# 毒虫の能力: マナゾーンのカードにドロップ
		if GameManager.current_phase == GameManager.Phase.MAIN_PHASE_1 or GameManager.current_phase == GameManager.Phase.MAIN_PHASE_2:
			var source_card = data.get("data")
			if data.get("source_node").get_parent().name == "Board" and source_card.get("effect", "") == "mana_to_grave_buff":
				# ターゲットがマナゾーンのカードであることを確認
				if get_parent().name == "ManaZone":
					if source_card.owner_id == card_data.owner_id:
						modulate = Color(1.5, 1.5, 1.5)
						return true

	modulate = Color(1, 1, 1)
	return false

func _drop_data(_at_position, data):
	if GameManager.current_phase == GameManager.Phase.DECLARE_BLOCKERS:
		var target_id = card_data.instance_id
		var source_id = data.get("data").instance_id
		GameManager.assign_blocker.rpc(target_id, source_id)
		return
	if GameManager.current_phase == GameManager.Phase.MAIN_PHASE_1:
		var source_card = data.get("data")
		if data.get("source_node").get_parent().name == "Board" and source_card.get("abilities", []).has("接木"):
			var target_id = card_data.instance_id
			var source_id = source_card.instance_id
			GameManager.activate_graft.rpc(source_id, target_id)
			return
	# 毒虫の能力: マナゾーンのカードにドロップ
	if GameManager.current_phase == GameManager.Phase.MAIN_PHASE_1 or GameManager.current_phase == GameManager.Phase.MAIN_PHASE_2:
		var source_card = data.get("data")
		if data.get("source_node").get_parent().name == "Board" and source_card.get("effect", "") == "mana_to_grave_buff":
			if get_parent().name == "ManaZone":
				var card_id = source_card.instance_id
				var mana_card_id = card_data.instance_id
				GameManager.activate_mana_to_grave_buff.rpc(card_id, mana_card_id)
				return

func _apply_image_focus():
	# Preserve the original file; crop only this card's thumbnail around its subject.
	if not source_texture or not card_data.has("image_focus_y"): return
	if image_rect.size.x <= 0 or image_rect.size.y <= 0: return
	var texture_size = source_texture.get_size()
	var aspect = image_rect.size.x / image_rect.size.y
	var crop_width = minf(texture_size.x, texture_size.y * aspect)
	var crop_height = crop_width / aspect
	var center_y = clampf(float(card_data.image_focus_y), 0.0, 1.0) * texture_size.y
	var top = clampf(center_y - crop_height / 2, 0.0, texture_size.y - crop_height)
	var atlas = AtlasTexture.new()
	atlas.atlas = source_texture
	atlas.region = Rect2((texture_size.x - crop_width) / 2, top, crop_width, crop_height)
	image_rect.texture = atlas

func _update_state_badge():
	if not is_instance_valid(state_badge): return
	var zone = "board" if get_parent().name == "Board" else ("hand" if get_parent().name == "Hand" else "")
	var context = {"viewer": multiplayer.get_unique_id(), "turn": GameManager.turn_player_id,
		"phase": GameManager.current_phase, "finished": GameManager.game_over, "attacking": is_attacking}
	var state = Keywords.status(card_data, zone, context)
	state_badge.visible = not state.is_empty()
	if not state.is_empty():
		state_badge.text = state.badge
		state_badge.add_theme_color_override("font_color", Color(0.55, 1, 0.72) if state.ready else Color(1, 0.78, 0.4))
