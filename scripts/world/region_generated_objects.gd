@tool
extends Node3D

# Generated objects are ephemeral children of the native streaming tiles.
# A tile owns its batches, so unloading and origin shifts also apply to them.
const TREE_WIND := &"_crimson_catalogue_tree_wind"
const EDITS := &"regional_object_edits"
const PICK_SOURCE := &"_regional_pick_source"
const PICK_PART := &"_regional_pick_part"
const Directional := preload("directional_material.gd")

signal partition_changed(key: String)


# Use the generator's original world XZ, never the transformed position, tile
# order, height or batch index. Heights and orientations can change on a bake.
static func source_key(point: Vector3) -> Vector2i:
	return Partition.source_key(point)


static func edit_id(partition: String, asset: String, source: Vector2i) -> String:
	var key := "%s\n%s\n%d,%d" % [partition, asset, source.x, source.y]
	return "regional:" + key.sha256_text()


static func valid_edit(id: String, edit: Dictionary) -> bool:
	if not edit.get("partition") is String or not edit.get("asset") is String \
			or not edit.get("source") is Vector2i or not edit.get("pose") is Transform3D \
			or not edit.get("removed") is bool:
		return false
	var pose: Transform3D = edit.pose
	return pose.is_finite() and pose.basis.determinant() > 0.0 and id == edit_id(edit.partition, edit.asset, edit.source)


class Partition:
	extends RefCounted

	var world: StreamingWorld
	var tiles: Node3D
	var data: Resource
	var cells: Dictionary
	var indexed := false
	var key := ""
	var sources := {}
	var edits := {}
	var incoming := {}
	var finishes := {}

	static func source_key(point: Vector3) -> Vector2i:
		return Vector2i(roundi(point.x * 1000.0), roundi(point.z * 1000.0))

	# Index only coated assets. A moved instance keeps its source finish and
	# bucket, independently of cell visibility, rebases or the edited pose.
	func finish_for(path: String, source: Vector2i) -> Array:
		if not finishes.has(path):
			var variants := {}
			var runs: Dictionary = data.get_meta(&"object_coatings", {})
			if runs.has(path):
				var poses: Array = data.get_meta(&"object_batches")[path]
				for run: Dictionary in runs[path]:
					var settings: Dictionary = run.settings
					for i in range(run.start, run.start + run.count):
						var key := source_key(poses[i].origin)
						var bucket := posmod(hash(key), 5) if settings.get("variation", 0.2) > 0 else 2
						variants[key] = [settings, bucket]
			finishes[path] = variants
		return finishes[path].get(source, [])

	func cell_at(point: Vector3) -> Vector2i:
		var local := tiles.to_local(point)
		return Vector2i(floori(local.x / world.get_cell_size()), floori(local.z / world.get_cell_size()))

	func contains(point: Vector3) -> bool:
		var local := tiles.to_local(point)
		var size := world.get_world_size()
		return local.x >= 0.0 and local.z >= 0.0 and local.x < size.x and local.z < size.y

	func accepts(node: Node) -> bool:
		# Editor terrain also owns water, foliage and coarse overview patches.
		if tiles is Terrain:
			return node is MeshInstance3D and node.owner == null and String(node.name).begins_with("PreviewCell_")
		return node is Node3D

	func index() -> void:
		indexed = true
		var to_local := tiles.global_transform.affine_inverse()
		var step := world.get_cell_size()
		var batches: Dictionary = data.get_meta(&"object_batches", {})
		for path: String in batches:
			var by_cell := {}
			for pose: Transform3D in batches[path]:
				var p := to_local * pose.origin
				var cell := Vector2i(floori(p.x / step), floori(p.z / step))
				if not by_cell.has(cell):
					var by_asset: Dictionary = cells.get_or_add(cell, {})
					var poses: Array[Transform3D] = []
					by_asset[path] = poses
					by_cell[cell] = poses
				by_cell[cell].append(pose)


