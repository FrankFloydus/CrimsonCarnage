extends SceneTree

const STAGING := "res://.godot/creation_kit"
const PLANT_MANIFEST := "res://vegetation/manifest.json"
const PLANT_FIELDS := ["family", "form", "appearance", "season", "card_budget", "height_scale", "receive_weather", "wind_enabled", "wind_height_weights"]
const MODEL_ENVIRONMENT := preload("model_preview_environment.gd")
const PUBLISHED_MODELS := preload("published_models.gd")
const STATIC_COLLISION := preload("static_collision.gd")
const MATERIAL_SLOTS := preload("model_material_slots.gd")
const AssetPublication := preload("res://addons/creation_kit_sync/publication.gd")
const SURFACE_CHANNELS := preload("surface_preview_channels.gd")
const PREVIEW_CAMERA := preload("preview_camera_navigation.gd")
const PREVIEW_FRAME_RATE := 40
const BACKGROUND_FRAME_RATE := 12
const WINDOWS_PUBLISH := "$ErrorActionPreference='Stop'; [System.IO.File]::Move($env:CK_GENERATOR_SOURCE, $env:CK_GENERATOR_DESTINATION)"

var _directory: String
var _kind: String
var _asset_path: String
var _asset_type: String
var _mesh_count := 0
var _collision_count := 0
var _collision_state: Dictionary
var _material_state: Dictionary
var _stack_cache := {}
var _mountain_options := {}
var _mountain_layers := {}
var _mountain_error := ""
var _brush: RefCounted
var _last_request := -1
var _catalog: Array[Dictionary] = []
var _presets: Dictionary
var _plant_auto_ground_contact: Dictionary
var _timer: Timer
var _stage: Node3D
var _environment := MODEL_ENVIRONMENT.new()
var _model: Node3D
var _model_visible := true
var _channel := "lit"
var _channel_model: Node3D
var _channel_meshes: Array[Dictionary] = []
var _collision_overlay: Node3D
var _show_collision := false
var _lighting_input_dirty := false
var _lighting_input_revision := 0
var _rendering := true
var _retired_material: Material
var _camera: Camera3D
var _navigation := PREVIEW_CAMERA.new()
var _floor: MeshInstance3D
var _center := Vector3.ZERO
var _extent := 1.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3 or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: generator_preview.gd -- <session directory> <mountain|vegetation|model> [published model]")
		quit(2)
		return
	_directory = args[0]
	_kind = args[1]
	match _kind:
		"plant":
			_catalog = _plant_catalog()
		"mountain":
			_presets = MountainGenerator.get_presets()
			_catalog = _mountain_catalog()
		"vegetation", "model":
			pass
		_:
			_write("ready.json", _failure("Unknown generator type."))
			quit(2)
			return
	if not _is_inspection() and _catalog.is_empty():
		_write("ready.json", _failure("No sources are available for this generator."))
		quit(1)
		return

	Engine.max_fps = PREVIEW_FRAME_RATE
	_sync_visibility()
	root.title = "Dread Creation Kit — Generator Preview"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.window_input.connect(_preview_input)
	root.focus_exited.connect(func():
		if _brush:
			_brush.cancel())
	if not _create_preview():
		_write("ready.json", _failure("Could not load the project's Dynamic Sky rig."))
		quit(1)
		return
	var startup := _environment.apply_startup(_directory)
	if not startup.ok:
		_write("ready.json", startup)
		quit(1)
		return
	var opening: Dictionary
	if _is_inspection() and args.size() == 3:
		opening = _inspect_asset(_kind, args[2], false)
	_timer = Timer.new()
	_timer.wait_time = 0.08
	_timer.timeout.connect(_read_request)
	root.add_child(_timer)
	_timer.start()
	var ready := {
		"ok": true,
		"catalog": _catalog,
		"model_root": PUBLISHED_MODELS.root(),
		"weather_presets": _environment.catalogue(),
		"renderer": RenderingServer.get_current_rendering_driver_name(),
		"rendering": RenderingServer.is_render_loop_enabled(),
		"window": str(DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)),
	}
	if _is_inspection():
		ready.merge(_preview_status())
		ready["collision_state"] = _collision_state
		ready["material_state"] = _material_state
		if not opening.is_empty() and not opening.ok:
			ready["asset_error"] = opening.error
	_write("ready.json", ready)


