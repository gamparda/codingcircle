extends SceneTree
## The strategist (LookaheadAI) as a practice opponent: chosen on the practice screen, plays on the player's
## terms on a worker thread, and its moves are recorded so the replay plays the battle back exactly.

const BattleReplay = preload("res://scripts/BattleReplay.gd")
const LookaheadAI = preload("res://scripts/LookaheadAI.gd")
const DT := 1.0 / 30.0
var failures := 0

func _init() -> void:
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

func run() -> void:
	var main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.save_data.tutorial_completed = true
	main._build_ai_stage_screen(false)
	await process_frame
	var toggle := main.find_child("PracticeStrategist", true, false) as CheckButton
	check(toggle != null and not toggle.button_pressed, "the practice screen offers the strategist, off by default")
	if toggle != null:
		toggle.button_pressed = true
	check(main.practice.opponent == "strategist", "the toggle picks the strategist")
	main._start_local_ai_battle(4)
	await process_frame
	var ai = main.local_ai
	check(ai is LookaheadAI and ai.threaded and ai.act_delay == 6 and ai.use_stance, "the opponent is a threaded strategist that gives orders")
	var model: BattleModel = main.local_model
	check(model.base_max_hp[1] == model.base_max_hp[0] and model.campaign_levels[1] == model.campaign_levels[0], "it plays on the player's terms")
	var label := main.find_child("BattleModeLabel", true, false) as Label
	check(label != null and label.text.contains("전략가"), "the battle screen names it")
	check(main.local_recorder != null and main.local_recorder.replay.ai.is_empty(), "the battle is recorded without re-running the AI")
	# Play 60 seconds the way the solo loop does, the player buying now and then.
	var slowest := 0
	for tick in int(60.0 / DT):
		if tick % 150 == 0:
			main._purchase_unit(main.battle_preset.units[tick / 150 % main.battle_preset.units.size()])
		var started := Time.get_ticks_usec()
		ai.update(model, DT)
		slowest = maxi(slowest, Time.get_ticks_usec() - started)
		model.tick(DT)
		main.local_recorder.on_tick()
		if model.winner != -1:
			break
	ai.finish_thinking()
	if model.winner == -1:
		model.winner = 1 # the player gives up, as a surrender ends a battle
	check(ai.decisions > 50, "it kept deciding (%d decisions)" % ai.decisions)
	var replay: Dictionary = main.local_recorder.finish(model)
	var moves: Array = replay.get("commands", []).filter(func(entry): return int(entry.s) == 1)
	check(moves.size() >= 5, "its moves are in the replay (%d)" % moves.size())
	check(BattleReplay.valid(replay) and bool(BattleReplay.verify(replay).ok), "the replay plays the battle back exactly")
	print("strategist: %d decisions, %d moves, slowest frame %.1f ms" % [ai.decisions, moves.size(), slowest / 1000.0])
	main.practice.opponent = "server"
	main.queue_free()
	await process_frame
	print("strategist_opponent_test failures=%d" % failures)
	quit(1 if failures > 0 else 0)
