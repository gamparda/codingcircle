extends RefCounted
## Command-log replays. Combat is deterministic (no RNG, fixed step), so a replay only
## stores the initial setup plus the accepted player commands; playback re-simulates the
## battle with the real BattleModel. This keeps files tiny and doubles as a regression
## tool: if re-simulating a replay no longer reproduces its recorded result hash, the
## rules changed since it was recorded.

const FORMAT := 1
const DEFAULT_HZ := 30
const MAX_COMMANDS := 20000
const MAX_TICKS := 30 * 3600 * 2
const LookaheadAI = preload("res://scripts/LookaheadAI.gd")
## Where replays live; tests point this at a scratch folder so they never touch real replays.
static var save_dir := "user://replays"
static var _last_saved_path := ""
const MAX_SAVED := 50

# --- recording ---------------------------------------------------------------

class Recorder extends RefCounted:
	var replay: Dictionary = {}
	var ticks := 0
	var finished := false
	var recording_failed := false

	func _init(model: BattleModel, hz: int = 30, ai: Dictionary = {}, meta: Dictionary = {}) -> void:
		replay = {
			"format": 1, "hz": hz, "meta": meta.duplicate(true),
			"setup": {
				"unit_decks": model.unit_decks.duplicate(true), "structure_decks": model.structure_decks.duplicate(true),
				"campaign_levels": model.campaign_levels.duplicate(), "base_max_hp": model.base_max_hp.duplicate(),
				"base_hp": model.base_hp.duplicate(), "resources": model.resources.duplicate(),
			},
			"ai": ai.duplicate(), "commands": [], "forced_end": {}, "result": {},
		}
		if model.modifiers.any(func(values): return not values.is_empty()):
			replay.setup["modifiers"] = model.modifiers.duplicate(true)

	## Call after every executed model.tick().
	func on_tick() -> void:
		if finished:
			return
		ticks += 1
		if ticks > MAX_TICKS:
			recording_failed = true

	func on_spawn(side: int, kind: String) -> void:
		_command({"t": ticks, "s": side, "c": "spawn", "k": kind})

	func on_place(side: int, kind: String, x: float) -> void:
		_command({"t": ticks, "s": side, "c": "place", "k": kind, "x": x})

	## An order to hold (at hold line x) or to advance (BattleModel.set_stance).
	func on_stance(side: int, hold: bool, x: float) -> void:
		_command({"t": ticks, "s": side, "c": "stance", "k": "hold" if hold else "advance", "x": x})

	func _command(entry: Dictionary) -> void:
		if finished or recording_failed:
			return
		if replay.commands.size() >= MAX_COMMANDS:
			recording_failed = true
			return
		replay.commands.append(entry)

	## Seals the replay. `model` must be in its final state. Returns {} if recording
	## exceeded a limit, because a truncated command log cannot reproduce this battle.
	func finish(model: BattleModel) -> Dictionary:
		if finished:
			return {} if recording_failed else replay
		finished = true
		if recording_failed:
			return {}
		var natural: bool = model.base_hp[0] <= 0.0 or model.base_hp[1] <= 0.0
		if model.winner != -1 and not natural:
			replay.forced_end = {"t": ticks, "winner": model.winner}
		replay.result = {"winner": model.winner, "ticks": ticks, "elapsed": model.elapsed, "state_hash": model.state_hash()}
		return replay

# --- helpers -----------------------------------------------------------------

static func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))

static func _is_integer(value: Variant) -> bool:
	# JSON decodes integers as floats; reject fractions before playback converts them.
	return _is_number(value) and abs(float(value)) <= 9007199254740991.0 and float(value) == floor(float(value))

