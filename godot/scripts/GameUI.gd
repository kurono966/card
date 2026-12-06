extends Control

const CardCatalog = preload("res://scripts/CardData.gd")
const Keywords = preload("res://scripts/CardKeywords.gd")
const AbilityHelp = preload("res://scripts/AbilityHelp.gd")
var ability_glossary: AcceptDialog

var result_presented = false
var combat_targets = {}
var result_dialog: AcceptDialog
var effect_manager = null

@onready var opponent_board = $Layout/OpponentArea/Board
@onready var opponent_life = $Layout/OpponentArea/StatusHeader/HBox/Life
@onready var opponent_mana = $Layout/OpponentArea/StatusHeader/HBox/Mana
@onready var opponent_hand_count = $Layout/OpponentArea/StatusHeader/HBox/Hand
@onready var opp_view_mana = $Layout/OpponentArea/StatusHeader/HBox/Buttons/ViewMana
@onready var opp_view_gy = $Layout/OpponentArea/StatusHeader/HBox/Buttons/ViewGY

@onready var your_board = $Layout/YourArea/Board
@onready var your_area = $Layout/YourArea
@onready var opponent_area = $Layout/OpponentArea
@onready var your_hand = $Layout/YourArea/HandScroll/Hand
@onready var your_life = $Layout/YourArea/StatusFooter/HBox/Life
@onready var your_mana = $Layout/YourArea/StatusFooter/HBox/Mana
@onready var phase_label = $Layout/YourArea/StatusFooter/HBox/PhaseInfo/Phase
@onready var turn_owner_label = $Layout/YourArea/StatusFooter/HBox/PhaseInfo/TurnOwner
@onready var next_phase_button = $Actions/NextPhase
@onready var reconnect_button = $Reconnect
@onready var log_panel = $LogPanel
@onready var log_text = $LogPanel/VBox/LogText
@onready var blocking_lines = $BlockingLines

# Button animation tweens
var button_tweens = {}
@onready var card_popup = $CardPopup
@onready var popup_name = $CardPopup/VBox/Name
@onready var popup_image = $CardPopup/VBox/Image
@onready var popup_stats = $CardPopup/VBox/Stats
@onready var popup_desc = $CardPopup/VBox/Description
@onready var popup_flavor = $CardPopup/VBox/Flavor
@onready var mana_zone_button = $ManaZoneContainer/VBox/ManaZoneButton
@onready var mana_zone_container = $ManaZoneContainer
@onready var graveyard_button = $GraveyardContainer/GraveyardButton
@onready var zone_viewer = $ZoneViewer
@onready var zone_viewer_grid = $ZoneViewer/VBox/Scroll/Grid
@onready var zone_viewer_title = $ZoneViewer/VBox/Title
@onready var zone_viewer_close = $ZoneViewer/VBox/Close

var card_scene = preload("res://scenes/Card.tscn")
var card_nodes = {} # instance_id -> CardUI node
var your_turn_blink_tween = null
var game_events = [] # Array of event strings for logging
var previous_phase = -1 # Track phase changes for logging
var previous_turn_player = -1 # Track turn changes for logging
var previous_mana_cards: Dictionary = {}
var mana_state_initialized = false

# Effect targeting state
var is_targeting_effect = false
var pending_card_id = ""
var pending_as_mana = false
var pending_effect = ""

# 毒虫のマナゾーン選択モード
var mana_to_grave_targeting_mode = false
var pending_poison_insect_id = ""

func _ready():
	AbilityHelp.configure_popup(card_popup)
	ability_glossary = AbilityHelp.install(self, Vector2(16, 12))
	result_dialog = AcceptDialog.new()
	result_dialog.title = "対戦結果"
	result_dialog.dialog_text = ""
	result_dialog.get_ok_button().text = "ロビーへ"
	result_dialog.confirmed.connect(_return_to_lobby)
	result_dialog.canceled.connect(_return_to_lobby)
	add_child(result_dialog)
	if GameManager.is_solo:
		var replay = result_dialog.add_button("もう一度遊ぶ", false, "replay")
		replay.pressed.connect(func(): get_tree().reload_current_scene())
	# Initialize effect manager
	effect_manager = Node.new()
	effect_manager.set_script(load("res://scripts/EffectManager.gd"))
	add_child(effect_manager)
	effect_manager.shake_target = $Layout

	multiplayer.peer_disconnected.connect(_on_opponent_disconnected)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	GameManager.state_updated.connect(update_ui)
	GameManager.card_played.connect(_on_card_played)
	GameManager.damage_dealt.connect(_on_damage_dealt)
	GameManager.combat_struck.connect(_on_combat_struck)
	GameManager.buff_applied.connect(_on_buff_applied)
	GameManager.discard_targeting_needed.connect(_on_discard_targeting_needed)
	GameManager.card_discarded.connect(_on_card_discarded)
	GameManager.ability_activated.connect(_on_ability_activated)
	blocking_lines.draw.connect(_on_blocking_lines_draw)
	mana_zone_button.pressed.connect(_on_mana_zone_pressed)
	graveyard_button.pressed.connect(_on_graveyard_pressed)
	opp_view_mana.pressed.connect(_on_opp_view_mana_pressed)
	opp_view_gy.pressed.connect(_on_opp_view_gy_pressed)
	zone_viewer_close.pressed.connect(_on_close_viewer_pressed)
	reconnect_button.pressed.connect(_on_reconnect_pressed)

	# Add input handler for opponent life label to allow targeting player
	opponent_life.mouse_filter = Control.MOUSE_FILTER_STOP  # Allow input on label
	opponent_life.gui_input.connect(_on_opponent_life_input)

	# Add button hover animations
	_add_button_animations()

	if multiplayer.is_server():
		GameManager.start_game()
	else:
		GameManager.request_state.rpc()
		update_ui()

	# Initialize log display
	_capture_logs()

