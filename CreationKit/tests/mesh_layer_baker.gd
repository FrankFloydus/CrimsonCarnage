extends SceneTree

const Stack := preload("../bridge/mesh_material_stack.gd")
const Baker := preload("../bridge/mesh_layer_baker.gd")
const SCRUB := "res://models/vegetation/plants/leafless_low_scrub/variations/leafless_low_scrub_compact.tres"
const MOUNTAIN := "res://models/environment/mountains/mountain_massif_1.tscn"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var passed := _conditions() and _rock_roughness() and _leaf_roughness() and _patina() and _independent_uvs() and _composite() and _model(SCRUB, "foliage") and _model(MOUNTAIN, "geometric")
	print("Mesh layer masks ", "PASS" if passed else "FAIL")
	quit(0 if passed else 1)


func _conditions() -> bool:
	var settings := {"noise":1.0, "scale":4.0, "activation":"snow", "material":"res://materials/coatings/snow.tres"}
	var stack := {"mode":"masks", "layers":[settings]}
	var key := Stack.preview_bake_key(stack)
	var bounds := AABB(Vector3(-10,-10,-10),Vector3.ONE * 20)
	var previous := PackedFloat32Array()
	for scale in [4.0,32.0,64.0,128.0]:
		settings.scale = scale
		if Stack.preview_bake_key(stack) != key:
			return false
		var rule := Baker.LayerRules.new(settings,false)
		var values := PackedFloat32Array()
		for i in 64:
			# This whole line collapsed to one point in the old projection.
			var pos := Vector3(-0.47,1.0,0.63) * (i - 32) * 0.1
			values.append(rule.spatial(pos,Vector3.UP,bounds))
		if values == previous:
			return false
		previous = values.duplicate()
		values.sort()
		if values[63] - values[0] < 0.15:
			return false
	settings.merge({"ao":1.0,"ao_gain":2.0,"curvature":-1.0,"curvature_gain":3.0})
	var detail := Baker.LayerRules.new(settings,false)
	if Stack.preview_bake_key(stack) == key or not is_equal_approx(detail.detail(Vector2.ZERO,Color.WHITE,0.4,0.2,1.0,1.0),0.32):
		return false
	settings.strokes = [{}]
	return Stack.preview_bake_key(stack) == stack


func _patina() -> bool:
	var settings := {"slope":45.0,"height_min":0.4}
	var bounds := AABB(Vector3.ZERO,Vector3.ONE)
	var bare := Baker.LayerRules.new(settings,false)
	settings.patina = 0.25
	var snow := Baker.LayerRules.new(settings,false)
	return bare.spatial(Vector3.UP,Vector3.RIGHT,bounds) == 0.0 \
			and snow.spatial(Vector3.UP,Vector3.RIGHT,bounds) == 0.25 \
			and snow.spatial(Vector3.UP,Vector3.UP,bounds) == 1.0 \
			and snow.spatial(Vector3.UP,Vector3.DOWN,bounds) == 0.0 \
			and snow.spatial(Vector3.ZERO,Vector3.RIGHT,bounds) == 0.0


