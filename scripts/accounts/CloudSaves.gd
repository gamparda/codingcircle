extends RefCounted
## Each account's game progress on the server: one file per account under <state>/saves/<id[0:2]>/<id>.json,
## written atomically, holding {"revision", "updated", "data"} where `data` is the portable save text the
## client sent (SaveData.cloud_text). Writes are compare-and-swap on the revision, so two devices cannot
## silently overwrite each other. A damaged file is set aside and the newest daily backup takes its place
## (ServerBackup); it is never treated as "nothing stored", which would let the next upload replace it.

const ServerStats = preload("res://scripts/ServerStats.gd")
const ServerBackup = preload("res://scripts/ServerBackup.gd")

const DIR_NAME := "saves"
const MAX_BYTES := 512 * 1024

var root := ""

func configure(directory: String) -> void:
	root = "" if directory.is_empty() else directory.path_join(DIR_NAME)

func _path(id: String) -> String:
	return root.path_join(id.substr(0, 2)).path_join(id + ".json")

## {"revision": int, "updated": int, "data": String}; revision 0 and empty data when nothing is stored.
func read(id: String) -> Dictionary:
	var empty := {"revision": 0, "updated": 0, "data": ""}
	if root.is_empty() or id.is_empty():
		return empty
	var stored = ServerBackup.read_store(_path(id), -1, root.get_base_dir(), _readable).value
	if stored == null:
		return empty
	return {"revision": int(stored.revision), "updated": int(stored.get("updated", 0)), "data": String(stored.data)}

## Stores `text` when the stored revision is still `expected`. Returns {"ok", "revision", "error"}; the error
## is "conflict" (someone stored first), "too_large", "invalid" or "storage".
func write(id: String, expected: int, text: String, now: int) -> Dictionary:
	if root.is_empty() or id.is_empty():
		return {"ok": false, "revision": 0, "error": "storage"}
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return {"ok": false, "revision": 0, "error": "too_large"}
	if not JSON.parse_string(text) is Dictionary:
		return {"ok": false, "revision": 0, "error": "invalid"}
	var current := read(id)
	if int(current.revision) != expected:
		return {"ok": false, "revision": int(current.revision), "error": "conflict"}
	var revision := expected + 1
	if not ServerStats.write_json(_path(id), {"revision": revision, "updated": now, "data": text}):
		return {"ok": false, "revision": expected, "error": "storage"}
	return {"ok": true, "revision": revision, "error": ""}

static func _readable(stored: Variant) -> bool:
	return stored is Dictionary and stored.get("data") is String and (stored.get("revision") is int or stored.get("revision") is float) \
		and JSON.parse_string(stored.data) is Dictionary

func delete(id: String) -> void:
	if root.is_empty() or id.is_empty():
		return
	var folder := _path(id).get_base_dir()
	if not DirAccess.dir_exists_absolute(folder):
		return
	for file in DirAccess.get_files_at(folder):
		if file.begins_with(id + ".json"): # copies set aside as damaged go too
			DirAccess.remove_absolute(folder.path_join(file))
