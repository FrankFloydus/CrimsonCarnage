extends SceneTree

const MATERIAL_STORE := preload("material_store.gd")
const SURFACE_CHANNELS := preload("surface_preview_channels.gd")
const MODEL_ENVIRONMENT := preload("model_preview_environment.gd")
const PREVIEW_CAMERA := preload("preview_camera_navigation.gd")
const PUBLISHED_MODELS := preload("published_models.gd")
const DEFAULT_YAW := 0.48
const DEFAULT_PITCH := 0.26
const THUMBNAIL_EDGE := 320

var _directory: String
var _thumbnail_only := false
var _last_request := -1
var _timer: Timer
var _stage: Node3D
var _camera: Camera3D
var _navigation: PREVIEW_CAMERA
var _model: Node3D
var _surfaces: Array[GeometryInstance3D] = []
var _linked_slots: Dictionary = {}
var _primitive_meshes: Dictionary
var _shape := ""
var _model_path := ""
var _base: Material
var _base_key: Array[String] = []
var _material: Material
var _display_material: Material
var _channel := "lit"
var _environment := MODEL_ENVIRONMENT.new()
var _lighting_input_dirty := false
var _lighting_revision := 0
var _draft: Dictionary = {}
var _generated_map := ""
var _deposit_override := -1
var _deposit_amount := 0.0
var _bounds: AABB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args.size() > 2 or (args.size() == 2 and args[1] != "thumbnails") or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: material_preview.gd -- <session directory> [thumbnails]")
		quit(2)
		return
	_directory = args[0]
	_thumbnail_only = args.size() == 2
	Engine.max_fps = 12 if _thumbnail_only else 40
	if not _thumbnail_only:
		root.title = "Dread Creation Kit — Material Preview"
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		root.msaa_3d = Viewport.MSAA_2X
		root.window_input.connect(_preview_input)
		if not _create_stage():
			_write("ready.json", _failure("Godot could not prepare the Dynamic Sky preview environment."))
			quit(1)
			return
		var starting := _environment.apply_startup(_directory)
		if not starting.ok:
			_write("ready.json", starting)
			quit(1)
			return
	_timer = Timer.new()
	_timer.wait_time = 0.065
	_timer.timeout.connect(_read_request)
	root.add_child(_timer)
	_timer.start()
	_write("ready.json", {
		"ok": true,
		"window": str(DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)),
		"renderer": RenderingServer.get_current_rendering_driver_name(),
		"weather_presets": _environment.catalogue(),
	})


func _create_stage() -> bool:
	_stage = Node3D.new()
	root.add_child(_stage)
	_camera = Camera3D.new()
	_camera.fov = 40.0
	_stage.add_child(_camera)
	_camera.make_current()
	_navigation = PREVIEW_CAMERA.new()
	_stage.add_child(_navigation)
	_navigation.attach(_camera, root)
	return _environment.setup(_stage, _camera)

func _read_request() -> void:
	if _lighting_input_dirty:
		_lighting_input_dirty = false
		_lighting_revision += 1
		var snapshot: Dictionary = _environment.lighting_snapshot()
		snapshot["revision"] = _lighting_revision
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
	var response: Dictionary
	match request.get("action"):
		"preview":
			response = _preview(request)
		"catalogue":
			response = _model_catalogue()
		"environment":
			var settings: Variant = request.get("environment", {})
			response = _environment.apply(settings) if settings is Dictionary else _failure("Invalid Dynamic Sky preview settings.")
		"reset_camera":
			_reset_view(request)
			response = {"ok": true}
		"resize":
			response = {"ok": true}
		"visibility":
			var visible: bool = request.get("visible", true) == true
			if not _thumbnail_only:
				if not visible:
					_environment.cancel_drag()
					_navigation.cancel_input()
				# Keep the main viewport intact. The timer still accepts resume and close.
				RenderingServer.set_render_loop_enabled(visible)
				Engine.max_fps = 40 if visible else 12
			response = {"ok": true, "visible": visible}
		"close":
			_close_preview.call_deferred()
			response = {"ok": true}
		_:
			response = _failure("Unknown material preview action.")
	response["id"] = id
	_write("response.json", response)


