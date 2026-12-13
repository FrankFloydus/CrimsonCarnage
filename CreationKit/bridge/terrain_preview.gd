extends RefCounted

const Radial := preload("landscape_radial.gd")
const BrushOverlay := preload("brush_overlay.gd")
const TAB_TAP_MSEC := 250

const Catalog := preload("terrain_catalog.gd")
const PartitionStrokes := preload("partition_strokes.gd")
const MaterialStore := preload("material_store.gd")
const AutoMaterialStore := preload("auto_material_store.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const HEIGHT_TOOLS := ["raise", "lower", "smooth", "flatten", "ramp", "erosion", "hydro_erosion",
		"noise", "visibility", "ridge", "erase", "region_selection"]
const PAINT_TOOLS := ["paint", "smooth", "flatten", "noise", "visibility", "region_selection"]

signal status_changed(state: Dictionary)
signal landscape_changed(state: Dictionary)
signal redraw_requested
signal scene_published(previous: String, revision: String)
signal open_regions

var _level: Node3D
var _scene_revision: String
var _camera: Camera3D
var _terrain: Terrain
var _partitions: PartitionStrokes
var _cell: Vector2i
var _original: Material
var _preview_target := &""
var _session := false
var _enabled := false
var _dragging := false
var _stroke_paint := false
var _no_target_chosen := false
const GENERATED := "@generated:"
const RESTORE := "@restore"
var _paint_target := ""
var _sampled_neighbors: Dictionary[String, Material] = {}
var _height_tool := "raise"
var _paint_tool := "paint"
var _height_settings := {}
var _paint_settings := {}
var _paint_latched := false
var _tab_down := false
var _tab_used := false
var _tab_start := 0
var _adjust_button := MOUSE_BUTTON_NONE
var _radius_start := 0.0
var _radius_drag := 0.0
var _radial: Radial
var _overlay := BrushOverlay.new()
var _shift_down := false
var _palette := {}
var _profiles: Array[Dictionary] = []
var _auto_draft_path := ""
var _auto_draft: TerrainAutoMaterial
var _layers := {}
var _materials: Dictionary[String, Material] = {}
var _material_titles: Dictionary[String, String] = {}
var _targets: Array[Dictionary] = []
var _height_profiles := {"ridge": {"rise": 5.0}}
var _paint_profiles := {}
var _selection := false
var _path := PackedVector3Array()
var _radius := 8.0
var _strength := 0.3
var _falloff := 0.5
var _opacity := 1.0
var _show_radius := true
var _last_tick := 0
var _cursor := Vector2.INF


func _init(level: Node3D, revision: String, camera: Camera3D) -> void:
	_level = level
	_scene_revision = revision
	_camera = camera
	_profiles = AutoMaterialStore.catalog()


func select(world: StreamingWorld, cell: Vector2i) -> Dictionary:
	var terrain := Catalog._terrain(world)
	if terrain == null:
		return _failure("This partition has no terrain.")
	var global_cell := cell + Vector2i(world.get_meta(&"cell_offset", Vector2i.ZERO))
	var switching := _session and terrain != _terrain
	if switching:
		var state: Dictionary = _partitions.command("status") if _partitions else _terrain.call("sculpt_command", "status")
		if state.get("dirty", true) or state.get("active", false):
			return _failure("Finish the stroke and save or discard terrain before changing partitions.")
		var already_open := _partitions != null and _partitions.has_session(terrain)
		if _enabled and not already_open:
			var opened: Dictionary = terrain.call("open_sculpt_session", _level, _scene_revision)
			if not opened.ok:
				return opened
		if _partitions:
			_partitions.close_neighbors(terrain if _enabled else null)
			_partitions = null
		var closed: Dictionary = _terrain.call("sculpt_command", "close")
		if not closed.ok:
			return closed
		_terrain.disconnect("sculpt_bake_progress", _bake_progress)
		_session = _enabled
		_selection = false
		if _session:
			if not already_open:
				terrain.connect("sculpt_bake_progress", _bake_progress)
			_track_partitions(terrain)
	cancel_stroke()
	if terrain != _terrain or global_cell != _cell:
		restore_material()
	_terrain = terrain
	_sampled_neighbors.clear()
	_cell = global_cell
	_cache_landscape()
	_sync_overlay()
	_overlay.reset()
	if switching:
		if _session:
			_command("status")
		else:
			status_changed.emit({"ok": true, "dirty": false, "active": false, "enabled": false,
					"history_cursor": 0})
	return {"ok": true, "reset_history": switching}


