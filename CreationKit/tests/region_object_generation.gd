extends SceneTree

# DreadEngine.exe --headless --path DreadOrigin --script res://CreationKit/tests/region_object_generation.gd
# In-memory synthetic fixtures only. Add -- --benchmark for a 4-cell timing.
const Objects := preload("../bridge/region_object_generation.gd")
const WORLD := Rect2(-48, -32, 96, 64)
const BOX := [[-48, -32], [48, -32], [48, 32], [-48, 32]]
const SIZE := Vector2i(193, 129)
const TREE := "res://fixtures/tree.tscn"
const SHRUB := "res://fixtures/shrub.tscn"
const STONE := "res://fixtures/stone.tscn"
const GRASS := "res://fixtures/grass.tres"
const SOIL := "res://fixtures/soil.tres"

var _failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failed = true
		push_error(message)


func _row() -> Dictionary:
	return {"id": "test", "seed": -17, "points": BOX, "objects_enabled": true, "terrain_enabled": false,
			"objects": [{"asset": TREE, "density": 100.0, "radius": 4.0, "yaw": 0.0, "scale_variance": 0.0}]}


func _field(bounds: Rect2, grade := 0.0) -> Dictionary:
	var n := Vector2i(bounds.size) + Vector2i.ONE
	var values := PackedFloat32Array()
	for z in range(-1, n.y + 1):
		for x in range(-1, n.x + 1):
			values.append(7.5 + grade * (bounds.position.x + x))
	return {"size": n, "heights": values}


func _generate(rows: Array, area := WORLD, resolution := SIZE, slope := 0.0) -> Dictionary:
	var field := _field(area, slope)
	var result := StreamingWorld.generate_region_textures(rows, area, field.heights, field.size, resolution)
	_check(result.ok, "Native landscape generation failed.")
	var answer := Objects.generate(rows, area, field, result, resolution)
	answer.paint = result
	return answer


func _positions(items: Array) -> Array:
	var positions := []
	for t: Transform3D in items:
		positions.append(t.origin)
	positions.sort()
	return positions


func _distribution() -> void:
	var row := _row()
	var r := _generate([row])
	_check(r.ok and r.batches.has(TREE), "Missing root objects.")
	if not r.ok or not r.batches.has(TREE):
		return
	var trees: Array = r.batches[TREE]
	_check(trees.size() > 15 and trees.size() <= 96 and trees.is_typed(), "Wrong placement density or untyped transforms.")
	for i in trees.size():
		var t: Transform3D = trees[i]
		_check(t.origin.y == 7.5 and t.basis == Basis.IDENTITY, "Unexpected flat-ground transform.")
		for j in i:
			_check(t.origin.distance_to(trees[j].origin) >= 8.0, "Sum of exclusion radii failed.")
	var worker := Thread.new()
	worker.start(_generate.bind([row]))
	var repeat: Dictionary = worker.wait_to_finish()
	_check(repeat.batches == r.batches, "Another worker changed deterministic placement.")
	var east := _generate([row], Rect2(-7, -32, 55, 64))
	var west := _generate([row], Rect2(-48, -32, 41, 64))
	_check(_positions(west.batches[TREE] + east.batches[TREE]) == _positions(trees), "Partition seam changed the world lattice.")
	row.areas = [BOX]
	_check(_generate([row]).batches == r.batches, "Overlapping contours doubled the placements.")
	row.seed += 1
	_check(_generate([row]).batches != r.batches, "Seed changes had no effect.")
	row.enabled = false
	_check(_generate([row]).batches.is_empty(), "A disabled region placed objects.")
	row.enabled = true
	row.objects[0].enabled = false
	_check(_generate([row]).batches.is_empty(), "A disabled object rule placed objects.")
	row.objects[0].enabled = true
	row.objects[0].density = 0.0
	_check(_generate([row]).batches.is_empty(), "Zero density placed objects.")
	row.objects[0].radius = 0.1
	row.objects[0].density = 0.1
	var sparse := _generate([row])
	_check(sparse.ok and sparse.batches.get(TREE, []).size() > 50 and sparse.batches[TREE].size() < 260, "Fractional density failed.")
	row.objects[0].clustering = 100.0
	_check(_generate([row]).batches != sparse.batches, "Clustering had no effect.")


