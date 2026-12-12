extends RefCounted

const PublishedModels := preload("published_models.gd")
const GENERATED := &"_dread_kit_collision_generated"
const AUTHORED_STATE := &"_dread_kit_collision_authored_state"
const DEFAULT_BODY := "DreadKitCollision"
const MIN_BOX_SIZE := 0.02
const MAX_TRIANGLE_POINTS := 600000

var _replace_file: Callable


func _init(replace_file: Callable) -> void:
	_replace_file = replace_file


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


func read(path: Variant) -> Dictionary:
	var source := _read_source(path)
	return source.info if source.ok else source


func save(path: Variant, revision: Variant, operation: Variant, shape: Variant) -> Dictionary:
	if not revision is String or revision.is_empty():
		return _failure("Reload this prop before changing its collision.")
	if operation not in ["generate", "remove", "disable_authored", "restore_authored"]:
		return _failure("Choose a supported collision operation.")
	if operation == "generate" and shape not in ["box", "convex", "trimesh"]:
		return _failure("Choose Box, Convex Hull or Triangle Mesh.")
	var source := _read_source(path)
	if not source.ok:
		return source
	var info: Dictionary = source.info
	if not info.editable:
		return _failure(info.reason)
	if info.revision != revision:
		return _failure("The prop changed on disk. Reload it before changing its collision.")

	var text: String = source.text
	match operation:
		"generate":
			if info.custom_count > 0 or info.inherited_count > 0:
				return _failure("Disable existing authored collision before generating replacement shapes. Collision inside an instanced scene must be edited in that scene.")
			if info.mesh_count == 0:
				return _failure("This scene has no supported mesh geometry for static collision.")
			var stripped := _remove_generated(text, source.blocks, source.scene)
			if not stripped.ok:
				return stripped
			var generated := _generate(stripped.text, source.scene.meshes, shape)
			if not generated.ok:
				return generated
			text = generated.text
		"remove":
			if info.managed_count == 0:
				return _failure("This prop has no Creation Kit generated collision to remove.")
			var removed := _remove_generated(text, source.blocks, source.scene)
			if not removed.ok:
				return removed
			text = removed.text
		"disable_authored", "restore_authored":
			var disabling: bool = operation == "disable_authored"
			if disabling and info.custom_count == 0:
				return _failure("This prop has no active authored collision in local scene nodes.")
			if not disabling and info.disabled_count == 0:
				return _failure("There is no authored collision disabled by the Creation Kit.")
			if not disabling and info.managed_count > 0:
				return _failure("Remove the generated collision before restoring the authored collision.")
			var edited := _rewrite_authored(text, source.blocks, source.scene, disabling)
			if not edited.ok:
				return edited
			text = edited.text
	return _commit_scene(path, text, revision, info, operation)


