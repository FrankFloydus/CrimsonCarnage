@tool
extends Node3D

# Generated objects are ephemeral children of the native streaming tiles.
# A tile owns its batches, so unloading and origin shifts also apply to them.
const TREE_WIND := &"_crimson_catalogue_tree_wind"


class Partition:
	extends RefCounted

	var world: StreamingWorld
	var tiles: Node3D
	var data: Resource
	var cells: Dictionary
	var indexed := false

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

	func _init(asset: Resource) -> void:
		species = asset as FoliageType
		var source := species.source if species else asset
		if source is PackedScene:
			# Inspect a detached copy once. Never run one scene per placement.
			var model := (source as PackedScene).instantiate()
			if model:
				_collect(model, Transform3D.IDENTITY)
				model.free()
		elif source is Mesh:
			var instance := MeshInstance3D.new()
			instance.mesh = source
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


var _partitions: Dictionary[String, Partition] = {}
var _models: Dictionary[Resource, Model] = {}
var _pending: Dictionary[String, Resource] = {}
var _waiting_for: Node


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
	for world: StreamingWorld in level.find_children("*", "StreamingWorld", true, false):
		var terrain := world.get_node_or_null(^"Terrain") as Terrain
		if not terrain or terrain.storage_path.is_empty() or _partitions.has(terrain.storage_path):
			continue
		var tiles := _cell_source(world, terrain)
		if not tiles:
			continue
		var key := terrain.storage_path
		var partition := Partition.new()
		partition.world = world
		partition.tiles = tiles
		_partitions[key] = partition
		tiles.child_entered_tree.connect(_show_cell.bind(partition))
		set_partition(key, _pending.get(key, saved.get(key)))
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
		if partition.data:
			for tile in partition.tiles.get_children(true):
				if partition.accepts(tile):
					_clear_cell(tile)
	_partitions.clear()
	_models.clear()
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
	partition.cells.clear()
	partition.indexed = false
	if not is_instance_valid(partition.tiles):
		return
	for tile in partition.tiles.get_children(true):
		if partition.accepts(tile):
			_clear_cell(tile)
			_show_cell(tile, partition)


func _show_cell(tile: Node, partition: Partition) -> void:
	if not partition.data or not partition.accepts(tile) or tile.has_node(^"GeneratedObjects"):
		return
	if not partition.indexed:
		partition.index()
	var world := partition.world
	var corner := (tile as Node3D).position
	if not partition.tiles is Terrain:
		corner += world.get_origin_offset()
	var cell := Vector2i((Vector2(corner.x, corner.z) / world.get_cell_size()).round())
	if not partition.cells.has(cell):
		return
	var assets: Dictionary = partition.data.get_meta(&"object_assets", {})
	var batches: Dictionary = partition.cells[cell]
	var to_tile := (partition.tiles.global_transform * Transform3D(Basis.IDENTITY, corner)).affine_inverse()
	var group := Node3D.new()
	group.name = "GeneratedObjects"
	group.set_meta(&"_region_generator", get_instance_id())
	for path: String in batches:
		var asset := assets.get(path) as Resource
		if not asset:
			continue
		if not _models.has(asset):
			_models[asset] = Model.new(asset)
		_build(group, _models[asset], batches[path], to_tile, partition.tiles is Terrain or world.has_meta(&"creation_kit_preview"))
	if group.get_child_count():
		tile.add_child(group, false, Node.INTERNAL_MODE_BACK)
	else:
		group.free()


func _build(group: Node3D, model: Model, placements: Array, to_tile: Transform3D, preview: bool) -> void:
	var transforms: Array[Transform3D] = []
	var seeds := PackedFloat32Array()
	for placement: Transform3D in placements:
		var pose := to_tile * placement
		if model.species:
			# World-space seed is identical across parts, previews and rebases.
			var seed_value := float(hash(placement.origin) & 0x00ffffff) / 16777215.0
			seeds.append(seed_value)
			var height := lerpf(model.height.x, model.height.y, seed_value)
			pose.origin += pose.basis.y.normalized() * height - pose.basis * model.contact
		transforms.append(pose)
	for part in model.parts:
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_custom_data = not seeds.is_empty()
		mesh.mesh = part.mesh
		mesh.instance_count = transforms.size()
		mesh.buffer = _buffer(transforms, part.pose, seeds)
		var batch := MultiMeshInstance3D.new()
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
