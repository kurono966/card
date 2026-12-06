extends Node

enum Phase {
	MAIN_PHASE_1,
	DECLARE_ATTACKERS,
	DECLARE_BLOCKERS,
	MAIN_PHASE_2,
	END_PHASE
}

# --- State ---
var current_phase = Phase.MAIN_PHASE_1
var turn_player_id = 1
var players = {} # peer_id -> Dictionary (State)
var attacking_creatures = [] # List of instance_ids
var blocking_assignments = {} # attacker_id -> [blocker_id1, blocker_id2, ...]

var game_over = false
var winner_id = -1 # 0 means draw
var result_reason = ""
var match_generation = 0

var is_solo = false
const AI_ID = 2
const DeckStorage = preload("res://scripts/DeckStorage.gd")
const CardFactory = preload("res://scripts/CardFactory.gd")
const CardCatalog = preload("res://scripts/CardData.gd")
const AIPlanner = preload("res://scripts/AIPlanner.gd")
const Keywords = preload("res://scripts/CardKeywords.gd")
var selected_deck_name = "Default"
var turn_count = 0
var player_turn_counts = {} # player_id -> turn_count
var first_player_id = -1

var is_ai_thinking = false
var skip_next_main_phase_player_id = -1 # 時間凍結: 次のターンのメインをスキップするプレイヤーID
var discard_targeting_player_id = -1 # Track which player needs to choose a card to discard
var stolen_cards = [] # Track cards stolen by 職場体験: [{"instance_id": str, "original_owner_id": int, "current_controller_id": int}]
signal state_updated
signal card_played(player_id: int, card_name: String, card_cost: int, is_echo: bool)
signal damage_dealt(target_id: String, amount: int, is_healing: bool)
signal combat_struck(attacker_id: String, target_id: String, amount: int)
signal buff_applied(player_id: int, buff_type: String)
signal discard_targeting_needed(player_id: int) # Called when player needs to choose which card to discard
signal card_discarded(player_id: int, card_name: String)
signal ability_activated(player_id: int, ability_name: String, target_name: String)

func _ready():
	# Keep presentation events available on both local and remote games.
	damage_dealt.connect(_on_damage_dealt)
	buff_applied.connect(_relay_buff)

@rpc("authority", "call_remote", "reliable")
func notify_damage(target_id: String, amount: int, is_healing: bool):
	if multiplayer.is_server(): return
	damage_dealt.emit(target_id, amount, is_healing)

func _relay_buff(player_id: int, buff_type: String):
	if multiplayer.is_server() and not is_solo:
		notify_buff.rpc(player_id, buff_type)

@rpc("authority", "call_remote", "reliable")
func notify_buff(player_id: int, buff_type: String):
	if multiplayer.is_server(): return
	buff_applied.emit(player_id, buff_type)

@rpc("authority", "call_local", "reliable")
func notify_combat_struck(attacker_id: String, target_id: String, amount: int):
	combat_struck.emit(attacker_id, target_id, amount)

# --- Initialization ---
func start_game():
	if not multiplayer.is_server() and not is_solo: return
	match_generation += 1
	game_over = false
	winner_id = -1
	result_reason = ""
	players.clear()
	player_turn_counts.clear()
	attacking_creatures.clear()
	blocking_assignments.clear()
	stolen_cards.clear()
	discard_targeting_player_id = -1
	skip_next_main_phase_player_id = -1
	turn_count = 0
	players[1] = create_player_state(1)
	if is_solo: players[AI_ID] = create_player_state(AI_ID)
	else:
		for peer_id in multiplayer.get_peers():
			players[peer_id] = create_player_state(peer_id)
	for p_id in players:
		var p = players[p_id]
		# Load custom deck for human players, random for AI
		if is_solo and int(p_id) == AI_ID:
			p.deck = generate_random_deck()
		else:
			p.deck = load_custom_deck()
			if p.deck.is_empty(): p.deck = generate_random_deck()

		for i in range(5):
			_draw_card(p)

	if not damage_dealt.is_connected(_on_damage_dealt):
		damage_dealt.connect(_on_damage_dealt)

	# Randomly select first player
	var player_ids = players.keys()
	player_ids.shuffle()
	var first_player = player_ids[0]
	first_player_id = first_player

	# Initialize turn counts
	for p_id in players:
		player_turn_counts[p_id] = 0

	start_turn(first_player)
	broadcast_state()

func create_player_state(id):
	return {
		"peer_id": id,
		"life": 20,
		"failed_draw": false,
		"max_mana": 0,
		"current_mana": 0,
		"hand": [],
		"deck": [],
		"played_cards": [],
		"mana_cards": [],
		"graveyard": [],
		"mana_played_this_turn": false,
		"cards_played_this_turn": 0
	}

func generate_random_deck():
	var deck = []
	for i in range(40):
		deck.append(CardFactory.create(CardCatalog.ALL_CARDS.pick_random(), multiplayer.get_unique_id(), i))
	deck.shuffle()
	return deck

func load_custom_deck() -> Array:
	var deck = []
	var saved_decks = DeckStorage.load_or_starter_decks()
	if saved_decks.is_empty():
		return deck
	var deck_name = selected_deck_name
	if not saved_decks.has(deck_name):
		deck_name = saved_decks.keys()[0]
	for card_id in saved_decks[deck_name]:
		var definition = CardCatalog.get_card_by_id(card_id)
		if not definition.is_empty():
			deck.append(CardFactory.create(definition, multiplayer.get_unique_id(), deck.size()))
	deck.shuffle()
	return deck

