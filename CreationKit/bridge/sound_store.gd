extends RefCounted

const ROOT := "res://data/audio/descriptors/"
const TYPE_NAME := "Sound Descriptor"
const CLIP_EXTENSIONS := {"wav": "AudioStreamWAV", "ogg": "AudioStreamOggVorbis", "mp3": "AudioStreamMP3"}
const CLIP_ROOTS := ["res://data/audio/clips", "res://addons/dynamic_sky/audio/clips"]

var _stage: Callable
var _commit: Callable
var _creation_receipt: Callable


func _init(stage: Callable, commit: Callable, creation_receipt: Callable = Callable()) -> void:
	_stage = stage
	_commit = commit
	_creation_receipt = creation_receipt


static func is_record_path(path: String) -> bool:
	return path.begins_with(ROOT) and path.ends_with(".tres") and _is_resource_path(path)


static func record_type(path: String) -> String:
	return TYPE_NAME if ResourceLoader.get_resource_type(path) == "AudioStreamRandomizer" else ""


func catalog(query: String = "") -> Dictionary:
	var records: Array[Dictionary] = []
	for path in _files_in(ROOT, PackedStringArray(["tres"])):
		if not is_record_path(path) or record_type(path).is_empty():
			continue
		var asset := ResourceLoader.load(path, "AudioStreamRandomizer", ResourceLoader.CACHE_MODE_IGNORE) as AudioStreamRandomizer
		if asset == null:
			continue
		var name := _display_name(asset, path)
		if query.is_empty() or name.containsn(query) or path.containsn(query):
			records.append({"type": TYPE_NAME, "name": name, "path": path})
	records.sort_custom(_name_precedes)
	return {"ok": true, "records": records}


func clip_catalog(query: String = "") -> Dictionary:
	var clips: Array[Dictionary] = []
	var extensions := PackedStringArray(CLIP_EXTENSIONS.keys())
	for root: String in CLIP_ROOTS:
		if not _is_resource_path(root):
			continue
		for path in _files_in(root, extensions):
			var name := path.get_file().get_basename().capitalize()
			if (query.is_empty() or name.containsn(query) or path.containsn(query)) and _is_clip(path):
				clips.append({"name": name, "path": path})
	clips.sort_custom(_name_precedes)
	return {"ok": true, "clips": clips}


func new_record() -> Dictionary:
	return {"ok": true, "type": TYPE_NAME, "data": _data(AudioStreamRandomizer.new(), "")}


func read(path: String) -> Dictionary:
	if not is_record_path(path) or not FileAccess.file_exists(path) or record_type(path).is_empty():
		return _failure("Choose a Sound Descriptor inside the audio descriptors folder.")
	var revision := FileAccess.get_sha256(path)
	var asset := ResourceLoader.load(path, "AudioStreamRandomizer", ResourceLoader.CACHE_MODE_IGNORE) as AudioStreamRandomizer
	if asset == null or revision.is_empty():
		return _failure("Godot could not load the Sound Descriptor.")
	if FileAccess.get_sha256(path) != revision:
		return _failure("The Sound Descriptor changed while reading it. Reload and try again.")
	return _record(path, revision, asset)


