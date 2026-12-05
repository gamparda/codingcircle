extends RefCounted
## The same report presentation for confirmed match results and replay checkpoints.

const UIKit = preload("res://scripts/ui/UIKit.gd")
const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const Report = preload("res://scripts/BattleReport.gd")
const NAME_WIDTH := 120

static func populate(parent: VBoxContainer, reports: Array, names: Array) -> void:
	populate_with_state(parent, reports, names, {})

static func populate_with_state(parent: VBoxContainer, reports: Array, names: Array, state: Dictionary) -> void:
	if not Report.valid(reports) or names.size() != 2:
		return
	# One stat card per side: four large numbers with captions instead of a two-line sentence.
	var columns := HBoxContainer.new(); columns.name = "BattleReportSideCards"; columns.add_theme_constant_override("separation",UIKit.SPACE_L); parent.add_child(columns)
	for side in 2:
		var tone: Color = UIKit.TEAM_BLUE if side == 0 else UIKit.TEAM_RED
		var card := PanelContainer.new(); card.name = "BattleReportSide%d" % side; card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.panel_box(tone, 10, 0.0), UIKit.SPACE_L, UIKit.SPACE_M))
		columns.add_child(card)
		var column := VBoxContainer.new(); column.add_theme_constant_override("separation",UIKit.SPACE_S); card.add_child(column)
		var data: Dictionary = reports[side]
		var heading := MultiplayerUI.label(("파랑 · " if side == 0 else "빨강 · ") + String(names[side]),UIKit.FONT_HEADING,tone.lightened(0.2))
		heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(heading)
		var stats := GridContainer.new(); stats.columns = 4; stats.add_theme_constant_override("h_separation",UIKit.SPACE_L); column.add_child(stats)
		for entry in [["사용 자원", roundi(float(data.resources_spent))], ["건설", int(data.structures_built)], ["처치", int(data.kills)], ["실제 피해", roundi(float(data.damage))]]:
			var cell := VBoxContainer.new(); cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL; cell.add_theme_constant_override("separation",0); stats.add_child(cell)
			cell.add_child(MultiplayerUI.label(str(entry[1]),UIKit.FONT_TITLE,UIKit.TEXT))
			cell.add_child(MultiplayerUI.label(String(entry[0]),UIKit.FONT_CAPTION,UIKit.TEXT_MUTED))
	_add_unit_comparison(parent, reports, state)
	var report_note := MultiplayerUI.label("피해는 병력·구조물·기지에서 실제로 감소시킨 체력이고, 처치는 병력을 쓰러뜨린 횟수입니다. 해골의 처치·피해는 네크로맨서에 합산합니다. 치유·방어·자원 생산 효과는 이 공격 집계에 포함되지 않습니다.",12,MultiplayerUI.MUTED)
	report_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(report_note)

static func _add_unit_comparison(parent: VBoxContainer, data: Array, state: Dictionary) -> void:
	# The heading and its metric tabs share one row.
	var heading_row := HBoxContainer.new()
	heading_row.add_theme_constant_override("separation", 12)
	parent.add_child(heading_row)
	var heading := MultiplayerUI.label("병력별 기여도", UIKit.FONT_HEADING, MultiplayerUI.GOLD)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	heading_row.add_child(heading)
	var controls := HBoxContainer.new()
	controls.name = "BattleReportMetricControls"
	controls.add_theme_constant_override("separation", 8)
	heading_row.add_child(controls)
	var hint := MultiplayerUI.label("", 13, MultiplayerUI.MUTED)
	hint.name = "BattleReportComparisonHint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(hint)
	var rows := VBoxContainer.new()
	rows.name = "BattleReportUnitRows"
	rows.add_theme_constant_override("separation", 6)
	parent.add_child(rows)
	# Freeze the selected report for metric changes; never read later playback or another match.
	var reports: Array = data.duplicate(true)
	var selected := "kills" if String(state.get("metric", "damage")) == "kills" else "damage"
	var group := ButtonGroup.new()
	for entry in [["damage", "실제 피해"], ["kills", "처치"]]:
		var metric := String(entry[0])
		var button := Button.new()
		button.name = "BattleReportMetric_" + metric
		button.text = String(entry[1])
		UIKit.style_button(button, Color("#7a6248"), false, 15)
		UIKit.restyle_tab(button)
		button.pressed.connect(func():
			state.metric = metric
			_render_unit_comparison(rows, hint, reports, metric))
		controls.add_child(button)
		button.toggle_mode = true
		button.button_group = group
		button.custom_minimum_size = Vector2(120, UIKit.TOUCH_MIN_HEIGHT if UIKit.is_touch() else 40)
		button.set_pressed_no_signal(metric == selected)
		button.tooltip_text = "양 진영 합계가 큰 병력부터 정렬합니다. 비중은 각 진영의 전체 집계 기준입니다."
	_render_unit_comparison(rows, hint, reports, selected)