func _input(event):
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F1:
		_show_ability_glossary()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if is_targeting_effect and pending_effect != "draw_2_discard_1":
				cancel_effect_targeting()
				get_viewport().set_input_as_handled()
			elif mana_to_grave_targeting_mode:
				cancel_mana_to_grave_targeting()
				get_viewport().set_input_as_handled()

func _add_button_animations():
	# Add hover/click animations to main buttons
	var buttons = [next_phase_button, reconnect_button,
				  mana_zone_button, graveyard_button, zone_viewer_close, opp_view_mana, opp_view_gy]

	for button in buttons:
		if button:
			button.mouse_entered.connect(_on_button_hover_entered.bind(button))
			button.mouse_exited.connect(_on_button_hover_exited.bind(button))
			button.pressed.connect(_on_button_pressed.bind(button))

func _on_button_hover_entered(button: Button):
	if button_tweens.has(button) and button_tweens[button].is_valid():
		button_tweens[button].kill()
	var tween = create_tween()
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_BACK)
	tween.tween_property(button, "scale", Vector2(1.05, 1.05), 0.15)
	button_tweens[button] = tween

func _on_button_hover_exited(button: Button):
	if button_tweens.has(button) and button_tweens[button].is_valid():
		button_tweens[button].kill()
	var tween = create_tween()
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_BACK)
	tween.tween_property(button, "scale", Vector2(1.0, 1.0), 0.15)
	button_tweens[button] = tween

func _on_button_pressed(button: Button):
	if button_tweens.has(button) and button_tweens[button].is_valid():
		button_tweens[button].kill()
	var tween = create_tween()
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_BACK)
	tween.tween_property(button, "scale", Vector2(0.95, 0.95), 0.1)
	tween.tween_property(button, "scale", Vector2(1.0, 1.0), 0.1)
	button_tweens[button] = tween

func _on_opponent_life_input(event):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if is_targeting_effect and pending_effect in ["damage_2", "damage_1", "damage_3", "direct_damage"]:
				var my_id = multiplayer.get_unique_id()
				var opp_id = GameManager._get_other_id(my_id)
				_finish_targeting("player_" + str(opp_id))

func _start_your_turn_blink():
	if your_turn_blink_tween and your_turn_blink_tween.is_valid():
		return
	var tween = create_tween()
	tween.tween_property(turn_owner_label, "modulate:a", 0.3, 0.8)
	tween.tween_property(turn_owner_label, "modulate:a", 1.0, 0.8)
	tween.set_loops(-1)
	your_turn_blink_tween = tween

func _stop_your_turn_blink():
	if your_turn_blink_tween and your_turn_blink_tween.is_valid():
		your_turn_blink_tween.kill()
	your_turn_blink_tween = null
	turn_owner_label.modulate.a = 1.0

func _get_opponent_id():
	var my_id = multiplayer.get_unique_id()
	for id in GameManager.players:
		if int(id) != my_id: return int(id)
	return 0

