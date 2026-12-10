@tool
class_name DynamicSkyCloudSettings
extends Resource
## Optional cloud controls shared by the sky rig and its reusable configuration.

const MAX_EXTRA_LAYERS := 4
const OFFSET_PERIOD := 128.0

## Selects the original weather-driven movement or a cloud-only heading.
enum MotionSource {
	## Uses the resolved local weather wind.
	WEATHER_WIND,
	## Uses an independent speed and heading for clouds.
	MANUAL_HEADING,
}

@export_group("Motion")
## Uses weather wind or a separate cloud heading without changing rain, dust, or game wind.
@export var motion_source: MotionSource = MotionSource.WEATHER_WIND:
	set(value):
		motion_source = value
		emit_changed()

## Scales runtime cloud travel for either motion source. Zero pauses horizontal wind-driven travel.
@export_range(0.0, 8.0, 0.01, "or_greater") var cloud_speed_scale: float = 1.0:
	set(value):
		cloud_speed_scale = maxf(value, 0.0)
		emit_changed()

## Cloud-only speed in meters per second when Manual Heading is selected.
@export_range(0.0, 60.0, 0.1, "or_greater", "suffix:m/s") var manual_speed_mps: float = 4.0:
	set(value):
		manual_speed_mps = maxf(value, 0.0)
		emit_changed()

## Cloud travel clockwise from world north, measured along negative Z. Ninety travels toward positive X.
@export_range(0.0, 360.0, 0.1, "degrees") var manual_heading_degrees: float = 0.0:
	set(value):
		manual_heading_degrees = fposmod(value, 360.0)
		emit_changed()

## Horizontal starting displacement of the visible cloud field in kilometers. X and Y represent world X and Z.
@export var starting_cloud_offset: Vector2 = Vector2.ZERO:
	set(value):
		starting_cloud_offset = value if value.is_finite() else Vector2.ZERO
		emit_changed()

## Offset into the repeating volumetric formation sequence at startup, in addition to the authored phase.
@export_range(0.0, 1.0, 0.01) var formation_start_phase: float = 0.0:
	set(value):
		formation_start_phase = fposmod(value, 1.0)
		emit_changed()

## How quickly the volumetric formations change shape as real time advances. Zero keeps their shape.
@export_range(-1.0, 1.0, 0.001, "suffix:cycles/s") var formation_cycles_per_second: float = 0.0:
	set(value):
		formation_cycles_per_second = value
		emit_changed()

## Chooses a randomized starting position and formation before clouds begin moving.
@export var randomize_starting_formation: bool = false:
	set(value):
		randomize_starting_formation = value
		emit_changed()

## Seed for repeatable randomized clouds. Zero picks a different seed each time the rig starts.
@export var formation_seed: int = 0:
	set(value):
		formation_seed = value
		emit_changed()

## Advances time-based cloud motion in the 3D editor weather preview.
@export var preview_cloud_movement: bool = false:
	set(value):
		preview_cloud_movement = value
		emit_changed()

## Cloud travel in world X and Z kilometers per game hour, allowing time-of-day scrubbing to move the sky.
@export var clock_drift_per_hour: Vector2 = Vector2.ZERO:
	set(value):
		clock_drift_per_hour = value if value.is_finite() else Vector2.ZERO
		emit_changed()

## Formation change per game hour, including when time of day is scrubbed.
@export_range(-2.0, 2.0, 0.001, "suffix:cycles/h") var formation_cycles_per_hour: float = 0.0:
	set(value):
		formation_cycles_per_hour = value
		emit_changed()

## Optional angular speed of the Static cloud panorama as real time advances.
@export_range(-30.0, 30.0, 0.01, "suffix:deg/s") var static_rotation_degrees_per_second: float = 0.0:
	set(value):
		static_rotation_degrees_per_second = value
		emit_changed()

## Angular change to the Static cloud panorama per game hour.
@export_range(-180.0, 180.0, 0.1, "suffix:deg/h") var static_rotation_degrees_per_hour: float = 0.0:
	set(value):
		static_rotation_degrees_per_hour = value
		emit_changed()


@export_group("Volumetric Shape")
## Applies the volume settings below in place of the active Sky Material values.
@export var override_volume_shape: bool = false:
	set(value):
		override_volume_shape = value
		emit_changed()

## Main cloud base in kilometers above the sky rig.
@export_range(0.3, 5.0, 0.05, "suffix:km") var cloud_base_km: float = 0.60:
	set(value):
		cloud_base_km = maxf(value, 0.01)
		emit_changed()

