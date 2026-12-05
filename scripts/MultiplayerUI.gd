extends RefCounted

const UIKit = preload("res://scripts/ui/UIKit.gd")

const INK := Color("#1e1610")
const EDGE := Color("#6a5540")
const MUTED := Color("#c4ad8e")
const GOLD := Color("#f3c56a")

static func label(text: String, size: int = 16, color: Color = Color.WHITE) -> Label:
	var node := Label.new(); node.text = text
	node.add_theme_font_size_override("font_size",size)
	node.add_theme_color_override("font_color",color)
	if size >= 24: node.add_theme_font_override("font",UIKit.display_font())
	return node

static func panel(main, parent: Node, name: String, bounds: Rect2, padding: int = 24) -> VBoxContainer:
	var box := PanelContainer.new(); box.name = name; box.position = bounds.position; box.size = bounds.size
	box.set_meta("design_rect", bounds) # ResponsiveLayout: place by the intended rectangle, not the settling size
	# The lobby's iron-bound board (its rim drawn just outside the bounds).
	var frame := UIKit.frame_box().duplicate() as StyleBoxTexture
	frame.content_margin_left = padding; frame.content_margin_right = padding
	frame.content_margin_top = padding; frame.content_margin_bottom = padding + 20 # the bottom rim is the heavier one
	box.add_theme_stylebox_override("panel",frame); parent.add_child(box)
	UIKit.reveal(box,0.28,10.0)
	var content := VBoxContainer.new(); content.add_theme_constant_override("separation",12); box.add_child(content)
	return content

## A titled group inside a dialog: a flat card one level above the window. Returns the card's content column.
static func section(parent: Node, title: String, name: String = "", tint: Color = UIKit.EDGE) -> VBoxContainer:
	var card := PanelContainer.new()
	if not name.is_empty(): card.name = name
	card.add_theme_stylebox_override("panel", UIKit.with_margins(UIKit.panel_box(tint, 8, 0.0), UIKit.SPACE_L, UIKit.SPACE_M))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(card)
	var content := VBoxContainer.new(); content.add_theme_constant_override("separation", UIKit.SPACE_S); card.add_child(content)
	if not title.is_empty():
		var heading := label(title, UIKit.FONT_CAPTION, UIKit.TEXT_MUTED); heading.name = "SectionTitle"; content.add_child(heading)
	return content

## A centred "nothing here yet" block: a gold glyph, a short title and one line on what to do next.
static func empty_state(parent: Node, glyph: String, title: String, note: String, name: String = "EmptyState") -> VBoxContainer:
	var box := VBoxContainer.new(); box.name = name
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.custom_minimum_size.y = 230
	box.add_theme_constant_override("separation", UIKit.SPACE_M)
	parent.add_child(box)
	var icon := label(glyph, 56, GOLD); icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; box.add_child(icon)
	var heading := label(title, 22, UIKit.TEXT); heading.name = "EmptyTitle"; heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; box.add_child(heading)
	var line := label(note, UIKit.FONT_CAPTION + 1, MUTED); line.name = "EmptyNote"; line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; box.add_child(line)
	return box

## The bottom row of a dialog: quiet actions on the left, the main action on the right (add_child order).
## A spacer between them is added by `footer_spacer`.
static func footer(parent: Node, name: String = "DialogFooter") -> HBoxContainer:
	# A little air between the content and the dialog's actions.
	var gap := Control.new(); gap.name = name + "Gap"; gap.custom_minimum_size.y = UIKit.SPACE_XS; gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(gap)
	var row := HBoxContainer.new(); row.name = name
	row.add_theme_constant_override("separation", UIKit.SPACE_M)
	parent.add_child(row)
	return row

static func footer_spacer(row: HBoxContainer) -> void:
	var gap := Control.new(); gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL; gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(gap)

## Shrinks a dialog made by panel() to the height of its content, keeping it centred on the intended rectangle,
## so a short dialog is not a tall empty board. Runs once the content has been laid out.
static func fit(column: Control) -> void:
	var box := column.get_parent() as Control
	if box == null or not box.is_inside_tree(): return
	await box.get_tree().process_frame
	await box.get_tree().process_frame
	if not is_instance_valid(box): return
	var spare := box.size.y - box.get_combined_minimum_size().y
	if spare <= 4.0: return
	box.offset_top += floorf(spare * 0.5)
	box.offset_bottom -= ceilf(spare * 0.5)
	# Content added later grows it both ways, so it stays centred instead of running off the bottom.
	box.grow_vertical = Control.GROW_DIRECTION_BOTH