static func valid(replay: Variant) -> bool:
	if not replay is Dictionary or not _is_integer(replay.get("format")) or int(replay.format) != FORMAT:
		return false
	for key in ["hz", "setup", "commands", "result"]:
		if not replay.has(key):
			return false
	if not _is_integer(replay.hz) or int(replay.hz) < 10 or int(replay.hz) > 120:
		return false
	var result = replay.result
	if not result is Dictionary or not _is_integer(result.get("ticks")) or int(result.ticks) < 0 or int(result.ticks) > MAX_TICKS:
		return false
	if not _is_integer(result.get("winner")) or int(result.winner) < -1 or int(result.winner) > 2:
		return false
	if not _is_number(result.get("elapsed")) or float(result.elapsed) < 0.0 or float(result.elapsed) > 100000.0 or not result.get("state_hash") is String:
		return false
	if result.state_hash.length() != 64 or not result.state_hash.is_valid_hex_number():
		return false
	var meta = replay.get("meta", {})
	if not meta is Dictionary:
		return false
	for key in ["mode", "date", "period"]:
		if meta.has(key) and not meta[key] is String:
			return false
	if meta.has("ruleset") and not preload("res://scripts/ServerStats.gd").valid_ruleset(meta.ruleset):
		return false
	if meta.has("stage") and (not _is_integer(meta.stage) or int(meta.stage) < 1 or int(meta.stage) > 8):
		return false
	var setup = replay.setup
	if not setup is Dictionary:
		return false
	for key in ["unit_decks", "structure_decks", "campaign_levels", "base_max_hp", "base_hp", "resources"]:
		if not setup.has(key) or not setup[key] is Array or setup[key].size() != 2:
			return false
	for side in 2:
		if not setup.unit_decks[side] is Array or not setup.structure_decks[side] is Array:
			return false
		for deck in [setup.unit_decks[side], setup.structure_decks[side]]:
			for kind in deck:
				if not kind is String:
					return false
		if not BattleModel._valid_deck(setup.unit_decks[side], BattleModel.UNIT_STATS, BattleModel.REPLAY_DECK_SIZES):
			return false
		if not BattleModel._valid_deck(setup.structure_decks[side], BattleModel.STRUCTURE_STATS, BattleModel.REPLAY_DECK_SIZES):
			return false
		for key in ["campaign_levels", "base_max_hp", "base_hp", "resources"]:
			var value = setup[key][side]
			if not _is_number(value) or float(value) < 0.0 or float(value) > 100000.0:
				return false
		if not _is_integer(setup.campaign_levels[side]) or int(setup.campaign_levels[side]) > 8:
			return false
	if setup.has("modifiers"):
		if not setup.modifiers is Array or setup.modifiers.size() != 2:
			return false
		for values in setup.modifiers:
			if not BattleModel.valid_modifiers(values):
				return false
	if not replay.commands is Array or replay.commands.size() > MAX_COMMANDS:
		return false
	var last_tick := 0
	for entry in replay.commands:
		if not entry is Dictionary or not entry.has_all(["t", "s", "c", "k"]):
			return false
		if not _is_integer(entry.t) or int(entry.t) < last_tick or int(entry.t) > int(result.ticks):
			return false
		last_tick = int(entry.t)
		if not _is_integer(entry.s) or int(entry.s) < 0 or int(entry.s) > 1 or not entry.k is String or not entry.c is String:
			return false
		match String(entry.c):
			"spawn":
				if not BattleModel.UNIT_STATS.has(entry.k):
					return false
			"place":
				if not BattleModel.STRUCTURE_STATS.has(entry.k) or not _is_number(entry.get("x")):
					return false
			"stance":
				if not String(entry.k) in ["hold", "advance"] or not _is_number(entry.get("x")):
					return false
			_:
				return false
	var ai = replay.get("ai", {})
	if not ai is Dictionary:
		return false
	if not ai.is_empty() and (not _is_integer(ai.get("side")) or int(ai.side) not in [0, 1] or not _is_integer(ai.get("stage")) or int(ai.stage) < 1 or int(ai.stage) > 8):
		return false
	# The strategist (LookaheadAI) comes with its seed and every decision it made, played back instead of thought.
	if ai.has("strategist") or ai.has("moves"):
		if ai.size() != (5 if ai.has("v") else 4) or not _is_integer(ai.get("strategist")) or not ai.get("moves") is Array:
			return false
		if ai.has("v") and (not _is_integer(ai.v) or int(ai.v) < 1 or int(ai.v) > LookaheadAI.STRATEGIST_VERSION):
			return false
		if ai.moves.size() > int(result.ticks) / 15 + 2 or not ai.moves.all(func(move): return LookaheadAI.valid_move(move)):
			return false
	elif ai.size() > 2:
		return false
	var forced = replay.get("forced_end", {})
	if not forced is Dictionary:
		return false
	if not forced.is_empty() and (not _is_integer(forced.get("t")) or int(forced.t) < 0 or int(forced.t) > int(result.ticks) or not _is_integer(forced.get("winner")) or int(forced.winner) < 0 or int(forced.winner) > 2):
		return false
	if replay.has("clip"):
		var clip = replay.clip
		if not clip is Dictionary or not _is_integer(clip.get("start")) or not _is_integer(clip.get("end")):
			return false
		if int(clip.start) < 0 or int(clip.end) <= int(clip.start) or int(clip.end) > int(result.ticks) or not clip.get("title", "") is String or clip.get("title", "").length() > 80:
			return false
	if replay.has("notes") and not _valid_notes(replay.notes, replay.result):
		return false
	return true

