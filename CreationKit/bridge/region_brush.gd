extends RefCounted

# Recompute from the original areas and a single swept brush. The preview
# never mutates the caller's records and release produces one undoable edit.
const Store := preload("region_store.gd")
const MAX_WORK := Store.MAX_VERTICES * 3
const AREA_LIMIT := Store.Unified.MAX_AREAS
const COMPLEX := "Each area supports up to %d points. Try a wider brush or a shorter stroke." % Store.MAX_VERTICES
const INVALID := "The new edges touch or cross. Move the stroke farther from the nearby edge."

var _sources: Array[PackedVector2Array] = []
var _original: Array = []
var _boxes: Array[Rect2] = []
var _verified := {}
var _untouched := {}
var _affected: Array[int] = []
var _dirty := false
var _limit := AREA_LIMIT
var _anchors := {}
var _nearby := {}
var _straight := PackedVector2Array()
var _stamp := PackedVector2Array()
var terrain_bounds := Rect2()
var _sweep := PackedVector2Array()
var _islands: Array[PackedVector2Array] = []
var _preview: Array[PackedVector2Array] = []
var _last := Vector2.ZERO
var _radius := 0.0
var _erase := false
var _error := ""


func begin(points: Array, origin: Vector2, radius: float, erase: bool) -> bool:
	return begin_areas([points], origin, radius, erase)


func begin_areas(polygons: Array, origin: Vector2, radius: float, erase: bool, limit := AREA_LIMIT) -> bool:
	cancel()
	if limit < 1 or limit > AREA_LIMIT or polygons.size() > limit:
		_error = "Invalid outline budget for this area."
		return false
	_limit = limit
	if not is_finite(radius) or radius < 0.02 or radius > Store.MAX_METRES or not _in_bounds(origin, radius):
		_error = "Choose a valid brush position and a radius of at least two centimetres."
		return false
	var verified := {}
	for points: Array in polygons:
		if points.is_empty():
			continue
		var key := hash(points)
		var known: Dictionary = _verified.get(key, {})
		var source: PackedVector2Array = known.ring if known.get("points") == points else Store._polygon(points)
		if source.is_empty():
			_error = "Repair the existing region outline before painting."
			return false
		_sources.append(source)
		_original.append(points)
		_boxes.append(_bounds(source))
		verified[key] = {"ring": source, "points": points}
	_verified = verified
	if _sources.is_empty() and erase:
		_error = "Paint a region before erasing it."
		return false
	_last = origin
	_radius = radius
	_erase = erase
	# All stamps share the same directions, so a capsule always contains the
	# complete previous cap. Long jumps cost the same as short mouse moves.
	var sides := clampi(floori(radius * 100.0) * 4, 8, 32)
	for i in sides:
		var offset := Vector2.from_angle(i * TAU / sides) * radius
		_stamp.append(offset)
		_sweep.append(origin + offset)
	_dirty = true
	return true


func drag(at: Vector2) -> void:
	if _stamp.is_empty():
		return
	if not _in_bounds(at, _radius):
		_stop("Keep the brush inside the supported world coordinates.")
		return
	if at == _last:
		return
	var caps := PackedVector2Array()
	for offset in _stamp:
		caps.append(_last + offset)
		caps.append(at + offset)
	var capsule := Geometry2D.convex_hull(caps)
	if capsule.size() < 4:
		_stop(INVALID)
		return
	capsule.resize(capsule.size() - 1) # convex_hull repeats the first point.
	_last = at
	var remaining: Array[PackedVector2Array] = []
	for hole in _islands:
		remaining.append_array(Geometry2D.clip_polygons(hole, capsule))
	var merged := Geometry2D.merge_polygons(_sweep, capsule)
	_sweep = PackedVector2Array()
	for ring in merged:
		if Geometry2D.is_polygon_clockwise(ring):
			remaining.append(ring)
		elif _sweep.is_empty():
			_sweep = ring
		else:
			_stop(INVALID)
			return
	if _sweep.is_empty():
		_stop(INVALID)
		return
	_islands = remaining
	if _sweep.size() > MAX_WORK:
		_sweep = _reduce(_sweep, maxf(0.005, _radius * 0.003))
	var count := _sweep.size()
	for hole in _islands:
		count += hole.size()
	if count > MAX_WORK or _islands.size() > 32:
		_stop(COMPLEX)
		return
	_dirty = true


