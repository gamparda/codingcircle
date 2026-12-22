extends RefCounted
## BattleFlow: screen/UI code moved out of Main.gd. `main` is the Main node; state stays on Main.

const Localization = preload("res://scripts/Localization.gd")
const BattleReplay = preload("res://scripts/BattleReplay.gd")
const ReplayAnalysis = preload("res://scripts/ReplayAnalysis.gd")
const GhostOpponent = preload("res://scripts/GhostOpponent.gd")
const DailyChallenge = preload("res://scripts/DailyChallenge.gd")
const DraftMatch = preload("res://scripts/DraftMatch.gd")
const BattleBindings = preload("res://scripts/BattleBindings.gd")
const CombatSounds = preload("res://scripts/CombatSounds.gd")
const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const LookaheadAI = preload("res://scripts/LookaheadAI.gd")

static func _reset_result(main) -> void:
	main._dismiss_stats_panel()
	# Replace the dictionary: an outgoing browser still holds its old match's state.
	main.battle_stats_state = {}
	main.battle_report_state = {}
	main.result_recorded = false
	main.result_presentation = {}
	# History belongs to the match, rather than a particular HUD instance.
	main.battle_curve = []
	main.battle_curve_samples = []
	main.battle_contested = false
	main.curve_next_elapsed = 0.0
	main.endless_run = {}
	main.expedition_run = {}
	main.cheats_used = false
	main.cheat_flags = {}

static func _start_local_ai_battle(main, stage: int = 1, reuse_deck: bool = false) -> void:
	main.ghost_context = {}
	main.daily_challenge = {}
	main.draft_context = {}
	main.local_ai_mode = true
	main.practice.reset_battle_state()
	main.practice_used_tools = not main.campaign_mode and (main.practice.unlimited or not main.practice.enemy_units.is_empty() or main.practice.speed!=1.0)
	_reset_result(main)
	main.current_ai_stage = clampi(stage, ServerAI.MIN_STAGE, ServerAI.MAX_STAGE)
	main.own_side = 0
	main.local_model = BattleModel.new()
	main.local_model.configure_campaign_growth(main.own_side, SaveData.campaign_growth_level(main.save_data) if main.campaign_mode else main.current_ai_stage - 1)
	if not reuse_deck or main.battle_preset.is_empty():
		main.battle_preset = main._active_preset().duplicate(true)
	var preset = main.battle_preset
	main.local_model.configure_deck(0, preset.units, preset.structures)
	var ai_units: Array = ServerAI.stage_unit_deck(main.current_ai_stage)
	var ai_structures: Array = ServerAI.stage_structure_deck(main.current_ai_stage)
	if not main.campaign_mode and not main.practice.enemy_units.is_empty():
		ai_units = main.practice.enemy_units; ai_structures = main.practice.enemy_structures
	main.local_model.configure_deck(1, ai_units, ai_structures)
	# The strategist (LookaheadAI) is the campaign's opponent and practice's unless switched off there.
	var strategist: bool = main.campaign_mode or main.practice.opponent == "strategist"
	var strategist_seed := randi_range(1, 1 << 30)
	if strategist:
		LookaheadAI.prepare_side(main.local_model, 1, main.current_ai_stage, main.campaign_mode)
		main.local_ai = LookaheadAI.new(1, ai_units, strategist_seed)
		main.local_ai.as_strategist()
	else:
		main.local_model.resources[1] = min(BattleModel.MAX_RESOURCE, 35.0 + float(main.current_ai_stage) * 10.0)
		main.local_model.configure_base_health(1, 300.0 + float(main.current_ai_stage) * 20.0)
		main.local_ai = ServerAI.new(1, main.current_ai_stage)
	if not main.campaign_mode: main.practice.refill(main.local_model,main.own_side)
	main._build_battle_screen()
	if not main.ai_smoke_mode and not bool(main.save_data.get("tutorial_completed", false)):
		main._begin_tutorial()
	if main.ai_smoke_mode:
		main.local_model.spawn_unit(0, String(preset.units[0]))
	main.local_step_accumulator = 0.0
	main.local_recorder = null
	# Campaign and plain practice battles are recorded; practice tools (speed, free resources, custom enemy deck) are not.
	if (main.campaign_mode or not main.practice_used_tools) and not main.ai_smoke_mode:
		var ai_info := {"side": 1, "stage": main.current_ai_stage}
		if strategist:
			# Its decisions are kept as it makes them (the replay shares the log): a replay plays them back
			# without reading ahead, and the server checks a sample of them by thinking them through itself.
			main.local_ai.log_moves = true
			ai_info.strategist = strategist_seed
			ai_info.v = LookaheadAI.STRATEGIST_VERSION
			ai_info.moves = main.local_ai.move_log
		main.local_recorder = BattleReplay.Recorder.new(main.local_model, BattleReplay.DEFAULT_HZ, {}, {"mode": "campaign" if main.campaign_mode else "practice", "stage": main.current_ai_stage})
		main.local_recorder.replay.ai = ai_info
	main._on_snapshot(main.local_model.snapshot())