# --- playback ----------------------------------------------------------------

class Player extends RefCounted:
	var replay: Dictionary
	var model: BattleModel
	var ai = null # ServerAI, or LookaheadAI playing its recorded decisions
	var ticks := 0
	var cursor := 0
	var dt := 1.0 / 30.0

	func _init(source: Dictionary) -> void:
		replay = source
		dt = 1.0 / float(int(source.hz))
		model = BattleModel.new()
		var setup: Dictionary = source.setup
		for side in 2:
			model.configure_deck(side, setup.unit_decks[side], setup.structure_decks[side])
			model.campaign_levels[side] = int(setup.campaign_levels[side])
			model.base_max_hp[side] = float(setup.base_max_hp[side])
			model.base_hp[side] = float(setup.base_hp[side])
			model.resources[side] = float(setup.resources[side])
			if setup.has("modifiers"):
				model.modifiers[side] = setup.modifiers[side].duplicate(true)
		var ai_info: Dictionary = source.get("ai", {})
		if ai_info.has("strategist"):
			ai = LookaheadAI.new(int(ai_info.side), setup.unit_decks[int(ai_info.side)], int(ai_info.strategist))
			ai.as_strategist(int(ai_info.get("v", 1)))
			ai.threaded = false
			ai.script_moves = ai_info.moves
		elif not ai_info.is_empty():
			ai = ServerAI.new(int(ai_info.side), int(ai_info.stage))

	func is_finished() -> bool:
		return model.winner != -1

	## Re-simulates one tick; returns false once the battle is over.
	func step() -> bool:
		if model.winner != -1:
			return false
		var commands: Array = replay.commands
		while cursor < commands.size() and int(commands[cursor].t) <= ticks:
			var entry: Dictionary = commands[cursor]
			match String(entry.c):
				"spawn": model.spawn_unit(int(entry.s), String(entry.k))
				"stance": model.set_stance(int(entry.s), String(entry.k) == "hold", float(entry.x))
				_: model.place_structure(int(entry.s), String(entry.k), float(entry.x))
			cursor += 1
		var forced: Dictionary = replay.get("forced_end", {})
		if not forced.is_empty() and ticks >= int(forced.t):
			model.winner = int(forced.winner)
			return false
		if ticks >= MAX_TICKS:
			return false
		if ai != null:
			ai.update(model, dt)
		model.tick(dt)
		ticks += 1
		return model.winner == -1

	func run_to_end() -> Dictionary:
		while step():
			pass
		return summary()

	func summary() -> Dictionary:
		return {"winner": model.winner, "ticks": ticks, "elapsed": model.elapsed, "state_hash": model.state_hash()}

static func verify(replay: Dictionary) -> Dictionary:
	if not valid(replay):
		return {"ok": false, "error": "invalid replay"}
	var played := Player.new(replay).run_to_end()
	var recorded: Dictionary = replay.result
	var matches: bool = String(played.state_hash) == String(recorded.get("state_hash", "")) and int(played.winner) == int(recorded.get("winner", -2))
	return {"ok": matches, "played": played, "recorded": recorded}

# --- clips -------------------------------------------------------------------
## A clip is the whole replay plus a window. The viewer starts at `start` and pauses at `end`, so sharing
## a 20-second moment costs no more than sharing the replay (and still verifies like any other).
static func make_clip(replay: Dictionary, center_tick: int, title: String, before: int = 300, after: int = 300) -> Dictionary:
	var total := int(replay.get("result", {}).get("ticks", 0))
	if total <= 0 or before < 0 or after < 0:
		return {}
	var start := clampi(center_tick - before, 0, maxi(0, total - 1))
	var end := clampi(center_tick + after, start + 1, maxi(start + 1, total))
	return make_range_clip(replay, start, end, title)

