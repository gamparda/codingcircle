extends SceneTree
## Convenience features: recorded-battle speed, restarting from the pause menu, deck slot chips (campaign brief,
## lost-result retry, deck screen return), the main menu continue tile, the deck screen counter and role filter,
## and the battlefield status card's ◀ ▶ ✕ buttons.

const RecordedBattleSpeed = preload("res://scripts/screens/RecordedBattleSpeed.gd")
const MenuScreens = preload("res://scripts/screens/MenuScreens.gd")
const DeckSlotChips = preload("res://scripts/ui/DeckSlotChips.gd")

var failures := 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: " + message)

func _init() -> void:
	call_deferred("run")

func frames(count: int) -> void:
	for i in count: await process_frame

func press(main, name: String) -> bool:
	var button := main.find_child(name, true, false) as BaseButton
	if button == null or not button.is_visible_in_tree() or button.disabled:
		return false
	button.pressed.emit()
	return true

## A mouse press and release at `position` through the inspection's own input path.
func tap(inspection, view, position: Vector2) -> void:
	var down := InputEventMouseButton.new(); down.button_index = MOUSE_BUTTON_LEFT; down.pressed = true; down.position = position
	inspection.begin_gui_input(view, down)
	inspection._release(view, position, false)

func run() -> void:
	var bootstrap := Control.new(); bootstrap.name = "Bootstrap"; root.add_child(bootstrap)
	var main = load("res://scenes/Main.tscn").instantiate(); bootstrap.add_child(main); main.updater.enabled = false
	main.save_data = SaveData.default_data(); main.save_data.tutorial_completed = true
	await frames(2)

	# --- Main menu continue tile: next uncleared campaign stage opens its brief with the deck chips.
	main._build_connect_screen()
	await frames(2)
	var target: Dictionary = MenuScreens.continue_target(main)
	check(String(target.get("kind", "")) == "campaign" and int(target.get("stage", 0)) == 1, "a fresh save continues the campaign at stage 1")
	check(press(main, "ContinueButton"), "the main menu shows the continue tile")
	await frames(2)
	check(main.find_child("StartCampaignStage", true, false) != null, "continue opens the stage brief")
	check(main.find_child("DeckSlotChips", true, false) != null, "the stage brief shows the deck slot chips")

	# --- Deck slot chips switch the deck in use at once.
	main.save_data.deck_presets[1].name = "두번째 덱"
	main._show_stage_brief(1)
	await frames(1)
	check(press(main, "DeckSlot1"), "a deck slot chip can be pressed")
	check(int(main.save_data.last_deck) == 1, "pressing a chip makes that slot the deck in use")
	var summary := main.find_child("DeckSlotSummary", true, false) as Label
	check(summary != null and summary.text == DeckSlotChips.summary_text(main.save_data.deck_presets[1]), "the summary follows the chosen slot")

	# --- 편집 goes to the deck screen and comes back to the brief.
	check(press(main, "DeckSlotEdit"), "the chips offer editing")
	await frames(3)
	check(main.find_child("DeckSaveButton", true, false) != null, "편집 opens the deck screen")
	var counter := main.find_child("DeckPickCounter", true, false) as Label
	check(counter != null and counter.text.contains("%d/%d" % [BattleModel.DECK_SIZE, BattleModel.DECK_SIZE]), "the deck screen counts the picks")
	# Role filter: ranged keeps archers bright and dims swordsmen.
	check(press(main, "DeckRole_ranged"), "the deck screen has role filter chips")
	var archer := main.find_child("DeckUnit_archer", true, false) as Control
	var swordsman := main.find_child("DeckUnit_swordsman", true, false) as Control
	check(archer != null and swordsman != null and archer.modulate.a > 0.9 and swordsman.modulate.a < 0.5, "the ranged filter dims non-ranged cards")
	press(main, "DeckRole_all")
	check(swordsman.modulate.a > 0.9, "전체 shows every card again")
	var unit_card := main.find_child("DeckUnit_" + String(main.save_data.deck_presets[1].units[0]), true, false) as Button
	unit_card.button_pressed = false
	check(counter.text.begins_with("유닛 %d/" % (BattleModel.DECK_SIZE - 1)), "the counter follows a dropped card")
	unit_card.button_pressed = true
	var cancel := main.find_child("DeckCancelButton", true, false) as Button
	check(cancel != null, "the deck screen can be left")
	cancel.pressed.emit() # the header's ← button presses this hidden button
	await frames(3)
	check(main.find_child("StartCampaignStage", true, false) != null, "leaving the deck screen returns to the stage brief")
	check(not main.deck_screen_return.is_valid(), "the return path is used once")

	# --- Recorded battle speed: campaign battles get the toggle and run more fixed steps per frame.
	main.save_data.last_deck = 0
	main._dismiss_action_overlay()
	main._start_local_ai_battle(1)
	await frames(3)
	check(RecordedBattleSpeed.applies(main), "the campaign is a recorded battle")
	check(main.find_child("RecordedSpeedButton", true, false) != null, "the campaign HUD has a speed toggle")
	check(main.find_child("PracticeSpeedButton", true, false) == null, "the campaign does not get the practice speed tool")
	press(main, "RecordedSpeedButton")
	check(is_equal_approx(main.recorded_speed, 2.0), "the toggle cycles to 2×")
	check(is_equal_approx(RecordedBattleSpeed.scaled_delta(main, 0.1), 0.2), "2× doubles the battle time per real second")
	check(main.local_recorder != null, "a faster campaign battle is still recorded")
	var before := float(main.local_model.elapsed)
	await frames(10)
	check(float(main.local_model.elapsed) > before, "the battle advances at 2×")
	main.recorded_speed = 1.0

	# --- Restart from the pause menu.
	check(main._can_restart_recorded_battle(), "a campaign battle can be restarted")
	main._toggle_practice_pause()
	await frames(1)
	check(press(main, "RestartBattleButton"), "the pause menu offers 처음부터 다시")
	await frames(1)
	var model_before = main.local_model
	check(press(main, "ConfirmRestartBattle"), "restarting asks for confirmation")
	await frames(2)
	check(main.local_model != model_before and float(main.local_model.elapsed) < 1.0, "restart starts a fresh battle")
	check(int(main.save_data.campaign_records[0].get("attempts", 0)) == 0 and not bool(main.save_data.campaign_records[0].cleared), "the abandoned battle is not recorded")

	# --- A lost campaign battle offers retrying with another deck.
	main.local_model.winner = 1 - main.own_side
	main._on_snapshot(main.local_model.snapshot())
	for i in 240:
		await process_frame
		if main.find_child("DeckRetryButton", true, false) != null: break
	check(press(main, "DeckRetryButton"), "a lost campaign result offers 덱 바꿔 도전")
	await frames(1)
	check(main.find_child("DeckSlotChips", true, false) != null and main.find_child("DeckRetryStart", true, false) != null, "the retry panel shows the deck chips and a start button")
	press(main, "DeckSlot1")
	check(press(main, "DeckRetryStart"), "the retry starts the stage")
	await frames(3)
	check(main.battle_active and main.battle_preset.name == main.save_data.deck_presets[1].name, "the retry uses the newly chosen deck")

	# --- Status card buttons: ✕ closes the selection, ◀ ▶ cycle a tap group.
	var view = main.battle_view
	var inspection = view.structure_inspection
	main.local_model.resources[0] = 200.0
	main.local_model.spawn_unit(0, String(main.battle_preset.units[0]))
	main.local_model.spawn_unit(0, String(main.battle_preset.units[1])) # another card: the same one waits out its cooldown
	main._on_snapshot(main.local_model.snapshot())
	await frames(2)
	var units: Array = view.snapshot.get("units", [])
	if units.size() >= 2:
		inspection.enabled = true
		inspection.selected_collection = "units"
		inspection.selected_id = int(units[0].id)
		inspection.cycle_targets = [{"collection": "units", "id": int(units[0].id)}, {"collection": "units", "id": int(units[1].id)}]
		var buttons: Dictionary = inspection.card_buttons(view)
		check(buttons.has("close") and buttons.has("next") and buttons.has("previous"), "a tap group shows ◀ ▶ ✕")
		check(inspection.card_button_at(view, (buttons.next as Rect2).get_center()) == "next", "the ▶ area is found")
		tap(inspection, view, (buttons.next as Rect2).get_center())
		check(inspection.selected_id == int(units[1].id), "▶ selects the next target")
		tap(inspection, view, (inspection.card_buttons(view).previous as Rect2).get_center()) # the card follows the unit
		check(inspection.selected_id == int(units[0].id), "◀ selects the previous target")
		tap(inspection, view, (inspection.card_buttons(view).close as Rect2).get_center())
		check(inspection.selected_id < 0, "✕ closes the card")
	else:
		check(false, "two units were spawned for the status card check")

	print("convenience_ui_test: %s" % ("PASS" if failures == 0 else "%d failures" % failures))
	quit(1 if failures > 0 else 0)
