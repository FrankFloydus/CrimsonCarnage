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


func _clusters() -> void:
	var row := _row()
	var rule: Dictionary = row.objects[0]
	rule.radius = 0.49
	rule.density = 100.0
	var empty := []
	for strength in [0.0, 85.2, 100.0]:
		rule.clustering = strength
		var generated := _generate([row])
		var trees: Array = generated.batches[TREE]
		var occupied := {}
		for pose: Transform3D in trees:
			var local := Vector2(pose.origin.x, pose.origin.z) - WORLD.position
			occupied[Vector2i((local / 4.0).floor())] = true
		var clearings := 24 * 16 - occupied.size()
		print("Clustering ", strength, "%, shrubs ", trees.size(), ", empty 4m squares ", clearings, "/384")
		empty.append(clearings)
		if strength == 100.0:
			var west := _generate([row], Rect2(-48, -32, 41, 64))
			var east := _generate([row], Rect2(-7, -32, 55, 64))
			_check(_positions(west.batches[TREE] + east.batches[TREE]) == _positions(trees), "Clustering changed at a partition boundary.")
			_check(trees.size() > 350 and _generate([row]).batches == generated.batches, "Clustering emptied the region or changed on replay.")
	_check(empty[1] > empty[0] + 30 and empty[2] > empty[0] + 50, "High-density clustering did not create clearings.")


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
	_check(not clean.paint.has("underpaint"), "A rule without ground paint retained a second landscape.")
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
	_check(paint.has("underpaint") and paint.underpaint.paths == clean.paint.paths \
			and paint.underpaint.weights.size() == 1 and paint.underpaint.weights[0].get_data() == clean.paint.weights[0].get_data(),
			"Stamping changed the source used to restore generated terrain.")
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
	_check(empty.paint.has("underpaint") and empty.paint.underpaint.paths.is_empty() and empty.paint.underpaint.weights.is_empty(),
			"Missing empty underpaint for a footprint directly over the base.")
	row.objects[0].ground_radius = 0.1
	var subpixel := _generate([row])
	var texture: Image = subpixel.paint.weights[0]
	for t: Transform3D in subpixel.batches[TREE]:
		var pixel := Vector2i(((Vector2(t.origin.x, t.origin.z) - WORLD.position) * 2.0).round())
		if pixel.x in range(1, SIZE.x - 1) and pixel.y in range(1, SIZE.y - 1):
			_check(texture.get_pixelv(pixel).r8 > 0, "A sub-texel footprint disappeared.")
	row.objects[0].ground_radius = 64.0
	var over := _generate([row], WORLD, Vector2i(1025, 1025))
	_check(over.ok and over.paint.paths.has(SOIL) and over.paint.has("underpaint"),
			"A supported 64 m radius must not reject the entire preview.")
	if over.ok:
		_check(over.paint.weights[0].get_pixel(512, 512).r > 0.9, "Large overlapping footprints failed to cover the center.")


func _ground_controls() -> void:
	var row := _row()
	var rule: Dictionary = row.objects[0]
	rule.merge({"ground": SOIL, "ground_radius": 2.0})
	var original := _generate([row])
	var disk: PackedByteArray = original.paint.weights[0].get_data()
	for field: String in Objects.GROUND_FIELDS:
		rule[field] = Objects.GROUND_FIELDS[field][0]
	var defaults := _generate([row])
	_check(defaults.paint.weights[0].get_data() == disk, "Explicit defaults changed the legacy disk.")
	rule.ground_opacity = 0.0
	var hidden := _generate([row])
	_check(hidden.ok and hidden.batches == original.batches and hidden.paint.weights.is_empty() \
			and not hidden.paint.has("underpaint"), "Zero opacity left a footprint or changed placements.")
	rule.ground_opacity = 25.0
	rule.ground_falloff = 0.0
	var hard := _generate([row])
	var hard_pixels: PackedByteArray = hard.paint.weights[0].get_data()
	_check(hard_pixels.has(64), "Hard-edged patch did not reach 25% coverage.")
	for value in hard_pixels:
		_check(value <= 64, "Opacity exceeded the cap on non-overlapping patches.")
	rule.ground_opacity = 100.0
	var solid := _generate([row])
	var solid_pixels: PackedByteArray = solid.paint.weights[0].get_data()
	_check(solid_pixels != disk and solid_pixels.has(255), "Zero falloff did not produce a solid core.")
	rule.ground_falloff = 100.0
	for field: String in ["ground_radius_variance", "ground_offset_variance", "ground_edge_noise"]:
		rule[field] = 80.0
		var changed := _generate([row])
		_check(changed.ok and changed.batches == original.batches and changed.paint.weights[0].get_data() != disk,
				"%s must change only the footprint." % field)
		rule[field] = 0.0
	rule.merge({"ground_radius_variance": 35.0, "ground_offset_variance": 40.0, "ground_edge_noise": 85.0,
			"ground_noise_scale": 0.65, "ground_falloff": 45.0}, true)
	var noisy := _generate([row])
	var replay := _generate([row])
	var pixels: PackedByteArray = noisy.paint.weights[0].get_data()
	_check(noisy.batches == original.batches and replay.batches == noisy.batches and replay.paint.weights[0].get_data() == pixels,
			"Footprint variation changed placements or was not reproducible.")
	rule.ground_noise_scale = 3.0
	_check(_generate([row]).paint.weights[0].get_data() != pixels, "Noise scale had no effect.")
	rule.ground_noise_scale = 0.0
	var invalid := _generate([row])
	_check(not invalid.ok and invalid.paint.weights.is_empty(), "Invalid noise scale changed masks.")