## Keeps the full command log to reproduce the state at the exact selected boundaries.
## Invalid boundaries are refused instead of silently sharing a different window.
static func make_range_clip(replay: Dictionary, start: int, end: int, title: String) -> Dictionary:
	if not valid(replay) or start < 0 or end <= start or end > int(replay.result.ticks):
		return {}
	var clip: Dictionary = replay.duplicate(true)
	clip["clip"] = {"start": start, "end": end, "title": title.left(80)}
	return clip

# --- notes -------------------------------------------------------------------
## Short remarks pinned to a moment ("여기서 방벽을 깔았어야 함"). Pure metadata: the simulation never reads them,
## so they do not affect verification, and they travel with the replay file and its share text.
const MAX_NOTES := 20
const MAX_NOTE_LENGTH := 40

static func _valid_notes(notes: Variant, result: Variant) -> bool:
	if not notes is Array or notes.size() > MAX_NOTES:
		return false
	var limit := MAX_TICKS
	if result is Dictionary and _is_number(result.get("ticks")):
		limit = mini(limit, int(result.ticks))
	var seen := {}
	for note in notes:
		if not note is Dictionary or not _is_integer(note.get("t")) or not note.get("text") is String:
			return false
		var text: String = note.text
		if int(note.t) < 0 or int(note.t) > limit or seen.has(int(note.t)) or text.strip_edges().is_empty() or text.length() > MAX_NOTE_LENGTH:
			return false
		for index in text.length():
			if text.unicode_at(index) < 32 or text.unicode_at(index) == 127:
				return false
		seen[int(note.t)] = true
	return true

static func notes_of(replay: Dictionary) -> Array:
	return replay.get("notes", []) if replay.get("notes") is Array else []

## Returns a copy with the note added (replacing one on the same tick). A full list or bad text returns the original.
static func with_note(replay: Dictionary, tick: int, text: String) -> Dictionary:
	var clean := text.strip_edges().left(MAX_NOTE_LENGTH)
	var notes: Array = notes_of(replay).duplicate(true)
	notes = notes.filter(func(note): return int(note.t) != tick)
	notes.append({"t": tick, "text": clean})
	notes.sort_custom(func(a, b): return int(a.t) < int(b.t))
	if clean.is_empty() or not _valid_notes(notes, replay.get("result", {})):
		return replay
	var copy: Dictionary = replay.duplicate(true)
	copy["notes"] = notes
	return copy

static func without_note(replay: Dictionary, tick: int) -> Dictionary:
	var copy: Dictionary = replay.duplicate(true)
	var notes: Array = notes_of(copy).filter(func(note): return int(note.t) != tick)
	if notes.is_empty():
		copy.erase("notes")
	else:
		copy["notes"] = notes
	return copy

## The note closest to `tick` within `tolerance` ticks, or {}.
static func nearest_note(replay: Dictionary, tick: int, tolerance: int = 90) -> Dictionary:
	var best := {}
	var best_distance := tolerance + 1
	for note in notes_of(replay):
		var distance := absi(int(note.t) - tick)
		if distance < best_distance:
			best_distance = distance
			best = note
	return best

static func clip_of(replay: Dictionary) -> Dictionary:
	return replay.get("clip", {}) if replay.get("clip") is Dictionary else {}

# --- sharing -----------------------------------------------------------------
const SHARE_PREFIX := "CATWAR-REPLAY1:"
const MAX_SHARE_CHARS := 2_000_000

## Compact single-line text (deflate + base64) that can be pasted into chat or a bug report.
static func to_share_text(replay: Dictionary) -> String:
	# Local retention choices are not part of the battle or its shared identity.
	var shared := replay.duplicate()
	shared.erase("_local_order")
	shared.erase("_local_protected")
	var raw := JSON.stringify(shared).to_utf8_buffer()
	return SHARE_PREFIX + Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_DEFLATE)) + ":" + str(raw.size())

