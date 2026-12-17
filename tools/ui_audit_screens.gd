extends SceneTree
## UI audit, part 1: the main screens and one battle, with throwaway progress kept in memory. Run it through
## tools/ui_capture.py (which also restores the user data folder afterwards), or directly:
##   godot --path . --resolution 1920x1080 --script res://tools/ui_audit_screens.gd -- --out=<dir> [--touch]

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

func shot(name: String, frames: int = 4) -> void:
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

func run() -> void:
	var bootstrap := Control.new()
	bootstrap.name = "Bootstrap"
	bootstrap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bootstrap)
	main = load("res://scenes/Main.tscn").instantiate()
	bootstrap.add_child(main)
	main.updater.enabled = false
	await wait(2)
	# Throwaway progress in memory: a mid-campaign player.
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
	await shot("01_menu")
	main._build_solo_screen()
	await shot("02_solo")
	main._build_ai_stage_screen(true)
	await shot("03_campaign")
	main._show_stage_brief(4)
	await shot("04_brief")
	main._dismiss_action_overlay()
	main._build_ai_stage_screen(false)
	await shot("05_practice")
	main._build_deck_screen()
	await shot("06_deck")
	main._build_settings_screen()
	await shot("07_settings")
	main.find_child("SettingsTab_credits", true, false).pressed.emit()
	await shot("07b_credits")
	main._build_records_screen()
	await shot("08_records")
	main._build_replay_list()
	# The shelf reads replay files over several frames; shoot the cards, not the loading bar.
	for i in 600:
		if not root.find_children("*", "", true, false).any(func(node): return node.get("_loading") == true):
			break
		await process_frame
	await shot("09_replays")
	main._build_patch_notes_screen()
	await shot("10_patchnotes")
	load("res://scripts/screens/MetaHub.gd").show(main)
	await shot("11_metahub")
	main._build_lobby_screen()
	await shot("12_lobby")
	main._build_solo_screen()
	load("res://scripts/screens/ExpeditionFlow.gd").show_brief(main)
	await shot("12b_expedition_brief", 8)
	main._build_settings_screen()
	load("res://scripts/DataReset.gd").show_confirm(main)
	await shot("12c_reset_confirm", 8)
	main._dismiss_action_overlay()
	main.campaign_mode = true
	main._start_local_ai_battle(4)
	await wait(20)
	await shot("13_battle_intro", 1)
	# The first battle's guide at its longest hints (hold order, territory pressure).
	main._begin_tutorial()
	main.tutorial_step = 3
	main._update_tutorial_hint()
	await shot("13b_tutorial_hold", 2)
	main.tutorial_step = 5
	main._update_tutorial_hint()
	await shot("13c_tutorial_pressure", 2)
	main.tutorial_step = 0
	main._finish_tutorial()
	main.save_data.tutorial_completed = true
	await wait(240)
	main._purchase_unit(main.battle_preset.units[0])
	main._purchase_unit(main.battle_preset.units[1])
	await wait(200)
	await shot("14_battle")
	preload("res://scripts/screens/BattleStance.gd").order(main, true, BattleModel.BLUE_BUILD_MIN + 150.0)
	await wait(90)
	await shot("14b_battle_hold")
	# Territory pressure: blue pushes past the middle (resources topped up so the army keeps coming).
	preload("res://scripts/screens/BattleStance.gd").order(main, false, NAN)
	for i in 90:
		main.local_model.resources[0] = 400.0
		for kind in main.battle_preset.units:
			main.local_model.spawn_unit(0, String(kind))
		await wait(20)
	# Pressure starts at 90 s: its notice, then the full rate.
	main.local_model.elapsed = BattleModel.PRESSURE_START
	await shot("14c_pressure_starts", 40)
	main.local_model.elapsed = BattleModel.PRESSURE_START + BattleModel.PRESSURE_RAMP
	await shot("14c_battle_pressure")
	# The battle reference's rules tab, scrolled to the orders and territory pressure cards.
	main._show_stats_panel()
	var browser = main.stats_overlay.find_child("BattleStatsBrowser", true, false)
	if browser != null:
		browser._select_category(2)
		await wait(2)
		var scroll: Array = browser.find_children("*", "ScrollContainer", true, false)
		if not scroll.is_empty():
			scroll[0].scroll_vertical = 100000
	await shot("14d_battle_rules")
	main._dismiss_stats_panel()
	main._toggle_practice_pause()
	await shot("15_pause")
	main._resume_local_battle()
	main._confirm_surrender()
	await shot("15b_surrender", 8)
	main._dismiss_action_overlay()
	main._show_stats_panel()
	await shot("16_stats")
	main._dismiss_stats_panel()
	await wait(5)
	main.local_model.winner = 1
	main._on_snapshot(main.local_model.snapshot())
	await wait(240)
	await shot("17_result_loss")
	print("CAPTURES_DONE ", out_dir)
	quit(0)