func _plant_catalog() -> Array[Dictionary]:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(PLANT_MANIFEST))
	var result: Array[Dictionary] = []
	if not raw is Dictionary or not raw.get("assets") is Array:
		return result
	var groups: Dictionary = {}
	for row: Variant in raw.assets:
		if not row is Dictionary:
			continue
		var id: String = row.get("preset", "")
		var relative_path: String = row.get("relativePath", "")
		var source := "res://vegetation/".path_join(relative_path).simplify_path()
		if id.is_empty() or relative_path.is_empty() or not ResourceLoader.exists(source, "PackedScene"):
			continue
		_plant_auto_ground_contact[source] = row.get("autoGroundContact", true)
		if not groups.has(id):
			groups[id] = {
				"id": id, "name": row.get("label", id.capitalize()), "kind": row.get("category", "plants"),
				"forms": [], "appearance": [], "defaults": {
					"family": id, "form": "", "appearance": "normal", "season": "summer", "seed": 2156,
					"card_budget": 45.0, "height_scale": 1.0, "spread_scale": 1.0,
					"wind_enabled": true, "receive_weather": true,
				},
			}
		var family: Dictionary = groups[id]
		var form: String = row.get("variant", "")
		var appearance := "snowy" if row.get("seasonFolder") == "snowy" or row.get("appearance") == "snowy" else "normal"
		if not form.is_empty():
			var existing: int = family.forms.find_custom(func(item: Dictionary) -> bool: return item.id == form)
			if existing < 0:
				family.forms.append({"id": form, "name": row.get("variantLabel", form.capitalize()), "appearance": appearance})
			elif appearance == "normal":
				family.forms[existing].appearance = appearance
		if not family.appearance.has(appearance):
			family.appearance.append(appearance)
	for id: String in groups:
		var entry: Dictionary = groups[id]
		if not entry.appearance.has("normal"):
			entry.defaults.appearance = "snowy"
		result.append(entry)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)
	return result


func _mountain_catalog() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var formation := RockFormation.new()
	for id: Variant in _presets:
		var preset: Dictionary = _presets[id]
		var defaults := preset.duplicate()
		var size: Vector3 = defaults.get("size", Vector3.ONE)
		defaults["size"] = [size.x, size.y, size.z]
		defaults["seed"] = 1
		defaults.erase("label")
		defaults.erase("is_rock")
		formation.set_preset(StringName(id))
		var ranges: Dictionary = {}
		for property: Dictionary in formation.get_property_list():
			if property.hint != PROPERTY_HINT_RANGE:
				continue
			var bounds := String(property.hint_string).split(",")
			if bounds.size() >= 3 and bounds[0].is_valid_float() and bounds[1].is_valid_float() and bounds[2].is_valid_float():
				ranges[property.name] = [bounds[0].to_float(), bounds[1].to_float(), bounds[2].to_float()]
		result.append({
			"id": str(id), "name": preset.get("label", str(id).capitalize()),
			"kind": "rock" if preset.get("is_rock", false) else "mountain", "defaults": defaults, "ranges": ranges,
		})
	formation.free()
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)
	return result


func _create_preview() -> bool:
	_stage = Node3D.new()
	root.add_child(_stage)

	_floor = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	var floor_material := StandardMaterial3D.new()
	floor_material.albedo_color = Color("#494843")
	floor_material.roughness = 1.0
	plane.material = floor_material
	_floor.mesh = plane
	_floor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stage.add_child(_floor)

	_camera = Camera3D.new()
	_camera.fov = 43.0
	_stage.add_child(_camera)
	_camera.make_current()
	_stage.add_child(_navigation)
	_navigation.attach(_camera, root)
	root.msaa_3d = Viewport.MSAA_2X
	_frame_camera()
	if not _environment.setup(_stage, _camera):
		return false
	return true


func _preview_status() -> Dictionary:
	var sun: Vector3 = _environment.sky.get_sun_direction()
	var lighting := _environment.lighting_snapshot()
	var snow := 0.0
	var velocity := Vector3.ZERO
	if lighting.lighting == "weather":
		var sample := _environment.sky.get_weather_snapshot_at(_center)
		snow = float(sample.conditions.get(&"snow", 0.0))
		velocity = _environment.sky.get_directional_wind_at(_center)
	var result := {
		"time_minutes": _environment.time_minutes(), "sun_direction": [sun.x, sun.y, sun.z],
		"wind": [velocity.x, velocity.y, velocity.z], "weather": _environment.weather_path(),
		"snow": snow,
		"model": str(_model.get_instance_id()) if is_instance_valid(_model) else "",
		"channel": _channel, "lighting": lighting,
		"rendering": RenderingServer.is_render_loop_enabled(),
		"asset_path": _asset_path, "asset_kind": _kind, "asset_type": _asset_type,
		"mesh_count": _mesh_count, "collision_count": _collision_count,
	}
	if _model is RockFormation:
		var coat: Variant = _model.get_instance_shader_parameter("dynamic_sky_weather")
		result["snow_coating"] = coat.y if coat is Vector4 else 0.0
	if _model is PlantFormation:
		var generated: Node3D = _model.get_generated_plant()
		if is_instance_valid(generated):
			for key: StringName in [&"wind_height_weights", &"wind_height_channels", &"wind_height_defaults"]:
				if generated.has_meta(key):
					result[key] = generated.get_meta(key)
	return result


func _sync_visibility() -> void:
	var path := _directory.path_join("viewport_visibility.json")
	if not FileAccess.file_exists(path):
		return
	var state: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not state is Dictionary or not state.get("rendering") is bool or state.rendering == _rendering:
		return
	_rendering = state.rendering
	RenderingServer.set_render_loop_enabled(_rendering)
	Engine.max_fps = PREVIEW_FRAME_RATE if _rendering else BACKGROUND_FRAME_RATE
	if not _rendering and _navigation.is_inside_tree():
		_environment.cancel_drag()
		_navigation.cancel_input()


