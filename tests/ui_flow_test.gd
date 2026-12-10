extends SceneTree

const Localization = preload("res://scripts/Localization.gd")
const MainScript = preload("res://scripts/Main.gd")
const UpdateOverlay = preload("res://scripts/screens/UpdateOverlay.gd")

var failures := 0
var checks := 0

func expect_true(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + message)

func find_button(node: Node, text_fragment: String) -> Button:
	if node is Button and String(node.text).contains(text_fragment):
		return node
	for child in node.get_children():
		var found := find_button(child, text_fragment)
		if found != null:
			return found
	return null

func tree_text(node: Node) -> String:
	var output := String(node.text) if node is Label or node is Button else ""
	for child in node.get_children():
		output += "\n" + tree_text(child)
	return output

func key_event(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return event

func _init() -> void:
	call_deferred("run")

func run() -> void:
	Localization.install("ko")
	var scene: PackedScene = load("res://scenes/Main.tscn")
	var main = scene.instantiate()
	root.add_child(main)
	await process_frame
	expect_true(tree_text(main).contains("v%s" % main.build_version()), "main menu reads the configured build version")
	var lobby = main.find_child("LobbyScene", true, false)
	expect_true(lobby != null and lobby.background.texture != null and lobby.dragon.texture != null and lobby.plank.texture != null, "the menu stands on the lobby art: valley, dragon and title plank")
	expect_true(lobby.title.text == "KEEPFALL" and lobby.menu_box.find_child("MultiplayerButton", true, false) != null, "the title is on the plank and the menu on the board")
	lobby._pose(0.2)
	expect_true(not lobby.breath.emitting and float(lobby.burn_material.get_shader_parameter("heat")) == 0.0, "between breaths the plank is cold")
	lobby._pose(lobby.BREATH_START + 0.5)
	expect_true(lobby.breath.emitting or not lobby.animated, "the dragon breathes fire at the plank")
	lobby._pose(lobby.BREATH_END + 1.0)
	expect_true(float(lobby.burn_material.get_shader_parameter("heat")) > 0.5 and float(lobby.burn_material.get_shader_parameter("scorch")) > 0.5, "the plank burns after the breath")
	lobby._pose(lobby.CYCLE - 0.1)
	expect_true(float(lobby.burn_material.get_shader_parameter("scorch")) < 0.01 and float(lobby.burn_material.get_shader_parameter("heat")) < 0.01, "and cools back to plain wood before the next breath")
	var mouth: Vector2 = lobby.mouth_position()
	expect_true(mouth.x > lobby.plank.position.x + lobby.plank.size.x and mouth.y < lobby.panel.position.y, "the dragon is to the right of the plank, above the board")
	var board: Rect2 = lobby.board_rect()
	expect_true(board.position.y + board.size.y <= lobby.size.y + 0.5 and board.position.y >= -36.0 + lobby.plank.size.y * 0.5, "the board fits under the plank on screen")
	expect_true(main.find_child("MultiplayerButton", true, false).find_child("WoodGrain", false, false) != null and main.find_child("SettingsButton", true, false).find_child("Rivets", false, false) != null, "menu buttons wear the board's wood and iron")
	lobby._pose(lobby.BREATH_START + lobby.HIT_DELAY + 0.35)
	expect_true(absf(lobby.plank.rotation) > 0.005, "the fire knocks the plank swinging on its chains")
	lobby.clock = 11.0
	lobby.breathe_now()
	expect_true(lobby.clock < lobby.BREATH_START, "clicking the dragon makes it breathe at once")
	lobby.clock = lobby.BREATH_START + 1.0
	lobby.breathe_now()
	expect_true(lobby.clock == lobby.BREATH_START + 1.0, "but not while the plank still burns")
	for required_button in ["MultiplayerButton", "SoloButton", "DeckButton", "RecordsButton", "ReplaysButton", "SettingsButton"]:
		expect_true(main.find_child(required_button, true, false) is Button, "main menu exposes %s" % required_button)
	main._build_solo_screen()
	await process_frame
	for required_button in ["CampaignButton", "PracticeButton", "DailyButton", "WeeklyButton", "DraftButton", "EndlessButton", "ExpeditionButton"]:
		expect_true(main.find_child(required_button, true, false) is Button, "the solo screen exposes %s" % required_button)
	main._build_connect_screen()
	await process_frame
	expect_true(find_button(main,"방 만들기")==null and main.find_child("RoomCodeInput",true,false)==null,"main menu delegates room controls to the multiplayer browser")
	main._build_deck_screen()
	await process_frame
	var deck_text := tree_text(main)
	for required_card in ["탱커", "검사", "궁수", "마법사", "방벽", "늪", "포탑", "발전기"]:
		expect_true(deck_text.contains(required_card), "deck editor exposes %s" % required_card)
	expect_true(not deck_text.contains("점프대"), "deck editor removes jump pad")
	var deck_cards: Array = main.find_children("DeckUnit_*", "Button", true, false) + main.find_children("DeckStructure_*", "Button", true, false)
	expect_true(deck_cards.any(func(card): return card.button_pressed) and deck_cards.all(func(card): return card.find_child("SelectedBadge", false, false).visible == card.button_pressed), "picked deck cards carry the ✓ badge and the others do not")
	expect_true(main.find_child("DeckStrip", true, false) != null and main.find_children("DeckStripSlot*", "Button", true, false).filter(func(slot): return not slot.disabled).size() == deck_cards.filter(func(card): return card.button_pressed).size(), "the deck strip shows one filled slot per pick")

	main._build_settings_screen()
	await process_frame
	expect_true(tree_text(main).contains("오디오") and tree_text(main).contains("전투 연출"), "settings group audio, display and effects")
	var settings_scroll := main.find_child("SettingsScroll", true, false) as ScrollContainer
	var quality_selector := main.find_child("GraphicsQualitySelector", true, false) as OptionButton
	expect_true(quality_selector != null and quality_selector.item_count >= 4, "graphics selector exposes auto, high, medium and low")
	expect_true(main.find_child("SettingsRail", true, false) != null and main.find_child("SettingsTab_display", true, false) != null, "settings are split into categories")
	main.find_child("SettingsTab_display", true, false).pressed.emit()
	await process_frame
	expect_true(quality_selector != null and quality_selector.is_visible_in_tree() and not main.find_child("SettingsPage_audio", true, false).visible, "choosing a category shows only that page")
	expect_true(main.find_child("ResolutionSelector", true, false) != null and main.find_child("FPSSelector", true, false) != null, "desktop retains manual resolution and FPS controls")
	var settings_save := find_button(main, "설정 저장")
	var settings_cancel := find_button(main, "취소")
	var viewport_bounds := Rect2(Vector2.ZERO, Vector2(1280, 720))
	var frame_width := -1.0
	for page_id in ["audio", "display", "battle", "keys", "data"]:
		main.find_child("SettingsTab_" + page_id, true, false).pressed.emit()
		await process_frame
		await process_frame
		var frame := main.find_child("SubMenuFrame", true, false) as Control
		if frame_width < 0.0:
			frame_width = frame.size.x
		expect_true(is_equal_approx(frame.size.x, frame_width) and settings_scroll.get_child(0).size.x <= settings_scroll.size.x + 0.5, "settings page %s does not stretch the window" % page_id)
		var page := main.find_child("SettingsPage_" + page_id, true, false) as Control
		expect_true(page != null and page.visible and page.size.y <= settings_scroll.size.y + 1.0, "settings page %s fits without hiding anything below the fold" % page_id)
	main.find_child("SettingsTab_battle", true, false).pressed.emit()
	await process_frame
	expect_true(settings_save != null and viewport_bounds.encloses(settings_save.get_global_rect()), "settings save action stays fully visible")
	expect_true(settings_cancel != null and viewport_bounds.encloses(settings_cancel.get_global_rect()), "settings cancel action stays fully visible")
	expect_true(viewport_bounds.encloses(settings_save.get_global_rect()) and viewport_bounds.encloses(settings_cancel.get_global_rect()), "the settings footer stays on screen on every page")
	var intensity := main.find_child("EffectIntensitySlider", true, false) as HSlider
	expect_true(intensity != null and intensity.is_visible_in_tree() and settings_scroll.get_global_rect().encloses(intensity.get_global_rect()), "the effects slider is reachable on its page")
	expect_true(main.find_child("LanguageSelector", true, false) == null, "Korean-only settings have no language selector")
	var bgm_slider := main.find_child("BGMVolumeSlider", true, false) as HSlider
	expect_true(bgm_slider != null, "settings expose a named BGM volume slider")
	if bgm_slider != null:
		bgm_slider.value = 0.25
		await process_frame
		var bgm_bus := AudioServer.get_bus_index("BGM")
		expect_true(bgm_bus >= 0 and is_equal_approx(AudioServer.get_bus_volume_db(bgm_bus), linear_to_db(0.25)), "BGM slider previews volume immediately")
	expect_true(int(ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter", 0)) == 1, "window scaling uses linear canvas texture filtering")
	expect_true(main.has_method("_input"), "main handles global fullscreen and cancel shortcuts")
	main._show_android_apk_notice()
	await process_frame
	expect_true(tree_text(main.update_overlay).contains("APK 업데이트가 필요합니다."), "older Android APKs receive the required update message")
	expect_true(find_button(main.update_overlay, "APK 다운로드") != null, "APK update notice exposes a download action")
	expect_true(find_button(main.update_overlay, "나중에") == null, "a required APK update cannot be put off")
	main.update_overlay.queue_free()
	main.update_overlay = null
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(UpdateOverlay.APK_OFFER_PATH))
	UpdateOverlay._show_android_apk_notice(main, true)
	await process_frame
	expect_true(tree_text(main.update_overlay).contains("선택"), "an optional APK update says the current app keeps playing")
	var later_button := find_button(main.update_overlay, "나중에")
	expect_true(later_button != null, "an optional APK update can be put off")
	if later_button != null:
		later_button.pressed.emit()
		await process_frame
	expect_true(main.update_overlay == null, "putting off an optional APK update closes the notice")
	expect_true(UpdateOverlay.apk_offer_dismissed(MainScript.build_binary_version()), "a put-off optional APK update is not offered again for that version")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(UpdateOverlay.APK_OFFER_PATH))
	if main.has_method("_input"):
		var was_fullscreen := bool(main.save_data.settings.fullscreen)
		main._input(key_event(KEY_F11))
		expect_true(bool(main.save_data.settings.fullscreen) != was_fullscreen, "F11 toggles the saved fullscreen setting")
		main._input(key_event(KEY_F11))
		expect_true(bool(main.save_data.settings.fullscreen) == was_fullscreen, "a second F11 restores the previous fullscreen setting")

	main.save_data.tutorial_completed = false
	main.save_data.last_deck = 0
	main.campaign_mode = true
	main._start_local_ai_battle()
	await process_frame
	var unit_portraits := main.find_children("BattleUnitPortrait", "Sprite2D", true, false)
	var portraits_loaded := not unit_portraits.is_empty()
	for portrait in unit_portraits:
		portraits_loaded = portraits_loaded and portrait.texture != null
	expect_true(unit_portraits.size() == main.battle_preset.units.size() and portraits_loaded, "all selected battle unit cards show an available sprite")
	expect_true(main.find_child("BattleMenuButton", true, false) != null, "AI battles expose the battle menu (pause, surrender)")
	var exit_button := main.find_child("BattleMenuButton", true, false) as Button
	var unit_stats_button := main.find_child("UnitStatsButton", true, false) as Button
	var blue_hp_card := main.blue_hp_bar.get_parent().get_parent() as Control
	var red_hp_card := main.red_hp_bar.get_parent().get_parent() as Control
	var timer_card := main.timer_label.get_parent().get_parent() as Control
	for button in [exit_button, unit_stats_button]:
		var bounds: Rect2 = button.get_global_rect()
		expect_true(not bounds.intersects(blue_hp_card.get_global_rect()) and not bounds.intersects(red_hp_card.get_global_rect()) and not bounds.intersects(timer_card.get_global_rect()), "battle action does not overlap fortress HP or timer")
		expect_true(viewport_bounds.encloses(bounds) and bounds.position.y >= 88 and bounds.end.y < 580, "battle action stays inside the field and clear of bottom controls")
	expect_true(main.tutorial_step == 0 and main.tutorial_hint.text.contains("유닛"), "first AI battle guides unit spawning")
	expect_true(main.tutorial_banner.position.y < 580 and main.tutorial_banner.position.y + main.tutorial_banner.size.y < 580, "tutorial never covers bottom battle controls")
	main.local_model.resources[0] = 0.0
	find_button(main, "탱커").pressed.emit()
	expect_true(main.tutorial_step == 0, "unaffordable spawn does not advance tutorial")
	main.local_model.resources[0] = 150.0
	find_button(main, "탱커").pressed.emit()
	expect_true(main.tutorial_step == 1 and main.tutorial_hint.text.contains("구조물"), "successful spawn advances to placement")
	find_button(main, "방벽").pressed.emit()
	expect_true(find_button(main, "방벽").button_pressed, "selected structure has a persistent card highlight")
	main._on_battlefield_clicked(500.0)
	expect_true(not find_button(main, "방벽").button_pressed, "placing a structure clears its card highlight")
	expect_true(main.tutorial_step == 2 and main.tutorial_hint.text.contains("자원"), "successful placement advances to regeneration")
	var tutorial_resource_baseline: float = main.tutorial_low_resource
	main.local_model.resources[0] = tutorial_resource_baseline + 1.0
	main._on_snapshot(main.local_model.snapshot())
	expect_true(main.tutorial_step == 3 and main.tutorial_hint.text.contains("대기"), "resource increase moves on to the hold order")
	var stance_button := main.find_child("StanceButton", true, false) as Button
	stance_button.pressed.emit()
	expect_true(main.tutorial_step == 4 and main.tutorial_hint.text.contains("진격"), "holding moves on to the advance")
	stance_button.pressed.emit()
	expect_true(main.tutorial_step == 5 and main.tutorial_hint.text.contains("영토 압박"), "advancing moves on to territory pressure")
	expect_true(not main.save_data.tutorial_completed, "the guide is not done before the pressure step")
	main.local_model.resources[0] = 200.0
	main.local_model.spawn_unit(0, "shield")
	var pressing: Dictionary = main.local_model.snapshot()
	var runner: Dictionary = pressing.units.filter(func(unit): return int(unit.side) == 0)[0].duplicate()
	runner.x = BattleModel.FIELD_RIGHT - 300.0
	pressing.units = [runner]
	main._on_snapshot(pressing)
	expect_true(main.tutorial_step == 6 and main.tutorial_hint.text.contains("압박"), "pressure on the enemy base shows the last hint")
	main._finish_tutorial() # what the last hint's timer does after a few seconds
	expect_true(main.tutorial_step == -1 and main.save_data.tutorial_completed, "the guide completes and is saved")
	await process_frame
	expect_true(main.find_child("FirstBattleGuide", true, false) == null, "completed guide disappears")
	main._start_local_ai_battle()
	expect_true(main.tutorial_step == -1, "completed tutorial does not reappear")
	main.save_data.tutorial_completed = false
	main._start_local_ai_battle()
	expect_true(find_button(main, "건너뛰기") != null, "first battle guide has a skip button")
	find_button(main, "건너뛰기").pressed.emit()
	expect_true(main.save_data.tutorial_completed and main.tutorial_step == -1, "skip marks the guide complete")
	main._show_placement_status("임시 메시지", 0.01)
	await create_timer(0.03).timeout
	expect_true(main.placement_status_label.text.is_empty(), "placement messages disappear automatically")
	main.battle_view.selected_structure = "wall"
	if main.has_method("_input"):
		main._input(key_event(KEY_ESCAPE))
	expect_true(main.battle_view.selected_structure.is_empty(), "Escape cancels structure placement")
	expect_true(not find_button(main, "방벽").button_pressed, "Escape also clears the structure card highlight")
	main.local_model.winner = 0
	var campaign_result: Dictionary = main.local_model.snapshot()
	campaign_result.base_hp[0] = 321.0
	campaign_result.elapsed = 125.0
	main._on_snapshot(campaign_result)
	await process_frame
	expect_true(tree_text(main.result_overlay).contains("321") and tree_text(main.result_overlay).contains("02:05"), "result shows remaining base HP and elapsed time")
	expect_true(tree_text(main.result_overlay).contains(String(main.battle_preset.name)), "result shows the actual battle deck")
	expect_true(find_button(main.result_overlay, "다시 도전") != null and find_button(main.result_overlay, "다음 단계") != null, "campaign win offers both same-stage retry and next stage")
	var played_deck: Dictionary = main.battle_preset.duplicate(true)
	main.save_data.last_deck = 1
	find_button(main.result_overlay, "다시 도전").pressed.emit()
	await process_frame
	expect_true(main.current_ai_stage == 1 and main.battle_preset == played_deck, "retry keeps the same stage and deck even if selected preset changes")
	main.local_model.winner = 0
	main._on_snapshot(main.local_model.snapshot())
	await process_frame
	find_button(main.result_overlay, "다음 단계").pressed.emit()
	await process_frame
	expect_true(main.current_ai_stage == 2 and main.battle_preset == played_deck, "next stage preserves the played deck")
	main.local_model.winner = 0
	main._on_snapshot(main.local_model.snapshot())
	await process_frame
	var back_button := find_button(main, "단계 선택")
	expect_true(back_button != null, "AI result overlay provides a stage-selection button")
	expect_true(main.has_method("_exit_battle_to_menu"), "result flow exposes a menu return action")
	if back_button != null:
		back_button.pressed.emit()
		await process_frame
		await process_frame
		expect_true(find_button(main, "01  입문") != null, "AI result back action returns to the practice stage selection")
		expect_true(not main.battle_active and not main.local_ai_mode, "AI stage-selection action clears battle state")

	main._on_match_found(0)
	await process_frame
	# Purchases stay locked until the first battle snapshot arrives; placement results come after it.
	main._on_snapshot(BattleModel.new().snapshot())
	await process_frame
	main.battle_view.selected_structure = "turret"
	expect_true(main.has_method("_on_structure_placement_result"), "battle UI handles authoritative structure placement results")
	if main.has_method("_on_structure_placement_result"):
		Localization.install("en")
		main._on_structure_placement_result(false, "자원이 부족합니다.")
		expect_true(main.battle_view.selected_structure == "turret", "failed online placement keeps the selected structure")
		expect_true(main.placement_status_label.text == "자원이 부족합니다.", "failed online placement localizes the authoritative server reason")
		Localization.install("ko")
		main._on_structure_placement_result(true, "")
		expect_true(main.battle_view.selected_structure.is_empty(), "successful online placement clears the selected structure")
		expect_true(main.placement_status_label.text == "건설 완료", "success text appears only after server confirmation")
	var finished := BattleModel.new().snapshot()
	finished.winner = 0
	main._on_snapshot(finished)
	await process_frame
	expect_true(find_button(main, "재경기 준비") != null, "online result overlay is visible")
	var restarted := BattleModel.new().snapshot()
	main._on_snapshot(restarted)
	await process_frame
	expect_true(find_button(main, "재경기 준비") == null, "online rematch snapshot dismisses the old result overlay")

	var stats_button := main.find_child("UnitStatsButton", true, false) as Button
	expect_true(stats_button != null, "battle UI exposes a unit stats panel button")
	if stats_button != null:
		stats_button.pressed.emit()
		await process_frame
		var stats_panel := main.find_child("UnitStatsPanel", true, false)
		expect_true(stats_panel != null, "unit stats button opens the detailed panel")
		if stats_panel != null:
			var stats_text := tree_text(stats_panel)
			for required in ["탱커", "마법사", "궁수", "검사", "체력", "공격력", "피해·회복 없음", "DPS", "공격 간격", "사거리", "이동", "구조물", "기지 체력"]:
				expect_true(stats_text.contains(required), "stats panel exposes %s" % required)
	for locale in ["en", "fr", "zh_CN", "ru", "es"]:
		Localization.install(locale)
		main._build_connect_screen()
		await process_frame
		expect_true(tree_text(main).contains("혼자 하기"), "%s legacy locale still renders Korean" % locale)
	main.queue_free()
	await process_frame
	if failures == 0:
		print("PASS: %d UI flow checks" % checks)
		quit(0)
	else:
		printerr("FAILED: %d of %d UI flow checks" % [failures, checks])
		quit(1)