class Model:
	extends RefCounted

	var parts: Array[Dictionary] = []
	var shapes: Array[Dictionary] = []
	var contact := Vector3.ZERO
	var height := Vector2.ZERO
	var species: FoliageType
	var foliage := false
	var directional := false

	func _init(asset: Resource, finish := []) -> void:
		species = asset as FoliageType
		foliage = species != null
		directional = not finish.is_empty()
		var source := species.source if species else asset
		if source is PackedScene:
			# Inspect a detached copy once. Never run one scene per placement.
			var model := (source as PackedScene).instantiate()
			if model:
				if directional:
					Directional.apply(model, finish[0], finish[1])
				_collect(model, Transform3D.IDENTITY)
				model.free()
		elif source is Mesh:
			var instance := MeshInstance3D.new()
			instance.mesh = source
			if directional:
				Directional.apply(instance, finish[0], finish[1])
			_collect(instance, Transform3D.IDENTITY)
			instance.free()
		if species:
			contact = species.get_contact_point()
			height = species.height_offset
			if species.collision_radius > 0.0:
				# The published type's trunk replaces any embedded collider.
				var capsule := CapsuleShape3D.new()
				capsule.radius = species.collision_radius
				capsule.height = maxf(species.collision_height, 2.0 * capsule.radius)
				shapes.clear()
				shapes.append({"shape": capsule, "pose": Transform3D(Basis.IDENTITY,
						contact + Vector3.UP * capsule.height * 0.5), "layer": 1, "mask": 0})

	func _collect(node: Node, pose: Transform3D) -> void:
		if node is Node3D:
			if not node.visible:
				return
			pose = node.transform if node.top_level else pose * node.transform
		if node is MeshInstance3D and node.mesh:
			var mesh: Mesh = node.mesh
			# MultiMesh has no per-surface overrides. Preserve shared source assets.
			for i in node.get_surface_override_material_count():
				var material: Material = node.get_surface_override_material(i)
				if material:
					if mesh == node.mesh:
						mesh = mesh.duplicate()
					mesh.surface_set_material(i, material)
			# A region can reference a tree scene or mesh directly, without a type.
			if not foliage:
				foliage = node.has_meta(TREE_WIND)
				for surface in mesh.get_surface_count():
					var material := node.get_active_material(surface) as WeatherMaterial3D
					if material and material.foliage_wind.y != 0.0 and material.foliage_wind.z > 0.0:
						foliage = true
						break
			parts.append({"mesh": mesh, "pose": pose, "material": node.material_override,
					"overlay": node.material_overlay, "shadow": node.cast_shadow, "layers": node.layers,
					"wind": node.get_meta(TREE_WIND, 0), "margin": node.extra_cull_margin,
					"begin": node.visibility_range_begin, "end": node.visibility_range_end,
					"begin_margin": node.visibility_range_begin_margin, "end_margin": node.visibility_range_end_margin,
					"fade": node.visibility_range_fade_mode, "lod": node.lod_bias})
		elif node is CollisionShape3D and node.shape and not node.disabled:
			var body := node.get_parent() as StaticBody3D
			if body:
				shapes.append({"shape": node.shape, "pose": pose,
						"layer": body.collision_layer, "mask": body.collision_mask})
		for child in node.get_children():
			_collect(child, pose)

	func ground_offset(pose: Transform3D, seed_value: float) -> Vector3:
		return pose.basis.y.normalized() * lerpf(height.x, height.y, seed_value) - pose.basis * contact


var _partitions: Dictionary[String, Partition] = {}
var _models: Dictionary[Resource, Model] = {}
var _variants := {}
var _pending: Dictionary[String, Resource] = {}
var _waiting_for: Node
var _edits := {}
var _attaching := false


func _ready() -> void:
	# ClimateRegions normally precedes the partition nodes in the level.
	var level := get_parent().get_parent()
	# Opening regions.tscn by itself must not bind to another edited scene.
	if not level is Node3D:
		return
	_waiting_for = level
	if level.is_node_ready():
		_attach()
	else:
		level.ready.connect(_attach, CONNECT_ONE_SHOT)


func _cell_source(world: StreamingWorld, terrain: Terrain) -> Node3D:
	# EditorCells contains test tiles only. The native terrain creates its
	# own internal PreviewCell meshes near the editor camera and orbit focus.
	if Engine.is_editor_hint():
		return terrain
	return world.get_node_or_null(^"LiveCells") as Node3D