## Shared start for scripted experiments (ghost battle, what-if branch): a local battle that is never
## recorded, never counted in the player's statistics and always runs at fixed 30 Hz.
static func _begin_scripted_battle(main, model: BattleModel, opponent, preset: Dictionary, context: Dictionary) -> void:
	main.ghost_context = context
	main.daily_challenge = {}
	main.draft_context = {}
	main.campaign_mode = false
	main.local_ai_mode = true
	main.practice.reset_battle_state()
	main.practice_used_tools = true
	_reset_result(main)
	main.current_ai_stage = 1
	main.own_side = 0
	main.local_model = model
	main.local_ai = opponent
	main.battle_preset = preset
	main._build_battle_screen()
	main.local_step_accumulator = 0.0
	main.local_recorder = null
	main._on_snapshot(model.snapshot())

## Play against the busiest player of a saved replay: their purchases and builds replay on schedule.
static func _start_ghost_battle(main, replay: Dictionary) -> void:
	var ghost_side := GhostOpponent.pick_side(replay)
	var mine := 1 - ghost_side
	var setup: Dictionary = replay.setup
	var model := BattleModel.new()
	model.configure_deck(0, setup.unit_decks[mine], setup.structure_decks[mine])
	model.configure_deck(1, setup.unit_decks[ghost_side], setup.structure_decks[ghost_side])
	for index in 2:
		var source := mine if index == 0 else ghost_side
		model.campaign_levels[index] = int(setup.campaign_levels[source])
		model.base_max_hp[index] = float(setup.base_max_hp[source])
		model.base_hp[index] = float(setup.base_hp[source])
		model.resources[index] = float(setup.resources[source])
	var preset := {"name": Localization.text("고스트 대전"), "units": setup.unit_decks[mine].duplicate(), "structures": setup.structure_decks[mine].duplicate()}
	_begin_scripted_battle(main, model, GhostOpponent.new(replay, ghost_side, ghost_side == 0), preset, {"mode": "ghost", "replay": replay, "tick": 0})

## "What if": continue a replay from `tick` with the human on blue; red keeps its recorded script (or its AI).
static func _start_branch_battle(main, replay: Dictionary, tick: int) -> void:
	var player := BattleReplay.Player.new(replay)
	while player.ticks < tick and player.step():
		pass
	if player.is_finished():
		return
	var opponent = player.ai if player.ai != null else GhostOpponent.new(replay, 1, false, player.ticks)
	if opponent is LookaheadAI:
		# The strategist stops playing its recorded decisions here and thinks for itself again.
		opponent.script_moves = opponent.script_moves.slice(0, opponent.script_cursor)
		opponent.threaded = true
	var setup: Dictionary = replay.setup
	var preset := {"name": Localization.text("되감기 실험"), "units": setup.unit_decks[0].duplicate(), "structures": setup.structure_decks[0].duplicate()}
	player.model.drain_combat_events()
	_begin_scripted_battle(main, player.model, opponent, preset, {"mode": "branch", "replay": replay, "tick": player.ticks})

## Today's daily challenge: fixed decks and rule twist, recorded as a replay (mode "daily") and scored.
static func _start_daily_challenge(main, period: String = "daily") -> void:
	var challenge := DailyChallenge.current(period)
	var setup := DailyChallenge.build(challenge)
	main.ghost_context = {}
	main.draft_context = {}
	main.daily_challenge = challenge
	main.campaign_mode = false
	main.local_ai_mode = true
	main.practice.reset_battle_state()
	main.practice_used_tools = false
	_reset_result(main)
	main.current_ai_stage = int(setup.stage)
	main.own_side = 0
	main.local_model = setup.model
	main.local_ai = setup.ai
	main.battle_preset = {"name": Localization.text("주간 도전" if DailyChallenge.is_weekly(challenge) else "일일 도전"), "units": challenge.units.duplicate(), "structures": challenge.structures.duplicate()}
	main._build_battle_screen()
	main.local_step_accumulator = 0.0
	main.local_recorder = BattleReplay.Recorder.new(main.local_model, BattleReplay.DEFAULT_HZ, {"side": 1, "stage": int(setup.stage)}, {"mode": "daily", "stage": int(setup.stage), "date": String(challenge.key), "modifier": String(challenge.modifier), "period": String(challenge.get("period", "daily")), "ruleset": String(challenge.ruleset)})
	main._on_snapshot(main.local_model.snapshot())

