class_name LookaheadAI
extends RefCounted
## An AI that reads ahead: at each decision it tries the moves it could make now (what AutoPlayer would do, a
## unit, a structure at a few spots, a spell, or saving up) on copies of the battle (BattleModel.clone()), plays
## each copy a few seconds on with both sides following AutoPlayer, and makes the move whose copy ends best for it
## (evaluate()). AutoPlayer's own move is the default: another is made only when it ends clearly better, so the
## AI plays at least as AutoPlayer does and improves on it where reading ahead shows a better move.
## It plays by the rules: no stage bonuses (unlike ServerAI's campaign opponents).

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const OpponentModel = preload("res://scripts/OpponentModel.gd")
const LearnedPlayer = preload("res://scripts/LearnedPlayer.gd")
const Localization = preload("res://scripts/Localization.gd")
const DT := 1.0 / 30.0

## Seconds between decisions, how far each try is played on, and how often the sides act while it is.
## (tools/ai_duel.gd, 240 games against AutoPlayer: 5 s ahead was too short to see a move pay off; 8 s won
## 120-68 with 52 draws, where always making AutoPlayer's move went 95-95; 10 s did no better than 8.)
var decide_every := 0.5
var horizon := 8.0
var policy_step := 0.5
## Tick length in the tries (the battle itself ticks at 1/30 s): 0.1 s plays as well as 1/30 s (0.606 against
## 0.617 vs AutoPlayer, 240 games) at a third of the time, which pays for the longer check below.
var rollout_dt := 0.1
## Above 0: after every move is tried `horizon` ahead, the best `shortlist` of them (and AutoPlayer's move)
## are tried again `long_horizon` ahead, and the choice is made among those on the longer tries: a move that
## pays off over 8 s but costs the battle later is caught. Measured on 480 games each against AutoPlayer
## (weighted / cycle; seeds 12-35, apart from the ones tuned on): no check 0.619 / 0.621; best 1 checked 16 s
## ahead 0.671 / 0.682; 24 s 0.695 / 0.696 (and ServerAI stage 5: 0.140 -> 0.152); 32 s 0.656 / 0.690.
## Checking the best 2, 3 or 5 did no better than the best 1 (the more moves checked, the likelier one wins
## on a lucky try), nor did checking against two enemy styles or at 1/30 s ticks (24 s: 0.720 / 0.690, for 35
## ms a decision against 24).
var shortlist := 1
var long_horizon := 24.0
## The enemy styles assumed in the longer tries (empty: opponent_styles).
var long_styles: Array = []
## Each try is played this many times, the enemy's random choices seeded differently each time, and the
## scores averaged: one try is one guess at how the enemy goes on; more of them weigh a move less by luck.
## `repeats` for the tries `horizon` ahead, `long_repeats` for the longer ones.
## Off: on 480 games each against AutoPlayer (weighted / cycle) the longer tries played 3 times scored 0.686 /
## 0.709, 6 times 0.722 / 0.701, and 2 and 3 times 0.690 / 0.721, against 0.695 / 0.696 played once: within
## noise (paired games about even), for 2 to 4 times the time. Luck in the tries is not what holds it back.
var repeats := 1
var long_repeats := 1
## Plans to save up: for each unit it cannot afford yet, the move "save for it" (now: buy nothing; in the
## tries: buy nothing else until it is bought, then play on as AutoPlayer), so a costly unit it would
## otherwise never hold out for is weighed. Given up after save_seconds.
## On 480 games each against AutoPlayer (weighted / cycle): 0.754 / 0.769 against 0.695 / 0.696 without
## (paired: 140 games better, 67 worse), and 0.166 against 0.152 vs ServerAI stage 5, for 33 ms a decision
## against 21. Giving up after 5 or 20 s instead of 10 made no difference.
var save_plans := true
## The same for structures and spells it cannot afford yet, at the spots it would try them. On 480 games
## each: 0.806 / 0.820 against AutoPlayer (weighted / cycle) and 0.198 against ServerAI stage 5, against
## 0.754 / 0.769 and 0.180 saving up for units only (paired: 133 games better, 58 worse), for 37 ms a decision.
var save_structures := true
## Stance moves: "hold" (the army waits in formation at its hold line) and "advance" (BattleModel.set_stance),
## whichever is not the stance now.
var use_stance := false
## Above 0: in the tries our own army, if holding, advances this many seconds after the try begins (else it
## would hold for the whole try): a hold is weighed as "gather, then go", and while holding each move as
## "go in that many seconds".
var hold_release := 0.0
## The same for the enemy's army: held now, it is assumed to advance this many seconds into each try.
var enemy_hold_release := 0.0
## Unit weights (kind: weight, 1 for a kind left out) for the AutoPlayer that plays on for our own side in the
## tries, and makes the "auto" move, instead of its seeded random ones; `enemy_unit_weights` the same for the
## enemy in the tries. Empty: the seeded ones. (tools/evolve_policy.py evolves them.)
var unit_weights := {}
var enemy_unit_weights := {}
## More places tried for structures: the middle of its zone and the back of it, besides the spots near the
## fighting.
var extra_spots := false
const NO_RESOURCES := "자원이 부족합니다."
var save_seconds := 10.0
## How our own side is assumed to play on after the move, besides AutoPlayer's weighted policy as it is:
## more styles try each move with each and keep the best (we will play on as well as the best of them).
## (cycle and neutral: 0.708 / 0.720 against 0.695 / 0.696, within noise, for 3 times the time. Off.)
var own_styles: Array = []
## play_on_as "learned": in the tries our own side plays on as LearnedPlayer (AutoPlayer with a unit choice fitted to
## this AI's own decisions) instead of as AutoPlayer; `learned_policy` replaces its fitted weights if set.
## Off: on 480 games against AutoPlayer it scored 0.726 against 0.754 (paired 48 better, 61 worse), and a
## second round of fitting, to decisions made with the first round's policy, 0.727. The policy agrees with
## this AI's choices no more often than always buying nothing does (77%: most decisions buy nothing).
var play_on_as := ""
var learned_policy := PackedFloat64Array()
## Base health is worth this much resource per point when weighing positions (a unit's worth is its cost).
var base_weight := 2.0
## Resources in hand count this much per point. At full value: worth any less, every purchase looks like a
## gain in itself, and the AI buys walls and units it has no use for.
var bank_weight := 1.0
## How much better than AutoPlayer's move another move must end to be made instead.
## (With the 24 s check, 480 games: 2.5 and 10 both lost more games than they won against 5; the first
## pass `horizon` likewise did worse at 6 and at 10 than at 8.)
var margin := 5.0
## Ground gained: each unit adds its worth times how far it has come across the field (0 at its own base, 1 at
## the enemy's), times this. Off: meant to break stalemates, it did not (0.3 and 0.6 left draws as they were and
## lost a little; 1.2 pushed into losses), and most draws come from matchups AutoPlayer draws against itself.
var pressure_weight := 0.0
## Territory held: the base health the enemy would lose to territory pressure (BattleModel.pressure_state) over
## this many more seconds if the fronts stayed where they are at the end of a try, counted at base_weight.
var pressure_seconds := 0.0
## A unit that does not attack is not tried when its ServerAI tactics score is this or less (AutoPlayer skips
## such mages too).
var useless_score := 8.0
## How the enemy is assumed to play on in each try: AutoPlayer policies ("weighted", "cycle", or "neutral": weighted
## without the seeded leaning toward some cards), "server<stage>" (ServerAI at that stage, its bonuses
## included), or "model": the ServerAI stage the enemy's units show it plays at (OpponentModel), else
## "weighted". With "model" (the default), 480 games against ServerAI stage 5 scored 0.180 against 0.166
## (paired: 26 games better, 18 worse; knowing the stage from the start, 0.192), the same games against
## AutoPlayer. With more than
## one, each move is tried against each and scored by `opponent_blend` of the results ("mean" or "min", the
## latter judging every move by the reply that hurts it most). Two styles ("weighted", "cycle", mean) scored a
## little better (0.629 against 0.617 vs AutoPlayer) but within noise over 240 games, for twice the time.
var opponent_styles: Array = ["model"]
var opponent_blend := "mean"
## Learned evaluation: weights for features() (FEATURES order), fitted to battle outcomes by
## tools/ai_learn.py. Empty: the hand-made worth in evaluate(). A learned score is a log-odds of winning,
## times learned_scale so that `margin` reads in about the same units.
## (Fitted on 181k positions from 100+ seeds it predicted held-out outcomes better than the hand-made worth,
## log-loss 0.422 against 0.439, yet played no better: 0.604 / 0.560 against 0.617 / 0.658 vs AutoPlayer
## weighted / cycle, 240 games. Left empty.)
var weights := PackedFloat64Array()
var learned_scale := 100.0

