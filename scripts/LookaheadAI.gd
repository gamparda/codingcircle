class_name LookaheadAI
extends RefCounted
## An AI that reads ahead: at each decision it tries the moves it could make now (what AutoPlayer would do, a
## unit, a structure at a few spots, a spell, or saving up) on copies of the battle (BattleModel.clone()), plays
## each copy a few seconds on with both sides following AutoPlayer, and makes the move whose copy ends best for it
## (evaluate()). AutoPlayer's own move is the default: another is made only when it ends clearly better, so the
## AI plays at least as AutoPlayer does and improves on it where reading ahead shows a better move.
## It plays by the rules: no stage bonuses (unlike ServerAI's campaign opponents).

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const DT := 1.0 / 30.0

## Seconds between decisions, how far each try is played on, and how often the sides act while it is.
## (tools/ai_duel.gd, 240 games against AutoPlayer: 5 s ahead was too short to see a move pay off; 8 s won
## 120-68 with 52 draws, where always making AutoPlayer's move went 95-95; 10 s did no better than 8.)
var decide_every := 0.5
var horizon := 8.0
var policy_step := 0.5
## Base health is worth this much resource per point when weighing positions (a unit's worth is its cost).
var base_weight := 2.0
## Resources in hand count this much per point. At full value: worth any less, every purchase looks like a
## gain in itself, and the AI buys walls and units it has no use for.
var bank_weight := 1.0
## How much better than AutoPlayer's move another move must end to be made instead.
var margin := 5.0
## Ground gained: each unit adds its worth times how far it has come across the field (0 at its own base, 1 at
## the enemy's), times this. Off: meant to break stalemates, it did not (0.3 and 0.6 left draws as they were and
## lost a little; 1.2 pushed into losses), and most draws come from matchups AutoPlayer draws against itself.
var pressure_weight := 0.0
## A unit that does not attack is not tried when its ServerAI tactics score is this or less (AutoPlayer skips
## such mages too).
var useless_score := 8.0
## How the enemy is assumed to play on in each try: AutoPlayer policies ("weighted", "cycle"); with more than
## one, each move is tried against each and scored by `opponent_blend` of the results ("mean" or "min", the
## latter judging every move by the reply that hurts it most). Two styles ("weighted", "cycle", mean) scored a
## little better (0.629 against 0.617 vs AutoPlayer) but within noise over 240 games, for twice the time.
var opponent_styles: Array = ["weighted"]
var opponent_blend := "mean"

var side: int
var deck: Array
var seed_value: int
var timer := 0.0
## The AutoPlayer whose moves are the default (its build timer runs with the battle).
var base: AutoPlayer
## For tools and tests: what the last decision weighed (move -> score), and its time in microseconds.
var last_scores := {}
var last_decision_usec := 0
var decisions := 0
var decision_usec_total := 0

func _init(ai_side: int, unit_deck: Array, ai_seed: int = 1) -> void:
	side = ai_side
	deck = unit_deck.duplicate()
	seed_value = ai_seed
	base = AutoPlayer.new(side, "weighted", seed_value, deck)

func update(model: BattleModel, delta: float) -> void:
	if model.winner != -1:
		return
	base.build_timer -= delta
	timer -= delta
	if timer > 0.0:
		return
	timer = decide_every
	var started := Time.get_ticks_usec()
	var move := choose(model)
	last_decision_usec = Time.get_ticks_usec() - started
	decisions += 1
	decision_usec_total += last_decision_usec
	apply(model, move, base)

## The move to make now: {"type": "auto"} (AutoPlayer's), {"type": "wait"}, or {"type": "unit"|"structure",
## "kind": .., "x": ..}.
func choose(model: BattleModel) -> Dictionary:
	last_scores = {}
	var best := {"type": "auto"}
	var best_score := -INF
	for move in candidates(model):
		var score := try_move(model, move)
		last_scores[describe(move)] = score
		if move.type == "auto":
			best_score = score + margin
		elif score > best_score:
			best_score = score
			best = move
	return best

## Every move legal now, each structure at a few useful spots; AutoPlayer's move first.
func candidates(model: BattleModel) -> Array:
	var moves: Array = [{"type": "auto"}, {"type": "wait"}]
	var state := base.tactics.tactical_state(model)
	for kind in model.unit_decks[side]:
		var cost := model.unit_cost(side, String(kind))
		if float(model.resources[side]) >= cost and float(model.spawn_cooldowns[side].get(kind, 0.0)) <= 0.0:
			# A unit that does not attack is tried only when ServerAI's tactics see a use for it now (the mage,
			# kind "healer", which only raises allies' attack speed, up to a few stacks each, when allies still
			# need them): cheap and safe at the back, a mage always looks like value a few seconds on, and the AI
			# fielded dozens of them, with no more fighting power than a few. (Attacking units are always tried: the tactics' low scores for
			# a third bomber or a fourth necromancer are guesses reading ahead does better.)
			if float(BattleModel.UNIT_STATS[kind].damage) > 0.0 or base.tactics._unit_score(String(kind), state) > useless_score:
				moves.append({"type": "unit", "kind": String(kind)})
	for kind in model.structure_decks[side]:
		for x in spots(model, String(kind)):
			if model.structure_placement_error(side, String(kind), x).is_empty():
				moves.append({"type": "structure", "kind": String(kind), "x": x})
	return moves

