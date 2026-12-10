@tool
class_name DynamicSkyPlanet
extends Resource
## A textured celestial disk and optional directional light placed in the terrestrial or Space sky.

const MAX_VISIBLE_PLANETS := 4
const MAX_LIGHT_SOURCES := 4
const TEXTURE_UNIFORMS: Array[StringName] = [
	&"additional_planet_texture_0", &"additional_planet_texture_1",
	&"additional_planet_texture_2", &"additional_planet_texture_3",
]

enum Placement {
	## Uses this planet's manual azimuth and elevation.
	MANUAL,
	## Places this planet at an angular offset from its selected target.
	RELATIVE,
}

## Chooses what this planet follows in Relative placement.
enum RelativeTarget {
	## Uses another authored planet with the ID in Relative To.
	PLANET,
	## Uses the Sun's current direction.
	SUN,
	## Uses the Moon's current direction.
	MOON,
}

## Draws the textured disk. Hidden planets can still cast light and serve as placement references.
@export var enabled: bool = true:
	set(value):
		enabled = value
		notify_property_list_changed()
		emit_changed()

## Optional unique identifier. Enter this name on another planet to use this planet as its anchor.
@export var planet_id: StringName:
	set(value):
		planet_id = value
		emit_changed()

## Places this planet manually or relative to the selected Sun, Moon, or planet.
@export var placement: Placement = Placement.MANUAL:
	set(value):
		placement = value
		notify_property_list_changed()
		emit_changed()

## Clockwise azimuth from world north (-Z), used for Manual placement and as a fallback.
@export_range(0.0, 360.0, 0.1, "degrees") var azimuth_degrees: float = 25.0:
	set(value):
		azimuth_degrees = fposmod(value, 360.0)
		emit_changed()

## Angle above the horizon, used for Manual placement and as a fallback.
@export_range(-90.0, 90.0, 0.1, "degrees") var elevation_degrees: float = 22.0:
	set(value):
		elevation_degrees = clampf(value, -90.0, 90.0)
		emit_changed()

## Follows the Sun, the Moon, or the authored planet named in Relative To.
@export var relative_target: RelativeTarget = RelativeTarget.PLANET:
	set(value):
		relative_target = value
		notify_property_list_changed()
		emit_changed()

## Identifier of the authored planet. Only used when Relative Target is Planet.
@export var relative_to: StringName:
	set(value):
		relative_to = value
		emit_changed()

## Clockwise azimuth offset from the anchor planet.
@export_range(-180.0, 180.0, 0.1, "degrees") var azimuth_offset_degrees: float = 15.0:
	set(value):
		azimuth_offset_degrees = value
		emit_changed()

## Elevation offset from the anchor planet. The resulting angle stops at the poles.
@export_range(-180.0, 180.0, 0.1, "degrees") var elevation_offset_degrees: float = 0.0:
	set(value):
		elevation_offset_degrees = value
		emit_changed()

@export_group("Appearance")
## Square color image for the planet's disk. Transparent pixels reveal the sky behind it.
## Leave this empty to render a solid disk in the Color below.
@export var texture: Texture2D:
	set(value):
		texture = value
		notify_property_list_changed()
		emit_changed()

## Apparent radius of the disk in the sky in degrees. Zero hides the disk.
@export_range(0.0, 24.0, 0.1, "degrees") var radius_degrees: float = 4.0:
	set(value):
		radius_degrees = clampf(value, 0.0, 24.0)
		emit_changed()

## Colors a solid disk or tints the assigned texture. White preserves the image's colors.
@export_color_no_alpha var color: Color = Color.WHITE:
	set(value):
		color = value
		emit_changed()

## Counterclockwise rotation of the image around the center of the disk, in degrees.
@export_range(-180.0, 180.0, 0.1, "degrees") var texture_rotation_degrees: float = 0.0:
	set(value):
		texture_rotation_degrees = wrapf(value, -180.0, 180.0)
		emit_changed()

## Soft transition around the disk edge, as a fraction of the planet's angular radius.
@export_range(0.0, 0.75, 0.01) var disk_softness: float = 0.04:
	set(value):
		disk_softness = clampf(value, 0.0, 0.75)
		emit_changed()

## Brightness of the visible colored halo. Zero draws only the disk.
@export_range(0.0, 2.0, 0.01, "or_greater") var glow_strength: float = 0.0:
	set(value):
		glow_strength = maxf(value, 0.0)
		notify_property_list_changed()
		emit_changed()

