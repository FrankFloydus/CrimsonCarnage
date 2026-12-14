extends RefCounted

# Layer definitions are stored on the saved layer material. Legacy models can
# still carry the same recipe on an embedded material.
const SOURCE := &"_dread_stack_source"
const RECIPE := &"_dread_stack_recipe"
const INPUTS := &"_dread_stack_inputs"
const ORIGINAL := &"_dread_stack_geometry"
const MODEL := &"_dread_layer_model"
const SLOT := &"_dread_layer_slot"
const MASKS := &"_dread_layer_masks"
const Store := preload("material_store.gd")
const EVENTS := {"permanent": 0, "manual": 0, "wetness": 1, "snow": 2, "dust": 3}
const VIEWS := ["lit", "mask", "normals", "curvature", "paint"]
const CUSTOM := ["res://shaders/landscape/vegetation/foliage_cutout.gdshader",
		"res://world/caves/modules/rock_hugging_stair_stone.gdshader"]
const LIMITS := {"patina": 1, "coverage": 1, "opacity": 1, "slope": 180, "softness": 90, "height_min": 1,
		"height_max": 1, "height_falloff": 1, "noise": 1, "scale": 10000, "curvature": 1, "curvature_gain": 8, "ao": 1, "ao_gain": 5, "exposure": 1}


static func source(mat: Material) -> Material:
	return mat.get_meta(SOURCE) as Material if mat and mat.has_meta(SOURCE) else mat


static func supported(mat: Material) -> bool:
	return mat is BaseMaterial3D or (mat is ShaderMaterial and mat.shader and mat.shader.resource_path in CUSTOM)


static func _range(v: Variant, low: float, high: float) -> bool:
	return Store._numeric(v) and v >= low and v <= high


static func _point(p: Variant) -> bool:
	return p is Array and p.size() == 3 and p.all(func(v): return _range(v, -1000000, 1000000))


static func validate(stack: Variant) -> String:
	if not stack is Dictionary or not stack.get("layers") is Array or stack.layers.size() > 8:
		return "Choose up to eight material groups on this surface."
	if stack.get("mode") not in ["masks", "runtime", "material"] or not Store._numeric(stack.get("resolution")) or float(stack.resolution) not in [256.0, 512.0, 1024.0]:
		return "Choose a supported output mode and resolution."
	var points := 0
	var rules := []
	for group in stack.layers:
		if not group is Dictionary or not group.get("operations", []) is Array:
			return "Invalid material group."
		if group.has("targets") and (not group.targets is Array or group.targets.is_empty()
				or not group.targets.all(func(id): return id is String and not id.is_empty())):
			return "Choose at least one surface for each group."
		var path: Variant = group.get("material")
		if not path is String or not Store._material_path(path) or not Store._load_material(path) is BaseMaterial3D:
			return "Choose an existing PBR material for each group."
		rules.append(group)
		for operation in group.get("operations", []):
			if not operation is Dictionary or operation.has("operations") or operation.get("blend", "add") not in ["add","subtract","multiply","min","max","replace"]:
				return "Invalid mask operation."
			rules.append(operation)
	for layer in rules:
		if not layer is Dictionary or not layer.get("name", "") is String or not layer.get("enabled", true) is bool:
			return "Invalid layer."
		if not EVENTS.has(layer.get("activation", "permanent")) or layer.get("projection", "geometric") not in ["auto", "geometric", "foliage", "variant", "mask"]:
			return "Choose a supported projection and activation."
		if layer.get("vertex", "none") not in ["none", "r", "g", "b", "a"]:
			return "Choose a vertex channel."
		if stack.mode == "material" and layer.get("enabled", true) and EVENTS[layer.get("activation", "permanent")] != 0:
			return "To retain dynamic weather layers use Baked Masks or Runtime."
		if layer.get("height_units","relative") not in ["relative","metres"]:
			return "Choose relative height or local metres."
		for key in LIMITS:
			if key.begins_with("height_") and layer.get("height_units") == "metres":
				if layer.has(key) and not _range(layer[key], 0 if key == "height_falloff" else -100000, 100000):
					return "Invalid local height."
				continue
			if layer.has(key) and not _range(layer[key], -1 if key in ["curvature", "ao"] else 0, LIMITS[key]):
				return "Invalid layer parameter: " + key
		if layer.get("height_min", 0) > layer.get("height_max", 1):
			return "Minimum height must not exceed maximum height."
		var d: Variant = layer.get("direction", [0,1,0])
		if not _point(d) or Vector3(d[0],d[1],d[2]).is_zero_approx():
			return "Enter a non-zero direction."
		var mask: Variant = layer.get("mask", "")
		if not mask is String or (not mask.is_empty() and not Store._load_texture(mask)):
			return "Choose an imported project texture for the mask."
		if layer.get("projection") == "mask" and mask.is_empty():
			return "Select a texture for Texture Mask."
		if not layer.get("strokes", []) is Array or layer.get("strokes", []).size() > 4096:
			return "Invalid brush history."
		for stroke in layer.get("strokes", []):
			if not stroke is Dictionary or stroke.get("tool") not in ["fill","clear","invert","paint","erase","smooth"]:
				return "Invalid brush operation."
			if stroke.tool in ["fill","clear","invert"]:
				continue
			if not stroke.get("points") is Array or not stroke.points.all(_point) or not _range(stroke.get("radius"), 0.00001, 1.0) \
					or not _range(stroke.get("strength"), 0, 1) or not _range(stroke.get("falloff"), 0, 1):
				return "Invalid brush stroke."
			if stroke.has("alpha") and stroke.alpha != "":
				if not stroke.alpha is String or not FileAccess.file_exists(preload("mesh_mask_painter.gd").alpha_path(stroke.alpha)):
					return "Missing brush alpha."
				if not stroke.get("axes") is Array or stroke.axes.size() != 2 or not stroke.axes.all(_point):
					return "Invalid brush orientation."
			points += stroke.points.size()
			if points > 100000:
				return "Paint history exceeds 100,000 samples."
	return ""


