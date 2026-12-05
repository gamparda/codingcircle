extends RefCounted
## DeckScreen: screen/UI code moved out of Main.gd. `main` is the Main node; state stays on Main.

const Localization = preload("res://scripts/Localization.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const MenuScreens = preload("res://scripts/screens/MenuScreens.gd")
const DeckSimulatorPanel = preload("res://scripts/ui/DeckSimulatorPanel.gd")
const MetaStats = preload("res://scripts/MetaStats.gd")
const ServerLink = preload("res://scripts/ServerLink.gd")
const DECK_SCREEN := preload("res://scenes/ui/DeckScreen.tscn")

static func _build_deck_screen(main, preset_index: int = -1) -> void:
	var index := int(main.save_data.last_deck) if preset_index < 0 else clampi(preset_index, 0, SaveData.DECK_PRESETS - 1)
	# The guidance sits beside the title rather than under it: the cards need the height.
	var frame = MenuScreens._show_scene(main, DECK_SCREEN, "덱 편성", "")
	# A live count instead of fixed guidance: how many of each the current picks are, and when the deck is ready.
	var counter := UIKit.pill("", UIKit.GOLD, 14)
	counter.name = "DeckPickCounter"
	frame.actions.add_child(counter)
	var column: VBoxContainer = frame.column
	column.get_node("HeaderRule").visible = false
	column.add_theme_constant_override("separation", 8)
	var tabs: HBoxContainer = column.get_node("Tabs")
	for tab_index in SaveData.DECK_PRESETS:
		var tab = main._styled_button(String(main.save_data.deck_presets[tab_index].name), Color("#d0803a"), tab_index == index)
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.pressed.connect(main._build_deck_screen.bind(tab_index))
		tabs.add_child(tab)
	var name_edit: LineEdit = column.get_node("NameEdit")
	name_edit.text = String(main.save_data.deck_presets[index].name)
	name_edit.placeholder_text = Localization.text("프리셋 이름")
	# A labelled field of its own width instead of a bare bar across the window.
	var name_row := HBoxContainer.new()
	name_row.name = "NameRow"
	name_row.add_theme_constant_override("separation", UIKit.SPACE_M)
	column.add_child(name_row)
	column.move_child(name_row, name_edit.get_index())
	var name_caption := Label.new()
	name_caption.text = Localization.text("덱 이름")
	name_caption.add_theme_font_size_override("font_size", UIKit.FONT_CAPTION)
	name_caption.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
	name_row.add_child(name_caption)
	name_edit.reparent(name_row)
	name_edit.custom_minimum_size.x = 320
	var selected: Dictionary = main.save_data.deck_presets[index]
	var unit_buttons := {}
	var structure_buttons := {}
	var choices: VBoxContainer = column.get_node("DeckChoices")
	var unit_row: GridContainer = choices.get_node("DeckUnitGrid")
	# Twenty units: five compact columns keep four rows on the 720p canvas.
	var wide_roster := BattleModel.UNIT_STATS.size() > 16
	if wide_roster:
		unit_row.columns = 5
	var unit_names := BattleModel.UNIT_NAMES
	for kind in BattleModel.UNIT_STATS.keys():
		var stats: Dictionary = BattleModel.UNIT_STATS[kind]
		var role: String = BattleModel.unit_role(kind)
		var card_text := Localization.text("%s · 비용 %d\nHP %d · 공격 %d · 사거리 %d\n%s") % [unit_names[kind], int(stats.cost), int(stats.hp), int(stats.damage), int(stats.range), role]
		if wide_roster:
			# Narrow cards: short labels; the full numbers are in the tooltip and the long-press panel.
			card_text = Localization.text("%s · %d\nHP %d · 공 %d · 사 %d\n%s") % [unit_names[kind], int(stats.cost), int(stats.hp), int(stats.damage), int(stats.range), role]
		elif kind == "healer":
			card_text = Localization.text("%s · 비용 %d\nHP %d · 범위 %d · 쿨 %d초\n공속 +%d%% 영구 · 상한 +%d%%") % [unit_names[kind], int(stats.cost), int(stats.hp), int(stats.range), int(stats.interval), roundi(BattleModel.SUPPORT_INCREMENT * 100.0), roundi(BattleModel.SUPPORT_INCREMENT * BattleModel.SUPPORT_MAX_STACKS * 100.0)]
		var card = main._styled_button(card_text, Color("#5b8cff"), false)
		card.name = "DeckUnit_" + kind
		if wide_roster:
			card.set_meta("deck_compact", true)
		card.tooltip_text = BattleModel.unit_stat_summary(kind)
		card.add_theme_font_size_override("font_size", 12 if wide_roster else 13)
		main._configure_deck_card(card, card_text, Color("#5b8cff"), selected.units.has(kind))
		card.custom_minimum_size = Vector2(186, 64) if wide_roster else Vector2(240, 84)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_dress_card(card, UIKit.UNIT_COLORS[kind], kind, true)
		_add_community_chip(card, "units", kind)
		_add_long_press_info(main, card, String(unit_names[kind]), card.tooltip_text)
		unit_buttons[kind] = card
		unit_row.add_child(card)
	var structure_grid: GridContainer = choices.get_node("DeckStructureGrid")
	var structure_names := BattleModel.STRUCTURE_NAMES
	var structure_stats: Dictionary = BattleModel.STRUCTURE_STATS
	for kind in structure_stats.keys():
		var stats: Dictionary = structure_stats[kind]
		# Compact two-line cards: nine tactic cards share two rows; the full description is the tooltip.
		var card_text := Localization.text("%s · %d · HP %d") % [structure_names[kind], int(stats.cost), int(stats.hp)] if BattleModel.has_health(kind) else Localization.text("%s · %d · %d초") % [structure_names[kind], int(stats.cost), int(stats.get("lifetime", 0))]
		if BattleModel.is_spell(kind):
			card_text = Localization.text("%s · %d · 쿨 %d초") % [structure_names[kind], int(stats.cost), int(stats.cooldown)]
		var card = main._styled_button(card_text, Color("#3d8f83"), false)
		card.name = "DeckStructure_" + kind
		card.add_theme_font_size_override("font_size", 13)
		main._configure_deck_card(card, card_text, Color("#3d8f83"), selected.structures.has(kind))
		card.tooltip_text = "%s\n%s" % [card_text, BattleModel.tactic_role(kind)]
		card.custom_minimum_size = Vector2(180, 48)
		card.set_meta("touch_min_height", 56.0) # the touch minimum (touch_layout_test), a little under the default
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_dress_card(card, Color("#c9a0ff") if BattleModel.is_spell(kind) else Color("#3ec6b0"), kind, false)
		_add_community_chip(card, "structures", kind)
		_add_long_press_info(main, card, String(structure_names[kind]), "%s\n%s" % [card_text, BattleModel.tactic_role(kind)])
		structure_buttons[kind] = card
		structure_grid.add_child(card)
	var refresh_counter := func():
		var units := unit_buttons.values().filter(func(card): return card.button_pressed).size()
		var tactics := structure_buttons.values().filter(func(card): return card.button_pressed).size()
		counter.text = Localization.text("유닛 %d/%d · 전술 %d/%d%s") % [units, BattleModel.DECK_SIZE, tactics, BattleModel.DECK_SIZE, "  ✓" if units == BattleModel.DECK_SIZE and tactics == BattleModel.DECK_SIZE else ""]
	for card in unit_buttons.values() + structure_buttons.values():
		card.toggled.connect(func(_pressed): refresh_counter.call())
	refresh_counter.call()
	_add_role_filter(frame.actions, unit_buttons)
	ServerLink.run(main, func(): main.network.send_stats_request([]), Callable(), false)
	var refresh_chips := func(_data):
		for chip in choices.find_children("CommunityChip", "Label", true, false):
			chip.text = Localization.text(MetaStats.kind_text(String(chip.get_meta("group")), String(chip.get_meta("kind"))))
	main.network.meta_stats_received.connect(refresh_chips)
	choices.tree_exited.connect(func(): if main.network.meta_stats_received.is_connected(refresh_chips): main.network.meta_stats_received.disconnect(refresh_chips))
	choices.resized.connect(func():
		var row_gap := float(unit_row.get_theme_constant("v_separation"))
		var group_gap := float(choices.get_theme_constant("separation"))
		var row_height := maxf(108.0, (choices.size.y - row_gap - group_gap) / 3.0)
		unit_row.size_flags_stretch_ratio = 2.0 + row_gap / row_height
	)
	var status: Label = column.get_node("Status")
	# Shown only with a message: the deck has to fit a phone's screen with touch-sized buttons.
	status.visible = false
	var save_button: Button = column.get_node("Actions/DeckSaveButton")
	UIKit.style_button(save_button, Color("#d0803a"), true, 16)
	save_button.text = Localization.text("덱 저장 및 사용")
	save_button.pressed.connect(func():
		var selected_units: Array = []
		var selected_structures: Array = []
		for kind in unit_buttons:
			if unit_buttons[kind].button_pressed: selected_units.append(kind)
		for kind in structure_buttons:
			if structure_buttons[kind].button_pressed: selected_structures.append(kind)
		if not NetworkController.validate_deck_payload(selected_units, selected_structures):
			status.text = Localization.text("유닛과 전술을 각각 정확히 4종 선택해야 합니다.")
			status.visible = not status.text.is_empty()
			return
		var draft: Dictionary = main.save_data.duplicate(true)
		draft.deck_presets[index] = {"name": name_edit.text.strip_edges().left(20) if not name_edit.text.strip_edges().is_empty() else Localization.text("덱 %d") % (index + 1), "units": selected_units, "structures": selected_structures}
		draft.last_deck = index
		preload("res://scripts/Goals.gd").mark(draft, "edit_deck")
		if not SaveData.save_data(draft):
			status.text = Localization.text("덱을 저장하지 못했습니다. 저장 공간과 파일 권한을 확인하고 다시 시도하세요.")
			status.visible = not status.text.is_empty()
			return
		main.save_data = draft
		main._profile_saved()
		_leave(main, Localization.text("덱을 저장했습니다."))
	)
	var simulate := Button.new()
	simulate.name = "DeckSimulateButton"
	simulate.text = Localization.text("덱 시뮬레이션")
	simulate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIKit.style_button(simulate, UIKit.TEAL, false, 16)
	column.get_node("Actions").add_child(simulate)
	column.get_node("Actions").move_child(simulate, 1)
	simulate.pressed.connect(func():
		var picked_units: Array = []
		var picked_structures: Array = []
		for kind in unit_buttons:
			if unit_buttons[kind].button_pressed: picked_units.append(kind)
		for kind in structure_buttons:
			if structure_buttons[kind].button_pressed: picked_structures.append(kind)
		if not NetworkController.validate_deck_payload(picked_units, picked_structures):
			status.text = Localization.text("유닛과 전술을 각각 정확히 4종 선택해야 합니다.")
			status.visible = not status.text.is_empty()
			return
		status.text = ""
		status.visible = not status.text.is_empty()
		ServerLink.run(main, func(): main.network.send_stats_request([picked_units]), Callable(), false)
		var dialog = main._action_panel("덱 시뮬레이션", Rect2(190, 70, 900, 580))
		var panel := DeckSimulatorPanel.new()
		dialog.add_child(panel)
		panel.setup(picked_units, picked_structures, 3)
		MultiplayerUI.button(main, dialog, "닫기", "CloseSimulatorButton", main._dismiss_action_overlay))
	var back: Button = column.get_node("Actions/DeckCancelButton")
	UIKit.style_button(back, Color("#697386"), false, 16)
	back.text = Localization.text("취소")
	back.pressed.connect(func(): _leave(main))
	frame.adopt_back(back)

## Back to the screen that opened the deck editor (a pre-battle screen's "편집"), or to the main menu.
static func _leave(main, message: String = "") -> void:
	var target: Callable = main.deck_screen_return
	main.deck_screen_return = Callable()
	if target.is_valid():
		target.call() # the reopened screen shows the saved deck in its slot chips
	elif message.is_empty():
		main._build_connect_screen()
	else:
		main._build_connect_screen(message)

## Role chips in the header (전체 · 근접 · 원거리 · 지원·소환): the chosen role's unit cards stay bright and the rest
## dim, so the grid keeps its layout and every card can still be picked.
const ROLE_FILTERS := [["all", "전체"], ["front", "근접"], ["ranged", "원거리"], ["support", "지원·소환"]]

static func _add_role_filter(parent: Control, unit_buttons: Dictionary) -> void:
	var Roles: Dictionary = preload("res://scripts/ui/ArmyComposition.gd").ROLES
	var row := HBoxContainer.new()
	row.name = "DeckRoleFilter"
	row.add_theme_constant_override("separation", 4)
	parent.add_child(row)
	parent.move_child(row, 0)
	var chips: Array = []
	var apply := func(role: String):
		var kinds: Array = []
		if role == "support":
			kinds = Roles.support.kinds + Roles.summoner.kinds
		elif role != "all":
			kinds = Roles[role].kinds
		for kind in unit_buttons:
			unit_buttons[kind].modulate = Color.WHITE if role == "all" or kinds.has(kind) else Color(1, 1, 1, 0.32)
		for chip in chips:
			UIKit.restyle(chip, UIKit.TEAL, String(chip.get_meta("role")) == role)
	for entry in ROLE_FILTERS:
		var chip := Button.new()
		chip.name = "DeckRole_" + String(entry[0])
		chip.set_meta("role", String(entry[0]))
		chip.text = Localization.text(String(entry[1]))
		chip.custom_minimum_size = Vector2(0, 36)
		UIKit.style_button(chip, UIKit.TEAL, false, 13)
		chip.pressed.connect(func(): apply.call(String(entry[0])))
		chips.append(chip)
		row.add_child(chip)
	apply.call("all")

## Small caption in the card corner: how often online players pick this kind and how often they win with it.
static func _add_community_chip(card: Button, group: String, kind: String) -> void:
	var chip := Label.new()
	chip.name = "CommunityChip"
	chip.set_meta("group", group)
	chip.set_meta("kind", kind)
	chip.text = Localization.text(MetaStats.kind_text(group, kind))
	chip.add_theme_font_size_override("font_size", 11)
	chip.add_theme_color_override("font_color", UIKit.TEAL)
	chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(chip)
	var place := func():
		chip.size = Vector2(card.size.x - 100.0, 16.0)
		chip.position = Vector2(92.0, card.size.y - 20.0)
	card.resized.connect(place)
	place.call()

static func _configure_deck_card(main, card: Button, base_text: String, color: Color, selected: bool) -> void:
	card.toggle_mode = true
	card.set_meta("deck_base_text", base_text)
	card.set_meta("deck_color", color)
	card.set_pressed_no_signal(selected)
	main._refresh_deck_card(card)
	card.toggled.connect(func(_pressed): main._refresh_deck_card(card))

## Replaces the flat button look with a portrait card: art on the left, text on the right,
## gold frame and a check badge when selected.
static func _dress_card(card: Button, color: Color, kind: String, is_unit: bool) -> void:
	card.alignment = HORIZONTAL_ALIGNMENT_LEFT
	card.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # wrapped text must not widen the grid beyond the panel
	card.add_theme_font_size_override("font_size", 11)
	card.add_theme_color_override("font_pressed_color", Color.WHITE)
	card.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	var normal := UIKit.box(UIKit.SURFACE_HI.lerp(color, 0.10), UIKit.SURFACE.darkened(0.14), Color(color.r, color.g, color.b, 0.45), 14, 1.0, 0.45, Color(0, 0, 0, 0), 0.08)
	var hover := UIKit.box(UIKit.SURFACE_HI.lerp(color, 0.22), UIKit.SURFACE.lerp(color, 0.08), color.lightened(0.3), 14, 1.5, 0.8, Color(color.r, color.g, color.b, 0.45), 0.16)
	var chosen := UIKit.box(UIKit.SURFACE_HI.lerp(color, 0.42), UIKit.SURFACE.lerp(color, 0.20), UIKit.GOLD, 14, 2.0, 0.9, Color(1.0, 0.84, 0.4, 0.45), 0.2)
	var chosen_hover := UIKit.box(UIKit.SURFACE_HI.lerp(color, 0.52), UIKit.SURFACE.lerp(color, 0.28), UIKit.GOLD.lightened(0.2), 14, 2.0, 1.0, Color(1.0, 0.84, 0.4, 0.55), 0.24)
	var map := {"normal": normal, "hover": hover, "pressed": chosen, "hover_pressed": chosen_hover, "disabled": normal}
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
			art.draw_circle(center, outer - t * outer * 0.58, Color(color.r, color.g, color.b, 0.07 + t * 0.08)))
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

