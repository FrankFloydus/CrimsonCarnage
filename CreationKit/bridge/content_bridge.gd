extends SceneTree

const ModelMaterialSlots := preload("model_material_slots.gd")
const MaterialStore = preload("material_store.gd")
const AutoMaterialStore := preload("auto_material_store.gd")
const MaterialBinaryHeader = preload("material_binary_header.gd")
const EnvironmentStore := preload("environment_store.gd")
const ArtCatalog = preload("art_catalog.gd")
const RecordUsage = preload("record_usage.gd")
const TerrainCatalog = preload("terrain_catalog.gd")

const SoundStore = preload("sound_store.gd")
const AudioRecordStore = preload("audio_record_store.gd")
const ProjectChecks = preload("project_checks.gd")
const PublishedModels = preload("published_models.gd")
const StaticCollision = preload("static_collision.gd")
const AssetPublication := preload("res://addons/creation_kit_sync/publication.gd")
const PRESETS := "res://addons/dynamic_sky/presets/"
const STAGING := "res://.godot/creation_kit"
const LIVE_WEATHER_FOLDER := STAGING + "/live_weather"
const AUTHORED_DEFAULTS := "res://data/creation_kit/defaults/"
const SEASON_FIELDS: Array[String] = [
	"spring_weather", "summer_weather", "autumn_weather", "winter_weather",
]
const FIELDS := {
	"automatic_weather_enabled": TYPE_BOOL,
	"schedule": TYPE_INT,
	"minimum_interval": TYPE_FLOAT,
	"maximum_interval": TYPE_FLOAT,
	"blend_seconds": TYPE_FLOAT,
	"season_mode": TYPE_INT,
	"season": TYPE_INT,
	"manual_season_blend": TYPE_FLOAT,
}
const WEATHER_GROUPS := {
	"general": {
		"label": "General",
		"fields": {
			"temperature_offset": {"label": "Temperature offset", "min": -70.0, "max": 70.0, "step": 0.1, "suffix": " °C", "tooltip": "Air-temperature change from the clear-condition cycle."},
			"sky_modifier": {"label": "Sky modifier", "kind": "resource", "tooltip": "Choose a project Dynamic Sky modifier and its color settings, or clear the assignment."},
		},
	},
	"clouds": {
		"label": "Clouds",
		"class": "DynamicSkyWeatherClouds",
		"fields": {
			"cloud_coverage": {"label": "Cloud coverage", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Cloud coverage, from a clear sky to a continuous cloud layer."},
			"daylight_cloud_transport": {"label": "Daylight cloud transport", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Blends calibrated atmosphere scattering and material emission into daylight volumetric clouds."},
		},
	},
	"fog": {
		"label": "Fog",
		"class": "DynamicSkyWeatherFog",
		"fields": {
			"fog_density": {"label": "Density", "min": 0.0, "step": 0.0001, "tooltip": "Exponential distance fog density. Zero disables distance fog."},
			"fog_height_falloff": {"label": "Height falloff", "min": 0.0, "step": 0.000001, "suffix": " m⁻¹", "tooltip": "Vertical extinction falloff for integrated height fog. Zero gives uniform density with altitude."},
			"fog_start_distance": {"label": "Start distance", "min": 0.0, "step": 0.01, "suffix": " m", "tooltip": "Fog-free distance along each camera ray before integrated height fog begins."},
			"fog_amount": {"label": "Atmospheric fog", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Normalized weather fog strength for atmospheric effects. Distance visibility uses the separate density."},
		},
	},
	"rain_module": {
		"label": "Rain",
		"class": "DynamicSkyWeatherRain",
		"fields": {
			"rain": {"label": "Intensity", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Rain emission as a fraction of the configured emitter maximum."},
			"rain_dust_wash": {"label": "Dust wash multiplier", "min": 0.0, "max": 2.0, "step": 0.01, "tooltip": "Multiplier for rain's removal of deposited dust."},
		},
	},
	"snow_module": {
		"label": "Snow",
		"class": "DynamicSkyWeatherSnow",
		"fields": {
			"snow": {"label": "Intensity", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Snow emission as a fraction of the configured emitter maximum."},
			"snow_coverage_limit": {"label": "Coverage limit", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Maximum cover this weather can build on a bare surface. Existing snow melts according to temperature."},
		},
	},
	"dust_module": {
		"label": "Dust",
		"class": "DynamicSkyWeatherDust",
		"fields": {
			"dust": {"label": "Concentration", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Airborne dust as a fraction of the configured emitter maximum."},
		},
	},
	"wind_module": {
		"label": "Wind",
		"class": "DynamicSkyWeatherWind",
		"fields": {
			"wind": {"label": "Horizontal velocity", "kind": "vector2", "step": 0.1, "suffix": " m/s", "tooltip": "Wind velocity along world X and Z."},
			"gustiness": {"label": "Gustiness", "min": 0.0, "max": 1.0, "step": 0.01, "tooltip": "Local variation around the horizontal wind velocity."},
		},
	},
	"lightning": {
		"label": "Lightning",
		"class": "DynamicSkyWeatherLightning",
		"fields": {
			"lightning_rate": {"label": "Visible strike rate", "min": 0.0, "max": 12.0, "step": 0.1, "suffix": " / min", "tooltip": "Mean number of automatic lightning events with a visible channel per real minute."},
			"sheet_lightning_rate": {"label": "Sheet lightning rate", "min": 0.0, "max": 12.0, "step": 0.1, "suffix": " / min", "tooltip": "Mean number of obscured cloud flashes with delayed thunder per real minute."},
		},
	},
}

# Godot's Windows directory rename removes an existing destination before moving
# the source. Use Windows file replacement for the staged native resource instead.
const COMMIT_WINDOWS := """
$ErrorActionPreference = 'Stop'
$source = $env:CREATION_KIT_COMMIT_SOURCE
$target = $env:CREATION_KIT_COMMIT_TARGET
$revision = $env:CREATION_KIT_COMMIT_REVISION
$remove = $env:CREATION_KIT_COMMIT_REMOVE -eq '1'
$sha = [System.Security.Cryptography.SHA256]::Create()
$mutex = $null
$locked = $false
try {
	$canonical = [System.IO.Path]::GetFullPath($target).ToUpperInvariant()
	$mutexHash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($canonical))
	$mutexName = 'CreationKit.Content.' + [System.BitConverter]::ToString($mutexHash)
	$mutex = [System.Threading.Mutex]::new($false, $mutexName)
	try {
		$locked = $mutex.WaitOne(3000)
	} catch [System.Threading.AbandonedMutexException] {
		$locked = $true
	}
	if (!$locked) {
		[Console]::WriteLine('The preset is currently being saved. Try again. ' + $target)
		exit 2
	}
	# A reader may briefly deny replacement. Keep the mutex while waiting,
	# but recheck the revision on every attempt since external writers do not.
	$delays = @(50, 100, 200, 400, 800, 800)
	for ($attempt = 0; ; $attempt++) {
		try {
			if ($revision.Length -eq 0) {
				[System.IO.File]::Move($source, $target)
				break
			}
			$bytes = $sha.ComputeHash([System.IO.File]::ReadAllBytes($target))
			$hash = [System.BitConverter]::ToString($bytes).Replace('-', '')
			if ($hash -ne $revision) {
				[Console]::WriteLine('The preset has changed on disk. Reload it before saving. ' + $target)
				exit 2
			}
			if ($remove) {
				[System.IO.File]::Move($target, $source)
				break
			}
			$backup = $source + '.previous'
			[System.IO.File]::Replace($source, $target, $backup)
			try {
				[System.IO.File]::Delete($backup)
			} catch {
				# The prior revision can remain in the ignored staging folder.
			}
			break
		} catch {
			$cause = $_.Exception.GetBaseException()
			# ERROR_SHARING_VIOLATION or ERROR_LOCK_VIOLATION only.
			if ($cause -isnot [System.IO.IOException] -or ($cause.HResult -band 65535) -notin 32, 33) {
				throw
			}
			if ($attempt -ge $delays.Length) {
				[Console]::WriteLine('File still in use. Close the application holding it and retry the save. ' + $target)
				exit 1
			}
			Start-Sleep -Milliseconds $delays[$attempt]
		}
	}
} catch {
	[Console]::WriteLine($_.Exception.GetBaseException().Message + ' ' + $target)
	exit 1
} finally {
	if ($locked) {
		$mutex.ReleaseMutex()
	}
	if ($null -ne $mutex) {
		$mutex.Dispose()
	}
	$sha.Dispose()
}
"""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Usage: content_bridge.gd -- <request.json> <response.json>")
		quit(2)
		return

	var response := _dispatch(args[0])
	var file := FileAccess.open(args[1], FileAccess.WRITE)
	if file == null:
		printerr("Cannot open the Creation Kit response file.")
		quit(2)
		return
	file.store_string(JSON.stringify(response))
	file.close()
	quit(0 if response.ok else 1)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


func _dispatch(filename: String) -> Dictionary:
	# This worker exits after one request. Preserve embedded source pixels across re-saves.
	PortableCompressedTexture2D.set_keep_all_compressed_buffers(true)
	var file := FileAccess.open(filename, FileAccess.READ)
	if file == null:
		return _failure("Cannot open the Creation Kit request.")
	var request: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not request is Dictionary:
		return _failure("Expected a JSON request object.")

	match request.get("action"):
		"layer_material_context":
			var path := str(request.get("path", ""))
			if not path.begins_with(ModelMaterialSlots.LAYER_MATERIAL_ROOT + "/") or path.simplify_path() != path:
				return _failure("Choose a generated layer material.")
			var material := MaterialStore._load_material(path)
			if not material or not material.has_meta(&"_dread_layer_model") or not material.has_meta(&"_dread_layer_slot"):
				return _failure("This material has no preview model or surface.")
			var model := str(material.get_meta(&"_dread_layer_model"))
			var slot := str(material.get_meta(&"_dread_layer_slot"))
			var source := ModelMaterialSlots.new(_replace_staged_file).read(model)
			if not source.ok:
				return source
			for row in source.slots:
				if row.id == slot and row.layer_material == path:
					return {"ok": true, "model": model, "slot": slot, "base": row.material_path}
			return _failure("This material is no longer assigned to the original surface.")
		"material_batch_item":
			return preload("material_batch.gd").run(request, _stage_material, _replace_staged_file)
		"foliage_atlas":
			return preload("foliage_atlas.gd").publish(request)
		"model_material_slots_read":
			return ModelMaterialSlots.new(_replace_staged_file).read(request.get("path"))
		"model_stack_export":
			return ModelMaterialSlots.export_maps(request)
		"model_stack_save":
			return ModelMaterialSlots.new(_replace_staged_file).save_stack(request)
		"model_material_slots_save":
			return ModelMaterialSlots.new(_replace_staged_file).save(request.get("path"), request.get("revision"), request.get("overrides"))
		"material_read":
			return MaterialStore.new(_stage_material, _replace_staged_file).read(request.get("path", ""), request.get("albedo", ""), request.get("surface", {}))
		"material_save":
			return MaterialStore.new(_stage_material, _replace_staged_file).save(request.get("path", ""), request.get("revision", ""), request.get("data"))
		"environment":
			return EnvironmentStore.dispatch(request, _replace_staged_file)
		"catalog":
			if request.has("saved_images"):
				_notify_exported_images(request.saved_images)
			return _catalog()
		"static_collision_read":
			return StaticCollision.new(_replace_staged_file).read(request.get("path"))
		"static_collision_save":
			return StaticCollision.new(_replace_staged_file).save(request.get("path"), request.get("revision"),
					request.get("operation"), request.get("shape", "box"))
		"validate_project":
			return ProjectChecks.new().run(request.get("check", "all"), _catalog)
		"new_auto_material":
			return AutoMaterialStore.new_record()
		"new_weather":
			return {"ok": true, "type": "Weather", "data": {"name": "", "groups": _weather_groups(DynamicSkyWeather.new())}}
		"new_sound":
			return _sound_store().new_record()
		"defaults":
			return _defaults(request.get("path", ""), request.get("type"))
		"duplicate":
			return _duplicate_record(request.get("source"), request.get("type"))
		"use_info":
			return _use_info(request.get("path"))
		"delete":
			return _delete_record(request.get("path"), request.get("type"), request.get("revision"))
		"validate_imports":
			return _validate_imports(request.get("paths"), request.get("type"))
		"read", "save", "restore":
			var path: Variant = request.get("path")
			if request.action == "read" and request.get("type") == AutoMaterialStore.TYPE_NAME and path == "":
				return AutoMaterialStore.new_record()
			if not path is String or (not _is_editable_record_path(path) and
					not (request.action == "restore" and _is_material_record_path(path))):
				return _failure("Choose a supported project record.")
			if request.action == "read":
				return _read_editable(path)
			if request.action == "restore":
				if not request.has("snapshot"):
					return _failure("Select a preset snapshot to restore.")
				return _restore(path, request.get("revision"), request.snapshot)
			var authored_path := _authored_defaults_path(path)
			var first: Dictionary = {}
			if not FileAccess.file_exists(_stock_defaults_path(path)) and not FileAccess.file_exists(authored_path) and FileAccess.file_exists(path):
				var opening := _read_editable(path)
				if opening.ok:
					first = opening.data
			var saved := _save_editable(path, request.get("revision"), request.get("data"), request.get("type", "Climate"))
			if saved.ok and not FileAccess.file_exists(_stock_defaults_path(path)) and not FileAccess.file_exists(authored_path):
				var warning := _remember_defaults(path, saved.type, saved.data if first.is_empty() else first)
				if not warning.is_empty():
					saved.defaults_warning = warning
			return saved
		_:
			return _failure("Unknown Creation Kit action.")


func _sound_store():
	return SoundStore.new(_stage, _commit, _creation_receipt)


func _audio_record_store():
	return AudioRecordStore.new(_is_project_resource_path, _stage, _commit, _creation_receipt, _write_bytes, _sha256)


func _is_editable_record_path(path: String) -> bool:
	return _is_project_resource_path(path) and (_is_preset_path(path) or AutoMaterialStore.is_record_path(path) or SoundStore.is_record_path(path) or not AudioRecordStore.destination_kind(path).is_empty())


func _is_material_record_path(path: String) -> bool:
	return MaterialStore._project_path(path) and path.get_extension().to_lower() in ["tres", "res", "material"]


func _material_kind(path: String) -> String:
	var type := ResourceLoader.get_resource_type(path)
	if type.is_empty() or not ClassDB.is_parent_class(type, &"Material"):
		return ""
	return "Material"


func _history_kind(path: String) -> String:
	var kind := _record_kind(path)
	return _material_kind(path) if kind.is_empty() else kind


func _duplicate_record(source: Variant, kind: Variant) -> Dictionary:
	if not source is String or not kind is String:
		return _failure("Select a project record to duplicate.")
	var is_material: bool = kind == "Material"
	if is_material:
		if not _is_material_record_path(source) or _material_kind(source) != kind:
			return _failure("The selected source is not an editable material of this type.")
	elif not _is_editable_record_path(source) or _record_kind(source) != kind:
		return _failure("The selected source is not a supported record of this type.")

	var revision := FileAccess.get_sha256(source)
	var original := ResourceLoader.load(source, "", ResourceLoader.CACHE_MODE_IGNORE)
	if original == null or revision.is_empty():
		return _failure("Godot could not load the source record.")
	var duplicate := original.duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL)
	if duplicate == null:
		return _failure("Godot could not duplicate this resource.")
	var stem := String(source.get_file().get_basename()).to_snake_case().replace("-", "_")
	stem = RegEx.create_from_string("[^a-z0-9_]+").sub(stem, "_", true).strip_edges().left(90)
	if stem.strip_edges().is_empty():
		stem = "record"
	var folder: String = source.get_base_dir()
	var extension: String = source.get_extension().to_lower()
	var copy_index := 1
	var target := folder.path_join(stem + "_copy." + extension)
	while FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(_authored_defaults_path(target)):
		copy_index += 1
		target = folder.path_join("%s_copy_%02d.%s" % [stem, copy_index, extension])
	if not _kind_matches_destination(kind, target):
		return _failure("The duplicate destination is outside the supported folders.")

	var original_name := _record_name(original, source)
	duplicate.resource_name = original_name + " Copy" if copy_index == 1 else "%s Copy %02d" % [original_name, copy_index]
	var staged := _stage_material(duplicate, target, source) if is_material else _stage(duplicate, target)
	if not staged.ok:
		return staged

	var stage_path: String = staged.path
	var bytes := FileAccess.get_file_as_bytes(stage_path)
	if bytes.is_empty() or _history_kind(stage_path) != kind or FileAccess.get_sha256(source) != revision \
			or (kind == AutoMaterialStore.TYPE_NAME and not _read(stage_path).ok):
		DirAccess.remove_absolute(stage_path)
		return _failure("The source changed during duplication or Godot could not verify the copied record.")
	var copied_revision := _sha256(bytes)
	var receipt := _creation_receipt(target, copied_revision)
	if not _write_bytes(receipt, kind.to_utf8_buffer()):
		DirAccess.remove_absolute(stage_path)
		return _failure("The duplicate could not be registered for undo.")
	var commit_error := _replace_staged_file(stage_path, target, "")
	if not commit_error.is_empty():
		DirAccess.remove_absolute(stage_path)
		DirAccess.remove_absolute(receipt)
		return _failure(commit_error)
	return {"ok": true, "path": target, "revision": copied_revision, "snapshot": Marshalls.raw_to_base64(bytes)}


func _use_info(path: Variant) -> Dictionary:
	if not path is String or not MaterialStore._project_path(path) or not FileAccess.file_exists(path):
		return _failure("Select an existing project asset.")
	var kind := _history_kind(path)
	var protected := not _kind_matches_destination(kind, path) or FileAccess.file_exists(_stock_defaults_path(path))
	var owners := RecordUsage.find(path)
	if kind == AutoMaterialStore.TYPE_NAME and not owners.is_empty():
		protected = true
	var terrain_owners: Array[Dictionary] = []
	if kind == "Material":
		var report := TerrainCatalog.material_owners(path, owners)
		if not report.ok:
			return report
		terrain_owners = report.layers
		# The report is for authors. Delete and history still check all dependencies.
		protected = protected or not owners.is_empty()
		owners = owners.filter(func(owner: String) -> bool: return not RecordUsage.is_terrain_bake(owner))
	return {"ok": true, "owners": owners, "model_owners": RecordUsage.published_models(path, owners),
		"terrain_owners": terrain_owners, "revision": FileAccess.get_sha256(path), "deletable": not protected}


func _delete_record(path: Variant, kind: Variant, revision: Variant) -> Dictionary:
	if not path is String or not kind is String or not revision is String or revision.is_empty():
		return _failure("Select a saved record to delete.")
	if not _kind_matches_destination(kind, path) or not FileAccess.file_exists(path) or kind != _history_kind(path):
		return _failure("Only editable native records can be deleted here.")
	if FileAccess.file_exists(_stock_defaults_path(path)):
		return _failure("This record is part of the factory presets.")
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty() or _sha256(bytes) != revision:
		return _failure("The record changed on disk. Reload it before deleting.")
	var owners := RecordUsage.find(path)
	if not owners.is_empty():
		return _failure("The record is in use by %s. Open Use Info to see its references." % owners[0])
	var stage := _new_stage_path()
	if not stage.ok:
		return stage
	var stage_path: String = stage.path
	var error := _replace_staged_file(stage_path, path, revision, true)
	if not error.is_empty():
		return _failure(error)
	DirAccess.remove_absolute(stage_path)
	var response := {"ok": true, "path": path, "revision": "", "snapshot": Marshalls.raw_to_base64(bytes)}
	if kind == "Weather":
		var live_warning := _publish_live_weather(path)
		if not live_warning.is_empty():
			response.live_warning = live_warning
	return response


func _imported_resource_is_ready(path: String, expected_class: String) -> bool:
	var settings := ConfigFile.new()
	if settings.load(path + ".import") != OK or not bool(settings.get_value("remap", "valid", true)):
		return false
	var kind := ResourceLoader.get_resource_type(path)
	if kind.is_empty() or not ClassDB.is_parent_class(kind, expected_class):
		return false
	var destinations: Variant = settings.get_value("deps", "dest_files", [])
	if not destinations is Array or destinations.is_empty():
		return false
	for destination: Variant in destinations:
		if not destination is String or not destination.begins_with("res://.godot/imported/") or not FileAccess.file_exists(destination):
			return false
	return true


func _clip_record(path: String, display_name: String) -> Dictionary:
	var metadata := {"format": path.get_extension().to_upper()}
	var source := _unreal_audio_source(path)
	if not source.is_empty():
		metadata["source"] = "Unreal plugin"
		metadata["source_path"] = source
	var stream := ResourceLoader.load(path, "AudioStream") as AudioStream
	if stream == null and path.begins_with("res://data/audio/clips/imported/"):
		return {}
	if stream != null:
		var duration := stream.get_length()
		if is_finite(duration) and duration > 0.0:
			metadata["duration_seconds"] = duration
	return {"type": "Sound Clip", "name": display_name, "path": path, "metadata": metadata}


# Texture Lab exports outside textures/ stay at their chosen project path.
# The editor can import these sources in place. Normal imports notify below.
static func _notify_exported_images(paths: Variant) -> void:
	if not paths is Array:
		return
	var saved := PackedStringArray()
	for path: Variant in paths:
		if not path is String or not MaterialStore._project_path(path) or path.get_extension().to_lower() != "png" \
				or path.begins_with("res://textures/") or ArtCatalog.is_preview_asset(path) or not FileAccess.file_exists(path):
			continue
		var folder: String = path.get_base_dir()
		while folder != "res://" and not FileAccess.file_exists(folder.path_join(".gdignore")):
			folder = folder.get_base_dir()
		if folder == "res://":
			saved.append(path)
	if not saved.is_empty():
		AssetPublication.notify_assets(saved, true)


func _validate_imports(paths: Variant, kind: Variant) -> Dictionary:
	if not paths is Array or kind not in ["Sound Clip", "Image", "Texture"]:
		return _failure("Select a supported import category and files.")
	var expected_class := "AudioStream" if kind == "Sound Clip" else "Texture"
	var ready: Array[String] = []
	var records: Array[Dictionary] = []
	var problems: Array[String] = []
	for path: Variant in paths:
		if not path is String or not MaterialStore._project_path(path) or not FileAccess.file_exists(path):
			problems.append("An imported source was not available at its project path.")
		elif not _imported_resource_is_ready(path, expected_class):
			problems.append("Godot did not produce a valid import for %s." % path.get_file())
		else:
			var name := String(path).get_file().get_basename().capitalize()
			var row: Dictionary
			if kind == "Sound Clip":
				row = _clip_record(path, name)
			else:
				var resource_type := ResourceLoader.get_resource_type(path)
				row = {"type": kind, "name": name, "path": path,
						"metadata": {"resource_type": resource_type, "terrain_compatible": ClassDB.is_parent_class(resource_type, &"BaseMaterial3D"), "format": String(path).get_extension().to_upper(),
						"image": true, "map": ClassDB.is_parent_class(resource_type, &"Texture2D")}}
			if row.is_empty():
				problems.append("Could not read %s." % String(path).get_file())
				continue
			row["revision"] = FileAccess.get_sha256(path)
			ready.append(path)
			records.append(row)
	# Imports may succeed for only part of a batch. Publish the verified
	# sources once, after Godot has produced the imported resources.
	if not ready.is_empty():
		AssetPublication.notify_assets(PackedStringArray(ready))
	return {"ok": true, "ready": ready, "records": records, "problems": problems}


func _read_editable(path: String) -> Dictionary:
	if not AudioRecordStore.destination_kind(path).is_empty():
		return _audio_record_store().read(path)
	return _sound_store().read(path) if SoundStore.is_record_path(path) else _read(path)


func _save_editable(path: String, revision: Variant, data: Variant, kind: Variant) -> Dictionary:
	if not AudioRecordStore.destination_kind(path).is_empty():
		return _audio_record_store().save(path, revision, kind, data)
	if SoundStore.is_record_path(path):
		return _sound_store().save(path, revision, data)
	return _save(path, revision, data, kind)


func _stock_defaults_path(path: String) -> String:
	if path.get_base_dir() != PRESETS.trim_suffix("/"):
		return ""
	var kit: String = get_script().resource_path.get_base_dir().get_base_dir()
	return kit.path_join("defaults/presets").path_join(path.get_file())


func _authored_defaults_path(path: String) -> String:
	return AUTHORED_DEFAULTS.path_join(path.sha256_text() + ".json")


func _defaults(path: Variant, kind: Variant) -> Dictionary:
	if not path is String or not kind is String or (kind not in ["Weather", "Climate", SoundStore.TYPE_NAME, AutoMaterialStore.TYPE_NAME] and kind not in AudioRecordStore.TYPES):
		return _failure("Select a supported record to reset.")
	if path.is_empty():
		match kind:
			"Weather":
				return {"ok": true, "type": kind, "source": "class", "data": {"groups": _weather_groups(DynamicSkyWeather.new())}}
			"Climate":
				return {"ok": true, "type": kind, "source": "class", "data": _climate_data(DynamicSkyClimate.new())}
			AutoMaterialStore.TYPE_NAME:
				var profile := AutoMaterialStore.new_record()
				profile.source = "class"
				return profile
			SoundStore.TYPE_NAME:
				var sound: Dictionary = _sound_store().new_record()
				sound.source = "class"
				return sound
			_:
				return AudioRecordStore.new_record(kind)
	if not _is_editable_record_path(path):
		return _failure("Choose a supported project record to reset.")
	var stock_path := _stock_defaults_path(path)
	if not stock_path.is_empty() and FileAccess.file_exists(stock_path):
		var stock := _read(stock_path)
		if not stock.ok or stock.type != kind:
			return _failure("The factory defaults for this record could not be loaded.")
		return {"ok": true, "type": kind, "source": "factory", "data": stock.data}
	var authored_path := _authored_defaults_path(path)
	if FileAccess.file_exists(authored_path):
		var stored: Variant = JSON.parse_string(FileAccess.get_file_as_string(authored_path))
		if stored is Dictionary and stored.get("path") == path and stored.get("type") == kind and stored.get("data") is Dictionary:
			return {"ok": true, "type": kind, "source": "first_saved", "data": stored.data}
		return _failure("The stored defaults for this record could not be read.")
	var record := _read_editable(path)
	if not record.ok:
		return record
	if record.type != kind:
		return _failure("The stored record type differs from the open form.")
	return {"ok": true, "type": kind, "source": "current_file", "data": record.data}


func _remember_defaults(path: String, kind: String, data: Dictionary) -> String:
	var root := DirAccess.open("res://")
	if root == null or root.is_link("data") or root.is_link("data/creation_kit") or root.is_link("data/creation_kit/defaults"):
		return "The record was saved. Its default settings folder could not be accessed."
	if DirAccess.make_dir_recursive_absolute(AUTHORED_DEFAULTS) != OK:
		return "The record was saved. Its default settings folder could not be created."
	var output := _authored_defaults_path(path)
	var pending := output + "." + Crypto.new().generate_random_bytes(12).hex_encode() + ".pending"
	var payload := JSON.stringify({"path": path, "type": kind, "data": data})
	if not _write_bytes(pending, payload.to_utf8_buffer()):
		return "The record was saved, but its original settings could not be stored."
	var error := _move_staged_file(pending, output, "")
	if error.is_empty():
		return ""
	if FileAccess.file_exists(pending):
		DirAccess.remove_absolute(pending)
	return "" if FileAccess.file_exists(output) else "The record was saved, but its original settings could not be stored."


func _is_preset_path(path: String) -> bool:
	return path.begins_with(PRESETS) and _is_project_resource_path(path)


static func _is_project_resource_path(path: String) -> bool:
	if not path.begins_with("res://") or not path.ends_with(".tres") or path != path.simplify_path():
		return false
	var subpath := path.trim_prefix("res://")
	var directory := DirAccess.open("res://")
	if directory == null:
		return false
	var current := ""
	for part in subpath.split("/"):
		if part.is_empty() or part.begins_with(".") or part.ends_with(".") or part.ends_with(" "):
			return false
		if part != part.validate_filename():
			return false
		current = current.path_join(part)
		if directory.is_link(current):
			return false
	return true


func _records_in(folder: String, records: Array[Dictionary]) -> void:
	var directory := DirAccess.open(folder)
	if directory == null:
		return
	for file in directory.get_files():
		var path := folder.path_join(file)
		if not _is_preset_path(path):
			continue
		var kind := _record_kind(path)
		if kind not in ["Climate", "Weather"]:
			continue
		var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if asset == null:
			continue
		records.append({"type": kind, "name": _record_name(asset, path), "path": path, "metadata": _preset_metadata(asset)})

	for child in directory.get_directories():
		if not child.begins_with(".") and not directory.is_link(child):
			_records_in(folder.path_join(child), records)


func _record_kind(path: String) -> String:
	match ResourceLoader.get_resource_type(path):
		AutoMaterialStore.TYPE_NAME:
			return AutoMaterialStore.TYPE_NAME
		"DynamicSkyClimate":
			return "Climate"
		"DynamicSkyWeather":
			return "Weather"
		_:
			var native_audio := AudioRecordStore.record_type(path)
			return SoundStore.record_type(path) if native_audio.is_empty() else native_audio


func _kind_matches_destination(kind: String, path: String) -> bool:
	if kind == AutoMaterialStore.TYPE_NAME or AutoMaterialStore.is_record_path(path):
		return kind == AutoMaterialStore.TYPE_NAME and AutoMaterialStore.is_record_path(path)
	if kind == "Material":
		return _is_material_record_path(path)
	if _is_preset_path(path):
		return kind in ["Weather", "Climate"]
	if SoundStore.is_record_path(path):
		return kind == SoundStore.TYPE_NAME
	return not kind.is_empty() and kind == AudioRecordStore.destination_kind(path)


func _record_name(asset: Resource, path: String) -> String:
	return asset.resource_name if not asset.resource_name.is_empty() else path.get_file().get_basename().capitalize()


func _preset_metadata(asset: Resource) -> Dictionary:
	if asset is DynamicSkyClimate:
		var monthly := asset.has_method("has_monthly_forecast") and bool(asset.call("has_monthly_forecast"))
		var weather: Dictionary = {}
		for field in SEASON_FIELDS:
			_count_weather_choices(asset.get(field), weather)
		for probability: DynamicSkyWeatherProbability in asset.probabilities:
			if probability != null and probability.weather != null and probability.seasonal_weights.length_squared() > 0.0:
				weather[probability.weather] = true
		if monthly:
			for month: Resource in asset.get("forecast_months"):
				_count_weather_choices(month.get("weather"), weather)
		return {
			"automatic_weather_enabled": asset.automatic_weather_enabled,
			"schedule": asset.schedule,
			"monthly_forecast_enabled": monthly,
			"weather_count": weather.size(),
		}
	if asset is DynamicSkyWeather:
		var modules: Array[String] = []
		for field: String in WEATHER_GROUPS:
			var group: Dictionary = WEATHER_GROUPS[field]
			if group.has("class") and asset.get(field) != null:
				modules.append(group.label)
		return {
			"modules": modules,
			"temperature_offset": asset.temperature_offset,
			"thunder": _weather_audio_stream(asset, asset.get("audio_clips") if asset.has_method("get_audio_clips") else null, "thunder") != null,
		}
	return {}


func _count_weather_choices(choices: Array, records: Dictionary) -> void:
	for option: DynamicSkySeasonWeather in choices:
		if option != null and option.weather != null and option.weight > 0.0:
			records[option.weather] = true


func _catalog() -> Dictionary:
	if not DirAccess.dir_exists_absolute(PRESETS):
		return _failure("The selected Godot project has no Dynamic Sky presets folder.")
	var records: Array[Dictionary] = []
	_records_in(PRESETS, records)
	records.append_array(EnvironmentStore.catalog())
	for profile: Dictionary in AutoMaterialStore.catalog():
		profile.type = AutoMaterialStore.TYPE_NAME
		records.append(profile)
	var sounds = _sound_store()
	for sound: Dictionary in sounds.catalog().records:
		var descriptor := ResourceLoader.load(sound.path, "AudioStreamRandomizer") as AudioStreamRandomizer
		if descriptor != null:
			sound["metadata"] = {"playback_mode": descriptor.playback_mode, "clip_count": descriptor.streams_count}
		records.append(sound)
	for clip: Dictionary in sounds.clip_catalog().clips:
		var record := _clip_record(clip.path, clip.name)
		if not record.is_empty():
			records.append(record)
	var native_audio: Array[Dictionary] = _audio_record_store().catalogue()
	records.append_array(native_audio)
	for entry: Dictionary in ArtCatalog.collect_entries():
		var path: String = entry.path
		var resource_type: String = entry.type
		var kind := "Texture"
		if entry.kind == "material":
			kind = "Material"
		elif path.begins_with("res://data/art/references/"):
			if not _imported_resource_is_ready(path, "Texture"):
				continue
			kind = "Image"
		elif not path.begins_with("res://textures/") or (path.begins_with("res://textures/imported/") and
				not _imported_resource_is_ready(path, "Texture")):
			continue
		records.append({"type": kind, "name": path.get_file().get_basename().capitalize(), "path": path,
			"metadata": {"resource_type": resource_type, "terrain_compatible": ClassDB.is_parent_class(resource_type, &"BaseMaterial3D"), "format": path.get_extension().to_upper(),
			"image": entry.get("image", false), "map": entry.get("map", false)}})
	var model_root := PublishedModels.root()
	if not model_root.is_empty():
		_catalogue_vegetation(model_root.path_join("vegetation"), records)
		for model in PublishedModels.collect(false):
			var kind := "Scene" if model.type == "PackedScene" else ("Foliage Type" if model.type == "FoliageType" else "Mesh")
			records.append({"type": "Static", "name": model.name, "path": model.path, "metadata": {
				"family": String(model.path).get_base_dir().get_file().capitalize(), "asset_kind": kind,
				"resource_type": model.type, "object_category": "static"}})
	return {"ok": true, "records": records, "audio_types": AudioRecordStore.available_types()}


func _catalogue_vegetation(folder: String, records: Array[Dictionary]) -> void:
	var directory := DirAccess.open(folder)
	if directory == null or directory.file_exists(".gdignore"):
		return
	var before := records.size()
	if folder.get_file() == "variations":
		for file: String in directory.get_files():
			if file.get_extension().to_lower() not in ["tres", "res"] or directory.is_link(file):
				continue
			var path := folder.path_join(file)
			if ResourceLoader.get_resource_type(path) != "FoliageType":
				continue
			var asset := ResourceLoader.load(path, "FoliageType")
			if asset != null:
				_vegetation_entry(records, path, folder.get_base_dir().get_file(), _record_name(asset, path), "FoliageType")
	for name: String in directory.get_directories():
		if not name.begins_with(".") and not directory.is_link(name):
			_catalogue_vegetation(folder.path_join(name), records)
	# A published family with no saved variants is still usable in the game and its pickers.
	var family := folder.get_file()
	var main_scene := family + ".tscn"
	if records.size() == before and not directory.is_link(main_scene) and directory.file_exists(main_scene):
		var path := folder.path_join(main_scene)
		if ResourceLoader.get_resource_type(path) == "PackedScene":
			_vegetation_entry(records, path, family, family.capitalize(), "PackedScene")


func _vegetation_entry(records: Array[Dictionary], path: String, family: String, name: String, type: String) -> void:
	var tree := "/trees/" in path
	var category := "flora"
	if tree:
		category = "tree"
	elif family in ["desert_dune_grass", "spinifex_grass", "reeds"]:
		category = "grass"
	records.append({"type": "Vegetation", "name": name, "path": path, "metadata": {
		"family": family.capitalize(), "asset_kind": "Tree" if tree else "Plant",
		"resource_type": type, "object_category": category}})


func _unreal_audio_source(path: String) -> String:
	if path.get_base_dir() != "res://addons/dynamic_sky/audio/clips/unreal":
		return ""
	var name := path.get_file().get_basename()
	var folder := ""
	match name:
		"CloseThunder_1", "CloseThunder_2", "CloseThunder_3", "CloseThunder_4", "CloseThunder_5", "CloseThunder_6":
			folder = "Close_Thunder"
		"DistantThunderLoop_left", "DistantThunderLoop_right":
			folder = "Distant_Thunder"
			name = "DistantThunderLoop"
		"CloseRainLoop", "LightRain_1", "LightRain_2", "MediumRain_1", "MediumRain_2":
			folder = "Rain"
		"Wind_Whistling", "BrownianNoise_1", "BrownianNoise_2", "BrownianNoise_3", "BrownianNoise_4":
			folder = "Wind"
		_:
			return ""
	return "UltraDynamicSky/Sound/%s/%s.uasset" % [folder, name]


func _read(path: String) -> Dictionary:
	var kind := _record_kind(path)
	if kind.is_empty():
		return _failure("Choose a Climate, Weather or Auto Material record.")
	var revision := FileAccess.get_sha256(path)
	var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if asset == null or revision.is_empty():
		return _failure("Godot could not load the selected resource.")
	if FileAccess.get_sha256(path) != revision:
		return _failure("The resource changed while reading it. Reload and try again.")

	var data := {"name": _record_name(asset, path)}
	if asset is TerrainAutoMaterial:
		if not AutoMaterialStore.valid_profile(asset):
			return _failure("Choose an Auto Material with a base and valid external project textures.")
		data.merge(AutoMaterialStore.fields(asset))
	elif asset is DynamicSkyClimate:
		data.merge(_climate_data(asset))
	elif asset is DynamicSkyWeather:
		data["groups"] = _weather_groups(asset)
		data.merge(_weather_sound_layer_data(asset))

	return {
		"ok": true,
		"type": kind,
		"path": path,
		"revision": revision,
		"data": data,
	}


func _climate_data(climate: DynamicSkyClimate) -> Dictionary:
	var data := {}
	for field in FIELDS:
		data[field] = climate.get(field)
	var offsets: Vector4 = climate.seasonal_temperature_offsets
	data["seasonal_temperature_offsets"] = [offsets.x, offsets.y, offsets.z, offsets.w]
	for field in SEASON_FIELDS:
		var entries: Array[Dictionary] = []
		for entry: DynamicSkySeasonWeather in climate.get(field):
			if entry != null and entry.weather != null:
				entries.append({"weather": entry.weather.resource_path, "weight": entry.weight})
		data[field] = entries
	if ClassDB.class_exists("DynamicSkyClimateMonth"):
		data["monthly_forecast"] = _read_monthly_forecast(climate)
	return data


func _save(path: String, revision: Variant, data: Variant, kind: Variant) -> Dictionary:
	if not revision is String or not data is Dictionary or kind not in ["Climate", "Weather", AutoMaterialStore.TYPE_NAME] or not _kind_matches_destination(kind, path):
		return _failure("A preset save needs a supported record type and path, a revision and a data object.")
	if kind == AutoMaterialStore.TYPE_NAME:
		if RegEx.create_from_string("^[a-z0-9]+(?:_[a-z0-9]+)*[.]tres$").search(path.get_file()) == null:
			return _failure("Name the Auto Material file in lowercase snake_case with extension .tres.")
		if DirAccess.make_dir_recursive_absolute(AutoMaterialStore.FOLDER) != OK:
			return _failure("Could not create the Auto Material library.")
	if not DirAccess.dir_exists_absolute(path.get_base_dir()):
		return _failure("The destination folder does not exist.")

	var exists := FileAccess.file_exists(path)
	var before: Variant = null
	if exists:
		var before_bytes := FileAccess.get_file_as_bytes(path)
		if before_bytes.is_empty() or _sha256(before_bytes) != revision:
			return _failure("The preset has changed on disk. Reload it before saving.")
		before = Marshalls.raw_to_base64(before_bytes)
	elif not revision.is_empty():
		return _failure("The preset has changed on disk. Reload it before saving.")

	var asset: Resource
	if exists:
		if _record_kind(path) != kind:
			return _failure("An existing file cannot be replaced with a different preset type.")
		asset = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	elif kind == AutoMaterialStore.TYPE_NAME:
		asset = TerrainAutoMaterial.new()
	elif kind == "Climate":
		asset = DynamicSkyClimate.new()
	else:
		asset = DynamicSkyWeather.new()
	if asset == null:
		return _failure("Godot could not load the existing preset.")

	var validation_error: String
	if asset is TerrainAutoMaterial:
		validation_error = AutoMaterialStore.apply_data(asset, data)
	elif asset is DynamicSkyClimate:
		validation_error = _apply_climate_data(asset, data)
	elif asset is DynamicSkyWeather:
		validation_error = apply_weather_data(asset, data)
	else:
		return _failure("Godot loaded an unsupported preset type.")
	if not validation_error.is_empty():
		return _failure(validation_error)

	var staged := _stage(asset, path)
	if not staged.ok:
		return staged
	var stage_path: String = staged.path
	var response := _read(stage_path)
	var after_bytes := FileAccess.get_file_as_bytes(stage_path)
	if not response.ok or after_bytes.is_empty() or response.type != kind or (asset is TerrainAutoMaterial and not AutoMaterialStore.matches(asset, response.data)):
		DirAccess.remove_absolute(stage_path)
		return _failure("Godot could not read back the staged preset.")
	var after_revision := _sha256(after_bytes)
	var creation_receipt := ""
	if not exists:
		# Undo may remove this exact creation, including after a redo. Other
		# revisions of this path and presets created outside the Kit stay intact.
		creation_receipt = _creation_receipt(path, after_revision)
		if not _write_bytes(creation_receipt, kind.to_utf8_buffer()):
			DirAccess.remove_absolute(stage_path)
			return _failure("Could not record this creation in the preset history.")
	var commit_error := _commit(stage_path, path, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(stage_path)
		if not creation_receipt.is_empty():
			DirAccess.remove_absolute(creation_receipt)
		return _failure(commit_error)
	response.path = path
	response.revision = after_revision
	response.history = {"before": before, "after": Marshalls.raw_to_base64(after_bytes), "revision": after_revision}
	if kind == AutoMaterialStore.TYPE_NAME:
		AutoMaterialStore.notify_users(path)
	if kind == "Weather":
		var live_warning := _publish_live_weather(path)
		if not live_warning.is_empty():
			response.live_warning = live_warning
	return response


func _restore(path: String, revision: Variant, snapshot: Variant) -> Dictionary:
	if not revision is String or (snapshot != null and not snapshot is String):
		return _failure("A history operation needs a revision and a preset snapshot.")
	var exists := FileAccess.file_exists(path)
	if exists != (not revision.is_empty()) or (exists and FileAccess.get_sha256(path) != revision):
		return _failure("The preset has changed on disk. Reload it before restoring history.")
	var kind := _history_kind(path) if exists else ""
	if exists and not _kind_matches_destination(kind, path):
		return _failure("Only supported Kit records can be restored.")

	var removing := snapshot == null
	if removing and (not exists or FileAccess.get_file_as_string(_creation_receipt(path, revision)) != kind):
		return _failure("History can only remove the matching revision of a preset created by the Kit.")
	if removing and not RecordUsage.find(path).is_empty():
		return _failure("The record is in use. Open Use Info to see its references.")
	var staged := _new_stage_path()
	if not staged.ok:
		return staged
	var stage_path: String = String(staged.path).get_basename() + "." + path.get_extension().to_lower()
	var restored_revision := ""
	if not removing:
		var bytes := Marshalls.base64_to_raw(snapshot)
		if bytes.is_empty() or Marshalls.raw_to_base64(bytes) != snapshot:
			return _failure("The preset snapshot is not valid base64.")
		if not _write_bytes(stage_path, bytes):
			DirAccess.remove_absolute(stage_path)
			return _failure("Could not stage the preset snapshot.")
		# History replays the original bytes. A snapshot can have external
		# references relative to the preset folder, not this staging folder.
		var snapshot_kind := _history_kind(stage_path)
		if not _kind_matches_destination(snapshot_kind, path) or (exists and snapshot_kind != kind) \
				or (snapshot_kind == AutoMaterialStore.TYPE_NAME and not _read(stage_path).ok):
			DirAccess.remove_absolute(stage_path)
			return _failure("The snapshot must contain a valid preset of the same type.")
		restored_revision = _sha256(bytes)
		kind = snapshot_kind

	var commit_error := _replace_staged_file(stage_path, path, revision, removing) if kind == "Material" else _commit(stage_path, path, revision, removing)
	if FileAccess.file_exists(stage_path):
		DirAccess.remove_absolute(stage_path)
	if not commit_error.is_empty():
		return _failure(commit_error)
	var response := {"ok": true, "path": path, "revision": restored_revision}
	if kind == AutoMaterialStore.TYPE_NAME and not removing:
		AutoMaterialStore.notify_users(path)
	if kind == "Weather":
		var live_warning := _publish_live_weather(path)
		if not live_warning.is_empty():
			response.live_warning = live_warning
	return response


const WEATHER_COLORS := {
	"day_sky_tint": [0, "simple_day_sky_tint", "Day sky tint", "Colors the daylight sky. Full strength above 16.3 degrees of solar elevation. White keeps the original sky color."],
	"twilight_sky_tint": [0, "simple_twilight_sky_tint", "Twilight sky tint", "Blends in at dawn and dusk between 13.9 degrees below and 14.5 degrees above the horizon. Hours depend on date and latitude. The preview shows the local times."],
	"night_sky_tint": [0, "simple_night_sky_tint", "Night sky tint", "Colors the dark sky below the horizon. Full strength below -13.9 degrees of solar elevation. The Moon and stars have separate controls."],
	"fog_light": [1, "fog_light_color", "Fog light", "Sets the color of the distance and height fog when enabled. Use Fog to control opacity and distance."],
	"ambient_light": [1, "ambient_light_color", "Ambient light", "Colors diffuse ambient light when the environment uses its ambient color. Sky-sourced ambient light comes from the rendered sky."],
	"sun_light": [2, "light_color", "Sun light", "Overrides the Sun's directional light color as this weather takes effect."],
	"moon_light": [3, "light_color", "Moon light", "Overrides the Moon's directional light color as this weather takes effect."],
}

const WEATHER_AUDIO_ROLES := {
	"rain": ["Rain", "Loop for the general rain layer."],
	"snow": ["Snow", "Loop for falling snow."],
	"wind": ["Wind", "Loop for sustained wind."],
	"dust": ["Dust", "Loop for airborne dust and sand."],
	"close_rain": ["Close rain", "Loop for rainfall near the listener."],
	"whistle": ["Wind whistle", "Loop accented by gusts."],
	"thunder": ["Thunder", "One-shot sound for a lightning event after its travel delay."],
}

const RIG_WEATHER_AUDIO := "res://addons/dynamic_sky/configuration/effects/weather_audio_settings.tres"
const DEFAULT_THUNDER := "res://addons/dynamic_sky/audio/unreal_close_thunder.tres"
const WEATHER_SOUND_LAYER_ROOT := "res://data/audio/weather_layers/"


func _weather_sound_layer_data(weather: DynamicSkyWeather) -> Dictionary:
	if not ClassDB.class_exists("WorldWeatherSoundLayer") or not weather.has_method("get_audio_clips"):
		return {}
	var clips: Resource = weather.get("audio_clips")
	var layers: Array = []
	if clips != null and clips.has_method("get_layers"):
		for layer: Resource in clips.get("layers"):
			layers.append(null if layer.resource_path.is_empty() or layer.resource_path.contains("::") else layer.resource_path)
	var choices: Array[Dictionary] = []
	for file: String in DirAccess.get_files_at(WEATHER_SOUND_LAYER_ROOT):
		var path := WEATHER_SOUND_LAYER_ROOT.path_join(file)
		if ResourceLoader.get_resource_type(path) != "WorldWeatherSoundLayer":
			continue
		var layer := ResourceLoader.load(path, "WorldWeatherSoundLayer")
		if layer != null:
			choices.append({"path": path, "name": _record_name(layer, path), "tooltip": "Use this sound layer alongside the weather's base recordings."})
	return {"audio_layers": layers, "audio_layer_choices": choices}


func _modifier_colors(modifier: DynamicSkyModifier) -> Dictionary:
	var colors: Dictionary = {}
	for key: String in WEATHER_COLORS:
		var color: Variant = _weather_color(modifier, WEATHER_COLORS[key])
		colors[key] = [color.r, color.g, color.b, color.a] if color is Color else null
	return colors


func _collect_sky_modifiers(folder: String, choices: Array[Dictionary]) -> void:
	var directory := DirAccess.open(folder)
	if directory == null or directory.file_exists(".gdignore"):
		return
	for file: String in directory.get_files():
		var path := folder.path_join(file)
		if not _is_project_resource_path(path) or ResourceLoader.get_resource_type(path) != "DynamicSkyModifier":
			continue
		var modifier := ResourceLoader.load(path, "DynamicSkyModifier") as DynamicSkyModifier
		if modifier != null:
			choices.append({"path": path, "name": _record_name(modifier, path), "colors": _modifier_colors(modifier)})
	for child: String in directory.get_directories():
		if not child.begins_with(".") and not directory.is_link(child) and child.to_lower() not in ["build", "docs", "tests"]:
			_collect_sky_modifiers(folder.path_join(child), choices)


func _weather_groups(weather: DynamicSkyWeather) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var modifier_colors := _modifier_colors(weather.sky_modifier)
	var modifier_choices: Array[Dictionary] = []
	_collect_sky_modifiers("res://", modifier_choices)
	for id: String in WEATHER_GROUPS:
		var definition: Dictionary = WEATHER_GROUPS[id]
		var optional := definition.has("class")
		var source: Resource = weather.get(id) if optional else weather
		var enabled := source != null
		if not enabled:
			source = ClassDB.instantiate(definition["class"]) as Resource
		var fields: Array[Dictionary] = []
		for key: String in definition.fields:
			var field: Dictionary = definition.fields[key].duplicate()
			var value: Variant = source.get(key)
			field["key"] = key
			field["kind"] = field.get("kind", "number")
			match field.kind:
				"vector2":
					field["value"] = [value.x, value.y]
					field["min"] = minf(-1.0e12, minf(value.x, value.y))
					field["max"] = maxf(1.0e12, maxf(value.x, value.y))
				"resource":
					field["choices"] = modifier_choices
					field["colors"] = modifier_colors
					if value == null:
						field["value"] = ""
					elif value.resource_path.contains("::") or value.resource_path.is_empty():
						field["value"] = null
						field["placeholder"] = "Embedded modifier"
					else:
						field["value"] = value.resource_path
				_:
					field["value"] = value
					if not field.has("max"):
						field["max"] = maxf(1.0e12, float(value))
			fields.append(field)
		result.append({"id": id, "label": definition.label, "optional": optional, "enabled": enabled, "fields": fields})
	var colors: Array[Dictionary] = []
	for key: String in WEATHER_COLORS:
		var definition: Array = WEATHER_COLORS[key]
		colors.append({"key": key, "kind": "color", "label": definition[2], "tooltip": definition[3], "value": modifier_colors[key]})
	result.append({"id": "colors", "label": "Weather Colors", "optional": false, "enabled": true, "fields": colors})
	if weather.has_method("get_thunder_sound"):
		result.append({"id": "audio", "label": "Weather Audio", "optional": false, "enabled": true, "fields": _weather_audio_fields(weather)})
	return result


func _weather_audio_fields(weather: DynamicSkyWeather) -> Array[Dictionary]:
	var fields: Array[Dictionary] = []
	if not weather.has_method("get_audio_clips"):
		fields.append({"key": "thunder_sound", "kind": "sound", "label": "Thunder", "value": _audio_path(weather.get("thunder_sound")),
			"tooltip": "Choose an imported clip or a Sound Set for this weather's thunder. Inherit uses the rig's thunder."})
		return fields
	var clips: Resource = weather.get("audio_clips")
	var rig: Resource = load(RIG_WEATHER_AUDIO)
	var rig_clips: Resource = rig.get("clips") if rig != null else null
	for key: String in WEATHER_AUDIO_ROLES:
		var definition: Array = WEATHER_AUDIO_ROLES[key]
		var inherited: AudioStream = rig_clips.get(key) if rig_clips != null else null
		var inherited_path: Variant = _audio_path(inherited)
		if inherited != null and inherited_path == null:
			inherited_path = rig_clips.resource_path + "::" + key
		elif inherited == null and key == "thunder":
			inherited_path = DEFAULT_THUNDER
		fields.append({"key": key, "kind": "sound", "label": definition[0], "value": _audio_path(_weather_audio_stream(weather, clips, key)),
			"inherited_path": inherited_path, "tooltip": definition[1] + " A blank assignment inherits the rig's recording. Shelter filters the same audio."})
	if weather.has_method("get_audio_clips") and ClassDB.class_has_method("DynamicSkyWeatherAudioClips", "get_shelter_override"):
		fields.append({"key": "shelter_override", "kind": "bool", "label": "Customize shelter", "value": clips != null and bool(clips.get("shelter_override")),
			"tooltip": "Replace the rig's procedural shelter settings for this weather."})
		fields.append({"key": "shelter_cutoff_hz", "kind": "number", "label": "Low-pass cutoff", "value": 950.0 if clips == null else clips.get("shelter_cutoff_hz"),
			"default": 600.0 if rig == null else rig.get("indoor_cutoff_hz"), "min": 80.0, "max": 20000.0, "step": 10.0, "suffix": " Hz",
			"tooltip": "Frequency above which shelter progressively muffles the recording. Lower values sound more enclosed."})
		fields.append({"key": "shelter_gain_db", "kind": "number", "label": "Shelter gain", "value": -8.0 if clips == null else clips.get("shelter_gain_db"),
			"default": -8.0 if rig == null else rig.get("indoor_gain_db"), "min": -36.0, "max": 0.0, "step": 0.5, "suffix": " dB",
			"tooltip": "Attenuation added when the listener is fully sheltered. Zero leaves volume unchanged."})
	return fields


static func _weather_audio_stream(weather: DynamicSkyWeather, clips: Resource, key: String) -> AudioStream:
	var stream: AudioStream = clips.get(key) if clips != null else null
	if stream == null and clips != null and not key.ends_with("_sheltered"):
		stream = clips.get(key + "_sheltered")
	return weather.get("thunder_sound") if stream == null and key == "thunder" else stream


static func _audio_path(stream: AudioStream) -> Variant:
	if stream == null:
		return ""
	var path := stream.resource_path
	return null if path.is_empty() or path.contains("::") else path


static func apply_weather_data(weather: DynamicSkyWeather, data: Dictionary) -> String:
	var name: Variant = data.get("name", weather.resource_name)
	if not name is String or name.strip_edges().is_empty():
		return "Enter a weather name."
	weather.resource_name = name.strip_edges()

	var groups: Variant = data.get("groups", [])
	if not groups is Array:
		return "Weather groups must be a list."
	var original_modifier := weather.sky_modifier
	var colors: Dictionary = {}
	var seen := {}
	for group: Variant in groups:
		if not group is Dictionary:
			return "Invalid weather group."
		var id: Variant = group.get("id")
		if not id is String or (id not in ["colors", "audio"] and not WEATHER_GROUPS.has(id)) or seen.has(id):
			return "Unknown or duplicate weather group."
		seen[id] = true
		if id == "colors":
			colors = group
			continue
		if id == "audio":
			var audio_error := _apply_weather_audio(weather, group, data.get("audio_layers"))
			if not audio_error.is_empty():
				return audio_error
			continue
		var error := _apply_weather_group(weather, id, group, WEATHER_GROUPS[id])
		if not error.is_empty():
			return error
	if not colors.is_empty():
		return _apply_weather_colors(weather, original_modifier, colors)
	return ""


static func _apply_weather_audio(weather: DynamicSkyWeather, group: Dictionary, layer_paths: Variant) -> String:
	var fields: Variant = group.get("fields")
	if not fields is Array or fields.size() > WEATHER_AUDIO_ROLES.size() * 2 + 3:
		return "Invalid weather audio fields."
	var multi_slot := weather.has_method("get_audio_clips")
	var clips: Resource = weather.get("audio_clips") if multi_slot else null
	var seen := {}
	var changes := {}
	for entry: Variant in fields:
		if not entry is Dictionary or not entry.get("key") is String or not entry.has("value"):
			return "Invalid weather audio field."
		var key: String = "thunder" if entry.key == "thunder_sound" else entry.key
		if key in ["shelter_override", "shelter_cutoff_hz", "shelter_gain_db"]:
			if seen.has(key) or not ClassDB.class_has_method("DynamicSkyWeatherAudioClips", "get_" + key):
				return "Unknown or duplicate shelter setting."
			seen[key] = true
			var value: Variant = entry.value
			if key == "shelter_override":
				if not value is bool:
					return "Choose whether to customize shelter."
			elif not (value is float or value is int) or not is_finite(float(value)) or (key == "shelter_cutoff_hz" and (value < 80.0 or value > 20000.0)) or (key == "shelter_gain_db" and (value < -36.0 or value > 0.0)):
				return "Invalid shelter cutoff or gain."
			var default: Variant = false if key == "shelter_override" else (950.0 if key == "shelter_cutoff_hz" else -8.0)
			if value != (default if clips == null else clips.get(key)):
				changes[key] = value
			continue
		if not WEATHER_AUDIO_ROLES.has(key.trim_suffix("_sheltered")) or seen.has(key):
			return "Unknown or duplicate weather audio field."
		seen[key] = true
		var path: Variant = entry.value
		if path == null or path == _audio_path(_weather_audio_stream(weather, clips, key)):
			continue
		if not multi_slot and (key != "thunder" or not weather.has_method("get_thunder_sound")):
			return "Install a Godot build that supports these weather sound slots."
		if not path is String:
			return "Choose a Sound Set or an imported clip."
		if path.is_empty():
			changes[key] = null
			if not key.ends_with("_sheltered"):
				changes[key + "_sheltered"] = null
			continue
		if not SoundStore.is_record_path(path) and not SoundStore.is_clip_path(path):
			return "Choose a Sound Set or an imported clip."
		var audio := ResourceLoader.load(path, "AudioStream") as AudioStream
		if audio == null:
			return "Godot could not load the chosen AudioStream."
		changes[key] = audio
	if layer_paths != null:
		if not ClassDB.class_has_method("DynamicSkyWeatherAudioClips", "get_layers") or not layer_paths is Array or layer_paths.size() > 32:
			return "Choose up to 32 Weather Sound Layers."
		var previous_layers: Array = [] if clips == null else clips.get("layers")
		var layers: Array[Resource] = []
		for index: int in layer_paths.size():
			var path: Variant = layer_paths[index]
			var layer: Resource
			if path == null and index < previous_layers.size():
				layer = previous_layers[index]
			elif path is String and path.begins_with(WEATHER_SOUND_LAYER_ROOT) and path.ends_with(".tres") and _is_project_resource_path(path):
				layer = ResourceLoader.load(path, "WorldWeatherSoundLayer")
			if layer == null or not layer.is_class("WorldWeatherSoundLayer") or layers.has(layer):
				return "Every Weather Sound Layer must reference a different project record."
			layers.append(layer)
		if layers != previous_layers:
			changes["layers"] = layers
	if changes.is_empty():
		return ""
	if not multi_slot:
		weather.set("thunder_sound", changes.get("thunder"))
		return ""
	var working: Resource = clips.duplicate() if clips != null else ClassDB.instantiate("DynamicSkyWeatherAudioClips")
	for key: String in changes:
		working.set(key, changes[key])
	if changes.has("thunder"):
		weather.set("thunder_sound", null)
	weather.set("audio_clips", working)
	return ""


static func _weather_color(modifier: DynamicSkyModifier, definition: Array) -> Variant:
	if modifier == null:
		return null
	var result: Variant = null
	for property in modifier.properties:
		if _is_weather_color(property, definition):
			result = property.color_value
	return result


static func _is_weather_color(property: DynamicSkyModifierProperty, definition: Array) -> bool:
	return property != null and property.value_type == DynamicSkyModifierProperty.COLOR and property.target == definition[0] and property.property_name == definition[1]


static func _apply_weather_colors(weather: DynamicSkyWeather, _original: DynamicSkyModifier, group: Dictionary) -> String:
	var fields: Variant = group.get("fields")
	if not fields is Array or group.get("enabled") != true:
		return "Invalid weather colors."
	var changes := {}
	var seen := {}
	var current_modifier := weather.sky_modifier
	for field: Variant in fields:
		if not field is Dictionary:
			return "Invalid weather color."
		var key: Variant = field.get("key")
		if not key is String or not WEATHER_COLORS.has(key) or not field.has("value") or seen.has(key):
			return "Unknown or duplicate weather color."
		seen[key] = true
		var value: Variant = field.value
		var color: Variant = null
		if value != null:
			if not value is Array or value.size() != 4 or not value.all(_is_number):
				return "Enter an RGBA color or choose Inherit."
			for channel: Variant in value:
				if channel < 0.0 or channel > 1.0:
					return "Weather color channels must be between 0 and 1."
			color = Color(value[0], value[1], value[2], value[3])
		if color != _weather_color(current_modifier, WEATHER_COLORS[key]):
			changes[key] = color
	if changes.is_empty():
		return ""
	var modifier := current_modifier.duplicate() as DynamicSkyModifier if current_modifier != null else DynamicSkyModifier.new()
	var properties: Array[DynamicSkyModifierProperty] = []
	for property in modifier.properties:
		var replaced := false
		for key: String in changes:
			if _is_weather_color(property, WEATHER_COLORS[key]):
				replaced = true
				break
		if not replaced:
			properties.append(property)
	for key: String in changes:
		if changes[key] != null:
			var definition: Array = WEATHER_COLORS[key]
			var property := DynamicSkyModifierProperty.new()
			property.target = definition[0]
			property.value_type = DynamicSkyModifierProperty.COLOR
			property.property_name = definition[1]
			property.color_value = changes[key]
			properties.append(property)
	modifier.properties = properties
	weather.sky_modifier = modifier
	return ""


static func _apply_weather_group(weather: DynamicSkyWeather, id: String, group: Dictionary, definition: Dictionary) -> String:
	var fields: Variant = group.get("fields")
	var enabled: Variant = group.get("enabled")
	if not fields is Array or not enabled is bool:
		return "Invalid settings for %s." % definition.label
	var optional := definition.has("class")
	if optional and not enabled:
		weather.set(id, null)
		return ""

	var source: Resource = weather.get(id) if optional else weather
	var creating := source == null
	if creating:
		source = ClassDB.instantiate(definition["class"]) as Resource
	var values := {}
	var seen := {}
	for entry: Variant in fields:
		if not entry is Dictionary:
			return "Invalid field in %s." % definition.label
		var key: Variant = entry.get("key")
		if not key is String or not definition.fields.has(key) or not entry.has("value") or seen.has(key):
			return "Unknown or duplicate field in %s." % definition.label
		seen[key] = true
		var current: Variant = source.get(key)
		var parsed := _parse_weather_value(entry.value, definition.fields[key], current)
		if not parsed.ok:
			return parsed.error
		if parsed.value != current:
			values[key] = parsed.value
	if values.is_empty() and not creating:
		return ""
	if optional and not creating:
		# An external module can also belong to other presets. Detach this one
		# only when it has a change, keeping untouched references intact.
		source = source.duplicate()
	if source == null:
		return "Godot could not create the %s module." % definition.label
	for key: String in values:
		source.set(key, values[key])
	if optional:
		weather.set(id, source)
	return ""


static func _parse_weather_value(value: Variant, definition: Dictionary, current: Variant) -> Dictionary:
	var kind: String = definition.get("kind", "number")
	match kind:
		"vector2":
			if value is Array and value.size() == 2 and value.all(_is_number):
				var vector := Vector2(float(value[0]), float(value[1]))
				if vector.is_finite():
					return {"ok": true, "value": vector}
			return _failure("Enter two finite wind components.")
		"resource":
			if value == null or (current is Resource and value == current.resource_path):
				return {"ok": true, "value": current}
			if value is String:
				if value.is_empty():
					return {"ok": true, "value": null}
				if _is_project_resource_path(value) and ResourceLoader.get_resource_type(value) == "DynamicSkyModifier":
					var modifier := ResourceLoader.load(value, "DynamicSkyModifier") as DynamicSkyModifier
					if modifier != null:
						return {"ok": true, "value": modifier}
			return _failure("Choose a DynamicSkyModifier resource in the project.")
		_:
			if not _is_number(value) or float(value) < definition.min or (definition.has("max") and float(value) > definition.max):
				return _failure("The value for %s is outside its supported range." % definition.label)
			return {"ok": true, "value": float(value)}


func _apply_climate_data(climate: DynamicSkyClimate, data: Dictionary) -> String:
	if data.has("name"):
		var name: Variant = data.name
		if not name is String or name.strip_edges().is_empty():
			return "Enter a climate name."
		climate.resource_name = name.strip_edges()
	elif climate.resource_name.is_empty() and climate.resource_path.is_empty():
		return "Enter a climate name."

	for field in FIELDS:
		if not data.has(field):
			continue
		var value: Variant = data[field]
		var kind: int = FIELDS[field]
		if kind == TYPE_BOOL:
			if not value is bool:
				return "Invalid boolean for %s." % field.capitalize()
		elif not _is_number(value):
			return "Invalid number for %s." % field.capitalize()
		elif kind == TYPE_INT:
			var choice := float(value)
			var maximum := 3.0 if field == "season" else 2.0
			if choice < 0.0 or choice > maximum or floorf(choice) != choice:
				return "Select a valid %s value." % field.capitalize()
		climate.set(field, value if kind != TYPE_INT else int(value))

	if climate.schedule not in range(3) or climate.season_mode not in range(3) or climate.season not in range(4):
		return "Select a valid weather schedule and season."
	if climate.minimum_interval < 1.0 or climate.maximum_interval < climate.minimum_interval:
		return "Intervals must be at least one second, and the maximum must be at least the minimum."
	if climate.blend_seconds < 0.0:
		return "Blend seconds must be zero or more."
	if data.has("manual_season_blend") and (float(data.manual_season_blend) < 0.0 or float(data.manual_season_blend) > 1.0):
		return "Manual season blend must be between zero and one."

	if data.has("seasonal_temperature_offsets"):
		var offsets: Variant = data.seasonal_temperature_offsets
		if not offsets is Array or offsets.size() != 4 or not offsets.all(_is_number):
			return "Enter four numeric seasonal temperature offsets."
		var checked := Vector4(float(offsets[0]), float(offsets[1]), float(offsets[2]), float(offsets[3]))
		if not checked.is_finite():
			return "The seasonal temperature offsets exceed the supported range."
		climate.seasonal_temperature_offsets = checked

	for field in SEASON_FIELDS:
		if not data.has(field):
			continue
		var entries: Variant = data[field]
		if not entries is Array:
			return "%s must contain a list of weather records." % field.capitalize()
		var weather: Array[DynamicSkySeasonWeather] = []
		for entry: Variant in entries:
			if not entry is Dictionary:
				return "%s contains an invalid entry." % field.capitalize()
			var weather_path: Variant = entry.get("weather")
			var weight: Variant = entry.get("weight")
			if not weather_path is String or not _is_preset_path(weather_path):
				return "%s contains an invalid weather path." % field.capitalize()
			if not _is_number(weight) or float(weight) < 0.0:
				return "Weather weights must be zero or more."
			if _record_kind(weather_path) != "Weather":
				return "Weather preset not found: %s" % weather_path
			var preset := ResourceLoader.load(weather_path, "DynamicSkyWeather") as DynamicSkyWeather
			if preset == null:
				return "Godot could not load the weather preset: %s" % weather_path
			var season_entry := DynamicSkySeasonWeather.new()
			season_entry.weather = preset
			season_entry.weight = float(weight)
			weather.append(season_entry)
		climate.set(field, weather)

	if data.has("monthly_forecast"):
		return _apply_monthly_forecast(climate, data.monthly_forecast)
	return ""


func _read_monthly_forecast(climate: DynamicSkyClimate) -> Dictionary:
	var data := {"enabled": climate.get("monthly_forecast_enabled"), "seed": climate.get("monthly_forecast_seed"), "months": []}
	var months: Array = climate.get("forecast_months")
	if months.is_empty():
		return data
	for index in range(12):
		var month: Resource = months[index] if index < months.size() else null
		if month == null:
			month = ClassDB.instantiate("DynamicSkyClimateMonth")
		var temperatures: Array = []
		for limits: Vector2 in month.get("temperature_ranges"):
			temperatures.append([limits.x, limits.y])
		var weights: Vector3 = month.get("temperature_weights")
		var weather: Array = []
		for entry: DynamicSkySeasonWeather in month.get("weather"):
			if entry != null and entry.weather != null:
				weather.append({"path": entry.weather.resource_path, "weight": entry.weight})
		data.months.append({"temperature_ranges": temperatures, "temperature_weights": [weights.x, weights.y, weights.z], "weather": weather})
	return data


func _apply_monthly_forecast(climate: DynamicSkyClimate, forecast: Variant) -> String:
	if not forecast is Dictionary or not forecast.get("enabled") is bool:
		return "Invalid monthly forecast."
	if not ClassDB.class_exists("DynamicSkyClimateMonth"):
		return "Install a Godot build that supports the monthly forecast." if forecast.enabled else ""
	var seed: Variant = forecast.get("seed")
	if not _is_number(seed) or seed < 0 or seed > 2147483647 or floorf(seed) != seed:
		return "Enter an integer forecast seed between 0 and 2147483647."
	var input: Variant = forecast.get("months")
	if not input is Array or (input.size() != 12 and (not input.is_empty() or forecast.enabled)):
		return "Enter a forecast for each of the twelve months."
	var months := Array([], TYPE_OBJECT, &"DynamicSkyClimateMonth", null)
	for index in range(input.size()):
		var result := _parse_forecast_month(input[index], forecast.enabled)
		if not result.ok:
			return "Month %d: %s" % [index + 1, result.error]
		months.append(result.month)
	climate.set("forecast_months", months)
	climate.set("monthly_forecast_seed", int(seed))
	climate.set("monthly_forecast_enabled", forecast.enabled)
	return ""


func _parse_forecast_month(data: Variant, enabled: bool) -> Dictionary:
	if not data is Dictionary:
		return _failure("Invalid month.")
	var ranges: Variant = data.get("temperature_ranges")
	if not ranges is Array or ranges.size() != 4:
		return _failure("Enter four temperature ranges for night, dawn, day, and dusk.")
	var temperatures := PackedVector2Array()
	for pair: Variant in ranges:
		if not pair is Array or pair.size() != 2 or not pair.all(_is_number) or pair[0] < -120.0 or pair[1] > 100.0 or pair[0] > pair[1]:
			return _failure("Temperature limits must be ordered and between -120 and 100 degrees Celsius.")
		temperatures.append(Vector2(pair[0], pair[1]))
	var weights: Variant = data.get("temperature_weights")
	if not weights is Array or weights.size() != 3 or not weights.all(_is_valid_monthly_weight):
		return _failure("Enter three temperature weights between 0 and 10000.")
	if enabled and weights[0] + weights[1] + weights[2] <= 0.0:
		return _failure("Give at least one temperature band a positive weight.")
	var entries: Variant = data.get("weather")
	if not entries is Array:
		return _failure("Expected a list of weather choices.")
	var seen := {}
	var weather: Array[DynamicSkySeasonWeather] = []
	for entry: Variant in entries:
		if not entry is Dictionary:
			return _failure("Invalid weather choice.")
		var path: Variant = entry.get("path")
		var weight: Variant = entry.get("weight")
		if not path is String or not _is_preset_path(path) or seen.has(path) or not _is_valid_monthly_weight(weight):
			return _failure("Pick distinct Weather presets with weights between 0 and 10000.")
		var preset := ResourceLoader.load(path, "DynamicSkyWeather") as DynamicSkyWeather
		if preset == null:
			return _failure("Weather preset not found: %s" % path)
		seen[path] = true
		var item := DynamicSkySeasonWeather.new()
		item.weather = preset
		item.weight = float(weight)
		weather.append(item)
	var month: Resource = ClassDB.instantiate("DynamicSkyClimateMonth")
	month.set("temperature_ranges", temperatures)
	month.set("temperature_weights", Vector3(weights[0], weights[1], weights[2]))
	month.set("weather", weather)
	return {"ok": true, "month": month}


func _is_valid_monthly_weight(value: Variant) -> bool:
	return _is_number(value) and value >= 0.0 and value <= 10000.0


static func _is_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


func _sha256(bytes: PackedByteArray) -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(bytes)
	return digest.finish().hex_encode()


func _creation_receipt(target: String, revision: String) -> String:
	var key := target.to_lower() if OS.get_name() == "Windows" else target
	return STAGING.path_join(_sha256((key + "|" + revision).to_utf8_buffer()) + ".created")


func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.flush()
	var result := file.get_error()
	file.close()
	return result == OK


func _new_stage_path() -> Dictionary:
	var directory := DirAccess.open("res://")
	if directory == null or directory.is_link(".godot") or directory.is_link(".godot/creation_kit"):
		return _failure("The Creation Kit staging directory is unavailable.")
	var result := DirAccess.make_dir_recursive_absolute(STAGING)
	if result != OK:
		return _failure("Cannot create the Creation Kit staging directory: %s" % error_string(result))

	var path := STAGING.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + ".tres")
	return {"ok": true, "path": path}


func _stage(asset: Resource, target: String) -> Dictionary:
	var staged := _new_stage_path()
	if not staged.ok:
		return staged
	var path: String = staged.path
	var result := ResourceSaver.save(asset, path)
	if result == OK:
		var uid := _preserved_uid(target)
		if uid == ResourceUID.INVALID_ID:
			uid = ResourceUID.create_id()
		result = ResourceSaver.set_uid(path, uid)
	if result != OK:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return _failure("Godot could not serialize the preset: %s" % error_string(result))
	return {"ok": true, "path": path}


func _stage_material(asset: Resource, target: String, copy_source := "") -> Dictionary:
	if target.get_extension().to_lower() == "tres":
		return _stage(asset, target)
	var staged := _new_stage_path()
	if not staged.ok:
		return staged
	var path: String = staged.path.get_basename() + "." + target.get_extension().to_lower()
	var flags := ResourceSaver.FLAG_COMPRESS if MaterialBinaryHeader.is_compressed(target if copy_source.is_empty() else copy_source) else 0
	var error := ResourceSaver.save(asset, path, flags)
	if error == OK:
		var uid := MaterialBinaryHeader.uid(target)
		if uid == ResourceUID.INVALID_ID and not copy_source.is_empty():
			uid = ResourceUID.create_id()
		if uid != ResourceUID.INVALID_ID:
			error = ResourceSaver.set_uid(path, uid)
	if error != OK:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return _failure("Godot could not serialize the material: %s" % error_string(error))
	return {"ok": true, "path": path}


func _preserved_uid(path: String) -> int:
	# In headless game mode the ResourceLoader UID query consults the editor cache,
	# so it may miss a file created since the last editor scan.
	var resource := FileAccess.open(path, FileAccess.READ)
	if resource == null:
		return ResourceUID.INVALID_ID
	var head := resource.get_buffer(4096).get_string_from_utf8()
	resource.close()
	var uid_pattern := RegEx.create_from_string("\\[gd_resource\\b[^\\]]*\\buid\\s*=\\s*\"(uid://[a-z0-9]+)\"")
	var uid_match := uid_pattern.search(head)
	if uid_match == null:
		return ResourceUID.INVALID_ID
	return ResourceUID.text_to_id(uid_match.get_string(1))


func _commit(source: String, target: String, revision: String, removing := false) -> String:
	if not _is_editable_record_path(target):
		return "The record destination moved outside the supported folders."
	return _replace_staged_file(source, target, revision, removing)


func _publish_live_weather(path: String) -> String:
	if not _is_preset_path(path):
		return "The preset was saved, but its live update could not be published."
	var error := DirAccess.make_dir_recursive_absolute(LIVE_WEATHER_FOLDER)
	if error != OK or DirAccess.open(STAGING).is_link("live_weather"):
		return "The preset was saved, but the live weather directory was unavailable."
	var target := LIVE_WEATHER_FOLDER.path_join(path.sha256_text() + ".json")
	var event_id := Crypto.new().generate_random_bytes(16).hex_encode()
	var temp := target + "." + event_id + ".tmp"
	var payload := JSON.stringify({"path": path, "action": "commit", "revision": event_id})
	if not _write_bytes(temp, payload.to_utf8_buffer()):
		return "The preset was saved, but its live update could not be staged."
	for attempt in range(3):
		var revision := FileAccess.get_sha256(target) if FileAccess.file_exists(target) else ""
		if _move_staged_file(temp, target, revision).is_empty():
			return ""
	DirAccess.remove_absolute(temp)
	return "The preset was saved. The running editor or game could not be notified."


func _replace_staged_file(source: String, target: String, revision: String, removing := false) -> String:
	var error := _move_staged_file(source, target, revision, removing)
	# Environment assignment already emits a level event. For every other
	# record, including deletion and history replay, publish the final path.
	if error.is_empty() and not AssetPublication.valid_paths(target, "") and MaterialStore._project_path(target):
		AssetPublication.notify_assets(PackedStringArray([target]))
	return error


# Also used for private defaults and live weather messages, which are not assets.
func _move_staged_file(source: String, target: String, revision: String, removing := false) -> String:
	if OS.get_name() == "Windows":
		OS.set_environment("CREATION_KIT_COMMIT_SOURCE", ProjectSettings.globalize_path(source))
		OS.set_environment("CREATION_KIT_COMMIT_TARGET", ProjectSettings.globalize_path(target))
		OS.set_environment("CREATION_KIT_COMMIT_REVISION", revision)
		OS.set_environment("CREATION_KIT_COMMIT_REMOVE", "1" if removing else "0")
		var output: Array = []
		var status := OS.execute("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", COMMIT_WINDOWS], output, true)
		if status != 0:
			return "Could not commit preset. " + (String(output[0]).strip_edges() if not output.is_empty() else "")
		return ""

	var exists := FileAccess.file_exists(target)
	if exists != (not revision.is_empty()) or (exists and FileAccess.get_sha256(target) != revision):
		return "The preset has changed on disk. Reload it before saving."
	var result := DirAccess.rename_absolute(target, source) if removing else DirAccess.rename_absolute(source, target)
	return "" if result == OK else "Could not commit preset: %s" % error_string(result)