func start_turn(player_id):
	if _check_game_over(): return
	is_ai_thinking = false
	turn_player_id = player_id
	turn_count += 1

	# Track individual player turn counts
	if not player_turn_counts.has(player_id):
		player_turn_counts[player_id] = 0
	player_turn_counts[player_id] += 1

	var p = _get_player_data(player_id)
	if p:
		p.current_mana = p.max_mana
		p.mana_played_this_turn = false
		p.cards_played_this_turn = 0
		# 後攻プレイヤーの最初のターン（先攻プレイヤーではない、かつターン数が1）は2枚ドロー
		if int(player_id) != int(first_player_id) and player_turn_counts[player_id] == 1:
			for i in range(2):
				_draw_card(p)
		else:
			_draw_card(p)

	for p_id in players:
		var player = players[p_id]
		for card in player.played_cards:
			card["defense"] = card.get("base_defense", card["defense"])
			card["attack"] = card.get("base_attack", card["attack"])
			card["berserk_active"] = false
			if card.get("abilities", []).has("狂化"):
				_check_berserk(card, p_id)
			card["damage_taken_this_turn"] = false
			card["talent_pending"] = false
			card["graft_used"] = false
			card["mana_to_grave_used"] = false
			if int(p_id) == int(turn_player_id):
				card["is_tapped"] = false
				card["can_attack"] = true

	attacking_creatures.clear()
	blocking_assignments.clear()

	# 時間凍結: このプレイヤーのメインをスキップ
	if int(skip_next_main_phase_player_id) == int(player_id):
		skip_next_main_phase_player_id = -1
		current_phase = Phase.END_PHASE
	else:
		current_phase = Phase.MAIN_PHASE_1

	# 翠紋の導師の効果：自ターン開始時に墓地からエコーを1枚回収
	var has_verdant_sage = false
	for card in p.played_cards:
		if card.get("abilities", []).has("再循"):
			has_verdant_sage = true
			break

	if has_verdant_sage:
		var all_echo_cards = []
		for pid in players:
			for grave_card in players[pid].graveyard:
				if grave_card.get("card_type", "entity") == "echo":
					all_echo_cards.append({"card": grave_card, "owner_pid": pid})
		if all_echo_cards.size() > 0:
			all_echo_cards.shuffle()
			var recovered = all_echo_cards[0]
			var recovered_card = recovered["card"]
			var owner_pid = recovered["owner_pid"]
			players[owner_pid].graveyard.erase(recovered_card)
			recovered_card["is_tapped"] = false
			recovered_card["can_attack"] = false
			p.hand.append(recovered_card)

	broadcast_state()

func _get_player_data(id):
	if players.has(id): return players[id]
	if players.has(int(id)): return players[int(id)]
	if players.has(str(id)): return players[str(id)]
	return null

# --- Match rules and synchronization ---
func _draw_card(player):
	if player.deck.is_empty():
		player.failed_draw = true
	else:
		player.hand.append(player.deck.pop_front())

func _check_game_over() -> bool:
	if game_over: return true
	if players.size() != 2: return false
	var defeated = []
	for pid in players:
		var player = players[pid]
		if player.life <= 0 or player.get("failed_draw", false):
			defeated.append(int(pid))
	if defeated.is_empty(): return false
	game_over = true
	winner_id = 0 if defeated.size() == 2 else _get_other_id(defeated[0])
	result_reason = "draw" if defeated.size() == 2 else ("deck_out" if _get_player_data(defeated[0]).get("failed_draw", false) else "life")
	discard_targeting_player_id = -1
	is_ai_thinking = false
	return true

func _action_player(sender_id: int, solo_actor: int) -> int:
	if game_over: return -1
	if is_solo: return solo_actor
	# Local calls belong to the host, never to the current turn's player.
	var actor = multiplayer.get_unique_id() if sender_id == 0 else sender_id
	return actor if _get_player_data(actor) != null else -1

func _state_for_player(viewer_id: int) -> Dictionary:
	var visible = players.duplicate(true)
	for pid in visible:
		var player = visible[pid]
		# Keep counts, but never transmit deck order or the opponent's hand.
		player.deck = _hidden_cards(player.deck.size())
		if int(pid) != viewer_id:
			player.hand = _hidden_cards(player.hand.size())
	return visible

func _hidden_cards(count: int) -> Array:
	var hidden = []
	hidden.resize(count)
	hidden.fill(null)
	return hidden

func broadcast_state():
	if not multiplayer.is_server() and not is_solo: return
	_check_game_over()
	for p_id in players:
		for card in players[p_id].hand: card["owner_id"] = int(p_id)
		for card in players[p_id].played_cards: card["owner_id"] = int(p_id)
	if not is_solo:
		for peer_id in multiplayer.get_peers():
			sync_state.rpc_id(peer_id, current_phase, turn_player_id, _state_for_player(peer_id), attacking_creatures, blocking_assignments, game_over, winner_id, result_reason, discard_targeting_player_id)
	state_updated.emit()
	if is_solo and not game_over and get_active_player_id() == AI_ID:
		trigger_ai_action_if_needed.call_deferred()

@rpc("authority", "call_remote", "reliable")
func sync_state(_phase, _turn_id, _players, _attackers, _blockers, finished: bool, winner: int, reason: String, discard_player: int):
	# The authoritative host must retain its full private state.
	if multiplayer.is_server(): return
	current_phase = _phase
	turn_player_id = _turn_id
	players = _players
	attacking_creatures = _attackers
	blocking_assignments = _blockers
	game_over = finished
	winner_id = winner
	result_reason = reason
	discard_targeting_player_id = discard_player
	state_updated.emit()

@rpc("any_peer", "call_local", "reliable")
func request_state():
	if multiplayer.is_server() or is_solo: broadcast_state()

# --- AI execution: one legal action, then re-evaluate the updated position. ---
func trigger_ai_action_if_needed():
	if game_over or not is_solo or get_active_player_id() != AI_ID: return
	if is_ai_thinking: return
	is_ai_thinking = true
	var generation = match_generation
	await get_tree().create_timer(0.35).timeout
	if generation != match_generation: return
	if game_over or not is_solo or get_active_player_id() != AI_ID:
		is_ai_thinking = false
		return
	_perform_ai_action()
	is_ai_thinking = false
	if not game_over and is_solo and get_active_player_id() == AI_ID:
		trigger_ai_action_if_needed.call_deferred()

