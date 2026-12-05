extends Control
## Full-screen replay player. Re-simulates a saved command log with BattleReplay.Player and draws it with
## the regular BattleView. Controls: play/pause, speed, restart, a scrub bar and exit.

signal closed
signal branch_requested(tick: int)
signal notes_changed(replay: Dictionary)
signal storage_requested

const BattleReplay = preload("res://scripts/BattleReplay.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const HpBar = preload("res://scripts/ui/HpBar.gd")
const CombatSounds = preload("res://scripts/CombatSounds.gd")
const ReplayAnalysis = preload("res://scripts/ReplayAnalysis.gd")
const MomentumGraph = preload("res://scripts/ui/MomentumGraph.gd")
const ToastLabel = preload("res://scripts/ui/ToastLabel.gd")
const Report = preload("res://scripts/BattleReport.gd")
const ReportContent = preload("res://scripts/ui/BattleReportContent.gd")
const ArmyComposition = preload("res://scripts/ui/ArmyComposition.gd")
const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const SPEEDS := [0.5, 1.0, 2.0, 4.0, 8.0]
const SEEK_BATCH_TICKS := 2048
## Without threads (some web builds) seeking simulates on the main thread: the scene is frozen meanwhile, so
## most of a frame goes to it.
const SEEK_BUDGET_USEC := 12000

## A seek on a worker thread: simulates `player` toward `target` at full speed while the viewer keeps
## drawing the last scene. The viewer may move `target` while it runs (dragging the time bar); `ticks`,
## `target`, `stop` and `running` are shared under `mutex`, and `player` belongs to the worker until
## `running` is false.
class SeekJob:
	var player
	var target := 0
	var ticks := 0
	var stop := false
	var running := true
	var ended := false
	var mutex := Mutex.new()
	var thread := Thread.new()

	func _init(candidate, destination: int) -> void:
		player = candidate
		target = destination
		ticks = int(candidate.ticks)
		thread.start(_run)

	func _run() -> void:
		while true:
			mutex.lock()
			if stop or player.ticks >= target:
				running = false
				mutex.unlock()
				return
			mutex.unlock()
			var alive: bool = player.step()
			# Seeking is silent; discard per tick instead of retaining the whole trip.
			player.model.combat_events.clear()
			mutex.lock()
			ticks = player.ticks
			if not alive:
				ended = true
				running = false
				mutex.unlock()
				return
			mutex.unlock()

	## Stops the worker and waits for it (at most one tick).
	func halt() -> void:
		mutex.lock()
		stop = true
		mutex.unlock()
		thread.wait_to_finish()

static var threaded_seek := not OS.has_feature("nothreads")

var replay: Dictionary = {}
var player = null
var view: BattleView
var speed_index := 1
var paused := false
var accumulator := 0.0
var finished_shown := false
var timer_label: Label
var blue_bar: HpBar
var red_bar: HpBar
var blue_label: Label
var red_label: Label
var progress: HSlider
var play_button: Button
var speed_button: Button
var headline: Label
var end_banner: Control
var report_overlay: Control
var report_button: Button
var paused_before_report := false
var report_return_focus: Control
var sound_players: Array = []
var last_sound_msec := 0
var title_text := ""
var analysis: Dictionary = {}
var graph: MomentumGraph
var moment_toast: ToastLabel
var last_announced_tick := 0
var clip_finished := false
var note_input: LineEdit
var storage_path := ""
var notes_dirty := false
var storage_label: Label
var storage_button: Button
var discard_dialog: ConfirmationDialog
var loop_start := -1
var loop_end := -1
var loop_start_report: Array = []
var loop_end_report: Array = []
var loop_start_army: Dictionary = {}
var loop_end_army: Dictionary = {}
var report_army_visible := false
var loop_enabled := false
var loop_button: Button
var clip_button: Button
var selection_panel: PanelContainer
var selection_label: Label
var zoom_reset_button: Button
var unit_panel: PanelContainer
var inspected_id := -1
var panel_name: Label
var panel_side: Label
var panel_bar: HpBar
var panel_hp: Label
var panel_stats: Label
var seek_target := -1
var seek_player = null
var seek_job: SeekJob = null
var seek_panel: PanelContainer
var seek_label: Label
var seek_cancel_button: Button
var seek_scene_controls: Array[Button] = []
var analysis_job = null
var analysis_pending := false
var analysis_ready := false
var analysis_panel: PanelContainer
var analysis_label: Label
var analysis_button: Button
var moment_buttons: Array[Button] = []

func open(replay_data: Dictionary, title: String = "") -> void:
	replay = replay_data
	loop_start = -1
	loop_end = -1
	loop_start_report = []
	loop_end_report = []
	loop_start_army = {}
	loop_end_army = {}
	report_army_visible = false
	loop_enabled = false
	title_text = title
	# Build the playable scene before starting the independent silent analysis.
	analysis = {"samples": [], "highlights": [], "ticks": int(replay.get("result", {}).get("ticks", 0))}
	analysis_job = null
	analysis_pending = true
	analysis_ready = false
	name = "ReplayViewer"
	position = Vector2.ZERO
	size = Vector2(1280, 720)
	_build()
	_restart(true)
	var clip := BattleReplay.clip_of(replay)
	if not clip.is_empty():
		moment_toast.text = "클립 ▸ %s" % String(clip.get("title", ""))
		headline.tooltip_text = "클립 %s–%s · 길이 %s · 끝에서 멈춘 뒤 재생을 누르면 전체 전투를 이어서 봅니다." % [_report_time(int(clip.start)), _report_time(int(clip.end)), _report_time(int(clip.end) - int(clip.start))]

func _build() -> void:
	var background := ColorRect.new()
	background.color = Color("#070b13")
	background.size = size
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	view = BattleView.new()
	view.position = Vector2(0, 88)
	view.size = Vector2(1280, 492)
	view.own_side = 0
	view.interpolate_positions = false
	view.inspect_mode = true
	view.clip_contents = true
	view.unit_clicked.connect(_on_unit_clicked)
	view.zoom_changed.connect(func(zoom): zoom_reset_button.visible = zoom > 1.001)
	add_child(view)
	# Same as the live battle: all the room between the top bar and the timeline tray.
	view.set_anchor_and_offset(SIDE_RIGHT, 1.0, 0.0)
	view.set_anchor_and_offset(SIDE_BOTTOM, 1.0, -140.0)
	_build_top_bar()
	_build_bottom_bar()
	_build_unit_panel()
	zoom_reset_button = _control_button(self, "ReplayZoomReset", "확대 해제", UIKit.GOLD_DEEP, false)
	zoom_reset_button.position = Vector2(1110, 96)
	zoom_reset_button.size = Vector2(124, 34)
	zoom_reset_button.custom_minimum_size = Vector2(124, 34)
	zoom_reset_button.visible = false
	zoom_reset_button.tooltip_text = "휠로 확대한 화면을 원래대로 돌립니다 (더블클릭도 같습니다)"
	zoom_reset_button.pressed.connect(view.reset_view)
	report_button = _control_button(self, "ReplayReportButton", "전투 요약", UIKit.TEAL, false)
	report_button.position = Vector2(1110, 164)
	report_button.custom_minimum_size = Vector2(124, UIKit.TOUCH_MIN_HEIGHT if UIKit.is_touch() else 44)
	report_button.size = report_button.custom_minimum_size
	report_button.tooltip_text = "피해·처치와 현재 생존 병력·역할 구성을 비교합니다 (R 키). 시작 [ · 끝 ] 지점을 정하면 구간의 집계와 병력 증감도 확인합니다."
	report_button.pressed.connect(_show_battle_report)
	moment_toast = ToastLabel.new()
	moment_toast.name = "MomentToast"
	moment_toast.tone = UIKit.GOLD
	add_child(moment_toast)
	# Keep notifications below the storage and selection panels.
	moment_toast.place_center(640.0, 232.0)
	_build_storage_controls()
	_build_selection_controls()
	_build_seek_controls()
	_build_analysis_controls()
	_refresh_loop()
	for i in 4:
		var voice := AudioStreamPlayer.new()
		voice.bus = "SFX" if AudioServer.get_bus_index("SFX") >= 0 else "Master"
		voice.volume_db = -8.0
		add_child(voice)
		sound_players.append(voice)

func _build_seek_controls() -> void:
	seek_panel = PanelContainer.new()
	seek_panel.name = "ReplaySeekPanel"
	seek_panel.position = Vector2(300, 490)
	seek_panel.custom_minimum_size = Vector2(680, 70)
	seek_panel.z_index = 50
	seek_panel.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.box(UIKit.SURFACE, UIKit.SURFACE, UIKit.TEAL, 10), 12, 6))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	seek_label = Label.new()
	seek_label.name = "ReplaySeekStatus"
	seek_label.custom_minimum_size.x = 500
	seek_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seek_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	seek_label.add_theme_font_size_override("font_size", 15)
	seek_label.add_theme_color_override("font_color", UIKit.TEXT)
	row.add_child(seek_label)
	seek_cancel_button = _control_button(row, "ReplaySeekCancel", "탐색 취소", UIKit.DANGER, false)
	seek_cancel_button.custom_minimum_size = Vector2(140, 58)
	seek_cancel_button.tooltip_text = "탐색 전 장면으로 돌아가 멈춥니다 (Esc). 시간 막대로 다른 시점을 선택할 수도 있습니다."
	seek_cancel_button.pressed.connect(cancel_seek)
	seek_panel.add_child(row)
	add_child(seek_panel)
	seek_panel.hide()
	for node_name in ["ReplayLoopStart", "ReplayLoopEnd", "ReplayLoopToggle", "ReplayNoteButton", "ReplayNoteDeleteButton", "ReplayClipButton", "ReplayBranchButton", "ReplayReportButton"]:
		var control := find_child(node_name, true, false) as Button
		if control != null:
			seek_scene_controls.append(control)

