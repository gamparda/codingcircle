class_name UpdateManager
extends Node

const Localization = preload("res://scripts/Localization.gd")
const ContentUpdater = preload("res://scripts/ContentUpdater.gd")
const PackPatcher = preload("res://scripts/PackPatcher.gd")

signal update_started(version: String)
signal update_status(message: String, progress: float)
signal update_failed(message: String)
signal restart_scheduled

const BUILD_INFO_PATH := "res://build_info.json"
const HELPER_EXECUTABLE_ENV := "CATWAR_UPDATE_EXECUTABLE"
const HELPER_INSTALL_DIR_ENV := "CATWAR_UPDATE_INSTALL_DIR"
const HELPER_EXECUTABLE := "\"%" + HELPER_EXECUTABLE_ENV + "%\""
const HELPER_INSTALL_DIR := "\"%" + HELPER_INSTALL_DIR_ENV + "%\""
const DEFAULT_UPDATE_URL := "https://gamparda.github.io/codingcircle/update.json"
const OFFICIAL_DOWNLOAD_PREFIX := "https://gamparda.github.io/codingcircle/"
const CHECK_INTERVAL := 60.0
const MANIFEST_TIMEOUT_SECONDS := 25.0
const INSTALLER_TIMEOUT_SECONDS := 600.0
const RESTART_GUARD_PATH := "user://content/restart_attempt.json"
const RESTART_GUARD_SECONDS := 600.0 # one restart per published build per ten minutes: a failing download never loops

var current_version := "0.0.0" # installer (executable) version
var current_version_content := "0.0.0" # game data version, may be newer than the installer
var current_commit := "unknown"
var content_restart := false # the pending update is a game-data pack: restart and let the launcher swap it
var update_url := DEFAULT_UPDATE_URL
var safe_to_update := false
var enabled := false
var allow_insecure_update := false
var state := "idle"
var countdown := 0.5
var manifest: Dictionary = {}
var installer_path := ""
## The changed game data fetched before a content restart (the launcher then finds the pack already downloaded).
var content_patcher: PackPatcher
var http: HTTPRequest

func _ready() -> void:
	_load_build_info()
	var args := OS.get_cmdline_user_args()
	enabled = OS.get_name() == "Windows" and (OS.has_feature("release") or args.has("--force-update-check"))
	if args.has("--disable-updates"):
		enabled = false
	allow_insecure_update = args.has("--allow-insecure-update")
	for arg in args:
		if arg.begins_with("--update-url="):
			update_url = arg.trim_prefix("--update-url=")
	http = HTTPRequest.new()
	http.use_threads = true
	http.timeout = MANIFEST_TIMEOUT_SECONDS
	http.max_redirects = 0
	http.request_completed.connect(_on_request_completed)
	add_child(http)
	set_process(enabled)

func _process(delta: float) -> void:
	if not enabled:
		return
	if state == "downloading":
		var total: int = http.get_body_size()
		var downloaded: int = http.get_downloaded_bytes()
		var progress: float = -1.0 if total <= 0 else clamp(float(downloaded) / float(total), 0.0, 1.0)
		update_status.emit(Localization.text("업데이트 설치 파일 다운로드 중..."), progress)
		return
	if state == "failed":
		countdown -= delta
		if countdown <= 0.0:
			retry_update()
		return
	if state != "idle":
		return
	countdown -= delta
	if countdown <= 0.0:
		check_for_update()

func set_safe_to_update(value: bool) -> void:
	safe_to_update = value
	if safe_to_update and state == "waiting_safe":
		_begin_download()
	elif safe_to_update and state == "ready_to_install":
		_schedule_install_and_restart()

func check_for_update(force: bool = false) -> void:
	if (not enabled and not force) or state != "idle":
		return
	if not is_trusted_manifest_url(update_url, allow_insecure_update):
		_fail_update(Localization.text("신뢰할 수 없는 업데이트 주소입니다."))
		return
	state = "checking"
	countdown = CHECK_INTERVAL
	http.download_file = ""
	http.timeout = MANIFEST_TIMEOUT_SECONDS
	var error := http.request(update_url, ["Cache-Control: no-cache"])
	if error != OK:
		state = "idle"