## Runs once a dialog from Main._action_panel has been built. Its last one or two buttons (a confirm/cancel
## pair or a lone close) move from the stacked column into a footer row: cancel/close on the left, the action
## on the right; a lone close sits on the right. Longer button lists (menus) stay stacked. A dialog without a
## scrolling area then shrinks to its content.
static func finish_dialog(column: VBoxContainer) -> void:
	if not is_instance_valid(column) or column.has_node("DialogFooter"):
		return
	var trailing: Array = []
	for index in range(column.get_child_count() - 1, -1, -1):
		var child := column.get_child(index)
		if not child is Button:
			break
		trailing.push_front(child)
	if trailing.size() >= 1 and trailing.size() <= 2 and column.get_child_count() > trailing.size():
		var row := footer(column)
		var quiet: Array = trailing.filter(func(button): return _is_dismiss(button))
		var actions: Array = trailing.filter(func(button): return not _is_dismiss(button))
		for button in quiet:
			button.reparent(row)
			button.size_flags_horizontal = Control.SIZE_FILL if not actions.is_empty() else Control.SIZE_SHRINK_END
			button.custom_minimum_size.x = maxf(button.custom_minimum_size.x, 160.0)
		if actions.size() == 1 or actions.is_empty():
			footer_spacer(row)
			row.move_child(row.get_child(row.get_child_count() - 1), quiet.size() if not actions.is_empty() else 0)
		for button in actions:
			button.reparent(row)
			button.custom_minimum_size.x = maxf(button.custom_minimum_size.x, 240.0)
			if actions.size() > 1: button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var scrolls := column.find_children("*", "ScrollContainer", true, false) + column.find_children("*", "RichTextLabel", true, false)
	if scrolls.is_empty():
		fit(column)

static func _is_dismiss(button: Button) -> bool:
	var id := String(button.name)
	return id.begins_with("Cancel") or id.begins_with("Close") or id.contains("Cancel") or id.ends_with("Close")

static func button(main, parent: Node, text: String, name: String, callback: Callable, primary: bool = false) -> Button:
	var node: Button = main._styled_button(text,Color("#d0803a") if primary else Color("#7a6248"),primary)
	node.name = name; node.custom_minimum_size.y = 44; node.pressed.connect(callback); parent.add_child(node)
	return node