func _read_source(path: Variant) -> Dictionary:
	if not path is String:
		return _failure("Select a published Static prop.")
	var root := PublishedModels.root()
	var kind := PublishedModels.entry_type(path)
	if kind.is_empty() or kind == "FoliageType" or path.begins_with(root.path_join("vegetation") + "/"):
		return _failure("Select a published Static model outside the vegetation library.")
	var result := {
		"path": path, "editable": false, "reason": "", "revision": "",
		"mesh_count": 0, "managed_count": 0, "custom_count": 0,
		"disabled_count": 0, "inherited_count": 0,
	}
	if kind != "PackedScene":
		result.mesh_count = 1
		result.reason = "This is a mesh resource. Use an authored Godot scene to save collision with the prop."
		return {"ok": true, "info": _with_ok(result)}

	var parsed := _inspect_scene(path)
	if not parsed.ok:
		return parsed
	result.mesh_count = parsed.meshes.size()
	result.managed_count = parsed.managed.size()
	result.custom_count = parsed.custom.size()
	result.disabled_count = parsed.disabled.size()
	result.inherited_count = parsed.inherited_count
	if path.get_extension().to_lower() != "tscn":
		result.inherited_count += result.managed_count + result.custom_count
		result.managed_count = 0
		result.custom_count = 0
		result.disabled_count = 0
		result.reason = "This is an imported or binary scene. Use an authored Godot .tscn to save collision with the prop."
		return {"ok": true, "info": _with_ok(result)}
	if not parsed.is_3d:
		result.reason = "The prop must have a Node3D scene root."
		return {"ok": true, "info": _with_ok(result)}

	var bytes := FileAccess.get_file_as_bytes(path)
	var text := bytes.get_string_from_utf8()
	var blocks := _scene_blocks(text)
	if bytes.is_empty() or text.to_utf8_buffer() != bytes or blocks.nodes.size() != parsed.node_count:
		result.reason = "The scene text layout could not be matched to the native scene. Open it in Godot to edit collision."
		return {"ok": true, "info": _with_ok(result)}
	var revision := _sha256(bytes)
	if parsed.revision != revision:
		return _failure("The prop changed while it was being read. Reload it and try again.")
	result.editable = true
	result.revision = revision
	return {"ok": true, "info": _with_ok(result), "text": text, "blocks": blocks, "scene": parsed}


static func _with_ok(result: Dictionary) -> Dictionary:
	result.ok = true
	return result


static func _inspect_scene(path: String) -> Dictionary:
	var revision := FileAccess.get_sha256(path)
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null or revision.is_empty():
		return _failure("Godot could not load the prop scene.")
	var instance := scene.instantiate()
	if instance == null:
		return _failure("Godot could not instantiate the prop scene.")
	var state := scene.get_state()
	var indices := {}
	for index in range(state.get_node_count()):
		var type := state.get_node_type(index)
		if type in [&"CollisionShape3D", &"CollisionPolygon3D", &"StaticBody3D"]:
			indices[String(state.get_node_path(index)).trim_prefix("./")] = index
	var result := {
		"ok": true, "revision": revision, "is_3d": instance is Node3D, "node_count": state.get_node_count(),
		"meshes": [], "managed": [], "custom": [], "disabled": [], "bodies": [], "inherited_count": 0,
	}
	_collect(instance, instance, Transform3D.IDENTITY, indices, instance is Node3D and instance.visible, result)
	instance.free()
	return result


static func _collect(root: Node, node: Node, relative: Transform3D, indices: Dictionary, geometry: bool, result: Dictionary) -> void:
	var local_index: int = indices.get(String(root.get_path_to(node)), -1) if node.owner == root else -1
	if node is MeshInstance3D and node.mesh != null and geometry and relative.is_finite() and absf(relative.basis.determinant()) > 0.0000001 and (
			node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY):
		var bounds: AABB = relative * node.mesh.get_aabb()
		if bounds.size.length_squared() > 0.0:
			result.meshes.append({"mesh": node.mesh, "transform": relative, "bounds": bounds, "name": String(node.name)})

	if node is StaticBody3D and node != root and local_index >= 0 and node.has_meta(GENERATED):
		if node.get_parent() == root and node.get_script() == null:
			result.bodies.append({"index": local_index, "name": String(node.name)})
	if (node is CollisionShape3D or node is CollisionPolygon3D) and node.get_parent() is StaticBody3D:
		var has_shape: bool = node.shape != null if node is CollisionShape3D else node.polygon.size() >= 3
		if has_shape:
			if local_index < 0:
				if not node.disabled:
					result.inherited_count += 1
			elif bool(node.get_meta(GENERATED, false)):
				result.managed.append({"index": local_index, "children": node.get_child_count()})
			elif node.disabled and int(node.get_meta(AUTHORED_STATE, 0)) in [1, 2]:
				result.disabled.append({"index": local_index, "state": int(node.get_meta(AUTHORED_STATE))})
			elif not node.disabled:
				result.custom.append({"index": local_index})

	for child: Node in node.get_children():
		var child_3d := child as Node3D
		var include_geometry := geometry and child_3d != null and child_3d.visible and not child_3d.top_level
		var transform: Transform3D = relative * child_3d.transform if include_geometry else relative
		_collect(root, child, transform, indices, include_geometry, result)