func update_ui():
	if GameManager.game_over:
		var local_player = GameManager.players.get(multiplayer.get_unique_id())
		var other_player = GameManager.players.get(_get_opponent_id())
		if local_player: your_life.text = "LIFE: " + str(local_player.life)
		if other_player: opponent_life.text = "LIFE: " + str(other_player.life)
		is_targeting_effect = false
		mana_to_grave_targeting_mode = false
		pending_effect = ""
		_stop_your_turn_blink()
		next_phase_button.disabled = true
		if not result_presented:
			result_presented = true
			var outcome = "引き分け" if GameManager.winner_id == 0 else ("勝利！" if GameManager.winner_id == multiplayer.get_unique_id() else "敗北")
			var reason = {"life": "ライフが0になりました。", "deck_out": "山札からカードを引けなくなりました。", "draw": "両プレイヤーが同時に敗北条件を満たしました。", "disconnect": "相手との接続が切断されました。"}
			result_dialog.dialog_text = outcome + "\n" + reason.get(GameManager.result_reason, "対戦が終了しました。")
			effect_manager.show_match_result(GameManager.winner_id == multiplayer.get_unique_id(), GameManager.winner_id == 0)
			var result_tween = create_tween()
			result_tween.tween_interval(1.05)
			result_tween.tween_callback(func(): result_dialog.popup_centered(Vector2i(420, 180)))
		return
	if GameManager.discard_targeting_player_id == multiplayer.get_unique_id():
		is_targeting_effect = true
		pending_effect = "draw_2_discard_1"
	var existing_cards = card_nodes.keys()
	for child in opponent_board.get_children(): child.queue_free()
	for child in your_board.get_children(): child.queue_free()
	for child in your_hand.get_children(): child.queue_free()
	card_nodes.clear()

	var my_id = multiplayer.get_unique_id()
	var p = GameManager.players.get(my_id)
	if not p: return
	var opp = GameManager.players.get(_get_opponent_id())
	_update_mana_arrivals()

	your_life.text = "LIFE: " + str(p.life)
	your_mana.text = "MANA: " + str(p.current_mana) + "/" + str(p.max_mana)
	if opp:
		opponent_life.text = "LIFE: " + str(opp.life)
		opponent_mana.text = "MANA: " + str(opp.current_mana) + "/" + str(opp.max_mana)
		opponent_hand_count.text = "HAND: " + str(opp.hand.size())

	var active_id = GameManager.get_active_player_id()
	var phase_names = ["メイン①：カード使用・マナ配置", "攻撃するカードを選択", "攻撃を防ぐカードを選択", "メイン②：カード使用・マナ配置", "ターン終了"]
	phase_label.text = phase_names[GameManager.current_phase]
	var next_labels = ["攻撃の選択へ", "攻撃を確定", "ブロックを確定", "終了フェイズへ", "相手のターンへ"]
	next_phase_button.text = next_labels[GameManager.current_phase]

	# Log phase changes
	if previous_phase != GameManager.current_phase:
		var phase_name = GameManager.Phase.keys()[GameManager.current_phase].replace("_", " ")
		log_game_event("Phase changed to: " + phase_name)
		if effect_manager:
			effect_manager.show_phase_change_effect(phase_name)
		previous_phase = GameManager.current_phase

	# Log turn changes
	if previous_turn_player != GameManager.turn_player_id:
		var turn_player_name = "YOU" if GameManager.turn_player_id == my_id else "OPPONENT"
		log_game_event("Turn changed to: " + turn_player_name)
		if effect_manager:
			effect_manager.show_turn_change_effect(GameManager.turn_player_id == my_id)
		previous_turn_player = GameManager.turn_player_id
	if int(active_id) == my_id:
		turn_owner_label.text = "YOUR TURN"; turn_owner_label.modulate = Color(0.4, 1.0, 0.4)
		next_phase_button.disabled = false
		your_area.modulate = Color(0.95, 0.95, 0.95, 1)
		your_hand.modulate = Color(0.95, 0.95, 0.95, 1)
		your_board.modulate = Color(0.95, 0.95, 0.95, 1)
		_start_your_turn_blink()
		opponent_area.modulate = Color(0.85, 0.85, 0.85, 1)
		opponent_board.modulate = Color(0.85, 0.85, 0.85, 1)
	else:
		turn_owner_label.text = "OPPONENT TURN"; turn_owner_label.modulate = Color(1.0, 0.4, 0.4)
		_stop_your_turn_blink()
		next_phase_button.disabled = true
		your_area.modulate = Color(0.85, 0.85, 0.85, 1)
		your_hand.modulate = Color(0.85, 0.85, 0.85, 1)
		your_board.modulate = Color(0.85, 0.85, 0.85, 1)
		opponent_area.modulate = Color(1, 1, 1, 1)
		opponent_board.modulate = Color(1, 1, 1, 1)

	for card_data in p.hand:
		var card_ui = card_scene.instantiate()
		your_hand.add_child(card_ui)
		card_ui.setup(card_data)
		card_nodes[card_data.instance_id] = card_ui
		card_ui.gui_input.connect(_on_hand_card_input.bind(card_data))
		card_ui.hover_started.connect(_on_card_hover_started)
		card_ui.hover_ended.connect(_on_card_hover_ended)

	for card_data in p.played_cards:
		var card_ui = card_scene.instantiate()
		your_board.add_child(card_ui)
		card_ui.setup(card_data)
		if not existing_cards.has(card_data.instance_id): _animate_card_arrival(card_ui)
		card_nodes[card_data.instance_id] = card_ui
		card_ui.gui_input.connect(_on_board_card_input.bind(card_data))
		card_ui.hover_started.connect(_on_card_hover_started)
		card_ui.hover_ended.connect(_on_card_hover_ended)
		card_ui.poison_insect_clicked.connect(_on_poison_insect_clicked)

	if opp:
		for card_data in opp.played_cards:
			var card_ui = card_scene.instantiate()
			opponent_board.add_child(card_ui)
			card_ui.setup(card_data)
			if not existing_cards.has(card_data.instance_id): _animate_card_arrival(card_ui)
			card_nodes[card_data.instance_id] = card_ui
			card_ui.gui_input.connect(_on_board_card_input.bind(card_data))
			card_ui.hover_started.connect(_on_card_hover_started)
			card_ui.hover_ended.connect(_on_card_hover_ended)
	if GameManager.discard_targeting_player_id != -1:
		next_phase_button.disabled = true
		phase_label.text = "手札から捨てるカードを1枚選択" if GameManager.discard_targeting_player_id == my_id else "相手が捨てるカードを選択中"
	blocking_lines.queue_redraw()

