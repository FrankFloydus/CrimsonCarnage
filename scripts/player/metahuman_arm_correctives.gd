@tool
extends SkeletonModifier3D
## Drives the MetaHuman twist joints and corrective roots from the solved arm pose.

const _BONE_NAMES: Array[StringName] = [
	&"upperarm", &"lowerarm", &"hand",
	&"upperarm_twist_01", &"upperarm_twist_02",
	&"lowerarm_twist_02", &"lowerarm_twist_01",
	&"upperarm_correctiveRoot", &"lowerarm_correctiveRoot",
]

## Fraction of the segment's twist at the helper closest to its start.
@export_range(0.0, 1.0, 0.01) var near_twist_share := 0.2
## Fraction of the segment's twist at the helper closest to its end.
@export_range(0.0, 1.0, 0.01) var far_twist_share := 0.8
## Portion of shoulder and elbow swing removed at their corrective roots.
@export_range(0.0, 1.0, 0.01) var swing_correction := 0.5

var _arms: Array[Dictionary]


func _ready() -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	for side in ["l", "r"]:
		var bones: Dictionary[StringName, int] = {}
		for part in _BONE_NAMES:
			var bone := skeleton.find_bone("%s_%s" % [part, side])
			if bone < 0:
				break
			bones[part] = bone
		if bones.size() == _BONE_NAMES.size():
			_arms.append(bones)


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	for arm in _arms:
		var shoulder := _get_rotation_delta(skeleton, arm[&"upperarm"])
		var elbow := _get_rotation_delta(skeleton, arm[&"lowerarm"])
		var wrist := _get_rotation_delta(skeleton, arm[&"hand"])
		var shoulder_twist := _extract_twist(shoulder).inverse()
		var elbow_twist := _extract_twist(elbow).inverse()
		var wrist_twist := _extract_twist(wrist)

		# Upper-arm helpers already inherit the shoulder twist from their parent.
		_apply_rotation_delta(skeleton, arm[&"upperarm_twist_01"],
				Quaternion.IDENTITY.slerp(shoulder_twist, 1.0 - near_twist_share))
		_apply_rotation_delta(skeleton, arm[&"upperarm_twist_02"],
				Quaternion.IDENTITY.slerp(shoulder_twist, 1.0 - far_twist_share))
		_apply_rotation_delta(skeleton, arm[&"lowerarm_twist_02"],
				Quaternion.IDENTITY.slerp(wrist_twist, near_twist_share))
		_apply_rotation_delta(skeleton, arm[&"lowerarm_twist_01"],
				Quaternion.IDENTITY.slerp(wrist_twist, far_twist_share))
		_apply_rotation_delta(skeleton, arm[&"upperarm_correctiveRoot"],
				_corrective_rotation(shoulder, shoulder_twist))
		_apply_rotation_delta(skeleton, arm[&"lowerarm_correctiveRoot"],
				_corrective_rotation(elbow, elbow_twist))


func _get_rotation_delta(skeleton: Skeleton3D, bone: int) -> Quaternion:
	var rest := skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
	return (rest.inverse() * skeleton.get_bone_pose_rotation(bone)).normalized()


func _extract_twist(rotation: Quaternion) -> Quaternion:
	# The imported MetaHuman shoulder, elbow, and wrist use local X as the twist axis.
	var twist := Quaternion(rotation.x, 0.0, 0.0, rotation.w)
	if is_zero_approx(twist.length_squared()):
		return Quaternion.IDENTITY
	return twist.normalized()


func _corrective_rotation(rotation: Quaternion, inverse_twist: Quaternion) -> Quaternion:
	var inverse_swing := (rotation * inverse_twist).inverse()
	return inverse_twist * Quaternion.IDENTITY.slerp(inverse_swing, swing_correction)


func _apply_rotation_delta(skeleton: Skeleton3D, bone: int, rotation: Quaternion) -> void:
	var rest := skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
	skeleton.set_bone_pose_rotation(bone, (rest * rotation).normalized())
