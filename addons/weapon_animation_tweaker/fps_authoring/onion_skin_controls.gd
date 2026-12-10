@tool
extends HBoxContainer
## Owns the onion-skin controls and the original Tweaker's neighboring-pose rules.

signal settings_changed

const PAST := 0
const FUTURE := 1
const FIRST_DEPTH := 10
const FIRST_SPACING := 20
const HIDE_UNCHANGED := 30
const SPACING: Array[float] = [0.0, 1.0 / 60.0, 1.0 / 30.0, 1.0 / 15.0]
const SPACING_LABELS: Array[String] = ["Clip step", "1/60 s", "1/30 s", "1/15 s"]
const PAST_COLOR := Color("#ee7582")
const FUTURE_COLOR := Color("#77d99a")
const BOUNDS_EPSILON := 0.000001

var hide_unchanged := false
var _past := true
var _future := false
var _depth := 1
var _spacing_index := 0

@onready var _toggle: Button = %OnionSkin
@onready var _options: MenuButton = %OnionOptions
@onready var _menu := _options.get_popup()


func _ready() -> void:
	_toggle.toggled.connect(func(_enabled: bool) -> void: settings_changed.emit())
	_menu.hide_on_checkable_item_selection = false
	_menu.add_separator("Directions")
	_menu.add_check_item("Past", PAST)
	_menu.add_check_item("Future", FUTURE)
	_menu.add_separator("Depth")
	for step in range(1, 4):
		_menu.add_radio_check_item("1 step" if step == 1 else "%d steps" % step, FIRST_DEPTH + step - 1)
	_menu.add_separator("Spacing")
	for index in SPACING_LABELS.size():
		_menu.add_radio_check_item(SPACING_LABELS[index], FIRST_SPACING + index)
	_menu.add_separator()
	_menu.add_check_item("Hide Unchanged Elements", HIDE_UNCHANGED)
	_menu.id_pressed.connect(_option_selected)
	_refresh_checks()


func set_available(available: bool) -> void:
	_toggle.disabled = not available
	_options.disabled = not available


func is_enabled() -> bool:
	return _toggle.button_pressed


## Append distinct samples from farthest to nearest, with matching ghost colors.
func append_samples(clip: Animation, time: float, times: PackedFloat64Array, colors: PackedColorArray) -> void:
	var spacing := clip.step if _spacing_index == 0 else SPACING[_spacing_index]
	if spacing <= 0.0:
		return
	for step in range(_depth, 0, -1):
		var alpha := float(_depth - step + 1) / float(_depth + 1)
		for direction in [-1, 1]:
			if (direction == -1 and not _past) or (direction == 1 and not _future):
				continue
			var sample := _sample_time(clip, time + direction * step * spacing)
			if is_nan(sample) or is_equal_approx(time, sample):
				continue
			var repeated := false
			for existing in times:
				if is_equal_approx(existing, sample):
					repeated = true
					break
			if repeated:
				continue
			times.append(sample)
			colors.append(Color(PAST_COLOR if direction == -1 else FUTURE_COLOR, alpha))


func _sample_time(clip: Animation, time: float) -> float:
	match clip.loop_mode:
		Animation.LOOP_LINEAR:
			return fposmod(time, clip.length)
		Animation.LOOP_PINGPONG:
			return pingpong(time, clip.length)
	if time < -BOUNDS_EPSILON or time > clip.length + BOUNDS_EPSILON:
		return NAN
	return clampf(time, 0.0, clip.length)


func _option_selected(id: int) -> void:
	match id:
		PAST:
			_past = not _past
			_future = _future or not _past
		FUTURE:
			_future = not _future
			_past = _past or not _future
		HIDE_UNCHANGED:
			hide_unchanged = not hide_unchanged
		_:
			if id >= FIRST_SPACING:
				_spacing_index = id - FIRST_SPACING
			else:
				_depth = id - FIRST_DEPTH + 1
	_refresh_checks()
	settings_changed.emit()


func _refresh_checks() -> void:
	_menu.set_item_checked(_menu.get_item_index(PAST), _past)
	_menu.set_item_checked(_menu.get_item_index(FUTURE), _future)
	_menu.set_item_checked(_menu.get_item_index(HIDE_UNCHANGED), hide_unchanged)
	for index in range(3):
		_menu.set_item_checked(_menu.get_item_index(FIRST_DEPTH + index), _depth == index + 1)
	for index in SPACING.size():
		_menu.set_item_checked(_menu.get_item_index(FIRST_SPACING + index), _spacing_index == index)