## Multiplies the halo color separately from the visible disk and the directional light.
@export_color_no_alpha var glow_color: Color = Color.WHITE:
	set(value):
		glow_color = value
		emit_changed()

## Multiplies the angular size of the halo without changing the disk.
@export_range(0.1, 8.0, 0.01) var glow_scale: float = 1.0:
	set(value):
		glow_scale = clampf(value, 0.1, 8.0)
		emit_changed()


@export_group("Lighting")
## Adds a directional light from this planet's position, even when its disk is hidden.
@export var light_enabled: bool = false:
	set(value):
		light_enabled = value
		notify_property_list_changed()
		emit_changed()

## Color of the light cast on the scene and scattered by clouds and fog.
@export_color_no_alpha var light_color: Color = Color.WHITE:
	set(value):
		light_color = value
		emit_changed()

## Energy of the directional light before atmospheric attenuation.
@export_range(0.0, 4.0, 0.01, "or_greater") var light_energy: float = 0.15:
	set(value):
		light_energy = maxf(value, 0.0) if is_finite(value) else 0.0
		emit_changed()

## Enables shadows cast by this light.
@export var light_shadows_enabled: bool = false:
	set(value):
		light_shadows_enabled = value
		emit_changed()

## Multiplies the light scattered by clouds and fog. Set to zero for scene lighting only.
@export_range(0.0, 4.0, 0.01, "or_greater") var weather_lighting: float = 1.0:
	set(value):
		weather_lighting = maxf(value, 0.0) if is_finite(value) else 0.0
		emit_changed()


