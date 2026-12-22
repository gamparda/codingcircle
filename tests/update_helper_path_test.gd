extends SceneTree
## The Windows update helper really runs from a folder with a Korean name (a Korean Windows user name), a space and a
## percent sign: it backs up, refuses an installer with the wrong hash, puts the game back and
## finds it again to restart. The restart itself is only noted down. Skipped on other systems.

func _initialize() -> void:
	if OS.get_name() != "Windows":
		print("SKIP: the update helper is a Windows batch file"); quit(0); return
	call_deferred("run")

func write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func run() -> void:
	var failures := 0
	for folder in ["Player", "홍길동 100%"]:
		var dir := ProjectSettings.globalize_path("user://update_helper").path_join(folder)
		var install := dir.path_join("Cat War")
		DirAccess.make_dir_recursive_absolute(install)
		write(install.path_join("CatWar.exe"), "stub")
		var stem := "catwar-update-" + "a".repeat(32)
		write(dir.path_join(stem + ".exe"), "not the published installer")
		var batch := UpdateManager.build_update_helper_batch(stem + ".exe", stem + ".bak", "b".repeat(64), "")
		var lines: Array = []
		for line in batch.split("\r\n"):
			if line.begins_with("start \"\""):
				line = "if exist %s (echo restarted>\"%%~dp0restarted.txt\") else (echo lost>\"%%~dp0lost.txt\")" % UpdateManager.HELPER_EXECUTABLE
			lines.append(line)
			if line == ":backup_failed":
				lines.append("echo failed>\"%~dp0backup_failed.txt\"")
		write(dir.path_join("helper.cmd"), "\r\n".join(lines))
		UpdateManager.set_helper_paths(install.path_join("CatWar.exe"), install)
		OS.create_process("cmd.exe", ["/d", "/c", dir.path_join("helper.cmd")])
		var deadline := Time.get_ticks_msec() + 15000
		while FileAccess.file_exists(dir.path_join("helper.cmd")) and Time.get_ticks_msec() < deadline: # it deletes itself last
			await create_timer(0.1).timeout
		var found := Array(DirAccess.get_files_at(dir))
		if found != ["restarted.txt"] or FileAccess.get_file_as_string(install.path_join("CatWar.exe")) != "stub":
			failures += 1
			printerr("FAIL: update helper in %s left %s" % [folder, found])
	preload("res://scripts/ServerBackup.gd")._remove_tree(ProjectSettings.globalize_path("user://update_helper"))
	if failures == 0: print("PASS: the update helper works in folders with Korean names")
	quit(1 if failures else 0)
