@tool
extends MeshInstance3D
## Drives the exported Manny elbow shapes from the final IK, FK, or animation pose.

const _SIDES := ["l", "r"]
const _ARM_BONES := ["upperarm", "lowerarm", "hand"]

var _rig: Skeleton3D
var _bound_mesh: Mesh
var _arms: Array[PackedInt32Array] = []


func _ready() -> void:
	_rig = get_node_or_null(skeleton) as Skeleton3D
	if _rig == null:
		return
	# This signal runs while the final modifier pose is available, before skin upload.
	_rig.skeleton_updated.connect(_update_correctives)
	_update_correctives()


func _resolve_bindings() -> void:
	_arms.clear()
	_bound_mesh = mesh
	if mesh == null:
		return
	for side in _SIDES:
		var indices := PackedInt32Array()
		for part in _ARM_BONES:
			var bone_name := "%s_%s" % [part, side]
			var index := _rig.find_bone(bone_name + "_2")
			indices.append(index if index >= 0 else _rig.find_bone(bone_name))
		if indices.has(-1):
			continue
		indices.append(find_blend_shape_by_name("Elbow_InnerVolume_" + side.to_upper()))
		indices.append(find_blend_shape_by_name("Elbow_CreaseFill_" + side.to_upper()))
		_arms.append(indices)


func _update_correctives() -> void:
	# A queued skeleton signal can arrive while the editor reloads an inherited rig.
	if not is_inside_tree() or not is_instance_valid(_rig):
		return
	if _bound_mesh != mesh:
		_resolve_bindings()
	for arm in _arms:
		var shoulder := _rig.get_bone_global_pose(arm[0]).origin
		var elbow := _rig.get_bone_global_pose(arm[1]).origin
		var wrist := _rig.get_bone_global_pose(arm[2]).origin
		var bend := (elbow - shoulder).angle_to(wrist - elbow)
		_apply_weight(arm[3], _bend_weight(bend, 0.872665, 0.698132, 1.832596, 0.523599, 0.24))
		_apply_weight(arm[4], _bend_weight(bend, 1.0, 0.832596, 1.867502, 0.488692, 0.18))


func _apply_weight(index: int, weight: float) -> void:
	if index >= 0 and not is_equal_approx(get_blend_shape_value(index), weight):
		set_blend_shape_value(index, weight)


# These ramps reproduce the angle drivers authored for the two Blender shapes.
func _bend_weight(
		bend: float, start: float, rise: float, taper: float, fall: float, floor_weight: float
) -> float:
	var activation := _cosine_ramp((bend - start) / rise)
	var retention := lerpf(1.0, floor_weight, _cosine_ramp((bend - taper) / fall))
	return activation * retention


func _cosine_ramp(progress: float) -> float:
	return 0.5 * (1.0 - cos(PI * clampf(progress, 0.0, 1.0)))
