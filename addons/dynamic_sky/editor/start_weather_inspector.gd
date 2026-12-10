@tool
extends EditorInspectorPlugin


func _can_handle(object: Object) -> bool:
	return object is DynamicSky or object is DynamicSkyConfiguration


func _parse_property(
	_object: Object, _type: Variant.Type, property: String, _hint_type: PropertyHint,
	_hint_string: String, _usage: int, _wide: bool
) -> bool:
	if property != "start_weather":
		return false
	add_property_editor(property, PresetPicker.new())
	return true


class PresetPicker extends EditorProperty:
	const LIBRARY = preload("res://addons/dynamic_sky/presets/weather_library.tres")
	const CLEAR = preload("res://addons/dynamic_sky/presets/clear.tres")

	var _options := OptionButton.new()
	var _presets: Array[DynamicSkyWeather] = []


	func _init() -> void:
		_options.fit_to_longest_item = false
		_options.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_options.item_selected.connect(_on_preset_selected)
		add_child(_options)
		add_focusable(_options)


	func _update_property() -> void:
		var sky := get_edited_object()
		var assigned := sky.get(&"start_weather") as DynamicSkyWeather
		var authored: Array[DynamicSkyWeather] = sky.get(&"weather_presets")
		_presets.clear()
		var names: Dictionary[String, int] = {}
		for library: Array[DynamicSkyWeather] in [LIBRARY.presets, authored]:
			for preset in library:
				if preset != null and preset not in _presets:
					_presets.append(preset)
					var preset_name := _preset_name(preset)
					names[preset_name] = names.get(preset_name, 0) + 1
		var assigned_only := assigned != null and assigned not in _presets
		if assigned_only:
			_presets.append(assigned)
		_options.clear()
		var labels: Dictionary[String, int] = {}
		for preset in _presets:
			var label := _preset_name(preset)
			if assigned_only and preset == assigned:
				label += " (Assigned)"
			elif names.get(label, 0) > 1:
				label += " (%s)" % _preset_source(preset)
			labels[label] = labels.get(label, 0) + 1
			_options.add_item(label if labels[label] == 1 else "%s %d" % [label, labels[label]])
			if not preset.resource_path.is_empty():
				_options.set_item_tooltip(_options.item_count - 1, preset.resource_path)
		_options.select(_presets.find(assigned if assigned != null else CLEAR))


	func _set_read_only(read_only: bool) -> void:
		_options.disabled = read_only


	func _on_preset_selected(index: int) -> void:
		emit_changed(get_edited_property(), _presets[index])


	func _preset_name(preset: DynamicSkyWeather) -> String:
		if not preset.resource_name.is_empty():
			return preset.resource_name
		if not preset.resource_path.is_empty() and not "::" in preset.resource_path:
			return preset.resource_path.get_file().get_basename().capitalize()
		return "Unnamed Weather"


	func _preset_source(preset: DynamicSkyWeather) -> String:
		if preset in LIBRARY.presets:
			return "Stock"
		if preset.resource_path.begins_with("res://addons/dynamic_sky/demo/udw_comparison/"):
			return "Comparison"
		return "Scene"
