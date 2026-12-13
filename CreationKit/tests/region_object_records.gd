extends "../bridge/region_store.gd"

# --headless --path DreadOrigin --script res://CreationKit/tests/region_object_records.gd
# A private model root, local to this process. No changes to project settings on disk.
func _run() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var key := "object_rules_" + Crypto.new().generate_random_bytes(12).hex_encode()
	var folder := "res://world/" + key
	if DirAccess.make_dir_absolute(folder) != OK:
		quit(2)
		return
	var models := folder.path_join("models")
	ProjectSettings.set_setting(Unified.PublishedModels.MODEL_ROOT_SETTING, models)
	var ok := DirAccess.make_dir_absolute(models) == OK and _fixture(folder, models, key)
	var level := "res://scenes/levels/" + key + ".tscn"
	var marker := Publication.DIRECTORY.path_join((level + "\n" + folder.path_join("regions.tscn")).sha256_text() + ".event")
	if FileAccess.file_exists(marker) and DirAccess.remove_absolute(marker) != OK:
		ok = false
	WorldspaceStore._remove_created_tree(folder)
	ok = ok and not DirAccess.dir_exists_absolute(folder)
	print("Region object records ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _fixture(folder: String, models: String, key: String) -> bool:
	var a := models.path_join("box.tres")
	var b := models.path_join("model.tscn")
	var c := models.path_join("tree.tres")
	var ground := folder.path_join("soil.tres")
	if ResourceSaver.save(BoxMesh.new(), a) != OK or ResourceSaver.save(StandardMaterial3D.new(), ground) != OK:
		return false
	var node := MeshInstance3D.new()
	node.mesh = load(a)
	var scene := PackedScene.new()
	var status := scene.pack(node)
	node.free()
	if status != OK or ResourceSaver.save(scene, b) != OK:
		return false
	var tree := FoliageType.new()
	tree.source = load(b)
	if ResourceSaver.save(tree, c) != OK:
		return false
	var draft := {"id": "test", "name": "GeneratedObjects", "priority": 0, "falloff": 0, "enabled": true,
			"color": "#897510", "points": [[0, 0], [20, 0], [0, 20]], "objects_enabled": true,
			"objects": [{"asset": a, "ground": ground}, {"asset": b, "parent": 0, "surface": ground},
					{"asset": c, "parent": 1, "align": true, "yaw": 0, "sink": -0.5}]}
	var parsed := Unified.prepare(JSON.parse_string(JSON.stringify([draft])), {}, self, false)
	if not parsed.ok:
		printerr(parsed.error)
		return false
	var rules: Array = parsed.stored[0].objects
	if rules[0].radius != 4.0 or rules[0].density != 30.0 or rules[0].parent != -1 or rules[2].parent != 1 \
			or not rules[0].asset is Mesh or not rules[1].asset is PackedScene or not rules[2].asset is FoliageType \
			or not rules[0].ground is BaseMaterial3D or rules[0].ground != rules[1].surface or rules[2].ground != null:
		printerr("Incorrect native references or defaults")
		return false
	var opened := Unified.prepare(parsed.stored, {}, self, true)
	if not opened.ok or not Unified.same(opened.rows, parsed.rows):
		printerr("Rule round trip failed")
		return false
	var detailed := draft.duplicate(true)
	detailed.objects[0].rule_id = "root"
	detailed.objects[1].conditions = [{"group":"any","not":true,"items":[
			{"function":"GetLandscapeTextureWeight","args":{"texture":ground},"op":"<","value":0.1},
			{"function":"GetSlope","op":">","value":35.0}]}]
	detailed.objects[1].influences = [{"function":"GetDistanceToObject","args":{"source":"root","radius":12},"low":2,"high":10,"descending":true}]
	detailed.objects[1].distribution = {"mode":"patches","scale":18,"irregularity":0.5,"strength":1}
	var advanced := Unified.prepare(JSON.parse_string(JSON.stringify([detailed])),{},self,false)
	if not advanced.ok:
		printerr(advanced.error)
		return false
	var reopened := Unified.prepare(advanced.stored,{},self,true)
	if not reopened.ok or not Unified.same(reopened.rows,advanced.rows):
		printerr("Advanced rules changed on reopen")
		return false
	detailed.objects[1].influences[0].args.source = "deleted"
	if Unified.prepare([detailed],{},self,false).ok:
		printerr("Dangling object reference accepted")
		return false
	var footprint := {"ground_radius_variance": 35.0, "ground_opacity": 56.75, "ground_falloff": 0.0,
			"ground_edge_noise": 100.0, "ground_noise_scale": 0.55, "ground_offset_variance": 12.5}
	for field: String in footprint:
		if opened.rows[0].objects[0].has(field):
			printerr("Reopening a legacy rule added ", field)
			return false
	draft.objects[0].merge(footprint)
	parsed = Unified.prepare(JSON.parse_string(JSON.stringify([draft])), {}, self, false)
	if not parsed.ok:
		printerr(parsed.error)
		return false
	opened = Unified.prepare(parsed.stored, {}, self, true)
	if not opened.ok or not Unified.same(opened.rows, parsed.rows):
		printerr("Footprint round trip failed")
		return false
	for field: String in footprint:
		if opened.rows[0].objects[0].get(field) != footprint[field]:
			printerr("Lost footprint parameter ", field)
			return false
	var invalid := [{"asset": ground}, {"asset": a.get_base_dir().path_join("missing.tres")}, {"surface": b},
			{"ground": c}, {"parent": 0}, {"parent": -2}, {"parent": 0.5}, {"enabled": 1}, {"align": 1},
			{"density": NAN}, {"height_min": 1, "height_max": 0}, {"slope_min": 12, "slope_max": 4}]
	for field: String in Unified.OBJECT_FIELDS:
		var range_values: Array = Unified.OBJECT_FIELDS[field]
		invalid.append({field: range_values[1] - 0.1})
		invalid.append({field: range_values[2] + 0.1})
	for field: String in Unified.ObjectGeneration.GROUND_FIELDS:
		var values: Array = Unified.ObjectGeneration.GROUND_FIELDS[field]
		for rejected: Variant in [NAN, INF, true, "20", values[1] - 0.1, values[2] + 0.1]:
			invalid.append({field: rejected})
	for item: Dictionary in invalid:
		var broken := {"asset": a}
		broken.merge(item, true)
		if Unified.prepare_objects("Test", [broken]).ok:
			printerr("Accepted invalid field ", item.keys())
			return false
	draft.objects = []
	if Unified.prepare([draft], {}, self, false).ok:
		return false
	for i in 32:
		draft.objects.append({"asset": a, "parent": i - 1})
	if not Unified.prepare([draft], {}, self, false).ok:
		return false
	draft.objects.append({"asset": a})
	if Unified.prepare([draft], {}, self, false).ok:
		return false
	print("Model types, rule defaults, nested parents, ", invalid.size(), " invalid fields and 32-rule limit verified.")
	var first: Array[Transform3D] = [Transform3D.IDENTITY]
	var second: Array[Transform3D] = [Transform3D(Basis.IDENTITY, Vector3(3, 5, 7))]
	var out := folder.path_join("generated")
	var created: Array[String] = []
	var resource := RegionGeneration._publish_objects(out, {a: first, b: second}, created)
	var reordered := RegionGeneration._publish_objects(out, {b: second, a: first}, created)
	var moved := RegionGeneration._publish_objects(out, {a: second, b: second}, created)
	var changed := RegionGeneration._publish_objects(out, {a: first, c: second}, created)
	if not resource or resource != reordered or not moved or not changed or created.size() != 3:
		printerr("Object content hashes must depend on model and transform, not key order")
		return false
	var level := "res://scenes/levels/" + key + ".tscn"
	var storage := "res://data/landscape/" + key + "/region_0_0"
	if not Unified.generated_object_paths(level, {storage: resource}).ok \
			or Unified.generated_object_paths(level, {storage: Resource.new()}).ok \
			or Unified.generated_object_paths(level, {storage + "/../escape": resource}).ok \
			or Unified.valid_object_path("res://scenes/levels/other.tscn", resource.resource_path):
		printerr("Unexpected partition or file validation")
		return false
	var invalid_pose := Transform3D(Basis.IDENTITY, Vector3(NAN, 1, 0))
	if Unified.object_resource({a: []}) or Unified.object_resource({a: [invalid_pose]}) or Unified.object_resource({ground: first}):
		return false
	var bad := Unified.object_resource({a: first})
	bad.set_meta(&"object_assets", {a: load(b)})
	if Unified.valid_object_resource(bad):
		return false
	print("Three immutable object resources verified. Invalid bindings, transforms and world references rejected.")
	var map_path := folder.path_join("regions.tscn")
	if not _preserve(level, map_path, storage, resource, parsed.rows):
		return false
	# Simulate a competing transaction adopting one of the files created here.
	_rollback_generated(level, map_path, created)
	return FileAccess.file_exists(resource.resource_path) and not FileAccess.file_exists(moved.resource_path) \
			and not FileAccess.file_exists(changed.resource_path)


func _preserve(level: String, path: String, storage: String, resource: Resource, rows: Array) -> bool:
	# A climate region may be named like the runtime node. Its display name,
	# area and generated object references must survive unrelated edits.
	rows[0].climate_enabled = true
	rows[0].weather = PRESETS + "snow.tres"
	var meta := {Unified.GENERATED_OBJECTS: {storage: resource}}
	var first := _save_map(level, path, "", [], [], [], "", meta, rows)
	if not first.ok:
		printerr(first.error)
		return false
	var renamed := _rename_cell(level, path, {"x": 0, "z": 0, "name": "West", "revision": first.revision},
			{"authored_cells": [[0, 0]]})
	if not renamed.ok or renamed.generated_object_paths != {storage: resource.resource_path}:
		printerr(renamed.get("error", "Batch lost on cell rename"))
		return false
	var legacy := _save(level, path, renamed.revision, [])
	if not legacy.ok or not Unified.same(legacy.unified_regions, rows) or legacy.cell_names != renamed.cell_names \
			or legacy.generated_object_paths != first.generated_object_paths:
		printerr(legacy.get("error", "Legacy region edit lost object data"))
		return false
	var map := (ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate()
	var runtime := map.get_node("GeneratedObjects") as Node3D
	var ok: bool = _read_regions(map).ok and runtime.get_script() == GeneratedRuntime and map.get_child_count() == 2
	runtime.position.x = 1.0
	ok = ok and not _read_regions(map).ok
	runtime.free()
	ok = ok and not _read_regions(map).ok
	map.free()
	print("Cell rename, legacy climate edit and runtime node verification ", "PASS" if ok else "FAIL")
	return ok
