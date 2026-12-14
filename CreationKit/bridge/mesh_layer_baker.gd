extends RefCounted

## Generates a UV2 atlas and independent coverage maps for one mesh surface.
## Rule positions, normals and brush points are in the undeformed mesh's local frame.

const CHANNELS := ["r", "g", "b", "a"]
const RESOLUTIONS := [256, 512, 1024]
const GUTTER := 2
const NEIGHBORS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const MAX_STAMP_REFERENCES := 2000000


class SurfaceMaps:
	var albedo: Image
	var normal: Image
	var roughness: Image
	var metallic: Image
	var occlusion: Image
	var tint := Color.WHITE
	var uv_scale := Vector3.ONE
	var uv_offset := Vector3.ZERO
	var rotation := 0.0
	var roughness_value := 1.0
	var metallic_value := 0.0
	var normal_scale := 1.0
	var alpha_cutoff := 0.5
	var roughness_channel := 0
	var metallic_channel := 0
	var ao_channel := 0
	var triplanar := false
	var triplanar_sharpness := 1.0
	var repeat := true

	func _init(material: Material) -> void:
		if material is ShaderMaterial:
			# Cutout vegetation exposes its source atlas under this uniform.
			albedo = texture_image(material.get_shader_parameter("foliage_texture") as Texture2D)
			var cutoff: Variant = material.get_shader_parameter("alpha_cutoff")
			if cutoff is float:
				alpha_cutoff = cutoff
			repeat = false
			return
		if not material is BaseMaterial3D:
			return
		albedo = texture_image(material.albedo_texture)
		normal = texture_image(material.normal_texture) if material.normal_enabled else null
		roughness = texture_image(material.roughness_texture)
		metallic = texture_image(material.metallic_texture)
		occlusion = texture_image(material.ao_texture) if material.ao_enabled else null
		tint = material.albedo_color
		uv_scale = material.uv1_scale
		uv_offset = material.uv1_offset
		rotation = material.call("get_uv1_rotation") if material.has_method("get_uv1_rotation") else 0.0
		roughness_value = material.roughness
		metallic_value = material.metallic
		normal_scale = material.normal_scale
		alpha_cutoff = material.alpha_scissor_threshold
		roughness_channel = material.roughness_texture_channel
		metallic_channel = material.metallic_texture_channel
		ao_channel = material.ao_texture_channel
		repeat = material.texture_repeat
		triplanar = material.uv1_triplanar
		triplanar_sharpness = material.uv1_triplanar_sharpness

	func _sample_uv(image: Image, uv: Vector2, fallback: Color) -> Color:
		if not image:
			return fallback
		uv = uv.rotated(rotation)
		if repeat:
			uv = uv.posmod(1.0)
		else:
			uv = uv.clamp(Vector2.ZERO, Vector2.ONE)
		var point := uv * Vector2(image.get_size()) - Vector2(0.5, 0.5)
		var floor_point := Vector2i(point.floor())
		var last := image.get_size() - Vector2i.ONE
		var a := floor_point.clamp(Vector2i.ZERO, last)
		var b := (floor_point + Vector2i.ONE).clamp(Vector2i.ZERO, last)
		if repeat:
			a = Vector2i(posmod(floor_point.x, last.x + 1), posmod(floor_point.y, last.y + 1))
			b = Vector2i(posmod(floor_point.x + 1, last.x + 1), posmod(floor_point.y + 1, last.y + 1))
		var mix_x := point.x - floor_point.x
		var mix_y := point.y - floor_point.y
		return image.get_pixel(a.x, a.y).lerp(image.get_pixel(b.x, a.y), mix_x).lerp(
				image.get_pixel(a.x, b.y).lerp(image.get_pixel(b.x, b.y), mix_x), mix_y)

	func sample(image: Image, uv: Vector2, position: Vector3, facing: Vector3, fallback: Color) -> Color:
		if not image:
			return fallback
		if not triplanar:
			return _sample_uv(image, uv * Vector2(uv_scale.x, uv_scale.y) + Vector2(uv_offset.x, uv_offset.y), fallback)
		var point := (uv_scale * position + uv_offset) * Vector3(1.0, -1.0, 1.0)
		var direction := facing.abs()
		var weights := Vector3(pow(direction.x, triplanar_sharpness), pow(direction.y, triplanar_sharpness),
				pow(direction.z, triplanar_sharpness))
		weights /= maxf(weights.x + weights.y + weights.z, 1.0e-6)
		return _sample_uv(image, Vector2(-point.z, point.y), fallback) * weights.x + \
				_sample_uv(image, Vector2(point.x, point.z), fallback) * weights.y + \
				_sample_uv(image, Vector2(point.x, point.y), fallback) * weights.z

	func sample_alpha(uv: Vector2) -> float:
		if not albedo:
			return tint.a
		return _sample_uv(albedo, uv * Vector2(uv_scale.x, uv_scale.y) + Vector2(uv_offset.x, uv_offset.y), Color.WHITE).a * tint.a

	func pbr(uv: Vector2, position: Vector3, facing: Vector3) -> Array:
		var albedo_sample := sample(albedo, uv, position, facing, Color.WHITE)
		var color := albedo_sample.srgb_to_linear() * tint.srgb_to_linear()
		color.a = albedo_sample.a * tint.a
		var normal_rgb := sample(normal, uv, position, facing, Color(0.5, 0.5, 1.0))
		var normal_xy := Vector2(normal_rgb.r - 0.5, normal_rgb.g - 0.5) * 2.0 * normal_scale
		var normal_ts := Vector3(normal_xy.x, normal_xy.y, sqrt(maxf(1.0 - normal_xy.length_squared(), 0.0))).normalized()
		var ao_value := _channel(sample(occlusion, uv, position, facing, Color.WHITE), ao_channel)
		var rough := _channel(sample(roughness, uv, position, facing, Color.WHITE), roughness_channel) * roughness_value
		var metal := _channel(sample(metallic, uv, position, facing, Color.WHITE), metallic_channel) * metallic_value
		return [color, normal_ts, Color(ao_value, rough, metal)]

	static func _channel(value: Color, channel: int) -> float:
		return (value.r + value.g + value.b) / 3.0 if channel == 4 else value[clampi(channel, 0, 3)]


	static func texture_image(texture: Texture2D) -> Image:
		if not texture:
			return null
		var image := texture.get_image()
		if not image or image.is_empty():
			return null
		if image.is_compressed() and image.decompress() != OK:
			return null
		return image

