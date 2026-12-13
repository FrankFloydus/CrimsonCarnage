extends CanvasLayer
## Registers debug commands and displays console and exploration controls.

const Explorer := preload("res://scripts/player/first_person_explorer.gd")
const WEATHER_PRESETS := "res://addons/dynamic_sky/presets/"
const MAX_SCROLLBACK := 60
const MAX_SUGGESTIONS := 8

var _commands: Dictionary[String, Dictionary]
var _messages: Array[String]
var _history: Array[String]
var _history_index := 0
var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _manual_sky: DynamicSky
var _manual_climate: DynamicSkyClimate
var _authored_climate: DynamicSkyClimate

@onready var _overlay: Control = $Overlay
@onready var _console: PanelContainer = %Console
@onready var _output: RichTextLabel = %Output
@onready var _suggestions: ItemList = %Suggestions
@onready var _entry: LineEdit = %Command
@onready var _speed: PanelContainer = %Speed
@onready var _multiplier: HSlider = %Multiplier
@onready var _speed_value: Label = %SpeedValue
@onready var _reset_speed: Button = %ResetSpeed


func _ready() -> void:
	set_process_input(OS.is_debug_build())
	if not OS.is_debug_build():
		return
	register_command("help", "help [command]", _help)
	register_command("set weather", "set weather <preset|auto>", _set_weather, _complete_weather)
	register_command("set time", "set time <HH:MM>", _set_time)
	register_command("set speed", "set speed <0.1–10.0>", _set_speed)
	register_command("clear", "clear", _clear)
	_entry.text_changed.connect(_refresh_suggestions)
	_entry.text_submitted.connect(_submit)
	_suggestions.item_activated.connect(_use_suggestion)
	_multiplier.value_changed.connect(_apply_speed_slider)
	_reset_speed.pressed.connect(func() -> void: _multiplier.value = 1.0)
	%Close.pressed.connect(close_overlay)
	%CloseSpeed.pressed.connect(close_overlay)


## Register an explicit debug command. The handler receives its argument text and may return feedback.
func register_command(command: String, usage: String, handler: Callable, completion := Callable()) -> bool:
	command = command.strip_edges().to_lower()
	if not OS.is_debug_build() or command.is_empty() or _commands.has(command) or not handler.is_valid():
		return false
	_commands[command] = {"usage": usage, "handler": handler, "completion": completion}
	return true


## Remove a command owned by a scene or other short-lived system.
func unregister_command(command: String) -> void:
	_commands.erase(command.strip_edges().to_lower())


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return
	# Windows scan code 0x29 is the physical key beside 1. Its label is backslash on Italian layouts.
	var console_key: bool = event.physical_keycode == KEY_QUOTELEFT or (
		event.physical_keycode == KEY_NONE and event.keycode in [KEY_QUOTELEFT, KEY_BACKSLASH]
	)
	if console_key:
		_toggle_overlay(_console)
	elif event.keycode == KEY_F8:
		_toggle_overlay(_speed)
	elif event.keycode == KEY_F9:
		close_overlay()
		return
	elif not _overlay.visible:
		return
	elif event.keycode == KEY_ESCAPE:
		close_overlay()
	elif _console.visible and event.keycode == KEY_TAB and _suggestions.visible:
		_use_suggestion(_selected_suggestion())
	elif _console.visible and event.keycode in [KEY_UP, KEY_DOWN]:
		_navigate(-1 if event.keycode == KEY_UP else 1)
	else:
		return
	get_viewport().set_input_as_handled()


func _toggle_overlay(panel: Control) -> void:
	if panel.visible:
		close_overlay()
		return
	if not _overlay.visible:
		for weather: Node in get_tree().get_nodes_in_group(&"weather_test_controls"):
			if weather.get_viewport() == get_viewport():
				weather.call(&"dismiss_weather_test_controls")
		_previous_mouse_mode = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_overlay.show()
	_console.visible = panel == _console
	_speed.visible = panel == _speed
	if _console.visible:
		_entry.grab_focus()
		_entry.caret_column = _entry.text.length()
		_refresh_suggestions(_entry.text)
	else:
		_update_speed_panel()
		_multiplier.grab_focus()


## Close development controls and restore the pointer mode that was active on entry.
func close_overlay() -> void:
	if _overlay.visible:
		_overlay.hide()
		_console.hide()
		_speed.hide()
		Input.mouse_mode = _previous_mouse_mode


