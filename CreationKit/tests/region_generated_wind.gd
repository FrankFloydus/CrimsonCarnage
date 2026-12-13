extends SceneTree

const Generated := preload("res://scripts/world/region_generated_objects.gd")
const Preview := preload("../bridge/world_weather_preview.gd")
const SKY := "res://addons/dynamic_sky/dynamic_sky.tscn"
const PALM := "res://models/vegetation/trees/coconut_palm/variations/coconut_palm_broad_crown.tres"
const SHRUB := "res://models/vegetation/plants/shrub/variations/shrub_spreading.tres"
const GRASS := "res://models/vegetation/plants/spinifex_grass/variations/spinifex_grass_wide.tres"
const STORM := "res://addons/dynamic_sky/presets/sandstorm.tres"
const WIND := &"dynamic_sky_material_wind_velocity"
const FOLIAGE := &"dynamic_sky_material_foliage"
var _failed := false


# The dummy renderer does not expose BaseMaterial3D's generated shader source.
# Use its native Dynamic Sky vertex code on a minimal spatial shader instead.
class HeadlessSource extends WeatherMaterial3D:
	@warning_ignore("native_method_override")
	func make_weather_shader(library: String, _fragment: String, vertex := "") -> Shader:
		var result := Shader.new()
		result.code = "shader_type spatial;\n" + library + "\nvoid vertex() {\n" + vertex + "\n}\n"
		return result


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		_failed = true