func _large_footprints() -> void:
	var area := Rect2(-125, -125, 250, 250)
	var size := Vector2i(2049, 2049)
	var row := _row()
	row.points = [[-125, -125], [125, -125], [125, 125], [-125, 125]]
	var rule: Dictionary = row.objects[0]
	rule.merge({"density": 30.0, "radius": 1.55, "ground": SOIL, "ground_radius": 64.0,
			"ground_radius_variance": 35.1, "ground_noise_scale": 0.13}, true)
	var field := _field(area)
	var source := StreamingWorld.generate_region_textures([row], area, field.heights, field.size, size)
	for i in 6:
		var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_R8)
		if i == 0:
			image.fill(Color.WHITE)
		source.paths.append("res://material%d.tres" % i)
		source.weights.append(image)
	rule.surface = source.paths[0]
	var previous := {}
	for amount in [0.0, 85.0]:
		rule.ground_edge_noise = amount
		var copy := source.duplicate()
		var start := Time.get_ticks_usec()
		var placement := Objects.generate([row], area, field, copy, size)
		if not placement.ok:
			_check(false, "Dense large-radius generation failed: %s" % placement.error)
			return
		print("250x250m 2049 samples, 64m radius, 35.1% variation, noise ", amount, "%, ",
				placement.batches[TREE].size(), " trees: ", (Time.get_ticks_usec() - start) / 1000.0, " ms")
		_check(previous.is_empty() or previous == placement.batches, "Noise moved a tree.")
		previous = placement.batches
		_check(copy.weights.size() == 7 and copy.weights[-1].get_pixel(1024, 1024).r > 0.7,
				"Large radius still produced isolated patches.")
		_check(source.weights[0].get_pixel(1024, 1024).r == 1.0, "Stamp wrote to source.")
	# Isolate one tree to measure metres and the profile independently of overlap.
	var worker := Objects.Scatter.new()
	worker.bounds = area
	var center := Vector2.ZERO
	worker.stamps.append({"point": center, "radius": 64.0, "path": SOIL, "opacity": 1.0,
			"falloff": 1.0, "amplitude": 0.0, "noise": null})
	var single := source.duplicate()
	_check(worker.paint(single, size).is_empty(), "Isolated footprint rejected.")
	if single.weights.size() == 7:
		var disk: Image = single.weights[-1]
		var halfway := disk.get_pixel(1024 + roundi(32.0 * 2048 / 250.0), 1024).r
		var outside := disk.get_pixel(1024 + roundi(65.0 * 2048 / 250.0), 1024).r
		_check(absf(halfway - 0.5) < 0.01 and is_zero_approx(outside), "Wrong metric radius.")
		print("Single disk at 0, 32, 65m: ", [disk.get_pixel(1024, 1024).r, halfway, outside])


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
		_large_footprints()
	var started := Time.get_ticks_msec()
	_distribution()
	_clusters()
	_exclusion()
	_hierarchy()
	_priority()
	_terrain()
	_ground()
	_ground_controls()
	if not _failed:
		print("Region objects: placement, seams, sparse density, priority, hierarchy, ground and limits PASS (%d ms)" % (Time.get_ticks_msec() - started))
	quit(1 if _failed else 0)
