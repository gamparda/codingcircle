extends SceneTree
## Duels for measuring AIs: a tested player against an opponent on the golden corpus's matchups, each played
## from both sides and with several seeds. Prints one line per game and a RECORD line. tools/ai_duel.py runs it
## in parallel shards and sums the records.
##
##   godot --headless --path . -s tools/ai_duel.gd -- [options]
##     --player=lookahead|auto        the tested side (auto: AutoPlayer, the baseline)        [lookahead]
##     --opponent=auto|cycle|server|lookahead                                                  [auto]
##         auto/cycle: AutoPlayer with that policy; server: ServerAI at --stage (campaign bonuses included);
##         lookahead: LookaheadAI with its defaults (and any --opp.<setting>)
##     --stage=N                      ServerAI's stage                                         [5]
##     --ai.<setting>=V               a LookaheadAI setting for the tested player, e.g. --ai.horizon=10
##                                    (lists comma-separated: --ai.opponent_styles=weighted,cycle)
##     --opp.<setting>=V              the same for a lookahead opponent
##     --seeds=K  --first-seed=N (seeds N..N+K-1, default 0)  --max-seconds=S  --shard=I/N  --only=<scenario>
##     --pool=golden|random           the matchups: the golden corpus's, or --matchups=N random ones (4 units and
##                                    4 structures a side, drawn from every card with a fixed seed)   [golden]
##     --rule.<field>=V               sets a BattleModel field before the battle (a rule being tried out)
##     --mod.<key>=V                  sets a modifier for both sides (BattleModel.modifiers), e.g. --mod.bounty=0.25
##     --late-pressure=START,RAMP,MAX territory pressure off until START seconds, then rising to MAX a second over RAMP
##     --trace=30,60,90               also prints a TRACE line per game: who led (army and bank value, base health) at
##                                    those seconds, the side that pressed first, and each base's loss to pressure
## Games are numbered in a fixed order; --shard=I/N plays every Nth from I.

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const GoldenBattles = preload("res://tests/golden/golden_battles.gd")
const Lookahead = preload("res://scripts/LookaheadAI.gd")
const DT := 1.0 / 30.0

func arg(name: String, fallback: String) -> String:
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--%s=" % name):
			return value.substr(name.length() + 3)
	return fallback

## A LookaheadAI with every --<prefix>.<setting>=V applied.
func lookahead(side: int, deck: Array, seed_value: int, prefix: String):
	var ai = Lookahead.new(side, deck, seed_value)
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--%s." % prefix) and value.contains("="):
			var setting := value.substr(prefix.length() + 3).get_slice("=", 0)
			if not setting in ai:
				printerr("unknown setting: " + setting)
				quit(1)
			var text := value.get_slice("=", 1)
			match typeof(ai.get(setting)):
				TYPE_INT: ai.set(setting, int(text))
				TYPE_BOOL: ai.set(setting, text in ["1", "true", "yes"])
				TYPE_PACKED_FLOAT64_ARRAY: ai.set(setting, PackedFloat64Array(Array(text.split(",")).map(func(v): return float(v)))) # --ai.weights=0.1,0.2,...
				TYPE_STRING: ai.set(setting, text)
				TYPE_ARRAY: ai.set(setting, Array(text.split(","))) # --ai.opponent_styles=weighted,cycle
				TYPE_DICTIONARY: # --ai.unit_weights=shield:1.2,archer:0.8
					var values := {}
					for entry in text.split(",", false):
						values[entry.get_slice(":", 0)] = float(entry.get_slice(":", 1))
					ai.set(setting, values)
				_: ai.set(setting, float(text))
	return ai

## The matchups to play: the golden corpus's, or random decks (--pool=random --matchups=N).
func matchups() -> Array:
	if arg("pool", "golden") != "random":
		return GoldenBattles.scenarios()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261210
	var units: Array = BattleModel.UNIT_STATS.keys()
	var structures: Array = BattleModel.STRUCTURE_STATS.keys()
	var result: Array = []
	for index in int(arg("matchups", "40")):
		result.append({"name": "r%d" % index, "a": draw(rng, units), "b": draw(rng, units), "ta": draw(rng, structures), "tb": draw(rng, structures), "seed": 1000 + index * 7})
	return result

func draw(rng: RandomNumberGenerator, cards: Array) -> Array:
	var pool := cards.duplicate()
	var hand: Array = []
	for i in BattleModel.DECK_SIZE:
		hand.append(pool.pop_at(rng.randi_range(0, pool.size() - 1)))
	return hand

## Every --rule.<field>=V: a BattleModel field set before the battle; every --mod.<key>=V: a modifier for both.
func apply_rules(model: BattleModel) -> void:
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--mod.") and value.contains("="):
			for s in 2:
				var mods: Dictionary = model.modifiers[s].duplicate()
				mods[value.substr(6).get_slice("=", 0)] = float(value.get_slice("=", 1))
				model.configure_modifiers(s, mods)
		if value.begins_with("--rule.") and value.contains("="):
			var field := value.substr(7).get_slice("=", 0)
			if not field in model:
				printerr("unknown rule: " + field)
				quit(1)
				return
			var text := value.get_slice("=", 1)
			match typeof(model.get(field)):
				TYPE_BOOL: model.set(field, text in ["1", "true", "yes"])
				TYPE_INT: model.set(field, int(text))
				_: model.set(field, float(text))

