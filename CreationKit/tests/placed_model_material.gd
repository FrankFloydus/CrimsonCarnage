extends SceneTree

# A managed scene with geometry and material on its root, like RockFormation.
const Props := preload("../bridge/prop_preview.gd")
const Changes := preload("../bridge/preview_asset_changes.gd")
const Models := preload("../bridge/published_models.gd")

var _folder := Models.root().path_join("placement_probe_" + Crypto.new().generate_random_bytes(10).hex_encode())
var _asset := _folder.path_join("summit.tscn")
var _material := _folder.path_join("layers.tres")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if Engine.is_editor_hint() or Models.root().is_empty() or DirAccess.make_dir_absolute(_folder) != OK:
		quit(2)
		return
	var level := Node3D.new()
	root.add_child(level)
	var camera := Camera3D.new()
	level.add_child(camera)
	var props := Props.new(level, camera)
	var objects := Node3D.new()
	objects.name = "WorldObjects"
	level.add_child(objects)
	props._store.container = objects
	props._store._assets[_asset] = "PackedScene"
	var ok := _exercise(props)
	level.free()
	for file in [_asset, _material, _folder.path_join("test.assets"), _folder.path_join("latest"), _folder]:
		if FileAccess.file_exists(file) or DirAccess.dir_exists_absolute(file):
			ok = DirAccess.remove_absolute(file) == OK and ok
	print("Placed model source inheritance and live refresh ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _write_model(version: int) -> bool:
	var material := StandardMaterial3D.new()
	material.resource_name = "Layers %d" % version
	if ResourceSaver.save(material, _material) != OK:
		return false
	var model := MeshInstance3D.new()
	model.name = "Summit"
	var mesh := BoxMesh.new()
	mesh.size = Vector3(version, 1, 1)
	model.mesh = mesh
	model.material_override = load(_material)
	var packed := PackedScene.new()
	var ok := packed.pack(model) == OK and ResourceSaver.save(packed, _asset) == OK
	model.free()
	return ok


func _exercise(props: Props) -> bool:
	if not _write_model(1):
		return false
	var pose := Transform3D(Basis(Vector3.UP, 0.4).scaled(Vector3.ONE * 1.8), Vector3(2, 4, 6))
	var id := props._new_object(_asset, pose)
	if id.is_empty():
		return false
	for i in 169:
		if props._new_object(_asset, Transform3D(Basis.IDENTITY, Vector3(i, 0, 0))).is_empty():
			return false
	props._select(id)
	var prop: Props.Placement = props._placements[id]
	prop.set_hidden(false, true)
	prop.locked = true
	var before := props.snapshot()
	var records := props._records()
	var objects := Node3D.new()
	objects.name = "WorldObjects"
	var packed := PackedScene.new()
	for save in 2:
		if not props._store._apply_records(objects, records).is_empty() or packed.pack(objects) != OK:
			objects.free()
			return false
		objects.free()
		var state := packed.get_state()
		for i in state.get_node_count():
			if state.get_node_name(i) == &"Model" and (state.get_node_instance(i) == null or state.get_node_property_count(i) != 0):
				push_error("Save %d froze source properties on a placement" % save)
				return false
		objects = packed.instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
		packed = PackedScene.new()
	# Keep the original PackedScene resident as it would be in a loaded world.
	if packed.pack(objects) != OK:
		objects.free()
		return false
	props._store._original = packed
	objects.free()
	var reader := Changes.new(_folder)
	if not _write_model(5):
		return false
	var file := FileAccess.open(_folder.path_join("test.assets"), FileAccess.WRITE)
	file.store_line(JSON.stringify([_asset, _material]))
	file.close()
	file = FileAccess.open(_folder.path_join("latest"), FileAccess.WRITE)
	file.store_string("published")
	file.close()
	props.refresh_assets(reader.poll())
	if props.snapshot() != before or props._records() != records or props._selected != id or not prop.ghost or not prop.locked:
		return false
	for placement: Props.Placement in props._placements.values():
		var model := placement.root.get_node("Model") as MeshInstance3D
		if model != placement.meshes[0] or model.material_override.resource_name != "Layers 5" or model.mesh.size.x != 5:
			push_error("Stale placement after publication: %s %s" % [model.material_override.resource_name, model.mesh.size])
			return false
	print("Refreshed ", props._placements.size(), " placements without changing the saved transforms")
	var reloaded := packed.instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
	var first := reloaded.get_child(0).get_node("Model") as MeshInstance3D
	if first.mesh.size.x != 5:
		reloaded.free()
		return false
	first.material_override = StandardMaterial3D.new()
	var custom := PackedScene.new()
	custom.pack(reloaded)
	props._store._original = custom
	var overridden := props._store.overridden_instances()
	var preserved := overridden.size() == 1 and overridden.has(reloaded.get_path_to(first))
	reloaded.free()
	if not preserved:
		push_error("The explicit material override was lost")
		return false
	return true