## A drafted battle: the player's drafted units and active structures against the AI's picks. Recorded as a
## replay (mode "draft"), never counted in the statistics.
static func _start_draft_battle(main, my_units: Array, enemy_units: Array, stage: int) -> void:
	var structures: Array = main._active_preset().structures.duplicate()
	var setup := DraftMatch.build(my_units, structures, enemy_units, ServerAI.stage_structure_deck(stage), stage)
	preload("res://scripts/Goals.gd").mark(main.save_data, "draft")
	main.ghost_context = {}
	main.daily_challenge = {}
	main.draft_context = {"stage": int(setup.stage), "units": my_units.duplicate(), "enemy_units": enemy_units.duplicate()}
	main.campaign_mode = false
	main.local_ai_mode = true
	main.practice.reset_battle_state()
	main.practice_used_tools = false
	_reset_result(main)
	main.current_ai_stage = int(setup.stage)
	main.own_side = 0
	main.local_model = setup.model
	main.local_ai = setup.ai
	main.battle_preset = {"name": Localization.text("드래프트"), "units": my_units.duplicate(), "structures": structures}
	main._build_battle_screen()
	main.local_step_accumulator = 0.0
	main.local_recorder = BattleReplay.Recorder.new(main.local_model, BattleReplay.DEFAULT_HZ, {"side": 1, "stage": int(setup.stage)}, {"mode": "draft", "stage": int(setup.stage)})
	main._on_snapshot(main.local_model.snapshot())

## Battles the pause menu can start over: campaign, daily/weekly challenge, ghost and what-if battles.
## (Practice has its own reset; endless, expedition and draft runs carry state between battles.)
static func can_restart_recorded(main) -> bool:
	return main.local_ai_mode and main.endless_run.is_empty() and main.expedition_run.is_empty() and main.draft_context.is_empty() \
		and (main.campaign_mode or not main.daily_challenge.is_empty() or not main.ghost_context.is_empty())

## Start the same battle over from the pause menu. The abandoned battle is discarded: no result, record,
## replay or statistics (daily and weekly challenges allow unlimited attempts, so nothing is lost or gained).
static func restart_recorded(main) -> void:
	if not can_restart_recorded(main) or main.result_shown:
		return
	main.local_recorder = null
	if not main.ghost_context.is_empty():
		_restart_context(main)
	elif not main.daily_challenge.is_empty():
		_start_daily_challenge(main, String(main.daily_challenge.get("period", "daily")))
	else:
		_start_local_ai_battle(main, main.current_ai_stage, true)

static func confirm_restart_recorded(main) -> void:
	if not can_restart_recorded(main) or main.result_shown:
		return
	var column = main._action_panel(Localization.text("처음부터 다시 할까요?"), Rect2(400, 230, 480, 270))
	var note := MultiplayerUI.label(Localization.text("지금 전투는 기록되지 않고 같은 덱으로 바로 다시 시작합니다."), 16, MultiplayerUI.MUTED)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(note)
	MultiplayerUI.button(main, column, Localization.text("처음부터 다시"), "ConfirmRestartBattle", func():
		main._dismiss_action_overlay()
		restart_recorded(main))
	MultiplayerUI.button(main, column, Localization.text("계속하기"), "CancelRestartBattle", main._dismiss_action_overlay)

static func _restart_context(main) -> void:
	var context: Dictionary = main.ghost_context
	if context.is_empty():
		return
	if String(context.mode) == "branch":
		_start_branch_battle(main, context.replay, int(context.tick))
	else:
		_start_ghost_battle(main, context.replay)

static func _on_match_found(main, side: int) -> void:
	if not main.resuming_battle_ui: _reset_result(main)
	main.resuming_battle_ui = false
	main.multiplayer_screen = ""
	main.local_ai_mode = false
	main.battle_preset = main._active_preset().duplicate(true)
	main.own_side = side
	main._build_battle_screen()
	if main.smoke_mode:
		print("CLIENT_MATCH_FOUND side=%d" % side)
		main.network.send_spawn("swordsman")