func _build_analysis_controls() -> void:
	analysis_panel = PanelContainer.new()
	analysis_panel.name = "ReplayAnalysisPanel"
	analysis_panel.position = Vector2(18, 164)
	analysis_panel.custom_minimum_size = Vector2(510, 58)
	analysis_panel.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.box(UIKit.SURFACE, UIKit.SURFACE, UIKit.TEAL, 10), 10, 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	analysis_label = Label.new()
	analysis_label.name = "ReplayAnalysisStatus"
	analysis_label.custom_minimum_size.x = 340
	analysis_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	analysis_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	analysis_label.add_theme_font_size_override("font_size", 13)
	analysis_label.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
	analysis_label.text = "전세·주요 순간 분석 준비 중\n재생·시간 이동·메모는 계속 사용할 수 있습니다"
	row.add_child(analysis_label)
	analysis_button = _control_button(row, "ReplayAnalysisToggle", "분석 중지", UIKit.TEAL, false)
	analysis_button.custom_minimum_size = Vector2(140, 58)
	analysis_button.pressed.connect(func():
		if is_analyzing():
			cancel_analysis()
		else:
			analysis_pending = true
			analysis_label.text = "전세·주요 순간 분석 준비 중\n재생 위치와 메모는 유지됩니다"
			_refresh_analysis_controls())
	analysis_panel.add_child(row)
	add_child(analysis_panel)
	_refresh_analysis_controls()

func is_analyzing() -> bool:
	return analysis_pending or analysis_job != null

func _refresh_analysis_controls() -> void:
	for button in moment_buttons:
		button.disabled = not analysis_ready
		button.tooltip_text = "주요 순간으로 이동합니다 (N / P 키)." if analysis_ready else "전세 분석이 끝나면 사용할 수 있습니다. 시간 막대·그래프·방향키로는 지금도 이동할 수 있습니다."
	analysis_panel.visible = not analysis_ready
	analysis_button.text = "분석 중지" if is_analyzing() else "다시 분석"
	analysis_button.tooltip_text = "전세 그래프·주요 순간 분석만 중지합니다. 재생과 메모는 유지됩니다." if is_analyzing() else "전세 그래프·주요 순간을 처음부터 다시 분석합니다. 재생 위치는 바꾸지 않습니다."
	_refresh_loop()

func cancel_analysis() -> void:
	if not is_analyzing(): return
	analysis_pending = false
	analysis_job = null
	analysis_label.text = "전세·주요 순간 분석을 중지했습니다\n시간 이동·재생과 현재 장면 클립 복사는 가능합니다"
	_refresh_analysis_controls()

func _advance_analysis() -> void:
	if not is_analyzing(): return
	if analysis_pending:
		analysis_pending = false
		analysis_job = ReplayAnalysis.AnalysisJob.new(replay)
		# Initialization/validation gets its own frame; never add a tick batch to it.
		if not analysis_job.done: return
	else:
		ReplayAnalysis.advance(analysis_job)
	if not analysis_job.done:
		var total := int(replay.get("result", {}).get("ticks", 0))
		var percent := clampi(roundi(100.0 * float(analysis_job.ticks) / float(maxi(1, total))), 0, 99)
		analysis_label.text = "전세·주요 순간 분석 중 · %d%%\n%s / 기록 %s · 장면 이동을 먼저 처리합니다" % [percent, _report_time(analysis_job.ticks), _report_time(total)]
		return
	if not analysis_job.valid:
		analysis_job = null
		analysis_label.text = "전세 분석에 필요한 기록을 읽지 못했습니다\n보관 파일을 확인한 뒤 다시 시도하세요"
		_refresh_analysis_controls()
		return
	# Publish once. setup keeps notes, selection and the current/pending playhead.
	analysis = analysis_job.out
	analysis_job = null
	analysis_ready = true
	graph.setup(analysis)
	graph.set_playhead(seek_target if is_seeking() else int(player.ticks))
	var restore_focus := analysis_button.has_focus()
	_refresh_analysis_controls()
	if restore_focus:
		progress.grab_focus()

func _build_storage_controls() -> void:
	var panel := PanelContainer.new()
	panel.name = "ReplayStoragePanel"
	panel.position = Vector2(18, 96)
	panel.size = Vector2(510, 58)
	panel.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.box(UIKit.SURFACE, UIKit.SURFACE, UIKit.TEAL, 10), 10, 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	storage_label = Label.new()
	storage_label.name = "ReplayStorageStatus"
	storage_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	storage_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	storage_label.add_theme_font_size_override("font_size", 13)
	row.add_child(storage_label)
	storage_button = _control_button(row, "ReplaySaveLocal", "로컬 보관", UIKit.TEAL, false)
	storage_button.custom_minimum_size = Vector2(140, 58)
	storage_button.pressed.connect(func(): storage_requested.emit())
	panel.add_child(row)
	add_child(panel)
	set_storage_state("", false)

func _build_selection_controls() -> void:
	selection_panel = PanelContainer.new()
	selection_panel.name = "ReplaySelectionPanel"
	selection_panel.position = Vector2(544, 96)
	selection_panel.size = Vector2(548, 58)
	selection_panel.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.box(UIKit.SURFACE, UIKit.SURFACE, UIKit.TEAL, 10), 10, 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	selection_label = Label.new()
	selection_label.name = "ReplaySelectionStatus"
	selection_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	selection_label.add_theme_font_size_override("font_size", 13)
	selection_label.add_theme_color_override("font_color", UIKit.TEXT)
	row.add_child(selection_label)
	var clear := _control_button(row, "ReplaySelectionClear", "구간 해제", UIKit.TEAL, false)
	clear.custom_minimum_size = Vector2(100, 58)
	clear.tooltip_text = "시작·끝 지점과 반복을 해제합니다. 클립 복사는 다시 주변 장면을 공유합니다."
	clear.pressed.connect(clear_loop)
	selection_panel.add_child(row)
	add_child(selection_panel)

func set_storage_state(path: String, dirty: bool) -> void:
	storage_path = path
	notes_dirty = dirty
	storage_button.visible = path.is_empty() or dirty
	storage_button.text = "메모 저장 재시도" if dirty else "로컬 보관"
	storage_label.text = "메모를 저장하지 못했습니다. 나가기 전에 재시도하세요." if dirty else ("공유 리플레이 · 메모를 남기면 이 기기에 보관됩니다." if path.is_empty() else "이 기기에 보관됨 · 메모 자동 저장")
	storage_label.add_theme_color_override("font_color", UIKit.GOLD if dirty else UIKit.TEXT_MUTED)

