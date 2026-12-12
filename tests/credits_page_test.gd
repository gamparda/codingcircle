extends SceneTree
## The settings screen's credits page: the team, the special thanks, and the license texts on request.
func _init() -> void:
	call_deferred("run")

func fail(message: String) -> void:
	printerr("FAIL: " + message)
	quit(1)

func run() -> void:
	var main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._build_settings_screen()
	await process_frame
	var tab := main.find_child("SettingsTab_credits", true, false) as Button
	var page := main.find_child("SettingsPage_credits", true, false) as Control
	if tab == null or page == null:
		return fail("credits tab or page missing")
	tab.pressed.emit()
	await process_frame
	if not page.visible:
		return fail("the credits tab does not show its page")
	var shown := ""
	for label in page.find_children("*", "Label", true, false):
		shown += (label as Label).text + "\n"
	for expected in ["KEEPFALL", "만든 사람들", "박성록", "박준서", "강예찬", "김민규", "김도원", "Special Thanks", "구준회", "Godot Engine", "Black Han Sans", "v%s" % main.build_version()]:
		if not shown.contains(expected):
			return fail("credits do not show " + expected)
	var licenses := main.find_child("CreditsLicenses", true, false) as Label
	var button := main.find_child("CreditsLicensesButton", true, false) as Button
	if licenses == null or button == null or licenses.visible:
		return fail("license texts should start hidden behind a button")
	button.pressed.emit()
	await process_frame
	if not licenses.visible:
		return fail("the button does not show the license texts")
	for expected in ["SIL OPEN FONT LICENSE Version 1.1", "Natanael Gama", "Godot Engine contributors", "Permission is hereby granted", "FreeType"]:
		if not licenses.text.contains(expected):
			return fail("license texts lack " + expected)
	button.pressed.emit()
	await process_frame
	if licenses.visible:
		return fail("the button does not fold the license texts again")
	print("PASS: credits page")
	quit(0)
