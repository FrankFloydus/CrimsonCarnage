extends RefCounted

# Keep the native response and coverage limits, but shorten the feedback loop
# on a private copy. Never write these timings into a level or sky preset.
static func create(source: DynamicSkyMaterialWeatherSettings) -> DynamicSkyMaterialWeatherSettings:
	var settings := source.duplicate() as DynamicSkyMaterialWeatherSettings if source else DynamicSkyMaterialWeatherSettings.new()
	settings.simulate_material_changes = true
	settings.dust_seconds = 1.5
	settings.snow_seconds = 1.5
	settings.wetting_seconds = 1.5
	settings.clear_dust_seconds = 2.0
	settings.dust_clear_speed_calm = 1.0
	settings.dust_clear_speed_windy = 1.0
	settings.wash_seconds = 1.0
	settings.thaw_seconds = 2.0
	settings.drying_seconds = 2.0
	settings.drying_temperature_influence = 0.0
	settings.drying_speed_sunlit = 1.0
	settings.drying_speed_shaded = 1.0
	return settings
