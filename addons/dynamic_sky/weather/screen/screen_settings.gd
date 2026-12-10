@tool
class_name DynamicSkyScreenSettings
extends Resource
## Authored lens response to local weather and temperature.

## Enables the screen weather component that uses this resource.
@export var enabled: bool = true:
	set(value):
		if enabled == value:
			return
		enabled = value
		emit_changed()

@export_group("Droplets")
## Accumulates refractive water beads when the lens is exposed to rain.
@export var droplets_enabled: bool = true:
	set(value):
		if droplets_enabled == value:
			return
		droplets_enabled = value
		emit_changed()
## Maximum lens wetness during sustained exposed rain, from zero to one.
@export_range(0.0, 1.0, 0.01) var maximum_wetness: float = 0.76:
	set(value):
		if maximum_wetness == value:
			return
		maximum_wetness = value
		emit_changed()
## Seconds of full rain required to reach the maximum wetness.
@export_range(0.1, 120.0, 0.1, "suffix:s") var wetting_seconds: float = 3.8:
	set(value):
		if wetting_seconds == value:
			return
		wetting_seconds = value
		emit_changed()
## Seconds for a fully wet lens to dry in temperate clear conditions.
@export_range(0.1, 300.0, 0.1, "suffix:s") var drying_seconds: float = 17.0:
	set(value):
		if drying_seconds == value:
			return
		drying_seconds = value
		emit_changed()
## Size of water beads relative to the reference lens. Larger beads are fewer.
@export_range(0.25, 3.0, 0.05) var droplet_scale: float = 1.0:
	set(value):
		if droplet_scale == value:
			return
		droplet_scale = value
		emit_changed()
## Peak droplet refraction measured in equivalent pixels at a 1080-pixel viewport height.
@export_range(0.0, 30.0, 0.1) var droplet_refraction_pixels: float = 9.0:
	set(value):
		if droplet_refraction_pixels == value:
			return
		droplet_refraction_pixels = value
		emit_changed()

@export_group("Frost")
## Builds frost around the edges of the camera in snowy weather.
@export var frost_enabled: bool = false:
	set(value):
		if frost_enabled == value:
			return
		frost_enabled = value
		notify_property_list_changed()
		emit_changed()
## Strength of the lens frost requested by full airborne snow.
@export_range(0.0, 2.0, 0.01, "or_greater") var frost_from_snow: float = 1.0:
	set(value):
		frost_from_snow = value
		emit_changed()
## Additional frost requested independently of snowfall.
@export_range(0.0, 1.0, 0.01) var frost_manual: float = 0.0:
	set(value):
		frost_manual = value
		emit_changed()
## Scales the accumulated frost intensity for animation or art direction.
@export_range(0.0, 2.0, 0.01, "or_greater") var frost_intensity: float = 1.0:
	set(value):
		frost_intensity = value
		emit_changed()
## Fraction of outdoor frost under full shelter. Partial shelter blends toward this value.
@export_range(0.0, 1.0, 0.01) var frost_interior_multiplier: float = 0.0:
	set(value):
		frost_interior_multiplier = value
		emit_changed()
## Seconds to build full frost under full exposure and snowfall.
@export_range(0.1, 600.0, 0.1, "suffix:s") var freezing_seconds: float = 8.0:
	set(value):
		if freezing_seconds == value:
			return
		freezing_seconds = value
		emit_changed()
## Seconds to clear full frost when its weather and manual inputs reach zero.
@export_range(0.1, 600.0, 0.1, "suffix:s") var thawing_seconds: float = 12.0:
	set(value):
		if thawing_seconds == value:
			return
		thawing_seconds = value
		emit_changed()
## Opacity of the ice tint over the refracted scene.
@export_range(0.0, 1.0, 0.005) var frost_opacity: float = 0.175:
	set(value):
		if frost_opacity == value:
			return
		frost_opacity = value
		emit_changed()
## Pattern tiling at a 4096-pixel reference width. Higher values make the fragments smaller.
@export_range(0.25, 12.0, 0.05) var frost_scale: float = 3.0:
	set(value):
		if frost_scale == value:
			return
		frost_scale = value
		emit_changed()
## Maximum frost distortion in equivalent pixels at a 1080-pixel viewport height.
@export_range(0.0, 40.0, 0.1) var frost_refraction_pixels: float = 12.0:
	set(value):
		if frost_refraction_pixels == value:
			return
		frost_refraction_pixels = value
		emit_changed()
