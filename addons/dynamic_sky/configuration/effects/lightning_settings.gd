@tool
class_name DynamicSkyLightningSettings
extends Resource
## Authored distant lightning placement, stroke appearance, and scene lighting.

@export_group("Placement")
## Physics layers that can receive distant ground strikes. Zero uses cloud channels only.
@export_flags_3d_physics var ground_mask: int = 1:
	set(value):
		ground_mask = value
		emit_changed()

## Closest automatic strike distance along the ground, in meters from the observer.
@export_range(500.0, 6000.0, 10.0, "or_greater", "suffix:m") var near_distance: float = 1400.0:
	set(value):
		near_distance = value
		emit_changed()

## Farthest automatic strike distance, in meters. Values below Near Distance use Near Distance.
@export_range(500.0, 6000.0, 10.0, "or_greater", "suffix:m") var far_distance: float = 3000.0:
	set(value):
		far_distance = value
		emit_changed()

## Maximum angular deviation to either side of the observer's horizontal view.
@export_range(0.0, 180.0, 1.0, "degrees") var strike_angle: float = 16.0:
	set(value):
		strike_angle = value
		emit_changed()

## How far below the observer to search for ground, in meters.
@export_range(1.0, 3000.0, 1.0, "or_greater", "suffix:m") var ground_search_depth: float = 1600.0:
	set(value):
		ground_search_depth = value
		emit_changed()

## Fraction of automatic strikes that stay in the storm deck. Missed ground rays also stay in clouds.
@export_range(0.0, 1.0, 0.01) var cloud_to_cloud_fraction: float = 0.66:
	set(value):
		cloud_to_cloud_fraction = value
		emit_changed()

@export_group("Bolt")
## Height of the lower storm deck above this node's origin, in meters.
@export_range(250.0, 4000.0, 10.0, "or_greater", "suffix:m") var cloud_base_height: float = 650.0:
	set(value):
		cloud_base_height = value
		emit_changed()

## Average depth inside the cloud where the first leader point forms, in meters.
@export_range(30.0, 650.0, 5.0, "or_greater", "suffix:m") var channel_depth: float = 190.0:
	set(value):
		channel_depth = value
		emit_changed()

## Halo half-width in meters. The narrow bright filament uses only the center of this width.
@export_range(0.1, 15.0, 0.05, "or_greater", "suffix:m") var bolt_radius: float = 6.5:
	set(value):
		bolt_radius = value
		emit_changed()

## Number of main branches before the generator adds smaller forks.
@export_range(0, 8) var branch_count: int = 3:
	set(value):
		branch_count = value
		emit_changed()

## Peak return-stroke multiplier for the bolt and the emitted impact intensity.
@export_range(0.1, 3.0, 0.05) var intensity: float = 1.0:
	set(value):
		intensity = value
		emit_changed()

@export_group("Appearance")
## Multiplies the existing colors of the visible bolt, sky flash, optical glow, and cloud rays.
@export var effect_tint: Color = Color.WHITE:
	set(value):
		effect_tint = value
		emit_changed()

## Brightness multiplier applied to both lightning effects and their scene lights during the day.
@export_range(0.0, 5.0, 0.05, "or_greater") var daytime_flash_intensity: float = 1.0:
	set(value):
		daytime_flash_intensity = maxf(value, 0.0)
		emit_changed()

## Brightness multiplier applied to both lightning effects and their scene lights at night.
@export_range(0.0, 5.0, 0.05, "or_greater") var nighttime_flash_intensity: float = 1.0:
	set(value):
		nighttime_flash_intensity = maxf(value, 0.0)
		emit_changed()

## Adds intensity in brighter ambient conditions so the flash remains visible. Zero disables compensation.
@export_range(0.0, 5.0, 0.05, "or_greater") var ambient_light_scale: float = 0.0:
	set(value):
		ambient_light_scale = maxf(value, 0.0)
		emit_changed()

## Strength of the depth-masked optical glow during a full strike. Zero disables the Forward+ pass.
@export_range(0.0, 8.0, 0.05, "or_greater") var flash_glow_intensity: float = 2.0:
	set(value):
		flash_glow_intensity = maxf(value, 0.0)
		emit_changed()

@export_group("Scene Lighting")
## Enables the directional scene lights for both visible strikes and sheet lightning.
@export var light_source_enabled: bool = true:
	set(value):
		light_source_enabled = value
		notify_property_list_changed()
		emit_changed()

## Multiplies the existing directional light colors for visible strikes and sheet flashes.
@export var light_source_tint: Color = Color.WHITE:
	set(value):
		light_source_tint = value
		emit_changed()

## Nominal energy of the aimed full-strike light. Zero removes its direct lighting and optical glow.
@export_range(0.0, 32.0, 0.1, "or_greater") var impact_light_energy: float = 5.0:
	set(value):
		impact_light_energy = value
		emit_changed()

## Lets the aimed directional light cast shadows during visible strikes.
@export var cast_shadows: bool = true:
	set(value):
		cast_shadows = value
		emit_changed()

## Lets cloud-only sheet flashes cast shadows from their directional fill light.
@export var sheet_cast_shadows: bool = false:
	set(value):
		sheet_cast_shadows = value
		emit_changed()

@export_group("Cloud Rays")
## Strength of the world-space cloud ray card during a full strike on Forward+. Zero disables it.
## This multiplier is independent of Flash Glow Intensity and the direct strike light.
@export_range(0.0, 4.0, 0.05, "or_greater") var cloud_ray_intensity: float = 1.0:
	set(value):
		cloud_ray_intensity = maxf(value, 0.0)
		emit_changed()

## Ray brightness over its normalized lifetime. An empty curve reference uses the saved default envelope.
@export var cloud_ray_envelope: Curve:
	set(value):
		cloud_ray_envelope = value
		emit_changed()

@export_group("Timing")
## Seconds for the faint leader to travel from cloud to ground. Zero starts on impact.
@export_range(0.0, 0.2, 0.005, "suffix:s") var leader_duration: float = 0.045:
	set(value):
		leader_duration = value
		emit_changed()

## Nominal full-strike lighting duration in seconds after the leader, with 11.4% random variation.
@export_range(0.05, 4.0, 0.005, "or_greater", "suffix:s") var return_duration: float = 1.975:
	set(value):
		return_duration = value
		emit_changed()

@export_group("Editor Preview")
## Shows transient flashes from the active weather in the 3D editor's Weather Preview.
@export var preview_flashes: bool = false:
	set(value):
		preview_flashes = value
		emit_changed()


func _init() -> void:
	resource_local_to_scene = true


func _validate_property(property: Dictionary) -> void:
	if not light_source_enabled and property.name in [&"light_source_tint", &"cast_shadows", &"sheet_cast_shadows"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR
