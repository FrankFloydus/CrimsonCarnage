extends SceneTree
## Run with --headless --path . --script res://tests/doorway_transition.gd.

const YARD := preload("res://tests/fixtures/doorway_yard.tscn")
const DOOR := preload("res://scenes/world/doorway.tscn")

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	if not condition:
		push_error(label)
		_failures += 1


func _check_arrival(player: CharacterBody3D, door: StaticBody3D) -> void:
	var camera: Camera3D = player.get_node("Look/Camera3D")
	var marker: Marker3D = door.get_node("Arrival")
	var facing := -camera.global_basis.z
	var away := marker.global_position - door.global_position
	away.y = 0.0
	var delta := player.global_position - marker.global_position
	_check(Vector2(delta.x, delta.z).length() < 0.001, "Player did not reach the marker")
	_check(absf(delta.y) < 0.1, "Player arrived at the wrong height")
	_check(camera.current and is_zero_approx(facing.y), "Camera is inactive or tilted")
	_check(facing.dot(away.normalized()) > 0.999, "Player faces back towards the door")


func _run() -> void:
	var yard := YARD.instantiate()
	root.add_child(yard)
	current_scene = yard
	await physics_frame
	await physics_frame
	var key := InputEventKey.new()
	key.physical_keycode = KEY_E
	key.pressed = true
	_check(key.is_action_pressed(&"explorer_use_door"), "E is not bound to the door action")
	var player: CharacterBody3D = yard.get_node("Player")
	player.door_reach = 2.5
	var door: StaticBody3D = yard.get_node("Door")
	var path: String = door.destination_scene
	door.destination_scene = ""
	door.destination_door = NodePath("../Missing")
	_check(not player._use_door(), "An unlinked door accepted travel")
	var group := Node3D.new()
	yard.add_child(group)
	group.position = Vector3(-3.0, 0.0, 1.0)
	group.rotation.y = 0.72
	var side := DOOR.instantiate()
	group.add_child(side)
	door.destination_door = door.get_path_to(side)
	var marker: Marker3D = side.get_node("Arrival")
	marker.position = Vector3.ZERO
	_check(not player._use_door(), "Accepted arrival in the middle of the door")
	marker.position = Vector3(0.0, 0.06, -1.3)
	marker.rotation.y = PI
	player.door_reach = 1.0
	_check(not player._use_door(), "Reached a distant door")
	player.door_reach = 2.5
	player.velocity = Vector3(3.0, 1.0, 2.0)
	player.get_node("Look").rotation.x = -0.2
	player._mouse_motion = Vector2(30, 20)
	_check(player._use_door(), "Could not traverse the same-level door")
	_check_arrival(player, side)
	_check(player.velocity.is_zero_approx(), "Carried velocity into the destination")
	_check(player._mouse_motion.is_zero_approx(), "Pending look motion survived teleport")

	door.destination_scene = path
	door.destination_door = NodePath("Missing")
	player.global_position = Vector3(0.0, 0.05, 2.0)
	player.rotation = Vector3.ZERO
	_check(not player._use_door() and current_scene == yard, "Bad destination unloaded the yard")
	door.destination_door = NodePath("Door")
	for expected in [&"Room", &"Yard"]:
		var actor: CharacterBody3D = current_scene.get_node("Player")
		actor.door_reach = 2.5
		var target: StaticBody3D = current_scene.get_node("Door")
		actor.look_at(target.global_position + Vector3.UP * actor.position.y)
		if DisplayServer.get_name() == "headless":
			# The headless display server cannot capture a pointer.
			if not actor._use_door():
				_check(false, "Could not enter %s" % expected)
				break
		else:
			key.pressed = true
			root.push_input(key)
			key.pressed = false
			root.push_input(key)
			for tick in 4:
				if current_scene == null or current_scene.name == expected:
					break
				await physics_frame
		if current_scene == null:
			await scene_changed
		if current_scene.name != expected:
			_check(false, "Could not enter %s" % expected)
			break
		await physics_frame
		await physics_frame
		_check_arrival(current_scene.get_node("Player"), current_scene.get_node("Door"))
	if _failures == 0:
		print("PASS doorway placement, outward view, invalid targets, return across scenes")
	quit(1 if _failures else 0)