func _ai_announced_attackers() -> Array:
	var attackers = []
	for instance_id in attacking_creatures:
		var card = _find_card(instance_id)
		if card: attackers.append(card)
	return attackers

func _perform_ai_action():
	var me = _get_player_data(AI_ID)
	var opponent = _get_player_data(_get_other_id(AI_ID))
	if not me or not opponent: return
	if discard_targeting_player_id == AI_ID:
		var discard = AIPlanner.choose_discard(me, opponent)
		if not discard.is_empty(): complete_discard(discard)
		return
	match current_phase:
		Phase.MAIN_PHASE_1, Phase.MAIN_PHASE_2:
			var mana_card = AIPlanner.choose_mana(me, opponent, current_phase)
			if not mana_card.is_empty():
				play_card(mana_card, true)
				return
			var action = AIPlanner.choose_play(me, opponent, current_phase)
			if not action.is_empty():
				play_card(action.id, false, action.target)
				return
			next_phase()
		Phase.DECLARE_ATTACKERS:
			var chosen = AIPlanner.choose_attackers(me, opponent)
			for instance_id in chosen:
				if not attacking_creatures.has(instance_id): toggle_attacker(instance_id)
			next_phase()
		Phase.DECLARE_BLOCKERS:
			var attackers = _ai_announced_attackers()
			var trick = AIPlanner.choose_defensive_play(me, opponent, attackers)
			if not trick.is_empty():
				play_card(trick.id, false, trick.target)
				return
			var plan = AIPlanner.plan_blocks(attackers, me.played_cards, opponent.life, me.life)
			for attacker_id in plan.assignments:
				for blocker_id in plan.assignments[attacker_id]:
					assign_blocker(attacker_id, blocker_id)
			next_phase()
		Phase.END_PHASE:
			next_phase()

# --- Actions ---
@rpc("any_peer", "call_local", "reliable")
func play_card(card_instance_id: String, as_mana: bool, target_id: String = ""):
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	var p_id = _action_player(multiplayer.get_remote_sender_id(), get_active_player_id())
	if discard_targeting_player_id != -1: return
	var p = _get_player_data(p_id)
	if not p:
		print("ERROR: Player data not found for p_id=", p_id)
		return

	var card_index = -1
	for i in range(p.hand.size()):
		if p.hand[i].instance_id == card_instance_id:
			card_index = i; break
	if card_index == -1: return
	var card = p.hand[card_index]
	if not as_mana and not _valid_effect_target(p_id, card.get("effect", ""), target_id): return

	var is_echo = card.get("card_type", "entity") == "echo"
	var card_timing = card.get("timing", "")

	# Phase check: echo cards with declare_blockers timing can be played by the defending player
	if is_echo and card_timing == "declare_blockers" and current_phase == Phase.DECLARE_BLOCKERS:
		if int(p_id) != _get_other_id(turn_player_id) or as_mana: return
	elif p_id != turn_player_id or current_phase not in [Phase.MAIN_PHASE_1, Phase.MAIN_PHASE_2]:
		return

	if as_mana:
		if not p.mana_played_this_turn:
			p.mana_cards.append(p.hand.pop_at(card_index))
			_update_max_mana(p_id)
			p.current_mana += 1
			state_updated.emit()
			p.mana_played_this_turn = true
	else:
		# play_restriction checks
		var restriction = card.get("play_restriction", "")
		if restriction == "max_mana_1" and p.max_mana != 1: return

		# main1_only entity restriction
		if card.get("abilities", []).has("限召") and current_phase != Phase.MAIN_PHASE_1:
			return

		# lockdown: 場にlockdownカードがある場合、1ターンに1枚しかプレイできない
		var lockdown_active = false
		for pid in players:
			for c in players[pid].played_cards:
				if c.get("abilities", []).has("封鎖"):
					lockdown_active = true
					break
			if lockdown_active: break
		if lockdown_active and p.cards_played_this_turn >= 1:
			return

		if p.current_mana >= card.mana_cost:
			p.hand.remove_at(card_index)
			p.current_mana -= card.mana_cost
			state_updated.emit()
			p.cards_played_this_turn += 1

			if is_echo:
				# Echo cards: trigger effect then go to graveyard
				p.graveyard.append(card)
				if card.get("effect", "") != "":
					trigger_card_effect(p_id, card["effect"], target_id)
				else:
					AudioManager.play_rpc.rpc("play")
			else:
				# Entity cards: stay on field
				if card.get("abilities", []).has("迅速"):
					card["can_attack"] = true
				else:
					card["can_attack"] = false
				p.played_cards.append(card)
				# 狂化: 自分のライフ5以下なら+3/+3
				if card.get("abilities", []).has("狂化"):
					_check_berserk(card, p_id)
				if card.get("effect", "") != "":
					trigger_card_effect(p_id, card["effect"], target_id)
				else:
					AudioManager.play_rpc.rpc("play")

			notify_card_played.rpc(p_id, card["name"], card["mana_cost"], is_echo)
	broadcast_state()

@rpc("authority", "call_local", "reliable")
func notify_card_played(player_id: int, card_name: String, card_cost: int, is_echo: bool):
	card_played.emit(player_id, card_name, card_cost, is_echo)

@rpc("authority", "call_local", "reliable")
func notify_card_discarded(player_id: int, card_name: String):
	card_discarded.emit(player_id, card_name)

@rpc("authority", "call_local", "reliable")
func notify_ability_activated(player_id: int, ability_name: String, target_name: String):
	ability_activated.emit(player_id, ability_name, target_name)