class LayerRules:
	var enabled := true
	var weather_driven := false
	var wet_foliage := false
	var wet := false
	var patina := 0.0
	var coverage := 1.0
	var opacity := 1.0
	var slope := 90.0
	var softness := 6.0
	var metric := false
	var height_min := 0.0
	var height_max := 1.0
	var height_falloff := 0.05
	var direction := Vector3.UP
	var noise := 0.0
	var frequency := 0.76
	var curvature_gain := 1.0
	var ao_gain := 1.0
	var curvature := 0.0
	var ao := 0.0
	var exposure := 0.0
	var projection := "geometric"
	var vertex_channel := -1
	var mask: Image
	var maps: SurfaceMaps
	var strokes: Array
	var facing_start: float
	var facing_end: float

	func _init(settings: Dictionary, flattened: bool) -> void:
		enabled = bool(settings.get("enabled", true))
		wet = settings.get("activation") == "wetness"
		weather_driven = settings.get("activation","permanent") in ["snow","dust","wetness"]
		patina = float(settings.get("patina", 0.0))
		coverage = float(settings.get("coverage", 1.0))
		opacity = float(settings.get("opacity", 1.0))
		slope = float(settings.get("slope", 90.0))
		softness = float(settings.get("softness", 6.0))
		metric = settings.get("height_units") == "metres"
		height_min = float(settings.get("height_min", 0.0))
		height_max = float(settings.get("height_max", 1.0))
		height_falloff = float(settings.get("height_falloff", 0.05))
		direction = vector3(settings.get("direction", [0.0, 1.0, 0.0]))
		direction = Vector3.UP if direction.is_zero_approx() else direction.normalized()
		noise = float(settings.get("noise", 0.0))
		frequency = 0.38 * sqrt(maxf(0.0, settings.get("scale", 4.0)))
		curvature_gain = settings.get("curvature_gain", 1.0)
		ao_gain = settings.get("ao_gain", 1.0)
		curvature = float(settings.get("curvature", 0.0))
		ao = float(settings.get("ao", 0.0))
		exposure = float(settings.get("exposure", 0.0))
		projection = settings.get("projection", "geometric")
		vertex_channel = CHANNELS.find(settings.get("vertex", "none"))
		strokes = settings.get("strokes", [])
		var mask_path: String = settings.get("mask", "")
		if not mask_path.is_empty():
			mask = SurfaceMaps.texture_image(load(mask_path) as Texture2D)
		if enabled and flattened:
			maps = SurfaceMaps.new(load(settings.material) as BaseMaterial3D)
		facing_start = cos(deg_to_rad(slope))
		facing_end = maxf(facing_start + 1.0e-5, cos(deg_to_rad(maxf(slope - softness, 0.0))))

	func spatial(position: Vector3, facing: Vector3, bounds: AABB) -> float:
		var height := position.y if metric else (position.y - bounds.position.y) / maxf(bounds.size.y, 1.0e-6)
		var weight := 1.0
		if metric or height_min > 0.0:
			weight *= smoothstep(height_min - maxf(height_falloff, 1.0e-5), height_min, height)
		if metric or height_max < 1.0:
			weight *= 1.0 - smoothstep(height_max, height_max + maxf(height_falloff, 1.0e-5), height)
		if projection == "geometric":
			var alignment := facing.dot(direction)
			var slope_mask := smoothstep(facing_start, facing_end, alignment)
			weight *= maxf(slope_mask, patina * smoothstep(-0.4, 0.0, alignment))
		if noise > 0.0:
			weight *= lerpf(1.0, soft_noise(position * frequency), noise)
		return weight * coverage

	func detail(uv: Vector2, color: Color, bend: float, occluded: float, exposed: float, foliage: float) -> float:
		var weight := 1.0
		if vertex_channel >= 0:
			weight *= color[vertex_channel]
		if mask:
			var last := mask.get_size() - Vector2i.ONE
			var pixel := Vector2i(uv.clamp(Vector2.ZERO, Vector2.ONE) * Vector2(last)).clamp(Vector2i.ZERO, last)
			weight *= mask.get_pixelv(pixel).r
		if projection == "foliage":
			weight *= foliage
		bend = clampf(0.5 + (bend - 0.5) * curvature_gain, 0.0, 1.0)
		occluded = clampf(occluded * ao_gain, 0.0, 1.0)
		weight *= lerpf(1.0, bend if curvature >= 0.0 else 1.0 - bend, absf(curvature))
		weight *= lerpf(1.0, occluded if ao >= 0.0 else 1.0 - occluded, absf(ao))
		return weight * lerpf(1.0, exposed, exposure)


	static func vector3(value: Array) -> Vector3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))


	# Match ms_corners / ms_volume in mesh_layers.gdshaderinc. Cache the
	# most recent cell per octave for adjacent texels without growing per bake.
	var cells := [null, null]
	var bottom := [Vector4.ZERO, Vector4.ZERO]
	var top := [Vector4.ZERO, Vector4.ZERO]

	static func _hash(seed: int) -> float:
		var n := seed & 65535
		n = ((n ^ (n >> 7)) * 25173) & 65535
		return (((n ^ (n >> 9)) * 13849) & 65535) / 65535.0

	static func _corners(seed: int) -> Vector4:
		return Vector4(_hash(seed), _hash(seed + 1619), _hash(seed + 31337), _hash(seed + 32956))

	func _volume(p: Vector3, octave: int) -> float:
		var cell := p.floor()
		if cells[octave] != cell:
			cells[octave] = cell
			var seed := int(cell.x) * 1619 + int(cell.y) * 31337 + int(cell.z) * 6971
			bottom[octave] = _corners(seed)
			top[octave] = _corners(seed + 6971)
		var w := p - cell
		w *= w * (Vector3.ONE * 3.0 - 2.0 * w)
		var lower: Vector4 = bottom[octave]
		var v := lower.lerp(top[octave], w.z)
		return lerpf(lerpf(v.x, v.y, w.x), lerpf(v.z, v.w, w.x), w.y) - 0.5

	func soft_noise(p: Vector3) -> float:
		var fine := Vector3(p.dot(Vector3(2,-2,1)), p.dot(Vector3(1,2,2)), p.dot(Vector3(-2,-1,2))) * 0.9 + Vector3(8.7,3.2,5.6)
		return clampf(0.5 + _volume(p, 0) + 0.55 * _volume(fine, 1), 0.0, 1.0)