static func _on_battlefield_clicked(main, world_x: float) -> void:
	if not main._battle_purchase_block_reason().is_empty() or is_instance_valid(main.stats_overlay) or is_instance_valid(main.report_overlay) or is_instance_valid(main.action_overlay): return
	if not is_instance_valid(main.battle_view) or main.battle_view.selected_structure.is_empty() or main.placement_pending:
		return
	var kind = main.battle_view.selected_structure
	var error = main.local_model.structure_placement_error(main.own_side, kind, world_x) if main.local_ai_mode else main.battle_view.placement_error(kind, world_x)
	if not error.is_empty():
		main._show_placement_status(error)
		return
	if main.local_ai_mode:
		if not main.campaign_mode: main.practice.refill(main.local_model,main.own_side)
		if main.local_model.place_structure(main.own_side, kind, world_x):
			if main.local_recorder != null: main.local_recorder.on_place(main.own_side, kind, world_x)
			if not main.endless_run.is_empty(): preload("res://scripts/screens/EndlessFlow.gd").log_command(main, {"c": "place", "k": kind, "x": world_x})
			main._show_placement_status(Localization.text("건설 완료"))
			main.battle_view.selected_structure = ""
			main._refresh_structure_selection()
			main._tutorial_advance(1)
			main._on_snapshot(main.local_model.snapshot())
	else:
		main.placement_pending = true
		main._refresh_structure_selection()
		main._refresh_purchase_buttons(main.latest_resources)
		main.network.send_structure(kind, world_x)
		main._show_placement_status(Localization.text("서버 확인 중..."), 0.0)

static func _on_structure_placement_result(main, success: bool, error: String) -> void:
	main.placement_pending = false
	if not main.battle_active or main.local_ai_mode or not is_instance_valid(main.battle_view):
		return
	if success:
		main.battle_view.selected_structure = ""
	main._refresh_purchase_buttons(main.latest_resources)
	main._refresh_structure_selection()
	main._show_placement_status(Localization.text("건설 완료") if success else (error if not error.is_empty() else Localization.text("구조물을 설치하지 못했습니다.")))

## The purchase cards and army counts change slowly but cost most of a solo battle's frame, so the running battle
## brings them up to date this often. Anything the player does refreshes them at once.
const HUD_REFRESH_MSEC := 80

static func hud_due(main) -> bool:
	return Time.get_ticks_msec() - main.hud_refreshed_msec >= HUD_REFRESH_MSEC

