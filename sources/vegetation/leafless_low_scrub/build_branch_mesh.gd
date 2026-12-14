
extends SceneTree
## Offline source for the three-dimensional Leafless Low Scrub.
## Run with DreadEngine --headless --path DreadOrigin --script
## res://sources/vegetation/leafless_low_scrub/build_branch_mesh.gd -- --bake-scrub.

const TEXTURES := "res://textures/vegetation/plants/leafless_low_scrub/"
const MODEL := "res://models/vegetation/plants/leafless_low_scrub/variations/leafless_low_scrub_branching.tres"
const BARK := "res://materials/vegetation/plants/leafless_low_scrub/leafless_low_scrub_branching_bark.tres"
const TAGS := ["Desert", "Dry", "Dunes", "Shrub", "Shrubland"] as PackedStringArray

# Azimuth in radians, radial reach and crown height in metres.
const STEMS := [
	Vector3(0.15, 0.49, 0.35), Vector3(0.92, 0.31, 0.54), Vector3(2.10, 0.35, 0.57),
	Vector3(2.92, 0.43, 0.32), Vector3(3.92, 0.44, 0.25), Vector3(5.38, 0.33, 0.43),
	Vector3(6.11, 0.25, 0.25), Vector3(4.32, 0.24, 0.41),
]

var _random := RandomNumberGenerator.new()
var _vertex_count := 0
var _medium := PackedInt32Array()
var _coarse := PackedInt32Array()


func _initialize() -> void:
	if "--bake-scrub" not in OS.get_cmdline_user_args() or DisplayServer.get_name() != "headless":
		quit(2)
		return
	_random.seed = 310410
	var error := _bake_bark()
	if error == OK:
		error = _bake_foliage()
	print("Scrub authoring ", error_string(error))
	quit(error)


func _bake_foliage() -> Error:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in STEMS.size():
		var design: Vector3 = STEMS[i]
		var radial := Vector3(cos(design.x), 0.0, sin(design.x))
		var across := Vector3(-radial.z, 0.0, radial.x)
		var root := radial * _random.randf_range(0.004, 0.045) - Vector3(0, 0.018, 0)
		var tip := radial * design.y + Vector3.UP * design.z + across * _random.randf_range(-0.04, 0.04)
		var sweep: float = [-0.12, 0.05, 0.09, -0.07, 0.12, -0.03, -0.09, 0.048][i]
		var low: float = [0.09, 0.28, 0.53, 0.21, 0.06, 0.29, 0.17, 0.68][i]
		var arc := PackedVector3Array([
			root,
			root + radial * design.y * (0.53 - low * 0.4) + Vector3.UP * design.z * low - across * sweep,
			tip - radial * design.y * 0.26 - Vector3.UP * design.z * (0.29 - low * 0.24) + across * sweep,
			tip,
		])
		var thickness := _random.randf_range(0.016, 0.022) * (1.0 if i < 6 else 0.7)
		_tube(surface, arc, thickness, 0.0015, 8 if i < 6 else 6, 8, 0)
		var shoots: int = [5, 4, 5, 3, 5, 4, 3, 3][i]
		var preferred_side := 1.0 if i % 2 == 0 else -1.0
		for j in shoots:
			var joint := 0.26 + 0.57 * float(j) / (shoots - 1) + _random.randf_range(-0.035, 0.035)
			var side := preferred_side if j % 2 == 0 else -preferred_side
			_shoot(surface, arc, joint, thickness, side, i, j)
	var mesh := ArrayMesh.new()
	# Keep distant geometry on original faces so coating UV2 charts survive baking.
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface.commit_to_arrays(), [], {
		0.06: _medium,
		0.14: _coarse,
	})
	mesh.resource_name = "Branching Scrub"
	mesh.surface_set_name(0, "Wood and stems")
	mesh.surface_set_material(0, load(BARK) as Material)
	if mesh.surface_get_material(0) == null:
		return ERR_CANT_OPEN
	var source := MeshInstance3D.new()
	source.name = "WoodAndStems"
	source.mesh = mesh
	source.extra_cull_margin = 0.08
	var packed := PackedScene.new()
	var result := packed.pack(source)
	source.free()
	if result != OK:
		return result
	packed.resource_name = "Leafless Low Scrub Branching"
	var foliage := FoliageType.new()
	foliage.resource_name = packed.resource_name
	foliage.source = packed
	foliage.tags = TAGS
	return _save(foliage, MODEL)