static func browser(main) -> void:
	main._clear_screen(); main.multiplayer_screen = "lobby"; main.battle_active = false
	main.root_background = main._make_background()
	var backdrop := MenuBackdrop.new(); backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	main.root_background.add_child(backdrop)
	var column := panel(main,main.root_background,"RoomBrowserPanel",Rect2(64,28,1152,664))
	var header := HBoxContainer.new(); header.add_theme_constant_override("separation",12); column.add_child(header)
	var back := UIKit.icon_button("←", "메인 메뉴"); back.name = "LobbyBackButton"; back.size_flags_vertical = Control.SIZE_SHRINK_CENTER; header.add_child(back)
	back.pressed.connect(func():
		main.network.disconnect_from_server()
		preload("res://scripts/screens/LobbyFlow.gd").leave_local(main)
		main._build_connect_screen())
	var heading := VBoxContainer.new(); heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL; header.add_child(heading)
	var local_note: String = preload("res://scripts/screens/LocalPlayScreen.gd").lobby_note(main)
	var lobby_title := label("대전",30,UIKit.TEXT); heading.add_child(lobby_title)
	var subtitle := label("대기방과 진행 중인 전투" if local_note.is_empty() else local_note,13,MUTED if local_note.is_empty() else UIKit.TEAL)
	subtitle.name = "LobbySubtitle"; subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; heading.add_child(subtitle)
	button(main,header,"📶 같은 와이파이","LocalPlayButton",func(): preload("res://scripts/screens/LocalPlayScreen.gd").show(main))
	button(main,header,"새로고침","RefreshRoomsButton",func():
		if main.network.client_connection_state == "idle": main._open_multiplayer()
		else: main.network.browse_rooms(main.lobby_page))
	main.connect_button_ref = button(main,header,"＋ 방 만들기","CreateRoomButton",main._show_create_room_dialog,true)
	column.add_child(HSeparator.new())
	var body := HBoxContainer.new(); body.size_flags_vertical = Control.SIZE_EXPAND_FILL; body.add_theme_constant_override("separation",20); column.add_child(body)
	var list_column := VBoxContainer.new(); list_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL; list_column.add_theme_constant_override("separation",10); body.add_child(list_column)
	list_column.add_child(label("공개 방 목록",16,GOLD))
	var filters := HBoxContainer.new(); filters.name = "RoomFilters"; filters.add_theme_constant_override("separation",8); list_column.add_child(filters)
	var filter_group := ButtonGroup.new()
	for entry in [["all","전체"],["waiting","대기 중"],["live","라이브 전투"]]:
		var chip: Button = main._styled_button(String(entry[1]),UIKit.ACCENT,false)
		chip.name = "RoomFilter_" + String(entry[0]); chip.toggle_mode = true; chip.button_group = filter_group; chip.custom_minimum_size = Vector2(120,36)
		chip.set_pressed_no_signal(main.lobby_filter == String(entry[0]))
		UIKit.restyle_tab(chip)
		var filter_id := String(entry[0])
		chip.pressed.connect(func(): main.lobby_filter = filter_id; main.network.set_room_filter(filter_id))
		filters.add_child(chip)
	var scroll := ScrollContainer.new(); scroll.name = "RoomListScroll"; scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL; scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; list_column.add_child(scroll)
	main.lobby_rows = VBoxContainer.new(); main.lobby_rows.name = "RoomRows"; main.lobby_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL; main.lobby_rows.add_theme_constant_override("separation",10); scroll.add_child(main.lobby_rows)
	# The player's own settings and the match buttons on a card of their own beside the room list.
	var side_card := PanelContainer.new(); side_card.name = "LobbySideCard"
	side_card.add_theme_stylebox_override("panel",UIKit.with_margins(UIKit.panel_box(UIKit.EDGE,8,0.0),UIKit.SPACE_L,UIKit.SPACE_L)); body.add_child(side_card)
	var side := VBoxContainer.new(); side.custom_minimum_size.x = 238; side.add_theme_constant_override("separation",12); side_card.add_child(side)
	side.add_child(label("내 플레이어",16,GOLD))
	var nickname := LineEdit.new(); nickname.name = "NicknameInput"; nickname.max_length = 16; nickname.text = main.network.client_nickname; nickname.placeholder_text = "닉네임"; nickname.custom_minimum_size.y = 44; side.add_child(nickname)
	nickname.focus_exited.connect(func(): main._save_nickname(nickname.text))
	nickname.text_submitted.connect(func(value): main._save_nickname(value); nickname.release_focus())
	side.add_child(label("출전 덱",13,MUTED))
	var selector := deck_selector(main); selector.name = "LobbyDeckSelector"; side.add_child(selector)
	selector.item_selected.connect(func(index): main._choose_session_deck(index,false))
	var units := label(main._active_deck_names(),14,MUTED); units.name = "LobbyDeckNames"; units.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; side.add_child(units)
	var space := Control.new(); space.size_flags_vertical = Control.SIZE_EXPAND_FILL; side.add_child(space)
	main.quick_button_ref = button(main,side,"⚡ 빠른 대전","QuickMatchButton",main._toggle_quick_match,true)
	main.quick_button_ref.custom_minimum_size.y = 56
	main.quick_button_ref.tooltip_text = "버튼 하나로 상대를 자동 매칭합니다."
	var ranked_row := HBoxContainer.new(); ranked_row.add_theme_constant_override("separation",8); side.add_child(ranked_row)
	main.ranked_button_ref = button(main,ranked_row,"🏆 랭크 대전","RankedMatchButton",main._toggle_ranked_match)
	main.ranked_button_ref.custom_minimum_size.y = 56; main.ranked_button_ref.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var board: Button = button(main,ranked_row,"랭킹","RankedBoardButton",main._show_ranked_board)
	board.custom_minimum_size = Vector2(72,56)
	if not main.local_target.is_empty():
		main.ranked_button_ref.disabled = true; board.disabled = true
		main.ranked_button_ref.tooltip_text = "같은 와이파이 대전은 친선전이라 랭크 대전을 할 수 없습니다."
	main.ranked_label = label("",12,MUTED); main.ranked_label.name = "RankedRatingLabel"; main.ranked_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; side.add_child(main.ranked_label)
	main.status_label = label("서버에 연결 중...",13,MUTED); main.status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; column.add_child(main.status_label)
	var footer := HBoxContainer.new(); footer.add_theme_constant_override("separation",10); column.add_child(footer)
	var stretch := Control.new(); stretch.size_flags_horizontal = Control.SIZE_EXPAND_FILL; footer.add_child(stretch)
	main.lobby_previous_button = button(main,footer,"이전","PreviousRoomsButton",func(): main.network.browse_rooms(main.lobby_page-1))
	main.lobby_page_label = label("1 / 1",14,MUTED); main.lobby_page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; main.lobby_page_label.custom_minimum_size.x = 100; footer.add_child(main.lobby_page_label)
	main.lobby_next_button = button(main,footer,"다음","NextRoomsButton",func(): main.network.browse_rooms(main.lobby_page+1))
	main._render_room_listing(main.lobby_data); main._set_lobby_enabled(main.network.client_connection_state in ["lobby","queued"])
	main.updater.set_safe_to_update(false)