func _attach() -> void:
	var level := _waiting_for
	_waiting_for = null
	var saved: Dictionary = get_parent().get_meta(&"terrain_generated_objects", {})
	var objects := level.get_node_or_null(^"WorldObjects")
	if objects:
		_edits = objects.get_meta(EDITS, {}).duplicate()
	_attaching = true
	for world: StreamingWorld in level.find_children("*", "StreamingWorld", true, false):
		var terrain := world.get_node_or_null(^"Terrain") as Terrain
		if not terrain or terrain.storage_path.is_empty() or _partitions.has(terrain.storage_path):
			continue
		var tiles := _cell_source(world, terrain)
		if not tiles:
			continue
		var key := terrain.storage_path
		var partition := Partition.new()
		partition.key = key
		partition.world = world
		partition.tiles = tiles
		_partitions[key] = partition
		tiles.child_entered_tree.connect(_show_cell.bind(partition))
		set_partition(key, _pending.get(key, saved.get(key)))
	_attaching = false
	_refresh_edits(true)
	_pending.clear()


func _exit_tree() -> void:
	# A preview can be detached while its level and live cells stay loaded.
	if is_instance_valid(_waiting_for) and _waiting_for.ready.is_connected(_attach):
		_waiting_for.ready.disconnect(_attach)
	_waiting_for = null
	for partition: Partition in _partitions.values():
		if not is_instance_valid(partition.tiles):
			continue
		var callback := _show_cell.bind(partition)
		if partition.tiles.child_entered_tree.is_connected(callback):
			partition.tiles.child_entered_tree.disconnect(callback)
		if partition.data or not partition.incoming.is_empty():
			for tile in partition.tiles.get_children(true):
				if partition.accepts(tile):
					_clear_cell(tile)
	_partitions.clear()
	_models.clear()
	_edits.clear()
	request_ready()


func _clear_cell(tile: Node) -> void:
	var group := tile.get_node_or_null(^"GeneratedObjects")
	if group and group.owner == null and group.get_meta(&"_region_generator", 0) == get_instance_id():
		group.free()


# The Kit supplies a replacement resource for one partition or null to clear it.
func set_partition(key: String, data: Resource) -> void:
	if not _partitions.has(key):
		_pending[key] = data
		return
	var partition := _partitions[key]
	if partition.data == data:
		return
	# Replacing models repeatedly in the Kit should not pin every inspected
	# mesh and texture for the lifetime of the preview. Live batches in
	# other partitions keep their own references and can rebuild on demand.
	if partition.data:
		var next_assets: Dictionary = data.get_meta(&"object_assets") if data else {}
		var old_assets: Dictionary = partition.data.get_meta(&"object_assets")
		for path: String in old_assets:
			if next_assets.get(path) != old_assets[path]:
				_models.erase(old_assets[path])
	partition.data = data
	partition.finishes.clear()
	_variants.clear()
	partition.cells.clear()
	partition.sources.clear()
	partition.indexed = false
	if _attaching:
		return
	_refresh_edits(false, key)
	partition_changed.emit(key)


func source_for(edit: Dictionary) -> Dictionary:
	var part: Partition = _partitions.get(edit.partition)
	if part == null or not part.data:
		return {}
	var path: String = edit.asset
	var assets: Dictionary = part.data.get_meta(&"object_assets", {})
	if not assets.has(path):
		return {}
	if not part.sources.has(path):
		# Only assets with sparse edits need this reverse lookup.
		var poses := {}
		var batches: Dictionary = part.data.get_meta(&"object_batches", {})
		for pose: Transform3D in batches.get(path, []):
			poses[source_key(pose.origin)] = pose
		part.sources[path] = poses
	if not part.sources[path].has(edit.source):
		return {}
	return {"pose": part.sources[path][edit.source], "asset": assets[path], "finish": part.finish_for(path, edit.source)}


func model_for(asset: Resource, finish := []) -> Model:
	if not finish.is_empty():
		var key := [asset, finish]
		if not _variants.has(key):
			_variants[key] = Model.new(asset, finish)
		return _variants[key]
	if not _models.has(asset):
		_models[asset] = Model.new(asset)
	return _models[asset]


func set_object_edits(edits: Dictionary) -> void:
	if _edits == edits:
		return
	_edits = edits.duplicate()
	_refresh_edits()