## Vertical depth of the main cloud volume.
@export_range(0.3, 6.0, 0.05, "suffix:km") var cloud_thickness_km: float = 0.70:
	set(value):
		cloud_thickness_km = maxf(value, 0.01)
		emit_changed()

## Controls how opaque the main clouds become at the same coverage.
@export_range(0.3, 12.0, 0.05) var cloud_extinction: float = 10.0:
	set(value):
		cloud_extinction = maxf(value, 0.0001)
		emit_changed()

## Volume texture that supplies horizontal shape and variation. Empty uses the active Sky Material texture.
@export var cloud_formation: Texture3D = null:
	set(value):
		cloud_formation = value
		emit_changed()

## LUT that maps cloud coverage and altitude to taper, extinction, and erosion. Empty uses the active Sky Material texture.
@export var cloud_profile: Texture2D = null:
	set(value):
		cloud_profile = value
		emit_changed()

## Horizontal size of the main cloud formations.
@export_range(0.2, 4.0, 0.05) var cloud_formation_texture_scale: float = 0.75:
	set(value):
		cloud_formation_texture_scale = maxf(value, 0.01)
		emit_changed()

## Changes the formation across the cloud volume height, adding vertical shape variation.
@export_range(0.0, 2.0, 0.01) var cloud_formation_z_shift: float = 0.0:
	set(value):
		cloud_formation_z_shift = value
		emit_changed()

## Volume texture that cuts fine details out of cloud shapes. Empty uses the active Sky Material texture.
@export var cloud_erosion_volume: Texture3D = null:
	set(value):
		cloud_erosion_volume = value
		emit_changed()

## Spatial scale of the three-dimensional erosion patterns.
@export_range(0.1, 3.0, 0.05) var cloud_erosion_scale: float = 0.90:
	set(value):
		cloud_erosion_scale = maxf(value, 0.01)
		emit_changed()

## How deeply erosion cuts into the basic cloud shapes.
@export_range(0.0, 3.0, 0.05) var cloud_erosion_intensity: float = 1.20:
	set(value):
		cloud_erosion_intensity = maxf(value, 0.0)
		emit_changed()

## Strength of fine details near the viewer.
@export_range(0.0, 1.0, 0.01) var cloud_high_frequency_amount: float = 0.24:
	set(value):
		cloud_high_frequency_amount = clampf(value, 0.0, 1.0)
		emit_changed()

## Strength of large-scale changes in density across the cloud field.
@export_range(0.0, 0.5, 0.01) var cloud_macro_variation: float = 0.16:
	set(value):
		cloud_macro_variation = maxf(value, 0.0)
		emit_changed()

## Size of large-scale cloud variation relative to formation size.
@export_range(0.2, 4.0, 0.05) var cloud_macro_scale: float = 1.30:
	set(value):
		cloud_macro_scale = maxf(value, 0.01)
		emit_changed()

## Variation in the bottom edge of scattered clouds, from a flat base to more uneven shapes.
@export_range(0.0, 2.0, 0.01) var cloud_clear_base_variation: float = 0.10:
	set(value):
		cloud_clear_base_variation = maxf(value, 0.0)
		emit_changed()

## Variation in the bottom edge of an overcast deck.
@export_range(0.0, 2.0, 0.01) var cloud_overcast_base_variation: float = 0.80:
	set(value):
		cloud_overcast_base_variation = maxf(value, 0.0)
		emit_changed()


@export_group("Dynamic 2D")
## Applies these Dynamic 2D settings in place of the active Sky Material values.
@export var override_2d_shape: bool = false:
	set(value):
		override_2d_shape = value
		emit_changed()

## Tiling cloud formation texture. Red encodes coverage. Empty uses the active Sky Material texture.
@export var dynamic_2d_cloud_map: Texture2D = null:
	set(value):
		dynamic_2d_cloud_map = value
		emit_changed()

## Projected height of the lower cloud sheet.
@export_range(0.25, 8.0, 0.05, "suffix:km") var dynamic_2d_base_km: float = 1.25:
	set(value):
		dynamic_2d_base_km = maxf(value, 0.01)
		emit_changed()

## Tiling frequency of the cloud formation texture.
@export_range(0.25, 4.0, 0.05) var dynamic_2d_scale: float = 1.25:
	set(value):
		dynamic_2d_scale = maxf(value, 0.01)
		emit_changed()

## Starting U and V position of the 2D pattern before wind moves it.
@export var dynamic_2d_pattern_phase: Vector2 = Vector2(0.12, 0.756):
	set(value):
		dynamic_2d_pattern_phase = value
		emit_changed()

