extends "material_preview.gd"

# A fixed, metre-scale sample. No world, record, terrain bake or scene file is
# created by the preview. Shape and camera are independent of material changes.
const Profiles := preload("auto_material_store.gd")
const SEGMENTS := 256
const SIZE := 72.0
const STEP := SIZE / SEGMENTS
const CAMERAS := {
	"overview": [Vector3(0, 1, 6), Vector3(0.29, 0.90, 1.0), 90.0],
	"slopes": [Vector3(10, 5, 5), Vector3(0.38, 0.52, 1.0), 22.0],
	"summit": [Vector3(-10, 16, -9), Vector3(-0.45, 0.65, 1.0), 32.0],
	"shore": [Vector3(-3, 0.7, 18), Vector3(0.42, 0.62, 1.0), 27.0],
}

var _sample: Terrain
var _terrain_mesh: MeshInstance3D
var _profile: TerrainAutoMaterial
var _neutral := StandardMaterial3D.new()
var _noise := FastNoiseLite.new()


func _run() -> void:
	super()
	if _timer:
		root.title = "Dread Creation Kit — Automatic Material"
		_timer.start(0.025)


func _create_stage() -> bool:
	if not super():
		return false
	_neutral.albedo_color = Color(0.62, 0.60, 0.56)
	_neutral.roughness = 0.9
	_sample = Terrain.new()
	# Reference elevation for the shore material only. No water geometry or world changes.
	_sample.water_enabled = true
	_sample.water_level = 0.0
	_noise.seed = 1873
	_noise.frequency = 0.083
	_noise.fractal_octaves = 4
	_noise.fractal_gain = 0.42
	_model = Node3D.new()
	_stage.add_child(_model)
	_terrain_mesh = _add_mesh(_model, _landform())
	# Close the edge of the heightfield so the sample reads as a cutaway.
	var block := BoxMesh.new()
	block.size = Vector3(SIZE, 2.2, SIZE)
	var edge := StandardMaterial3D.new()
	edge.albedo_color = Color(0.27, 0.24, 0.21)
	edge.roughness = 1.0
	block.material = edge
	_add_mesh(_model, block).position.y = -1.11
	_reset_view({})
	return _preview({"data": Profiles.new_record().data}).ok


func _preview(request: Dictionary) -> Dictionary:
	var source: Variant = request.get("data")
	if not source is Dictionary:
		return _failure("Choose settings for the terrain sample.")
	var data: Dictionary = source.duplicate()
	# The form can be opened before a record has a name or base texture.
	data["name"] = "Sample"
	var profile := TerrainAutoMaterial.new()
	var error := Profiles.apply_data(profile, data, _neutral, _profile)
	if not error.is_empty():
		return _failure(error)
	var ground := _sample.get_auto_material_sample(profile)
	if not ground:
		return _failure("Cannot prepare the terrain texture sets.")
	if _terrain_mesh.material_override != ground:
		_terrain_mesh.material_override = ground
	_profile = profile
	return {"ok": true}


func _reset_view(request: Dictionary) -> void:
	var pose: Array = CAMERAS.get(request.get("view", "overview"), CAMERAS.overview)
	var pivot: Vector3 = pose[0]
	var axis: Vector3 = pose[1]
	var distance: float = pose[2]
	var aspect := float(root.size.x) / maxf(root.size.y, 1)
	if pose == CAMERAS.overview:
		var frame := Basis.looking_at(-axis.normalized(), Vector3.UP).transposed()
		var tangent := tan(deg_to_rad(22.0))
		for x in [-36.0, 36.0]:
			for z in [-36.0, 36.0]:
				var point := frame * (Vector3(x, -2.2, z) - pivot)
				var span := maxf(absf(point.x) / maxf(aspect, 0.1), absf(point.y))
				distance = maxf(distance, point.z + 1.1 * span / tangent)
	_camera.set_perspective(44.0, 0.045, 1200.0)
	_camera.look_at_from_position(pivot + axis.normalized() * distance, pivot)
	_navigation.adopt_view(pivot, distance * 0.72)


func _height(x: float, z: float) -> float:
	var grain := _noise.get_noise_2d(x, z)
	var ridge := _noise.get_noise_2d(x * 0.54 + 70, z * 0.54 + 23)
	# A broken escarpment, a long shoulder through the 28–41 degree
	# transition band, a gentle apron and a shallow bank at sea level.
	var mesa := Vector2((x + 10.0 + ridge * 3.2) / 18.0, (z + 10.0) / 16.0).length()
	var peak := 18.4 * (1.0 - smoothstep(0.29, 1.09, mesa + grain * 0.105 + ridge * 0.09))
	# Short shelves cut the cliff at different angles for the strata rule.
	peak += smoothstep(1.0, 6.0, peak) * (0.32 * sin(peak * 1.5 + ridge * 4.0) + ridge * 2.4)
	var spur := Vector2((x - 10.0) / 18.0, (z + 7.0 - ridge * 1.1) / 21.0).length()
	var slope := 11.6 * (1.0 - smoothstep(0.0, 1.07, spur + grain * 0.024))
	var cut := Vector2((x + 15.0) / 12.0, (z - 6.0) / 8.5).length()
	var ledge := 4.0 * (1.0 - smoothstep(0.1, 1.0, cut + grain * 0.08))
	var ground := 1.05 + ridge * 0.75 + grain * 0.24
	ground += maxf(peak, slope) + ledge + grain * 0.95 * smoothstep(3, 15, peak)
	var bank := z + 2.8 * sin(x * 0.18) + grain * 1.6
	ground -= 1.0 * smoothstep(14, 27, bank)
	var hill := Vector2((x - 18.0) / 10.0, (z - 9.0) / 7.0).length()
	ground += 2.2 * (1.0 - smoothstep(0.08, 1.1, hill + grain * 0.18))
	ground = maxf(0.0, ground)
	var border := maxf(absf(x), absf(z))
	return lerpf(ground, 0.0, smoothstep(28, 34, border + ridge * 1.8))


func _landform() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	var side := SEGMENTS + 1
	vertices.resize(side * side)
	normals.resize(side * side)
	uv.resize(side * side)
	indices.resize(SEGMENTS * SEGMENTS * 6)
	for j in side:
		var z := float(j) * STEP - SIZE * 0.5
		for i in side:
			var x := float(i) * STEP - SIZE * 0.5
			var index := j * side + i
			vertices[index] = Vector3(x, _height(x, z), z)
			uv[index] = Vector2(x, z)
	for j in side:
		for i in side:
			var index := j * side + i
			var dx := vertices[index + int(i < SEGMENTS)] - vertices[index - int(i > 0)]
			var dz := vertices[index + side * int(j < SEGMENTS)] - vertices[index - side * int(j > 0)]
			normals[index] = dz.cross(dx).normalized()
			if i == SEGMENTS or j == SEGMENTS:
				continue
			var k := (j * SEGMENTS + i) * 6
			indices[k] = index
			indices[k + 1] = index + 1
			indices[k + 2] = index + side
			indices[k + 3] = index + side
			indices[k + 4] = index + 1
			indices[k + 5] = index + side + 1
	var buffers := []
	buffers.resize(Mesh.ARRAY_MAX)
	buffers[Mesh.ARRAY_VERTEX] = vertices
	buffers[Mesh.ARRAY_NORMAL] = normals
	buffers[Mesh.ARRAY_TEX_UV] = uv
	buffers[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, buffers)
	return mesh


func _finalize() -> void:
	if is_instance_valid(_sample):
		_sample.free()
