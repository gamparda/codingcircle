extends SceneTree
## The hold/advance button, the H key and dragging the hold line's flag in a solo battle.

var failures := 0

func _init() -> void:
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

func push_mouse(main, point: Vector2, pressed: Variant) -> void:
	var window_point: Vector2 = root.get_final_transform() * point
	if pressed == null:
		var move := InputEventMouseMotion.new()
		move.position = window_point
		move.relative = Vector2(1, 0)
		move.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(move)
		return
	var button := InputEventMouseButton.new()
	button.position = window_point
	button.button_index = MOUSE_BUTTON_LEFT
	button.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	button.pressed = pressed
	root.push_input(button)

func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	root.push_input(event)

func run() -> void:
	var main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.save_data.tutorial_completed = true
	main._start_local_ai_battle()
	await process_frame
	var button := main.find_child("StanceButton", true, false) as Button
	check(button != null, "a solo battle has the hold button")
	if button == null:
		_finish(main)
		return
	check(not main.local_model.holding[0], "the army starts advancing")
	button.pressed.emit()
	await process_frame
	check(main.local_model.holding[0] and main.local_model.hold_lines[0] == BattleModel.hold_line(0), "the button orders a hold at the middle of the zone")
	check(button.text.contains("진격"), "while holding the button offers to advance")
	# Drag the flag from its foot toward the base.
	var view: Control = main.battle_view
	var lane_y: float = view.size.y * 0.72
	var start: Vector2 = view.get_global_rect().position + Vector2(view.world_to_screen_x(BattleModel.hold_line(0)), lane_y + 30.0)
	var target_x := BattleModel.BLUE_BUILD_MIN + 40.0
	var end: Vector2 = view.get_global_rect().position + Vector2(view.world_to_screen_x(target_x), lane_y + 30.0)
	push_mouse(main, start, true)
	push_mouse(main, end, null)
	push_mouse(main, end, false)
	await process_frame
	check(absf(float(main.local_model.hold_lines[0]) - target_x) < 3.0, "dragging the flag moves the hold line (%.1f, wanted %.1f)" % [float(main.local_model.hold_lines[0]), target_x])
	check(main.local_model.holding[0], "and keeps holding")
	key(KEY_H)
	await process_frame
	check(not main.local_model.holding[0], "H orders the advance")
	key(KEY_H)
	await process_frame
	check(main.local_model.holding[0] and absf(float(main.local_model.hold_lines[0]) - target_x) < 3.0, "H holds again at the dragged line")
	check(main.local_recorder == null or main.local_recorder.replay.commands.filter(func(entry): return String(entry.c) == "stance").size() == 4, "every order is recorded")
	_finish(main)

func _finish(main) -> void:
	main.queue_free()
	await process_frame
	print("stance_ui_test failures=%d" % failures)
	quit(1 if failures > 0 else 0)
