extends SceneTree

func _initialize():
	call_deferred("run")

func run():
	var catalog = load("res://scripts/CardData.gd")
	var loaded = 0
	for card in catalog.ALL_CARDS:
		var texture = load(card.image_url)
		if not texture is Texture2D:
			push_error("Cannot load artwork: " + card.id)
			quit(1)
			return
		loaded += 1
	var file = FileAccess.open("res://assets/cards/generated_art_manifest.json", FileAccess.READ)
	var manifest = JSON.parse_string(file.get_as_text())
	var gallery = Control.new()
	gallery.name = "CardArtGallery"
	gallery.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	gallery.theme = load("res://themes/ModernTheme.tres")
	root.add_child(gallery)
	current_scene = gallery
	var background = ColorRect.new()
	background.color = Color(0.025, 0.035, 0.05)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	gallery.add_child(background)
	var title = Label.new()
	title.text = "NEOCARD  /  新規カードイラスト 12種"
	title.position = Vector2(80, 16)
	title.add_theme_font_size_override("font_size", 24)
	gallery.add_child(title)
	var grid = GridContainer.new()
	grid.columns = 6
	grid.position = Vector2(80, 65)
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 28)
	gallery.add_child(grid)
	var scene = load("res://scenes/Card.tscn")
	for entry in manifest.cards:
		var view = scene.instantiate()
		view.custom_minimum_size = Vector2(160, 280)
		grid.add_child(view)
		view.setup(catalog.get_card_by_id(entry.id))
	await process_frame
	await process_frame
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://tests/card-art-gallery.png")
	print("Artwork loading: %d / %d cards OK" % [loaded, catalog.ALL_CARDS.size()])
	gallery.queue_free()
	await process_frame
	quit()
