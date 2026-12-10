@tool
extends EditorDebuggerPlugin
## Relays edited values to the matching rig in a running debug scene.

const LiveWeather = preload("res://addons/dynamic_sky/weather/live_weather.gd")

var _scene: Node
var _rig: DynamicSky
var _last_weather := {}
var _ready_sessions: Dictionary[int, bool] = {}
var _queued_by_session: Dictionary[int, Dictionary] = {}
var _flush_queued := false


func watch(scene: Node, rig: DynamicSky) -> void:
	if _scene == scene and _rig == rig:
		return
	if is_instance_valid(_rig):
		_rig.editor_weather_authored.disconnect(_weather_authored)
		_rig.editor_hour_authored.disconnect(_hour_authored)
	_scene = scene
	_rig = rig
	_last_weather = {}
	if is_instance_valid(_rig):
		_last_weather = LiveWeather.pack(_rig._starting_profile())
		_rig.editor_weather_authored.connect(_weather_authored)
		_rig.editor_hour_authored.connect(_hour_authored)


func _setup_session(session_id: int) -> void:
	get_session(session_id).stopped.connect(_clear_session.bind(session_id))


func _has_capture(capture: String) -> bool:
	return capture == LiveWeather.CHANNEL


func _capture(message: String, _data: Array, session_id: int) -> bool:
	if message != LiveWeather.CHANNEL + ":ready":
		return false
	_ready_sessions[session_id] = true
	_schedule_flush()
	return true


func _weather_authored(profile: DynamicSkyWeather) -> void:
	var payload := LiveWeather.pack(profile)
	if payload == _last_weather:
		return
	_last_weather = payload
	_queue("weather", payload)


func _hour_authored(hour: float) -> void:
	_queue("hour", hour)


func _queue(kind: String, payload: Variant) -> void:
	if not EditorInterface.is_playing_scene() or not is_instance_valid(_scene) or _scene.scene_file_path.is_empty():
		return
	var rig_path := _scene.get_path_to(_rig)
	var data := [_scene.scene_file_path, rig_path, payload]
	var key := [_scene.scene_file_path, rig_path, kind]
	for session_id in get_sessions().size():
		if not get_session(session_id).is_active():
			continue
		var pending: Dictionary = _queued_by_session.get(session_id, {})
		pending[key] = data
		_queued_by_session[session_id] = pending
	_schedule_flush()


func _schedule_flush() -> void:
	if not _flush_queued:
		_flush_queued = true
		_flush.call_deferred()


func _flush() -> void:
	_flush_queued = false
	for session_id in _queued_by_session.keys():
		if not _ready_sessions.has(session_id):
			continue
		var session := get_session(session_id)
		if not session.is_active():
			continue
		var pending := _queued_by_session[session_id]
		for key in pending:
			session.send_message(LiveWeather.CHANNEL + ":" + key[2], pending[key])
		_queued_by_session.erase(session_id)


func _clear_session(session_id: int) -> void:
	_ready_sessions.erase(session_id)
	_queued_by_session.erase(session_id)