## Overall opacity of the 2D clouds.
@export_range(0.0, 1.0, 0.01) var dynamic_2d_opacity: float = 1.0:
	set(value):
		dynamic_2d_opacity = clampf(value, 0.0, 1.0)
		emit_changed()

## Height of the upper sheet above the lower sheet.
@export_range(0.1, 6.0, 0.05, "suffix:km") var dynamic_2d_upper_separation_km: float = 1.60:
	set(value):
		dynamic_2d_upper_separation_km = maxf(value, 0.01)
		emit_changed()

## Opacity of the upper sheet. Zero renders a single moving layer.
@export_range(0.0, 1.0, 0.01) var dynamic_2d_upper_opacity: float = 0.24:
	set(value):
		dynamic_2d_upper_opacity = clampf(value, 0.0, 1.0)
		emit_changed()

## Softens the lower cloud edge above one and sharpens it below one.
@export_range(0.05, 4.0, 0.05) var dynamic_2d_lower_edge_softness: float = 1.0:
	set(value):
		dynamic_2d_lower_edge_softness = maxf(value, 0.05)
		emit_changed()

## Softens the upper cloud edge above one and sharpens it below one.
@export_range(0.05, 4.0, 0.05) var dynamic_2d_upper_edge_softness: float = 1.0:
	set(value):
		dynamic_2d_upper_edge_softness = maxf(value, 0.05)
		emit_changed()

## Widens or narrows the gradual fade of distant 2D cloud sheets at the horizon.
@export_range(0.05, 3.0, 0.05) var dynamic_2d_horizon_softness: float = 1.0:
	set(value):
		dynamic_2d_horizon_softness = maxf(value, 0.05)
		emit_changed()

## Scales resolved coverage for shallow sky rays without changing the weather profile.
@export_range(0.0, 2.0, 0.01) var dynamic_2d_horizon_density: float = 1.0:
	set(value):
		dynamic_2d_horizon_density = maxf(value, 0.0)
		emit_changed()

## Scales resolved coverage for upward sky rays without changing the weather profile.
@export_range(0.0, 2.0, 0.01) var dynamic_2d_zenith_density: float = 1.0:
	set(value):
		dynamic_2d_zenith_density = maxf(value, 0.0)
		emit_changed()


@export_group("Static Dome")
## Applies these Static cloud settings in place of the active Sky Material values.
@export var override_static_shape: bool = false:
	set(value):
		override_static_shape = value
		emit_changed()

## Baked directional cloud dome. Empty uses the active Sky Material texture.
@export var static_cloud_dome_map: Texture2D = null:
	set(value):
		static_cloud_dome_map = value
		emit_changed()

## Starting horizontal rotation of the Static clouds.
@export_range(-180.0, 180.0, 0.1, "degrees") var static_cloud_yaw_degrees: float = 0.0:
	set(value):
		static_cloud_yaw_degrees = value
		emit_changed()

## Projected height used for Static cloud lighting and ground shadows.
@export_range(0.3, 8.0, 0.05, "suffix:km") var static_cloud_altitude_km: float = 1.25:
	set(value):
		static_cloud_altitude_km = maxf(value, 0.01)
		emit_changed()

## Angular size of the dome formations.
@export_range(0.2, 6.0, 0.05) var static_cloud_scale: float = 1.0:
	set(value):
		static_cloud_scale = maxf(value, 0.01)
		emit_changed()

## Overall opacity of the Static clouds.
@export_range(0.0, 1.0, 0.01) var static_cloud_opacity: float = 1.0:
	set(value):
		static_cloud_opacity = clampf(value, 0.0, 1.0)
		emit_changed()

## Optional grayscale texture that modulates dense Static cloud cover. The dome uses its built-in overcast shading when empty.
@export var static_overcast_texture: Texture2D = null:
	set(value):
		static_overcast_texture = value
		emit_changed()

## How strongly the overcast texture changes the Static cloud shading.
@export_range(0.0, 1.0, 0.01) var static_overcast_strength: float = 1.0:
	set(value):
		static_overcast_strength = clampf(value, 0.0, 1.0)
		emit_changed()


@export_group("Clear Wisps")
## Applies the clear-weather wisps settings below in place of the active Sky Material values.
@export var override_wisps: bool = false:
	set(value):
		override_wisps = value
		emit_changed()

## Volumetric or legacy rectangular wisp mask. A custom mask also applies to Dynamic 2D when the dome mask below is empty.
@export var clear_wisp_texture: Texture2D = null:
	set(value):
		clear_wisp_texture = value
		emit_changed()

## Centered stereographic wisp opacity for Dynamic 2D. Place the zenith at the center and the horizon on the disk rim.
@export var dynamic_2d_wisp_texture: Texture2D = null:
	set(value):
		dynamic_2d_wisp_texture = value
		emit_changed()