func _read_request() -> void:
	_sync_visibility()
	if _lighting_input_dirty:
		_lighting_input_dirty = false
		_lighting_input_revision += 1
		var snapshot := _environment.lighting_snapshot()
		snapshot["revision"] = _lighting_input_revision
		_write("lighting_input.json", snapshot)
	var path := _directory.path_join("request.json")
	if not FileAccess.file_exists(path):
		return
	var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not request is Dictionary:
		return
	var id := int(request.get("id", -1))
	if id <= _last_request:
		return
	_last_request = id
	var pixels: Variant = request.get("size")
	if not Engine.is_embedded_in_editor() and pixels is Array and pixels.size() == 2:
		var next_size := Vector2i(clampi(int(pixels[0]), 64, 7680), clampi(int(pixels[1]), 64, 4320))
		if root.size != next_size:
			root.size = next_size
	var response: Dictionary
	match request.get("action", ""):
		"preview":
			var options: Variant = request.get("options", {})
			var channel: Variant = request.get("channel", _channel)
			if not channel is String or not SURFACE_CHANNELS.is_supported(channel):
				response = _failure("Unknown surface preview channel.")
			else:
				response = _environment.apply(request.environment) if request.get("environment") is Dictionary else {"ok": true}
				if response.ok and not _is_inspection():
					response = _generate(options, request.get("layers", {})) if options is Dictionary and request.get("layers", {}) is Dictionary else _failure("Invalid generator settings.")
				if response.ok:
					_set_channel(channel)
		"channel":
			var channel: Variant = request.get("channel")
			if not channel is String or not SURFACE_CHANNELS.is_supported(channel):
				response = _failure("Unknown surface preview channel.")
			else:
				_set_channel(channel)
				response = {"ok": true}
		"environment":
			response = _environment.apply(request.environment) if request.get("environment") is Dictionary else _failure("Invalid preview settings.")
		"asset":
			var kind: Variant = request.get("kind")
			var asset: Variant = request.get("path")
			if not _is_inspection() or not kind is String or not asset is String:
				response = _failure("Choose a published object to inspect.")
			else:
				response = _inspect_asset(kind, asset, bool(request.get("reload", false)))
		"brush":
			if _brush and request.get("brush") is Dictionary:
				_brush.configure(request.brush)
			response = {"ok":true}
		"stack_preview":
			response = _stack_preview(request)
		"material_draft":
			if not _is_inspection() or request.get("path") != _asset_path:
				response = _failure("Reload the model to preview its materials.")
			else:
				response = _inspect_asset(_kind, _asset_path, true, request.get("revision"), request.get("overrides"))
		"collision":
			if not _is_inspection() or not request.get("visible") is bool:
				response = _failure("Collision display is only available when inspecting a published object.")
			else:
				_show_collision = request.visible
				_update_collision_overlay()
				response = {"ok": true}
		"mountain_export", "save":
			if _kind == "mountain" and request.get("options", _mountain_options) != _mountain_options:
				response = _failure("Wait for the latest mountain preview before publishing.")
			elif not request.get("layers", {}) is Dictionary:
				response = _failure("Invalid mountain layers.")
			elif request.action == "mountain_export":
				response = _export_mountain(request.get("layers", {}))
			else:
				response = _save(str(request.get("path", "")), request.get("layers", _mountain_layers))
		"resize":
			response = {"ok": true}
		"reset_camera":
			_frame_camera()
			response = {"ok": true}
		"close":
			response = {"ok": true}
			_close_preview.call_deferred()
		_:
			response = _failure("Unknown generator action.")
	if response.ok and request.get("action") in ["preview", "environment", "channel", "asset", "collision", "material_draft"]:
		response.merge(_preview_status())
	if response.ok and request.get("action") == "asset":
		response["collision_state"] = _collision_state
	if response.ok and request.get("action") in ["asset", "material_draft"]:
		response["material_state"] = _material_state
	response["id"] = id
	_write("response.json", response)


func _generate(options: Dictionary, layers: Dictionary = {}) -> Dictionary:
	if _kind == "plant":
		var plant := _make_plant(options)
		return _install_model(plant.model, true) if plant.ok else plant
	_brush = null
	var changed := not is_instance_valid(_model) or options != _mountain_options
	var next: RockFormation
	_environment.prepare_model(null if changed else _model)
	if changed:
		var generated := _make_mountain(options)
		if not generated.ok:
			return generated
		next = generated.model
		_stack_cache.clear()
	else:
		next = _mountain_snapshot(_model, _mountain_base(_model))
		_stage.add_child(next)
	var applied := _mountain_apply(next, layers, true)
	if not applied.ok:
		next.free()
		return applied
	var installed := _install_model(next, changed)
	if installed.ok:
		_mountain_options = options.duplicate(true)
		_mountain_layers = layers.duplicate(true)
		_start_brush(applied, layers)
	return installed