## `every_frame`: the solo battle loop's own update, which leaves the cards alone until hud_due().
static func _on_snapshot(main, data: Dictionary, every_frame: bool = false) -> void:
	if not main.battle_active or not is_instance_valid(main.battle_view):
		return
	# A delayed live snapshot cannot reopen a confirmed result. New matches reset
	# this state at their start; rebuilding the same match after recovery does not.
	# An online rematch reuses the match without a new match-found event: the server
	# resets the model, so its first snapshot restarts the clock near zero.
	if not main.result_presentation.is_empty() and int(data.get("winner", -1)) == -1:
		var restarted := float(data.get("elapsed", 0.0)) < 1.0 and float(data.get("elapsed", 0.0)) <= float(main.current_snapshot.get("elapsed", 0.0))
		if not restarted or main.local_ai_mode:
			return
		_cancel_finale(main)
		_reset_result(main)
	main.current_snapshot = data
	main.battle_view.set_snapshot(data)
	preload("res://scripts/screens/BattleStance.gd").refresh(main, data)
	_sample_battle_curve(main, data)
	if main.ai_smoke_mode:
		var has_human: bool = data.get("units", []).any(func(unit): return int(unit.side) == 0)
		var has_ai: bool = data.get("units", []).any(func(unit): return int(unit.side) == 1)
		if has_human and has_ai:
			print("OFFLINE_AI_READY human_units=1 ai_units=1")
			main.get_tree().quit(0)
	if main.smoke_mode and data.get("units", []).size() > 0:
		print("CLIENT_SNAPSHOT units=%d" % data.get("units", []).size())
		main.get_tree().quit(0)
	var resources: Array = data.get("resources", [0.0, 0.0])
	var bases: Array = data.get("base_hp", [0.0, 0.0])
	var resource_cap = main.local_model.resource_capacity(main.own_side) if main.local_ai_mode and is_instance_valid(main.local_model) else BattleModel.MAX_RESOURCE
	# Spectators are not sent either side's resources.
	var spectating: bool = not main.local_ai_mode and main.network.client_is_spectator
	main.resource_label.text = Localization.text("관전 중") if spectating else "%d / %d" % [int(resources[main.own_side]), int(resource_cap)]
	var resource_bar = main.resource_label.get_meta("bar", null)
	if is_instance_valid(resource_bar):
		resource_bar.visible = not spectating
		resource_bar.max_value = resource_cap
		resource_bar.value = float(resources[main.own_side])
	# Release the purchase lock after replacing the snapshot and resource display.
	if not main.local_ai_mode and not main.network.client_reconnecting:
		main.awaiting_battle_snapshot = false
		if not main.network_paused and is_instance_valid(main.recovery_label):
			main.recovery_label.text = ""
	if not every_frame or int(data.get("winner", -1)) != -1 or hud_due(main):
		main._refresh_purchase_buttons(float(resources[main.own_side]))
	else:
		main.latest_resources = float(resources[main.own_side])
	if main.local_ai_mode and main.tutorial_step == 2 and float(resources[main.own_side]) > main.tutorial_low_resource + 0.5:
		main._tutorial_advance(2)
	var maxima: Array = data.get("base_max_hp", [BattleModel.BASE_MAX_HP, BattleModel.BASE_MAX_HP])
	main.blue_hp_bar.max_value = float(maxima[0])
	main.red_hp_bar.max_value = float(maxima[1])
	main.blue_hp_bar.value = float(bases[0])
	main.red_hp_bar.value = float(bases[1])
	main.blue_hp_label.text = "%d / %d" % [int(bases[0]), int(maxima[0])]
	main.red_hp_label.text = "%d / %d" % [int(bases[1]), int(maxima[1])]
	var pressure := BattleModel.pressure_state(data)
	var drain: Array = pressure.drain
	if main.tutorial_step == 5 and float(pressure.depth[main.own_side]) > 0.0:
		main._tutorial_advance(5) # the guide's last step: our army is past the middle
	_update_pressure_notice(main, data)
	for side in main.pressure_labels:
		var label = main.pressure_labels[side]
		if is_instance_valid(label):
			var rate := float(drain[int(side)])
			label.visible = rate >= 0.5
			label.text = Localization.text("▼ 압박 -%.0f/초") % rate if rate >= 0.5 else ""
	var elapsed_seconds := int(data.get("elapsed", 0.0))
	if main.local_ai_mode and not main.endless_run.is_empty():
		elapsed_seconds += int(main.endless_run.get("seconds_before", 0.0)) # the whole run, across resumes
	main.timer_label.text = "%02d:%02d" % [elapsed_seconds / 60, elapsed_seconds % 60]
	main._update_base_warning(data)
	var winner: int = int(data.get("winner", -1))
	if winner != -1 and not main.result_shown:
		# Progress and the finished replay must survive a disconnect or navigation
		# during the visual delay. The result screen reuses these rewards.
		var had_result: bool = not main.result_presentation.is_empty()
		main._dismiss_action_overlay()
		main._record_battle_result(winner)
		if not main.local_ai_mode and (main.awaiting_battle_snapshot or main.network.client_reconnecting):
			return
		# On recovery, a previously confirmed result can appear immediately.
		if (had_result and not main.finale_active) or not _begin_finale(main, data, winner):
			main._show_result(winner)
	elif winner == -1 and main.result_shown:
		main._dismiss_result_overlay()
		main.updater.set_safe_to_update(false)
		main._refresh_purchase_buttons(main.latest_resources)

const FINALE_TIME_SCALE := 0.35

