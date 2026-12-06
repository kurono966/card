extends SceneTree

const AI = preload("res://scripts/AIPlanner.gd")
const Catalog = preload("res://scripts/CardData.gd")
const Factory = preload("res://scripts/CardFactory.gd")
var failures = 0
var serial = 0
var game

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error(message)

func _initialize(): call_deferred("run")

func player(id: int) -> Dictionary:
	var result = game.create_player_state(id)
	result.current_mana = 5
	result.max_mana = 5
	result.deck.resize(20)
	return result

func unit(attack: int, defense: int, abilities: Array = []) -> Dictionary:
	serial += 1
	var card = Factory.create(Catalog.ALL_CARDS[0], 2, serial)
	card.attack = attack
	card.defense = defense
	card.base_attack = attack
	card.base_defense = defense
	card.abilities = abilities.duplicate()
	card.can_attack = true
	return card

func spell(id: String) -> Dictionary:
	serial += 1
	return Factory.create(Catalog.get_card_by_id(id), 2, serial)

func run():
	# Tactical tests do not need audio playback or an audio device.
	var audio = root.get_node("AudioManager")
	for voice in audio.players: voice.queue_free()
	audio.players.clear()
	game = root.get_node("GameManager")
	var me = player(2)
	var opp = player(1)
	me.played_cards = [unit(2, 2)]
	opp.played_cards = [unit(5, 5)]
	check(AI.choose_attackers(me, opp).is_empty(), "Avoid a plainly losing attack")

	me.played_cards = [unit(1, 1)]
	opp.played_cards = []
	opp.life = 1
	check(AI.choose_attackers(me, opp).size() == 1, "A one-power creature must take lethal")

	me.played_cards = [unit(2, 2), unit(2, 2), unit(2, 2)]
	opp.played_cards = [unit(3, 3)]
	opp.life = 4
	check(AI.choose_attackers(me, opp).size() == 3, "Recognize lethal through one blocker")

	me = player(2)
	opp = player(1)
	me.life = 3
	me.played_cards = [unit(3, 3)]
	opp.played_cards = [unit(5, 5)]
	opp.played_cards[0].is_tapped = true
	check(AI.choose_attackers(me, opp).is_empty(), "Keep a blocker against lethal counterattack")

	var small = unit(1, 1)
	var large = unit(8, 8)
	var guard = unit(1, 2)
	var defense = AI.plan_blocks([small, large], [guard], 20, 4)
	check(defense.assignments.has(large.instance_id) and defense.outcome.defend_life > 0, "Block lethal before an inconsequential attacker")
	var flyer = unit(4, 4, ["飛行"])
	check(AI.plan_blocks([flyer], [guard], 20, 20).assignments.is_empty(), "Ground units cannot block flyers")
	guard.abilities = ["到達"]
	check(AI.plan_blocks([flyer], [guard], 20, 3).assignments.has(flyer.instance_id), "Reach blocks flying lethal")
	guard.is_tapped = true
	check(AI.plan_blocks([flyer], [guard], 20, 3).assignments.is_empty(), "Tapped blockers are excluded")

	var attacker = unit(4, 4)
	var guards = [unit(2, 2), unit(2, 2)]
	defense = AI.plan_blocks([attacker], guards, 20, 3)
	check(defense.assignments.get(attacker.instance_id, []).size() == 2, "Combine blockers to kill a large attacker")
	check(defense.outcome.attackers.is_empty(), "Combined damage must kill the attacker")
	var first = unit(2, 2, ["先制"])
	var combat = AI.combat_outcome([unit(2, 2)], [first], {}, 20, 20)
	var ordinary = unit(2, 2)
	combat = AI.combat_outcome([ordinary], [first], {ordinary.instance_id: [first.instance_id]}, 20, 20)
	check(combat.attackers.is_empty() and combat.defenders.size() == 1, "First strike must prevent lethal retaliation")

	me = player(2)
	opp = player(1)
	var bolt = spell("card_011")
	var expensive = spell("card_008")
	me.hand = [bolt, expensive]
	opp.life = 2
	check(AI.choose_target(me, opp, "damage_2") == "player_1", "Aim lethal damage at the player")
	check(AI.choose_mana(me, opp, AI.MAIN_1) == "", "Do not charge away an immediate win")
	check(AI.choose_play(me, opp, AI.MAIN_1).id == bolt.instance_id, "Choose winning damage first")
	opp.life = 20
	var threat = unit(6, 2)
	opp.played_cards = [threat, unit(1, 1)]
	check(AI.choose_target(me, opp, "damage_2") == threat.instance_id, "Remove the highest-value killable threat")
	check(AI.choose_target(me, opp, "draw_2_discard_1") == "", "Untargeted draw must not acquire an illegal target")
	me.hand = [spell("card_017"), spell("card_002")]
	opp.played_cards = []
	check(AI.choose_discard(me, opp) == me.hand[0].instance_id, "Discard dead board-wipe instead of useful creature")
	me.hand = [spell("card_017"), spell("card_048")]
	check(AI.choose_play(me, opp, AI.MAIN_1).is_empty(), "Save targetless spells instead of wasting them")
	me.hand = [spell("card_045")]
	me.deck = []
	check(AI.choose_play(me, opp, AI.MAIN_1).is_empty(), "Do not draw into immediate deck-out")
	me.hand = [spell("card_013")]
	check(AI.choose_play(me, opp, AI.MAIN_2).is_empty(), "Respect main-one-only summons")

	me = player(2)
	opp = player(1)
	me.max_mana = 1
	me.current_mana = 1
	me.hand = [spell("card_008"), spell("card_002")]
	check(AI.choose_mana(me, opp, AI.MAIN_1) == me.hand[0].instance_id, "Charge an expensive card to unlock a useful two-drop")
	me.max_mana = 8
	me.current_mana = 8
	me.hand = [spell("card_001"), spell("card_002")]
	check(AI.choose_mana(me, opp, AI.MAIN_1) == "", "Stop charging when the remaining hand is affordable")

	# A defensive trick is worthwhile only when it materially improves the battle.
	me = player(2)
	opp = player(1)
	me.played_cards = [unit(1, 5)]
	me.hand = [spell("card_015")]
	var monster = unit(5, 6)
	var trick = AI.choose_defensive_play(me, opp, [monster])
	check(not trick.is_empty() and trick.target == me.played_cards[0].instance_id, "Use combat trick to trade into a larger threat")
	check(AI.choose_defensive_play(me, opp, []).is_empty(), "Do not spend a defensive trick without attackers")

	# Private opponent information must not influence decisions, and planning must be pure.
	me.hand = [bolt]
	opp.played_cards = [unit(2, 2)]
	var before = JSON.stringify([me, opp])
	var decision = AI.choose_play(me, opp, AI.MAIN_1)
	AI.choose_attackers(me, opp)
	check(JSON.stringify([me, opp]) == before, "Search must not mutate live match state")
	opp.hand = [spell("card_008"), spell("card_008")]
	opp.deck = [spell("card_056")]
	var hidden_decision = AI.choose_play(me, opp, AI.MAIN_1)
	check(decision == hidden_decision, "Opponent hand contents and deck order must not affect decisions")

	# Exercise execution against the real rules, including a defender's spell ownership.
	game.is_solo = true
	game.game_over = false
	game.players = {1: player(1), 2: player(2)}
	game.turn_player_id = 1
	game.current_phase = game.Phase.DECLARE_BLOCKERS
	var own_guard = unit(1, 5)
	own_guard.owner_id = 2
	monster.owner_id = 1
	game.players[1].played_cards = [monster]
	game.players[2].played_cards = [own_guard]
	game.players[2].hand = [spell("card_015")]
	game.attacking_creatures = [monster.instance_id]
	game.blocking_assignments = {}
	game.discard_targeting_player_id = -1
	game._perform_ai_action()
	check(game.players[2].hand.is_empty() and own_guard.attack == 6, "AI defender must actually cast its selected trick")
	game._perform_ai_action()
	check(game.current_phase == game.Phase.MAIN_PHASE_2, "CPU must complete blocking without getting stuck")
	# Compare predictions with the live resolver across deterministic random battles.
	var rng = RandomNumberGenerator.new()
	rng.seed = 12477
	for trial in range(50):
		var a = unit(rng.randi_range(1, 6), rng.randi_range(1, 6))
		var b = unit(rng.randi_range(1, 6), rng.randi_range(1, 6))
		for ability in ["先制", "自爆", "特攻"]:
			if rng.randf() < 0.25: a.abilities.append(ability)
			if rng.randf() < 0.2 and ability != "自爆": b.abilities.append(ability)
		var predicted = AI.combat_outcome([a], [b], {a.instance_id: [b.instance_id]}, 20, 20)
		game._resolve_single_combat(a, b)
		check(predicted.attackers.is_empty() == (a.defense <= 0), "Attacker survival prediction must match combat rules")
		check(predicted.defenders.is_empty() == (b.defense <= 0), "Defender survival prediction must match combat rules")

	me = player(2)
	opp = player(1)
	for i in range(8):
		me.played_cards.append(unit(1 + i % 4, 2 + i % 5, ["飛行"] if i % 3 == 0 else []))
		opp.played_cards.append(unit(2 + i % 4, 1 + i % 5, ["到達"] if i % 3 == 0 else []))
	var began = Time.get_ticks_usec()
	AI.choose_attackers(me, opp)
	var planning_ms = (Time.get_ticks_usec() - began) / 1000.0
	print("8 vs 8 attack planning: %.1f ms" % planning_ms)
	check(planning_ms < 1000, "Bounded search must stay responsive on a crowded board")
	# Exercise the real delayed CPU loop, not only direct planner calls.
	game.match_generation += 1
	game.game_over = false
	game.is_ai_thinking = false
	game.players = {1: player(1), 2: player(2)}
	for id in [1, 2]:
		game.players[id].deck = [spell("card_001"), spell("card_002")]
	game.players[2].hand = [spell("card_001"), spell("card_002")]
	game.players[2].current_mana = 8
	game.players[2].max_mana = 8
	game.turn_player_id = 2
	game.first_player_id = 2
	game.current_phase = game.Phase.MAIN_PHASE_1
	game.discard_targeting_player_id = -1
	game.attacking_creatures.clear()
	game.blocking_assignments.clear()
	game.trigger_ai_action_if_needed()
	for frame in range(100):
		if game.turn_player_id == 1: break
		await create_timer(0.05).timeout
	check(game.turn_player_id == 1 and game.players[2].played_cards.size() == 2, "Delayed CPU loop must play its cards and hand over the turn")
	game.game_over = true
	game.match_generation += 1
	for voice in root.get_node("AudioManager").players:
		voice.stop()
		voice.stream = null
	await create_timer(0.45).timeout
	await process_frame
	print("AI checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