# Keep the generator recipe and collision settings. Always bake from the raw
# mesh so changing a layer never unwraps the previous bake a second time.
func _mountain_snapshot(current: RockFormation, base: Material) -> RockFormation:
	var result := RockFormation.new()
	result.name = str(current.get_preset()).to_pascal_case()
	result.set_formation_settings(current.get_formation_settings())
	result.set_formation_material(base)
	result.set_texture_density(current.get_texture_density())
	result.set_snow_enabled(false)
	result.set_generate_collision(false)
	result.set_meta("preview_collision", current.get_meta("preview_collision", false))
	result.mesh = current.mesh.get_meta(MATERIAL_SLOTS.Stack.ORIGINAL, current.mesh)
	return result


func _mountain_base(current: RockFormation) -> Material:
	return MATERIAL_SLOTS.Stack.source(current.get_formation_material())


func _mountain_entry(formation: RockFormation) -> Dictionary:
	return {"model":formation, "asset":PackedScene.new(), "generated":true,
			"path":"res://models/environment/mountains/" + str(formation.get_preset()).validate_filename() + ".tscn",
			"revision":str(formation.get_formation_settings()).sha256_text()}


func _mountain_apply(formation: RockFormation, layers: Dictionary, preview: bool) -> Dictionary:
	if layers.is_empty():
		return {"ok":true}
	var error := MATERIAL_SLOTS.Stack.validate(layers.get("stack"))
	if not error.is_empty():
		return _failure(error)
	if layers.stack.layers.is_empty():
		return {"ok":true}
	var entry := _mountain_entry(formation)
	var request := layers.duplicate(true)
	request.slot = ".:0"
	request.revision = entry.revision
	return MATERIAL_SLOTS.apply_stack(entry, request, preview, _stack_cache)


func _export_mountain(layers: Dictionary) -> Dictionary:
	if _kind != "mountain" or not is_instance_valid(_model):
		return _failure("Generate a mountain before exporting.")
	var entry := _mountain_entry(_model)
	return MATERIAL_SLOTS._export_maps(entry, {"slot":".:0", "revision":entry.revision, "stack":layers.get("stack")})


func _install_model(next: Node3D, reframe: bool) -> Dictionary:
	var meshes := next.find_children("*", "MeshInstance3D", true, false)
	if next is MeshInstance3D:
		meshes.push_front(next)
	var bounds := AABB()
	var count := 0
	for node: MeshInstance3D in meshes:
		if node.mesh == null or node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		var current := node.global_transform * node.get_aabb()
		if current.has_surface():
			bounds = bounds.merge(current) if count > 0 else current
			count += 1
	if count == 0:
		next.free()
		return _failure("The native generator produced no visible geometry.")
	_release_model()
	_model = next
	_model_visible = _model.visible
	_mesh_count = count
	_collision_count = _collision_shapes().size()
	_center = bounds.get_center()
	_extent = maxf(bounds.size.length(), 0.1)
	_floor.position = Vector3(_center.x, minf(bounds.position.y, 0.0) - _extent * 0.012, _center.z)
	_floor.scale = Vector3(_extent * 4.0, 1.0, _extent * 4.0)
	_environment.set_shadow_range(_extent * 4.0)
	_apply_channel()
	_update_collision_overlay()
	if reframe:
		_frame_camera()
	return {"ok": true, "message": tr("Preview updated")}


func _is_inspection() -> bool:
	return _kind in ["vegetation", "model"]


func _stack_preview(request: Dictionary) -> Dictionary:
	if not _is_inspection() or request.get("path") != _asset_path:
		return _failure("Reload the inspected model to preview layers.")
	_brush = null
	if request.get("slot", "").is_empty():
		var restored := _inspect_asset(_kind, _asset_path, true)
		if restored.ok and SURFACE_CHANNELS.is_supported(request.get("channel","lit")):
			_set_channel(request.get("channel","lit"))
		return restored
	var entry := MATERIAL_SLOTS.open(_asset_path)
	if not entry.ok:
		return entry
	var result := MATERIAL_SLOTS.apply_stack(entry, request, true, _stack_cache)
	if not result.ok:
		entry.model.free()
		return result
	_channel = "lit"
	_environment.prepare_model(_model)
	_stage.add_child(entry.model)
	var installed := _install_model(entry.model, false)
	if installed.ok:
		_start_brush(result, request)
	return installed


func _start_brush(result: Dictionary, request: Dictionary) -> void:
	if result.has("node") and result.baked.has("paint_surface") and request.get("brush", {}).get("tool", "off") in ["paint", "erase", "smooth"] \
			and int(request.get("layer", -1)) >= 0 and int(request.layer) < request.stack.layers.size():
		_brush = preload("mesh_layer_brush.gd").new()
		_brush.setup(result.node, result.surface, _camera, request, result.baked, result.compiled)


