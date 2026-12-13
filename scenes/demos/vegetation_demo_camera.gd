extends Camera3D
## Inspects the saved family grid without changing any specimen's visibility.

## The point framed by the overview camera transform.
@export var overview_target := Vector3.ZERO
## One focus marker for each authored specimen.
@export var focus_targets: Array[Marker3D]
## Camera distance for an inspection marker without its own distance.
@export_range(0.5, 40.0, 0.1, "suffix:m") var inspection_distance := 3.2

var _target: Vector3
var _overview_position: Vector3
var _distance: float
var _pitch: float
var _yaw: float
var _labels: Array[Label3D]
var _overview_instructions: String

@onready var _family := $"../InspectionControls/FamilyBar/Row/Family" as OptionButton
@onready var _count := $"../InspectionControls/FamilyBar/Row/Count" as Label
@onready var _overview := $"../InspectionControls/FamilyBar/Row/Overview" as Button
@onready var _controls := $"../InspectionControls/Help/Controls" as Label


func _ready() -> void:
	for marker in focus_targets:
		var label := marker.get_parent().get_node(^"Label") as Label3D
		_labels.append(label)
		_family.add_item(label.text)

	_family.get_popup().max_size = Vector2i(0, 440)
	_family.item_selected.connect(focus_plot)
	_overview.pressed.connect(_reset_view)
	_count.text = "%d families" % focus_targets.size()
	_overview_instructions = _controls.text
	_overview_position = global_position
	_reset_view()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_yaw -= event.relative.x * 0.006
			_pitch = clampf(_pitch + event.relative.y * 0.006, deg_to_rad(3.0), deg_to_rad(86.0))
		elif event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			var metres_per_pixel := 2.0 * _distance * tan(deg_to_rad(fov * 0.5)) / get_viewport().get_visible_rect().size.y
			_target += (global_basis.y * event.relative.y - global_basis.x * event.relative.x) * metres_per_pixel
		else:
			return
	elif event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				_distance = maxf(_distance * 0.88, 0.4)
			MOUSE_BUTTON_WHEEL_DOWN:
				var zoom_limit := maxf(90.0, _overview_position.distance_to(overview_target) * 2.5)
				_distance = minf(_distance / 0.88, zoom_limit)
			_:
				return
	elif event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_HOME:
		_reset_view()
	else:
		return

	_apply_view()
	get_viewport().set_input_as_handled()


func focus_plot(index: int) -> void:
	if index < 0 or index >= focus_targets.size():
		return

	var focus := focus_targets[index]
	_target = focus.global_position
	_distance = float(focus.get_meta(&"inspection_distance", inspection_distance))
	_pitch = deg_to_rad(13.0)
	_family.select(index)
	_set_label_mode(index)
	_apply_view()
	reset_physics_interpolation()


func _reset_view() -> void:
	var offset := _overview_position - overview_target
	_target = overview_target
	_distance = maxf(offset.length(), 0.4)
	_yaw = atan2(offset.x, offset.z)
	_pitch = clampf(atan2(offset.y, Vector2(offset.x, offset.z).length()), deg_to_rad(3.0), deg_to_rad(86.0))
	_family.select(-1)
	_family.text = "Inspect family"
	_set_label_mode(-1)
	_apply_view()
	reset_physics_interpolation()


func _set_label_mode(focus_index: int) -> void:
	for label in _labels:
		label.visible = focus_index < 0

	if focus_index >= 0:
		_controls.text = "%s   ·   Drag to orbit   ·   Wheel to zoom   ·   Home overview" % _labels[focus_index].text
	else:
		_controls.text = _overview_instructions


func _apply_view() -> void:
	var horizontal := cos(_pitch) * _distance
	global_position = _target + Vector3(sin(_yaw) * horizontal, sin(_pitch) * _distance, cos(_yaw) * horizontal)
	look_at(_target, Vector3.UP)
