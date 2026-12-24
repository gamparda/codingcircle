extends SceneTree

const Localization = preload("res://scripts/Localization.gd")
var failures := 0
var checks := 0

func _init() -> void:
	call_deferred("run")

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + message)

func press(button: Button) -> void:
	if DisplayServer.get_name() == "headless":
		if not button.disabled:
			button.pressed.emit()
		return
	var point := button.get_global_rect().get_center()
	var move := InputEventMouseMotion.new()
	move.position = point
	root.push_input(move)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event)

func capture(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			var folder := arg.trim_prefix("--capture-dir=")
			DirAccess.make_dir_recursive_absolute(folder)
			var path := folder.path_join(name + ".png")
			check(root.get_texture().get_image().save_png(path) == OK, "capture saved: " + path)

func tree_text(node: Node) -> String:
	var text := String(node.text) if node is Label or node is Button else ""
	for child in node.get_children():
		text += "\n" + tree_text(child)
	return text

func run() -> void:
	Engine.max_fps = 30
	Localization.install("ko")
	var main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.set_process(false)
	main.save_data.last_deck = 0
	main.save_data.deck_presets[0].units = ["shield", "swordsman", "healer", "archer"]
	main.save_data.tutorial_completed = true
	var notes := main.find_child("PatchNotesButton", true, false) as Button
	check(notes != null, "menu exposes patch notes")
	press(notes)
	await process_frame
	await process_frame
	var scroll := main.find_child("PatchNotesScroll", true, false) as ScrollContainer
	var back := main.find_child("PatchNotesBack", true, false) as Button
	check(scroll != null and back != null, "patch notes open with scroll and fixed back action")
	check(tree_text(main).contains("v0.20.0") and tree_text(main).contains("v0.3.3"), "patch notes include current and previous releases")
	# Folded versions build their lines when opened: open the ones holding these values, as a player would.
	for wanted in ["상한은 +30%", "9→8/초"]:
		for entry in load("res://scripts/PatchNotes.gd").entries():
			if entry.changes.any(func(line): return String(line).contains(wanted)):
				for heading in scroll.find_children("*", "Button", true, false):
					if String(heading.text).contains(String(entry.version) + "   ("):
						heading.pressed.emit()
	await process_frame
	check(tree_text(main).contains("상한은 +30%") and tree_text(main).contains("9→8/초"), "patch notes describe shipped balance values")
	check(back.get_global_rect().end.y <= 720.0, "patch notes back action stays inside the viewport")
	capture("patch-notes")
	press(back)
	await process_frame
	check(main.find_child("PatchNotesButton", true, false) != null, "back returns to the main menu")
	main._start_local_ai_battle()
	main.set_process(false)
	await process_frame
	check(main.purchase_buttons.size() == 8, "all selected unit and structure cards track purchase costs")
	main.local_model.resources[0] = 0.0
	main._on_snapshot(main.local_model.snapshot())
	for button in main.purchase_buttons:
		check(button.disabled and is_equal_approx(button.modulate.r, 0.4), "unaffordable card and decoration are dark and disabled")
	var unit_button: Button = main.purchase_buttons[0]
	var before: int = main.local_model.units.size()
	press(unit_button)
	check(main.local_model.units.size() == before and main.local_model.resources[0] == 0.0, "disabled card cannot spend or spawn")
	main.local_model.resources[0] = 34.0
	main._on_snapshot(main.local_model.snapshot())
	for button in main.purchase_buttons:
		check(button.disabled == (float(button.get_meta("purchase_cost")) > 34.0), "affordability refresh respects each card's cost")
	await process_frame
	capture("purchase-state")
	main.local_model.resources[0] = float(unit_button.get_meta("purchase_cost"))
	main._on_snapshot(main.local_model.snapshot())
	check(not unit_button.disabled and unit_button.modulate == Color.WHITE, "card reactivates and brightens at the exact cost")
	press(unit_button)
	check(main.local_model.units.size() == before + 1, "reactivated card accepts a real purchase")
	main._on_snapshot(main.local_model.snapshot())
	check(unit_button.disabled, "spending dims the card again")
	var PatchNotes = load("res://scripts/PatchNotes.gd")
	var history: Array = PatchNotes.entries()
	var expected: Array = []
	for minor in range(3, 17):
		expected.append("v0.3.%d" % minor)
	for minor in range(0, 21):
		expected.append("v0.4.%d" % minor)
	expected.append("v0.5.0")
	expected.append("v0.5.1")
	expected.append("v0.5.2")
	expected.append("v0.5.3")
	expected.append("v0.6.0")
	expected.append("v0.6.1")
	expected.append("v0.6.2")
	expected.append("v0.6.3")
	expected.append("v0.6.4")
	expected.append("v0.6.5")
	expected.append("v0.7.0")
	expected.append("v0.7.1")
	expected.append("v0.7.2")
	expected.append("v0.8.0")
	expected.append("v0.8.1")
	expected.append("v0.9.0")
	expected.append("v0.10.0")
	expected.append("v0.11.0")
	expected.append("v0.12.0")
	expected.append("v0.13.0")
	expected.append("v0.13.1")
	expected.append("v0.13.2")
	expected.append("v0.13.3")
	expected.append("v0.14.0")
	expected.append("v0.15.0")
	expected.append("v0.15.1")
	expected.append("v0.15.2")
	expected.append("v0.15.3")
	expected.append("v0.15.4")
	expected.append("v0.16.0")
	expected.append("v0.16.1")
	expected.append("v0.16.2")
	expected.append("v0.16.3")
	expected.append("v0.16.4")
	expected.append("v0.17.0")
	expected.append("v0.18.0")
	expected.append("v0.19.0")
	expected.append("v0.20.0")
	expected.append("v0.20.5")
	expected.append("v0.20.6")
	expected.append("v0.21.0")
	expected.append("v0.21.1")
	expected.append("v0.21.2")
	expected.append("v0.22.0")
	expected.append("v0.23.0")
	expected.append("v0.24.0")
	expected.append("v0.25.0")
	expected.append("v0.26.0")
	expected.append("v0.26.1")
	expected.append("v0.26.2")
	expected.append("v0.27.0")
	expected.append("v0.27.1")
	expected.append("v0.27.2")
	expected.append("v0.28.0")
	expected.append("v0.28.1")
	expected.append("v0.28.2")
	expected.append("v0.28.3")
	expected.append("v0.29.0")
	expected.append("v0.30.0")
	expected.append("v0.31.0")
	expected.append("v0.31.1")
	expected.append("v0.31.2")
	expected.append("v0.31.3")
	expected.append("v0.32.0")
	expected.append("v0.33.0")
	expected.append("v0.34.0")
	expected.append("v0.35.0")
	expected.append("v0.36.0")
	expected.append("v0.36.1")
	expected.append("v0.36.2")
	expected.append("v0.37.0")
	expected.append("v0.38.0")
	expected.append("v0.38.1")
	expected.append("v0.39.0")
	expected.append("v0.40.0")
	expected.append("v0.41.0")
	expected.append("v0.41.1")
	expected.append("v0.42.0")
	expected.append("v0.42.1")
	expected.append("v0.42.2")
	expected.append("v0.43.0")
	expected.append("v0.44.0")
	expected.append("v0.44.1")
	expected.append("v0.44.2")
	expected.append("v0.44.3")
	expected.append("v0.45.0")
	expected.append("v0.46.0")
	expected.append("v0.47.0")
	expected.append("v0.47.1")
	expected.append("v0.47.2")
	expected.append("v0.47.3")
	expected.append("v0.47.4")
	expected.append("v0.47.5")
	expected.append("v0.47.6")
	expected.append("v0.48.0")
	expected.append("v0.48.1")
	expected.append("v0.48.2")
	expected.append("v0.48.3")
	expected.append("v0.48.4")
	expected.append("v0.48.5")
	expected.append("v0.49.0")
	expected.append("v0.49.1")
	expected.append("v0.50.0")
	expected.append("v0.50.1")
	expected.append("v0.50.2")
	expected.append("v0.51.0")
	expected.append("v0.51.1")
	expected.append("v0.51.2")
	expected.append("v0.51.3")
	expected.append("v0.51.4")
	expected.append("v0.52.0")
	expected.append("v0.53.0")
	expected.append("v0.53.1")
	expected.append("v0.54.0")
	expected.append("v0.55.0")
	expected.append("v0.55.1")
	var versions: Array = history.map(func(entry): return entry.version)
	check(versions.size() == expected.size() and expected.all(func(version): return versions.count(version) == 1), "every release since 0.3.3 has exactly one patch-note entry")
	check(history[0].version == "v0.55.1" and history.back().version == "v0.3.3", "patch notes are newest-first with full historical coverage")
	var store_history: Array = PatchNotes.entries_for(true)
	check(store_history.size() == history.size() and not store_history.any(func(entry): return entry.changes.any(func(line): return String(line).contains("APK"))), "store builds show every release without the APK install lines")
	main.campaign_mode = false
	var saved_progress: Dictionary = main.save_data.duplicate(true)
	main._start_local_ai_battle(8)
	main.set_process(false)
	check(main.local_model.campaign_levels[0] == 7, "stage-eight practice simulates seven previous clears")
	check(main.local_model.resources[0] == BattleModel.campaign_bonuses(7).starting_resources, "practice grants the matching starting resources")
	check(main.save_data == saved_progress, "practice growth does not grant real campaign records")
	check(main.purchase_buttons[0].get_meta("card_hint").begins_with(BattleModel.unit_stat_summary("shield", 7)), "practice card stats use the boosted model rather than old save progression")
	main._build_ai_stage_screen(false)
	await process_frame
	check(not tree_text(main).contains("09  ") and tree_text(main).contains("08  최종전"), "practice menu ends at stage eight")
	main._build_settings_screen(true)
	await process_frame
	check(main.find_child("LanguageSelector", true, false) == null, "mobile settings have no language selector")
	main._on_match_found(1)
	await process_frame
	check(main.red_hp_bar.get_global_rect().position.x < main.blue_hp_bar.get_global_rect().position.x, "red player's own health card is on the left")
	var battle := BattleModel.new()
	battle.resources = [180.0, 180.0]
	battle.configure_deck(1, ["shield", "swordsman", "healer", "archer"], ["generator", "wall", "swamp", "turret"])
	battle.spawn_unit(0, "swordsman")
	battle.spawn_unit(1, "shield")
	battle.spawn_unit(1, "healer")
	battle.units[0].x = BattleModel.FIELD_LEFT + 150.0
	battle.units[1].x = BattleModel.FIELD_RIGHT - 150.0
	battle.units[2].x = BattleModel.FIELD_RIGHT - 220.0
	battle._tick_support(battle.units[2], 0.0)
	battle.place_structure(1, "generator", BattleModel.RED_REAR_MIN + 20.0)
	var data := battle.snapshot()
	var original := JSON.stringify(data)
	main._on_snapshot(data)
	main._on_combat_events(battle.drain_combat_events())
	check(JSON.stringify(data) == original, "friendly-left rendering never mutates authoritative side identities or coordinates")
	check(main.battle_view.world_to_screen_x(float(data.units[1].x)) < main.battle_view.world_to_screen_x(float(data.units[0].x)), "both factions' units render in the correct mirrored positions")
	await process_frame
	capture("friendly-left")
	main.queue_free()
	await process_frame
	print("PASS: %d focused purchase and patch-note checks" % checks) if failures == 0 else printerr("FAILED: %d of %d checks" % [failures, checks])
	quit(1 if failures else 0)
