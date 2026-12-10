@tool
extends RefCounted
## Exchanges weather values with a running debug scene through Godot's debugger.

const CHANNEL := "dynamic_sky_live"
const WeatherState = preload("res://addons/dynamic_sky/weather/weather_state.gd")
const MODIFIER_FIELDS := [
	&"enabled", &"weight_mode", &"weight", &"fade_in_seconds", &"fade_out_seconds",
	&"clock_fade_in", &"clock_fade_out", &"max_alpha", &"easing", &"blend_exponent",
]
const ADJUSTMENT_FIELDS := [&"target", &"value_type", &"property_name", &"float_value", &"color_value"]
const PROFILE_METADATA := [&"source_material_state", &"source_thunder_lightning"]

static var _rigs: Array[Node] = []


static func attach(rig: Node) -> void:
	if not EngineDebugger.is_active() or rig in _rigs:
		return
	_rigs.append(rig)
	if _rigs.size() == 1:
		EngineDebugger.register_message_capture(CHANNEL, _capture)
		EngineDebugger.send_message(CHANNEL + ":ready", [])


static func detach(rig: Node) -> void:
	if rig not in _rigs:
		return
	_rigs.erase(rig)
	if _rigs.is_empty():
		EngineDebugger.unregister_message_capture(CHANNEL)


static func pack(profile: DynamicSkyWeather) -> Dictionary:
	var metadata := {}
	for field in PROFILE_METADATA:
		if profile.has_meta(field):
			metadata[field] = profile.get_meta(field)
	var modifier := profile.sky_modifier
	var modifier_values := {}
	if modifier != null:
		modifier_values = _pack_fields(modifier, MODIFIER_FIELDS)
		var adjustments: Array[Dictionary] = []
		for adjustment in modifier.properties:
			if adjustment != null:
				adjustments.append(_pack_fields(adjustment, ADJUSTMENT_FIELDS))
		modifier_values[&"properties"] = adjustments
	return {
		&"name": profile.resource_name,
		&"channels": profile.sample(),
		&"metadata": metadata,
		&"modifier": modifier_values,
	}


static func _capture(message: String, data: Array) -> bool:
	if message != "weather" and message != "hour":
		return false
	if data.size() != 3 or not data[0] is String or not data[1] is NodePath:
		return true
	for rig in _rigs.duplicate():
		if not is_instance_valid(rig) or not rig.is_node_ready() or not _matches(rig, data[0], data[1]):
			continue
		if message == "hour" and data[2] is float and is_finite(data[2]) and not rig.get(&"use_system_time"):
			rig.set(&"time_of_day", data[2])
		elif message == "weather" and data[2] is Dictionary:
			var profile := _unpack(data[2])
			if profile != null:
				rig.call(&"set_weather", profile)
	return true


static func _matches(rig: Node, scene_file: String, rig_path: NodePath) -> bool:
	var ancestor := rig
	while ancestor != null:
		if ancestor.scene_file_path == scene_file and ancestor.get_node_or_null(rig_path) == rig:
			return true
		ancestor = ancestor.get_parent()
	return false


static func _unpack(payload: Dictionary) -> DynamicSkyWeather:
	var values: Variant = payload.get(&"channels")
	if not values is Dictionary:
		return null
	var channels: Dictionary[StringName, Variant] = DynamicSkyWeather.new().sample()
	for field in channels:
		var value: Variant = values.get(field)
		if typeof(value) != typeof(channels[field]):
			return null
		var finite := is_finite(value) if value is float else (value as Vector2).is_finite()
		if not finite:
			return null
		channels[field] = value
	var modifier := _unpack_modifier(payload.get(&"modifier"))
	var profile := WeatherState.make_profile(channels, String(payload.get(&"name", "")), modifier)
	var metadata: Variant = payload.get(&"metadata")
	if metadata is Dictionary:
		for field in PROFILE_METADATA:
			if metadata.has(field):
				profile.set_meta(field, metadata[field])
	return profile


static func _unpack_modifier(values: Variant) -> DynamicSkyModifier:
	if not values is Dictionary or values.is_empty():
		return null
	var modifier := DynamicSkyModifier.new()
	_apply_fields(modifier, values, MODIFIER_FIELDS)
	var adjustments: Array[DynamicSkyModifierProperty] = []
	var properties: Variant = values.get(&"properties")
	if properties is Array:
		for property in properties:
			if property is Dictionary:
				var adjustment := DynamicSkyModifierProperty.new()
				_apply_fields(adjustment, property, ADJUSTMENT_FIELDS)
				adjustments.append(adjustment)
	modifier.properties = adjustments
	return modifier


static func _pack_fields(resource: Resource, fields: Array) -> Dictionary:
	var result := {}
	for field in fields:
		result[field] = resource.get(field)
	return result


static func _apply_fields(resource: Resource, values: Dictionary, fields: Array) -> void:
	for field in fields:
		var value: Variant = values.get(field)
		if typeof(value) == typeof(resource.get(field)):
			resource.set(field, value)
