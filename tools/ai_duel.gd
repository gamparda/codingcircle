extends SceneTree
## Duels: LookaheadAI against AutoPlayer (the rule-abiding player ServerAI's tactics drive) on the golden
## corpus's matchups, each played from both sides. Prints each game and the look-ahead AI's record.
##
##   godot --headless --path . -s tools/ai_duel.gd -- [--shard=I/N] [--seeds=K] [--horizon=S] [--every=S]
##                                                    [--base-weight=W] [--bank-weight=W] [--max-seconds=S]
##                                                    [--baseline=1] [--margin=M]
## Games run in order and --shard=I/N plays every Nth one from I, so N processes can share the work.

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const GoldenBattles = preload("res://tests/golden/golden_battles.gd")
const DT := 1.0 / 30.0
const Lookahead = preload("res://scripts/LookaheadAI.gd")

func arg(name: String, fallback: String) -> String:
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--%s=" % name):
			return value.substr(name.length() + 3)
	return fallback

func _init() -> void:
	if not BattleModel.native_available():
		printerr("the battle engine is not available")
		quit(1)
		return
	var shard := arg("shard", "0/1").split("/")
	var shard_index := int(shard[0])
	var shard_count := maxi(1, int(shard[1]))
	var seeds := int(arg("seeds", "1"))
	var max_seconds := float(arg("max-seconds", "300"))
	var games: Array = []
	for scenario in GoldenBattles.scenarios():
		if scenario.has("b"):
			for seed_offset in seeds:
				for ai_side in 2:
					games.append({"scenario": scenario, "ai_side": ai_side, "seed": int(scenario.seed) + seed_offset * 1000})
	var record := {"win": 0, "loss": 0, "draw": 0}
	var decision_usec := 0
	var decisions := 0
	var worst := 0
	for index in games.size():
		if index % shard_count != shard_index:
			continue
		var game: Dictionary = games[index]
		var scenario: Dictionary = game.scenario
		var ai_side := int(game.ai_side)
		var decks := [scenario.a, scenario.b]
		var tactics := [scenario.ta, scenario.tb]
		var model := BattleModel.new()
		for s in 2:
			model.configure_deck(s, decks[s], tactics[s])
		var ai = Lookahead.new(ai_side, decks[ai_side], int(game.seed))
		# --baseline: the tested side is an AutoPlayer too (what the look-ahead AI's record is measured against).
		var stand_in = AutoPlayer.new(ai_side, "weighted", int(game.seed) + 2, decks[ai_side]) if arg("baseline", "") == "1" else null
		ai.horizon = float(arg("horizon", str(ai.horizon)))
		ai.decide_every = float(arg("every", str(ai.decide_every)))
		ai.base_weight = float(arg("base-weight", str(ai.base_weight)))
		ai.bank_weight = float(arg("bank-weight", str(ai.bank_weight)))
		ai.margin = float(arg("margin", str(ai.margin)))
		var opponent := AutoPlayer.new(1 - ai_side, "weighted", int(game.seed) + 1, decks[1 - ai_side])
		var started := Time.get_ticks_msec()
		for step in int(max_seconds / DT):
			if stand_in != null:
				stand_in.update(model, DT)
			else:
				ai.update(model, DT)
			opponent.update(model, DT)
			model.tick(DT)
			model.drain_combat_events()
			if model.winner != -1:
				break
		var winner := model.winner
		if winner == -1:
			# Undecided: the side with more of its base left takes it.
			var left := [float(model.base_hp[0]) / float(model.base_max_hp[0]), float(model.base_hp[1]) / float(model.base_max_hp[1])]
			winner = 2 if is_equal_approx(left[0], left[1]) else (0 if left[0] > left[1] else 1)
		var result := "draw" if winner == 2 else ("win" if winner == ai_side else "loss")
		record[result] += 1
		decision_usec += ai.decision_usec_total
		decisions += ai.decisions
		worst = maxi(worst, ai.last_decision_usec)
		print("game %d %s ai_side=%d %s t=%.0fs bases=%d/%d (%.1fs, %.1f ms/decision)" % [index, scenario.name, ai_side, result, model.elapsed,
			roundi(model.base_hp[0]), roundi(model.base_hp[1]), (Time.get_ticks_msec() - started) / 1000.0, ai.decision_usec_total / 1000.0 / maxi(1, ai.decisions)])
	print("RECORD win=%d loss=%d draw=%d decisions=%d avg_ms=%.2f" % [record.win, record.loss, record.draw, decisions, decision_usec / 1000.0 / maxi(1, decisions)])
	quit(0)