func _preview(request: Dictionary) -> Dictionary:
	var path: Variant = request.get("path", "")
	var revision: Variant = request.get("revision", "")
	var shape: Variant = request.get("shape", "sphere")
	var model_path: Variant = request.get("model", "")
	var channel: Variant = request.get("channel", "lit")
	var data: Variant = request.get("data", {})
	if not path is String or not revision is String or not shape is String or not model_path is String or not data is Dictionary:
		return _failure("Invalid material preview settings.")
	if not channel is String or not SURFACE_CHANNELS.is_supported(channel):
		return _failure("Choose a supported material display channel.")
	var fields: Variant = data.get("fields", [])
	var deposit: Variant = data.get("deposit_kind", 0)
	var amount: Variant = data.get("deposit_amount", 0)
	if not MATERIAL_STORE._numeric(deposit) or not MATERIAL_STORE._numeric(amount) or int(deposit) not in [0, 1, 2, 3]:
		return _failure("Choose a supported deposit and accumulation amount.")
	var draft_data: Dictionary = data.duplicate()
	draft_data.erase("deposit_kind")
	draft_data.erase("deposit_amount")
	if not fields is Array:
		return _failure("Material properties must be a list.")
	if shape != "model":
		model_path = ""
	var key: Array[String] = [path, revision]
	var base := _base
	if base == null or key != _base_key:
		base = MATERIAL_STORE.preview_base(path)
		if base == null:
			return _failure("Could not load the source material.")
	var material := _material
	if material == null or key != _base_key or draft_data != _draft:
		var draft := MATERIAL_STORE.preview_draft(base, fields, draft_data)
		if not draft.ok:
			return draft
		material = draft.material
		_generated_map = ""
		var image: Image = draft.get("maps", {}).get(data.get("preview_map", ""))
		if image:
			_generated_map = Marshalls.raw_to_base64(image.save_png_to_buffer())
	var thumbnails := _texture_thumbnails(material, request.get("thumbnail_slots", []))
	if not _generated_map.is_empty():
		thumbnails["generated_map"] = _generated_map
	if _thumbnail_only:
		return {"ok": true, "thumbnails": thumbnails}
	if channel == "lit" and material is ShaderMaterial and (material.shader == null or material.shader.get_mode() != Shader.MODE_SPATIAL):
		return {"ok": false, "error": "Lit mode requires a spatial shader. Choose a texture channel to inspect this material.",
				"thumbnails": thumbnails}
	var display_material := _display_material
	if display_material == null or material != _material or channel != _channel:
		display_material = SURFACE_CHANNELS.diagnostic(material, channel)
	if shape == "model":
		var model_root := PUBLISHED_MODELS.root()
		if model_root.is_empty() or not model_path.begins_with(model_root + "/") or not MATERIAL_STORE._project_path(model_path) or not FileAccess.file_exists(model_path):
			return {"ok": false, "error": "Choose a model saved in the project's configured model folder.",
					"thumbnails": thumbnails}
	if not is_instance_valid(_model) or shape != _shape or model_path != _model_path or (shape == "model" and key != _base_key):
		var geometry := _geometry(shape, model_path)
		if not geometry.ok:
			geometry["thumbnails"] = thumbnails
			return geometry
		var next: Node3D = geometry.model
		var surfaces: Array[GeometryInstance3D] = geometry.surfaces
		var bounds := _geometry_bounds(surfaces)
		if not bounds.has_surface() or not bounds.is_finite():
			next.free()
			return {"ok": false, "error": "The selected model has no visible mesh geometry.", "thumbnails": thumbnails}
		_linked_slots.clear()
		if shape == "model" and not path.is_empty():
			for instance in surfaces:
				if instance is MeshInstance3D:
					for index in instance.mesh.get_surface_count():
						var assigned: Material = instance.get_active_material(index)
						var source := preload("mesh_material_stack.gd").source(assigned)
						if assigned and (assigned.resource_path == path or (source and source.resource_path == path)):
							_linked_slots.get_or_add(instance, []).append(index)
		_apply_preview_material(surfaces, display_material)
		var previous := _model
		var same_model: bool = shape == _shape and model_path == _model_path and _deposit_override == 0
		_environment.prepare_model(previous if same_model else null)
		_stage.add_child(next)
		_model = next
		_surfaces = surfaces
		_bounds = bounds
		_shape = shape
		_model_path = model_path
		_frame_camera()
		if is_instance_valid(previous):
			previous.free()
	elif display_material != _display_material:
		_apply_preview_material(_surfaces, display_material)
	_base_key = key
	_base = base
	_draft = draft_data
	_material = material
	_set_deposit_preview(int(deposit), clampf(float(amount), 0.0, 1.0))
	_display_material = display_material
	_channel = channel
	return {
		"ok": true, "shape": _shape, "model": _model_path, "mesh_count": _surfaces.size(),
		"material_type": _material.get_class(), "channel": _channel, "thumbnails": thumbnails,
	}


func _apply_preview_material(surfaces: Array[GeometryInstance3D], draft: Material) -> void:
	# A linked model retains its other surfaces. An unrelated model is a swatch.
	if _linked_slots.is_empty():
		for instance in surfaces:
			instance.material_override = draft
	else:
		for instance: MeshInstance3D in _linked_slots:
			for index in _linked_slots[instance]:
				instance.set_surface_override_material(index, draft)


