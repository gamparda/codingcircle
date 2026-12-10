extends "res://scripts/AutoPlayer.gd"
## AutoPlayer with a learned choice of units: structures, spells and the early generator as AutoPlayer does
## them, but which unit to buy (or to buy nothing and save up) is the option scoring highest by
## `policy_weights`, fitted to LookaheadAI's own decisions (tools/ai_policy_records.gd, tools/ai_learn.py
## policy). It saves up for a unit it scores best but cannot afford yet. Meant for LookaheadAI's tries: a
## play-on policy closer to how LookaheadAI itself plays.
## (It did not make LookaheadAI's tries better than AutoPlayer: see LookaheadAI.play_on_as.)

## What options() measures (a unit's features are 0 for "nothing", and the other way round):
##   score      ServerAI's tactics score for the unit now, per 100
##   ready      1 when it can be bought now (resources and card cooldown)
##   short      resources still missing for it, per 100
##   cost       its cost, per 100
##   count      how many we have on the field, per 5
##   attacker   1 when it attacks
##   nothing    1 for buying nothing
##   bank       resources in hand as a share of the most we can hold (nothing only)
##   danger     1 when an enemy is near our base (nothing only)
##   army       our units on the field, per 10 (nothing only)
const FEATURES := ["score", "ready", "short", "cost", "count", "attacker", "nothing", "bank", "danger", "army"]
## Fitted to 61k decisions of LookaheadAI against AutoPlayers (seeds 100-103).
const DEFAULT_WEIGHTS := [-0.0310, 2.0139, -4.3310, 6.2430, 0.9254, 1.1666, 5.2412, 5.7847, -0.6483, 0.9787]

var policy_weights := PackedFloat64Array(DEFAULT_WEIGHTS)

func update(model: BattleModel, delta: float) -> void:
	if policy_weights.size() != FEATURES.size():
		super.update(model, delta)
		return
	timer -= delta
	build_timer -= delta
	if timer > 0.0:
		return
	timer = rng.randf_range(0.35, 0.65)
	var state := tactics.tactical_state(model)
	if build_timer <= 0.0:
		build_timer = 3.0
		tactics._try_place_structure(model)
	if tactics.try_cast_spell(model):
		return
	if model.elapsed > 8.0 and model.elapsed < 100.0 and state.own >= 2 and not state.danger and model.structure_decks[side].has("generator") and model._owned_structure_count(side, "generator") == 0:
		var x := BattleModel.BLUE_BUILD_MIN + 35.0 if side == 0 else BattleModel.RED_BUILD_MAX - 35.0
		var error := model.structure_placement_error(side, "generator", x)
		if error.is_empty() or error == "자원이 부족합니다.":
			model.place_structure(side, "generator", x)
			return
	if state.own >= 32:
		return
	var best := ""
	var best_score := -INF
	for option in options(model, side, tactics, state):
		var value := 0.0
		for i in FEATURES.size():
			value += policy_weights[i] * float(option[i + 1])
		if value > best_score:
			best_score = value
			best = String(option[0])
	if best != "" and model.spawn_unit(side, best):
		cursor += 1

## [kind, features...] for every unit in the deck that we could ever afford, and ["", features...] for buying nothing.
static func options(model: BattleModel, for_side: int, tactics: ServerAI, state = null) -> Array:
	if state == null:
		state = tactics.tactical_state(model)
	var resources := float(model.resources[for_side])
	var result: Array = []
	for kind in model.unit_decks[for_side]:
		var cost := model.unit_cost(for_side, String(kind))
		if cost > model.resource_capacity(for_side):
			continue # never affordable: not worth saving for
		var ready := resources >= cost and float(model.spawn_cooldowns[for_side].get(kind, 0.0)) <= 0.0
		result.append([String(kind), tactics._unit_score(String(kind), state) / 100.0, 1.0 if ready else 0.0,
			maxf(0.0, cost - resources) / 100.0, cost / 100.0, float(state.counts.get(kind, 0)) / 5.0,
			1.0 if float(BattleModel.UNIT_STATS[kind].damage) > 0.0 else 0.0, 0.0, 0.0, 0.0, 0.0])
	result.append(["", 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, resources / maxf(1.0, model.resource_capacity(for_side)),
		1.0 if state.danger else 0.0, float(state.own) / 10.0])
	return result
