extends RefCounted
## "내 덱" strip for the deck editor: the four picked units and four picked tactics as small slots, then the
## deck's average cost and role mix. It follows the card toggles; pressing a filled slot takes that pick out.

const Localization = preload("res://scripts/Localization.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const ArmyComposition = preload("res://scripts/ui/ArmyComposition.gd")
const SpellArt = preload("res://scripts/ui/SpellArt.gd")

const SLOT := Vector2(44, 44)

## Adds the strip to `parent`; `unit_buttons` and `structure_buttons` map kind -> toggle card.
static func add(parent: Control, unit_buttons: Dictionary, structure_buttons: Dictionary) -> HBoxContainer:
	var strip := HBoxContainer.new()
	strip.name = "DeckStrip"
	strip.add_theme_constant_override("separation", UIKit.SPACE_XS)
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(strip)
	var slots: Array = []
	for index in BattleModel.DECK_SIZE * 2:
		if index == BattleModel.DECK_SIZE:
			var gap := VSeparator.new()
			gap.custom_minimum_size.x = UIKit.SPACE_S
			strip.add_child(gap)
		var slot := Button.new()
		slot.name = "DeckStripSlot%d" % index
		slot.custom_minimum_size = SLOT
		slot.focus_mode = Control.FOCUS_NONE
		slot.expand_icon = true
		slot.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		slot.add_theme_constant_override("icon_max_width", 34)
		for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			slot.add_theme_stylebox_override(state, UIKit.with_margins(UIKit.box(UIKit.SURFACE_CARD, UIKit.SURFACE_WINDOW, UIKit.LINE, 8, 1.0, 0.0, Color(0, 0, 0, 0), 0.0), 4, 4))
		slot.add_theme_color_override("font_color", UIKit.TEXT_DIM)
		slot.add_theme_color_override("font_disabled_color", UIKit.TEXT_DIM)
		strip.add_child(slot)
		slots.append(slot)
	var summary := Label.new()
	summary.name = "DeckStripSummary"
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	summary.add_theme_font_size_override("font_size", UIKit.FONT_CAPTION)
	summary.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
	strip.add_child(summary)
	var refresh := func(): _paint(slots, summary, unit_buttons, structure_buttons)
	for card in unit_buttons.values() + structure_buttons.values():
		card.toggled.connect(func(_pressed): refresh.call())
	refresh.call()
	return strip

static func _paint(slots: Array, summary: Label, unit_buttons: Dictionary, structure_buttons: Dictionary) -> void:
	var units: Array = unit_buttons.keys().filter(func(kind): return unit_buttons[kind].button_pressed)
	var tactics: Array = structure_buttons.keys().filter(func(kind): return structure_buttons[kind].button_pressed)
	for index in slots.size():
		var slot: Button = slots[index]
		var is_unit := index < BattleModel.DECK_SIZE
		var picks: Array = units if is_unit else tactics
		var pick_index := index if is_unit else index - BattleModel.DECK_SIZE
		for connection in slot.pressed.get_connections():
			slot.pressed.disconnect(connection.callable)
		if pick_index < picks.size():
			var kind := String(picks[pick_index])
			slot.text = ""
			slot.icon = load("res://assets/units/%s.png" % ("tanker" if kind == "shield" else kind)) if is_unit else SpellArt.icon(kind)
			if slot.icon == null:
				slot.text = String(BattleModel.STRUCTURE_NAMES.get(kind, kind)).left(1)
			slot.tooltip_text = Localization.text("%s · 눌러서 빼기") % (BattleModel.UNIT_NAMES[kind] if is_unit else BattleModel.STRUCTURE_NAMES[kind])
			slot.disabled = false
			var card: Button = (unit_buttons if is_unit else structure_buttons)[kind]
			slot.pressed.connect(func(): card.button_pressed = false)
		else:
			slot.icon = null
			slot.text = "+"
			slot.tooltip_text = Localization.text("빈 병력 칸") if is_unit else Localization.text("빈 전술 칸")
			slot.disabled = true
	summary.text = summary_text(units)

## Average unit cost and the role mix of the picked units, e.g. "평균 비용 40 · 근접 2 · 원거리 1 · 지원 1".
static func summary_text(units: Array) -> String:
	if units.is_empty():
		return Localization.text("병력을 고르면 평균 비용과 역할 구성이 나옵니다")
	var cost := 0.0
	var counts := {"front": 0, "ranged": 0, "support": 0}
	for kind in units:
		cost += float(BattleModel.UNIT_STATS[kind].cost)
		if ArmyComposition.ROLES.front.kinds.has(kind): counts.front += 1
		elif ArmyComposition.ROLES.ranged.kinds.has(kind): counts.ranged += 1
		else: counts.support += 1
	return Localization.text("평균 비용 %d · 근접 %d · 원거리 %d · 지원 %d") % [roundi(cost / units.size()), counts.front, counts.ranged, counts.support]
