extends SceneTree

# No world or session files are created. Exercise the native LiveCells lifecycle
# with the same published assets used by the game and by the Render Window.
const Generated := preload("res://scripts/world/region_generated_objects.gd")
const PALM := "res://models/vegetation/trees/coconut_palm/variations/coconut_palm_tall_crown.tres"
const COUNTER := "res://models/props/furniture/wooden_counter.tscn"
const STORE := "res://data/landscape/in_memory_object_test"
const CORNER := Vector3(-80, 0, -8)
var failed := false


# Exercise the editor's internal Terrain children without opening an editor.
class EditorObjects extends Generated:
	func _cell_source(_world: StreamingWorld, terrain: Terrain) -> Node3D:
		return terrain


class GameplayProp extends MeshInstance3D:
	static var entered := false

	func _enter_tree() -> void:
		entered = true


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failed = true


func _resource(assets: Dictionary, placements: Dictionary) -> Resource:
	var snapshot := Resource.new()
	snapshot.set_meta(&"object_assets", assets)
	snapshot.set_meta(&"object_batches", placements)
	return snapshot


func _run() -> void:
	var level := Node3D.new()
	var map := Node3D.new()
	map.name = "ClimateRegions"
	level.add_child(map)
	var palm := load(PALM) as FoliageType
	var counter := load(COUNTER) as PackedScene
	if not palm or not counter:
		push_error("Missing runtime fixture assets.")
		quit(2)
		return
	var a := Transform3D(Basis(Vector3.UP, 0.6).scaled(Vector3.ONE * 1.3), CORNER + Vector3(3, 2, 4))
	var b := Transform3D(Basis.IDENTITY, CORNER + Vector3(8, 1, 6))
	var far := Transform3D(Basis.IDENTITY, CORNER + Vector3(83, 2, 4))
	var snapshot := _resource({PALM: palm, COUNTER: counter}, {PALM: [a, b], COUNTER: [a, b, far]})
	map.set_meta(&"terrain_generated_objects", {STORE: snapshot})
	var objects := Generated.new()
	objects.name = "GeneratedObjects"
	map.add_child(objects)

	var world := StreamingWorld.new()
	world.position = CORNER
	world.set_cell_size(16)
	world.set_world_size(Vector2i(160, 16))
	world.set_load_distance(16)
	world.fill_test_cells(Rect2i(0, 0, 10, 1))
	var terrain := Terrain.new()
	terrain.name = "Terrain"
	terrain.storage_path = STORE
	world.add_child(terrain)
	var eye := Node3D.new()
	eye.name = "Eye"
	eye.position = Vector3(5, 5, 5)
	world.add_child(eye)
	world.streaming_source = ^"Eye"
	level.add_child(world)
	root.add_child(level)
	for i in 8:
		await physics_frame
	var group := world.get_node_or_null(^"LiveCells/Cell_0_0/GeneratedObjects") as Node3D
	if not group:
		push_error("Initial tile has no generated objects.")
		quit(1)
		return
	var shadows := 0
	var visuals := 0
	var shapes := 0
	var trunks := 0
	for child in group.get_children():
		if child is MultiMeshInstance3D:
			visuals += 1
			var mesh: MultiMesh = child.multimesh
			_check(mesh.instance_count == 2, "Two instances should share each mesh part.")
			_check(mesh.mesh.surface_get_material(0) != null, "Lost model surface material.")
			if mesh.use_custom_data:
				_check(mesh.buffer.size() == 32 and mesh.buffer[12] != mesh.buffer[28], "Missing foliage wind seeds.")
				var limit: float = child.visibility_range_end + child.visibility_range_end_margin
				_check(child.lod_bias == palm.lod_bias and is_equal_approx(limit, palm.cull_distance), "Wrong type LOD.")
			if child.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				shadows += 1
			if mesh.mesh is BoxMesh and mesh.mesh.size.y > 0.5:
				_check(_position(child, 0).is_equal_approx(a * Vector3(0, 0.425, 0)), "Cabinet offset or scale was lost.")
				_check(_position(child, 1).is_equal_approx(b * Vector3(0, 0.425, 0)), "Second cabinet at wrong position.")
		if child is StaticBody3D:
			for id in child.get_shape_owners():
				shapes += child.shape_owner_get_shape_count(id)
				if child.shape_owner_get_shape(id, 0) is CapsuleShape3D:
					trunks += 1
	_check(visuals == 5 and shadows == 1, "Expected 3 tree meshes and 2 cabinet meshes.")
	_check(shapes == 4 and trunks == 2, "Duplicated or missing static shape.")
	var ray := PhysicsRayQueryParameters3D.create(a.origin + Vector3.UP * 5, a.origin)
	var hit := world.get_world_3d().direct_space_state.intersect_ray(ray)
	_check(not hit.is_empty() and hit.collider.get_parent() == group, "The generated shapes did not block a physics ray.")

	# Rebase the native origin and stream the far cell, then return.
	eye.position = Vector3(83, 5, 5)
	for i in 8:
		await physics_frame
	_check(not is_instance_valid(group), "Unloaded tile retained its instances.")
	_check(world.get_origin_offset().x == 80, "Origin did not shift.")
	group = world.get_node_or_null(^"LiveCells/Cell_5_0/GeneratedObjects")
	if group:
		var batch := group.get_child(0) as MultiMeshInstance3D
		_check(batch.multimesh.instance_count == 1, "Wrong generated count after streaming.")
		_check((_position(batch, 0) + world.get_origin_offset()).is_equal_approx(far * Vector3(0, 0.425, 0)), "Wrong rebase.")
	else:
		_check(false, "Missing generated objects after rebase.")
	eye.position = Vector3(-75, 5, 5)
	for i in 8:
		await physics_frame
	var tile := world.get_node_or_null(^"LiveCells/Cell_0_0")
	if not tile:
		push_error("Initial cell did not reload.")
		quit(1)
		return
	_check(tile.has_node(^"GeneratedObjects"), "Returning failed to rebuild object batches.")
	objects.set_partition(STORE, null)
	_check(not tile.has_node(^"GeneratedObjects"), "Clear did not free the live group.")
	world.set_meta(&"creation_kit_preview", true)
	objects.set_partition(STORE, _resource({"box": BoxMesh.new()}, {"box": [a]}))
	group = tile.get_node(^"GeneratedObjects")
	_check(group.get_child_count() == 1 and _position(group.get_child(0), 0).is_equal_approx(a.origin), "Loose mesh preview failed.")
	var shrub := FoliageType.new()
	shrub.source = BoxMesh.new()
	shrub.auto_ground_contact = true
	shrub.height_offset = Vector2(0.4, 0.4)
	shrub.cast_shadows = false
	objects.set_partition(STORE, _resource({"shrub": shrub}, {"shrub": [a]}))
	var instance := tile.get_node(^"GeneratedObjects").get_child(0) as MultiMeshInstance3D
	var expected := a.origin + Vector3.UP * 0.4 - a.basis * shrub.get_contact_point()
	_check(_position(instance, 0).is_equal_approx(expected), "Type offset should stay in metres.")
	_check(instance.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Shadow flag not applied.")
	if OS.get_cmdline_user_args().has("--profile"):
		_profile(objects)
	objects.set_partition(STORE, snapshot)
	group = tile.get_node(^"GeneratedObjects")
	_check(group.get_child_count() == 5, "Kit should show meshes without game physics.")
	objects.free()
	_check(not tile.has_node(^"GeneratedObjects"), "Detaching the preview orphaned a generated group.")
	world.remove_meta(&"creation_kit_preview")
	_editor_cells(map, terrain, a, far)
	level.free()
	print("REGION GENERATED OBJECTS ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)


func _editor_cells(map: Node3D, terrain: Terrain, near: Transform3D, far: Transform3D) -> void:
	for script: Script in [Generated, Generated.Partition, Generated.Model]:
		_check(script.is_tool(), "Editor helpers need tool mode.")
	var initial := MeshInstance3D.new()
	initial.name = "PreviewCell_0_0"
	terrain.add_child(initial, false, Node.INTERNAL_MODE_BACK)
	var overview := MeshInstance3D.new()
	overview.name = "TerrainOverview"
	terrain.add_child(overview, false, Node.INTERNAL_MODE_BACK)
	var objects := EditorObjects.new()
	map.add_child(objects)
	var group := initial.get_node_or_null(^"GeneratedObjects")
	if not group:
		_check(false, "Editor missed the existing detail cell.")
		return
	_check(not overview.has_node(^"GeneratedObjects"), "Editor duplicated batches on the overview.")
	_check(group.owner == null and initial.get_child_count() == 0, "Editor exposed a generated group.")
	_check(group.get_child_count() == 5, "Editor created game physics or lost a mesh.")
	for child in group.get_children():
		_check(child is MultiMeshInstance3D and child.owner == null, "Editor owned a generated child.")
	var packed := PackedScene.new()
	_check(packed.pack(initial) == OK and packed.get_state().get_node_count() == 1, "Saved transient editor children.")

	var next := MeshInstance3D.new()
	next.name = "PreviewCell_5_0"
	next.position.x = 80
	terrain.add_child(next, false, Node.INTERNAL_MODE_BACK)
	var batch := next.get_node(^"GeneratedObjects").get_child(0) as MultiMeshInstance3D
	_check(_position(batch, 0).is_equal_approx(far * Vector3(0, 0.425, 0)), "Incorrect editor cell transform.")
	next.free()
	_check(not is_instance_valid(batch), "Unloaded editor batch leaked.")

	var prop := GameplayProp.new()
	prop.mesh = BoxMesh.new()
	var source := PackedScene.new()
	_check(source.pack(prop) == OK, "Could not pack the test model.")
	prop.free()
	objects.set_partition(STORE, _resource({"scene": source}, {"scene": [near]}))
	_check(initial.get_node(^"GeneratedObjects").get_child_count() == 1 and not GameplayProp.entered, "Ran gameplay in preview.")

	var other := Node3D.new()
	map.get_parent().add_child(other)
	objects.reparent(other)
	_check(not initial.has_node(^"GeneratedObjects"), "Reparent left a stale generated group.")
	objects.reparent(map)
	_check(initial.has_node(^"GeneratedObjects"), "Reparent did not reconnect the preview.")
	objects.free()
	_check(not initial.has_node(^"GeneratedObjects"), "Closing the editor preview left generated geometry.")


func _profile(objects: Generated) -> void:
	var poses: Array[Transform3D] = []
	for i in 32768:
		poses.append(Transform3D(Basis.IDENTITY, CORNER + Vector3((i % 1024) * 0.125, 0, (i >> 10) * 0.5)))
	var sample := _resource({"box": BoxMesh.new()}, {"box": poses})
	var start := Time.get_ticks_usec()
	objects.set_partition(STORE, sample)
	print("Headless preview, 32768 boxes across 8 cells, 2 live. Update ms ", (Time.get_ticks_usec() - start) / 1000.0)


func _position(batch: MultiMeshInstance3D, index: int) -> Vector3:
	var buffer := batch.multimesh.buffer
	var i := index * (16 if batch.multimesh.use_custom_data else 12)
	return batch.global_transform * Vector3(buffer[i + 3], buffer[i + 7], buffer[i + 11])
