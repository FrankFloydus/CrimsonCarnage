extends RefCounted

const SoundStore = preload("sound_store.gd")
const DESCRIPTOR := "World Sound Descriptor"
const MUSIC := "Music Type"
const REVERB := "Reverb Profile"
const SPACE := "Acoustic Space"
const LAYER := "Weather Sound Layer"
const FLOAT_MAX := 3.402823466e38
const TYPES := {
	DESCRIPTOR: ["WorldSoundDescriptor", "sound_descriptors"],
	MUSIC: ["WorldMusicType", "music_types"],
	REVERB: ["WorldReverbProfile", "reverb_profiles"],
	SPACE: ["WorldAcousticSpaceProfile", "acoustic_spaces"],
	LAYER: ["WorldWeatherSoundLayer", "weather_layers"],
}
const DRIVERS := ["Always", "Wind", "Rain", "Snow", "Dust"]

var _valid_path: Callable
var _stage: Callable
var _commit: Callable
var _creation_receipt: Callable
var _write_bytes: Callable
var _sha256: Callable


func _init(valid_path: Callable, stage: Callable, commit: Callable, receipt: Callable, write_bytes: Callable, sha256: Callable) -> void:
	_valid_path = valid_path
	_stage = stage
	_commit = commit
	_creation_receipt = receipt
	_write_bytes = write_bytes
	_sha256 = sha256


static func folder(kind: String) -> String:
	var entry: Array = TYPES.get(kind, [])
	return "" if entry.is_empty() else "res://data/audio/%s/" % entry[1]


static func destination_kind(path: String) -> String:
	for kind: String in TYPES:
		if path.begins_with(folder(kind)):
			return kind
	return ""


static func record_type(path: String) -> String:
	var class_name_value := ResourceLoader.get_resource_type(path)
	for kind: String in TYPES:
		if TYPES[kind][0] == class_name_value:
			return kind
	return ""


static func available_types() -> Array[String]:
	var result: Array[String] = []
	for kind: String in TYPES:
		if ClassDB.can_instantiate(TYPES[kind][0]):
			result.append(kind)
	return result


func catalogue() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for kind in available_types():
		var path := folder(kind)
		if _valid_path.call(path.path_join("record.tres")):
			_catalogue_in(path, kind, records)
	return records


func _catalogue_in(directory_path: String, kind: String, records: Array[Dictionary]) -> void:
	var directory := DirAccess.open(directory_path)
	if directory == null:
		return
	for file: String in directory.get_files():
		var path := directory_path.path_join(file)
		if not _valid_path.call(path) or record_type(path) != kind:
			continue
		var asset := ResourceLoader.load(path, TYPES[kind][0])
		if asset != null:
			records.append({"type": kind, "name": _name(asset, path), "path": path, "metadata": _metadata(kind, asset)})
	for child: String in directory.get_directories():
		if not child.begins_with(".") and not directory.is_link(child):
			_catalogue_in(directory_path.path_join(child), kind, records)


static func _name(asset: Resource, path: String) -> String:
	if not asset.resource_name.is_empty():
		return asset.resource_name
	return path.get_file().get_basename().capitalize()


static func _metadata(kind: String, asset: Resource) -> Dictionary:
	match kind:
		DESCRIPTOR:
			return {"bus": String(asset.get("bus")), "loop": asset.get("loop"), "gain_db": asset.get("gain_db")}
		MUSIC:
			var tracks: Array = asset.get("tracks")
			return {"track_count": tracks.size(), "priority": asset.get("priority"), "fade_seconds": asset.get("fade_seconds")}
		REVERB:
			return {"room_size": asset.get("room_size"), "predelay_msec": asset.get("predelay_msec"), "wet": asset.get("wet")}
		SPACE:
			return {"reverb": _asset_label(asset.get("reverb")), "ambience": _asset_label(asset.get("ambience"))}
		LAYER:
			return {"driver": asset.get("driver"), "sound": _asset_label(asset.get("sound")), "covered_gain_db": asset.get("covered_gain_db")}
	return {}


