extends "../bridge/generator_preview.gd"

var folder: String
var failed := false


func _run() -> void:
	folder = "res://models/generator_material_fixture_%d" % OS.get_process_id()
	if DirAccess.make_dir_recursive_absolute(STAGING) != OK or DirAccess.make_dir_absolute(folder) != OK:
		quit(2)
		return
	_stage = Node3D.new()
	root.add_child(_stage)
	_kind = "plant"
	_catalog = _plant_catalog()
	if not _catalog.is_empty():
		_run_formats(_make_plant({"family": "palm"}), ["tres", "tscn"])
	else:
		printerr("No native plant catalogue")
		failed = true
	_kind = "mountain"
	_presets = MountainGenerator.get_presets()
	_catalog = _mountain_catalog()
	_run_formats(_make_mountain({"preset": "boulder", "seed": 1, "resolution": 32}), ["res", "tscn"])
	_stage.free()
	var files := DirAccess.open(folder)
	for file in files.get_files():
		files.remove(file)
	DirAccess.remove_absolute(folder)
	if not failed:
		print("Generator material references PASS")
	quit(1 if failed else 0)


func _run_formats(generated: Dictionary, formats: Array) -> void:
	if not generated.ok:
		printerr(generated.error)
		failed = true
		return
	_model = generated.model
	for extension: String in formats:
		var path := folder.path_join("fixture_%d_%s_%s.%s" % [OS.get_process_id(), _kind, extension, extension])
		var published: Array[String] = []
		var result := _save_plant(path, path, published) if _kind == "plant" else _save_mountain(path, path, published)
		if result != OK:
			failed = true
			printerr("Could not save %s: %s" % [path, error_string(result)])
		else:
			var entry := MATERIAL_SLOTS.open(path)
			var rows := MATERIAL_SLOTS.rows(entry) if entry.ok else []
			if entry.ok:
				entry.model.free()
			if rows.is_empty() or rows.any(func(row: Dictionary) -> bool: return row.material_path.is_empty() or not row.editable):
				failed = true
				printerr("Missing external or editable material reference in %s: %s" % [path, rows])
		for material in published:
			DirAccess.remove_absolute(material)
	_model.free()
	_model = null