func _shoot(surface: SurfaceTool, stem: PackedVector3Array, joint: float, stem_radius: float,
		side: float, stem_index: int, shoot_index: int) -> void:
	var start := _point(stem, joint)
	var tangent := _tangent(stem, joint)
	var lateral := Vector3.UP.cross(tangent).normalized() * side
	var reach := _random.randf_range(0.098, 0.204) * lerpf(1.13, 0.62, joint)
	var rise := _random.randf_range(0.24, 0.92) * reach
	var end := start + lateral * reach + tangent * reach * 0.58 + Vector3.UP * rise
	var origin := start - tangent * 0.0025
	var guide := PackedVector3Array([
		origin,
		origin + lateral * reach * 0.22 + tangent * reach * 0.45,
		end - Vector3.UP * rise * 0.6 - lateral * reach * 0.18,
		end,
	])
	var radius := _radius_at(stem_radius, 0.0015, joint) * _random.randf_range(0.54, 0.73)
	_tube(surface, guide, radius, 0.00115, 5, 5, 0 if shoot_index == 1 or shoot_index == 3 else 1)
	var tips := 2 if (stem_index + shoot_index) % 3 != 1 else 1
	for k in tips:
		var twig_joint := 0.49 + k * 0.23 + _random.randf_range(-0.065, 0.065)
		var foot := _point(guide, twig_joint)
		var direction := _tangent(guide, twig_joint)
		var tip_dir := Vector3.UP.cross(direction).normalized() * (-side if k == 0 else side)
		var length := _random.randf_range(0.034, 0.074)
		var end_direction := (direction * 0.6 + tip_dir * 0.66 + Vector3.UP * _random.randf_range(0.22, 0.86)).normalized()
		var twig := PackedVector3Array([
			foot,
			foot + direction * length * 0.17 + tip_dir * length * 0.26,
			foot + end_direction * length * 0.74 - Vector3.UP * length * 0.09,
			foot + end_direction * length,
		])
		_tube(surface, twig, _radius_at(radius, 0.00115, twig_joint) * 0.76, 0.00064, 4, 3, 2)