func _request_close() -> void:
	if is_seeking():
		cancel_seek()
	if not notes_dirty:
		_close_viewer()
		return
	if not is_instance_valid(discard_dialog):
		discard_dialog = ConfirmationDialog.new()
		discard_dialog.name = "DiscardReplayNotes"
		discard_dialog.title = "저장하지 않은 메모"
		discard_dialog.dialog_text = "메모가 아직 저장되지 않았습니다.\n돌아가서 저장을 재시도하거나, 변경 내용을 버리고 나갈 수 있습니다."
		discard_dialog.ok_button_text = "저장하지 않고 나가기"
		discard_dialog.cancel_button_text = "돌아가기"
		discard_dialog.confirmed.connect(_close_viewer)
		add_child(discard_dialog)
	discard_dialog.popup_centered(Vector2i(520, 180))

func _close_viewer() -> void:
	analysis_pending = false
	analysis_job = null
	closed.emit()

func _build_top_bar() -> void:
	var top := ColorRect.new()
	top.color = Color("#090d17")
	top.size = Vector2(1280, 88)
	add_child(top)
	for side in 2:
		var color := UIKit.TEAM_BLUE if side == 0 else UIKit.TEAM_RED
		var card := PanelContainer.new()
		card.position = Vector2(18 if side == 0 else 842, 12)
		card.size = Vector2(420, 64)
		card.add_theme_stylebox_override("panel", UIKit.box(UIKit.SURFACE_HI.lerp(color, 0.10), UIKit.SURFACE.darkened(0.2), Color(color.r, color.g, color.b, 0.55), 12, 1.0, 0.6, Color(color.r, color.g, color.b, 0.35), 0.08))
		top.add_child(card)
		var inner := Control.new()
		inner.custom_minimum_size = Vector2(420, 64)
		card.add_child(inner)
		var caption := Label.new()
		caption.text = "블루 진영" if side == 0 else "레드 진영"
		caption.position = Vector2(16, 7)
		caption.add_theme_font_size_override("font_size", 13)
		caption.add_theme_color_override("font_color", color.lightened(0.25))
		inner.add_child(caption)
		var value := Label.new()
		value.position = Vector2(300, 5)
		value.size = Vector2(104, 24)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.add_theme_font_size_override("font_size", 16)
		inner.add_child(value)
		var bar := HpBar.new()
		bar.color = color
		bar.position = Vector2(16, 34)
		bar.size = Vector2(388, 16)
		inner.add_child(bar)
		if side == 0:
			blue_bar = bar
			blue_label = value
		else:
			red_bar = bar
			red_label = value
	var timer_card := PanelContainer.new()
	timer_card.position = Vector2(530, 12)
	timer_card.size = Vector2(220, 64)
	timer_card.add_theme_stylebox_override("panel", UIKit.box(UIKit.SURFACE_HI, UIKit.SURFACE.darkened(0.2), Color(1, 1, 1, 0.16), 14, 1.0, 0.6, Color(0, 0, 0, 0), 0.10))
	top.add_child(timer_card)
	var timer_inner := Control.new()
	timer_inner.custom_minimum_size = Vector2(220, 64)
	timer_card.add_child(timer_inner)
	timer_label = Label.new()
	timer_label.position = Vector2(0, 3)
	timer_label.size = Vector2(220, 40)
	timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UIKit.display(timer_label, 30, UIKit.TEXT)
	timer_inner.add_child(timer_label)
	headline = Label.new()
	headline.position = Vector2(0, 41)
	headline.size = Vector2(220, 18)
	headline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	headline.text = "리플레이"
	headline.add_theme_font_size_override("font_size", 12)
	headline.add_theme_color_override("font_color", UIKit.GOLD)
	timer_inner.add_child(headline)

func _build_bottom_bar() -> void:
	var bar := ColorRect.new()
	bar.color = Color("#090d17")
	bar.position = Vector2(0, 580)
	bar.size = Vector2(1280, 140)
	add_child(bar)
	graph = MomentumGraph.new()
	graph.name = "MomentumGraph"
	graph.position = Vector2(40, 6)
	graph.size = Vector2(950, 42)
	graph.setup(analysis)
	graph.set_notes(BattleReplay.notes_of(replay))
	graph.seek_requested.connect(request_seek)
	bar.add_child(graph)
	var loop_row := HBoxContainer.new()
	loop_row.name = "ReplayLoopRow"
	loop_row.position = Vector2(1000, 8)
	loop_row.size = Vector2(240, 34)
	loop_row.add_theme_constant_override("separation", 6)
	bar.add_child(loop_row)
	var mark_start := _control_button(loop_row, "ReplayLoopStart", "시작 [", UIKit.TEAL, false)
	mark_start.custom_minimum_size = Vector2(74, 34)
	mark_start.add_theme_font_size_override("font_size", 13)
	mark_start.tooltip_text = "지금 위치를 비교·공유·반복 구간의 시작으로 정합니다 ( [ 키 )"
	mark_start.pressed.connect(set_loop_start)
	var mark_end := _control_button(loop_row, "ReplayLoopEnd", "끝 ]", UIKit.TEAL, false)
	mark_end.custom_minimum_size = Vector2(74, 34)
	mark_end.add_theme_font_size_override("font_size", 13)
	mark_end.tooltip_text = "지금 위치를 비교·공유·반복 구간의 끝으로 정합니다 ( ] 키 )"
	mark_end.pressed.connect(set_loop_end)
	loop_button = _control_button(loop_row, "ReplayLoopToggle", "반복 L", UIKit.GOLD_DEEP, false)
	loop_button.custom_minimum_size = Vector2(74, 34)
	loop_button.add_theme_font_size_override("font_size", 13)
	loop_button.toggle_mode = true
	loop_button.tooltip_text = "정한 구간을 계속 반복합니다 ( L 키 )"
	loop_button.pressed.connect(toggle_loop)
	progress = HSlider.new()
	progress.name = "ReplayProgress"
	progress.position = Vector2(40, 50)
	progress.size = Vector2(1200, 24)
	progress.min_value = 0
	progress.max_value = maxf(1.0, float(replay.get("result", {}).get("ticks", 1)))
	progress.step = 1
	progress.value_changed.connect(_on_scrub)
	bar.add_child(progress)
	# Thirteen controls in three groups (playback · notes · share) and the exit apart on the right.
	var controls := HBoxContainer.new()
	controls.name = "ReplayControlRow"
	controls.position = Vector2(40, 80)
	controls.size = Vector2(1200, 56)
	controls.add_theme_constant_override("separation", UIKit.SPACE_M)
	bar.add_child(controls)
	var group := func(group_name: String, expand: bool) -> HBoxContainer:
		var plate := PanelContainer.new()
		plate.name = group_name
		plate.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.hud_box(UIKit.EDGE, 10), 2, 2))
		if expand: plate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		controls.add_child(plate)
		var inner := HBoxContainer.new()
		inner.add_theme_constant_override("separation", UIKit.SPACE_XS)
		plate.add_child(inner)
		return inner
	var row: HBoxContainer = group.call("ReplayPlaybackGroup", false)
	var previous := _control_button(row, "ReplayPreviousMoment", "◀ 이전 순간", UIKit.ACCENT, false)
	previous.custom_minimum_size.x = 110
	previous.pressed.connect(func(): jump_previous_moment(true))
	moment_buttons.append(previous)
	play_button = _control_button(row, "ReplayPlayPause", "일시정지", UIKit.ACCENT, true)
	play_button.custom_minimum_size.x = 100
	play_button.pressed.connect(toggle_pause)
	var next := _control_button(row, "ReplayNextMoment", "다음 순간 ▶", UIKit.ACCENT, false)
	next.custom_minimum_size.x = 110
	next.pressed.connect(func(): jump_next_moment(true))
	moment_buttons.append(next)
	var restart := _control_button(row, "ReplayRestart", "처음부터", UIKit.TEAL, false)
	restart.custom_minimum_size.x = 90
	restart.pressed.connect(func(): _restart(true))
	speed_button = _control_button(row, "ReplaySpeed", "1배속", UIKit.GOLD_DEEP, false)
	speed_button.custom_minimum_size.x = 80
	speed_button.pressed.connect(cycle_speed)
	row = group.call("ReplayNoteGroup", true)
	note_input = LineEdit.new()
	note_input.name = "ReplayNoteInput"
	note_input.placeholder_text = "이 장면에 메모..."
	note_input.max_length = BattleReplay.MAX_NOTE_LENGTH
	note_input.tooltip_text = title_text
	note_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note_input.custom_minimum_size.x = 120
	note_input.text_submitted.connect(func(_text): add_note())
	row.add_child(note_input)
	var note_button := _control_button(row, "ReplayNoteButton", "메모", UIKit.TEAL, false)
	note_button.custom_minimum_size.x = 64
	note_button.tooltip_text = "지금 장면에 메모를 남깁니다 (리플레이와 함께 저장·공유됩니다)"
	note_button.pressed.connect(add_note)
	var note_delete := _control_button(row, "ReplayNoteDeleteButton", "삭제", UIKit.DANGER, false)
	note_delete.custom_minimum_size.x = 64
	note_delete.tooltip_text = "재생 위치에서 가장 가까운 메모를 지웁니다"
	note_delete.pressed.connect(delete_note)
	row = group.call("ReplayShareGroup", false)
	clip_button = _control_button(row, "ReplayClipButton", "클립 복사", UIKit.GOLD_DEEP, false)
	clip_button.custom_minimum_size.x = 96
	clip_button.tooltip_text = "지금 장면 전후 10초를 공유용 텍스트로 복사합니다"
	clip_button.pressed.connect(copy_clip)
	var branch := _control_button(row, "ReplayBranchButton", "여기서 해보기", UIKit.TEAL, false)
	branch.custom_minimum_size.x = 130
	branch.tooltip_text = "지금 장면에서 이어서 직접 조작해 보는 되감기 실험입니다"
	branch.pressed.connect(func():
		if player != null and not is_seeking() and not player.is_finished():
			if notes_dirty:
				_toast("메모 저장을 재시도한 뒤 여기서 해보기를 눌러주세요.")
			else:
				analysis_pending = false
				analysis_job = null
				branch_requested.emit(player.ticks))
	var close := _control_button(controls, "ReplayClose", "나가기", UIKit.EDGE, false)
	close.custom_minimum_size.x = 90
	close.pressed.connect(_request_close)