func outline() -> PackedVector2Array:
	if not _error.is_empty():
		return PackedVector2Array()
	if _dirty:
		_update()
	return _preview[0] if not _preview.is_empty() else PackedVector2Array()


func polygons() -> Array:
	if not _error.is_empty():
		return _original if not _original.is_empty() else [[]]
	if _dirty:
		_update()
	var shapes := []
	for index in _preview.size():
		if _untouched.has(index):
			shapes.append(_original[_untouched[index]])
			continue
		var ring := _preview[index]
		var points := []
		for p in ring:
			points.append([p.x, p.y])
		shapes.append(points)
	return shapes if not shapes.is_empty() else [[]]


func finish() -> Dictionary:
	var result := _result()
	cancel()
	return result


func cancel() -> void:
	_sources.clear()
	_original.clear()
	_boxes.clear()
	_untouched.clear()
	_affected.clear()
	_dirty = false
	_anchors.clear()
	_nearby.clear()
	_straight.clear()
	_stamp = PackedVector2Array()
	_sweep = PackedVector2Array()
	_islands.clear()
	_preview.clear()
	_error = ""


func _stop(reason: String) -> void:
	_stamp.clear()
	_error = reason


func _in_bounds(at: Vector2, radius: float) -> bool:
	return at.is_finite() and maxf(absf(at.x), absf(at.y)) + radius <= Store.MAX_METRES


static func _bounds(ring: PackedVector2Array) -> Rect2:
	var box := Rect2(ring[0], Vector2.ZERO)
	for point in ring:
		box = box.expand(point)
	return box


# A ring with a hole cannot be stored as a single simple climate/landscape
# polygon. Split the subject through the cutter, then subtract on both sides.
# The shared edge has no width, and the same region owns both halves.
static func _difference(subject: PackedVector2Array, cutter: PackedVector2Array) -> Array[PackedVector2Array]:
	var pieces := Geometry2D.clip_polygons(subject, cutter)
	if pieces.size() <= 1 or not pieces.any(Geometry2D.is_polygon_clockwise):
		return pieces
	var box := _bounds(subject).grow(1.0)
	var cut := _bounds(cutter)
	var axis := 0 if cut.size.x >= cut.size.y else 1
	var end := box.end
	end[axis] = cut.get_center()[axis]
	var half := PackedVector2Array([box.position, Vector2(end.x, box.position.y), end, Vector2(box.position.x, end.y)])
	var split := Geometry2D.intersect_polygons(subject, half)
	split.append_array(Geometry2D.clip_polygons(subject, half))
	pieces.clear()
	for part in split:
		pieces.append_array(Geometry2D.clip_polygons(part, cutter))
	return pieces


static func _subtract(subjects: Array[PackedVector2Array], cutter: PackedVector2Array) -> Array[PackedVector2Array]:
	var pieces: Array[PackedVector2Array] = []
	var bounds := _bounds(cutter)
	for subject in subjects:
		if bounds.intersects(_bounds(subject), true):
			pieces.append_array(_difference(subject, cutter))
		else:
			pieces.append(subject)
	return pieces


# Merge only if the result is still one simple area. A shared segment at an
# interior cut must remain split until a later stroke fills the opening.
static func _join(parts: Array[PackedVector2Array]) -> void:
	var boxes: Array[Rect2] = []
	for ring in parts:
		boxes.append(_bounds(ring))
	var i := 0
	while i < parts.size():
		var j := i + 1
		while j < parts.size():
			if not boxes[i].intersects(boxes[j], true):
				j += 1
				continue
			var merged := Geometry2D.merge_polygons(parts[i], parts[j])
			if merged.size() == 1:
				parts[i] = merged[0]
				parts.remove_at(j)
				boxes[i] = boxes[i].merge(boxes[j])
				boxes.remove_at(j)
				j = i + 1
			else:
				j += 1
		i += 1


