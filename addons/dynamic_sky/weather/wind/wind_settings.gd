@tool
class_name DynamicSkyWindSettings
extends Resource
## Resolves horizontal wind direction and spatially coherent gusts for all wind receivers.

## Where the direction of airflow comes from. Local weather still supplies its speed.
enum DirectionSource {
	## Uses the X/Z vector in the weather profile, including local weather zones.
	WEATHER,
	## Uses the authored compass angle while retaining the local weather's wind speed.
	ANGLE,
	## Uses the negative Z axis of a Node3D relative to the sky rig.
	NODE,
}

const DIRECTION_TARGET_SECONDS := 12.0
const DIRECTION_SEED := 98317

@export_group("Direction")
## Selects the profile vector, a compass angle, or an authored direction node.
@export var direction_source: DirectionSource = DirectionSource.WEATHER:
	set(value):
		direction_source = value
		notify_property_list_changed()
		emit_changed()

## Airflow heading clockwise from world negative Z, in degrees. Ninety flows along positive X.
@export_range(0.0, 360.0, 0.1, "degrees") var direction_degrees: float = 0.0:
	set(value):
		direction_degrees = fposmod(value, 360.0)
		emit_changed()

## Node3D path relative to DynamicSky. Its world negative Z axis gives the direction of airflow.
@export_node_path("Node3D") var direction_node: NodePath:
	set(value):
		direction_node = value
		emit_changed()

## Slowly varies the prevailing heading around the selected direction, even with gusts disabled.
@export var enable_direction_variation: bool = false:
	set(value):
		enable_direction_variation = value
		notify_property_list_changed()
		emit_changed()

## Maximum deviation to either side of the prevailing heading. Local gusts can add sideways movement.
@export_range(0.0, 180.0, 0.1, "degrees") var maximum_direction_variation: float = 60.0:
	set(value):
		maximum_direction_variation = clampf(value, 0.0, 180.0)
		emit_changed()

## Heading variation rate. One picks a new target every twelve real seconds. Zero holds the prevailing heading.
@export_range(0.0, 5.0, 0.05, "or_greater") var direction_variation_speed: float = 1.0:
	set(value):
		direction_variation_speed = maxf(value, 0.0)
		emit_changed()

@export_group("Shared Gust Field")
## Adds speed fluctuations and sideways turbulence to local wind. Prevailing heading variation is independent.
@export var gusts_enabled: bool = true:
	set(value):
		gusts_enabled = value
		notify_property_list_changed()
		emit_changed()

## Real seconds between random gust targets. This clock continues while the solar clock is paused.
@export_range(0.1, 120.0, 0.1, "suffix:s") var gust_period_seconds: float = 2.0:
	set(value):
		gust_period_seconds = maxf(value, 0.1)
		emit_changed()

## Upper limit for gust speed variation when the weather's Wind module has Gustiness set to 1.
@export_range(0.0, 0.95, 0.01) var gust_intensity: float = 0.45:
	set(value):
		gust_intensity = clampf(value, 0.0, 0.95)
		emit_changed()

## Sideways direction variation as a fraction of wind speed and local Gustiness.
@export_range(0.0, 0.75, 0.01) var lateral_variation: float = 0.13:
	set(value):
		lateral_variation = clampf(value, 0.0, 0.75)
		emit_changed()

## Distance between coherent gust fronts measured along the wind direction, in meters.
@export_range(4.0, 500.0, 1.0, "suffix:m") var gust_wavelength_meters: float = 72.0:
	set(value):
		gust_wavelength_meters = maxf(value, 4.0)
		emit_changed()

## Stable random gust sequence. Changing the seed creates a different sequence for this wind field.
@export var gust_seed: int = 8179:
	set(value):
		gust_seed = value
		emit_changed()

@export_group("Directional Source")
## Sends the resolved weather wind to foliage receivers. Clouds, particles, and audio use the simulation directly.
@export var directional_source_enabled: bool = true:
	set(value):
		directional_source_enabled = value
		notify_property_list_changed()
		emit_changed()

## Multiplies the wind speed sent to foliage. One uses the original speed at each receiver.
@export_range(0.0, 10.0, 0.05, "or_greater") var directional_source_speed_scale: float = 1.0:
	set(value):
		directional_source_speed_scale = maxf(value, 0.0)
		emit_changed()

## Seconds between foliage wind samples. Zero updates every frame.
@export_range(0.0, 4.0, 0.05, "or_greater", "suffix:s") var directional_source_update_period: float = 0.0:
	set(value):
		directional_source_update_period = maxf(value, 0.0)
		emit_changed()