func _control_button(parent: Control, node_name: String, text: String, color: Color, primary: bool) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.custom_minimum_size = Vector2(140, 48)
	UIKit.style_button(button, color, primary, 15)
	parent.add_child(button)
	return button

# ---------------------------------------------------------------- playback
func _restart(interactive: bool = false) -> void:
	_dismiss_battle_report()
	_reset_seek()
	clip_finished = false
	player = BattleReplay.Player.new(replay)
	accumulator = 0.0
	finished_shown = false
	paused = false
	if is_instance_valid(end_banner):
		end_banner.queue_free()
		end_banner = null
	view.visual_events.clear()
	last_announced_tick = 0
	view.set_snapshot(player.model.snapshot())
	_refresh_hud()
	if play_button:
		play_button.text = "일시정지"
	var clip := BattleReplay.clip_of(replay)
	if not clip.is_empty() and int(clip.start) > 0:
		if interactive:
			request_seek(int(clip.start))
		else:
			seek(int(clip.start))

## The loop only runs between two marks with start before end.
func loop_ready() -> bool:
	return loop_start >= 0 and loop_end > loop_start and loop_end <= int(replay.get("result", {}).get("ticks", 0))

func _refresh_loop() -> void:
	graph.set_loop(loop_start, loop_end, loop_enabled and loop_ready())
	if is_instance_valid(loop_button):
		loop_button.set_pressed_no_signal(loop_enabled and loop_ready())
	if is_instance_valid(report_button):
		report_button.tooltip_text = "전투 요약 (R 키) · 선택 구간 %s–%s와 누적 집계를 비교합니다. 반복을 켜지 않아도 사용할 수 있습니다." % [_report_time(loop_start), _report_time(loop_end)] if loop_ready() else "누적 생산·건설·피해·처치를 비교합니다 (R 키). 시작 [ · 끝 ] 지점을 정하면 해당 구간도 비교할 수 있습니다."
	if is_instance_valid(clip_button):
		clip_button.text = "구간 복사" if loop_start >= 0 else "클립 복사"
		clip_button.disabled = is_seeking() or (loop_start >= 0 and not loop_ready()) or int(replay.get("result", {}).get("ticks", 0)) <= 0
		if loop_ready():
			clip_button.tooltip_text = "선택 구간 %s–%s를 공유용 텍스트로 복사합니다. 가져오면 시작 지점부터 재생하고 끝에서 멈춥니다. 전체 전투와 메모도 포함됩니다." % [_report_time(loop_start), _report_time(loop_end)]
		else:
			clip_button.tooltip_text = "끝 ] 지점을 정하거나 구간 해제를 누르세요." if loop_start >= 0 else ("가까운 주요 장면(없으면 현재 위치) 전후 10초를 공유용 텍스트로 복사합니다. 시작 [ · 끝 ]으로 정확한 구간을 정할 수도 있습니다." if analysis_ready else "전세 분석 전에는 현재 위치 전후 10초를 복사합니다. 시작 [ · 끝 ]으로 정확한 구간을 정할 수도 있습니다.")
		if int(replay.get("result", {}).get("ticks", 0)) <= 0:
			clip_button.tooltip_text = "기록된 재생 구간이 없어 클립을 복사할 수 없습니다."
	if is_instance_valid(selection_panel):
		selection_panel.visible = loop_start >= 0
		selection_label.text = "선택 %s–%s · 길이 %s\n구간 복사로 공유 · 반복을 켤 필요가 없습니다" % [_report_time(loop_start), _report_time(loop_end), _report_time(loop_end - loop_start)] if loop_ready() else "구간 시작 %s\n뒤의 장면에서 끝 ]을 정하면 공유할 수 있습니다" % _report_time(loop_start)

func clear_loop() -> void:
	if is_instance_valid(report_overlay):
		return
	loop_start = -1
	loop_end = -1
	loop_start_report = []
	loop_end_report = []
	loop_start_army = {}
	loop_end_army = {}
	loop_enabled = false
	_refresh_loop()
	if not is_seeking():
		clip_button.grab_focus()
	_toast("구간을 해제했습니다 · 클립 복사는 주변 장면을 공유합니다")

## Marks the current moment as the start of the repeat segment (an end that is no longer after it is dropped).
func set_loop_start() -> void:
	if player == null or is_seeking() or is_instance_valid(report_overlay):
		return
	if player.ticks >= int(replay.get("result", {}).get("ticks", 0)):
		_toast("구간 시작은 기록된 전투 끝보다 앞이어야 합니다")
		return
	loop_start = player.ticks
	loop_start_report = player.model.battle_report.duplicate(true)
	loop_start_army = ArmyComposition.capture(player.model.units_view())
	if loop_end <= loop_start:
		loop_end = -1
		loop_end_report = []
		loop_end_army = {}
		loop_enabled = false
	_refresh_loop()
	_toast("구간 시작 ▸ %s · 뒤의 장면으로 이동해 끝 ] 지점을 정하세요" % _report_time(loop_start))

## Marks the current moment as the end of the segment; refused unless it lies after the start.
func set_loop_end() -> bool:
	if is_seeking() or is_instance_valid(report_overlay): return false
	if player == null or loop_start < 0 or player.ticks <= loop_start:
		_toast("끝 지점은 시작 지점보다 뒤여야 합니다")
		return false
	if player.ticks > int(replay.get("result", {}).get("ticks", 0)):
		_toast("끝 지점은 기록된 전투 범위 안에서 정하세요")
		return false
	loop_end = player.ticks
	loop_end_report = player.model.battle_report.duplicate(true)
	loop_end_army = ArmyComposition.capture(player.model.units_view())
	_refresh_loop()
	_toast("선택 구간 ▸ %s–%s · 구간 복사로 공유하거나 전투 요약에서 비교하세요" % [_report_time(loop_start), _report_time(loop_end)])
	return true