## Parses share text back into a validated replay, or {} when it is not a good replay.
static func from_share_text(text: String) -> Dictionary:
	var cleaned := text.strip_edges()
	if cleaned.length() > MAX_SHARE_CHARS or not cleaned.begins_with(SHARE_PREFIX):
		return {}
	var parts := cleaned.trim_prefix(SHARE_PREFIX).split(":")
	if parts.size() != 2 or not parts[1].is_valid_int():
		return {}
	var raw_size := int(parts[1])
	if raw_size <= 0 or raw_size > 8 * 1024 * 1024:
		return {}
	var packed := Marshalls.base64_to_raw(parts[0])
	if packed.is_empty():
		return {}
	var raw := packed.decompress(raw_size, FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != raw_size:
		return {}
	var parsed = JSON.parse_string(raw.get_string_from_utf8())
	if not valid(parsed):
		return {}
	parsed.erase("_local_order")
	parsed.erase("_local_protected")
	return parsed

# --- storage -----------------------------------------------------------------

static func save(replay: Dictionary, name_hint: String = "") -> String:
	if not valid(replay) or DirAccess.make_dir_recursive_absolute(save_dir) != OK:
		return ""
	# Read the last committed order from disk, including after a process restart.
	# Existing files without this field retain their filename order below new saves.
	var order := 0
	for entry in _saved_entries():
		order = maxi(order, int(entry.order))
	if order >= 9007199254740991:
		return ""
	var stored := replay.duplicate()
	# New copies start unprotected; protection belongs to one existing local file.
	stored.erase("_local_protected")
	stored["_local_order"] = order + 1
	var stamp := Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "_")
	var safe := ""
	for ch in name_hint:
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "-":
			safe += ch
	var base := "%s/%s" % [save_dir, stamp]
	var hint := ("_" + safe) if safe != "" else ""
	# Keep same-second saves distinct and ordered by time, before the optional hint.
	var suffix := int(Time.get_unix_time_from_system() * 1000000.0)
	var path := "%s_%020d%s.json" % [base, suffix, hint]
	while FileAccess.file_exists(path):
		suffix += 1
		path = "%s_%020d%s.json" % [base, suffix, hint]
	if not write_file(path, stored):
		return ""
	# Clock changes or externally named files must never remove the file just saved.
	_last_saved_path = path
	_prune(path)
	return path

## Rewrites an existing replay file (used when notes change).
static func write_file(path: String, replay: Dictionary) -> bool:
	if not valid(replay):
		return false
	var stored := replay.duplicate()
	stored.erase("_local_protected")
	if FileAccess.file_exists(path):
		var existing := load_file(path)
		stored.erase("_local_order")
		if _storage_order(existing) > 0:
			stored["_local_order"] = _storage_order(existing)
		if is_protected(existing):
			stored["_local_protected"] = true
	return _commit_file(path, stored)

static func _commit_file(path: String, stored: Dictionary, fingerprint: String = "") -> bool:
	if not fingerprint.is_empty() and (not _deletion_target_error(path).is_empty() or FileAccess.get_sha256(path) != fingerprint):
		return false
	var temporary := path + ".tmp"
	var directory := DirAccess.open(path.get_base_dir())
	if directory == null or directory.is_link(temporary.get_file()) or DirAccess.dir_exists_absolute(temporary):
		return false
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(stored))
	file.flush()
	var error := file.get_error()
	file.close()
	# A protection change must never overwrite notes edited after its preview.
	if not fingerprint.is_empty() and (not _deletion_target_error(path).is_empty() or FileAccess.get_sha256(path) != fingerprint):
		DirAccess.remove_absolute(temporary)
		return false
	if error != OK or DirAccess.rename_absolute(temporary, path) != OK:
		DirAccess.remove_absolute(temporary)
		return false
	return true

static func is_protected(replay: Dictionary) -> bool:
	var value = replay.get("_local_protected", false)
	return value is bool and value

## Changes only local retention metadata; no new copy, order bump or cleanup.
static func set_protected(path: String, fingerprint: String, enabled: bool) -> Dictionary:
	var snapshot := deletion_snapshot(path)
	var result := {"ok": false, "error": String(snapshot.error)}
	if not result.error.is_empty(): return result
	if fingerprint.is_empty() or String(snapshot.fingerprint) != fingerprint:
		result.error = "확인창을 연 뒤 파일 내용이 바뀌었습니다. 보존 상태를 바꾸지 않았습니다. 취소하고 새로고침해 다시 확인하세요."
		return result
	var replay: Dictionary = snapshot.replay
	if replay.is_empty():
		result.error = "읽을 수 없는 파일의 보존 상태는 바꿀 수 없습니다. 원본은 정리 대상에서 제외됩니다."
		return result
	if enabled:
		replay["_local_protected"] = true
	else:
		replay.erase("_local_protected")
	if not _commit_file(path, replay, fingerprint):
		result.error = "보존 상태를 저장하지 못했습니다. 파일 변경·권한·저장 공간을 확인하고 새로고침 후 다시 시도하세요."
		return result
	result.ok = true
	return result

