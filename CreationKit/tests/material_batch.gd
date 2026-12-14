extends "material_editor_roundtrip.gd"

const Batch := preload("../bridge/material_batch.gd")
const Slots := preload("../bridge/model_material_slots.gd")
const Stack := preload("../bridge/mesh_material_stack.gd")


func _initialize() -> void:
	var prefix := "res://models/batch_probe_%d" % OS.get_process_id()
	var material_path := prefix + "_base.tres"
	var path := prefix + ".tres"
	var image := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color.BEIGE)
	PortableCompressedTexture2D.set_keep_all_compressed_buffers(true)
	var tex := PortableCompressedTexture2D.new()
	tex.keep_compressed_buffer = true
	tex.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.resource_name = "Batch"
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	var ok := ResourceSaver.save(mat, material_path) == OK
	mat.take_over_path(material_path)
	mesh.surface_set_material(0, mat)
	ok = ok and ResourceSaver.save(mesh, path) == OK
	if ok:
		ok = _test(path, material_path)
	var reopened := Slots.new(_commit).read(path)
	for slot in reopened.get("slots", []):
		preload("mesh_layer_save.gd").cleanup(slot, prefix.get_base_dir())
	for file in [path, material_path]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)
	print("Batch material test ", "PASS" if ok else "FAILED")
	quit(0 if ok else 1)


func _test(path: String, material_path: String) -> bool:
	for label in ["Foliage Temperate", "Rock Arctic"]:
		var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/creation_kit/material_recipes/" + label + ".json"))
		var error := Stack.validate(preset.stack)
		if not error.is_empty():
			printerr(error)
			return false
	var request := {"path": path, "revision": "stale", "mode": "generate"}
	var before := FileAccess.get_sha256(material_path)
	if Batch.run(request, _stage, _commit).ok or before != FileAccess.get_sha256(material_path):
		return false
	request.revision = FileAccess.get_sha256(path)
	for mode in ["generate", "regenerate"]:
		request.mode = mode
		var result := Batch.run(request, _stage, _commit)
		if not result.ok or result.changes.size() != 1:
			printerr(result)
			return false
		var record := STORE.new(_stage, _commit).read(material_path)
		if not record.ok or not record.data.map_settings.has("roughness"):
			return false
	request.mode = "recipe"
	request.recipe = JSON.parse_string(FileAccess.get_file_as_string("res://data/creation_kit/material_recipes/Foliage Temperate.json"))
	var applied := Batch.run(request, _stage, _commit)
	if not applied.ok or applied.changes.size() != 2:
		printerr(applied)
		return false
	request.mode = "rebuild"
	request.erase("recipe")
	request.revision = FileAccess.get_sha256(path)
	var rebuilt := Batch.run(request, _stage, _commit)
	if not rebuilt.ok:
		printerr(rebuilt)
		return false
	var reopened := Slots.new(_commit).read(path)
	return reopened.ok and reopened.slots[0].mesh_stack.layers.size() == 4 and reopened.slots[0].masks.size() == 4