## Turns repeating on or off; it only turns on once both marks exist.
func toggle_loop() -> bool:
	if is_seeking():
		return loop_enabled
	if loop_enabled:
		loop_enabled = false
	elif loop_ready():
		loop_enabled = true
		if player != null and (player.ticks < loop_start or player.ticks >= loop_end):
			request_seek(loop_start)
	else:
		_toast("반복하려면 시작과 끝 지점을 먼저 정하세요")
	_refresh_loop()
	return loop_enabled

func _build_unit_panel() -> void:
	unit_panel = PanelContainer.new()
	unit_panel.name = "ReplayUnitPanel"
	unit_panel.visible = false
	unit_panel.custom_minimum_size = Vector2(250, 0)
	unit_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	unit_panel.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.box(UIKit.SURFACE_HI, UIKit.SURFACE.darkened(0.15), UIKit.EDGE, 12, 1.0, 0.5, Color(0, 0, 0, 0), 0.1), 12, 10))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	unit_panel.add_child(column)
	panel_name = Label.new()
	panel_name.add_theme_font_size_override("font_size", 17)
	column.add_child(panel_name)
	panel_side = Label.new()
	panel_side.add_theme_font_size_override("font_size", 12)
	column.add_child(panel_side)
	panel_bar = HpBar.new()
	panel_bar.show_ticks = false
	panel_bar.pulse_below = 0.0
	panel_bar.custom_minimum_size = Vector2(0, 10)
	column.add_child(panel_bar)
	panel_hp = Label.new()
	panel_hp.add_theme_font_size_override("font_size", 12)
	column.add_child(panel_hp)
	panel_stats = Label.new()
	panel_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel_stats.custom_minimum_size.x = 226
	panel_stats.add_theme_font_size_override("font_size", 12)
	panel_stats.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
	column.add_child(panel_stats)
	add_child(unit_panel)

func _on_unit_clicked(unit: Dictionary) -> void:
	if is_seeking():
		return
	inspected_id = int(unit.get("id", -1)) if not unit.is_empty() else -1
	_refresh_inspector()

func close_inspector() -> void:
	inspected_id = -1
	_refresh_inspector()

## Keeps the panel in step with the playhead: it follows its unit and closes when the unit is gone.
func _refresh_inspector() -> void:
	if not is_instance_valid(unit_panel):
		return
	if is_seeking():
		unit_panel.hide()
		return
	var found := {}
	if inspected_id >= 0:
		for unit in view.snapshot.get("units", []):
			if int(unit.id) == inspected_id:
				found = unit
				break
	if found.is_empty():
		inspected_id = -1
		unit_panel.visible = false
		return
	var kind := String(found.kind)
	var own: bool = int(found.side) == 0
	panel_name.text = String(BattleModel.UNIT_NAMES.get(kind, kind))
	panel_side.text = "블루 진영" if own else "레드 진영"
	panel_side.add_theme_color_override("font_color", (UIKit.TEAM_BLUE if own else UIKit.TEAM_RED).lightened(0.25))
	panel_bar.color = UIKit.TEAM_BLUE if own else UIKit.TEAM_RED
	panel_bar.max_value = maxf(1.0, float(found.get("max_hp", found.hp)))
	panel_bar.value = float(found.hp)
	panel_hp.text = "체력 %d / %d" % [int(found.hp), int(maxf(1.0, float(found.get("max_hp", found.hp))))]
	panel_stats.text = BattleModel.unit_stat_summary(kind)
	unit_panel.visible = true
	var lane_y := view.size.y * 0.72
	var anchor: Vector2 = view.position + view._view_transform() * Vector2(view.world_to_screen_x(float(found.x)), lane_y - 110.0)
	unit_panel.position = Vector2(clampf(anchor.x - 125.0, 8.0, 1272.0 - 250.0), clampf(anchor.y - unit_panel.size.y, 96.0, 560.0 - unit_panel.size.y))

func toggle_pause() -> void:
	if is_instance_valid(report_overlay):
		return
	paused = not paused
	play_button.text = "재생" if paused else "일시정지"

func cycle_speed() -> void:
	speed_index = (speed_index + 1) % SPEEDS.size()
	speed_button.text = ("%s배속" % str(SPEEDS[speed_index]).trim_suffix(".0"))

func _on_scrub(value: float) -> void:
	request_seek(int(value))

func is_seeking() -> bool:
	return seek_target >= 0

## UI requests are coalesced until the next frame. The displayed player stays intact
## until the destination is ready, so cancellation never needs another simulation.
func request_seek(tick: int) -> void:
	if player == null or is_queued_for_deletion():
		return
	_dismiss_battle_report()
	if not is_seeking():
		# A loop rewind can be requested just after ticking, before drawing that
		# frame. Freeze a snapshot matching the player we retain for cancellation.
		view.set_snapshot(player.model.snapshot())
		view.visual_events.clear()
		_refresh_hud()
	seek_target = clampi(tick, 0, int(replay.get("result", {}).get("ticks", 0)))
	accumulator = 0.0
	unit_panel.hide()
	for voice in sound_players:
		voice.stop()
	if is_instance_valid(end_banner):
		end_banner.hide()
	_set_seek_busy(true)
	progress.set_value_no_signal(float(seek_target))
	graph.set_playhead(seek_target)
	_refresh_seek_status()

func _set_seek_busy(busy: bool) -> void:
	if is_instance_valid(graph):
		graph.set_preparation_paused(busy)
	if is_instance_valid(seek_panel):
		seek_panel.visible = busy
	for button in seek_scene_controls:
		button.disabled = busy
	if is_instance_valid(view):
		view.set_process(not busy)
	_refresh_loop()

func _reset_seek() -> void:
	_stop_seek_job()
	seek_target = -1
	seek_player = null
	_set_seek_busy(false)

## Discard only the unfinished candidate and restore the last completed scene.
func cancel_seek() -> void:
	if not is_seeking():
		return
	var return_focus := seek_cancel_button.has_focus()
	_reset_seek()
	paused = true
	accumulator = 0.0
	play_button.text = "재생"
	if is_instance_valid(end_banner):
		end_banner.show()
	_refresh_hud()
	if return_focus:
		progress.grab_focus()
	_toast("탐색을 취소했습니다 · 이전 장면에서 멈췄습니다")

func _stop_seek_job() -> void:
	if seek_job != null:
		seek_job.halt()
		seek_job = null

func _refresh_seek_status() -> void:
	var completed: int = seek_player.ticks if seek_player != null else 0
	if seek_job != null:
		seek_job.mutex.lock()
		completed = seek_job.ticks
		seek_job.mutex.unlock()
	var percent := clampi(roundi(100.0 * float(completed) / float(maxi(1, seek_target))), 0, 99)
	seek_label.text = "장면 이동 중 · %s → %s · %d%%\n현재 화면은 이전 장면입니다 · 다른 시점을 선택하거나 취소하세요" % [_report_time(completed), _report_time(seek_target), percent]

func _advance_seek() -> void:
	if seek_target == player.ticks:
		var return_focus := seek_cancel_button.has_focus()
		_reset_seek()
		if is_instance_valid(end_banner):
			end_banner.show()
		_refresh_hud()
		if return_focus:
			progress.grab_focus()
		return
	if threaded_seek:
		_advance_seek_threaded()
		return
	# Reuse unfinished work when the new target is still ahead of it. Multiple
	# dragging events in a frame only construct a candidate for the latest target.
	if seek_player == null or seek_player.ticks > seek_target:
		seek_player = BattleReplay.Player.new(replay)
	var started := Time.get_ticks_usec()
	var steps := 0
	var reached_end := false
	while seek_player.ticks < seek_target and steps < SEEK_BATCH_TICKS:
		var running: bool = seek_player.step()
		# Seeking is silent; discard per tick instead of retaining the whole trip.
		seek_player.model.combat_events.clear()
		steps += 1
		if not running:
			reached_end = true
			break
		if Time.get_ticks_usec() - started >= SEEK_BUDGET_USEC:
			break
	if seek_player.ticks >= seek_target or reached_end:
		var return_focus := seek_cancel_button.has_focus()
		player = seek_player
		_reset_seek()
		_finish_seek()
		if return_focus:
			progress.grab_focus()
	else:
		_refresh_seek_status()