static func deck_selector(main) -> OptionButton:
	var selector := OptionButton.new(); selector.custom_minimum_size = Vector2(0,44)
	for preset in main.save_data.deck_presets: selector.add_item(String(preset.name))
	selector.select(int(main.save_data.last_deck)); return selector

static func listing(main, data: Dictionary) -> void:
	if not is_instance_valid(main.lobby_rows): return
	for child in main.lobby_rows.get_children(): main.lobby_rows.remove_child(child); child.queue_free()
	main.lobby_page = int(data.page); main.lobby_total = int(data.total)
	var pages := maxi(1,(main.lobby_total+NetworkController.ROOM_LIST_PAGE_SIZE-1)/NetworkController.ROOM_LIST_PAGE_SIZE)
	main.lobby_page_label.text = "%d / %d · %d개" % [main.lobby_page+1,pages,main.lobby_total]
	main.lobby_previous_button.disabled = main.lobby_page <= 0
	main.lobby_next_button.disabled = main.lobby_page+1 >= pages
	if data.rooms.is_empty():
		empty_state(main.lobby_rows,"◇","첫 번째 방을 열어 보세요","대기 중인 방이 없습니다. 오른쪽 위에서 방을 만들 수 있습니다.","NoRoomsLabel")
	for room in data.rooms:
		var card := PanelContainer.new(); card.name = "RoomRow"; card.custom_minimum_size.y = 78
		card.add_theme_stylebox_override("panel",UIKit.with_margins(UIKit.box(UIKit.SURFACE_HI,UIKit.SURFACE,Color(EDGE.r,EDGE.g,EDGE.b,0.8),12,1.0,0.35,Color(0,0,0,0),0.08),16,10)); main.lobby_rows.add_child(card)
		var row := HBoxContainer.new(); row.add_theme_constant_override("separation",12); card.add_child(row)
		var details := VBoxContainer.new(); details.size_flags_horizontal = Control.SIZE_EXPAND_FILL; row.add_child(details)
		var name_label := label(("▣  " if room.get("locked",false) else "◇  ")+String(room.name),18); name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS; details.add_child(name_label)
		var phase := String(room.get("state","waiting"))
		var phase_text := "전투 중" if phase == "playing" else ("결과 확인 중" if phase == "finished" else "대기 중")
		var meta_row := HBoxContainer.new(); meta_row.add_theme_constant_override("separation",10); details.add_child(meta_row)
		var phase_tone := UIKit.DANGER if phase == "playing" else (UIKit.GOLD if phase == "finished" else UIKit.SUCCESS)
		var chip := PanelContainer.new(); chip.add_theme_stylebox_override("panel",UIKit.with_margins(UIKit.box(Color(phase_tone.r,phase_tone.g,phase_tone.b,0.22),Color(phase_tone.r,phase_tone.g,phase_tone.b,0.10),Color(phase_tone.r,phase_tone.g,phase_tone.b,0.8),10,1.0,0.0,Color(0,0,0,0),0.0),10,2)); meta_row.add_child(chip)
		chip.add_child(label("●  "+phase_text,12,phase_tone.lightened(0.35)))
		var pips := label("●".repeat(int(room.players))+"○".repeat(maxi(0,2-int(room.players))),12,UIKit.TEXT_MUTED); meta_row.add_child(pips)
		meta_row.add_child(label("%s  ·  %d / 2  ·  관전 %d" % [phase_text,int(room.players),int(room.get("spectators",0))],12,MUTED))
		if room.has("live"):
			card.custom_minimum_size.y = 108
			var live: Dictionary = room.live
			var seconds := int(float(live.elapsed))
			var live_row := HBoxContainer.new(); live_row.name = "RoomLiveInfo"; live_row.add_theme_constant_override("separation",4); details.add_child(live_row)
			live_row.add_child(label("%s  vs  %s  ·  %02d:%02d  " % [String(live.names[0]),String(live.names[1]),seconds/60,seconds%60],13,UIKit.TEXT))
			for side in 2:
				for kind in live.units[side]:
					var icon := TextureRect.new(); icon.texture = load("res://assets/units/%s.png" % ("tanker" if kind == "shield" else kind))
					icon.custom_minimum_size = Vector2(22,30); icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
					live_row.add_child(icon)
				if side == 0: live_row.add_child(label(" VS ",11,UIKit.TEXT_DIM))
		var join := button(main,row,"참가","JoinRoomButton",func(): main._prompt_room_entry(room,false),true); join.set_meta("room_code",room.code)
		join.set_meta("available",phase=="waiting" and int(room.players)<2)
		join.disabled = main.network.client_connection_state != "lobby" or not bool(join.get_meta("available"))
		var watch := button(main,row,"관전","WatchRoomButton",func(): main._prompt_room_entry(room,true)); watch.set_meta("available",room.has("state")); watch.disabled = not room.has("state") or main.network.client_connection_state != "lobby"

