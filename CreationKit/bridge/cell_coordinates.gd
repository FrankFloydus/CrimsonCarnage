extends Node2D

# StreamingWorld's coordinate labels use the Godot editor viewport. The Kit
# uses a game camera and Cell View's worldspace X/Z indices across partitions.
const TerrainCatalog := preload("terrain_catalog.gd")
const FONT_SIZE := 16
const NEIGHBOURHOOD := 6
const LABEL_LIMIT := 32
const NO_CELL := Vector2i.MAX

var _camera: Camera3D
var _anchor: StreamingWorld
var _anchor_cell: Vector2i
var _step := 1
var _partition_size := Vector2i.ONE
var _extent := Rect2i()
var _partitions := {}
var _nearby: Dictionary[Terrain, bool] = {}
var _candidates: Array[Vector2i] = []
var _labels: Dictionary[Vector2i, Rect2] = {}
var _hover := NO_CELL
var _cursor := Vector2.INF
var _screen := Rect2()
var _pose := Transform3D.IDENTITY
var _last_sample := 0
var _last_layout := 0
var _stale := true


func _init(camera: Camera3D, worlds: Array[StreamingWorld]) -> void:
	show_behind_parent = true
	_camera = camera
	for world in worlds:
		var offset := Vector2i(world.get_meta(&"cell_offset", Vector2i.ZERO))
		var cells := Rect2i(offset, world.get_cell_count())
		if not _anchor:
			_anchor = world
			_anchor_cell = offset
			_step = world.get_cell_size()
			_extent = cells
			var span := int(world.get_parent().get_meta(&"region_size", 0))
			_partition_size = Vector2i.ONE * span if span > 0 else cells.size.max(Vector2i.ONE)
		else:
			_extent = _extent.merge(cells)
		_partitions[offset] = {"world": world, "terrain": TerrainCatalog._terrain(world)}
	for z in range(-NEIGHBOURHOOD, NEIGHBOURHOOD + 1):
		for x in range(-NEIGHBOURHOOD, NEIGHBOURHOOD + 1):
			_candidates.append(Vector2i(x, z))
	_candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.length_squared() < b.length_squared())


func invalidate() -> void:
	_stale = true


func _index(point: Vector3) -> Vector2i:
	var local := _anchor.to_local(point) + _anchor.get_origin_offset()
	return _anchor_cell + Vector2i((Vector2(local.x, local.z) / _step).floor())


func update_view(pivot: Vector3, cursor: Vector2, editing: bool) -> void:
	if not visible or not _anchor:
		return
	var screen := get_viewport_rect()
	var now := Time.get_ticks_msec()
	# Camera3D projects with its interpolated transform. A navigation stop can
	# leave one more rendered pose even after global_transform stops changing.
	var pose := _camera.get_camera_transform()
	var moved := _stale or _pose != pose or screen != _screen
	if moved or (editing and now - _last_layout >= 80):
		_pose = pose
		_screen = screen
		_stale = false
		_last_layout = now
		_layout(pivot)
		queue_redraw()
	if moved or cursor != _cursor or editing:
		if now - _last_sample < 32:
			# Keep a pending hit for the frame after a short camera movement.
			_cursor = Vector2.INF
			return
		_last_sample = now
		_cursor = cursor
		var cell := _pick(cursor)
		if cell != _hover:
			_hover = cell
			queue_redraw()


func _pick(screen: Vector2) -> Vector2i:
	if not _screen.has_point(screen):
		return NO_CELL
	var origin := _camera.project_ray_origin(screen)
	var direction := _camera.project_ray_normal(screen)
	var distance := _camera.far * _camera.far
	var cell := NO_CELL
	# Trace only the height sources already available in the neighbourhood.
	# Hydrating a distant partition just to display a label would stall a stroke.
	for terrain in _nearby:
		var hit: Variant = terrain.pick_surface(origin, direction)
		if hit is Vector3 and origin.distance_squared_to(hit) < distance:
			distance = origin.distance_squared_to(hit)
			cell = _index(hit)
	return cell if _extent.has_point(cell) else NO_CELL


func _layout(pivot: Vector3) -> void:
	_labels.clear()
	_nearby.clear()
	var projected := _screen.size.y * _step / (2.0 * tan(deg_to_rad(_camera.fov) * 0.5) *
			maxf(0.1, _pose.origin.distance_to(pivot)))
	var stride := maxi(1, floori(66.0 / maxf(0.001, projected)))
	var focus := _index(pivot).clamp(_extent.position, _extent.end - Vector2i.ONE)
	# Keep samples anchored to the grid when zoomed far out.
	focus -= (focus - _extent.position) % stride
	for delta in _candidates:
		var cell := focus + delta * stride
		if not _extent.has_point(cell):
			continue
		var offset := cell - (cell - _extent.position) % _partition_size
		if not _partitions.has(offset):
			continue
		var partition: Dictionary = _partitions[offset]
		var world: StreamingWorld = partition.world
		var local := cell - offset
		if not world.has_authored_cell(local) or not world.is_visible_in_tree():
			continue
		var start := local * _step
		var size := (world.get_world_size() - start).min(Vector2i.ONE * _step)
		var center := Vector2(start) + Vector2(size) * 0.5
		var point := Vector3(center.x, 0, center.y)
		var terrain: Terrain = partition.terrain
		if terrain:
			_nearby[terrain] = true
			var ground := terrain.sample_foliage_ground(center)
			if not ground.is_empty():
				point = ground.position
		point = world.to_global(point - world.get_origin_offset())
		if _camera.is_position_behind(point):
			continue
		var at := _camera.unproject_position(point)
		if not _screen.has_point(at):
			continue
		var dimensions := _label_size(_text(cell))
		var rect := Rect2((at - dimensions * 0.5).round(), dimensions)
		if _screen.grow(-4).encloses(rect) and _free(rect):
			_labels[cell] = rect
			if _labels.size() == LABEL_LIMIT:
				break


func _free(rect: Rect2) -> bool:
	var area := rect.grow(6)
	for cell in _labels:
		if area.intersects(_labels[cell]):
			return false
	return true


static func _text(cell: Vector2i) -> String:
	return "%d, %d" % [cell.x, cell.y]


static func _label_size(text: String) -> Vector2:
	return ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).ceil() + Vector2(16, 6)


func _draw() -> void:
	var badge := Rect2()
	if _hover != NO_CELL and not _labels.has(_hover):
		var text := "Cell " + _text(_hover)
		var size := _label_size(text)
		badge = Rect2(_screen.end - size - Vector2(12, 12), size)
		if _screen.encloses(badge):
			_label(text, badge, true)
	for cell in _labels:
		if not _labels[cell].intersects(badge.grow(6)):
			_label(_text(cell), _labels[cell], cell == _hover)


func _label(text: String, rect: Rect2, active: bool) -> void:
	var ink := Color("#fff9df") if active else Color("#ffdf82")
	draw_rect(rect, Color("#10151ce6"))
	draw_rect(rect, Color(ink, 0.92 if active else 0.35), false, 1)
	var baseline := rect.position + Vector2(8, 3 + ThemeDB.fallback_font.get_ascent(FONT_SIZE))
	draw_string(ThemeDB.fallback_font, baseline.round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, ink)
