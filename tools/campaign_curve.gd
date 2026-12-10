extends SceneTree
## How hard each campaign stage is: a stand-in player (AutoPlayer, "weighted", with the growth a player has
## on reaching the stage) against the stage's opponent, over random player decks. Prints one RESULT line.
##
##   godot --headless --path . -s tools/campaign_curve.gd -- --stage=N [options]
##     --opponent=server|strategist   ServerAI with its stage bonuses, or the strategist (LookaheadAI)   [strategist]
##     --decks=K --seeds=S            K random player decks, each with S seeds                  [20, 2]
##     --resources=R --base=H         the opponent's starting resources and base health (strategist only; default:
##                                    the player's)
##     --strength=F                   the strategist's units' health and damage times F
##     --strat.<setting>=V            a LookaheadAI setting, as in tools/ai_duel.gd
##     --max-seconds=S                undecided after S: the side with more of its base left takes it   [300]

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const Lookahead = preload("res://scripts/LookaheadAI.gd")
const DT := 1.0 / 30.0

func arg(name: String, fallback: String) -> String:
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--%s=" % name):
			return value.substr(name.length() + 3)
	return fallback

func draw(rng: RandomNumberGenerator, cards: Array) -> Array:
	var pool := cards.duplicate()
	var hand: Array = []
	for i in BattleModel.DECK_SIZE:
		hand.append(pool.pop_at(rng.randi_range(0, pool.size() - 1)))
	return hand

func strategist(deck: Array, seed_value: int):
	var ai = Lookahead.new(1, deck, seed_value)
	ai.as_strategist()
	ai.threaded = false
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--strat.") and value.contains("="):
			var setting := value.substr(8).get_slice("=", 0)
			var text := value.get_slice("=", 1)
			match typeof(ai.get(setting)):
				TYPE_INT: ai.set(setting, int(text))
				TYPE_BOOL: ai.set(setting, text in ["1", "true", "yes"])
				_: ai.set(setting, float(text))
	return ai

func _init() -> void:
	var stage := int(arg("stage", "1"))
	var kind := arg("opponent", "strategist")
	var max_seconds := float(arg("max-seconds", "300"))
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261211
	var units: Array = BattleModel.UNIT_STATS.keys()
	var structures: Array = BattleModel.STRUCTURE_STATS.keys()
	var record := {"win": 0, "loss": 0, "draw": 0}
	var seconds := 0.0
	var base_left := 0.0
	var won_times: Array = []
	var won_bases: Array = []
	for deck_index in int(arg("decks", "20")):
		var deck := draw(rng, units)
		var tactics := draw(rng, structures)
		for seed_index in int(arg("seeds", "2")):
			var seed_value := 7000 + deck_index * 31 + seed_index * 1009
			var model := BattleModel.new()
			model.configure_campaign_growth(0, stage - 1)
			model.configure_deck(0, deck, tactics)
			var ai_units := ServerAI.stage_unit_deck(stage)
			model.configure_deck(1, ai_units, ServerAI.stage_structure_deck(stage))
			var opponent
			if kind == "server":
				model.resources[1] = minf(BattleModel.MAX_RESOURCE, 35.0 + float(stage) * 10.0)
				model.configure_base_health(1, 300.0 + float(stage) * 20.0)
				opponent = ServerAI.new(1, stage)
			else:
				Lookahead.prepare_side(model, 1, stage, arg("strength", "") == "")
				if arg("resources", "") != "":
					model.resources[1] = float(arg("resources", "0"))
				if arg("strength", "") != "":
					model.modifiers[1]["hp:all"] = float(arg("strength", "1"))
					model.modifiers[1]["damage:all"] = float(arg("strength", "1"))
				if arg("base", "") != "":
					model.configure_base_health(1, float(arg("base", "0")))
				opponent = strategist(ai_units, seed_value)
			var player := AutoPlayer.new(0, "weighted", seed_value + 1, deck)
			for step in int(max_seconds / DT):
				player.update(model, DT)
				opponent.update(model, DT)
				model.tick(DT)
				model.drain_combat_events()
				if model.winner != -1:
					break
			var winner := model.winner
			if winner == -1:
				var left := [float(model.base_hp[0]) / float(model.base_max_hp[0]), float(model.base_hp[1]) / float(model.base_max_hp[1])]
				winner = 2 if is_equal_approx(left[0], left[1]) else (0 if left[0] > left[1] else 1)
			record["draw" if winner == 2 else ("win" if winner == 0 else "loss")] += 1
			seconds += model.elapsed
			base_left += float(model.base_hp[0]) / float(model.base_max_hp[0]) if winner == 0 else 0.0
			if winner == 0:
				won_times.append(model.elapsed)
				won_bases.append(float(model.base_hp[0]))
	var games: int = record.win + record.loss + record.draw
	won_times.sort()
	won_bases.sort()
	# Win times and base health left in won games, for the campaign's star targets.
	print("WINS stage=%d times=%s bases=%s" % [stage, ",".join(won_times.map(func(t): return "%.0f" % t)), ",".join(won_bases.map(func(b): return "%.0f" % b))])
	print("RESULT stage=%d opponent=%s win=%d loss=%d draw=%d rate=%.3f seconds=%.0f won_base=%.2f" % [stage, kind, record.win, record.loss, record.draw, (record.win + 0.5 * record.draw) / maxf(1.0, games), seconds / maxf(1.0, games), base_left / maxf(1.0, record.win)])
	quit(0)