func prepare_session() -> Dictionary:
	if _session:
		return {"ok": true}
	var opened: Dictionary = _terrain.call("open_sculpt_session", _level, _scene_revision)
	if opened.ok:
		_session = true
		_terrain.connect("sculpt_bake_progress", _bake_progress)
		_track_partitions(_terrain)
		_cache_landscape()
		_sync_overlay()
	return opened


func _track_partitions(terrain: Terrain) -> void:
	if _level.has_meta(&"worldspace_name") and Catalog._partitions(_level).size() > 1:
		_partitions = PartitionStrokes.new(_level, terrain, _scene_revision, _bake_progress)


# The renderer owns the rule table. A draft never enters a palette, a scene
# resource or the sculpt undo stack, even when the terrain is saved separately.
func preview_auto_material(request: Dictionary, terrains: Array[Terrain]) -> Dictionary:
	var path := str(request.get("path", ""))
	var mode := str(request.get("mode", ""))
	if mode not in ["draft", "saved", "restore"] or not AutoMaterialStore.is_record_path(path):
		return _failure("Choose a saved Automatic Material.")
	var draft: TerrainAutoMaterial
	if mode != "restore":
		var revision := str(request.get("revision", ""))
		if revision.is_empty() or not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != revision:
			return _failure("Automatic Material changed on disk. Reopen its form.")
		if mode == "draft":
			var data: Variant = request.get("data")
			if not data is Dictionary:
				return _failure("Invalid Automatic Material settings.")
			draft = TerrainAutoMaterial.new()
			var error := AutoMaterialStore.apply_data(draft, data, null, _auto_draft)
			if not error.is_empty():
				return _failure(error)
		else:
			# Load separately so fields omitted from the file (reset defaults,
			# cleared slots) also replace their previous cached values. Keep
			# ClimateRegions and partition references pointing to the same object.
			var saved := ResourceLoader.load(path, AutoMaterialStore.TYPE_NAME, ResourceLoader.CACHE_MODE_IGNORE) as TerrainAutoMaterial
			var shared := ResourceLoader.load(path, AutoMaterialStore.TYPE_NAME) as TerrainAutoMaterial
			if not AutoMaterialStore.valid_profile(saved) or not shared or FileAccess.get_sha256(path) != revision \
					or shared.copy_from_resource(saved) != OK:
				return _failure("Cannot refresh the saved Automatic Material.")
	if draft and not _auto_draft_path.is_empty() and _auto_draft_path != path:
		for terrain in terrains:
			terrain.call("preview_auto_material", _auto_draft_path, null)
	var applied := false
	for terrain in terrains:
		if terrain.call("preview_auto_material", path, draft):
			applied = true
	if draft:
		_auto_draft_path = path
		_auto_draft = draft
	elif path == _auto_draft_path:
		_auto_draft_path = ""
		_auto_draft = null
	if mode == "saved":
		_profiles = AutoMaterialStore.catalog()
		if _terrain:
			_refresh_targets()
	return {"ok": true, "applied": applied, "mode": mode, "path": path}


func restore_material() -> Dictionary:
	if _original != null:
		_terrain.set_paint_target_material(_preview_target, _original)
		_preview_target = &""
		_original = null
	return {"ok": true}


func preview_material(request: Dictionary) -> Dictionary:
	if _terrain == null:
		return _failure("Open a terrain cell before previewing a material.")
	var context: Variant = request.get("context")
	var path := str(request.get("path", ""))
	var level := _level.scene_file_path
	if not context is Dictionary or context.get("level") != level or context.get("path") != path \
			or context.get("world") != str(_level.get_path_to(_terrain.get_parent())) \
			or context.get("terrain") != str(_level.get_path_to(_terrain)) \
			or context.get("x") != _cell.x or context.get("z") != _cell.y:
		return _failure("The active cell does not match the selected material use.")
	var key := StringName(str(context.get("target", "")))
	if key == &"base" and Catalog.effective_profile(_level, _terrain) != null:
		return _failure("Edit this base through World > Automatic Materials.")
	var original := _original if key == _preview_target else _terrain.get_paint_target_material(key)
	if not original is BaseMaterial3D or path.is_empty() or original.resource_path != path:
		return _failure("This target has no matching editable terrain material.")
	var revision := str(request.get("revision", ""))
	if revision.is_empty() or not MaterialStore._material_path(path) or FileAccess.get_sha256(path) != revision:
		return _failure("Material changed on disk. Reopen it before previewing.")
	var source := Catalog.revision(level, _terrain)
	if source.is_empty() or context.get("revision") != source or FileAccess.get_sha256(level) != _scene_revision:
		return _failure("Terrain changed on disk. Refresh Cell View and reopen the layer.")
	# A commit updates the shared reference. Closing the form after Save must
	# never bring the older revision back, including on other uses of the asset.
	if request.get("saved", false):
		var saved := ResourceLoader.load(path, "Material", ResourceLoader.CACHE_MODE_REPLACE) as BaseMaterial3D
		if saved == null or FileAccess.get_sha256(path) != revision:
			return _failure("Could not reload the saved terrain material.")
		restore_material()
		_terrain.set_paint_target_material(key, saved)
		_cache_landscape()
		_sync_overlay()
		redraw_requested.emit()
		return {"ok": true, "target": key, "saved": true}
	if request.get("fields") == []:
		restore_material()
		return {"ok": true, "target": key, "original": true}
	var draft := MaterialStore.preview_draft(original, request.get("fields"))
	if not draft.ok:
		return draft
	if key != _preview_target:
		restore_material()
	_preview_target = key
	_original = original
	_terrain.set_paint_target_material(key, draft.material)
	return {"ok": true, "target": key, "saved": false}