func _inspect_asset(kind: String, path: String, reload: bool, revision: Variant = null, overrides: Variant = null) -> Dictionary:
	var vegetation_root := PUBLISHED_MODELS.root().path_join("vegetation") + "/"
	var type := PUBLISHED_MODELS.entry_type(path)
	if kind not in ["vegetation", "model"] or type.is_empty() or (kind == "vegetation" and not path.begins_with(vegetation_root)):
		return _failure("Choose a supported object from this project's published model folder.")
	if is_instance_valid(_model) and not reload and _asset_path == path and _kind == kind:
		return {"ok": true}
	_brush = null
	_stack_cache.clear()
	var result := MATERIAL_SLOTS.open(path)
	if not result.ok:
		return result
	var materials := MATERIAL_SLOTS._summary(result) if overrides == null else MATERIAL_SLOTS.apply_draft(result, revision, overrides)
	var model: Node3D = result.model
	if not materials.ok:
		model.free()
		return materials
	var previous_path := _asset_path
	_environment.prepare_model(_model if previous_path == path else null)
	_stage.add_child(model)
	_camera.make_current()
	var installed := _install_model(model, not reload or previous_path != path)
	if installed.ok:
		_kind = kind
		_asset_path = path
		_asset_type = type
		_material_state = materials
		if overrides != null:
			return installed
		if kind == "model":
			_collision_state = STATIC_COLLISION.new(Callable()).read(path)
		else:
			_collision_state = {"ok": true, "editable": false, "reason": "Vegetation collision is authored with the published model."}
	return installed


func _collision_shapes() -> Array[Node]:
	if not is_instance_valid(_model):
		return []
	return _model.find_children("*", "CollisionShape3D", true, false).filter(func(node: Node) -> bool:
		return (node as CollisionShape3D).shape != null)


func _update_collision_overlay() -> void:
	if not _show_collision:
		if is_instance_valid(_collision_overlay):
			_collision_overlay.hide()
		return
	if is_instance_valid(_collision_overlay):
		_collision_overlay.show()
		return
	_collision_overlay = Node3D.new()
	_stage.add_child(_collision_overlay)
	var enabled := StandardMaterial3D.new()
	enabled.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	enabled.no_depth_test = true
	enabled.albedo_color = Color("#58f6e2")
	for source: CollisionShape3D in _collision_shapes():
		if source.disabled:
			continue
		var native_mesh := source.shape.get_debug_mesh()
		if native_mesh == null or native_mesh.get_surface_count() == 0:
			continue
		var mesh := native_mesh
		if native_mesh.get_surface_count() > 1:
			# The native first surface contains the collider edges. Leave its optional solid fill out of this overlay.
			mesh = ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, native_mesh.surface_get_arrays(0))
		var lines := MeshInstance3D.new()
		lines.mesh = mesh
		lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lines.material_override = enabled
		_collision_overlay.add_child(lines)
		lines.global_transform = source.global_transform


func _release_model() -> void:
	if is_instance_valid(_collision_overlay):
		_collision_overlay.free()
		_collision_overlay = null
	if is_instance_valid(_channel_model):
		_channel_model.free()
		_channel_model = null
		_channel_meshes.clear()
	if not is_instance_valid(_model):
		return
	if _model is RockFormation and DisplayServer.get_name() != "headless":
		# The renderer still holds dependencies for the last submitted frame.
		_retired_material = _model.get_effective_material()
	_model.free()
	_model = null


func _set_channel(channel: String) -> void:
	if _channel == channel:
		return
	_channel = channel
	_apply_channel()


func _apply_channel() -> void:
	if not is_instance_valid(_model) or DisplayServer.get_name() == "headless":
		return
	if _channel == "lit":
		_model.visible = _model_visible
		if is_instance_valid(_channel_model):
			_channel_model.hide()
		return
	if not is_instance_valid(_channel_model):
		_build_channel_model()
	var materials := {}
	for binding: Dictionary in _channel_meshes:
		var view: MeshInstance3D = binding.view
		var source: MeshInstance3D = binding.source
		for surface in source.mesh.get_surface_count():
			var original: Material = source.get_effective_material() if source is RockFormation else source.get_active_material(surface)
			if not materials.has(original):
				materials[original] = SURFACE_CHANNELS.diagnostic(original, _channel)
			view.set_surface_override_material(surface, materials[original])
	_model.hide()
	_channel_model.visible = _model_visible


func _build_channel_model() -> void:
	_channel_model = Node3D.new()
	_stage.add_child(_channel_model)
	var meshes := _model.find_children("*", "MeshInstance3D", true, false)
	if _model is MeshInstance3D:
		meshes.push_front(_model)
	for source: MeshInstance3D in meshes:
		if source.mesh == null or not source.is_visible_in_tree() or source.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		var view := MeshInstance3D.new()
		view.mesh = source.mesh
		view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_channel_model.add_child(view)
		view.global_transform = source.global_transform
		_channel_meshes.append({"source": source, "view": view})


func _close_preview() -> void:
	_timer.stop()
	_navigation.cancel_input()
	_release_model()
	_environment.cleanup()
	await process_frame
	quit()


