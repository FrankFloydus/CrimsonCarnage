@tool
extends RefCounted
## Reads a Viewer reference bundle into detached preview nodes.

const _MANIFEST_LIMIT := 256 * 1024
const _CLIP_LIMIT := 32 * 1024 * 1024
const _GLB_LIMIT := 128 * 1024 * 1024
const _ARCHIVE_LIMIT := 256 * 1024 * 1024
const _DIRECTORY_LIMIT := 64 * 1024
const _SAMPLE_LIMIT := 100000
const _TIME_TOLERANCE := 0.000001


## Load a reference entirely in memory. The caller owns the successful arm and weapon roots.
static func load_bundle(path: String) -> Dictionary:
	if not path.to_lower().ends_with(".vt2ref.zip"):
		return {"error": "Choose a Viewer .vt2ref.zip bundle."}
	var entries := _inspect_archive(path)
	if entries.is_empty():
		return {"error": "The reference ZIP directory is invalid or exceeds the supported bundle size."}
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		return {"error": "Could not open the visual reference bundle."}

	var manifest := _read_json(_read_entry(zip, entries, "manifest.json", _MANIFEST_LIMIT))
	if (
		_string(manifest.get("format")) != "vermintide_tweaker_visual_reference"
		or not _integer_in(manifest.get("version"), 1, 1)
		or _string(manifest.get("axes")) != "godot"
		or _string(manifest.get("distance_unit")) != "meter"
		or _string(manifest.get("time_unit")) != "second"
	):
		return {"error": "The reference manifest must be version 1 with Godot axes, meters, and seconds."}
	for field in ["clip", "arms", "weapon", "camera"]:
		if not manifest.get(field) is Dictionary:
			return {"error": "The reference manifest has no valid %s section." % field}

	var clip_info: Dictionary = manifest["clip"]
	var arms_info: Dictionary = manifest["arms"]
	var weapon_info: Dictionary = manifest["weapon"]
	var camera_info: Dictionary = manifest["camera"]
	var clip_name := _string(clip_info.get("name"))
	var clip_id := _string(clip_info.get("id"))
	var duration_value: Variant = clip_info.get("duration")
	var fps_value: Variant = clip_info.get("bake_fps")
	var count_value: Variant = clip_info.get("sample_count")
	if (
		clip_name.strip_edges().is_empty() or clip_id.strip_edges().is_empty()
		or not _number_in(duration_value, 0.001, 3600.0)
		or not _number_in(fps_value, 1.0, 120.0)
		or not _integer_in(count_value, 2, _SAMPLE_LIMIT)
		or not _integer_in(arms_info.get("animation_index"), 0, 0)
	):
		return {"error": "The visual reference clip or its timebase is invalid."}
	var duration := float(duration_value)
	var bake_fps := float(fps_value)
	var side := _string(weapon_info.get("socket"))
	var track := _string(camera_info.get("track"))
	var camera_transform: Variant = _read_transform(camera_info.get("first_sample_to_scene"))
	var attachment: Variant = _read_transform(weapon_info.get("to_socket"))
	if side not in ["right", "left"] or track != "camera" or camera_transform == null or attachment == null:
		return {"error": "The reference camera or weapon attachment is invalid."}

	var pack := _read_json(_read_entry(zip, entries, clip_info.get("asset"), _CLIP_LIMIT))
	if (
		_string(pack.get("format")) != "vermintide_tweaker_clips"
		or not _integer_in(pack.get("version"), 1, 1)
		or _string(pack.get("axes")) != "godot"
		or not pack.get("clips") is Array
	):
		return {"error": "The reference clip asset is not a version 1 Viewer track pack."}
	var clips: Array = pack["clips"]
	var index_value: Variant = clip_info.get("index")
	if not _integer_in(index_value, 0, clips.size() - 1) or not clips[int(index_value)] is Dictionary:
		return {"error": "The reference manifest points to a missing clip."}
	var clip: Dictionary = clips[int(index_value)]
	if (
		_string(clip.get("id")) != clip_id or _string(clip.get("name")) != clip_name
		or not _number_in(clip.get("duration"), duration - _TIME_TOLERANCE, duration + _TIME_TOLERANCE)
	):
		return {"error": "The reference clip does not match the manifest."}
	var samples := _read_samples(clip, track, side, int(count_value), duration)
	if samples.is_empty():
		return {"error": "The reference track samples do not match the manifest or contain invalid poses."}

	var arms := _decode_glb(_read_entry(zip, entries, arms_info.get("asset"), _GLB_LIMIT), bake_fps, true)
	if arms == null:
		return {"error": "Could not load the embedded first-person arms GLB."}
	var players := arms.find_children("*", "AnimationPlayer", true, false)
	var player := players[0] as AnimationPlayer if players.size() == 1 else null
	var names := player.get_animation_list() if player else PackedStringArray()
	if arms.find_children("*", "Skeleton3D", true, false).is_empty() or names.size() != 1:
		arms.free()
		return {"error": "The reference arms need a skinned rig and exactly one animation."}
	var animation := StringName(names[0])
	if absf(player.get_animation(animation).length - duration) > 0.001:
		arms.free()
		return {"error": "The reference arms animation length does not match the clip."}
	var weapon := _decode_glb(_read_entry(zip, entries, weapon_info.get("asset"), _GLB_LIMIT), bake_fps, false)
	if weapon == null:
		arms.free()
		return {"error": "Could not load the embedded weapon GLB."}

	samples.merge({
		"name": clip_name,
		"duration": duration,
		"weapon_socket": side,
		"first_camera_to_scene": camera_transform,
		"weapon_to_socket": attachment,
		"arms": arms,
		"weapon": weapon,
		"player": player,
		"animation": animation,
	})
	return samples