func is_enabled() -> bool:
	return _enabled


func is_dragging() -> bool:
	return _dragging


func _active_paint() -> bool:
	return _stroke_paint if _dragging else _paint_latched != _tab_down


func _collect_materials(palette: Dictionary) -> Dictionary[String, Material]:
	var materials: Dictionary[String, Material] = {}
	if _terrain == null:
		return materials
	var profile := Catalog.effective_profile(_level, _terrain)
	# The palette refers to persistent assignments, even during a live material preview.
	var keys := PackedStringArray()
	if palette.has("targets"):
		for row: Dictionary in palette.targets:
			keys.append(row.key)
	else:
		keys = _terrain.get_visible_paint_target_keys()
	for key: String in keys:
		if key in _terrain.deleted_paint_target_keys:
			continue
		var material := _original if key == _preview_target else _terrain.get_paint_target_material(key)
		if key == "base" and profile != null and profile.base_material != null:
			material = profile.base_material
		if material != null:
			materials[key] = material
	var assigned := {}
	for key in materials:
		if key != "base":
			assigned[materials[key].resource_path] = true
	var generated: Dictionary = _terrain.call("kit_generated_targets") if _terrain.has_method("kit_generated_targets") else {}
	generated.merge(_sampled_neighbors)
	for path: String in generated:
		if not assigned.has(path) and generated[path] is Material:
			materials[GENERATED + path] = generated[path]
	if materials.has("base"):
		materials[RESTORE] = materials.base
	return materials


func _target_for_path(path: String) -> String:
	if not path.is_empty():
		for key in _materials:
			if key not in ["base", RESTORE] and (key == GENERATED + path or _materials[key].resource_path == path):
				return key
	return ""


func refresh_generated_targets() -> void:
	if _terrain != null and not _dragging:
		_sampled_neighbors.clear()
		_refresh_targets()


# Resolve texture paths only when assignments can change. Dragging, drawing,
# wheel input and Tab all use these existing material/texture references.
func _cache_landscape() -> void:
	_palette = _terrain.call("kit_palette_status") if _terrain.has_method("kit_palette_status") else {}
	if not _palette.is_empty():
		_palette["profiles"] = _profiles
	_layers = _terrain.call("kit_layers_status") if _terrain.has_method("kit_layers_status") else {}
	_overlay.set_layers(_layers)
	var previous := _materials.get(_paint_target) as Material
	var previous_path := _paint_target.trim_prefix(GENERATED) if _paint_target.begins_with(GENERATED) else (
			previous.resource_path if previous and _paint_target not in ["base", RESTORE] else "")
	_materials = _collect_materials(_palette)
	# Auto-assignment and Undo switch between a generated row and a palette row.
	if not _materials.has(_paint_target):
		_paint_target = _target_for_path(previous_path)
	_material_titles.clear()
	_targets = []
	if not _materials.has(_paint_target):
		_paint_target = ""
		if not _no_target_chosen:
			for key in _materials:
				if key not in ["base", RESTORE]:
					_paint_target = key
					break
	for key in _materials:
		if key == RESTORE:
			_material_titles[key] = "Restore"
			_targets.append({"key": key, "name": "Restore", "texture": "", "material": ""})
			continue
		var material := _materials[key]
		var title := material.resource_name.strip_edges()
		if title.is_empty():
			var path := material.resource_path
			title = path.get_file().get_basename().capitalize() if not path.is_empty() else key.capitalize()
		var texture := ""
		if material is BaseMaterial3D:
			var source: Variant = MaterialStore._texture_value(material.albedo_texture)
			if source is String and not source.is_empty() and FileAccess.file_exists(source):
				texture = ProjectSettings.globalize_path(source)
		_material_titles[key] = "Base · " + title if key == "base" else title
		_targets.append({"key": key, "name": title, "texture": texture,
				"material": key.trim_prefix(GENERATED) if key.begins_with(GENERATED) else material.resource_path})


