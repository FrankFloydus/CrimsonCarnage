extends SceneTree
# Offline migration of saved levels. Never invoked by the play loop.
var objects: Array[Dictionary] = []
var materials: Array[Material] = [null]

func material_id(material: Material) -> int:
	if not materials.has(material):
		materials.append(material)
	return materials.find(material)

func write_material(out: FileAccess, material: Material) -> void:
	var image: Image
	var color := Color(0.65, 0.6, 0.53)
	var scale := Vector3.ONE
	var roughness := 1.0
	if material is BaseMaterial3D:
		color = material.albedo_color.srgb_to_linear()
		scale = material.uv1_scale
		roughness = material.roughness
		if material.albedo_texture:
			image = material.albedo_texture.get_image()
	out.store_buffer(PackedFloat32Array([color.r,color.g,color.b,scale.x,scale.y,scale.z,roughness]).to_byte_array())
	if not image or image.is_empty() or (image.is_compressed() and image.decompress() != OK):
		out.store_32(0)
		return
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	image.generate_mipmaps()
	out.store_32(image.get_width())
	out.store_32(image.get_height())
	var bytes := image.get_data()
	out.store_32(bytes.size())
	out.store_buffer(bytes)

func collect(node: Node, parent: Transform3D) -> void:
	var pose := parent
	if node is Node3D:
		pose *= node.transform
	if node is MeshInstance3D and node.mesh and node.visible:
		for surface in node.mesh.get_surface_count():
			if node.mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var data: Array = node.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
			var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
			var normal_basis := pose.basis.inverse().transposed()
			for i in vertices.size():
				vertices[i] = pose * vertices[i]
				normals[i] = (normal_basis * normals[i]).normalized()
			if indices.is_empty():
				indices = PackedInt32Array(range(vertices.size()))
			objects.append({"v":vertices, "n":normals, "i":indices,"material":material_id(node.get_active_material(surface))})
	for child in node.get_children():
		collect(child, pose)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].begins_with("res://scenes/levels/"):
		quit(1)
		return
	var root := (load(args[0]) as PackedScene).instantiate()
	var regions: Array[Dictionary] = []
	for child in root.get_children():
		if child is StreamingWorld and child.has_node("Terrain"):
			var terrain := child.get_node("Terrain") as Terrain
			var img := load(terrain.storage_path.path_join("heightfield.res")) as Image
			if not img or img.is_empty():
				quit(2)
				return
			var field := img.duplicate() as Image
			field.clear_mipmaps()
			field.convert(Image.FORMAT_RF)
			var size := Vector2(terrain.get_cell_count()) * terrain.cell_size
			var palette: Array = terrain.paint_layer_materials
			var mat := 0 if palette.is_empty() else material_id(palette[0])
			regions.append({"origin":child.position + terrain.position,"size":size,"field":field,"material":mat})
	if regions.is_empty() or not root.has_node("Player"):
		quit(3)
		return
	if root.has_node("WorldObjects"):
		collect(root.get_node("WorldObjects"), Transform3D.IDENTITY)
	var out := FileAccess.open(args[1], FileAccess.WRITE)
	if not out:
		quit(4)
		return
	out.store_buffer("DRW2".to_ascii_buffer())
	out.store_buffer(PackedVector3Array([root.get_node("Player").position]).to_byte_array())
	out.store_32(materials.size())
	for material in materials:
		write_material(out,material)
	out.store_32(regions.size())
	for region in regions:
		var field: Image = region.field
		out.store_32(region.material)
		out.store_buffer(PackedVector3Array([region.origin]).to_byte_array())
		out.store_float(region.size.x)
		out.store_float(region.size.y)
		out.store_32(field.get_width())
		out.store_32(field.get_height())
		out.store_buffer(field.get_data())
	out.store_32(objects.size())
	for obj in objects:
		out.store_32(obj.material)
		out.store_32(obj.v.size())
		out.store_32(obj.i.size())
		out.store_buffer(obj.v.to_byte_array())
		out.store_buffer(obj.n.to_byte_array())
		out.store_buffer(obj.i.to_byte_array())
	print("DRW2 ", regions.size(), " regions, ", objects.size(), " mesh surfaces, ", materials.size(), " materials, ", out.get_position(), " bytes")
	out.close()
	root.free()
	quit()
