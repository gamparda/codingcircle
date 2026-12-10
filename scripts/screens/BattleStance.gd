extends RefCounted
## The hold/advance order in live battles (BattleModel.set_stance): a corner button (or H) toggles it, and
## while holding the player drags the flag on the battlefield to move the line. Solo battles apply it to the
## local model and record it in the replay; online battles ask the server, and the next snapshot shows it.

const Localization = preload("res://scripts/Localization.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")
const HOTKEY := KEY_H

## Whether this battle takes orders: not endless defense (its director steers the army) and not spectating.
static func applies(main) -> bool:
	if main.local_ai_mode:
		return main.endless_run.is_empty() and is_instance_valid(main.local_model) and main.local_model.stance_allowed()
	return not main.network.client_is_spectator

static func add_button(main, row: Control) -> void:
	main.stance_button = null
	main.remove_meta("hold_line_x")
	if not applies(main):
		return
	var button := UIKit.icon_button("", "", UIKit.TEAL, 52.0)
	button.name = "StanceButton"
	button.custom_minimum_size.x = 108
	button.add_theme_font_size_override("font_size", 15)
	button.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	button.pressed.connect(func(): toggle(main))
	row.add_child(button)
	main.stance_button = button
	main.battle_view.stance_enabled = true
	main.battle_view.stance_line_moved.connect(func(world_x: float): order(main, true, world_x))
	refresh(main, {})

## The player's own entry in a snapshot's "stance" ({} while advancing).
static func own(main, data: Dictionary) -> Dictionary:
	var stance = data.get("stance", [])
	if stance is Array and stance.size() == 2 and stance[main.own_side] is Dictionary and bool(stance[main.own_side].get("hold", false)):
		return stance[main.own_side]
	return {}

static func holding(main) -> bool:
	return not own(main, main.current_snapshot).is_empty()

static func refresh(main, data: Dictionary) -> void:
	var button = main.stance_button
	if not is_instance_valid(button):
		return
	var hold := not own(main, data).is_empty()
	if hold:
		main.set_meta("hold_line_x", float(own(main, data).x))
	# The button shows what pressing it does.
	button.text = Localization.text("▶ 진격") if hold else Localization.text("⚑ 대기")
	button.tooltip_text = Localization.text("진격 (H): 병력이 다시 앞으로 나아갑니다") if hold else Localization.text("대기 (H): 병력이 깃발에 모여 대형을 갖추고 다가오는 적만 상대합니다 · 깃발을 끌어 위치를 옮깁니다")

static func toggle(main) -> void:
	order(main, not holding(main), float(main.get_meta("hold_line_x", BattleModel.hold_line(main.own_side))))

## Orders the army to hold at world_x (clamped to the player's build zone) or to advance.
static func order(main, hold: bool, world_x: float) -> void:
	if not main.battle_active or not applies(main) or int(main.current_snapshot.get("winner", -1)) != -1:
		return
	if main.local_ai_mode:
		if not main.local_model.set_stance(main.own_side, hold, world_x):
			return
		if main.local_recorder != null:
			main.local_recorder.on_stance(main.own_side, hold, float(main.local_model.hold_lines[main.own_side]))
		main._on_snapshot(main.local_model.snapshot())
		# The first battle's guide: a hold, then the advance.
		main._tutorial_advance(3 if hold else 4)
	else:
		main.network.send_stance(hold, world_x)
	main.set_meta("hold_line_x", world_x)

## H toggles the order unless the player bound H to a card.
static func handle_key(main, key: int, codes: Array) -> bool:
	if key != HOTKEY or codes.has(key) or not is_instance_valid(main.stance_button):
		return false
	toggle(main)
	return true
