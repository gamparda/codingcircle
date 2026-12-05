extends RefCounted
## PracticeUI: screen/UI code moved out of Main.gd. `main` is the Main node; state stays on Main.

const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const CampaignBrief = preload("res://scripts/CampaignBrief.gd")
const DailyChallenge = preload("res://scripts/DailyChallenge.gd")
const Localization = preload("res://scripts/Localization.gd")
const MetaStats = preload("res://scripts/MetaStats.gd")
const MetaStatsUI = preload("res://scripts/screens/MetaStatsUI.gd")
const ServerLink = preload("res://scripts/ServerLink.gd")
const DeckSlotChips = preload("res://scripts/ui/DeckSlotChips.gd")

## Today's (or this week's) challenge: decks, rule twists, best score, the leaderboard, then "도전 시작".
static func _show_daily_brief(main, period: String = "daily") -> void:
	var challenge := DailyChallenge.current(period)
	var key := String(challenge.key)
	var weekly := DailyChallenge.is_weekly(challenge)
	var board_key := DailyChallenge.board_key(challenge)
	var stamp := "%s-%s-%s" % [key.substr(0, 4), key.substr(4, 2), key.substr(6, 2)]
	var outer = main._action_panel(("주간 도전  ·  %s 주" if weekly else "일일 도전  ·  %s") % stamp, Rect2(200, 30, 880, 660))
	var scroll := ScrollContainer.new()
	scroll.name = "DailyBriefScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.scroll_deadzone = 16
	outer.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 12)
	scroll.add_child(column)
	var twist_lines := PackedStringArray()
	for id in DailyChallenge.modifier_ids(challenge):
		var info := DailyChallenge.modifier_info(String(id))
		twist_lines.append("%s  ·  %s" % [Localization.text(String(info.name)), Localization.text(String(info.desc))])
	var twist := MultiplayerUI.label("\n".join(twist_lines), 19, MultiplayerUI.GOLD)
	twist.name = "DailyModifier"
	twist.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(twist)
	column.add_child(MultiplayerUI.label(Localization.text("상대: %02d단계 %s AI") % [DailyChallenge.effective_stage(challenge), ServerAI.stage_name(DailyChallenge.effective_stage(challenge))], 15))
	column.add_child(MultiplayerUI.label("이번 주의 고정 덱" if weekly else "오늘의 고정 덱", 14, MultiplayerUI.GOLD))
	var icons := HBoxContainer.new()
	icons.name = "DailyDeck"
	icons.add_theme_constant_override("separation", 12)
	column.add_child(icons)
	for kind in challenge.units:
		var holder := VBoxContainer.new()
		icons.add_child(holder)
		var icon := TextureRect.new()
		icon.texture = load("res://assets/units/%s.png" % ("tanker" if kind == "shield" else kind))
		icon.custom_minimum_size = Vector2(70, 92)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		holder.add_child(icon)
		var caption := MultiplayerUI.label(String(BattleModel.UNIT_NAMES[kind]), 12, MultiplayerUI.MUTED)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		holder.add_child(caption)
	var structure_names := PackedStringArray()
	for kind in challenge.structures:
		structure_names.append(BattleModel.STRUCTURE_NAMES.get(kind, kind))
	column.add_child(MultiplayerUI.label(Localization.text("구조물: %s") % " · ".join(structure_names), 14, MultiplayerUI.MUTED))
	var entry := DailyChallenge.record_for(main.save_data, challenge)
	var mark := " ✓" if bool(entry.get("won", false)) else ""
	var best_text := Localization.text("이번 주 최고 점수 %d점%s") % [int(entry.get("score", 0)), mark] if weekly else Localization.text("오늘의 최고 점수 %d점%s  ·  연속 %d일") % [int(entry.get("score", 0)), mark, DailyChallenge.streak(main.save_data, key)]
	var best := MultiplayerUI.label(best_text, 15, MultiplayerUI.GOLD)
	best.name = "DailyBest"
	column.add_child(best)
	if not entry.is_empty():
		var time_text := "최고 점수를 낸 전투 · %.1f초" % float(entry.seconds) if bool(entry.get("won", false)) else "기록된 실패 도전 · %.1f초" % float(entry.seconds)
		var best_time := MultiplayerUI.label(time_text, 14, MultiplayerUI.MUTED)
		best_time.name = "ChallengeBestTime"
		best_time.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		best_time.tooltip_text = "같은 점수라면 더 빠른 성공 기록을 보관합니다. 최고 점수를 낸 전투의 시간이며, 모든 도전 중 최단 시간과는 다를 수 있습니다."
		column.add_child(best_time)
	var version_note := MultiplayerUI.label("현재 버전의 최고 점수와 순위입니다. 이전 버전 기록은 보관하며, 연속 성공 일수는 유지합니다.", 12, MultiplayerUI.MUTED)
	version_note.name = "ChallengeVersionNote"
	version_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(version_note)
	column.add_child(MultiplayerUI.label("승리하면 점수를 받습니다. 남은 기지 체력이 많고 빠를수록 높습니다. 전투는 리플레이로 저장되어 공유할 수 있습니다.", 12, MultiplayerUI.MUTED))
	var board_box := VBoxContainer.new()
	board_box.name = "DailyBoardRows"
	board_box.add_theme_constant_override("separation", 3)
	column.add_child(board_box)
	MetaStatsUI.fill_board(board_box, board_key)
	var refresh := func(data: Dictionary):
		if is_instance_valid(board_box) and String(data.date) == board_key:
			MetaStatsUI.fill_board(board_box, board_key)
	main.network.daily_board_received.connect(refresh)
	board_box.tree_exited.connect(func(): if main.network.daily_board_received.is_connected(refresh): main.network.daily_board_received.disconnect(refresh))
	var identity: String = MetaStats.install_id(main.save_data) if MetaStats.sharing(main.save_data) else ""
	ServerLink.run(main, func(): main.network.send_daily_board_request(board_key, identity), Callable(), false)
	# Keep sharing state and actions reachable even with two weekly modifiers and a full board.
	outer.add_child(MetaStatsUI.share_toggle(main))
	var footer := MultiplayerUI.footer(outer)
	MultiplayerUI.button(main, footer, "돌아가기", "CloseDailyBrief", main._dismiss_action_overlay).custom_minimum_size.x = 160
	MultiplayerUI.footer_spacer(footer)
	MultiplayerUI.button(main, footer, "도전 시작", "StartDailyChallenge", func(): main._dismiss_action_overlay(); main._start_daily_challenge(period), true).custom_minimum_size = Vector2(280, 52)