static func _render_unit_comparison(parent: VBoxContainer, hint: Label, reports: Array, metric: String) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()
	var rows := Report.comparison_rows(reports, metric)
	var caption := "처치" if metric == "kills" else "실제 피해"
	var largest := 0.0
	for row in rows:
		largest = maxf(largest, maxf(float(row.amounts[0]), float(row.amounts[1])))
	hint.text = "양 진영 합계가 큰 병력부터 · 막대는 양쪽 같은 눈금 · %는 자기 진영 안 비중"
	if largest <= 0.0:
		hint.text += "\n아직 기록된 %s가 없어 모든 비중을 0%%로 표시합니다." % caption
	if rows.is_empty():
		parent.add_child(MultiplayerUI.label("양 진영 모두 생산·소환·공격 기록이 없습니다.", 14, MultiplayerUI.MUTED))
		return
	# One line per unit: the name, then each side's bar with its value, share and production beside it.
	var header := HBoxContainer.new()
	header.name = "BattleReportUnitHeader"
	header.add_theme_constant_override("separation", UIKit.SPACE_L)
	parent.add_child(header)
	var spacer := Control.new()
	spacer.custom_minimum_size.x = NAME_WIDTH
	header.add_child(spacer)
	for side in 2:
		var title := MultiplayerUI.label("%s · %s" % ["파랑" if side == 0 else "빨강", caption], 13, (UIKit.TEAM_BLUE if side == 0 else UIKit.TEAM_RED).lightened(0.2))
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_child(title)
	for row in rows:
		var card := PanelContainer.new()
		card.name = "BattleReportUnit_" + String(row.kind)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.panel_box(UIKit.EDGE_SOFT, 8, 0.0), 12, 6))
		parent.add_child(card)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", UIKit.SPACE_L)
		card.add_child(line)
		var unit_name := MultiplayerUI.label(String(row.name), 15, UIKit.TEXT)
		unit_name.custom_minimum_size.x = NAME_WIDTH - 24
		unit_name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		line.add_child(unit_name)
		for side in 2:
			var column := VBoxContainer.new()
			column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			column.add_theme_constant_override("separation", 3)
			line.add_child(column)
			var tone := UIKit.TEAM_BLUE if side == 0 else UIKit.TEAM_RED
			var amount := float(row.amounts[side])
			var value_text := str(roundi(amount)) if metric == "kills" or amount >= 1.0 or amount == 0.0 else "1 미만"
			var production := "%s %d" % ["건설" if row.kind == "turret" else "생산", int(row.purchased[side])]
			if int(row.summoned[side]) > 0: production += " · 해골 %d" % int(row.summoned[side])
			var text_row := HBoxContainer.new()
			column.add_child(text_row)
			var value_label := MultiplayerUI.label("%s  %.1f%%" % [value_text, float(row.shares[side]) * 100.0], 14, tone.lightened(0.15) if amount > 0.0 else MultiplayerUI.MUTED)
			value_label.name = "BattleReportValue%d" % side
			value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			text_row.add_child(value_label)
			text_row.add_child(MultiplayerUI.label(production, 12, MultiplayerUI.MUTED))
			# A plain, static bar keeps small shares proportional and needs no per-frame animation.
			var bar := ProgressBar.new()
			bar.name = "BattleReportContribution%d" % side
			bar.custom_minimum_size = Vector2(0, 8)
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			bar.show_percentage = false
			bar.max_value = maxf(largest, 1.0)
			bar.step = 0.0
			bar.value = amount
			var track := StyleBoxFlat.new()
			track.bg_color = UIKit.BG_DEEP
			track.set_corner_radius_all(3)
			bar.add_theme_stylebox_override("background", track)
			var fill := StyleBoxFlat.new()
			fill.bg_color = tone
			fill.set_corner_radius_all(3)
			bar.add_theme_stylebox_override("fill", fill)
			column.add_child(bar)
