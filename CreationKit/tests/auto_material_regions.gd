extends "res://CreationKit/bridge/region_store.gd"

# --headless --path DreadOrigin --script res://CreationKit/tests/auto_material_regions.gd
# Exercise the real map serializer and revision checks without opening any level.
var _level_path: String
var _map_path: String
var _world_profile: String
var _zone_profile: String
var _base_path: String


func _initialize() -> void:
	_exercise.call_deferred()


func _exercise() -> void:
	if DisplayServer.get_name() != "headless" or Engine.is_editor_hint():
		quit(2)
		return
	var key := "region_probe_" + Crypto.new().generate_random_bytes(12).hex_encode()
	_level_path = "res://scenes/levels/" + key + ".tscn"
	_map_path = "res://world/" + key + "/regions.tscn"
	_base_path = "res://world/materials/" + key + ".tres"
	_zone_profile = AutoMaterialStore.FOLDER + key + "_zone.tres"
	_world_profile = AutoMaterialStore.FOLDER + key + "_world.tres"
	var event := Publication.DIRECTORY.path_join((_level_path + "\n" + _map_path).sha256_text() + ".event")
	var files := [_map_path, _world_profile, _zone_profile, _base_path, event]
	for file: String in files:
		if (file != event and not _is_project_file(file)) or FileAccess.file_exists(file):
			quit(2)
			return
	if DirAccess.make_dir_absolute(_map_path.get_base_dir()) != OK:
		quit(2)
		return
	var ok := _round_trip()
	for file: String in files:
		if FileAccess.file_exists(file) and DirAccess.remove_absolute(file) != OK:
			printerr("Cleanup failed ", file)
			ok = false
	if DirAccess.remove_absolute(_map_path.get_base_dir()) != OK:
		ok = false
	print("Auto Material regions ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _round_trip() -> bool:
	if DirAccess.make_dir_recursive_absolute(AutoMaterialStore.FOLDER) != OK \
			or DirAccess.make_dir_recursive_absolute(_base_path.get_base_dir()) != OK \
			or ResourceSaver.save(StandardMaterial3D.new(), _base_path) != OK:
		return false
	for path: String in [_zone_profile, _world_profile]:
		var profile := TerrainAutoMaterial.new()
		profile.base_material = ResourceLoader.load(_base_path) as BaseMaterial3D
		if ResourceSaver.save(profile, path) != OK:
			return false

	var climate := {
		"id": "weather", "name": "Weather", "climate": "", "weather": PRESETS + "clear.tres",
		"points": [[0, 0], [1, 0], [1, 1]], "min_height": -50, "max_height": 100,
		"priority": -1, "falloff": 0.0, "enabled": true,
	}
	var zone := {
		"id": "landscape", "name": "Foothills", "profile": _zone_profile,
		"points": [[-80, -40], [80, -40], [80, 40], [-80, 40]], "priority": 5, "falloff": 30.25,
	}
	var first := _save_map(_level_path, _map_path, "", [climate], [], [zone], _world_profile,
			{&"external_marker": Vector2i(23, 45)})
	if not first.ok:
		printerr(first.error)
		return false
	if first.regions[0].has("color") or first.auto_regions[0].has("color"):
		return false
	var uid := _scene_uid(_map_path)
	climate["color"] = "#5ba6e0"
	zone["color"] = "#e49528"
	var colored := _save(_level_path, _map_path, first.revision, [climate], [zone], _world_profile)
	if not colored.ok or colored.regions[0].get("color") != climate.color or colored.auto_regions[0].get("color") != zone.color:
		return false
	var packed := ResourceLoader.load(_map_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var root_map := packed.instantiate() as Node3D
	var entries: Array = root_map.get_meta(AUTO_REGIONS)
	var default_profile := root_map.get_meta(AUTO_DEFAULT) as TerrainAutoMaterial
	var valid: bool = default_profile != null and default_profile.resource_path == _world_profile \
			and root_map.get_child_count() == 1 and root_map.get_child(0) is DynamicSkyWeatherZone \
			and root_map.get_child(0).get_meta(REGION_COLOR, "") == climate.color \
			and entries.size() == 1 and entries[0].profile is TerrainAutoMaterial and entries[0].get("color") == zone.color \
			and entries[0].profile.resource_path == _zone_profile and entries[0].polygon is PackedVector2Array \
			and entries[0].polygon[0] == Vector2(-80, -40) and entries[0].priority == 5 \
			and is_equal_approx(entries[0].falloff, 30.25)
	root_map.free()
	if not valid:
		return false

	for malformed: Dictionary in [{"profile": _base_path}, {"priority": 0.25}, {"falloff": -1},
			{"points": [[-1, -1], [1, 1], [1, -1], [-1, 1]]}]:
		var bad := zone.duplicate()
		bad.merge(malformed, true)
		if _save(_level_path, _map_path, colored.revision, [climate], [bad], _world_profile).ok:
			return false
	for color: Variant in [null, 123456, "", "123456", "#abc", "#ff00ff80", "#12xz56", "#ff0000\n"]:
		var bad_climate := climate.duplicate()
		var bad_zone := zone.duplicate()
		bad_climate.color = color
		bad_zone.color = color
		if _save(_level_path, _map_path, colored.revision, [bad_climate], [zone], _world_profile).ok \
				or _save(_level_path, _map_path, colored.revision, [climate], [bad_zone], _world_profile).ok:
			return false
	if FileAccess.get_sha256(_map_path) != colored.revision:
		return false

	var renamed := _rename_cell(_level_path, _map_path, {
		"revision": colored.revision, "x": 1, "z": 0, "name": "Crossing"}, {"authored_cells": [[1, 0]]})
	if not renamed.ok or _save(_level_path, _map_path, colored.revision, [], [], "").ok:
		return false
	var reopened := _read(_level_path, _map_path)
	if not reopened.ok or reopened.regions[0].get("color") != climate.color or reopened.auto_regions[0].get("color") != zone.color:
		return false
	var legacy := _save(_level_path, _map_path, renamed.revision, [])
	if not legacy.ok or not legacy.regions.is_empty() or legacy.cell_names.size() != 1 \
			or legacy.auto_default != _world_profile or legacy.auto_regions.size() != 1 \
			or legacy.auto_regions[0].profile != _zone_profile or legacy.auto_regions[0].id != zone.id \
			or legacy.auto_regions[0].get("color") != zone.color:
		return false
	var cleared := _save(_level_path, _map_path, legacy.revision, [], [], "")
	var extra_meta := {}
	if not _read(_level_path, _map_path, extra_meta).ok or extra_meta.get(&"external_marker") != Vector2i(23, 45):
		return false
	return cleared.ok and cleared.auto_default == "" and cleared.auto_regions.is_empty() \
			and cleared.cell_names[0].name == "Crossing" and _scene_uid(_map_path) == uid