static func _inspect_archive(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var length := file.get_length()
	if length < 22 or length > _ARCHIVE_LIMIT:
		return {}
	# The end record carries 22 fixed bytes and an optional comment of at most 65,535 bytes.
	var tail_size := mini(length, 65557)
	file.seek(length - tail_size)
	var tail := file.get_buffer(tail_size)
	if tail.size() != tail_size:
		return {}
	var end := tail_size - 22
	while end >= 0:
		if tail.decode_u32(end) == 0x06054b50 and end + 22 + tail.decode_u16(end + 20) == tail_size:
			break
		end -= 1
	if end < 0:
		return {}
	var count := tail.decode_u16(end + 10)
	var directory_size := tail.decode_u32(end + 12)
	var directory_start := tail.decode_u32(end + 16)
	if (
		tail.decode_u16(end + 4) != 0 or tail.decode_u16(end + 6) != 0
		or tail.decode_u16(end + 8) != count or count < 4 or count > 16
		or directory_size > _DIRECTORY_LIMIT or directory_start + directory_size != length - tail_size + end
	):
		return {}
	file.seek(directory_start)
	var directory := file.get_buffer(directory_size)
	if directory.size() != directory_size:
		return {}

	# Bound decompression before passing any entry to ZIPReader.
	var entries := {}
	var offset := 0
	var expanded := 0
	for entry in count:
		if directory_size - offset < 46 or directory.decode_u32(offset) != 0x02014b50:
			return {}
		var method := directory.decode_u16(offset + 10)
		var packed_size := directory.decode_u32(offset + 20)
		var size := directory.decode_u32(offset + 24)
		var name_size := directory.decode_u16(offset + 28)
		var local_header := directory.decode_u32(offset + 42)
		var next := offset + 46 + name_size + directory.decode_u16(offset + 30) + directory.decode_u16(offset + 32)
		if (
			(directory.decode_u16(offset + 8) & 1) != 0 or directory.decode_u16(offset + 34) != 0
			or method not in [0, 8] or name_size == 0 or name_size > 1024 or next > directory_size
			or size <= 0 or size > _GLB_LIMIT or local_header + 30 + packed_size > directory_start
		):
			return {}
		var name := directory.slice(offset + 46, offset + 46 + name_size).get_string_from_utf8()
		expanded += size
		if name.to_utf8_buffer().size() != name_size or not _valid_entry_name(name) or entries.has(name):
			return {}
		if expanded > _ARCHIVE_LIMIT:
			return {}
		entries[name] = size
		offset = next
	return entries if offset == directory_size else {}


static func _valid_entry_name(name: String) -> bool:
	if name.contains(":") or name.contains("\\"):
		return false
	for index in name.length():
		var code := name.unicode_at(index)
		if code < 32 or code == 127:
			return false
	for part in name.split("/"):
		if part in ["", ".", ".."]:
			return false
	return true


static func _read_entry(zip: ZIPReader, entries: Dictionary, path: Variant, limit: int) -> PackedByteArray:
	if not path is String or not entries.has(path):
		return PackedByteArray()
	var size: int = entries[path]
	if size > limit:
		return PackedByteArray()
	var bytes := zip.read_file(path, true)
	return bytes if bytes.size() == size else PackedByteArray()


static func _read_json(bytes: PackedByteArray) -> Dictionary:
	var json := JSON.new()
	if json.parse(bytes.get_string_from_utf8()) != OK or not json.data is Dictionary:
		return {}
	return json.data


static func _string(value: Variant) -> String:
	return value if value is String else ""


static func _number_in(value: Variant, minimum: float, maximum: float) -> bool:
	return (value is float or value is int) and is_finite(float(value)) and value >= minimum and value <= maximum


static func _integer_in(value: Variant, minimum: int, maximum: int) -> bool:
	return _number_in(value, minimum, maximum) and float(value) == floorf(float(value))


static func _read_transform(value: Variant) -> Variant:
	if not value is Array or value.size() != 12:
		return null
	for component in value:
		if not (component is float or component is int) or not is_finite(float(component)):
			return null
	var pose := Transform3D(
		Vector3(value[0], value[1], value[2]),
		Vector3(value[3], value[4], value[5]),
		Vector3(value[6], value[7], value[8]),
		Vector3(value[9], value[10], value[11]),
	)
	var determinant := pose.basis.determinant()
	return pose if pose.is_finite() and is_finite(determinant) and determinant > 0.0 else null


static func _read_samples(clip: Dictionary, track: String, side: String, count: int, duration: float) -> Dictionary:
	var sockets: Variant = clip.get("sockets")
	if not sockets is Dictionary:
		return {}
	var source_times: Variant = clip.get("times")
	var source_camera: Variant = clip.get(track)
	var socket_tracks := {}
	for socket_side in ["right", "left"]:
		var samples := _read_socket_track(sockets.get(socket_side), count)
		if not samples.is_empty():
			socket_tracks[socket_side] = samples
	if not socket_tracks.has(side):
		return {}
	for values in [source_times, source_camera]:
		if not values is Array or values.size() != count:
			return {}
	var times := PackedFloat64Array()
	times.resize(count)
	var camera_samples: Array[Transform3D] = []
	camera_samples.resize(count)
	var previous := -1.0
	for index in count:
		var seconds: Variant = source_times[index]
		var camera: Variant = _read_transform(source_camera[index])
		if (
			not _number_in(seconds, 0.0, duration + _TIME_TOLERANCE)
			or seconds <= previous or camera == null
		):
			return {}
		times[index] = seconds
		camera_samples[index] = camera
		previous = seconds
	if times[0] != 0.0 or absf(times[-1] - duration) > _TIME_TOLERANCE or times[-2] >= duration:
		return {}
	times[-1] = duration
	return {"times": times, "camera_samples": camera_samples, "socket_tracks": socket_tracks}


static func _read_socket_track(values: Variant, count: int) -> Array[Transform3D]:
	if not values is Array or values.size() != count:
		return []
	var samples: Array[Transform3D] = []
	samples.resize(count)
	for index in count:
		var pose: Variant = _read_transform(values[index])
		if pose == null:
			return []
		samples[index] = pose
	return samples


static func _validate_glb(bytes: PackedByteArray, arms: bool) -> bool:
	if bytes.size() < 20:
		return false
	var json_size := bytes.decode_u32(12)
	if (
		bytes.decode_u32(0) != 0x46546c67 or bytes.decode_u32(4) != 2
		or bytes.decode_u32(8) != bytes.size() or bytes.decode_u32(16) != 0x4e4f534a
		or json_size == 0 or json_size > mini(bytes.size() - 20, 8 * 1024 * 1024)
	):
		return false
	var data := _read_json(bytes.slice(20, 20 + json_size))
	if data.is_empty() or data.has("cameras"):
		return false
	for key in ["buffers", "images"]:
		var resources: Variant = data.get(key, [])
		if not resources is Array:
			return false
		for resource in resources:
			if not resource is Dictionary or resource.has("uri"):
				return false
	var animations: Variant = data.get("animations", [])
	var skins: Variant = data.get("skins", [])
	return (
		animations is Array and animations.size() == (1 if arms else 0)
		and skins is Array and skins.is_empty() != arms
	)


static func _decode_glb(bytes: PackedByteArray, bake_fps: float, arms: bool) -> Node3D:
	if not _validate_glb(bytes, arms):
		return null
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if document.append_from_buffer(bytes, "", state) != OK:
		return null
	var node := document.generate_scene(state, bake_fps, false, false)
	var root := node as Node3D
	if root == null or not root.find_children("*", "Camera3D", true, false).is_empty() or not _convert_editor_meshes(root):
		if node:
			node.free()
		return null
	return root


static func _convert_editor_meshes(root: Node3D) -> bool:
	# Godot's editor leaves generated GLTF mesh nodes in their import form.
	for child in root.find_children("*", "ImporterMeshInstance3D", true, false):
		var imported := child as ImporterMeshInstance3D
		if imported.mesh == null:
			return false
		var mesh := imported.mesh.get_mesh()
		if mesh == null:
			return false
		var instance := MeshInstance3D.new()
		instance.name = imported.name
		instance.transform = imported.transform
		instance.visible = imported.visible
		instance.layers = imported.layer_mask
		instance.mesh = mesh
		instance.skin = imported.skin
		instance.skeleton = imported.skeleton_path
		imported.replace_by(instance)
		imported.free()
	return root is MeshInstance3D or not root.find_children("*", "MeshInstance3D", true, false).is_empty()
