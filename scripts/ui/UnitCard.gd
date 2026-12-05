extends RefCounted
## The portrait card shared by every unit and tactic picker (deck editor, draft): art on the left, text on the
## right, one dark surface for all kinds. The kind's colour only edges the card and glows behind the art; the
## chosen card gets the gold edge and a check badge. Works on a toggle Button (the chosen look is "pressed").

const UIKit = preload("res://scripts/ui/UIKit.gd")

static func card_styles(color: Color) -> Dictionary:
	var edge := UIKit.LINE.lerp(color, 0.45)
	return {
		"normal": UIKit.box(UIKit.SURFACE_RAISED, UIKit.SURFACE_CARD, edge, 10, 1.0, 0.5, Color(0, 0, 0, 0), 0.05, 6),
		"hover": UIKit.box(UIKit.SURFACE_RAISED.lightened(0.07), UIKit.SURFACE_RAISED, color.lightened(0.15), 10, 1.0, 0.5, Color(0, 0, 0, 0), 0.08, 6),
		"chosen": UIKit.box(UIKit.SURFACE_RAISED.lerp(UIKit.GOLD_DEEP, 0.22), UIKit.SURFACE_CARD.lerp(UIKit.GOLD_DEEP, 0.1), UIKit.GOLD, 10, 2.0, 0.5, Color(0, 0, 0, 0), 0.1, 6),
		"chosen_hover": UIKit.box(UIKit.SURFACE_RAISED.lerp(UIKit.GOLD_DEEP, 0.3), UIKit.SURFACE_CARD.lerp(UIKit.GOLD_DEEP, 0.14), UIKit.GOLD.lightened(0.2), 10, 2.0, 0.5, Color(0, 0, 0, 0), 0.12, 6),
	}

## Dresses `card` as a portrait card for `kind`.
static func dress(card: Button, color: Color, kind: String, is_unit: bool) -> void:
	card.alignment = HORIZONTAL_ALIGNMENT_LEFT
	card.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # wrapped text must not widen the grid beyond the panel
	card.add_theme_font_size_override("font_size", 13 if UIKit.is_touch() else 12)
	card.add_theme_color_override("font_color", UIKit.TEXT)
	card.add_theme_color_override("font_pressed_color", Color.WHITE)
	card.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	var styles := card_styles(color)
	var map := {"normal": styles.normal, "hover": styles.hover, "pressed": styles.chosen, "hover_pressed": styles.chosen_hover, "disabled": styles.normal}
	for state in map:
		var style: StyleBox = map[state].duplicate()
		var compact := bool(card.get_meta("deck_compact", false))
		style.content_margin_left = (62 if compact else 90) if is_unit else 50
		style.content_margin_right = 8
		style.content_margin_top = (5 if compact else 8) if is_unit else 4
		style.content_margin_bottom = (5 if compact else 8) if is_unit else 4
		card.add_theme_stylebox_override(state, style)
	UIKit.juice(card, 1.015)
	var art := Control.new()
	art.name = "CardArt"
	art.position = Vector2(8, 0) if is_unit else Vector2(4, 0)
	art.size = Vector2(80, 108) if is_unit else Vector2(44, 60)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(art)
	art.draw.connect(func():
		var compact_art := bool(card.get_meta("deck_compact", false))
		var center := Vector2((30 if compact_art else 40) if is_unit else 22, card.size.y * 0.5)
		var outer := (28.0 if compact_art else 38.0) if is_unit else 20.0
		for i in 5:
			var t := float(i) / 4.0
			art.draw_circle(center, outer - t * outer * 0.58, Color(color.r, color.g, color.b, 0.05 + t * 0.06)))
	card.resized.connect(art.queue_redraw)
	if is_unit:
		var sprite := Sprite2D.new()
		sprite.name = "DeckUnitPortrait"
		sprite.texture = load("res://assets/units/%s.png" % ("tanker" if kind == "shield" else kind))
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var compact_sprite := bool(card.get_meta("deck_compact", false))
		sprite.scale = Vector2(0.16, 0.16) if compact_sprite else Vector2(0.2, 0.2)
		art.add_child(sprite)
		var place := func(): sprite.position = Vector2(30 if compact_sprite else 40, card.size.y * 0.5)
		card.resized.connect(place)
		place.call()
	else:
		var emblem := Label.new()
		emblem.text = {"wall": "▤", "swamp": "≈", "turret": "⌖", "generator": "⚡", "lightning": "ϟ", "fireball": "✹", "frost": "✳", "blessing": "✚", "seraph": "✧"}.get(kind, "◆")
		emblem.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		emblem.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		emblem.add_theme_font_size_override("font_size", 22)
		var fit_emblem := func(): emblem.size = Vector2(44, card.size.y)
		card.resized.connect(fit_emblem)
		fit_emblem.call()
		emblem.add_theme_color_override("font_color", color.lightened(0.25))
		emblem.mouse_filter = Control.MOUSE_FILTER_IGNORE
		art.add_child(emblem)
		var icon: Texture2D = preload("res://scripts/ui/SpellArt.gd").icon(kind)
		if icon != null:
			emblem.text = ""
			var picture := TextureRect.new()
			picture.name = "TacticIcon"
			picture.texture = icon
			picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			picture.size = Vector2(36, 36)
			picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
			art.add_child(picture)
			var place_icon := func(): picture.position = Vector2(4, (card.size.y - 36.0) * 0.5)
			card.resized.connect(place_icon)
			place_icon.call()
	var badge := Label.new()
	badge.name = "SelectedBadge"
	badge.text = "✓"
	badge.size = Vector2(24, 24)
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.add_theme_font_size_override("font_size", 14)
	badge.add_theme_color_override("font_color", Color("#2b1d02"))
	var pill := StyleBoxFlat.new()
	pill.bg_color = UIKit.GOLD
	pill.set_corner_radius_all(12)
	pill.anti_aliasing = true
	badge.add_theme_stylebox_override("normal", pill)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(badge)
	var place_badge := func(): badge.position = Vector2(card.size.x - 32, 8)
	card.resized.connect(place_badge)
	place_badge.call()
	badge.visible = card.button_pressed
	card.toggled.connect(func(pressed):
		badge.visible = pressed
		UIKit.UISounds.play("toggle"))