static func _refresh_deck_card(main, card: Button) -> void:
	if card.get_meta("deck_compact", false):
		card.text = String(card.get_meta("deck_base_text", "")) # the gold frame and check badge show the choice
		return
	var marker := Localization.text("✓ 선택됨") if card.button_pressed else Localization.text("○ 선택 가능")
	card.text = marker + "\n" + String(card.get_meta("deck_base_text", ""))

## Phones have no hover tooltip: holding a card for LONG_PRESS_SECONDS shows its full description instead,
## and the touch that opened it does not also pick or drop the card.
const LONG_PRESS_SECONDS := 0.5

static func _add_long_press_info(main, card: Button, title: String, body: String) -> void:
	var press := {"id": 0, "fired": false, "was": false}
	card.gui_input.connect(func(event: InputEvent):
		var down: bool = (event is InputEventScreenTouch and event.pressed) or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed)
		var up: bool = (event is InputEventScreenTouch and not event.pressed) or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed)
		if down:
			press.id = int(press.id) + 1
			press.fired = false
			press.was = card.button_pressed
			var id := int(press.id)
			card.get_tree().create_timer(LONG_PRESS_SECONDS).timeout.connect(func():
				if is_instance_valid(card) and int(press.id) == id:
					press.fired = true
					_show_card_info(main, title, body))
		elif up:
			press.id = int(press.id) + 1 # a release cancels a hold still waiting
			if bool(press.fired):
				# Undo the pick this release would make.
				var restore: bool = bool(press.was)
				(func(): if is_instance_valid(card) and card.button_pressed != restore: card.button_pressed = restore).call_deferred())

static func _show_card_info(main, title: String, body: String) -> void:
	var column = main._action_panel(Localization.text(title), Rect2(340, 160, 600, 400))
	main.action_overlay.name = "DeckCardInfoOverlay"
	var text := MultiplayerUI.label(body, 16, UIKit.TEXT)
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(text)
	MultiplayerUI.button(main, column, Localization.text("닫기"), "CloseDeckCardInfo", main._dismiss_action_overlay)