func _exclusion() -> void:
	var row := _row()
	row.objects[0].scale_variance = 50.0
	row.objects[0].clustering = 75.0
	var full := _generate([row])
	var west := _generate([row], Rect2(-48, -32, 57, 64))
	var east := _generate([row], Rect2(9, -32, 39, 64))
	_check(_positions(west.batches[TREE] + east.batches[TREE]) == _positions(full.batches[TREE]),
			"Random scale broke exclusion across a seam.")
	row.objects.append({"asset": SHRUB, "radius": 1.5, "density": 70.0, "scale_variance": 30.0})
	var placed := _generate([row])
	_check(placed.batches.size() == 2 and placed.batches[TREE] == full.batches[TREE], "Second species changed first priority.")
	var points: Array[Vector3] = []
	var radii: Array[float] = []
	for rule: Dictionary in row.objects:
		for t: Transform3D in placed.batches.get(rule.asset, []):
			var radius: float = t.basis.x.length() * rule.radius
			for i in points.size():
				_check(t.origin.distance_to(points[i]) + 0.0001 >= radii[i] + radius, "Scaled object radii overlap.")
			points.append(t.origin)
			radii.append(radius)


func _hierarchy() -> void:
	var row := _row()
	row.objects.append({"asset": SHRUB, "parent": 0, "parent_radius": 2.0, "radius": 1.5, "density": 100.0})
	row.objects.append({"asset": STONE, "parent": 1, "parent_radius": 0.5, "radius": 1.0, "density": 100.0})
	var r := _generate([row])
	for pair in [[TREE, SHRUB, 2.0], [SHRUB, STONE, 0.5]]:
		var parents: Array = r.batches.get(pair[0], [])
		var children: Array = r.batches.get(pair[1], [])
		_check(not parents.is_empty() and not children.is_empty(), "Lost a generation of child objects.")
		for child: Transform3D in children:
			_check(parents.any(func(p: Transform3D) -> bool: return p.origin.distance_to(child.origin) <= pair[2] + 0.0001),
					"Child outside parent reach.")
	row.objects[0].enabled = false
	_check(_generate([row]).batches.is_empty(), "Orphaned child objects.")
	row.objects[0].enabled = true
	row.objects[1].parent_radius = 256.0
	row.objects[1].radius = 0.1
	_check(not _generate([row]).ok, "Pathological child count was not rejected.")
	row.objects[1].parent = 1
	_check(not _generate([row]).ok, "Parent cycle was accepted.")


func _priority() -> void:
	var low := _row()
	var high := _row()
	high.priority = 12
	high.id = "higher"
	high.objects[0].asset = SHRUB
	var r := _generate([high, low])
	_check(r.batches.has(SHRUB) and not r.batches.has(TREE), "Higher priority did not override lower priority.")
	high.priority = 0
	_check(_generate([high, low]).batches.keys() == [TREE], "Equal priority did not follow native row order.")
	high.points = [[-20, -32], [0, -32], [0, 32], [-20, 32]]
	high.objects[0].radius = 1.0
	var hard := _generate([high])
	high.falloff = 10.0
	var soft := _generate([high])
	_check(soft.batches[SHRUB].size() > hard.batches[SHRUB].size(), "Outer falloff is missing.")
	for t: Transform3D in soft.batches[SHRUB]:
		_check(t.origin.x >= -30 and t.origin.x <= 10, "Placement outside region transition.")


func _terrain() -> void:
	var row := _row()
	var rule: Dictionary = row.objects[0]
	rule.slope_min = 44.0
	rule.slope_max = 46.0
	rule.align = true
	rule.sink = 0.25
	rule.height_min = 0.0
	rule.height_max = 20.0
	_check(_generate([row]).batches.is_empty(), "Slope filter ignored.")
	var r := _generate([row], WORLD, SIZE, 1.0)
	_check(r.batches.has(TREE), "Slope filter rejected a 45-degree plane.")
	for t: Transform3D in r.batches.get(TREE, []):
		_check(is_equal_approx(t.origin.y, 7.25 + t.origin.x) and t.origin.y >= -0.25 and t.origin.y <= 19.75,
				"Height limits or sink incorrect.")
		_check(t.basis.y.is_equal_approx(Vector3(-1, 1, 0).normalized()), "Alignment does not match the terrain normal.")
	rule.scale_variance = 20.0
	rule.sink_variance = 0.5
	rule.yaw = 90.0
	var changed := _generate([row], WORLD, SIZE, 1.0)
	_check(changed.batches != r.batches, "Missing transform variation.")
	for t: Transform3D in changed.batches[TREE]:
		_check(t.basis.y.length() >= 0.8 and t.basis.y.length() <= 1.2 and absf(t.origin.y - (7.25 + t.origin.x)) <= 0.5,
				"Transform variation exceeded authored limits.")