func landscape_state() -> Dictionary:
	return {"partition": _terrain.storage_path if _terrain != null else "", "palette": _palette, "layers": _layers,
			"targets": _targets, "target": _paint_target, "radius": _radius, "falloff": _falloff,
			"strength": _strength, "paint_latched": _paint_latched,
			"paint_active": _active_paint(), "paint_temporary": _tab_down,
			"height_tool": _height_tool, "paint_tool": _paint_tool,
			"height_settings": _height_settings, "paint_settings": _paint_settings}


func sculpt(request: Dictionary) -> Dictionary:
	if _terrain == null or not _terrain.has_method("open_sculpt_session"):
		return _failure("Choose an authored terrain cell and the Dread editor build with Sculpt support.")
	var action := str(request.get("command", ""))
	if action in ["palette", "layers"]:
		if _original != null:
			return _failure("Save or close the material draft before changing terrain layers.")
		if _dragging or _radial != null:
			return _failure("Finish the current operation before editing layers.")
		if action == "palette" and request.get("op") == "profile":
			var path: Variant = request.get("profile")
			if not path is String or (not path.is_empty() and AutoMaterialStore.load_profile(path) == null):
				return _failure("Choose a saved automatic material profile or inherit the world default.")
			_profiles = AutoMaterialStore.catalog()
		var opened := prepare_session()
		if not opened.ok:
			return opened
		var edit := request.duplicate()
		# The transport uses id for request sequencing.
		edit["id"] = request.get("layer_id", -1)
		var state: Dictionary = _partitions.edit(edit) if _partitions else _terrain.call("kit_terrain_edit", edit)
		if state.get("ok", false):
			_refresh_targets()
		state["enabled"] = _enabled
		status_changed.emit(state)
		redraw_requested.emit()
		return state
	if action == "brush":
		var radius := float(request.get("radius", _radius))
		var strength := float(request.get("strength", _strength))
		var falloff := float(request.get("falloff", _falloff))
		var opacity := float(request.get("opacity", _opacity))
		var target := str(request.get("target", _paint_target))
		var height_tool := str(request.get("height_tool", _height_tool))
		var paint_tool := str(request.get("paint_tool", _paint_tool))
		if height_tool not in HEIGHT_TOOLS or paint_tool not in PAINT_TOOLS:
			return _failure("Choose a supported height and paint tool.")
		if not request.get("height_settings", {}) is Dictionary or not request.get("paint_settings", {}) is Dictionary:
			return _failure("Invalid landscape tool settings.")
		if not is_finite(radius) or radius < 0.1 or radius > 128.0:
			return _failure("Choose a radius from 0.1 to 128 m.")
		for value in [strength, falloff, opacity]:
			if not is_finite(value) or value < 0.0 or value > 1.0:
				return _failure("Choose strength, falloff and opacity from 0 to 1.")
		if not target.is_empty() and not _materials.has(target):
			return _failure("Choose a material assigned to this terrain.")
		if not _terrain.has_method("paint_sample") or not _terrain.has_method("pick_paint_target"):
			return _failure("Choose the Dread editor build with Landscape painting support.")
		if not _session:
			var opened := prepare_session()
			if not opened.ok:
				return opened
		if is_dragging() and (height_tool != _height_tool or paint_tool != _paint_tool or target != _paint_target):
			cancel_stroke()
		if target.begins_with("@") and paint_tool != "paint":
			paint_tool = "paint"
			request = request.duplicate()
			request["paint_settings"] = _paint_profiles.get("paint", {})
		_height_tool = height_tool
		_paint_tool = paint_tool
		_height_settings = request.get("height_settings", _height_profiles.get(height_tool, {})).duplicate()
		_paint_settings = request.get("paint_settings", _paint_profiles.get(paint_tool, {})).duplicate()
		_height_profiles[height_tool] = _height_settings
		_paint_profiles[paint_tool] = _paint_settings
		_paint_latched = bool(request.get("paint_latched", _paint_latched))
		_radius = radius
		_strength = strength
		_falloff = falloff
		_opacity = opacity
		_show_radius = bool(request.get("show_radius", _show_radius))
		_paint_target = target
		if request.has("target"):
			_no_target_chosen = target.is_empty()
		_enabled = bool(request.get("enabled", true))
		if not _enabled:
			cancel_stroke()
		else:
			_sync_overlay()
		redraw_requested.emit()
		action = "status"
	if not _session or action not in ["undo", "redo", "save", "discard", "status", "cancel", "clear_selection"]:
		return _failure("Enable Sculpt before using terrain commands.")
	if action in ["save", "undo", "redo", "discard"] and _original != null:
		return _failure("Save or close the material draft before changing terrain history or baking.")
	if action in ["discard", "cancel", "clear_selection"]:
		cancel_stroke()
	return _command(action)