static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _atlas(source: Mesh, surface: int, resolution: int) -> Dictionary:
	if source is ArrayMesh and source.get_blend_shape_count() > 0:
		return _failure("Material Layers require a mesh without blend shapes.")
	var arrays := source.surface_get_arrays(surface)
	if arrays.is_empty() or (source is ArrayMesh and source.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES):
		return _failure("Choose a triangle mesh surface.")
	if not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array or not arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array:
		return _failure("The surface needs 3D vertices and normals to generate the mask atlas.")
	for attribute in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3, Mesh.ARRAY_BONES]:
		if arrays[attribute] != null:
			return _failure("Material Layers need a static surface with standard vertex attributes.")
	var chart := ArrayMesh.new()
	chart.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var size := source.get_aabb().size
	var texel := size.length() / (resolution * 0.5)
	if texel <= 0.0 or chart.lightmap_unwrap(Transform3D.IDENTITY, texel) != OK:
		return _failure("The selected surface could not be unwrapped for the mask atlas.")
	var output := ArrayMesh.new()
	output.resource_name = source.resource_name
	for key in source.get_meta_list():
		output.set_meta(key, source.get_meta(key))
	if source is ArrayMesh:
		# Preserve the packed, unedited surfaces including their authored LODs.
		var surfaces: Array = source.get("_surfaces")
		var replaced: Dictionary = chart.get("_surfaces")[0]
		if surfaces[surface].has("lods"):
			var lods := _preserve_chart_lods(surfaces[surface].lods, arrays, chart.surface_get_arrays(0))
			if not lods.is_empty():
				replaced["lods"] = lods
		replaced["name"] = source.surface_get_name(surface)
		replaced["material"] = source.surface_get_material(surface)
		surfaces[surface] = replaced
		output.set("_surfaces", surfaces)
		output.custom_aabb = source.custom_aabb
		output.shadow_mesh = source.shadow_mesh
	else:
		for index in source.get_surface_count():
			var data := chart.surface_get_arrays(0) if index == surface else source.surface_get_arrays(index)
			output.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
			output.surface_set_material(index, source.surface_get_material(index))
	return {"ok": true, "mesh": output, "arrays": chart.surface_get_arrays(0)}


static func _vertex_keys(arrays: Array) -> Array:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv: Variant = arrays[Mesh.ARRAY_TEX_UV]
	var color: Variant = arrays[Mesh.ARRAY_COLOR]
	var keys := []
	keys.resize(points.size())
	for index in points.size():
		keys[index] = [points[index],
				uv[index] if uv != null else Vector2.ZERO, color[index] if color != null else Color.WHITE]
	return keys


static func _index_chart_triangle(lookup: Dictionary, keys: Array, triangle: Vector3i) -> void:
	var key := [keys[triangle.x], keys[triangle.y], keys[triangle.z]]
	var matches: Variant = lookup.get(key)
	if matches is Array:
		matches.append(triangle)
	elif matches is Vector3i:
		lookup[key] = [matches, triangle]
	else:
		lookup[key] = triangle


