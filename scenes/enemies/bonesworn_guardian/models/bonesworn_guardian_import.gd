@tool
extends EditorScenePostImport

const SOURCE_FPS := 60.0
const LOOPING_CLIPS := [&"Idle", &"Walk", &"Run"]
const SOURCE_POSE_MARKERS := {
	&"Walk": {&"Right heel contact": 18, &"Left heel contact": 56},
	&"Run": {&"Right contact": 12, &"Left contact": 32},
	&"Attack_Backslash": {&"START": 1, &"LOAD": 22, &"RELEASE": 28, &"STRIKE": 38, &"FOLLOW": 45, &"GUARD": 67},
	&"Attack_HeavyChop": {&"START": 1, &"LOAD": 24, &"STRIKE": 30, &"FINISH": 35, &"GUARD": 62},
	&"Attack_Lunge": {&"GUARD": 1, &"LOAD": 9, &"CHARGE": 20, &"HOLD": 25, &"LUNGE": 33, &"RECOVER": 62, &"GUARD_END": 70},
}


func _post_import(scene: Node) -> Object:
	var player := scene.get_node_or_null(^"AnimationPlayer") as AnimationPlayer
	if player == null:
		push_error("Bonesworn Guardian model must export a root AnimationPlayer.")
		return scene
	for animation_name in player.get_animation_list():
		var animation := player.get_animation(animation_name)
		animation.loop_mode = Animation.LOOP_LINEAR if animation_name in LOOPING_CLIPS else Animation.LOOP_NONE
		var markers: Dictionary = SOURCE_POSE_MARKERS.get(animation_name, {})
		for marker_name in markers:
			animation.add_marker(marker_name, (markers[marker_name] - 1) / SOURCE_FPS)
	return scene
