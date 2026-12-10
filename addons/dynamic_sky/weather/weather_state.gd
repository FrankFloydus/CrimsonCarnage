@tool
extends RefCounted
## Blends the global profile and resolves prioritized spatial overrides.

const RadialStorm = preload("res://addons/dynamic_sky/weather/radial_storm.gd")
const PRECIPITATION_CHANNELS := [&"rain", &"snow", &"lightning_rate", &"sheet_lightning_rate"]

const SOURCE_FULL_WIND_SPEED := 15.0

var current: Dictionary[StringName, Variant]
var view: Dictionary[StringName, Variant]
## Blend of preset modifiers resolved at the same observer as view.
var view_modifier_weights: Dictionary[DynamicSkyModifier, float]
var _current_modifier_weights: Dictionary[DynamicSkyModifier, float]
var _zones: Array[DynamicSkyWeatherZone]
var _transition_from: Dictionary[StringName, Variant]
var _transition_to: Dictionary[StringName, Variant]
var _transition_from_modifier_weights: Dictionary[DynamicSkyModifier, float]
var _transition_profile: DynamicSkyWeather
var _transition_to_modifier: DynamicSkyModifier
var _transition_elapsed: float = 0.0
var _transition_seconds: float = 0.0


## Converts resolved base wind in m/s to the source's zero-to-ten strength.
static func source_wind_strength(base_wind: Vector2) -> float:
	return 10.0 * sqrt(clampf(base_wind.length() / SOURCE_FULL_WIND_SPEED, 0.0, 1.0))


func apply(profile: DynamicSkyWeather) -> void:
	_clear_transition()
	current = profile.sample()
	view = current
	_current_modifier_weights = _single_modifier(profile.sky_modifier)
	view_modifier_weights = _current_modifier_weights


func blend_to(profile: DynamicSkyWeather, seconds: float) -> void:
	_transition_from = current.duplicate()
	_transition_to = profile.sample()
	_transition_from_modifier_weights = _current_modifier_weights
	_transition_profile = profile
	_transition_to_modifier = profile.sky_modifier
	_transition_elapsed = 0.0
	_transition_seconds = seconds


func advance(delta: float) -> DynamicSkyWeather:
	if _transition_profile == null:
		return null
	_transition_elapsed += delta
	var progress := clampf(_transition_elapsed / _transition_seconds, 0.0, 1.0)
	if progress < 1.0:
		var weight := smoothstep(0.0, 1.0, progress)
		for channel in current:
			current[channel] = lerp(_transition_from[channel], _transition_to[channel], weight)
		_current_modifier_weights = _transition_from_modifier_weights.duplicate()
		_blend_modifier_weights(_current_modifier_weights, _transition_to_modifier, weight)
		return null

	var completed_profile := _transition_profile
	current = _transition_to
	_current_modifier_weights = _single_modifier(_transition_to_modifier)
	_clear_transition()
	return completed_profile


## Writes independent copies of the weather channels and any active blend into the snapshot.
func capture_into(snapshot: DynamicSkySnapshot) -> void:
	if snapshot == null:
		return
	snapshot.current_weather = null if current.is_empty() else make_profile(current)
	snapshot.current_modifier_weights = _current_modifier_weights.duplicate()
	snapshot.transition_from_modifier_weights = _transition_from_modifier_weights.duplicate()
	if _transition_profile == null:
		snapshot.transition_from = null
		snapshot.transition_to = null
		snapshot.transition_elapsed = 0.0
		snapshot.transition_seconds = 0.0
		return
	snapshot.transition_from = make_profile(_transition_from)
	snapshot.transition_to = make_profile(_transition_to, _transition_profile.resource_name, _transition_to_modifier)
	snapshot.transition_elapsed = _transition_elapsed
	snapshot.transition_seconds = _transition_seconds