# Different fragments can cover a stamp together. Test actual coverage
# before joining them, so an interior click cannot reorder their anchors,
# reverse their winding or turn an unchanged seam into an undo step.
func _changes_coverage(paint: Array[PackedVector2Array], affected: Array[PackedVector2Array], bounds: Rect2) -> bool:
	if affected.is_empty():
		return not _erase
	if _erase:
		for source in affected:
			for part in paint:
				if not Geometry2D.intersect_polygons(source, part).is_empty():
					return true
		return false
	var envelope := _boxes[_affected[0]]
	for index in _affected:
		envelope = envelope.merge(_boxes[index])
	if not envelope.encloses(bounds):
		return true
	var remaining := paint
	for source in affected:
		remaining = _subtract(remaining, source)
		if remaining.is_empty():
			return false
	return true


func _update() -> void:
	_dirty = false
	var paint: Array[PackedVector2Array] = [_sweep]
	for island in _islands:
		paint = _subtract(paint, island)
	var affected: Array[PackedVector2Array] = []
	var bounds := _bounds(_sweep)
	# Clip the swept area, not each brush centre or individual cell.
	if terrain_bounds.has_area() and not terrain_bounds.encloses(bounds):
		var lo := terrain_bounds.position
		var hi := terrain_bounds.end
		var domain := PackedVector2Array([lo,Vector2(hi.x,lo.y),hi,Vector2(lo.x,hi.y)])
		var clipped: Array[PackedVector2Array] = []
		for part in paint:
			clipped.append_array(Geometry2D.intersect_polygons(part,domain))
		paint = clipped
		bounds = bounds.intersection(terrain_bounds)
	_affected.clear()
	for i in _sources.size():
		if _boxes[i].intersects(bounds, true):
			_affected.append(i)
			affected.append(_sources[i])
	if paint.is_empty() or not _changes_coverage(paint, affected, bounds):
		_affected.clear()
		_untouched.clear()
		_preview = _sources.duplicate()
		for i in _sources.size():
			_untouched[i] = i
		return
	if _erase:
		for part in paint:
			affected = _subtract(affected, part)
	else:
		affected.append_array(paint)
	_join(affected)
	# Distant areas retain their exact vertices and order. Avoid a quadratic
	# union and validation pass across islands outside the brush bounds.
	_preview.clear()
	_untouched.clear()
	var next := 0
	for i in _sources.size():
		if not _boxes[i].intersects(bounds, true):
			_untouched[_preview.size()] = i
			_preview.append(_sources[i])
		elif next < affected.size():
			_preview.append(affected[next])
			next += 1
	while next < affected.size():
		_preview.append(affected[next])
		next += 1


func _index_anchors() -> void:
	for index in _affected:
		var source := _sources[index]
		var points: Array = _original[index]
		for i in points.size():
			var p := source[i]
			_anchors[p] = points[i].duplicate()
			# Index surviving vertices for constant-time lookup after rounding.
			# The 4 mm buckets are narrower than the 1 cm minimum edge.
			for dir in [Vector2.ONE, -Vector2.ONE, Vector2(1, -1), Vector2(-1, 1)]:
				_nearby[Vector2i(((p + dir * 0.00001) * 256.0).round())] = p
			var next := source[(i + 1) % points.size()]
			if Geometry2D.get_closest_point_to_segment(p, source[i - 1], next).distance_squared_to(p) < 1.0e-9:
				_straight.append(p)


func _reduce(ring: PackedVector2Array, tolerance: float) -> PackedVector2Array:
	var closed := ring.duplicate()
	closed.append(ring[0])
	var simple := NavigationServer2D.simplify_path(closed, tolerance)
	if simple.size() < 4:
		return ring
	simple.resize(simple.size() - 1)
	return simple


