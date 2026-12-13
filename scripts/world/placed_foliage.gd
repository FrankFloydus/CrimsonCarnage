@tool
extends Node3D

# Individual references use the published type. Keep its embedded mesh or scene
# in the source resource, so saving the world never duplicates that geometry.
var _model: Node3D
var _body: StaticBody3D

## Published foliage model for this reference. Clearing it also removes the optional collision capsule.
@export var species: FoliageType:
	set(value):
		species = value
		_refresh()


func _refresh() -> void:
	if is_instance_valid(_model):
		_model.free()
	if is_instance_valid(_body):
		_body.free()
	if species == null:
		return
	if species.source is PackedScene:
		var root: Node = species.source.instantiate()
		if not root is Node3D:
			if root != null:
				root.free()
			return
		_model = root
	elif species.source is Mesh:
		var mesh := MeshInstance3D.new()
		mesh.mesh = species.source
		_model = mesh
	else:
		return
	add_child(_model)
	var meshes := _model.find_children("*", "MeshInstance3D", true, false)
	if _model is MeshInstance3D:
		meshes.append(_model)
	var bottom := INF
	for mesh: MeshInstance3D in meshes:
		if mesh.mesh == null:
			continue
		if not species.cast_shadows:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.visibility_range_end = species.cull_distance
		mesh.lod_bias = species.lod_bias
		var pose := mesh.transform
		var parent := mesh.get_parent_node_3d()
		while parent != null and parent != self:
			pose = parent.transform * pose
			parent = parent.get_parent_node_3d()
		bottom = minf(bottom, (pose * mesh.get_aabb()).position.y)
	if species.auto_ground_contact and is_finite(bottom):
		_model.position.y -= bottom
	var offset := (species.height_offset.x + species.height_offset.y) * 0.5
	_model.position.y += offset
	if species.collision_radius > 0:
		_body = StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var capsule := CapsuleShape3D.new()
		capsule.radius = species.collision_radius
		capsule.height = maxf(species.collision_height, 2.0 * capsule.radius)
		shape.shape = capsule
		shape.position.y = offset + capsule.height * 0.5
		_body.add_child(shape)
		add_child(_body)