static func _asset_label(asset: Resource) -> String:
	return "" if asset == null else _name(asset, asset.resource_path)


static func _field(id: String, label: String, tooltip: String, kind: String, options := {}) -> Dictionary:
	var result := {"id": id, "label": label, "tooltip": tooltip, "kind": kind}
	result.merge(options)
	return result


static func _number(id: String, label: String, tooltip: String, minimum: float, maximum: float, step: float, suffix := "", kind := "number") -> Dictionary:
	return _field(id, label, tooltip, kind, {"min": minimum, "max": maximum, "step": step, "suffix": suffix})


static func _reference(id: String, label: String, tooltip: String, types: Array) -> Dictionary:
	return _field(id, label, tooltip, "resource", {"references": types})


static func _schema(kind: String) -> Array[Dictionary]:
	match kind:
		DESCRIPTOR:
			return [
				_reference("stream", "Source", "Imported sound clip or Sound Set used for playback. Leave empty to keep this descriptor silent.", ["Sound Clip", SoundStore.TYPE_NAME]),
				_field("bus", "Audio bus", "Choose a bus in the project mixer. Default routes through Master.", "bus"),
				_number("gain_db", "Gain", "Playback level in decibels. Zero keeps the source level.", -80, 24, 0.1, " dB"),
				_number("pitch_scale", "Pitch multiplier", "Playback pitch and speed multiplier. A value of 1 keeps the original pitch and speed.", 0.01, 4, 0.01),
				_field("loop", "Loop", "Keep playback active by repeating the source until stopped.", "bool"),
				_number("max_polyphony", "Concurrent voices", "Maximum voices this descriptor can play at the same time.", 1, 64, 1, "", "int"),
				_number("unit_size", "Attenuation distance", "Reference distance in metres used to scale spatial falloff.", 0.01, FLOAT_MAX, 0.1, " m"),
				_number("max_distance", "Maximum distance", "Stop spatial playback beyond this distance in metres. Zero removes the distance limit.", 0, FLOAT_MAX, 0.1, " m"),
			]
		MUSIC:
			return [
				_field("tracks", "Tracks", "Sound descriptors eligible for weighted music selection. Weight 1 is the default and zero excludes a track.", "weighted", {"references": [DESCRIPTOR]}),
				_number("priority", "Priority", "Arbitration value used when multiple music types are eligible. Lower numbers take precedence.", -2147483648, 2147483647, 1, "", "int"),
				_field("one_shot", "One shot", "Play a single track for each activation. A recurring type can select another track after it finishes.", "bool"),
				_number("fade_seconds", "Fade time", "Transition duration in seconds. Zero uses the shortest transition to avoid audio clicks.", 0, FLOAT_MAX, 0.1, " s"),
				_number("duck_db", "Duck level", "Gain in decibels for the next eligible music type under this one. -80 dB fades it out and zero keeps full volume.", -80, 0, 0.1, " dB"),
				_number("silence_min_seconds", "Minimum silence", "Shortest pause in seconds before choosing the next track. Zero permits immediate playback.", 0, FLOAT_MAX, 0.1, " s"),
				_number("silence_max_seconds", "Maximum silence", "Longest pause in seconds before choosing the next track.", 0, FLOAT_MAX, 0.1, " s"),
			]
		REVERB:
			return [
				_number("predelay_msec", "Predelay", "Time in milliseconds between the direct sound and early reflections. Zero removes the delay.", 0, 500, 1, " ms"),
				_number("predelay_feedback", "Predelay feedback", "Amount of early reflection fed back into the delay. Zero removes repeated reflections.", 0, 0.98, 0.01),
				_number("room_size", "Room size", "Relative space size. Larger values produce a longer reverberation tail.", 0, 1, 0.01),
				_number("damping", "Damping", "High-frequency absorption in the tail. Larger values make the reverberation darker.", 0, 1, 0.01),
				_number("spread", "Stereo spread", "Reverb stereo separation. Zero centres the reflections and one uses full spread.", 0, 1, 0.01),
				_number("hipass", "High-pass filter", "Amount of low-frequency removal in the reverb. Zero preserves the full low end.", 0, 1, 0.01),
				_number("dry", "Dry mix", "Gain of the original sound after the effect. Zero removes the direct signal.", 0, 1, 0.01),
				_number("wet", "Wet mix", "Gain of the reverberant signal. Zero removes the reflections from the final mix.", 0, 1, 0.01),
			]
		SPACE:
			return [
				_reference("reverb", "Reverb profile", "Reverb applied inside this acoustic space. Leave empty to use no local reverb.", [REVERB]),
				_reference("ambience", "Ambience", "Optional ambient sound descriptor for the active acoustic space.", [DESCRIPTOR]),
			]
		LAYER:
			return [
				_reference("sound", "Sound", "Sound descriptor to play when the weather driver is active. Set Loop on the descriptor to use a continuous layer.", [DESCRIPTOR]),
				_field("driver", "Weather driver", "Condition controlling the layer intensity. Always gives a fixed intensity.", "enum", {"choices": DRIVERS}),
				_number("start_at", "Start threshold", "Driver value at which the layer starts fading in. Wind uses metres per second and precipitation uses its weather intensity value.", 0, FLOAT_MAX, 0.01),
				_number("full_at", "Full threshold", "Driver value at which the layer reaches full level. Use the same threshold for immediate activation.", 0, FLOAT_MAX, 0.01),
				_number("gain_db", "Open-air gain", "Gain offset in decibels when the listener is outdoors. Zero keeps the descriptor level.", -80, 24, 0.1, " dB"),
				_number("covered_gain_db", "Covered gain", "Gain offset in decibels when the listener is under shelter.", -80, 24, 0.1, " dB"),
				_number("interval_min_seconds", "Minimum interval", "Shortest interval in seconds between randomized plays for a non-looping sound.", 0.05, FLOAT_MAX, 0.05, " s"),
				_number("interval_max_seconds", "Maximum interval", "Longest interval in seconds between randomized plays for a non-looping sound.", 0.05, FLOAT_MAX, 0.05, " s"),
				_number("distance_m", "One-shot distance", "Distance in metres used to position a randomized sound around the listener. Zero plays at the listener.", 0, FLOAT_MAX, 0.1, " m"),
			]
	return []


