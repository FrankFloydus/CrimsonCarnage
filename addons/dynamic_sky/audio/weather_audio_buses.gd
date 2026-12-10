extends RefCounted
## Owns one rig's runtime mixer. Sheltered voices pass through their own processing before joining each bed.

enum Layer { RAIN, SNOW, WIND, DUST, WHISTLE, THUNDER }

const LABELS: Array[String] = ["Rain", "Snow", "Wind", "Dust", "Whistle", "Thunder"]
const FILTER_BYPASS_HZ := 20000.0

var _master: StringName
var _outdoor: Array[StringName] = []
var _sheltered: Array[StringName] = []
var _sheltered_filters: Array[AudioEffectLowPassFilter] = []


func _init(rig_id: int) -> void:
	var name := "Dynamic Sky %d" % rig_id
	_master = _add_bus(name, &"Master")
	for label in LABELS:
		var layer := _add_bus(name + " " + label, _master)
		_outdoor.append(layer)
		_sheltered.append(_add_bus(name + " " + label + " Sheltered", layer))
		_sheltered_filters.append(null)


func route(layer: int, sheltered: bool = false) -> StringName:
	return _sheltered[layer] if sheltered else _outdoor[layer]


func set_enabled(value: bool) -> void:
	AudioServer.set_bus_mute(AudioServer.get_bus_index(_master), not value)


func set_master_gain(gain_db: float) -> void:
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(_master), gain_db)


func set_layer_gain(layer: int, gain_db: float) -> void:
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(_outdoor[layer]), gain_db)


func set_indoor_mix(gain_db: float, cutoff_hz: float) -> void:
	var filter_enabled := cutoff_hz < FILTER_BYPASS_HZ
	for index in _sheltered.size():
		var bus_index := AudioServer.get_bus_index(_sheltered[index])
		AudioServer.set_bus_volume_db(bus_index, gain_db)
		var filter := _sheltered_filters[index]
		if filter_enabled:
			if filter == null:
				filter = AudioEffectLowPassFilter.new()
				AudioServer.add_bus_effect(bus_index, filter)
				_sheltered_filters[index] = filter
			filter.cutoff_hz = cutoff_hz
		if filter != null:
			AudioServer.set_bus_effect_enabled(bus_index, 0, filter_enabled)


func release() -> void:
	for index in range(_outdoor.size() - 1, -1, -1):
		_remove_bus(_sheltered[index])
		_remove_bus(_outdoor[index])
	_remove_bus(_master)


func _add_bus(label: String, send: StringName) -> StringName:
	var bus_index := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(bus_index, label)
	AudioServer.set_bus_send(bus_index, send)
	return StringName(label)


func _remove_bus(label: StringName) -> void:
	var bus_index := AudioServer.get_bus_index(label)
	if bus_index > 0:
		AudioServer.remove_bus(bus_index)
