@tool
class_name DynamicSkyCelestialSettings
extends Resource
## Authors Sun and Moon directions, visible disks, and independent directional lights.

## Chooses the direction used before the Moon path adjustments.
enum MoonPath {
	## Uses the Moon direction sampled by the rig's clock or astronomy model.
	CLOCK,
	## Starts opposite the resolved Sun direction.
	OPPOSITE_SUN,
	## Starts at the resolved Sun direction.
	ALIGNED_WITH_SUN,
	## Uses an authored world-space direction.
	MANUAL,
}

const DEFAULT_MOON_TEXTURE: Texture2D = preload("res://addons/dynamic_sky/rendering/moon_albedo.png")
# The image leaves a transparent border around the disk. The shader supplies the limb.
const DEFAULT_MOON_TEXTURE_REGION := Vector3(0.498, 0.495, 0.950)

@export_group("Sun Path")
## Uses Manual Sun Direction as the starting point for the Sun path adjustments.
@export var use_manual_sun_direction: bool = false:
	set(value):
		use_manual_sun_direction = value
		notify_property_list_changed()
		emit_changed()

## World-space direction toward the Sun. A zero vector falls back to the clock.
@export var manual_sun_direction: Vector3 = Vector3(0.0, 0.7071068, -0.7071068):
	set(value):
		manual_sun_direction = value
		emit_changed()

## Rotates the Sun path around world up, in degrees.
@export_range(-180.0, 180.0, 0.1, "degrees") var sun_path_yaw: float = 0.0:
	set(value):
		sun_path_yaw = value
		emit_changed()

## Tilts the Sun path around world X before yaw, in degrees.
@export_range(-180.0, 180.0, 0.1, "degrees") var sun_path_pitch: float = 0.0:
	set(value):
		sun_path_pitch = value
		emit_changed()

## Raises or lowers the Sun along its current bearing, in degrees of elevation.
@export_range(-90.0, 90.0, 0.1, "degrees") var sun_vertical_offset: float = 0.0:
	set(value):
		sun_vertical_offset = value
		emit_changed()

@export_group("Sun Appearance")
## Shows the visible Sun disk. The surrounding atmospheric halo has its own rendering path.
@export var sun_disk_enabled: bool = true:
	set(value):
		sun_disk_enabled = value
		emit_changed()

## Allows the Sun directional light to illuminate scene geometry.
@export var sun_light_enabled: bool = true:
	set(value):
		sun_light_enabled = value
		emit_changed()

## Angular radius of the visible Sun in degrees. Zero uses the radius authored on the sky material.
@export_range(0.0, 12.0, 0.01, "degrees") var sun_disk_radius: float = 0.0:
	set(value):
		sun_disk_radius = maxf(value, 0.0)
		emit_changed()

## Soft transition on either side of the Sun's radius, as a fraction of that radius.
@export_range(0.0, 0.75, 0.01) var sun_disk_softness: float = 0.23:
	set(value):
		sun_disk_softness = clampf(value, 0.0, 0.75)
		emit_changed()

## Multiplies the Sun's visible halo. Zero hides the halo, and one uses its stock brightness.
@export_range(0.0, 4.0, 0.01, "or_greater") var sun_glow_strength: float = 0.0:
	set(value):
		sun_glow_strength = maxf(value, 0.0)
		emit_changed()

## Multiplies the angular size of the Sun's visible halo without changing the disk or scene light.
@export_range(0.1, 8.0, 0.01) var sun_glow_scale: float = 1.0:
	set(value):
		sun_glow_scale = clampf(value, 0.1, 8.0)
		emit_changed()

## Multiplies the displayed Sun disk color after atmospheric filtering.
@export_color_no_alpha var sun_disk_tint: Color = Color.WHITE:
	set(value):
		sun_disk_tint = value
		emit_changed()