func _refresh_edits(all := false, replaced := "") -> void:
	# Record both previous and new destinations. A move across a partition
	# must evict the old resident copy as well as rebuild the target cell.
	var previous := {}
	for part: Partition in _partitions.values():
		previous[part.key] = {"edits": part.edits, "incoming": part.incoming}
		part.edits = {}
		part.incoming = {}
	for id: String in _edits:
		var edit: Dictionary = _edits[id]
		if not valid_edit(id, edit):
			continue
		var original := source_for(edit)
		if original.is_empty():
			continue # A removed or relocated rule must not resurrect stale edits.
		var part := _partitions[String(edit.partition)]
		var cell := part.cell_at(original.pose.origin)
		var filtered: Dictionary = part.edits.get_or_add(cell, {})
		var suppressed: Dictionary = filtered.get_or_add(edit.asset, {})
		suppressed[edit.source] = true
		if edit.removed:
			continue
		var target := part
		if not part.contains(edit.pose.origin):
			for candidate: Partition in _partitions.values():
				if candidate.contains(edit.pose.origin):
					target = candidate
					break
		var dest := target.cell_at(edit.pose.origin) if target.contains(edit.pose.origin) else cell
		var transfers: Dictionary = target.incoming.get_or_add(dest, {})
		var batch: Dictionary = transfers.get_or_add(edit.asset, {"asset": original.asset, "poses": [], "ids": [], "finishes": []})
		batch.poses.append(edit.pose)
		batch.ids.append(id)
		batch.finishes.append(original.finish)
	for part: Partition in _partitions.values():
		if not is_instance_valid(part.tiles):
			continue
		var whole: bool = all or replaced == part.key
		var old: Dictionary = previous[part.key]
		if not whole and part.edits == old.edits and part.incoming == old.incoming:
			continue
		for tile in part.tiles.get_children(true):
			if not part.accepts(tile):
				continue
			var coord := _tile_cell(tile, part)
			if not whole and part.edits.get(coord) == old.edits.get(coord) \
					and part.incoming.get(coord) == old.incoming.get(coord):
				continue
			_clear_cell(tile)
			_show_cell(tile, part)


func _tile_cell(tile: Node3D, partition: Partition) -> Vector2i:
	var corner := tile.position
	if not partition.tiles is Terrain:
		corner += partition.world.get_origin_offset()
	return Vector2i((Vector2(corner.x, corner.z) / partition.world.get_cell_size()).round())


func _show_cell(tile: Node, partition: Partition) -> void:
	if not partition.accepts(tile) or tile.has_node(^"GeneratedObjects"):
		return
	if partition.data and not partition.indexed:
		partition.index()
	var world := partition.world
	var corner := (tile as Node3D).position
	if not partition.tiles is Terrain:
		corner += world.get_origin_offset()
	var cell := _tile_cell(tile, partition)
	if not partition.cells.has(cell) and not partition.incoming.has(cell):
		return
	var assets: Dictionary = partition.data.get_meta(&"object_assets", {}) if partition.data else {}
	var batches: Dictionary = partition.cells.get(cell, {})
	var edits: Dictionary = partition.edits.get(cell, {})
	var kit := world.has_meta(&"creation_kit_preview")
	var preview := partition.tiles is Terrain or kit
	var to_tile := (partition.tiles.global_transform * Transform3D(Basis.IDENTITY, corner)).affine_inverse()
	var group := Node3D.new()
	group.name = "GeneratedObjects"
	group.set_meta(&"_region_generator", get_instance_id())
	for path: String in batches:
		var asset := assets.get(path) as Resource
		if not asset:
			continue
		var poses: Array = batches[path]
		if edits.has(path):
			var filtered: Array[Transform3D] = []
			for pose: Transform3D in poses:
				if not edits[path].has(source_key(pose.origin)):
					filtered.append(pose)
			poses = filtered
		if not poses.is_empty():
			var pick := {"partition": partition.key, "asset": path, "poses": poses} if kit else {}
			var finishes := []
			if partition.data.get_meta(&"object_coatings", {}).has(path):
				for pose: Transform3D in poses:
					finishes.append(partition.finish_for(path, source_key(pose.origin)))
			_build_variants(group, asset, poses, finishes, to_tile, preview, pick)
	var transfers: Dictionary = partition.incoming.get(cell, {})
	for path: String in transfers:
		var entry: Dictionary = transfers[path]
		var pick := {"ids": entry.ids, "poses": entry.poses} if kit else {}
		_build_variants(group, entry.asset, entry.poses, entry.finishes, to_tile, preview, pick)
	if group.get_child_count():
		tile.add_child(group, false, Node.INTERNAL_MODE_BACK)
	else:
		group.free()