@rpc("any_peer", "call_local", "reliable")
func activate_graft(source_instance_id: String, target_instance_id: String):
	if discard_targeting_player_id != -1: return
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	var p_id = _action_player(multiplayer.get_remote_sender_id(), turn_player_id)
	if int(p_id) != int(turn_player_id): return
	if current_phase != Phase.MAIN_PHASE_1: return
	var p = _get_player_data(p_id)
	if not p: return
	if p.current_mana < 1: return
	var source = _find_card(source_instance_id)
	var target = _find_card(target_instance_id)
	if not source or not target: return
	if int(source.owner_id) != int(p_id) or int(target.owner_id) != int(p_id): return
	if source.instance_id == target.instance_id: return
	if not source.get("abilities", []).has("接木"): return
	if source.get("graft_used", false): return
	# Only own played cards can be equipped
	var source_index = -1
	for i in range(p.played_cards.size()):
		if p.played_cards[i].instance_id == source_instance_id:
			source_index = i
			break
	if source_index == -1: return
	var target_index = -1
	for i in range(p.played_cards.size()):
		if p.played_cards[i].instance_id == target_instance_id:
			target_index = i
			break
	if target_index == -1: return
	var add_attack = target.get("attack", 0)
	var add_defense = target.get("defense", 0)
	var base_attack = source.get("base_attack", source.get("attack", 0))
	var base_defense = source.get("base_defense", source.get("defense", 0))
	source["attack"] = base_attack + add_attack
	source["defense"] = base_defense + add_defense
	source["base_attack"] = base_attack + add_attack
	source["base_defense"] = base_defense + add_defense
	source["graft_used"] = true
	# Move equipped card to graveyard
	var equipped_card = p.played_cards[target_index]
	p.played_cards.remove_at(target_index)
	p.graveyard.append(equipped_card)
	p.current_mana -= 1
	AudioManager.play_rpc.rpc("play")
	broadcast_state()

@rpc("any_peer", "call_local", "reliable")
func activate_mana_to_grave_buff(card_instance_id: String, mana_card_instance_id: String):
	if discard_targeting_player_id != -1: return
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	var p_id = _action_player(multiplayer.get_remote_sender_id(), turn_player_id)
	if int(p_id) != int(turn_player_id): return
	if current_phase != Phase.MAIN_PHASE_1 and current_phase != Phase.MAIN_PHASE_2: return
	var p = _get_player_data(p_id)
	if not p: return
	var card = _find_card(card_instance_id)
	if not card: return
	if int(card.owner_id) != int(p_id): return
	if card.get("effect", "") != "mana_to_grave_buff": return
	if card.get("mana_to_grave_used", false): return
	# Find the mana card
	var mana_index = -1
	for i in range(p.mana_cards.size()):
		if p.mana_cards[i].instance_id == mana_card_instance_id:
			mana_index = i
			break
	if mana_index == -1: return
	# Send mana card to graveyard
	var mana_card = p.mana_cards.pop_at(mana_index)
	p.graveyard.append(mana_card)
	_update_max_mana(p_id)
	# Permanently buff the creature
	card["attack"] += 1
	card["defense"] += 1
	card["base_attack"] = card.get("base_attack", card["attack"] - 1) + 1
	card["base_defense"] = card.get("base_defense", card["defense"] - 1) + 1
	card["mana_to_grave_used"] = true
	AudioManager.play_rpc.rpc("play")
	broadcast_state()

@rpc("any_peer", "call_local", "reliable")
func complete_discard(card_instance_id: String):
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	if discard_targeting_player_id == -1: return
	if _action_player(multiplayer.get_remote_sender_id(), discard_targeting_player_id) != int(discard_targeting_player_id): return

	var p = _get_player_data(discard_targeting_player_id)
	if not p: return

	# Find and discard the selected card
	for i in range(p.hand.size()):
		if p.hand[i].instance_id == card_instance_id:
			var discarded = p.hand.pop_at(i)
			p.graveyard.append(discarded)
			notify_card_discarded.rpc(discard_targeting_player_id, discarded["name"])
			discard_targeting_player_id = -1
			broadcast_state()
			return

func _valid_effect_target(player_id: int, effect: String, target_id: String) -> bool:
	if target_id.is_empty(): return true
	var target = _find_card(target_id)
	match effect:
		"damage_2":
			return target_id == "player_" + str(_get_other_id(player_id)) or (target != null and _find_card_controller(target_id) == _get_other_id(player_id))
		"tap_damage_1", "bounce":
			return target != null
		"talent_buff":
			return target != null and target.get("abilities", []).is_empty() and target.get("effect", "") == ""
		"sacrifice_draw_3":
			return target != null and _find_card_controller(target_id) == player_id
		"steal_control":
			return target != null and _find_card_controller(target_id) == _get_other_id(player_id)
		"backflow":
			for player in players.values():
				for mana_card in player.mana_cards:
					if mana_card.instance_id == target_id: return true
			return false
		"draw_2_discard_1":
			for hand_card in _get_player_data(player_id).hand:
				if hand_card.instance_id == target_id: return true
			return false
	return true

