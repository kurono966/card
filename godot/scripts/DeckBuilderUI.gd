extends Control

const CardCatalog = preload("res://scripts/CardData.gd")
const Keywords = preload("res://scripts/CardKeywords.gd")
const AbilityHelp = preload("res://scripts/AbilityHelp.gd")
var ability_glossary: AcceptDialog

@onready var collection_vbox = $Layout/MainContent/CollectionScroll/VBox
@onready var collection_grid = $Layout/MainContent/CollectionScroll/VBox/Grid
@onready var deck_grid = $Layout/MainContent/DeckArea/DeckScroll/Grid
@onready var stats_label = $Layout/Header/HBox/Stats
@onready var save_button = $Layout/Header/HBox/SaveButton
@onready var back_button = $Layout/Header/HBox/BackButton
@onready var reset_button = $Layout/Header/HBox/ResetButton
@onready var delete_button = $Layout/Header/HBox/DeleteButton
@onready var deck_name_input = $Layout/Header/HBox/DeckNameInput
@onready var deck_selector = $Layout/Header/HBox/DeckSelector

@onready var card_popup = $CardPopup
@onready var popup_name = $CardPopup/VBox/Name
@onready var popup_image = $CardPopup/VBox/Image
@onready var popup_stats = $CardPopup/VBox/Stats
@onready var popup_desc = $CardPopup/VBox/Description
@onready var popup_flavor = $CardPopup/VBox/Flavor

var sort_option: OptionButton
enum SortMode {
	NONE,
	MANA_ASC,
	MANA_DESC,
	NAME_ASC,
}
var current_sort_mode = SortMode.NONE

var card_scene = preload("res://scenes/Card.tscn")
var current_deck = [] # List of card IDs
const DeckStorage = preload("res://scripts/DeckStorage.gd")
const MAX_DECK_SIZE = 40
var current_deck_name = "Default"
var saved_decks = {} # Dictionary of deck_name -> card_ids

func _ready():
	AbilityHelp.configure_popup(card_popup)
	ability_glossary = AbilityHelp.install(self, Vector2(16, 88))
	back_button.pressed.connect(_on_back_pressed)
	save_button.pressed.connect(_on_save_pressed)
	reset_button.pressed.connect(_on_reset_pressed)
	delete_button.pressed.connect(_on_delete_pressed)
	deck_selector.item_selected.connect(_on_deck_selected)

	_setup_sort_option()
	load_decks_from_file()
	populate_deck_selector()
	populate_collection()
	refresh_deck_display()

func _setup_sort_option():
	sort_option = OptionButton.new()
	sort_option.custom_minimum_size = Vector2(0, 40)
	sort_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sort_option.add_item("Default")
	sort_option.add_item("Mana Cost: Low → High")
	sort_option.add_item("Mana Cost: High → Low")
	sort_option.add_item("Name A-Z")
	sort_option.selected = 0
	sort_option.item_selected.connect(_on_sort_option_changed)
	collection_vbox.add_child(sort_option)
	collection_vbox.move_child(sort_option, 1)

func _on_sort_option_changed(index):
	match index:
		SortMode.NONE:
			current_sort_mode = SortMode.NONE
		1:
			current_sort_mode = SortMode.MANA_ASC
		2:
			current_sort_mode = SortMode.MANA_DESC
		3:
			current_sort_mode = SortMode.NAME_ASC
		_:
			current_sort_mode = SortMode.NONE
	populate_collection()

func populate_collection():
	for child in collection_grid.get_children():
		child.queue_free()

	var cards = CardCatalog.ALL_CARDS.duplicate()
	if current_sort_mode == SortMode.MANA_ASC:
		cards.sort_custom(Callable(self, "_sort_by_mana_asc"))
	elif current_sort_mode == SortMode.MANA_DESC:
		cards.sort_custom(Callable(self, "_sort_by_mana_desc"))
	elif current_sort_mode == SortMode.NAME_ASC:
		cards.sort_custom(Callable(self, "_sort_by_name_asc"))

	for card_data in cards:
		var card_ui = card_scene.instantiate()
		collection_grid.add_child(card_ui)
		card_ui.setup(card_data)
		card_ui.gui_input.connect(_on_collection_card_input.bind(card_data))
		card_ui.hover_started.connect(_on_card_hover_started)
		card_ui.hover_ended.connect(_on_card_hover_ended)

