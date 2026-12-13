extends SceneTree

# DreadEngine.exe --headless --path DreadOrigin --script res://CreationKit/tests/region_paint_retouch.gd
# A private one-cell store owns every file. No existing level or material is used.
const Authoring := preload("../bridge/terrain_preview.gd")
const Worlds := preload("../bridge/worldspace_store.gd")
const Generation := preload("../bridge/region_generation.gd")
const SIDE := 64
const PITCH := 128
const CENTER := Vector2(0.5, 0.5)
const ADD := Vector2(0.75, 0.5)
const COVER := Vector2(0.25, 0.5)
const RADIUS := 3.0
const TOLERANCE := 2.0 / 255.0

var _store: String
var _scene: String
var _sand: String
var _grass: String
var _gravel: String
var _terrain: Terrain
var _level: Node3D
var _palette_key: StringName


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		printerr("Run this fixture in headless game mode.")
		quit(2)
		return
	_store = "res://data/landscape/retouch_" + Crypto.new().generate_random_bytes(12).hex_encode()
	if DirAccess.make_dir_recursive_absolute(_store.get_base_dir()) != OK or DirAccess.make_dir_absolute(_store) != OK:
		printerr("Cannot reserve disposable store ", _store)
		quit(2)
		return
	_scene = _store.path_join("level.tscn")
	_sand = _store.path_join("sand.tres")
	_grass = _store.path_join("grass.tres")
	_gravel = _store.path_join("gravel.tres")
	var source := Node3D.new()
	var ok := _build(source)
	source.free()
	if ok:
		ok = await _open()
	if ok:
		ok = _edit()
	_release()
	if ok:
		await process_frame
		ok = await _open()
		if ok:
			ok = _verify_saved()
		_release()
	Worlds._remove_created_tree(_store)
	if DirAccess.dir_exists_absolute(_store):
		printerr("Fixture cleanup failed ", _store)
		ok = false
	print("Region paint retouch ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _surface(amount: int) -> Resource:
	# Sand is the base. Grass covers the cell before the gravel footprint.
	# Two untouched samples outside the footprint test independent overrides.
	var size := PITCH + 1
	var grass := Image.create_empty(size, size, false, Image.FORMAT_R8)
	var gravel := Image.create_empty(size, size, false, Image.FORMAT_R8)
	grass.fill(Color.WHITE)
	gravel.fill(Color.BLACK)
	var original: Array[Image] = [grass.duplicate() as Image]
	var footprint := Rect2i(48, 48, 33, 33)
	grass.fill_rect(footprint, Color8(255 - amount, 0, 0))
	gravel.fill_rect(footprint, Color8(amount, 0, 0))
	var ratio := float(PITCH) / (SIDE * size)
	var weights: Array[Image] = [grass, gravel]
	return Generation.paint_resource([load(_grass), load(_gravel)], {
		"paths": PackedStringArray([_grass, _gravel]), "weights": weights,
		"uv": Vector4(ratio, ratio, 0.5 / size, 0.5 / size),
		"underpaint": {"paths": PackedStringArray([_grass]), "weights": original},
	})


func _build(level: Node3D) -> bool:
	for path: String in [_sand, _grass, _gravel]:
		var material := StandardMaterial3D.new()
		material.resource_name = path.get_file().get_basename()
		if ResourceSaver.save(material, path) != OK:
			return false
	level.name = "RegionalRetouch"
	level.set_meta(&"worldspace_name", "Retouch fixture")
	var player := Node3D.new()
	player.name = "Player"
	level.add_child(player)
	player.owner = level
	var map := Node3D.new()
	map.name = "ClimateRegions"
	level.add_child(map)
	map.owner = level
	var builder := Worlds.new()
	builder._grid = Vector2i.ONE
	builder._size = SIDE
	builder._origin = -CENTER * SIDE
	builder._region = 1
	builder._storage = _store
	builder._sculpt = 63
	builder._paint = PITCH
	builder._materials.append(load(_sand))
	var issue := builder._partition(level, Vector2i.ZERO)
	if not issue.is_empty():
		printerr(issue)
		return false
	var paint := _surface(255)
	var resource_path := _store.path_join("generated.res")
	if not paint or ResourceSaver.save(paint, resource_path) != OK:
		return false
	var terrain := level.get_node("Region_0_0/Terrain") as Terrain
	map.set_meta(&"terrain_generated_paint", {terrain.storage_path: load(resource_path)})
	# Keep the resource index in its own subscene, like a published world.
	var maps := _store.path_join("maps")
	var region_scene := maps.path_join("regions.tscn")
	if DirAccess.make_dir_absolute(maps) != OK or not Worlds._pack(map, region_scene).is_empty():
		return false
	map.free()
	var regions := (load(region_scene) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	level.add_child(regions)
	regions.owner = level
	return Worlds._pack(level, _scene).is_empty()


func _open() -> bool:
	var scene := ResourceLoader.load(_scene, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE if _palette_key.is_empty() else ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
	if not scene:
		return false
	_level = scene.instantiate() as Node3D
	var world := _level.get_node("Region_0_0") as StreamingWorld
	_terrain = world.get_node("Terrain") as Terrain
	world.set_meta(&"creation_kit_preview", true)
	root.add_child(_level)
	for tick in 120:
		await physics_frame
		if world.get_diagnostics().active_cells == 1:
			break
	var state := _terrain.open_sculpt_session(_level, FileAccess.get_sha256(_scene))
	if not state.ok or world.get_diagnostics().active_cells != 1:
		printerr("Could not open disposable cell ", state)
		return false
	return true


func _release() -> void:
	if is_instance_valid(_level):
		_level.free()
	_level = null
	_terrain = null


func _ray(point: Vector2) -> Vector3:
	var world := _terrain.get_parent() as StreamingWorld
	return world.to_global(Vector3(point.x * SIDE, 40, point.y * SIDE) - world.get_origin_offset())


func _pick(point: Vector2, expected: StringName) -> bool:
	var actual := _terrain.pick_paint_target(_ray(point), Vector3.DOWN, RADIUS)
	if actual != expected:
		printerr("Pick at ", point, " expected ", expected, " got ", actual)
		return false
	return true


func _weights(point: Vector2, grass: float, gravel: float) -> bool:
	var actual := _terrain.kit_generated_weights_at(point)
	if actual.size() != 2 or not (absf(actual[0] - grass) <= TOLERANCE and absf(actual[1] - gravel) <= TOLERANCE):
		printerr("Generated weights at ", point, " expected ", [grass, gravel], " got ", actual)
		return false
	return true


func _command(action: StringName) -> bool:
	var state := _terrain.sculpt_command(action)
	if not state.ok:
		printerr("Command failed ", action, " ", state)
	return state.ok


func _stroke(point: Vector2, target: StringName, shift := false, strength := 1.0) -> bool:
	if not _terrain.paint_sample(_ray(point), Vector3.DOWN, RADIUS, strength, shift, 0.016,
			true, target, 0.0, 1.0, &"paint", {"gamma": 1.0}):
		printerr("Rejected stroke ", point, " ", target, " Shift ", shift, " strength ", strength)
		return false
	return _command(&"end")


func _target(path: String) -> StringName:
	for row: Dictionary in _terrain.kit_palette_status().targets:
		if row.material == path:
			return StringName(row.key)
	return &""


func _edit() -> bool:
	var gravel := StringName("@generated:" + _gravel)
	var grass := StringName("@generated:" + _grass)
	if _target(_sand) != &"base" or not _target(_gravel).is_empty() or not _pick(CENTER, gravel) or not _pick(ADD, grass):
		return false
	var camera := Camera3D.new()
	_level.add_child(camera)
	camera.global_position = _ray(CENTER)
	camera.rotation_degrees.x = -90.0
	var author := Authoring.new(_level, FileAccess.get_sha256(_scene), camera)
	if not author.select(_terrain.get_parent(), Vector2i.ZERO).ok:
		return false
	if not author._materials.has(str(gravel)) or not author._materials.has("@restore"):
		printerr("Missing generated or restore brush row.")
		return false
	author._choose({"kind": "Material", "key": "base"})
	if author._native_target() != "@base":
		return false
	author._choose({"kind": "Material", "key": "@restore"})
	if author._native_target() != "base":
		return false
	# Send the real preview event from Sculpt rather than assigning a brush key.
	author._session = true
	author._enabled = true
	author._paint_latched = false
	var mouse := InputEventMouseButton.new()
	mouse.pressed = true
	mouse.ctrl_pressed = true
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.position = camera.unproject_position(_ray(CENTER) + Vector3.DOWN * 40.0)
	if not author.handle_input(mouse) or not author._active_paint() or author._native_target() != str(gravel):
		printerr("Sampling did not activate the generated material ", author._native_target())
		return false
	if not _stroke(ADD, gravel, true) or _terrain.sculpt_command(&"status").dirty:
		printerr("Invisible eraser marks on unpainted ground.")
		return false
	# Lift Shift mid-gesture. One Undo must remove both the cut and auto-assignment.
	if not _terrain.paint_sample(_ray(CENTER), Vector3.DOWN, RADIUS, 1.0, true, 0.016,
			true, gravel, 0.0, 1.0, &"paint", {"gamma": 1.0}) or not _terrain.paint_sample(
			_ray(ADD), Vector3.DOWN, RADIUS, 1.0, false, 0.016, false, gravel, 0.0, 1.0, &"paint", {}) or not _command(&"end"):
		printerr("Changing direction on a generated-only brush failed.")
		return false
	author._cache_landscape()
	if _target(_gravel).is_empty() or author._paint_target != str(_target(_gravel)) or not _weights(CENTER, 1, 0) or not _pick(ADD, _target(_gravel)):
		printerr("No automatic assignment on the first positive pass.")
		return false
	if not _command(&"undo") or not _target(_gravel).is_empty() or not _weights(CENTER, 0, 1):
		return false
	author._cache_landscape()
	if author._paint_target != str(gravel) or not _command(&"redo") or not _weights(CENTER, 1, 0) or not _command(&"undo"):
		return false
	if not _stroke(CENTER, gravel, true, 0.25) or not _weights(CENTER, 0.25, 0.75) or not _weights(ADD, 1, 0):
		return false
	# Regeneration changes the original amount. The saved correction is
	# relative and must survive the replacement of the preview resource.
	if not _terrain.preview_generated_paint(_surface(153)) or not _weights(CENTER, 0.55, 0.45):
		return false
	if not _command(&"undo") or not _weights(CENTER, 0.4, 0.6) or not _command(&"redo") or not _weights(CENTER, 0.55, 0.45):
		return false
	if not _terrain.preview_generated_paint(_surface(255)) or not _weights(CENTER, 0.25, 0.75):
		return false
	if not _stroke(CENTER, gravel, true) or not _weights(CENTER, 1, 0) or not _pick(CENTER, grass):
		return false
	if not _stroke(CENTER, &"base") or not _weights(CENTER, 0, 1) or not _pick(CENTER, gravel):
		return false
	# Adding sampled gravel to untouched grass must register a manual target.
	if not _stroke(ADD, gravel):
		return false
	if _terrain.kit_manual_coverage_at(ADD) < 1.0 - TOLERANCE:
		printerr("Inspect failed to detect a covering manual stroke")
		return false
	_palette_key = _target(_gravel)
	if _palette_key.is_empty() or not _pick(ADD, _palette_key) or not _pick(CENTER, _palette_key) or not _weights(ADD, 1, 0):
		printerr("Missing or inconsistent paint assignment ", _terrain.kit_palette_status())
		return false
	if not _stroke(CENTER, _palette_key, true) or not _weights(CENTER, 1, 0) or not _pick(CENTER, grass):
		return false
	if not _stroke(COVER, &"@base") or not _weights(COVER, 0, 0) or not _pick(COVER, &"base"):
		return false
	if not _stroke(COVER, &"base") or not _weights(COVER, 1, 0) or not _pick(COVER, grass):
		return false
	if not _command(&"undo") or not _weights(COVER, 0, 0):
		return false
	var saved := _terrain.sculpt_command(&"save_group")
	if not saved.ok or saved.dirty or saved.baked_cells != 1:
		printerr("Bake failed ", saved)
		return false
	print("Retouched ", saved.baked_cells, " cell. Reopening from disk.")
	return _command(&"close")


func _verify_saved() -> bool:
	if _target(_gravel) != _palette_key or _terrain.sculpt_command(&"status").dirty:
		printerr("Saved palette or clean state was lost.")
		return false
	return _weights(CENTER, 1, 0) and _pick(CENTER, StringName("@generated:" + _grass)) \
			and _weights(ADD, 1, 0) and _pick(ADD, _palette_key) and _weights(COVER, 0, 0) and _pick(COVER, &"base") \
			and _stroke(CENTER, &"base") and _weights(CENTER, 0, 1) and _pick(CENTER, _palette_key) \
			and _command(&"discard") and _weights(CENTER, 1, 0) and _command(&"close")