static func _show_stage_brief(main, stage: int) -> void:
	if not main.campaign_mode or stage>int(main.save_data.campaign_unlocked): return
	var column = main._action_panel("%02d · %s" % [stage,ServerAI.stage_name(stage)],Rect2(200,60,880,600))
	var goal := MultiplayerUI.label(CampaignBrief.goal(stage),UIKit.FONT_HEADING,UIKit.TEXT); goal.name = "StageGoal"; goal.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; column.add_child(goal)
	var facts := HBoxContainer.new(); facts.name = "StageFacts"; facts.add_theme_constant_override("separation",UIKit.SPACE_M); column.add_child(facts)
	var enemy := MultiplayerUI.section(facts,Localization.text("상대 덱"),"EnemyDeckCard",UIKit.TEAM_RED)
	var deck := MultiplayerUI.label(CampaignBrief.enemy_deck(stage),UIKit.FONT_BODY,UIKit.TEXT); deck.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; enemy.add_child(deck)
	var stars := MultiplayerUI.section(facts,Localization.text("별 조건"),"StarCard",UIKit.GOLD_DEEP)
	for line in star_lines(stage):
		stars.add_child(MultiplayerUI.label(line,UIKit.FONT_BODY,MultiplayerUI.GOLD))
	var record: Dictionary = main.save_data.campaign_records[stage-1]
	var best := MultiplayerUI.label(record_line(record),UIKit.FONT_CAPTION,MultiplayerUI.MUTED); best.name = "StageRecord"; stars.add_child(best)
	var mine := MultiplayerUI.section(column,"","MyDeckCard",UIKit.TEAL)
	DeckSlotChips.add(main, mine, func(): main._build_ai_stage_screen(true); main._show_stage_brief(stage))
	var footer := MultiplayerUI.footer(column)
	var back := MultiplayerUI.button(main,footer,"돌아가기","CloseCampaignBrief",main._dismiss_action_overlay); back.custom_minimum_size.x = 160
	MultiplayerUI.footer_spacer(footer)
	var start := MultiplayerUI.button(main,footer,"전투 시작","StartCampaignStage",func(): main._dismiss_action_overlay(); main._start_local_ai_battle(stage),true)
	start.custom_minimum_size = Vector2(280,52)
	MultiplayerUI.fit(column)

