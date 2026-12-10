extends RefCounted
## Finds a camera-centered fit for a sword's visible geometry.

const SEARCH_STEPS := 8

var _grip: Marker3D
var _bounds: AABB
var _mesh_bounds: Array[AABB]
var _mesh_points: PackedVector3Array
var _box := BoxShape3D.new()
var _query := PhysicsShapeQueryParameters3D.new()
var _overlap := PhysicsIntersectShapeResult3D.new()


func _init(grip: Marker3D) -> void:
	_grip = grip
	_query.shape = _box
	_overlap.max_intersections = 1
	var to_grip := grip.global_transform.affine_inverse()
	for node in grip.get_parent().find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null:
			continue
		var hull := mesh.mesh.create_convex_shape()
		if hull == null or hull.points.size() < 4:
			continue
		var mesh_to_grip := to_grip * mesh.global_transform
		var points_in_grip := mesh_to_grip * hull.points
		var bounds := AABB(points_in_grip[0], Vector3.ZERO)
		for point in points_in_grip:
			bounds = bounds.expand(point)
		_bounds = bounds if _mesh_points.is_empty() else _bounds.merge(bounds)
		_mesh_bounds.append(bounds)
		_mesh_points.append_array(points_in_grip)


func get_minimum_scale(camera: Camera3D, padding: float) -> float:
	if _mesh_points.is_empty() or not _grip.is_visible_in_tree():
		return 0.0
	var pose := _grip.global_transform
	var view := camera.get_camera_transform()
	var nearest := _nearest_depth(pose, view.origin, view.basis.z)
	var safe_depth := maxf(camera.near * 2.5, camera.near + padding)
	return clampf(safe_depth / maxf(nearest, safe_depth), 0.0, 1.0)


func get_scale_limit(
		camera: Camera3D, mask: int, padding: float, minimum: float, excluded: Array[RID]
) -> float:
	if _mesh_points.is_empty() or not _grip.is_visible_in_tree():
		return 1.0
	var space := camera.get_world_3d().direct_space_state
	var pose := _grip.global_transform
	var eye := camera.get_camera_transform().origin
	var local_eye := pose.affine_inverse() * eye
	var envelope := _bounds.expand(local_eye)
	var border := Vector3.ONE * (2.0 * padding)
	var basis := pose.basis.orthonormalized()
	var world_scale := pose.basis.get_scale().abs()
	_query.collision_mask = mask
	_query.exclude = excluded
	_query.transform = Transform3D(basis, pose * envelope.get_center())
	if not _overlaps(space, envelope.size * world_scale + border, _query.transform.origin):
		return 1.0

	# Each mesh has a nested envelope with the eye, which catches thin walls crossed by a blade.
	# Size and center are scaled explicitly so the physics query's transform stays unit scale.
	var limit := 1.0
	for bounds in _mesh_bounds:
		var part := bounds.expand(local_eye)
		var size := part.size * world_scale
		var center := pose * part.get_center()
		if not _overlaps(space, size * limit + border, eye.lerp(center, limit)):
			continue
		if _overlaps(space, size * minimum + border, eye.lerp(center, minimum)):
			return minimum
		var clear := minimum
		var blocked := limit
		for step in SEARCH_STEPS:
			var scale := (clear + blocked) * 0.5
			if _overlaps(space, size * scale + border, eye.lerp(center, scale)):
				blocked = scale
			else:
				clear = scale
		limit = clear
	return limit


func _overlaps(space: PhysicsDirectSpaceState3D, size: Vector3, center: Vector3) -> bool:
	_box.size = size.max(Vector3.ONE * 0.001)
	_query.transform.origin = center
	return space.intersect_shape_into(_query, _overlap)


func _nearest_depth(pose: Transform3D, eye: Vector3, view_back: Vector3) -> float:
	var local_back := pose.basis.transposed() * view_back
	var closest_offset := -INF
	for point in _mesh_points:
		closest_offset = maxf(closest_offset, point.dot(local_back))
	return (eye - pose.origin).dot(view_back) - closest_offset