## Restores the original blend endpoints and clock. Invalid snapshots leave the state unchanged.
func restore_from(snapshot: DynamicSkySnapshot) -> bool:
	if snapshot == null or snapshot.current_weather == null:
		return false
	var restored_current := snapshot.current_weather.sample()
	var elapsed := snapshot.transition_elapsed
	var duration := snapshot.transition_seconds
	if (
		not _has_finite_channels(restored_current)
		or not _valid_modifier_weights(snapshot.current_modifier_weights)
		or not _valid_modifier_weights(snapshot.transition_from_modifier_weights)
		or not is_finite(elapsed) or elapsed < 0.0
		or not is_finite(duration) or duration < 0.0
	):
		return false

	var restored_from: Dictionary[StringName, Variant]
	var restored_to: Dictionary[StringName, Variant]
	var restored_profile: DynamicSkyWeather
	if duration > 0.0:
		if snapshot.transition_from == null or snapshot.transition_to == null or elapsed >= duration:
			return false
		restored_from = snapshot.transition_from.sample()
		restored_to = snapshot.transition_to.sample()
		if not _has_finite_channels(restored_from) or not _has_finite_channels(restored_to):
			return false
		restored_profile = make_profile(restored_to, snapshot.transition_to.resource_name, snapshot.transition_to.sky_modifier)
	elif elapsed != 0.0 or snapshot.transition_from != null or snapshot.transition_to != null:
		return false

	current = restored_current
	view = current
	_current_modifier_weights = _snapshot_weights(snapshot.current_modifier_weights, snapshot.current_weather)
	view_modifier_weights = _current_modifier_weights
	_transition_from = restored_from
	_transition_to = restored_to
	_transition_from_modifier_weights = _snapshot_weights(snapshot.transition_from_modifier_weights, snapshot.transition_from)
	_transition_profile = restored_profile
	_transition_to_modifier = null if restored_profile == null else restored_profile.sky_modifier
	_transition_elapsed = elapsed
	_transition_seconds = duration
	return true


func refresh_view(
	world: World3D, tree: SceneTree, camera: Camera3D, preserve_radial_cloud_coverage: bool = false,
) -> void:
	collect_zones(world, tree)
	view = current if camera == null else sample_at(camera.global_position, preserve_radial_cloud_coverage)
	view_modifier_weights = (
		_current_modifier_weights if camera == null or _zones.is_empty() else sample_modifier_weights(camera.global_position)
	)


func collect_zones(world: World3D, tree: SceneTree) -> void:
	_zones.clear()
	for zone: DynamicSkyWeatherZone in tree.get_nodes_in_group(DynamicSkyWeatherZone.GROUP):
		if zone.get_world_3d() == world and zone.enabled:
			_zones.append(zone)
	_zones.sort_custom(_zone_has_lower_priority)


## Returns live radial storms in the same priority order as local weather sampling.
func get_radial_storms() -> Array[RadialStorm]:
	var storms: Array[RadialStorm] = []
	for zone in _zones:
		if not is_instance_valid(zone):
			continue
		var storm := zone as RadialStorm
		if storm != null and storm.get_effective_alpha() > 0.0:
			storms.append(storm)
	return storms


## Blends preset modifiers through the same prioritized weather-zone footprints as the numeric channels.
func sample_modifier_weights(world_position: Vector3) -> Dictionary[DynamicSkyModifier, float]:
	var resolved := _current_modifier_weights.duplicate()
	for zone in _zones:
		if not is_instance_valid(zone) or not zone.is_inside_tree() or zone.weather == null:
			continue
		var weight := zone.get_weather_weight(world_position)
		if weight > 0.0:
			_blend_modifier_weights(resolved, zone.weather.sky_modifier, weight)
	return resolved