func _on_board_card_input(event, card_data):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if is_targeting_effect:
				_finish_targeting(card_data.instance_id)
			elif GameManager.current_phase == GameManager.Phase.DECLARE_ATTACKERS:
				var my_id = multiplayer.get_unique_id()
				if card_data.owner_id == my_id and card_data.get("can_attack", false):
					GameManager.toggle_attacker.rpc(card_data.instance_id)

func start_effect_targeting(card_id, as_mana):
	is_targeting_effect = true
	pending_card_id = card_id
	pending_as_mana = as_mana
	# Determine effect for validation
	var my_data = GameManager.players.get(multiplayer.get_unique_id(), {})
	if my_data.is_empty(): my_data = GameManager.players.get(str(multiplayer.get_unique_id()), {})
	for card in my_data.get("hand", []):
		if card.instance_id == card_id:
			pending_effect = card.get("effect", "")
			break
	AudioManager.play("hover")
	blocking_lines.queue_redraw()

func _finish_targeting(target_id):
	# タレント: バニラエンティティのみ対象
	if pending_effect == "talent_buff":
		var target_card = null
		for pid in GameManager.players:
			for c in GameManager.players[pid].played_cards:
				if c.instance_id == target_id:
					target_card = c
					break
		if target_card:
			var is_vanilla = target_card.get("abilities", []).is_empty() and target_card.get("effect", "") == ""
			if not is_vanilla:
				AudioManager.play("cancel")
				return # バニラ以外は無効

	# 生贄の儀式: 自分の場のエンティティのみ対象
	if pending_effect == "sacrifice_draw_3":
		var target_card = null
		var my_id = multiplayer.get_unique_id()
		for c in GameManager.players.get(my_id, {}).get("played_cards", []):
			if c.instance_id == target_id:
				target_card = c
				break
		if not target_card:
			# 自分のエンティティが見つからない場合はキャンセル
			AudioManager.play("cancel")
			return

	# 職場体験: 相手の場のエンティティのみ対象
	if pending_effect == "steal_control":
		var target_card = null
		var my_id = multiplayer.get_unique_id()
		for pid in GameManager.players:
			if int(pid) == int(my_id):
				continue
			for c in GameManager.players[pid].get("played_cards", []):
				if c.instance_id == target_id:
					target_card = c
					break
			if target_card:
				break
		if not target_card:
			AudioManager.play("cancel")
			return

	is_targeting_effect = false
	pending_effect = ""
	GameManager.play_card.rpc(pending_card_id, pending_as_mana, target_id)
	pending_card_id = ""
	blocking_lines.queue_redraw()

func cancel_effect_targeting():
	is_targeting_effect = false
	pending_card_id = ""
	pending_as_mana = false
	pending_effect = ""
	blocking_lines.queue_redraw()
	AudioManager.play("cancel")

func cancel_mana_to_grave_targeting():
	mana_to_grave_targeting_mode = false
	pending_poison_insect_id = ""
	zone_viewer.visible = false
	AudioManager.play("cancel")

func _on_hand_card_input(event, card_data):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if is_targeting_effect:
				# Allow discard targeting
				if pending_effect == "draw_2_discard_1":
					GameManager.complete_discard.rpc(card_data.instance_id)
					is_targeting_effect = false
					pending_effect = ""
					blocking_lines.queue_redraw()

func _on_next_phase_pressed():
	if GameManager.game_over: return
	AudioManager.play_rpc.rpc("play")
	GameManager.next_phase.rpc()

func _on_reconnect_pressed():
	AudioManager.play("play")
	if not GameManager.is_solo:
		GameManager.request_state.rpc()
		turn_owner_label.text = "RECONNECTING..."
		turn_owner_label.modulate = Color(1.0, 0.8, 0.0)
		await get_tree().create_timer(0.5).timeout
		update_ui()

func _on_discard_targeting_needed(player_id: int):
	var my_id = multiplayer.get_unique_id()
	if int(player_id) != my_id: return  # Not your turn to discard

	is_targeting_effect = true
	pending_effect = "draw_2_discard_1"
	AudioManager.play("hover")
	blocking_lines.queue_redraw()

func start_mana_to_grave_targeting(card_instance_id: String):
	mana_to_grave_targeting_mode = true
	pending_poison_insect_id = card_instance_id
	var title = "Select Mana Card to Send to Graveyard"
	_show_zone(title, GameManager.players[multiplayer.get_unique_id()].get("mana_cards", []))
	AudioManager.play("hover")

func _on_poison_insect_clicked(card_instance_id: String):
	start_mana_to_grave_targeting(card_instance_id)

