extends RefCounted

const DEMO := "res://addons/dynamic_sky/demo/dynamic_sky_demo.tscn"
const ASSETS := "res://addons/dynamic_sky/demo/landscape/vegetation/"

var _demo: Node3D
var _sky: DynamicSky
var _terrain: StaticBody3D
var _plants: Node3D
var _rng := RandomNumberGenerator.new()
var _excluded: Array[RID] = []


func add_wind_foliage(demo: Node3D) -> Vector2i:
	_demo = demo
	_sky = demo.get_node("DynamicSky") as DynamicSky
	_terrain = demo.get_node("Lookout/Valley/TerrainCollision") as StaticBody3D
	if _sky.wind_settings == null:
		_sky.wind_settings = DynamicSkyWindSettings.new()
	for body: CollisionObject3D in demo.find_children("*", "CollisionObject3D", true, false):
		if body != _terrain:
			_excluded.append(body.get_rid())
	await demo.get_tree().physics_frame
	await demo.get_tree().physics_frame

	_rng.seed = 702878
	_plants = Node3D.new()
	_plants.name = "PreviewWindFoliage"
	demo.add_child(_plants)
	var grass: Array[Vector3] = []
	var trees: Array[Vector3] = []
	for name: String in ["RidgeView", "RidgeTrailView"]:
		var view := demo.get_node("Lookout/" + name) as Camera3D
		var forward := -view.global_basis.z
		forward.y = 0.0
		forward = forward.normalized()
		var side := forward.cross(Vector3.UP)
		for depth: float in [4.5, 6.3, 10.5, 15.0, 20.0]:
			for bank: float in [-1.0, 1.0]:
				for i in range(12):
					var offset := side * bank * (1.45 + depth * 0.23 + _rng.randf_range(0.0, 2.85))
					var point := view.global_position + forward * (depth + _rng.randf_range(-1.6, 1.6)) + offset
					var sample := _terrain_surface(point)
					if not sample.is_empty() and absf(float(sample.position.y) - view.global_position.y) < 12.0:
						grass.append(sample.position)
		if name == "RidgeTrailView":
			for foot: Vector2 in [Vector2(-12.2, 26), Vector2(17, 32), Vector2(-24, 44), Vector2(27, 49)]:
				var sample := _terrain_surface(view.global_position + side * foot.x + forward * foot.y)
				if not sample.is_empty():
					trees.append(sample.position)
	var grass_count := _batch("grass_tuft.obj", "ground_cover_material.tres", grass, Vector2(0.75, 1.30), Vector2(0.54, 0.022), false)
	var tree_count := _batch("spruce/spruce_mid.obj", "spruce/spruce_material.tres", trees, Vector2(0.68, 0.98), Vector2(7.2, 0.026), true)
	return Vector2i(grass_count, tree_count)


func _terrain_surface(point: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 65.0, point + Vector3.DOWN * 190.0)
	query.exclude = _excluded
	var hit := _terrain.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.get("collider") != _terrain or Vector3(hit.get("normal", Vector3.ZERO)).y < 0.62:
		return {}
	return hit


func _batch(mesh: String, material: String, positions: Array[Vector3], scale: Vector2, response: Vector2, shadows: bool) -> int:
	var source := load(ASSETS + mesh) as Mesh
	var surface := load(ASSETS + material) as ShaderMaterial
	if positions.is_empty() or source == null or surface == null:
		return 0
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_colors = true
	instances.mesh = source
	instances.instance_count = positions.size()
	for i in positions.size():
		var basis := Basis(Vector3.UP, _rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * _rng.randf_range(scale.x, scale.y))
		instances.set_instance_transform(i, Transform3D(basis, positions[i] - Vector3.UP * 0.027))
		var shade := _rng.randf_range(0.86, 1.0)
		instances.set_instance_color(i, Color(shade, shade, shade * 0.95, _rng.randf_range(0.0, 0.35)))
	var layer := MultiMeshInstance3D.new()
	layer.multimesh = instances
	layer.material_override = surface
	layer.extra_cull_margin = 1.5
	layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var wind := DynamicSkyFoliageWind.new()
	wind.flexible_height = response.x
	wind.bend_per_wind_speed = response.y
	wind.flutter = 0.21
	wind.sky_rig = _sky
	layer.add_child(wind)
	layer.add_child(DynamicSkySurface.new())
	_plants.add_child(layer)
	return instances.instance_count
