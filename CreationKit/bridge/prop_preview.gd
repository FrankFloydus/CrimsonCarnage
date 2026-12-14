extends RefCounted

signal group_committed(before: Dictionary, after: Dictionary)
signal brush_committed(before: Dictionary)
signal status_changed(state: Dictionary)
signal redraw_requested
signal transform_committed(id: String, before: Transform3D, after: Transform3D)
signal focus_requested(center: Vector3, extent: float)

const ObjectStore := preload("world_object_store.gd")
const Gizmo := preload("prop_gizmo.gd")
const GeneratedTools := preload("generated_prop_tools.gd")
const EDIT_HISTORY := "@regional_edits"
const FLAGS_HISTORY := "@regional_visibility"
const GIZMO_KEYS := {KEY_2: "move", KEY_3: "rotate", KEY_4: "scale"}
# Keep the cursor preview readable. Explicitly ghosted placements stay faint.
const CURSOR_TRANSPARENCY := 0.18


class Placement:
	var root: Node3D
	var meshes: Array[MeshInstance3D] = []
	var asset := ""
	var regional := false
	var removed := false
	var locked := false
	var ghost := false
	var transparency: Dictionary[GeometryInstance3D, float] = {}
	var original_mode: Node.ProcessMode

	func _init(node: Node3D) -> void:
		root = node
		original_mode = node.process_mode
		_collect_meshes(node)

	func _collect_meshes(node: Node3D) -> void:
		meshes.clear()
		if node is MeshInstance3D:
			meshes.append(node)
		for mesh: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			meshes.append(mesh)

	func replace_model(model: Node3D) -> void:
		var hidden := not root.visible
		var was_ghost := ghost
		set_hidden(hidden, false)
		root.get_node("Model").free()
		root.add_child(model)
		model.owner = root.get_parent()
		_collect_meshes(root)
		set_hidden(hidden, was_ghost)

	func set_hidden(hidden: bool, as_ghost := false, ghost_transparency := 0.7) -> void:
		if as_ghost != ghost:
			ghost = as_ghost
			if ghost:
				var members := root.find_children("*", "GeometryInstance3D", true, false)
				if root is GeometryInstance3D:
					members.append(root)
				for member: GeometryInstance3D in members:
					transparency[member] = member.transparency
					member.transparency = maxf(member.transparency, ghost_transparency)
			else:
				for member in transparency:
					if is_instance_valid(member):
						member.transparency = transparency[member]
				transparency.clear()
		# Keep the entire placement together, including labels and collision bodies.
		# Child visibility and authored collision layers stay intact.
		root.visible = not hidden
		root.process_mode = Node.PROCESS_MODE_DISABLED if hidden else original_mode

	func cycle_visibility() -> void:
		if not root.visible:
			set_hidden(false)
		elif ghost:
			set_hidden(true)
		else:
			set_hidden(false, true)

	func bounds() -> AABB:
		var result := AABB()
		for mesh in meshes:
			if is_instance_valid(mesh) and mesh.is_visible_in_tree() and mesh.mesh != null:
				var box := mesh.global_transform * mesh.mesh.get_aabb()
				result = result.merge(box) if result.has_surface() else box
		return result


var _level: Node3D
var _store: ObjectStore
var _generated: GeneratedTools
var _published := {}
var _pending_asset := ""
var _move_id := ""
var _notice := ""
var _camera: Camera3D
var _gizmo: Gizmo
var _drag_before := Transform3D.IDENTITY
var _placements: Dictionary[String, Placement] = {}
var _excluded: Array[RID] = []
var _selected := ""
var _selection: Array[String] = []
var _group_before := {}
var _align := false
var _repeat := false
var _ghost: Placement
var _terrain_nodes: Array[Node] = []
var _brush_mode := ""
var _brush_radius := 5.0
var _brush_density := 1.0
var _brush_asset := ""
var _brush_active := false
var _brush_before := {}
var _brush_point := Vector3.INF
var _brush_last := Vector3.INF
var _brush_reverse := false
var _brush_added: Array[String] = []
var _brush_samples := {}


func _clear_ghost() -> void:
	if _ghost != null:
		if is_instance_valid(_ghost.root):
			_ghost.root.free()
		_ghost = null


func _preview_asset(asset: String, screen: Vector2, align: bool) -> void:
	if _ghost != null and _ghost.asset != asset:
		_clear_ghost()
	if asset.is_empty() or _store.container == null:
		return
	if _ghost == null:
		var wrapper := _store.make_object(asset, _level, "PlacementPreview")
		if wrapper == null:
			return
		_ghost = Placement.new(wrapper)
		_ghost.asset = asset
		_ghost.set_hidden(false, true, CURSOR_TRANSPARENCY)
		wrapper.process_mode = Node.PROCESS_MODE_DISABLED
		# A cursor ghost is never terrain, an occluder or part of the asset store.
		for body: CollisionObject3D in wrapper.find_children("*", "CollisionObject3D", true, false):
			body.collision_layer = 0
			body.collision_mask = 0
		for mesh in _ghost.meshes:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var point := _surface(screen)
	_ghost.root.visible = point.is_finite()
	if _ghost.root.visible:
		_ghost.root.global_transform = _surface_pose(Transform3D.IDENTITY, point, align)


func _surface_pose(pose: Transform3D, point: Vector3, align: bool) -> Transform3D:
	pose.origin = point
	if align:
		var sample := _ground_at(point)
		if not sample.is_empty():
			var up := pose.basis.y.normalized()
			pose.basis = Basis(Quaternion(up, sample.normal)) * pose.basis
	return pose


func _terrains() -> Array[Node]:
	# Terrain roots live for the full level session, even as cells stream.
	# Avoid traversing every prop and tile for each sample of a mouse drag.
	if _terrain_nodes.is_empty():
		_terrain_nodes = _level.find_children("*", "Terrain", true, false)
	return _terrain_nodes


