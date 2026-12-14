extends RefCounted

const Stack := preload("mesh_material_stack.gd")
const Baker := preload("mesh_layer_baker.gd")
const PublishedModels := preload("published_models.gd")
const MaterialStore := preload("material_store.gd")
const BinaryHeader := preload("material_binary_header.gd")
const AssetPublication := preload("res://addons/creation_kit_sync/publication.gd")
const MESH_STACK := &"_dread_mesh_stack"
const DEFAULTS := &"_dread_material_slot_defaults"
const OVERRIDES := &"_dread_material_slot_overrides"
const NATIVE_EXTENSIONS := ["tres", "res", "mesh", "tscn", "scn"]
const LAYER_MATERIAL_ROOT := "res://materials/generated/mesh_layers"
const LAYER_MASK_ROOT := "res://textures/generated/mesh_layers"

var _replace_file: Callable


func _init(replace_file: Callable) -> void:
	_replace_file = replace_file


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func open(path: Variant, published_only := true) -> Dictionary:
	if not path is String or not MaterialStore._project_path(path) or not FileAccess.file_exists(path) \
			or (published_only and PublishedModels.entry_type(path).is_empty()):
		return _failure("Select a published model.")
	var revision := FileAccess.get_sha256(path)
	var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var model := instance_of(asset)
	if not model:
		return _failure("Godot could not load a model with material slots.")
	if revision.is_empty() or FileAccess.get_sha256(path) != revision:
		model.free()
		return _failure("The model changed on disk while it was loading.")
	return {"ok": true, "model": model, "asset": asset, "path": path, "revision": revision}


static func instance_of(asset: Resource) -> Node3D:
	var source: Resource = asset.source if asset is FoliageType else asset
	if source is PackedScene:
		var root: Node = source.instantiate()
		if root is Node3D:
			return root
		if root:
			root.free()
	elif source is Mesh:
		var mesh := MeshInstance3D.new()
		mesh.name = "Mesh"
		mesh.mesh = source
		return mesh
	return null


static func _mesh_nodes(root: Node3D) -> Array[Node]:
	var results := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		results.push_front(root)
	return results


static func _material_path(material: Material) -> String:
	if material and not material.is_built_in() and MaterialStore._material_path(material.resource_path):
		return material.resource_path
	return ""


static func _material_description(material: Material) -> String:
	if not material:
		return "Missing Material"
	if not material.resource_name.is_empty():
		return material.resource_name
	var path := _material_path(material)
	return path.get_file().get_basename().capitalize() if not path.is_empty() else material.get_class() + " (embedded)"


static func _native_slot(model: Node3D, node: MeshInstance3D, asset: Resource, path: String) -> bool:
	if path.get_extension().to_lower() not in NATIVE_EXTENSIONS:
		return false
	if model is PlantFormation:
		# PlantFormation rebuilds generated surfaces from its recipe.
		return false
	if node is RockFormation and node.mesh.get_surface_count() != 1:
		return false
	if asset is FoliageType and asset.source and not asset.source.is_built_in():
		# An external source stays shared. Edit its slots in the source record.
		return false
	return node == model or node.owner == model


static func _slot_id(model: Node3D, node: MeshInstance3D, surface: int) -> String:
	return String(model.get_path_to(node)) + ":" + str(surface)


static func _mesh_override_resource(entry: Dictionary) -> Mesh:
	var source: Resource = entry.asset.source if entry.asset is FoliageType else entry.asset
	return source as Mesh


static func _mesh_defaults(node: MeshInstance3D) -> Dictionary:
	var surfaces: Array[Material] = []
	for i in node.mesh.get_surface_count():
		surfaces.append(Stack.source(node.get_surface_override_material(i)))
	return {"whole": node.material_override, "surfaces": surfaces}


static func _normal_path(material: BaseMaterial3D) -> String:
	return material.normal_texture.resource_path if material.normal_texture else ""