func _run() -> void:
	var level := Node3D.new()
	var camera := Camera3D.new()
	camera.position = Vector3(0, 3, 10)
	level.add_child(camera)
	var sky := (load(SKY) as PackedScene).instantiate() as DynamicSky
	level.add_child(sky)
	var preview := Preview.new()
	preview.prepare(level, sky, {})
	sky.wind_settings = DynamicSkyWindSettings.new()
	sky.wind_settings.directional_source_update_period = 0

	var generator := Generated.new()
	var game := Node3D.new()
	var kit := Node3D.new()
	var poses := [Transform3D.IDENTITY, Transform3D(Basis.IDENTITY, Vector3(3, 0, 0))]
	var palm := load(PALM) as FoliageType
	var shrub := load(SHRUB) as FoliageType
	var grass := load(GRASS) as FoliageType
	var raw: Mesh = generator.model_for(shrub).parts[0].mesh
	for asset: Resource in [palm, shrub, grass, palm.source, raw]:
		var model := generator.model_for(asset)
		if DisplayServer.get_name() == "headless":
			_supply_headless_shaders(model)
		generator._build(game, model, poses, Transform3D.IDENTITY, false)
		generator._build(kit, model, poses, Transform3D.IDENTITY, true, {"poses": poses})
	_check(not generator.model_for(BoxMesh.new()).foliage, "An ordinary prop was classified as foliage.")
	# Compare the same trunk as a manual reference, a generated population
	# and a control missing the native foliage marker (the original bug).
	var manual := MeshInstance3D.new()
	manual.mesh = game.get_child(0).multimesh.mesh
	manual.set_meta(Generated.TREE_WIND, 3)
	level.add_child(manual)
	var control := MultiMeshInstance3D.new()
	control.multimesh = game.get_child(0).multimesh.duplicate()
	level.add_child(control)
	_check_editor_binding(game, sky)
	level.add_child(game, false, Node.INTERNAL_MODE_BACK)
	root.add_child(level)
	level.add_child(kit, false, Node.INTERNAL_MODE_BACK)

	for enabled in [true, false, true]:
		var request := {"weather": STORM, "weather_effects": enabled, "play_time": false}
		_check(preview.apply(request).ok, "Could not apply the Kit wind preset.")
		for i in 12:
			await process_frame
		var wind: Variant = manual.get_instance_shader_parameter(WIND)
		_check(wind is Vector3 and wind.is_zero_approx() != enabled, "Manual foliage did not follow Kit weather.")
		_check(not control.has_meta(&"_dynamic_sky_multimesh_render_mesh"), "Negative control received a wind material.")
		var count := _check_group(game, wind, enabled, false)
		var count_kit := _check_group(kit, wind, enabled, true)
		_check(count > 0 and count == count_kit, "Kit and game populations differ.")
		print("Wind ", wind, " game meshes ", count, " Kit meshes ", count_kit)
	generator.free()
	level.free()
	print("Generated region wind ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)


func _check_editor_binding(game: Node3D, sky: DynamicSky) -> void:
	# Exercise the editor's separate discovery path on ownerless internal nodes
	# before the gameplay material bridge is attached to the tree.
	var scene := Node3D.new()
	scene.add_child(game, false, Node.INTERNAL_MODE_BACK)
	root.add_child(scene)
	var editor := sky.get("_preview_material_weather") as RefCounted
	var trunk := game.get_child(0) as MultiMeshInstance3D
	editor.call("apply", scene, scene.get_world_3d(), null, 0.0, null)
	_check(trunk.has_meta(&"_dynamic_sky_multimesh_render_mesh"), "Editor skipped generated foliage.")
	editor.call("clear")
	_check(not trunk.has_meta(&"_dynamic_sky_multimesh_render_mesh"), "Editor left a wind override behind.")
	scene.remove_child(game)
	scene.free()


func _supply_headless_shaders(model: Generated.Model) -> void:
	for part in model.parts:
		var copy := part.mesh.duplicate() as Mesh
		for surface in copy.get_surface_count():
			var material := copy.surface_get_material(surface).duplicate() as Material
			if material is WeatherMaterial3D:
				material.set_script(HeadlessSource)
			elif material is ShaderMaterial:
				# The dummy backend also omits the grass shader's uniform default.
				material.set_shader_parameter(FOLIAGE, Vector4(0, 1, 1, 0))
			copy.surface_set_material(surface, material)
		part.mesh = copy


func _check_group(group: Node3D, wind: Variant, enabled: bool, kit: bool) -> int:
	var count := 0
	var modes := {}
	for instance in group.get_children():
		if not instance is MultiMeshInstance3D:
			continue
		count += 1
		var mesh: MultiMesh = instance.multimesh
		_check(instance.has_meta(Generated.PICK_SOURCE) == kit, "Lost Kit pick metadata.")
		_check(mesh.use_custom_data and mesh.buffer[12] != mesh.buffer[28], "Missing per-instance wind phases.")
		var velocity: Variant = instance.get_instance_shader_parameter(WIND)
		_check(velocity is Vector3 and velocity.is_zero_approx() != enabled, "Missing generated wind response.")
		var mode: int = instance.get_meta(Generated.TREE_WIND, 0)
		modes[mode] = true
		if mode:
			_check(velocity == wind, "Tree, shadow and manually placed trunk should share a gust.")
			_check(instance.get_instance_shader_parameter(&"dynamic_sky_material_tree_wind") == mode, "Wrong tree mode.")
		var source := mesh.mesh.surface_get_material(0) as WeatherMaterial3D
		if not source:
			continue
		var render := instance.get_meta(&"_dynamic_sky_multimesh_render_mesh", false) as Mesh
		if not render:
			_check(false, "The native weather bridge skipped " + source.resource_name)
			continue
		var material := render.surface_get_material(0) as ShaderMaterial
		_check(material and material.get_shader_parameter(FOLIAGE) == source.foliage_wind, "Lost wind weights.")
		_check(material and material.get_shader_parameter("dynamic_sky_material_foliage_speed") == source.foliage_wind_speed,
				"Lost wind animation speed.")
		_check(material and material.shader.code.contains("TIME * dynamic_sky_material_foliage_speed"),
				"Wind should keep animating when the day clock pauses.")
	_check(modes.has(3) and modes.has(4) and modes.has(0), "Expected palm trunk, palm crown and generic vegetation.")
	return count