func _capture_logs():
	var log_content = "Game Events Log:\n"
	log_content += "================\n\n"

	log_content += "--- Current Game State ---\n"
	log_content += "Phase: " + GameManager.Phase.keys()[GameManager.current_phase] + "\n"
	log_content += "Turn Player: " + str(GameManager.turn_player_id) + "\n"
	log_content += "Is Solo Mode: " + str(GameManager.is_solo) + "\n"
	log_content += "========================\n\n"

	if game_events.is_empty():
		log_content += "No events logged yet.\n\n"
	else:
		for event in game_events:
			log_content += event + "\n"

	log_text.text = log_content

	# Scroll to bottom to show latest logs
	await get_tree().process_frame
	log_text.scroll_vertical = log_text.get_line_count()
	log_text.set_caret_line(log_text.get_line_count())

func log_game_event(event_text):
	var timestamp = Time.get_datetime_string_from_system()
	game_events.append("[" + timestamp + "] " + event_text)
	# Keep only last 100 events to prevent memory issues
	if game_events.size() > 100:
		game_events.pop_front()
	# Update log display
	_capture_logs()

func _on_mana_zone_pressed():
	var title = "Your Mana Zone"
	# Toggle: close if same view is already open
	if zone_viewer.visible and zone_viewer_title.text == title:
		zone_viewer.visible = false
		return
	_show_zone(title, GameManager.players[multiplayer.get_unique_id()].get("mana_cards", []))

func _on_graveyard_pressed():
	var title = "Your Graveyard"
	if zone_viewer.visible and zone_viewer_title.text == title:
		zone_viewer.visible = false
		return
	_show_zone(title, GameManager.players[multiplayer.get_unique_id()].get("graveyard", []))

func _on_opp_view_mana_pressed():
	var opp_id = _get_opponent_id()
	if not opp_id: return
	var title = "Opponent Mana"
	if zone_viewer.visible and zone_viewer_title.text == title:
		zone_viewer.visible = false
		return
	_show_zone(title, GameManager.players[opp_id].get("mana_cards", []))

func _on_opp_view_gy_pressed():
	var opp_id = _get_opponent_id()
	if not opp_id: return
	var title = "Opponent Graveyard"
	if zone_viewer.visible and zone_viewer_title.text == title:
		zone_viewer.visible = false
		return
	_show_zone(title, GameManager.players[opp_id].get("graveyard", []))

func _show_zone(title, cards):
	zone_viewer_title.text = title
	for child in zone_viewer_grid.get_children(): child.queue_free()
	for card_data in cards:
		var card_ui = card_scene.instantiate()
		zone_viewer_grid.add_child(card_ui)
		card_ui.setup(card_data)
		card_ui.gui_input.connect(_on_zone_card_input.bind(card_data))
		card_ui.hover_started.connect(_on_card_hover_started)
		card_ui.hover_ended.connect(_on_card_hover_ended)
	zone_viewer.visible = true

func _on_zone_card_input(event, card_data):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if mana_to_grave_targeting_mode:
				# 毒虫の能力：選択したマナカードを墓地に送る
				GameManager.activate_mana_to_grave_buff.rpc(pending_poison_insect_id, card_data.instance_id)
				mana_to_grave_targeting_mode = false
				pending_poison_insect_id = ""
				zone_viewer.visible = false
				AudioManager.play("play")
			elif is_targeting_effect:
				_finish_targeting(card_data.instance_id)
				zone_viewer.visible = false

func _on_close_viewer_pressed():
	cancel_mana_to_grave_targeting()

func _on_card_hover_started(card_data):
	AudioManager.play("hover")
	card_popup.visible = true
	card_popup.size = Vector2.ZERO # Force shrink to content
	popup_name.text = card_data.get("name", "Unknown")
	popup_stats.visible = card_data.get("card_type", "entity") != "echo"
	popup_stats.text = "攻撃力 %d ／ 耐久力 %d" % [card_data.get("attack", 0), card_data.get("defense", 0)]
	popup_desc.text = Keywords.details(card_data)
	var state = Keywords.status(card_data, _card_zone(card_data), {"viewer": multiplayer.get_unique_id(), "turn": GameManager.turn_player_id, "phase": GameManager.current_phase, "finished": GameManager.game_over, "attacking": GameManager.attacking_creatures.has(card_data.get("instance_id", ""))})
	if not state.is_empty(): popup_desc.text += "\n\n【現在の状態】" + state.text
	popup_flavor.text = card_data.get("flavor", "")
	popup_desc.visible = popup_desc.text != ""
	popup_flavor.visible = popup_flavor.text != ""
	if card_data.has("image_url"): popup_image.texture = load(card_data["image_url"])
	card_popup.call_deferred("reset_size")
	_update_popup_pos()

func _on_card_hover_ended():
	card_popup.visible = false

