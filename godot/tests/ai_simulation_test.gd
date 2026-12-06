extends SceneTree

const AI = preload("res://scripts/AIPlanner.gd")
const Factory = preload("res://scripts/CardFactory.gd")
const Catalog = preload("res://scripts/CardData.gd")
var failures = 0
var game

func _initialize(): call_deferred("run")

func advance_player(id: int):
	var me = game.players[id]
	var opp = game.players[game._get_other_id(id)]
	if game.discard_targeting_player_id == id:
		game.complete_discard(AI.choose_discard(me, opp))
		return
	match game.current_phase:
		game.Phase.MAIN_PHASE_1, game.Phase.MAIN_PHASE_2:
			var mana = AI.choose_mana(me, opp, game.current_phase)
			if mana != "":
				game.play_card(mana, true)
				return
			var action = AI.choose_play(me, opp, game.current_phase)
			if not action.is_empty():
				game.play_card(action.id, false, action.target)
				return
			game.next_phase()
		game.Phase.DECLARE_ATTACKERS:
			for card_id in AI.choose_attackers(me, opp): game.toggle_attacker(card_id)
			game.next_phase()
		game.Phase.DECLARE_BLOCKERS:
			var attackers = game._ai_announced_attackers()
			var trick = AI.choose_defensive_play(me, opp, attackers)
			if not trick.is_empty():
				game.play_card(trick.id, false, trick.target)
				return
			var defense = AI.plan_blocks(attackers, me.played_cards, opp.life, me.life)
			for attacker_id in defense.assignments:
				for blocker_id in defense.assignments[attacker_id]: game.assign_blocker(attacker_id, blocker_id)
			game.next_phase()
		_: game.next_phase()

func run():
	# Tactical tests do not need audio playback or an audio device.
	var audio = root.get_node("AudioManager")
	for voice in audio.players: voice.queue_free()
	audio.players.clear()
	game = root.get_node("GameManager")
	for match_index in range(4):
		seed(87201 + match_index)
		game.is_solo = true
		game.game_over = false
		game.winner_id = -1
		game.result_reason = ""
		game.match_generation += 1
		game.players.clear()
		game.player_turn_counts.clear()
		game.discard_targeting_player_id = -1
		game.skip_next_main_phase_player_id = -1
		game.stolen_cards.clear()
		game.turn_count = 0
		game.first_player_id = 1
		for id in [1, 2]:
			game.players[id] = game.create_player_state(id)
			var player = game.players[id]
			player.deck = game.generate_random_deck()
			for card in player.deck: card.owner_id = id
			for i in range(5): game._draw_card(player)
		game.start_turn(1)
		var actions = 0
		while not game.game_over and actions < 700:
			var before = JSON.stringify([game.current_phase, game.turn_player_id, game.players, game.attacking_creatures, game.blocking_assignments, game.discard_targeting_player_id])
			var active = game.get_active_player_id()
			if active == 2: game._perform_ai_action()
			else: advance_player(active)
			actions += 1
			var after = JSON.stringify([game.current_phase, game.turn_player_id, game.players, game.attacking_creatures, game.blocking_assignments, game.discard_targeting_player_id])
			if before == after and not game.game_over:
				failures += 1
				push_error("AI action made no progress: match=%d phase=%d" % [match_index, game.current_phase])
				break
		if not game.game_over:
			failures += 1
			push_error("Simulated match did not finish")
		print("AI simulation %d: %d actions, %d turns, winner=%d" % [match_index + 1, actions, game.turn_count, game.winner_id])
	game.game_over = true
	game.match_generation += 1
	for voice in root.get_node("AudioManager").players:
		voice.stop()
		voice.stream = null
	await process_frame
	await process_frame
	print("AI simulation checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