static func _reference_value(asset: Resource, index := -1) -> Variant:
	if asset == null:
		return ""
	var path := asset.resource_path
	if path.is_empty() or path.contains("::"):
		return {"embedded": index, "name": asset.resource_name}
	return path


static func _track_values(asset: Resource) -> Array[Dictionary]:
	var tracks: Array = asset.get("tracks")
	var weights: PackedFloat32Array = asset.get("weights")
	var entries: Array[Dictionary] = []
	for index in tracks.size():
		entries.append({"path": _reference_value(tracks[index], index), "weight": weights[index] if index < weights.size() else 1.0})
	return entries


static func _data(kind: String, asset: Resource, path: String) -> Dictionary:
	var values := {}
	var schema := _schema(kind)
	for field in schema:
		var id: String = field.id
		match field.kind:
			"resource":
				values[id] = _reference_value(asset.get(id))
			"weighted":
				values[id] = _track_values(asset)
			"bus":
				var buses: Array[String] = []
				for index in AudioServer.bus_count:
					buses.append(AudioServer.get_bus_name(index))
				field.choices = buses
				values[id] = String(asset.get(id))
			_:
				values[id] = asset.get(id)
	return {"name": _name(asset, path), "path": path, "fields": schema, "values": values}


static func new_record(kind: String) -> Dictionary:
	if kind not in available_types():
		return _failure("This native audio record type is unavailable in the installed Godot.")
	var asset := ClassDB.instantiate(TYPES[kind][0]) as Resource
	return {"ok": true, "type": kind, "source": "class", "data": _data(kind, asset, "")}


