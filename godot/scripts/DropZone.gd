extends Control

@export var zone_type: String = "field" # "field" or "mana"

func _drop_data(_at_position, data):
	modulate = Color(1, 1, 1, 1) # Reset color
	var card_data = data.get("data", {})
	var inst_id = card_data.get("instance_id", "")
	
	if zone_type == "mana":
		GameManager.play_card.rpc(inst_id, true)
	else:
		# Check if card has a targeted effect
		var effect = card_data.get("effect", "")
		if effect in ["damage_2", "tap_damage_1", "talent_buff", "bounce", "backflow", "sacrifice_draw_3", "steal_control"]:
			# Need to target a creature or mana card
			get_tree().root.get_child(get_tree().root.get_child_count()-1).start_effect_targeting(inst_id, false)
		else:
			# Play immediately (draw_2_discard_1 will trigger post-effect targeting from GameManager)
			GameManager.play_card.rpc(inst_id, false)

func _notification(what):
	if what == NOTIFICATION_DRAG_BEGIN:
		pass
	elif what == NOTIFICATION_DRAG_END:
		modulate = Color(1, 1, 1, 1)

func _can_drop_data_visual(data):
	if data is Dictionary and data.get("type") == "card":
		var card_data = data.get("data", {})
		if card_data.has("instance_id"):
			if zone_type == "mana":
				modulate = Color(0.8, 0.9, 1.2, 1) # Blueish tint for Mana
			else:
				modulate = Color(1.2, 1.2, 1.2, 1) # Brighten for Field
			return true
	return false

func _can_drop_data(_at_position, data):
	return _can_drop_data_visual(data)
