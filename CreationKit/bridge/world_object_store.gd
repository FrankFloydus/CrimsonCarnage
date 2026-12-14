extends RefCounted

const ContentBridge := preload("content_bridge.gd")
const PublishedModels := preload("published_models.gd")
const MaterialStore := preload("material_store.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const PlacedFoliage := preload("res://scripts/world/placed_foliage.gd")
const Generated := preload("res://scripts/world/region_generated_objects.gd")
const MANAGED := &"_dread_world_object"

var container: Node3D
var catalog: Array[Dictionary] = []
var _assets: Dictionary[String, String] = {}
var _level_path: String
var _path: String
var _original: PackedScene
var _revision: String
var _level_revision: String


func _init(level: Node3D) -> void:
	var objects := level.get_node_or_null("WorldObjects") as Node3D
	if objects == null or objects.owner != level:
		return
	_path = objects.scene_file_path
	_level_path = level.scene_file_path
	if not _safe_path() or _level_path.is_empty():
		return
	_revision = FileAccess.get_sha256(_path)
	_level_revision = FileAccess.get_sha256(_level_path)
	if _revision.is_empty() or _level_revision.is_empty():
		return
	_original = ResourceLoader.load(_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if _original == null or not current():
		return
	container = objects
	var vegetation := PublishedModels.root().path_join("vegetation") + "/"
	for entry in PublishedModels.collect():
		var path: String = entry.path
		var plant := path.begins_with(vegetation)
		if plant and entry.type != "FoliageType" and entry.type != "PackedScene":
			continue
		var family := path.get_base_dir().get_file().capitalize()
		catalog.append({"name": entry.name, "group": "Vegetation" if plant else family, "asset": path})
		_assets[path] = entry.type


func _safe_path() -> bool:
	return _path.begins_with("res://world/") and _path.get_file() == "world_objects.tscn" \
			and MaterialStore._project_path(_path) and FileAccess.file_exists(_path)


func terrain_published(previous: String, revision: String) -> void:
	# A palette updates the parent level. The independent object scene
	# keeps its own revision and must still pass current() before any write.
	if not previous.is_empty() and _level_revision == previous and revision != previous \
			and not revision.is_empty() and FileAccess.get_sha256(_level_path) == revision:
		_level_revision = revision


func current() -> bool:
	return _safe_path() and FileAccess.get_sha256(_path) == _revision \
			and FileAccess.get_sha256(_level_path) == _level_revision


func available(path: String) -> bool:
	return _assets.has(path) and PublishedModels.entry_type(path) == _assets[path]


static func asset_path(node: Node3D) -> String:
	if not node.get_meta(MANAGED, false):
		return ""
	var model := node.get_node_or_null("Model")
	if model is PlacedFoliage and model.species != null:
		return model.species.resource_path
	if model != null and not model.scene_file_path.is_empty():
		return model.scene_file_path
	if model is MeshInstance3D and model.mesh != null:
		return model.mesh.resource_path
	return ""


static func make_model(source: Resource, editing := false) -> Node3D:
	var model: Node3D
	if source is PackedScene:
		# Packing a runtime instance writes all non-default root properties
		# (including the current mesh and material) as placement overrides.
		var instance: Node = source.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE if editing else PackedScene.GEN_EDIT_STATE_DISABLED)
		if not instance is Node3D:
			if instance != null:
				instance.free()
			return null
		model = instance
	elif source is Mesh:
		var mesh := MeshInstance3D.new()
		mesh.mesh = source
		model = mesh
	elif source is FoliageType:
		var plant := PlacedFoliage.new()
		plant.species = source
		model = plant
	else:
		return null
	if not model is MeshInstance3D and model.find_children("*", "MeshInstance3D", true, false).is_empty():
		model.free()
		return null
	model.name = "Model"
	return model


func make_object(asset: String, parent: Node3D, id: String, editing := false) -> Node3D:
	if not available(asset):
		return null
	var model := make_model(ResourceLoader.load(asset), editing)
	if model == null:
		return null
	var wrapper := Node3D.new()
	wrapper.name = id
	wrapper.set_meta(MANAGED, true)
	parent.add_child(wrapper)
	wrapper.owner = parent
	wrapper.add_child(model)
	model.owner = parent
	return wrapper


func overridden_instances() -> Dictionary:
	# A placement edited outside the Kit can deliberately override a model
	# property. Never replace such a node with a bare instance in the preview.
	var result := {}
	if _original:
		var state := _original.get_state()
		for i in state.get_node_count():
			if state.get_node_name(i) == &"Model" and state.get_node_instance(i) and state.get_node_property_count(i) > 0:
				result[NodePath(str(state.get_node_path(i)).trim_prefix("./"))] = true
	return result


func save(records: Dictionary, regional_edits: Variant = null) -> String:
	if container == null or not current():
		return "World objects changed on disk. Reopen this world before saving."
	if regional_edits == null:
		regional_edits = container.get_meta(Generated.EDITS, {})
	# Rebuild from the pristine editable scene. Hidden, ghosted, deleted and
	# runtime-only preview nodes must never leak into authored object data.
	# Retain the source state on nested instances across subsequent saves too.
	var root := _original.instantiate(PackedScene.GEN_EDIT_STATE_MAIN) as Node3D
	if root == null:
		return "Cannot load the original world objects."
	var reason := _apply_records(root, records)
	if regional_edits is Dictionary:
		for id: String in regional_edits:
			if not Generated.valid_edit(id, regional_edits[id]):
				root.free()
				return "Invalid generated object change. Restore it before saving."
		if regional_edits.is_empty():
			root.remove_meta(Generated.EDITS)
		else:
			root.set_meta(Generated.EDITS, regional_edits)
	var scene := PackedScene.new()
	if reason.is_empty() and scene.pack(root) != OK:
		reason = "Could not pack the world objects."
	root.free()
	if not reason.is_empty():
		return reason
	var staging := ContentBridge.STAGING
	if DirAccess.make_dir_recursive_absolute(staging) != OK or DirAccess.open("res://.godot").is_link("creation_kit"):
		return "Cannot create the staging directory for world objects."
	var staged := staging.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + ".tscn")
	var result := ResourceSaver.save(scene, staged)
	if result == OK:
		result = ResourceSaver.set_uid(staged, _scene_uid())
	if result != OK:
		reason = "Cannot save world objects. " + error_string(result)
	elif not _verify(staged, records, regional_edits):
		reason = "Staged world object references or transforms did not match the preview."
	elif not current():
		reason = "World objects changed during save. Reopen this world."
	else:
		var revision := FileAccess.get_sha256(staged)
		reason = _commit(staged)
		if reason.is_empty():
			_revision = revision
			if regional_edits is Dictionary:
				if regional_edits.is_empty():
					container.remove_meta(Generated.EDITS)
				else:
					container.set_meta(Generated.EDITS, regional_edits.duplicate(true))
			Publication.notify_saved(_level_path, _path)
	if FileAccess.file_exists(staged):
		DirAccess.remove_absolute(staged)
	return reason