func set_overlay_mode(mode: String) -> void:
	_overlay.set_mode(mode)
	redraw_requested.emit()


func attach_overlay(canvas: Node2D) -> void:
	_overlay.attach(canvas)


func tick_overlay(navigating: bool) -> void:
	if _overlay.tick(navigating) and _enabled:
		redraw_requested.emit()
	_overlay.display(_enabled and not _radial and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, _cursor)


func _sync_overlay() -> void:
	var paint := _active_paint()
	_overlay.sync(paint, _paint_tool if paint else _height_tool, _shift_down,
			_radius, _strength, _falloff, _materials.get(_paint_target), _material_titles.get(_paint_target, ""))


func _announce_brush() -> void:
	_sync_overlay()
	landscape_changed.emit(landscape_state())


func _refresh_targets() -> void:
	_cache_landscape()
	_announce_brush()


func _command(action: String) -> Dictionary:
	var state: Dictionary = _partitions.command(action) if _partitions else _terrain.call("sculpt_command", action)
	if action == "save" and state.get("ok", false) and not state.get("dirty", true):
		var previous := _scene_revision
		_scene_revision = state.get("scene_revision", _scene_revision)
		if previous != _scene_revision:
			scene_published.emit(previous, _scene_revision)
		Publication.notify_saved(_level.scene_file_path)
		_cache_landscape()
		_sync_overlay()
	if state.get("ok", false) and (action in ["undo", "redo", "discard"] or (
			action == "end" and _stroke_paint and _paint_target.begins_with(GENERATED))):
		_refresh_targets()
	_selection = bool(state.get("has_selection", _selection))
	state["enabled"] = _enabled
	status_changed.emit(state)
	redraw_requested.emit()
	return state


func _bake_progress(completed: int, total: int) -> void:
	status_changed.emit({"baking": true, "completed": completed, "total": total})


func _finish_stroke(action: String) -> void:
	if _dragging:
		_dragging = false
		_command(action)
		_sync_overlay()
	_path.clear()


func cancel_stroke() -> void:
	var was_temporary := _tab_down
	_tab_down = false
	_radial = null
	_adjust_button = MOUSE_BUTTON_NONE
	_cursor = Vector2.INF
	_shift_down = false
	_finish_stroke("cancel")
	_sync_overlay()
	_overlay.reset()
	if was_temporary:
		landscape_changed.emit(landscape_state())
	redraw_requested.emit()


func handle_input(event: InputEvent) -> bool:
	if not _enabled:
		return false
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		if _dragging or _cursor.is_finite() or _tab_down or _radial:
			cancel_stroke()
		return false
	if event is InputEventKey:
		return _brush_key(event)
	if not event is InputEventMouse:
		return false
	_cursor = event.position
	if _shift_down != event.shift_pressed:
		_shift_down = event.shift_pressed
		_sync_overlay()
	redraw_requested.emit()
	if _radial:
		if event is InputEventMouseMotion:
			_radial.point_at(_cursor)
		elif event is InputEventMouseButton and event.pressed:
			if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				_radial.cycle(1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1, _cursor)
			elif event.button_index == MOUSE_BUTTON_RIGHT:
				_radial = null
				return false
		return true
	if event is InputEventMouseButton:
		return _mouse_button(event)
	if event is InputEventMouseMotion:
		if _adjust_button != MOUSE_BUTTON_NONE:
			_adjust_drag(event)
			return true
		if _dragging:
			if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
				_sample(event, _stroke_paint, false)
			else:
				cancel_stroke()
			return true
	return false