## Record observed battle time, including the final position. A missing interval
## is not an observed lead/deficit and must not count toward a comeback award.
static func _sample_battle_curve(main, data: Dictionary) -> void:
	if not main.result_presentation.is_empty(): return
	var elapsed := float(data.get("elapsed", 0.0))
	var samples: Array = main.battle_curve_samples
	var last_elapsed := float(samples.back().seconds) if not samples.is_empty() else -1.0
	var finished := int(data.get("winner", -1)) != -1
	if elapsed < last_elapsed or (elapsed == last_elapsed and not finished): return
	if elapsed < main.curve_next_elapsed and not finished: return
	# Combat events are transient. On mid-battle entry/recovery the snapshot can
	# still prove that fighting has occurred, even when its event was missed.
	var bases: Array = data.get("base_hp", [0.0, 0.0])
	var maxima: Array = data.get("base_max_hp", [BattleModel.BASE_MAX_HP, BattleModel.BASE_MAX_HP])
	if not main.battle_contested:
		for side in 2:
			if float(bases[side]) < float(maxima[side]): main.battle_contested = true
		for group in [data.get("units", []), data.get("structures", [])]:
			for entity in group:
				if float(entity.hp) < float(entity.get("max_hp", entity.hp)): main.battle_contested = true
		for report in data.get("battle_report", []):
			if float(report.get("damage", 0.0)) > 0.0: main.battle_contested = true
	var momentum := ReplayAnalysis.momentum_from_snapshot(data) if main.battle_contested else 0.0
	var tick := roundi(elapsed * BattleReplay.DEFAULT_HZ)
	if not samples.is_empty() and tick == int(samples.back().t):
		# Surrender can finish at the very same simulation time as the last sample.
		var last_sample: Dictionary = samples.back()
		last_sample.momentum = momentum
		return
	var gap := elapsed - maxf(last_elapsed, 0.0) > 1.0
	if gap: main.battle_curve.append(null)
	# A terminal point completes the graph, but a closely spaced final snapshot
	# must not artificially lengthen the sustained-lead/deficit sample count.
	if elapsed >= main.curve_next_elapsed: main.battle_curve.append(momentum)
	samples.append({"t": tick, "seconds": elapsed, "momentum": momentum, "break_before": gap})
	main.curve_next_elapsed = elapsed + 0.5

## Cancel before replacing a view or displaying an immediate result. An old
## timer must not restore time or display a result in a newer battle.
static func _cancel_finale(main) -> void:
	main.finale_serial += 1
	if main.finale_active:
		Engine.time_scale = 1.0
	main.finale_active = false

## When a base has actually been destroyed, let it collapse in slow motion before the result appears.
## Returns true while the finale is still running (the caller must not show the result yet).
static func _begin_finale(main, data: Dictionary, winner: int) -> bool:
	if main.finale_active:
		return true
	if main.finale_seconds <= 0.0 or winner < 0 or winner > 1 or not is_instance_valid(main.battle_view):
		return false
	if float(data.get("base_hp", [1.0, 1.0])[1 - winner]) > 0.0:
		return false # surrender or disconnect: nothing was destroyed
	main.finale_active = true
	main.finale_serial += 1
	var serial: int = main.finale_serial
	var view: BattleView = main.battle_view
	main.battle_view.start_finale(1 - winner)
	Engine.time_scale = FINALE_TIME_SCALE
	main.get_tree().create_timer(main.finale_seconds, true, false, true).timeout.connect(func():
		if not is_instance_valid(main) or serial != main.finale_serial:
			return
		_cancel_finale(main)
		if not main.battle_active or main.result_shown or not is_instance_valid(view) or main.battle_view != view:
			return
		# Recovery must supply a fresh terminal snapshot before showing the result.
		if main.awaiting_battle_snapshot or main.network.client_reconnecting:
			return
		var confirmed_winner: int = int(main.current_snapshot.get("winner", -1))
		if confirmed_winner in [0, 1, 2]:
			main._show_result(confirmed_winner))
	return true

static func _on_rage_started(main, _unit_id: int) -> void:
	if DisplayServer.get_name() == "headless" or bool(main.save_data.settings.muted): return
	var now := Time.get_ticks_msec()
	if now - main.last_rage_sfx_msec < 300: return
	main.last_rage_sfx_msec = now
	if not is_instance_valid(main.rage_sfx_player):
		main.rage_sfx_player = AudioStreamPlayer.new()
		main.rage_sfx_player.name = "RageSFX"
		main.rage_sfx_player.bus = &"SFX"
		main.rage_sfx_player.volume_db = -12.0
		main.rage_sfx_player.stream = preload("res://scripts/RageSound.gd").stream()
		main.add_child(main.rage_sfx_player)
	main.rage_sfx_player.play()

static func _on_combat_events(main, events: Array) -> void:
	if not main.battle_contested and events.any(func(event): return ReplayAnalysis.CONTACT_EVENTS.has(String(event.get("type", "")))):
		main.battle_contested = true
	if main.battle_active: main._play_combat_events(events)
	if is_instance_valid(main.battle_view) and not events.is_empty():
		main.battle_view.push_combat_events(events)
		if bool(main.save_data.settings.screen_shake) and events.any(func(event): return String(event.get("type", "")) == "BASE_HIT"):
			var strength := 3.0 * float(main.save_data.settings.effect_intensity)
			var tween = main.create_tween()
			tween.tween_property(main.battle_view, "position", Vector2(strength, 88.0), 0.04)
			tween.tween_property(main.battle_view, "position", Vector2.ZERO + Vector2(0.0, 88.0), 0.08)

