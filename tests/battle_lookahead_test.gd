extends SceneTree
## Looking ahead (BattleModel.clone() and advance()): a copy plays on exactly as the battle itself would, and
## leaves the battle untouched; advance(n) is the same as n ticks.
const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const GoldenBattles = preload("res://tests/golden/golden_battles.gd")
const DT := 1.0 / 30.0
var failures := 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

## A battle `seconds` in, played by AutoPlayers (with the scenario's resource boost).
func battle_at(scenario: Dictionary, seconds: float) -> BattleModel:
	var model := BattleModel.new()
	model.configure_deck(0, scenario.a, scenario.ta)
	model.configure_deck(1, scenario.b, scenario.tb)
	var players := [AutoPlayer.new(0, "weighted", int(scenario.seed), scenario.a), AutoPlayer.new(1, "weighted", int(scenario.seed) + 1, scenario.b)]
	var boost := float(scenario.get("boost", 0.0))
	for step in int(seconds / DT):
		for player in players:
			player.update(model, DT)
		for side in 2:
			model.resources[side] = minf(model.resource_capacity(side), float(model.resources[side]) + boost)
		model.tick(DT)
		model.drain_combat_events()
	return model

func events_text(events: Array) -> String:
	return JSON.stringify(events, "", true)

func _init() -> void:
	if not BattleModel.native_available():
		printerr("FAIL: the battle engine is not available")
		quit(1)
		return
	var checked := 0
	for scenario in GoldenBattles.scenarios():
		if not scenario.has("b"):
			continue
		for seconds in [20.0, 60.0]:
			var model := battle_at(scenario, seconds)
			if model.winner != -1:
				continue
			var name := "%s at %ds" % [scenario.name, seconds]
			var before := model.state_hash()
			var copy := model.clone()
			check(copy.state_hash() == before, name + ": a copy starts as the battle is")
			var ahead := model.clone()
			var ran := ahead.advance(DT, 150, true)
			check(model.state_hash() == before, name + ": playing a copy on leaves the battle as it was")
			check(copy.state_hash() == before, name + ": playing one copy on leaves another as it was")
			var events: Array = []
			var ticked := 0
			for step in 150:
				if copy.winner != -1:
					break
				copy.tick(DT)
				events.append_array(copy.drain_combat_events())
				ticked += 1
			check(ran == ticked, name + ": advance runs the ticks tick() would (%d, %d)" % [ran, ticked])
			check(ahead.state_hash() == copy.state_hash(), name + ": advance(150) ends where 150 ticks end")
			check(events_text(ahead.drain_combat_events()) == events_text(events), name + ": advance keeps the same combat events")
			check(ahead.battle_report == copy.battle_report, name + ": advance keeps the same battle report")
			# The battle itself, ticked on, ends where its copies did.
			for step in ticked:
				model.tick(DT)
				model.drain_combat_events()
			check(model.state_hash() == copy.state_hash(), name + ": the battle plays on as its copy did")
			# A copy made while GDScript holds unit dictionaries (the view, a test) is still separate.
			var held: Array = model.units
			var detached := model.clone()
			detached.advance(DT, 60)
			if not held.is_empty():
				var x := float(held[0].x)
				detached.advance(DT, 30)
				check(float(model.units[0].x) == x, name + ": a copy's units are not the battle's")
			check(detached.combat_events.is_empty(), name + ": advance drops combat events by default")
			checked += 1
	# advance stops when the battle is decided.
	var decided := battle_at(GoldenBattles.scenarios()[0], 5.0)
	decided.base_hp[1] = 1.0
	decided.invulnerable_bases[1] = false
	var played := decided.advance(DT, 30 * 600)
	check(decided.winner != -1 and played < 30 * 600, "advance stops once the battle is decided (%d ticks, winner %d)" % [played, decided.winner])
	check(decided.advance(DT, 10) == 0, "advance does nothing on a decided battle")
	check(checked >= 10, "enough battle positions were checked (%d)" % checked)
	print("battle_lookahead_test failures=%d (%d positions)" % [failures, checked])
	quit(1 if failures > 0 else 0)
