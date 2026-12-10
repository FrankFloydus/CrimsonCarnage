@tool
class_name DynamicSkyDepositCatalog
extends Resource
## Default surface finishing layers shared by weather-responsive materials.

const DEFAULT_SNOW = preload("res://addons/dynamic_sky/surfaces/deposits/snow_deposit.tres")
const DEFAULT_DUST = preload("res://addons/dynamic_sky/surfaces/deposits/dust_deposit.tres")
const DEFAULT_WET_SURFACE = preload("res://addons/dynamic_sky/surfaces/deposits/wet_surface_deposit.tres")
const DEFAULT_PUDDLES = preload("res://addons/dynamic_sky/surfaces/deposits/puddle_deposit.tres")

## PBR maps and coverage shaping for settled snow. Empty uses the stock snowpack.
@export var snow: DynamicSkySurfaceDeposit:
	set(value):
		var previous := snow
		snow = value
		_watch_layer(previous, value)
		emit_changed()

## PBR maps and coverage shaping for mineral dust. Empty uses the stock warm dust.
@export var dust: DynamicSkySurfaceDeposit:
	set(value):
		var previous := dust
		dust = value
		_watch_layer(previous, value)
		emit_changed()

## Appearance and ripple strength for the rainwater film. Empty uses the stock wet surface.
@export var wet_surface: DynamicSkyWetSurfaceDeposit:
	set(value):
		var previous := wet_surface
		wet_surface = value
		_watch_layer(previous, value)
		emit_changed()

## Position, finish, and ripples of pooled rainwater. Empty uses the stock procedural pools.
@export var puddles: DynamicSkyPuddleDeposit:
	set(value):
		var previous := puddles
		puddles = value
		_watch_layer(previous, value)
		emit_changed()


## Resolves the catalog and any per-material replacement layers into shader inputs.
func get_shader_parameters(
	snow_override: DynamicSkySurfaceDeposit = null,
	dust_override: DynamicSkySurfaceDeposit = null,
	wet_surface_override: DynamicSkyWetSurfaceDeposit = null,
	puddles_override: DynamicSkyPuddleDeposit = null,
) -> Dictionary[StringName, Variant]:
	var snow_layer := snow_override if snow_override != null else snow
	var dust_layer := dust_override if dust_override != null else dust
	var wet_layer := wet_surface_override if wet_surface_override != null else wet_surface
	var puddle_layer := puddles_override if puddles_override != null else puddles
	var parameters: Dictionary[StringName, Variant] = (snow_layer if snow_layer != null else DEFAULT_SNOW).get_shader_parameters("deposit_snow")
	parameters.merge((dust_layer if dust_layer != null else DEFAULT_DUST).get_shader_parameters("deposit_dust"))
	parameters.merge((wet_layer if wet_layer != null else DEFAULT_WET_SURFACE).get_shader_parameters())
	parameters.merge((puddle_layer if puddle_layer != null else DEFAULT_PUDDLES).get_shader_parameters())
	return parameters


func _watch_layer(previous: Resource, next: Resource) -> void:
	if previous != null and previous not in [snow, dust, wet_surface, puddles] and previous.changed.is_connected(emit_changed):
		previous.changed.disconnect(emit_changed)
	if next != null and not next.changed.is_connected(emit_changed):
		next.changed.connect(emit_changed)
