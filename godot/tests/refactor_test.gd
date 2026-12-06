extends SceneTree

const CardCatalog = preload("res://scripts/CardData.gd")
const CardFactory = preload("res://scripts/CardFactory.gd")
const DeckStorage = preload("res://scripts/DeckStorage.gd")
var failures = 0

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error(message)

func _initialize():
	call_deferred("run")

func run():
	var definition = CardCatalog.get_card_by_id("card_001")
	var first = CardFactory.create(definition, 1, 0)
	var second = CardFactory.create(definition, 1, 1)
	check(first.instance_id != second.instance_id, "Card instances need unique IDs")
	first.abilities.append("test")
	check(not second.abilities.has("test"), "Instances must not share mutable abilities")
	check(not CardCatalog.get_card_by_id("card_001").abilities.has("test"), "Catalog must remain unchanged")
	check(first.base_attack == definition.attack and not first.can_attack, "Match defaults must be preserved")
	check(CardCatalog.get_card_by_id("missing").is_empty(), "Unknown cards must be ignored")

	var path = "res://tests/refactor_test_%s.json" % Time.get_ticks_usec()
	var decks = {"Default": ["card_001", "card_002"], "Other": []}
	check(DeckStorage.load_decks(path).is_empty(), "Missing save should be empty")
	check(DeckStorage.save_decks(decks, path) == OK, "Save should succeed")
	check(DeckStorage.load_decks(path) == decks, "Deck saves must round trip")
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string("invalid json")
	file.close()
	check(DeckStorage.load_decks(path).is_empty(), "Invalid JSON should be empty")
	file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string("[]")
	file.close()
	check(DeckStorage.load_decks(path).is_empty(), "Non-dictionary JSON should be empty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var game = root.get_node("GameManager")
	game.is_solo = true
	game.start_game()
	check(game.players.size() == 2, "Solo match must initialize two players")
	for player in game.players.values():
		check(player.life == 20, "Initial life must be preserved")
		check(player.hand.size() >= 5, "Opening hands must be dealt")
		check(player.deck.size() + player.hand.size() > 0, "Deck setup must produce cards")
	print("Refactor checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
