extends CharacterBody3D
## Grounded first-person movement for exploring a level.

const DOORWAY := preload("res://scripts/world/doorway.gd")
const MIN_EXPLORATION_MULTIPLIER := 0.1
const MAX_EXPLORATION_MULTIPLIER := 10.0

## Walking speed in meters per second.
@export_range(0.1, 15.0, 0.1, "or_greater") var move_speed: float = 4.5

## Starting upward speed for a jump, in meters per second.
@export_range(0.0, 15.0, 0.1, "or_greater") var jump_speed: float = 5.2

## Camera rotation in degrees per pixel of mouse motion.
@export_range(0.01, 1.0, 0.01, "or_greater") var mouse_sensitivity: float = 0.12

## Automatically capture the mouse when entering the level.
@export var capture_pointer_on_boot: bool = true

## Maximum distance in meters at which the camera can activate a visible doorway.
@export_range(0.1, 5.0, 0.1, "or_greater") var door_reach: float = 2.5

var _mouse_motion := Vector2.ZERO
var _exploration_multiplier := 1.0
var _door_requested := false

@onready var _look: Node3D = $Look
@onready var _camera: Camera3D = $Look/Camera3D


func _ready() -> void:
	if capture_pointer_on_boot:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Set a debug-session horizontal movement multiplier. The authored speed and jump remain available independently.
func set_exploration_speed_multiplier(multiplier: float) -> void:
	if OS.is_debug_build() and is_finite(multiplier):
		_exploration_multiplier = clampf(multiplier, MIN_EXPLORATION_MULTIPLIER, MAX_EXPLORATION_MULTIPLIER)


## Return the live horizontal movement multiplier.
func get_exploration_speed_multiplier() -> float:
	return _exploration_multiplier


## Place the explorer at the destination with a level view facing away from the door.
func arrive_at_door(feet: Vector3, outward: Vector3) -> void:
	velocity = Vector3.ZERO
	_mouse_motion = Vector2.ZERO
	_door_requested = false
	global_position = feet
	global_rotation = Vector3(0.0, atan2(-outward.x, -outward.z), 0.0)
	_look.rotation = Vector3.ZERO
	reset_physics_interpolation()


func _unhandled_input(event: InputEvent) -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.is_action_pressed(&"ui_cancel"):
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			_mouse_motion = Vector2.ZERO
			_door_requested = false
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed(&"explorer_use_door"):
			_door_requested = true
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion:
			_mouse_motion += event.screen_relative
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	var movement := Vector2.ZERO
	var use_door := _door_requested
	_door_requested = false
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if use_door and _use_door():
			return
		rotation_degrees.y -= _mouse_motion.x * mouse_sensitivity
		_look.rotation_degrees.x = clampf(
			_look.rotation_degrees.x - _mouse_motion.y * mouse_sensitivity, -89.0, 89.0
		)
		movement = Input.get_vector(
			&"explorer_move_left", &"explorer_move_right", &"explorer_move_forward", &"explorer_move_back"
		)
		if is_on_floor() and Input.is_action_just_pressed(&"explorer_jump"):
			velocity.y = jump_speed
	_mouse_motion = Vector2.ZERO

	var direction := global_basis * Vector3(movement.x, 0.0, movement.y)
	var current_speed := move_speed * _exploration_multiplier
	velocity.x = direction.x * current_speed
	velocity.z = direction.z * current_speed
	if not is_on_floor():
		velocity += get_gravity() * delta
	move_and_slide()


func _use_door() -> bool:
	if not _camera.current:
		return false
	var origin := _camera.global_position
	var reach := origin - _camera.global_basis.z.normalized() * door_reach
	var ray := PhysicsRayQueryParameters3D.create(origin, reach, collision_mask, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	var door := hit.get("collider") as DOORWAY
	return door != null and door.traverse(self)