func _build_variants(group: Node3D, asset: Resource, poses: Array, finishes: Array,
		to_tile: Transform3D, preview: bool, pick: Dictionary) -> void:
	if finishes.is_empty() or finishes.all(func(finish: Array) -> bool: return finish.is_empty()):
		_build(group, model_for(asset), poses, to_tile, preview, pick)
		return
	# Up to five MultiMeshes per finish instead of one model per placement.
	var groups := {}
	for i in poses.size():
		var subset: Dictionary = groups.get_or_add(finishes[i], {"poses": [], "ids": []})
		subset.poses.append(poses[i])
		if pick.has("ids"):
			subset.ids.append(pick.ids[i])
	for finish: Array in groups:
		var subset: Dictionary = groups[finish]
		var selection := pick.duplicate()
		if not selection.is_empty():
			selection.poses = subset.poses
			if selection.has("ids"):
				selection.ids = subset.ids
		_build(group, model_for(asset, finish), subset.poses, to_tile, preview, selection)


func _build(group: Node3D, model: Model, placements: Array, to_tile: Transform3D, preview: bool, pick := {}) -> void:
	var transforms: Array[Transform3D] = []
	var seeds := PackedFloat32Array()
	for placement: Transform3D in placements:
		var pose := to_tile * placement
		if model.foliage:
			# World-space seed is identical across parts, previews and rebases.
			var seed_value := float(hash(placement.origin) & 0x00ffffff) / 16777215.0
			seeds.append(seed_value)
			if model.species:
				pose.origin += model.ground_offset(pose, seed_value)
		transforms.append(pose)
	if not pick.is_empty():
		pick["local"] = transforms
	for part in model.parts:
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_custom_data = not seeds.is_empty()
		mesh.mesh = part.mesh
		mesh.instance_count = transforms.size()
		mesh.buffer = _buffer(transforms, part.pose, seeds)
		var batch := MultiMeshInstance3D.new()
		if model.directional:
			batch.set_meta(&"_crimson_directional_batch", true)
		if model.foliage:
			# Dynamic Sky only converts marked MultiMeshes to wind-aware render
			# materials. Register before entering the tree, as native foliage does.
			batch.set_meta(&"_crimson_foliage_batch", true)
		if not pick.is_empty():
			batch.set_meta(PICK_SOURCE, pick)
			batch.set_meta(PICK_PART, part.pose)
		batch.multimesh = mesh
		batch.material_override = part.material
		batch.material_overlay = part.overlay
		batch.cast_shadow = part.shadow
		batch.layers = part.layers
		batch.extra_cull_margin = part.margin
		batch.visibility_range_begin = part.begin
		batch.visibility_range_end = part.end
		batch.visibility_range_begin_margin = part.begin_margin
		batch.visibility_range_end_margin = part.end_margin
		batch.visibility_range_fade_mode = part.fade
		batch.lod_bias = part.lod
		if part.wind:
			batch.set_meta(TREE_WIND, part.wind)
		if model.species:
			if not model.species.cast_shadows:
				batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			batch.lod_bias = model.species.lod_bias
			var distance := model.species.cull_distance
			if distance > 0.0 and (part.end == 0.0 or distance < part.end):
				# Match CrimsonFoliageRenderer's fade interval.
				var margin := minf(distance * 0.1, 12.0)
				batch.visibility_range_end = distance - margin
				batch.visibility_range_end_margin = margin
				batch.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		group.add_child(batch)
	if preview:
		return
	for collider in model.shapes:
		# One native static body per collider in this batch, no per-object nodes.
		var body := StaticBody3D.new()
		body.collision_layer = collider.layer
		body.collision_mask = collider.mask
		for pose in transforms:
			var id := body.create_shape_owner(body)
			body.shape_owner_set_transform(id, pose * collider.pose)
			body.shape_owner_add_shape(id, collider.shape)
		group.add_child(body)


# One upload per mesh. MultiMesh expects three rows of four floats, then
# optional INSTANCE_CUSTOM data shared by the tree's leaves, trunk and shadow.
func _buffer(transforms: Array[Transform3D], part: Transform3D, seeds: PackedFloat32Array) -> PackedFloat32Array:
	var stride := 12 if seeds.is_empty() else 16
	var buffer := PackedFloat32Array()
	buffer.resize(transforms.size() * stride)
	for i in transforms.size():
		var pose := transforms[i] * part
		var start := i * stride
		for row in 3:
			var j := start + 4 * row
			buffer[j] = pose.basis.x[row]
			buffer[j + 1] = pose.basis.y[row]
			buffer[j + 2] = pose.basis.z[row]
			buffer[j + 3] = pose.origin[row]
		if stride == 16:
			buffer[start + 12] = seeds[i]
			buffer[start + 15] = 1.0
	return buffer