func _mouse_button(event: InputEventMouseButton) -> bool:
	var index := event.button_index
	if _tab_down and event.pressed:
		_tab_used = true
	if index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		if not event.alt_pressed and not event.meta_pressed and (event.shift_pressed or event.ctrl_pressed):
			if event.pressed:
				var ticks := maxi(1, roundi(event.factor)) * (1 if index == MOUSE_BUTTON_WHEEL_UP else -1)
				_adjust("strength" if event.ctrl_pressed else "radius", ticks, true)
			return true
		return _dragging or _adjust_button != MOUSE_BUTTON_NONE
	if _adjust_button != MOUSE_BUTTON_NONE:
		if index == _adjust_button and not event.pressed:
			_adjust_button = MOUSE_BUTTON_NONE
		return true
	if index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_finish_stroke("end")
			if event.ctrl_pressed and event.alt_pressed and not event.shift_pressed:
				_adjust_button = index
				return true
			if event.ctrl_pressed and not event.alt_pressed:
				_pick_target()
				return true
		return false
	if index != MOUSE_BUTTON_LEFT:
		return _dragging
	if not event.pressed:
		_finish_stroke("end")
		return true
	if _dragging or event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
		return true
	if event.ctrl_pressed and event.shift_pressed and not event.alt_pressed and not event.meta_pressed:
		_adjust_button = index
		_radius_start = _radius
		_radius_drag = 0.0
		return true
	_stroke_paint = _active_paint()
	if _stroke_paint and _paint_target.is_empty():
		# Never fall through to height sculpting with an unassigned material.
		return true
	if _stroke_paint and _paint_target.begins_with(GENERATED) and _original != null:
		_report_brush_error("Finish the live material preview before painting a new generated target.")
		return true
	_dragging = _sample(event, _stroke_paint, true)
	if not _dragging and not _partitions:
		var settings := _paint_settings if _stroke_paint else _height_settings
		var mask := str(settings.get("texture", ""))
		if not mask.is_empty() and not FileAccess.file_exists(mask) and not ResourceLoader.exists(mask):
			_report_brush_error("Choose a readable brush mask or clear the path for the built-in mask.")
		elif _terrain.has_method("kit_layers_status"):
			var stack: Dictionary = _terrain.call("kit_layers_status")
			for row: Dictionary in stack.layers:
				if row.id == stack.active and (row.locked or not row.visible or row.blend == 2):
					_report_brush_error("Select a visible, unlocked edit layer to use the brush.")
	return true


func _report_brush_error(message: String) -> void:
	var state: Dictionary = _terrain.call("sculpt_command", "status")
	state.merge({"ok": false, "error": message, "enabled": _enabled}, true)
	status_changed.emit(state)


func _adjust_drag(event: InputEventMouseMotion) -> void:
	if _adjust_button == MOUSE_BUTTON_LEFT:
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_adjust_button = MOUSE_BUTTON_NONE
			return
		_radius_drag = clampf(_radius_drag + event.relative.x, -1100.0, 1100.0)
		var radius := snappedf(clampf(_radius_start * pow(2.0, _radius_drag / 100.0), 0.1, 128.0), 0.01)
		if not is_equal_approx(radius, _radius):
			_radius = radius
			_announce_brush()
	elif not event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		_adjust_button = MOUSE_BUTTON_NONE
	elif not event.relative.is_zero_approx():
		if absf(event.relative.x) >= absf(event.relative.y):
			_adjust("radius", 1 if event.relative.x > 0 else -1)
		else:
			_adjust("falloff", 1 if event.relative.y < 0 else -1)


func _adjust(setting: String, ticks: int, wheel := false) -> void:
	var previous := Vector3(_radius, _falloff, _strength)
	match setting:
		"radius":
			_radius = snappedf(clampf(_radius + ticks * maxf(0.01, _radius * 0.05), 0.1, 128.0), 0.01)
		"falloff":
			_falloff = clampf(_falloff + ticks * 0.05, 0.0, 1.0)
		"strength":
			_strength = clampf(_strength + ticks * (0.1 if wheel else 0.05), 0.0, 1.0)
	if previous == Vector3(_radius, _falloff, _strength):
		return
	_announce_brush()
	redraw_requested.emit()


func _brush_key(event: InputEventKey) -> bool:
	var key := event.keycode if event.keycode != KEY_NONE else event.physical_keycode
	if key == KEY_SHIFT and _shift_down != event.pressed:
		_shift_down = event.pressed
		_sync_overlay()
		redraw_requested.emit()
	if key == KEY_ESCAPE and event.pressed:
		cancel_stroke()
		return true
	if key == KEY_V:
		if not event.pressed and _radial:
			var choice := _radial.choice()
			_radial = null
			_choose(choice)
			redraw_requested.emit()
			return true
		if event.alt_pressed or event.meta_pressed or event.ctrl_pressed:
			return false
		if event.pressed and not event.echo and not _radial and not _dragging and _adjust_button == MOUSE_BUTTON_NONE and not _tab_down:
			var viewport := _camera.get_viewport()
			var point := _cursor if _cursor.is_finite() else viewport.get_mouse_position()
			_overlay.reset()
			_radial = Radial.new(point, viewport.get_visible_rect(), _materials, HEIGHT_TOOLS,
					PAINT_TOOLS + ["biomes"], _paint_target, _height_tool, _paint_tool)
			redraw_requested.emit()
		return true
	if _radial:
		return key == KEY_TAB
	if key == KEY_TAB:
		if event.pressed and (event.alt_pressed or event.meta_pressed or event.ctrl_pressed):
			return false
		if not event.echo:
			_tab(event.pressed)
		return true
	if not event.pressed or event.alt_pressed or event.meta_pressed:
		return false
	if key not in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT]:
		key = event.physical_keycode
	if key not in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT]:
		return false
	if _tab_down:
		_tab_used = true
	var setting := "falloff" if event.shift_pressed else ("strength" if event.ctrl_pressed else "radius")
	_adjust(setting, 1 if key == KEY_BRACKETRIGHT else -1)
	return true


