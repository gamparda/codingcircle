extends RefCounted
## Achievement gallery: earned cards first with the gold edge and the date, locked ones on a plain card with a
## lock and, where the save keeps a running count, how far along it is. Three columns keep all of them on one
## screen; the scroll stays for phones and future additions.

const Localization = preload("res://scripts/Localization.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const Achievements = preload("res://scripts/Achievements.gd")

static func _build_achievements_screen(main) -> void:
	var done := Achievements.unlocked_count(main.save_data)
	var column = main._submenu("업적", "달성 %d / %d" % [done, Achievements.DEFS.size()], main._build_records_screen, "AchievementsBack")
	var meter := ProgressBar.new()
	meter.name = "AchievementMeter"
	meter.max_value = Achievements.DEFS.size()
	meter.value = done
	meter.show_percentage = false
	meter.custom_minimum_size.y = 8
	column.add_child(meter)
	var scroll := ScrollContainer.new()
	scroll.name = "AchievementScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var grid := GridContainer.new()
	grid.name = "AchievementGrid"
	grid.columns = 3
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", UIKit.SPACE_M)
	grid.add_theme_constant_override("v_separation", UIKit.SPACE_M)
	scroll.add_child(grid)
	var unlocked: Dictionary = main.save_data.get("achievements", {})
	var ordered: Array = Achievements.DEFS.filter(func(entry): return unlocked.has(String(entry.id))) + Achievements.DEFS.filter(func(entry): return not unlocked.has(String(entry.id)))
	for entry in ordered:
		grid.add_child(_card(entry, int(unlocked.get(String(entry.id), -1)), progress(main.save_data, String(entry.id))))

## [current, goal] for achievements the save counts toward, else [].
static func progress(save: Dictionary, id: String) -> Array:
	var stats: Dictionary = save.get("stats", {})
	match id:
		"streak3":
			return [mini(int(stats.get("win_streak", 0)), 3), 3]
		"veteran":
			return [mini(int(stats.get("online_completed", 0)), 10), 10]
		"star_collector":
			var records: Array = save.get("campaign_records", [])
			return [records.filter(func(record): return int(record.get("best_stars", 0)) >= 3).size(), maxi(8, records.size())]
	return []

static func _card(entry: Dictionary, unlocked_at: int, count: Array = []) -> Control:
	var got := unlocked_at >= 0
	var card := PanelContainer.new()
	card.name = "AchievementCard"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size.y = 84
	var style: StyleBox = UIKit.panel_box(UIKit.GOLD, 10, 0.4) if got else UIKit.box(UIKit.SURFACE_CARD, UIKit.SURFACE_CARD, UIKit.LINE, 10, 1.0, 0.0, Color(0, 0, 0, 0), 0.0)
	card.add_theme_stylebox_override("panel", UIKit.with_margins(style, 14, 10))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(48, 48)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(UIKit.GOLD.r, UIKit.GOLD.g, UIKit.GOLD.b, 0.22) if got else Color(0, 0, 0, 0.25)
	ring.border_color = UIKit.GOLD if got else UIKit.LINE
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(24)
	ring.anti_aliasing = true
	badge.add_theme_stylebox_override("panel", ring)
	row.add_child(badge)
	var icon := Label.new()
	icon.name = "AchievementIcon"
	icon.text = String(entry.icon) if got else "🔒"
	icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	icon.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	icon.add_theme_font_size_override("font_size", 22 if got else 18)
	icon.add_theme_color_override("font_color", UIKit.GOLD.lightened(0.3) if got else UIKit.TEXT_DIM)
	icon.modulate.a = 1.0 if got else 0.6
	badge.add_child(icon)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	text.add_theme_constant_override("separation", 2)
	row.add_child(text)
	var title := Label.new()
	title.name = "AchievementName"
	title.text = Localization.text(String(entry.name))
	title.add_theme_font_size_override("font_size", UIKit.FONT_HEADING)
	title.add_theme_color_override("font_color", UIKit.GOLD if got else UIKit.TEXT)
	text.add_child(title)
	var desc := Label.new()
	desc.text = Localization.text(String(entry.desc))
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_font_size_override("font_size", UIKit.FONT_CAPTION)
	desc.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
	text.add_child(desc)
	var status := Label.new()
	status.name = "AchievementStatus"
	status.add_theme_font_size_override("font_size", 12)
	if got:
		status.text = Localization.text("✓ 달성 · %s") % Time.get_datetime_string_from_unix_time(unlocked_at, true).substr(0, 10)
		status.add_theme_color_override("font_color", UIKit.GOLD)
	elif count.size() == 2:
		status.text = Localization.text("진행 %d / %d") % [int(count[0]), int(count[1])]
		status.add_theme_color_override("font_color", UIKit.TEAL)
	else:
		status.text = Localization.text("미달성")
		status.add_theme_color_override("font_color", UIKit.TEXT_DIM)
	text.add_child(status)
	return card