func trigger_card_effect(player_id, effect, target_id):
	AudioManager.play_rpc.rpc("play")
	match effect:
		"draw_1":
			var p = _get_player_data(player_id)
			if p: _draw_card(p)
		"damage_2":
			var target_name = ""
			if target_id != "":
				# Check if target is a player (format: "player_X")
				if target_id.begins_with("player_"):
					var target_player_id = target_id.split("_")[1]
					var target_player = _get_player_data(int(target_player_id))
					if target_player:
						target_name = "OPPONENT" if int(target_player_id) == _get_other_id(player_id) else "YOU"
						target_player.life -= 2
						damage_dealt.emit(target_id, 2, false)
				else:
					var target_card = _find_card(target_id)
					if target_card:
						target_name = target_card["name"]
					_apply_damage_to_id(target_id, 2)
			else:
				var opp_id = _get_other_id(player_id)
				var opp = _get_player_data(opp_id)
				if opp:
					target_name = "OPPONENT"
					opp.life -= 2
					damage_dealt.emit("player_" + str(opp_id), 2, false)
			notify_ability_activated.rpc(player_id, "damage_2", target_name)
		"heal_3":
			var p = _get_player_data(player_id)
			if p:
				p.life += 3
				damage_dealt.emit("player_" + str(player_id), 3, true)
		"tap_damage_1":
			var target_name = ""
			if target_id != "":
				var target_card = _find_card(target_id)
				if target_card:
					target_name = target_card["name"]
				_tap_card_by_id(target_id)
				_apply_damage_to_id(target_id, 1)
			notify_ability_activated.rpc(player_id, "tap_damage_1", target_name)
		"talent_buff":
			var target_name = ""
			if target_id != "":
				var target = _find_card(target_id)
				if target:
					target_name = target["name"]
					# Only vanilla cards (no abilities, no effect)
					var is_vanilla = target.get("abilities", []).is_empty() and target.get("effect", "") == ""
					if is_vanilla:
						target["attack"] += 5
						target["talent_pending"] = true
			notify_ability_activated.rpc(player_id, "talent_buff", target_name)
		"aoe_damage_2":
			# 一閃: 相手の全エンティティに2ダメージ
			var opp_id = _get_other_id(player_id)
			var opp = _get_player_data(opp_id)
			if opp:
				var dead = []
				for card in opp.played_cards:
					card["defense"] -= 2
					card["damage_taken_this_turn"] = true
					if card["defense"] <= 0: dead.append(card.instance_id)
				for cid in dead: _remove_card_from_field(cid)
		"lightning_storm":
			# かみなり: 場のカードからランダムに3枚を選び、10ダメージ
			var all_cards = []
			for pid in players:
				for card in players[pid].played_cards:
					all_cards.append(card)
			if all_cards.size() > 0:
				all_cards.shuffle()
				for i in range(min(3, all_cards.size())):
					var card = all_cards[i]
					_apply_damage_to_id(card.instance_id, 10)
		"godly_whim":
			# 神の気まぐれ: 山札からランダムに1〜6枚引く
			var p = _get_player_data(player_id)
			if p:
				var draw_count = randi() % 6 + 1
				for i in range(draw_count):
					_draw_card(p)
		"reanimate_1":
			# 冒涜: 墓地から最後のエンティティを防御力1で復活
			var p = _get_player_data(player_id)
			if p:
				# 最後に死んだエンティティを探す
				for i in range(p.graveyard.size() - 1, -1, -1):
					var dead_card = p.graveyard[i]
					if dead_card.get("card_type", "entity") == "entity":
						p.graveyard.remove_at(i)
						dead_card["defense"] = 1
						dead_card["base_defense"] = 1
						dead_card["is_tapped"] = false
						dead_card["can_attack"] = false
						dead_card["damage_taken_this_turn"] = false
						dead_card["talent_pending"] = false
						p.played_cards.append(dead_card)
						break
		"bounce":
			# 引き潮: 対象を手札に戻す
			var target_name = ""
			if target_id != "":
				for pid in players:
					var pp = players[pid]
					for i in range(pp.played_cards.size()):
						if pp.played_cards[i].instance_id == target_id:
							var bounced = pp.played_cards.pop_at(i)
							target_name = bounced["name"]
							bounced["defense"] = bounced.get("base_defense", bounced["defense"])
							bounced["attack"] = bounced.get("base_attack", bounced["attack"])
							bounced["is_tapped"] = false
							bounced["can_attack"] = false
							pp.hand.append(bounced)
							return
			notify_ability_activated.rpc(player_id, "bounce", target_name)
		"backflow":
			# 逆流: 対象のマナカードをオーナーの手札に戻す
			var target_name = ""
			if target_id != "":
				for pid in players:
					var pp = players[pid]
					for i in range(pp.mana_cards.size()):
						var mc = pp.mana_cards[i]
						if mc.instance_id == target_id:
							var bounced = pp.mana_cards.pop_at(i)
							target_name = mc["name"]
							_update_max_mana(int(pid))

							var owner_id = bounced.get("euphoria_owner_id", bounced.get("owner_id", int(pid)))
							var owner = _get_player_data(owner_id)
							if owner:
								bounced["defense"] = bounced.get("base_defense", bounced.get("defense", 0))
								bounced["attack"] = bounced.get("base_attack", bounced.get("attack", 0))
								bounced["is_tapped"] = false
								bounced["can_attack"] = false
								owner.hand.append(bounced)
							return
			notify_ability_activated.rpc(player_id, "backflow", target_name)
		"euphoria":
			# ユーフォリア: 自分の墓地から相手のマナゾーンへ移動
			var eu_p = _get_player_data(player_id)
			var eu_opp_id = _get_other_id(player_id)
			var eu_opp = _get_player_data(eu_opp_id)
			if eu_p and eu_opp:
				for i in range(eu_p.graveyard.size() - 1, -1, -1):
					var eu_card = eu_p.graveyard[i]
					if eu_card.get("effect", "") == "euphoria":
						eu_p.graveyard.pop_at(i)
						eu_card["euphoria_owner_id"] = int(player_id)
						eu_opp.mana_cards.append(eu_card)
						_update_max_mana(eu_opp_id)
						break
		"half_life_atk_buff_3":
			# 革命の火蓋: ライフ半減、味方全ATK+3
			var p = _get_player_data(player_id)
			if p:
				p.life = p.life / 2
				damage_dealt.emit("player_" + str(player_id), p.life / 2, false)
				for card in p.played_cards:
					card["attack"] += 3
				buff_applied.emit(player_id, "atk_boost")
		"steal_card":
			# 強奪: 相手の手札からランダムに1枚カードを手に入れる
			var opp_id = _get_other_id(player_id)
			var opp = _get_player_data(opp_id)
			var me = _get_player_data(player_id)
			if opp and me and opp.hand.size() > 0:
				var random_index = randi() % opp.hand.size()
				var stolen_card = opp.hand.pop_at(random_index)
				me.hand.append(stolen_card)
		"discard_hand":
			# 精神汚染: 相手は手札を1枚捨てる
			var opp_id = _get_other_id(player_id)
			var opp = _get_player_data(opp_id)
			if opp and opp.hand.size() > 0:
				var random_index = randi() % opp.hand.size()
				var discarded_card = opp.hand.pop_at(random_index)
				opp.graveyard.append(discarded_card)
		"draw_2_discard_1":
			# 緊急補給: 2枚引いて1枚選んで捨てる
			var p = _get_player_data(player_id)
			if p:
				# Draw 2 cards
				for i in range(2):
					_draw_card(p)

				# Discard targeting: request player to choose which card to discard
				if target_id != "":
					# If target_id is provided, discard that specific card
					for i in range(p.hand.size()):
						if p.hand[i].instance_id == target_id:
							var discarded = p.hand.pop_at(i)
							p.graveyard.append(discarded)
							break
				else:
					# No target provided yet, request targeting from client
					discard_targeting_player_id = player_id
					discard_targeting_needed.emit(player_id)
		"atk_buff_all_2":
			# 勇気の号令: 味方全体にターン終了まで+2ATK
			var p = _get_player_data(player_id)
			if p:
				for card in p.played_cards:
					card["attack"] += 2
				buff_applied.emit(player_id, "atk_boost")
		"sacrifice_draw_3":
			# 生贄の儀式: 対象のエンティティを破壊して3枚ドロー
			var target_name = ""
			if target_id != "":
				var target = _find_card(target_id)
				if target:
					target_name = target["name"]
				if target and int(target.get("owner_id", -1)) == int(player_id):
					_remove_card_from_field(target_id)
					var p = _get_player_data(player_id)
					if p:
						for i in range(3):
							_draw_card(p)
			notify_ability_activated.rpc(player_id, "sacrifice_draw_3", target_name)
		"skip_opponent_turn":
			# 時間凍結: 相手の次のターンのメインフェイズをスキップ
			var opp_id = _get_other_id(player_id)
			skip_next_main_phase_player_id = opp_id
		"steal_control":
			# 職場体験: 相手のエンティティ1体のコントロールをエンドフェイズ開始時まで得る
			var target_name = ""
			if target_id != "":
				var target = _find_card(target_id)
				if target:
					target_name = target["name"]
					var original_owner = target.get("owner_id", -1)
					var current_controller = _find_card_controller(target_id)
					# Only steal if it's opponent's card
					if original_owner != -1 and int(original_owner) != int(player_id):
						# Move card from opponent's played_cards to player's played_cards
						for pid in players:
							var p = players[pid]
							for i in range(p.played_cards.size()):
								if p.played_cards[i].instance_id == target_id:
									var stolen = p.played_cards.pop_at(i)
									stolen["owner_id"] = int(player_id)
									# アンタップして召喚酔いを解除
									stolen["is_tapped"] = false
									stolen["can_attack"] = true
									_get_player_data(player_id).played_cards.append(stolen)
									# Track this stolen card
									stolen_cards.append({
										"instance_id": target_id,
										"original_owner_id": int(original_owner),
										"current_controller_id": int(player_id)
									})
									return
			notify_ability_activated.rpc(player_id, "steal_control", target_name)
	broadcast_state()

