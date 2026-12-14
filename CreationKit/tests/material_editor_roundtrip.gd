extends SceneTree

const STORE := preload("../bridge/material_store.gd")


func _initialize() -> void:
	var prefix := "res://materials/material_editor_test_%d" % OS.get_process_id()
	var target := prefix + ".tres"
	var shader_path := prefix + ".gdshader"
	var ok := _exercise(target, shader_path)
	for path: String in [target, shader_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	if not ok:
		push_error("Material authoring round trip failed.")
	else:
		print("Material authoring round trip PASS")
	quit(0 if ok else 1)


func _exercise(target: String, shader_path: String) -> bool:
	var file := FileAccess.open(shader_path, FileAccess.WRITE)
	if not file:
		return false
	file.store_string("""shader_type spatial;
group_uniforms Surface;
uniform float edge : hint_range(0.0, 1.0, 0.1) = 0.4;
uniform vec4 tint : source_color = vec4(0.5, 0.4, 0.3, 1.0);
uniform vec2 offsets = vec2(0.75, 0.25);
uniform bool show_edge = true;
uniform int quantization : hint_range(1, 16, 1) = 6;
instance uniform float ignored_sample = 0.5;
void fragment() {
	ALBEDO = tint.rgb * (edge + offsets.x) * float(quantization);
}
""")
	file.close()
	var store := STORE.new(_stage, _commit)
	var source := store.read("")
	if not source.ok or source.data.material_type != "Standard":
		return false
	var settings := {"material_type": "Custom Shader", "shader": shader_path}
	var schema := store.read("", "", settings)
	if not schema.ok:
		printerr(schema)
		return false
	var definitions := {}
	for field: Dictionary in schema.data.fields:
		definitions[field.key] = field
	if definitions.size() != 5 or not definitions.has("edge") or not definitions.has("offsets"):
		printerr(definitions)
		return false
	if not is_equal_approx(definitions.edge.value, 0.4) or definitions.edge.group != "Surface":
		return false
	var fields := [{"key": "edge", "value": 0.7}, {"key": "tint", "value": [0.2, 0.3, 0.4, 1.0]},
			{"key": "offsets", "value": [0.2, 0.8]}, {"key": "show_edge", "value": false},
			{"key": "quantization", "value": 3}]
	var preview := STORE.preview_draft(STORE.preview_base(""), fields, settings)
	if not preview.ok or not is_equal_approx(preview.material.get_shader_parameter("edge"), 0.7):
		printerr(preview)
		return false
	var data := settings.duplicate()
	data.merge({"name": "Fixture", "file_name": target.get_file().get_basename(), "fields": fields})
	var saved := store.save("", "", data)
	if not saved.ok:
		printerr(saved)
		return false
	if store.save(target, "obsolete", data).ok:
		return false
	var reopened := store.read(target)
	if not reopened.ok or reopened.data.material_type != "Custom Shader":
		return false
	var loaded := STORE.preview_base(target) as ShaderMaterial
	if not loaded or not is_equal_approx(loaded.get_shader_parameter("edge"), 0.7) or loaded.get_shader_parameter("show_edge"):
		return false
	var builtin := store.save(target, reopened.revision, {"name": "Landscape", "material_type": "Landscape",
			"fields": [{"key": "dread_sand_response", "value": 0.0}]})
	if builtin.ok:
		return false
	builtin = store.save(target, reopened.revision, {"name": "Landscape", "material_type": "Landscape",
			"fields": [{"key": "dread_dust_response", "value": 0.0}]})
	if not builtin.ok:
		printerr(builtin)
		return false
	var ground := STORE.preview_base(target) as BaseMaterial3D
	return ground != null and ground.uv1_triplanar and ground.get_meta("dread_dust_response", 1.0) == 0.0


func _stage(resource: Resource, target: String) -> Dictionary:
	var staged := target.get_basename() + "_stage.tres"
	var saved := ResourceSaver.save(resource, staged)
	return {"ok": saved == OK, "path": staged, "error": error_string(saved)}


func _commit(staged: String, target: String, revision: String) -> String:
	if not revision.is_empty() and FileAccess.get_sha256(target) != revision:
		return "Stale target."
	return "" if DirAccess.rename_absolute(staged, target) == OK else "Could not publish test material."