func _ground_at(point: Vector3) -> Dictionary:
	for terrain: Terrain in _terrains():
		if not terrain.is_visible_in_tree():
			continue
		var world := terrain.get_parent() as StreamingWorld
		var offset := world.global_basis * world.get_origin_offset() if world != null else Vector3.ZERO
		var local := terrain.to_local(point + offset)
		var size := Vector2(terrain.get_cell_count()) * terrain.get_cell_size()
		if local.x < 0 or local.z < 0 or local.x > size.x or local.z > size.y:
			continue
		if terrain.get_heights().is_empty() and terrain.hydrate_terrain_source() != OK:
			continue
		var sample := terrain.sample_foliage_ground(Vector2(local.x, local.z))
		if sample.has("position") and sample.has("normal"):
			var normal: Vector3 = terrain.global_basis.inverse().transposed() * sample.normal
			return {"position": terrain.to_global(sample.position) - offset, "normal": normal.normalized()}
	return {}


func _screen_point(request: Dictionary) -> Vector2:
	# The Qt drag target passes normalized coordinates, independent of display scaling.
	var uv := Vector2(float(request.get("u", -1.0)), float(request.get("v", -1.0)))
	if not uv.is_finite() or not Rect2(0, 0, 1, 1).has_point(uv):
		return Vector2.INF
	return uv * _camera.get_viewport().get_visible_rect().size


func poll_asset_drag(directory: String, enabled: bool) -> bool:
	var path := directory.path_join("prop_drag.json")
	if not FileAccess.file_exists(path):
		return false
	# Claim the latest sample so an arriving update is never deleted by a late read.
	var consumed := directory.path_join("prop_drag_read.json")
	if DirAccess.rename_absolute(path, consumed) != OK:
		return false
	var payload := FileAccess.get_file_as_string(consumed)
	DirAccess.remove_absolute(consumed)
	var request: Variant = JSON.parse_string(payload)
	if not request is Dictionary:
		return false
	var screen := _screen_point(request)
	if not enabled or is_dragging() or not screen.is_finite():
		_clear_ghost()
		return false
	_preview_asset(str(request.get("asset", "")), screen, request.get("align", false) == true)
	return true


func restore_group(poses: Dictionary) -> String:
	if not _store.current():
		return "World objects changed on disk. Reopen this world before changing history."
	for id: String in poses:
		_ensure_generated(id)
		var prop: Placement = _placements.get(id)
		if prop == null or prop.removed or prop.asset.is_empty() or not is_instance_valid(prop.root):
			return "One of the selected placements is no longer available."
	_cancel()
	_selection.assign(poses.keys())
	_selected = _selection.back()
	for id: String in poses:
		_placements[id].root.transform = poses[id]
	_commit_generated_selection()
	_sync_generated()
	status_changed.emit(status())
	return ""


func terrain_published(previous: String, revision: String) -> void:
	_store.terrain_published(previous, revision)


func _init(level: Node3D, camera: Camera3D) -> void:
	_camera = camera
	_gizmo = Gizmo.new(camera)
	_level = level
	_store = ObjectStore.new(level)
	_generated = GeneratedTools.new(level, _store.container)
	if _store.container != null:
		for node in _store.container.get_children():
			if not node is Node3D:
				continue
			var asset := ObjectStore.asset_path(node)
			if not asset.is_empty():
				var prop := Placement.new(node)
				prop.asset = asset
				_placements[str(level.get_path_to(node))] = prop
		_published = _records()
	# Capture level-owned placements before streaming creates any runtime nodes.
	_collect(level, level)
	# RockFormation builds its collision body when entering the tree.
	if level.is_node_ready():
		_index_colliders()
	else:
		level.ready.connect(_index_colliders, CONNECT_ONE_SHOT)


func _collect(level: Node3D, parent: Node3D) -> void:
	for node in parent.get_children():
		if node == _store.container or not node is Node3D or node.owner != level or not node.visible:
			continue
		if node.has_meta("streaming_cell") or (parent is StreamingWorld and node.name == &"TerrainCells"):
			continue
		if node is StreamingWorld or node is Terrain or (node.get_class() == "Node3D" and node.scene_file_path.is_empty()):
			_collect(level, node)
			continue
		# A placed scene is one selectable object, including any nested instances.
		# Exclude engine systems such as Terrain, sky, region and streaming nodes.
		if node.get_class() not in ["Node3D", "StaticBody3D", "MeshInstance3D", "RockFormation"]:
			continue
		var placement := Placement.new(node)
		if placement.meshes.is_empty():
			continue
		_placements[str(level.get_path_to(node))] = placement


func _index_colliders() -> void:
	_excluded.clear()
	# Collision proxies can bridge openings. Use exact triangles for these props.
	for placement: Placement in _placements.values():
		var node := placement.root
		if node is CollisionObject3D:
			_excluded.append(node.get_rid())
		for body: CollisionObject3D in node.find_children("*", "CollisionObject3D", true, false):
			_excluded.append(body.get_rid())


func _records() -> Dictionary:
	var records := {}
	for prop: Placement in _placements.values():
		if not prop.regional and not prop.asset.is_empty() and not prop.removed:
			records[str(prop.root.name)] = {"asset": prop.asset, "transform": prop.root.transform}
	return records


func refresh_assets(changes: Dictionary) -> void:
	# A layer save publishes both the model and its generated materials.
	# Refresh dependencies first, including the case where the path is reused.
	for path: String in changes:
		if ResourceLoader.get_cached_ref(path) is Material and FileAccess.file_exists(path):
			ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	var models := {}
	for prop: Placement in _placements.values():
		if not prop.regional and changes.has(prop.asset):
			models[prop.asset] = null
	if _ghost and changes.has(_ghost.asset):
		models[_ghost.asset] = null
	for path: String in changes:
		if (models.has(path) or ResourceLoader.has_cached(path)) and _store.available(path):
			models[path] = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	if models.is_empty():
		return
	if _ghost and models.get(_ghost.asset):
		_clear_ghost()
	var overrides := _store.overridden_instances()
	var replaced := false
	for prop: Placement in _placements.values():
		if prop.regional or not models.get(prop.asset):
			continue
		if overrides.has(_store.container.get_path_to(prop.root.get_node("Model"))):
			continue
		var model := ObjectStore.make_model(models[prop.asset])
		if model != null:
			prop.replace_model(model)
			replaced = true
	if replaced:
		_index_colliders()
		redraw_requested.emit()


