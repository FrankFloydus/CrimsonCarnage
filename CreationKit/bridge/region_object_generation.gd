extends RefCounted

# One isolated worker per streaming partition. All placement seeds are world
# coordinates or parent seeds, never a shared RNG sequence or a partition ID.
const MAX_RULES := 32
const MAX_INSTANCES := 32768
const MAX_CANDIDATES := 262144
const MAX_CHECKS := 4000000
const MAX_STAMP_WORK := 12000000
const MAX_MASK_BYTES := 384 * 1024 * 1024


static func generate(rows: Array, bounds: Rect2, field: Dictionary, result: Dictionary, resolution: Vector2i) -> Dictionary:
	var worker := Scatter.new()
	var error := worker.prepare(rows, bounds, field, result, resolution)
	if error.is_empty():
		error = worker.place()
	if error.is_empty() and not worker.stamps.is_empty():
		error = worker.paint(result, resolution)
	if not error.is_empty():
		return {"ok": false, "error": error}
	return {"ok": true, "batches": worker.batches}


class Outline:
	var polygon := PackedVector2Array()
	var box: Rect2
	var edge: Curve2D

	func prepare(points: Variant, fade: float) -> bool:
		if not (points is Array or points is PackedVector2Array) or points.size() < 3 or points.size() > 512:
			return false
		for p: Variant in points:
			if p is Vector2:
				polygon.append(p)
			elif p is Array and p.size() == 2:
				polygon.append(Vector2(p[0], p[1]))
			else:
				return false
			if not polygon[-1].is_finite():
				return false
			box = box.expand(polygon[-1]) if polygon.size() > 1 else Rect2(polygon[0], Vector2.ZERO)
		if not box.has_area():
			return false
		if fade > 0.0:
			# Straight segments only. Keep the exact vertices and use the native
			# nearest-point loop rather than iterating the boundary per candidate.
			edge = Curve2D.new()
			edge.bake_interval = box.size.length() + 1.0
			for p in polygon:
				edge.add_point(p)
			if polygon[-1] != polygon[0]:
				edge.add_point(polygon[0])
			box = box.grow(fade)
		return true


class Region:
	var shapes: Array[Outline] = []
	var box: Rect2
	var rules: Array = []
	var fade: float
	var priority: int
	var order: int
	var seed: int

	func coverage(at: Vector2) -> float:
		var nearest := fade
		for shape in shapes:
			if not shape.box.has_point(at):
				continue
			if Geometry2D.is_point_in_polygon(at, shape.polygon):
				return 1.0
			if shape.edge:
				nearest = minf(nearest, at.distance_to(shape.edge.get_closest_point(at)))
		return 1.0 - smoothstep(0.0, fade, nearest) if nearest < fade else 0.0


class Anchor:
	var point: Vector2
	var radius: float
	var seed: int
	var parent: Anchor
	var scale: float
	var rejected := false


