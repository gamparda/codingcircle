extends SceneTree
## Decisions for learning a play-on policy from LookaheadAI (tools/ai_learn.py policy): LookaheadAI plays the
## golden corpus's matchups against AutoPlayers, and at each of its decisions this writes what it chose and
## LearnedPlayer.options() for that moment (every unit in its deck, with its features, and "nothing").
##
##   godot --headless --path . -s tools/ai_policy_records.gd -- --seeds=K [--first-seed=N] [--shard=I/N]
##       [--play-on-as=learned]   LookaheadAI playing on as the learned policy in its tries (a second round of
##                                learning from the AI that uses the first round's policy)
## One "DEC <json>" line per decision: {"chosen": kind or "", "options": [[kind, features...], ...]}. A move
## that built a structure is left out (the policy leaves structures to AutoPlayer's own rules).

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const GoldenBattles = preload("res://tests/golden/golden_battles.gd")
const Lookahead = preload("res://scripts/LookaheadAI.gd")
const LearnedPlayer = preload("res://scripts/LearnedPlayer.gd")
const DT := 1.0 / 30.0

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
	var first_seed := int(arg("first-seed", "100"))
	var games: Array = []
	for seed_offset in int(arg("seeds", "1")):
		for scenario in GoldenBattles.scenarios():
			if scenario.has("b"):
				for side in 2:
					for policy in ["weighted", "cycle"]:
						games.append({"scenario": scenario, "side": side, "policy": policy, "seed": int(scenario.seed) + (first_seed + seed_offset) * 1000})
	for index in games.size():
		if index % shard_count != shard_index:
			continue
		var game: Dictionary = games[index]
		var scenario: Dictionary = game.scenario
		var side := int(game.side)
		var decks := [scenario.a, scenario.b]
		var model := BattleModel.new()
		for s in 2:
			model.configure_deck(s, decks[s], [scenario.ta, scenario.tb][s])
		var ai = Lookahead.new(side, decks[side], int(game.seed))
		ai.play_on_as = arg("play-on-as", "")
		var other := AutoPlayer.new(1 - side, String(game.policy), int(game.seed) + 1, decks[1 - side])
		var lines := PackedStringArray()
		for step in int(300.0 / DT):
			var deciding: bool = ai.timer - DT <= 0.0
			var options: Array = LearnedPlayer.options(model, side, ai.base.tactics) if deciding else []
			var structures_before := model.structures.size()
			var bought_before := bought(model, side)
			ai.update(model, DT)
			if deciding:
				var chosen := ""
				var now := bought(model, side)
				for kind in now:
					if int(now[kind]) > int(bought_before.get(kind, 0)):
						chosen = String(kind)
				var label := Lookahead.describe(ai.last_move)
				if label.begins_with("save:"):
					chosen = label.substr(5)
				if model.structures.size() == structures_before:
					lines.append("DEC " + JSON.stringify({"chosen": chosen, "options": options}))
			other.update(model, DT)
			model.tick(DT)
			model.drain_combat_events()
			if model.winner != -1:
				break
		print("\n".join(lines))
	print("DONE")
	quit(0)

func bought(model: BattleModel, side: int) -> Dictionary:
	var counts := {}
	var units: Dictionary = model.battle_report[side].units
	for kind in units:
		counts[kind] = int(units[kind].get("purchased", 0))
	return counts