func _independent_uvs() -> bool:
	var points := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, 1),
		Vector3(0, 0.9, 0), Vector3(1, 0.9, 0), Vector3(0, 0.9, 1)
	])
	var coordinates := PackedVector2Array([
		Vector2(0, 0), Vector2(1, 0), Vector2(0, 1),
		Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)
	])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var normals := PackedVector3Array()
	normals.resize(points.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = coordinates
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 3, 4, 5])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {5.0: PackedInt32Array([0, 1, 2])})
	var spare := SphereMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, spare.surface_get_arrays(0))
	mesh.surface_set_name(1, "Unchanged")
	var source_surfaces: Array = mesh.get("_surfaces")
	var layer := {"height_min": 0.65, "height_falloff": 0.01}
	var result := Baker.bake(mesh, 0, null, {"layers": [layer], "resolution": 256.0})
	if not result.ok:
		push_error(result.error)
		return false
	var output: ArrayMesh = result.mesh
	if mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2] != null or output.get("_surfaces")[1] != source_surfaces[1]:
		push_error("The source atlas or a neighboring surface changed.")
		return false
	if output.get("_surfaces")[0].get("lods", []).size() != 2:
		push_error("The subset LOD should retain the original face's UV2 chart.")
		return false
	var masks := _triangle_masks(result, 0)
	if masks.size() != 2 or masks[0].r > 0.02 or masks[1].r < 0.95:
		push_error("The atlas must distinguish the two faces sharing their original UVs.")
		return false
	layer.strokes = [
		{"tool": "paint", "points": [[0.33, 0.0, 0.33]], "radius": 0.26, "strength": 1.0, "falloff": 0.5},
		{"tool": "erase", "points": [[0.33, 0.9, 0.33]], "radius": 0.26, "strength": 1.0, "falloff": 0.5},
		{"tool": "smooth", "points": [[0.33, 0.9, 0.33]], "radius": 0.19, "strength": 0.5, "falloff": 0.5}
	]
	result = Baker.bake(mesh, 0, null, {"layers": [layer], "resolution": 256})
	masks = _triangle_masks(result, 0)
	if masks.size() != 2 or masks[0].r < 0.95 or masks[1].r > 0.02:
		push_error("Painting and erasing must independently override the two faces.")
		return false
	# Changing procedural height still leaves both authored edits in place.
	layer.height_min = 0.9
	result = Baker.bake(mesh, 0, null, {"layers": [layer], "resolution": 256})
	masks = _triangle_masks(result, 0)
	return masks.size() == 2 and masks[0].r > 0.95 and masks[1].r < 0.02


func _triangle_masks(result: Dictionary, surface: int) -> Array[Color]:
	var masks: Array[Color] = []
	if not result.ok:
		push_error(result.error)
		return masks
	var image: Image = result.masks
	var arrays: Array = result.mesh.surface_get_arrays(surface)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var secondary: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	masks.resize(2)
	for index in range(0, indices.size(), 3):
		var a := indices[index]
		var b := indices[index + 1]
		var c := indices[index + 2]
		var uv := (secondary[a] + secondary[b] + secondary[c]) / 3.0
		var pixel := Vector2i(uv * Vector2(image.get_size())).clamp(Vector2i.ZERO, image.get_size() - Vector2i.ONE)
		masks[0 if points[a].y < 0.5 else 1] = image.get_pixelv(pixel)
	return masks


func _rock_roughness() -> bool:
	var base := StandardMaterial3D.new()
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(1.0, 0.74, 0.0))
	image.fill_rect(Rect2i(16, 0, 16, 32), Color(1.0, 0.96, 0.0))
	base.roughness_texture = ImageTexture.create_from_image(image)
	base.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	var layer := {"material":"res://materials/coatings/wet.tres","projection":"geometric","activation":"wetness"}
	var result := Baker.bake(PlaneMesh.new(),0,base,{"mode":"material","resolution":256,"layers":[layer]},{},true)
	if not result.ok:
		return false
	var low := 1.0
	var high := 0.0
	for x in range(0,256,4):
		for y in range(0,256,4):
			if result.albedo.get_pixel(x,y).a > 0.99:
				var value: float = result.orm.get_pixel(x,y).g
				low = minf(low, value)
				high = maxf(high, value)
	print("Wet stone roughness range ", low, " to ", high)
	return low >= 0.22 and high < 0.74 and high - low > 0.12


func _leaf_roughness() -> bool:
	var base := StandardMaterial3D.new()
	base.metallic = 0.13
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.1, 0.1, 0.1))
	image.fill_rect(Rect2i(16, 0, 16, 32), Color(0.9, 0.9, 0.9))
	base.albedo_texture = ImageTexture.create_from_image(image)
	var layer := {"material":"res://materials/coatings/wet.tres","projection":"foliage","activation":"wetness"}
	var result := Baker.bake(PlaneMesh.new(),0,base,{"mode":"material","resolution":256,"layers":[layer]},{},true)
	if not result.ok:
		return false
	var low := 0
	var high := 0
	for x in range(0,256,4):
		for y in range(0,256,4):
			var pigment: Color = result.albedo.get_pixel(x,y)
			var orm: Color = result.orm.get_pixel(x,y)
			if pigment.a < 0.99:
				continue
			if absf(orm.b - 0.13) > 0.01 or orm.r < 0.99 or result.normal.get_pixel(x,y).b < 0.99:
				return false
			if pigment.g < 0.15 and absf(orm.g - 0.17) < 0.01:
				low += 1
			if pigment.g > 0.6 and absf(orm.g - 0.44) < 0.01:
				high += 1
	print("Wet roughness from dark / light albedo: ", low, " / ", high)
	return low > 100 and high > 100