func _preserve_vertices(ring: PackedVector2Array) -> PackedVector2Array:
	# Clipper drops collinear vertices and rounds to its internal grid. Put
	# authored control points back on any surviving portion of their edges.
	for i in ring.size():
		var anchor: Vector2 = _nearby.get(Vector2i((ring[i] * 256.0).round()), ring[i])
		if ring[i].distance_squared_to(anchor) < 1.0e-9:
			ring[i] = anchor
	var original := PackedVector2Array()
	for index in _affected:
		var source := _sources[index]
		for p in source:
			if ring.has(p):
				original = source
				break
		if not original.is_empty():
			break
	if not original.is_empty() and Geometry2D.is_polygon_clockwise(original) != Geometry2D.is_polygon_clockwise(ring):
		ring.reverse()
	var edge := 0
	for p in _straight:
		if ring.has(p):
			continue
		# Consecutive anchors on a straight run usually use the same edge.
		for step in ring.size():
			var end := (edge + step) % ring.size()
			if Geometry2D.get_closest_point_to_segment(p, ring[end - 1], ring[end]).distance_squared_to(p) < 1.0e-9:
				ring.insert(end, p)
				edge = end + 1
				break
	# A nearly tangent stamp can leave two intersections under a centimetre
	# apart. Prefer the hand-placed endpoint when removing the short edge.
	var i := 0
	while i < ring.size() and ring.size() >= 3:
		if ring[i - 1].distance_squared_to(ring[i]) >= Store.MIN_EDGE_SQUARED:
			i += 1
			continue
		var remove := (i + ring.size() - 1) % ring.size() if _anchors.has(ring[i]) else i
		ring.remove_at(remove)
		i = maxi(0, i - 1)
	for p in original:
		var start := ring.find(p)
		if start >= 0:
			if start > 0:
				ring = ring.slice(start) + ring.slice(0, start)
			break
	return ring


func _result() -> Dictionary:
	if not _error.is_empty():
		return {"ok": false, "error": _error}
	if _stamp.is_empty():
		return {"ok": false, "error": "Start a region stroke first."}
	# Reduce only the new stroke, never the stored region. Keep simplification
	# bounded by a fraction of the brush radius and recheck topology after it.
	var original := _sweep
	var over_budget := false
	for factor: float in [0.0, 0.003, 0.008, 0.02, 0.05, 0.1]:
		if factor > 0.0:
			_sweep = _reduce(original, maxf(0.005, _radius * factor))
			_dirty = true
		if _dirty:
			_update()
		if _preview.size() > _limit:
			return {"ok": false, "error": "A region supports %d outlines across all areas. Join nearby patches or fill a cut first." % AREA_LIMIT}
		if _preview.is_empty():
			return {"ok": true, "points": [], "polygons": [[]], "selected": 0}
		if factor == 0.0:
			_index_anchors()
		var shapes := []
		var nearest := INF
		var selected := 0
		for index in _preview.size():
			if _untouched.has(index):
				var source_index: int = _untouched[index]
				var distance := _boxes[source_index].get_center().distance_squared_to(_last)
				if distance < nearest:
					nearest = distance
					selected = index
				shapes.append(_original[source_index])
				continue
			var polygon := _preserve_vertices(_preview[index].duplicate())
			if polygon.size() > Store.MAX_VERTICES:
				over_budget = true
				break
			var points := []
			for p in polygon:
				points.append(_anchors.get(p, [p.x, p.y]))
			if not _original.has(points) and Store._polygon(points).is_empty():
				break
			if Geometry2D.is_point_in_polygon(_last, polygon):
				nearest = 0.0
				selected = shapes.size()
			elif nearest > 0.0:
				for i in polygon.size():
					var at := Geometry2D.get_closest_point_to_segment(_last, polygon[i - 1], polygon[i])
					var distance := at.distance_squared_to(_last)
					if distance < nearest:
						nearest = distance
						selected = shapes.size()
			shapes.append(points)
		if shapes.size() == _preview.size():
			return {"ok": true, "points": shapes[0], "polygons": shapes, "selected": selected}
	return {"ok": false, "error": COMPLEX if over_budget else INVALID}