## Where `kind` could go: spells where ServerAI would aim them; the generator at the back; other structures
## just ahead of our front line and in front of the nearest enemy.
func spots(model: BattleModel, kind: String) -> Array:
	if BattleModel.is_spell(kind):
		var x := ServerAI.spell_target(model, side, kind)
		return [] if is_nan(x) else [x]
	var zone := BattleModel.tactic_zone(side, kind)
	var low := float(zone[0])
	var high := float(zone[1])
	if kind == "generator":
		return [low + 35.0 if side == 0 else high - 35.0]
	var forward := 1.0 if side == 0 else -1.0
	var base_x := BattleModel.FIELD_LEFT if side == 0 else BattleModel.FIELD_RIGHT
	var nearest_enemy := NAN
	var front := NAN
	for unit in model.units_view():
		if float(unit.hp) <= 0.0:
			continue
		var x := float(unit.x)
		if int(unit.side) == side:
			if is_nan(front) or forward * x > forward * front:
				front = x
		elif is_nan(nearest_enemy) or absf(x - base_x) < absf(nearest_enemy - base_x):
			nearest_enemy = x
	var result: Array = []
	if not is_nan(nearest_enemy):
		result.append(clampf(nearest_enemy - forward * (110.0 if kind == "turret" else 30.0), low, high))
	if not is_nan(front):
		result.append(clampf(front + forward * 20.0, low, high))
	if result.is_empty():
		result.append(clampf(high - 40.0 if side == 0 else low + 40.0, low, high))
	return result

## Makes `move` for this side; "auto" lets `player` (an AutoPlayer for this side) move now.
func apply(model: BattleModel, move: Dictionary, player: AutoPlayer) -> bool:
	match String(move.type):
		"unit":
			return model.spawn_unit(side, String(move.kind))
		"structure":
			return model.place_structure(side, String(move.kind), float(move.x))
		"auto":
			player.timer = 0.0
			player.update(model, 0.0)
	return true

## A copy of `player` in its current state (same seed, so the same card weights and order).
func copy_player(player: AutoPlayer) -> AutoPlayer:
	var copy := AutoPlayer.new(player.side, player.policy, seed_value, deck)
	copy.rng.state = player.rng.state
	copy.timer = player.timer
	copy.build_timer = player.build_timer
	copy.cursor = player.cursor
	return copy

## How good `move` turns out: tried against each of opponent_styles, blended (opponent_blend).
func try_move(model: BattleModel, move: Dictionary) -> float:
	var scores: Array = []
	for style in opponent_styles:
		scores.append(try_against(model, move, String(style)))
	if opponent_blend == "min":
		return scores.min()
	var total := 0.0
	for score in scores:
		total += float(score)
	return total / scores.size()

## The move made on a copy, both sides playing on as AutoPlayers (the enemy with `style`) for `horizon`.
func try_against(model: BattleModel, move: Dictionary, style: String) -> float:
	var copy := model.clone()
	var own := copy_player(base)
	if not apply(copy, move, own):
		return -INF
	var players := [null, null]
	players[side] = own
	players[1 - side] = AutoPlayer.new(1 - side, style, seed_value * 2 + 1, copy.unit_decks[1 - side])
	# Our own side does not act again until its next decision would come.
	own.timer = decide_every
	var ticks_per_step := maxi(1, roundi(policy_step / DT))
	var steps := maxi(1, roundi(horizon / policy_step))
	for step in steps:
		if copy.advance(DT, ticks_per_step) < ticks_per_step:
			break
		for player in players:
			player.update(copy, policy_step)
	return evaluate(copy)

## The position for this AI: what it has on the field (units and structures at their cost, scaled by health),
## its base and its bank, minus the same for the enemy. A decided battle outweighs everything.
func evaluate(model: BattleModel) -> float:
	if model.winner != -1:
		return 100000.0 if model.winner == side else (-100000.0 if model.winner != 2 else 0.0)
	var worth := [0.0, 0.0]
	for unit in model.units_view():
		if float(unit.hp) <= 0.0:
			continue
		var kind := String(unit.kind)
		var cost := float(BattleModel.UNIT_STATS.get(kind, {}).get("cost", 10.0))
		var value := cost * float(unit.hp) / maxf(1.0, float(unit.max_hp))
		var progress := (float(unit.x) - BattleModel.FIELD_LEFT) / (BattleModel.FIELD_RIGHT - BattleModel.FIELD_LEFT)
		if int(unit.side) == 1:
			progress = 1.0 - progress
		worth[int(unit.side)] += value * (1.0 + pressure_weight * progress)
	for structure in model.structures:
		if float(structure.hp) <= 0.0:
			continue
		var stats: Dictionary = BattleModel.STRUCTURE_STATS.get(String(structure.kind), {})
		var health := float(structure.hp) / maxf(1.0, float(structure.get("max_hp", structure.hp)))
		worth[int(structure.side)] += float(stats.get("cost", 0.0)) * health
	for s in 2:
		worth[s] += base_weight * float(model.base_hp[s]) + bank_weight * float(model.resources[s])
	return worth[side] - worth[1 - side]

static func describe(move: Dictionary) -> String:
	match String(move.type):
		"unit": return String(move.kind)
		"structure": return "%s@%d" % [move.kind, roundi(float(move.x))]
	return String(move.type)
