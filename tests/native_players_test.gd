extends SceneTree
## The native AI players (native/src/ai_players.cpp) play exactly as the GDScript ones: the same battle, played
## by AutoPlayer/ServerAI or by their native copies, ends in the same state.

const AutoPlayer = preload("res://scripts/AutoPlayer.gd")
const LookaheadAI = preload("res://scripts/LookaheadAI.gd")
const DT := 1.0 / 30.0
var failures := 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	if not ClassDB.class_exists("NativeAutoPlayer"):
		check(false, "the engine has native AI players")
		_done()
		return
	var decks := [
		[["shield", "swordsman", "archer", "healer"], ["wall", "turret", "generator", "fireball"]],
		[["berserker", "warlock", "necromancer", "zombie"], ["wall", "swamp", "turret", "lightning"]],
		[["bomber", "sniper", "joker", "shaman"], ["lightning", "generator", "frost", "swamp"]],
		[["paladin", "king", "preacher", "raider"], ["seraph", "blessing", "turret", "generator"]],
		[["demon_lord", "general", "hero", "psychic"], ["fireball", "frost", "wall", "generator"]],
	]
	var games := 0
	for i in decks.size():
		var j := (i + 1) % decks.size()
		for policy in ["weighted", "cycle"]:
			var made := func(native: bool) -> Array:
				return [_auto(0, policy, 11 + i, decks[i][0], native), _auto(1, "weighted", 29 + j, decks[j][0], native)]
			_compare("auto %s deck %d vs %d" % [policy, i, j], decks[i], decks[j], made)
			games += 1
	for stage in range(1, 9):
		var deck := [ServerAI.stage_unit_deck(stage), ServerAI.stage_structure_deck(stage)]
		var made := func(native: bool) -> Array:
			return [_auto(0, "weighted", 7 + stage, decks[stage % decks.size()][0], native), _server(1, stage, native)]
		_compare("server stage %d" % stage, decks[stage % decks.size()], deck, made)
		games += 1
	# Native spell targets agree with ServerAI.spell_target on a busy field.
	var model := _model(decks[2], decks[4])
	var players := [_auto(0, "weighted", 3, decks[2][0], false), _auto(1, "weighted", 4, decks[4][0], false)]
	var compared := 0
	for t in int(120.0 / DT):
		for p in players: p.update(model, DT)
		model.tick(DT)
		if t % 90 == 0:
			for side in 2:
				for kind in ["lightning", "fireball", "frost", "blessing", "seraph"]:
					var a := ServerAI.spell_target(model, side, kind)
					var b: float = ClassDB.class_call_static("NativeServerAI", "spell_target", model, side, kind)
					check((is_nan(a) and is_nan(b)) or a == b, "spell target %s side %d at %.0fs: %s vs %s" % [kind, side, model.elapsed, a, b])
					compared += 1
	# LookaheadAI decides the same with native players in its tries, and the same thinking on a worker thread.
	var hashes := []
	for setup in [[false, 0, false], [true, 0, false], [true, 6, false], [true, 6, true]]:
		var battle := _model(decks[0], decks[1])
		var ai := LookaheadAI.new(0, decks[0][0], 5)
		ai.native_players = setup[0]
		ai.act_delay = setup[1]
		ai.threaded = setup[2]
		var enemy := AutoPlayer.new(1, "weighted", 9, decks[1][0])
		for t in int(45.0 / DT):
			ai.update(battle, DT)
			enemy.update(battle, DT)
			battle.tick(DT)
		hashes.append(battle.state_hash())
	check(hashes[0] == hashes[1], "LookaheadAI plays the same with native players in its tries")
	check(hashes[2] == hashes[3], "thinking on a worker thread plays the same as thinking at once")
	check(hashes[1] != hashes[2], "acting later is a different battle (the delay is real)")
	print("compared %d battles and %d spell targets" % [games, compared])
	_done()

func _done() -> void:
	print("native_players_test failures=%d" % failures)
	quit(1 if failures > 0 else 0)

func _model(blue: Array, red: Array) -> BattleModel:
	var model := BattleModel.new()
	model.configure_deck(0, blue[0], blue[1])
	model.configure_deck(1, red[0], red[1])
	return model

func _auto(side: int, policy: String, seed_value: int, deck: Array, native: bool):
	var player := AutoPlayer.new(side, policy, seed_value, deck)
	if not native:
		return player
	var copy = ClassDB.instantiate("NativeAutoPlayer")
	copy.copy_from(player)
	return copy

func _server(side: int, stage: int, native: bool):
	var ai := ServerAI.new(side, stage)
	if not native:
		return ai
	var copy = ClassDB.instantiate("NativeServerAI")
	copy.copy_from(ai)
	return copy

## The same battle played by GDScript players and by native ones, compared every 10 seconds.
func _compare(label: String, blue: Array, red: Array, make_players: Callable) -> void:
	var models := [_model(blue, red), _model(blue, red)]
	var players := [make_players.call(false), make_players.call(true)]
	for t in int(200.0 / DT):
		for run in 2:
			for p in players[run]:
				p.update(models[run], DT)
			models[run].tick(DT)
		if t % 300 == 0 or models[0].winner != -1:
			if models[0].state_hash() != models[1].state_hash():
				check(false, "%s: native players differ at %.1fs" % [label, models[0].elapsed])
				return
		if models[0].winner != -1:
			break
	check(models[0].state_hash() == models[1].state_hash(), "%s: same end" % label)