func _set_deposit_preview(kind: int, amount: float) -> void:
	_deposit_override = kind
	_deposit_amount = amount
	if kind == 0:
		if RenderingServer.frame_pre_draw.is_connected(_draw_deposit_preview):
			RenderingServer.frame_pre_draw.disconnect(_draw_deposit_preview)
	elif not RenderingServer.frame_pre_draw.is_connected(_draw_deposit_preview):
		RenderingServer.frame_pre_draw.connect(_draw_deposit_preview)


func _draw_deposit_preview() -> void:
	if _channel != "lit":
		return
	var deposit := Vector4(0.0, _deposit_amount if _deposit_override == 1 else 0.0,
			_deposit_amount if _deposit_override == 2 else 0.0, 0.0)
	for surface: GeometryInstance3D in _surfaces:
		for property: Dictionary in surface.get_property_list():
			if property.name == &"dynamic_sky_weather" or property.name == &"instance_shader_parameters/dynamic_sky_weather":
				surface.set_instance_shader_parameter(&"dynamic_sky_weather", deposit)
				break


func _texture_thumbnails(material: Material, slots: Variant) -> Dictionary:
	var previews := {}
	if not slots is Array or slots.is_empty():
		return previews
	var allowed := {}
	for field: Dictionary in MATERIAL_STORE._fields(material):
		if field.kind == "texture":
			allowed[field.key] = true
	for slot: Variant in slots:
		if not slot is String or not allowed.has(slot) or previews.has(slot):
			continue
		var texture := (material.get_shader_parameter(slot) if material is ShaderMaterial else material.get(slot)) as Texture2D
		if texture == null:
			continue
		var source := texture.get_image()
		if source == null or source.is_empty():
			continue
		var image := source.duplicate() as Image
		if image.is_compressed() and image.decompress() != OK:
			continue
		var scale := minf(1.0, float(THUMBNAIL_EDGE) / maxi(image.get_width(), image.get_height()))
		if scale < 1.0:
			image.resize(maxi(1, roundi(image.get_width() * scale)), maxi(1, roundi(image.get_height() * scale)), Image.INTERPOLATE_LANCZOS)
		image.convert(Image.FORMAT_RGBA8)
		var channel := ["ao_texture", "roughness_texture", "metallic_texture"].find(slot)
		if channel >= 0 and material.get_meta(&"dread_map_settings", {}).has(slot.get_slice("_", 0)):
			var pixels := image.get_data()
			var gray := PackedByteArray()
			gray.resize(image.get_width() * image.get_height())
			for i in gray.size():
				gray[i] = pixels[i * 4 + channel]
			image = Image.create_from_data(image.get_width(), image.get_height(), false, Image.FORMAT_L8, gray)
		var data := image.save_png_to_buffer()
		if not data.is_empty():
			previews[slot] = Marshalls.raw_to_base64(data)
	return previews


func _geometry(shape: String, path: String) -> Dictionary:
	var result := Node3D.new()
	var surfaces: Array[GeometryInstance3D] = []
	if shape == "model":
		var type := PUBLISHED_MODELS.entry_type(path)
		if type.is_empty():
			result.free()
			return _failure("Choose an existing 3D model inside this project.")
		var asset := ResourceLoader.load(path)
		if asset is FoliageType:
			asset = asset.source
		if asset is Mesh:
			surfaces.append(_add_mesh(result, asset))
		elif asset is PackedScene:
			var source: Node = asset.instantiate()
			if source != null:
				_copy_scene_geometry(source, result, surfaces, Transform3D.IDENTITY)
				source.free()
		else:
			result.free()
			return _failure("Godot could not load the selected model.")
	else:
		var mesh := _primitive_mesh(shape)
		if mesh == null:
			result.free()
			return _failure("Unknown material preview shape.")
		surfaces.append(_add_mesh(result, mesh))
	return {"ok": true, "model": result, "surfaces": surfaces}


func _add_mesh(parent: Node3D, mesh: Mesh) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	parent.add_child(instance)
	return instance


func _copy_scene_geometry(source: Node, target: Node3D, surfaces: Array[GeometryInstance3D], parent_transform: Transform3D) -> void:
	var transform := parent_transform
	if source is Node3D:
		if not source.visible:
			return
		transform = source.transform if source.top_level else parent_transform * source.transform
	if source is MeshInstance3D and source.mesh != null and source.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		var copy := _add_mesh(target, source.mesh)
		for index in source.mesh.get_surface_count():
			copy.set_surface_override_material(index, source.get_active_material(index))
		copy.transform = transform
		surfaces.append(copy)
	elif source is MultiMeshInstance3D and source.multimesh != null and source.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		var copy := MultiMeshInstance3D.new()
		copy.multimesh = source.multimesh
		copy.transform = transform
		target.add_child(copy)
		surfaces.append(copy)
	# Only attach detached render geometry. Scene gameplay nodes never enter the preview tree.
	for child in source.get_children():
		_copy_scene_geometry(child, target, surfaces, transform)


