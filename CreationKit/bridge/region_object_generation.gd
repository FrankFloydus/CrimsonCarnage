extends RefCounted

# One isolated worker per streaming partition. All placement seeds are world
# coordinates or parent seeds, never a shared RNG sequence or a partition ID.
const MAX_RULES := 32
const MAX_INSTANCES := 32768
const MAX_CANDIDATES := 262144
const MAX_CHECKS := 4000000

# These optional fields are shared with unified_region_data. Omitted values
# preserve the original centred disk, fully opaque with full radial falloff.
const GROUND_FIELDS := {
	"ground_radius_variance": [0.0, 0.0, 100.0],
	"ground_opacity": [100.0, 0.0, 100.0],
	"ground_falloff": [100.0, 0.0, 100.0],
	"ground_edge_noise": [0.0, 0.0, 100.0],
	"ground_noise_scale": [1.0, 0.1, 64.0],
	"ground_offset_variance": [0.0, 0.0, 100.0],
}


class Cancellation:
	var lock := Mutex.new()
	var stopped := false

	func cancel() -> void:
		lock.lock()
		stopped = true
		lock.unlock()

	func cancelled() -> bool:
		lock.lock()
		var value := stopped
		lock.unlock()
		return value


static func generate(rows: Array, bounds: Rect2, field: Dictionary, result: Dictionary, resolution: Vector2i, token: Cancellation = null) -> Dictionary:
	var worker := Scatter.new()
	worker.token = token
	var error := worker.prepare(rows, bounds, field, result, resolution)
	if error.is_empty():
		error = worker.place()
		if error.is_empty():
			worker.describe()
	if error.is_empty() and not worker.stamps.is_empty():
		error = worker.paint(result, resolution)
		if not error.is_empty():
			return {"ok": false, "error": error, "stamp_failed": true, "batches": worker.batches, "coatings": worker.coatings}
	if not error.is_empty():
		return {"ok": false, "error": error, "failure": worker.failure, "stats": worker.stats, "diagnostic":worker.diagnostic}
	return {"ok": true, "batches": worker.batches, "coatings": worker.coatings, "stats": worker.stats, "diagnostic":worker.diagnostic}


# Legacy maps retain partition-local ordering. Advanced object plans share
# accepted anchors across the seam before evaluating any dependent rule.
# Maximum displacement plus the largest noisy radius, in world metres.
static func stamp_reach(row: Dictionary) -> float:
	var reach := 0.0
	if not row.get("objects_enabled",false):
		return reach
	for rule: Dictionary in row.get("objects",[]):
		if not rule.get("enabled",true) or str(rule.get("ground","")).is_empty():
			continue
		var radius := float(rule.get("ground_radius",1.0)) * (1.0 + 0.01 * float(rule.get("ground_radius_variance",0.0)))
		var offset := 0.01 * float(rule.get("ground_offset_variance",0.0))
		var amplitude := 0.005 * float(rule.get("ground_edge_noise",0.0))
		reach = maxf(reach,radius * (1.0 + offset + amplitude))
	return reach


static func joint(rows: Array) -> bool:
	for row: Dictionary in rows:
		if not row.get("enabled",true) or not row.get("objects_enabled",false):
			continue
		for rule: Dictionary in row.get("objects",[]):
			if rule.has("distribution") or not rule.get("conditions",[]).is_empty() or not rule.get("influences",[]).is_empty():
				return true
	return false


static func _joint_branch(workers: Array, order: int, index: int, parents: Array[Anchor], rules: Array) -> Dictionary:
	var accepted: Array[Anchor] = []
	var rule: Dictionary = rules[index]
	var reach := float(rule.get("parent_radius",6.0))
	for worker: Scatter in workers:
		var region: Region = worker.by_order.get(order)
		if not region:
			continue
		var local: Array[Anchor] = []
		if not parents.is_empty():
			var domain := worker.bounds.grow(reach)
			for parent in parents:
				if domain.has_point(parent.point):
					local.append(parent)
			if local.is_empty():
				continue
		worker._branch(region,index,local,accepted)
		if not worker.error.is_empty():
			return {"ok":false,"error":worker.error,"failure":worker.failure}
	if not accepted.is_empty():
		if rule.has("rule_id"):
			var points := PackedVector2Array()
			for anchor in accepted:
				points.append(anchor.point)
			for worker: Scatter in workers:
				if worker.by_order.has(order):
					worker.by_order[order].sources[rule.rule_id] = points
		for i in range(index+1,rules.size()):
			if rules[i].get("parent",-1) == index:
				var result := _joint_branch(workers,order,i,accepted,rules)
				if not result.ok:
					return result
	return {"ok":true}


