@tool
extends Node3D
## Keyable local rotation for a single joint of the imported hand.

@export_storage var bone_name: StringName

## Local rotation added at full Grip, in degrees. The neutral joint pose applies at Grip 0.
@export var grip_rotation_degrees := Vector3.ZERO

## Center of the control ring in the solved joint's local coordinates, in centimeters.
@export var ring_offset := Vector3.ZERO

@onready var _ring := get_node_or_null(^"ControlShape") as MeshInstance3D


## Place the control at the solved joint while keeping its keyable transform local to the posing frame.
func align_to_joint(joint_pose: Transform3D) -> void:
	if not is_instance_valid(_ring):
		return
	var frame := get_parent_node_3d()
	var frame_pose := joint_pose * transform.affine_inverse()
	if not frame.global_transform.is_equal_approx(frame_pose):
		frame.global_transform = frame_pose
	var ring_pose := Transform3D(Basis.IDENTITY, ring_offset)
	if not _ring.transform.is_equal_approx(ring_pose):
		_ring.transform = ring_pose