static func _scene_blocks(text: String) -> Dictionary:
	# A count check against SceneState prevents editing manual layouts with unsupported node headers.
	var pattern := RegEx.create_from_string("(?m)^\\[(gd_scene|ext_resource|sub_resource|node|connection|editable)[ \\t]+[^\\r\\n]*\\][ \\t]*\\r?$")
	var tags := pattern.search_all(text)
	var nodes: Array[Dictionary] = []
	var resources: Array[Dictionary] = []
	for index in range(tags.size()):
		var tag := tags[index]
		var block := {"start": tag.get_start(), "end": tags[index + 1].get_start() if index + 1 < tags.size() else text.length(), "header": tag.get_string()}
		match tag.get_string(1):
			"node":
				nodes.append(block)
			"sub_resource":
				resources.append(block)
	return {"nodes": nodes, "resources": resources}


static func _block_text(source: String, block: Dictionary) -> String:
	return source.substr(block.start, block.end - block.start)


static func _apply_patches(text: String, patches: Array[Dictionary]) -> String:
	patches.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.start < b.start)
	var parts := PackedStringArray()
	var cursor := 0
	for patch in patches:
		parts.append(text.substr(cursor, patch.start - cursor))
		parts.append(patch.text)
		cursor = patch.end
	parts.append(text.substr(cursor))
	return "".join(parts)


static func _remove_generated(text: String, blocks: Dictionary, scene: Dictionary) -> Dictionary:
	var patches: Array[Dictionary] = []
	var ids := {}
	var shape_ref := RegEx.create_from_string('(?m)^[ \\t]*shape[ \\t]*=[ \\t]*SubResource\\("([^"]+)"\\)')
	for node: Dictionary in scene.managed:
		if node.children > 0:
			return _failure("A generated collision shape now has child nodes. Edit that shape directly in Godot to keep its children.")
		var block: Dictionary = blocks.nodes[node.index]
		var shape := shape_ref.search(_block_text(text, block))
		if shape != null:
			ids[shape.get_string(1)] = true
		patches.append({"start": block.start, "end": block.end, "text": ""})
	var remainder := _apply_patches(text, patches)
	var marker := "metadata/" + String(GENERATED)
	var body_property := RegEx.create_from_string("(?m)^[ \\t]*([^;\\r\\n=]+?)[ \\t]*=")
	for node: Dictionary in scene.bodies:
		var block: Dictionary = blocks.nodes[node.index]
		var content := _block_text(text, block)
		var assignments := body_property.search_all(content, content.find("\n") + 1)
		if assignments.size() == 1 and assignments[0].get_string(1) == marker and remainder.count('"' + node.name + '"') == 1:
			patches.append({"start": block.start, "end": block.end, "text": ""})
	var resource_id := RegEx.create_from_string('\\bid="([^"]+)"')
	for block: Dictionary in blocks.resources:
		var id_match := resource_id.search(block.header)
		if id_match == null:
			continue
		var id := id_match.get_string(1)
		if ids.has(id) and _block_text(text, block).contains(marker + " = true") and not remainder.contains('SubResource("' + id + '")'):
			patches.append({"start": block.start, "end": block.end, "text": ""})
	return {"ok": true, "text": _apply_patches(text, patches)}


