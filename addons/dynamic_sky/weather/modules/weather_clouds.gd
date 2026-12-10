@tool
class_name DynamicSkyWeatherClouds
extends Resource
## Cloud cover and weather-dependent daylight cloud lighting.

## Cloud coverage, from a clear sky to a continuous cloud layer.
@export_range(0.0, 1.0, 0.01) var cloud_coverage: float = 0.0:
	set(value):
		cloud_coverage = clampf(value, 0.0, 1.0)
		emit_changed()

## Blends in source-calibrated atmosphere scattering and material emission inside daylight volumetric clouds.
## Zero retains the sky material's ordinary cloud lighting. Camera exposure and scene lights remain authored separately.
@export_range(0.0, 1.0, 0.01) var daylight_cloud_transport: float = 0.0:
	set(value):
		daylight_cloud_transport = clampf(value, 0.0, 1.0) if is_finite(value) else 0.0
		emit_changed()
