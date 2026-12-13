extends RefCounted

# A selected member gets one temporary visual proxy, never the source scene's
# gameplay nodes. Everything else remains in the normal resident MultiMeshes.
const Renderer := preload("res://scripts/world/region_generated_objects.gd")

var edits := {}
var saved := {}
var known := {}
var _level: Node3D


func _init(level: Node3D, container: Node3D) -> void:
	_level = level
	if container:
		saved = container.get_meta(Renderer.EDITS, {}).duplicate(true)
		edits = saved.duplicate()


func renderer() -> Renderer:
	return _level.get_node_or_null(^"ClimateRegions/GeneratedObjects") as Renderer


func describe() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id: String in edits:
		var record: Dictionary = edits[id]
		var point: Vector3 = record.pose.origin
		var title := String(record.asset).get_file().get_basename().capitalize()
		result.append({"id": id, "name": "%s  (%.2f, %.2f)" % [title, point.x, point.z], "removed": record.removed})
	return result


func _record(batch: Dictionary, index: int) -> Dictionary:
	if batch.has("ids"):
		return edits.get(batch.ids[index], {})
	var pose: Transform3D = batch.poses[index]
	return {"partition": batch.partition, "asset": batch.asset, "source": Renderer.source_key(pose.origin),
			"pose": pose, "removed": false}


func hit(start: Vector3, end: Vector3, mask: int) -> Dictionary:
	var runtime := renderer()
	if not runtime:
		return {}
	var nearest := {}
	# Test only resident batches intersected by this ray, then their individual
	# mesh bounds. Resolve a stable identity only for the closest triangle.
	for part: Renderer.Partition in runtime._partitions.values():
		for tile in part.tiles.get_children(true):
			var group := tile.get_node_or_null(^"GeneratedObjects") as Node3D
			if not group or not group.is_visible_in_tree():
				continue
			for member in group.get_children():
				var batch := member as MultiMeshInstance3D
				if not batch or not batch.visible or not batch.layers & mask or not batch.has_meta(Renderer.PICK_SOURCE) \
						or batch.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
					continue
				var bounds := batch.get_aabb()
				var local_start := batch.to_local(start)
				var local_end := batch.to_local(end)
				if bounds.has_surface() and bounds.intersects_segment(local_start, local_end) == null:
					continue
				var data: Dictionary = batch.get_meta(Renderer.PICK_SOURCE)
				var offset: Transform3D = batch.get_meta(Renderer.PICK_PART)
				var mesh := batch.multimesh.mesh
				var box := mesh.get_aabb()
				var triangles: TriangleMesh
				for i in data.local.size():
					var pose: Transform3D = data.local[i] * offset
					if (pose * box).intersects_segment(local_start, local_end) == null or is_zero_approx(pose.basis.determinant()):
						continue
					if not triangles:
						triangles = mesh.generate_triangle_mesh()
						if not triangles:
							break
					var inverse := pose.affine_inverse()
					var contact := triangles.intersect_segment(inverse * local_start, inverse * local_end)
					if contact.is_empty():
						continue
					local_end = pose * Vector3(contact.position)
					end = batch.to_global(local_end)
					nearest = {"position": end, "record": _record(data, i)}
	return nearest


func remember(record: Dictionary) -> String:
	if record.is_empty():
		return ""
	var id := Renderer.edit_id(record.partition, record.asset, record.source)
	known[id] = record
	return id


func source(id: String) -> Dictionary:
	var record: Dictionary = known.get(id, edits.get(id, {}))
	var runtime := renderer()
	return runtime.source_for(record) if runtime and not record.is_empty() else {}


