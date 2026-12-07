extends SceneTree
## Positions and outcomes for learning LookaheadAI's evaluation (tools/ai_learn.py): plays the golden corpus's
## matchups (AutoPlayers of both policies, and LookaheadAI against them) and every 2 seconds writes the
## position's LookaheadAI.features() for side 0 with how the battle ended for side 0.
##
##   godot --headless --path . -s tools/ai_records.gd -- --seeds=K [--first-seed=N] [--shard=I/N]
## One "ROW <outcome> <elapsed> <features...>" line per position; outcome 1 (side 0 won), 0 (lost) or 0.5.
## Seeds start at --first-seed (default 100), clear of the seeds tools/ai_duel.gd plays (0-11), so duels test
## the learned evaluation on battles it never saw.

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const GoldenBattles = preload("res://tests/golden/golden_battles.gd")
const Lookahead = preload("res://scripts/LookaheadAI.gd")
const DT := 1.0 / 30.0
const PAIRINGS := [["auto", "auto"], ["auto", "cycle"], ["cycle", "auto"], ["lookahead", "auto"], ["auto", "lookahead"], ["lookahead", "cycle"]]

func arg(name: String, fallback: String) -> String:
	for value in OS.get_cmdline_user_args():
		if value.begins_with("--%s=" % name):
			return value.substr(name.length() + 3)
	return fallback

func player(kind: String, side: int, deck: Array, seed_value: int):
	match kind:
		"lookahead": return Lookahead.new(side, deck, seed_value)
		"cycle": return AutoPlayer.new(side, "cycle", seed_value, deck)
	return AutoPlayer.new(side, "weighted", seed_value, deck)

func _init() -> void:
	if not BattleModel.native_available():
		printerr("the battle engine is not available")
		quit(1)
		return
	var shard := arg("shard", "0/1").split("/")
	var shard_index := int(shard[0])
	var shard_count := maxi(1, int(shard[1]))
	var first_seed := int(arg("first-seed", "100"))
	var games: Array = []
	for seed_offset in int(arg("seeds", "1")):
		for scenario in GoldenBattles.scenarios():
			if scenario.has("b"):
				for pairing in PAIRINGS:
					games.append({"scenario": scenario, "pairing": pairing, "seed": int(scenario.seed) + (first_seed + seed_offset) * 1000})
	for index in games.size():
		if index % shard_count != shard_index:
			continue
		var game: Dictionary = games[index]
		var scenario: Dictionary = game.scenario
		var decks := [scenario.a, scenario.b]
		var tactics := [scenario.ta, scenario.tb]
		var model := BattleModel.new()
		for s in 2:
			model.configure_deck(s, decks[s], tactics[s])
		var players := [player(game.pairing[0], 0, decks[0], int(game.seed)), player(game.pairing[1], 1, decks[1], int(game.seed) + 1)]
		var rows: Array = []
		var next_record := 4.0
		for step in int(300.0 / DT):
			for p in players:
				p.update(model, DT)
			model.tick(DT)
			model.drain_combat_events()
			if model.winner != -1:
				break
			if model.elapsed >= next_record:
				next_record += 2.0
				rows.append([model.elapsed, Lookahead.features(model, 0)])
		var winner := model.winner
		if winner == -1:
			var left := [float(model.base_hp[0]) / float(model.base_max_hp[0]), float(model.base_hp[1]) / float(model.base_max_hp[1])]
			winner = 2 if is_equal_approx(left[0], left[1]) else (0 if left[0] > left[1] else 1)
		var outcome := "0.5" if winner == 2 else ("1" if winner == 0 else "0")
		var lines := PackedStringArray()
		for row in rows:
			var values := PackedStringArray()
			for v in row[1]:
				values.append("%.5f" % v)
			lines.append("ROW %s %.1f %s" % [outcome, row[0], " ".join(values)])
		print("\n".join(lines))
	print("DONE")
	quit(0)
