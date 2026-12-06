extends RefCounted
const Keywords = preload("res://scripts/CardKeywords.gd")

static func configure_popup(popup: Control):
	# Card inspection stays readable above combat flashes and turn banners.
	var layer = CanvasLayer.new()
	layer.name = "CardInspectionLayer"
	layer.layer = 70
	popup.get_parent().add_child(layer)
	popup.reparent(layer)
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.04, 0.06, 0.98)
	style.border_color = Color(0.3, 0.48, 0.65, 0.95)
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	style.shadow_color = Color(0, 0, 0, 0.5)
	style.shadow_size = 10
	popup.add_theme_stylebox_override("panel", style)
	popup.custom_minimum_size.x = 420
	popup.get_node("VBox/Image").custom_minimum_size.y = 150
	popup.get_node("VBox/Name").add_theme_font_size_override("font_size", 24)
	popup.get_node("VBox/Stats").add_theme_font_size_override("font_size", 17)
	popup.get_node("VBox/Description").add_theme_font_size_override("font_size", 16)
	popup.get_node("VBox/Flavor").add_theme_font_size_override("font_size", 13)
	popup.get_node("VBox").add_theme_constant_override("separation", 8)

static func install(owner: Control, position: Vector2) -> AcceptDialog:
	var dialog = AcceptDialog.new()
	dialog.name = "AbilityGlossary"
	dialog.title = "能力と戦闘の説明"
	dialog.get_ok_button().text = "閉じる"
	owner.add_child(dialog)
	var scroll = ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 20
	scroll.offset_top = 16
	scroll.offset_right = -20
	scroll.offset_bottom = -62
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dialog.add_child(scroll)
	var text = RichTextLabel.new()
	text.custom_minimum_size = Vector2(520, 0)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.bbcode_enabled = true
	text.fit_content = true
	text.scroll_active = false
	text.add_theme_font_size_override("normal_font_size", 17)
	text.add_theme_constant_override("line_separation", 5)
	text.text = "[b]まず覚えたいこと[/b]\n通常、登場したターンは攻撃できません。迅速ならすぐ攻撃できます。どちらも攻撃宣言で選びます。\n\n使用済み（タップ）のカードは攻撃・ブロックできず、持ち主の次のターン開始時に戻ります。召喚直後でも、使用済みでなければブロックできます（不防を除く）。\n\n[b]数字とタイミング[/b]\n左の数値＝攻撃力、右＝耐久力。登場時＝場に出した際の効果。使用時＝エコーを使った際の効果。\n\n"
	for ability in Keywords.DEFINITIONS:
		text.text += "[color=#f2cf80][b]" + ability + "[/b][/color]\n" + Keywords.DEFINITIONS[ability][1] + "\n\n"
	scroll.add_child(text)
	var button = Button.new()
	button.name = "AbilityHelpButton"
	button.text = "能力の説明 [F1]"
	button.position = position
	button.custom_minimum_size = Vector2(150, 36)
	button.add_theme_font_size_override("font_size", 15)
	button.tooltip_text = "迅速・飛行などの意味と、攻撃・ブロックの基本を確認"
	button.z_index = 30
	owner.add_child(button)
	button.pressed.connect(func():
		var size = Vector2i(owner.get_viewport_rect().size)
		dialog.popup_centered(Vector2i(mini(640, size.x - 32), mini(560, size.y - 32))))
	return dialog
