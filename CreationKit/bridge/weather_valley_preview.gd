extends SceneTree

const VALLEY := preload("weather_valley_stage.gd")
const PARTLY_CLOUDY := "res://addons/dynamic_sky/presets/partly_cloudy.tres"

var _demo: Node3D
var _sky: DynamicSky


func _initialize() -> void:
	_open_demo.call_deferred()


func _open_demo() -> void:
	var scene := load(VALLEY.DEMO) as PackedScene
	if scene == null:
		printerr("Could not load the project's Dynamic Sky Demo valley.")
		quit(1)
		return
	root.title = "Dynamic Sky Demo Valley — Wind Preview"
	_demo = scene.instantiate() as Node3D
	_sky = _demo.get_node("DynamicSky") as DynamicSky
	root.add_child(_demo)
	current_scene = _demo
	var valley := VALLEY.new()
	var foliage := await valley.add_wind_foliage(_demo)
	var row := _demo.get_node_or_null("Controls/Panel/Rows") as VBoxContainer
	if row != null:
		var button := Button.new()
		button.text = "High Wind"
		button.tooltip_text = "Show the valley foliage swaying under a strong gust."
		button.pressed.connect(_show_wind)
		row.add_child(button)
	print("Valley preview ready. Native wind grass=", foliage.x, " and spruces=", foliage.y)


func _show_wind() -> void:
	var profile := load(PARTLY_CLOUDY).duplicate() as DynamicSkyWeather
	var wind := DynamicSkyWeatherWind.new()
	wind.wind = Vector2(13.0, 10.0)
	wind.gustiness = 0.86
	profile.wind_module = wind
	_sky.set_weather(profile, 0.45)