func _validate_property(property: Dictionary) -> void:
	if (
		(property.name == &"direction_degrees" and direction_source != DirectionSource.ANGLE)
		or (property.name == &"direction_node" and direction_source != DirectionSource.NODE)
		or (not enable_direction_variation and property.name in [&"maximum_direction_variation", &"direction_variation_speed"])
		or (not gusts_enabled and property.name in [
			&"gust_period_seconds", &"gust_intensity", &"lateral_variation", &"gust_wavelength_meters", &"gust_seed",
		])
		or (not directional_source_enabled and property.name in [
			&"directional_source_speed_scale", &"directional_source_update_period",
		])
	):
		property.usage &= ~PROPERTY_USAGE_EDITOR


## Gust segments per real second. The rig saves the unbounded segment coordinate.
func phase_speed() -> float:
	return 1.0 / maxf(gust_period_seconds, 0.1)


## Samples wind in world meters per second. Phase is an unbounded count of gust segments.
func sample_wind(
	base_wind: Vector2, gustiness: float, position: Vector3, phase: float, rig: Node3D,
	direction_elapsed_seconds: float = -1.0,
) -> Vector3:
	var sample := sample_wind_and_gust(base_wind, gustiness, position, phase, rig, direction_elapsed_seconds)
	return Vector3(sample.x, sample.y, sample.z)


## Returns XYZ wind velocity in m/s and the longitudinal world gust multiplier in W.
## The multiplier excludes lateral turbulence and is neutral for calm wind.
func sample_wind_and_gust(
	base_wind: Vector2, gustiness: float, position: Vector3, phase: float, rig: Node3D,
	direction_elapsed_seconds: float = -1.0,
) -> Vector4:
	var speed := base_wind.length()
	if speed <= 0.00001:
		return Vector4(0.0, 0.0, 0.0, 1.0)
	var direction := _resolve_direction(base_wind / speed, rig)
	if enable_direction_variation and maximum_direction_variation > 0.0 and direction_variation_speed > 0.0:
		var elapsed := direction_elapsed_seconds if direction_elapsed_seconds >= 0.0 else phase / phase_speed()
		direction = direction.rotated(_direction_variation_angle(elapsed))
	var variation := clampf(gustiness, 0.0, 1.0)
	if not gusts_enabled or variation == 0.0:
		var steady_wind := direction * speed
		return Vector4(steady_wind.x, 0.0, steady_wind.y, 1.0)
	var point := Vector2(position.x, position.z)
	var front := point.dot(direction) / maxf(gust_wavelength_meters, 4.0)
	var lateral := direction.orthogonal()
	var eddy := point.dot(lateral) * TAU / maxf(gust_wavelength_meters * 0.73, 4.0)
	var coordinate := phase - front + sin(eddy * 0.47) * 0.15
	var segment := floori(coordinate)
	var progress := coordinate - float(segment)
	var gust := lerpf(_random_target(segment, gust_seed), _random_target(segment + 1, gust_seed), progress)
	var multiplier := maxf(1.0 + variation * gust_intensity * gust, 0.0)
	var sideways := variation * lateral_variation * lerpf(
		_random_target(segment + 271, gust_seed), _random_target(segment + 272, gust_seed), progress
	)
	var velocity := (direction * multiplier + lateral * sideways) * speed
	return Vector4(velocity.x, 0.0, velocity.y, multiplier)


func _direction_variation_angle(elapsed_seconds: float) -> float:
	var time := maxf(elapsed_seconds, 0.0) * direction_variation_speed / DIRECTION_TARGET_SECONDS
	var segment := floori(time)
	var first := 0.0 if segment == 0 else _random_target(segment, DIRECTION_SEED)
	var last := _random_target(segment + 1, DIRECTION_SEED)
	return deg_to_rad(maximum_direction_variation) * lerpf(first, last, smoothstep(0.0, 1.0, time - float(segment)))


static func _random_target(segment: int, random_seed: int) -> float:
	var state := (segment + random_seed) & 0xffffffff
	state = (state * 1664525 + 1013904223) & 0xffffffff
	state ^= state >> 13
	state = (state * 1664525 + 1013904223) & 0xffffffff
	state ^= state >> 16
	return float(state) / 4294967295.0 * 2.0 - 1.0


func _resolve_direction(weather_direction: Vector2, rig: Node3D) -> Vector2:
	if direction_source == DirectionSource.ANGLE:
		var angle := deg_to_rad(direction_degrees)
		return Vector2(sin(angle), -cos(angle))
	if direction_source == DirectionSource.NODE and is_instance_valid(rig) and rig.is_inside_tree():
		var source := rig.get_node_or_null(direction_node) as Node3D
		if source != null and source.is_inside_tree() and source.get_world_3d() == rig.get_world_3d():
			var forward := -source.global_basis.z
			var horizontal := Vector2(forward.x, forward.z)
			if not horizontal.is_zero_approx():
				return horizontal.normalized()
	return weather_direction
