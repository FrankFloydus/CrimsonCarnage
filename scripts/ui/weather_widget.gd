extends PanelContainer
## Displays local Dynamic Sky conditions and hosts the in-game weather test controls.

const PRESETS_DIRECTORY := "res://addons/dynamic_sky/presets/"
const MONTH_NAMES := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
const MONTH_LENGTHS := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

var _sky: DynamicSky
var _test_sky: DynamicSky
var _snapshot: DynamicSkySnapshot
var _original_clock: DynamicSkyClockSettings
var _original_climate: DynamicSkyClimate
var _last_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED
var _presets_loaded := false

@onready var _clock: Label = $Readout/Measurements/Clock
@onready var _temperature: Label = $Readout/Measurements/Temperature
@onready var _condition: Label = $Readout/Condition
@onready var _date: Label = $Readout/Date
@onready var _overlay: Control = $TestLayer/TestOverlay
@onready var _fields: GridContainer = $TestLayer/TestOverlay/Panel/Body/Fields
@onready var _year: SpinBox = _fields.get_node("Year")
@onready var _month: OptionButton = _fields.get_node("Month")
@onready var _day: SpinBox = _fields.get_node("Day")
@onready var _hour: SpinBox = _fields.get_node("Time/Hour")
@onready var _minute: SpinBox = _fields.get_node("Time/Minute")
@onready var _climate: OptionButton = _fields.get_node("Climate")
@onready var _weather: OptionButton = _fields.get_node("Weather")
@onready var _message: Label = $TestLayer/TestOverlay/Panel/Body/Status
@onready var _reset: Button = $TestLayer/TestOverlay/Panel/Body/Actions/Reset


func _ready() -> void:
	add_to_group(&"weather_test_controls")
	for month_name in MONTH_NAMES:
		_month.add_item(tr(month_name))
	_refresh()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F9:
		if _sky != null:
			_toggle_test_panel()
			get_viewport().set_input_as_handled()
	elif _overlay.visible and event.is_action_pressed(&"ui_cancel"):
		_close_test_panel()
		get_viewport().set_input_as_handled()


func _refresh() -> void:
	var camera := get_viewport().get_camera_3d()
	_sky = SkyWindSourceNative.resolve(camera, null, _sky if is_instance_valid(_sky) else null) as DynamicSky
	visible = camera != null and _sky != null
	if not visible:
		if _overlay.visible:
			_close_test_panel()
		return

	var position_in_world := camera.global_position
	var minute_of_day := _current_minute()
	@warning_ignore("integer_division")
	_clock.text = "%02d:%02d" % [minute_of_day / 60, minute_of_day % 60]
	var date := _current_date()
	_date.text = tr("%s %d, Year %d") % [tr(MONTH_NAMES[int(date.month) - 1]), int(date.day), int(date.year)]
	if _sky.has_method(&"get_weather_snapshot_at"):
		var sample: Dictionary = _sky.call(&"get_weather_snapshot_at", position_in_world)
		_temperature.text = _format_temperature(float(sample.get(&"temperature_celsius", 0.0)))
		_condition.text = _describe_weather(sample.get(&"conditions", {}))
	else:
		_temperature.text = _format_temperature(_sky.get_temperature_at(position_in_world))
		_condition.text = _describe_weather(_sky.get_weather_at(position_in_world))


func _format_temperature(celsius: float) -> String:
	var tenths := roundi(celsius * 10.0)
	return "%s °C" % String.num(float(tenths) / 10.0, 1).trim_suffix(".0")


func _current_date() -> Dictionary:
	if _sky.has_method(&"get_civil_date"):
		return _sky.call(&"get_civil_date")
	var day_offset: int = _sky.get_calendar_day_offset()
	if _sky.astronomy != null:
		return _sky.astronomy.get_civil_date(day_offset)
	var epoch := Time.get_unix_time_from_datetime_string("0000-01-01")
	return Time.get_date_dict_from_unix_time(epoch + day_offset * 86400)


func _current_minute() -> int:
	if _sky.has_method(&"get_time_of_day_minutes"):
		return _sky.call(&"get_time_of_day_minutes")
	return floori(fposmod(_sky.time_of_day, 24.0) * 60.0)


func _toggle_test_panel() -> void:
	if _overlay.visible:
		_close_test_panel()
		return
	if _sky == null:
		return
	var console := get_node_or_null("/root/DeveloperConsole")
	if console != null and console.has_method(&"close_overlay"):
		console.call(&"close_overlay")
	if not _presets_loaded:
		_climate.add_item(tr("Level Climate"))
		_weather.add_item(tr("Automatic"))
		_add_presets(PRESETS_DIRECTORY)
		_presets_loaded = true
	_show_current_fields()
	_last_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_overlay.show()
	_year.get_line_edit().grab_focus()


func _close_test_panel() -> void:
	if _overlay.visible:
		_overlay.hide()
		Input.mouse_mode = _last_mouse_mode


## Dismisses F9 when another in-game tool needs the mouse.
func dismiss_weather_test_controls() -> void:
	_close_test_panel()


func _add_presets(folder: String) -> void:
	var names := ResourceLoader.list_directory(folder)
	names.sort()
	for file_name in names:
		var path := folder.path_join(file_name)
		if file_name.ends_with("/"):
			_add_presets(path)
		elif file_name.get_extension() == "tres":
			match ResourceLoader.get_resource_type(path):
				"DynamicSkyClimate":
					_add_preset(_climate, path)
				"DynamicSkyWeather":
					_add_preset(_weather, path)