func _ensure_generated(id: String) -> void:
	if _placements.has(id) or not _generated.known.has(id) or not _store.container:
		return
	var wrapper := _generated.proxy(id, _store.container)
	if not wrapper:
		return
	var prop := Placement.new(wrapper)
	prop.asset = _generated.known[id].asset
	prop.regional = true
	_placements[id] = prop


func _commit_generated_selection() -> void:
	for id in _selection:
		var prop := _placements[id]
		if prop.regional:
			_generated.change(id, prop.root.global_transform, false)


func _release_generated(id: String) -> void:
	var prop: Placement = _placements.get(id)
	if prop and prop.regional:
		prop.root.free()
		_placements.erase(id)


func _sync_generated() -> void:
	if not _store.container:
		return
	var runtime := _generated.renderer()
	if not runtime:
		return
	if not runtime.partition_changed.is_connected(_regenerated):
		runtime.partition_changed.connect(_regenerated)
	var proxies: Array[String] = []
	for id: String in _placements.keys():
		var prop := _placements[id]
		if not prop.regional:
			continue
		if prop.removed or (id not in _selection and prop.root.visible and not prop.ghost and not prop.locked):
			_release_generated(id)
		else:
			proxies.append(id)
	_generated.publish_preview(proxies)


func _regional_flags() -> Dictionary:
	var flags := {}
	for id in _placements:
		var prop := _placements[id]
		if prop.regional and not prop.removed and (prop.locked or not prop.root.visible or prop.ghost):
			flags[id] = {"hidden": not prop.root.visible, "ghost": prop.ghost, "locked": prop.locked}
	return flags


func _rebind_generated(flags: Dictionary) -> void:
	# Refresh active proxies against the current source, not a stale transform
	# captured before a region regeneration or an undo.
	var wanted := flags.keys()
	for id: String in _placements.keys():
		if _placements[id].regional:
			if id in _selection and not flags.has(id):
				wanted.append(id)
			_release_generated(id)
	for id: String in wanted:
		if _generated.edits.get(id, {}).get("removed", false):
			continue
		_ensure_generated(id)
		if flags.has(id) and _placements.has(id):
			_placements[id].set_hidden(flags[id].hidden, flags[id].ghost)
			_placements[id].locked = flags[id].locked
	_select_many(_selection.duplicate(), _selected)
	_sync_generated()


func _regenerated(partition: String) -> void:
	for id in _placements:
		if _placements[id].regional and _generated.known[id].partition == partition:
			cancel_transform()
			_rebind_generated(_regional_flags())
			status_changed.emit(status())
			return


func _select(id: String) -> void:
	_selection.clear()
	if not id.is_empty():
		_selection.append(id)
	_selected = id


func _select_many(ids: Array, active: String) -> void:
	_selection.clear()
	for id: String in ids:
		var prop: Placement = _placements.get(id)
		if prop != null and not prop.removed and not _selection.has(id):
			_selection.append(id)
	if _selection.has(active):
		_selection.erase(active)
		_selection.append(active)
	_selected = _selection.back() if not _selection.is_empty() else ""


func _selection_poses() -> Dictionary:
	var poses := {}
	for id in _selection:
		poses[id] = _placements[id].root.transform
	return poses


func _apply_group_delta(before: Dictionary) -> void:
	if before.size() < 2:
		return
	var current := _placements[_selected].root.transform
	var origin: Transform3D = before[_selected]
	var delta := current * origin.affine_inverse() if current != origin else Transform3D.IDENTITY
	for id: String in before:
		if id != _selected:
			_placements[id].root.transform = delta * before[id]


func status() -> Dictionary:
	var items: Array[Dictionary] = []
	var reference := {}
	for id in _placements:
		var prop := _placements[id]
		if prop.removed:
			continue
		items.append({
			"id": id, "name": ("Regional / " + prop.asset.get_file().get_basename().capitalize()) if prop.regional else String(prop.root.name),
			"hidden": not prop.root.visible, "ghost": prop.ghost, "locked": prop.locked,
		})
		if id == _selected and not prop.asset.is_empty():
			var pos := prop.root.position
			var rot := prop.root.rotation_degrees
			reference = {"x": pos.x, "y": pos.y, "z": pos.z,
				"rx": rot.x, "ry": rot.y, "rz": rot.z, "scale": prop.root.scale.x}
	return {"items": items, "selected": _selected, "selection": _selection.duplicate(),
		"reference": reference, "catalog": _store.catalog,
		"writable": _store.container != null, "objects_dirty": _records() != _published or _generated.edits != _generated.saved,
		"generated_changes": _generated.describe(), "generated_selected": _generated.known.has(_selected),
		"generated_selected_id": _selected if _generated.edits.has(_selected) else "",
		"object_brush": _brush_mode, "brush_radius": _brush_radius, "brush_density": _brush_density,
		"brush_asset": _brush_asset,
		"gizmo_mode": _gizmo.mode, "gizmo_available": _editable_selection() != null,
		"gizmo_dragging": is_dragging(),
		"placing": not _pending_asset.is_empty() or not _move_id.is_empty(), "notice": _notice}


func snapshot() -> Dictionary:
	var state := {}
	if not _generated.edits.is_empty():
		state[EDIT_HISTORY] = _generated.edits.duplicate()
	var flags := _regional_flags()
	if not flags.is_empty():
		state[FLAGS_HISTORY] = flags
	for id in _placements:
		var prop := _placements[id]
		if prop.removed or prop.regional:
			continue
		state[id] = {"hidden": not prop.root.visible, "ghost": prop.ghost, "locked": prop.locked}
		if not prop.asset.is_empty():
			state[id].transform = prop.root.transform
	return state


func restore_transform(id: String, pose: Transform3D) -> String:
	if not _store.current():
		return "World objects changed on disk. Reopen this world before changing history."
	_ensure_generated(id)
	var prop: Placement = _placements.get(id)
	if prop == null or prop.removed or prop.asset.is_empty() or not is_instance_valid(prop.root):
		return "The original placement is no longer available."
	_cancel()
	_select(id)
	prop.root.transform = pose
	_commit_generated_selection()
	_sync_generated()
	status_changed.emit(status())
	return ""


