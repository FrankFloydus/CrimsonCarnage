extends "res://CreationKit/bridge/content_bridge.gd"

# --headless --path DreadOrigin --script res://CreationKit/tests/auto_material_records.gd
# This test owns only randomly named records. It never loads or changes a world.
var _request_path: String
var _profile_path: String
var _surface_path: String
var _temporary: Array[String] = []


func _initialize() -> void:
	_exercise.call_deferred()


func _exercise() -> void:
	if DisplayServer.get_name() != "headless" or Engine.is_editor_hint():
		quit(2)
		return
	var key := "kit_probe_" + Crypto.new().generate_random_bytes(12).hex_encode()
	_request_path = "user://" + key + ".json"
	_profile_path = AutoMaterialStore.FOLDER + key + ".tres"
	_surface_path = "res://world/materials/" + key + ".tres"
	if FileAccess.file_exists(_profile_path) or FileAccess.file_exists(_surface_path) or FileAccess.file_exists(_request_path):
		quit(2)
		return
	_temporary.append_array([_request_path, _profile_path, _surface_path, _authored_defaults_path(_profile_path)])
	var ok := _round_trip()
	for path in _temporary:
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
			printerr("Cleanup failed ", path)
			ok = false
	print("Auto Material records ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _request(action: String, extra: Dictionary = {}, expect_ok := true) -> Dictionary:
	var request := {"action": action, "type": AutoMaterialStore.TYPE_NAME, "path": _profile_path}
	request.merge(extra, true)
	if not _write_bytes(_request_path, JSON.stringify(request).to_utf8_buffer()):
		return {"ok": false}
	var result := _dispatch(_request_path)
	if result.ok != expect_ok:
		printerr("Unexpected ", action, " result ", result.get("error", "accepted"))
	return result


func _round_trip() -> bool:
	var material := StandardMaterial3D.new()
	material.resource_name = "Temporary Terrain Surface"
	material.albedo_color = Color(0.82, 0.55, 0.44)
	if not MaterialStore._project_path(_surface_path) or DirAccess.make_dir_recursive_absolute(_surface_path.get_base_dir()) != OK:
		return false
	if ResourceSaver.save(material, _surface_path) != OK:
		return false
	var draft := _request("new_auto_material")
	if not draft.ok or draft.data.details.size() != AutoMaterialStore.DETAILS.size():
		return false
	var data: Dictionary = draft.data
	data.name = "Auto Material Test"
	var payload := {"revision": "", "data": data}
	if _request("save", payload, false).ok:
		return false
	for slot: String in AutoMaterialStore.SLOTS:
		data[slot] = _surface_path
	data.details.snow_line = 246.75
	data.details.wetness = 0.45
	data.slope_start = 60.0
	data.slope_end = 10.0
	if _request("save", payload, false).ok or FileAccess.file_exists(_profile_path):
		return false
	data.slope_start = 5.0
	var first := _request("save", payload)
	if not first.ok:
		return false
	_temporary.append(_creation_receipt(_profile_path, first.revision))
	var uid := _preserved_uid(_profile_path)
	var reopened := _request("read")
	if not reopened.ok or uid == ResourceUID.INVALID_ID or not is_equal_approx(reopened.data.details.snow_line, 246.75):
		return false
	for slot: String in AutoMaterialStore.SLOTS:
		if reopened.data[slot] != _surface_path:
			return false
	var found := false
	for row in AutoMaterialStore.catalog():
		if row.path == _profile_path and row.name == data.name and row.metadata.base_path == _surface_path:
			found = true
	if not found or AutoMaterialStore.load_profile(_surface_path) != null:
		return false
	var profile := AutoMaterialStore.load_profile(_profile_path)
	if not profile or profile.resource_path != _profile_path:
		return false
	var terrain := Terrain.new()
	terrain.auto_terrain_material = profile
	var assigned := terrain.auto_terrain_material == profile and profile.base_material.resource_path == _surface_path
	terrain.free()
	if not assigned:
		return false
	payload.revision = first.revision
	data.name = "Changed Auto Material"
	data.details.wetness = 1.5
	if _request("save", payload, false).ok:
		return false
	data.details.wetness = 0.9
	var second := _request("save", payload)
	if not second.ok or second.revision == first.revision or _preserved_uid(_profile_path) != uid:
		return false
	if _request("save", payload, false).ok or FileAccess.get_sha256(_profile_path) != second.revision:
		return false
	var undo := _request("restore", {"revision": second.revision, "snapshot": second.history.before})
	if not undo.ok or undo.revision != first.revision:
		return false
	var copied := _request("duplicate", {"source": _profile_path})
	if not copied.ok:
		return false
	_temporary.append(copied.path)
	_temporary.append(_creation_receipt(copied.path, copied.revision))
	var copy_uid := _preserved_uid(copied.path)
	if copy_uid == ResourceUID.INVALID_ID or copy_uid == uid or not _request("read", {"path": copied.path}).ok:
		return false
	var deleted := _request("delete", {"revision": first.revision})
	if not deleted.ok or FileAccess.file_exists(_profile_path):
		return false
	print("Checked 8 slots, details, base and slope validation, revisions, UID, duplicate, assignment, undo, delete")
	return true