static func room(main) -> void:
	main._clear_screen(); main.multiplayer_screen = "session"; main.battle_active = false; main.result_shown = false
	main.root_background = main._make_background()
	var column := panel(main,main.root_background,"SessionRoomPanel",Rect2(64,28,1152,664))
	var header := HBoxContainer.new(); header.add_theme_constant_override("separation",12); column.add_child(header)
	main.session_title = label("대기실",28,GOLD); main.session_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL; header.add_child(main.session_title)
	var code_chip := Button.new(); code_chip.name = "SessionRoomCode"; code_chip.focus_mode = Control.FOCUS_NONE; code_chip.tooltip_text = "클릭하면 방 코드를 복사합니다"
	UIKit.style_button(code_chip,UIKit.TEAL,false,14); code_chip.custom_minimum_size = Vector2(190,44)
	code_chip.pressed.connect(func(): DisplayServer.clipboard_set(String(main.network.client_session.get("code",""))); code_chip.text = "복사됨 ✓")
	header.add_child(code_chip)
	button(main,header,"방 나가기","LeaveSessionButton",func(): main.network.request_session_leave.rpc_id(1))
	column.add_child(HSeparator.new())
	var body := HBoxContainer.new(); body.size_flags_vertical = Control.SIZE_EXPAND_FILL; body.add_theme_constant_override("separation",20); column.add_child(body)
	var left := VBoxContainer.new(); left.size_flags_horizontal = Control.SIZE_EXPAND_FILL; left.add_theme_constant_override("separation",14); body.add_child(left)
	left.add_child(label("출전 플레이어",16,GOLD))
	main.session_roster = VBoxContainer.new(); main.session_roster.add_theme_constant_override("separation",12); left.add_child(main.session_roster)
	main.session_spectators = label("관전 0명",13,MUTED); main.session_spectators.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; left.add_child(main.session_spectators)
	left.add_child(label("내 출전 덱",13,MUTED))
	main.session_deck_selector = deck_selector(main); left.add_child(main.session_deck_selector)
	main.session_deck_selector.item_selected.connect(func(index): main._choose_session_deck(index,true))
	main.session_deck_names = label(main._active_deck_names(),14,MUTED); main.session_deck_names.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; left.add_child(main.session_deck_names)
	var fill := Control.new(); fill.size_flags_vertical = Control.SIZE_EXPAND_FILL; left.add_child(fill)
	main.status_label = label("준비 후 방장이 전투를 시작합니다.",13,MUTED); main.status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; left.add_child(main.status_label)
	var actions := HBoxContainer.new(); actions.add_theme_constant_override("separation",12); left.add_child(actions)
	main.session_ready_button = button(main,actions,"준비","SessionReadyButton",func():
		var member: Dictionary = main._self_session_member()
		main.network.request_session_ready.rpc_id(1,not bool(member.get("ready",false))))
	main.session_start_button = button(main,actions,"전투 시작","SessionStartButton",func(): main.network.request_session_start.rpc_id(1),true)
	update_room(main,main.network.client_session); main.updater.set_safe_to_update(false)