func _update_popup_pos():
	var mouse_pos = get_global_mouse_position()
	var screen_size = get_viewport_rect().size
	var popup_size = card_popup.size
	var target_pos = mouse_pos + Vector2(20, 20)
	if target_pos.x + popup_size.x > screen_size.x: target_pos.x = mouse_pos.x - popup_size.x - 20
	if target_pos.y + popup_size.y > screen_size.y: target_pos.y = mouse_pos.y - popup_size.y - 20
	target_pos.x = clamp(target_pos.x, 0, max(0, screen_size.x - popup_size.x))
	target_pos.y = clamp(target_pos.y, 0, max(0, screen_size.y - popup_size.y))
	card_popup.global_position = target_pos

func _process(_delta):
	if card_popup.visible: _update_popup_pos()

	# Visual feedback for targetable opponent life
	if is_targeting_effect and pending_effect in ["damage_2", "damage_1", "damage_3", "direct_damage"]:
		opponent_life.modulate = Color(1, 0.8, 0.8) # Highlight in reddish during targeting
	else:
		opponent_life.modulate = Color(1, 1, 1) # Reset to normal

	# Visual feedback for hand cards during discard targeting
	var my_id = multiplayer.get_unique_id()
	if my_id in GameManager.players:
		var my_cards = GameManager.players[my_id].hand
		for card_data in my_cards:
			if card_data.instance_id in card_nodes:
				var card_node = card_nodes[card_data.instance_id]
				if is_targeting_effect and pending_effect == "draw_2_discard_1":
					card_node.modulate = Color(1, 0.9, 0.6) # Highlight in orange during discard targeting
				else:
					card_node.modulate = Color(1, 1, 1) # Reset to normal

	blocking_lines.queue_redraw()

func _on_blocking_lines_draw():
	if is_targeting_effect:
		# Draw targeting line from mouse to potential targets?
		# Or just from some center point. For now, just a line from bottom center.
		var start_pos = Vector2(get_viewport_rect().size.x/2, get_viewport_rect().size.y - 100)
		var end_pos = get_global_mouse_position() - blocking_lines.global_position

		# グロー効果：複数の線を重ねて描画
		var base_color = Color(1, 1, 0, 0.7)
		var glow_color = Color(1, 1, 0, 0.3)

		# 外側のグロー（太い線）
		blocking_lines.draw_line(start_pos, end_pos, glow_color, 12.0)
		# 中間のグロー
		blocking_lines.draw_line(start_pos, end_pos, Color(1, 1, 0, 0.5), 8.0)
		# メインの線
		blocking_lines.draw_line(start_pos, end_pos, base_color, 4.0)

		# 矢印を描画
		var direction = (end_pos - start_pos).normalized()
		var arrow_size = 15.0
		var arrow_angle = PI / 6
		var left_arrow = end_pos - direction.rotated(arrow_angle) * arrow_size
		var right_arrow = end_pos - direction.rotated(-arrow_angle) * arrow_size
		blocking_lines.draw_polygon([end_pos, left_arrow, right_arrow], [base_color, base_color, base_color])

		# 終点の円（グロー効果付き）
		blocking_lines.draw_circle(end_pos, 12.0, glow_color)
		blocking_lines.draw_circle(end_pos, 8.0, base_color)

		# 始点の円
		blocking_lines.draw_circle(start_pos, 8.0, glow_color)
		blocking_lines.draw_circle(start_pos, 5.0, base_color)

	# Combat blocking lines
	for attacker_id in GameManager.blocking_assignments:
		if not card_nodes.has(attacker_id): continue
		var attacker_node = card_nodes[attacker_id]
		for blocker_id in GameManager.blocking_assignments[attacker_id]:
			if not card_nodes.has(blocker_id): continue
			var blocker_node = card_nodes[blocker_id]
			var start_pos = attacker_node.global_position + attacker_node.size / 2 - blocking_lines.global_position
			var end_pos = blocker_node.global_position + blocker_node.size / 2 - blocking_lines.global_position

			# グロー効果
			var base_color = Color(1, 0, 0, 0.8)
			var glow_color = Color(1, 0, 0, 0.3)

			# 外側のグロー
			blocking_lines.draw_line(start_pos, end_pos, glow_color, 10.0)
			# 中間のグロー
			blocking_lines.draw_line(start_pos, end_pos, Color(1, 0, 0, 0.5), 6.0)
			# メインの線
			blocking_lines.draw_line(start_pos, end_pos, base_color, 3.0)

			# 矢印を描画
			var direction = (end_pos - start_pos).normalized()
			var arrow_size = 12.0
			var arrow_angle = PI / 6
			var left_arrow = end_pos - direction.rotated(arrow_angle) * arrow_size
			var right_arrow = end_pos - direction.rotated(-arrow_angle) * arrow_size
			blocking_lines.draw_polygon([end_pos, left_arrow, right_arrow], [base_color, base_color, base_color])

			# 終点の円（グロー効果付き）
			blocking_lines.draw_circle(end_pos, 10.0, glow_color)
			blocking_lines.draw_circle(end_pos, 6.0, base_color)

