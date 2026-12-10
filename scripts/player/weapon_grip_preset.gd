@tool
extends Resource
## A weapon grip transform authored relative to the posed wrist.

## Weapon grip position in wrist space, in meters.
@export var position: Vector3 = Vector3.ZERO:
	set(value):
		position = value
		emit_changed()

## Weapon grip orientation in wrist space, in degrees.
@export var rotation_degrees: Vector3 = Vector3.ZERO:
	set(value):
		rotation_degrees = value
		emit_changed()