func restore(state: Dictionary) -> String:
	if state.get(EDIT_HISTORY, {}) != _generated.edits and not _store.current():
		return "World objects changed on disk. Reopen this world before changing history."
	for id in _placements:
		var prop := _placements[id]
		if prop.asset.is_empty() or prop.regional:
			continue
		if prop.removed == state.has(id) or (not prop.removed and prop.root.transform != state[id].transform):
			if not _store.current():
				return "World objects changed on disk. Reopen this world before changing history."
			break
	_cancel()
	var restored: Array[String] = []
	for id in _placements:
		var prop := _placements[id]
		if prop.regional:
			continue
		if state.has(id):
			if not prop.asset.is_empty():
				if prop.removed or prop.root.transform != state[id].transform:
					restored.append(id)
				prop.removed = false
				prop.root.transform = state[id].transform
			prop.set_hidden(state[id].hidden, state[id].ghost)
			prop.locked = state[id].locked
		elif not prop.asset.is_empty():
			_remove(id)
	if not restored.is_empty():
		_select_many(restored, _selected)
	_generated.edits = state.get(EDIT_HISTORY, {}).duplicate()
	_rebind_generated(state.get(FLAGS_HISTORY, {}))
	status_changed.emit(status())
	return ""


func _remove(id: String) -> void:
	# Keep the original node (including child overrides) in the undo history.
	var prop := _placements[id]
	if prop.regional:
		_generated.change(id, prop.root.global_transform, true)
	prop.removed = true
	prop.set_hidden(true)
	_selection.erase(id)
	if _selected == id:
		_selected = _selection.back() if not _selection.is_empty() else ""


func _cancel() -> void:
	cancel_transform()
	_brush_mode = ""
	_brush_asset = ""
	_brush_point = Vector3.INF
	_clear_ghost()
	_repeat = false
	_pending_asset = ""
	_move_id = ""
	_notice = ""


func cancel_placement() -> void:
	cancel_transform()
	if is_placing():
		_cancel()
		status_changed.emit(status())


func _transform(prop: Placement, fields: Variant) -> String:
	if not fields is Dictionary or fields.is_empty():
		return "Choose at least one position, rotation or scale correction."
	var pos := prop.root.position
	var rot := prop.root.rotation_degrees
	var scale_value := prop.root.scale
	var rotate := false
	for key: String in fields:
		if typeof(fields[key]) not in [TYPE_INT, TYPE_FLOAT]:
			return "Enter numeric transform values."
		var value := float(fields[key])
		if not is_finite(value) or absf(value) > 1000000.0:
			return "Choose a finite position within one million metres."
		if key in ["x", "y", "z"]:
			pos[key] = value
		elif key in ["rx", "ry", "rz"] and absf(value) <= 360.0:
			rot[key.right(1)] = value
			rotate = true
		elif key == "scale" and value >= 0.001 and value <= 1000.0:
			scale_value = Vector3.ONE * value
		else:
			return "Choose rotation within 360 degrees and scale between 0.001 and 1000."
	prop.root.position = pos
	if rotate:
		prop.root.rotation_degrees = rot
	if fields.has("scale"):
		prop.root.scale = scale_value
	return ""


func _terrain_hit(origin: Vector3, direction: Vector3, distance: float, occlusion := false) -> Vector3:
	# Visit only partitions crossed by this click, nearest first. Distant regions
	# may have no source heights loaded yet and a nearer hit can rule them out.
	var candidates: Array[Dictionary] = []
	for terrain: Terrain in _terrains():
		if not terrain.is_visible_in_tree():
			continue
		var world := terrain.get_parent() as StreamingWorld
		var preview := world != null and world.has_meta(&"creation_kit_preview")
		var entry := 0.0
		if preview:
			var offset := world.global_basis * world.get_origin_offset()
			var a := terrain.to_local(origin + offset)
			var b := terrain.to_local(origin + direction * distance + offset)
			var size := Vector2(terrain.get_cell_count()) * terrain.get_cell_size()
			var bounds := AABB(Vector3(0, minf(a.y, b.y), 0), Vector3(size.x, absf(b.y - a.y), size.y))
			var contact: Variant = bounds.intersects_segment(a, b)
			if contact == null:
				continue
			entry = origin.distance_to(terrain.to_global(contact) - offset)
		elif occlusion:
			continue
		candidates.append({"terrain": terrain, "preview": preview, "entry": entry})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.entry < b.entry)
	var closest := Vector3.INF
	for candidate in candidates:
		if candidate.entry >= distance:
			break
		var terrain: Terrain = candidate.terrain
		var point: Variant = null
		if candidate.preview:
			if terrain.get_heights().is_empty() and terrain.hydrate_terrain_source() != OK:
				continue
		else:
			point = terrain.sculpt_hit(origin, direction, 0.1)
		if not point is Vector3:
			point = terrain.pick_surface(origin, direction)
		if point is Vector3 and origin.distance_to(point) < distance:
			closest = point
			distance = origin.distance_to(point)
	return closest


func _surface(screen: Vector2) -> Vector3:
	var origin := _camera.project_ray_origin(screen)
	var direction := _camera.project_ray_normal(screen)
	var distance := _camera.far
	var closest := _terrain_hit(origin, direction, distance)
	if not closest.is_finite():
		# Legacy levels can still provide their ground through physics.
		var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * distance, 0xffffffff, _excluded)
		var hit := _camera.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			closest = hit.position
	return closest


func _new_object(asset: String, pose: Transform3D) -> String:
	var title := asset.get_file().get_basename().to_pascal_case().validate_node_name()
	var name := title
	var index := 1
	while _store.container.has_node(NodePath(name)):
		index += 1
		name = title + str(index)
	var node := _store.make_object(asset, _store.container, name)
	if node == null:
		return ""
	node.global_transform = pose
	var id := str(_level.get_path_to(node))
	var prop := Placement.new(node)
	prop.asset = asset
	_placements[id] = prop
	return id