## --late-pressure: the rate at `seconds`.
func late_pressure(setting: PackedStringArray, seconds: float) -> float:
	return float(setting[2]) * clampf((seconds - float(setting[0])) / maxf(0.001, float(setting[1])), 0.0, 1.0)

## What `side` has to fight with: its living units at their cost times the health left, and the bank.
func strength(model: BattleModel, side: int) -> float:
	var total := float(model.resources[side])
	for unit in model.units_view():
		if int(unit.side) == side and float(unit.hp) > 0.0 and BattleModel.UNIT_STATS.has(unit.kind):
			total += float(BattleModel.UNIT_STATS[unit.kind].cost) * clampf(float(unit.hp) / maxf(1.0, float(unit.max_hp)), 0.0, 1.0)
	return total

func player(kind: String, side: int, deck: Array, seed_value: int, prefix: String):
	match kind:
		"lookahead": return lookahead(side, deck, seed_value, prefix)
		"auto": return AutoPlayer.new(side, "weighted", seed_value, deck)
		"cycle": return AutoPlayer.new(side, "cycle", seed_value, deck)
		"server": return ServerAI.new(side, int(arg("stage", "5")))
	printerr("unknown player: " + kind)
	quit(1)
	return null

func _init() -> void:
	if not BattleModel.native_available():
		printerr("the battle engine is not available")
		quit(1)
		return
	var shard := arg("shard", "0/1").split("/")
	var shard_index := int(shard[0])
	var shard_count := maxi(1, int(shard[1]))
	var seeds := int(arg("seeds", "1"))
	var first_seed := int(arg("first-seed", "0"))
	var max_seconds := float(arg("max-seconds", "300"))
	var only := arg("only", "")
	var games: Array = []
	for scenario in matchups():
		if scenario.has("b") and (only.is_empty() or scenario.name == only):
			for seed_offset in seeds:
				for side in 2:
					games.append({"scenario": scenario, "side": side, "seed": int(scenario.seed) + (first_seed + seed_offset) * 1000})
	var late := arg("late-pressure", "").split(",", false)
	var marks := Array(arg("trace", "").split(",", false)).map(func(v): return int(v))
	var record := {"win": 0, "loss": 0, "draw": 0}
	var decision_usec := 0
	var decisions := 0
	for index in games.size():
		if index % shard_count != shard_index:
			continue
		var game: Dictionary = games[index]
		var scenario: Dictionary = game.scenario
		var side := int(game.side)
		var decks := [scenario.a, scenario.b]
		var tactics := [scenario.ta, scenario.tb]
		var model := BattleModel.new()
		for s in 2:
			model.configure_deck(s, decks[s], tactics[s])
		apply_rules(model)
		var tested = player(arg("player", "lookahead"), side, decks[side], int(game.seed), "ai")
		var opponent = player(arg("opponent", "auto"), 1 - side, decks[1 - side], int(game.seed) + 1, "opp")
		if tested == null or opponent == null:
			return
		var leads: Array = []
		var first_press := -1
		var first_press_at := 0.0
		var drained := [0.0, 0.0]
		for step in int(max_seconds / DT):
			if late.size() == 3:
				for s in 2: model.modifiers[s]["pressure"] = late_pressure(late, model.elapsed)
			if not marks.is_empty():
				if step % 6 == 0:
					var pressing := BattleModel.pressure_state(model.snapshot())
					var rate := float(model.modifier(0, "pressure", BattleModel.TERRITORY_PRESSURE * BattleModel.pressure_share(model.elapsed)))
					for s in 2:
						drained[s] += float(pressing.depth[1 - s]) * rate * DT * 6.0
						if first_press == -1 and float(pressing.depth[s]) > 0.0:
							first_press = s
							first_press_at = model.elapsed
				if step % 30 == 0 and (step / 30) in marks:
					leads.append("%d:%.1f/%.1f:%.1f/%.1f" % [step / 30, strength(model, 0), strength(model, 1), model.base_hp[0], model.base_hp[1]])
			tested.update(model, DT)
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
		var result := "draw" if winner == 2 else ("win" if winner == side else "loss")
		record[result] += 1
		var ms := 0.0
		if tested is Lookahead:
			decision_usec += tested.decision_usec_total
			decisions += tested.decisions
			ms = tested.decision_usec_total / 1000.0 / maxi(1, tested.decisions)
		print("GAME %d %s side=%d %s t=%.0f bases=%d/%d ms=%.1f" % [index, scenario.name, side, result, model.elapsed, roundi(model.base_hp[0]), roundi(model.base_hp[1]), ms])
		if not marks.is_empty():
			print("TRACE %d decided=%d winner=%d t=%.1f first=%d first_at=%.1f drained=%.1f/%.1f bases=%.1f/%.1f leads=%s" % [index, int(model.winner != -1), winner, model.elapsed, first_press, first_press_at, drained[0], drained[1], model.base_hp[0], model.base_hp[1], ",".join(leads)])
	print("RECORD win=%d loss=%d draw=%d decisions=%d decision_ms=%.3f" % [record.win, record.loss, record.draw, decisions, decision_usec / 1000.0])
	quit(0)