## Optional Sun disk color gradient with the Sun overhead at 0 and on the horizon at 1.
@export var sun_disk_color_curve: Gradient:
	set(value):
		if sun_disk_color_curve == value:
			return
		if sun_disk_color_curve != null:
			sun_disk_color_curve.changed.disconnect(_sun_disk_curve_changed)
		sun_disk_color_curve = value
		if sun_disk_color_curve != null:
			sun_disk_color_curve.changed.connect(_sun_disk_curve_changed)
		emit_changed()

## Brightness multiplier for the visible Sun disk. One uses its stock radiance.
@export_range(0.0, 8.0, 0.01, "or_greater") var sun_disk_intensity: float = 1.0:
	set(value):
		sun_disk_intensity = maxf(value, 0.0)
		emit_changed()

@export_group("Moon Path")
## Starting direction model for the Moon.
@export var moon_path: MoonPath = MoonPath.CLOCK:
	set(value):
		moon_path = value
		notify_property_list_changed()
		emit_changed()

## World-space direction toward the Moon in Manual mode. A zero vector falls back to the clock.
@export var manual_moon_direction: Vector3 = Vector3(0.0, 0.7071068, 0.7071068):
	set(value):
		manual_moon_direction = value
		emit_changed()

## Advances the Moon along its orbit around the local celestial pole, in degrees.
@export_range(-180.0, 180.0, 0.1, "degrees") var moon_orbit_offset: float = 0.0:
	set(value):
		moon_orbit_offset = value
		emit_changed()

## Rotates the Moon path around world up, in degrees.
@export_range(-180.0, 180.0, 0.1, "degrees") var moon_path_yaw: float = 0.0:
	set(value):
		moon_path_yaw = value
		emit_changed()

## Tilts the Moon path around world X before yaw, in degrees.
@export_range(-180.0, 180.0, 0.1, "degrees") var moon_path_pitch: float = 0.0:
	set(value):
		moon_path_pitch = value
		emit_changed()

## Raises or lowers the Moon along its current bearing, in degrees of elevation.
@export_range(-90.0, 90.0, 0.1, "degrees") var moon_vertical_offset: float = 0.0:
	set(value):
		moon_vertical_offset = value
		emit_changed()

## Vertical offset in direction-vector space for the simple clock orbit.
@export_storage var moon_clock_vertical_bias: float = 0.0

@export_group("Moon Appearance")
## Shows the visible Moon disk independently of the Moon directional light.
@export var moon_disk_enabled: bool = true:
	set(value):
		moon_disk_enabled = value
		emit_changed()

## Allows the Moon to illuminate the scene and scatter light through the atmosphere and clouds.
@export var moon_light_enabled: bool = true:
	set(value):
		moon_light_enabled = value
		emit_changed()

## Angular radius of the visible Moon in degrees. Zero uses the radius authored on the sky material.
@export_range(0.0, 12.0, 0.01, "degrees") var moon_disk_radius: float = 0.0:
	set(value):
		moon_disk_radius = maxf(value, 0.0)
		emit_changed()

## Soft transition on either side of the lunar limb, as a fraction of the Moon's radius.
@export_range(0.0, 0.75, 0.01) var moon_disk_softness: float = 0.04:
	set(value):
		moon_disk_softness = clampf(value, 0.0, 0.75)
		emit_changed()

## Uses Manual Moon Phase in place of the phase from the clock or astronomy model.
@export var use_manual_moon_phase: bool = false:
	set(value):
		use_manual_moon_phase = value
		notify_property_list_changed()
		emit_changed()

## Lunar phase. Zero and one are new moon, and 0.5 is full moon.
@export_range(0.0, 1.0, 0.01) var manual_moon_phase: float = 0.5:
	set(value):
		manual_moon_phase = clampf(value, 0.0, 1.0)
		emit_changed()

## Applies the lunar phase to the visible disk and directional moonlight. Disabling it uses full-moon brightness.
@export var render_moon_phases: bool = true:
	set(value):
		render_moon_phases = value
		emit_changed()