func _place_at(point: Vector3) -> String:
	if not point.is_finite():
		return "Click a visible terrain surface, or press Esc to cancel."
	if _store.container == null or not _store.current():
		return "World objects changed on disk. Reopen this world."
	if not _move_id.is_empty():
		var before := _selection_poses()
		var root := _placements[_move_id].root
		root.global_transform = _surface_pose(root.global_transform, point, _align)
		_placements[_move_id].set_hidden(false)
		_apply_group_delta(before)
		_commit_generated_selection()
	else:
		var id := _new_object(_pending_asset, _surface_pose(Transform3D.IDENTITY, point, _align))
		if id.is_empty():
			return "This base object has no usable 3D model. Press Esc to choose another."
		_select(id)
		_index_colliders()
		if _repeat:
			if _ghost != null:
				_ghost.root.visible = false
			return ""
	_cancel()
	return ""


func _repeat_notice() -> String:
	return "Click to place another object. Press Esc to finish." if _repeat else ""


func _duplicate_selection() -> String:
	var copies: Array[String] = []
	for id in _selection:
		var original := _placements[id]
		var copy := _new_object(original.asset, original.root.global_transform)
		if copy.is_empty():
			for partial in copies:
				_placements[partial].root.free()
				_placements.erase(partial)
			return "Cannot duplicate the selection. Check the original models."
		copies.append(copy)
	_select_many(copies, copies.back())
	_index_colliders()
	_gizmo.set_mode("move")
	_notice = "Copies selected in place. Drag the handles to move them."
	return ""


func _snap_to_ground(align: bool) -> String:
	var poses := {}
	for id in _selection:
		var pose := _placements[id].root.global_transform
		var sample := _ground_at(pose.origin)
		if sample.is_empty():
			return "No terrain under %s. The selection has not moved." % _placements[id].root.name
		var target := _surface_pose(pose, sample.position, align)
		# A centered model pivot would otherwise leave half the object underground.
		# Foliage has its own authored contact and height offset.
		var prop := _placements[id]
		if not prop.root.get_node_or_null("Model") is ObjectStore.PlacedFoliage \
				and not (prop.regional and _generated.source(id).get("asset") is FoliageType):
			var normal: Vector3 = sample.normal if align else Vector3.UP
			var support := INF
			var local := pose.affine_inverse()
			for mesh in prop.meshes:
				if not is_instance_valid(mesh) or not mesh.is_visible_in_tree() or mesh.mesh == null \
						or mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
					continue
				var relative := local * mesh.global_transform
				var model := Transform3D(target.basis, Vector3.ZERO) * relative
				var bounds := mesh.mesh.get_aabb()
				for corner in 8:
					support = minf(support, normal.dot(model * bounds.get_endpoint(corner)))
			if is_finite(support) and absf(support) > 0.0001 and normal.y > 0.01:
				target.origin.y -= support / normal.y
		poses[id] = target
	for id: String in poses:
		_placements[id].root.global_transform = poses[id]
	return ""