func _sort_by_mana_asc(a, b):
	var a_mana = int(a["mana_cost"])
	var b_mana = int(b["mana_cost"])
	return a_mana < b_mana

func _sort_by_mana_desc(a, b):
	var a_mana = int(a["mana_cost"])
	var b_mana = int(b["mana_cost"])
	return a_mana > b_mana

func _sort_by_name_asc(a, b):
	var a_name = str(a["name"])
	var b_name = str(b["name"])
	return a_name < b_name

func _on_collection_card_input(event, card_data):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if current_deck.size() < MAX_DECK_SIZE:
				# Rule: Max 4 copies per card
				var count = 0
				for id in current_deck:
					if id == card_data.id: count += 1

				if count < 4:
					current_deck.append(card_data.id)
					AudioManager.play("play")
					refresh_deck_display()
				else:
					AudioManager.play("cancel") # Feedback for limit reached

func _on_deck_card_input(event, card_data):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			var idx = current_deck.find(card_data.id)
			if idx != -1:
				current_deck.remove_at(idx)
				AudioManager.play("cancel")
				refresh_deck_display()

func refresh_deck_display():
	# Clear deck grid
	for child in deck_grid.get_children(): child.queue_free()


	# Count occurrences of each card ID while preserving order
	var card_counts = {}
	var unique_card_ids = []
	for card_id in current_deck:
		if not card_counts.has(card_id):
			card_counts[card_id] = 0
			unique_card_ids.append(card_id)
		card_counts[card_id] += 1

	for card_id in unique_card_ids:
		var count = card_counts[card_id]
		var card_data = CardCatalog.get_card_by_id(card_id)
		if not card_data.is_empty():
			# 1. Create wrapper and prevent GridContainer stretching
			var wrapper = Control.new()
			wrapper.custom_minimum_size = Vector2(128, 192)
			wrapper.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			wrapper.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			deck_grid.add_child(wrapper)

			# 2. Instantiate and scale CardUI
			var card_ui = card_scene.instantiate()
			card_ui.custom_minimum_size = Vector2(160, 240)
			card_ui.size = Vector2(160, 240)
			card_ui.scale = Vector2(0.8, 0.8)
			wrapper.add_child(card_ui)

			card_ui.setup(card_data)
			card_ui.gui_input.connect(_on_deck_card_input.bind(card_data))
			card_ui.hover_started.connect(_on_card_hover_started)
			card_ui.hover_ended.connect(_on_card_hover_ended)

			# 3. Add beautiful count badge at a strictly fixed coordinate (beneath the mana cost)
			if count > 1:
				var badge = Panel.new()
				var style = StyleBoxFlat.new()
				style.bg_color = Color(0.08, 0.08, 0.1, 0.95)
				style.set_corner_radius_all(15)
				style.border_width_left = 2
				style.border_width_top = 2
				style.border_width_right = 2
				style.border_width_bottom = 2
				style.border_color = Color(1.0, 0.85, 0.2, 0.95) # Gold border
				badge.add_theme_stylebox_override("panel", style)

				# Resized to 30x30 to fit beautifully under the 32x32 mana cost circle
				badge.custom_minimum_size = Vector2(30, 30)
				badge.size = Vector2(30, 30)
				badge.position = Vector2(128 - 34, 38) # Positioned perfectly beneath the scaled cost icon (Y: 38)

				var label = Label.new()
				label.text = "x%d" % count
				label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				label.add_theme_font_size_override("font_size", 14)
				label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.2)) # Gold

				# Centered inside the 30x30 badge
				label.layout_mode = 1
				label.anchors_preset = Control.PRESET_FULL_RECT

				badge.add_child(label)
				wrapper.add_child(badge)

	stats_label.text = "CARDS: %d / %d" % [current_deck.size(), MAX_DECK_SIZE]