## Sharpens the visible boundary between lit and unlit lunar terrain. Higher values make a crisper edge.
@export_range(0.1, 8.0, 0.01) var moon_phase_contrast: float = 1.6:
	set(value):
		moon_phase_contrast = clampf(value, 0.1, 8.0)
		emit_changed()

## Tilts the phase boundary on the Moon disk in degrees. The surface texture has its own rotation.
@export_range(-180.0, 180.0, 0.1, "degrees") var moon_phase_rotation: float = 17.0:
	set(value):
		moon_phase_rotation = value
		emit_changed()

## Visible earthshine on the unlit lunar terrain, as a fraction of full brightness.
@export_range(0.0, 1.0, 0.001) var moon_dark_side_brightness: float = 0.005:
	set(value):
		moon_dark_side_brightness = clampf(value, 0.0, 1.0)
		emit_changed()

## Fraction of full directional moonlight retained at new moon.
@export_range(0.0, 1.0, 0.001) var new_moon_light_brightness: float = 0.015:
	set(value):
		new_moon_light_brightness = clampf(value, 0.0, 1.0)
		emit_changed()

## Controls how rapidly directional moonlight falls off with phase. One follows the visible illuminated area.
@export_range(0.1, 8.0, 0.01) var moon_light_phase_power: float = 2.6:
	set(value):
		moon_light_phase_power = clampf(value, 0.1, 8.0)
		emit_changed()

## Lunar surface color and alpha mask. The default is an original Moon image. Empty uses the procedural surface.
@export var moon_texture: Texture2D = DEFAULT_MOON_TEXTURE:
	set(value):
		moon_texture = value
		emit_changed()

## Rotates the visible lunar surface in degrees without rotating the phase terminator.
@export_range(-180.0, 180.0, 0.1, "degrees") var moon_texture_rotation: float = 0.0:
	set(value):
		moon_texture_rotation = value
		emit_changed()

## Multiplies the displayed Moon disk and glow after atmospheric filtering.
@export_color_no_alpha var moon_disk_tint: Color = Color.WHITE:
	set(value):
		moon_disk_tint = value
		emit_changed()

## Brightness multiplier for the visible Moon during daylight.
@export_range(0.0, 8.0, 0.01, "or_greater") var moon_day_intensity: float = 1.0:
	set(value):
		moon_day_intensity = maxf(value, 0.0)
		emit_changed()

## Brightness multiplier for the visible Moon at night and in Space mode.
@export_range(0.0, 8.0, 0.01, "or_greater") var moon_night_intensity: float = 1.0:
	set(value):
		moon_night_intensity = maxf(value, 0.0)
		emit_changed()

## Strength of the visible lunar halo, scaled by the Moon's day or night intensity and illuminated phase.
@export_range(0.0, 1.0, 0.001, "or_greater") var moon_glow_strength: float = 0.009:
	set(value):
		moon_glow_strength = maxf(value, 0.0)
		emit_changed()

## Multiplies the angular size of the visible glow without affecting the Moon disk or its light.
@export_range(0.1, 8.0, 0.01) var moon_glow_scale: float = 1.0:
	set(value):
		moon_glow_scale = clampf(value, 0.1, 8.0)
		emit_changed()

@export_group("Stars")
## Brightness multiplier for the stars. A negative value uses the active Sky Material's setting.
@export_range(-1.0, 4.0, 0.05, "or_greater") var star_brightness_override: float = -1.0:
	set(value):
		star_brightness_override = maxf(value, -1.0)
		emit_changed()

## Multiplies the color of the procedural stars or the assigned star texture.
@export_color_no_alpha var star_tint: Color = Color.WHITE:
	set(value):
		star_tint = value
		emit_changed()

## Angular size multiplier for individual procedural stars. A value of 1 uses the default size.
@export_range(0.1, 2.0, 0.01) var star_size: float = 1.0:
	set(value):
		star_size = clampf(value, 0.1, 2.0)
		emit_changed()