## The threaded seek: the worker gets the latest target each frame (reusing its progress while the target
## is still ahead of it) and its player becomes the viewer's once it arrives.
func _advance_seek_threaded() -> void:
	if seek_job != null:
		seek_job.mutex.lock()
		var running := seek_job.running
		var at := seek_job.ticks
		if running and at <= seek_target:
			seek_job.target = seek_target
		seek_job.mutex.unlock()
		if running and at <= seek_target:
			_refresh_seek_status()
			return
		var ended := seek_job.ended
		var candidate = seek_job.player
		seek_job.halt()
		seek_job = null
		seek_player = candidate if at <= seek_target else null
		if seek_player != null and (seek_player.ticks >= seek_target or ended):
			var return_focus := seek_cancel_button.has_focus()
			player = seek_player
			_reset_seek()
			_finish_seek()
			if return_focus:
				progress.grab_focus()
			return
	if seek_player == null or seek_player.ticks > seek_target:
		seek_player = BattleReplay.Player.new(replay)
	seek_job = SeekJob.new(seek_player, seek_target)
	_refresh_seek_status()

func _exit_tree() -> void:
	# No pending callbacks or background worker can publish after leaving the viewer.
	_stop_seek_job()
	seek_target = -1
	seek_player = null
	analysis_pending = false
	analysis_job = null

## Synchronous helper retained for programmatic callers. Interactive controls use
## request_seek() and advance the candidate within a frame budget instead.
func seek(tick: int) -> void:
	_dismiss_battle_report()
	_reset_seek()
	tick = clampi(tick, 0, int(replay.get("result", {}).get("ticks", 0)))
	player = BattleReplay.Player.new(replay)
	while player.ticks < tick and player.step():
		player.model.combat_events.clear()
	_finish_seek()

func _finish_seek() -> void:
	accumulator = 0.0
	var clip := BattleReplay.clip_of(replay)
	# Seeking back into a clip arms its end again; seeking past it lets the viewer continue.
	clip_finished = not clip.is_empty() and player.ticks >= int(clip.end)
	player.model.combat_events.clear()
	view.visual_events.clear()
	finished_shown = false
	last_announced_tick = player.ticks
	if is_instance_valid(end_banner):
		end_banner.queue_free()
		end_banner = null
	view.set_snapshot(player.model.snapshot())
	_refresh_hud()

func _process(delta: float) -> void:
	if is_queued_for_deletion():
		_stop_seek_job()
		seek_target = -1
		seek_player = null
		analysis_pending = false
		analysis_job = null
		return
	if is_seeking():
		_advance_seek()
		return
	_advance_analysis()
	if player == null or paused or is_instance_valid(report_overlay):
		return
	if _pause_at_clip_end():
		return
	if player.is_finished():
		_show_end()
		return
	var clip := BattleReplay.clip_of(replay)
	var stop_at_clip := not clip.is_empty() and not clip_finished and not (loop_enabled and loop_ready())
	accumulator += minf(delta, 0.25) * float(SPEEDS[speed_index])
	var steps := 0
	var events: Array = []
	while accumulator >= player.dt and steps < 40 and not player.is_finished():
		player.step()
		events.append_array(player.model.drain_combat_events())
		accumulator -= player.dt
		steps += 1
		if loop_enabled and loop_ready() and player.ticks >= loop_end:
			request_seek(loop_start)
			accumulator = 0.0
			return
		if stop_at_clip and player.ticks >= int(clip.end):
			break
	if steps > 0:
		_announce_between(last_announced_tick, player.ticks)
		view.set_snapshot(player.model.snapshot())
		if not events.is_empty():
			view.push_combat_events(events)
			_play_sounds(events)
		_refresh_hud()
	_pause_at_clip_end()

func _pause_at_clip_end() -> bool:
	var clip := BattleReplay.clip_of(replay)
	if clip.is_empty() or clip_finished or (loop_enabled and loop_ready()) or player.ticks < int(clip.end):
		return false
	clip_finished = true
	paused = true
	accumulator = 0.0
	play_button.text = "재생"
	moment_toast.text = "클립 끝 ▸ %s · 재생을 누르면 이어서 봅니다" % _report_time(int(clip.end))
	return true

## Shows a toast for every highlight the playhead just passed.
func _announce_between(from_tick: int, to_tick: int) -> void:
	for note in BattleReplay.notes_of(replay):
		if int(note.t) > from_tick and int(note.t) <= to_tick:
			_toast("메모 ▸ %s" % String(note.text))
	for item in analysis.get("highlights", []):
		if int(item.tick) > from_tick and int(item.tick) <= to_tick:
			moment_toast.text = String(item.text)
			get_tree().create_timer(3.0).timeout.connect(func():
				if is_instance_valid(moment_toast) and moment_toast.text == String(item.text):
					moment_toast.text = "")
	last_announced_tick = to_tick

func _toast(text: String) -> void:
	moment_toast.text = text
	get_tree().create_timer(3.0).timeout.connect(func():
		if is_instance_valid(moment_toast) and moment_toast.text == text:
			moment_toast.text = "")

## Pins the text in the input box to the current moment. Returns whether a note was added.
func add_note() -> bool:
	var text := note_input.text.strip_edges()
	if text.is_empty() or player == null or is_seeking():
		return false
	var updated := BattleReplay.with_note(replay, player.ticks, text)
	if updated == replay:
		_toast("메모를 더 남길 수 없습니다")
		return false
	replay = updated
	note_input.text = ""
	graph.set_notes(BattleReplay.notes_of(replay))
	_toast("메모를 남겼습니다 ▸ %s" % text)
	notes_changed.emit(replay)
	return true

## Removes the note nearest to the playhead. Returns whether one was removed.
func delete_note() -> bool:
	if is_seeking():
		return false
	var note := BattleReplay.nearest_note(replay, player.ticks if player != null else 0)
	if note.is_empty():
		return false
	replay = BattleReplay.without_note(replay, int(note.t))
	graph.set_notes(BattleReplay.notes_of(replay))
	_toast("메모를 지웠습니다")
	notes_changed.emit(replay)
	return true

## A completed selection takes priority over the nearby-highlight clip, even outside the selection.
func copy_clip() -> String:
	if player == null or is_seeking() or is_instance_valid(report_overlay):
		return ""
	if loop_start >= 0 and not loop_ready():
		_toast("끝 ] 지점을 정하거나 구간 해제를 누른 뒤 복사하세요")
		return ""
	var clip: Dictionary = {}
	if loop_ready():
		clip = BattleReplay.make_range_clip(replay, loop_start, loop_end, "%s–%s 선택 구간" % [_report_time(loop_start), _report_time(loop_end)])
	else:
		clip = _nearby_clip()
	if clip.is_empty():
		_toast("공유할 구간이 없습니다. 기록된 전투 범위 안에서 시작·끝을 정하세요.")
		return ""
	var text := BattleReplay.to_share_text(clip)
	DisplayServer.clipboard_set(text)
	_toast("클립을 복사했습니다 ▸ %s–%s · 가져오면 이 구간부터 재생합니다" % [_report_time(int(clip.clip.start)), _report_time(int(clip.clip.end))])
	return text

func _nearby_clip() -> Dictionary:
	var center: int = player.ticks
	var title := "%d:%02d 부근" % [int(player.model.elapsed) / 60, int(player.model.elapsed) % 60]
	var hz := int(replay.get("hz", BattleReplay.DEFAULT_HZ))
	var best := hz * 20
	for item in analysis.get("highlights", []):
		var distance := absi(int(item.tick) - player.ticks)
		if distance < best:
			best = distance
			center = int(item.tick)
			title = String(item.text)
	return BattleReplay.make_clip(replay, center, title, hz * 10, hz * 10)

