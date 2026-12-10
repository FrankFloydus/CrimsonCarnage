@tool
extends Marker3D
## Positions a weapon at a reusable grip on a posed wrist.

const WeaponGripPreset = preload("res://scripts/player/weapon_grip_preset.gd")

## Position and orientation of the weapon's MainGrip relative to this wrist.
@export var preset: WeaponGripPreset:
	set(value):
		if preset == value:
			return
		if preset and preset.changed.is_connected(_apply_preset):
			preset.changed.disconnect(_apply_preset)
		preset = value
		if preset:
			preset.changed.connect(_apply_preset)
		if is_node_ready():
			_apply_preset()

## Capture the socket's current pose in a new preset. Save the resource to reuse it.
@export_tool_button("Capture Grip") var capture_grip: Callable = _capture_grip


func _ready() -> void:
	_apply_preset()


func _apply_preset() -> void:
	if preset:
		var rotation_radians := preset.rotation_degrees * (PI / 180.0)
		transform = Transform3D(Basis.from_euler(rotation_radians), preset.position)


func _capture_grip() -> void:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return
	var authored_pose := transform
	var captured := WeaponGripPreset.new()
	captured.position = authored_pose.origin
	captured.rotation_degrees = authored_pose.basis.orthonormalized().get_euler() * (180.0 / PI)
	var undo_redo = Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
	undo_redo.create_action("Capture Weapon Grip")
	undo_redo.add_do_property(self, &"preset", captured)
	undo_redo.add_undo_property(self, &"preset", preset)
	undo_redo.add_undo_property(self, &"transform", authored_pose)
	undo_redo.commit_action()