func read(path: String) -> Dictionary:
	var kind := destination_kind(path)
	if kind.is_empty() or not _valid_path.call(path) or record_type(path) != kind:
		return _failure("Choose a native audio record in its matching project folder.")
	var revision := FileAccess.get_sha256(path)
	var asset := ResourceLoader.load(path, TYPES[kind][0], ResourceLoader.CACHE_MODE_IGNORE)
	if asset == null or revision.is_empty():
		return _failure("Godot could not load the audio record.")
	if FileAccess.get_sha256(path) != revision:
		return _failure("The audio record changed while reading it. Reload and try again.")
	return _response(path, revision, kind, asset)


func save(path: String, revision: Variant, kind: Variant, data: Variant) -> Dictionary:
	if not kind is String or kind not in available_types() or destination_kind(path) != kind or not _valid_path.call(path) or not revision is String or not data is Dictionary:
		return _failure("Save needs a matching native audio record folder, a revision and a data object.")
	var before: Variant = null
	var asset: Resource
	if FileAccess.file_exists(path):
		var original := FileAccess.get_file_as_bytes(path)
		if original.is_empty() or _sha256.call(original) != revision:
			return _failure("The audio record changed on disk. Reload it before saving.")
		if record_type(path) != kind:
			return _failure("An existing file cannot be replaced with a different audio record type.")
		before = Marshalls.raw_to_base64(original)
		asset = ResourceLoader.load(path, TYPES[kind][0], ResourceLoader.CACHE_MODE_IGNORE)
	elif revision.is_empty():
		asset = ClassDB.instantiate(TYPES[kind][0]) as Resource
	else:
		return _failure("The audio record was removed. Reload it before saving.")
	if asset == null:
		return _failure("Godot could not load the audio record.")
	var error := _apply(kind, asset, data)
	if not error.is_empty():
		return _failure(error)
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return _failure("Godot could not create the audio record folder.")
	var staged: Dictionary = _stage.call(asset, path)
	if not staged.ok:
		return staged
	var stage_path: String = staged.path
	var saved := ResourceLoader.load(stage_path, TYPES[kind][0], ResourceLoader.CACHE_MODE_IGNORE)
	var bytes := FileAccess.get_file_as_bytes(stage_path)
	if saved == null or saved.get_class() != TYPES[kind][0] or bytes.is_empty():
		DirAccess.remove_absolute(stage_path)
		return _failure("Godot could not read back the staged audio record.")
	var saved_revision: String = _sha256.call(bytes)
	var receipt := ""
	if before == null:
		receipt = _creation_receipt.call(path, saved_revision)
		if not _write_bytes.call(receipt, kind.to_utf8_buffer()):
			if FileAccess.file_exists(receipt):
				DirAccess.remove_absolute(receipt)
			DirAccess.remove_absolute(stage_path)
			return _failure("Could not record this creation in the audio record history.")
	error = _commit.call(stage_path, path, revision)
	if not error.is_empty():
		DirAccess.remove_absolute(stage_path)
		if not receipt.is_empty():
			DirAccess.remove_absolute(receipt)
		return _failure(error)
	var response := _response(path, saved_revision, kind, saved)
	response.history = {"before": before, "after": Marshalls.raw_to_base64(bytes), "revision": saved_revision}
	return response


static func _response(path: String, revision: String, kind: String, asset: Resource) -> Dictionary:
	return {"ok": true, "type": kind, "path": path, "revision": revision, "data": _data(kind, asset, path)}