func _validate_property(property: Dictionary) -> void:
	if placement == Placement.MANUAL and property.name in [
		&"relative_target", &"relative_to", &"azimuth_offset_degrees", &"elevation_offset_degrees",
	]:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if property.name == &"relative_to" and relative_target != RelativeTarget.PLANET:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if not enabled and property.name in [
		&"texture", &"radius_degrees", &"color", &"texture_rotation_degrees",
		&"disk_softness", &"glow_strength", &"glow_color", &"glow_scale",
	]:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if texture == null and property.name == &"texture_rotation_degrees":
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if glow_strength <= 0.0 and property.name in [&"glow_color", &"glow_scale"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if not light_enabled and property.name in [
		&"light_color", &"light_energy", &"light_shadows_enabled", &"weather_lighting",
	]:
		property.usage &= ~PROPERTY_USAGE_EDITOR


## Resolves the visible disks and independent lights at their authored sky positions.
static func resolve(planets: Array[DynamicSkyPlanet], sun_direction: Vector3, moon_direction: Vector3) -> Dictionary:
	var warnings := PackedStringArray()
	var anchors: Dictionary[StringName, DynamicSkyPlanet] = {}
	for planet in planets:
		if planet == null or planet.planet_id == &"":
			continue
		if anchors.has(planet.planet_id):
			if anchors[planet.planet_id] != null:
				warnings.append("Additional Planets has more than one planet with ID '%s'." % planet.planet_id)
			anchors[planet.planet_id] = null
		else:
			anchors[planet.planet_id] = planet

	var visible_count := 0
	var light_count := 0
	var visible: Array[Dictionary] = []
	var lights: Array[Dictionary] = []
	var sun_angles := _bearing(sun_direction)
	var moon_angles := _bearing(moon_direction)
	for index in planets.size():
		var planet := planets[index]
		if planet == null:
			continue
		var draw_disk := planet.enabled and planet.radius_degrees > 0.0
		var cast_light := planet.light_enabled and planet.light_energy > 0.0
		visible_count += int(draw_disk)
		light_count += int(cast_light)
		draw_disk = draw_disk and visible_count <= MAX_VISIBLE_PLANETS
		cast_light = cast_light and light_count <= MAX_LIGHT_SOURCES
		if not draw_disk and not cast_light:
			continue
		var label := "Planet %d" % (index + 1) if planet.planet_id == &"" else String(planet.planet_id)
		var angles := _resolve_angles(planet, anchors, sun_angles, moon_angles, warnings, label)
		if draw_disk:
			visible.append({&"planet": planet, &"angles": angles, &"order": index})
		if cast_light:
			lights.append({&"planet": planet, &"direction": _direction(angles)})
	if visible_count > MAX_VISIBLE_PLANETS:
		warnings.append("Additional Planets draws the first %d visible entries." % MAX_VISIBLE_PLANETS)
	if light_count > MAX_LIGHT_SOURCES:
		warnings.append("Additional Planets casts light from the first %d entries with lighting enabled." % MAX_LIGHT_SOURCES)
	if visible.is_empty():
		return {&"parameters": {}, &"warnings": warnings, &"lights": lights}
	visible.sort_custom(_planets_back_to_front)

	var shapes := PackedVector4Array()
	var appearances := PackedVector4Array()
	var optics := PackedVector4Array()
	var glow_colors := PackedVector4Array()
	var parameters := {&"additional_planet_count": visible.size()}
	for index in visible.size():
		var entry := visible[index]
		var planet: DynamicSkyPlanet = entry.planet
		var direction := _direction(entry.angles)
		var tint := planet.color.srgb_to_linear()
		var glow := planet.glow_color.srgb_to_linear()
		shapes.append(Vector4(direction.x, direction.y, direction.z, planet.radius_degrees))
		appearances.append(Vector4(tint.r, tint.g, tint.b, deg_to_rad(planet.texture_rotation_degrees)))
		optics.append(Vector4(planet.disk_softness, planet.glow_strength, planet.glow_scale, 0.0))
		glow_colors.append(Vector4(glow.r, glow.g, glow.b, 0.0))
		parameters[TEXTURE_UNIFORMS[index]] = planet.texture
	shapes.resize(MAX_VISIBLE_PLANETS)
	appearances.resize(MAX_VISIBLE_PLANETS)
	optics.resize(MAX_VISIBLE_PLANETS)
	glow_colors.resize(MAX_VISIBLE_PLANETS)
	parameters[&"additional_planet_shapes"] = shapes
	parameters[&"additional_planet_appearances"] = appearances
	parameters[&"additional_planet_optics"] = optics
	parameters[&"additional_planet_glow_colors"] = glow_colors
	return {&"parameters": parameters, &"warnings": warnings, &"lights": lights}


static func _resolve_angles(
	planet: DynamicSkyPlanet, anchors: Dictionary[StringName, DynamicSkyPlanet],
	sun_angles: Vector2, moon_angles: Vector2, warnings: PackedStringArray, label: String,
) -> Vector2:
	var fallback := Vector2(planet.azimuth_degrees, planet.elevation_degrees)
	var current := planet
	var chain: Array[DynamicSkyPlanet] = []
	while current.placement == Placement.RELATIVE and current.relative_target == RelativeTarget.PLANET:
		if chain.has(current):
			warnings.append("%s has a loop in its Relative planet placement. Using its manual angles." % label)
			return fallback
		chain.append(current)
		var anchor: DynamicSkyPlanet = anchors.get(current.relative_to)
		if anchor == null:
			warnings.append("%s needs a unique Relative To planet ID. Using its manual angles." % label)
			return fallback
		current = anchor

	var angles := Vector2(current.azimuth_degrees, current.elevation_degrees)
	if current.placement == Placement.RELATIVE:
		angles = sun_angles if current.relative_target == RelativeTarget.SUN else moon_angles
		chain.append(current)
	for index in range(chain.size() - 1, -1, -1):
		var relative := chain[index]
		angles.x = fposmod(angles.x + relative.azimuth_offset_degrees, 360.0)
		angles.y = clampf(angles.y + relative.elevation_offset_degrees, -90.0, 90.0)
	return angles


static func _bearing(direction: Vector3) -> Vector2:
	var horizontal := Vector2(direction.x, direction.z)
	var azimuth := 0.0 if horizontal.is_zero_approx() else rad_to_deg(atan2(direction.x, -direction.z))
	return Vector2(fposmod(azimuth, 360.0), rad_to_deg(atan2(direction.y, horizontal.length())))


static func _direction(angles: Vector2) -> Vector3:
	var azimuth := deg_to_rad(angles.x)
	var elevation := deg_to_rad(angles.y)
	var horizontal := cos(elevation)
	return Vector3(sin(azimuth) * horizontal, sin(elevation), -cos(azimuth) * horizontal)


static func _planets_back_to_front(first: Dictionary, second: Dictionary) -> bool:
	var first_radius: float = first.planet.radius_degrees
	var second_radius: float = second.planet.radius_degrees
	return first.order < second.order if first_radius == second_radius else first_radius < second_radius