static func rows(entry: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var model: Node3D = entry.model
	var direct_mesh := _mesh_override_resource(entry)
	for node: MeshInstance3D in _mesh_nodes(model):
		if not node.mesh or node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		var owner: Object = direct_mesh if direct_mesh else node
		var defaults: Dictionary = owner.get_meta(DEFAULTS, {})
		var replaced: Dictionary = owner.get_meta(OVERRIDES, {})
		var editable := _native_slot(model, node, entry.asset, entry.path)
		for index in node.mesh.get_surface_count():
			var material: Material = node.get_formation_material() if node is RockFormation else node.get_active_material(index)
			var recipe: Dictionary = {}
			var layer_material := ""
			var mask_paths := PackedStringArray()
			if material and material.has_meta(Stack.RECIPE):
				recipe = JSON.parse_string(material.get_meta(Stack.RECIPE))
				layer_material = _material_path(material)
				mask_paths = material.get_meta(Stack.MASKS, PackedStringArray())
			var published := material
			material = Stack.source(material)
			var stale_normal := false
			if published != material and published is BaseMaterial3D and material is BaseMaterial3D and recipe.get("mode") != "material":
				stale_normal = (published.get_meta(&"dread_map_settings", {}) != material.get_meta(&"dread_map_settings", {})
						or published.normal_enabled != material.normal_enabled
						or not is_equal_approx(published.normal_scale, material.normal_scale)
						or published.normal_texture != material.normal_texture and _normal_path(published) != _normal_path(material))
			var original: Material = material
			if not defaults.is_empty():
				if direct_mesh:
					original = defaults.get(index, material)
				elif node is RockFormation:
					original = defaults.get("source") as Material
				else:
					var authored: Array = defaults.get("surfaces", [])
					original = defaults.get("whole") as Material
					if not original:
						original = authored[index] as Material if index < authored.size() else null
					if not original:
						original = node.mesh.surface_get_material(index)
			var name := (node.mesh as ArrayMesh).surface_get_name(index) if node.mesh is ArrayMesh else ""
			result.append({"id": _slot_id(model, node, index), "node": String(model.get_path_to(node)),
				"surface": index, "name": name, "material": _material_description(material),
				"material_path": _material_path(material), "original_path": _material_path(original),
				"layer_material": layer_material, "masks": Array(mask_paths), "stale_normal": stale_normal,
				"stack": recipe, "stack_editable": editable and Stack.supported(material),
				"original": _material_description(Stack.source(original)), "editable": editable and recipe.is_empty(), "override": replaced.has(index)})
	if not result.is_empty():
		var owner: Object = direct_mesh if direct_mesh else model
		if owner.has_meta(MESH_STACK):
			result[0]["mesh_stack"] = JSON.parse_string(owner.get_meta(MESH_STACK))
	return result


func read(path: Variant) -> Dictionary:
	var entry := open(path)
	if not entry.ok:
		return entry
	var result := _summary(entry)
	entry.model.free()
	return result


static func _summary(entry: Dictionary) -> Dictionary:
	return {"ok": true, "revision": entry.revision, "path": entry.path, "slots": rows(entry)}


static func apply_draft(entry: Dictionary, revision: Variant, changes: Variant) -> Dictionary:
	if not revision is String or revision != entry.revision:
		return _failure("The model changed on disk. Reload it to edit its materials.")
	if not changes is Dictionary:
		return _failure("Invalid material assignments.")
	var allowed := {}
	for row: Dictionary in rows(entry):
		if row.editable:
			allowed[row.id] = row
	var updates: Array[Dictionary] = []
	for id: Variant in changes:
		var path: Variant = changes[id]
		if not allowed.has(id) or not path is String:
			return _failure("The requested material slot is no longer editable.")
		var material: Material
		if not path.is_empty():
			material = MaterialStore._load_material(path)
			if not material or material.is_built_in():
				return _failure("Choose a saved Material for this slot.")
		var slot: Dictionary = allowed[id]
		updates.append({"node": slot.node, "surface": slot.surface, "material": material})
	var direct_mesh := _mesh_override_resource(entry)
	for update: Dictionary in updates:
		if direct_mesh:
			_change_mesh_slot(direct_mesh, update.surface, update.material)
		else:
			var node := entry.model.get_node(NodePath(update.node)) as MeshInstance3D
			if node is RockFormation:
				_change_formation_slot(node, update.material)
			else:
				_change_scene_slot(node, update.surface, update.material)
	return _summary(entry)


static func _change_mesh_slot(mesh: Mesh, index: int, material: Material) -> void:
	var defaults: Dictionary = mesh.get_meta(DEFAULTS, {})
	if material:
		if not defaults.has(index):
			defaults[index] = mesh.surface_get_material(index)
		mesh.set_meta(DEFAULTS, defaults)
		mesh.set_meta(OVERRIDES, defaults)
		mesh.surface_set_material(index, material)
	elif defaults.has(index):
		mesh.surface_set_material(index, defaults[index])
		defaults.erase(index)
		if defaults.is_empty():
			mesh.remove_meta(DEFAULTS)
			mesh.remove_meta(OVERRIDES)


static func _change_formation_slot(node: RockFormation, material: Material) -> void:
	var defaults: Dictionary = node.get_meta(DEFAULTS, {})
	if material:
		if defaults.is_empty():
			node.set_meta(DEFAULTS, {"source": node.get_formation_material(), "whole": node.material_override})
		node.set_meta(OVERRIDES, {0: material})
		node.set_formation_material(material)
	elif not defaults.is_empty():
		node.material_override = defaults.whole
		node.remove_meta(DEFAULTS)
		node.remove_meta(OVERRIDES)


static func _change_scene_slot(node: MeshInstance3D, index: int, material: Material) -> void:
	# Material assignment history is independent of baked layers on sibling surfaces.
	var layered := {}
	for i in node.mesh.get_surface_count():
		var current := node.get_active_material(i)
		if current and current.has_meta(Stack.RECIPE):
			layered[i] = current
	var replacements: Dictionary = node.get_meta(OVERRIDES, {})
	var defaults: Dictionary = node.get_meta(DEFAULTS, {})
	if material:
		if defaults.is_empty():
			defaults = _mesh_defaults(node)
			node.set_meta(DEFAULTS, defaults)
		replacements[index] = material
		node.set_meta(OVERRIDES, replacements)
	else:
		if not replacements.has(index):
			return
		replacements.erase(index)
	node.material_override = defaults.whole if replacements.is_empty() and layered.is_empty() else null
	var surfaces: Array = defaults.surfaces
	for slot in surfaces.size():
		var base: Material = surfaces[slot]
		if not node.material_override and defaults.whole:
			base = defaults.whole
		node.set_surface_override_material(slot, layered.get(slot, replacements.get(slot, base)))
	if replacements.is_empty():
		node.remove_meta(DEFAULTS)
		node.remove_meta(OVERRIDES)


func save(path: Variant, revision: Variant, overrides: Variant) -> Dictionary:
	var entry := open(path)
	if not entry.ok:
		return entry
	var applied := apply_draft(entry, revision, overrides)
	var model: Node3D = entry.model
	if not applied.ok or overrides.is_empty():
		model.free()
		return applied
	return _publish(entry, applied)


# Surface ids are stable node paths plus material indices, never display labels.
static func _auto_projection(row: Dictionary, base: Material) -> String:
	var name := (String(row.name) + " " + String(row.node).get_file() + " " + String(row.material_path).get_file().get_basename()).to_lower()
	var words := name.replace("_", " ").replace("-", " ").split(" ", false)
	for token in ["wood", "bark", "stem", "stems", "branches", "trunk"]:
		if token in words:
			return "geometric"
	for token in ["leaves", "leaf", "foliage", "grass", "fronds", "needles"]:
		if token in words:
			return "foliage"
	if base is ShaderMaterial:
		return "foliage" if base.shader and base.shader.resource_path == Stack.CUSTOM[0] else "geometric"
	return "foliage" if MaterialStore._material_type(base) == "Foliage" else "geometric"


static func _surface_stack(stack: Dictionary, row: Dictionary, base: Material) -> Dictionary:
	var local := stack.duplicate(true)
	var projection := _auto_projection(row, base)
	var assigned := false
	for group in local.layers:
		if group.has("targets") and row.id not in group.targets:
			# Preserve channel numbers for the brush, debug views and saved masks.
			group.enabled = false
			group.erase("operations")
			group.erase("strokes")
			continue
		assigned = true
		for rule in [group] + group.get("operations", []):
			if rule.get("projection") == "auto":
				rule.projection = projection
			if rule.has("strokes"):
				rule.strokes = rule.strokes.filter(func(stroke): return stroke.get("slot", row.id) == row.id)
	if not assigned:
		local.layers = []
	return local


static func apply_stack(entry: Dictionary, request: Dictionary, preview: bool, cache: Dictionary = {}) -> Dictionary:
	if entry.revision != request.get("revision"):
		return _failure("Reload the model before editing layers. Its revision changed.")
	var stack: Variant = request.get("stack")
	var error := Stack.validate(stack)
	if not error.is_empty():
		return _failure(error)
	var available := rows(entry)
	var shared: bool = stack.get("mesh_stack", false)
	var ids := []
	for row in available:
		if row.stack_editable:
			ids.append(row.id)
	if request.get("slot") not in ids:
		return _failure("Choose an editable mesh surface.")
	if not shared and available[0].has("mesh_stack"):
		return _failure("Reopen the mesh stack before editing its surfaces.")
	for group in stack.layers:
		for id in group.get("targets", []):
			if id not in ids:
				return _failure("Choose a replacement for missing surface " + id + ".")
	var parts := []
	var selected := {"ok":true}
	for row in available:
		if not row.stack_editable or (not shared and row.id != request.slot):
			continue
		var node := entry.model.get_node(NodePath(row.node)) as MeshInstance3D
		var base := Stack.source(node.get_formation_material() if node is RockFormation else node.get_active_material(row.surface))
		var local := _surface_stack(stack, row, base)
		var draft: Dictionary = request.get("base_draft", {}) if preview else {}
		if local.layers.is_empty() and row.stack.is_empty() and (draft.is_empty() or draft.get("path", "") != row.material_path):
			continue
		var job := request.duplicate()
		job.slot = row.id
		job.stack = local
		if preview and job.get("weather") is Array and job.weather.size() == 3:
			# Do not route a manual level into another surface's fallback deposits.
			var levels := [0.0, 0.0, 0.0]
			for i in local.layers.size():
				var layer: Dictionary = local.layers[i]
				var event := int(Stack.EVENTS[layer.get("activation","permanent")])
				if event > 0 and layer.get("enabled",true) and (not job.get("solo",false) or i == job.get("layer",0)):
					levels[event - 1] = job.weather[event - 1]
			job.weather = levels
		var pick := int(request.get("layer", -1))
		if row.id != request.slot or pick < 0 or pick >= local.layers.size() or not local.layers[pick].get("enabled", true):
			job.erase("brush")
		if not cache.has(row.id):
			cache[row.id] = {}
		var part := _apply_surface(entry, job, preview, cache[row.id], row)
		if not part.ok:
			return _failure(String(row.id) + ": " + str(part.error))
		if not local.layers.is_empty():
			parts.append({"slot":row.id, "stack":local, "result":part})
		if row.id == request.slot and not local.layers.is_empty():
			selected = part.duplicate()
	if not preview and shared:
		var mesh := _mesh_override_resource(entry)
		var owner: Object = mesh if mesh else entry.model
		if stack.layers.is_empty():
			owner.remove_meta(MESH_STACK)
		else:
			owner.set_meta(MESH_STACK, JSON.stringify(stack))
	selected.parts = parts
	return selected


static func _apply_surface(entry: Dictionary, request: Dictionary, preview: bool, cache: Dictionary, selected: Dictionary) -> Dictionary:
	if entry.revision != request.get("revision"):
		return _failure("Reload the model before editing layers. Its revision changed.")
	var stack: Dictionary = request.stack.duplicate(true)
	var node := entry.model.get_node(NodePath(selected.node)) as MeshInstance3D
	var index: int = selected.surface
	var direct := _mesh_override_resource(entry) != null
	var active: Array[Material] = []
	for i in node.mesh.get_surface_count():
		active.append(node.get_active_material(i))
	var base := Stack.source(active[index])
	var draft: Dictionary = request.get("base_draft", {}) if preview else {}
	if not draft.is_empty() and draft.get("path") == selected.material_path and base:
		var data: Dictionary = draft.data
		if cache.get("draft") != draft:
			var prepared := MaterialStore.preview_draft(base, data.get("fields", []), data)
			if not prepared.ok:
				return prepared
			cache.draft = draft
			cache.preview_base = prepared.material
		base = cache.preview_base
	var original: Mesh = node.mesh.get_meta(Stack.ORIGINAL, node.mesh)
	var next: Mesh = original
	var compiled := base
	var baked := {}
	if not stack.layers.is_empty():
		var options := stack.duplicate(true)
		if preview:
			options.resolution = 256
			if request.get("brush",{}).get("tool","off") != "off":
				options["_live_paint"] = true
				options["_paint_layer"] = int(request.get("layer", 0))
				options["_paint_operation"] = int(request.get("operation", 0))
				options.mode = "masks"
			if request.get("solo", false) or request.get("view", "lit") != "lit":
				options.mode = "masks" if options.mode == "material" else options.mode
		var signature := [entry.revision, request.slot, Stack.preview_bake_key(options) if preview else options, draft]
		if preview and cache.get("key") == signature:
			baked = cache.baked
		else:
			var atlas_key := [entry.revision, request.slot]
			if cache.get("atlas_key") != atlas_key:
				cache.atlas_key = atlas_key
				cache.atlas = {}
			baked = Baker.bake(original, index, base, options, cache.atlas)
			if not baked.ok:
				return baked
			if preview:
				cache.key = signature
				cache.baked = baked
		next = baked.mesh.duplicate() as Mesh
		compiled = Stack.compile(base, options if options.get("_live_paint",false) else stack, baked, request if preview else {})
		if not compiled:
			return _failure("Could not compile the layer material.")
	active[index] = compiled
	# Keep UV2 and the baked data of other surfaces byte-for-byte, including
	# when removing only this stack. The original source is never edited.
	var layered := active.any(func(mat): return mat and mat.has_meta(Stack.RECIPE))
	if node.mesh.get_surface_count() > 1 and node.mesh is ArrayMesh and next is ArrayMesh:
		var packed: Array = node.mesh.get("_surfaces")
		packed[index] = next.get("_surfaces")[index]
		var merged := ArrayMesh.new()
		merged.set("_surfaces", packed)
		merged.custom_aabb = node.mesh.custom_aabb
		merged.shadow_mesh = node.mesh.shadow_mesh
		merged.resource_name = node.mesh.resource_name
		next = merged
	elif next == original:
		next = original.duplicate() as Mesh
	for key in node.mesh.get_meta_list():
		if key != Stack.ORIGINAL:
			next.set_meta(key, node.mesh.get_meta(key))
	if layered:
		# A standalone mesh cannot reference its own external path.
		next.set_meta(Stack.ORIGINAL, original.duplicate() if direct and not original.is_built_in() else original)
	node.mesh = next
	if node is RockFormation:
		# The native generator resolves a whole-node override before its stock surface.
		node.set_formation_material(compiled)
		return {"ok": true, "node": node, "surface": index, "baked": baked, "compiled":compiled}
	node.material_override = null
	for i in active.size():
		if direct:
			next.surface_set_material(i, active[i])
		else:
			node.set_surface_override_material(i, active[i])
	if direct:
		if entry.asset is FoliageType:
			entry.asset.source = next
		else:
			entry.asset = next
	return {"ok": true, "node": node, "surface": index, "baked": baked, "compiled":compiled}


static func export_maps(request: Dictionary) -> Dictionary:
	var entry := open(request.get("path"))
	if not entry.ok:
		return entry
	var exported := _export_maps(entry, request)
	entry.model.free()
	return exported


static func _export_maps(entry: Dictionary, request: Dictionary) -> Dictionary:
	if entry.revision != request.get("revision"):
		return _failure("Reload the model before exporting its maps.")
	var chosen := {}
	for row in rows(entry):
		if row.id == request.get("slot") and row.stack_editable:
			chosen = row
			break
	if chosen.is_empty() or not request.get("stack") is Dictionary:
		return _failure("Choose an editable surface and at least one layer.")
	var node := entry.model.get_node(NodePath(chosen.node)) as MeshInstance3D
	var base := Stack.source(node.get_active_material(chosen.surface))
	var original: Mesh = node.mesh.get_meta(Stack.ORIGINAL, node.mesh)
	var recipe: Dictionary = request.stack.duplicate(true)
	var error := Stack.validate(recipe)
	if not error.is_empty():
		return _failure(error)
	recipe = _surface_stack(recipe, chosen, base)
	if recipe.layers.is_empty():
		return _failure("Add a layer before exporting.")
	recipe.mode = "material" if base is BaseMaterial3D else "masks"
	# Keep activation tags for coat ordering even when exporting at full strength.
	var baked := Baker.bake(original, chosen.surface, base, recipe, {}, true)
	if not baked.ok:
		return baked
	var parent := "res://textures/generated/mesh_layers"
	var id := Crypto.new().generate_random_bytes(8).hex_encode()
	var folder := parent.path_join(entry.path.get_file().get_basename().validate_filename() + "_" + id)
	var stage := parent.path_join(".stage_" + id)
	if DirAccess.make_dir_recursive_absolute(stage) != OK:
		return _failure("Cannot create the export folder.")
	var files := []
	var labels := {"masks":"Masks", "masks2":"Masks2", "albedo":"A", "normal":"N", "orm":"ORM"}
	for key in labels:
		if not baked.has(key):
			continue
		var file := "%s_%s.png" % [entry.path.get_file().get_basename(), labels[key]]
		files.append(file)
		if baked[key].save_png(stage.path_join(file)) != OK:
			error = "Could not write " + file
			break
	if error.is_empty() and not entry.get("generated", false) and FileAccess.get_sha256(entry.path) != entry.revision:
		error = "The model changed during export."
	if error.is_empty() and DirAccess.rename_absolute(stage, folder) == OK:
		return {"ok": true, "folder": folder, "files": files}
	for file in files:
		if FileAccess.file_exists(stage.path_join(file)):
			DirAccess.remove_absolute(stage.path_join(file))
	DirAccess.remove_absolute(stage)
	return _failure(error if not error.is_empty() else "Could not publish the exported maps.")


func save_stack(request: Dictionary) -> Dictionary:
	var entry := open(request.get("path"))
	if not entry.ok:
		return entry
	var result := apply_stack(entry, request, false)
	if not result.ok:
		entry.model.free()
		return result
	if request.stack.layers.is_empty():
		return _publish(entry, _summary(entry))

	var key := String(entry.path).sha256_text()
	var lock := "res://.godot/creation_kit/layer_publication".path_join(key)
	DirAccess.make_dir_recursive_absolute(lock.get_base_dir())
	if not _take_layer_lock(lock):
		entry.model.free()
		return _failure("Another operation is publishing layers for this model. Try again.")
	var published := _publish_layer_material(entry, request, result)
	DirAccess.remove_absolute(lock.path_join(str(OS.get_process_id())))
	DirAccess.remove_absolute(lock)
	return published


static func _take_layer_lock(lock: String) -> bool:
	if DirAccess.make_dir_absolute(lock) != OK:
		var markers := DirAccess.get_files_at(lock)
		var pid := int(markers[0]) if markers.size() == 1 and markers[0].is_valid_int() else 0
		if pid <= 0 or OS.is_process_running(pid):
			return false
		if DirAccess.remove_absolute(lock.path_join(markers[0])) != OK:
			return false
		if DirAccess.remove_absolute(lock) != OK or DirAccess.make_dir_absolute(lock) != OK:
			return false
	var file := FileAccess.open(lock.path_join(str(OS.get_process_id())), FileAccess.WRITE)
	if not file:
		DirAccess.remove_absolute(lock)
		return false
	return true


func _publish_layer_material(entry: Dictionary, request: Dictionary, result: Dictionary) -> Dictionary:
	if FileAccess.get_sha256(entry.path) != entry.revision:
		entry.model.free()
		return _failure("Reload the model before publishing layers. Its revision changed.")
	var outputs := {"changes":[], "mask_paths":PackedStringArray(), "material_paths":PackedStringArray()}
	for part in result.parts:
		var staged := _stage_layer_assets(entry.path, part.slot, part.stack, part.result)
		if not staged.ok:
			entry.model.free()
			_discard_layer_assets(outputs)
			return staged
		part.staged = staged
		outputs.changes.append_array(staged.changes)
		for path in staged.mask_paths:
			if not path.is_empty():
				outputs.mask_paths.append(path)
		outputs.material_paths.append(staged.material_path)
	for change: Dictionary in outputs.changes:
		if _layer_asset_hash(change.path) != change.previous \
				or (not change.previous.is_empty() and DirAccess.copy_absolute(change.path, change.backup) != OK):
			entry.model.free()
			_discard_layer_assets(outputs)
			return _failure("Could not preserve generated layer asset " + String(change.path).get_file() + ".")
		# Windows rename can remove the destination before a failed move, so
		# include this path in rollback even if the move does not complete.
		change.published = true
		change.next = _layer_asset_hash(change.stage)
		if DirAccess.rename_absolute(change.stage, change.path) != OK:
			entry.model.free()
			_discard_layer_assets(outputs)
			return _failure("Could not replace generated layer asset " + String(change.path).get_file() + ".")
	for part in result.parts:
		var staged: Dictionary = part.staged
		var material := MaterialStore._load_material(staged.material_path)
		if not material or material.get_meta(Stack.MASKS, PackedStringArray()) != staged.mask_paths:
			entry.model.free()
			_discard_layer_assets(outputs)
			return _failure("Godot could not reopen the published layer material.")
		var node: MeshInstance3D = part.result.node
		var mesh := _mesh_override_resource(entry)
		# Replacing an external material changes the model's optimistic revision even
		# when its dependency path and generated UV2 stay identical.
		var revision_owner: Object = mesh if mesh else node
		revision_owner.set_meta(&"_dread_layer_publication", staged.operation)
		if node is RockFormation:
			node.set_formation_material(material)
		elif mesh:
			node.mesh.surface_set_material(part.result.surface, material)
		else:
			node.set_surface_override_material(part.result.surface, material)
	return _publish(entry, _summary(entry), outputs)


static func _stage_layer_assets(model_path: String, slot: String, stack: Dictionary, result: Dictionary) -> Dictionary:
	var model_name := model_path.get_file().get_basename().validate_filename()
	var asset_name := "%s_%s" % [model_name, (model_path + "\n" + slot).sha256_text().left(12)]
	var material_path := LAYER_MATERIAL_ROOT.path_join(asset_name).path_join(model_name + "_layers.tres")
	var mask_folder := LAYER_MASK_ROOT.path_join(asset_name)
	if not MaterialStore._project_path(material_path) or not MaterialStore._project_path(mask_folder):
		return _failure("The generated layer assets need regular project folders.")
	var operation := Crypto.new().generate_random_bytes(8).hex_encode()
	var outputs := {"ok": true, "operation": operation, "material_path": material_path, "mask_folder": mask_folder,
			"mask_paths": PackedStringArray(), "changes": []}
	var previous_material := MaterialStore._load_material(material_path) if FileAccess.file_exists(material_path) else null
	if FileAccess.file_exists(material_path) and (not previous_material
			or previous_material.get_meta(Stack.MODEL, "") != model_path or previous_material.get_meta(Stack.SLOT, "") != slot):
		return _failure("A different material already uses the generated layer path.")
	if DirAccess.make_dir_recursive_absolute(material_path.get_base_dir()) != OK or DirAccess.make_dir_recursive_absolute(mask_folder) != OK:
		return _failure("Could not create folders for the generated material and masks.")
	var packed: Image = result.baked.masks
	var channels := packed.get_data()
	for index in stack.layers.size():
		if index == 4:
			channels = result.baked.masks2.get_data()
		if stack.layers[index].has("targets") and slot not in stack.layers[index].targets:
			outputs.mask_paths.append("")
			continue
		var path := mask_folder.path_join("%s_layer_%02d_mask.png" % [model_name, index + 1])
		if FileAccess.file_exists(path) and not previous_material:
			_discard_layer_assets(outputs)
			return _failure("A different texture already uses the generated mask path.")
		outputs.mask_paths.append(path)
		var stage := _track_layer_write(outputs, path)
		var pixels := PackedByteArray()
		pixels.resize(packed.get_width() * packed.get_height())
		for pixel in pixels.size():
			pixels[pixel] = channels[pixel * 4 + index % 4]
		var image := Image.create_from_data(packed.get_width(), packed.get_height(), false, Image.FORMAT_L8, pixels)
		if image.save_png(stage) != OK:
			_discard_layer_assets(outputs)
			return _failure("Could not save generated mask " + path.get_file() + ".")
	var material: Material = result.compiled
	material.resource_name = model_name.capitalize() + " Layers"
	material.set_meta(Stack.MODEL, model_path)
	material.set_meta(Stack.SLOT, slot)
	material.set_meta(Stack.MASKS, outputs.mask_paths)
	var material_stage := _track_layer_write(outputs, material_path)
	var status := ResourceSaver.save(material, material_stage)
	if status == OK and previous_material:
		var uid := _uid(material_path)
		if uid != ResourceUID.INVALID_ID:
			status = ResourceSaver.set_uid(material_stage, uid)
	if status != OK:
		_discard_layer_assets(outputs)
		return _failure("Could not save the generated material.")
	return outputs


static func _track_layer_write(outputs: Dictionary, path: String) -> String:
	var name := ".layer_" + String(outputs.operation) + "_" + path.get_file()
	var stage := path.get_base_dir().path_join(name)
	outputs.changes.append({"path": path, "stage": stage, "backup": stage + ".backup",
			"previous": _layer_asset_hash(path), "published": false})
	return stage


static func _layer_asset_hash(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


static func _discard_layer_assets(outputs: Dictionary, rollback := true) -> void:
	for change: Dictionary in outputs.changes:
		if FileAccess.file_exists(change.stage):
			DirAccess.remove_absolute(change.stage)
		if rollback and change.published:
			var current := _layer_asset_hash(change.path)
			if current != change.previous:
				if not current.is_empty() and current != change.next:
					push_error("Generated layer asset changed during rollback. Preserved " + change.backup)
					continue
				var status := DirAccess.remove_absolute(change.path) if change.previous.is_empty() \
						else DirAccess.rename_absolute(change.backup, change.path)
				if status != OK:
					push_error("Could not restore the previous layer asset " + change.path)
					continue
		if FileAccess.file_exists(change.backup):
			DirAccess.remove_absolute(change.backup)


func _publish(entry: Dictionary, applied: Dictionary, outputs: Dictionary = {}) -> Dictionary:
	var model: Node3D = entry.model
	var path: String = entry.path
	var revision: String = entry.revision
	var resource: Resource = entry.asset
	if not _mesh_override_resource(entry):
		var scene := PackedScene.new()
		if scene.pack(model) != OK:
			model.free()
			if not outputs.is_empty():
				_discard_layer_assets(outputs)
			return _failure("Godot could not pack the updated model.")
		if resource is FoliageType:
			resource.source = scene
		else:
			resource = scene
	model.free()
	var stage: String = path.get_base_dir().path_join(".dread_material_slots_%s.%s" % [
		Crypto.new().generate_random_bytes(12).hex_encode(), path.get_extension()])
	var flags := ResourceSaver.FLAG_COMPRESS if BinaryHeader.is_compressed(path) else 0
	var status := ResourceSaver.save(resource, stage, flags)
	if status == OK:
		var uid := _uid(path)
		if uid != ResourceUID.INVALID_ID:
			status = ResourceSaver.set_uid(stage, uid)
	if status != OK or not _verify_stage(stage, applied.slots):
		if FileAccess.file_exists(stage):
			DirAccess.remove_absolute(stage)
		if not outputs.is_empty():
			_discard_layer_assets(outputs)
		return _failure("Godot could not validate the proposed material assignments.")
	var error: String = _replace_file.call(stage, path, revision)
	if not error.is_empty():
		DirAccess.remove_absolute(stage)
		if not outputs.is_empty():
			_discard_layer_assets(outputs)
		return _failure(error)
	if not outputs.is_empty():
		_discard_layer_assets(outputs, false)
		AssetPublication.notify_assets(outputs.mask_paths, true)
		AssetPublication.notify_assets(outputs.material_paths)
	return read(path)


static func _uid(path: String) -> int:
	if path.get_extension().to_lower() in ["tres", "tscn"]:
		var file := FileAccess.open(path, FileAccess.READ)
		var pattern := RegEx.create_from_string("uid=\"(uid://[a-z0-9]+)\"")
		var match_uid := pattern.search(file.get_line())
		return ResourceUID.text_to_id(match_uid.get_string(1)) if match_uid else ResourceUID.INVALID_ID
	return BinaryHeader.uid(path)


static func _verify_stage(path: String, expected: Array) -> bool:
	# The hidden sibling is deliberately outside the published catalogue.
	var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var instance := instance_of(asset)
	if not instance:
		return false
	var actual := rows({"asset": asset, "model": instance, "path": path})
	instance.free()
	return expected == actual
