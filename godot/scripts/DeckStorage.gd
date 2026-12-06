extends RefCounted
## Shared persistence for the lobby, deck builder, and game setup.

const SAVE_PATH = "user://decks.json"

static func load_decks(path: String = SAVE_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var json = JSON.new()
	if json.parse(file.get_as_text()) != OK:
		return {}
	var data = json.get_data()
	if data is Dictionary:
		return data
	return {}

static func save_decks(decks: Dictionary, path: String = SAVE_PATH) -> Error:
	var file = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(decks))
	return OK

## Offer editable starting decks without overwriting any player saves.
static func load_or_starter_decks() -> Dictionary:
	var saved = load_decks()
	if not saved.is_empty(): return saved
	return starter_decks()

static func starter_decks() -> Dictionary:
	var starters = {}
	var definitions = {
		"はじめてのデッキ": ["card_001", "card_002", "card_010", "card_027", "card_004", "card_005", "card_011", "card_014", "card_017", "card_021"],
		"速攻デッキ": ["card_001", "card_012", "card_013", "card_027", "card_043", "card_054", "card_011", "card_015", "card_016", "card_046"]
	}
	for deck_name in definitions:
		var cards = []
		for card_id in definitions[deck_name]:
			for copy in range(4):
				cards.append(card_id)
		starters[deck_name] = cards
	return starters
