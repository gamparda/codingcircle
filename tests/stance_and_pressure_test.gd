extends SceneTree
## The hold/advance order (BattleModel.set_stance) with its draggable hold line, and territory pressure.

const BattleReplay = preload("res://scripts/BattleReplay.gd")
const GhostOpponent = preload("res://scripts/GhostOpponent.gd")
const Protocol = preload("res://scripts/NetworkProtocol.gd")
const WaveDirector = preload("res://scripts/run/WaveDirector.gd")
const DT := 1.0 / 30.0
var failures := 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

func _model() -> BattleModel:
	var model := BattleModel.new()
	model.configure_deck(0, ["shield", "swordsman", "archer", "healer"], ["wall", "swamp", "turret", "generator"])
	model.configure_deck(1, ["shield", "swordsman", "archer", "healer"], ["wall", "swamp", "turret", "generator"])
	return model

func _initialize() -> void:
	_test_order()
	_test_army_waits_at_line()
	_test_snapshot()
	_test_replay()
	_test_pressure()
	_test_endless()
	print("stance_and_pressure_test failures=%d" % failures)
	quit(1 if failures > 0 else 0)

func _test_order() -> void:
	var model := _model()
	check(not model.holding[0] and model.hold_lines[0] == BattleModel.hold_line(0), "armies start advancing with the line in the middle of their zone")
	check(model.set_stance(0, true, 99999.0), "holding is accepted")
	check(model.hold_lines[0] == BattleModel.BLUE_BUILD_MAX, "a line past the build zone is kept at its front edge")
	check(model.advance_limit[0] == BattleModel.BLUE_BUILD_MAX and model.formation[0], "holding stops the army at the line in formation")
	check(model.set_stance(1, true, -5.0) and model.hold_lines[1] == BattleModel.RED_BUILD_MIN, "red's line stays in red's zone")
	model.set_stance(0, false)
	check(not model.holding[0] and model.advance_limit[0] == BattleModel.FIELD_RIGHT and not model.formation[0], "advancing lifts the line")
	model.set_stance(0, true)
	check(model.hold_lines[0] == BattleModel.BLUE_BUILD_MAX, "holding again without a line goes back to the last one")
	check(not model.set_stance(2, true) and not model.set_stance(-1, false), "only sides 0 and 1 take orders")
	model.reset()
	check(not model.holding[0] and not model.holding[1] and model.hold_lines[0] == BattleModel.hold_line(0), "a rematch starts advancing again")
	model.winner = 1
	check(not model.set_stance(0, true), "no orders after the battle")

func _test_army_waits_at_line() -> void:
	var model := _model()
	model.resources[0] = 180.0
	model.spawn_unit(0, "swordsman")
	var line := BattleModel.BLUE_BUILD_MIN + 120.0
	model.set_stance(0, true, line)
	for i in int(20.0 / DT):
		model.tick(DT)
	var unit: Dictionary = model.units_view()[0]
	check(float(unit.x) <= line + 0.01, "a holding swordsman waits at its line (x=%.1f, line=%.1f)" % [float(unit.x), line])
	model.set_stance(0, false)
	for i in int(5.0 / DT):
		model.tick(DT)
	check(float(model.units_view()[0].x) > line + 20.0, "advancing, it marches on")

func _test_snapshot() -> void:
	var model := _model()
	check(not model.snapshot().has("stance"), "no stance in snapshots while both advance")
	model.set_stance(0, true, 300.0)
	var data := model.snapshot()
	check(data.has("stance") and bool(data.stance[0].hold) and float(data.stance[0].x) == 300.0 and not bool(data.stance[1].hold), "a snapshot shows each side's order and line")
	check(Protocol.is_valid_snapshot(Protocol.snapshot_for(data, 1)), "the opponent's view of it is a valid snapshot")
	var bad := data.duplicate(true)
	bad.stance[0].x = BattleModel.RED_BUILD_MAX
	check(not Protocol.is_valid_snapshot(bad), "a line outside its side's zone is rejected")
	bad = data.duplicate(true)
	bad.stance = [{"hold": true}]
	check(not Protocol.is_valid_snapshot(bad), "a malformed stance is rejected")