func _tab(pressed: bool) -> void:
	if pressed:
		if _tab_down or _dragging or _adjust_button != MOUSE_BUTTON_NONE:
			return
		_tab_start = Time.get_ticks_msec()
		_tab_used = false
		_tab_down = true
	elif _tab_down:
		# A stroke belongs to the tool that saw mouse-down. Releasing Tab
		# first ends that stroke once; the remaining mouse-up is harmless.
		_tab_down = false
		_finish_stroke("end")
		if not _tab_used and Time.get_ticks_msec() - _tab_start <= TAB_TAP_MSEC:
			_paint_latched = not _paint_latched
	else:
		return
	_announce_brush()
	redraw_requested.emit()


func _choose(choice: Dictionary) -> void:
	if choice.is_empty():
		return
	match choice.kind:
		"Sculpt":
			_height_tool = choice.key
			_height_settings = _height_profiles.get(_height_tool, {})
			_paint_latched = false
		"Paint":
			if choice.key == "biomes":
				open_regions.emit()
				return
			if _paint_target.begins_with("@") and choice.key != "paint":
				_paint_target = "base" if _materials.has("base") else ""
			_paint_tool = choice.key
			_paint_settings = _paint_profiles.get(_paint_tool, {})
			_paint_latched = true
		"Material":
			if not _materials.has(choice.key):
				return
			_paint_target = choice.key
			if _paint_target.begins_with("@"):
				_paint_tool = "paint"
				_paint_settings = _paint_profiles.get("paint", {})
			_no_target_chosen = false
			_paint_latched = true
	_announce_brush()


func _pick_target() -> void:
	var origin := _camera.project_ray_origin(_cursor)
	var direction := _camera.project_ray_normal(_cursor)
	var region := _terrain
	if _partitions:
		var hit: Variant = _partitions.contact(origin, direction, _radius)
		if hit is Vector3:
			region = _partitions.terrain_at(hit)
	var key := str(region.call("pick_paint_target", origin, direction, _radius))
	if key.is_empty():
		return
	if key.begins_with(GENERATED):
		var path := key.trim_prefix(GENERATED)
		if region != _terrain:
			var generated: Dictionary = region.call("kit_generated_targets")
			if generated.get(path) is Material:
				_sampled_neighbors[path] = generated[path]
		_cache_landscape()
		key = _target_for_path(path)
	elif region != _terrain and key != "base":
		var other := region.get_paint_target_material(key)
		if other == null:
			return
		key = _target_for_path(other.resource_path)
	if _materials.has(key):
		_paint_target = key
		_no_target_chosen = false
		_paint_tool = "paint"
		_paint_settings = _paint_profiles.get("paint", {})
		_paint_latched = not _tab_down
		_announce_brush()


func _native_target() -> String:
	if _paint_target == RESTORE:
		return "base"
	if _paint_target == "base" and _paint_tool == "paint":
		return "@base"
	return _paint_target


func _sample(event: InputEventMouse, paint: bool, begin: bool) -> bool:
	var now := Time.get_ticks_usec()
	var delta := 0.0 if begin else (now - _last_tick) * 0.000001
	_last_tick = now
	var origin := _camera.project_ray_origin(_cursor)
	var direction := _camera.project_ray_normal(_cursor)
	if _partitions:
		var success := _partitions.sample(origin, direction, _radius, _strength, event.shift_pressed, delta, begin,
				_native_target() if paint else "", _falloff, _opacity,
				_paint_tool if paint else _height_tool, _paint_settings if paint else _height_settings)
		if not success and not _partitions.failure().is_empty():
			var state := _partitions.command("status")
			state.merge({"ok": false, "error": _partitions.failure(), "enabled": _enabled}, true)
			status_changed.emit(state)
		if success and not paint and _height_tool in ["ramp", "ridge"]:
			_path_point(_partitions.contact(origin, direction, _radius), begin)
		return success
	if paint:
		return _terrain.call("paint_sample", origin, direction, _radius, _strength,
				event.shift_pressed, delta, begin, StringName(_native_target()), _falloff, _opacity,
				StringName(_paint_tool), _paint_settings)
	var accepted: bool = _terrain.call("sculpt_sample", origin, direction, _radius, _strength,
			event.shift_pressed, delta, begin, _falloff, StringName(_height_tool), _height_settings)
	if accepted and _height_tool in ["ramp", "ridge"]:
		_path_point(_terrain.call("sculpt_hit", origin, direction, _radius), begin)
	return accepted


