extends SceneTree

const Atlas := preload("res://CreationKit/bridge/foliage_atlas.gd")
const Slots := preload("res://CreationKit/bridge/model_material_slots.gd")
const MODELS := [
	"plants/shrub/variations/shrub_compact.tres",
	"trees/coconut_palm/variations/coconut_palm_broad_crown.tres",
	"plants/ball_and_barrel_cacti/variations/ball_and_barrel_cacti_compact.tres",
]
var _family := "plants/atlas_probe_" + Crypto.new().generate_random_bytes(6).hex_encode()


func _initialize() -> void:
	var folder := "res://models/vegetation".path_join(_family).path_join("variations")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		quit(1)
		return
	var ok := true
	for model in MODELS:
		var source := "res://models/vegetation".path_join(model)
		if FileAccess.file_exists(source):
			ok = _check(source, folder.path_join(model.get_file())) and ok
	for root in ["res://models/vegetation", "res://materials/vegetation", "res://textures/vegetation"]:
		var path: String = root.path_join(_family)
		if DirAccess.dir_exists_absolute(path):
			_clean(path)
			ok = not DirAccess.dir_exists_absolute(path) and ok
	var events := Atlas.Publication.DIRECTORY
	for file in DirAccess.get_files_at(events):
		var path := events.path_join(file)
		if file.ends_with(".assets") and FileAccess.get_file_as_string(path).contains("/" + _family + "/"):
			DirAccess.remove_absolute(path)
	print("Foliage atlas regression ", "passed" if ok else "failed")
	quit(0 if ok else 1)


func _clean(folder: String) -> void:
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	for child in DirAccess.get_directories_at(folder):
		_clean(folder.path_join(child))
	DirAccess.remove_absolute(folder)


func _stats(entry: Dictionary) -> Dictionary:
	var data := {"vertices": 0, "indices": 0, "casters": 0, "lods": 0, "bounds": AABB()}
	for node: MeshInstance3D in Slots._mesh_nodes(entry.model):
		if not node.mesh:
			continue
		if node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			data.casters += 1
		if node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		data.bounds = data.bounds.merge(node.mesh.get_aabb())
		for i in node.mesh.get_surface_count():
			var mesh: Mesh = node.mesh.get_meta(Slots.Stack.ORIGINAL, node.mesh)
			data.vertices += mesh.surface_get_array_len(i)
			data.indices += mesh.surface_get_array_index_len(i)
			var lods: Array = RenderingServer.mesh_get_surface(mesh.get_rid(), i).get("lods", [])
			data.lods = maxi(data.lods, lods.size())
	return data


func _check(source: String, path: String) -> bool:
	var original := Slots.open(source)
	if not original.ok:
		return false
	var start := _stats(original)
	original.model.free()
	if ResourceSaver.save(original.asset.duplicate(), path) != OK:
		return false
	var revision := FileAccess.get_sha256(path)
	if Atlas.publish({"path": path, "revision": "stale"}).ok:
		return false
	var result := Atlas.publish({"path": path, "revision": revision})
	if not result.ok:
		push_error(str(result))
		return false
	var repeat := Atlas.publish({"path": path, "revision": revision})
	var check := Slots.open(result.path)
	if not check.ok:
		return false
	var finish := _stats(check)
	var rows := Slots.rows(check)
	var material := Slots.MaterialStore._load_material(result.material_path) as BaseMaterial3D
	check.model.free()
	print(source, " -> ", result.path, " ", start, " -> ", finish)
	return result.created and repeat.ok and not repeat.created and result.path == repeat.path \
			and FileAccess.get_sha256(path) == revision and FileAccess.get_sha256(source) == original.revision \
			and rows.size() == 1 and rows[0].stack_editable and rows[0].material_path == result.material_path \
			and material and material.albedo_texture and material.normal_texture and material.roughness_texture \
			and start.vertices == finish.vertices and start.indices == finish.indices \
			and start.bounds.is_equal_approx(finish.bounds) and start.lods <= finish.lods \
			and check.asset.tags == original.asset.tags

