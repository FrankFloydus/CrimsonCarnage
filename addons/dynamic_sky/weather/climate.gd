@tool
class_name DynamicSkyClimate
extends Resource
## Defines when automatic weather changes and which profiles are likely in each season.

## Clock used to check for automatic weather changes.
enum Schedule {
	## Check after a random interval in real seconds.
	REAL_SECONDS,
	## Check when the simulation enters another hour.
	SIMULATED_HOUR,
	## Check when the simulation enters another day.
	SIMULATED_DAY,
}

## Seasons in the order used by weather weights and temperature offsets.
enum Season {
	## Spring, from March through May in the northern hemisphere.
	SPRING,
	## Summer, from June through August in the northern hemisphere.
	SUMMER,
	## Autumn, from September through November in the northern hemisphere.
	AUTUMN,
	## Winter, from December through February in the northern hemisphere.
	WINTER,
}

## Source of the weights for the current season.
enum SeasonMode {
	## Select one season from the calendar month. This preserves existing climates.
	CALENDAR,
	## Blend neighboring seasons through the calendar, peaking at each season's midpoint.
	CALENDAR_BLEND,
	## Select a season and set how far to blend toward the next one.
	MANUAL,
}

const DAYS_IN_MONTH: Array[int] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
const MONTHS_PER_SEASON := 3.0
const SPRING_MIDPOINT_MONTH := 3.5

@export_group("Weather Schedule")

## Allow the schedule to choose and blend weather profiles automatically. Turning this off keeps the clock and seasonal temperature active.
@export var automatic_weather_enabled: bool = true:
	set(value):
		if automatic_weather_enabled != value:
			automatic_weather_enabled = value
			notify_property_list_changed()
			emit_changed()

## Check schedule. Hour and day schedules advance with the rig's simulation clock.
@export var schedule: Schedule = Schedule.REAL_SECONDS

## Shortest interval between checks when using real seconds.
@export_range(1.0, 3600.0, 1.0, "or_greater", "suffix:s") var minimum_interval: float = 50.0

## Longest interval between checks when using real seconds.
@export_range(1.0, 3600.0, 1.0, "or_greater", "suffix:s") var maximum_interval: float = 110.0

## Real seconds to blend to the chosen weather.
@export_range(0.0, 120.0, 0.1, "or_greater", "suffix:s") var blend_seconds: float = 9.0

@export_group("Seasons")

## Use discrete calendar seasons, continuous calendar blending, or a manual blend.
@export var season_mode: SeasonMode = SeasonMode.CALENDAR:
	set(value):
		if season_mode == value:
			return
		season_mode = value
		notify_property_list_changed()
		emit_changed()

## Manual season, or the fallback season when no civil calendar is available.
@export var season: Season = Season.SUMMER:
	set(value):
		if season != value:
			season = value
			emit_changed()

## Portion of the following season to use in Manual mode. Winter blends back toward spring.
@export_range(0.0, 1.0, 0.01) var manual_season_blend: float = 0.0:
	set(value):
		var blend := clampf(value, 0.0, 1.0) if is_finite(value) else 0.0
		if not is_equal_approx(manual_season_blend, blend):
			manual_season_blend = blend
			emit_changed()

## Additive clear-weather temperature in degrees Celsius for spring, summer, autumn, and winter.
## Both day and night use the weighted offset. Zero keeps the level's authored baseline.
@export var seasonal_temperature_offsets: Vector4 = Vector4.ZERO:
	set(value):
		var offsets := value if value.is_finite() else Vector4.ZERO
		if seasonal_temperature_offsets != offsets:
			seasonal_temperature_offsets = offsets
			emit_changed()

## Weather profiles and their relative seasonal likelihoods.
@export var probabilities: Array[DynamicSkyWeatherProbability]


func sample_interval(random: RandomNumberGenerator) -> float:
	var low := maxf(minimum_interval, 1.0)
	return random.randf_range(low, maxf(maximum_interval, low))


## Returns spring, summer, autumn, and winter weights for a local civil date and hour.
## Calendar modes swap the seasons in the southern hemisphere. An empty date uses Season.
func get_season_weights(date: Dictionary = {}, hour: float = 0.0, latitude: float = 0.0) -> Vector4:
	if season_mode == SeasonMode.MANUAL:
		return _weights_at(float(season) + manual_season_blend)
	var month := int(date.get(&"month", 0))
	if month < 1 or month > DAYS_IN_MONTH.size():
		return _weights_at(float(season))
	var hemisphere_offset := 2.0 if latitude < 0.0 else 0.0
	if season_mode == SeasonMode.CALENDAR:
		var calendar_season := floori(float(month % 12) / MONTHS_PER_SEASON) - 1
		return _weights_at(float(calendar_season) + hemisphere_offset)
	var year := int(date.get(&"year", 2000))
	var days := DAYS_IN_MONTH[month - 1]
	if month == 2 and year % 4 == 0 and (year % 100 != 0 or year % 400 == 0):
		days += 1
	var day := clampi(int(date.get(&"day", 1)), 1, days)
	var day_progress := clampf(hour / 24.0, 0.0, 1.0) if is_finite(hour) else 0.0
	var fractional_month := float(month - 1) + (float(day - 1) + day_progress) / float(days)
	var phase := (fractional_month - SPRING_MIDPOINT_MONTH) / MONTHS_PER_SEASON
	return _weights_at(phase + hemisphere_offset)


## Blends the authored clear-temperature offsets with weights from get_season_weights().
func get_temperature_offset(weights: Vector4) -> float:
	return seasonal_temperature_offsets.dot(weights)


## Draws weather from a single season, preserving the original callers and season indexing.
func sample_weather(season_index: int, random: RandomNumberGenerator) -> DynamicSkyWeather:
	return sample_weather_blended(_weights_at(float(clampi(season_index, 0, 3))), random)


## Draws weather after blending each profile's relative seasonal likelihoods.
func sample_weather_blended(weights: Vector4, random: RandomNumberGenerator) -> DynamicSkyWeather:
	var total := 0.0
	for entry in probabilities:
		if entry != null and entry.weather != null:
			total += _profile_weight(entry, weights)
	if total <= 0.0:
		return null

	var remaining := random.randf() * total
	var last_weather: DynamicSkyWeather
	for entry in probabilities:
		if entry == null or entry.weather == null:
			continue
		var weight := _profile_weight(entry, weights)
		if weight == 0.0:
			continue
		last_weather = entry.weather
		remaining -= weight
		if remaining <= 0.0:
			return entry.weather
	return last_weather


func _validate_property(property: Dictionary) -> void:
	if not automatic_weather_enabled and property.name in [
		&"schedule", &"minimum_interval", &"maximum_interval", &"blend_seconds", &"probabilities",
	]:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if property.name == &"manual_season_blend" and season_mode != SeasonMode.MANUAL:
		property.usage &= ~PROPERTY_USAGE_EDITOR


func _weights_at(phase: float) -> Vector4:
	var season_start := floori(phase)
	var fraction := phase - float(season_start)
	var weights := Vector4.ZERO
	weights[posmod(season_start, 4)] = 1.0 - fraction
	weights[posmod(season_start + 1, 4)] = fraction
	return weights


func _profile_weight(entry: DynamicSkyWeatherProbability, weights: Vector4) -> float:
	var weight := 0.0
	for index in 4:
		if weights[index] > 0.0:
			weight += weights[index] * entry.weight_for(index)
	return weight