func _apply_records(root: Node3D, records: Dictionary) -> String:
	for node in root.get_children():
		if node is Node3D and not asset_path(node).is_empty() and not records.has(str(node.name)):
			node.free()
	for id: String in records:
		var record: Dictionary = records[id]
		var node := root.get_node_or_null(NodePath(id)) as Node3D
		if node == null:
			node = make_object(record.asset, root, id, true)
		if node == null or asset_path(node) != record.asset:
			return "A model is missing or has changed. Check the base object for " + id + "."
		node.transform = record.transform
	return ""


func _verify(staged: String, records: Dictionary, regional_edits: Variant = null) -> bool:
	var checked := ResourceLoader.load(staged, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if checked == null:
		return false
	var root := checked.instantiate() as Node3D
	if root == null:
		return false
	var count := 0
	var valid := true
	if regional_edits is Dictionary:
		var actual: Dictionary = root.get_meta(Generated.EDITS, {})
		valid = actual.size() == regional_edits.size()
		for id: String in regional_edits:
			var record: Dictionary = actual.get(id, {})
			if not Generated.valid_edit(id, record) or record.removed != regional_edits[id].removed \
					or record.get("retain_pose", false) != regional_edits[id].get("retain_pose", false) \
					or not record.pose.is_equal_approx(regional_edits[id].pose):
				valid = false
				break
	for node in root.get_children():
		if not node is Node3D or asset_path(node).is_empty():
			continue
		var record: Dictionary = records.get(str(node.name), {})
		if record.is_empty() or record.asset != asset_path(node) or not node.transform.is_equal_approx(record.transform):
			valid = false
			break
		count += 1
	root.free()
	return valid and count == records.size()


func _scene_uid() -> int:
	var file := FileAccess.open(_path, FileAccess.READ)
	if file != null:
		var uid := RegEx.create_from_string('\\buid="(uid://[a-z0-9]+)"').search(file.get_line())
		if uid != null:
			return ResourceUID.text_to_id(uid.get_string(1))
	return ResourceUID.create_id()


func _commit(staged: String) -> String:
	if OS.get_name() == "Windows":
		# Use the same target mutex, in-lock SHA-256 check and ReplaceFile as other Kit saves.
		OS.set_environment("CREATION_KIT_COMMIT_SOURCE", ProjectSettings.globalize_path(staged))
		OS.set_environment("CREATION_KIT_COMMIT_TARGET", ProjectSettings.globalize_path(_path))
		OS.set_environment("CREATION_KIT_COMMIT_REVISION", _revision)
		OS.set_environment("CREATION_KIT_COMMIT_REMOVE", "0")
		var output: Array = []
		var code := OS.execute("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", ContentBridge.COMMIT_WINDOWS], output, true)
		if code != 0:
			var message := String(output[0]).strip_edges().replace("The preset", "The world object scene") if not output.is_empty() else ""
			return "Could not publish world objects. " + message
		return ""
	return "" if DirAccess.rename_absolute(staged, _path) == OK else "Could not publish world objects."