## The three star targets of a stage, one per line.
static func star_lines(stage: int) -> PackedStringArray:
	var target: Dictionary = SaveData.CAMPAIGN_TARGETS[clampi(stage,1,8)-1]
	return PackedStringArray([Localization.text("★  승리"), Localization.text("★★  기지 체력 %d 이상") % int(target.base_hp), Localization.text("★★★  위 조건 + %d초 안에 승리") % int(target.time)])

## The player's best on a stage, or a plain note when it has not been won yet.
static func record_line(record: Dictionary) -> String:
	var best_stars := int(record.get("best_stars", 0))
	if best_stars <= 0:
		return Localization.text("아직 이 단계를 깨지 못했습니다")
	var line := Localization.text("내 최고 %s") % ("★".repeat(best_stars) + "☆".repeat(maxi(0, 3 - best_stars)))
	if float(record.get("fastest_win", 0.0)) > 0.0:
		line += Localization.text(" · 최단 %.0f초") % float(record.fastest_win)
	return line

static func _show_practice_deck(main) -> void:
	if main.campaign_mode: return
	var UnitCard = load("res://scripts/ui/UnitCard.gd")
	var column = main._action_panel("연습 상대 덱",Rect2(120,36,1040,648))
	var units: Array = main.practice.enemy_units.duplicate() if not main.practice.enemy_units.is_empty() else ServerAI.stage_unit_deck(main.current_ai_stage)
	var structures: Array = main.practice.enemy_structures.duplicate() if not main.practice.enemy_structures.is_empty() else ServerAI.stage_structure_deck(main.current_ai_stage)
	var counter := MultiplayerUI.label("",UIKit.FONT_CAPTION,UIKit.TEXT_MUTED); counter.name = "PracticeDeckCounter"; column.add_child(counter)
	var refresh := func(): counter.text = Localization.text("병력 %d/%d · 전술 %d/%d — 카드를 눌러 넣고 빼세요") % [units.size(),BattleModel.DECK_SIZE,structures.size(),BattleModel.DECK_SIZE]
	# The same portrait cards as the deck editor, in compact form: picked ones carry the gold edge and ✓.
	var add_grid := func(title: String, columns: int) -> GridContainer:
		column.add_child(MultiplayerUI.label(title,UIKit.FONT_CAPTION,UIKit.GOLD))
		var grid := GridContainer.new(); grid.columns = columns
		grid.add_theme_constant_override("h_separation",UIKit.SPACE_S); grid.add_theme_constant_override("v_separation",UIKit.SPACE_S)
		column.add_child(grid)
		return grid
	var unit_grid: GridContainer = add_grid.call(Localization.text("병력"),5)
	unit_grid.name = "PracticeDeckUnits"
	for kind in BattleModel.UNIT_NAMES:
		if not BattleModel.UNIT_STATS.has(kind): continue
		var card := Button.new(); card.name = "PracticeUnit_" + kind; card.toggle_mode = true
		card.text = "%s\n%s" % [BattleModel.UNIT_NAMES[kind], Localization.text("비용 %d") % int(BattleModel.UNIT_STATS[kind].cost)]
		card.tooltip_text = BattleModel.unit_stat_summary(kind)
		card.custom_minimum_size = Vector2(184,52); card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.set_meta("deck_compact", true); card.set_pressed_no_signal(units.has(kind))
		UnitCard.dress(card, UIKit.UNIT_COLORS.get(kind, UIKit.ACCENT), kind, true)
		card.toggled.connect(func(on):
			if on: units.append(kind)
			else: units.erase(kind)
			refresh.call())
		unit_grid.add_child(card)
	var structure_grid: GridContainer = add_grid.call(Localization.text("전술"),5)
	structure_grid.name = "PracticeDeckTactics"
	for kind in BattleModel.STRUCTURE_STATS:
		var card := Button.new(); card.name = "PracticeTactic_" + kind; card.toggle_mode = true
		card.text = "%s · %d" % [BattleModel.STRUCTURE_NAMES[kind], int(BattleModel.STRUCTURE_STATS[kind].cost)]
		card.tooltip_text = BattleModel.tactic_role(kind)
		card.custom_minimum_size = Vector2(184,44); card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.set_meta("deck_compact", true); card.set_pressed_no_signal(structures.has(kind))
		UnitCard.dress(card, Color("#c9a0ff") if BattleModel.is_spell(kind) else Color("#3ec6b0"), kind, false)
		card.toggled.connect(func(on):
			if on: structures.append(kind)
			else: structures.erase(kind)
			refresh.call())
		structure_grid.add_child(card)
	refresh.call()
	var error := MultiplayerUI.label("",15,Color("#ff8a96")); column.add_child(error)
	var footer := MultiplayerUI.footer(column)
	MultiplayerUI.button(main,footer,"닫기","ClosePracticeDeck",main._dismiss_action_overlay).custom_minimum_size.x = 140
	MultiplayerUI.footer_spacer(footer)
	MultiplayerUI.button(main,footer,"단계 기본 덱","DefaultPracticeDeck",func(): main.practice.enemy_units.clear(); main.practice.enemy_structures.clear(); main._dismiss_action_overlay(); main._restart_practice() if main.battle_active and main.local_ai_mode else main._build_ai_stage_screen(false)).custom_minimum_size.x = 180
	MultiplayerUI.button(main,footer,"적용","ApplyPracticeDeck",func():
		if not main.practice.set_enemy_deck(units,structures): error.text=Localization.text("서로 다른 병력 4종과 전술 4종을 선택하세요."); return
		main._dismiss_action_overlay()
		if main.battle_active and main.local_ai_mode: main._restart_practice()
	,true).custom_minimum_size.x = 240