## Opacity of faint high wisps in clear weather.
@export_range(0.0, 0.5, 0.01) var clear_wisp_amount: float = 0.22:
	set(value):
		clear_wisp_amount = clampf(value, 0.0, 0.5)
		emit_changed()


@export_group("Cloud Lighting")
## Applies these baseline light and shadow colors in place of the active Sky Material values.
@export var override_cloud_tints: bool = false:
	set(value):
		override_cloud_tints = value
		emit_changed()

## Tint of direct illumination on cloud surfaces.
@export var cloud_light: Color = Color(0.93, 0.95, 0.98):
	set(value):
		cloud_light = value
		emit_changed()

## Base color of cloud shadow areas and the low-cost lighting cubemap.
@export var cloud_shadow: Color = Color(0.34, 0.40, 0.48):
	set(value):
		cloud_shadow = value
		emit_changed()

## Applies the three colors below as cloud ambient-light multipliers.
@export var override_cloud_fill: bool = false:
	set(value):
		override_cloud_fill = value
		emit_changed()

## Scattered fill tint on clouds while the sun is well above the horizon.
@export var cloud_fill_day: Color = Color.WHITE:
	set(value):
		cloud_fill_day = value
		emit_changed()

## Scattered fill tint on clouds at dawn and dusk.
@export var cloud_fill_twilight: Color = Color.WHITE:
	set(value):
		cloud_fill_twilight = value
		emit_changed()

## Scattered fill tint on clouds after twilight.
@export var cloud_fill_night: Color = Color.WHITE:
	set(value):
		cloud_fill_night = value
		emit_changed()


@export_group("Additional Volumetric Layers")

## Up to four enabled volumes for the visible Volumetric sky, in addition to the main weather layer.
@export var additional_layers: Array[DynamicSkyVolumetricCloudLayer] = []:
	set(value):
		for layer in additional_layers:
			if layer != null and layer.changed.is_connected(_layer_changed):
				layer.changed.disconnect(_layer_changed)
		additional_layers = value.duplicate()
		for layer in additional_layers:
			if layer != null and not layer.changed.is_connected(_layer_changed):
				layer.changed.connect(_layer_changed)
		emit_changed()


## Returns the cloud-only velocity before the rig applies its drift scale.
func get_motion_wind(weather_wind: Vector2) -> Vector2:
	if motion_source == MotionSource.MANUAL_HEADING:
		var heading := deg_to_rad(manual_heading_degrees)
		return Vector2(sin(heading), -cos(heading)) * manual_speed_mps * cloud_speed_scale
	return weather_wind * cloud_speed_scale


## Returns the authored starting position and optional reproducible randomized phase.
func startup_offsets(allow_random_seed: bool = true, run_seed: int = 0) -> Vector3:
	var offset := Vector3(starting_cloud_offset.x, starting_cloud_offset.y, 0.0)
	if allow_random_seed and randomize_starting_formation:
		var random := RandomNumberGenerator.new()
		random.seed = formation_seed if formation_seed != 0 else run_seed
		offset += Vector3(random.randf() * OFFSET_PERIOD, random.randf() * OFFSET_PERIOD, random.randf())
	return offset


## Combines wind travel and clock-driven advection. Dynamic 2D can retain continuous signed travel.
func cloud_offset_at(initial: Vector3, travel_offset: Vector2, clock_hours: float, wrap_offset: bool = true) -> Vector2:
	var offset := Vector2(initial.x, initial.y) + travel_offset - clock_drift_per_hour * clock_hours
	return offset.posmod(OFFSET_PERIOD) if wrap_offset else offset


## Resolves the current position through the looping three-dimensional formation texture.
func formation_phase_at(initial: Vector3, authored_phase: float, elapsed_seconds: float, clock_hours: float) -> float:
	return fposmod(
		authored_phase + formation_start_phase + initial.z
		+ formation_cycles_per_second * elapsed_seconds + formation_cycles_per_hour * clock_hours, 1.0
	)


## Resolves the native Static dome yaw with optional real-time and clock rotation.
func static_yaw_at(authored_yaw: float, elapsed_seconds: float, clock_hours: float) -> float:
	return authored_yaw + fposmod(
		static_rotation_degrees_per_second * elapsed_seconds + static_rotation_degrees_per_hour * clock_hours, 360.0
	)


