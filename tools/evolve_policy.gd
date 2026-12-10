extends SceneTree
## One fitness test for tools/evolve_policy.py: AutoPlayer ("weighted") with given unit weights against the plain
## AutoPlayer (its seeded random weights), on random decks, each pair played from both sides. Prints a RESULT line.
##
##   godot --headless --path . -s tools/evolve_policy.gd -- --weights=shield:1.2,archer:0.8,... [options]
##     --weights=...        unit kind:weight (a kind left out weighs 1); empty: 1 for every kind
##     --pairs=N            random deck pairs (each played twice, sides swapped)          [40]
##     --first=S            the first pair's seed (the same seeds give the same decks)  [1]
##     --opponent-weights=  the same for the opponent instead of its random weights
##     --max-seconds=S      undecided after S: the side with more of its base left takes it   [240]

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const STEP := 0.1 # players act every STEP; the battle ticks at 1/30 s in between

func arg(name: String, fallback: String) -> String:
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--%s=" % name):
			return value.substr(name.length() + 3)
	return fallback

func parse_weights(text: String) -> Dictionary:
	var result := {}
	for entry in text.split(",", false):
		result[entry.get_slice(":", 0)] = float(entry.get_slice(":", 1))
	return result

func draw(rng: RandomNumberGenerator, cards: Array) -> Array:
	var pool := cards.duplicate()
	var hand: Array = []
	for i in BattleModel.DECK_SIZE:
		hand.append(pool.pop_at(rng.randi_range(0, pool.size() - 1)))
	return hand

func player(side: int, deck: Array, seed_value: int, weights: Variant):
	var auto := AutoPlayer.new(side, "weighted", seed_value, deck)
	if weights is Dictionary:
		for kind in auto.weights:
			auto.weights[kind] = float(weights.get(kind, 1.0))
	if ClassDB.class_exists("NativeAutoPlayer"):
		var native = ClassDB.instantiate("NativeAutoPlayer")
		native.copy_from(auto)
		return native
	return auto

func _init() -> void:
	var weights := parse_weights(arg("weights", ""))
	var opponent_text := arg("opponent-weights", "")
	var opponent_weights: Variant = parse_weights(opponent_text) if opponent_text != "" else null
	var pairs := int(arg("pairs", "40"))
	var first := int(arg("first", "1"))
	var max_seconds := float(arg("max-seconds", "240"))
	var units: Array = BattleModel.UNIT_STATS.keys()
	var structures: Array = BattleModel.STRUCTURE_STATS.keys()
	var record := {"win": 0, "loss": 0, "draw": 0}
	var started := Time.get_ticks_msec()
	for pair in range(first, first + pairs):
		var rng := RandomNumberGenerator.new()
		rng.seed = 900001 + pair * 7919
		var decks := [[draw(rng, units), draw(rng, structures)], [draw(rng, units), draw(rng, structures)]]
		for tested_side in 2:
			var model := BattleModel.new()
			for side in 2:
				# The decks stay with the sides; the tested player takes either one.
				model.configure_deck(side, decks[side][0], decks[side][1])
			var players := [null, null]
			players[tested_side] = player(tested_side, decks[tested_side][0], pair * 31 + 1, weights)
			players[1 - tested_side] = player(1 - tested_side, decks[1 - tested_side][0], pair * 31 + 2, opponent_weights)
			var ticks := roundi(STEP * 30.0)
			for step in int(max_seconds / STEP):
				if model.advance(1.0 / 30.0, ticks) < ticks or model.winner != -1:
					break
				for one in players:
					one.update(model, STEP)
			var winner := model.winner
			if winner == -1:
				var left := [float(model.base_hp[0]) / float(model.base_max_hp[0]), float(model.base_hp[1]) / float(model.base_max_hp[1])]
				winner = 2 if is_equal_approx(left[0], left[1]) else (0 if left[0] > left[1] else 1)
			record["draw" if winner == 2 else ("win" if winner == tested_side else "loss")] += 1
	var games: int = record.win + record.loss + record.draw
	print("RESULT score=%.4f win=%d loss=%d draw=%d games=%d ms=%d" % [(record.win + 0.5 * record.draw) / maxf(1.0, games), record.win, record.loss, record.draw, games, Time.get_ticks_msec() - started])
	quit()
