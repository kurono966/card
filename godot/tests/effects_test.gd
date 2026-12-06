extends SceneTree

const Factory = preload("res://scripts/CardFactory.gd")
const Catalog = preload("res://scripts/CardData.gd")
var failures = 0

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error(message)

func wait_for_effects(effects):
	# Rendering load can delay the first tween step; wait for actual completion.
	for i in range(100):
		if effects.effects_root.get_child_count() == 0: return
		await create_timer(0.04).timeout
	await process_frame

func _initialize():
	call_deferred("run")

func run():
	var game = root.get_node("GameManager")
	game.is_solo = true
	var screen = load("res://scenes/Game.tscn").instantiate()
	root.add_child(screen)
	current_scene = screen
	game.match_generation += 1
	game.is_solo = false # Keep the staged scene deterministic; do not run AI.
	game.turn_player_id = 1
	game.current_phase = game.Phase.DECLARE_BLOCKERS
	game.players[1].played_cards.clear()
	game.players[2].played_cards.clear()
	for owner in [1, 2]:
		for i in range(3):
			var card = Factory.create(Catalog.ALL_CARDS[i + (3 if owner == 1 else 5)], owner, i)
			card.owner_id = owner
			card.can_attack = true
			game.players[owner].played_cards.append(card)
	game.players[1].life = 14
	game.players[2].life = 9
	screen.update_ui()
	await process_frame
	await process_frame
	var effects = screen.effect_manager
	var origin = screen.get_node("Layout").position
	effects.shake_screen(10, 0.2)
	# Sample a fixed animation time so slow rendering machines cannot skip it.
	effects.shake_tween.pause()
	effects.shake_tween.custom_step(0.05)
	check(screen.get_node("Layout").position != origin, "UI must shake even without a Camera2D")
	effects.shake_tween.custom_step(0.2)
	check(screen.get_node("Layout").position.is_equal_approx(origin), "Shake must restore the exact layout position")

	var attacker = game.players[1].played_cards[0]
	var blocker = game.players[2].played_cards[0]
	var first_strike_events = []
	var hits = []
	game.combat_struck.connect(func(source, target, amount): first_strike_events.append([source, target, amount]))
	game.damage_dealt.connect(func(target, amount, healing): hits.append([target, amount, healing]))
	attacker.abilities = ["先制"]
	attacker.attack = 9
	blocker.defense = 2
	game._resolve_single_combat(attacker, blocker)
	check(first_strike_events.size() == 1, "First-strike kills must not animate a nonexistent counterattack")
	check(hits.size() == 1 and hits[0][1] == 9, "Combat numbers must reflect actual dealt damage")
	check(effects.effects_root.get_child_count() > 0, "Impact effects must remain alive during their animation")
	await wait_for_effects(effects)
	check(effects.effects_root.get_child_count() == 0, "Transient effects must clean up after completion")

	var center = root.get_visible_rect().size / 2
	effects.play_card_effect(center + Vector2(-210, 0))
	effects.show_buff_effect(center + Vector2(210, 0))
	effects.show_damage_number(center + Vector2(0, -100), 3, true)
	effects.show_combo_effect(center, 3)
	effects.show_phase_change_effect("DECLARE ATTACKERS")
	effects.show_turn_change_effect(true)
	effects.flash_screen(Color(1, 0.5, 0.2, 0.08))
	await wait_for_effects(effects)
	check(effects.effects_root.get_child_count() == 0, "Overlapping banners, rings and labels must all be cleaned up")

	if OS.get_cmdline_user_args().has("--capture"):
		game.current_phase = game.Phase.DECLARE_ATTACKERS
		screen.update_ui()
		await create_timer(0.7).timeout
		var start = screen._effect_target_position(blocker.instance_id)
		var end = screen._effect_target_position(attacker.instance_id)
		effects.create_attack_trail(start, end)
		effects.show_hit_effect(end, 9, 0.12)
		effects.show_damage_number(end, 9, false, 0.12)
		# Freeze a reproducible impact frame for visual review.
		var preview_tweens = get_processed_tweens()
		for tween in preview_tweens:
			tween.pause()
			tween.custom_step(0.16)
		await RenderingServer.frame_post_draw
		var image = root.get_texture().get_image()
		check(not image.is_empty(), "Preview must contain rendered pixels")
		image.save_png("res://tests/impact-preview.png")
		for tween in preview_tweens:
			if tween.is_valid(): tween.play()
		await wait_for_effects(effects)

	# Scene removal during a shake must not leave displaced UI or stray overlays.
	effects.shake_screen(10, 0.3)
	await create_timer(0.03).timeout
	effects.queue_free()
	await process_frame
	check(screen.get_node("Layout").position.is_equal_approx(origin), "Interrupted shake must restore its target")
	game.game_over = true
	game.match_generation += 1
	screen.queue_free()
	await process_frame
	print("Effects checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