static func _rewrite_authored(text: String, blocks: Dictionary, scene: Dictionary, disabling: bool) -> Dictionary:
	var patches: Array[Dictionary] = []
	var newline := "\r\n" if text.contains("\r\n") else "\n"
	var property := RegEx.create_from_string("(?m)^[ \\t]*disabled[ \\t]*=[ \\t]*(true|false)[ \\t]*(?:;[^\\r\\n]*)?(?:\\r?\\n|$)")
	var marker := "metadata/" + String(AUTHORED_STATE)
	var marked := RegEx.create_from_string("(?m)^[ \\t]*" + marker + "[ \\t]*=[ \\t]*[12][ \\t]*(?:\\r?\\n|$)")
	var nodes: Array = scene.custom if disabling else scene.disabled
	for node: Dictionary in nodes:
		var block: Dictionary = blocks.nodes[node.index]
		var content := _block_text(text, block)
		var flag := property.search(content)
		var position := content.find("\n") + 1
		if position <= 0:
			return _failure("Godot could not locate a collision node's properties.")
		if disabling:
			var state := 1
			if flag == null:
				content = content.insert(position, "disabled = true" + newline)
			else:
				state = 2
				content = content.erase(flag.get_start(1), flag.get_end(1) - flag.get_start(1)).insert(flag.get_start(1), "true")
			content = content.insert(position, marker + " = %d" % state + newline)
		else:
			if flag != null:
				if node.state == 1:
					content = content.erase(flag.get_start(), flag.get_end() - flag.get_start())
				else:
					content = content.erase(flag.get_start(1), flag.get_end(1) - flag.get_start(1)).insert(flag.get_start(1), "false")
			content = marked.sub(content, "", false)
		patches.append({"start": block.start, "end": block.end, "text": content})
	return {"ok": true, "text": _apply_patches(text, patches)}


static func _generate(text: String, meshes: Array, mode: String) -> Dictionary:
	var blocks := _scene_blocks(text)
	if blocks.nodes.is_empty():
		return _failure("Godot could not locate a scene root for the generated collision.")
	var newline := "\r\n" if text.contains("\r\n") else "\n"
	var name := DEFAULT_BODY
	var suffix := 2
	while text.contains('name="' + name + '"'):
		name = DEFAULT_BODY + str(suffix)
		suffix += 1
	var marker := "metadata/" + String(GENERATED) + " = true"
	var body := ['[node name="%s" type="StaticBody3D" parent="."]' % name, marker, ""]
	var resources := PackedStringArray()
	var resource_key := Crypto.new().generate_random_bytes(8).hex_encode()
	var total_points := 0
	var shape_index := 0
	for data: Dictionary in meshes:
		var mesh: Mesh = data.mesh
		var transform: Transform3D = data.transform
		var bounds: AABB = data.bounds
		var type := "BoxShape3D"
		var property := "size"
		var center := Vector3.ZERO
		var value: Variant
		match mode:
			"box":
				center = bounds.get_center()
				value = Vector3(maxf(bounds.size.x, MIN_BOX_SIZE), maxf(bounds.size.y, MIN_BOX_SIZE), maxf(bounds.size.z, MIN_BOX_SIZE))
			"convex", "trimesh":
				var points: PackedVector3Array
				if mode == "convex":
					type = "ConvexPolygonShape3D"
					property = "points"
					if _has_volume(mesh.get_faces()):
						var hull := mesh.create_convex_shape(true, false)
						if hull != null:
							points = hull.points
					for index in range(points.size()):
						points[index] = transform * points[index]
				else:
					type = "ConcavePolygonShape3D"
					property = "data"
					points = mesh.get_faces()
					if points.size() + total_points <= MAX_TRIANGLE_POINTS:
						points = _triangle_points(points, transform)
				total_points += points.size()
				if total_points > MAX_TRIANGLE_POINTS:
					return _failure("The collision mesh is too dense for this prop. Choose Box or Convex Hull.")
				if points.size() < (4 if mode == "convex" else 3):
					return _failure("Mesh %s cannot create %s collision. Try Box or another shape." % [data.name, mode])
				value = points
		shape_index += 1
		var id := "DreadKitCollision_%s_%d" % [resource_key, shape_index]
		resources.append_array(['[sub_resource type="%s" id="%s"]' % [type, id], "%s = %s" % [property, var_to_str(value)], marker, ""])
		body.append('[node name="Shape%d" type="CollisionShape3D" parent="%s"]' % [shape_index, name])
		if center != Vector3.ZERO:
			body.append("position = " + var_to_str(center))
		body.append('shape = SubResource("%s")' % id)
		body.append(marker)
		body.append("")
	var first: int = blocks.nodes.front().start
	var last: int = blocks.nodes.back().end
	var separator := "" if last > 0 and text[last - 1] == "\n" else newline
	var result := text.insert(last, separator + newline.join(body) + newline).insert(first, newline.join(resources) + newline)
	return {"ok": true, "text": result}