func _on_card_played(player_id: int, card_name: String, card_cost: int, is_echo: bool):
	var player_name = "YOU" if player_id == multiplayer.get_unique_id() else "OPPONENT"
	var card_type = "Echo" if is_echo else "Entity"
	log_game_event(player_name + " played " + card_type + " card: " + card_name + " (Cost: " + str(card_cost) + ")")
	var card_data = {}
	for card in CardCatalog.ALL_CARDS:
		if card["name"] == card_name:
			card_data = card.duplicate()
			break

	if card_data.is_empty():
		return

	# Play card effect
	if effect_manager:
		var effect_color = Color(1, 1, 0) if is_echo else Color(0.5, 1, 0.5)
		# Show effect at the player's hand area instead of screen center
		var is_me = player_id == multiplayer.get_unique_id()
		var effect_position
		if is_me:
			effect_position = your_board.global_position + your_board.size / 2
		else:
			effect_position = opponent_board.global_position + opponent_board.size / 2
		effect_manager.play_card_effect(effect_position, effect_color)

	var notification_container = get_node_or_null("PlayedCardNotification")
	if not notification_container:
		return

	# Create notification container panel
	var notify_item = PanelContainer.new()
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.12, 0.95)
	style.border_width_left = 6
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1

	var is_me = player_id == multiplayer.get_unique_id()
	if is_me:
		style.border_color = Color(0.25, 0.55, 0.95) # Cyan-Blue border for you
	else:
		style.border_color = Color(0.95, 0.3, 0.3) # Crimson-Red border for opponent

	style.corner_radius_top_left = 10
	style.corner_radius_bottom_left = 10
	style.corner_radius_top_right = 10
	style.corner_radius_bottom_right = 10

	style.shadow_color = Color(0, 0, 0, 0.4)
	style.shadow_size = 8
	style.shadow_offset = Vector2(0, 3)

	notify_item.add_theme_stylebox_override("panel", style)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 5)
	notify_item.add_child(vbox)

	var header_label = Label.new()
	var header_player_name = "YOU" if is_me else "OPPONENT"
	header_label.text = header_player_name + " PLAYED:"
	header_label.add_theme_font_size_override("font_size", 14)
	header_label.add_theme_color_override("font_color", Color(0.2, 0.6, 1.0) if is_me else Color(1.0, 0.3, 0.3))
	header_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(header_label)

	var card_ui = card_scene.instantiate()
	card_ui.custom_minimum_size = Vector2(180, 240)
	card_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(card_ui)

	notify_item.custom_minimum_size = Vector2(200, 280)
	notification_container.add_child(notify_item)

	card_ui.setup(card_data)

	# Smooth fade-in, wait, then fade-out and free
	notify_item.modulate.a = 0.0
	var tween = create_tween()
	tween.tween_property(notify_item, "modulate:a", 1.0, 0.2)
	tween.tween_interval(2.5) # Show for 2.5 seconds
	tween.tween_property(notify_item, "modulate:a", 0.0, 0.8) # Fade out in 0.8 seconds
	tween.tween_callback(notify_item.queue_free)

func _on_damage_dealt(target_id: String, amount: int, is_healing: bool):
	var action = "healed" if is_healing else "dealt damage to"
	var target_name = target_id
	if target_id.begins_with("player_"):
		var player_id = target_id.split("_")[1]
		target_name = "YOU" if int(player_id) == multiplayer.get_unique_id() else "OPPONENT"
	log_game_event(action + " " + target_name + ": " + str(amount))
	if not effect_manager: return

	# Determine effect position
	var effect_position = Vector2.ZERO
	if target_id.begins_with("player_"):
		# Player damage/healing - show at life label
		var player_id = target_id.split("_")[1]
		var my_id = multiplayer.get_unique_id()
		if int(player_id) == my_id:
			effect_position = your_life.global_position + your_life.size / 2
		else:
			effect_position = opponent_life.global_position + opponent_life.size / 2
	else:
		# Card damage - show at card position
		if card_nodes.has(target_id):
			var card_node = card_nodes[target_id]
			effect_position = card_node.global_position + card_node.size / 2

	var delay = 0.12 if combat_targets.has(target_id) and not is_healing else 0.0
	combat_targets.erase(target_id)
	effect_manager.show_damage_number(effect_position, amount, is_healing, delay)
	if is_healing:
		effect_manager.show_buff_effect(effect_position, Color(0.35, 1, 0.65))
	else:
		effect_manager.show_hit_effect(effect_position, amount, delay)

func _effect_target_position(target_id: String) -> Vector2:
	if target_id.begins_with("player_"):
		var life_label = your_life if int(target_id.trim_prefix("player_")) == multiplayer.get_unique_id() else opponent_life
		return life_label.get_global_rect().get_center()
	if card_nodes.has(target_id) and is_instance_valid(card_nodes[target_id]):
		return card_nodes[target_id].get_global_rect().get_center()
	return Vector2(-1000, -1000)

