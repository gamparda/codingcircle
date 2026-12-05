extends RefCounted
## Battle speed for recorded offline battles (campaign, daily/weekly challenge, ghost). These battles step the
## model at a fixed 30 Hz so their replays reproduce exactly; the speed only changes how many fixed steps run per
## real second, the same way endless defense does. Records (fastest win, challenge score, gold) read the model's
## battle time, so a faster speed never changes them. The choice lasts for the session (main.recorded_speed).

const Localization = preload("res://scripts/Localization.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")

const SPEEDS := [1.0, 2.0, 4.0]
## Simulation steps per frame at most, so a slow frame never snowballs.
const MAX_STEPS := 16

## Recorded battles that run on the fixed 30 Hz step (practice has its own speed tool).
static func applies(main) -> bool:
	return main.local_ai_mode and main.endless_run.is_empty() and main.expedition_run.is_empty() \
		and (main.campaign_mode or not main.ghost_context.is_empty() or not main.daily_challenge.is_empty())

static func speed(main) -> float:
	return float(main.recorded_speed) if applies(main) else 1.0

## How much battle time to add to the step accumulator for this frame's real delta.
static func scaled_delta(main, delta: float) -> float:
	return minf(delta, 0.25) * speed(main)

static func clamp_accumulator(value: float) -> float:
	return minf(value, MAX_STEPS / 30.0)

static func text(value: float) -> String:
	return "%d×" % int(value)

## The toggle beside the ☰ menu.
static func add_controls(main, row: Control) -> void:
	var button := UIKit.icon_button(text(float(main.recorded_speed)), Localization.text("전투 속도 1·2·4배 · 기록과 점수는 전투 시간 기준이라 그대로입니다"), UIKit.EDGE, 52.0)
	button.name = "RecordedSpeedButton"
	button.custom_minimum_size.x = 64
	button.add_theme_font_size_override("font_size", 15)
	button.pressed.connect(func(): cycle(main); button.text = text(float(main.recorded_speed)))
	row.add_child(button)

static func cycle(main) -> void:
	var index := SPEEDS.find(float(main.recorded_speed))
	main.recorded_speed = SPEEDS[(index + 1) % SPEEDS.size()]