func _geometry_bounds(surfaces: Array[GeometryInstance3D]) -> AABB:
	var bounds := AABB()
	for surface: GeometryInstance3D in surfaces:
		var local := surface.transform * surface.get_aabb()
		if local.has_surface() and local.is_finite():
			bounds = bounds.merge(local) if bounds.has_surface() else local
	return bounds


func _primitive_mesh(shape: String) -> Mesh:
	if _primitive_meshes.has(shape):
		return _primitive_meshes[shape]
	var mesh: Mesh
	match shape:
		"sphere":
			var sphere := SphereMesh.new()
			sphere.radial_segments = 64
			sphere.rings = 32
			mesh = sphere
		"plane":
			# Turn a second quad around Y so both faces keep upright UVs and
			# outward normals without changing culling on the authored material.
			var quad := QuadMesh.new()
			var plane := SurfaceTool.new()
			plane.append_from(quad, 0, Transform3D.IDENTITY)
			var reverse := Basis(Vector3.LEFT, Vector3.UP, Vector3.FORWARD)
			plane.append_from(quad, 0, Transform3D(reverse, Vector3.ZERO))
			mesh = plane.commit()
		"cube":
			mesh = BoxMesh.new()
		"rounded_cube":
			mesh = _rounded_box()
		"cylinder":
			var cylinder := CylinderMesh.new()
			cylinder.height = 1.0
			cylinder.radial_segments = 64
			mesh = cylinder
	if mesh != null:
		_primitive_meshes[shape] = mesh
	return mesh


func _rounded_box() -> ArrayMesh:
	const STEPS := 16
	const INNER := Vector3(0.39, 0.39, 0.39)
	const RADIUS := 0.11
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var index := 0
	for normal: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]:
		var guide := Vector3.UP if absf(normal.y) < 0.5 else Vector3.RIGHT
		var u_axis := guide.cross(normal)
		var v_axis := normal.cross(u_axis)
		for row in range(STEPS + 1):
			for column in range(STEPS + 1):
				var uv := Vector2(column, row) / float(STEPS)
				var sample := normal * 0.5 + u_axis * (uv.x - 0.5) + v_axis * (uv.y - 0.5)
				var inner := sample.clamp(-INNER, INNER)
				var direction := (sample - inner).normalized()
				surface.set_normal(direction)
				surface.set_uv(Vector2(uv.x, 1.0 - uv.y))
				surface.add_vertex(inner + direction * RADIUS)
		for row in STEPS:
			for column in STEPS:
				var cell := index + row * (STEPS + 1) + column
				var below := cell + STEPS + 1
				for vertex: int in [cell, below, cell + 1, cell + 1, below, below + 1]:
					surface.add_index(vertex)
		index += (STEPS + 1) * (STEPS + 1)
	surface.generate_tangents()
	return surface.commit()


func _model_catalogue() -> Dictionary:
	var folder := PUBLISHED_MODELS.root()
	if folder.is_empty():
		return _failure("Configure a project-relative model folder in the Creation Kit settings.")
	return {"ok": true, "models": PUBLISHED_MODELS.collect(), "model_root": folder}


func _reset_view(_request: Dictionary) -> void:
	_frame_camera()


func _frame_camera() -> void:
	if not _bounds.has_surface():
		return
	var center := _bounds.get_center()
	var extent := maxf(_bounds.size.length(), 0.01)
	var direction := Vector3(sin(DEFAULT_YAW) * cos(DEFAULT_PITCH), sin(DEFAULT_PITCH), cos(DEFAULT_YAW) * cos(DEFAULT_PITCH))
	var width_factor := clampf(float(root.size.x) / maxf(float(root.size.y), 1.0), 0.1, 1.0)
	var distance := extent * 1.45 / width_factor
	var far_clip := maxf(maxf(extent * 14.0, 20.0), distance + extent * 2.0)
	_camera.set_perspective(_camera.fov, maxf(extent * 0.002, 0.0005), far_clip)
	_camera.look_at_from_position(center + direction * distance, center)
	_navigation.adopt_view(center, extent)


func _preview_input(event: InputEvent) -> void:
	if PREVIEW_CAMERA.forward_project_save(event, _write):
		root.set_input_as_handled()
		return
	if _environment.handle_input(event, _navigation.is_navigating()):
		root.set_input_as_handled()
		if event is InputEventMouseMotion:
			_lighting_input_dirty = true
		return
	_navigation.handle_input(event)


func _close_preview() -> void:
	_timer.stop()
	if not _thumbnail_only:
		_navigation.cancel_input()
	if is_instance_valid(_model):
		_model.free()
	if not _thumbnail_only:
		_environment.cleanup()
	await process_frame
	quit()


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
