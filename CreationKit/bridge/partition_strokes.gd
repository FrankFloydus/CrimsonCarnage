extends RefCounted

# A stroke owns one native history entry per touched region. Keep these groups
# in render-window order, alongside the existing object/terrain history.
const Catalog := preload("terrain_catalog.gd")

var _level: Node3D
var _revision: String
var _progress: Callable
var _selected: Terrain
var _areas: Dictionary[Terrain, Rect2] = {}
var _sessions: Array[Terrain] = []
var _active: Array[Terrain] = []
var _groups: Array[Array] = []
var _cursor := 0
var _fault := ""
var _anchor := {}


func _init(level: Node3D, selected: Terrain, revision: String, progress: Callable) -> void:
	_level = level
	_selected = selected
	_revision = revision
	_progress = progress
	_sessions.append(selected)
	for world in Catalog._partitions(level):
		var terrain := Catalog._terrain(world)
		if terrain != null:
			var corner := terrain.global_position
			_areas[terrain] = Rect2(Vector2(corner.x, corner.z), Vector2(world.world_size))


func close_neighbors(keep: Terrain) -> void:
	for region in _sessions:
		if region != _selected and region != keep:
			region.disconnect("sculpt_bake_progress", _progress)
			region.call("sculpt_command", "close")


func has_session(region: Terrain) -> bool:
	return region in _sessions


func terrain_at(hit: Vector3) -> Terrain:
	var at := Vector2(hit.x, hit.z)
	for region in _sessions:
		if _areas[region].has_point(at):
			return region
	return _selected


func selection_points(limit: int) -> PackedVector3Array:
	var result := PackedVector3Array()
	for region in _sessions:
		var points: PackedVector3Array = region.call("sculpt_selection_points", maxi(1, limit / _sessions.size()))
		result.append_array(points)
	return result


func contact(origin: Vector3, direction: Vector3, radius: float) -> Variant:
	var nearest := INF
	var best: Variant = null
	var fallback: Variant = null
	for region in _sessions:
		var hit: Variant = region.call("sculpt_hit", origin, direction, radius)
		if not hit is Vector3:
			continue
		if not _areas[region].has_point(Vector2(hit.x, hit.z)):
			if region == _selected:
				fallback = hit
			continue
		var distance := origin.distance_squared_to(hit)
		if distance < nearest:
			best = hit
			nearest = distance
	return fallback if best == null else best


# Match Terrain::get_landscape_component_brush_rectangle. The brush still
# passes its original radius to the native operation for stroke strength.
static func component_bounds(terrain: Terrain, hit: Vector3, tool: String, settings: Dictionary) -> Rect2:
	if int(settings.get("shape", 0)) != 3 or tool in ["ramp", "ridge", "erase"]:
		return Rect2()
	var world := terrain.get_parent() as StreamingWorld
	var offset := world.global_basis * world.get_origin_offset()
	var local := terrain.to_local(hit + offset)
	var step := float(terrain.cell_size)
	var size := clampi(int(settings.get("component_size", 1)), 1, 64)
	var first := (Vector2(local.x, local.z) / step - Vector2.ONE * ((size - 1) * 0.5)).floor() * step
	var corner := terrain.to_global(Vector3(first.x, 0, first.y)) - offset
	return Rect2(Vector2(corner.x, corner.z), Vector2.ONE * (size * step))