static func _has_volume(points: PackedVector3Array) -> bool:
	if points.size() < 4:
		return false
	var origin := points[0]
	var axis := Vector3.ZERO
	for point in points:
		var offset := point - origin
		if offset.length_squared() > axis.length_squared():
			axis = offset
	if axis.length_squared() <= 0.0:
		return false
	var normal := Vector3.ZERO
	for point in points:
		var perpendicular := axis.cross(point - origin)
		if perpendicular.length_squared() > normal.length_squared():
			normal = perpendicular
	if normal.length_squared() <= 0.0:
		return false
	normal = normal.normalized()
	var tolerance := axis.length() * 0.000001
	for point in points:
		if absf(normal.dot(point - origin)) > tolerance:
			return true
	return false


static func _triangle_points(points: PackedVector3Array, transform: Transform3D) -> PackedVector3Array:
	var flipped := transform.basis.determinant() < 0.0
	var result := PackedVector3Array()
	result.resize(points.size())
	var count := 0
	for index in range(0, points.size(), 3):
		var first := transform * points[index]
		var second := transform * points[index + (2 if flipped else 1)]
		var third := transform * points[index + (1 if flipped else 2)]
		var area := (second - first).cross(third - first).length_squared()
		if not is_finite(area) or area <= 0.0000000000000001:
			continue
		result[count] = first
		result[count + 1] = second
		result[count + 2] = third
		count += 3
	result.resize(count)
	return result


func _commit_scene(path: String, text: String, revision: String, previous: Dictionary, operation: String) -> Dictionary:
	# Keeping the hidden stage in the same folder lets Godot validate relative ExtResource paths.
	var id := Crypto.new().generate_random_bytes(12).hex_encode()
	var stage := path.get_base_dir().path_join(".dread_collision_" + id + ".tscn")
	var file := FileAccess.open(stage, FileAccess.WRITE)
	if file == null:
		return _failure("Could not stage the collision scene beside the prop.")
	file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	var checked := _inspect_scene(stage) if error == OK else {"ok": false}
	if not checked.ok or not _is_expected(checked, previous, operation):
		DirAccess.remove_absolute(stage)
		return _failure("Godot could not validate the proposed collision scene. The original prop was kept.")
	var commit_error: String = _replace_file.call(stage, path, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(stage)
		return _failure(commit_error)
	return read(path)


static func _is_expected(next: Dictionary, previous: Dictionary, operation: String) -> bool:
	if next.meshes.size() != previous.mesh_count or next.inherited_count != previous.inherited_count:
		return false
	match operation:
		"generate":
			return next.managed.size() == previous.mesh_count and next.custom.is_empty() and next.disabled.size() == previous.disabled_count
		"remove":
			return next.managed.is_empty() and next.custom.size() == previous.custom_count and next.disabled.size() == previous.disabled_count
		"disable_authored":
			return next.custom.is_empty() and next.disabled.size() == previous.disabled_count + previous.custom_count and next.managed.size() == previous.managed_count
		"restore_authored":
			return next.disabled.is_empty() and next.custom.size() == previous.custom_count + previous.disabled_count and next.managed.is_empty()
	return false


static func _sha256(bytes: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish().hex_encode()