func _on_save_pressed():
	var deck_name = deck_name_input.text.strip_edges()
	if deck_name == "":
		deck_name = "Default"

	current_deck_name = deck_name
	saved_decks[current_deck_name] = current_deck.duplicate()

	if DeckStorage.save_decks(saved_decks) == OK:
		AudioManager.play("play")
		# Simple feedback
		save_button.text = "SAVED!"
		await get_tree().create_timer(1.0).timeout
		save_button.text = "SAVE DECK"
		populate_deck_selector()

func _on_reset_pressed():
	current_deck.clear()
	refresh_deck_display()
	AudioManager.play("cancel")

func _on_delete_pressed():
	if saved_decks.has(current_deck_name):
		saved_decks.erase(current_deck_name)

		DeckStorage.save_decks(saved_decks)

		# If there are other decks, load the first one
		if saved_decks.size() > 0:
			var first_deck_name = saved_decks.keys()[0]
			current_deck_name = first_deck_name
			current_deck = validate_and_filter_deck(saved_decks[first_deck_name])
			deck_name_input.text = first_deck_name
		else:
			current_deck_name = "Default"
			current_deck = []
			deck_name_input.text = ""

		populate_deck_selector()
		refresh_deck_display()
		AudioManager.play("cancel")

func load_decks_from_file():
	saved_decks = DeckStorage.load_or_starter_decks()

	# Load the first available deck or use empty deck
	if saved_decks.size() > 0:
		var first_deck_name = saved_decks.keys()[0]
		current_deck_name = first_deck_name
		current_deck = validate_and_filter_deck(saved_decks[first_deck_name])
	else:
		current_deck_name = "Default"
		current_deck = []

func validate_and_filter_deck(deck_card_ids):
	# Validate card IDs and filter out invalid ones
	var valid_deck = []

	for card_id in deck_card_ids:
		var card = CardCatalog.get_card_by_id(card_id)
		if not card.is_empty():
			valid_deck.append(card_id)

	return valid_deck

func populate_deck_selector():
	deck_selector.clear()
	for deck_name in saved_decks.keys():
		deck_selector.add_item(deck_name)

	# Select current deck
	var current_index = -1
	for i in range(deck_selector.item_count):
		if deck_selector.get_item_text(i) == current_deck_name:
			current_index = i
			break
	if current_index >= 0:
		deck_selector.selected = current_index

func _on_deck_selected(index):
	if index >= 0 and index < saved_decks.size():
		var deck_name = deck_selector.get_item_text(index)
		current_deck_name = deck_name
		current_deck = validate_and_filter_deck(saved_decks[deck_name])
		deck_name_input.text = deck_name
		refresh_deck_display()
		AudioManager.play("play")

func _on_back_pressed():
	AudioManager.play("cancel")
	get_tree().change_scene_to_file("res://scenes/Lobby.tscn")

# --- Hover / Popup ---
func _on_card_hover_started(card_data):
	AudioManager.play("hover")
	card_popup.visible = true
	card_popup.size = Vector2.ZERO
	popup_name.text = card_data.get("name", "Unknown")
	popup_stats.visible = card_data.get("card_type", "entity") != "echo"
	popup_stats.text = "攻撃力 %d ／ 耐久力 %d" % [card_data.get("attack", 0), card_data.get("defense", 0)]
	popup_desc.text = Keywords.details(card_data)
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

func _input(event):
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F1:
		_show_ability_glossary()
		get_viewport().set_input_as_handled()

func _show_ability_glossary():
	var screen = Vector2i(get_viewport_rect().size)
	ability_glossary.popup_centered(Vector2i(mini(640, screen.x - 32), mini(560, screen.y - 32)))