func _composite() -> bool:
	var base := StandardMaterial3D.new()
	base.albedo_color = Color.RED
	base.roughness = 0.23
	var mesh := PlaneMesh.new()
	var result := Baker.bake(mesh, 0, base, {"mode": "material", "resolution": 256})
	if not result.ok:
		push_error(result.error)
		return false
	var size: Vector2i = result.albedo.get_size()
	var point := size / 2
	var combined_color: Color = result.albedo.get_pixelv(point)
	var pbr: Color = result.orm.get_pixelv(point)
	var normal: Color = result.normal.get_pixelv(point)
	if combined_color.r < 0.95 or combined_color.a < 0.99 or absf(pbr.g - 0.23) > 0.01 or normal.b < 0.99:
		push_error("Flattened PBR texture values differ from the source material.")
		return false
	var snow := {"material":"res://materials/coatings/snow.tres","activation":"snow"}
	var moss := {"material":"res://materials/coatings/moss.tres","activation":"permanent"}
	var first := Baker.bake(mesh,0,base,{"mode":"material","resolution":256,"layers":[snow,moss]},{},true)
	var last := Baker.bake(mesh,0,base,{"mode":"material","resolution":256,"layers":[moss,snow]},{},true)
	for channel in ["albedo","normal","orm"]:
		if not first.ok or not last.ok or first[channel].get_data() != last[channel].get_data():
			push_error("A substrate painted over dynamic snow in exported maps.")
			return false
	return true


func _model(path: String, projection: String) -> bool:
	var asset := load(path)
	if not asset:
		push_error("Missing mesh layer test model %s." % path)
		return false
	var instance: Node3D = (asset.source if asset is FoliageType else asset).instantiate()
	var renderer: MeshInstance3D = instance as MeshInstance3D
	if not renderer:
		renderer = instance.find_children("*", "MeshInstance3D", true, false).front()
	var started := Time.get_ticks_msec()
	var cache := {}
	var material := renderer.get_active_material(0)
	var layer := {"projection": projection, "slope": 55.0, "noise": 0.25}
	if projection == "geometric":
		layer.height_min = 0.09
	var result := Baker.bake(renderer.mesh, 0, renderer.get_active_material(0), {
		"layers": [layer],
		"resolution": 256,
	}, cache)
	print(path.get_file(), " ", projection, " mask at 256 in ", Time.get_ticks_msec() - started, " ms")
	var reference := Baker.bake(renderer.mesh, 0, material, {"mode": "material", "resolution": 256}, cache) if projection == "foliage" else {}
	instance.free()
	if not result.ok:
		push_error(result.error)
		return false
	var image: Image = result.masks
	if projection == "foliage":
		if not reference.ok:
			push_error(reference.error)
			return false
		var values := image.get_data()
		var albedo := (reference.albedo as Image).get_data()
		var threshold := (material as BaseMaterial3D).alpha_scissor_threshold * 255.0
		var solid := 0
		var coated := 0
		for pixel in range(0, albedo.size(), 4):
			if albedo[pixel + 3] >= threshold:
				solid += 1
				if values[pixel] > 127:
					coated += 1
		var ratio := float(coated) / maxf(solid, 1)
		print("Visible scrub texels with over half snow coverage ", ratio * 100.0, "%")
		if ratio < 0.4 or ratio > 0.7:
			push_error("The foliage snow preset should leave a mix of bark and coated branches.")
			return false
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).r >= 0.5:
				return true
	push_error("The %s projection produced too little coverage." % projection)
	return false
