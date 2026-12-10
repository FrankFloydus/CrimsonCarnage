@tool
extends EditorInspectorPlugin

const MODULE_SCRIPTS: Dictionary[StringName, String] = {
	&"clouds": "res://addons/dynamic_sky/weather/modules/weather_clouds.gd",
	&"fog": "res://addons/dynamic_sky/weather/modules/weather_fog.gd",
	&"rain_module": "res://addons/dynamic_sky/weather/modules/weather_rain.gd",
	&"snow_module": "res://addons/dynamic_sky/weather/modules/weather_snow.gd",
	&"dust_module": "res://addons/dynamic_sky/weather/modules/weather_dust.gd",
	&"wind_module": "res://addons/dynamic_sky/weather/modules/weather_wind.gd",
	&"lightning": "res://addons/dynamic_sky/weather/modules/weather_lightning.gd",
	&"sky_modifier": "res://addons/dynamic_sky/modifiers/sky_modifier.gd",
}


func _can_handle(object: Object) -> bool:
	return object is DynamicSkyWeather and not object is DynamicSkyStartWeatherOverrides


func _parse_begin(object: Object) -> void:
	var weather := object as DynamicSkyWeather
	var button := MenuButton.new()
	button.text = "Add Module"
	button.icon = EditorInterface.get_editor_theme().get_icon(&"Add", &"EditorIcons")
	button.flat = false
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.tooltip_text = "Add a weather module. To remove an existing module, open its resource menu and choose Clear."
	var popup := button.get_popup()
	for field in MODULE_SCRIPTS:
		if weather.get(field) == null:
			var label := String(field).trim_suffix("_module").capitalize()
			popup.add_item(label)
			popup.set_item_metadata(popup.item_count - 1, field)
	button.disabled = popup.item_count == 0
	popup.index_pressed.connect(_add_module.bind(weather, popup))
	add_custom_control(button)


func _add_module(index: int, weather: DynamicSkyWeather, popup: PopupMenu) -> void:
	var field: StringName = popup.get_item_metadata(index)
	if weather.get(field) != null:
		return
	var module_script := load(MODULE_SCRIPTS[field]) as GDScript
	var module := module_script.new() as Resource
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action("Add Weather Module: %s" % popup.get_item_text(index), UndoRedo.MERGE_DISABLE, weather)
	undo_redo.add_do_property(weather, field, module)
	undo_redo.add_undo_property(weather, field, null)
	undo_redo.commit_action()
