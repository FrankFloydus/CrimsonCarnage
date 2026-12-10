@tool
class_name DynamicSkySnowSettings
extends Resource
## Authored settings for snowfall emission, cached trajectories, and flake appearance.

@export_group("Visibility")
## Shows falling flakes and their impact particles independently of snow accumulation, fog, and audio.
@export var enabled: bool = true:
	set(value):
		if enabled == value:
			return
		enabled = value
		emit_changed()

@export_group("Emission")
## Falling particles emitted per second at full snow intensity before camera-motion compensation.
@export_range(1.0, 100000.0, 1.0, "or_greater", "suffix:particles/s") var spawn_rate: float = 20000.0:
	set(value):
		if spawn_rate == value:
			return
		spawn_rate = value
		emit_changed()

## Longest lifetime of a cached falling trajectory before geometry clips its endpoint.
@export_range(0.1, 10.0, 0.1, "suffix:s") var maximum_lifetime_seconds: float = 3.0:
	set(value):
		if maximum_lifetime_seconds == value:
			return
		maximum_lifetime_seconds = value
		emit_changed()

## Radius of the horizontal spawn disc and the camera/spawn-origin particle culling spheres.
@export_range(0.1, 100.0, 0.1, "suffix:m") var spawn_radius_meters: float = 20.0:
	set(value):
		if spawn_radius_meters == value:
			return
		spawn_radius_meters = value
		emit_changed()

## Vertical span of the disc. One quarter lies below its origin and three quarters above it.
@export_range(0.1, 100.0, 0.1, "suffix:m") var spawn_height_meters: float = 6.0:
	set(value):
		if spawn_height_meters == value:
			return
		spawn_height_meters = value
		emit_changed()

## Distance the disc origin leads the camera along its forward direction.
@export_range(0.0, 20.0, 0.1, "suffix:m") var camera_forward_offset_meters: float = 0.5:
	set(value):
		if camera_forward_offset_meters == value:
			return
		camera_forward_offset_meters = value
		emit_changed()

## Exponent controlling how the source angular distribution favors the horizontal camera forward.
@export_range(0.0, 10.0, 0.05) var forward_bias: float = 0.9:
	set(value):
		if forward_bias == value:
			return
		forward_bias = value
		emit_changed()

## Exponent controlling the source distribution between the inner and outer spawn radii.
@export_range(0.1, 10.0, 0.05) var spawn_distribution: float = 1.0:
	set(value):
		if spawn_distribution == value:
			return
		spawn_distribution = value
		emit_changed()

## Number of reusable world-space trajectories available to the visible snow emitter.
@export_range(1, 8192, 1) var cached_path_count: int = 2000:
	set(value):
		if cached_path_count == value:
			return
		cached_path_count = value
		emit_changed()

## Cached trajectories refreshed per second before camera-motion compensation.
@export_range(1.0, 10000.0, 1.0, "suffix:paths/s") var cached_paths_per_second: float = 2000.0:
	set(value):
		if cached_paths_per_second == value:
			return
		cached_paths_per_second = value
		emit_changed()

## Distance traced backward along a trajectory to reject spawn points sheltered by upstream geometry.
@export_range(0.0, 200.0, 0.1, "suffix:m") var ceiling_check_meters: float = 80.0:
	set(value):
		if ceiling_check_meters == value:
			return
		ceiling_check_meters = value
		emit_changed()

## Static world physics layers used to clip cached paths and reject covered spawn points.
@export_flags_3d_physics var collision_mask: int = 1:
	set(value):
		if collision_mask == value:
			return
		collision_mask = value
		emit_changed()

@export_group("Motion")
## Maximum horizontal wind speed used by snow trajectories. Zero makes the average trajectory vertical.
@export_range(0.0, 100.0, 0.1, "suffix:m/s") var wind_velocity_scale: float = 15.0:
	set(value):
		value = maxf(value, 0.0)
		if wind_velocity_scale == value:
			return
		wind_velocity_scale = value
		emit_changed()

## Scales directional variation of new flakes. Zero removes the random direction while keeping some speed variation.
@export_range(0.0, 2.0, 0.01) var velocity_randomization: float = 1.0:
	set(value):
		value = clampf(value, 0.0, 2.0)
		if velocity_randomization == value:
			return
		velocity_randomization = value
		emit_changed()

## Playback speed of falling and stuck particles. One preserves the authored timing.
@export_range(0.1, 4.0, 0.01, "suffix:x") var simulation_speed: float = 1.0:
	set(value):
		value = clampf(value, 0.1, 4.0)
		if simulation_speed == value:
			return
		simulation_speed = value
		emit_changed()

@export_group("Appearance")
## Unstretched sprite side length before the source random size multiplier from one to 2.4.
@export_range(0.001, 0.2, 0.001, "suffix:m") var sprite_size_meters: float = 0.01:
	set(value):
		if sprite_size_meters == value:
			return
		sprite_size_meters = value
		emit_changed()

