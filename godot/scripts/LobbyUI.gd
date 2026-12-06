extends Control

@onready var status_label = $VBox/Status
@onready var deck_selector = $VBox/DeckSelectorContainer/DeckSelector

const DeckStorage = preload("res://scripts/DeckStorage.gd")
var selected_deck_name = "Default"

func _ready():
	# Connect to WebRTC signals
	WebRTCManager.match_found.connect(_on_match_found)
	WebRTCManager.matchmaking_failed.connect(_on_matchmaking_failed)
	multiplayer.peer_connected.connect(_on_peer_connected)

	# Connect buttons
	$VBox/OnlineButton.pressed.connect(_on_online_pressed)
	$VBox/DeckButton.pressed.connect(_on_deck_pressed)
	$VBox/SoloButton.pressed.connect(_on_solo_pressed)

	# Load decks and connect selector
	deck_selector.item_selected.connect(_on_deck_selected)
	load_decks()

func _on_deck_pressed():
	AudioManager.play("play")
	get_tree().change_scene_to_file("res://scenes/DeckBuilder.tscn")

func _on_solo_pressed():
	AudioManager.play("play")
	GameManager.is_solo = true
	GameManager.selected_deck_name = selected_deck_name
	# Set up local multiplayer peer for solo mode
	var peer = OfflineMultiplayerPeer.new()
	multiplayer.multiplayer_peer = peer
	get_tree().change_scene_to_file("res://scenes/Game.tscn")

func _on_online_pressed():
	AudioManager.play("play")
	$VBox/OnlineButton.disabled = true
	status_label.text = "Status: Searching for opponent..."
	WebRTCManager.start_matchmaking()

func _on_match_found(_is_host_found):
	if not is_inside_tree(): return
	status_label.text = "Status: Match found! Connecting..."

func _on_matchmaking_failed(reason: String):
	if not is_inside_tree(): return
	status_label.text = "Status: " + reason
	$VBox/OnlineButton.disabled = false

func _on_peer_connected(_id):
	if not is_inside_tree(): return
	status_label.text = "Status: Connected! Starting game..."
	GameManager.selected_deck_name = selected_deck_name
	await get_tree().create_timer(1.0).timeout
	if is_inside_tree():
		get_tree().change_scene_to_file("res://scenes/Game.tscn")

func load_decks():
	var saved_decks = DeckStorage.load_or_starter_decks()

	deck_selector.clear()
	if saved_decks.size() > 0:
		for deck_name in saved_decks.keys():
			deck_selector.add_item(deck_name)
		selected_deck_name = saved_decks.keys()[0]
		deck_selector.selected = 0
	else:
		deck_selector.add_item("No decks available")
		deck_selector.disabled = true

func _on_deck_selected(index):
	if index >= 0:
		selected_deck_name = deck_selector.get_item_text(index)