func _tap_card_by_id(instance_id):
	for p_id in players:
		for card in players[p_id].played_cards:
			if card.instance_id == instance_id:
				card["is_tapped"] = true
				return

func _apply_damage_to_id(instance_id, amount):
	for p_id in players:
		var p = players[p_id]
		for card in p.played_cards:
			if card.instance_id == instance_id:
				card["defense"] -= amount
				card["damage_taken_this_turn"] = true
				damage_dealt.emit(instance_id, amount, false)
				if card["defense"] <= 0: _remove_card_from_field(instance_id)
				return

func _get_other_id(id):
	for p_id in players:
		if int(p_id) != int(id): return int(p_id)
	return 0

func _update_max_mana(player_id):
	var p = _get_player_data(player_id)
	if not p: return
	p.max_mana = p.mana_cards.size()
	# Ensure current_mana doesn't exceed new max_mana
	if p.current_mana > p.max_mana:
		p.current_mana = p.max_mana

	# ユーフォリア: マナが8以上になった時、即座に墓地へ
	if p.max_mana >= 8:
		var eu_to_remove = []
		for j in range(p.mana_cards.size()):
			var mc = p.mana_cards[j]
			if mc.get("effect", "") == "euphoria":
				eu_to_remove.append(j)
		# マナカード削除処理（インデックス降順で削除）
		if eu_to_remove.size() > 0:
			eu_to_remove.reverse()
			for idx in eu_to_remove:
				var removed = p.mana_cards.pop_at(idx)
				p.graveyard.append(removed)
			# マナ最大値を再計算
			p.max_mana = p.mana_cards.size()
			if p.current_mana > p.max_mana:
				p.current_mana = p.max_mana

func _check_berserk(card, player_id):
	var p = _get_player_data(player_id)
	if not p: return
	if p.life <= 5:
		if not card.get("berserk_active", false):
			card["attack"] += 3
			card["defense"] += 3
			card["berserk_active"] = true
	else:
		if card.get("berserk_active", false):
			card["attack"] -= 3
			card["defense"] -= 3
			card["berserk_active"] = false

func _on_damage_dealt(target_id: String, amount: int, is_healing: bool):
	if multiplayer.is_server() and not is_solo:
		notify_damage.rpc(target_id, amount, is_healing)
	if target_id.begins_with("player_"):
		var player_id = int(target_id.split("_")[1])
		var p = _get_player_data(player_id)
		if p:
			for card in p.played_cards:
				if card.get("abilities", []).has("狂化"):
					_check_berserk(card, player_id)