static func load_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 4 * 1024 * 1024:
		return {}
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		return {}
	return json.data if valid(json.data) else {}

## Explicit shelf deletion uses the exact file bytes, including notes and local order.
## Unreadable JSON can still be selected, but links, folders and outside paths cannot.
static func _deletion_target_error(path: String) -> String:
	if path.get_base_dir() != save_dir or path.simplify_path() != path or not path.ends_with(".json"):
		return "리플레이 보관 폴더의 파일만 삭제할 수 있습니다."
	var directory := DirAccess.open(save_dir)
	if directory == null or directory.is_link(path.get_file()) or DirAccess.dir_exists_absolute(path):
		return "선택한 파일에 접근할 수 없거나 폴더·링크로 바뀌었습니다. 취소하고 목록을 새로고침하세요."
	if not FileAccess.file_exists(path):
		return "선택한 파일이 더 이상 존재하지 않습니다. 취소하고 목록을 새로고침하세요."
	return ""

static func deletion_snapshot(path: String) -> Dictionary:
	var result := {"fingerprint": "", "replay": {}, "error": _deletion_target_error(path)}
	if not String(result.error).is_empty(): return result
	var fingerprint := FileAccess.get_sha256(path)
	if fingerprint.is_empty():
		result.error = "파일 내용을 확인하지 못했습니다. 파일 권한을 확인하고 다시 선택하세요."
		return result
	var replay := load_file(path)
	# Do not display one version and authorize deletion of another during a rewrite.
	if not _deletion_target_error(path).is_empty() or FileAccess.get_sha256(path) != fingerprint:
		result.error = "확인 중 파일 내용이 바뀌었습니다. 취소하고 목록을 새로고침하세요."
		return result
	result.fingerprint = fingerprint
	result.replay = replay
	return result

static func delete_saved(path: String, fingerprint: String) -> Dictionary:
	var result := {"ok": false, "error": _deletion_target_error(path), "retryable": false}
	if not String(result.error).is_empty(): return result
	if fingerprint.is_empty() or FileAccess.get_sha256(path) != fingerprint:
		result.error = "확인창을 연 뒤 파일 내용이 바뀌었거나 읽을 수 없게 되었습니다. 삭제하지 않았습니다. 취소하고 목록을 새로고침해 다시 확인하세요."
		return result
	# Recheck the target after hashing; never recursively remove a folder or follow a link.
	result.error = _deletion_target_error(path)
	if not String(result.error).is_empty(): return result
	if DirAccess.remove_absolute(path) != OK:
		result.error = "리플레이를 삭제하지 못했습니다. 파일 권한을 확인하고 삭제를 다시 시도하세요."
		result.retryable = true
		return result
	result.ok = true
	return result

static func _storage_order(replay: Dictionary) -> int:
	var value = replay.get("_local_order")
	return int(value) if _is_integer(value) and float(value) > 0.0 else 0

## Count-only callers can skip opening the JSON files.
static func list_saved(sort_by_order: bool = true) -> Array:
	var names: Array = []
	if not DirAccess.dir_exists_absolute(save_dir):
		return names
	for file in DirAccess.get_files_at(save_dir):
		if file.ends_with(".json"):
			names.append(save_dir + "/" + file)
	if sort_by_order:
		names = _saved_entries(names).map(func(entry): return entry.path)
	return names

static func _saved_entries(paths: Array = []) -> Array:
	if paths.is_empty():
		paths = list_saved(false)
	var entries: Array = []
	for path in paths:
		var replay := load_file(path)
		entries.append({"path": path, "order": _storage_order(replay), "readable": not replay.is_empty(), "protected": is_protected(replay)})
	entries.sort_custom(func(a, b):
		return int(a.order) > int(b.order) or (int(a.order) == int(b.order) and String(a.path) > String(b.path)))
	return entries