static func update_room(main, data: Dictionary) -> void:
	if not is_instance_valid(main.session_roster) or data.is_empty(): return
	main.session_title.text = ("▣  " if data.locked else "◇  ")+String(data.name)
	for child in main.session_roster.get_children(): main.session_roster.remove_child(child); child.queue_free()
	var players: Array = []; var spectators: Array = []
	for member in data.members:
		if member.role == "player": players.append(member)
		else: spectators.append(member.nickname)
	var code_chip_node = main.find_child("SessionRoomCode",true,false)
	if code_chip_node is Button: code_chip_node.text = "코드  %s  ⧉" % String(data.get("code",""))
	for index in 2:
		var team := UIKit.TEAM_BLUE if index == 0 else UIKit.TEAM_RED
		var slot := PanelContainer.new(); slot.custom_minimum_size.y = 112
		var filled: bool = index < players.size()
		slot.add_theme_stylebox_override("panel",UIKit.with_margins(UIKit.box(UIKit.SURFACE_HI.lerp(team,0.10 if filled else 0.0),UIKit.SURFACE.darkened(0.1),Color(team.r,team.g,team.b,0.65 if filled else 0.25),14,1.0,0.35,Color(0,0,0,0),0.08),18,14)); main.session_roster.add_child(slot)
		var row := HBoxContainer.new(); row.add_theme_constant_override("separation",16); slot.add_child(row)
		var avatar := PanelContainer.new(); avatar.custom_minimum_size = Vector2(64,64); avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var ring := StyleBoxFlat.new(); ring.bg_color = Color(team.r,team.g,team.b,0.28 if filled else 0.08); ring.border_color = team if filled else Color(team.r,team.g,team.b,0.3); ring.set_border_width_all(2); ring.set_corner_radius_all(32); ring.anti_aliasing = true
		avatar.add_theme_stylebox_override("panel",ring); row.add_child(avatar)
		var initial := Label.new(); initial.text = String(players[index].nickname).left(1).to_upper() if filled else "?"; initial.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; initial.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		UIKit.display(initial,28,team.lightened(0.4)); avatar.add_child(initial)
		var text := VBoxContainer.new(); text.size_flags_horizontal = Control.SIZE_EXPAND_FILL; text.alignment = BoxContainer.ALIGNMENT_CENTER; text.add_theme_constant_override("separation",6); row.add_child(text)
		if filled:
			var member: Dictionary = players[index]
			text.add_child(label(preload("res://scripts/accounts/Titles.gd").titled(String(member.get("title","")),String(member.nickname))+("  ·  방장" if int(member.id)==int(data.owner) else ""),20))
			var status := label("준비 완료" if member.ready else ("결과 확인 중" if not member.returned else "준비 대기"),13,Color("#8ad4bb") if member.ready else MUTED)
			if member.ready: status.text = "✓ " + status.text
			text.add_child(status)
			var deck_row := HBoxContainer.new(); deck_row.add_theme_constant_override("separation",6); row.add_child(deck_row)
			for kind in member.deck.units:
				var icon := TextureRect.new(); icon.texture = load("res://assets/units/%s.png" % ("tanker" if kind == "shield" else kind))
				icon.custom_minimum_size = Vector2(52,70); icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				icon.tooltip_text = String(BattleModel.UNIT_NAMES.get(kind,kind)); deck_row.add_child(icon)
		else: text.add_child(label("상대 플레이어를 기다리고 있습니다",16,MUTED))
	main.session_spectators.text = "관전 %d명" % spectators.size() + ("  ·  " + ", ".join(spectators.slice(0,8)) if not spectators.is_empty() else "")
	var self_member: Dictionary = main._self_session_member()
	var observer: bool = self_member.get("role","")=="spectator"
	main.session_deck_selector.disabled = observer or data.phase != "waiting"
	main.session_ready_button.visible = not observer
	main.session_ready_button.disabled = data.phase != "waiting"
	main.session_ready_button.text = "준비 해제" if self_member.get("ready",false) else "준비"
	main.session_start_button.visible = int(data.owner)==main.network.multiplayer.get_unique_id()
	main.session_start_button.disabled = data.phase != "waiting" or players.size()!=2 or not players.all(func(member): return member.ready)
	main.status_label.text = "관전 중에는 병력 구매와 건설을 할 수 없습니다." if observer else ("상대가 결과 확인을 마치기를 기다리는 중..." if data.phase == "finished" else "준비 후 방장이 전투를 시작합니다.")