func _get_ai_target_for_effect(player_id, effect):
	var me = _get_player_data(player_id)
	var opponent = _get_player_data(_get_other_id(player_id))
	if not me or not opponent: return ""
	return AIPlanner.choose_target(me, opponent, effect, current_phase)

@rpc("any_peer", "call_local", "reliable")
func toggle_attacker(card_instance_id: String):
	if discard_targeting_player_id != -1: return
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	var p_id = _action_player(multiplayer.get_remote_sender_id(), turn_player_id)
	if p_id != turn_player_id: return
	if current_phase != Phase.DECLARE_ATTACKERS: return

	if attacking_creatures.has(card_instance_id):
		attacking_creatures.erase(card_instance_id)
		_set_card_tapped(card_instance_id, false)
	else:
		var card = _find_card(card_instance_id)
		# Prevent attack if card is marked as unable to attack
		# Also prevent attacking with cards that don't belong to the current player
		if card and int(card.get("owner_id", -1)) == int(p_id) and card.get("can_attack", false) and not card.get("is_tapped", false) and not card.get("abilities", []).has("不攻"):
			attacking_creatures.append(card_instance_id)
			# vigilance: 攻撃してもタップしない
			if not card.get("abilities", []).has("警戒"):
				_set_card_tapped(card_instance_id, true)
	broadcast_state()

func _set_card_tapped(id, tapped):
	for p_id in players:
		for card in players[p_id].played_cards:
			if card.instance_id == id:
				card["is_tapped"] = tapped
				return

@rpc("any_peer", "call_local", "reliable")
func assign_blocker(attacker_id: String, blocker_id: String):
	if discard_targeting_player_id != -1: return
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	var p_id = _action_player(multiplayer.get_remote_sender_id(), get_active_player_id())
	if p_id != _get_other_id(turn_player_id): return
	if current_phase != Phase.DECLARE_BLOCKERS: return

	var attacker_card = _find_card(attacker_id)
	var blocker_card = _find_card(blocker_id)
	if not attacking_creatures.has(attacker_id): return
	if not attacker_card or not blocker_card: return
	if _find_card_controller(attacker_id) != int(turn_player_id): return
	if _find_card_controller(blocker_id) != int(p_id) or blocker_card.get("is_tapped", false): return
	if not Keywords.block_reason(attacker_card, blocker_card).is_empty(): return

	# Prevent one blocker from blocking multiple attackers
	for existing_attacker_id in blocking_assignments:
		if blocker_id in blocking_assignments[existing_attacker_id]:
			return

	if not blocking_assignments.has(attacker_id): blocking_assignments[attacker_id] = []
	if not blocking_assignments[attacker_id].has(blocker_id):
		blocking_assignments[attacker_id].append(blocker_id)
	broadcast_state()

func _find_card(id):
	for p_id in players:
		for card in players[p_id].played_cards:
			if card.instance_id == id: return card
	return null

func _find_card_controller(instance_id):
	for p_id in players:
		for card in players[p_id].played_cards:
			if card.instance_id == instance_id:
				return int(p_id)
	return -1

@rpc("any_peer", "call_local", "reliable")
func next_phase():
	if discard_targeting_player_id != -1: return
	if game_over: return
	if not multiplayer.is_server() and not is_solo: return
	var p_id = _action_player(multiplayer.get_remote_sender_id(), get_active_player_id())

	if int(p_id) != get_active_player_id(): return

	is_ai_thinking = false
	match current_phase:
		Phase.MAIN_PHASE_1: current_phase = Phase.DECLARE_ATTACKERS
		Phase.DECLARE_ATTACKERS:
			current_phase = Phase.DECLARE_BLOCKERS
			if attacking_creatures.is_empty(): current_phase = Phase.MAIN_PHASE_2
		Phase.DECLARE_BLOCKERS:
			resolve_combat()
			current_phase = Phase.MAIN_PHASE_2
		Phase.MAIN_PHASE_2: current_phase = Phase.END_PHASE
		Phase.END_PHASE:
			# ─── エンドフェイズ開始時処理 ───
			# 職場体験: 盗まれたカードを元のオーナーに返す
			var cards_to_return = stolen_cards.duplicate()
			for stolen_info in cards_to_return:
				var instance_id = stolen_info["instance_id"]
				var original_owner_id = stolen_info["original_owner_id"]
				var current_controller_id = stolen_info["current_controller_id"]

				# Find the card in current controller's played_cards
				var controller = _get_player_data(current_controller_id)
				var original_owner = _get_player_data(original_owner_id)

				if controller and original_owner:
					for i in range(controller.played_cards.size()):
						if controller.played_cards[i].instance_id == instance_id:
							var card = controller.played_cards.pop_at(i)
							card["owner_id"] = int(original_owner_id)
							original_owner.played_cards.append(card)
							break

			stolen_cards.clear()

			# タレントのペナルティ
			var dead_from_talent = []
			for pid in players:
				for card in players[pid].played_cards:
					if card.get("talent_pending", false) and not card.get("damage_taken_this_turn", false):
						card["defense"] -= 1
						if card["defense"] <= 0: dead_from_talent.append(card.instance_id)
					card["talent_pending"] = false
			for cid in dead_from_talent: _remove_card_from_field(cid)

			# ユーフォリア処理（現在のターンプレイヤーのエンドフェイズのみ）
			var pp = _get_player_data(turn_player_id)
			if pp:
				var eu_count = 0
				for j in range(pp.mana_cards.size()):
					var mc = pp.mana_cards[j]
					if mc.get("effect", "") == "euphoria":
						eu_count += 1
						# エンドフェイズ開始: マナゾーンの持ち主のライフを1回復
						pp.life += 1
				# エンドフェイズ終了: 2枚以上で持ち主が12ダメージ
				if eu_count >= 2:
					pp.life -= 12

			start_turn(_get_other_id(turn_player_id))
	broadcast_state()