static func _texture(image: Image, saving: bool) -> Texture2D:
	if not saving:
		return ImageTexture.create_from_image(image)
	var tex := PortableCompressedTexture2D.new()
	tex.keep_compressed_buffer = true
	tex.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	return tex


# A runtime load releases the portable texture's compressed bytes. Its pixels
# are still valid for drawing, but a second ResourceSaver pass would emit an
# empty subresource. Re-encode only embedded maps copied into the layer asset.
static func _publication_copy(material: BaseMaterial3D) -> BaseMaterial3D:
	var result := material
	var copies := {}
	for key: String in Store.TEXTURE_FIELDS:
		var texture := material.get(key) as PortableCompressedTexture2D
		if not texture or not texture.is_built_in() or not texture.get("_data").is_empty():
			continue
		if not copies.has(texture):
			var image := texture.get_image()
			if not image or image.is_empty():
				continue
			copies[texture] = _texture(image, true)
		if result == material:
			result = material.duplicate() as BaseMaterial3D
		result.set(key, copies[texture])
	return result


static func _shader_layer(base: ShaderMaterial, inputs: Dictionary) -> ShaderMaterial:
	var mat := base.duplicate() as ShaderMaterial
	# Specialize only known shaders with the explicit layer insertion points.
	var shader := Shader.new()
	var code := base.shader.code.replace('#include "foliage_bend.gdshaderinc"', '#include "res://shaders/landscape/vegetation/foliage_bend.gdshaderinc"')
	shader.code = code.replace("shader_type spatial;", "shader_type spatial;\n#define DREAD_MESH_LAYERS")
	mat.shader = shader
	for key in inputs:
		mat.set_shader_parameter(key, inputs[key])
	return mat


static func _simple(layer: Dictionary) -> bool:
	return layer.get("operations", []).is_empty() and layer.get("strokes", []).is_empty()


static func _response(layer: Dictionary) -> int:
	var event: int = EVENTS[layer.get("activation","permanent")]
	if event == EVENTS.wetness:
		return 0
	if event == EVENTS.snow or layer.material == "res://materials/coatings/snow.tres":
		return 1
	if event == EVENTS.dust or layer.material == "res://materials/coatings/dust.tres":
		return 2
	return 3 if layer.material == "res://materials/coatings/moss.tres" else 0


# Only the preview may reuse a bake across edits evaluated entirely in ms_gate.
# The compiler still receives the full recipe. Painting and publishing need real pixels.
static func preview_bake_key(options: Dictionary) -> Dictionary:
	if options.mode == "material" or options.get("_live_paint", false):
		return options
	var key := options.duplicate(true)
	for layer: Dictionary in key.layers:
		if not layer.get("enabled",true) or layer.get("projection","geometric") != "geometric" or not _simple(layer):
			continue
		if key.mode != "runtime" and not _response(layer):
			continue
		for field in ["noise","scale","coverage","patina","height_min","height_max","height_units","height_falloff","slope","softness","opacity"]:
			layer.erase(field)
		if layer.get("exposure",0.0) == 0.0:
			layer.erase("direction")
	return key


