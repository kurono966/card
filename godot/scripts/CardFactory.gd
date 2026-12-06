extends RefCounted
## Converts card definitions into independent, mutable match instances.

static var next_instance_id = 0

static func create(definition: Dictionary, peer_id: int, index: int) -> Dictionary:
	var card = definition.duplicate(true)
	next_instance_id += 1
	card["instance_id"] = "%d_%d_%d_%d" % [peer_id, Time.get_ticks_usec(), index, next_instance_id]
	card["base_defense"] = card["defense"]
	card["base_attack"] = card["attack"]
	card["is_tapped"] = false
	card["can_attack"] = false
	card["damage_taken_this_turn"] = false
	card["talent_pending"] = false
	card["graft_used"] = false
	card["mana_to_grave_used"] = false
	card["owner_id"] = 1
	return card
