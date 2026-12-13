extends SceneTree

# Two managed partitions, independent materials, one grouped history.
# Run create with --editor, then edit, reopen and cleanup in game processes.
const Store := preload("../bridge/worldspace_store.gd")
const Preview := preload("../bridge/terrain_preview.gd")
const ROOT := "res://.godot/creation_kit/partition_history_test"
const SCENE := ROOT + "/level.tscn"
const OWNER := ROOT + "/.test_scene"
const BASE := "res://world/materials/river_gravel.tres"
const METAL := "res://materials/prototype/playground_weather_metal.tres"
const EXTRA := "res://world/materials/forest_leaves.tres"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var step := args[0] if args.size() == 1 else ""
	var ok := false
	if step == "create" and Engine.is_editor_hint() and not DirAccess.dir_exists_absolute(ROOT):
		ok = _create()
	elif not Engine.is_editor_hint() and FileAccess.file_exists(OWNER) and FileAccess.get_file_as_string(OWNER) == SCENE:
		if step == "cleanup":
			Store._remove_created_tree(ROOT)
			ok = not DirAccess.dir_exists_absolute(ROOT)
		elif step in ["edit", "reopen"] and change_scene_to_file(SCENE) == OK:
			await scene_changed
			current_scene.get_node("Player").set_physics_process(false)
			for i in 4:
				await physics_frame
			ok = _exercise(step == "reopen")
	print("Partition history ", step, " ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _create() -> bool:
	if DirAccess.make_dir_recursive_absolute(ROOT) != OK:
		return false
	var marker := FileAccess.open(OWNER, FileAccess.WRITE)
	if not marker:
		return false
	marker.store_string(SCENE)
	marker.close()
	var store := Store.new()
	store._storage = ROOT
	store._folder = ROOT
	store._size = 64
	store._origin = Vector2(-64, -32)
	store._grid = Vector2i(2, 1)
	store._region = 1
	store._sculpt = 63
	store._paint = 128
	store._materials.assign([load(BASE), load(METAL)])
	var level := Node3D.new()
	level.name = "History"
	level.set_meta(&"worldspace_name", "History")
	level.set_meta(&"region_size", 1)
	var reason := store._assemble(level)
	if reason.is_empty():
		reason = Store._pack(level, SCENE)
	level.free()
	if not reason.is_empty():
		printerr(reason)
	return reason.is_empty()


func _exercise(reopen: bool) -> bool:
	var left := current_scene.get_node("Region_0_0") as StreamingWorld
	var right := current_scene.get_node("Region_1_0") as StreamingWorld
	var a := left.get_node("Terrain") as Terrain
	var b := right.get_node("Terrain") as Terrain
	if current_scene.get_node("WorldObjects").scene_file_path != ROOT + "/world_objects.tscn" \
			or current_scene.get_node("ClimateRegions").scene_file_path != ROOT + "/regions.tscn":
		return false
	var camera := Camera3D.new()
	root.add_child(camera)
	var view := Preview.new(current_scene, FileAccess.get_sha256(SCENE), camera)
	if not view.select(left, Vector2i.ZERO).ok or not view.sculpt({"command": "brush"}).ok:
		return false
	if reopen:
		if a.get_paint_target_material(&"layer_2") != load(EXTRA) or b.get_paint_target_material(&"layer_2") != null \
				or a.kit_layers_status().layers.size() != 2:
			return false
		# Changing the active partition releases the previous full-resolution
		# height grid. Compare both sources while both sessions are open.
		if not b.open_sculpt_session(current_scene, FileAccess.get_sha256(SCENE)).ok:
			return false
		return b.kit_layers_status().layers.size() == 1 and _seam(a, b) and _generated_pair(a, b) and _cut_matches(a, b, 0.0)
	var objects := FileAccess.get_sha256(ROOT + "/world_objects.tscn")
	if not view.sculpt({"command": "layers", "op": "create", "name": "Sculpt pass"}).ok:
		return false
	var groups := view._partitions
	if not groups.sample(Vector3(-0.2, 30, 0), Vector3.DOWN, 6, 1, false, 0.1, true, "", 0.5, 1, "raise", {}):
		printerr(groups.failure())
		return false
	if not view._command("end").ok or not _seam(a, b) or not view.sculpt({"command": "undo"}).ok \
			or not is_zero_approx(Array(a.get_heights()).max()) or not is_zero_approx(Array(b.get_heights()).max()) \
			or not view.sculpt({"command": "redo"}).ok or not _seam(a, b):
		return false
	var result := view.sculpt({"command": "palette", "op": "add", "material": EXTRA})
	if not result.ok or result.history_cursor != 3 or view.select(right, Vector2i.ZERO).ok:
		printerr(result)
		return false
	if groups.sample(Vector3(-0.2, 30, 0), Vector3.DOWN, 6, 1, false, 0.1, true, "layer_2", 0.5, 1, "paint", {}) \
			or not groups.failure().contains("Match the material") or groups.command("status").active:
		return false
	# EXTRA is a manual slot only on the left. Sampling it must still
	# erase across both partitions without adding a slot on the right.
	if not _generated_pair(a, b) or not _cut_matches(a, b, 1.0):
		return false
	if not groups.sample(Vector3(-0.2, 30, 0), Vector3.DOWN, 6, 1, true, 0.1, true, "layer_2", 0.5, 1, "paint", {}) \
			or not view._command("end").ok or not _cut_matches(a, b, 0.0) \
			or not view.sculpt({"command": "undo"}).ok or not _cut_matches(a, b, 1.0) \
			or not view.sculpt({"command": "redo"}).ok or not _cut_matches(a, b, 0.0):
		printerr("Generated cut failed at shared edge ", groups.failure())
		return false
	var saved := view.sculpt({"command": "save"})
	print("Grouped save ", saved)
	return saved.ok and not saved.dirty and saved.baked_cells == 2 and view.select(right, Vector2i.ZERO).ok \
			and FileAccess.get_sha256(ROOT + "/world_objects.tscn") == objects


func _generated_pair(a: Terrain, b: Terrain) -> bool:
	var mask := Image.create_empty(129, 129, false, Image.FORMAT_R8)
	mask.fill(Color.WHITE)
	var data := Resource.new()
	data.set_meta(&"weights", [mask])
	data.set_meta(&"materials", [load(EXTRA)])
	data.set_meta(&"uv", Vector4(2.0, 2.0, 0.5, 0.5) / 129.0)
	for terrain in [a, b]:
		terrain.get_parent().set_meta(&"creation_kit_preview", true)
		if not terrain.preview_generated_paint(data):
			return false
	return true


func _cut_matches(a: Terrain, b: Terrain, amount: float) -> bool:
	var left := a.kit_generated_weights_at(Vector2(1.0, 0.5))
	var right := b.kit_generated_weights_at(Vector2(0.0, 0.5))
	if left.size() != 1 or right.size() != 1 or not is_equal_approx(left[0], amount) or not is_equal_approx(right[0], amount):
		printerr("Expected ", amount, " at shared edge, got ", left, " and ", right)
		return false
	return true


func _seam(a: Terrain, b: Terrain) -> bool:
	var samples := a.get_heights()
	var other := b.get_heights()
	if samples.size() != 4096 or other.size() != samples.size() or Array(samples).max() <= 0.0:
		printerr("Unexpected seam grids ", samples.size(), " ", other.size())
		return false
	for z in 64:
		if not is_equal_approx(samples[z * 64 + 63], other[z * 64]):
			printerr("Seam mismatch ", z)
			return false
	return true
