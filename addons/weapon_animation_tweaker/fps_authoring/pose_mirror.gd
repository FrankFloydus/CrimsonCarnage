@tool
extends RefCounted
## Reflects paired control poses using the neutral axes of each side of PlayerArms.

const FingerControl = preload("res://scripts/player/arm_finger_control.gd")
const GripSocket = preload("res://scripts/player/weapon_grip_socket.gd")
const _REST_POSE := &"_rest_pose"
const _REFLECTION := Basis(Vector3.LEFT, Vector3.UP, Vector3.BACK)


## Return the source and mirrored local transform for each matched destination control.
static func build_pose(rig: Node3D, controls: Array[Node3D], source_is_left: bool) -> Dictionary:
	var skeleton := rig.find_child("Skeleton3D", true, false) as Skeleton3D
	var fk_followers: Dictionary[Node3D, Node3D] = {}
	for follower: RemoteTransform3D in rig.find_children("*", "RemoteTransform3D", true, false):
		var target := follower.get_node_or_null(follower.remote_path) as Node3D
		if target != null:
			fk_followers[target] = follower
	var rest_axes: Dictionary[Node3D, Basis] = {}
	var pose := {}
	for source in controls:
		if not String(source.name).ends_with("_L" if source_is_left else "_R"):
			continue
		var target := rig.get_node_or_null(_counterpart_path(rig.get_path_to(source), source_is_left)) as Node3D
		if target == null or target not in controls:
			continue
		var source_axes := _rest_axes(source, rig, skeleton, fk_followers, rest_axes)
		var target_axes := _rest_axes(target, rig, skeleton, fk_followers, rest_axes)
		pose[target] = {
			"source": source,
			"transform": _reflect_pose(
				source, _local_rest(source, skeleton), _local_rest(target, skeleton),
				target_axes.transposed() * _REFLECTION * source_axes
			),
		}
	return pose


static func _counterpart_path(path: NodePath, source_is_left: bool) -> NodePath:
	var source_prefix := "Left" if source_is_left else "Right"
	var target_prefix := "Right" if source_is_left else "Left"
	var source_suffix := "_L" if source_is_left else "_R"
	var target_suffix := "_R" if source_is_left else "_L"
	var parts := PackedStringArray()
	for index in path.get_name_count():
		var part := String(path.get_name(index))
		if part.begins_with(source_prefix):
			part = target_prefix + part.trim_prefix(source_prefix)
		if part.ends_with(source_suffix):
			part = part.trim_suffix(source_suffix) + target_suffix
		parts.append(part)
	return NodePath("/".join(parts))


static func _local_rest(node: Node3D, skeleton: Skeleton3D) -> Transform3D:
	if node.has_meta(_REST_POSE):
		return node.get_meta(_REST_POSE)
	if node is FingerControl and skeleton != null:
		var bone := skeleton.find_bone(node.bone_name)
		if bone >= 0:
			return skeleton.get_bone_rest(bone)
	if node is GripSocket:
		if node.preset != null:
			return Transform3D(
				Basis.from_euler(node.preset.rotation_degrees * (PI / 180.0)), node.preset.position
			)
		return Transform3D.IDENTITY
	return node.transform


static func _rest_axes(
	node: Node3D, rig: Node3D, skeleton: Skeleton3D,
	fk_followers: Dictionary[Node3D, Node3D], cache: Dictionary[Node3D, Basis]
) -> Basis:
	if node == null or node == rig:
		return Basis.IDENTITY
	if cache.has(node):
		return cache[node]
	var axes: Basis
	if fk_followers.has(node):
		# FK parents follow a clavicle remotely. Use that follower's neutral axes.
		axes = _rest_axes(fk_followers[node], rig, skeleton, fk_followers, cache)
	elif skeleton != null and (node is FingerControl or node is BoneAttachment3D):
		# The preview aligns these nodes to solved bones, so their live frames are pose dependent.
		var bone := skeleton.find_bone(node.bone_name)
		if bone >= 0:
			axes = _rest_axes(skeleton, rig, skeleton, fk_followers, cache) * skeleton.get_bone_global_rest(bone).basis
		else:
			axes = _parent_rest_axes(node, rig, skeleton, fk_followers, cache)
	else:
		axes = _parent_rest_axes(node, rig, skeleton, fk_followers, cache)
	cache[node] = axes.orthonormalized()
	return cache[node]


static func _parent_rest_axes(
	node: Node3D, rig: Node3D, skeleton: Skeleton3D,
	fk_followers: Dictionary[Node3D, Node3D], cache: Dictionary[Node3D, Basis]
) -> Basis:
	return _rest_axes(node.get_parent_node_3d(), rig, skeleton, fk_followers, cache) * _local_rest(node, skeleton).basis


static func _reflect_pose(
	source: Node3D, source_rest: Transform3D, target_rest: Transform3D, reflected_axes: Basis
) -> Transform3D:
	var source_basis := source_rest.basis.orthonormalized()
	var target_basis := target_rest.basis.orthonormalized()
	var rotation_offset := source_basis.transposed() * Basis(source.quaternion)
	var position_offset := source_basis.transposed() * (source.position - source_rest.origin)
	var rotation := target_basis * reflected_axes * rotation_offset * reflected_axes.transposed()
	var position := target_rest.origin + target_basis * (reflected_axes * position_offset)
	return Transform3D(rotation.orthonormalized().scaled_local(source.scale), position)