func _matching_command(line: String) -> String:
	var best := ""
	for command: String in _commands:
		if command.length() > best.length() and (line == command or line.begins_with(command + " ")):
			best = command
	return best


func _refresh_suggestions(text: String) -> void:
	_suggestions.clear()
	var query := text.strip_edges().to_lower()
	if query.is_empty():
		_suggestions.hide()
		return
	var completed := _matching_command(query)
	if not completed.is_empty() and (query != completed or text.ends_with(" ")):
		var completion: Callable = _commands[completed].completion
		if completion.is_valid():
			var values: PackedStringArray = completion.call(query.substr(completed.length()).strip_edges())
			for value in values:
				_add_suggestion(completed + " " + value, false)
	else:
		var names := _commands.keys()
		names.sort()
		for command: String in names:
			if command.begins_with(query):
				_add_suggestion(command, command != "clear")
	_suggestions.visible = _suggestions.item_count > 0
	if _suggestions.visible:
		_suggestions.select(0)


func _add_suggestion(text: String, takes_argument: bool) -> void:
	if _suggestions.item_count < MAX_SUGGESTIONS:
		var index := _suggestions.add_item(text)
		_suggestions.set_item_metadata(index, text + " " if takes_argument else text)


func _selected_suggestion() -> int:
	var selected := _suggestions.get_selected_items()
	return 0 if selected.is_empty() else selected[0]


func _use_suggestion(index: int) -> void:
	if index >= 0 and index < _suggestions.item_count:
		_entry.text = str(_suggestions.get_item_metadata(index))
		_entry.caret_column = _entry.text.length()
		_entry.grab_focus()
		_refresh_suggestions(_entry.text)


func _navigate(step: int) -> void:
	if _suggestions.visible and _history_index == _history.size():
		var index := posmod(_selected_suggestion() + step, _suggestions.item_count)
		_suggestions.select(index)
		_suggestions.ensure_current_is_visible()
	elif not _history.is_empty():
		_history_index = clampi(_history_index + step, 0, _history.size())
		_entry.text = _history[_history_index] if _history_index < _history.size() else ""
		_entry.caret_column = _entry.text.length()
		_refresh_suggestions(_entry.text)


func _submit(line: String) -> void:
	line = line.strip_edges()
	if line.is_empty():
		return
	var command := _matching_command(line.to_lower())
	if command.is_empty() and _suggestions.visible:
		_use_suggestion(_selected_suggestion())
		return
	if _history.is_empty() or _history.back() != line:
		_history.append(line)
		if _history.size() > MAX_SCROLLBACK:
			_history.pop_front()
	_history_index = _history.size()
	_entry.clear()
	_refresh_suggestions("")
	_write_output("> " + line)
	if command.is_empty():
		_write_output("Unknown command. Type help to see the available commands.")
		return
	var handler: Callable = _commands[command].handler
	if not handler.is_valid():
		unregister_command(command)
		_write_output("That command is unavailable in this scene.")
		return
	var message: Variant = handler.call(line.substr(command.length()).strip_edges())
	if message is String and not message.is_empty():
		_write_output(message)


func _write_output(text: String) -> void:
	_messages.append(text)
	if _messages.size() > MAX_SCROLLBACK:
		_messages.pop_front()
	_output.text = "\n".join(_messages)
	_output.scroll_to_line(_output.get_line_count() - 1)


func _help(argument: String) -> String:
	var command := argument.to_lower()
	if _commands.has(command):
		return _commands[command].usage
	var names := _commands.keys()
	names.sort()
	var usages: PackedStringArray = []
	for name: String in names:
		usages.append(_commands[name].usage)
	return "\n".join(usages)


func _clear(_argument: String) -> void:
	_messages.clear()
	_output.clear()


func _weather_presets(folder: String, prefix := "") -> Dictionary[String, String]:
	var presets: Dictionary[String, String] = {}
	var names := ResourceLoader.list_directory(folder)
	names.sort()
	for file_name: String in names:
		var path := folder.path_join(file_name)
		if file_name.ends_with("/"):
			presets.merge(_weather_presets(path, prefix + file_name))
		elif file_name.get_extension() in ["tres", "res"] and ResourceLoader.get_resource_type(path) == "DynamicSkyWeather":
			presets[prefix + file_name.get_basename().capitalize()] = path
	return presets


func _complete_weather(argument: String) -> PackedStringArray:
	var presets := _weather_presets(WEATHER_PRESETS)
	var options := PackedStringArray()
	if "auto".begins_with(argument):
		options.append("auto")
	for name: String in presets:
		if name.to_lower().begins_with(argument):
			options.append(name)
	return options


