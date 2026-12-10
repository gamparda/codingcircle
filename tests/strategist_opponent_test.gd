extends SceneTree
## The strategist (LookaheadAI) as the solo opponent: practice's by default (a switch turns it off) and the
## campaign's. It plays on a worker thread; its decisions go into the replay, which plays them back exactly,
## and the server checks a sample of them by thinking them through again, so an edited decision is caught.

const BattleReplay = preload("res://scripts/BattleReplay.gd")
const LookaheadAI = preload("res://scripts/LookaheadAI.gd")
const TitleVerifier = preload("res://scripts/accounts/TitleVerifier.gd")
const DT := 1.0 / 30.0
var failures := 0

func _init() -> void:
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

## Plays `seconds` the way the solo loop does, the player buying now and then; the slowest AI update in usec.
func play(main, seconds: float) -> int:
	var model: BattleModel = main.local_model
	var slowest := 0
	for tick in int(seconds / DT):
		if tick % 150 == 0:
			main._purchase_unit(main.battle_preset.units[tick / 150 % main.battle_preset.units.size()])
		var started := Time.get_ticks_usec()
		main.local_ai.update(model, DT)
		slowest = maxi(slowest, Time.get_ticks_usec() - started)
		model.tick(DT)
		main.local_recorder.on_tick()
		if model.winner != -1:
			break
	main.local_ai.finish_thinking()
	return slowest

func verified(kind: String, replay: Dictionary, checks: int = -1) -> Dictionary:
	var job = TitleVerifier.create(kind, JSON.stringify(replay), "tester", 1)
	if checks >= 0 and job._state.has("player"):
		var ai = job._state.player.ai
		ai.check_at.clear()
		for index in mini(checks, replay.ai.moves.size()):
			ai.check_at[index] = true
	while not job.step(4000):
		await process_frame
	return job.result

func run() -> void:
	var main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.save_data.tutorial_completed = true
	main._build_ai_stage_screen(false)
	await process_frame
	var toggle := main.find_child("PracticeStrategist", true, false) as CheckButton
	check(toggle != null and toggle.button_pressed and main.practice.opponent == "strategist", "practice offers the strategist, on by default")

	# Practice.
	main._start_local_ai_battle(4)
	await process_frame
	var ai = main.local_ai
	check(ai is LookaheadAI and ai.threaded and ai.act_delay == 6 and ai.use_stance, "the opponent is a threaded strategist that gives orders")
	var model: BattleModel = main.local_model
	check(model.base_max_hp[1] == model.base_max_hp[0] and model.campaign_levels[1] == 3, "it plays on the player's terms")
	var label := main.find_child("BattleModeLabel", true, false) as Label
	check(label != null and label.text.contains("전략가"), "the battle screen names it")
	var slowest := play(main, 60.0)
	check(ai.decisions > 50, "it kept deciding (%d decisions)" % ai.decisions)
	if model.winner == -1:
		model.winner = 1 # the player gives up, as a surrender ends a battle
	var replay: Dictionary = JSON.parse_string(JSON.stringify(main.local_recorder.finish(model)))
	check(replay.ai.moves.size() == ai.decisions and replay.commands.all(func(entry): return int(entry.s) == 0), "its decisions are in the replay, not as commands")
	check(BattleReplay.valid(replay) and bool(BattleReplay.verify(replay).ok), "the replay plays the battle back exactly (after JSON)")
	check(int(replay.ai.get("v", 0)) == LookaheadAI.STRATEGIST_VERSION, "the replay names the strategist's version")
	var unknown: Dictionary = replay.duplicate(true)
	unknown.ai.v = LookaheadAI.STRATEGIST_VERSION + 1
	check(not BattleReplay.valid(unknown), "a version this game does not know is refused")
	var older := LookaheadAI.new(1, ["shield"], 5)
	older.as_strategist(1)
	var newer := LookaheadAI.new(1, ["shield"], 5)
	newer.as_strategist()
	check(older.hold_release == 0.0 and newer.hold_release > 0.0, "a version-1 replay plays back with version 1's settings")
	print("practice: %d decisions, slowest update %.1f ms" % [ai.decisions, slowest / 1000.0])

	# Switched off: the stage's own AI as before.
	main.practice.opponent = "server"
	main._start_local_ai_battle(4)
	check(main.local_ai is ServerAI, "the switch brings back the stage AI")
	main.practice.opponent = "strategist"

	# Campaign: a win is verified on the server, spot checks included; an edited decision is not.
	main.campaign_mode = true
	main._start_local_ai_battle(2)
	check(main.local_ai is LookaheadAI, "the campaign's opponent is the strategist")
	play(main, 600.0) # to a real end: the server takes only battles that ended at a base
	model = main.local_model
	check(model.winner in [0, 1], "the campaign battle ended at a base")
	replay = JSON.parse_string(JSON.stringify(main.local_recorder.finish(model)))
	check(String(replay.meta.mode) == "campaign" and replay.ai.has("strategist"), "the campaign battle is recorded with the strategist")
	var result: Dictionary = await verified("campaign", replay, 1000)
	check(bool(result.get("ok")) and bool(result.get("won")) == (model.winner == 0), "the server verifies the campaign battle with every decision checked: %s" % [result])
	var edited: Dictionary = replay.duplicate(true)
	var at := -1
	for index in edited.ai.moves.size():
		if String(edited.ai.moves[index].type) == "auto":
			at = index
			break
	if at >= 0:
		edited.ai.moves[at] = {"type": "wait"}
		var played := BattleReplay.Player.new(edited).run_to_end()
		edited.result.state_hash = played.state_hash
		edited.result.winner = played.winner
		edited.result.ticks = played.ticks
		var caught: Dictionary = await verified("campaign", edited, 1000)
		check(not bool(caught.get("ok")), "an edited decision is caught: %s at %d" % [caught, at])
	var plain: Dictionary = replay.duplicate(true)
	plain.ai = {"side": 1, "stage": 2}
	check(String((await verified("campaign", plain)).get("error")) == "mismatch", "a campaign battle against the old stage AI is not accepted")
	main.campaign_mode = false
	main.queue_free()
	await process_frame
	print("strategist_opponent_test failures=%d" % failures)
	quit(1 if failures > 0 else 0)