## Number of procedural stars relative to the default field. Zero hides them.
@export_range(0.0, 6.0, 0.05) var star_density: float = 1.0:
	set(value):
		star_density = clampf(value, 0.0, 6.0)
		emit_changed()

## The bundled atlas uses two hemisphere maps. Assign a custom 2:1 equirectangular image, or clear this to use procedural stars.
@export var star_texture: Texture2D:
	set(value):
		star_texture = value
		notify_property_list_changed()
		emit_changed()

## Longitude repeats for a custom equirectangular star image. One spans the full sky.
@export_range(1, 8, 1) var star_texture_tiling: int = 1:
	set(value):
		star_texture_tiling = clampi(value, 1, 8)
		emit_changed()


## Returns the Sun direction used by the sky, directional light, and horizon events.
func resolve_sun_direction(base_sun: Vector3) -> Vector3:
	var direction := base_sun
	if use_manual_sun_direction:
		direction = _manual_direction(manual_sun_direction, direction)
	return _adjust_path(direction, sun_path_yaw, sun_path_pitch, sun_vertical_offset)


## Returns the Moon direction using the selected alignment and local celestial pole.
func resolve_moon_direction(
	base_moon: Vector3, sun_direction: Vector3, latitude: float, north_rotation: float, simple_orbit: bool = true,
) -> Vector3:
	var direction := base_moon
	match moon_path:
		MoonPath.OPPOSITE_SUN:
			direction = -sun_direction
		MoonPath.ALIGNED_WITH_SUN:
			direction = sun_direction
		MoonPath.MANUAL:
			direction = _manual_direction(manual_moon_direction, direction)
	if not is_zero_approx(moon_orbit_offset):
		var latitude_radians := deg_to_rad(latitude)
		var pole := Vector3(0.0, sin(latitude_radians), -cos(latitude_radians))
		pole = pole.rotated(Vector3.UP, deg_to_rad(north_rotation))
		direction = direction.rotated(pole.normalized(), deg_to_rad(-moon_orbit_offset))
	direction = _adjust_path(direction, moon_path_yaw, moon_path_pitch, moon_vertical_offset)
	if simple_orbit and moon_path == MoonPath.CLOCK and not is_zero_approx(moon_clock_vertical_bias):
		direction = (direction + Vector3.UP * moon_clock_vertical_bias).normalized()
	return direction


## Returns the selected phase without affecting the Sun or Moon paths.
func resolve_moon_phase(base_phase: float) -> float:
	return manual_moon_phase if use_manual_moon_phase else base_phase


## Maps the illuminated fraction to directional moonlight energy.
func get_moon_light_fraction(illuminated_fraction: float) -> float:
	if not render_moon_phases:
		return 1.0
	return lerpf(new_moon_light_brightness, 1.0, pow(clampf(illuminated_fraction, 0.0, 1.0), moon_light_phase_power))