func _set_weather(argument: String) -> String:
	var camera := get_viewport().get_camera_3d()
	var sky := SkyWindSourceNative.resolve(camera, null, null) as DynamicSky
	if sky == null:
		return "No Dynamic Sky is active in this view."
	var requested := argument.trim_prefix("\"").trim_suffix("\"").replace("_", " ").to_lower()
	if requested in ["auto", "automatic"]:
		return _restore_automatic_weather(sky)
	var presets := _weather_presets(WEATHER_PRESETS)
	for name: String in presets:
		if name.to_lower() != requested:
			continue
		var preset := ResourceLoader.load(presets[name]) as DynamicSkyWeather
		if preset == null:
			return "Could not load weather preset " + name
		if sky.climate != null and sky.climate.automatic_weather_enabled:
			_manual_sky = sky
			_authored_climate = sky.climate
			_manual_climate = _authored_climate.duplicate() as DynamicSkyClimate
			_manual_climate.automatic_weather_enabled = false
			sky.climate = _manual_climate
		sky.set_weather(preset)
		return "Weather set to " + name
	return "Choose a weather preset or type set weather auto."


func _restore_automatic_weather(sky: DynamicSky) -> String:
	if sky == _manual_sky and sky.climate == _manual_climate:
		sky.climate = _authored_climate
		_manual_sky = null
		_manual_climate = null
		_authored_climate = null
	var profile := sky.start_weather
	var climate := sky.climate
	if climate != null and climate.automatic_weather_enabled:
		var date := sky.get_civil_date()
		var monthly := climate.get_monthly_weather(date)
		if monthly != null:
			profile = monthly
		else:
			var random := RandomNumberGenerator.new()
			random.seed = int(date.year) * 10000 + int(date.month) * 100 + int(date.day)
			var weights := climate.get_season_weights(date, sky.time_of_day, sky.latitude)
			profile = climate.sample_weather_blended(weights, random)
	if profile != null:
		sky.set_weather(profile)
	return "Level weather restored."


func _set_time(argument: String) -> String:
	var parts := argument.split(":")
	if parts.size() > 2 or not parts[0].is_valid_int() or (parts.size() == 2 and not parts[1].is_valid_int()):
		return "Use set time HH:MM."
	var hour := int(parts[0])
	var minute := int(parts[1]) if parts.size() == 2 else 0
	if hour < 0 or hour > 23 or minute < 0 or minute > 59:
		return "Use an hour from 00 to 23 and a minute from 00 to 59."
	var sky := SkyWindSourceNative.resolve(get_viewport().get_camera_3d(), null, null) as DynamicSky
	if sky == null:
		return "No Dynamic Sky is active in this view."
	sky.use_system_time = false
	sky.time_of_day = (hour * 60 + minute) / 60.0
	return "Time set to %02d:%02d" % [hour, minute]


func _current_explorer() -> Explorer:
	var node: Node = get_viewport().get_camera_3d()
	while node != null:
		if node is Explorer:
			return node
		node = node.get_parent()
	return null


func _set_speed(argument: String) -> String:
	if not argument.is_valid_float():
		return "Use a speed multiplier from 0.1 to 10.0."
	var value := float(argument)
	if not is_finite(value) or value < Explorer.MIN_EXPLORATION_MULTIPLIER or value > Explorer.MAX_EXPLORATION_MULTIPLIER:
		return "Use a speed multiplier from 0.1 to 10.0."
	var player := _current_explorer()
	if player == null:
		return "No first-person explorer is active in this view."
	player.set_exploration_speed_multiplier(value)
	return "Exploration speed set to " + _speed_description(player)


func _apply_speed_slider(value: float) -> void:
	var player := _current_explorer()
	if player != null:
		player.set_exploration_speed_multiplier(value)
	_update_speed_panel()


func _update_speed_panel() -> void:
	var player := _current_explorer()
	_multiplier.editable = player != null
	_reset_speed.disabled = player == null
	if player == null:
		_speed_value.text = "No first-person explorer is active."
		return
	_multiplier.set_value_no_signal(player.get_exploration_speed_multiplier())
	_speed_value.text = _speed_description(player)


func _speed_description(player: Explorer) -> String:
	var multiplier := player.get_exploration_speed_multiplier()
	return "%s×  ·  %s m/s" % [String.num(multiplier, 2), String.num(multiplier * player.move_speed, 2)]
