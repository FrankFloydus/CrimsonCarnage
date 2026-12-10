@tool
extends Node3D
## Displays the animation controls and restores the neutral pose in the 3D editor.

const ArmFingerControl = preload("res://scripts/player/arm_finger_control.gd")
const ArmHandControl = preload("res://scripts/player/arm_hand_control.gd")
const _REST_POSE := &"_rest_pose"
const _HAND_POSE_PROPERTIES: Array[StringName] = [
	&"grip", &"thumb_opposition", &"finger_spread", &"thumb_curl", &"index_curl",
	&"middle_curl", &"ring_curl", &"pinky_curl",
]

## Shows the source skeleton gizmo over the rig controls in this scene.
@export var show_bone_overlay: bool = false:
	set(value):
		show_bone_overlay = value
		if Engine.is_editor_hint() and is_node_ready():
			_set_bone_overlay_hidden(not value)

@onready var _skeleton: Skeleton3D = $"../MetaHumanSkeleton/Skeleton3D"


func _ready() -> void:
	if not Engine.is_editor_hint():
		hide()
		return
	if is_instance_valid(_skeleton):
		_skeleton.skeleton_updated.connect(_hide_bone_overlay)
		_hide_bone_overlay.call_deferred()


func reset_pose() -> void:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface") or not is_instance_valid(_skeleton):
		return
	var updates: Array[Array] = []
	for control in find_children("*", "Node3D", true, false):
		if control is ArmHandControl:
			for property in _HAND_POSE_PROPERTIES:
				if not is_zero_approx(control.get(property)):
					updates.append([control, property, 0.0])
		elif control is ArmFingerControl:
			var bone := _skeleton.find_bone(control.bone_name)
			if bone >= 0:
				_add_transform_reset(updates, control, _skeleton.get_bone_rest(bone))
		elif control.has_meta(_REST_POSE):
			_add_transform_reset(updates, control, control.get_meta(_REST_POSE))

	var bone_poses: Dictionary[int, Transform3D] = {}
	for bone in _skeleton.get_bone_count():
		var pose := _skeleton.get_bone_pose(bone)
		if not pose.is_equal_approx(_skeleton.get_bone_rest(bone)):
			bone_poses[bone] = pose
	if updates.is_empty() and bone_poses.is_empty():
		return

	var undo_redo = Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
	undo_redo.create_action("Reset Arm Pose", UndoRedo.MERGE_DISABLE, self)
	for update in updates:
		var node: Node = update[0]
		var property: StringName = update[1]
		undo_redo.add_do_property(node, property, update[2])
		undo_redo.add_undo_property(node, property, node.get(property))
	for bone in bone_poses:
		undo_redo.add_do_method(_skeleton, &"reset_bone_pose", bone)
		undo_redo.add_undo_method(_skeleton, &"set_bone_pose", bone, bone_poses[bone])
	undo_redo.commit_action()


func _add_transform_reset(updates: Array[Array], control: Node3D, rest: Transform3D) -> void:
	if not control.transform.is_equal_approx(rest):
		updates.append([control, &"transform", rest])


func _hide_bone_overlay() -> void:
	if not show_bone_overlay:
		_set_bone_overlay_hidden(true)


func _set_bone_overlay_hidden(hidden: bool) -> void:
	if not is_instance_valid(_skeleton):
		return
	for gizmo in _skeleton.get_gizmos():
		if gizmo.has_method(&"set_hidden"):
			gizmo.call(&"set_hidden", hidden)