class Scatter:
	var bounds: Rect2
	var stride: int
	var padding: int
	var heights: PackedFloat32Array
	var samples_per_metre: Vector2
	var masks := {}
	var regions: Array[Region] = []
	var batches := {}
	var stamps: Array[Dictionary] = []
	var random := RandomNumberGenerator.new()
	var grid := {}
	var bucket := 0.1
	var candidates := MAX_CANDIDATES
	var checks := MAX_CHECKS
	var instances := 0
	var error := ""

	func prepare(rows: Array, area: Rect2, field: Dictionary, result: Dictionary, resolution: Vector2i) -> String:
		bounds = area
		for index in rows.size():
			var row: Dictionary = rows[index]
			if not row.get("enabled", true) or not row.get("objects_enabled", false):
				continue
			var region := Region.new()
			if not row.get("objects", []) is Array or row.get("objects", []).size() > MAX_RULES:
				return "A region can have at most %d object rules." % MAX_RULES
			region.rules = row.get("objects", [])
			region.fade = row.get("falloff", 0.0)
			region.priority = row.get("priority", 0)
			region.order = index
			region.seed = int(row.get("seed", 0)) ^ str(row.get("id", "")).hash()
			if not is_finite(region.fade) or region.fade < 0.0 or not row.get("areas", []) is Array or row.get("areas", []).size() >= 128:
				return "Invalid object region boundary or falloff."
			for points: Variant in [row.get("points", [])] + row.get("areas", []):
				var shape := Outline.new()
				if not shape.prepare(points, region.fade):
					return "Finish the object region boundary before generating."
				if shape.box.intersects(bounds):
					region.box = region.box.merge(shape.box) if not region.shapes.is_empty() else shape.box
					region.shapes.append(shape)
			if region.shapes.is_empty():
				continue
			var active := false
			for i in region.rules.size():
				var rule: Dictionary = region.rules[i]
				var radius := float(rule.get("radius", 4.0))
				var reach := float(rule.get("parent_radius", 6.0))
				var stamp := float(rule.get("ground_radius", 1.0))
				var parent := int(rule.get("parent", -1))
				var density := float(rule.get("density", 30.0))
				if parent < -1 or parent >= i or not (radius >= 0.1 and radius <= 128.0 and reach >= 0.1 and reach <= 256.0 \
						and stamp >= 0.1 and stamp <= 64.0 and density >= 0.0 and density <= 100.0):
					return "Invalid object parent, density or radius."
				if rule.get("enabled", true) and density > 0:
					if str(rule.get("asset", "")).is_empty():
						return "Choose an asset for each enabled object rule."
					bucket = maxf(bucket, 2.0 * radius * (1.0 + float(rule.get("scale_variance", 15.0)) * 0.01))
					active = true
			if active:
				regions.append(region)
		if regions.is_empty():
			return ""
		var size: Vector2i = field.get("size", Vector2i.ZERO)
		heights = field.get("heights", PackedFloat32Array())
		if size.x < 2 or size.y < 2 or not area.is_finite() or not area.has_area() or resolution.x < 2 or resolution.y < 2:
			return "Invalid landscape dimensions for object generation."
		padding = 1 if heights.size() == (size.x + 2) * (size.y + 2) else 0
		stride = size.x + 2 * padding
		if heights.size() != stride * (size.y + 2 * padding):
			return "Invalid height samples for object generation."
		samples_per_metre = Vector2(size - Vector2i.ONE) / bounds.size
		if not result.get("ok", true) or result.paths.size() != result.weights.size():
			return "Invalid landscape weights for object generation."
		for i in result.paths.size():
			var image: Image = result.weights[i]
			if not image or image.get_size() != resolution or image.get_format() != Image.FORMAT_R8:
				return "Expected generated R8 landscape weights."
			masks[result.paths[i]] = image
		regions.sort_custom(func(a: Region, b: Region) -> bool:
			return a.priority > b.priority if a.priority != b.priority else a.order > b.order)
		return ""

	func place() -> String:
		for region in regions:
			# Walk each whole branch before the next root, so a later root
			# cannot occupy the space around an earlier parent's children.
			for i in region.rules.size():
				if region.rules[i].get("parent", -1) == -1:
					_branch(region, i, [])
					if not error.is_empty():
						return error
		return ""

	func _branch(region: Region, index: int, parents: Array[Anchor]) -> void:
		var rule: Dictionary = region.rules[index]
		var density := float(rule.get("density", 30.0)) * 0.01
		var surface: String = rule.get("surface", "")
		if not rule.get("enabled", true) or density == 0.0 or (not surface.is_empty() and not masks.has(surface)):
			return
		var seed := hash(Vector2i(region.seed ^ str(rule.asset).hash(), index))
		var radius := float(rule.get("radius", 4.0))
		var pitch := radius * 2.0
		var children: Array[Anchor] = []
		var clustering := float(rule.get("clustering", 0.0)) * 0.01
		if parents.is_empty():
			_roots(region, rule, seed, density, clustering, children)
			if not error.is_empty():
				return
		else:
			var reach := float(rule.get("parent_radius", 6.0))
			var count := maxi(1, roundi(PI * reach * reach / (pitch * pitch)))
			if not _budget(count * parents.size()):
				return
			for parent in parents:
				var center := Vector2.from_angle(float(parent.seed ^ seed) * (TAU / 4294967296.0)) * 0.65
				for n in count:
					var child_seed := hash(Vector3i(parent.seed, n, seed))
					random.seed = child_seed
					if random.randf() >= density:
						continue
					var offset := Vector2.from_angle(random.randf() * TAU) * sqrt(random.randf())
					var point := parent.point + offset.lerp(center, clustering * 0.65) * reach
					_sample(region, rule, _anchor(rule, point, child_seed, parent), children)
					if not error.is_empty():
						return
		if not children.is_empty():
			for i in range(index + 1, region.rules.size()):
				if region.rules[i].get("parent", -1) == index:
					_branch(region, i, children)
					if not error.is_empty():
						return

	func _anchor(rule: Dictionary, point: Vector2, seed: int, parent: Anchor = null) -> Anchor:
		var candidate := Anchor.new()
		candidate.point = point
		candidate.parent = parent
		candidate.seed = seed
		candidate.scale = 1.0 + float(rule.get("scale_variance", 15.0)) * 0.01 * random.randf_range(-1.0, 1.0)
		candidate.radius = float(rule.get("radius", 4.0)) * candidate.scale
		return candidate

	func _roots(region: Region, rule: Dictionary, seed: int, density: float, clustering: float, accepted: Array[Anchor]) -> void:
		# Coalesce sparse candidates while retaining the expected count
		# area / (2R)^2 * density, even for fractional percentages.
		var step := maxf(1.0, floorf(sqrt(0.5 / density)))
		var pitch := float(rule.get("radius", 4.0)) * 2.0 * step
		density *= step * step
		var seen := {}
		var proposals := {}
		# A maximum-size candidate occupies less than one pitch on each
		# side. Include two neighbouring grid cells even beyond this job's
		# terrain so that spacing across a seam is independent of job order.
		var margin := 2 if step == 1.0 and rule.get("scale_variance", 15.0) > 0 else 1
		var offset := Vector2i(seed % 4, (seed >> 2) % 4)
		for shape in region.shapes:
			var active := shape.box.intersection(bounds)
			var first := Vector2i((active.position / pitch).floor()) - Vector2i.ONE * margin
			var end := Vector2i((active.end / pitch).ceil()) + Vector2i.ONE * margin
			if not _budget((end.x - first.x) * (end.y - first.y)):
				return
			for z in range(first.y, end.y):
				for x in range(first.x, end.x):
					var key := Vector2i(x, z)
					if region.shapes.size() > 1:
						if seen.has(key):
							continue
						seen[key] = true
					var cell_seed := hash(Vector3i(x, z, seed))
					random.seed = cell_seed
					if random.randf() >= density:
						continue
					var jitter := Vector2(random.randf() - 0.5, random.randf() - 0.5)
					if clustering > 0.0:
						# Bias neighbours of this species towards a shared local
						# centre, retaining jitter even at 100% clustering.
						var local := Vector2(key + offset).posmod(4.0)
						var direction := (Vector2(1.5, 1.5) - local).normalized()
						jitter = jitter.lerp(direction * 0.36 + jitter * 0.28, clustering)
					var point := (Vector2(key) + Vector2(0.5, 0.5) + jitter) * pitch
					var candidate := _anchor(rule, point, cell_seed)
					# Pairwise seeded priority, not first partition to finish.
					# A rejected point can still block a lower-ranked neighbour.
					for j in range(z - margin, z + margin + 1):
						for i in range(x - margin, x + margin + 1):
							var other: Anchor = proposals.get(Vector2i(i, j))
							if not other:
								continue
							var separation := candidate.radius + other.radius
							if point.distance_squared_to(other.point) < separation * separation:
								if candidate.seed > other.seed:
									candidate.rejected = true
								else:
									other.rejected = true
					proposals[key] = candidate
		var first_rule := grid.is_empty()
		for item: Anchor in proposals.values():
			if not item.rejected and bounds.has_point(item.point):
				_sample(region, rule, item, accepted, first_rule)
				if not error.is_empty():
					return

	func _budget(count: int) -> bool:
		candidates -= count
		if candidates < 0:
			error = "Too many object candidates. Increase Radius, lower Density or reduce Parent radius."
			return false
		return true

	func _coverage(region: Region, point: Vector2) -> float:
		var nearby := region.box.has_point(point)
		checks -= region.shapes.size() if nearby else 1
		if checks < 0:
			error = "Too many overlapping object regions. Reduce density or simplify region boundaries."
			return 0.0
		return region.coverage(point) if nearby else 0.0

	func _sample(region: Region, rule: Dictionary, anchor: Anchor, accepted: Array[Anchor], first_rule := false) -> void:
		# Half-open partition ownership also handles a candidate exactly on a seam.
		var point := anchor.point
		if not bounds.has_point(point):
			return
		random.seed = anchor.seed ^ 0x7f4a7c15
		var chance := _coverage(region, point)
		if chance <= 0.0:
			return
		for other in regions:
			if other == region:
				break
			chance *= 1.0 - _coverage(other, point)
			if chance <= 0.0 or not error.is_empty():
				return
		var mask: Image = masks.get(rule.get("surface", ""))
		if mask:
			chance *= _weight(mask, (point - bounds.position) / bounds.size)
		if chance <= 0.0 or random.randf() >= chance:
			return
		if not first_rule and _occupied(point, anchor.radius, anchor.parent):
			return
		var normal := Vector3.UP
		var uv := (point - bounds.position) * samples_per_metre + Vector2.ONE * padding
		var h := _height(uv)
		if not is_finite(h) or h < rule.get("height_min", -1000000.0) or h > rule.get("height_max", 1000000.0):
			return
		var low := float(rule.get("slope_min", 0.0))
		var high := float(rule.get("slope_max", 90.0))
		if rule.get("align", false) or low > 0.0 or high < 90.0:
			var left := maxf(0.0, uv.x - 1.0)
			var right := minf(stride - 1, uv.x + 1.0)
			var top := maxf(0.0, uv.y - 1.0)
			var bottom := minf(float(heights.size()) / stride - 1.0, uv.y + 1.0)
			var dx := (_height(Vector2(right, uv.y)) - _height(Vector2(left, uv.y))) * samples_per_metre.x / (right - left)
			var dz := (_height(Vector2(uv.x, bottom)) - _height(Vector2(uv.x, top))) * samples_per_metre.y / (bottom - top)
			var slope := rad_to_deg(atan(sqrt(dx * dx + dz * dz)))
			if slope < low - 0.0001 or slope > high + 0.0001:
				return
			if rule.get("align", false):
				normal = Vector3(-dx, 1.0, -dz).normalized()
		var yaw := deg_to_rad(float(rule.get("yaw", 180.0))) * random.randf_range(-1.0, 1.0)
		var sink := float(rule.get("sink", 0.0)) + float(rule.get("sink_variance", 0.0)) * random.randf_range(-1.0, 1.0)
		var basis := Basis(Quaternion(Vector3.UP, normal)) * Basis(Vector3.UP, yaw)
		var transform := Transform3D(basis.scaled(Vector3.ONE * anchor.scale), Vector3(point.x, h - sink, point.y))
		instances += 1
		if instances > MAX_INSTANCES or not transform.is_finite():
			error = "Invalid object transform or more than %d instances in one terrain partition." % MAX_INSTANCES
			return
		accepted.append(anchor)
		var slot := Vector2i((point / bucket).floor())
		if not grid.has(slot):
			grid[slot] = []
		grid[slot].append(anchor)
		if not batches.has(rule.asset):
			var entries: Array[Transform3D] = []
			batches[rule.asset] = entries
		batches[rule.asset].append(transform)
		if not str(rule.get("ground", "")).is_empty():
			stamps.append({"point": point, "radius": float(rule.get("ground_radius", 1.0)), "path": rule.ground})

	func _occupied(point: Vector2, radius: float, parent: Anchor) -> bool:
		var cell := Vector2i((point / bucket).floor())
		for z in range(cell.y - 1, cell.y + 2):
			for x in range(cell.x - 1, cell.x + 2):
				var items: Variant = grid.get(Vector2i(x, z))
				if items == null:
					continue
				checks -= items.size()
				if checks < 0:
					error = "Too many overlapping object candidates. Reduce density or split the rules."
					return true
				for item: Anchor in items:
					var separation := radius + item.radius
					if item.point.distance_squared_to(point) >= separation * separation:
						continue
					# Children may cluster tightly around their own ancestor,
					# never around an unrelated object or another sibling.
					var p := parent
					while p != null and p != item:
						p = p.parent
					if p == null:
						return true
		return false

	func _height(uv: Vector2) -> float:
		var x := int(uv.x)
		var y := int(uv.y)
		var first := x + y * stride
		var next := first + int(x + 1 < stride)
		var dz := stride if first + stride < heights.size() else 0
		return lerpf(lerpf(heights[first], heights[next], uv.x - x),
				lerpf(heights[first + dz], heights[next + dz], uv.x - x), uv.y - y)

	func _weight(image: Image, uv: Vector2) -> float:
		var end := image.get_size() - Vector2i.ONE
		var p := uv * Vector2(end)
		var a := Vector2i(p)
		var b := (a + Vector2i.ONE).min(end)
		return lerpf(lerpf(image.get_pixel(a.x, a.y).r, image.get_pixel(b.x, a.y).r, p.x - a.x),
				lerpf(image.get_pixel(a.x, b.y).r, image.get_pixel(b.x, b.y).r, p.x - a.x), p.y - a.y)

	# Evaluate all surface filters against native landscape weights. Only after
	# placement succeeds do we blend footprints, with higher priorities last.
	func paint(result: Dictionary, resolution: Vector2i) -> String:
		var paths: Variant = result.paths.duplicate()
		var end := resolution - Vector2i.ONE
		var pitch := bounds.size / Vector2(end)
		var work := 0
		for stamp in stamps:
			# Small footprints can otherwise miss every texel on the preview
			# grid. Widen their sampling kernel while preserving integrated area.
			var radius := maxf(stamp.radius, pitch.length())
			stamp.opacity = minf(1.0, stamp.radius * stamp.radius / (radius * radius))
			stamp.radius = radius
			var center: Vector2 = stamp.point - bounds.position
			var a := Vector2i(((center - Vector2.ONE * radius) / pitch).ceil()).max(Vector2i.ONE)
			var b := Vector2i(((center + Vector2.ONE * radius) / pitch).floor()).min(end - Vector2i.ONE)
			stamp.first = a
			stamp.last = b
			stamp.center = center
			if a.x > b.x or a.y > b.y:
				continue
			if not paths.has(stamp.path):
				paths.append(stamp.path)
			stamp.index = paths.find(stamp.path)
			work += (b.x - a.x + 1) * (b.y - a.y + 1)
		if work == 0:
			return ""
		var count := resolution.x * resolution.y
		# Charge the radial and edge evaluations even with a single material.
		if work * (paths.size() + 2) > MAX_STAMP_WORK or count * paths.size() > MAX_MASK_BYTES:
			return "Object ground textures exceed the partition budget. Reduce Ground Radius or the number of placements."
		var buffers: Array[PackedByteArray] = []
		for i in paths.size():
			var data := PackedByteArray()
			if i < result.weights.size():
				data = result.weights[i].get_data()
			else:
				data.resize(count)
			buffers.append(data)
		stamps.reverse()
		for stamp in stamps:
			if not stamp.has("index"):
				continue
			var center: Vector2 = stamp.center
			var radius: float = stamp.radius
			var opacity: float = stamp.opacity
			var target: int = stamp.index
			for y in range(stamp.first.y, stamp.last.y + 1):
				for x in range(stamp.first.x, stamp.last.x + 1):
					var p := Vector2(x, y) * pitch
					# No terrain beyond this partition is owned by this job.
					# Fade partial footprints to zero at the shared sample.
					var edge := minf(minf(p.x, p.y), minf(bounds.size.x - p.x, bounds.size.y - p.y))
					var alpha := 1.0 - smoothstep(0.0, radius, center.distance_to(p))
					var amount := roundi(255.0 * opacity * alpha * smoothstep(0.0, radius, edge))
					if amount <= 0:
						continue
					var k := y * resolution.x + x
					var remainder := 127
					# Carry the rounding residual across channels. Their sum
					# plus the uncovered base always fits in exactly one byte.
					for i in buffers.size():
						var numerator := buffers[i][k] * (255 - amount) + remainder
						buffers[i][k] = floori(float(numerator) / 255.0)
						remainder = numerator % 255
					buffers[target][k] += amount
		var images: Array[Image] = []
		for data in buffers:
			images.append(Image.create_from_data(resolution.x, resolution.y, false, Image.FORMAT_R8, data))
		result.paths = paths
		result.weights = images
		return ""