static func _chart_triangle(candidates: Variant, indices: Vector3i,
		source_normals: PackedVector3Array, chart_normals: PackedVector3Array) -> Vector3i:
	# Normals can drift slightly when Godot packs the unwrapped mesh again.
	# Compare them only to distinguish overlapping faces with matching UVs.
	if candidates is Vector3i:
		return candidates
	if not candidates is Array:
		return Vector3i(-1, -1, -1)
	var best := Vector3i(-1, -1, -1)
	var best_score := -INF
	for triangle: Vector3i in candidates:
		var score := 0.0
		for i in 3:
			score += source_normals[indices[i]].dot(chart_normals[triangle[i]])
		if score > best_score:
			best_score = score
			best = triangle
	return best


static func _preserve_chart_lods(lods: Array, source: Array, chart: Array) -> Array:
	# Subset LODs can retain the chart of each surviving face. A simplified
	# triangle spanning original faces has no reliable single chart assignment.
	var before := _vertex_keys(source)
	var after := _vertex_keys(chart)
	var chart_indices: PackedInt32Array = chart[Mesh.ARRAY_INDEX]
	var triangle_lookup := {}
	for index in range(0, chart_indices.size(), 3):
		for offset in 3:
			var a := chart_indices[index + offset]
			var b := chart_indices[index + (offset + 1) % 3]
			var c := chart_indices[index + (offset + 2) % 3]
			_index_chart_triangle(triangle_lookup, after, Vector3i(a, b, c))
			_index_chart_triangle(triangle_lookup, after, Vector3i(a, c, b))
	var from_stride := 2 if before.size() <= 65536 else 4
	var to_stride := 2 if after.size() <= 65536 else 4
	var adjusted := []
	for index in range(0, lods.size(), 2):
		var source_bytes: PackedByteArray = lods[index + 1]
		var chart_bytes := PackedByteArray()
		chart_bytes.resize(source_bytes.size() / from_stride * to_stride)
		var valid := true
		for offset in range(0, source_bytes.size(), 3 * from_stride):
			var key := []
			var face := Vector3i.ZERO
			for corner in 3:
				var read_at := offset + corner * from_stride
				var source_index := source_bytes.decode_u16(read_at) if from_stride == 2 else source_bytes.decode_u32(read_at)
				face[corner] = source_index
				key.append(before[source_index])
			var triangle := _chart_triangle(triangle_lookup.get(key), face,
					source[Mesh.ARRAY_NORMAL], chart[Mesh.ARRAY_NORMAL])
			if triangle.x < 0:
				valid = false
				break
			for corner in 3:
				var write_at := (offset / from_stride + corner) * to_stride
				if to_stride == 2:
					chart_bytes.encode_u16(write_at, triangle[corner])
				else:
					chart_bytes.encode_u32(write_at, triangle[corner])
		if valid:
			adjusted.append(lods[index])
			adjusted.append(chart_bytes)
	return adjusted


static func _smooth_curvature(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array) -> PackedFloat32Array:
	var total := PackedFloat32Array()
	var count := PackedInt32Array()
	total.resize(vertices.size())
	count.resize(vertices.size())
	for index in range(0, indices.size(), 3):
		for edge in 3:
			var a := indices[index + edge]
			var b := indices[index + (edge + 1) % 3]
			var tangent := (vertices[b] - vertices[a]).normalized()
			var bend := (normals[b] - normals[a]).dot(tangent)
			total[a] += bend
			total[b] += bend
			count[a] += 1
			count[b] += 1
	for index in vertices.size():
		total[index] = clampf(0.5 + total[index] / maxi(count[index], 1), 0.0, 1.0)
	return total


static func _visibility(tree: TriangleMesh, vertices: PackedVector3Array, normals: PackedVector3Array, size: float,
		directions: Array[Vector3], sample_ao: bool) -> Dictionary:
	var ao := PackedFloat32Array()
	var exposures: Array[PackedFloat32Array] = []
	var bias := size * 0.0007
	var distance := size * 0.2
	if sample_ao:
		ao.resize(vertices.size())
		for index in vertices.size():
			var axis := normals[index].normalized()
			if axis.is_zero_approx():
				axis = Vector3.UP
			var side := axis.cross(Vector3.UP if absf(axis.y) < 0.98 else Vector3.RIGHT).normalized()
			var cross_axis := axis.cross(side)
			var origin := vertices[index] + axis * bias
			for direction: Vector3 in [axis, (axis + side).normalized(), (axis - side).normalized(),
					(axis + cross_axis).normalized(), (axis - cross_axis).normalized()]:
				if not tree.intersect_segment(origin, origin + direction * distance).is_empty():
					ao[index] += 0.2
	for direction in directions:
		var values := PackedFloat32Array()
		if not direction.is_zero_approx():
			values.resize(vertices.size())
			for index in vertices.size():
				# Offset along the ray to exclude the receiving face from the test.
				var start := vertices[index] + direction * bias
				values[index] = 1.0 if tree.intersect_segment(start, start + direction * size * 2.0).is_empty() else 0.0
		exposures.append(values)
	return {"ao": ao, "exposure": exposures}