func _make_plant(options: Dictionary) -> Dictionary:
	var family := str(options.get("family", _catalog[0].id))
	var index := _catalog.find_custom(func(item: Dictionary) -> bool: return item.id == family)
	if index < 0:
		return _failure("Unknown plant family.")
	var entry: Dictionary = _catalog[index]
	var plant := PlantFormation.new()
	plant.name = family.to_pascal_case()
	plant.plant_type = PlantFormation.PLANT_LIBRARY
	plant.seed = clampi(int(options.get("seed", 2156)), 1, 2147483647)
	plant.set("family", family)
	if not options.has("appearance"):
		var appearance: String = entry.defaults.appearance
		var form: String = options.get("form", "")
		for variant: Dictionary in entry.forms:
			if variant.id == form:
				appearance = variant.appearance
				break
		plant.set("appearance", appearance)
	for field: String in PLANT_FIELDS:
		if field != "family" and options.has(field) and (field != "wind_height_weights" or _can_author_wind(plant)):
			plant.set(field, options[field])
	plant.set("spread", options.get("spread_scale", options.get("spread", 1.0)))
	_stage.add_child(plant)
	if not is_instance_valid(plant.get_generated_plant()):
		var error := plant.get_generation_error()
		plant.free()
		return _failure(error if not error.is_empty() else "The plant could not be generated.")
	return {"ok": true, "model": plant}


func _can_author_wind(plant: PlantFormation) -> bool:
	return plant.get_property_list().any(func(property: Dictionary) -> bool: return property.name == &"wind_height_weights")


func _make_mountain(options: Dictionary) -> Dictionary:
	var id := str(options.get("preset", _catalog[0].id))
	if not _presets.has(id):
		return _failure("Unknown mountain preset.")
	var settings: Dictionary = _presets[id].duplicate()
	for field: Variant in settings:
		if options.has(field) and (options[field] is int or options[field] is float):
			settings[field] = options[field]
	settings["preset"] = id
	settings["seed"] = clampi(int(options.get("seed", 1)), 1, 2147483647)
	var dimensions: Variant = options.get("size")
	if dimensions is Array and dimensions.size() == 3:
		var size := Vector3(float(dimensions[0]), float(dimensions[1]), float(dimensions[2]))
		if not size.is_finite() or minf(size.x, minf(size.y, size.z)) <= 0.0:
			return _failure("Mountain dimensions must be finite and positive.")
		settings["size"] = size
	var mountain := RockFormation.new()
	mountain.name = id.to_pascal_case()
	mountain.set_formation_settings(settings)
	mountain.set_texture_density(float(options.get("texture_density", 0.0)))
	# Native stock presets contain an authored SnowProjection. The renderer
	# flag alone cannot remove that resource from a separately opened material.
	mountain.set_snow_enabled(false)
	# Collision is authored on the saved scene. The preview only needs its visual mesh.
	mountain.set_meta("preview_collision", bool(options.get("generate_collision", false)))
	mountain.set_generate_collision(false)
	_stage.add_child(mountain)
	if not mountain.mesh or not mountain.get_formation_material():
		mountain.free()
		return _failure("Could not generate the mountain surface.")
	var base := _copy_generated_material(mountain.get_formation_material(), "Standard")
	if base is WeatherMaterial3D:
		base.authored_snow_projection = null
	base.resource_name = id.capitalize() + " Bedrock"
	mountain.set_formation_material(base)
	mountain.mesh.surface_set_material(0, null)
	return {"ok": true, "model": mountain}


func _frame_camera() -> void:
	const YAW := 0.64
	const PITCH := 0.32
	var outward := Vector3(sin(YAW) * cos(PITCH), sin(PITCH), cos(YAW) * cos(PITCH))
	var width_factor := clampf(float(root.size.x) / maxf(float(root.size.y), 1.0), 0.1, 1.0)
	_camera.set_perspective(_camera.fov, maxf(_extent * 0.004, 0.005), maxf(_extent * 30.0, 25.0))
	_camera.look_at_from_position(_center + outward * _extent * 1.58 / width_factor, _center)
	_navigation.adopt_view(_center, _extent)


func _preview_input(event: InputEvent) -> void:
	if PREVIEW_CAMERA.forward_project_save(event, _write):
		root.set_input_as_handled()
		return
	if _brush and _brush.input(event, _write):
		root.set_input_as_handled()
		return
	if _environment.handle_input(event, _navigation.is_navigating()):
		root.set_input_as_handled()
		if event is InputEventMouseMotion:
			_lighting_input_dirty = true
		return
	_navigation.handle_input(event)


