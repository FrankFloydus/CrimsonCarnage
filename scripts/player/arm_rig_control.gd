@tool
extends Node3D

## Determines which controls pose this arm.
enum Mode {
	## Move the wrist target and use the elbow target to steer the bend.
	IK,
	## Rotate the upper arm, forearm, and wrist in a hierarchy.
	FK,
}

@export_storage var mode: int = Mode.IK:
	set(value):
		if mode == value:
			return
		mode = value
		if is_node_ready():
			_apply_mode()

@onready var _ik_controls: Node3D = $IK
@onready var _fk_controls: Node3D = $FK
@onready var _skeleton: Skeleton3D = $"../../MetaHumanSkeleton/Skeleton3D"
@onready var _ik_solver := _skeleton.get_node(String(name) + "IK") as TwoBoneIK3D
@onready var _ik_wrist := _skeleton.get_node(String(name).trim_suffix("Arm") + "WristIK") as CopyTransformModifier3D
@onready var _fk_rotations := _skeleton.get_node(String(name) + "FK") as CopyTransformModifier3D


func _ready() -> void:
	_apply_mode()


func _apply_mode() -> void:
	var use_ik := mode == Mode.IK
	_ik_controls.visible = use_ik
	_fk_controls.visible = not use_ik
	_ik_solver.active = use_ik
	_ik_wrist.active = use_ik
	_fk_rotations.active = not use_ik