## What features() measures for each side (the value is this AI's side minus the enemy's):
##   units       worth of the units on the field (cost scaled by health), per 100
##   power       attack rate (damage per second, with the mages' attack-speed stacks), per 10
##   health      total health of the units, per 100
##   stacks      attack-speed stacks from mages, per 10
##   front       how far the foremost unit has come across the field (0 own base, 1 enemy base)
##   advance     unit worth times how far each has come, per 100
##   structures  worth of structures other than generators (cost scaled by health), per 100
##   generators  generators standing
##   base        base health, per 100
##   bank        resources in hand, per 100
##   mages       units that do not attack
##   count       units on the field, per 10
const FEATURES := ["units", "power", "health", "stacks", "front", "advance", "structures", "generators", "base", "bank", "mages", "count"]

## Watches the enemy's purchases when a style is "model".
var opponent_model: OpponentModel

var side: int
var deck: Array
var seed_value: int
var timer := 0.0
## The AutoPlayer whose moves are the default (its build timer runs with the battle).
var base: AutoPlayer
## For tools and tests: what the last decision weighed (move -> score `horizon` ahead), the moves checked
## further ahead (move -> score `long_horizon` ahead), and its time in microseconds.
var last_scores := {}
var last_long_scores := {}
var last_move := {}
var last_decision_usec := 0
## Thinking ahead of acting: a decision looks at the battle as it is at its tick and its move is made
## act_delay ticks (update() calls) later, the same whether it was worked out at once or on a worker thread.
## With threaded, the look-ahead runs on WorkerThreadPool while the battle goes on, so a game never stalls
## for it; it waits only if the thread has not finished by the time the move is due. Kept below decide_every.
var act_delay := 0
## Tries play on with the native copies of AutoPlayer and ServerAI (native/src/ai_players.cpp), which play the
## same moves several times faster; off, or without them in the engine, the GDScript ones.
var native_players := true
var threaded := false
## The decision in flight: {"left": ticks until it is made, "task": WorkerThreadPool id or -1, "thinker": ..}.
var _pending := {}
var decisions := 0
var decision_usec_total := 0
## Playing a recorded battle back: the decisions to make, in order, instead of thinking (once they run out it
## thinks again, as in a "what if" branch).
var script_moves: Array = []
var script_cursor := 0
## With log_moves, every decision made, in order: what a replay keeps (replay.ai.moves).
var log_moves := false
var move_log: Array = []
## Decision indexes to think through anyway while playing a script, compared with the scripted move: the
## server's spot checks of a recorded battle. Any difference sets check_failed.
var check_at := {}
var check_failed := false
var checks_done := 0
var _decision_index := 0
var _weighted := false

