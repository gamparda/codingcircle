extends RefCounted
## Whether the enemy plays as ServerAI, and at which stage, told by its units: ServerAI's units come with its
## stage's health and damage bonus (STAGE_HP_SCALE, STAGE_DAMAGE_SCALE), a pair of its own for each stage;
## a player without bonuses fields units at 1 and 1 against their base stats. best() is the stage whose pair
## is nearest what the enemy's units show ("server5"), or "" for a player without bonuses (or before any
## enemy unit is seen).
## (A version that also replayed the last seconds with each kind of player in the enemy's place, to judge by
## what each would have bought, told weighted and cycle AutoPlayers apart no better than chance and made
## LookaheadAI play no better against them.)

var enemy: int
var check_every := 2.0
## The enemy units' health and damage against their base stats (medians), and how many units they are from.
var stat_scale := Vector2(1.0, 1.0)
var seen_units := 0
var _next_check := 0.0

func _init(our_side: int) -> void:
	enemy = 1 - our_side

## Called as the battle goes on (at each decision is enough; it looks every check_every seconds).
func observe(model: BattleModel) -> void:
	if model.elapsed < _next_check:
		return
	_next_check = model.elapsed + check_every
	var hp: Array = []
	var damage: Array = []
	for unit in model.units_view():
		var kind := String(unit.kind)
		if int(unit.side) != enemy or float(unit.hp) <= 0.0 or not BattleModel.UNIT_STATS.has(kind):
			continue
		var stats: Dictionary = BattleModel.UNIT_STATS[kind]
		if float(stats.hp) > 0.0:
			hp.append(float(unit.max_hp) / float(stats.hp))
		if float(stats.damage) > 0.0:
			damage.append(float(unit.damage) / float(stats.damage))
	if hp.is_empty() or damage.is_empty():
		return
	hp.sort()
	damage.sort()
	stat_scale = Vector2(float(hp[hp.size() / 2]), float(damage[damage.size() / 2]))
	seen_units = hp.size()

## "server<stage>" when the enemy's units carry a ServerAI stage's bonus, else "".
func best() -> String:
	if seen_units == 0:
		return ""
	var choice := ""
	var nearest := stat_scale.distance_to(Vector2(1.0, 1.0))
	for index in ServerAI.STAGE_HP_SCALE.size():
		var distance := stat_scale.distance_to(Vector2(float(ServerAI.STAGE_HP_SCALE[index]), float(ServerAI.STAGE_DAMAGE_SCALE[index])))
		if distance < nearest:
			nearest = distance
			choice = "server%d" % (index + 1)
	return choice

## A ServerAI for `player_side` at the stage `name` names ("server5").
static func make(name: String, player_side: int) -> ServerAI:
	return ServerAI.new(player_side, int(name.substr(6)))