static func _exit_battle_to_menu(main) -> void:
	if not main.network.client_session.is_empty():
		main.network.request_session_leave.rpc_id(1)
		return
	main.battle_active = false
	main._dismiss_result_overlay()
	main._dismiss_stats_panel()
	if not main.local_ai_mode:
		main.network.disconnect_from_server()
	main.local_ai_mode = false
	main.local_model = null
	main.local_ai = null
	main.current_snapshot.clear()
	main._build_connect_screen()

static func _exit_ai_battle(main) -> void:
	if not main.local_ai_mode:
		return
	main.battle_active = false
	main.local_model = null
	main.local_ai = null
	main.current_snapshot.clear()
	main.updater.set_safe_to_update(main._client_can_update())
	main._build_ai_stage_screen(main.campaign_mode)

## Route placement keys before focused HUD controls can navigate or activate.
## Existing unmodified purchase bindings take priority; Shift always allows
## fine placement even when arrows or Home/End were rebound to purchase cards.
static func _handle_build_key(main, event: InputEventKey) -> bool:
	if not main.battle_active or not is_instance_valid(main.battle_view) or main.battle_view.selected_structure.is_empty(): return false
	if main._battle_text_has_focus() or is_instance_valid(main.stats_overlay) or is_instance_valid(main.report_overlay) or is_instance_valid(main.action_overlay): return false
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return false
	var key := event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if key not in [KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END, KEY_ENTER, KEY_KP_ENTER]: return false
	var codes: Array = main.save_data.settings.get("battle_keys", BattleBindings.DEFAULTS)
	if not event.shift_pressed and codes.has(key): return false
	if key in [KEY_ENTER, KEY_KP_ENTER] and event.pressed:
		main.build_confirm_key = key
	# Consume releases/repeated confirmations and keys during server admission
	# without letting the focused purchase button fire behind the preview.
	if not event.pressed or not main._battle_purchase_block_reason().is_empty() or main.placement_pending or main.battle_view.build_touch_index >= 0: return true
	if key in [KEY_ENTER, KEY_KP_ENTER]:
		if event.echo: return true
		if not main.battle_view.keyboard_preview_active:
			# A mouse-selected card first enters preview mode; confirmation is a
			# separate press so Enter never builds at an unseen pointer position.
			main.battle_view.begin_keyboard_build()
		else:
			main._on_battlefield_clicked(main.battle_view.keyboard_world_x)
	elif key in [KEY_HOME, KEY_END]:
		main.battle_view.jump_keyboard_build(key == KEY_END)
	else:
		main.battle_view.move_keyboard_build(-1 if key == KEY_LEFT else 1, event.shift_pressed)
	return true

static func _handle_battle_hotkey(main, event: InputEventKey) -> bool:
	if not event.pressed or event.echo or event.ctrl_pressed or event.alt_pressed or event.meta_pressed or not main._battle_purchase_block_reason().is_empty() or main._battle_text_has_focus() or is_instance_valid(main.stats_overlay) or is_instance_valid(main.report_overlay) or is_instance_valid(main.action_overlay): return false
	var key := event.physical_keycode if event.physical_keycode!=0 else event.keycode
	var codes: Array = main.save_data.settings.get("battle_keys",BattleBindings.DEFAULTS)
	if preload("res://scripts/screens/BattleStance.gd").handle_key(main, key, codes): return true
	var index := codes.find(key)
	if index<0 or index>=main.purchase_buttons.size(): return false
	var button: Button = main.purchase_buttons[index]
	if not is_instance_valid(button): return true
	if button.has_meta("unit_kind"):
		if not main.unit_purchase_hold.can_hold(main): return true
		main.unit_purchase_hold.begin_key(main, button, key)
		var limit_error: String = main._unit_production_limit_error()
		if not limit_error.is_empty():
			if not main.placement_pending: main._show_placement_status(limit_error)
			return true
	else:
		main.unit_purchase_hold.cancel()
	if button.disabled: return true
	if button.toggle_mode: button.set_pressed_no_signal(not button.button_pressed)
	button.pressed.emit()
	if button.has_meta("structure_kind") and is_instance_valid(main.battle_view) and main.battle_view.selected_structure == String(button.get_meta("structure_kind")):
		main.battle_view.begin_keyboard_build()
	return true