func _tube(surface: SurfaceTool, curve: PackedVector3Array, base: float, tip: float,
		sides: int, sections: int, detail: int) -> void:
	var seam := _random.randf_range(0, TAU)
	var grain := Vector2(_random.randf(), _random.randf())
	var side_axis: Vector3
	var first := _vertex_count
	var travelled := 0.0
	var previous := curve[0]
	for ring in range(sections + 1):
		var t := float(ring) / sections
		var point := _point(curve, t)
		var axis := _tangent(curve, t)
		var radius := _radius_at(base, tip, t)
		if ring == 0:
			side_axis = axis.cross(Vector3.BACK if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
		else:
			side_axis = (side_axis - axis * axis.dot(side_axis)).normalized()
		var front_axis := axis.cross(side_axis)
		travelled += previous.distance_to(point)
		previous = point
		for j in range(sides + 1):
			var u := float(j) / sides
			var angle := TAU * u + seam
			var radial := side_axis * cos(angle) + front_axis * sin(angle)
			var profile := 1.0 + 0.08 * sin(angle * 3.0 + t * 5.0) + 0.047 * sin(angle * 5.0 - t * 4.0)
			surface.set_normal((radial + axis * base * 0.9).normalized())
			surface.set_tangent(Plane(-side_axis * sin(angle) + front_axis * cos(angle), -1.0))
			surface.set_uv(grain + Vector2(u, travelled / 0.26))
			surface.add_vertex(point + radial * radius * profile)
			_vertex_count += 1
	for ring in sections:
		for j in sides:
			var a := first + ring * (sides + 1) + j
			var b := a + sides + 1
			for index in [a, b, a + 1, a + 1, b, b + 1]:
				_index(surface, index, detail)
	# Cap the thin tips and buried root without changing the UV seam.
	for end: int in [0, sections]:
		var cylinder := first + end * (sides + 1)
		var cap := _vertex_count
		_vertex_count += 1
		var t := float(end) / sections
		var axis := _tangent(curve, t)
		var outward := axis if end == sections else -axis
		surface.set_normal(outward)
		surface.set_tangent(Plane(outward.cross(Vector3.BACK).normalized(), -1.0))
		surface.set_uv(grain)
		surface.add_vertex(_point(curve, t))
		for j in sides:
			_index(surface, cap, detail)
			_index(surface, cylinder + j + 1 if end == sections else cylinder + j, detail)
			_index(surface, cylinder + j if end == sections else cylinder + j + 1, detail)


func _index(surface: SurfaceTool, value: int, detail: int) -> void:
	surface.add_index(value)
	if detail <= 1:
		_medium.append(value)
	if detail == 0:
		_coarse.append(value)


func _point(points: PackedVector3Array, t: float) -> Vector3:
	return points[0].bezier_interpolate(points[1], points[2], points[3], t)


func _tangent(points: PackedVector3Array, t: float) -> Vector3:
	return points[0].bezier_derivative(points[1], points[2], points[3], t).normalized()


func _radius_at(root: float, tip: float, t: float) -> float:
	return lerpf(tip, root, pow(1.0 - t, 1.23))


func _bake_bark() -> Error:
	const SIZE := 384
	var noise := FastNoiseLite.new()
	noise.seed = 129045
	noise.frequency = 1.0
	noise.fractal_octaves = 3
	var albedo := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var normal := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var orm := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGB8)
	for y in SIZE:
		for x in SIZE:
			var uv := Vector2(x, y) / SIZE
			var grain := _bark_height(noise, uv)
			var warm := _tile_noise(noise, uv, Vector2(7.0, 3.0), 121.7) * 0.46 + 0.5
			var color := Color("#4b4033").lerp(Color("#9f8c72"), clampf(grain * 0.85 + warm * 0.16, 0.0, 1.0))
			color = color.lerp(Color("#a9a197"), clampf(warm - 0.56, 0.0, 0.25))
			albedo.set_pixel(x, y, color)
			orm.set_pixel(x, y, Color(lerpf(0.7, 1.0, grain), lerpf(0.95, 0.86, grain), 0.0))
			var right := _bark_height(noise, uv + Vector2.RIGHT / SIZE)
			var down := _bark_height(noise, uv + Vector2.DOWN / SIZE)
			var direction := Vector3(-(right - grain) * 1.55, (down - grain) * 1.55, 1.0).normalized()
			normal.set_pixel(x, y, Color(direction.x * 0.5 + 0.5, direction.y * 0.5 + 0.5, direction.z * 0.5 + 0.5))
	for pair in [[albedo, "A"], [normal, "N"], [orm, "ORM"]]:
		var bitmap: Image = pair[0]
		bitmap.generate_mipmaps(pair[1] == "N")
		var resource := PortableCompressedTexture2D.new()
		resource.keep_compressed_buffer = true
		resource.create_from_image(bitmap, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS, pair[1] == "N")
		var error := _save(resource, TEXTURES + "leafless_low_scrub_bark_%s.res" % pair[1])
		if error != OK:
			return error
	return OK


func _tile_noise(noise: FastNoiseLite, uv: Vector2, stretch: Vector2, offset: float) -> float:
	var p := uv.posmod(1.0)
	var a := noise.get_noise_2dv(p * stretch + Vector2.ONE * offset)
	var b := noise.get_noise_2dv((p - Vector2.RIGHT) * stretch + Vector2.ONE * offset)
	var c := noise.get_noise_2dv((p - Vector2.DOWN) * stretch + Vector2.ONE * offset)
	var d := noise.get_noise_2dv((p - Vector2.ONE) * stretch + Vector2.ONE * offset)
	return lerpf(lerpf(a, b, p.x), lerpf(c, d, p.x), p.y)


func _bark_height(noise: FastNoiseLite, uv: Vector2) -> float:
	var curl := _tile_noise(noise, uv, Vector2(6.0, 2.0), 13.0) * 0.068
	var grain_uv := Vector2(uv.x + curl, uv.y)
	var folds := _tile_noise(noise, grain_uv, Vector2(14.0, 3.0), 27.1)
	var split := _tile_noise(noise, grain_uv, Vector2(34.0, 6.0), -25.7)
	var fibres := _tile_noise(noise, grain_uv, Vector2(105.0, 19.0), 94.2)
	return clampf(0.55 + folds * 0.57 + split * 0.25 + fibres * 0.26, 0.0, 1.0)


func _save(resource: Resource, path: String) -> Error:
	var uid := ResourceLoader.get_resource_uid(path) if FileAccess.file_exists(path) else ResourceUID.INVALID_ID
	var error := ResourceSaver.save(resource, path, ResourceSaver.FLAG_COMPRESS)
	if error == OK and uid != ResourceUID.INVALID_ID:
		error = ResourceSaver.set_uid(path, uid)
	return error
