extends SceneTree

const Slots := preload("../bridge/model_material_slots.gd")
const SHRUB := "res://models/vegetation/plants/leafless_low_scrub/variations/leafless_low_scrub_compact.tres"
const STAIRS := "res://models/environment/caves/rock_hugging_stair.tscn"
const SNOW := "res://materials/coatings/snow.tres"
const DUST := "res://materials/coatings/dust.tres"
var _folder := "res://models/layer_test_" + str(OS.get_process_id())
var _store := Slots.new(_replace)
var _generated: Array[Dictionary] = []


func _initialize() -> void:
	if DirAccess.make_dir_absolute(_folder) != OK:
		quit(2)
		return
	var ok := _many_surfaces() and _shared_stack() and _roundtrip(SHRUB,"masks") and _roundtrip(SHRUB,"material") and _roundtrip(STAIRS,"runtime")
	for slot in _generated:
		cleanup(slot, _folder)
	for file in DirAccess.get_files_at(_folder):
		DirAccess.remove_absolute(_folder.path_join(file))
	DirAccess.remove_absolute(_folder)
	if ok:
		print("Mesh layer publication PASS")
	quit(0 if ok else 1)


static func cleanup(slot: Dictionary, fixture: String) -> void:
	var material_path: String = slot.get("layer_material", "")
	if not material_path.begins_with(Slots.LAYER_MATERIAL_ROOT + "/"):
		return
	var mat := ResourceLoader.load(material_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if not mat or str(mat.get_meta(&"_dread_layer_model", "")).get_base_dir() != fixture:
		return
	for path in slot.masks:
		if path.begins_with(Slots.LAYER_MASK_ROOT + "/"):
			DirAccess.remove_absolute(path)
			DirAccess.remove_absolute(path + ".import")
			DirAccess.remove_absolute(path.get_base_dir())
	DirAccess.remove_absolute(material_path)
	if material_path.get_base_dir() != Slots.LAYER_MATERIAL_ROOT:
		DirAccess.remove_absolute(material_path.get_base_dir())


func _replace(stage: String, path: String, revision: String) -> String:
	if revision != FileAccess.get_sha256(path) or not path.begins_with(_folder + "/"):
		return "Stale file"
	return "" if DirAccess.rename_absolute(stage, path) == OK else "Failed to commit."


func _many_surfaces() -> bool:
	var path := _folder.path_join("many.res")
	var mesh := ArrayMesh.new()
	var tile := PlaneMesh.new()
	for i in 25:
		var arrays := tile.get_mesh_arrays()
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v in vertices.size():
			vertices[v].x += i * 2.0
		arrays[Mesh.ARRAY_VERTEX] = vertices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_name(i,"Tile %d" % i)
		var base := DreadMaterial3D.new()
		base.resource_name = "Base %d" % i
		mesh.surface_set_material(i,base)
	if ResourceSaver.save(mesh,path) != OK:
		return false
	var initial := _store.read(path)
	if not initial.ok or initial.slots.size() != 25:
		return false
	var recipe := {"mesh_stack":true,"resolution":256,"mode":"masks","layers":[
			{"material":SNOW,"projection":"auto","activation":"snow"},
			{"material":DUST,"projection":"auto","targets":[".:0",".:24"]}]}
	var request := {"slot":".:12", "revision":initial.revision, "path":path, "stack":recipe}
	var saved := _store.save_stack(request)
	if not saved.ok:
		print("Many surfaces: ",saved)
		return false
	_generated.append_array(saved.slots)
	var paths := {}
	for i in 25:
		var row: Dictionary = saved.slots[i]
		if row.material != initial.slots[i].material or row.stack.layers[1].get("enabled",true) != (i in [0,24]) \
				or row.masks[1].is_empty() != (i not in [0,24]):
			return false
		paths[row.layer_material] = true
	print("Distinct published surfaces: ",paths.size())
	request.revision = saved.revision
	recipe.layers = []
	var restored := _store.save_stack(request)
	return paths.size() == 25 and restored.ok and restored.slots == initial.slots


func _shared_stack() -> bool:
	var path := _folder.path_join("multi.tres")
	var fixture := ResourceLoader.load("res://models/vegetation/plants/shrub/variations/shrub_compact.tres", "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	if ResourceSaver.save(fixture, path) != OK:
		return false
	var initial := _store.read(path)
	if not initial.ok or initial.slots.size() != 2:
		return false
	var wood: String = initial.slots[0].id
	var leaves: String = initial.slots[1].id
	var stack := {"mode":"runtime","resolution":256,"mesh_stack":true,"layers":[
			{"name":"Wet","material":"res://materials/coatings/wet.tres","activation":"wetness","projection":"auto",
			"strokes":[{"tool":"clear","slot":wood}]},
			{"name":"Dust","material":DUST,"projection":"auto","targets":[wood]}]}
	var request := {"slot":wood,"path":path,"revision":initial.revision,"stack":stack}
	var saved := _store.save_stack(request)
	if not saved.ok:
		print(saved)
		return false
	_generated.append_array(saved.slots)
	var a: Dictionary = saved.slots[0]
	var b: Dictionary = saved.slots[1]
	if a.mesh_stack.layers != stack.layers or a.stack.layers[0].projection != "geometric" 			or b.stack.layers[0].projection != "foliage" or b.stack.layers[1].enabled 			or not b.stack.layers[0].strokes.is_empty() or a.layer_material == b.layer_material:
		print("Wrong mesh targets or Auto projection.")
		return false
	request.revision = saved.revision
	stack.layers[0].targets = ["missing"]
	if _store.save_stack(request).ok or FileAccess.get_sha256(path) != saved.revision:
		return false
	stack.layers[0].targets = [wood]
	var reject := Slots.new(func(_stage, _path, _revision): return "Rejected test publication.")
	var hashes := [FileAccess.get_sha256(a.layer_material),FileAccess.get_sha256(b.layer_material)]
	if reject.save_stack(request).ok or hashes != [FileAccess.get_sha256(a.layer_material),FileAccess.get_sha256(b.layer_material)]:
		return false
	saved = _store.save_stack(request)
	if not saved.ok or not saved.slots[1].stack.is_empty() or saved.slots[1].material_path != initial.slots[1].material_path:
		print("Failed to restore excluded leaves ", saved.get("error",""))
		return false
	request.revision = saved.revision
	stack.layers = []
	var restored := _store.save_stack(request)
	if not restored.ok or restored.slots[0].has("mesh_stack"):
		return false
	for i in initial.slots.size():
		if not restored.slots[i].stack.is_empty() or restored.slots[i].material_path != initial.slots[i].material_path:
			return false
	print("Shared mesh layers restored")
	return true


func _roundtrip(source: String, mode: String) -> bool:
	var path := _folder.path_join(mode + "." + source.get_extension())
	var fixture := ResourceLoader.load(source, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	if ResourceSaver.save(fixture,path) != OK:
		return false
	var initial := _store.read(path)
	if not initial.ok:
		return false
	var row: Dictionary = initial.slots[0]
	var recipe := {"mode":mode, "resolution":256, "layers":[
			{"name":"Snow","material":SNOW,"projection":"foliage" if source == SHRUB else "geometric",
			"activation":"permanent" if mode == "material" else "snow",
			"strokes":[{"tool":"paint","points":[[0,0.2,0]],"radius":0.1,"strength":1,"falloff":0.5}]},
			{"name":"Dust","material":DUST,"slope":35.0,"opacity":0.4}]}
	var request: Dictionary = JSON.parse_string(JSON.stringify({"path":path, "revision":initial.revision, "slot":row.id,"stack":recipe}))
	if mode != "material":
		var output := Slots.export_maps(request)
		if not output.ok or not output.folder.begins_with("res://textures/generated/mesh_layers/"):
			return false
		var valid: bool = output.files.size() == (4 if source == SHRUB else 1)
		for file in output.files:
			var png: String = output.folder.path_join(file)
			var image := Image.load_from_file(png)
			valid = valid and image != null and image.get_width() == 256
			DirAccess.remove_absolute(png)
		DirAccess.remove_absolute(output.folder)
		if not valid or FileAccess.get_sha256(path) != initial.revision:
			push_error("Export must preserve the model and write valid UV2 maps.")
			return false
	if mode == "masks":
		while request.stack.layers.size() < 8:
			request.stack.layers.append({"name":"Coat", "material":SNOW, "activation":"snow", "coverage":0.0})
		var operations := []
		for i in 21:
			operations.append({"blend":"add", "strokes":[{"tool":"fill"}], "opacity":0.025})
		request.stack.layers[7].operations = operations
	var saved := _store.save_stack(request)
	print(mode, " ", saved.get("error","saved"))
	if saved.ok:
		_generated.append(saved.slots[0])
	if not saved.ok or saved.revision == initial.revision or _store.save_stack(request).ok:
		return false
	var opened := Slots.open(path)
	if not opened.ok:
		return false
	var node: MeshInstance3D = opened.model.get_node(NodePath(row.node))
	var mat := node.get_active_material(row.surface)
	var output: Dictionary = saved.slots[0]
	if mat.resource_path != output.layer_material or output.masks.size() != request.stack.layers.size() or not output.layer_material.begins_with(Slots.LAYER_MATERIAL_ROOT + "/") or mat.get_meta(&"_dread_layer_model") != path or mat.get_meta(&"_dread_layer_slot") != row.id:
		push_error("Missing external material, source surface or layer masks.")
		opened.model.free()
		return false
	for mask_path in output.masks:
		var image := Image.load_from_file(mask_path)
		if not image or image.get_size() != Vector2i(256,256) or image.get_format() != Image.FORMAT_L8:
			push_error("Expected a grayscale texture for each layer.")
			opened.model.free()
			return false
	if mode == "masks":
		var inputs: Dictionary = mat.get_meta("_dread_stack_inputs", {})
		var last := Image.load_from_file(output.masks[7])
		var peak := 0
		for value in last.get_data():
			peak = maxi(peak, value)
		if peak < 120 or peak > 140 or not inputs.get("ms_second_bank", false) or inputs.ms_events2.w != 2.0:
			push_error("Expected 22 mask rules in one snow group on channel eight, peak %d." % peak)
			opened.model.free()
			return false
	var key := "ms_color0" if mode == "material" else "ms_masks"
	var tex: Texture2D = mat.get_shader_parameter(key) if mat is ShaderMaterial else mat.get_meta("_dread_stack_inputs",{}).get(key)
	var ok := tex and tex.get_width() == 256 and node.mesh.surface_get_arrays(row.surface)[Mesh.ARRAY_TEX_UV2] != null
	opened.model.free()
	if not ok or saved.slots[0].material_path != row.material_path or saved.slots[0].stack != request.stack:
		push_error("Stack data did not survive reload.")
		return false
	request.revision = saved.revision
	request.stack.layers[0].direction = [0,0,0]
	if _store.save_stack(request).ok or FileAccess.get_sha256(path) != saved.revision:
		return false
	request.stack.layers = []
	var restored := _store.save_stack(request)
	print("restore ",restored.get("error","ok"))
	return restored.ok and restored.slots == initial.slots
