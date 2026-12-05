extends RefCounted
## A row of the saved deck slots as chips, for screens right before a battle (campaign brief, practice, a lost
## campaign result). Pressing a chip makes that slot the deck in use (save_data.last_deck) at once; "편집" opens
## the deck screen and comes back to `return_to` after saving or cancelling.

const Localization = preload("res://scripts/Localization.gd")
const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")

## Adds the chips and a one-line summary of the chosen deck to `parent`. `on_change` runs after a new slot is
## chosen and saved. Returns the container.
static func add(main, parent: Control, return_to: Callable, on_change: Callable = Callable()) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "DeckSlotChips"
	box.add_theme_constant_override("separation", 6)
	parent.add_child(box)
	box.add_child(MultiplayerUI.label(Localization.text("내 덱 · 눌러서 바로 바꾸기"), UIKit.FONT_CAPTION, UIKit.TEXT_MUTED))
	var row := HBoxContainer.new()
	row.name = "DeckSlotRow"
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	var summary := MultiplayerUI.label("", 13, MultiplayerUI.MUTED)
	summary.name = "DeckSlotSummary"
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var chips: Array = []
	for index in SaveData.DECK_PRESETS:
		var chip := Button.new()
		chip.name = "DeckSlot%d" % index
		chip.text = String(main.save_data.deck_presets[index].name)
		chip.clip_text = true
		chip.custom_minimum_size = Vector2(0, 44)
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.tooltip_text = summary_text(main.save_data.deck_presets[index])
		UIKit.style_button(chip, Color("#d0803a"), false, 14)
		chip.pressed.connect(func(): choose(main, index, chips, summary, on_change))
		chips.append(chip)
		row.add_child(chip)
	var edit := Button.new()
	edit.name = "DeckSlotEdit"
	edit.text = Localization.text("편집")
	edit.custom_minimum_size = Vector2(72, 44)
	edit.tooltip_text = Localization.text("덱 편성 화면에서 고친 뒤 이 화면으로 돌아옵니다")
	UIKit.style_button(edit, Color("#697386"), false, 14)
	edit.pressed.connect(func():
		main._dismiss_action_overlay()
		main.deck_screen_return = return_to
		main._build_deck_screen(int(main.save_data.last_deck)))
	row.add_child(edit)
	box.add_child(summary)
	_paint(main, chips, summary)
	return box

static func choose(main, index: int, chips: Array, summary: Label, on_change: Callable) -> void:
	if int(main.save_data.last_deck) == index:
		return
	main.save_data.last_deck = index
	main._save_profile()
	_paint(main, chips, summary)
	if on_change.is_valid():
		on_change.call()

static func _paint(main, chips: Array, summary: Label) -> void:
	var current := clampi(int(main.save_data.last_deck), 0, SaveData.DECK_PRESETS - 1)
	for index in chips.size():
		UIKit.restyle(chips[index], Color("#d0803a"), index == current)
	summary.text = summary_text(main.save_data.deck_presets[current])

## "병력: A · B · C · D / 전술: E · F · G · H"
static func summary_text(preset: Dictionary) -> String:
	var units: Array = []
	for kind in preset.get("units", []):
		units.append(String(BattleModel.UNIT_NAMES.get(kind, kind)))
	var tactics: Array = []
	for kind in preset.get("structures", []):
		tactics.append(String(BattleModel.STRUCTURE_NAMES.get(kind, kind)))
	return Localization.text("병력: %s  /  전술: %s") % [" · ".join(units), " · ".join(tactics)]