static func create_dialog(main) -> void:
	if main.network.client_connection_state != "lobby" or is_instance_valid(main.room_create_dialog): return
	main.room_create_dialog = ConfirmationDialog.new(); main.room_create_dialog.name = "CreateRoomDialog"; main.room_create_dialog.title = "새 방 만들기"; main.room_create_dialog.ok_button_text = "방 만들기"; main.room_create_dialog.cancel_button_text = "취소"
	var body := VBoxContainer.new(); body.add_theme_constant_override("separation",10); main.room_create_dialog.add_child(body)
	body.add_child(label("방 이름",14,MUTED))
	var title := LineEdit.new(); title.name = "RoomNameInput"; title.placeholder_text = "방 이름"; title.text = "함께 대전해요"; title.max_length = 24; title.custom_minimum_size = Vector2(460,44); body.add_child(title)
	body.add_child(label("비밀번호 · 선택",14,MUTED))
	var password := LineEdit.new(); password.name = "RoomPasswordInput"; password.secret = true; password.placeholder_text = "게임용 비밀번호"; password.max_length = 32; password.custom_minimum_size.y = 44; body.add_child(password)
	main.add_child(main.room_create_dialog)
	var validate := func(_value): main.room_create_dialog.get_ok_button().disabled = not NetworkController.is_valid_room_name(title.text)
	title.text_changed.connect(validate)
	var submit := func():
		if main.network.create_session_room(title.text,password.text):
			main._set_lobby_enabled(false); main.status_label.text = "방을 만드는 중..."
		else: main.status_label.text = "방 이름과 닉네임을 확인하세요."
		password.text = ""; main.room_create_dialog.queue_free()
	main.room_create_dialog.confirmed.connect(submit)
	title.text_submitted.connect(func(_value):
		if not main.room_create_dialog.get_ok_button().disabled: submit.call())
	password.text_submitted.connect(func(_value):
		if not main.room_create_dialog.get_ok_button().disabled: submit.call())
	main.room_create_dialog.canceled.connect(func(): password.text = ""; main.room_create_dialog.queue_free())
	main.room_create_dialog.popup_centered(Vector2i(500,280)); title.grab_focus(); title.select_all()

static func entry_dialog(main, room_data: Dictionary, spectator: bool) -> void:
	if not room_data.get("locked",false): main._join_session_entry(room_data,"",spectator); return
	var dialog := ConfirmationDialog.new(); dialog.name = "RoomEntryDialog"; dialog.title = "잠긴 방 · "+String(room_data.name); dialog.ok_button_text = "관전 입장" if spectator else "참가"; dialog.cancel_button_text = "취소"
	var input := LineEdit.new(); input.secret = true; input.max_length = 32; input.placeholder_text = "방 비밀번호"; input.custom_minimum_size = Vector2(420,48); dialog.add_child(input); main.add_child(dialog)
	var submit := func(): main._join_session_entry(room_data,input.text,spectator); input.text = ""; dialog.queue_free()
	dialog.confirmed.connect(submit); input.text_submitted.connect(func(_text): submit.call()); dialog.canceled.connect(func(): input.text = ""; dialog.queue_free())
	dialog.popup_centered(Vector2i(460,150)); input.grab_focus()
