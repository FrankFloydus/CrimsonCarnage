extends "res://CreationKit/bridge/content_bridge.gd"

# Run with the installed engine. Only unique fixture paths can be published here.
const Worlds := preload("../bridge/worldspace_store.gd")
const Store := preload("../bridge/environment_store.gd")
const Fields := preload("../bridge/environment_fields.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const LIBRARY := "res://data/environments/"
const LIGHT_SNOW := "res://addons/dynamic_sky/presets/light_snow.tres"

var _dir_existed := false
var _level: String
var _record: String
var _copy: String
var _failed := false


func _initialize() -> void:
	_test_environment.call_deferred()


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_failed = true
		printerr("FAIL ", message)
	return condition


func _test_environment() -> void:
	var id := "test_env_" + Crypto.new().generate_random_bytes(10).hex_encode()
	_level = "res://scenes/levels/" + id + ".tscn"
	_record = LIBRARY + id + ".tres"
	_copy = LIBRARY + id + "_copy.tres"
	_dir_existed = DirAccess.dir_exists_absolute(LIBRARY)
	if FileAccess.file_exists(_record) or FileAccess.file_exists(_copy) or FileAccess.file_exists(_level):
		quit(2)
		return
	await _exercise()
	var marker := Publication.DIRECTORY.path_join((_level + "\n").sha256_text() + ".event")
	for path: String in [_record, _copy, _level, marker]:
		if FileAccess.file_exists(path):
			_check(DirAccess.remove_absolute(path) == OK, "Could not remove " + path)
	if not _dir_existed and DirAccess.dir_exists_absolute(LIBRARY) and DirAccess.get_files_at(LIBRARY).is_empty():
		DirAccess.remove_absolute(LIBRARY)
	if not _failed:
		print("PASS Environment schema, capture, nested overrides, save/reopen all 17 groups, conflict, identity, assignment and runtime.")
	quit(1 if _failed else 0)


func _submit(request: Dictionary) -> Dictionary:
	return Store.dispatch(request, _replace_staged_file)


func _check_saved(changes: Dictionary, groups: Dictionary) -> void:
	var profile := Store.source(_record)
	var touched := {}
	for key: String in changes:
		var value: Variant = profile
		var expected: Variant = changes[key]
		touched[groups[key.get_slice("/", 0)]] = true
		for property in key.split("/"):
			if value == null:
				break
			value = value[int(property)] if value is Array else value.get(property)
		if value is Resource:
			value = true if expected is bool else value.resource_path
		if value is Array:
			value = value.size()
		if value is float and expected is float:
			_check(is_equal_approx(value, expected), "Reopened value differs for " + key)
		else:
			_check(value == expected, "Reopened value differs for " + key)
	_check(touched.size() >= 17, "Expected a roundtrip check for every group.")


# Exercise the new world assembly, including packing and baking, without
# registering the fixture as a launch scene or publishing any level assets.
func _check_new_world() -> void:
	var directory := "res://data/landscape/".path_join(_record.get_file().get_basename())
	if not _check(Store.Materials._project_path(directory), "Unsafe scene fixture path."):
		return
	if not _check(DirAccess.make_dir_absolute(directory) == OK, "Could not reserve temporary bake directory."):
		return
	var world := Worlds.new()
	world._folder = directory
	world._storage = directory
	world._region = 1
	world._origin = Vector2.ZERO
	world._size = 32
	world._grid = Vector2i.ONE
	world._sculpt = 63
	world._paint = 128
	world._environment = Store.load_profile(_record)
	world._materials.append(StandardMaterial3D.new())
	var level := Node3D.new()
	level.name = "EnvironmentAssembly"
	level.set_meta(&"worldspace_name", "Environment Assembly")
	var path := directory.path_join("assembly.tscn")
	var reason := world._assemble(level)
	if reason.is_empty():
		reason = Worlds._pack(level, path)
	level.free()
	if _check(reason.is_empty(), "World assembly failed. " + reason):
		var profile := Store._capture(path)
		_check(profile != null and profile.resource_path == _record, "New world failed to retain its Environment.")
	Worlds._remove_created_tree(directory)
	_check(not DirAccess.dir_exists_absolute(directory), "Temporary world bake still present.")


func _exercise() -> void:
	var file := FileAccess.open(_level, FileAccess.WRITE)
	if not _check(file != null, "Fixture must be writable."):
		return
	file.store_string("""[gd_scene format=3]

[ext_resource type="PackedScene" path="res://addons/dynamic_sky/dynamic_sky.tscn" id="1_sky"]
[ext_resource type="DynamicSkyWeather" path="res://addons/dynamic_sky/presets/clear.tres" id="2_clear"]

[node name="EnvironmentTest" type="Node3D"]
metadata/preserve = "unchanged"

[node name="DynamicSky" parent="." instance=ExtResource("1_sky")]
time_of_day = 11.0
start_weather = ExtResource("2_clear")

[node name="Region" type="StreamingWorld" parent="."]

[node name="Terrain" type="Terrain" parent="Region"]
""")
	file.close()
	var before := FileAccess.get_file_as_string(_level)
	var result := _submit({"operation": "read", "path": _level})
	if not _check(result.ok, str(result.get("error"))):
		return
	var groups := {}
	var groups_by_field := {}
	for f: Dictionary in result.fields:
		groups[f.group] = true
		groups_by_field[f.id] = f.group
	_check(result.fields.size() >= 56 and groups.size() >= 17, "Dynamic Sky sections were omitted.")
	var source := Store.source(_level)
	_check(is_equal_approx(source.time_of_day, 11.0), "Capture lost the level time.")
	var original_sun: float = source.sun_energy
	var original_clock: float = source.clock_settings.time_speed
	var changes := {"sun_energy": 1.93, "clock_settings/time_speed": 2.25, "astronomy": true,
			"astronomy/year": 2025, "additional_planets": 1, "additional_planets/0/enabled": true,
			"environment/glow_enabled": true, "climate": "res://addons/dynamic_sky/presets/temperate_climate.tres",
			"start_weather": LIGHT_SNOW, "night_temperature": -6.5,
			"snow_contact_enabled": false, "material_weather_settings/enabled": false,
			"cloud_shadow_settings/map_size_meters": 4200.0, "cloud_mode": 1,
			"look_settings/sky_intensity": 1.33, "drive_height_fog_from_weather": true,
			"volumetric_fog_settings/distance": 135.0, "lightning_energy": 1.85,
			"rainbow_settings/max_strength": 0.6, "interior_adjustments/probe_distance": 32.0}
	var draft := Fields.draft(source, changes)
	if not _check(draft.ok, str(draft.get("error"))):
		return
	_check(source.clock_settings.time_speed == original_clock and source.sun_energy == original_sun,
			"Draft must not change its source.")
	_check(not Fields.draft(source, {"script": "res://creation_kit.gd"}).ok, "Unknown fields are blocked.")
	_check(not Fields.draft(source, {"latitude": 150.0}).ok, "Range validation failed.")
	_check(not Fields.draft(source, {"climate": LIGHT_SNOW}).ok, "Wrong resource type accepted.")
	var request := {"operation": "save", "name": "Environment Test", "source": _level, "path": _record,
			"revision": result.revision, "changes": changes}
	var saved := _submit(request)
	if not _check(saved.ok, str(saved.get("error"))):
		return
	_check_saved(changes, groups_by_field)
	var uid_line := FileAccess.get_file_as_string(_record).get_slice("\n", 0)
	_check("uid=" in uid_line, "A new Environment must have a stable UID.")
	_check(not _submit(request).ok, "Duplicate creation must fail.")
	var update := {"operation": "save", "name": "Environment Test", "source": _record, "path": _record,
			"revision": saved.revision, "changes": {"day_temperature": 26}}
	var edited := _submit(update)
	if not _check(edited.ok, str(edited.get("error"))):
		return
	_check(FileAccess.get_file_as_string(_record).get_slice("\n", 0) == uid_line, "Save changed resource identity.")
	_check(not _submit(update).ok, "Stale edit must fail.")
	update["path"] = _copy
	update["name"] = "Environment Copy"
	update["revision"] = edited.revision
	update["changes"] = {"day_temperature": 20}
	var fork := _submit(update)
	if not _check(fork.ok, str(fork.get("error"))):
		return
	_check(FileAccess.get_file_as_string(_copy).get_slice("\n", 0) != uid_line, "Make Unique reused the source UID.")
	_check(Store.source(_record).day_temperature == 26 and Store.source(_copy).day_temperature == 20,
			"Make Unique must leave the original intact.")
	var assign := {"operation": "assign", "level": _level, "level_revision": result.revision,
			"path": _record, "revision": edited.revision}
	var linked := _submit(assign)
	if not _check(linked.ok, str(linked.get("error"))):
		return
	_check(not _submit(assign).ok, "Stale scene revision must fail.")
	var after := FileAccess.get_file_as_string(_level)
	_check(after.contains('metadata/preserve = "unchanged"') and after.count('configuration = ExtResource(') == 1,
			"Scene references were not preserved.")
	for line in before.split("\n", false):
		_check(after.contains(line), "Unrelated level data changed.")
	var marked := false
	for row in Store.catalog():
		if row.path == _record:
			marked = row.metadata.uses == 1
	_check(marked, "Catalogue lost the world reference.")
	var level := ResourceLoader.load(_level, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var runtime := level.instantiate()
	var observed := runtime.get_node("DynamicSky") as DynamicSky
	runtime.remove_child(observed)
	runtime.free()
	root.add_child(observed)
	await process_frame
	_check(observed.configuration != null and observed.configuration.resource_path == _record, "World lost its assigned Environment.")
	_check(is_equal_approx(observed.sun_energy, 1.93) and is_equal_approx(observed.time_of_day, 11.0),
			"Game startup did not apply the captured time and edited sun.")
	_check(observed.start_weather.resource_path == LIGHT_SNOW and observed.astronomy.year == 2025 and
			observed.additional_planets.size() == 1 and observed.climate != null,
			"The game lost an environment setting or external resource.")
	observed.free()
	var swap := {"operation": "assign", "level": _level, "level_revision": FileAccess.get_sha256(_level),
			"path": _copy, "revision": fork.revision}
	if _check(_submit(swap).ok, "Could not change the assigned Environment."):
		var replaced := FileAccess.get_file_as_string(_level)
		_check(not replaced.contains(_record) and replaced.count(_copy) == 1 and
				Store.source(_level).resource_path == _copy, "Reassignment retained a stale reference.")
	_check_new_world()