## Returns the selected material overrides. The rig retains the material values for omitted keys.
func get_shader_parameters() -> Dictionary[StringName, Variant]:
	var values: Dictionary[StringName, Variant] = {}
	if override_volume_shape:
		values.merge({
			&"cloud_base_km": cloud_base_km,
			&"cloud_thickness_km": cloud_thickness_km,
			&"cloud_extinction": cloud_extinction,
			&"cloud_formation_texture_scale": cloud_formation_texture_scale,
			&"cloud_formation_z_shift": cloud_formation_z_shift,
			&"cloud_erosion_scale": cloud_erosion_scale,
			&"cloud_erosion_intensity": cloud_erosion_intensity,
			&"cloud_high_frequency_amount": cloud_high_frequency_amount,
			&"cloud_macro_variation": cloud_macro_variation,
			&"cloud_macro_scale": cloud_macro_scale,
			&"cloud_clear_base_variation": cloud_clear_base_variation,
			&"cloud_overcast_base_variation": cloud_overcast_base_variation,
		})
		if cloud_formation != null:
			values[&"cloud_formation"] = cloud_formation
		if cloud_profile != null:
			values[&"cloud_profile"] = cloud_profile
		if cloud_erosion_volume != null:
			values[&"cloud_erosion_volume"] = cloud_erosion_volume
	if override_2d_shape:
		values.merge({
			&"dynamic_2d_base_km": dynamic_2d_base_km,
			&"dynamic_2d_scale": dynamic_2d_scale,
			&"dynamic_2d_pattern_phase": dynamic_2d_pattern_phase,
			&"dynamic_2d_opacity": dynamic_2d_opacity,
			&"dynamic_2d_upper_separation_km": dynamic_2d_upper_separation_km,
			&"dynamic_2d_upper_opacity": dynamic_2d_upper_opacity,
			&"dynamic_2d_lower_edge_softness": dynamic_2d_lower_edge_softness,
			&"dynamic_2d_upper_edge_softness": dynamic_2d_upper_edge_softness,
			&"dynamic_2d_horizon_softness": dynamic_2d_horizon_softness,
			&"dynamic_2d_horizon_density": dynamic_2d_horizon_density,
			&"dynamic_2d_zenith_density": dynamic_2d_zenith_density,
		})
		if dynamic_2d_cloud_map != null:
			values[&"dynamic_2d_cloud_map"] = dynamic_2d_cloud_map
			values[&"dynamic_2d_density_gain"] = 1.0
			values[&"dynamic_2d_packed_density"] = false
	if override_static_shape:
		values.merge({
			&"static_cloud_yaw_degrees": static_cloud_yaw_degrees,
			&"static_cloud_altitude_km": static_cloud_altitude_km,
			&"static_cloud_scale": static_cloud_scale,
			&"static_cloud_opacity": static_cloud_opacity,
			&"static_overcast_strength": static_overcast_strength if static_overcast_texture != null else 0.0,
		})
		if static_cloud_dome_map != null:
			values[&"static_cloud_dome_map"] = static_cloud_dome_map
		if static_overcast_texture != null:
			values[&"static_overcast_texture"] = static_overcast_texture
	if override_wisps:
		values[&"clear_wisp_amount"] = clear_wisp_amount
		if clear_wisp_texture != null:
			values[&"clear_wisp_texture"] = clear_wisp_texture
		if dynamic_2d_wisp_texture != null or clear_wisp_texture != null:
			values[&"dynamic_2d_wisp_texture"] = dynamic_2d_wisp_texture
	if override_cloud_tints:
		values[&"cloud_light"] = cloud_light
		values[&"cloud_shadow"] = cloud_shadow
	if override_cloud_fill:
		values[&"cloud_fill_day"] = cloud_fill_day
		values[&"cloud_fill_twilight"] = cloud_fill_twilight
		values[&"cloud_fill_night"] = cloud_fill_night

	var shapes := PackedVector4Array()
	var styles := PackedVector4Array()
	for layer in additional_layers:
		if layer == null or not layer.enabled or layer.coverage <= 0.0 or layer.extinction_scale <= 0.0:
			continue
		shapes.append(Vector4(layer.base_km, layer.thickness_km, layer.formation_scale, layer.extinction_scale))
		styles.append(Vector4(
			layer.formation_phase_offset, -1.0 if layer.inherit_weather_coverage else layer.coverage,
			layer.coverage, 0.0
		))
		if shapes.size() >= MAX_EXTRA_LAYERS:
			break
	values[&"extra_cloud_layer_count"] = shapes.size()
	shapes.resize(MAX_EXTRA_LAYERS)
	styles.resize(MAX_EXTRA_LAYERS)
	values[&"extra_cloud_layer_shapes"] = shapes
	values[&"extra_cloud_layer_styles"] = styles
	return values


func _layer_changed() -> void:
	emit_changed()