## As the in-game opponent ("전략가"): thinks on a worker thread and acts 0.2 seconds (6 ticks at 30 Hz)
## after the moment it looked at, and gives hold/advance orders.
## The strategist's settings change between game versions; a replay names the version that played it (its
## "v", 1 when absent) so it plays back, and the server checks it, as that version thought.
##   1  (v0.52-0.53)  the settings below
##   2  hold_release 2 s: a hold is weighed as a short gather before going on, not as waiting out the whole try
const STRATEGIST_VERSION := 2

func as_strategist(version := STRATEGIST_VERSION) -> void:
	act_delay = 6
	threaded = true
	use_stance = true
	hold_release = 2.0 if version >= 2 else 0.0

## The campaign strategist's units' health and damage, per stage: it plays as well from the first stage on, so
## the early stages are made easier by weaker units and the last ones harder by stronger ones. Measured
## (tools/campaign_curve.gd) to give a stand-in player about the win rates the stage AI with its bonuses gave.
## Retuned for strategist v2 (80 games a stage against ServerAI's 80): stage 1-4 0.637 / 0.500 / 0.325 / 0.087
## at 0.57 / 0.66 / 0.74 / 0.82 against ServerAI's 0.675 / 0.375 / 0.188 / 0.087, so between those; the later
## stages already matched (a stand-in wins 0-5% either way). Win times against both were alike, so the star
## time targets (SaveData.CAMPAIGN_TARGETS) stand.
## Checked at these values (80 games a stage): 0.725 / 0.450 / 0.250 / 0.087 / 0.025 for stages 1-5, against
## 0.725 / 0.45 / 0.225 / 0.075 / 0.025 the old stage AI gave.
## Per strategist version (a campaign replay is checked against the strengths of the version that played it).
const CAMPAIGN_STRENGTH := {
	1: [0.52, 0.70, 0.80, 0.90, 1.00, 1.10, 1.15, 1.25],
	2: [0.55, 0.69, 0.77, 0.82, 1.00, 1.10, 1.15, 1.25],
}