func jump_next_moment(interactive: bool = false) -> void:
	if not analysis_ready:
		_toast("전세 분석이 끝나면 주요 순간으로 이동할 수 있습니다 · 시간 막대를 이용하세요")
		return
	var current := seek_target if is_seeking() else int(player.ticks)
	var lead := int(replay.get("hz", BattleReplay.DEFAULT_HZ)) # land one recorded second before the moment
	var item := ReplayAnalysis.next_after(analysis.get("highlights", []), current + lead)
	if not item.is_empty():
		if interactive:
			request_seek(maxi(0, int(item.tick) - lead))
		else:
			seek(maxi(0, int(item.tick) - lead))

func jump_previous_moment(interactive: bool = false) -> void:
	if not analysis_ready:
		_toast("전세 분석이 끝나면 주요 순간으로 이동할 수 있습니다 · 시간 막대를 이용하세요")
		return
	var current := seek_target if is_seeking() else int(player.ticks)
	var lead := int(replay.get("hz", BattleReplay.DEFAULT_HZ))
	var item := ReplayAnalysis.previous_before(analysis.get("highlights", []), current + lead)
	var target := maxi(0, int(item.tick) - lead) if not item.is_empty() else 0
	if interactive:
		request_seek(target)
	else:
		seek(target)

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if is_instance_valid(report_overlay):
		get_viewport().set_input_as_handled()
		return
	match event.keycode:
		KEY_SPACE: toggle_pause()
		KEY_RIGHT: request_seek((seek_target if is_seeking() else int(player.ticks)) + int(replay.get("hz", BattleReplay.DEFAULT_HZ)) * 5)
		KEY_LEFT: request_seek((seek_target if is_seeking() else int(player.ticks)) - int(replay.get("hz", BattleReplay.DEFAULT_HZ)) * 5)
		KEY_N: jump_next_moment(true)
		KEY_BRACKETLEFT: set_loop_start()
		KEY_BRACKETRIGHT: set_loop_end()
		KEY_L: toggle_loop()
		KEY_ESCAPE: close_inspector()
		KEY_P: jump_previous_moment(true)
		KEY_R: _show_battle_report()

# Modal navigation runs before the focused control or playback shortcuts consume it.
func _input(event: InputEvent) -> void:
	if is_seeking() and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel_seek()
		get_viewport().set_input_as_handled()
		return
	if not is_instance_valid(report_overlay) or not event is InputEventKey or not event.pressed:
		return
	if event.keycode == KEY_ESCAPE:
		_dismiss_battle_report()
		get_viewport().set_input_as_handled()
		return
	var scroll := report_overlay.find_child("ReplayReportScroll", true, false) as ScrollContainer
	var page := maxi(48, roundi(scroll.size.y * 0.8))
	match event.keycode:
		KEY_PAGEUP: scroll.scroll_vertical = maxi(0, scroll.scroll_vertical - page)
		KEY_PAGEDOWN: scroll.scroll_vertical += page
		KEY_HOME: scroll.scroll_vertical = 0
		KEY_END: scroll.scroll_vertical = roundi(scroll.get_v_scroll_bar().max_value)
		KEY_UP, KEY_DOWN:
			if not scroll.has_focus():
				return
			scroll.scroll_vertical = maxi(0, scroll.scroll_vertical + (48 if event.keycode == KEY_DOWN else -48))
		_: return
	get_viewport().set_input_as_handled()

func _show_battle_report() -> void:
	if player == null or is_seeking() or is_instance_valid(report_overlay) or not Report.valid(player.model.battle_report):
		return
	var reports: Array = player.model.battle_report.duplicate(true)
	var interval_reports: Array = Report.interval(loop_start_report, loop_end_report) if loop_ready() else []
	var current_tick: int = player.ticks
	var start_tick := loop_start
	var end_tick := loop_end
	paused_before_report = paused
	report_return_focus = get_viewport().gui_get_focus_owner()
	paused = true
	play_button.text = "재생"
	close_inspector()
	report_overlay = ColorRect.new()
	report_overlay.name = "ReplayReportOverlay"
	report_overlay.color = Color(0.02, 0.03, 0.05, 0.97)
	report_overlay.size = size
	report_overlay.z_index = 150
	# Freeze counts with the report; switching scopes never reads a later playhead.
	report_overlay.set_meta("current_army", ArmyComposition.capture(player.model.units_view()))
	report_overlay.set_meta("start_army", loop_start_army.duplicate(true))
	report_overlay.set_meta("end_army", loop_end_army.duplicate(true))
	add_child(report_overlay)
	var content := MultiplayerUI.panel(self, report_overlay, "ReplayReportPanel", Rect2(80, 40, 1120, 640))
	var title := MultiplayerUI.label("", 28, MultiplayerUI.GOLD)
	title.name = "ReplayReportTitle"
	content.add_child(title)
	var scope_controls := HBoxContainer.new()
	scope_controls.name = "ReplayReportScopeControls"
	scope_controls.add_theme_constant_override("separation", 12)
	content.add_child(scope_controls)
	var group := ButtonGroup.new()
	for selected in [false, true]:
		var button := _control_button(scope_controls, "ReplayReportInterval" if selected else "ReplayReportCumulative", "선택 구간" if selected else "현재까지 누적", UIKit.TEAL, false)
		button.custom_minimum_size = Vector2(180, UIKit.TOUCH_MIN_HEIGHT if UIKit.is_touch() else 44)
		button.toggle_mode = true
		button.button_group = group
		button.disabled = selected and interval_reports.is_empty()
		button.set_pressed_no_signal(selected == (not interval_reports.is_empty()))
		button.tooltip_text = "시작 [ · 끝 ] 지점을 정하면 반복을 켜지 않아도 구간 집계를 볼 수 있습니다." if selected else "요약을 연 장면까지의 누적 집계입니다."
		button.pressed.connect(func(): _render_report_scope(interval_reports if selected else reports, start_tick if selected else 0, end_tick if selected else current_tick, selected))
	var view_controls := HBoxContainer.new()
	view_controls.name = "ReplayReportViewControls"
	view_controls.add_theme_constant_override("separation", 12)
	content.add_child(view_controls)
	var view_group := ButtonGroup.new()
	for army in [false, true]:
		var button := _control_button(view_controls, "ReplayReportArmy" if army else "ReplayReportContribution", "생존 병력" if army else "피해·처치", UIKit.TEAL, false)
		button.custom_minimum_size = Vector2(180, UIKit.TOUCH_MIN_HEIGHT if UIKit.is_touch() else 44)
		button.toggle_mode = true
		button.button_group = view_group
		button.set_pressed_no_signal(army == report_army_visible)
		button.tooltip_text = "현재 시점 또는 선택 구간 끝의 역할·종류별 생존 수와 시작 대비 증감을 확인합니다." if army else "기존 자원·건설·피해·처치와 병력별 기여도를 확인합니다."
		button.pressed.connect(_set_report_view.bind(army))
	var notice := MultiplayerUI.label("", 13, MultiplayerUI.MUTED)
	notice.name = "ReplayReportNotice"
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(notice)
	var scroll := ScrollContainer.new()
	scroll.name = "ReplayReportScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.scroll_deadzone = 16
	scroll.focus_mode = Control.FOCUS_ALL
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	content.add_child(scroll)
	var body := VBoxContainer.new()
	body.name = "ReplayReportBody"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	scroll.add_child(body)
	var close := _control_button(content, "CloseReplayReportButton", "닫기", UIKit.TEAL, false)
	close.custom_minimum_size.y = UIKit.TOUCH_MIN_HEIGHT if UIKit.is_touch() else 44
	close.pressed.connect(_dismiss_battle_report)
	_render_report_scope(interval_reports if not interval_reports.is_empty() else reports, start_tick if not interval_reports.is_empty() else 0, end_tick if not interval_reports.is_empty() else current_tick, not interval_reports.is_empty())
	scroll.grab_focus.call_deferred()

func _report_time(tick: int) -> String:
	var seconds := float(tick) / float(int(replay.hz))
	return "%02d:%05.2f" % [int(seconds) / 60, fmod(seconds, 60.0)]