func sample(origin: Vector3, direction: Vector3, radius: float, strength: float, inverse: bool,
		delta: float, begin: bool, target: String, falloff: float, opacity: float,
		tool: String, settings: Dictionary) -> bool:
	if begin:
		_fault = ""
		_anchor.clear()
	if not _fault.is_empty():
		return false
	var hit: Variant = contact(origin, direction, radius)
	if not hit is Vector3:
		return false
	var point := Vector2(hit.x, hit.z)
	var options := settings.duplicate()
	options["partition_hit"] = hit
	if tool == "flatten" and target.is_empty() and not options.has("target_height"):
		if begin:
			_anchor["target_height"] = hit.y
		options.merge(_anchor)
	var touched := false
	var bounds := component_bounds(_selected, hit, tool, settings)
	for region in _areas:
		var box := _areas[region]
		if bounds.has_area():
			if not bounds.intersects(box):
				continue
		elif point.distance_squared_to(point.clamp(box.position, box.end)) > radius * radius:
			continue
		if region not in _sessions:
			var opened: Dictionary = region.call("open_sculpt_session", _level, _revision)
			if not opened.ok:
				_fault = opened.error
				break
			region.connect("sculpt_bake_progress", _progress)
			_sessions.append(region)
		# Material keys are local to a partition. Never paint a different
		# material across the seam just because both targets use the same key.
		var local_target := target
		if region != _selected and target not in ["", "base", "@base"] and not target.begins_with("@generated:"):
			var material := _selected.get_paint_target_material(target)
			if region.get_paint_target_material(target) != material:
				var path := material.resource_path if material else ""
				if tool == "paint" and not path.is_empty() and (
						_selected.call("kit_generated_targets").has(path) or region.call("kit_generated_targets").has(path)):
					local_target = "@generated:" + path
				else:
					_fault = "Match the material on both terrain partitions before painting across this edge."
					break
		var start := region not in _active
		var accepted: bool
		if target.is_empty():
			accepted = region.call("sculpt_sample", origin, direction, radius, strength, inverse,
					delta, start, falloff, StringName(tool), options)
		else:
			accepted = region.call("paint_sample", origin, direction, radius, strength, inverse,
					delta, start, StringName(local_target), falloff, opacity, StringName(tool), options)
		if accepted:
			touched = true
			if start:
				_active.append(region)
		elif start:
			_fault = "A neighboring partition could not apply this brush. The stroke was cancelled."
			break
	if not _fault.is_empty():
		for region in _active:
			region.call("sculpt_command", "cancel")
		_active.clear()
		return false
	return touched


func failure() -> String:
	return _fault


func edit(request: Dictionary) -> Dictionary:
	var before: Dictionary = _selected.call("sculpt_command", "status")
	var result: Dictionary = _selected.call("kit_terrain_edit", request)
	if result.get("history_cursor", 0) > before.history_cursor:
		_groups.resize(_cursor)
		_groups.append([_selected])
		_cursor += 1
	var state := command("status")
	state["ok"] = result.ok
	state["error"] = result.error
	return state


func command(action: String) -> Dictionary:
	var error := ""
	var result := {}
	if action == "save":
		result = _selected.call("sculpt_command", "save_group")
		if result.ok:
			_revision = result.get("scene_revision", _revision)
		error = result.get("error", "")
	elif action in ["undo", "redo"]:
		var undo := action == "undo"
		var index := _cursor - 1 if undo else _cursor
		if index < 0 or index >= _groups.size():
			error = "No terrain stroke is available."
		else:
			var done: Array[Terrain] = []
			for region: Terrain in _groups[index]:
				result = region.call("sculpt_command", action)
				if not result.ok:
					error = result.error
					for prior in done:
						prior.call("sculpt_command", "redo" if undo else "undo")
					break
				done.append(region)
			if error.is_empty():
				_cursor += -1 if undo else 1
	elif action in ["end", "cancel", "clear_selection", "discard"]:
		var changed: Array[Terrain] = []
		var targets := _active if action in ["end", "cancel"] else _sessions
		for region in targets:
			var before: Dictionary = region.call("sculpt_command", "status")
			result = region.call("sculpt_command", action)
			if not result.ok:
				error = result.error
			elif result.history_cursor > before.history_cursor:
				changed.append(region)
		_active.clear()
		if action == "discard":
			_groups.clear()
			_cursor = 0
		elif not changed.is_empty():
			_groups.resize(_cursor)
			_groups.append(changed)
			_cursor += 1
		if action == "end" and not _fault.is_empty():
			error = _fault
	var state: Dictionary = _selected.call("sculpt_command", "status")
	state["dirty_cells"] = 0
	state["sample_ms"] = 0.0
	for region in _sessions:
		var other: Dictionary = region.call("sculpt_command", "status")
		for flag in ["dirty", "active", "has_selection"]:
			state[flag] = state.get(flag, false) or other.get(flag, false)
		state.dirty_cells += other.dirty_cells
		state.sample_ms += other.sample_ms
	if action == "save":
		state["bake_ms"] = result.get("bake_ms", 0.0)
		state["baked_cells"] = result.get("baked_cells", 0)
	state.merge({"ok": error.is_empty(), "error": error, "history_cursor": _cursor,
			"can_undo": _cursor > 0, "can_redo": _cursor < _groups.size()}, true)
	return state
