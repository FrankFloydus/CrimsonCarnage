extends RefCounted

# Publish a separate authorable FoliageType. Existing references, painted
# layers and generated shadow geometry on the source stay intact.
const Slots := preload("model_material_slots.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const SOURCE := &"_dread_atlas_source"
const REVISION := &"_dread_atlas_revision"
const BORDER := 8
const MAX_TILE := 1024
const MAX_EDGE := 4096


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func publish(request: Dictionary) -> Dictionary:
	var path := str(request.get("path", ""))
	var root := Slots.PublishedModels.root().path_join("vegetation")
	if not path.begins_with(root + "/") or not Slots.MaterialStore._project_path(path):
		return _error("Select a published plant or tree.")
	var entry := Slots.open(path)
	if not entry.ok:
		return entry
	var result := _publish(entry, root, str(request.get("revision", "")))
	entry.model.free()
	return result


static func _publish(entry: Dictionary, root: String, revision: String) -> Dictionary:
	if revision != "" and revision != entry.revision:
		return _error("The source changed. Refresh the plant first.")
	var path: String = entry.path
	var rows := Slots.rows(entry)
	if rows.is_empty():
		return _error("This plant has no visible material.")
	if rows.size() == 1 and not rows[0].material_path.is_empty():
		return {"ok": true, "path": path, "revision": entry.revision, "material_path": rows[0].material_path,
			"source": path, "created": false}
	var folder := path.get_base_dir()
	if folder.get_file() != "variations":
		folder = folder.path_join("variations")
	var stem := path.get_file().get_basename() + "_atlas"
	var target := folder.path_join(stem + ".tres")
	var family := folder.get_base_dir().trim_prefix(root + "/")
	var material_path := "res://materials/vegetation".path_join(family).path_join(stem + ".tres")
	var textures := "res://textures/vegetation".path_join(family).path_join(stem)
	for output in [target, material_path, textures]:
		if not Slots.MaterialStore._project_path(output):
			return _error("The atlas needs regular project paths.")
	var result := {"ok": true, "path": target, "material_path": material_path, "source": path, "created": false}
	if FileAccess.file_exists(target):
		var existing := Slots.open(target)
		if existing.ok:
			var current := Slots.rows(existing)
			existing.model.free()
			if existing.asset.get_meta(SOURCE, "") == path and existing.asset.get_meta(REVISION, "") == entry.revision \
					and current.size() == 1 and not current[0].material_path.is_empty():
				result.revision = existing.revision
				result.material_path = current[0].material_path
				return result
		return _error("A different or earlier variation already uses " + target + ". No files changed.")
	if FileAccess.file_exists(material_path):
		return _error("The atlas material already exists. No files changed.")
	var lock := target.get_base_dir().path_join("." + stem + ".lock")
	if DirAccess.make_dir_recursive_absolute(folder) != OK or DirAccess.make_dir_absolute(lock) != OK:
		return _error("Cannot reserve the atlas variation for writing.")
	var writes := {}
	var built := _build(entry, target, material_path, textures, writes)
	if built.ok:
		result.revision = FileAccess.get_sha256(target)
		result.created = true
		Publication.notify_assets(PackedStringArray(writes.keys()))
	else:
		var files := writes.keys()
		files.reverse()
		for file in files:
			if FileAccess.get_sha256(file) == writes[file]:
				DirAccess.remove_absolute(file)
	DirAccess.remove_absolute(lock)
	return result if built.ok else built


static func _write(resource: Resource, path: String, writes: Dictionary) -> bool:
	if FileAccess.file_exists(path) or DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var stage := path.get_base_dir().path_join(".atlas_" + Crypto.new().generate_random_bytes(6).hex_encode() + "_" + path.get_file())
	var ok := ResourceSaver.save(resource, stage) == OK
	if ok:
		ok = ResourceLoader.load(stage, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP) != null
	if not ok or FileAccess.file_exists(path) or DirAccess.rename_absolute(stage, path) != OK:
		DirAccess.remove_absolute(stage)
		return false
	writes[path] = FileAccess.get_sha256(path)
	return true


static func _build(entry: Dictionary, target: String, material_path: String, textures: String, writes: Dictionary) -> Dictionary:
	var root: Node3D = entry.model
	var pieces: Array[Dictionary] = []
	for n: MeshInstance3D in Slots._mesh_nodes(root):
		if not n.mesh or n.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		var mesh: Mesh = n.mesh.get_meta(Slots.Stack.ORIGINAL, n.mesh)
		if n.get_parent() != root or n.transform != Transform3D.IDENTITY or n.skin or mesh.get_blend_shape_count():
			return _error("The atlas requires static plant parts in the same local space.")
		for surface in mesh.get_surface_count():
			var base := Slots.Stack.source(n.get_active_material(surface)) as BaseMaterial3D
			if not base or not base.albedo_texture or base.uv1_triplanar or base.albedo_color != Color.WHITE:
				return _error("Atlas conversion needs UV-mapped foliage materials with untinted albedo maps.")
			var arrays := mesh.surface_get_arrays(surface)
			if mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES or arrays[Mesh.ARRAY_TEX_UV] == null \
					or arrays[Mesh.ARRAY_INDEX] == null or arrays[Mesh.ARRAY_TANGENT] == null:
				return _error("The plant needs indexed triangles, UVs and tangents.")
			var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			var bounds := Rect2()
			for i in uv.size():
				uv[i] = uv[i] * Vector2(base.uv1_scale.x, base.uv1_scale.y) + Vector2(base.uv1_offset.x, base.uv1_offset.y)
				if not uv[i].is_finite():
					return _error("The source has invalid texture coordinates.")
				bounds = Rect2(uv[i], Vector2.ZERO) if i == 0 else bounds.expand(uv[i])
			arrays[Mesh.ARRAY_TEX_UV] = uv
			var start := (bounds.position + Vector2.ONE * 0.0001).floor()
			var end := (bounds.end - Vector2.ONE * 0.0001).ceil()
			if (end - start).x > 16 or (end - start).y > 16:
				return _error("This plant repeats its texture more than 16 times.")
			pieces.append({"node": n, "base": base, "arrays": arrays, "start": start, "repeat": Vector2i((end - start).max(Vector2.ONE)),
				"lods": RenderingServer.mesh_get_surface(mesh.get_rid(), surface).get("lods", [])})
	if pieces.is_empty() or pieces.size() > 16:
		return _error("The plant must contain 1 to 16 visible parts.")
	var selected: BaseMaterial3D = pieces.front().base
	for piece in pieces:
		if piece.base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or piece.node.name == &"Foliage":
			selected = piece.base
	var material := selected.duplicate() as BaseMaterial3D
	material.set_meta(&"dread_material_type", "Foliage")
	material.resource_name = target.get_file().get_basename().capitalize()
	material.uv1_scale = Vector3.ONE
	material.uv1_offset = Vector3.ZERO
	material.texture_repeat = false
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if not _shared_maps(pieces, selected) and not _pack_maps(pieces, material, textures, writes):
		return _error("Cannot pack the source maps. Check the texture paths, UV repeats and image formats.")
	if not _write(material, material_path, writes):
		return _error("Could not save the new foliage material.")
	var linked := ResourceLoader.load(material_path, "", ResourceLoader.CACHE_MODE_IGNORE) as Material
	if not linked or not _merge(root, pieces, linked):
		return _error("The plant parts have incompatible geometry.")
	var scene := PackedScene.new()
	if scene.pack(root) != OK:
		return _error("Cannot pack the atlas scene.")
	var variation := entry.asset.duplicate() as FoliageType if entry.asset is FoliageType else FoliageType.new()
	variation.resource_name = material.resource_name
	variation.source = scene
	variation.set_meta(SOURCE, entry.path)
	variation.set_meta(REVISION, entry.revision)
	if FileAccess.get_sha256(entry.path) != entry.revision or not _write(variation, target, writes):
		return _error("The source changed or the new variation could not be saved.")
	var check := Slots.open(target)
	if not check.ok:
		return check
	var rows := Slots.rows(check)
	check.model.free()
	if rows.size() != 1 or rows[0].material_path != material_path:
		return _error("The new foliage material failed readback.")
	return {"ok": true}


static func _shared_maps(pieces: Array[Dictionary], selected: BaseMaterial3D) -> bool:
	for piece in pieces:
		if piece.start != Vector2.ZERO or piece.repeat != Vector2i.ONE:
			return false
		for field in [&"albedo_texture", &"roughness_texture", &"normal_texture", &"ao_texture", &"metallic_texture"]:
			var tex: Texture2D = piece.base.get(field)
			var other: Texture2D = selected.get(field)
			if tex != other and (not tex or not other or tex.resource_path.is_empty() or tex.resource_path != other.resource_path):
				return false
	return true


static func _tile(base: BaseMaterial3D, channel: String, size: Vector2i) -> Image:
	var texture: Texture2D = base.get(channel)
	var image: Image
	if texture:
		image = texture.get_image()
		if not image or (image.is_compressed() and image.decompress() != OK):
			return null
		image.clear_mipmaps()
		if channel == "albedo_texture" and base.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
			image.convert(Image.FORMAT_RGB8)
		image.convert(Image.FORMAT_RGBA8)
		if image.get_size() != size:
			image.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	else:
		image = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		image.fill(Color(0.5, 0.5, 1) if channel == "normal_texture" else Color(1, base.roughness, base.metallic))
	return image


static func _pack_maps(pieces: Array[Dictionary], material: BaseMaterial3D, prefix: String, writes: Dictionary) -> bool:
	# Leave a gutter on every side of each chart, including the repeated bark strip.
	var columns := ceili(sqrt(pieces.size()))
	var edge := mini(MAX_TILE, MAX_EDGE / columns)
	var size := Vector2i(columns, ceili(float(pieces.size()) / columns)) * edge
	for i in pieces.size():
		var piece := pieces[i]
		var base: BaseMaterial3D = piece.base
		if base.roughness_texture and (base.roughness_texture_channel != BaseMaterial3D.TEXTURE_CHANNEL_GREEN \
				or (base.ao_texture and base.ao_texture != base.roughness_texture) \
				or (base.metallic_texture and base.metallic_texture != base.roughness_texture)):
			return false
		if not base.roughness_texture and (base.ao_texture or base.metallic_texture):
			return false
		var cell := Vector2i(i % columns, i / columns) * edge + Vector2i.ONE * BORDER
		var tile: Vector2i = (Vector2i.ONE * (edge - 2 * BORDER)) / piece.repeat
		piece.cell = cell
		piece.tile = tile
		var uv: PackedVector2Array = piece.arrays[Mesh.ARRAY_TEX_UV]
		for j in uv.size():
			uv[j] = (Vector2(cell) + (uv[j] - piece.start) * Vector2(tile)) / Vector2(size)
		piece.arrays[Mesh.ARRAY_TEX_UV] = uv
	for channel: String in ["albedo_texture", "normal_texture", "roughness_texture"]:
		var atlas := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		for piece in pieces:
			var tile := _tile(piece.base, channel, piece.tile)
			if not tile:
				return false
			var rect := Rect2i(Vector2i.ZERO, piece.tile)
			for y in piece.repeat.y:
				for x in piece.repeat.x:
					atlas.blit_rect(tile, rect, piece.cell + Vector2i(x, y) * piece.tile)
			var block := Rect2i(piece.cell, piece.repeat * piece.tile)
			var left := atlas.get_region(Rect2i(block.position, Vector2i(1, block.size.y)))
			var right := atlas.get_region(Rect2i(block.end.x - 1, block.position.y, 1, block.size.y))
			for j in range(1, BORDER + 1):
				atlas.blit_rect(left, Rect2i(Vector2i.ZERO, left.get_size()), block.position - Vector2i(j, 0))
				atlas.blit_rect(right, Rect2i(Vector2i.ZERO, right.get_size()), block.position + Vector2i(block.size.x - 1 + j, 0))
			var width := block.size.x + BORDER * 2
			var x := block.position.x - BORDER
			var top := atlas.get_region(Rect2i(x, block.position.y, width, 1))
			var bottom := atlas.get_region(Rect2i(x, block.end.y - 1, width, 1))
			for j in range(1, BORDER + 1):
				atlas.blit_rect(top, Rect2i(0, 0, width, 1), Vector2i(x, block.position.y - j))
				atlas.blit_rect(bottom, Rect2i(0, 0, width, 1), Vector2i(x, block.end.y - 1 + j))
		atlas.generate_mipmaps(channel == "normal_texture")
		var suffix: String = {"albedo_texture": "_A", "normal_texture": "_N", "roughness_texture": "_ORM"}[channel]
		var path := prefix + suffix + ".res"
		if not _write(ImageTexture.create_from_image(atlas), path, writes):
			return false
		var texture := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		if not texture:
			return false
		material.set(channel, texture)
	material.normal_enabled = true
	material.ao_enabled = pieces.any(func(p): return p.base.ao_enabled)
	material.ao_texture = material.roughness_texture
	material.metallic_texture = material.roughness_texture
	material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	material.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	material.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	material.roughness = 1.0
	material.metallic = 1.0
	return true


static func _merge(root: Node3D, pieces: Array[Dictionary], material: Material) -> bool:
	var merged := []
	merged.resize(Mesh.ARRAY_MAX)
	var thresholds := {}
	var first: MeshInstance3D = pieces.front().node
	var mixed_shadows := false
	for piece in pieces:
		var arrays: Array = piece.arrays
		var offset: int = merged[Mesh.ARRAY_VERTEX].size() if merged[Mesh.ARRAY_VERTEX] != null else 0
		piece.offset = offset
		mixed_shadows = mixed_shadows or first.cast_shadow != piece.node.cast_shadow
		for attr in Mesh.ARRAY_MAX:
			if offset and (arrays[attr] == null) != (merged[attr] == null):
				return false
			if arrays[attr] == null:
				continue
			if attr >= Mesh.ARRAY_CUSTOM0 and attr < Mesh.ARRAY_INDEX:
				return false
			if attr == Mesh.ARRAY_INDEX:
				for i in arrays[attr].size():
					arrays[attr][i] += offset
			if offset:
				merged[attr].append_array(arrays[attr])
			else:
				merged[attr] = arrays[attr].duplicate()
		for lod in piece.lods:
			thresholds[lod.edge_length] = true
	var lods := {}
	for threshold in thresholds:
		var combined := PackedInt32Array()
		for piece in pieces:
			var level := {}
			for lod in piece.lods:
				if lod.edge_length <= threshold and (level.is_empty() or level.edge_length < lod.edge_length):
					level = lod
			if level.is_empty():
				combined.append_array(piece.arrays[Mesh.ARRAY_INDEX])
			else:
				var bytes: PackedByteArray = level.index_data
				var stride := 2 if piece.arrays[Mesh.ARRAY_VERTEX].size() <= 65536 else 4
				for at in range(0, bytes.size(), stride):
					combined.append(piece.offset + (bytes.decode_u16(at) if stride == 2 else bytes.decode_u32(at)))
		lods[threshold] = combined
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, merged, [], lods)
	if mesh.get_surface_count() != 1:
		return false
	mesh.surface_set_name(0, "Foliage")
	mesh.surface_set_material(0, material)
	var visual := MeshInstance3D.new()
	visual.name = "Plant"
	visual.mesh = mesh
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if mixed_shadows else first.cast_shadow
	visual.layers = first.layers
	var processed := {}
	for piece in pieces:
		var node: MeshInstance3D = piece.node
		if processed.has(node):
			continue
		processed[node] = true
		visual.extra_cull_margin = maxf(visual.extra_cull_margin, node.extra_cull_margin)
		if mixed_shadows and node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		elif node.get_child_count() == 0:
			root.remove_child(node)
		else:
			node.mesh = null
			node.material_override = null
	for node: MeshInstance3D in processed:
		if not node.get_parent():
			node.free()
	root.add_child(visual, true)
	visual.owner = root
	root.remove_meta(Slots.MESH_STACK)
	return true

