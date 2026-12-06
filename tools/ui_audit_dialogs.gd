extends SceneTree
## UI audit, part 2: dialogs and screens part 1 does not reach (deck simulator, practice deck, expedition, draft,
## achievements, titles, waiting room, replay dialogs, a won battle with its report and replay, the tutorial).
## Same usage as tools/ui_audit_screens.gd; tools/ui_capture.py runs both.

var out_dir := ""
var only: PackedStringArray = [] # --only=a,b: save just the shots whose name contains one of these
var main
## The game sets its window from saved settings (touch layouts go fullscreen); --window=WxH puts a window of
## the capture size back before each shot.
var window_size := Vector2i.ZERO

func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=").split(",", false)
		elif arg.begins_with("--window="):
			var parts := arg.trim_prefix("--window=").split("x")
			window_size = Vector2i(int(parts[0]), int(parts[1]))
		elif arg == "--touch":
			load("res://scripts/ui/UIKit.gd").force_touch = true
	DirAccess.make_dir_recursive_absolute(out_dir)
	call_deferred("run")

func shot(name: String, frames: int = 8) -> void:
	if window_size != Vector2i.ZERO and (DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED or DisplayServer.window_get_size() != window_size):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(window_size)
		for i in 4:
			await process_frame
	for i in frames:
		await process_frame
	# The capture window loses focus and the game pauses itself; that overlay is not part of the screen under test.
	var auto_pause = main.get("local_pause_overlay") if main != null else null
	if is_instance_valid(auto_pause) and auto_pause.find_children("*", "Label", true, false).any(func(l): return l.text.contains("앱을 벗어나")):
		auto_pause.visible = false
		await process_frame
	if not only.is_empty() and not Array(only).any(func(part): return name.contains(part)):
		return
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])

func wait(frames: int) -> void:
	for i in frames:
		await process_frame

func press(name: String) -> bool:
	var node = main.find_child(name, true, false)
	if node is BaseButton:
		node.pressed.emit()
		return true
	print("MISSING ", name)
	return false

func run() -> void:
	var bootstrap := Control.new()
	bootstrap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bootstrap)
	main = load("res://scenes/Main.tscn").instantiate()
	bootstrap.add_child(main)
	main.updater.enabled = false
	await wait(2)
	var data: Dictionary = SaveData.default_data()
	data.tutorial_completed = true
	data.nickname = "테스터"
	data.campaign_unlocked = 4
	for stage in 3:
		data.campaign_records[stage].cleared = true
		data.campaign_records[stage].best_stars = 3 - stage % 2
		data.campaign_records[stage].attempts = 2
		data.campaign_records[stage].wins = 1
	main.save_data = data
	main._build_connect_screen()
	await wait(4)
	# Deck screen dialogs
	main._build_deck_screen()
	await wait(4)
	press("DeckSimulateButton")
	await shot("20_deck_simulator", 30)
	main._dismiss_action_overlay()
	load("res://scripts/screens/DeckScreen.gd")._show_card_info(main, "탱커", "HP 230 · 공격 5 · 사거리 34\n방어 · 먼저 맞음")
	await shot("21_deck_card_info")
	main._dismiss_action_overlay()
	# Practice enemy deck
	main._build_ai_stage_screen(false)
	await wait(4)
	main._show_practice_deck()
	await shot("22_practice_deck")
	main._dismiss_action_overlay()
	# Expedition
	main._build_solo_screen()
	await wait(2)
	load("res://scripts/screens/ExpeditionFlow.gd").choose_relic(main)
	await shot("23_expedition_relic")
	var relic = main.find_children("*", "Button", true, false).filter(func(b): return b.visible and String(b.name).begins_with("Relic"))
	if relic.is_empty():
		relic = main.find_children("*", "Button", true, false).filter(func(b): return b.visible and b.get_parent() is HBoxContainer and b.custom_minimum_size.y > 120)
	if not relic.is_empty():
		relic[0].pressed.emit()
		await shot("24_expedition_map", 12)
	# Endless
	main._build_solo_screen()
	load("res://scripts/screens/EndlessFlow.gd").show_brief(main)
	await shot("25_endless_brief")
	main._dismiss_action_overlay()
	# Draft
	main._build_draft_screen()
	await shot("26_draft")
	# Achievements, titles, goals, new features, patch notes
	main._build_achievements_screen()
	await shot("27_achievements")
	main._build_connect_screen()
	await wait(2)
	load("res://scripts/ui/TitlesScreen.gd").show(main)
	await shot("28_titles")
	main._dismiss_action_overlay()
	load("res://scripts/Goals.gd").show_list(main)
	await shot("29_goals")
	main._dismiss_action_overlay()
	main._build_patch_notes_screen()
	await shot("30_patchnotes")
	# Login gate, local play, profile recovery
	load("res://scripts/screens/LoginGate.gd").show(main)
	await shot("31_login_gate")
	main._build_connect_screen()
	await wait(2)
	load("res://scripts/screens/LocalPlayScreen.gd").show(main)
	await shot("32_local_play")
	main._dismiss_action_overlay()
	load("res://scripts/screens/ProfileRecovery.gd").show(main)
	await shot("33_profile_recovery")
	# Waiting room (offline)
	main._build_waiting_room("ABCD")
	await shot("34_waiting_room")
	# Replays: code dialog and recent battles
	main._build_replay_list()
	await wait(30)
	load("res://scripts/screens/ReplayScreens.gd")._show_code_dialog(main)
	await shot("35_replay_code")
	main._dismiss_action_overlay()
	load("res://scripts/screens/ReplayScreens.gd")._show_recent_battles(main)
	await shot("36_recent_battles")
	main._dismiss_action_overlay()
	# A battle to a result, its report, then the replay it saved
	main.campaign_mode = true
	main._start_local_ai_battle(2)
	await wait(260)
	main._purchase_unit(main.battle_preset.units[0])
	await wait(300)
	main.local_model.winner = 0
	# A two-minute battle barely starts in the audit; give the report numbers so its rows show.
	var sample := {0: {"swordsman": [36, 1699.0, 12], "shield": [3, 188.0, 2], "turret": [1, 98.0, 1], "archer": [0, 0.0, 0]}, 1: {"swordsman": [14, 1334.0, 18], "archer": [4, 2911.0, 29], "shield": [1, 0.0, 0]}}
	for side in 2:
		var report: Dictionary = main.local_model.battle_report[side]
		report.damage = 0.0; report.kills = 0
		for kind in sample[side]:
			var entry: Array = sample[side][kind]
			report.units[kind].purchased = int(entry[0]); report.units[kind].damage = float(entry[1]); report.units[kind].kills = int(entry[2])
		for row in report.units.values():
			report.damage += float(row.damage); report.kills += int(row.kills)
		report.resources_spent = 1450.0 if side == 0 else 1415.0
	main._on_snapshot(main.local_model.snapshot())
	await shot("37_result_win", 240)
	main._show_battle_report()
	await shot("38_battle_report", 20)
	main._dismiss_action_overlay()
	var dir := "user://replays"
	var files := Array(DirAccess.get_files_at(dir)).filter(func(f): return String(f).ends_with(".json"))
	files.sort()
	if not files.is_empty():
		main._play_replay(dir.path_join(files[-1]))
		await shot("39_replay_viewer", 120)
	# Tutorial
	# A first-time player's first battle shows the guide banner.
	main.save_data.tutorial_completed = false
	main.campaign_mode = true
	main._start_local_ai_battle(1)
	await shot("40_tutorial", 200)
	print("CAPTURES_DONE ", out_dir)
	quit(0)