## The strategist's side of a solo battle at `stage`: the growth the player has there, no income or base
## bonuses; in the campaign its units have the stage's strength. The server builds a campaign battle the same way.
static func prepare_side(model: BattleModel, ai_side: int, stage: int, campaign: bool, version := STRATEGIST_VERSION) -> void:
	model.configure_campaign_growth(ai_side, stage - 1)
	if campaign:
		var strength := float(CAMPAIGN_STRENGTH.get(version, CAMPAIGN_STRENGTH[STRATEGIST_VERSION])[clampi(stage, 1, 8) - 1])
		model.modifiers[ai_side]["hp:all"] = strength
		model.modifiers[ai_side]["damage:all"] = strength

## Moves a replay may carry (replay.ai.moves).
static func valid_move(move: Variant) -> bool:
	if not move is Dictionary or not move.get("type") is String:
		return false
	match String(move.type):
		"auto", "wait", "hold", "advance":
			return move.size() == 1
		"unit":
			return move.size() == 2 and BattleModel.UNIT_STATS.has(move.get("kind"))
		"save":
			return move.size() in [2, 3] and move.get("kind") is String and (BattleModel.UNIT_STATS.has(move.kind) or BattleModel.STRUCTURE_STATS.has(move.kind)) and (move.size() == 2 or move.get("x") is float or move.get("x") is int)
		"structure":
			return move.size() == 3 and BattleModel.STRUCTURE_STATS.has(move.get("kind")) and (move.get("x") is float or move.get("x") is int)
	return false

func _init(ai_side: int, unit_deck: Array, ai_seed: int = 1) -> void:
	side = ai_side
	deck = unit_deck.duplicate()
	seed_value = ai_seed
	base = AutoPlayer.new(side, "weighted", seed_value, deck)

func update(model: BattleModel, delta: float) -> void:
	if model.winner != -1:
		finish_thinking()
		return
	if not unit_weights.is_empty() and not _weighted:
		# Our own "auto" moves use the given weights too (set after construction, so applied here once).
		_weighted = true
		for kind in base.weights:
			base.weights[kind] = float(unit_weights.get(kind, 1.0))
	base.build_timer -= delta
	timer -= delta
	if not _pending.is_empty():
		_pending.left = int(_pending.left) - 1
		if int(_pending.left) <= 0:
			apply(model, finish_thinking(), base)
	if timer > 0.0 or not _pending.is_empty():
		return
	timer = decide_every
	if opponent_styles.has("model"):
		if opponent_model == null:
			opponent_model = OpponentModel.new(side)
		opponent_model.observe(model)
	var index := _decision_index
	_decision_index += 1
	var scripted = null
	if script_cursor < script_moves.size():
		scripted = script_moves[script_cursor]
		script_cursor += 1
	var think: bool = scripted == null or check_at.has(index)
	if act_delay <= 0:
		var move = scripted
		var usec := 0
		if think:
			var started := Time.get_ticks_usec()
			move = choose(model)
			usec = Time.get_ticks_usec() - started
			if scripted != null:
				_compare(move, scripted)
				move = scripted
		_record(move, usec)
		apply(model, move, base)
		return
	_pending = {"left": act_delay, "task": -1, "scripted": scripted}
	if not think:
		return
	# The thinker works on copies made now, so nothing the battle does meanwhile changes its answer.
	var thinker := thinker_copy()
	var position := model.clone()
	_pending.thinker = thinker
	_pending.position = position
	if threaded:
		_pending.task = WorkerThreadPool.add_task(thinker._think.bind(position))
	else:
		thinker._think(position)

## Waits for the decision in flight (if any) and returns its move ({} with none), leaving nothing pending.
func finish_thinking() -> Dictionary:
	if _pending.is_empty():
		return {}
	if int(_pending.task) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(_pending.task))
	var scripted = _pending.scripted
	var move = scripted
	var usec := 0
	if _pending.has("thinker"):
		var thinker: LookaheadAI = _pending.thinker
		last_scores = thinker.last_scores
		last_long_scores = thinker.last_long_scores
		usec = thinker.last_decision_usec
		if scripted != null:
			_compare(thinker.last_move, scripted)
		else:
			move = thinker.last_move
	_pending = {}
	_record(move, usec)
	return move

