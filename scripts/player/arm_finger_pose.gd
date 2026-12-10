@tool
extends SkeletonModifier3D
## Applies keyable joint rotations, grip, curl, and hand gestures.

const ArmHandControl = preload("res://scripts/player/arm_hand_control.gd")
const ArmFingerControl = preload("res://scripts/player/arm_finger_control.gd")
const _GRIP_DIGITS: Array[String] = ["index", "middle", "ring", "pinky", "thumb"]

## Wrist follower and grip control for the left hand.
@export var left_hand: ArmHandControl
## Wrist follower and grip control for the right hand.
@export var right_hand: ArmHandControl
## Full-grip local poses sampled from the MetaHuman DNA for the finger helper bones.
@export var grip_corrective_poses: Dictionary[StringName, Transform3D]:
	set(value):
		grip_corrective_poses = value
		if is_node_ready():
			_bind_grip_correctives()

@export_group("Gesture Angles")
## Degrees of thumb sweep across the palm (X) and lift toward the fingers (Y) at full opposition.
@export var thumb_opposition_degrees := Vector2(27.0, 13.0)
## Signed spreads at full fan, in degrees for index, middle, ring, and pinky in that order.
@export var finger_spread_degrees := Vector4(14.0, 0.0, -9.0, -17.0)

var _left_controls: Array[ArmFingerControl]
var _right_controls: Array[ArmFingerControl]
var _grip_corrective_bones: Dictionary[String, PackedInt32Array]


func _ready() -> void:
	_left_controls = _find_controls(left_hand)
	_right_controls = _find_controls(right_hand)
	_bind_grip_correctives()
	var skeleton := get_skeleton()
	if skeleton:
		skeleton.skeleton_updated.connect(_align_controls.bind(skeleton))


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	_apply_hand_pose(skeleton, left_hand, _left_controls)
	_apply_hand_pose(skeleton, right_hand, _right_controls)
	_apply_grip_correctives(skeleton, left_hand, "l")
	_apply_grip_correctives(skeleton, right_hand, "r")


func _bind_grip_correctives() -> void:
	_grip_corrective_bones.clear()
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	for bone_name in grip_corrective_poses:
		var bone := skeleton.find_bone(bone_name)
		if bone < 0:
			continue
		var name_string := String(bone_name)
		var side := name_string.get_slice("_", name_string.get_slice_count("_") - 1)
		var group := name_string.get_slice("_", 0) + "_" + side
		var bones: PackedInt32Array = _grip_corrective_bones.get(group, PackedInt32Array())
		bones.append(bone)
		_grip_corrective_bones[group] = bones


func _find_controls(hand: ArmHandControl) -> Array[ArmFingerControl]:
	var controls: Array[ArmFingerControl] = []
	if hand == null:
		return controls
	for node in hand.find_children("*", "Node3D", true, false):
		if node is ArmFingerControl:
			controls.append(node)
	# Align the shared digit frames before the frames nested below them.
	controls.sort_custom(func(a: ArmFingerControl, b: ArmFingerControl) -> bool:
		return a.get_path().get_name_count() < b.get_path().get_name_count())
	return controls


func _apply_hand_pose(
		skeleton: Skeleton3D, hand: ArmHandControl, controls: Array[ArmFingerControl]
) -> void:
	if not is_instance_valid(hand):
		return
	for control in controls:
		if not is_instance_valid(control):
			continue
		var bone := skeleton.find_bone(control.bone_name)
		if bone == -1:
			continue
		var rest := skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
		var manual_rotation := rest.inverse() * control.quaternion
		var rotation := _get_gesture_rotation(skeleton, bone, control.bone_name, hand)
		rotation *= _get_grip_rotation(control, hand) * manual_rotation
		if not rotation.is_equal_approx(Quaternion.IDENTITY):
			skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_pose_rotation(bone) * rotation)


func _align_controls(skeleton: Skeleton3D) -> void:
	_align_hand_controls(skeleton, left_hand, _left_controls)
	_align_hand_controls(skeleton, right_hand, _right_controls)


func _align_hand_controls(
		skeleton: Skeleton3D, hand: ArmHandControl, controls: Array[ArmFingerControl]
) -> void:
	if not is_instance_valid(hand) or not hand.is_visible_in_tree():
		return
	var skeleton_transform := skeleton.global_transform
	for control in controls:
		if not is_instance_valid(control):
			continue
		var bone := skeleton.find_bone(control.bone_name)
		if bone >= 0:
			control.align_to_joint(skeleton_transform * skeleton.get_bone_global_pose(bone))


func _get_gesture_rotation(
		skeleton: Skeleton3D, bone: int, bone_name: StringName, hand: ArmHandControl
) -> Quaternion:
	if bone_name.get_slice("_", 1) != "01":
		return Quaternion.IDENTITY
	var digit := bone_name.get_slice("_", 0)
	var degrees := Vector2.ZERO
	if digit == "thumb":
		var amount := clampf(hand.thumb_opposition, 0.0, 1.0)
		degrees = Vector2(-thumb_opposition_degrees.x, thumb_opposition_degrees.y) * amount
	else:
		var digit_index := _GRIP_DIGITS.find(digit)
		if digit_index >= 0:
			degrees.x = finger_spread_degrees[digit_index] * clampf(hand.finger_spread, 0.0, 1.0)
	var wrist_bone := hand.bone_idx
	if degrees.is_zero_approx() or wrist_bone < 0 or wrist_bone >= skeleton.get_bone_count():
		return Quaternion.IDENTITY

	# Convert the wrist's palm axes to the joint's rest frame.
	# The mirrored hands use opposite segment directions with the same local rotation axes.
	var wrist_rest := skeleton.get_bone_global_rest(wrist_bone).basis
	var wrist_to_joint := skeleton.get_bone_global_rest(bone).basis.inverse() * wrist_rest
	var sweep := Quaternion(wrist_to_joint.y.normalized(), deg_to_rad(degrees.x))
	if is_zero_approx(degrees.y):
		return sweep
	var lift := Quaternion(wrist_to_joint.z.normalized(), deg_to_rad(degrees.y))
	return lift * sweep


func _get_grip_rotation(control: ArmFingerControl, hand: ArmHandControl) -> Quaternion:
	var curl := _get_curl_amount(hand, control.bone_name.get_slice("_", 0))
	if is_zero_approx(curl):
		return Quaternion.IDENTITY
	var full_grip := Quaternion.from_euler(control.grip_rotation_degrees * (PI / 180.0))
	return Quaternion.IDENTITY.slerp(full_grip, curl)


func _apply_grip_correctives(skeleton: Skeleton3D, hand: ArmHandControl, side: String) -> void:
	if not is_instance_valid(hand):
		return
	for digit in _GRIP_DIGITS:
		var amount := _get_curl_amount(hand, digit)
		if is_zero_approx(amount):
			continue
		var bones: PackedInt32Array = _grip_corrective_bones.get(digit + "_" + side, PackedInt32Array())
		for bone in bones:
			var pose := skeleton.get_bone_pose(bone)
			var full_grip: Transform3D = grip_corrective_poses.get(skeleton.get_bone_name(bone), pose)
			skeleton.set_bone_pose(bone, pose.interpolate_with(full_grip, amount))


func _get_curl_amount(hand: ArmHandControl, digit: String) -> float:
	var offset: Variant = hand.get(digit + "_curl")
	return clampf(hand.grip + (float(offset) if offset != null else 0.0), 0.0, 1.0)