func retry_update() -> void:
	if state == "failed" and not manifest.is_empty():
		state = "waiting_safe"
		if safe_to_update:
			_begin_download()
	elif state == "failed":
		state = "idle"
		check_for_update(true)
	elif state == "idle":
		check_for_update(true)

func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if state == "checking":
		_handle_manifest_response(result, response_code, body)
	elif state == "downloading":
		_handle_installer_response(result, response_code)

func _handle_manifest_response(result: int, response_code: int, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		state = "idle"
		return
	accept_manifest(body)

func accept_manifest(body: PackedByteArray) -> bool:
	manifest.clear()
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if not parsed is Dictionary or not validate_manifest(parsed, allow_insecure_update):
		_fail_update(Localization.text("신뢰할 수 없는 업데이트 정보입니다."))
		return false
	var candidate: Dictionary = parsed
	var remote_version: String = candidate.version
	content_restart = false
	if not is_newer_version(remote_version, current_version):
		if server_reinstall_wanted(OS.get_name(), OS.get_cmdline_user_args(), candidate, current_version_content, current_commit) and not _restart_blocked(String(candidate.desktop_pack_commit)):
			pass # newer game data for the Windows dedicated server: reinstall (below)
		elif not content_pack_is_newer(candidate):
			state = "idle"
			return true
		else:
			content_restart = true # same installer, newer game data
	manifest = candidate
	state = "waiting_safe"
	if safe_to_update:
		_begin_download()
	return true

## The installed game data (the downloaded pack when there is one, otherwise what the executable shipped with)
## against the published desktop pack. Only where the launcher would actually swap packs.
func content_pack_is_newer(candidate: Dictionary) -> bool:
	var args := OS.get_cmdline_user_args()
	if not ContentUpdater.content_updates_wanted(OS.get_name(), OS.has_feature("release"), DisplayServer.get_name() == "headless", args):
		return false
	if not ContentUpdater.validate_desktop_manifest(candidate):
		return false
	return ContentUpdater.should_install_content(String(candidate.desktop_pack_version), current_version_content, String(candidate.desktop_pack_commit), current_commit)

## The Windows dedicated server runs the game data its executable shipped with (it never loads a pack), so newer
## data reaches it by reinstalling: every published installer carries the latest data.
static func server_reinstall_wanted(os_name: String, args: PackedStringArray, candidate: Dictionary, content_version: String, commit: String) -> bool:
	if os_name != "Windows" or not args.has("--server") or not ContentUpdater.validate_desktop_manifest(candidate):
		return false
	return ContentUpdater.should_install_content(String(candidate.desktop_pack_version), content_version, String(candidate.desktop_pack_commit), commit)

## True from the moment a newer build is known until the restart; the dedicated server drains meanwhile.
func update_pending() -> bool:
	return state in ["waiting_safe", "downloading", "ready_to_install", "installing"]

func _restart_blocked(commit: String) -> bool:
	var guard = JSON.parse_string(FileAccess.get_file_as_string(RESTART_GUARD_PATH)) if FileAccess.file_exists(RESTART_GUARD_PATH) else null
	return guard is Dictionary and String(guard.get("commit", "")) == commit and Time.get_unix_time_from_system() - float(guard.get("at", 0.0)) < RESTART_GUARD_SECONDS

func _restart_for_content() -> void:
	var commit := String(manifest.get("desktop_pack_commit", ""))
	if _restart_blocked(commit):
		state = "idle"
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://content"))
	var pack_url := String(manifest.get("desktop_pack_url", ""))
	var pack_sha := String(manifest.get("desktop_pack_sha256", ""))
	if not is_instance_valid(content_patcher) and ContentUpdater.is_trusted_content_url(pack_url) and RegEx.create_from_string("^[0-9a-fA-F]{64}$").search(pack_sha) != null:
		# Fetch only what changed now, while the game runs; whatever happens, the restart follows and the
		# launcher downloads anything still missing.
		state = "installing"
		update_status.emit(Localization.text("바뀐 게임 데이터만 받는 중..."), -1.0)
		content_patcher = PackPatcher.new()
		content_patcher.progressed.connect(func(done: int, size: int):
			if size > 0: update_status.emit(Localization.text("바뀐 게임 데이터만 받는 중..."), float(done) / float(size)))
		content_patcher.finished.connect(func(_ok: bool): _restart_for_content(), CONNECT_DEFERRED)
		add_child(content_patcher)
		content_patcher.start(pack_url, ProjectSettings.globalize_path("user://content/pending.pck"), pack_sha)
		return
	if not safe_to_update:
		# A battle (or a room) started while the changes were being fetched: restart once it is over.
		state = "waiting_safe"
		return
	var guard := FileAccess.open(RESTART_GUARD_PATH, FileAccess.WRITE)
	if guard != null:
		guard.store_string(JSON.stringify({"commit": commit, "at": Time.get_unix_time_from_system()}))
		guard.close()
	state = "installing"
	update_started.emit(String(manifest.get("desktop_pack_version", "new")))
	update_status.emit(Localization.text("게임 데이터를 업데이트하기 위해 다시 시작합니다..."), 1.0)
	var args: Array = []
	for argument in OS.get_cmdline_args():
		if argument == "--":
			break
		args.append(argument)
	var user_args := OS.get_cmdline_user_args()
	if not user_args.is_empty():
		args.append("--")
		args.append_array(user_args)
	if OS.create_process(OS.get_executable_path(), PackedStringArray(args)) <= 0:
		_fail_update(Localization.text("게임을 다시 시작하지 못했습니다."))
		return
	restart_scheduled.emit()
	get_tree().quit(0)

func _begin_download() -> void:
	if content_restart:
		_restart_for_content()
		return
	var version := String(manifest.get("version", "new"))
	update_started.emit(version)
	update_status.emit(Localization.text("필수 업데이트 준비 중..."), 0.0)
	var update_dir := ProjectSettings.globalize_path("user://updates")
	DirAccess.make_dir_recursive_absolute(update_dir)
	installer_path = update_dir.path_join(random_update_basename("exe"))
	http.download_file = installer_path
	http.timeout = INSTALLER_TIMEOUT_SECONDS
	state = "downloading"
	var error := http.request(String(manifest.installer_url), ["Cache-Control: no-cache"])
	if error != OK:
		_fail_update(Localization.text("업데이트 다운로드를 시작하지 못했습니다."))

func _handle_installer_response(result: int, response_code: int) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200 or not FileAccess.file_exists(installer_path):
		push_warning("Windows installer download failed: result=%d, HTTP=%d" % [result, response_code])
		_fail_update(Localization.text("업데이트 설치 파일 다운로드에 실패했습니다."))
		return
	update_status.emit(Localization.text("다운로드 파일 무결성 확인 중..."), 1.0)
	var actual_hash := FileAccess.get_sha256(installer_path).to_lower()
	var expected_hash := String(manifest.sha256).to_lower()
	if actual_hash != expected_hash:
		DirAccess.remove_absolute(installer_path)
		_fail_update(Localization.text("업데이트 파일의 SHA-256 검증에 실패했습니다."))
		return
	state = "ready_to_install"
	if safe_to_update:
		_schedule_install_and_restart()
	else:
		update_status.emit(Localization.text("진행 중인 경기가 끝나면 업데이트를 설치합니다."), 1.0)

func _schedule_install_and_restart() -> void:
	state = "installing"
	update_status.emit(Localization.text("게임을 종료하고 업데이트를 설치합니다..."), 1.0)
	var expected_hash := String(manifest.get("sha256", "")).to_lower()
	if FileAccess.get_sha256(installer_path).to_lower() != expected_hash:
		DirAccess.remove_absolute(installer_path)
		_fail_update(Localization.text("설치 직전 SHA-256 재검증에 실패했습니다."))
		return
	var executable := OS.get_executable_path()
	var install_dir := executable.get_base_dir()
	var helper_path := installer_path.get_base_dir().path_join(random_update_basename("cmd"))
	var backup_name := random_update_basename("bak")
	var restart_port := ""
	var user_args := OS.get_cmdline_user_args()
	if user_args.has("--server"):
		restart_port = "7777"
		for arg in user_args:
			if arg.begins_with("--port="):
				var candidate_port := validated_port(arg.trim_prefix("--port="))
				restart_port = str(candidate_port) if candidate_port != -1 else "7777"
	var batch := build_update_helper_batch(
		installer_path.get_file(), backup_name, expected_hash, restart_port
	)
	# One reinstall per published build per ten minutes, so an installer that does not bring the build cannot loop.
	if not restart_port.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://content"))
		var guard := FileAccess.open(RESTART_GUARD_PATH, FileAccess.WRITE)
		if guard != null:
			guard.store_string(JSON.stringify({"commit": String(manifest.get("desktop_pack_commit", "")), "at": Time.get_unix_time_from_system()}))
			guard.close()
	if batch.is_empty():
		_fail_update(Localization.text("안전한 업데이트 실행 도우미를 만들지 못했습니다."))
		return
	var helper := FileAccess.open(helper_path, FileAccess.WRITE)
	if helper == null:
		_fail_update(Localization.text("업데이트 실행 도우미를 만들지 못했습니다."))
		return
	helper.store_string(batch)
	helper.close()
	set_helper_paths(executable, install_dir)
	var pid := OS.create_process("cmd.exe", ["/d", "/c", helper_path])
	if pid <= 0:
		DirAccess.remove_absolute(helper_path)
		_fail_update(Localization.text("업데이트 설치 프로그램을 실행하지 못했습니다."))
		return
	restart_scheduled.emit()
	get_tree().quit(0)

func _fail_update(message: String) -> void:
	state = "failed"
	countdown = 10.0
	update_failed.emit(message)

static func is_trusted_manifest_url(url: String, allow_insecure: bool = false) -> bool:
	if url == DEFAULT_UPDATE_URL:
		return true
	return allow_insecure and (url.begins_with("http://127.0.0.1/") or url.begins_with("http://localhost/"))

static func is_trusted_installer_url(url: String, allow_insecure: bool = false) -> bool:
	if url.begins_with(OFFICIAL_DOWNLOAD_PREFIX) and url.ends_with(".exe"):
		return true
	return allow_insecure and (url.begins_with("http://127.0.0.1/") or url.begins_with("http://localhost/"))

static func validated_port(value: String) -> int:
	if RegEx.create_from_string("^[0-9]{1,5}$").search(value) == null:
		return -1
	var port := int(value)
	return port if port >= 1 and port <= 65535 else -1

static func random_update_basename(extension: String) -> String:
	var token := Crypto.new().generate_random_bytes(16).hex_encode()
	return "catwar-update-%s.%s" % [token, extension]

static func validate_manifest(candidate: Dictionary, allow_insecure: bool = false) -> bool:
	for field in ["version", "commit", "installer_url", "sha256", "mandatory", "published_at"]:
		if not candidate.has(field):
			return false
	if not candidate.version is String or not candidate.commit is String:
		return false
	if not candidate.installer_url is String or not candidate.sha256 is String:
		return false
	if not candidate.mandatory is bool or candidate.mandatory != true or not candidate.published_at is String:
		return false
	var version_pattern := RegEx.create_from_string("^[0-9]+\\.[0-9]+\\.[0-9]+$")
	var commit_pattern := RegEx.create_from_string("^[0-9a-fA-F]{40}$")
	var hash_pattern := RegEx.create_from_string("^[0-9a-fA-F]{64}$")
	return version_pattern.search(candidate.version) != null \
		and commit_pattern.search(candidate.commit) != null \
		and hash_pattern.search(candidate.sha256) != null \
		and not candidate.published_at.is_empty() \
		and is_trusted_installer_url(candidate.installer_url, allow_insecure)

func _load_build_info() -> void:
	if not FileAccess.file_exists(BUILD_INFO_PATH):
		return
	var file := FileAccess.open(BUILD_INFO_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		current_version_content = String(parsed.get("version", current_version_content))
		# The installer version is what the executable shipped with (the launcher records it before it swaps game data).
		current_version = String(Engine.get_meta("bundled_windows_version", parsed.get("windows_version", current_version_content)))
		current_commit = String(parsed.get("commit", current_commit))
		update_url = String(parsed.get("update_url", update_url))

## The helper that installs the update after the game quits. It names no folder itself: cmd.exe reads a batch
## file in the PC's own code page, so a Korean Windows user name written into it would point nowhere. The two
## paths come from the environment instead (set_helper_paths), which keeps every character.
static func build_update_helper_batch(
	installer_name: String,
	backup_name: String,
	expected_hash: String,
	requested_port: String
) -> String:
	var safe_name := RegEx.create_from_string("^catwar-update-[0-9a-f]{32}\\.exe$")
	var safe_backup := RegEx.create_from_string("^catwar-update-[0-9a-f]{32}\\.bak$")
	var safe_hash := RegEx.create_from_string("^[0-9a-f]{64}$")
	if safe_name.search(installer_name) == null or safe_backup.search(backup_name) == null:
		return ""
	if safe_hash.search(expected_hash) == null:
		return ""
	var restart_arguments := ""
	if not requested_port.is_empty():
		var port := validated_port(requested_port)
		if port == -1:
			port = 7777
		restart_arguments = " --headless -- --server --port=%d" % port
	var batch := "@echo off\r\nsetlocal EnableExtensions DisableDelayedExpansion\r\n"
	batch += "set \"INSTALLER=%~dp0" + installer_name + "\"\r\n"
	batch += "set \"BACKUP=%~dp0" + backup_name + "\"\r\n"
	batch += "timeout /t 2 /nobreak >nul\r\n"
	batch += "robocopy.exe " + HELPER_INSTALL_DIR + " \"%BACKUP%\" /MIR /COPY:DAT /DCOPY:DAT /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul\r\n"
	batch += "if errorlevel 8 goto backup_failed\r\n"
	batch += "certutil.exe -hashfile \"%INSTALLER%\" SHA256 | findstr.exe /i /x \"" + expected_hash + "\" >nul\r\n"
	batch += "if errorlevel 1 goto rollback\r\n"
	batch += "\"%INSTALLER%\" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /DIR=" + HELPER_INSTALL_DIR + "\r\n"
	batch += "if errorlevel 1 goto rollback\r\n"
	batch += "if not exist " + HELPER_EXECUTABLE + " goto rollback\r\n"
	batch += "start \"\" " + HELPER_EXECUTABLE + restart_arguments + "\r\n"
	batch += "rmdir /s /q \"%BACKUP%\"\r\n"
	batch += "del /q \"%INSTALLER%\"\r\n"
	batch += "del /q \"%~f0\"\r\nexit /b 0\r\n"
	batch += ":rollback\r\n"
	batch += "robocopy.exe \"%BACKUP%\" " + HELPER_INSTALL_DIR + " /MIR /COPY:DAT /DCOPY:DAT /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul\r\n"
	batch += "if errorlevel 8 goto restore_failed\r\n"
	batch += "if not exist " + HELPER_EXECUTABLE + " goto restore_failed\r\n"
	batch += "start \"\" " + HELPER_EXECUTABLE + restart_arguments + "\r\n"
	batch += "rmdir /s /q \"%BACKUP%\"\r\n"
	batch += "del /q \"%INSTALLER%\"\r\n"
	batch += "del /q \"%~f0\"\r\nexit /b 1\r\n"
	batch += ":backup_failed\r\nstart \"\" " + HELPER_EXECUTABLE + restart_arguments + "\r\n"
	batch += "rmdir /s /q \"%BACKUP%\" 2>nul\r\ndel /q \"%INSTALLER%\"\r\ndel /q \"%~f0\"\r\nexit /b 2\r\n"
	batch += ":restore_failed\r\nexit /b 3\r\n"
	return batch

## Hands the helper its two paths; programs started afterwards inherit them.
static func set_helper_paths(executable: String, install_dir: String) -> void:
	OS.set_environment(HELPER_EXECUTABLE_ENV, executable.replace("/", "\\"))
	OS.set_environment(HELPER_INSTALL_DIR_ENV, install_dir.replace("/", "\\"))

static func is_newer_version(remote: String, current: String) -> bool:
	var remote_parts := remote.trim_prefix("v").split(".")
	var current_parts := current.trim_prefix("v").split(".")
	var count: int = max(remote_parts.size(), current_parts.size())
	for index in count:
		var remote_value := int(remote_parts[index]) if index < remote_parts.size() else 0
		var current_value := int(current_parts[index]) if index < current_parts.size() else 0
		if remote_value > current_value:
			return true
		if remote_value < current_value:
			return false
	return false