## True while a decision is being thought out on a worker thread (a caller that must not wait can come back).
func busy() -> bool:
	return not _pending.is_empty() and int(_pending.task) >= 0 and not WorkerThreadPool.is_task_completed(int(_pending.task))

## A spot check: the move thought out now against the recorded one, as JSON (how a replay carries it).
func _compare(move: Dictionary, scripted: Dictionary) -> void:
	checks_done += 1
	if JSON.stringify(JSON.parse_string(JSON.stringify(move)), "", true) != JSON.stringify(JSON.parse_string(JSON.stringify(scripted)), "", true):
		check_failed = true

## A battle left mid-thought: the worker thread still uses the thinker and its copy, so wait for it.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _pending.is_empty() and int(_pending.task) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(_pending.task))

func _record(move: Dictionary, usec: int) -> void:
	if log_moves:
		move_log.append(move)
	last_move = move
	last_decision_usec = usec
	decisions += 1
	decision_usec_total += usec

## The decision itself, as a thinker (thinker_copy()) works it out: on its own copies only.
func _think(position: BattleModel) -> void:
	var started := Time.get_ticks_usec()
	last_move = choose(position)
	last_decision_usec = Time.get_ticks_usec() - started

## A LookaheadAI with these settings and a copy of our AutoPlayer, sharing the opponent model (read only
## until the next decision).
func thinker_copy() -> LookaheadAI:
	var thinker: LookaheadAI = get_script().new(side, deck, seed_value)
	for property in get_property_list():
		if not property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE or property.name in ["base", "_pending", "opponent_model", "last_scores", "last_long_scores", "last_move", "script_moves", "move_log", "check_at"]:
			continue
		var value = get(property.name)
		thinker.set(property.name, value.duplicate(true) if value is Array or value is Dictionary else value)
	thinker.base = copy_player(base)
	thinker.opponent_model = opponent_model
	return thinker

## The move to make now: {"type": "auto"} (AutoPlayer's), {"type": "wait"}, or {"type": "unit"|"structure",
## "kind": .., "x": ..}.
func choose(model: BattleModel) -> Dictionary:
	last_scores = {}
	last_long_scores = {}
	var moves := candidates(model)
	var scores: Array = []
	# The longer check can go on from where the first tries stopped when it plays the same tries further.
	var go_on := shortlist > 0 and long_styles.is_empty() and long_repeats == repeats and long_horizon >= horizon and own_styles.is_empty()
	var trails: Array = []
	for index in moves.size():
		var kept: Array = []
		scores.append(try_move(model, moves[index], horizon, [], repeats, kept if go_on else null))
		trails.append(kept)
		last_scores[describe(moves[index])] = float(scores[index])
	if shortlist > 0:
		# The best few (and AutoPlayer's move) are looked at again, further ahead; only they can be chosen.
		var order: Array = range(moves.size())
		order.sort_custom(func(a, b): return float(scores[a]) > float(scores[b]))
		var kept: Array = order.slice(0, shortlist)
		if not kept.has(0):
			kept.append(0)
		var narrowed: Array = []
		var rescored: Array = []
		for index in kept:
			narrowed.append(moves[index])
			if go_on:
				rescored.append(go_on_with(trails[index], long_horizon - horizon))
			else:
				rescored.append(try_move(model, moves[index], long_horizon, long_styles, long_repeats))
			last_long_scores[describe(moves[index])] = float(rescored[-1])
		moves = narrowed
		scores = rescored
	# AutoPlayer's move unless another ends more than `margin` better.
	var best := {"type": "auto"}
	var best_score := -INF
	for index in moves.size():
		if moves[index].type == "auto":
			best_score = float(scores[index]) + margin
	for index in moves.size():
		if moves[index].type != "auto" and float(scores[index]) > best_score:
			best_score = float(scores[index])
			best = moves[index]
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
	if use_stance:
		moves.append({"type": "advance" if bool(model.holding[side]) else "hold"})
	if save_plans:
		for kind in model.unit_decks[side]:
			var cost := model.unit_cost(side, String(kind))
			if float(model.resources[side]) < cost and cost <= model.resource_capacity(side) and (float(BattleModel.UNIT_STATS[kind].damage) > 0.0 or base.tactics._unit_score(String(kind), state) > useless_score):
				moves.append({"type": "save", "kind": String(kind)})
	for kind in model.structure_decks[side]:
		for spot in spots(model, String(kind)):
			# Whole pixels: a recorded move's x comes back from JSON exactly.
			var x := roundf(float(spot))
			var error := model.structure_placement_error(side, String(kind), x)
			if error.is_empty():
				moves.append({"type": "structure", "kind": String(kind), "x": x})
			elif save_structures and error == Localization.text(NO_RESOURCES):
				moves.append({"type": "save", "kind": String(kind), "x": x})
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
	if extra_spots:
		for x in [(low + high) / 2.0, low + 40.0 if side == 0 else high - 40.0]:
			if result.all(func(other): return absf(float(other) - x) > 30.0):
				result.append(x)
	return result