## Blends local zones. Volumetric cloud rendering applies radial coverage separately at world positions.
## Surface callers can also request the linear rain and snow inputs used for material accumulation.
func sample_at(
	world_position: Vector3, preserve_radial_cloud_coverage: bool = false, include_surface_precipitation: bool = false,
	exclude_radial_storms: bool = false,
) -> Dictionary[StringName, Variant]:
	if current.is_empty():
		return current
	var resolved := current
	var has_override := false
	var surface_precipitation := Vector2.ZERO
	if include_surface_precipitation:
		surface_precipitation = Vector2(current[&"rain"], current[&"snow"])
	for zone in _zones:
		if not is_instance_valid(zone) or not zone.is_inside_tree():
			continue
		var storm := zone as RadialStorm
		if exclude_radial_storms and storm != null:
			continue
		var weight := zone.get_weather_weight(world_position)
		if weight == 0.0:
			continue
		if not has_override:
			resolved = current.duplicate()
			has_override = true
		var target := zone.weather.sample()
		var keep_coverage := preserve_radial_cloud_coverage and storm != null
		var precipitation_weight := weight
		if storm != null:
			precipitation_weight = storm.get_precipitation_weight(weight, resolved, target)
		if include_surface_precipitation:
			surface_precipitation = surface_precipitation.lerp(Vector2(target[&"rain"], target[&"snow"]), weight)
		for channel in resolved:
			if not keep_coverage or channel != &"cloud_coverage":
				var channel_weight := precipitation_weight if channel in PRECIPITATION_CHANNELS else weight
				resolved[channel] = lerp(resolved[channel], target[channel], channel_weight)
	if include_surface_precipitation and has_override:
		resolved[&"surface_precipitation"] = surface_precipitation
	return resolved


func _zone_has_lower_priority(first: DynamicSkyWeatherZone, second: DynamicSkyWeatherZone) -> bool:
	if first.priority == second.priority:
		return second.is_greater_than(first)
	return first.priority < second.priority


static func make_profile(
	channels: Dictionary[StringName, Variant], profile_name: String = "", sky_modifier: DynamicSkyModifier = null,
) -> DynamicSkyWeather:
	var profile := DynamicSkyWeather.new()
	profile.resource_name = profile_name
	for channel in channels:
		profile.set(channel, channels[channel])
	profile.sky_modifier = sky_modifier
	return profile


func _clear_transition() -> void:
	_transition_profile = null
	_transition_to_modifier = null
	_transition_from = {}
	_transition_to = {}
	_transition_from_modifier_weights = {}
	_transition_elapsed = 0.0
	_transition_seconds = 0.0


static func _single_modifier(modifier: DynamicSkyModifier) -> Dictionary[DynamicSkyModifier, float]:
	var result: Dictionary[DynamicSkyModifier, float]
	if modifier != null:
		result[modifier] = 1.0
	return result


static func _blend_modifier_weights(
	weights: Dictionary[DynamicSkyModifier, float], modifier: DynamicSkyModifier, incoming_weight: float,
) -> void:
	var retained := 1.0 - incoming_weight
	for existing in weights.keys():
		var weight := weights[existing] * retained
		if weight <= 0.0:
			weights.erase(existing)
		else:
			weights[existing] = weight
	if modifier != null and incoming_weight > 0.0:
		weights[modifier] = weights.get(modifier, 0.0) + incoming_weight


static func _snapshot_weights(
	weights: Dictionary[DynamicSkyModifier, float], profile: DynamicSkyWeather,
) -> Dictionary[DynamicSkyModifier, float]:
	if weights.is_empty() and profile != null:
		return _single_modifier(profile.sky_modifier)
	return weights.duplicate()


static func _valid_modifier_weights(weights: Dictionary[DynamicSkyModifier, float]) -> bool:
	var total := 0.0
	for modifier in weights:
		var weight := weights[modifier]
		if modifier == null or not is_finite(weight) or weight <= 0.0 or weight > 1.0:
			return false
		total += weight
	return total <= 1.0 + 0.000001


func _has_finite_channels(channels: Dictionary[StringName, Variant]) -> bool:
	for value in channels.values():
		if value is float and not is_finite(value):
			return false
		if value is Vector2 and not value.is_finite():
			return false
	return true