func _path_point(hit: Variant, begin: bool) -> void:
	if not hit is Vector3:
		return
	if begin:
		_path.clear()
	if _height_tool == "ramp" and _path.size() > 1:
		_path[1] = hit
	else:
		_path.append(hit)


func draw_brush(canvas: Node2D) -> void:
	if not _enabled or Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		return
	if _radial:
		_radial.draw(canvas)
		return
	if _selection:
		var points: PackedVector3Array = _partitions.selection_points(2048) if _partitions else _terrain.call("sculpt_selection_points", 2048)
		# Submit all selection markers together, including during camera moves.
		var markers := PackedVector2Array()
		for point in points:
			if not _camera.is_position_behind(point):
				var center := _camera.unproject_position(point)
				markers.append(center - Vector2(1.5, 0.0))
				markers.append(center + Vector2(1.5, 0.0))
		if not markers.is_empty():
			canvas.draw_multiline(markers, Color("#63e2dfb0"), 3.0)
	if _path.size() > 1:
		var line := PackedVector2Array()
		for position in _path:
			if not _camera.is_position_behind(position):
				line.append(_camera.unproject_position(position))
		if line.size() > 1:
			canvas.draw_polyline(line, _overlay.tint, 2.0, true)
	if _overlay.navigating:
		return
	if _show_radius and _cursor.is_finite():
		_draw_radius(canvas)


func _draw_radius(canvas: Node2D) -> void:
	var origin := _camera.project_ray_origin(_cursor)
	var direction := _camera.project_ray_normal(_cursor)
	var hit: Variant = _partitions.contact(origin, direction, _radius) if _partitions else _terrain.call("sculpt_hit", origin, direction, _radius)
	if not hit is Vector3:
		return
	var world := _terrain.get_parent() as StreamingWorld
	var offset := world.global_basis * world.get_origin_offset()
	var center := _terrain.to_local(hit + offset)
	var color := _overlay.tint
	var bounds := PartitionStrokes.component_bounds(_terrain, hit, _paint_tool if _active_paint() else _height_tool,
			_paint_settings if _active_paint() else _height_settings)
	if bounds.has_area():
		_draw_ring(canvas, center, offset, _radius, color, 1.5, bounds)
		return
	_draw_ring(canvas, center, offset, _radius, color, 1.5)
	if _falloff > 0.0 and _falloff < 1.0:
		_draw_ring(canvas, center, offset, _radius * (1.0 - _falloff), Color(color, 0.7), 1.0)


func _draw_ring(canvas: Node2D, center: Vector3, offset: Vector3, radius: float,
		color: Color, width: float, bounds := Rect2()) -> void:
	var ring := PackedVector2Array()
	for i in 49:
		var projected: Vector3
		if bounds.has_area():
			var edge := (i / 12) % 4
			var point := bounds.get_support(Vector2.from_angle((edge - 1.5) * PI * 0.5))
			var next := bounds.get_support(Vector2.from_angle((edge - 0.5) * PI * 0.5))
			var at := point.lerp(next, (i % 12) / 12.0)
			projected = Vector3(at.x, _terrain.to_global(center).y - offset.y, at.y) + offset
		else:
			var point := Vector2(center.x, center.z) + Vector2.from_angle(i * TAU / 48.0) * radius
			projected = _terrain.to_global(Vector3(point.x, center.y, point.y))
		var region := _partitions.terrain_at(projected) if _partitions else _terrain
		var local := region.to_local(projected)
		var sample := region.sample_foliage_ground(Vector2(local.x, local.z))
		var position := region.to_global(sample.get("position", local)) - offset
		if _camera.is_position_behind(position):
			return
		ring.append(_camera.unproject_position(position))
	canvas.draw_polyline(ring, Color("#292829"), width + 1.5, true)
	canvas.draw_polyline(ring, color, width, true)


func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