static func compile(base: Material, stack: Dictionary, baked: Dictionary, preview: Dictionary) -> Material:
	var patina := [Vector4.ZERO, Vector4.ZERO]
	var controls := [Vector4.ZERO, Vector4.ZERO]
	var events := [Vector4.ZERO, Vector4.ZERO]
	var replaced := Vector3.ZERO
	var bounds: AABB = baked.mesh.get_aabb()
	var saving := preview.is_empty()
	var view := maxi(VIEWS.find(preview.get("view", "lit")), 0)
	var flattened: bool = stack.mode == "material" and not preview.get("solo", false) and view == 0
	var inputs := {"ms_height": Vector2(bounds.position.y, bounds.size.y),
			"ms_config": Vector4(view, int(preview.get("layer", 0)), 1.0 if preview.get("solo", false) else 0.0, 1.0 if flattened else 0.0)}
	if not saving:
		# Legacy callers use live deposits. The editor explicitly requests independent authoring levels.
		var w: Array = preview.get("weather", [])
		if w.size() == 3:
			inputs.ms_preview = Vector4(w[0], w[1], w[2], 1 if preview.get("simulate", true) else 2)
		inputs.ms_curvature = _texture(baked.curvature, false)
	if flattened:
		inputs.ms_color0 = _texture(baked.albedo, saving)
		inputs.ms_bump0 = _texture(baked.normal, saving)
		inputs.ms_pbr0 = _texture(baked.orm, saving)
		inputs.ms_finish0 = Vector4(1,1,0,1)
		inputs.ms_tint0 = Color.WHITE
	else:
		inputs.ms_masks = _texture(baked.masks, saving)
		if stack.layers.size() > 4:
			inputs.ms_masks2 = _texture(baked.masks2, saving)
		for i in stack.layers.size():
			var layer: Dictionary = stack.layers[i]
			if not layer.get("enabled", true):
				continue
			var mat := Store._load_material(layer.material) as BaseMaterial3D
			if saving:
				mat = _publication_copy(mat)
			var key := str(i)
			patina[i >> 2][i % 4] = layer.get("patina", 0.0)
			controls[i >> 2][i % 4] = layer.get("opacity", 1.0)
			var event: int = EVENTS[layer.get("activation","permanent")]
			events[i >> 2][i % 4] = event
			if event > 0:
				replaced[event - 1] = 1.0
			inputs["ms_tint"+key] = mat.albedo_color
			inputs["ms_uvst"+key] = Vector4(mat.uv1_scale.x, mat.uv1_scale.y, mat.uv1_offset.x, mat.uv1_offset.y)
			inputs["ms_finish"+key] = Vector4(mat.roughness, mat.metallic, 1 if not mat.uv1_triplanar or layer.get("projection") == "variant" else 0,
					mat.normal_scale if mat.normal_enabled and mat.normal_texture else 0.0)
			if event == EVENTS.wetness:
				# Wet has no texture projection. Reserve z=2 for the leaf film.
				var is_leaf := str(layer.get("projection")) == "foliage"
				inputs["ms_finish"+key].z = 2.0 if is_leaf else 0.0
				if is_leaf:
					inputs.ms_leaf_film = true
			inputs["ms_channels"+key] = Vector4(mat.roughness_texture_channel,
					mat.metallic_texture_channel if mat.metallic_texture else -1,
					mat.ao_texture_channel if mat.ao_enabled and mat.ao_texture else -1, 0)
			if mat.ao_enabled and mat.ao_texture:
				inputs["ms_ao"+key] = mat.ao_texture
			if mat.metallic_texture:
				inputs["ms_metal"+key] = mat.metallic_texture
			if mat.albedo_texture:
				inputs["ms_color"+key] = mat.albedo_texture
			if mat.normal_texture:
				inputs["ms_bump"+key] = mat.normal_texture
			if mat.roughness_texture:
				inputs["ms_pbr"+key] = mat.roughness_texture
			var simple: bool = _simple(layer) and not (stack.get("_live_paint", false) and stack.get("_paint_layer", -1) == i)
			var response := _response(layer) if stack.mode != "material" else 0
			if layer.get("projection","geometric") == "geometric" and (response or (simple and stack.mode == "runtime")):
				inputs["ms_channels"+key].w = response
				if simple:
					if i < 4 and not inputs.has("ms_runtime_detail"):
						inputs.ms_runtime_detail = _texture(baked.detail, saving)
					elif i >= 4 and not inputs.has("ms_runtime_detail2"):
						inputs.ms_runtime_detail2 = _texture(baked.detail2, saving)
				var d: Array = layer.get("direction", [0,1,0])
				var axis := Vector3(d[0],d[1],d[2]).normalized()
				var slope := float(layer.get("slope",90))
				inputs["ms_dir"+key] = Vector4(axis.x,axis.y,axis.z,cos(deg_to_rad(slope)))
				inputs["ms_range"+key] = Vector4(layer.get("height_min",0),layer.get("height_max",1),layer.get("height_falloff",0.05),
						cos(deg_to_rad(maxf(slope-layer.get("softness",6),0.0))))
				inputs["ms_rules"+key] = Vector4(2 if layer.get("height_units") == "metres" else 1,layer.get("noise",0),layer.get("scale",4),layer.get("coverage",1))
				if not simple:
					inputs["ms_rules"+key].x = -1.0
	inputs.ms_events = events[0]
	inputs.ms_patina = patina[0]
	inputs.ms_opacity = controls[0]
	if stack.layers.size() > 4 and not flattened:
		inputs.ms_events2 = events[1]
		inputs.ms_patina2 = patina[1]
		inputs.ms_opacity2 = controls[1]
		inputs.ms_second_bank = true
	inputs.ms_replaced = replaced
	var result: Material
	if base is ShaderMaterial:
		result = _shader_layer(base, inputs)
	else:
		var source_material := _publication_copy(base) if saving else base
		result = Store._prepare_surface(source_material, {"material_type": Store._material_type(base)}).material
		result.set_meta(INPUTS, inputs)
	result.set_meta(SOURCE, base)
	result.set_meta(RECIPE, JSON.stringify(stack))
	return result