## Returns the authored controls for the sky shader's Sun and Moon disks.
func get_shader_parameters(sun_direction: Vector3) -> Dictionary[StringName, Variant]:
	var curve_color := Color.WHITE
	if sun_disk_color_curve != null:
		var zenith_fraction := acos(clampf(sun_direction.y, 0.0, 1.0)) / (0.5 * PI)
		curve_color = sun_disk_color_curve.sample(zenith_fraction)
	var parameters: Dictionary[StringName, Variant] = {
		&"celestial_sun_disk_enabled": sun_disk_enabled,
		&"celestial_sun_radius_override": sun_disk_radius,
		&"celestial_sun_disk_softness": sun_disk_softness,
		&"celestial_sun_glow_strength": sun_glow_strength,
		&"celestial_sun_glow_scale": sun_glow_scale,
		&"celestial_sun_disk_tint": sun_disk_tint,
		&"celestial_sun_disk_curve_color": curve_color,
		&"celestial_sun_disk_intensity": sun_disk_intensity,
		&"celestial_moon_disk_enabled": moon_disk_enabled,
		&"celestial_moon_light_enabled": moon_light_enabled,
		&"celestial_moon_radius_override": moon_disk_radius,
		&"celestial_moon_disk_softness": moon_disk_softness,
		&"celestial_render_moon_phases": render_moon_phases,
		&"celestial_moon_phase_contrast": moon_phase_contrast,
		&"celestial_moon_phase_rotation": deg_to_rad(moon_phase_rotation),
		&"celestial_moon_dark_side_brightness": moon_dark_side_brightness,
		&"celestial_has_moon_texture": moon_texture != null,
		&"celestial_moon_texture": moon_texture,
		&"celestial_moon_texture_region": DEFAULT_MOON_TEXTURE_REGION if moon_texture == DEFAULT_MOON_TEXTURE else Vector3(0.5, 0.5, 1.0),
		&"celestial_moon_texture_rotation": deg_to_rad(moon_texture_rotation),
		&"celestial_moon_disk_tint": moon_disk_tint,
		&"celestial_moon_day_intensity": moon_day_intensity,
		&"celestial_moon_night_intensity": moon_night_intensity,
		&"celestial_moon_glow_strength": moon_glow_strength,
		&"celestial_moon_glow_scale": moon_glow_scale,
		&"star_size": star_size,
		&"star_density": star_density,
		&"star_has_texture": star_texture != null,
		&"star_texture": star_texture,
		&"star_texture_uses_hemispheres": _uses_star_hemispheres(),
		&"star_texture_tiling": star_texture_tiling,
		&"star_tint": star_tint,
	}
	if star_brightness_override >= 0.0:
		parameters[&"star_brightness"] = star_brightness_override
	return parameters


func _sun_disk_curve_changed() -> void:
	emit_changed()


func _uses_star_hemispheres() -> bool:
	return (
		star_texture != null
		and star_texture.get_meta(&"dynamic_sky_star_projection", &"") == &"hemispheres_equal_area"
	)


func _validate_property(property: Dictionary) -> void:
	match property.name:
		&"manual_sun_direction":
			if not use_manual_sun_direction:
				property.usage &= ~PROPERTY_USAGE_EDITOR
		&"manual_moon_direction":
			if moon_path != MoonPath.MANUAL:
				property.usage &= ~PROPERTY_USAGE_EDITOR
		&"manual_moon_phase":
			if not use_manual_moon_phase:
				property.usage &= ~PROPERTY_USAGE_EDITOR
		&"star_size", &"star_density":
			if star_texture != null:
				property.usage &= ~PROPERTY_USAGE_EDITOR
		&"star_texture_tiling":
			if star_texture == null or _uses_star_hemispheres():
				property.usage &= ~PROPERTY_USAGE_EDITOR



static func _manual_direction(direction: Vector3, fallback: Vector3) -> Vector3:
	return direction.normalized() if direction.is_finite() and not direction.is_zero_approx() else fallback


static func _adjust_path(direction: Vector3, yaw: float, pitch: float, vertical_offset: float) -> Vector3:
	if not is_zero_approx(pitch):
		direction = direction.rotated(Vector3.RIGHT, deg_to_rad(pitch))
	if not is_zero_approx(yaw):
		direction = direction.rotated(Vector3.UP, deg_to_rad(yaw))
	if is_zero_approx(vertical_offset):
		return direction
	var elevation := asin(clampf(direction.y, -1.0, 1.0))
	elevation = clampf(elevation + deg_to_rad(vertical_offset), -0.5 * PI, 0.5 * PI)
	var bearing := Vector3(direction.x, 0.0, direction.z).normalized()
	if bearing.is_zero_approx():
		bearing = Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(yaw))
	return bearing * cos(elevation) + Vector3.UP * sin(elevation)
