extends RefCounted
## 칭호: every title by group, how to earn it (hidden ones stay "???" until earned), and the button that wears
## an owned one beside the player's name. Opens over the current screen; changes go to the server at once.

const Localization = preload("res://scripts/Localization.gd")
const MultiplayerUI = preload("res://scripts/MultiplayerUI.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const Titles = preload("res://scripts/accounts/Titles.gd")

static func show(main) -> void:
	var account = main.account
	account.new_titles.clear()
	var column = main._action_panel(Localization.text("칭호"), Rect2(240, 60, 800, 600))
	main.action_overlay.name = "TitlesOverlay"
	var worn_text := Localization.text("지금 다는 칭호 · %s") % (Titles.badge(account.worn) if not account.worn.is_empty() else Localization.text("없음"))
	var worn := MultiplayerUI.label(worn_text, UIKit.FONT_HEADING, MultiplayerUI.GOLD)
	worn.name = "TitlesWorn"
	column.add_child(worn)
	column.add_child(MultiplayerUI.label(Localization.text("랭크 대전과 대기실에서 닉네임 앞에 보입니다. 혼자 하는 모드의 칭호는 서버가 전투를 다시 계산해 확인한 뒤 줍니다."), 13, MultiplayerUI.MUTED))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	var group := ""
	for id in Titles.CATALOG:
		var entry: Dictionary = Titles.CATALOG[id]
		var owned: bool = account.titles.has(id)
		if bool(entry.get("hidden", false)) and not owned and String(entry.group) == "특별":
			continue # role titles are not something to chase
		if String(entry.group) != group:
			group = String(entry.group)
			list.add_child(MultiplayerUI.label(Localization.text(group), UIKit.FONT_CAPTION, UIKit.GOLD))
		# One card per title: equipped (gold edge), owned (raised card with 장착), locked (flat, dim, 🔒).
		var secret: bool = bool(entry.get("hidden", false)) and not owned
		var wearing: bool = owned and account.worn == id
		var card := PanelContainer.new()
		card.name = "TitleCard_" + String(id)
		var style: StyleBox = UIKit.panel_box(UIKit.GOLD, 10, 0.0) if wearing else (UIKit.raised_box() if owned else UIKit.box(UIKit.SURFACE_WINDOW, UIKit.SURFACE_WINDOW, UIKit.LINE, 10, 1.0, 0.0, Color(0, 0, 0, 0), 0.0))
		card.add_theme_stylebox_override("panel", UIKit.with_margins(style, UIKit.SPACE_L, UIKit.SPACE_S))
		list.add_child(card)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", UIKit.SPACE_M)
		card.add_child(row)
		var state := MultiplayerUI.label(Localization.text("장착 중") if wearing else (Localization.text("보유") if owned else "🔒"), UIKit.FONT_CAPTION, UIKit.GOLD if wearing else (UIKit.TEAL if owned else UIKit.TEXT_DIM))
		state.custom_minimum_size.x = 56
		state.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(state)
		var text := VBoxContainer.new()
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.add_theme_constant_override("separation", 0)
		row.add_child(text)
		var title := MultiplayerUI.label(Titles.badge(id) if not secret else "[???]", UIKit.FONT_HEADING, UIKit.GOLD if wearing else (UIKit.TEXT if owned else UIKit.TEXT_MUTED))
		text.add_child(title)
		var how := MultiplayerUI.label(Localization.text(String(entry.how)) if not secret else Localization.text("숨겨진 칭호"), UIKit.FONT_CAPTION, UIKit.TEXT_MUTED)
		how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.add_child(how)
		if owned:
			var button = main._styled_button(Localization.text("해제") if wearing else Localization.text("장착"), Color("#697386") if wearing else Color("#d0803a"), not wearing)
			button.name = "WearTitle_" + String(id)
			button.custom_minimum_size = Vector2(110, 44)
			button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			var pick := "" if wearing else String(id)
			button.pressed.connect(func():
				account.wear(pick)
				main._dismiss_action_overlay())
			row.add_child(button)
	MultiplayerUI.button(main, column, Localization.text("닫기"), "CloseTitles", main._dismiss_action_overlay)