func _add_preset(picker: OptionButton, path: String) -> void:
	var resource := ResourceLoader.load(path)
	if resource == null:
		return
	var caption := resource.resource_name
	if caption.is_empty():
		caption = path.get_file().get_basename().capitalize()
	picker.add_item(caption)
	picker.set_item_metadata(picker.item_count - 1, resource)


func _show_current_fields() -> void:
	var date := _current_date()
	var minute_of_day := _current_minute()
	_year.value = int(date.year)
	_month.select(int(date.month) - 1)
	_limit_day()
	_day.value = int(date.day)
	@warning_ignore("integer_division")
	_hour.value = minute_of_day / 60
	_minute.value = minute_of_day % 60
	_reset.disabled = _snapshot == null


func _limit_day(_value: float = 0.0) -> void:
	var month_index := _month.selected
	if month_index < 0:
		return
	var year := int(_year.value)
	var leap := year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
	_day.max_value = MONTH_LENGTHS[month_index] + int(leap and month_index == 1)


func _apply_test() -> void:
	if _sky == null:
		return
	if _snapshot != null and not _restore_test():
		_message.text = tr("Could not restore the previous preview state.")
		return
	_test_sky = _sky
	_snapshot = _sky.capture_state()
	_original_clock = _sky.clock_settings
	_original_climate = _sky.climate
	_sky.use_system_time = false
	_sky.clock_settings = null
	_sky.day_length_seconds = 0.0
	var year := int(_year.value)
	var month := _month.selected + 1
	var day := int(_day.value)
	if not _set_test_date(year, month, day):
		_restore_test()
		_message.text = tr("This date is outside the supported calendar.")
		return
	_sky.time_of_day = (_hour.value * 60.0 + _minute.value) / 60.0

	var climate := _climate.get_selected_metadata() as DynamicSkyClimate
	var weather := _weather.get_selected_metadata() as DynamicSkyWeather
	if climate != null:
		_sky.climate = climate
	if weather == null and _sky.climate != null:
		weather = _sample_test_climate(_sky.climate, _current_date())
	if _weather.selected > 0 and _sky.climate != null:
		var manual_climate := _sky.climate.duplicate() as DynamicSkyClimate
		manual_climate.automatic_weather_enabled = false
		_sky.climate = manual_climate
	if weather != null:
		_sky.set_weather(weather)
	_reset.disabled = false
	_message.text = tr("Preview active. Close to explore or reset to resume the simulation.")
	_refresh()


func _sample_test_climate(climate: DynamicSkyClimate, date: Dictionary) -> DynamicSkyWeather:
	if climate.has_method(&"get_monthly_weather"):
		var monthly := climate.call(&"get_monthly_weather", date) as DynamicSkyWeather
		if monthly != null:
			return monthly
	var random := RandomNumberGenerator.new()
	random.seed = int(date.year) * 10000 + int(date.month) * 100 + int(date.day)
	var weights := climate.get_season_weights(date, _sky.time_of_day, _sky.latitude)
	return climate.sample_weather_blended(weights, random)


func _set_test_date(year: int, month: int, day: int) -> bool:
	if _sky.has_method(&"set_calendar_date"):
		return bool(_sky.call(&"set_calendar_date", year, month, day))
	var current := Time.get_unix_time_from_datetime_dict(_current_date())
	var requested := Time.get_unix_time_from_datetime_dict({"year": year, "month": month, "day": day})
	@warning_ignore("integer_division")
	var offset: int = _sky.get_calendar_day_offset() + (requested - current) / 86400
	_sky.set_calendar_day_offset(offset)
	return true


func _restore_test() -> bool:
	if _snapshot == null or not is_instance_valid(_test_sky):
		return false
	_test_sky.clock_settings = _original_clock
	_test_sky.climate = _original_climate
	if not _test_sky.restore_state(_snapshot):
		return false
	_snapshot = null
	_test_sky = null
	_original_clock = null
	_original_climate = null
	return true


func _reset_test() -> void:
	if not _restore_test():
		_message.text = tr("Could not restore the previous preview state.")
		return
	_climate.select(0)
	_weather.select(0)
	_message.text = tr("Normal simulation resumed.")
	_show_current_fields()
	_refresh()


## The rig blends numeric channels across weather zones and during transitions.
func _describe_weather(weather: Dictionary) -> String:
	var wind: Vector2 = weather.get(&"wind", Vector2.ZERO)
	if float(weather.get(&"dust", 0.0)) >= 0.15:
		return tr("Sandstorm") if wind.length() >= 8.0 else tr("Dust")

	var snow := float(weather.get(&"snow", 0.0))
	var rain := float(weather.get(&"rain", 0.0))
	if snow >= 0.15 and snow >= rain:
		if snow >= 0.8 and wind.length() >= 8.0:
			return tr("Blizzard")
		return tr("Light Snow") if snow < 0.45 else tr("Snow")
	if rain >= 0.15:
		if float(weather.get(&"lightning_rate", 0.0)) >= 6.0:
			return tr("Thunderstorm")
		return tr("Light Rain") if rain < 0.45 else tr("Rain")

	if float(weather.get(&"fog_amount", 0.0)) >= 0.55:
		return tr("Foggy")
	var clouds := float(weather.get(&"cloud_coverage", 0.0))
	if clouds >= 0.7:
		return tr("Overcast")
	if clouds >= 0.45:
		return tr("Cloudy")
	if clouds >= 0.22:
		return tr("Partly Cloudy")
	return tr("Clear")