func _on_combat_struck(attacker_id: String, target_id: String, amount: int):
	if not effect_manager or amount <= 0: return
	var start = _effect_target_position(attacker_id)
	var end = _effect_target_position(target_id)
	if start.x < 0 or end.x < 0: return
	combat_targets[target_id] = true
	effect_manager.create_attack_trail(start, end)

func _on_buff_applied(player_id: int, buff_type: String):
	var player_name = "YOU" if player_id == multiplayer.get_unique_id() else "OPPONENT"
	log_game_event(player_name + " received buff: " + buff_type)
	if not effect_manager: return

	var my_id = multiplayer.get_unique_id()
	var is_me = int(player_id) == my_id

	# Show buff effect on all friendly cards
	var p = GameManager.players.get(player_id)
	if not p: return

	for card_data in p.played_cards:
		if card_nodes.has(card_data.instance_id):
			var card_node = card_nodes[card_data.instance_id]
			var card_center = card_node.global_position + card_node.size / 2

			match buff_type:
				"atk_boost":
					effect_manager.show_buff_effect(card_center, Color(1, 0.5, 0))
				_:
					effect_manager.show_buff_effect(card_center, Color(0, 1, 1))

	# Screen flash for buff
	if is_me:
		effect_manager.flash_screen(Color(1, 0.8, 0, 0.2), 0.2)

func _on_card_discarded(player_id: int, card_name: String):
	var player_name = "YOU" if player_id == multiplayer.get_unique_id() else "OPPONENT"
	log_game_event(player_name + " discarded card: " + card_name)

func _on_ability_activated(player_id: int, ability_name: String, target_name: String):
	var player_name = "YOU" if player_id == multiplayer.get_unique_id() else "OPPONENT"
	var ability_display_name = _get_ability_display_name(ability_name)
	if target_name != "":
		log_game_event(player_name + " activated " + ability_display_name + " on: " + target_name)
	else:
		log_game_event(player_name + " activated " + ability_display_name)

func _get_ability_display_name(ability_key: String) -> String:
	match ability_key:
		"damage_2": return "Damage 2"
		"tap_damage_1": return "Tap and Damage 1"
		"talent_buff": return "Talent Buff (+5 ATK)"
		"bounce": return "Bounce"
		"backflow": return "Backflow"
		"sacrifice_draw_3": return "Sacrifice and Draw 3"
		"steal_control": return "Steal Control"
		_: return ability_key

func _return_to_lobby():
	GameManager.match_generation += 1
	GameManager.game_over = true
	WebRTCManager.stop_connection()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	get_tree().change_scene_to_file("res://scenes/Lobby.tscn")

func _on_opponent_disconnected(peer_id: int):
	if GameManager.is_solo or GameManager.game_over: return
	if not GameManager.players.has(peer_id): return
	GameManager.game_over = true
	GameManager.winner_id = multiplayer.get_unique_id()
	GameManager.result_reason = "disconnect"
	GameManager.discard_targeting_player_id = -1
	update_ui()

func _on_server_disconnected():
	_on_opponent_disconnected(1)

func _animate_card_arrival(card_ui: Control):
	card_ui.modulate.a = 0.0
	card_ui.main_panel.scale = Vector2(1.16, 1.16)
	var tween = card_ui.create_tween().set_parallel(true)
	tween.tween_property(card_ui, "modulate:a", 1.0, 0.12)
	tween.tween_property(card_ui.main_panel, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func _update_mana_arrivals():
	var current_mana_cards: Dictionary = {}
	for player_id in GameManager.players:
		var player_data = GameManager.players[player_id]
		var card_ids: Array[String] = []
		for card in player_data.get("mana_cards", []):
			var instance_id = card.get("instance_id", "")
			if instance_id.is_empty(): continue
			card_ids.append(instance_id)
			if mana_state_initialized and not previous_mana_cards.get(player_id, []).has(instance_id):
				_play_mana_arrival_effect(int(player_id))
		current_mana_cards[player_id] = card_ids
	previous_mana_cards = current_mana_cards
	mana_state_initialized = true

func _play_mana_arrival_effect(player_id: int):
	AudioManager.play("mana")
	if not effect_manager: return
	var is_mine = player_id == multiplayer.get_unique_id()
	var position = mana_zone_container.get_global_rect().get_center() if is_mine else opponent_mana.get_global_rect().get_center()
	var color = Color(0.36, 0.78, 1.0) if is_mine else Color(1.0, 0.58, 0.42)
	effect_manager.play_mana_charge_effect(position, color)

func _card_zone(card: Dictionary) -> String:
	var instance_id = card.get("instance_id", "")
	if instance_id.is_empty(): return ""
	for player in GameManager.players.values():
		for entry in player.played_cards:
			if entry.instance_id == instance_id: return "board"
		for entry in player.hand:
			if entry is Dictionary and entry.get("instance_id", "") == instance_id: return "hand"
	return ""

func _show_ability_glossary():
	var screen = Vector2i(get_viewport_rect().size)
	ability_glossary.popup_centered(Vector2i(mini(640, screen.x - 32), mini(560, screen.y - 32)))