## Share retention selection between automatic cleanup and the manual preview.
## This only reads the shelf; it never deletes or creates a file.
static func _prune_plan(protected_path: String = "") -> Dictionary:
	# Periodic/server and manual retries must preserve the same most recent save too.
	if protected_path.is_empty() and _last_saved_path.get_base_dir() == save_dir:
		protected_path = _last_saved_path
	var readable: Array = []
	var unreadable: Array = []
	var preserved: Array = []
	for entry in _saved_entries():
		if not entry.readable:
			unreadable.append(entry.path)
		elif entry.protected:
			preserved.append(entry.path)
		else:
			readable.append(entry.path)
	if readable.has(protected_path):
		readable.erase(protected_path)
		readable.push_front(protected_path)
	return {"readable": readable, "unreadable": unreadable, "protected": preserved}

## Bind the displayed battles, notes and retention boundary to an exact deletion set.
static func cleanup_snapshot() -> Dictionary:
	var plan := _prune_plan()
	var result := {"directory": save_dir, "plan": plan, "entries": [], "kept": mini(MAX_SAVED, plan.readable.size()) + plan.protected.size(), "protected": plan.protected.size(), "unreadable": plan.unreadable.size(), "error": ""}
	for index in range(MAX_SAVED, plan.readable.size()):
		var path: String = plan.readable[index]
		var snapshot := deletion_snapshot(path)
		if not String(snapshot.error).is_empty():
			result.error = "%s\n%s" % [path.get_file(), snapshot.error]
			return result
		result.entries.append({"path": path, "fingerprint": snapshot.fingerprint, "replay": snapshot.replay})
	if _prune_plan() != plan:
		result.error = "확인 중 보관 목록이나 정리 순서가 바뀌었습니다. 삭제 대상을 다시 확인하세요."
	return result

## Never call _prune here: its newly computed set could include unapproved files.
static func cleanup_saved(snapshot: Dictionary) -> Dictionary:
	var result := {"removed": 0, "failed": [], "error": "", "retryable": false}
	if not String(snapshot.error).is_empty() or String(snapshot.directory) != save_dir or _prune_plan() != snapshot.plan:
		result.error = "확인창을 연 뒤 보관 목록이나 정리 순서가 바뀌었습니다. 삭제하지 않았습니다. 삭제 대상을 다시 확인하세요."
		return result
	# Preflight every target before deleting any: a changed note must not cause
	# unrelated files to disappear before the player learns the preview is stale.
	for entry in snapshot.entries:
		if not _deletion_target_error(String(entry.path)).is_empty() or FileAccess.get_sha256(String(entry.path)) != String(entry.fingerprint):
			result.error = "%s의 내용·메모가 바뀌었거나 파일에 접근할 수 없습니다. 삭제하지 않았습니다. 삭제 대상을 다시 확인하세요." % String(entry.path).get_file()
			return result
	if _prune_plan() != snapshot.plan:
		result.error = "파일을 확인하는 동안 보관 목록이나 정리 순서가 바뀌었습니다. 삭제하지 않았습니다. 삭제 대상을 다시 확인하세요."
		return result
	for entry in snapshot.entries:
		var deletion := delete_saved(String(entry.path), String(entry.fingerprint))
		if deletion.ok:
			result.removed += 1
		else:
			result.failed.append(entry.path)
			result.error = String(deletion.error)
			result.retryable = bool(deletion.retryable)
			if not deletion.retryable: break
	return result

## Unreadable files may contain recoverable data; leave them for explicit deletion.
## Returns actual counts so callers can distinguish a successful save from failed cleanup.
static func _prune(protected_path: String = "") -> Dictionary:
	var plan := _prune_plan(protected_path)
	var readable: Array = plan.readable
	var failed: Array = []
	var removed := 0
	for index in range(MAX_SAVED, readable.size()):
		var path: String = readable[index]
		var snapshot := deletion_snapshot(path)
		if not String(snapshot.error).is_empty():
			failed.append(path)
			continue
		# Recheck protection and contents immediately before removing a candidate.
		if snapshot.replay.is_empty() or is_protected(snapshot.replay): continue
		if delete_saved(path, String(snapshot.fingerprint)).ok:
			removed += 1
		else:
			failed.append(path)
	if not failed.is_empty():
		printerr("REPLAY_TRIM_PENDING files=%d directory=%s" % [failed.size(), save_dir])
	return {"removed": removed, "remaining": readable.size() - removed + plan.protected.size(), "unreadable": plan.unreadable.size(), "failed": failed}