func _render_report_scope(reports: Array, start_tick: int, end_tick: int, selected: bool) -> void:
	if not is_instance_valid(report_overlay): return
	var scroll := report_overlay.find_child("ReplayReportScroll", true, false) as ScrollContainer
	var body := report_overlay.find_child("ReplayReportBody", true, false) as VBoxContainer
	report_overlay.set_meta("selected_scope", selected)
	report_overlay.set_meta("scope_start", start_tick)
	report_overlay.set_meta("scope_end", end_tick)
	_refresh_report_heading()
	for child in body.get_children():
		body.remove_child(child)
		child.queue_free()
	var contribution := VBoxContainer.new()
	contribution.name = "ReplayReportContributionBody"
	contribution.add_theme_constant_override("separation", 12)
	body.add_child(contribution)
	ReportContent.populate(contribution, reports, ["블루 진영", "레드 진영"])
	var army := VBoxContainer.new()
	army.name = "ReplayReportArmyBody"
	army.add_theme_constant_override("separation", 12)
	body.add_child(army)
	ArmyComposition.populate(army, report_overlay.get_meta("end_army") if selected else report_overlay.get_meta("current_army"), report_overlay.get_meta("start_army") if selected else {})
	contribution.visible = not report_army_visible
	army.visible = report_army_visible
	scroll.scroll_vertical = 0
	_refresh_report_focus()

func _set_report_view(army: bool) -> void:
	if not is_instance_valid(report_overlay): return
	report_army_visible = army
	var body := report_overlay.find_child("ReplayReportBody", true, false) as VBoxContainer
	body.get_node("ReplayReportContributionBody").visible = not army
	body.get_node("ReplayReportArmyBody").visible = army
	_refresh_report_heading()
	var scroll := report_overlay.find_child("ReplayReportScroll", true, false) as ScrollContainer
	scroll.scroll_vertical = 0
	_refresh_report_focus()

func _refresh_report_heading() -> void:
	var title := report_overlay.find_child("ReplayReportTitle", true, false) as Label
	var notice := report_overlay.find_child("ReplayReportNotice", true, false) as Label
	var current := report_overlay.find_child("ReplayReportCumulative", true, false) as Button
	var selected: bool = report_overlay.get_meta("selected_scope", false)
	var start_tick: int = report_overlay.get_meta("scope_start", 0)
	var end_tick: int = report_overlay.get_meta("scope_end", 0)
	current.text = "현재 시점" if report_army_visible else "현재까지 누적"
	current.tooltip_text = "요약을 연 장면의 생존 병력입니다." if report_army_visible else "요약을 연 장면까지의 누적 집계입니다."
	if report_army_visible:
		title.text = "병력 구성 · %s–%s 구간" % [_report_time(start_tick), _report_time(end_tick)] if selected else "병력 구성 · %s 시점" % _report_time(end_tick)
		notice.text = "선택한 시작·끝 장면의 생존 병력을 비교합니다. 재생 위치와 관계없이 지정한 두 시점을 사용합니다." if selected else "요약을 연 장면의 생존 병력입니다. 다른 시점을 보려면 닫은 뒤 시간 막대로 이동하세요. 시작 [ · 끝 ]으로 구간 증감도 비교합니다."
	else:
		title.text = "전투 요약 · %s–%s 구간" % [_report_time(start_tick), _report_time(end_tick)] if selected else "전투 요약 · %s까지 누적" % _report_time(end_tick)
		notice.text = "선택 구간에서 새로 발생한 집계입니다. 시작 이전에 생산된 병력도 구간 내 피해·처치를 기여합니다. 비중은 이 구간의 진영 합계 기준입니다." if selected else "처음부터 요약을 연 장면까지의 누적 집계입니다. 클립 시작 전의 전투도 포함합니다. 구간 비교는 시작 [ · 끝 ] 지점을 먼저 정하세요."
	notice.text += " 현재 규칙으로 재현한 수치이며 기록 당시와 다를 수 있습니다."

func _refresh_report_focus() -> void:
	var scroll := report_overlay.find_child("ReplayReportScroll", true, false) as ScrollContainer
	var body := report_overlay.find_child("ReplayReportBody", true, false) as VBoxContainer
	var close := report_overlay.find_child("CloseReplayReportButton", true, false) as Button
	# Tab and directional navigation stay in the modal, away from playback controls.
	var focusable: Array[Control] = [report_overlay.find_child("ReplayReportCumulative", true, false) as Button]
	var interval_button := report_overlay.find_child("ReplayReportInterval", true, false) as Button
	if not interval_button.disabled: focusable.append(interval_button)
	focusable.append_array([
		report_overlay.find_child("ReplayReportContribution", true, false) as Button,
		report_overlay.find_child("ReplayReportArmy", true, false) as Button, scroll])
	if not report_army_visible:
		focusable.append_array([
			body.get_node("ReplayReportContributionBody/BattleReportMetricControls/BattleReportMetric_damage") as Button,
			body.get_node("ReplayReportContributionBody/BattleReportMetricControls/BattleReportMetric_kills") as Button])
	focusable.append(close)
	for index in focusable.size():
		var node := focusable[index]
		var previous := node.get_path_to(focusable[(index + focusable.size() - 1) % focusable.size()])
		var next := node.get_path_to(focusable[(index + 1) % focusable.size()])
		node.focus_previous = previous
		node.focus_next = next
		node.focus_neighbor_top = previous
		node.focus_neighbor_left = previous
		node.focus_neighbor_bottom = next
		node.focus_neighbor_right = next

func _dismiss_battle_report() -> void:
	if not is_instance_valid(report_overlay):
		return
	# Detach immediately before playback or seeking can build a new screen.
	remove_child(report_overlay)
	report_overlay.queue_free()
	report_overlay = null
	paused = paused_before_report
	play_button.text = "재생" if paused else "일시정지"
	if is_instance_valid(report_return_focus) and report_return_focus.is_visible_in_tree():
		report_return_focus.grab_focus()
	else:
		report_button.grab_focus()
	report_return_focus = null

func _play_sounds(events: Array) -> void:
	var now := Time.get_ticks_msec()
	if now - last_sound_msec < 45 or float(SPEEDS[speed_index]) > 2.0:
		return
	for event in events:
		var kind := CombatSounds.event_sound(event)
		if kind == "":
			continue
		for voice in sound_players:
			if not voice.playing:
				voice.stream = CombatSounds.stream(kind)
				voice.play()
				last_sound_msec = now
				return

func _refresh_hud() -> void:
	var model: BattleModel = player.model
	var seconds := int(model.elapsed)
	timer_label.text = "%02d:%02d" % [seconds / 60, seconds % 60]
	blue_bar.max_value = float(model.base_max_hp[0])
	red_bar.max_value = float(model.base_max_hp[1])
	blue_bar.value = float(model.base_hp[0])
	red_bar.value = float(model.base_hp[1])
	blue_label.text = "%d / %d" % [int(model.base_hp[0]), int(model.base_max_hp[0])]
	red_label.text = "%d / %d" % [int(model.base_hp[1]), int(model.base_max_hp[1])]
	progress.set_value_no_signal(float(player.ticks))
	_refresh_inspector()
	graph.set_playhead(player.ticks)

func _show_end() -> void:
	if finished_shown:
		return
	finished_shown = true
	var winner: int = player.model.winner
	var banner := Label.new()
	banner.name = "ReplayEndBanner"
	banner.text = "무승부" if winner == 2 else ("블루 승리" if winner == 0 else "레드 승리")
	banner.size = Vector2(1280, 90)
	banner.position = Vector2(0, 250)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var tone := UIKit.TEAM_BLUE if winner == 0 else (UIKit.TEAM_RED if winner == 1 else UIKit.TEXT_MUTED)
	UIKit.display(banner, 64, tone.lightened(0.35))
	banner.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	banner.add_theme_constant_override("outline_size", 12)
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.z_index = 30
	add_child(banner)
	end_banner = banner
	UIKit.reveal(banner, 0.4, 14.0)
	var summary := _control_button(banner, "ReplayEndReportButton", "전투 요약", UIKit.TEAL, true)
	summary.position = Vector2(540, 104)
	summary.custom_minimum_size = Vector2(200, 52)
	summary.size = summary.custom_minimum_size
	summary.pressed.connect(_show_battle_report)