func _save(path: String, layers: Dictionary = {}) -> Dictionary:
	if _is_inspection():
		return _failure("Asset inspection does not write assets.")
	if not is_instance_valid(_model):
		return _failure("Generate a preview before saving.")
	var extension := path.get_extension().to_lower()
	var valid_extension := extension == "tscn" or (_kind == "plant" and extension == "tres") or (_kind == "mountain" and extension == "res")
	if not _safe_project_path(path) or not valid_extension:
		return _failure("Choose a project scene, a plant .tres foliage type, or a mountain .res mesh.")
	if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		return _failure("A file already exists at that path.")

	var files := DirAccess.open("res://")
	if files.is_link(".godot") or files.is_link(".godot/creation_kit"):
		return _failure("The project staging directory is unavailable.")
	var result := DirAccess.make_dir_recursive_absolute(STAGING)
	if result != OK:
		return _failure("The project staging directory is unavailable.")
	var temporary := STAGING.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + "." + extension)
	var materials: Array[String] = []
	var shown := _model.visible
	_model.visible = _model_visible
	if _model is PlantFormation:
		result = _save_plant(temporary, path, materials)
	else:
		result = _save_mountain(temporary, path, materials, layers)
	_model.visible = shown
	if result == OK:
		result = _publish(temporary, path)
	if FileAccess.file_exists(temporary):
		DirAccess.remove_absolute(temporary)
	if result != OK:
		for material_path: String in materials:
			DirAccess.remove_absolute(material_path)
		if _kind == "mountain" and not _mountain_error.is_empty():
			return _failure(_mountain_error)
		return _failure("Could not save %s: %s." % [path.get_file(), error_string(result)])
	materials.append(path)
	var textures := materials.filter(func(item): return item.ends_with(".png"))
	if not textures.is_empty():
		AssetPublication.notify_assets(PackedStringArray(textures), true)
	AssetPublication.notify_assets(PackedStringArray(materials.filter(func(item): return not item.ends_with(".png"))))
	return {"ok": true, "message": tr("Saved %s") % path, "path": path}


func _save_plant(path: String, destination: String, published: Array[String]) -> Error:
	var plant := (_model as PlantFormation).get_generated_plant()
	if not is_instance_valid(plant):
		return ERR_UNCONFIGURED
	# Work on a snapshot. The live preview and other assets keep their resources.
	var snapshot := PackedScene.new()
	var result := snapshot.pack(plant)
	if result != OK:
		return result
	var model := snapshot.instantiate() as Node3D
	var folder := "res://materials/vegetation"
	result = DirAccess.make_dir_recursive_absolute(folder)
	if result == OK:
		result = _externalize_plant_materials(model, folder, destination, published)
	var scene := PackedScene.new()
	if result == OK:
		result = scene.pack(model)
	model.free()
	if result != OK:
		return result
	scene.resource_name = plant.name
	if path.get_extension() == "tscn":
		return ResourceSaver.save(scene, path)
	var foliage := FoliageType.new()
	foliage.resource_name = plant.name
	foliage.tags = plant.get_meta("flora_tags", PackedStringArray())
	foliage.auto_ground_contact = _plant_auto_ground_contact.get(plant.get_meta("flora_source", ""), true)
	foliage.source = scene
	return ResourceSaver.save(foliage, path)


func _externalize_plant_materials(model: Node3D, folder: String, destination: String, published: Array[String]) -> Error:
	var replacements := {}
	var prefix := destination.get_file().get_basename().to_snake_case() + "_" + destination.sha256_text().left(8)
	var fallback := StandardMaterial3D.new()
	for node: MeshInstance3D in MATERIAL_SLOTS._mesh_nodes(model):
		if not node.mesh:
			continue
		var mesh := node.mesh.duplicate() as Mesh
		for surface in mesh.get_surface_count():
			var source := node.get_active_material(surface)
			if not source:
				source = fallback
			if not replacements.has(source):
				var resource := source
				if source.is_built_in():
					resource = _copy_generated_material(source, "Foliage")
					if resource.resource_name.is_empty():
						resource.resource_name = "%s %d" % [model.name, replacements.size() + 1]
					var path := folder.path_join("%s_%02d.tres" % [prefix, replacements.size() + 1])
					if not _safe_project_path(path) or FileAccess.file_exists(path):
						return ERR_ALREADY_EXISTS
					var status := _publish_material(resource, path, published)
					if status != OK:
						return status
				replacements[source] = resource
			mesh.surface_set_material(surface, replacements[source])
			node.set_surface_override_material(surface, null)
		node.mesh = mesh
		node.material_override = null
	return OK


static func _copy_generated_material(source: Material, kind: String) -> Material:
	if source is BaseMaterial3D and ClassDB.class_exists(&"DreadMaterial3D") and not source.is_class(&"DreadMaterial3D"):
		var material := ClassDB.instantiate(&"DreadMaterial3D") as Material
		for property: Dictionary in source.get_property_list():
			var name: StringName = property.name
			if (property.usage & PROPERTY_USAGE_STORAGE) != 0 and not name in [&"resource_path", &"script"]:
				material.set(name, source.get(name))
		material.set_meta(&"dread_material_type", kind)
		return material
	var material := source.duplicate() as Material
	material.set_meta(&"dread_material_type", "Custom Shader" if source is ShaderMaterial else kind)
	return material

func _publish_material(resource: Material, path: String, published: Array[String]) -> Error:
	var stage := STAGING.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + ".tres")
	var status := ResourceSaver.save(resource, stage)
	if status == OK:
		status = _publish(stage, path)
	if FileAccess.file_exists(stage):
		DirAccess.remove_absolute(stage)
	if status == OK:
		published.append(path)
		resource.take_over_path(path)
	return status


