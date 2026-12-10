extends SceneTree
## LookaheadAI: weighing moves leaves the battle untouched, it decides on its schedule with legal moves only,
## and it plays whole battles.
const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const Lookahead = preload("res://scripts/LookaheadAI.gd")
const OpponentModel = preload("res://scripts/OpponentModel.gd")
const DT := 1.0 / 30.0
var failures := 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

func battle() -> BattleModel:
	var model := BattleModel.new()
	model.configure_deck(0, ["shield", "archer", "swordsman", "healer"], ["wall", "turret", "generator", "fireball"])
	model.configure_deck(1, ["berserker", "zombie", "archer", "paladin"], ["swamp", "frost", "generator", "wall"])
	return model

func _init() -> void:
	if not BattleModel.native_available():
		printerr("FAIL: the battle engine is not available")
		quit(1)
		return
	var model := battle()
	var ai = Lookahead.new(0, model.unit_decks[0], 7)
	var opponent := AutoPlayer.new(1, "weighted", 8, model.unit_decks[1])
	for step in int(20.0 / DT):
		opponent.update(model, DT)
		model.tick(DT)
		model.drain_combat_events()
	# Weighing every move plays copies only.
	var before := model.state_hash()
	var report := JSON.stringify(model.battle_report)
	var move: Dictionary = ai.choose(model)
	check(model.state_hash() == before and JSON.stringify(model.battle_report) == report, "choosing a move leaves the battle as it was")
	check(ai.last_scores.has("auto") and ai.last_scores.has("wait"), "AutoPlayer's move and saving up are always weighed: %s" % [ai.last_scores])
	check(ai.last_scores.has(Lookahead.describe(move)), "the move made is one that was weighed")
	check(ai.last_long_scores.has("auto") and ai.last_long_scores.size() <= ai.shortlist + 1 and ai.last_long_scores.has(Lookahead.describe(move)), "AutoPlayer's move and the best few were checked further ahead, and the move made is one of them: %s" % [ai.last_long_scores])
	var state: Dictionary = ai.base.tactics.tactical_state(model)
	for kind in model.unit_decks[0]:
		var affordable := float(model.resources[0]) >= model.unit_cost(0, String(kind)) and float(model.spawn_cooldowns[0].get(kind, 0.0)) <= 0.0
		var useful: bool = float(BattleModel.UNIT_STATS[kind].damage) > 0.0 or ai.base.tactics._unit_score(String(kind), state) > ai.useless_score
		check(ai.last_scores.has(String(kind)) == (affordable and useful), "%s is weighed exactly when it can be bought and is of use" % kind)
	# The longer check goes on from the first tries: the same scores as trying those moves afresh that far.
	var fresh_long = Lookahead.new(0, model.unit_decks[0], 7)
	fresh_long.long_styles = ["weighted"] # not the first tries' setting written the same way: tried afresh
	fresh_long.choose(model)
	check(fresh_long.last_long_scores == ai.last_long_scores, "going on from the first tries scores as trying afresh: %s against %s" % [ai.last_long_scores, fresh_long.last_long_scores])
	# A mage (kind "healer": it raises allies' attack speed, it heals no one) with no ally to buff is not tried.
	var lone := battle()
	lone.resources[0] = 150.0
	var healer_ai = Lookahead.new(0, lone.unit_decks[0], 7)
	healer_ai.choose(lone)
	check(not healer_ai.last_scores.has("healer") and healer_ai.last_scores.has("archer"), "with no allies a mage is not tried, an archer is: %s" % [healer_ai.last_scores.keys()])
	# Assuming several enemy styles: each blend picks one of the moves it weighed.
	for blend in ["mean", "min"]:
		var wary = Lookahead.new(0, model.unit_decks[0], 7)
		wary.opponent_styles = ["weighted", "cycle"]
		wary.opponent_blend = blend
		var wary_move: Dictionary = wary.choose(model)
		check(model.state_hash() == before and wary.last_scores.has(Lookahead.describe(wary_move)), "with two enemy styles (%s) a weighed move is chosen and the battle is untouched" % blend)
	# The enemy's units tell a ServerAI stage (its stat bonus) from a player without bonuses.
	for stage in [0, 5, 7]:
		var watched := battle()
		var enemy_player = ServerAI.new(1, stage) if stage > 0 else AutoPlayer.new(1, "weighted", 3, watched.unit_decks[1])
		var watcher := OpponentModel.new(0)
		for step in int(25.0 / DT):
			enemy_player.update(watched, DT)
			watched.tick(DT)
			watched.drain_combat_events()
			if step % 15 == 0:
				watcher.observe(watched)
		check(watcher.best() == ("server%d" % stage if stage > 0 else ""), "the enemy is told as %s: %s (units at %s)" % ["ServerAI stage %d" % stage if stage > 0 else "a player without bonuses", watcher.best(), watcher.stat_scale])
	# It decides every decide_every seconds, and only then.
	var fresh = Lookahead.new(0, model.unit_decks[0], 7)
	var copy := model.clone()
	fresh.update(copy, DT)
	check(fresh.decisions == 1, "the first update decides")
	for step in int(fresh.decide_every / DT) - 2:
		fresh.update(copy, DT)
	check(fresh.decisions == 1, "no decision before decide_every has passed")
	for step in 3:
		fresh.update(copy, DT)
	check(fresh.decisions == 2, "the next decision comes after decide_every")
	# A whole battle from either side: it spends, builds an army and the battle ends.
	for side in 2:
		var game := battle()
		var player = Lookahead.new(side, game.unit_decks[side], 11)
		player.horizon = 4.0
		var other := AutoPlayer.new(1 - side, "weighted", 12, game.unit_decks[1 - side])
		var fielded := 0
		for step in int(240.0 / DT):
			player.update(game, DT)
			other.update(game, DT)
			game.tick(DT)
			game.drain_combat_events()
			fielded = maxi(fielded, game.count_units(side, false))
			if game.winner != -1:
				break
		check(player.decisions >= 100, "side %d: it kept deciding (%d decisions)" % [side, player.decisions])
		check(fielded >= 4, "side %d: it fielded an army (at most %d units at once)" % [side, fielded])
		check(int(game.battle_report[side].resources_spent) > 300, "side %d: it spent its resources (%d)" % [side, int(game.battle_report[side].resources_spent)])
	print("lookahead_ai_test failures=%d" % failures)
	quit(1 if failures > 0 else 0)