## Makes `move` for this side; "auto" lets `player` (an AutoPlayer for this side) move now.
func apply(model: BattleModel, move: Dictionary, player: AutoPlayer) -> bool:
	match String(move.type):
		"unit":
			return model.spawn_unit(side, String(move.kind))
		"structure":
			return model.place_structure(side, String(move.kind), float(move.x))
		"hold", "advance":
			if not model.set_stance(side, move.type == "hold"):
				return false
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
	if not unit_weights.is_empty():
		for kind in copy.weights:
			copy.weights[kind] = float(unit_weights.get(kind, 1.0))
	return copy

## How good `move` turns out: tried against each of opponent_styles, blended (opponent_blend).
## With `trails` (an Array), every try's copy and players are added to it, to be played on by go_on_with().
func try_move(model: BattleModel, move: Dictionary, seconds: float, styles: Array = [], times: int = 1, trails = null) -> float:
	if not own_styles.is_empty():
		# Each way of playing on ourselves; the move is worth what the best of them makes of it.
		var best := try_move_as(model, move, seconds, styles, times, trails, "")
		for own_style in own_styles:
			best = maxf(best, try_move_as(model, move, seconds, styles, times, null, String(own_style)))
		return best
	return try_move_as(model, move, seconds, styles, times, trails, "")

func try_move_as(model: BattleModel, move: Dictionary, seconds: float, styles: Array, times: int, trails, own_style: String) -> float:
	var scores: Array = []
	for style in (opponent_styles if styles.is_empty() else styles):
		var total := 0.0
		for attempt in maxi(1, times):
			total += try_against(model, move, String(style), seconds, attempt, trails, own_style)
		scores.append(total / maxi(1, times))
	return blend(scores)

## The tries kept by try_move() played `seconds` further, scored as try_move() scores: the same as trying
## the move afresh for the whole time, without playing the first part again.
func go_on_with(trails: Array, seconds: float) -> float:
	if trails.is_empty():
		return -INF
	var scores: Array = []
	for style_index in opponent_styles.size():
		var total := 0.0
		var times := trails.size() / opponent_styles.size()
		for attempt in times:
			var trail: Dictionary = trails[style_index * times + attempt]
			play_on(trail.copy, trail.players, seconds, trail.get("release_at", [INF, INF]))
			total += evaluate(trail.copy)
		scores.append(total / times)
	return blend(scores)

func blend(scores: Array) -> float:
	if opponent_blend == "min":
		return scores.min()
	var total := 0.0
	for score in scores:
		total += float(score)
	return total / scores.size()

