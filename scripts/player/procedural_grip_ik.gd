extends SkeletonModifier3D
## Adds camera-relative grip motion to the authored arm pose during gameplay.

## MainGrip marker of the weapon attached to the solved left wrist.
@export var left_grip: Marker3D
## MainGrip marker of the weapon attached to the solved right wrist.
@export var right_grip: Marker3D

var _left: ArmChain
var _right: ArmChain
var _camera: Camera3D
var _left_offset := Transform3D.IDENTITY
var _right_offset := Transform3D.IDENTITY


func _ready() -> void:
	_left = _bind_arm(left_grip)
	_right = _bind_arm(right_grip)


func start_gameplay() -> void:
	get_skeleton().modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL


func advance_pose(delta: float, camera: Camera3D, left: Transform3D, right: Transform3D) -> void:
	_camera = camera
	_left_offset = left
	_right_offset = right
	active = (
			not left.is_equal_approx(Transform3D.IDENTITY)
			or not right.is_equal_approx(Transform3D.IDENTITY)
	)
	# Resolve the authored pose and wrist attachments on the movement tick.
	var skeleton := get_skeleton()
	skeleton.advance(delta)
	skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)


func set_swords_present(present: bool) -> void:
	_set_sword_present(_left, present)
	_set_sword_present(_right, present)


func _process_modification_with_delta(_delta: float) -> void:
	if not is_instance_valid(_camera):
		return
	var skeleton := get_skeleton()
	var camera_to_skeleton := skeleton.global_basis.inverse() * _camera.global_basis
	_apply_offset(skeleton, _left, _left_offset, camera_to_skeleton)
	_apply_offset(skeleton, _right, _right_offset, camera_to_skeleton)


func _bind_arm(grip: Marker3D) -> ArmChain:
	var node: Node3D = grip
	while node != null and not node is BoneAttachment3D:
		node = node.get_parent_node_3d()
	var attachment := node as BoneAttachment3D
	var skeleton := get_skeleton()
	if attachment == null or skeleton == null:
		return null
	var wrist := skeleton.find_bone(attachment.bone_name)
	var forearm := skeleton.get_bone_parent(wrist) if wrist >= 0 else -1
	var upper_arm := skeleton.get_bone_parent(forearm) if forearm >= 0 else -1
	if upper_arm < 0:
		return null
	var arm := ArmChain.new()
	arm.grip = grip
	arm.sword = grip.get_parent_node_3d()
	arm.attachment = attachment
	arm.upper_arm = upper_arm
	arm.forearm = forearm
	arm.wrist = wrist
	return arm


func _set_sword_present(arm: ArmChain, present: bool) -> void:
	if arm == null or not is_instance_valid(arm.sword):
		return
	if present:
		arm.sword.visible = arm.sword_was_visible
	else:
		arm.sword_was_visible = arm.sword.visible
		arm.sword.hide()


func _apply_offset(
		skeleton: Skeleton3D, arm: ArmChain, offset: Transform3D,
		camera_to_skeleton: Basis
) -> void:
	if arm == null or not is_instance_valid(arm.grip) or offset.is_equal_approx(Transform3D.IDENTITY):
		return
	var wrist := skeleton.get_bone_global_pose(arm.wrist)
	# The attachment follows after the modifiers. Only use it to read the wrist-relative grip.
	var wrist_to_grip := arm.attachment.global_transform.affine_inverse() * arm.grip.global_transform
	var grip := wrist * wrist_to_grip
	var camera_axes := camera_to_skeleton.orthonormalized()
	var turn := camera_axes * offset.basis * camera_axes.transposed()
	var target := grip.origin + camera_to_skeleton * offset.origin + turn * (wrist.origin - grip.origin)
	var moves_wrist := not target.is_equal_approx(wrist.origin)
	if moves_wrist:
		_solve_position(skeleton, arm, wrist.origin, target)
	if moves_wrist or not offset.basis.is_equal_approx(Basis.IDENTITY):
		_set_rotation(skeleton, arm.wrist, (turn * wrist.basis).orthonormalized().get_rotation_quaternion())


func _solve_position(skeleton: Skeleton3D, arm: ArmChain, wrist: Vector3, target: Vector3) -> void:
	var shoulder := skeleton.get_bone_global_pose(arm.upper_arm)
	var elbow := skeleton.get_bone_global_pose(arm.forearm)
	var upper := elbow.origin - shoulder.origin
	var lower := wrist - elbow.origin
	var upper_length := upper.length()
	var lower_length := lower.length()
	var authored_axis := (wrist - shoulder.origin).normalized()
	var toward_target := target - shoulder.origin
	if is_zero_approx(upper_length) or is_zero_approx(lower_length):
		return
	if authored_axis.is_zero_approx() or toward_target.is_zero_approx():
		return

	# Carry the keyed elbow plane with the reach, then solve the two fixed segment lengths.
	var bend := upper.slide(authored_axis)
	if bend.length() < upper_length * 0.0001:
		bend = shoulder.basis.y.slide(authored_axis).normalized()
		if bend.is_zero_approx():
			bend = shoulder.basis.z.slide(authored_axis).normalized()
	var axis := toward_target.normalized()
	bend = Quaternion(authored_axis, axis) * bend.normalized()
	var margin := minf(upper_length, lower_length) * 0.00001
	var distance := clampf(
			toward_target.length(), absf(upper_length - lower_length) + margin,
			upper_length + lower_length - margin
	)
	var along := (distance * distance + upper_length * upper_length - lower_length * lower_length)
	along /= 2.0 * distance
	var away := sqrt(maxf(upper_length * upper_length - along * along, 0.0))
	var upper_target := axis * along + bend * away
	var lower_target := axis * distance - upper_target

	# Shortest-arc swings carry the authored axial roll through the correction.
	var shoulder_turn := Quaternion(upper.normalized(), upper_target.normalized())
	_set_rotation(skeleton, arm.upper_arm, shoulder_turn * shoulder.basis.get_rotation_quaternion())
	var elbow_rotation := skeleton.get_bone_global_pose(arm.forearm).basis.get_rotation_quaternion()
	var elbow_turn := Quaternion((shoulder_turn * lower).normalized(), lower_target.normalized())
	_set_rotation(skeleton, arm.forearm, elbow_turn * elbow_rotation)


func _set_rotation(skeleton: Skeleton3D, bone: int, rotation: Quaternion) -> void:
	var parent := skeleton.get_bone_parent(bone)
	var parent_basis := skeleton.get_bone_global_pose(parent).basis.orthonormalized()
	var local_rotation := parent_basis.get_rotation_quaternion().inverse() * rotation
	skeleton.set_bone_pose_rotation(bone, local_rotation.normalized())


class ArmChain:
	var grip: Marker3D
	var sword: Node3D
	var sword_was_visible: bool
	var attachment: BoneAttachment3D
	var upper_arm: int
	var forearm: int
	var wrist: int