static func _interpolate(data: PackedFloat32Array, points: Vector3i, weights: Vector3, fallback: float) -> float:
	if data.is_empty():
		return fallback
	return data[points.x] * weights.x + data[points.y] * weights.y + data[points.z] * weights.z


static func _uv_toward_direction(direction: Vector3, ab: Vector3, ac: Vector3, uv_ab: Vector2, uv_ac: Vector2, distance: float) -> Vector2:
	var ab_sq := ab.length_squared()
	var ac_sq := ac.length_squared()
	var ab_ac := ab.dot(ac)
	var det := ab_sq * ac_sq - ab_ac * ab_ac
	if det <= 1.0e-15:
		return Vector2.ZERO
	var dab := direction.dot(ab)
	var dac := direction.dot(ac)
	var tangent := ((dab * ac_sq - dac * ab_ac) * uv_ab + (dac * ab_sq - dab * ab_ac) * uv_ac) / det
	var delta := tangent * distance
	return delta.limit_length(0.075)


static func _foliage_mask(base: SurfaceMaps, uv: Vector2, delta: Vector2, face: Vector3, direction: Vector3) -> float:
	if not base.albedo or delta.is_zero_approx():
		# Grazing cards can receive snow even when their triangles face sideways.
		return lerpf(0.50, 1.0, absf(face.dot(direction)))
	var alpha := base.sample_alpha(uv)
	if alpha < base.alpha_cutoff:
		return 0.0
	var exposure := 0.0
	for offset in [0.25, 0.5, 0.75, 1.0]:
		var tip: Vector2 = uv + delta * offset
		if not Rect2(Vector2.ZERO, Vector2.ONE).has_point(tip) or base.sample_alpha(tip) < base.alpha_cutoff:
			exposure = 1.0 - 0.85 * offset
			break
	return lerpf(0.36, 1.0, exposure)


static func _dilate(source: PackedByteArray, source_ids: PackedInt32Array, stride: int) -> PackedByteArray:
	for index in source_ids.size():
		var origin := source_ids[index]
		if origin < 0 or origin == index:
			continue
		for channel in stride:
			source[index * stride + channel] = source[origin * stride + channel]
	return source


static func _gutter_indices(covered: PackedByteArray, resolution: int) -> PackedInt32Array:
	var indices := PackedInt32Array()
	indices.resize(covered.size())
	indices.fill(-1)
	var frontier := PackedInt32Array()
	for index in covered.size():
		if covered[index] != 0:
			indices[index] = index
			frontier.append(index)
	for step in GUTTER:
		var next := PackedInt32Array()
		for index in frontier:
			var point := Vector2i(index % resolution, index / resolution)
			for offset: Vector2i in NEIGHBORS:
				var neighbor := point + offset
				if neighbor.x < 0 or neighbor.y < 0 or neighbor.x >= resolution or neighbor.y >= resolution:
					continue
				var pixel := neighbor.y * resolution + neighbor.x
				if indices[pixel] < 0:
					indices[pixel] = indices[index]
					next.append(pixel)
		frontier = next
	return indices


const MaskPainter := preload("mesh_mask_painter.gd")


static func _paint(painter: MaskPainter, rules: Array[LayerRules]) -> bool:
	for channel in rules.size():
		if rules[channel].enabled and not painter.replay(channel, rules[channel].strokes):
			return false
	return true


static func _blend_mask(values: PackedFloat32Array, source: PackedByteArray, source_channel: int,
		blend: String, opacity: float) -> PackedFloat32Array:
	for pixel in values.size():
		var amount := values[pixel]
		var value := float(source[pixel * 4 + source_channel]) / 255.0
		match blend:
			"subtract": amount -= value * opacity
			"multiply": amount *= lerpf(1.0, value, opacity)
			"min": amount = lerpf(amount, minf(amount, value), opacity)
			"max": amount = lerpf(amount, maxf(amount, value), opacity)
			"replace": amount = lerpf(amount, value, opacity)
			_: amount += value * opacity
		values[pixel] = clampf(amount, 0.0, 1.0)
	return values


static func _extract_channel(samples: PackedByteArray, stride: int, channel: int) -> PackedByteArray:
	var values := PackedByteArray()
	values.resize(samples.size() / stride)
	for pixel in values.size():
		values[pixel] = samples[pixel * stride + channel]
	return values


static func _float_channel(samples: PackedByteArray, stride: int, channel: int) -> PackedFloat32Array:
	var values := PackedFloat32Array()
	values.resize(samples.size() / stride)
	for pixel in values.size():
		values[pixel] = float(samples[pixel * stride + channel]) / 255.0
	return values


static func _write_channel(samples: PackedByteArray, stride: int, channel: int, values: PackedFloat32Array) -> PackedByteArray:
	for pixel in values.size():
		samples[pixel * stride + channel] = _byte(values[pixel])
	return samples


static func _mask_image(data: PackedByteArray, stride: int, bank: int, resolution: int, gutter: PackedInt32Array) -> Image:
	var values := data
	if stride != 4:
		values = PackedByteArray()
		values.resize(resolution * resolution * 4)
		for pixel in resolution * resolution:
			var start := pixel * stride + bank * 4
			for channel in 4:
				values[pixel * 4 + channel] = data[start + channel]
	return Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGBA8, _dilate(values, gutter, 4))