func _ground() -> void:
	var row := _row()
	row.objects[0].surface = GRASS
	_check(_generate([row]).batches.is_empty(), "Missing material filter accepted a placement.")
	row.terrain_enabled = true
	row.textures = [{"material": GRASS, "height_max": 7.5}]
	var clean := _generate([row], WORLD, SIZE, 1.0)
	_check(clean.batches.has(TREE), "No filtered placements.")
	for t: Transform3D in clean.batches.get(TREE, []):
		_check(t.origin.x <= 0.5, "Accepted placement beyond required surface.")
	row.objects[0].ground = SOIL
	row.objects[0].ground_radius = 2.0
	var generated := _generate([row], WORLD, SIZE, 1.0)
	_check(generated.ok and generated.batches == clean.batches, "Footprints changed their own placement.")
	var paint: Dictionary = generated.paint
	_check(paint.uv == clean.paint.uv and paint.paths.size() == 2, "Native UV or ground material missing.")
	if paint.paths.size() != 2:
		return
	var grass: PackedByteArray = paint.weights[0].get_data()
	var soil: PackedByteArray = paint.weights[1].get_data()
	var visible := false
	for i in soil.size():
		visible = visible or soil[i] > 128
		_check(grass[i] + soil[i] <= 255, "Footprint exceeded weight budget.")
		if i % SIZE.x <= 96:
			_check(grass[i] + soil[i] == 255, "Footprint lost full coverage.")
		if i % SIZE.x == 0 or i % SIZE.x == SIZE.x - 1:
			_check(soil[i] == 0, "Discontinuous edge stamp.")
	_check(visible, "Footprints have no visible coverage.")
	row.objects[0].surface = ""
	row.terrain_enabled = false
	var empty := _generate([row])
	_check(empty.ok and empty.paint.paths.size() == 1 and empty.paint.paths[0] == SOIL, "Missing ground on texture-free terrain.")
	row.objects[0].ground_radius = 0.1
	var subpixel := _generate([row])
	var texture: Image = subpixel.paint.weights[0]
	for t: Transform3D in subpixel.batches[TREE]:
		var pixel := Vector2i(((Vector2(t.origin.x, t.origin.z) - WORLD.position) * 2.0).round())
		if pixel.x in range(1, SIZE.x - 1) and pixel.y in range(1, SIZE.y - 1):
			_check(texture.get_pixelv(pixel).r8 > 0, "A sub-texel footprint disappeared.")
	row.objects[0].ground_radius = 64.0
	var over := _generate([row], WORLD, Vector2i(1025, 1025))
	_check(not over.ok and over.paint.paths.is_empty(), "Oversize footprints changed input masks.")


func _benchmark() -> void:
	var area := Rect2(-125, -125, 250, 250)
	var row := _row()
	row.points = [[-125, -125], [125, -125], [125, 125], [-125, 125]]
	row.objects[0].merge({"density": 30.0, "scale_variance": 15.0, "yaw": 180.0, "align": true, "clustering": 50.0}, true)
	var field := _field(area)
	for intervals: int in [512, 2048]:
		var resolution := Vector2i.ONE * (intervals + 1)
		var base := StreamingWorld.generate_region_textures([row], area, field.heights, field.size, resolution)
		for i in 6:
			var image := Image.create_empty(intervals + 1, intervals + 1, false, Image.FORMAT_R8)
			image.fill(Color(1.0 if i == 0 else 0.0, 0, 0))
			base.paths.append("res://material%d.tres" % i)
			base.weights.append(image)
		for ground: String in ["", SOIL]:
			row.objects[0].ground = ground
			var start := Time.get_ticks_usec()
			var generated := Objects.generate([row], area, field, base, resolution)
			_check(generated.ok, "4-cell benchmark failed.")
			print("250x250m, ", intervals + 1, " samples, ground ", not ground.is_empty(), " -> ",
					generated.batches[TREE].size(), " in ", (Time.get_ticks_usec() - start) / 1000.0, " ms")


func _run() -> void:
	if OS.get_cmdline_user_args().has("--benchmark"):
		_benchmark()
	var started := Time.get_ticks_msec()
	_distribution()
	_exclusion()
	_hierarchy()
	_priority()
	_terrain()
	_ground()
	if not _failed:
		print("Region objects: placement, seams, sparse density, priority, hierarchy, ground and limits PASS (%d ms)" % (Time.get_ticks_msec() - started))
	quit(1 if _failed else 0)