func command(request: Dictionary) -> Dictionary:
	var action := str(request.get("command", ""))
	if is_dragging() and action != "abort":
		return {"ok": false, "error": "Finish the transform or press Esc before changing a placement."}
	var id := str(request.get("prop_id", _selected))
	var prop: Placement = _placements.get(id)
	if prop != null and prop.removed:
		prop = null
	_cancel()
	if action in ["place", "drop", "move", "snap", "duplicate", "transform", "delete", "save", "discard", "restore_generated", "brush"]:
		if _store.container == null:
			return {"ok": false, "error": "Choose a world with an editable WorldObjects scene."}
		if action in ["move", "snap", "duplicate", "transform", "delete"]:
			if prop == null or prop.asset.is_empty() or prop.locked:
				return {"ok": false, "error": "Choose an unlocked, editable reference first."}
			if not id in _selection:
				_select(id)
			if _editable_selection() == null:
				return {"ok": false, "error": "Select only visible, unlocked world objects."}
		if action != "discard" and not _store.current():
			return {"ok": false, "error": "World objects changed on disk. Reopen this world."}
	match action:
		"restore_generated":
			var edit_id := str(request.get("edit_id", ""))
			if not _generated.edits.has(edit_id):
				return {"ok": false, "error": "Choose a changed regional object first."}
			if _placements.has(edit_id) and _placements[edit_id].locked:
				return {"ok": false, "error": "Unlock this regional object before restoring it."}
			_generated.edits.erase(edit_id)
			_rebind_generated(_regional_flags())
			_notice = "Regional change cleared. Save Objects to publish."
		"brush":
			var mode := str(request.get("mode", ""))
			var asset := str(request.get("asset", ""))
			if mode not in ["exclude", "restore", "add"]:
				return {"ok": false, "error": "Choose Add, Exclude or Restore."}
			if mode == "add" and not _store.available(asset):
				return {"ok": false, "error": "Choose an available base object before painting."}
			if mode != "add" and not _generated.renderer():
				return {"ok": false, "error": "Generate regional objects in this world first."}
			_brush_mode = mode
			_brush_radius = clampf(float(request.get("radius", 5.0)), 0.25, 64.0)
			_brush_density = clampf(float(request.get("density", 1.0)), 0.01, 1.0)
			_brush_asset = asset if mode == "add" else ""
			_align = request.get("align", false) == true
			_select("")
			_notice = "Drag to place objects. Esc stops." if mode == "add" else "Drag to brush regional objects. Shift reverses. Esc stops."
		"options":
			_align = request.get("align", false) == true
		"gizmo":
			var mode := str(request.get("mode", ""))
			if mode not in GIZMO_KEYS.values():
				return {"ok": false, "error": "Choose Move, Rotate or Scale."}
			_gizmo.set_mode(mode)
		"place", "drop":
			var asset := str(request.get("asset", ""))
			if not _store.available(asset):
				return {"ok": false, "error": "Choose an available base object."}
			_pending_asset = asset
			_align = request.get("align", false) == true
			_repeat = request.get("repeat", false) == true
			_notice = "Click the terrain to place %s. Esc cancels." % asset.get_file().get_basename().capitalize()
			if action == "drop":
				var screen := _screen_point(request)
				var point := _surface(screen) if screen.is_finite() else Vector3.INF
				if not point.is_finite():
					_cancel()
					return {"ok": false, "error": "Drop a model on visible terrain."}
				var reason := _place_at(point)
				if not reason.is_empty():
					_cancel()
					return {"ok": false, "error": reason}
				_notice = _repeat_notice()
		"duplicate", "snap":
			var error := _duplicate_selection() if action == "duplicate" else _snap_to_ground(request.get("align", false) == true)
			if not error.is_empty():
				return {"ok": false, "error": error}
		"move":
			_align = request.get("align", false) == true
			_move_id = _selected
			_notice = "Click the terrain to move %s. Esc cancels." % prop.root.name
		"abort":
			pass
		"transform":
			var before := _selection_poses()
			var error := _transform(_placements[_selected], request.get("fields"))
			if not error.is_empty():
				return {"ok": false, "error": error}
			_apply_group_delta(before)
		"delete":
			for candidate: String in _selection.duplicate():
				_remove(candidate)
		"save":
			var records := _records()
			if records != _published or _generated.edits != _generated.saved:
				var reason := _store.save(records, _generated.edits)
				if not reason.is_empty():
					return {"ok": false, "error": reason}
				_published = records
				_generated.saved = _generated.edits.duplicate()
			_notice = "World objects saved."
		"discard":
			for ref_id in _placements:
				var ref := _placements[ref_id]
				if ref.asset.is_empty() or ref.regional:
					continue
				var name := str(ref.root.name)
				if not _published.has(name):
					_remove(ref_id)
				else:
					ref.root.transform = _published[name].transform
					if ref.removed:
						ref.removed = false
						ref.set_hidden(false)
			_generated.edits = _generated.saved.duplicate()
			_rebind_generated(_regional_flags())
		"show_all", "unlock_all":
			for candidate: Placement in _placements.values():
				if candidate.removed:
					continue
				if action == "show_all":
					candidate.set_hidden(false)
				else:
					candidate.locked = false
		"select", "focus", "hide", "cycle", "isolate", "lock":
			if prop == null and (not id.is_empty() or action != "select"):
				return {"ok": false, "error": "Choose a placed object in this level."}
			if action == "select":
				if request.get("toggle", false) == true:
					if not id.is_empty():
						if id in _selection:
							_selection.erase(id)
						else:
							_selection.append(id)
						_selected = _selection.back() if not _selection.is_empty() else ""
				elif request.get("selection") is Array:
					_select_many(request.selection, id)
				else:
					_select(id)
			elif id not in _selection:
				_select(id)
			if action == "isolate":
				for other in _placements:
					if not _placements[other].removed:
						_placements[other].set_hidden(other not in _selection)
			else:
				var box := AABB()
				var lock := prop != null and not prop.locked
				for key in _selection:
					var member := _placements[key]
					match action:
						"select", "focus":
							if not member.root.visible:
								member.set_hidden(false)
							if action == "focus":
								box = box.merge(member.bounds()) if box.has_surface() else member.bounds()
						"cycle":
							member.cycle_visibility()
						"hide":
							member.set_hidden(true)
						"lock":
							member.locked = lock
				if action == "focus":
					focus_requested.emit(box.get_center(), box.size.length() * 0.5)
		_:
			return {"ok": false, "error": "Unknown placed object command."}
	if action in ["transform", "snap"]:
		_commit_generated_selection()
	_sync_generated()
	var state := status()
	status_changed.emit(state)
	return state.merged({"ok": true})


func _editable_selection() -> Placement:
	if _selected.is_empty() or not _pending_asset.is_empty() or not _move_id.is_empty():
		return null
	for id in _selection:
		var prop: Placement = _placements.get(id)
		if prop == null or prop.removed or prop.locked or prop.asset.is_empty() or not is_instance_valid(prop.root) or not prop.root.is_visible_in_tree():
			return null
	return _placements.get(_selected)


func is_placing() -> bool:
	return not _pending_asset.is_empty() or not _move_id.is_empty() or not _brush_mode.is_empty()


func is_dragging() -> bool:
	return _brush_active or _gizmo.is_dragging()


func cancel_transform() -> void:
	if _brush_active:
		_finish_brush(true)
	if _gizmo.is_dragging():
		_gizmo.finish(true)
		_restore_drag_group()
		_notice = ""
		status_changed.emit(status())
	if _gizmo.clear_hover():
		redraw_requested.emit()


func _begin_transform(prop: Placement, cursor: Vector2) -> bool:
	if not _gizmo.begin(prop.root, cursor):
		return false
	_notice = ""
	if not _store.current():
		_gizmo.finish(true)
		_notice = "World objects changed on disk. Reopen this world before moving objects."
	else:
		_drag_before = prop.root.transform
		_group_before = _selection_poses() if _selection.size() > 1 else {}
	status_changed.emit(status())
	return true


func _restore_drag_group() -> void:
	for id: String in _group_before:
		_placements[id].root.transform = _group_before[id]
	_group_before = {}