## Color multiplier for falling flakes. Use Flake Opacity to change transparency.
@export_color_no_alpha var flake_tint: Color = Color.WHITE:
	set(value):
		if flake_tint == value:
			return
		flake_tint = value
		emit_changed()

## Opacity multiplier for falling flakes at all times and in every weather.
@export_range(0.0, 1.0, 0.01) var flake_opacity: float = 1.0:
	set(value):
		value = clampf(value, 0.0, 1.0)
		if flake_opacity == value:
			return
		flake_opacity = value
		emit_changed()

## Adds emissive fill to falling flakes using the active environment's fog light color and energy.
@export_range(0.0, 4.0, 0.01) var extra_ambient_light: float = 0.0:
	set(value):
		value = clampf(value, 0.0, 4.0)
		if extra_ambient_light == value:
			return
		extra_ambient_light = value
		emit_changed()

## Maximum rendered flake height divided by its width. Zero uses the full velocity stretch.
@export_range(0.0, 24.0, 0.1, "or_greater", "suffix:x") var maximum_visual_stretch: float = 0.0:
	set(value):
		value = maxf(value, 1.0) if value > 0.0 else 0.0
		if maximum_visual_stretch == value:
			return
		maximum_visual_stretch = value
		emit_changed()

## Distance in meters where close flakes reach their full opacity. Set to zero to use the hard near cutoff.
@export_range(0.0, 5.0, 0.05, "or_greater", "suffix:m") var near_feather_end_meters: float = 0.0:
	set(value):
		value = maxf(value, 0.0)
		if near_feather_end_meters == value:
			return
		near_feather_end_meters = value
		emit_changed()

@export_group("Particle Depth of Field")
## Blur strength in pixels for flakes well beyond the focus distance. Zero disables material blur.
@export_range(0.0, 24.0, 0.1, "suffix:px") var dof_blur_pixels: float = 0.0:
	set(value):
		value = clampf(value, 0.0, 24.0)
		if dof_blur_pixels == value:
			return
		var was_enabled := dof_blur_pixels > 0.0
		dof_blur_pixels = value
		if was_enabled != (dof_blur_pixels > 0.0):
			notify_property_list_changed()
		emit_changed()

## Distance at which airborne flakes stay sharp when particle depth of field is enabled.
@export_range(0.1, 100.0, 0.1, "or_greater", "suffix:m") var dof_focus_distance_meters: float = 10.0:
	set(value):
		value = maxf(value, 0.1)
		if dof_focus_distance_meters == value:
			return
		dof_focus_distance_meters = value
		emit_changed()

## Draws airborne flakes after temporal antialiasing and camera depth of field on supported Forward+ builds.
## Defaults to ordinary transparency. The flake material keeps its own blur and opaque-depth rejection.
@export var render_after_depth_of_field: bool = false:
	set(value):
		if render_after_depth_of_field == value:
			return
		render_after_depth_of_field = value
		emit_changed()

@export_group("Surface Contacts")
## Lifetime of a stuck flake at normal simulation speed. The rig's Snow Contact Enabled switch controls its emission.
@export_range(0.01, 10.0, 0.01, "suffix:s") var surface_stick_duration: float = 1.5:
	set(value):
		value = clampf(value, 0.01, 10.0)
		if surface_stick_duration == value:
			return
		surface_stick_duration = value
		emit_changed()

@export_group("Daytime Blizzard Visibility")

## Airborne flake opacity during strong daylight blizzards. One keeps the authored flake opacity.
@export_range(0.0, 1.0, 0.01) var blizzard_daytime_opacity: float = 1.0:
	set(value):
		value = clampf(value, 0.0, 1.0)
		if blizzard_daytime_opacity == value:
			return
		blizzard_daytime_opacity = value
		emit_changed()

## Additional opacity multiplier over the distant veil, blended across opaque receiver depths from 7 to 42 meters.
@export_range(0.0, 1.0, 0.01) var blizzard_distant_receiver_opacity: float = 1.0:
	set(value):
		value = clampf(value, 0.0, 1.0)
		if blizzard_distant_receiver_opacity == value:
			return
		blizzard_distant_receiver_opacity = value
		emit_changed()

## Extends the near-field feather to this distance during strong daylight blizzards. Zero uses the regular near cutoff.
@export_range(0.0, 5.0, 0.05, "or_greater", "suffix:m") var blizzard_near_feather_end_meters: float = 0.0:
	set(value):
		value = maxf(value, 0.0)
		if blizzard_near_feather_end_meters == value:
			return
		blizzard_near_feather_end_meters = value
		emit_changed()


func _validate_property(property: Dictionary) -> void:
	if property.name == &"dof_focus_distance_meters" and dof_blur_pixels <= 0.0:
		property.usage &= ~PROPERTY_USAGE_EDITOR
