@tool
extends Node3D
## Places weather emitters around the local camera. Emitted particles move in world space.

const COLLISION_GRID_STEP_METERS: float = 3.0
const Rain = preload("res://addons/dynamic_sky/precipitation/rain/rain.gd")
const Snowfall = preload("res://addons/dynamic_sky/precipitation/snow/snowfall.gd")

## Camera used to place the weather emitters. Leave empty to follow the viewport's active camera.
@export var camera_override: Camera3D

## Uses nearby opaque meshes from the CollisionField visual mask for shelter and rain impacts.
@export var surface_collision_enabled: bool = true

## Leaves a sparse layer of short-lived flakes at snow impacts when surface collision is active.
@export var enable_snow_contact: bool = false:
	set(value):
		enable_snow_contact = value
		if is_node_ready() and (not Engine.is_editor_hint() or editor_preview):
			_follow_camera()

var editor_preview: bool = false

var _rain_intensity: float = 0.0
var _snow_intensity: float = 0.0
var _dust_intensity: float = 0.0
var _wind: Vector2 = Vector2.ZERO
var _solar_elevation: float = -1.0
var _observer_active: bool = true
var _visibility_before_suppression: bool = true

@onready var _rain: Rain = $Rain
@onready var _snow: Snowfall = $Snowfall
@onready var _collision_field: GPUParticlesCollisionHeightField3D = $CollisionField


func _enter_tree() -> void:
	if Engine.is_editor_hint() and editor_preview:
		get_node(^"Rain").editor_preview = true
		get_node(^"Snowfall").editor_preview = true


func _ready() -> void:
	if Engine.is_editor_hint() and not editor_preview:
		set_process(false)
		return
	_update_particles()


func _process(delta: float) -> void:
	_follow_camera(delta)


## Hides precipitation immediately for a submerged or suspended observer and restores visibility on exit.
func set_observer_active(active: bool) -> void:
	if _observer_active == active:
		return
	_observer_active = active
	if active:
		visible = _visibility_before_suppression
	else:
		_visibility_before_suppression = visible
		visible = false
	if is_node_ready():
		_update_particles()


## Sets rain and snow emissions and keeps the collision field available for airborne dust.
## Wind is horizontal world-space velocity in meters per second. Solar elevation is the sun direction's Y component.
func apply_weather(
	rain: float,
	snow: float,
	wind: Vector2,
	dust: float = 0.0,
	solar_elevation: float = -1.0,
) -> void:
	var next_rain: float = clampf(rain, 0.0, 1.0)
	var next_snow: float = clampf(snow, 0.0, 1.0)
	var next_dust: float = clampf(dust, 0.0, 1.0)
	if (
		_rain_intensity == next_rain
		and _snow_intensity == next_snow
		and _dust_intensity == next_dust
		and _wind == wind
		and _solar_elevation == solar_elevation
	):
		return
	_rain_intensity = next_rain
	_snow_intensity = next_snow
	_dust_intensity = next_dust
	_wind = wind
	_solar_elevation = solar_elevation
	if is_node_ready():
		_update_particles()


func _update_particles() -> void:
	_follow_camera()
	set_process(_has_precipitation())


func _follow_camera(delta: float = 0.0) -> void:
	var camera := get_effect_camera()
	if camera != null:
		global_position = camera.get_camera_transform().origin
	var has_camera: bool = camera != null and _observer_active
	_rain.apply_rain(_rain_intensity, _wind, has_camera, camera, delta, surface_collision_enabled)
	_snow.apply_snow(
		_snow_intensity, _wind, has_camera, enable_snow_contact and surface_collision_enabled,
		surface_collision_enabled, camera, _solar_elevation,
	)
	_update_collision_field(has_camera and _has_precipitation() and surface_collision_enabled)


## Returns the camera shared by falling precipitation and the airborne weather field.
func get_effect_camera() -> Camera3D:
	if is_instance_valid(camera_override) and camera_override.is_inside_tree():
		return camera_override
	return get_viewport().get_camera_3d()


## Forwards the weather material owner's same-world candidates to the rain contact field.
func set_rain_contact_receivers(receivers: Array[MeshInstance3D]) -> void:
	_rain.set_contact_receivers(receivers)


func _has_precipitation() -> bool:
	return _rain_intensity > 0.0 or _snow_intensity > 0.0 or _dust_intensity > 0.0


func _update_collision_field(enabled: bool) -> void:
	if _collision_field.visible != enabled:
		_collision_field.visible = enabled
	if enabled:
		# Regenerate the small heightfield when crossing the grid, avoiding per-frame scene capture.
		var field_position: Vector3 = global_position.snappedf(COLLISION_GRID_STEP_METERS)
		if _collision_field.global_position != field_position:
			_collision_field.global_position = field_position
