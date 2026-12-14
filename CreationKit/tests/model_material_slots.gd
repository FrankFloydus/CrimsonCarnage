extends SceneTree

const Slots := preload("../bridge/model_material_slots.gd")

var _failed := false
var _folder: String


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)


func _run() -> void:
	# PublishedModels rejects hidden paths, so the case uses a dedicated folder.
	_folder = "res://models/material_slots_fixture_%d" % OS.get_process_id()
	if DirAccess.make_dir_absolute(_folder) != OK:
		quit(2)
		return
	var initial := StandardMaterial3D.new()
	initial.resource_name = "Original"
	var alternate := StandardMaterial3D.new()
	alternate.resource_name = "Replacement"
	var original_path := _publish_material(initial, "original")
	var replacement_path := _publish_material(alternate, "replacement")
	if original_path.is_empty() or replacement_path.is_empty():
		_cleanup()
		quit(2)
		return
	var model := MeshInstance3D.new()
	model.name = "TestModel"
	var mesh := BoxMesh.new()
	mesh.material = initial
	model.mesh = mesh
	model.material_override = initial
	var scene := PackedScene.new()
	_check(scene.pack(model) == OK, "Could not pack test scene")
	model.free()
	var scene_path := _folder.path_join("static.tscn")
	_check(ResourceSaver.save(scene, scene_path) == OK, "Could not write test scene")
	var uid := ResourceUID.create_id()
	_check(ResourceSaver.set_uid(scene_path, uid) == OK, "Could not initialize test UID")
	var vegetation := FoliageType.new()
	vegetation.source = scene
	var foliage_path := _folder.path_join("plant.tres")
	_check(ResourceSaver.save(vegetation, foliage_path) == OK, "Could not write test foliage")
	var mesh_path := _folder.path_join("standalone.tres")
	_check(ResourceSaver.save(mesh, mesh_path) == OK, "Could not write test mesh")
	var store := Slots.new(_replace)
	for path in [scene_path, foliage_path, mesh_path]:
		var first := store.read(path)
		if not first.ok or first.slots.size() != 1:
			_check(false, "Missing a material slot in %s" % path)
			continue
		var slot: Dictionary = first.slots[0]
		_check(slot.material_path == original_path and slot.editable, "Missing original reference")
		var draft := {slot.id: replacement_path}
		var native := Slots.open(path)
		var proof := Slots.apply_draft(native, first.revision, draft)
		_check(proof.ok and proof.slots[0].material_path == replacement_path, "Draft did not apply")
		_check(store.read(path).revision == first.revision, "Draft changed the saved asset")
		native.model.free()
		var saved := store.save(path, first.revision, draft)
		if not saved.ok:
			_check(false, str(saved.get("error", "Could not save material assignment")))
			continue
		_check(saved.slots[0].material_path == replacement_path, "Saved assignment did not reopen")
		_check(saved.slots[0].original_path == original_path, "Original reference was lost")
		_check(not store.save(path, first.revision, {slot.id: ""}).ok, "A stale revision replaced the model")
		var restored := store.save(path, saved.revision, {slot.id: ""})
		_check(restored.ok and restored.slots[0].material_path == original_path and not restored.slots[0].override,
			"Original assignment was not restored")
	_check(Slots._uid(scene_path) == uid, "Scene UID changed during material assignment")
	_cleanup()
	if not _failed:
		print("Material slots PASS")
	quit(1 if _failed else 0)


func _publish_material(material: Material, filename: String) -> String:
	var path := _folder.path_join(filename + ".tres")
	if ResourceSaver.save(material, path) != OK:
		return ""
	material.take_over_path(path)
	return path


func _replace(stage: String, path: String, revision: String) -> String:
	if revision != FileAccess.get_sha256(path):
		return "Stale revision"
	return "" if DirAccess.rename_absolute(stage, path) == OK else "Could not replace the test asset"


func _cleanup() -> void:
	var folder := DirAccess.open(_folder)
	for path in folder.get_files():
		folder.remove(path)
	DirAccess.remove_absolute(_folder)