func proxy(id: String, container: Node3D) -> Node3D:
	var original := source(id)
	if original.is_empty():
		return null
	var record: Dictionary = known.get(id, edits.get(id, {}))
	var model := renderer().model_for(original.asset, original.finish)
	if model.parts.is_empty():
		return null
	var wrapper := Node3D.new()
	wrapper.name = "Generated_" + String(record.asset).get_file().get_basename().to_pascal_case().validate_node_name()
	container.add_child(wrapper, true, Node.INTERNAL_MODE_BACK)
	var pose: Transform3D = edits[id].pose if edits.has(id) else original.pose
	var offset := Transform3D.IDENTITY
	if model.species:
		var seed_value := float(hash(pose.origin) & 0x00ffffff) / 16777215.0
		offset.origin = pose.basis.inverse() * model.ground_offset(pose, seed_value)
	for part in model.parts:
		var mesh := MeshInstance3D.new()
		mesh.mesh = part.mesh
		mesh.material_override = part.material
		mesh.material_overlay = part.overlay
		mesh.cast_shadow = part.shadow
		mesh.layers = part.layers
		mesh.transform = offset * part.pose
		wrapper.add_child(mesh)
	wrapper.global_transform = pose
	return wrapper


func change(id: String, pose: Transform3D, removed: bool) -> void:
	var record: Dictionary = known[id].duplicate()
	var original := source(id)
	if not removed and not original.is_empty() and pose.is_equal_approx(original.pose):
		edits.erase(id)
		return
	record.pose = pose
	record.removed = removed
	if removed and edits.has(id):
		record["retain_pose"] = true
	edits[id] = record


func publish_preview(proxies: Array[String]) -> void:
	var runtime := renderer()
	if not runtime:
		return
	var preview := edits.duplicate()
	for id in proxies:
		var record: Dictionary = known[id].duplicate()
		record.removed = true
		preview[id] = record
	runtime.set_object_edits(preview)


func brush(point: Vector3, radius: float, density: float, restore: bool, locked: Dictionary) -> bool:
	var runtime := renderer()
	if not runtime:
		return false
	var center := Vector2(point.x, point.z)
	var changed := false
	if restore:
		for id: String in edits.keys():
			var edit: Dictionary = edits[id]
			var p: Vector3 = edit.pose.origin
			if not edit.removed or locked.has(id) or center.distance_squared_to(Vector2(p.x, p.z)) > radius * radius:
				continue
			var original := runtime.source_for(edit)
			if original.is_empty():
				continue
			# Restore a pre-existing author transform, but let an unedited
			# object follow newer source heights and rotations after a bake.
			if not edit.get("retain_pose", false) or edit.pose.is_equal_approx(original.pose):
				edits.erase(id)
			else:
				var restored := edit.duplicate()
				restored.removed = false
				restored.erase("retain_pose")
				edits[id] = restored
			changed = true
		return changed
	# Use the cell index instead of scanning large placement buffers. Moved
	# entries are visited separately at their current location, not the source.
	for part: Renderer.Partition in runtime._partitions.values():
		if not part.data:
			continue
		var local := part.tiles.to_local(point)
		var bounds := Rect2(Vector2.ZERO, Vector2(part.world.get_world_size())).grow(radius)
		if not bounds.has_point(Vector2(local.x, local.z)):
			continue
		if not part.indexed:
			part.index()
		var delta := Vector3(radius, 0, radius)
		var low := part.cell_at(point - delta)
		var high := part.cell_at(point + delta)
		for z in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				var by_asset: Dictionary = part.cells.get(Vector2i(x, z), {})
				for path: String in by_asset:
					for pose: Transform3D in by_asset[path]:
						if center.distance_squared_to(Vector2(pose.origin.x, pose.origin.z)) > radius * radius:
							continue
						var key := Renderer.source_key(pose.origin)
						var id := Renderer.edit_id(part.key, path, key)
						if edits.has(id) or locked.has(id) or not _thin(id, density):
							continue
						edits[id] = {"partition": part.key, "asset": path, "source": key, "pose": pose, "removed": true}
						changed = true
	for id: String in edits:
		var edit: Dictionary = edits[id]
		if edit.removed or locked.has(id):
			continue
		var p: Vector3 = edit.pose.origin
		if center.distance_squared_to(Vector2(p.x, p.z)) <= radius * radius and _thin(id, density):
			var excluded := edit.duplicate()
			excluded.removed = true
			excluded["retain_pose"] = true
			edits[id] = excluded
			changed = true
	return changed


func _thin(id: String, density: float) -> bool:
	# A stable threshold keeps a stationary or overlapping stroke from
	# accumulating to 100% removal when the user asks for thinning.
	return float(hash(id) & 0x00ffffff) < density * 16777216.0