## How much of the refracted scene is visible through the frost.
@export_range(0.0, 1.0, 0.01) var frost_distortion_alpha: float = 0.85:
	set(value):
		frost_distortion_alpha = value
		emit_changed()
## Frost tint in display sRGB. Opacity is controlled separately.
@export_color_no_alpha var frost_tint: Color = Color(0.751819, 0.779023, 0.794025):
	set(value):
		if frost_tint == value:
			return
		frost_tint = value
		emit_changed()
## Screen edge shape, from a rectangular border to a round vignette.
@export_range(0.0, 1.0, 0.01) var frost_falloff_shape: float = 0.5:
	set(value):
		frost_falloff_shape = value
		emit_changed()
## How quickly frost falls away from the screen edge toward the center.
@export_range(0.1, 8.0, 0.01) var frost_falloff_exponent: float = 1.35:
	set(value):
		frost_falloff_exponent = value
		emit_changed()
## Relative frost at the center of the image during a full storm.
@export_range(0.0, 1.0, 0.01) var frost_center_mask: float = 0.0:
	set(value):
		frost_center_mask = value
		emit_changed()
## Relative frost at the edges of the image during a full storm.
@export_range(0.0, 1.0, 0.01) var frost_edge_mask: float = 1.0:
	set(value):
		frost_edge_mask = value
		emit_changed()
## How strongly the ice texture breaks up the boundary of the frost.
@export_range(0.0, 4.0, 0.01) var frost_scatter: float = 2.0:
	set(value):
		frost_scatter = value
		emit_changed()
## Sharpness of the transition into the irregular frost boundary.
@export_range(1.0, 24.0, 0.1) var frost_sharpness: float = 12.0:
	set(value):
		frost_sharpness = value
		emit_changed()
## Chooses a fresh texture offset each time frost starts forming during gameplay.
@export var frost_randomize_offset: bool = true:
	set(value):
		frost_randomize_offset = value
		emit_changed()
## Grayscale ice height texture used to break up the frost and refract the scene.
@export var frost_texture: Texture2D = preload("res://addons/dynamic_sky/weather/screen/frost_crystals.png"):
	set(value):
		if frost_texture == value:
			return
		frost_texture = value
		emit_changed()

@export_group("Heat")
## Enables refractive heat shimmer around the distant horizon in hot exposed conditions.
@export var heat_enabled: bool = true:
	set(value):
		if heat_enabled == value:
			return
		heat_enabled = value
		emit_changed()
## Air temperature where heat shimmer begins, in degrees Celsius.
@export_range(0.0, 70.0, 0.1, "suffix:°C") var heat_start_temperature: float = 29.0:
	set(value):
		if heat_start_temperature == value:
			return
		heat_start_temperature = value
		emit_changed()
## Air temperature producing the full heat response, above the starting temperature.
@export_range(1.0, 90.0, 0.1, "suffix:°C") var heat_full_temperature: float = 43.0:
	set(value):
		if heat_full_temperature == value:
			return
		heat_full_temperature = value
		emit_changed()
## Peak heat refraction measured in equivalent pixels at a 1080-pixel viewport height.
@export_range(0.0, 12.0, 0.1) var heat_refraction_pixels: float = 2.6:
	set(value):
		if heat_refraction_pixels == value:
			return
		heat_refraction_pixels = value
		emit_changed()
## Vertical thickness of the heat layer as a fraction of viewport height.
@export_range(0.04, 0.5, 0.01) var heat_horizon_width: float = 0.24:
	set(value):
		if heat_horizon_width == value:
			return
		heat_horizon_width = value
		emit_changed()

@export_group("Shelter")
## Physics surfaces that shelter the lens from precipitation and direct heat.
@export_flags_3d_physics var shelter_mask: int = 1:
	set(value):
		if shelter_mask == value:
			return
		shelter_mask = value
		emit_changed()
## Distance above the camera checked for a roof, in meters. Zero disables shelter checks.
@export_range(0.0, 40.0, 0.1, "suffix:m") var roof_probe_height: float = 12.0:
	set(value):
		if roof_probe_height == value:
			return
		roof_probe_height = value
		emit_changed()


func _validate_property(property: Dictionary) -> void:
	var field: String = property.name
	if not frost_enabled and field != "frost_enabled" and (
		field.begins_with("frost_") or field in ["freezing_seconds", "thawing_seconds"]
	):
		property.usage &= ~PROPERTY_USAGE_EDITOR
