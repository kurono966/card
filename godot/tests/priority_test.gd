extends SceneTree

const Factory = preload("res://scripts/CardFactory.gd")
const Catalog = preload("res://scripts/CardData.gd")
var failures = 0
var game

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error(message)

func _initialize():
	call_deferred("run")

func reset_match():
	game.game_over = false
	game.winner_id = -1
	game.result_reason = ""
	game.is_solo = false
	game.players = {1: game.create_player_state(1), 2: game.create_player_state(2)}
	game.turn_player_id = 1
	game.current_phase = game.Phase.MAIN_PHASE_1
	game.discard_targeting_player_id = -1
	game.attacking_creatures.clear()
	game.blocking_assignments.clear()

func card(owner: int, index: int) -> Dictionary:
	var result = Factory.create(Catalog.ALL_CARDS[0], owner, index)
	result.owner_id = owner
	result.can_attack = true
	return result

func run():
	game = root.get_node("GameManager")
	reset_match()
	game.players[2].life = 0
	game.broadcast_state()
	check(game.game_over and game.winner_id == 1, "Zero life must end the match")
	var phase = game.current_phase
	game.next_phase()
	check(game.current_phase == phase, "Finished matches must reject actions")

	reset_match()
	game.players[1].life = 0
	game.players[2].life = -1
	game.broadcast_state()
	check(game.game_over and game.winner_id == 0, "Simultaneous defeat must draw")

	reset_match()
	game.players[1].deck = [card(1, 0)]
	game._draw_card(game.players[1])
	check(not game._check_game_over(), "Drawing the final card must be allowed")
	game._draw_card(game.players[1])
	game.broadcast_state()
	check(game.game_over and game.winner_id == 2 and game.result_reason == "deck_out", "Failed draw must lose")

	reset_match()
	game.players[1].hand = [card(1, 0)]
	game.players[2].hand = [card(2, 0)]
	game.players[1].deck = [card(1, 1)]
	game.players[2].deck = [card(2, 1)]
	var view = game._state_for_player(2)
	check(view[1].hand == [null] and view[2].hand[0].has("id"), "Only the recipient's hand may be exposed")
	check(view[1].deck == [null] and view[2].deck == [null], "Both deck orders must be hidden")
	check(game.players[1].hand[0].has("id") and game.players[1].deck[0].has("id"), "Redaction must preserve authority state")
	check(game._action_player(2, 1) == 2 and game._action_player(999, 1) == -1, "RPC sender identity must be respected")
	game.turn_player_id = 2
	check(game._action_player(0, 2) == 1, "Local host must not impersonate the turn player")
	var enemy_card = game.players[2].hand[0].instance_id
	game.play_card(enemy_card, true)
	check(game.players[2].hand.size() == 1, "Host cannot play an opponent's hand")
	game.discard_targeting_player_id = 2
	game.complete_discard(enemy_card)
	check(game.players[2].hand.size() == 1, "Host cannot choose an opponent's discard")

	reset_match()
	var attacker = card(1, 0)
	var defender = card(2, 0)
	game.players[1].played_cards = [attacker]
	game.players[2].played_cards = [defender]
	game.attacking_creatures = [attacker.instance_id]
	game.turn_player_id = 1
	game.current_phase = game.Phase.DECLARE_BLOCKERS
	game.is_solo = true
	game.assign_blocker(attacker.instance_id, attacker.instance_id)
	check(game.blocking_assignments.is_empty(), "Cannot block with opponent's card")
	game.assign_blocker("missing", defender.instance_id)
	check(game.blocking_assignments.is_empty(), "Cannot block an undeclared attacker")
	defender.is_tapped = true
	game.assign_blocker(attacker.instance_id, defender.instance_id)
	check(game.blocking_assignments.is_empty(), "Tapped creatures cannot block")
	defender.is_tapped = false
	# Disable deferred AI while still exercising a valid defending host action.
	game.is_solo = false
	game.turn_player_id = 2
	game.players[2].played_cards = [attacker]
	game.players[1].played_cards = [defender]
	game.assign_blocker(attacker.instance_id, defender.instance_id)
	check(game.blocking_assignments.has(attacker.instance_id), "Legal blocks must remain possible")

	reset_match()
	game.current_phase = game.Phase.DECLARE_ATTACKERS
	game.players[1].hand = [card(1, 0)]
	game.play_card(game.players[1].hand[0].instance_id, true)
	check(game.players[1].mana_cards.is_empty(), "Mana placement must respect main phases")
	game.current_phase = game.Phase.MAIN_PHASE_1
	game.play_card(game.players[1].hand[0].instance_id, true)
	check(game.players[1].mana_cards.size() == 1, "Legal mana placement must remain possible")
	check(Factory.create(Catalog.ALL_CARDS[0], 1, 0).instance_id != Factory.create(Catalog.ALL_CARDS[0], 1, 0).instance_id, "Separate decks must not reuse card IDs")
	var storage = load("res://scripts/DeckStorage.gd")
	var starters = storage.starter_decks()
	for deck in starters.values():
		check(deck.size() == 40, "Starter decks must contain 40 cards")
		for card_id in deck:
			check(not Catalog.get_card_by_id(card_id).is_empty(), "Starter cards must exist")
			check(deck.count(card_id) <= 4, "Starter decks must respect copy limits")
	# Verify the actual game scene can load and display a finished match.
	game.is_solo = true
	var screen = load("res://scenes/Game.tscn").instantiate()
	root.add_child(screen)
	game.players[2].life = 0
	game.broadcast_state()
	check(screen.result_presented, "Result presentation must start at match end")
	await create_timer(1.15).timeout
	check(screen.result_dialog.visible, "Result dialog must appear after the short result animation")
	check(screen.next_phase_button.disabled, "Result screen must disable phase actions")
	screen.queue_free()
	game.match_generation += 1
	game.game_over = true
	await process_frame
	print("Priority checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