## The move made on a copy, both sides playing on as AutoPlayers (the enemy with `style`) for `seconds`.
func try_against(model: BattleModel, move: Dictionary, style: String, seconds: float, attempt: int = 0, trails = null, own_style := "") -> float:
	var copy := model.clone()
	var own := copy_player(base)
	# The move itself is made as it would be now (AutoPlayer's move by AutoPlayer as it is).
	if not apply(copy, move, own):
		return -INF
	if play_on_as == "learned" and own_style == "":
		var learned := LearnedPlayer.new(side, "weighted", seed_value, deck)
		learned.rng.state = own.rng.state
		learned.weights = own.weights
		learned.timer = own.timer
		learned.build_timer = own.build_timer
		learned.cursor = own.cursor
		if not learned_policy.is_empty():
			learned.policy_weights = learned_policy
		own = learned
	if own_style != "":
		var styled := AutoPlayer.new(side, "weighted" if own_style == "neutral" else own_style, seed_value, deck)
		if own_style == "neutral":
			for kind in styled.weights:
				styled.weights[kind] = 1.0
		styled.build_timer = own.build_timer
		own = styled
	var release_at := [INF, INF]
	release_at[side] = float(copy.elapsed) + hold_release if hold_release > 0.0 else INF
	release_at[1 - side] = float(copy.elapsed) + enemy_hold_release if enemy_hold_release > 0.0 else INF
	var players := [null, null]
	players[side] = Saver.new(own, String(move.get("kind", "")), float(move.get("x", NAN)), save_seconds) if move.type == "save" else own
	var enemy_seed := seed_value * 2 + 1 + attempt * 7919
	if style == "model":
		# The ServerAI the enemy's units show it to be; otherwise as with "weighted".
		var guess := opponent_model.best() if opponent_model != null else ""
		style = guess if guess != "" else "weighted"
	if style.begins_with("server"):
		players[1 - side] = OpponentModel.make(style, 1 - side)
		own.timer = decide_every
		players = nativized(players)
		play_on(copy, players, seconds, release_at)
		if trails != null:
			trails.append({"copy": copy, "players": players, "release_at": release_at})
		return evaluate(copy)
	var enemy := AutoPlayer.new(1 - side, "weighted" if style == "neutral" else style, enemy_seed, copy.unit_decks[1 - side])
	if not enemy_unit_weights.is_empty():
		for kind in enemy.weights:
			enemy.weights[kind] = float(enemy_unit_weights.get(kind, 1.0))
	if style == "neutral":
		# The weighted policy with no seeded leanings: every card at weight 1 (an average AutoPlayer).
		for kind in enemy.weights:
			enemy.weights[kind] = 1.0
	players[1 - side] = enemy
	# Our own side does not act again until its next decision would come.
	own.timer = decide_every
	players = nativized(players)
	play_on(copy, players, seconds, release_at)
	if trails != null:
		trails.append({"copy": copy, "players": players, "release_at": release_at})
	return evaluate(copy)

## `players` with each plain AutoPlayer and ServerAI (also one a Saver plays for) swapped for its native copy.
func nativized(players: Array) -> Array:
	if not native_players or not ClassDB.class_exists("NativeAutoPlayer"):
		return players
	var result := players.duplicate()
	for index in result.size():
		var player = result[index]
		if player is Saver:
			player.player = _native_copy(player.player)
		else:
			result[index] = _native_copy(player)
	return result

static func _native_copy(player):
	if player is RefCounted and player.get_script() == AutoPlayer:
		var copy = ClassDB.instantiate("NativeAutoPlayer")
		copy.copy_from(player)
		return copy
	if player is ServerAI:
		var copy = ClassDB.instantiate("NativeServerAI")
		copy.copy_from(player)
		return copy
	return player

## `seconds` more of a try: the battle copy ticks, and both sides act every policy_step.
func play_on(copy: BattleModel, players: Array, seconds: float, release_at: Array = [INF, INF]) -> void:
	var ticks_per_step := maxi(1, roundi(policy_step / rollout_dt))
	for step in maxi(0, roundi(seconds / policy_step)):
		if copy.winner != -1 or copy.advance(rollout_dt, ticks_per_step) < ticks_per_step:
			break
		for s in 2:
			if float(copy.elapsed) >= float(release_at[s]) and bool(copy.holding[s]):
				copy.set_stance(s, false)
		for player in players:
			player.update(copy, policy_step)

## Our side in a try of a "save" move: buys nothing until `kind` is bought (or `seconds` have passed), then
## plays on as `player`.
class Saver:
	var player
	var kind: String
	var x: float
	var left: float
	func _init(auto_player, saved_kind: String, at_x: float, seconds: float) -> void:
		player = auto_player
		kind = saved_kind
		x = at_x
		left = seconds
	func update(model: BattleModel, delta: float) -> void:
		if kind != "":
			left -= delta
			player.build_timer -= delta
			player.timer -= delta
			var done: bool = model.place_structure(player.side, kind, x) if not is_nan(x) else model.spawn_unit(player.side, kind)
			if done or left <= 0.0:
				kind = ""
			return
		player.update(model, delta)

