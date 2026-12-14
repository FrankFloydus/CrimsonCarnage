extends "material_editor_roundtrip.gd"

const MAPS := preload("../bridge/material_maps.gd")
const STACK := preload("../bridge/mesh_material_stack.gd")


func _initialize() -> void:
	var prefix := "res://materials/material_maps_test_%d" % OS.get_process_id()
	var target := prefix + ".tres"
	var albedo := prefix + "_albedo.res"
	var result := _run_maps(target, albedo)
	for path: String in [target, albedo, prefix + "_stage.tres", prefix + "_layers.tres"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	if result != "":
		push_error(result)
	else:
		print("Map generator read, save, conflict, recipe, ORM, alpha, restore PASS")
	quit(0 if result == "" else 1)


func _run_maps(target: String, albedo: String) -> String:
	var image := Image.create_empty(32, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 32:
			image.set_pixel(x, y, Color(x / 32.0, y / 16.0, 0.1, 0 if x == 0 else 1))
	var source := MAPS._texture(image, true)
	if ResourceSaver.save(source, albedo) != OK:
		return "Could not save source fixture."
	var original_hash := FileAccess.get_sha256(albedo)
	var store := STORE.new(_stage, _commit)
	var settings := {
		"roughness": {"black": 0.05, "contrast": 1.2, "gamma": 1.3, "invert": true},
		"ao": {"radius": 4, "strength": 2}, "height": {"blur": 0.5},
		"normal": {"strength": 3.5, "detail": 0.4, "flip_y": true}, "metallic": {"value": 0.4},
		"albedo": {"saturation": 0.3}, "opacity": {"threshold": 0.5, "grow": 0},
	}
	var fields := [{"key":"albedo_texture", "value":albedo}, {"key":"roughness_texture","value":albedo}]
	var data := {"name": "Fixture", "file_name": target.get_file().get_basename(), "map_settings":settings, "fields":fields}
	var draft := STORE.preview_draft(STORE.preview_base(""), fields, data)
	if not draft.ok or draft.maps.size() != 7:
		return "Incomplete draft: %s" % draft
	var saved := store.save("", "", data)
	if not saved.ok:
		return "Save failed: %s" % saved
	var reopened := store.read(target)
	if not reopened.ok or reopened.data.map_settings != settings:
		return "Reopen did not restore generator settings."
	var baked := STORE.preview_base(target) as BaseMaterial3D
	if not baked or baked.roughness_texture != baked.ao_texture or baked.metallic_texture != baked.roughness_texture:
		return "ORM texture not shared."
	var packed := baked.roughness_texture.get_image()
	if not packed or packed.get_size() != image.get_size() or baked.roughness_texture_channel != 1 or baked.metallic_texture_channel != 2:
		return "Broken ORM channels."
	var pixel := packed.get_pixel(10, 5)
	if absf(pixel.g - draft.maps.roughness.get_pixel(10, 5).r) > 0.01 or absf(pixel.b - 0.4) > 0.01:
		return "ORM channel mismatch: %s." % pixel
	if baked.albedo_texture.get_image().get_pixel(0, 2).a != 0 or not baked.normal_enabled or not baked.heightmap_enabled:
		return "Cutout or relief maps lost. Alpha=%s, normal=%s, height=%s" % [baked.albedo_texture.get_image().get_pixel(0, 2).a, baked.normal_enabled, baked.heightmap_enabled]
	var layer_path := target.get_basename() + "_layers.tres"
	var stack := {"mode":"masks", "layers":[{"material":target, "activation":"snow"}]}
	var layers := STACK.compile(baked, stack, {"mesh":BoxMesh.new(), "masks":image}, {})
	if ResourceSaver.save(layers, layer_path) != OK:
		return "Cannot save layers using a generated texture."
	var layered := STORE.preview_base(layer_path) as BaseMaterial3D
	if not layered or not layered.normal_texture.get_image() or not layered.get_meta(STACK.INPUTS).ms_pbr0.get_image():
		return "Missing base or layer texture after layer publication."
	if store.save(target, "obsolete", data).ok or store.save(target, reopened.revision, {"name":"Fixture","map_settings":{"roughness":{"black":1.0}}}).ok:
		return "Bad settings or stale revision accepted."
	if FileAccess.get_sha256(target) != reopened.revision:
		return "Conflict changed the material."
	var restored := store.save(target, reopened.revision, {"name":"Fixture","map_settings":{}})
	if not restored.ok:
		return "Could not remove generator: %s" % restored
	baked = STORE.preview_base(target) as BaseMaterial3D
	if baked.normal_enabled or baked.heightmap_enabled or baked.ao_enabled or baked.roughness_texture.resource_path != albedo or baked.albedo_texture.resource_path != albedo:
		return "Original maps not restored."
	if original_hash != FileAccess.get_sha256(albedo):
		return "Source overwritten."
	return ""
