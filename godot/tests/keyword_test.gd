extends SceneTree

const Keywords = preload("res://scripts/CardKeywords.gd")
const Catalog = preload("res://scripts/CardData.gd")
const Factory = preload("res://scripts/CardFactory.gd")
var failures = 0
var game

func check(ok: bool, message: String):
	if not ok:
		failures += 1
		push_error(message)

func _initialize(): call_deferred("run")

func card(id: String, owner: int = 1) -> Dictionary:
	var result = Factory.create(Catalog.get_card_by_id(id), owner, 0)
	result.owner_id = owner
	return result

func reset():
	game.game_over = false
	game.is_solo = false
	game.match_generation += 1
	game.players = {1: game.create_player_state(1), 2: game.create_player_state(2)}
	game.players[1].deck = [card("card_001"), card("card_001")]
	game.players[2].deck = [card("card_001", 2), card("card_001", 2)]
	game.turn_player_id = 1
	game.current_phase = game.Phase.MAIN_PHASE_1
	game.first_player_id = 1
	game.player_turn_counts = {1: 1, 2: 1}
	game.attacking_creatures.clear()
	game.blocking_assignments.clear()
	game.discard_targeting_player_id = -1
	game.players[1].current_mana = 20
	game.players[1].max_mana = 20

func run():
	game = root.get_node("GameManager")
	var audio = root.get_node("AudioManager")
	for voice in audio.players: voice.queue_free()
	audio.players.clear()
	for definition in Catalog.ALL_CARDS:
		for ability in definition.abilities:
			check(Keywords.DEFINITIONS.has(ability), "Every ability needs a player explanation: " + ability)
		check(not Keywords.details(definition).is_empty(), "Every card needs readable inspection text")
	check(Keywords.details(Catalog.get_card_by_id("card_012")).contains("攻撃宣言"), "Haste explanation must state attack timing")
	check(Keywords.details(Catalog.get_card_by_id("card_014")).contains("最大マナが1"), "Mana restrictions must be explained")
	check(Keywords.details(Catalog.get_card_by_id("card_015")).contains("ブロック宣言中"), "Defensive spell timing must be explained")

	reset()
	var haste = card("card_012")
	game.players[1].hand = [haste]
	game.play_card(haste.instance_id, false)
	check(haste.can_attack, "Haste grants immediate attack permission")
	game.toggle_attacker(haste.instance_id)
	check(game.attacking_creatures.is_empty(), "Haste does not bypass the attack declaration phase")
	game.current_phase = game.Phase.DECLARE_ATTACKERS
	game.toggle_attacker(haste.instance_id)
	check(game.attacking_creatures.has(haste.instance_id), "Haste can attack on its entry turn")

	reset()
	var normal = card("card_001")
	game.players[1].hand = [normal]
	game.play_card(normal.instance_id, false)
	game.current_phase = game.Phase.DECLARE_ATTACKERS
	game.toggle_attacker(normal.instance_id)
	check(game.attacking_creatures.is_empty(), "Normal summons must wait to attack")
	check(Keywords.block_reason(haste, normal).is_empty(), "Summoning sickness must not prohibit blocking")
	var context = {"viewer": 1, "turn": 1, "phase": 1}
	check(Keywords.status(normal, "board", context).badge == "攻撃待ち", "Summoning sickness needs a visible badge")
	context.turn = 2
	context.phase = 2
	check(Keywords.status(normal, "board", context).badge == "ブロック可能", "New summons can still be ready blockers")
	haste.is_tapped = false
	context.turn = 1
	context.phase = 3
	check(Keywords.status(haste, "board", context).badge == "攻撃宣言は終了", "Haste must not imply a second attack phase")

	reset()
	var vigilant = card("card_036")
	vigilant.can_attack = true
	game.players[1].played_cards = [vigilant]
	game.current_phase = game.Phase.DECLARE_ATTACKERS
	game.toggle_attacker(vigilant.instance_id)
	check(not vigilant.is_tapped and game.attacking_creatures.has(vigilant.instance_id), "Vigilance must preserve blocking readiness")
	var flying = card("card_008", 2)
	check(not Keywords.block_reason(flying, normal).is_empty(), "Ground units cannot block flying")
	check(Keywords.block_reason(flying, card("card_009")).is_empty(), "Reach can block flying")

	reset()
	var berserker = card("card_054")
	game.players[1].life = 5
	game.players[1].played_cards = [berserker]
	game._check_berserk(berserker, 1)
	check(berserker.attack == berserker.base_attack + 3, "Berserk should activate at five life")
	game.start_turn(2)
	check(berserker.attack == berserker.base_attack + 3, "Berserk must survive turn refresh without stacking")
	game.start_turn(1)
	check(berserker.attack == berserker.base_attack + 3, "Berserk must not stack on following turns")
	game.players[1].life = 6
	game._check_berserk(berserker, 1)
	check(berserker.attack == berserker.base_attack, "Healing past the threshold removes berserk")

	var bomb = card("card_051")
	bomb.attack = 2
	bomb.defense = 2
	var first = card("card_004", 2)
	first.attack = 3
	first.defense = 5
	game._resolve_single_combat(bomb, first)
	check(bomb.defense <= 0 and first.defense == 5, "A bomb killed before striking must not explode")
	bomb = card("card_051", 2)
	var opponent = card("card_002")
	opponent.attack = 1
	opponent.defense = 9
	game._resolve_single_combat(opponent, bomb)
	check(opponent.defense <= 0 and bomb.defense <= 0, "A defending bomb must explode when it deals damage")

	# Load the real screens and verify shared explanations and visible state badges.
	game.is_solo = true
	var screen = load("res://scenes/Game.tscn").instantiate()
	root.add_child(screen)
	game.is_solo = false
	game.match_generation += 1
	game.turn_player_id = 1
	game.current_phase = game.Phase.DECLARE_ATTACKERS
	haste = card("card_012")
	haste.can_attack = true
	game.players[1].played_cards = [haste]
	game.players[2].played_cards = []
	screen.update_ui()
	await process_frame
	await process_frame
	screen._on_card_hover_started(haste)
	check(screen.popup_desc.text.contains("【迅速】") and screen.popup_desc.text.contains("【現在の状態】"), "Battle inspection must show ability meaning and current status")
	check(screen.card_nodes[haste.instance_id].state_badge.text == "攻撃可能", "Live cards must display current action readiness")
	var view = screen.card_nodes[haste.instance_id]
	haste.is_tapped = true
	view.setup(haste)
	check(view.rotation_degrees == 0 and view.main_panel.rotation_degrees == 90, "Used cards should rotate once while the state badge stays upright")
	check(view.state_badge.text == "使用済み", "Used status must be explicit")
	haste.is_tapped = false
	view.setup(haste)
	screen._show_ability_glossary()
	check(screen.ability_glossary.visible, "The battle glossary must open")
	screen.ability_glossary.hide()
	if OS.get_cmdline_user_args().has("--capture"):
		current_scene = screen
		screen.set_process(false)
		screen._on_card_hover_started(haste)
		screen.card_popup.position = Vector2(800, 40)
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://tests/keyword-preview.png")
		root.gui_embed_subwindows = true
		screen.card_popup.hide()
		screen._show_ability_glossary()
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://tests/keyword-glossary.png")
	screen.queue_free()
	await process_frame
	var builder = load("res://scenes/DeckBuilder.tscn").instantiate()
	root.add_child(builder)
	builder._on_card_hover_started(Catalog.get_card_by_id("card_008"))
	check(builder.popup_desc.text.contains("【飛行】") and builder.popup_desc.text.contains("【先制】"), "Deck builder must show the same keyword definitions")
	builder._show_ability_glossary()
	check(builder.ability_glossary.visible, "Deck-builder glossary must open")
	builder.queue_free()
	game.game_over = true
	game.match_generation += 1
	await process_frame
	print("Keyword checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