func save(path: String, revision: Variant, data: Variant) -> Dictionary:
	if not is_record_path(path) or not revision is String or not data is Dictionary:
		return _failure("A Sound Descriptor save needs a valid path, revision, and data object.")
	var exists := FileAccess.file_exists(path)
	var before: Variant = null
	var asset: AudioStreamRandomizer
	if exists:
		var original := FileAccess.get_file_as_bytes(path)
		if original.is_empty() or _sha256(original) != revision:
			return _failure("The Sound Descriptor has changed on disk. Reload it before saving.")
		before = Marshalls.raw_to_base64(original)
		if record_type(path).is_empty():
			return _failure("The selected file is not a Sound Descriptor.")
		asset = ResourceLoader.load(path, "AudioStreamRandomizer", ResourceLoader.CACHE_MODE_IGNORE) as AudioStreamRandomizer
		if asset == null:
			return _failure("Godot could not load the existing Sound Descriptor.")
	else:
		if not revision.is_empty():
			return _failure("The Sound Descriptor has changed on disk. Reload it before saving.")
		asset = AudioStreamRandomizer.new()

	var validation_error := _apply_data(asset, data)
	if not validation_error.is_empty():
		return _failure(validation_error)
	var result := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if result != OK:
		return _failure("Godot could not create the audio descriptors folder: %s" % error_string(result))
	var staged: Dictionary = _stage.call(asset, path)
	if not staged.ok:
		return staged
	var stage_path: String = staged.path
	var saved := ResourceLoader.load(stage_path, "AudioStreamRandomizer", ResourceLoader.CACHE_MODE_IGNORE) as AudioStreamRandomizer
	var after := FileAccess.get_file_as_bytes(stage_path)
	if saved == null or after.is_empty() or saved.streams_count != asset.streams_count:
		DirAccess.remove_absolute(stage_path)
		return _failure("Godot could not read back the staged Sound Descriptor.")
	var after_revision := _sha256(after)
	var receipt := ""
	if not exists and _creation_receipt.is_valid():
		receipt = _creation_receipt.call(path, after_revision)
		var file := FileAccess.open(receipt, FileAccess.WRITE)
		if file == null:
			DirAccess.remove_absolute(stage_path)
			return _failure("Could not record this creation in the Sound Descriptor history.")
		file.store_string(TYPE_NAME)
		file.flush()
		var receipt_error := file.get_error()
		file.close()
		if receipt_error != OK:
			DirAccess.remove_absolute(receipt)
			DirAccess.remove_absolute(stage_path)
			return _failure("Could not record this creation in the Sound Descriptor history.")
	var commit_error: String = _commit.call(stage_path, path, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(stage_path)
		if not receipt.is_empty():
			DirAccess.remove_absolute(receipt)
		return _failure(commit_error)
	var response := _record(path, after_revision, saved)
	response.history = {"before": before, "after": Marshalls.raw_to_base64(after), "revision": after_revision}
	return response


static func _apply_data(asset: AudioStreamRandomizer, data: Dictionary) -> String:
	var name: Variant = data.get("name")
	if not name is String or name.strip_edges().is_empty():
		return "Enter a Sound Descriptor name."
	var mode: Variant = data.get("playback_mode")
	if not _is_number(mode, 0.0, 2.0) or float(mode) != floorf(float(mode)):
		return "Choose a playback mode."
	var pitch: Variant = data.get("random_pitch_semitones")
	if not _is_number(pitch, 0.0, 120.0):
		return "Pitch variation must be between 0 and 120 semitones."
	var volume: Variant = data.get("random_volume_offset_db")
	if not _is_number(volume, 0.0, 40.0):
		return "Volume variation must be between 0 and 40 dB."
	var streams: Variant = data.get("streams")
	if not streams is Array or streams.is_empty():
		return "Choose at least one source audio clip."
	asset.resource_name = name.strip_edges()
	asset.playback_mode = int(mode) as AudioStreamRandomizer.PlaybackMode
	asset.random_pitch_semitones = float(pitch)
	asset.random_volume_offset_db = float(volume)
	asset.streams_count = 0
	var positive_weight := false
	for row in streams:
		if not row is Dictionary:
			return "Each stream must contain an audio clip and a weight."
		var clip_path: Variant = row.get("path")
		if not clip_path is String or not _is_clip(clip_path):
			return "Choose an imported project WAV, OGG, or MP3 clip."
		var weight: Variant = row.get("weight")
		if not _is_number(weight, 0.0, 3.402823466e38):
			return "Clip weights must be finite and at least zero."
		var clip := ResourceLoader.load(clip_path, "AudioStream") as AudioStream
		if clip == null:
			return "Godot could not load the audio clip %s." % clip_path
		asset.add_stream(-1, clip, float(weight))
		positive_weight = positive_weight or asset.get_stream_probability_weight(asset.streams_count - 1) > 0.0
	if asset.playback_mode != AudioStreamRandomizer.PLAYBACK_SEQUENTIAL and not positive_weight:
		return "Random playback needs at least one clip with a positive weight."
	return ""


static func _files_in(folder: String, extensions: PackedStringArray) -> PackedStringArray:
	var paths := PackedStringArray()
	var pending := PackedStringArray([folder])
	while not pending.is_empty():
		var path := pending[pending.size() - 1]
		pending.resize(pending.size() - 1)
		var directory := DirAccess.open(path)
		if directory == null or directory.file_exists(".gdignore"):
			continue
		for file in directory.get_files():
			if not file.begins_with(".") and not directory.is_link(file) and file.get_extension().to_lower() in extensions:
				paths.append(path.path_join(file))
		for child in directory.get_directories():
			if not child.begins_with(".") and not directory.is_link(child):
				pending.append(path.path_join(child))
	return paths


static func _is_resource_path(path: String) -> bool:
	if not path.begins_with("res://") or path != path.simplify_path():
		return false
	var root := DirAccess.open("res://")
	if root == null:
		return false
	var current := ""
	for part in path.trim_prefix("res://").split("/"):
		if part.is_empty() or part.begins_with(".") or part.ends_with(".") or part.ends_with(" ") or part != part.validate_filename():
			return false
		current = current.path_join(part)
		if root.is_link(current):
			return false
	return true


static func _is_clip(path: String) -> bool:
	var type: String = CLIP_EXTENSIONS.get(path.get_extension().to_lower(), "")
	return not type.is_empty() and _is_resource_path(path) and FileAccess.file_exists(path) and ResourceLoader.get_resource_type(path) == type


static func is_clip_path(path: String) -> bool:
	return _is_clip(path)


static func _display_name(asset: AudioStreamRandomizer, path: String) -> String:
	return asset.resource_name if not asset.resource_name.is_empty() else path.get_file().get_basename().capitalize()


static func _data(asset: AudioStreamRandomizer, path: String) -> Dictionary:
	var streams: Array[Dictionary] = []
	for index in asset.streams_count:
		var clip := asset.get_stream(index)
		streams.append({"path": clip.resource_path if clip != null else "", "weight": asset.get_stream_probability_weight(index)})
	return {
		"name": _display_name(asset, path),
		"playback_mode": asset.playback_mode,
		"random_pitch_semitones": asset.random_pitch_semitones,
		"random_volume_offset_db": asset.random_volume_offset_db,
		"streams": streams,
	}


static func _record(path: String, revision: String, asset: AudioStreamRandomizer) -> Dictionary:
	return {"ok": true, "type": TYPE_NAME, "path": path, "revision": revision, "data": _data(asset, path)}


static func _name_precedes(a: Dictionary, b: Dictionary) -> bool:
	var comparison := String(a.name).naturalnocasecmp_to(b.name)
	return comparison < 0 if comparison != 0 else String(a.path).naturalnocasecmp_to(b.path) < 0


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _is_number(value: Variant, minimum: float, maximum: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= minimum and float(value) <= maximum


static func _sha256(bytes: PackedByteArray) -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(bytes)
	return digest.finish().hex_encode()