## Practice's speed toggle beside the ☰ menu (reset and the enemy deck are in the pause menu).
static func _add_practice_controls(main, row: Control) -> void:
	main.practice_speed_button = UIKit.icon_button(_speed_text(main.practice.speed), "전투 속도 · 바꾸면 이 전투는 기록되지 않습니다", UIKit.EDGE, 52.0)
	main.practice_speed_button.name = "PracticeSpeedButton"
	main.practice_speed_button.custom_minimum_size.x = 64
	main.practice_speed_button.add_theme_font_size_override("font_size", 15)
	main.practice_speed_button.pressed.connect(func(): main.practice.cycle_speed(); main.practice_used_tools=true; main.local_recorder=null; main.practice_speed_button.text=_speed_text(main.practice.speed))
	row.add_child(main.practice_speed_button)

static func _speed_text(speed: float) -> String:
	return ("%d×" % int(speed)) if is_equal_approx(speed, roundf(speed)) else ("%.1f×" % speed)

static func _confirm_surrender(main) -> void:
	if not main.battle_active or main.result_shown or main.network.client_is_spectator: return
	if main.finale_active or int(main.current_snapshot.get("winner", -1)) != -1: return
	var column = main._action_panel("항복할까요?",Rect2(400,230,480,260))
	column.add_child(MultiplayerUI.label("이 경기는 패배로 종료됩니다.",16,MultiplayerUI.MUTED))
	var footer := MultiplayerUI.footer(column)
	MultiplayerUI.button(main,footer,"계속하기","CancelSurrender",main._dismiss_action_overlay,true).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var surrender := MultiplayerUI.button(main,footer,"항복","ConfirmSurrender",func():
		main._dismiss_action_overlay()
		if not main.battle_active or main.result_shown or int(main.current_snapshot.get("winner", -1)) != -1: return
		if main.local_ai_mode:
			main.local_model.winner=1-main.own_side; main._on_snapshot(main.local_model.snapshot())
		else: main.network.send_surrender()
	)
	surrender.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIKit.restyle(surrender, UIKit.DANGER, false)
	MultiplayerUI.fit(column)