func resolve_combat():
	var defender_id = _get_other_id(turn_player_id)
	var defender_p = _get_player_data(defender_id)
	if not defender_p: return

	var dead_cards = []
	for attacker_id in attacking_creatures:
		var attacker_card = _find_card(attacker_id)
		if not attacker_card: continue
		if blocking_assignments.has(attacker_id):
			for blocker_id in blocking_assignments[attacker_id]:
				var blocker_card = _find_card(blocker_id)
				if blocker_card:
					_resolve_single_combat(attacker_card, blocker_card)
					if blocker_card.get("defense", 0) <= 0: dead_cards.append(blocker_id)
			if attacker_card.get("defense", 0) <= 0: dead_cards.append(attacker_id)
		else:
			# Unblocked: direct damage to player
			var dmg = attacker_card.get("attack", 0)
			notify_combat_struck.rpc(attacker_id, "player_" + str(defender_id), dmg)
			defender_p.life -= dmg
			damage_dealt.emit("player_" + str(defender_id), dmg, false)
			# Lifesteal: 直接攻撃でもライフ回復
			if attacker_card.get("abilities", []).has("吸命"):
				var att_owner = _get_player_data(attacker_card.get("owner_id", turn_player_id))
				if att_owner:
					att_owner.life += dmg
					damage_dealt.emit("player_" + str(attacker_card.get("owner_id", turn_player_id)), dmg, true)
			# 特攻: ダメージを与えたら自分を破壊
			if attacker_card.get("abilities", []).has("特攻") and dmg > 0:
				dead_cards.append(attacker_id)
	for id in dead_cards: _remove_card_from_field(id)
	attacking_creatures.clear()
	blocking_assignments.clear()

func _resolve_single_combat(att, blo):
	var att_fs = att.get("abilities", []).has("先制")
	var blo_fs = blo.get("abilities", []).has("先制")
	var att_ls = att.get("abilities", []).has("吸命")
	var blo_ls = blo.get("abilities", []).has("吸命")
	var att_suicide = att.get("abilities", []).has("自爆")
	var att_dealt_damage = false
	var blo_dealt_damage = false

	var att_dmg = att.get("attack", 0)
	var blo_dmg = blo.get("attack", 0)

	if att_fs and not blo_fs:
		_deal_combat_damage(att, blo, att_dmg)
		att_dealt_damage = att_dmg > 0
		if att_ls: _heal_owner(att, att_dmg)
		if blo["defense"] > 0:
			_deal_combat_damage(blo, att, blo_dmg)
			blo_dealt_damage = blo_dmg > 0
			if blo_ls: _heal_owner(blo, blo_dmg)
	elif blo_fs and not att_fs:
		_deal_combat_damage(blo, att, blo_dmg)
		blo_dealt_damage = blo_dmg > 0
		if blo_ls: _heal_owner(blo, blo_dmg)
		if att["defense"] > 0:
			_deal_combat_damage(att, blo, att_dmg)
			att_dealt_damage = att_dmg > 0
			if att_ls: _heal_owner(att, att_dmg)
	else:
		_deal_combat_damage(blo, att, blo_dmg)
		blo_dealt_damage = blo_dmg > 0
		_deal_combat_damage(att, blo, att_dmg)
		att_dealt_damage = att_dmg > 0
		if att_ls: _heal_owner(att, att_dmg)
		if blo_ls: _heal_owner(blo, blo_dmg)

	# Suicide: バクダンサーの効果（ダメージを与えた時、対象を破壊し、自分も破壊）
	if (att_suicide and att_dealt_damage) or (blo.get("abilities", []).has("自爆") and blo_dealt_damage):
		blo["defense"] = 0
		att["defense"] = 0

	# 特攻: このカードがダメージを与えたら自分を破壊（攻撃側/防御側双方に適用）
	if att.get("abilities", []).has("特攻") and att_dealt_damage:
		att["defense"] = 0
	if blo.get("abilities", []).has("特攻") and blo_dealt_damage:
		blo["defense"] = 0


func _deal_combat_damage(source: Dictionary, target: Dictionary, amount: int):
	notify_combat_struck.rpc(source.instance_id, target.instance_id, amount)
	target["defense"] -= amount
	target["damage_taken_this_turn"] = true
	damage_dealt.emit(target.instance_id, amount, false)

func _heal_owner(card, amount):
	for pid in players:
		for c in players[pid].played_cards:
			if c.instance_id == card.instance_id:
				var owner = _get_player_data(int(pid))
				if owner:
					owner.life += amount
					damage_dealt.emit("player_" + str(pid), amount, true)
				return

func _remove_card_from_field(card_id):
	for p_id in players:
		var p = players[p_id]
		for i in range(p.played_cards.size()):
			if p.played_cards[i].instance_id == card_id:
				var dying = p.played_cards.pop_at(i)
				# 墓地に送られるカードはアンタップ
				dying["is_tapped"] = false
				p.graveyard.append(dying)
				# Deathrattle: ボマー
				if dying.get("abilities", []).has("死爆"):
					for pid in players:
						var dead2 = []
						for card in players[pid].played_cards:
							card["defense"] -= 2
							card["damage_taken_this_turn"] = true
							if card["defense"] <= 0: dead2.append(card.instance_id)
						for cid in dead2: _remove_card_from_field(cid)
				# Deathrattle: 影法師（死亡時1枚ドロー）
				if dying.get("abilities", []).has("死引"):
					var owner = _get_player_data(dying.get("owner_id", -1))
					if owner:
						_draw_card(owner)
				return

func get_active_player_id():
	if current_phase == Phase.DECLARE_BLOCKERS: return _get_other_id(turn_player_id)
	return int(turn_player_id)