static func _paint_count(rule: LayerRules) -> int:
	var count := 0
	for stroke: Dictionary in rule.strokes:
		count += 27 * stroke.get("points", []).size()
	return count


## Pass a preview cache owned by the model revision and slot to reuse expensive UV packing.
static func bake(mesh: Mesh, surface: int, base: Material, stack: Dictionary, atlas_cache: Dictionary = {},
		export_full_activation := false) -> Dictionary:
	if not mesh or surface < 0 or surface >= mesh.get_surface_count():
		return _failure("Choose an existing mesh surface.")
	var resolution: int = stack.get("resolution", 512)
	var layers: Array = stack.get("layers", [])
	var flattened: bool = stack.get("mode") == "material"
	if resolution not in RESOLUTIONS or layers.size() > 8:
		return _failure("Choose 256, 512 or 1024 pixels and up to eight layers.")
	if flattened and not base is BaseMaterial3D:
		return _failure("Baking material maps requires a PBR base surface.")
	var roots: Array[LayerRules] = []
	var operations: Array[Dictionary] = []
	var count_stamps := 0
	var sample_ao := false
	var sample_exposure := false
	var any_foliage := false
	var root_painted := false
	for group in layers.size():
		var layer: Dictionary = layers[group]
		var root := LayerRules.new(layer, flattened)
		roots.append(root)
		if not root.enabled:
			continue
		if flattened and not export_full_activation and root.weather_driven:
			return _failure("Use baked masks to preserve layers activated by weather.")
		root_painted = root_painted or not root.strokes.is_empty()
		var active_rules: Array[LayerRules] = [root]
		var additional: Array = layer.get("operations", [])
		for index in additional.size():
			var settings: Dictionary = additional[index]
			if not settings.get("enabled", true):
				continue
			var rule := LayerRules.new(settings, false)
			operations.append({"rule": rule, "group": group, "index": index + 1, "blend": settings.get("blend", "add")})
			active_rules.append(rule)
		for rule in active_rules:
			# Water coats the whole visible blade. The base shader already clips
			# transparent texels, including atlas cutouts and two-sided cards.
			rule.wet_foliage = rule.projection == "foliage" and layer.get("activation") == "wetness"
			count_stamps += _paint_count(rule)
			sample_ao = sample_ao or rule.ao != 0.0
			sample_exposure = sample_exposure or rule.exposure > 0.0
			any_foliage = any_foliage or (rule.projection == "foliage" and not rule.wet_foliage)
	if count_stamps > MAX_STAMP_REFERENCES:
		return _failure("The mask contains too many brush points. Simplify the saved strokes for this surface.")
	var atlas: Dictionary = atlas_cache.get(resolution, {})
	if atlas.is_empty():
		atlas = _atlas(mesh, surface, resolution)
		if atlas.ok:
			atlas_cache[resolution] = atlas
	if not atlas.ok:
		return atlas
	var arrays: Array = atlas.arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array else PackedVector2Array()
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] is PackedColorArray else PackedColorArray()
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var curvature := _smooth_curvature(vertices, normals, indices)
	var bounds := mesh.get_aabb()
	var size := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	var tree := mesh.generate_triangle_mesh() if sample_ao or sample_exposure else null
	var root_directions := _exposure_directions(roots)
	var visibility := _visibility(tree, vertices, normals, size, root_directions, sample_ao) if tree \
			else {"ao": PackedFloat32Array(), "exposure": []}
	var base_maps := SurfaceMaps.new(base) if flattened or any_foliage else null
	var live: bool = stack.get("_live_paint", false)
	var stride := 8 if roots.size() > 4 else 4
	var data := _rasterize(vertices, normals, uv, uv2, colors, indices, curvature, visibility, bounds,
			base_maps, roots, resolution, root_painted, flattened, size, live, stride)
	if not data.ok:
		return data
	var masks: PackedByteArray = data.masks
	var gutter := _gutter_indices(data.covered, resolution)
	var paint_group := int(stack.get("_paint_layer", -1))
	var paint_operation := int(stack.get("_paint_operation", 0))
	var staged_operation_pixels := PackedByteArray()
	if live and paint_group >= 0 and paint_group < layers.size() and not layers[paint_group].get("operations", []).is_empty():
		if paint_operation == 0:
			staged_operation_pixels = _extract_channel(masks, stride, paint_group)
		else:
			staged_operation_pixels.resize(resolution * resolution)

	# Rasterize extra operations in small batches to bound memory use even for
	# long authored sequences. Paint each operation before combining it.
	var current_group := -1
	var composite := PackedFloat32Array()
	for start in range(0, operations.size(), 4):
		var end := mini(start + 4, operations.size())
		var batch: Array[LayerRules] = []
		var painted := false
		for index in range(start, end):
			var rule: LayerRules = operations[index].rule
			batch.append(rule)
			painted = painted or not rule.strokes.is_empty()
		var batch_visibility := _visibility(tree, vertices, normals, size, _exposure_directions(batch), false) if tree \
				else {"ao": PackedFloat32Array(), "exposure": []}
		batch_visibility.ao = visibility.ao
		var overlay := _rasterize(vertices, normals, uv, uv2, colors, indices, curvature, batch_visibility,
				bounds, base_maps, batch, resolution, painted, false, size, false, 4, false)
		if not overlay.ok:
			return overlay
		for index in range(start, end):
			var operation: Dictionary = operations[index]
			var rule: LayerRules = operation.rule
			var channel := index - start
			if current_group != operation.group:
				if current_group >= 0:
					masks = _write_channel(masks, stride, current_group, composite)
				current_group = operation.group
				composite = _float_channel(masks, stride, current_group)
			composite = _blend_mask(composite, overlay.masks, channel, operation.blend, rule.opacity)
			if live and operation.group == paint_group and operation.index == paint_operation:
				staged_operation_pixels = _extract_channel(overlay.masks, 4, channel)
	if current_group >= 0:
		masks = _write_channel(masks, stride, current_group, composite)

	var output := {"ok": true, "mesh": atlas.mesh,
		"masks": _mask_image(masks, stride, 0, resolution, gutter),
		"detail": _mask_image(data.detail, stride, 0, resolution, gutter),
		"curvature": Image.create_from_data(resolution, resolution, false, Image.FORMAT_L8, _dilate(data.curved, gutter, 1))}
	if stride > 4:
		output.masks2 = _mask_image(masks, stride, 1, resolution, gutter)
		output.detail2 = _mask_image(data.detail, stride, 1, resolution, gutter)
	if live:
		output.paint_surface = {"positions": data.positions, "gutter": gutter, "size": size,
				"operation_pixels": staged_operation_pixels}
	if flattened:
		output.merge(_composite(base_maps, roots, masks, data.positions, data.coordinates, data.directions, gutter, resolution, stride))
	return output


