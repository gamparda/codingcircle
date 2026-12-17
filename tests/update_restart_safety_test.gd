extends SceneTree
## Game data fetched while the player is in the menu must not restart the game once a battle has begun:
## the restart waits, and goes ahead when the battle is over.
class Updater extends "res://scripts/UpdateManager.gd":
	var restarts := 0
	func _begin_download() -> void: # where the restart goes on once it is safe
		restarts += 1

func _init() -> void:
	call_deferred("run")

func fail(message: String) -> void:
	printerr("FAIL: " + message)
	quit(1)

func run() -> void:
	var updater := Updater.new()
	root.add_child(updater)
	var announced: Array = []
	updater.update_started.connect(func(version): announced.append(version))
	updater.content_restart = true
	updater.manifest = {"desktop_pack_commit": "test-commit", "desktop_pack_version": "9.9.9"}
	# The fetch began in the menu; a battle started; now the fetch is done.
	updater.content_patcher = load("res://scripts/PackPatcher.gd").new()
	updater.add_child(updater.content_patcher)
	updater.state = "installing"
	updater.set_safe_to_update(false)
	updater._restart_for_content()
	if updater.state != "waiting_safe" or not announced.is_empty():
		return fail("a finished fetch must wait for the battle (state %s)" % updater.state)
	if FileAccess.file_exists(updater.RESTART_GUARD_PATH):
		return fail("waiting must not count as a restart attempt")
	updater.set_safe_to_update(false)
	if updater.restarts != 0:
		return fail("still in battle: no restart")
	updater.set_safe_to_update(true)
	if updater.restarts != 1:
		return fail("the restart must go ahead after the battle")
	print("PASS: update restart safety")
	quit(0)