static func _purchase_unit(main, kind: String) -> void:
	if not main._battle_purchase_block_reason().is_empty() or float(main.client_purchase_gates.get(kind,0))>Time.get_ticks_msec(): return
	var limit_error: String = main._unit_production_limit_error()
	if not limit_error.is_empty():
		if not main.placement_pending: main._show_placement_status(limit_error)
		main._refresh_purchase_buttons(main.latest_resources)
		return
	var accepted := false
	if main.local_ai_mode:
		if not main.campaign_mode: main.practice.refill(main.local_model,main.own_side)
		accepted = main.local_model.spawn_unit(main.own_side,kind)
		if accepted and main.local_recorder != null: main.local_recorder.on_spawn(main.own_side, kind)
		if accepted and not main.endless_run.is_empty(): preload("res://scripts/screens/EndlessFlow.gd").log_command(main, {"c": "spawn", "k": kind})
		if accepted: main._tutorial_advance(0)
	else:
		main.network.send_spawn(kind); accepted = true
	if accepted:
		# Online, wait for the server's answer before the next tap counts; a solo battle's model already
		# enforces the production cooldown in battle time, at any speed.
		if not main.local_ai_mode: main.client_purchase_gates[kind] = Time.get_ticks_msec()+350
		if main.local_ai_mode:
			main._on_snapshot(main.local_model.snapshot())
		else:
			main._refresh_purchase_buttons(main.latest_resources)

static func _play_combat_events(main, events: Array) -> void:
	if DisplayServer.get_name()=="headless" or bool(main.save_data.settings.muted): return
	var played := 0
	for event in events:
		var kind := CombatSounds.event_sound(event)
		if not kind.is_empty() and main._play_battle_sound(kind):
			played += 1
			if played>=3: break

static func _play_battle_sound(main, kind: String) -> bool:
	if DisplayServer.get_name()=="headless" or bool(main.save_data.settings.muted): return false
	var now := Time.get_ticks_msec()
	if now-int(main.sound_gate.get(kind,-1000))<90: return false
	var player: AudioStreamPlayer = null
	for candidate in main.combat_sfx_players:
		if is_instance_valid(candidate) and not candidate.playing: player = candidate; break
	if player==null:
		if main.combat_sfx_players.size()>=4: return false
		player = AudioStreamPlayer.new(); player.bus = &"SFX"; player.volume_db = -16.0; main.add_child(player); main.combat_sfx_players.append(player)
	player.stream = CombatSounds.stream(kind); player.play(); main.sound_gate[kind] = now
	return true

## Tells both players, for a few seconds, that territory pressure has started (not in endless defense).
const PRESSURE_NOTICE_SECONDS := 5.0

static func _update_pressure_notice(main, data: Dictionary) -> void:
	if not is_instance_valid(main.pressure_notice):
		return
	var since := float(data.get("elapsed", 0.0)) - BattleModel.PRESSURE_START
	var shown := since >= 0.0 and since < PRESSURE_NOTICE_SECONDS and int(data.get("winner", -1)) == -1 and not data.has("shelter")
	main.pressure_notice.text = Localization.text("영토 압박 시작! 한가운데를 넘어 밀고 들어가면 상대 기지가 깎입니다") if shown else ""

static func _update_base_warning(main, data: Dictionary) -> void:
	if not is_instance_valid(main.base_warning_label): return
	var maximum: float = data.get("base_max_hp",[500.0,500.0])[main.own_side]
	var hp: float = data.get("base_hp",[500.0,500.0])[main.own_side]
	var danger = not main.network.client_is_spectator and int(data.get("winner",-1))==-1 and hp>0.0 and hp<=maximum*0.25
	main.base_warning_label.visible = danger
	var bar = main.blue_hp_bar if main.own_side==0 else main.red_hp_bar
	if is_instance_valid(bar): bar.modulate = Color("#ff8a96") if danger else Color.WHITE
	if danger and not main.base_warning_fired:
		main.base_warning_fired = true; main._play_battle_sound("warning")

static func _toggle_practice_pause(main) -> void:
	if is_instance_valid(main.local_pause_overlay):
		main._resume_local_battle()
	else:
		preload("res://scripts/screens/LocalBattlePause.gd").pause(main)

static func _restart_practice(main) -> void:
	if not main.local_ai_mode or main.campaign_mode: return
	main._start_local_ai_battle(main.current_ai_stage,true)