static func generate_joint(jobs: Array) -> Dictionary:
	var workers := []
	var regions := {}
	var grid := {}
	var stamps: Array[Dictionary] = []
	var ordered := jobs.duplicate()
	ordered.sort_custom(func(a: Dictionary,b: Dictionary) -> bool: return a.part.bounds.position < b.part.bounds.position)
	for job: Dictionary in ordered:
		var worker := Scatter.new()
		worker.token = job.get("token")
		var error := worker.prepare(job.rows,job.part.bounds,job.field,job.result,job.resolution)
		if not error.is_empty():
			return {"ok":false,"error":error}
		worker.grid = grid
		worker.stamps = stamps
		for region in worker.regions:
			worker.by_order[region.order] = region
			regions[region.order] = region
		workers.append(worker)
	var sequence := regions.values()
	sequence.sort_custom(func(a: Region,b: Region) -> bool:
		return a.priority > b.priority if a.priority != b.priority else a.order > b.order)
	for region: Region in sequence:
		for i in region.rules.size():
			if region.rules[i].get("parent",-1) == -1:
				var result := _joint_branch(workers,region.order,i,[],region.rules)
				if not result.ok:
					return result
	# Stamps mutate their local pixel bounds, never their shared source.
	for i in ordered.size():
		var worker: Scatter = workers[i]
		var job: Dictionary = ordered[i]
		worker.describe()
		worker.stamps = []
		for stamp in stamps:
			if worker.bounds.grow(stamp.radius * (1.0 + stamp.amplitude)).has_point(stamp.point):
				var local := stamp.duplicate()
				local.shared_border = true
				worker.stamps.append(local)
		job.placed = {"ok":true,"batches":worker.batches,"coatings":worker.coatings,"stats":worker.stats,"diagnostic":worker.diagnostic}
		if not worker.stamps.is_empty():
			var issue := worker.paint(job.result,job.resolution)
			if not issue.is_empty():
				job.placed.merge({"ok":false,"error":issue,"stamp_failed":true},true)
	return {"ok":true}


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
	var title: String
	var sources := {}
	var visited := 0
	var edge_patterns := {}

	func pattern(scale: float) -> FastNoiseLite:
		if not edge_patterns.has(scale):
			var noise := FastNoiseLite.new()
			noise.seed = seed
			noise.frequency = 1.0 / scale
			noise.fractal_octaves = 2
			edge_patterns[scale] = noise
		return edge_patterns[scale]

	func coverage(at: Vector2) -> float:
		visited = 0
		var nearest := fade
		for shape in shapes:
			visited += 1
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
	var by_order := {}
	var batches := {}
	var coatings := {}
	var stamps: Array[Dictionary] = []
	var random := RandomNumberGenerator.new()
	var stamp_random := RandomNumberGenerator.new()
	var grid := {}
	var stats := []
	var cost := {}
	var failure := {}
	var records: Array
	var plan: Variant
	var tracing := false
	var blocked_reason := "Spacing"
	var diagnostic := {}
	var trace: Array = []
	var selected_term := -1
	var selected_region: Region
	var selected_plan: Variant
	var selected_rule: Dictionary
	var selected_cost: Dictionary
	var instance_limit := MAX_INSTANCES
	var token: Cancellation

	func _interrupted() -> bool:
		if token and token.cancelled():
			error = "Preview superseded."
			return true
		return false

	func _limit(phase: String, used: int, limit: int, hint: String) -> void:
		if not error.is_empty():
			return
		var dominant := cost
		for entry: Dictionary in stats:
			if entry[phase] > dominant[phase]:
				dominant = entry
		failure = {"code": "region_limit", "phase": phase, "used": used, "limit": limit,
				"partition": [bounds.position.x, bounds.position.y], "rule": cost, "dominant": dominant}
		error = "%s limit at %s (%d/%d) in %s. Largest contributor: %s (%d). %s" % [
				phase.capitalize(), bounds.position, used, limit, cost.path, dominant.path, dominant[phase], hint]

	var candidates := MAX_CANDIDATES
	var checks := MAX_CHECKS
	var instances := 0
	var error := ""

	static func ground_error(rule: Dictionary) -> String:
		for key: String in GROUND_FIELDS:
			if not rule.has(key):
				continue
			var value: Variant = rule[key]
			var limits: Array = GROUND_FIELDS[key]
			if not (value is float or value is int) or not is_finite(value) or value < limits[1] or value > limits[2]:
				return "Set %s between %s and %s." % [key.replace("_", " "), limits[1], limits[2]]
		return ""

	func prepare(rows: Array, area: Rect2, field: Dictionary, result: Dictionary, resolution: Vector2i) -> String:
		records = rows
		bounds = area
		for index in rows.size():
			var row: Dictionary = rows[index]
			if not row.get("enabled", true) or not row.get("objects_enabled", false):
				continue
			var region := Region.new()
			if not row.get("objects", []) is Array or row.get("objects", []).size() > MAX_RULES:
				return "A region can have at most %d object rules." % MAX_RULES
			region.title = str(row.get("id",""))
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
				var invalid := ground_error(rule)
				if not invalid.is_empty():
					return invalid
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

	func _branch(region: Region, index: int, parents: Array[Anchor], shared: Variant = null) -> void:
		var rule: Dictionary = region.rules[index]
		var density := float(rule.get("density", 30.0)) * 0.01
		var surface: String = rule.get("surface", "")
		if not rule.get("enabled", true) or density == 0.0 or (not surface.is_empty() and not masks.has(surface)):
			if records[region.order].get("_inspect_object",-1) == index:
				diagnostic.reason = "Rule disabled" if not rule.get("enabled",true) else ("Zero density" if density == 0.0 else "Surface absent")
			return
		var path := str(rule.asset).get_file().get_basename()
		var ancestor := int(rule.get("parent", -1))
		while ancestor >= 0:
			path = str(region.rules[ancestor].asset).get_file().get_basename() + " / " + path
			ancestor = int(region.rules[ancestor].get("parent", -1))
		cost = {"region":region.title, "path":region.title + " / " + path, "index":index,
				"id":rule.get("rule_id",""), "parents":parents.size(), "attempts":0, "spacing":0,
				"geometry":0, "instances":0, "overlaps":0, "pairs":0, "eligible":0, "stamps":0}
		stats.append(cost)
		var row: Dictionary = records[region.order]
		tracing = row.get("_inspect_object", -1) == index
		plan = null
		if rule.has("conditions") or rule.has("influences") or rule.has("distribution"):
			var compiled: Dictionary = ClassDB.class_call_static("StreamingWorld","region_condition_plan",
					records, region.order, index, true, bounds, masks, region.sources)
			if not compiled.ok:
				error = cost.path + ": " + compiled.error
				return
			plan = compiled.plan
		if tracing:
			selected_plan = plan
			selected_region = region
			selected_rule = rule
			selected_cost = cost
			selected_term = int(row.get("_inspect_term", -1))
		var started := Time.get_ticks_usec()
		var seed := hash(Vector2i(region.seed ^ str(rule.asset).hash(), index))
		var radius := float(rule.get("radius", 4.0))
		var pitch := radius * 2.0
		var children: Array[Anchor] = []
		var clustering := 0.0 if rule.has("distribution") else float(rule.get("clustering", 0.0)) * 0.01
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
					if (n & 255) == 0 and _interrupted():
						return
					var child_seed := hash(Vector3i(parent.seed, n, seed))
					random.seed = child_seed
					if random.randf() >= density:
						continue
					var offset := Vector2.from_angle(random.randf() * TAU) * sqrt(random.randf())
					var point := parent.point + offset.lerp(center, clustering * 0.65) * reach
					_sample(region, rule, _anchor(rule, point, child_seed, parent), children)
					if not error.is_empty():
						return
		if shared != null:
			shared.append_array(children)
			cost.elapsed_us = Time.get_ticks_usec() - started
			return
		if rule.has("rule_id"):
			var points := PackedVector2Array()
			for child in children:
				points.append(child.point)
			region.sources[rule.rule_id] = points
		cost.elapsed_us = Time.get_ticks_usec() - started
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
		# Modulate occupancy *before* spacing checks. Moving every point
		# towards the middle of a repeating grid still filled every clearing.
		# World coordinates and a species seed give both partitions the same
		# field. Keep candidate positions stable as patch strength changes.
		var patches: FastNoiseLite
		var grouping := 1.0 - (1.0 - clustering) * (1.0 - clustering)
		if clustering > 0.0:
			patches = FastNoiseLite.new()
			patches.seed = seed ^ 0x321f069a
			patches.frequency = 1.0 / maxf(12.0, pitch * 17.0)
			patches.fractal_octaves = 2
		for shape in region.shapes:
			var active := shape.box.intersection(bounds)
			var first := Vector2i((active.position / pitch).floor()) - Vector2i.ONE * margin
			var end := Vector2i((active.end / pitch).ceil()) + Vector2i.ONE * margin
			if not _budget((end.x - first.x) * (end.y - first.y)):
				return
			for z in range(first.y, end.y):
				if _interrupted():
					return
				for x in range(first.x, end.x):
					var key := Vector2i(x, z)
					if region.shapes.size() > 1:
						if seen.has(key):
							continue
						seen[key] = true
					var cell_seed := hash(Vector3i(x, z, seed))
					random.seed = cell_seed
					var roll := random.randf()
					if roll >= (minf(1.0, density * 2.0) if patches else density):
						continue
					var jitter := Vector2(random.randf() - 0.5, random.randf() - 0.5)
					var point := (Vector2(key) + Vector2(0.5, 0.5) + jitter) * pitch
					if patches:
						var field := patches.get_noise_2dv(point)
						var cover := smoothstep(-0.1, 0.19, field)
						# Sparse rules can compensate inside clusters. At 100%
						# density, the spacing constraint still wins over count.
						if roll >= lerpf(density, minf(density * 2.0, 1.0) * cover, grouping):
							continue
					var candidate := _anchor(rule, point, cell_seed)
					# New distributions admit candidates before reserving space.
					# Legacy records keep the historical pairwise seeded priority.
					if rule.has("distribution"):
						if bounds.has_point(point):
							_sample(region,rule,candidate,accepted)
							if not error.is_empty():
								return
						continue
					if plan and bounds.has_point(point) and not rule.get("conditions",[]).is_empty():
						var sample := _terrain(point)
						var factor: float = plan.sample(point, sample.x, sample.y, -1.0)
						if factor <= 0.0:
							if tracing:
								_mark(candidate, "Condition false" if factor < 0 else "Zero weight", 0.0)
							continue
					# Pairwise seeded priority, not first partition to finish.
					# A rejected point can still block a lower-ranked neighbour.
					for j in range(z - margin, z + margin + 1):
						for i in range(x - margin, x + margin + 1):
							var other: Anchor = proposals.get(Vector2i(i, j))
							if not other:
								continue
							cost.pairs += 1
							var separation := candidate.radius + other.radius
							if point.distance_squared_to(other.point) < separation * separation:
								if candidate.seed > other.seed:
									candidate.rejected = true
								else:
									other.rejected = true
					proposals[key] = candidate
		var first_rule := grid.is_empty()
		var processed := 0
		for item: Anchor in proposals.values():
			processed += 1
			if (processed & 255) == 0 and _interrupted():
				return
			if tracing and item.rejected and bounds.has_point(item.point):
				_mark(item, "Root spacing", 0.0)
			if not item.rejected and bounds.has_point(item.point):
				_sample(region, rule, item, accepted, first_rule)
				if not error.is_empty():
					return

	func _budget(count: int) -> bool:
		cost.attempts += count
		candidates -= count
		if candidates < 0:
			_limit("attempts", MAX_CANDIDATES - candidates, MAX_CANDIDATES, "Increase Radius or reduce Parent radius." if cost.parents else "Increase Radius or reduce root Density.")
			return false
		return true

	func _coverage(region: Region, point: Vector2) -> float:
		var nearby := region.box.has_point(point)
		var value := region.coverage(point) if nearby else 0.0
		var visits := region.visited if nearby else 1
		cost.geometry += visits
		checks -= visits
		if checks < 0:
			_limit("geometry", MAX_CHECKS - checks, MAX_CHECKS, "Simplify region boundaries.")
			return 0.0
		return value

	func _sample(region: Region, rule: Dictionary, anchor: Anchor, accepted: Array[Anchor], first_rule := false) -> void:
		# Half-open partition ownership also handles a candidate exactly on a seam.
		var point := anchor.point
		if not bounds.has_point(point):
			return
		random.seed = anchor.seed ^ 0x7f4a7c15
		var chance := _coverage(region, point)
		if tracing:
			_mark(anchor, "Outside area", chance)
		if chance <= 0.0:
			return
		for other in regions:
			if other == region:
				break
			chance *= 1.0 - _coverage(other, point)
			if tracing:
				_reason("Region priority", chance)
			if chance <= 0.0 or not error.is_empty():
				return
		var mask: Image = masks.get(rule.get("surface", ""))
		if mask:
			chance *= _weight(mask, (point - bounds.position) / bounds.size)
		if plan:
			var sample := _terrain(point)
			var factor: float = plan.sample(point, sample.x, sample.y, point.distance_to(anchor.parent.point) if anchor.parent else 0.0)
			if factor <= 0.0:
				if tracing:
					_reason("Condition false" if factor < 0.0 else "Zero weight", 0.0)
				return
			chance *= factor
		if tracing:
			_reason("Surface zero" if chance <= 0.0 else "Probability", chance)
		if chance <= 0.0 or random.randf() >= chance:
			return
		var normal := Vector3.UP
		var uv := (point - bounds.position) * samples_per_metre + Vector2.ONE * padding
		var h := _height(uv)
		if tracing:
			_reason("Elevation", 0.0)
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
			if tracing:
				_reason("Slope", 0.0)
			if slope < low - 0.0001 or slope > high + 0.0001:
				return
			if rule.get("align", false):
				normal = Vector3(-dx, 1.0, -dz).normalized()
		cost.eligible += 1
		if not first_rule and _occupied(point, anchor.radius, anchor.parent):
			if tracing:
				_reason(blocked_reason, chance)
			return
		if tracing:
			_reason("Accepted", chance)
		var yaw := deg_to_rad(float(rule.get("yaw", 180.0))) * random.randf_range(-1.0, 1.0)
		var sink := float(rule.get("sink", 0.0)) + float(rule.get("sink_variance", 0.0)) * random.randf_range(-1.0, 1.0)
		var basis := Basis(Quaternion(Vector3.UP, normal)) * Basis(Vector3.UP, yaw)
		var transform := Transform3D(basis.scaled(Vector3.ONE * anchor.scale), Vector3(point.x, h - sink, point.y))
		instances += 1
		cost.instances += 1
		if instances > instance_limit:
			_limit("instances", instances, instance_limit, "Lower Density on the dominant branch.")
			return
		if not transform.is_finite():
			error = "Invalid object transform or more than %d instances in one terrain partition." % MAX_INSTANCES
			return
		accepted.append(anchor)
		# Each power-of-two bucket is at least one diameter wide.
		var width := 0.25
		while width < 2.0 * anchor.radius:
			width *= 2.0
		var slot := Vector2i((point / width).floor())
		if not grid.has(width):
			grid[width] = {}
		var cells: Dictionary = grid[width]
		if not cells.has(slot):
			cells[slot] = []
		cells[slot].append(anchor)
		if not batches.has(rule.asset):
			var entries: Array[Transform3D] = []
			batches[rule.asset] = entries
		# Multiple rules may place the same model with different finishes.
		# Keep sparse runs alongside the original asset/pose identities.
		if rule.has("directional_material"):
			var runs: Array = coatings.get_or_add(rule.asset, [])
			var start: int = batches[rule.asset].size()
			if runs.is_empty() or runs[-1].settings != rule.directional_material or runs[-1].start + runs[-1].count != start:
				runs.append({"start": start, "count": 0, "settings": rule.directional_material})
			runs[-1].count += 1
		batches[rule.asset].append(transform)
		if not str(rule.get("ground", "")).is_empty() and rule.get("ground_opacity", 100.0) > 0.0:
			cost.stamps += 1
			_queue_stamp(region, rule, anchor)

	func _queue_stamp(region: Region, rule: Dictionary, anchor: Anchor) -> void:
		# A separate stream keeps placement, scale, rotation and children
		# unchanged when a footprint is enabled, edited or removed.
		var radius := float(rule.get("ground_radius", 1.0))
		var variance := float(rule.get("ground_radius_variance", 0.0)) * 0.01
		var offset := float(rule.get("ground_offset_variance", 0.0)) * 0.01
		var center := anchor.point
		if variance > 0.0 or offset > 0.0:
			stamp_random.seed = anchor.seed ^ 0x417cb62d
			radius *= 1.0 + stamp_random.randf_range(-1.0, 1.0) * variance
			if offset > 0.0:
				var direction := Vector2.from_angle(stamp_random.randf() * TAU)
				center += direction * (sqrt(stamp_random.randf()) * offset * radius)
		var amplitude := float(rule.get("ground_edge_noise", 0.0)) * 0.005
		var noise: FastNoiseLite
		if amplitude > 0.0:
			noise = region.pattern(float(rule.get("ground_noise_scale", 1.0)))
		stamps.append({"point": center, "radius": radius, "path": rule.ground,
				"opacity": float(rule.get("ground_opacity", 100.0)) * 0.01,
				"falloff": float(rule.get("ground_falloff", 100.0)) * 0.01,
				"amplitude": amplitude, "noise": noise})

	func _occupied(point: Vector2, radius: float, parent: Anchor) -> bool:
		for width: float in grid:
			var cells: Dictionary = grid[width]
			var reach := Vector2.ONE * (radius + width * 0.5)
			var lo := Vector2i(((point - reach) / width).floor())
			var hi := Vector2i(((point + reach) / width).floor())
			# Large objects must not walk millions of empty fine-grid cells.
			if (hi.x - lo.x + 1) * (hi.y - lo.y + 1) > cells.size():
				for key: Vector2i in cells:
					if key.x >= lo.x and key.y >= lo.y and key.x <= hi.x and key.y <= hi.y:
						if _blocked(cells[key], point, radius, parent):
							return true
			else:
				for z in range(lo.y, hi.y + 1):
					for x in range(lo.x, hi.x + 1):
						var items: Variant = cells.get(Vector2i(x, z))
						if items != null and _blocked(items, point, radius, parent):
							return true
		return false

	func _blocked(items: Array, point: Vector2, radius: float, parent: Anchor) -> bool:
		for item: Anchor in items:
			cost.spacing += 1
			checks -= 1
			if checks < 0:
				_limit("spacing", MAX_CHECKS - checks, MAX_CHECKS, "Increase separation or lower Density on the dominant branch.")
				return true
			var separation := radius + item.radius
			if item.point.distance_squared_to(point) >= separation * separation:
				continue
			var p := parent
			while p != null and p != item:
				p = p.parent
			if p == null:
				if tracing:
					blocked_reason = "Spacing %.3f m < %.3f m" % [item.point.distance_to(point),separation]
				cost.overlaps += 1
				return true
		return false

	func _terrain(point: Vector2) -> Vector2:
		var uv := (point - bounds.position) * samples_per_metre + Vector2.ONE * padding
		var left := maxf(0.0, uv.x - 1.0)
		var right := minf(stride - 1, uv.x + 1.0)
		var top := maxf(0.0, uv.y - 1.0)
		var bottom := minf(float(heights.size()) / stride - 1.0, uv.y + 1.0)
		var dx := (_height(Vector2(right, uv.y)) - _height(Vector2(left, uv.y))) * samples_per_metre.x / (right - left)
		var dz := (_height(Vector2(uv.x, bottom)) - _height(Vector2(uv.x, top))) * samples_per_metre.y / (bottom - top)
		return Vector2(_height(uv), rad_to_deg(atan(sqrt(dx * dx + dz * dz))))

	func _mark(anchor: Anchor, reason: String, weight: float) -> void:
		var parent := anchor.parent
		trace.append([anchor.point.x, anchor.point.y, anchor.radius, reason, weight,
				parent.point.x if parent else null, parent.point.y if parent else null])

	func _reason(reason: String, weight: float) -> void:
		trace[-1][3] = reason
		trace[-1][4] = weight

	func describe() -> void:
		if not selected_region:
			return
		var rule := selected_rule
		diagnostic = {"cost":selected_cost, "points":trace, "asset":rule.asset, "plan":selected_plan, "reach":rule.get("parent_radius",6.0)}
		var mask: Image = masks.get(rule.get("surface",""))
		var size := 96
		var selected := Image.create_empty(size,size,false,Image.FORMAT_R8)
		var combined := Image.create_empty(size,size,false,Image.FORMAT_R8)
		var actual := Image.create_empty(size,size,false,Image.FORMAT_R8)
		var child: bool = rule.get("parent",-1) >= 0
		# Candidate-only terms are evaluated only at actual points.
		var points := PackedVector2Array()
		var elevations := PackedFloat32Array()
		var slopes := PackedFloat32Array()
		var distances := PackedFloat32Array()
		for i in (trace.size() if child else size * size):
			if (i & 255) == 0 and _interrupted():
				return
			var point := Vector2(trace[i][0],trace[i][1]) if child else bounds.position + bounds.size * (Vector2(i % size, floori(float(i)/size)) + Vector2.ONE * 0.5) / size
			var sample := _terrain(point)
			points.append(point)
			elevations.append(sample.x)
			slopes.append(sample.y)
			if child:
				distances.append(point.distance_to(Vector2(trace[i][5],trace[i][6])))
		var factors := PackedVector2Array()
		if selected_plan:
			factors = selected_plan.preview_batch(points,elevations,slopes,distances,selected_term)
		for i in points.size():
			if (i & 255) == 0 and _interrupted():
				return
			var point := points[i]
			var uv := (point - bounds.position) / bounds.size
			var sample := Vector2(elevations[i], slopes[i])
			var slope_ok: bool = sample.y >= rule.get("slope_min",0.0)-0.0001 and sample.y <= rule.get("slope_max",90.0)+0.0001
			var isolated := float(slope_ok)
			var weight := float(rule.get("density",30.0)) * 0.01 * selected_region.coverage(point)
			for other in regions:
				if other == selected_region:
					break
				weight *= 1.0 - other.coverage(point)
			if mask:
				weight *= _weight(mask, uv)
			if not slope_ok or sample.x < rule.get("height_min",-1000000.0) or sample.x > rule.get("height_max",1000000.0):
				weight = 0.0
			if selected_term == -3:
				isolated = float(sample.x >= rule.get("height_min",-1000000.0) and sample.x <= rule.get("height_max",1000000.0))
			if selected_plan:
				weight *= maxf(0.0,factors[i].x)
				if selected_term == -2 or selected_term >= 0:
					isolated = factors[i].y
			if child:
				trace[i][4] = weight
				trace[i].append(isolated)
			var xy := Vector2i(uv * size).min(Vector2i.ONE * (size - 1))
			selected.set_pixelv(xy, Color(isolated,0,0))
			combined.set_pixelv(xy, Color(weight,0,0))
		for item: Array in trace:
			if item[3] == "Accepted":
				var uv := (Vector2(item[0],item[1]) - bounds.position) / bounds.size
				actual.set_pixelv(Vector2i(uv * size).min(Vector2i.ONE * (size - 1)),Color.RED)
		diagnostic.selected = selected
		diagnostic.combined = combined
		diagnostic.result = actual
		diagnostic.child = child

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
		var visible: Array[Dictionary] = []
		for stamp in stamps:
			# Small footprints can otherwise miss every texel on the preview
			# grid. Widen their sampling kernel while preserving integrated area.
			var radius := maxf(stamp.radius, pitch.length())
			stamp.opacity *= minf(1.0, stamp.radius * stamp.radius / (radius * radius))
			stamp.radius = radius
			var center: Vector2 = stamp.point - bounds.position
			var extent := Vector2.ONE * (radius * (1.0 + float(stamp.amplitude)))
			var inset := Vector2i.ZERO if stamp.get("shared_border",false) else Vector2i.ONE
			var a := Vector2i(((center - extent) / pitch).ceil()).max(inset)
			var b := Vector2i(((center + extent) / pitch).floor()).min(end - inset)
			stamp.first = a
			stamp.last = b
			stamp.center = center
			if a.x > b.x or a.y > b.y:
				continue
			if not paths.has(stamp.path):
				paths.append(stamp.path)
			stamp.index = paths.find(stamp.path)
			visible.append(stamp)
		if visible.is_empty():
			return ""
		# The same full-resolution compositor is used for preview and Save Regions.
		# Different materials retain the region/branch priority order.
		visible.reverse()
		if not ClassDB.class_has_method(&"StreamingWorld", &"paint_region_footprints"):
			return "Update DreadEngine to preview and save object ground textures."
		var composed: Dictionary = ClassDB.class_call_static(&"StreamingWorld", &"paint_region_footprints",
				visible, bounds, resolution, result.weights, paths.size())
		if not composed.ok:
			return composed.error
		if not composed.has("weights"):
			return ""
		# The original Images are immutable. Only the detached byte buffers
		# above were edited, so erasure can reveal the original landscape.
		result["underpaint"] = {"paths": result.paths, "weights": result.weights}
		result.paths = paths
		result.weights = composed.weights
		return ""
