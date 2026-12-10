extends RefCounted
## The hold line on the battlefield (BattleModel.set_stance): a flag where each holding army waits, and for the
## player's own army a handle to drag it elsewhere in their build zone. Dropping it sends the new line through
## the view's stance_line_moved signal.

const GRAB_DISTANCE := 34.0

## The pointer dragging the flag: -3 none, -2 the mouse, otherwise a touch index.
var pointer := -3
var drag_x := 0.0

func dragging() -> bool:
	return pointer != -3

func cancel(view) -> void:
	pointer = -3
	view.queue_redraw()

## The view's snapshot entry for `side` ({"hold", "x"}), {} when that side advances.
static func stance_of(view, side: int) -> Dictionary:
	var stance = view.snapshot.get("stance", [])
	if not stance is Array or stance.size() != 2 or not stance[side] is Dictionary or not bool(stance[side].get("hold", false)):
		return {}
	return stance[side]

static func can_drag(view) -> bool:
	return view.stance_enabled and view.selected_structure.is_empty() and not view.inspect_mode and not stance_of(view, view.own_side).is_empty()

## Starts, moves or drops a drag of the player's flag. Returns true when the event was the flag's.
func gui_input(view, event: InputEvent) -> bool:
	var press_index := -2
	var position_value := Vector2.ZERO
	var pressed := false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		press_index = -2; position_value = event.position; pressed = event.pressed
	elif event is InputEventScreenTouch:
		press_index = event.index; position_value = event.position; pressed = event.pressed
	elif (event is InputEventMouseMotion and pointer == -2) or (event is InputEventScreenDrag and pointer == event.index):
		_move(view, event.position.x)
		return true
	else:
		return false
	if pressed:
		if dragging() or not can_drag(view):
			return false
		var flag_x: float = view.world_to_screen_x(float(stance_of(view, view.own_side).x))
		var lane_y: float = view.size.y * 0.72
		if absf(position_value.x - flag_x) > GRAB_DISTANCE or position_value.y < lane_y - 150.0 or position_value.y > lane_y + 40.0:
			return false
		pointer = press_index
		_move(view, position_value.x)
		return true
	if not dragging() or press_index != pointer:
		return false
	pointer = -3
	view.stance_line_moved.emit(drag_x)
	view.queue_redraw()
	return true

func _move(view, screen_x: float) -> void:
	var bounds := BattleModel.stance_bounds(view.own_side)
	drag_x = clampf(view.screen_to_world_x(screen_x), float(bounds[0]), float(bounds[1]))
	view.queue_redraw()

func draw(view, lane_y: float) -> void:
	for world_side in 2:
		var stance := stance_of(view, world_side)
		var own: bool = world_side == view.own_side
		if stance.is_empty() and not (own and dragging()):
			continue
		var x: float = view.world_to_screen_x(drag_x if own and dragging() else float(stance.x))
		var color: Color = view.BLUE if own else view.RED
		var faded := Color(color, 0.55 if own else 0.35)
		# A dashed post across the lane, so it reads as a line to hold rather than a structure.
		var y := lane_y - 120.0
		while y < lane_y + 28.0:
			view.draw_line(Vector2(x, y), Vector2(x, minf(y + 10.0, lane_y + 28.0)), faded, 2.0)
			y += 16.0
		var pole_top := Vector2(x, lane_y - 132.0)
		view.draw_line(pole_top, pole_top + Vector2(0, 24), color, 3.0)
		var facing := 1.0 if view.display_side(world_side) == 0 else -1.0
		view.draw_colored_polygon(PackedVector2Array([pole_top, pole_top + Vector2(18.0 * facing, 6.0), pole_top + Vector2(0, 12.0)]), color)
		if own and can_drag(view) and not dragging():
			# The handle: a ring at the foot of the flag invites a drag.
			view.draw_arc(Vector2(x, lane_y + 30.0), 11.0, 0.0, TAU, 20, Color(color, 0.85), 2.0)
			view.draw_line(Vector2(x - 5.0, lane_y + 30.0), Vector2(x + 5.0, lane_y + 30.0), Color(color, 0.85), 2.0)