static func _exposure_directions(rules: Array[LayerRules]) -> Array[Vector3]:
	var directions: Array[Vector3] = []
	for rule in rules:
		directions.append(rule.direction if rule.enabled and rule.exposure > 0.0 else Vector3.ZERO)
	return directions


static func _rasterize(vertices: PackedVector3Array, normals: PackedVector3Array, uv: PackedVector2Array,
		uv2: PackedVector2Array, colors: PackedColorArray, indices: PackedInt32Array, curvature: PackedFloat32Array,
		visibility: Dictionary, bounds: AABB, base_maps: SurfaceMaps, rules: Array[LayerRules], resolution: int,
		painted: bool, flattened: bool, size: float, live: bool, stride: int, include_aux := true) -> Dictionary:
	var pixel_count := resolution * resolution
	var masks := PackedByteArray()
	var detail := PackedByteArray()
	var curved := PackedByteArray()
	var covered := PackedByteArray()
	var positions := PackedVector3Array()
	var coordinates := PackedVector2Array()
	var directions := PackedVector3Array()
	masks.resize(pixel_count * stride)
	if include_aux:
		detail.resize(pixel_count * stride)
		curved.resize(pixel_count)
		covered.resize(pixel_count)
	if painted or flattened or live:
		positions.resize(pixel_count)
		positions.fill(Vector3.INF)
	if flattened:
		coordinates.resize(pixel_count)
		directions.resize(pixel_count)
	var any_alpha := base_maps != null and base_maps.albedo != null and not uv.is_empty()
	for index in range(0, indices.size(), 3):
		var ia := indices[index]
		var ib := indices[index + 1]
		var ic := indices[index + 2]
		var a := uv2[ia] * resolution
		var b := uv2[ib] * resolution
		var c := uv2[ic] * resolution
		var ab := b - a
		var ac := c - a
		var det := ab.cross(ac)
		if absf(det) < 1.0e-8:
			continue
		var inverse := 1.0 / det
		var from := Vector2i(a.min(b).min(c).floor()).clamp(Vector2i.ZERO, Vector2i.ONE * (resolution - 1))
		var to := Vector2i(a.max(b).max(c).ceil()).clamp(Vector2i.ZERO, Vector2i.ONE * (resolution - 1))
		var av := vertices[ia]
		var bv := vertices[ib]
		var cv := vertices[ic]
		var au := uv[ia] if not uv.is_empty() else Vector2.ZERO
		var bu := uv[ib] if not uv.is_empty() else Vector2.ZERO
		var cu := uv[ic] if not uv.is_empty() else Vector2.ZERO
		var vertex_indices := Vector3i(ia, ib, ic)
		var offsets: Array[Vector2] = []
		if any_alpha:
			for rule in rules:
				var offset := Vector2.ZERO
				if rule.projection == "foliage" and not rule.wet_foliage:
					offset = _uv_toward_direction(rule.direction, bv - av, cv - av, bu - au, cu - au, size * 0.065)
				offsets.append(offset)
		for y in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				var point := Vector2(x + 0.5, y + 0.5) - a
				var s := point.cross(ac) * inverse
				var t := ab.cross(point) * inverse
				var r := 1.0 - s - t
				if minf(minf(r, s), t) < -1.0e-5:
					continue
				var pixel := y * resolution + x
				var weights := Vector3(r, s, t)
				var position := av * r + bv * s + cv * t
				var facing := (normals[ia] * r + normals[ib] * s + normals[ic] * t).normalized()
				var texcoord := au * r + bu * s + cu * t
				var bend := _interpolate(curvature, vertex_indices, weights, 0.5)
				var ao := _interpolate(visibility.ao, vertex_indices, weights, 0.0)
				var color := colors[ia] * r + colors[ib] * s + colors[ic] * t if not colors.is_empty() else Color.WHITE
				if include_aux:
					covered[pixel] = 1
					curved[pixel] = _byte(bend)
				if painted or flattened or live:
					positions[pixel] = position
				if flattened:
					coordinates[pixel] = texcoord
					directions[pixel] = facing
				for channel in rules.size():
					var rule := rules[channel]
					if not rule.enabled:
						continue
					var exposure := 1.0
					if not visibility.exposure.is_empty():
						exposure = _interpolate(visibility.exposure[channel], vertex_indices, weights, 1.0)
					var foliage := 1.0
					if rule.projection == "foliage" and not rule.wet_foliage:
						foliage = _foliage_mask(base_maps, texcoord, offsets[channel] if any_alpha else Vector2.ZERO, facing, rule.direction)
					var feature_mask := rule.detail(texcoord, color, bend, ao, exposure, foliage)
					if include_aux:
						detail[pixel * stride + channel] = _byte(feature_mask)
					var amount := feature_mask * rule.spatial(position, facing, bounds)
					masks[pixel * stride + channel] = _byte(amount)
	if include_aux and covered.count(1) == 0:
		return _failure("No triangle covers a texel at the selected resolution.")
	if painted:
		var painter := MaskPainter.new(positions, size, resolution, masks, PackedInt32Array(), stride)
		if not _paint(painter, rules):
			return _failure("Could not load a saved brush alpha.")
		masks = painter.pixels
	return {"ok": true, "masks": masks, "detail": detail, "curved": curved, "covered": covered,
			"positions": positions, "coordinates": coordinates, "directions": directions}