func _test_replay() -> void:
	var model := _model()
	var recorder := BattleReplay.Recorder.new(model, BattleReplay.DEFAULT_HZ, {}, {"mode": "quick"})
	var tick := 0
	while model.winner == -1 and tick < 30 * 150:
		if tick % 60 == 0 and model.spawn_unit(0, "swordsman"):
			recorder.on_spawn(0, "swordsman")
		if tick % 45 == 0 and model.spawn_unit(1, "archer"):
			recorder.on_spawn(1, "archer")
		if tick == 30 and model.set_stance(0, true, 260.0):
			recorder.on_stance(0, true, float(model.hold_lines[0]))
		if tick == 900 and model.set_stance(0, false):
			recorder.on_stance(0, false, float(model.hold_lines[0]))
		model.tick(DT)
		recorder.on_tick()
		tick += 1
	var replay := recorder.finish(model)
	check(replay.commands.any(func(entry): return String(entry.c) == "stance"), "orders are recorded")
	check(BattleReplay.valid(replay), "a replay with orders is valid")
	check(bool(BattleReplay.verify(replay).ok), "a replay with orders plays back the same battle")
	var broken := replay.duplicate(true)
	for entry in broken.commands:
		if String(entry.c) == "stance": entry.k = "retreat"
	check(not BattleReplay.valid(broken), "an unknown order is rejected")
	# A ghost replaying blue's orders from the red side mirrors the line into red's zone.
	var ghost_model := _model()
	var ghost := GhostOpponent.new(replay, 0, true)
	for i in 40:
		ghost.update(ghost_model, DT)
		ghost_model.tick(DT)
	check(bool(ghost_model.holding[1]) and absf(float(ghost_model.hold_lines[1]) - (BattleModel.WORLD_WIDTH - 260.0)) < 0.01, "a ghost's hold line is mirrored")

func _test_pressure() -> void:
	var model := _model()
	model.resources[0] = 180.0
	model.spawn_unit(0, "swordsman")
	var start := float(model.base_hp[1])
	var seconds := 0.0
	while float(model.units_view()[0].x) < (BattleModel.FIELD_LEFT + BattleModel.FIELD_RIGHT) * 0.5 - 5.0 and seconds < 60.0:
		model.tick(DT)
		seconds += DT
	check(float(model.base_hp[1]) == start, "no pressure before the middle")
	for i in int(1.0 / DT):
		model.tick(DT)
	check(float(BattleModel.pressure_state(model.snapshot()).depth[0]) > 0.0 and float(model.base_hp[1]) == start, "past the middle early on: no pressure yet")
	model.elapsed = BattleModel.PRESSURE_START + BattleModel.PRESSURE_RAMP * 0.5
	var early := float(model.base_hp[1])
	model.tick(DT)
	var half := (early - float(model.base_hp[1])) / DT
	var half_shown := float(BattleModel.pressure_state(model.snapshot()).drain[1])
	check(half > 0.0 and absf(half - half_shown) < 0.6, "pressure builds up after it starts (%.2f vs %.2f a second)" % [half, half_shown])
	check(BattleModel.pressure_share(BattleModel.PRESSURE_START) == 0.0 and is_equal_approx(BattleModel.pressure_share(BattleModel.PRESSURE_START + BattleModel.PRESSURE_RAMP * 0.5), 0.5) and BattleModel.pressure_share(999.0) == 1.0, "its share goes from 0 to 1")
	model.elapsed = BattleModel.PRESSURE_START + BattleModel.PRESSURE_RAMP
	for i in int(3.0 / DT):
		model.tick(DT)
	var lost := start - float(model.base_hp[1])
	# The battle screen's reading of it (BattleModel.pressure_state) agrees with what the engine does.
	var shown: Dictionary = BattleModel.pressure_state(model.snapshot())
	var before := float(model.base_hp[1])
	model.tick(DT)
	var drained := (before - float(model.base_hp[1])) / DT
	check(float(shown.drain[0]) == 0.0 and float(shown.depth[0]) > 0.0 and absf(float(shown.drain[1]) - drained) < 0.6, "the screen shows the drain the engine applies (%.2f vs %.2f a second)" % [float(shown.drain[1]), drained])
	check(float(BattleModel.pressure_state({"units": [{"side": 0, "x": 1200.0, "hp": 1.0}], "elapsed": 200.0, "shelter": [1.0, 0.0]}).drain[1]) == 0.0, "no pressure is shown in endless defense")
	check(lost > 0.0 and lost < BattleModel.TERRITORY_PRESSURE * 4.0, "past the middle the enemy base wears down, less than the full rate (lost %.2f)" % lost)
	var off := _model()
	off.configure_modifiers(0, {"pressure": 0.0})
	off.resources[0] = 180.0
	off.spawn_unit(0, "swordsman")
	off.elapsed = BattleModel.PRESSURE_START + BattleModel.PRESSURE_RAMP
	for i in int((seconds + 4.0) / DT):
		off.tick(DT)
	check(float(off.base_hp[1]) == start, "the pressure modifier at 0 turns it off")

func _test_endless() -> void:
	var model := BattleModel.new()
	model.configure_deck(0, ["shield", "swordsman", "archer", "healer"], ["wall", "swamp", "turret", "generator"])
	var director := WaveDirector.new(7)
	director.setup(model)
	check(not model.stance_allowed() and not model.set_stance(0, true), "endless defense takes no orders")
	var start := float(model.base_hp[0])
	for i in int(90.0 / DT):
		director.update(model, DT)
		model.tick(DT)
	check(not model.snapshot().has("stance"), "and shows none")