func _resolve(value: Variant, references: Array, current: Resource, index := -1) -> Dictionary:
	if value == "":
		return {"ok": true, "asset": null}
	if current != null and value == _reference_value(current, index):
		return {"ok": true, "asset": current}
	if value is String:
		for kind: String in references:
			var expected_class: String
			if kind == "Sound Clip" and SoundStore.is_clip_path(value):
				expected_class = "AudioStream"
			elif kind == SoundStore.TYPE_NAME and SoundStore.is_record_path(value) and SoundStore.record_type(value) == kind:
				expected_class = "AudioStreamRandomizer"
			elif kind in TYPES and _valid_path.call(value) and record_type(value) == kind:
				expected_class = TYPES[kind][0]
			else:
				continue
			var resource := ResourceLoader.load(value, expected_class)
			if resource != null:
				return {"ok": true, "asset": resource}
	return _failure("Choose an existing resource of the required audio type.")


func _apply(kind: String, asset: Resource, data: Dictionary) -> String:
	var name: Variant = data.get("name")
	var values: Variant = data.get("values")
	if not name is String or name.strip_edges().is_empty() or not values is Dictionary:
		return "Enter a display name and specify the audio record properties."
	for field in _schema(kind):
		var id: String = field.id
		if not values.has(id):
			return "Missing audio property: %s." % field.label
		var value: Variant = values[id]
		match field.kind:
			"resource":
				var result := _resolve(value, field.references, asset.get(id))
				if not result.ok:
					return "%s. %s" % [field.label, result.error]
				asset.set(id, result.asset)
			"weighted":
				var error := _apply_tracks(asset, value)
				if not error.is_empty():
					return error
			"bool":
				if not value is bool:
					return "%s requires an on or off value." % field.label
				asset.set(id, value)
			"bus":
				if not value is String or (not value.is_empty() and value != String(asset.get(id)) and
						AudioServer.get_bus_index(StringName(value)) < 0):
					return "Choose an audio bus from the project mixer."
				asset.set(id, StringName(value))
			"enum":
				if not _valid_number(value, 0.0, field.choices.size() - 1) or value != floorf(value):
					return "Choose a value for %s." % field.label
				asset.set(id, int(value))
			"int", "number":
				if not _valid_number(value, field.min, field.max) or (field.kind == "int" and value != floorf(value)):
					return "%s is outside its supported range." % field.label
				asset.set(id, int(value) if field.kind == "int" else float(value))
	if kind == MUSIC and asset.get("silence_max_seconds") < asset.get("silence_min_seconds"):
		return "Maximum silence must be at least minimum silence."
	if kind == LAYER:
		if asset.get("full_at") < asset.get("start_at"):
			return "The Full threshold must be at least the Start threshold."
		if asset.get("interval_max_seconds") < asset.get("interval_min_seconds"):
			return "The Maximum interval must be at least the Minimum interval."
	asset.resource_name = name.strip_edges()
	return ""


func _apply_tracks(asset: Resource, value: Variant) -> String:
	if not value is Array:
		return "Enter the music tracks and their weights."
	if value == _track_values(asset):
		return ""
	var previous: Array = asset.get("tracks")
	var tracks := Array([], TYPE_OBJECT, "WorldSoundDescriptor", null)
	var weights := PackedFloat32Array()
	for row: Variant in value:
		if not row is Dictionary or not _valid_number(row.get("weight"), 0.0, FLOAT_MAX):
			return "Each music track needs a nonnegative finite weight."
		var path: Variant = row.get("path")
		var original_index := -1
		if path is Dictionary and _valid_number(path.get("embedded"), 0, previous.size() - 1):
			original_index = int(path.embedded)
		var original: Resource = previous[original_index] if original_index >= 0 else null
		var result := _resolve(path, [DESCRIPTOR], original, original_index)
		if not result.ok:
			return result.error
		tracks.append(result.asset)
		weights.append(float(row.weight))
	asset.set("tracks", tracks)
	asset.set("weights", weights)
	return ""


static func _valid_number(value: Variant, minimum: float, maximum: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= minimum and float(value) <= maximum


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