static func _byte(value: float) -> int:
	return int(roundf(clampf(value, 0.0, 1.0) * 255.0))


static func _composite(base: SurfaceMaps, rules: Array[LayerRules], masks: PackedByteArray, positions: PackedVector3Array,
		coordinates: PackedVector2Array, directions: PackedVector3Array, gutter: PackedInt32Array, resolution: int, stride: int) -> Dictionary:
	var albedo := PackedByteArray()
	var normal := PackedByteArray()
	var orm := PackedByteArray()
	albedo.resize(positions.size() * 4)
	normal.resize(positions.size() * 3)
	orm.resize(positions.size() * 3)
	# Match ms_apply while retaining the original RGBA mask channels.
	var order: Array[int] = []
	for weather_phase in [false,true]:
		for channel in rules.size():
			if rules[channel].weather_driven == weather_phase:
				order.append(channel)
	for pixel in positions.size():
		if not positions[pixel].is_finite():
			continue
		var color: Color
		var surface_normal: Vector3
		var material: Color
		var position := positions[pixel]
		var uv := coordinates[pixel]
		var facing := directions[pixel]
		var sample := base.pbr(uv, position, facing)
		color = sample[0]
		surface_normal = sample[1]
		material = sample[2]
		var output_alpha := color.a
		var leaf_tone := smoothstep(0.035, 0.36, color.get_luminance())
		var relief := smoothstep(0.001, 0.075, 1.0 - surface_normal.z)
		for channel in order:
			var rule := rules[channel]
			var amount := float(masks[pixel * stride + channel]) / 255.0 * rule.opacity
			if not rule.enabled or amount <= 0.0:
				continue
			if rule.wet:
				# Export the same film as the live shader, preserving AO, normals and metal.
				amount *= rule.maps.tint.a
				var target := rule.maps.roughness_value
				var tint_weight := amount
				if rule.wet_foliage:
					target = clampf(target + lerpf(-0.06, 0.21, leaf_tone), 0.08, 1.0)
					tint_weight *= 0.62
				else:
					var grain := 0.5 * (smoothstep(0.23, 0.91, material.g) + smoothstep(0.65, 1.0, material.g))
					var retention := clampf(0.92 - 0.24 * grain - 0.24 * relief
							+ 0.18 * (1.0 - leaf_tone) + 0.25 * (1.0 - material.r), 0.0, 1.0)
					amount *= retention
					target += 0.12 * grain + 0.10 * relief
					tint_weight = lerpf(tint_weight, amount, 0.65)
				color *= Color.WHITE.lerp(rule.maps.tint.srgb_to_linear(), tint_weight)
				material.g = lerpf(material.g, minf(material.g, target), amount)
				continue
			sample = rule.maps.pbr(uv, position, facing)
			var top: Color = sample[0]
			amount *= top.a
			color = color.lerp(top, amount)
			surface_normal = surface_normal.lerp(sample[1], amount).normalized()
			material = material.lerp(sample[2], amount)
		color = color.linear_to_srgb()
		albedo[pixel * 4] = _byte(color.r)
		albedo[pixel * 4 + 1] = _byte(color.g)
		albedo[pixel * 4 + 2] = _byte(color.b)
		albedo[pixel * 4 + 3] = _byte(output_alpha)
		for channel in 3:
			normal[pixel * 3 + channel] = _byte(0.5 + surface_normal[channel] * 0.5)
			orm[pixel * 3 + channel] = _byte(material[channel])
	return {
		"albedo": Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGBA8, _dilate(albedo, gutter, 4)),
		"normal": Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGB8, _dilate(normal, gutter, 3)),
		"orm": Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGB8, _dilate(orm, gutter, 3)),
	}