## The position for this AI: what it has on the field (units and structures at their cost, scaled by health),
## its base and its bank, minus the same for the enemy. A decided battle outweighs everything.
func evaluate(model: BattleModel) -> float:
	if model.winner != -1:
		return 100000.0 if model.winner == side else (-100000.0 if model.winner != 2 else 0.0)
	if weights.size() == FEATURES.size():
		var measured := features(model, side)
		var total := 0.0
		for i in FEATURES.size():
			total += weights[i] * measured[i]
		return learned_scale * total
	var worth := [0.0, 0.0]
	var fronts := [0.0, 0.0] # how far each side's foremost unit has come (0 own base, 1 enemy base)
	for unit in model.units_view():
		if float(unit.hp) <= 0.0:
			continue
		var kind := String(unit.kind)
		var cost := float(BattleModel.UNIT_STATS.get(kind, {}).get("cost", 10.0))
		var value := cost * float(unit.hp) / maxf(1.0, float(unit.max_hp))
		var progress := (float(unit.x) - BattleModel.FIELD_LEFT) / (BattleModel.FIELD_RIGHT - BattleModel.FIELD_LEFT)
		if int(unit.side) == 1:
			progress = 1.0 - progress
		fronts[int(unit.side)] = maxf(float(fronts[int(unit.side)]), progress)
		worth[int(unit.side)] += value * (1.0 + pressure_weight * progress)
	for structure in model.structures:
		if float(structure.hp) <= 0.0:
			continue
		var stats: Dictionary = BattleModel.STRUCTURE_STATS.get(String(structure.kind), {})
		var health := float(structure.hp) / maxf(1.0, float(structure.get("max_hp", structure.hp)))
		worth[int(structure.side)] += float(stats.get("cost", 0.0)) * health
	for s in 2:
		worth[s] += base_weight * float(model.base_hp[s]) + bank_weight * float(model.resources[s])
		if pressure_seconds > 0.0:
			var depth := clampf((float(fronts[s]) - 0.5) / 0.5, 0.0, 1.0)
			var rate := float(model.modifier(s, "pressure", BattleModel.TERRITORY_PRESSURE * BattleModel.pressure_share(model.elapsed)))
			worth[1 - s] -= base_weight * minf(float(model.base_hp[1 - s]), rate * depth * pressure_seconds)
	return worth[side] - worth[1 - side]

## The FEATURES of a battle for `for_side`: its measure minus the enemy's.
static func features(model: BattleModel, for_side: int) -> PackedFloat64Array:
	var per_side := [PackedFloat64Array(), PackedFloat64Array()]
	for s in 2:
		per_side[s].resize(FEATURES.size())
		per_side[s].fill(0.0)
	var width := BattleModel.FIELD_RIGHT - BattleModel.FIELD_LEFT
	for unit in model.units_view():
		if float(unit.hp) <= 0.0:
			continue
		var s := int(unit.side)
		var f: PackedFloat64Array = per_side[s]
		var kind := String(unit.kind)
		var cost := float(BattleModel.UNIT_STATS.get(kind, {}).get("cost", 10.0))
		var health := float(unit.hp) / maxf(1.0, float(unit.max_hp))
		var value := cost * health
		var progress := (float(unit.x) - BattleModel.FIELD_LEFT) / width
		if s == 1:
			progress = 1.0 - progress
		var stacks := float(unit.get("support_stacks", 0))
		f[0] += value / 100.0
		f[1] += float(unit.damage) / maxf(0.05, float(unit.interval)) * (1.0 + stacks * BattleModel.SUPPORT_INCREMENT) / 10.0
		f[2] += float(unit.hp) / 100.0
		f[3] += stacks / 10.0
		f[4] = maxf(f[4], progress)
		f[5] += value * progress / 100.0
		if float(unit.damage) <= 0.0:
			f[10] += 1.0
		f[11] += 0.1
		per_side[s] = f
	for structure in model.structures:
		if float(structure.hp) <= 0.0:
			continue
		var s := int(structure.side)
		var f: PackedFloat64Array = per_side[s]
		if String(structure.kind) == "generator":
			f[7] += 1.0
		else:
			var stats: Dictionary = BattleModel.STRUCTURE_STATS.get(String(structure.kind), {})
			var health := float(structure.hp) / maxf(1.0, float(structure.get("max_hp", structure.hp)))
			f[6] += float(stats.get("cost", 0.0)) * health / 100.0
		per_side[s] = f
	for s in 2:
		var f: PackedFloat64Array = per_side[s]
		f[8] = float(model.base_hp[s]) / 100.0
		f[9] = float(model.resources[s]) / 100.0
		per_side[s] = f
	var result := PackedFloat64Array()
	for i in FEATURES.size():
		result.append(per_side[for_side][i] - per_side[1 - for_side][i])
	return result

static func describe(move: Dictionary) -> String:
	match String(move.type):
		"unit": return String(move.kind)
		"save": return "save:" + String(move.kind) + ("" if not move.has("x") else "@%d" % roundi(float(move.x)))
		"structure": return "%s@%d" % [move.kind, roundi(float(move.x))]
	return String(move.type)