func _save_mountain(path: String, destination: String, published: Array[String], layers: Dictionary = {}) -> Error:
	_mountain_error = ""
	var current := _model as RockFormation
	var mesh_only := path.get_extension().to_lower() == "res"
	var source := _copy_generated_material(_mountain_base(current), "Standard")
	if mesh_only and source is BaseMaterial3D and current.get_effective_material() is BaseMaterial3D:
		source.uv1_scale = current.get_effective_material().uv1_scale
	var folder := "res://materials/environment"
	var status := DirAccess.make_dir_recursive_absolute(folder)
	if status != OK:
		return status
	var stem := destination.get_file().get_basename().to_snake_case()
	var material_path := folder.path_join("%s_%s.tres" % [stem, destination.sha256_text().left(8)])
	if FileAccess.file_exists(material_path):
		material_path = folder.path_join("%s_%s.tres" % [stem, Crypto.new().generate_random_bytes(6).hex_encode()])
	source.resource_name = stem.capitalize() + " Bedrock"
	var formation := _mountain_snapshot(current, source)
	var applied := _mountain_apply(formation, layers, false)
	if not applied.ok:
		_mountain_error = applied.error
		formation.free()
		return ERR_INVALID_DATA
	status = _publish_material(source, material_path, published)
	if status != OK:
		formation.free()
		return status
	if applied.has("compiled"):
		# The generator publishes new assets only. Never replace an existing dependency.
		var outputs := MATERIAL_SLOTS._stage_layer_assets(destination, ".:0", layers.stack, applied)
		if not outputs.ok:
			_mountain_error = outputs.error
			formation.free()
			return ERR_CANT_CREATE
		for change: Dictionary in outputs.changes:
			status = _publish(change.stage, change.path)
			if status != OK:
				break
			published.append(change.path)
		MATERIAL_SLOTS._discard_layer_assets(outputs, false)
		if status != OK:
			formation.free()
			return status
		applied.compiled.take_over_path(outputs.material_path)
	if mesh_only:
		var mesh := formation.mesh.duplicate() as ArrayMesh
		mesh.surface_set_material(0, formation.get_formation_material())
		if formation.has_meta(MATERIAL_SLOTS.MESH_STACK):
			mesh.set_meta(MATERIAL_SLOTS.MESH_STACK, formation.get_meta(MATERIAL_SLOTS.MESH_STACK))
		status = ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
	else:
		formation.set_generate_collision(bool(current.get_meta("preview_collision", false)))
		formation.remove_meta("preview_collision")
		var scene := PackedScene.new()
		status = scene.pack(formation)
		if status == OK:
			status = ResourceSaver.save(scene, path)
	formation.free()
	if status != OK:
		return status
	# Staging is intentionally outside the public asset catalogue.
	var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var reopened := MATERIAL_SLOTS.instance_of(asset)
	if not reopened:
		return ERR_FILE_CORRUPT
	var rows := MATERIAL_SLOTS.rows({"asset":asset, "model":reopened, "path":destination})
	reopened.free()
	# Compare the serialized recipe, including paint coordinates at JSON precision.
	var expected: Dictionary = JSON.parse_string(JSON.stringify(layers.get("stack", {})))
	if expected.get("layers", []).is_empty():
		expected = {}
	if rows.size() != 1 or rows[0].material_path != material_path or rows[0].get("mesh_stack", rows[0].stack) != expected:
		_mountain_error = "The generated surface or layers did not survive a fresh load."
		return ERR_FILE_CORRUPT
	return OK


func _safe_project_path(path: String) -> bool:
	if not path.begins_with("res://") or path.simplify_path() != path or path.contains(String.chr(92)):
		return false
	var components := path.trim_prefix("res://").split("/")
	var files := DirAccess.open("res://")
	var relative := ""
	for component: String in components:
		if component.is_empty() or component.begins_with(".") or component.ends_with(".") or component.ends_with(" ") or component.validate_filename() != component:
			return false
		relative = relative.path_join(component)
		if files.is_link(relative):
			return false
	return DirAccess.dir_exists_absolute(path.get_base_dir())


func _publish(temporary: String, destination: String) -> Error:
	if not _safe_project_path(destination) or FileAccess.file_exists(destination):
		return ERR_ALREADY_EXISTS
	if OS.get_name() == "Windows":
		# File.Move refuses an existing destination, including a concurrent editor save.
		OS.set_environment("CK_GENERATOR_SOURCE", ProjectSettings.globalize_path(temporary))
		OS.set_environment("CK_GENERATOR_DESTINATION", ProjectSettings.globalize_path(destination))
		if OS.execute("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", WINDOWS_PUBLISH]) != 0:
			return ERR_CANT_CREATE
		return OK
	return DirAccess.rename_absolute(temporary, destination)


func _failure(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}


func _write(name: String, payload: Dictionary) -> void:
	var path := _directory.path_join(name)
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		printerr("Could not write ", path)
		return
	file.store_string(JSON.stringify(payload))
	file.close()
	if DirAccess.rename_absolute(temporary, path) != OK:
		printerr("Could not publish ", path)
	elif name == "stack_paint.json":
		# Qt polls a tiny revision file instead of parsing a whole stroke history each tick.
		_write("stroke_ready.json", {"sequence":payload.sequence})
