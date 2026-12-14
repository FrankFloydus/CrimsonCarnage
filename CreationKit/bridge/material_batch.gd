extends RefCounted

const Slots := preload("model_material_slots.gd")
const Store := preload("material_store.gd")
const Stack := preload("mesh_material_stack.gd")
const Maps := preload("material_maps.gd")


# One model per worker. Individual publications keep their own revisions and history.
static func run(request: Dictionary, stage: Callable, commit: Callable) -> Dictionary:
	var changes := []
	var result := _run(request, stage, commit, changes)
	result.changes = changes
	return result


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _run(request: Dictionary, stage: Callable, commit: Callable, changes: Array) -> Dictionary:
	var models := Slots.new(commit)
	var materials := Store.new(stage, commit)
	var model := models.read(request.get("path"))
	if not model.ok:
		return model
	if model.revision != request.get("revision") or model.slots.is_empty():
		return _error("Model changed or has no material slots.")
	var mode: String = request.get("mode", "")
	if mode not in ["generate", "regenerate", "recipe", "rebuild"]:
		return _error("Unknown batch operation.")
	var recipe: Dictionary = request.get("recipe", {})
	var stack: Dictionary = model.slots[0].get("mesh_stack", {})
	var slot := ""
	var sources := {}
	for row in model.slots:
		if not row.stack_editable:
			continue
		if slot.is_empty():
			slot = row.id
		if not row.material_path.is_empty():
			sources[row.material_path] = true
		if not row.stack.is_empty() and not model.slots[0].has("mesh_stack") and mode != "recipe":
			return _error("Save the legacy surface stack in the editor first.")
	if slot.is_empty():
		return _error("No editable surfaces.")
	if mode == "recipe":
		if int(recipe.get("version", 0)) not in [1, 2] or not recipe.get("stack", {}) is Dictionary:
			return _error("Invalid recipe.")
		stack = recipe.get("stack", {}).duplicate(true)
		stack.mesh_stack = true
		var issue := Stack.validate(stack)
		if not issue.is_empty():
			return _error(issue)
		for layer in stack.layers:
			if layer.has("targets"):
				return _error("Use a recipe targeting all surfaces for batch work.")
			for mask in [layer] + layer.get("operations", []):
				if not mask.get("strokes", []).is_empty():
					return _error("Save a recipe without mesh-specific paint for batch work.")
	if mode == "rebuild" and stack.is_empty():
		return _error("No published stack to rebuild.")
	var pending := []
	if mode in ["generate", "regenerate"] or recipe.has("map_settings"):
		if sources.is_empty():
			return _error("No linked base material. Assign a material first.")
		for source in sources:
			if source in request.get("completed", []):
				continue
			var record := materials.read(source)
			if not record.ok:
				return record
			var settings: Dictionary = record.data.get("map_settings", {})
			if mode == "recipe":
				if not recipe.map_settings is Dictionary:
					return _error("Invalid recipe map settings.")
				settings = recipe.map_settings
			elif mode == "generate":
				settings.merge({"normal": {"strength": 1.0}, "roughness": {"contrast": 1.1}, "ao": {"strength": 0.6}})
			if settings.is_empty():
				continue
			var error := Maps.validate(settings)
			if not error.is_empty():
				return _error(error)
			var base := Store._load_material(source)
			if not base is BaseMaterial3D or Maps.sources(base).get("albedo_texture") == null:
				return _error("Missing albedo or unsupported base material: " + source)
			pending.append({"path": source, "revision": record.revision, "data": {"name": record.data.name,
					"material_type": record.data.material_type, "fields": [], "map_settings": settings}})
	for item in pending:
		var saved := materials.save(item.path, item.revision, item.data)
		if not saved.ok:
			return saved
		changes.append({"path": item.path, "before": item.revision, "after": saved.revision, "base": true})
	if not stack.is_empty():
		var saved := models.save_stack({"path": model.path, "revision": model.revision, "slot": slot, "stack": stack})
		if not saved.ok:
			return saved
		changes.append({"path": model.path, "before": model.revision, "after": saved.revision})
	return {"ok": true, "path": model.path, "skipped": changes.is_empty()}
