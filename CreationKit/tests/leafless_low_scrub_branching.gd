
extends "../bridge/generator_preview.gd"

const ORIGINAL := "res://models/vegetation/plants/leafless_low_scrub/variations/leafless_low_scrub_compact.tres"
const BRANCHING := "res://models/vegetation/plants/leafless_low_scrub/variations/leafless_low_scrub_branching.tres"
const BARK := "res://materials/vegetation/plants/leafless_low_scrub/leafless_low_scrub_branching_bark.tres"
const SNOW := "res://materials/coatings/snow.tres"


func _run() -> void:
	var record := MATERIAL_SLOTS.new(Callable()).read(BRANCHING)
	if not record.ok or record.slots.size() != 1 or record.slots[0].material_path != BARK \
			or not record.slots[0].editable or not record.slots[0].stack_editable:
		push_error("Branching Scrub has no editable bark slot.")
		quit(1)
		return
	var asset := load(BRANCHING) as FoliageType
	var node := asset.source.instantiate() as MeshInstance3D
	var mesh := node.mesh as ArrayMesh
	var box := mesh.get_aabb()
	var mat := node.get_active_material(0) as DreadMaterial3D
	var triangles := mesh.surface_get_array_index_len(0) / 3
	var lods: Array = mesh.get("_surfaces")[0].get("lods", [])
	var normals: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
	var upward := 0
	for direction in normals:
		if direction.y > 0.6:
			upward += 1
	var valid := absf(box.position.y) <= 0.05 and box.size.y >= 0.57 and box.size.y <= 0.73 \
			and triangles <= 4800 and upward > 200 and lods.size() == 4 and mat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED \
			and mat.foliage_wind.y > 0.55 and mat.foliage_wind.z > 0 and mat.weather_enabled \
			and mat.albedo_texture != null and mat.normal_texture != null and mat.ao_texture != null
	node.free()
	if not valid:
		push_error("Invalid woody mesh geometry or bark response.")
		quit(1)
		return
	print("Branching Scrub slot ", record.slots[0].name, ", triangles ", triangles,
			", upward normals ", upward, ", size ", box.size)
	if DisplayServer.get_name() == "headless":
		quit()
		return

	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	if not _create_preview():
		quit(1)
		return
	_environment.apply({"time_minutes":720, "manual_sun":true, "sun_elevation":41,
			"sun_azimuth":120, "manual_wind":true, "wind_speed":0})
	for path in [ORIGINAL, BRANCHING]:
		var asset_label := "compact" if path == ORIGINAL else "branching"
		var reply := _inspect_asset("vegetation", path, true)
		if not reply.ok:
			push_error(reply.error)
			quit(1)
			return
		var focus := Vector3(0, 0.315, 0)
		_camera.look_at_from_position(Vector3(0.94, 0.63, 1.24), focus)
		for frame in 15:
			await RenderingServer.frame_post_draw
		var dry := root.get_texture().get_image()
		if "--capture" in OS.get_cmdline_user_args():
			dry.save_png("user://scrub_%s_clear.png" % asset_label)
			_camera.look_at_from_position(Vector3(0.2, 1.5, 0.52), focus)
			for frame in 8:
				await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("user://scrub_%s_above.png" % asset_label)
		if path == ORIGINAL:
			continue
		_camera.look_at_from_position(Vector3(0.94, 0.63, 1.24), focus)
		var slot: Dictionary = _material_state.slots[0]
		var request := {
			"path": BRANCHING, "revision": _material_state.revision, "slot": slot.id,
			"stack": {"mode": "masks", "resolution": 512, "layers": [{
				"material": SNOW, "projection": "geometric", "activation": "snow",
				"slope": 70.0, "noise": 0.18,
			}]}, "view":"lit", "layer":0, "weather":[0,1,0],
		}
		reply = _stack_preview(request)
		if not reply.ok:
			push_error(reply.error)
			quit(1)
			return
		for frame in 15:
			await RenderingServer.frame_post_draw
		var coated_mesh := _model as MeshInstance3D
		var coated_lods: Array = coated_mesh.mesh.get("_surfaces")[0].get("lods", [])
		if coated_lods.size() != 4:
			push_error("Mask UV2 bake discarded the shrub LODs.")
			quit(1)
			return
		var coated := root.get_texture().get_image()
		if "--capture" in OS.get_cmdline_user_args():
			coated.save_png("user://scrub_branching_snow.png")
		var brighter := 0
		for y in range(root.size.y / 3, 5 * root.size.y / 6, 2):
			for x in range(root.size.x / 3, 2 * root.size.x / 3, 2):
				if coated.get_pixel(x, y).get_luminance() - dry.get_pixel(x, y).get_luminance() > 0.06:
					brighter += 1
		print("Branching Scrub geometry-driven snow pixels ", brighter)
		if brighter < 500:
			push_error("Expected snow to accumulate on the branch geometry.")
			quit(1)
			return
	print("Branching Scrub rendering PASS")
	quit()