func _drag_event(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_gizmo.update(event.position, event.ctrl_pressed)
			_apply_group_delta(_group_before)
			redraw_requested.emit()
		else:
			cancel_transform()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_gizmo.update(event.position, event.ctrl_pressed)
			_apply_group_delta(_group_before)
			var prop := _editable_selection()
			if prop == null or not _store.current():
				_gizmo.finish(true)
				_restore_drag_group()
				_notice = "The placement changed while dragging. The transform was cancelled."
			elif _gizmo.finish(false):
				_commit_generated_selection()
				if _group_before.is_empty():
					transform_committed.emit(_selected, _drag_before, prop.root.transform)
				else:
					group_committed.emit(_group_before, _selection_poses())
					_group_before = {}
			else:
				_restore_drag_group()
			status_changed.emit(status())
		elif event.pressed and event.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			cancel_transform()
			return false # Allow navigation to receive its initial press.
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel_transform()
	return true


func _brush_input(event: InputEvent) -> bool:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel_placement()
		return true
	if event is InputEventMouseButton:
		if event.pressed and event.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if _brush_active:
				_finish_brush(true)
			return false
		if not _brush_active and event.pressed and event.ctrl_pressed \
				and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var factor := 1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15
			_brush_radius = clampf(_brush_radius * factor, 0.25, 64.0)
			status_changed.emit(status())
			redraw_requested.emit()
			return true
		if event.button_index != MOUSE_BUTTON_LEFT:
			return false
		if event.pressed:
			if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE or event.ctrl_pressed or event.alt_pressed or event.meta_pressed \
					or event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
				return false
			if not _store.current():
				_notice = "World objects changed on disk. Reopen this world."
				status_changed.emit(status())
				return true
			_brush_active = true
			_brush_before = snapshot()
			_brush_last = Vector3.INF
			_brush_reverse = event.shift_pressed
			_brush_added.clear()
			_brush_samples.clear()
			if _brush_mode == "add":
				for prop: Placement in _placements.values():
					if not prop.removed and not prop.regional and prop.asset == _brush_asset:
						var p := prop.root.global_position
						_brush_samples[Vector2i((Vector2(p.x, p.z) / _brush_spacing()).floor())] = true
			_brush_point = _surface(event.position)
			_paint_brush(_brush_point)
			status_changed.emit(status())
			redraw_requested.emit()
		elif _brush_active:
			_paint_brush(_surface(event.position))
			_finish_brush(false)
		return true
	if event is InputEventMouseMotion:
		if _brush_active and not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_finish_brush(true)
			return true
		if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE or event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			return false
		_brush_point = _surface(event.position)
		if _brush_active:
			_paint_brush(_brush_point)
		else:
			_brush_reverse = event.shift_pressed
		redraw_requested.emit()
		return _brush_active
	return false


func _paint_brush(point: Vector3) -> void:
	if not point.is_finite():
		_brush_last = Vector3.INF
		return
	var last := _brush_last if _brush_last.is_finite() else point
	var distance := last.distance_to(point)
	if _brush_last.is_finite() and distance < _brush_radius * 0.18:
		return
	var steps := clampi(ceili(distance / (_brush_radius * 0.45)), 1, 128)
	var locked := _regional_flags()
	var changed := false
	for i in steps:
		var sample := last.lerp(point, float(i + 1) / steps)
		if _brush_mode == "add":
			_paint_manual(sample)
		elif _generated.brush(sample, _brush_radius, _brush_density, (_brush_mode == "restore") != _brush_reverse, locked):
			changed = true
	_brush_last = point
	if changed:
		_sync_generated()


func _brush_spacing() -> float:
	return maxf(0.5, _brush_radius * 0.45) / sqrt(_brush_density)


func _paint_manual(point: Vector3) -> void:
	# One jittered candidate per grid slot per stroke, independent of input rate.
	var center := Vector2(point.x, point.z)
	var spacing := _brush_spacing()
	var first := Vector2i(((center - Vector2.ONE * _brush_radius) / spacing).floor())
	var end := Vector2i(((center + Vector2.ONE * _brush_radius) / spacing).ceil())
	for z in range(first.y, end.y + 1):
		for x in range(first.x, end.x + 1):
			if _brush_added.size() >= 256:
				_notice = "256 objects placed. Release and start a new stroke to continue."
				return
			var key := Vector2i(x, z)
			if _brush_samples.has(key):
				continue
			var offset := Vector2(float(hash(key) & 255), float((hash(key) >> 8) & 255)) / 255.0
			var p := (Vector2(key) + Vector2.ONE * 0.25 + offset * 0.5) * spacing
			if center.distance_squared_to(p) > _brush_radius * _brush_radius:
				continue
			_brush_samples[key] = true
			var sample := _ground_at(Vector3(p.x, point.y, p.y))
			if sample.is_empty():
				continue
			var pose := _surface_pose(Transform3D.IDENTITY, sample.position, _align)
			var id := _new_object(_brush_asset, pose)
			if id.is_empty():
				_notice = "This base object has no usable 3D model."
				return
			_brush_added.append(id)


func _finish_brush(cancel: bool) -> void:
	_brush_active = false
	if not cancel and not _store.current():
		cancel = true
		_notice = "World objects changed during the stroke. The stroke was cancelled."
	if cancel:
		for id in _brush_added:
			_placements[id].root.free()
			_placements.erase(id)
		_generated.edits = _brush_before.get(EDIT_HISTORY, {}).duplicate()
		_sync_generated()
	else:
		if not _brush_added.is_empty():
			_index_colliders()
		brush_committed.emit(_brush_before)
	_brush_before = {}
	_brush_added.clear()
	_brush_samples.clear()
	status_changed.emit(status())
	redraw_requested.emit()


func _draw_brush(canvas: Node2D) -> void:
	var color := Color("#ee7359") if (_brush_mode == "exclude") != _brush_reverse else Color("#72d6a5")
	if _brush_mode == "add":
		color = Color("#82bdff")
	var ring := PackedVector2Array()
	for i in 49:
		var angle := TAU * float(i) / 48.0
		var p := _brush_point + Vector3(cos(angle), 0, sin(angle)) * _brush_radius
		if _camera.is_position_behind(p):
			return
		ring.append(_camera.unproject_position(p))
	canvas.draw_polyline(ring, Color("#242626"), 4.0, true)
	canvas.draw_polyline(ring, color, 2.0, true)


func handle_input(event: InputEvent) -> bool:
	if not _brush_mode.is_empty():
		return _brush_input(event)
	if is_dragging():
		return _drag_event(event)
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE or not event is InputEventWithModifiers:
		return false
	if event is InputEventMouseMotion:
		if not _pending_asset.is_empty() and not event.button_mask:
			_preview_asset(_pending_asset, event.position, _align)
			return true
		var selected := _editable_selection()
		if selected and event.button_mask == 0 and _gizmo.hover(selected.root, event.position):
			redraw_requested.emit()
		return false
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT \
			and not event.alt_pressed and not event.meta_pressed and not event.shift_pressed \
			and not event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
		if event.ctrl_pressed and not is_placing():
			return command({"command": "select", "prop_id": _pick(event.position), "toggle": true}).ok
		var selected := _editable_selection()
		if selected and _begin_transform(selected, event.position):
			return true
	if event is InputEventKey and event.pressed and not event.echo and not event.alt_pressed and not event.shift_pressed \
			and not event.meta_pressed and not _selected.is_empty() and not is_placing():
		var duplicate: bool = event.ctrl_pressed and event.keycode == KEY_D
		if duplicate or (not event.ctrl_pressed and event.keycode == KEY_F):
			var result := command({"command": "duplicate" if duplicate else "snap", "align": _align})
			if not result.ok:
				_notice = result.error
				status_changed.emit(status())
			return true
	if event.ctrl_pressed or event.meta_pressed:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		var key: Key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		var digit: int = key if GIZMO_KEYS.has(key) else event.keycode
		if digit == KEY_NONE:
			digit = event.unicode
		if GIZMO_KEYS.has(digit) and not event.shift_pressed and not event.alt_pressed \
				and _pending_asset.is_empty() and _move_id.is_empty():
			return command({"command": "gizmo", "mode": GIZMO_KEYS[digit]}).ok
		if key == KEY_DELETE and not event.alt_pressed and not event.shift_pressed and not _selected.is_empty():
			var result := command({"command": "delete"})
			if not result.ok:
				_notice = result.error
				status_changed.emit(status())
			return true
		if key == KEY_1 and not event.shift_pressed:
			if event.alt_pressed:
				return command({"command": "show_all"}).ok
			if not _selected.is_empty():
				return command({"command": "cycle"}).ok
		if key == KEY_F and event.shift_pressed and not event.alt_pressed and not _selected.is_empty():
			return command({"command": "focus"}).ok
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if event.alt_pressed or event.shift_pressed or event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			return false
		if not _pending_asset.is_empty() or not _move_id.is_empty():
			_notice = _place_at(_surface(event.position))
			if _notice.is_empty():
				_notice = _repeat_notice()
			status_changed.emit(status())
			return true
		return command({"command": "select", "prop_id": _pick(event.position)}).ok
	return false


func _mesh_contact(start: Vector3, end: Vector3) -> Dictionary:
	var nearest := ""
	for id in _placements:
		var prop := _placements[id]
		if not prop.root.is_visible_in_tree():
			continue
		for mesh in prop.meshes:
			if not is_instance_valid(mesh) or not mesh.is_visible_in_tree() or mesh.mesh == null:
				continue
			if mesh.transparency >= 1.0 or not (mesh.layers & _camera.cull_mask):
				continue
			if mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				continue
			var pose := mesh.global_transform
			if is_zero_approx(pose.basis.determinant()):
				continue
			var inverse := pose.affine_inverse()
			var a := inverse * start
			var b := inverse * end
			if mesh.mesh.get_aabb().intersects_segment(a, b) == null:
				continue
			var triangles := mesh.mesh.generate_triangle_mesh()
			if triangles == null:
				continue
			var hit := triangles.intersect_segment(a, b)
			if not hit.is_empty():
				end = pose * Vector3(hit.position)
				nearest = id
	var regional := _generated.hit(start, end, _camera.cull_mask) if _store.container else {}
	if not regional.is_empty():
		end = regional.position
	return {"position": end, "nearest": nearest, "regional": regional}


func play_contact(origin: Vector3, direction: Vector3) -> Dictionary:
	var ground := _terrain_hit(origin, direction, _camera.far)
	var end := ground if ground.is_finite() else origin + direction * _camera.far
	var mesh := _mesh_contact(origin, end)
	if not mesh.nearest.is_empty() or not mesh.regional.is_empty():
		return {"position": mesh.position, "surface": "mesh"}
	return {"position": ground, "surface": "terrain"}


func _pick(screen: Vector2) -> String:
	var start := _camera.project_position(screen, _camera.near)
	var contact := _mesh_contact(start, _camera.project_position(screen, _camera.far))
	var nearest: String = contact.nearest
	var regional: Dictionary = contact.regional
	var end: Vector3 = contact.position
	if regional.is_empty() and (nearest.is_empty() or _placements[nearest].locked):
		return ""
	if _terrain_hit(start, start.direction_to(end), start.distance_to(end), true).is_finite():
		return ""
	# Other obstacles can have single-sided collision triangles.
	var space := _camera.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(start, end, 0xffffffff, _excluded)
	if not space.intersect_ray(query).is_empty():
		return ""
	query.from = end
	query.to = start
	if not space.intersect_ray(query).is_empty():
		return ""
	if not regional.is_empty():
		nearest = _generated.remember(regional.record)
		_ensure_generated(nearest)
		if not _placements.has(nearest):
			return ""
	return nearest


func draw(canvas: Node2D, navigating := false) -> void:
	if not _brush_mode.is_empty() and not navigating and _brush_point.is_finite():
		_draw_brush(canvas)
	for id in _selection:
		var member := _placements[id]
		if member.root.is_visible_in_tree():
			_draw_bounds(canvas, member, id == _selected)
	var prop := _editable_selection()
	if not navigating and prop != null:
		_gizmo.draw(canvas, prop.root)


func _draw_bounds(canvas: Node2D, prop: Placement, active: bool) -> void:
	var box := prop.bounds()
	if not box.has_surface():
		return
	var lines := PackedVector2Array()
	for i in 8:
		for bit: int in [1, 2, 4]:
			if i & bit:
				continue
			var a := box.get_endpoint(i)
			var b := box.get_endpoint(i | bit)
			var da := -_camera.to_local(a).z - _camera.near
			var db := -_camera.to_local(b).z - _camera.near
			if da < 0.0 and db < 0.0:
				continue
			if da < 0.0:
				a = a.lerp(b, da / (da - db))
			elif db < 0.0:
				b = b.lerp(a, db / (db - da))
			lines.append(_camera.unproject_position(a))
			lines.append(_camera.unproject_position(b))
	if not lines.is_empty():
		canvas.draw_multiline(lines, Color("#292829"), 3.0, true)
		canvas.draw_multiline(lines, Color("#ffdb83") if active else Color("#81dcff"), 1.5, true)
