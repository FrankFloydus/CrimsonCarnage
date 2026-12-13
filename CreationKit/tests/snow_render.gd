extends SceneTree

# Fixed camera and lighting. Drive only the deposited fraction after Sky binds the materials.
const Generated := preload("res://scripts/world/region_generated_objects.gd")
const SHRUB := "res://models/vegetation/plants/shrub/variations/shrub_spreading.tres"
const SKY := "res://addons/dynamic_sky/dynamic_sky.tscn"
const GROUND := """shader_type spatial;
#include "res://shaders/landscape/terrain_weather.gdshaderinc"
void fragment() {
	vec3 pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float path = 1.0 - smoothstep(0.52, 0.62, abs(pos.x - 0.10 * sin(pos.z * 3.0)));
	float relief = snow_deposit_noise(pos.xz * 16.0);
	ALBEDO = mix(vec3(0.18, 0.31, 0.35), vec3(0.09, 0.052, 0.024), path) * (0.8 + 0.4 * relief);
	ROUGHNESS = mix(0.27, 0.93, path);
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * vec3(0.26 * (relief - 0.5), 0.0, 0.0));
	AO = 1.0;
	APPLY_TERRAIN_WEATHER(pos, vec3(0.0, 1.0, 0.0), 1.0);
}
"""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var level := Node3D.new()
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.0
	level.add_child(camera)
	camera.position = Vector3(0, 4, 3)
	camera.look_at_from_position(camera.position, Vector3(0, 0.45, 0))
	var sky := (load(SKY) as PackedScene).instantiate() as DynamicSky
	sky.time_of_day = 12.0
	sky.day_length_seconds = 0.0
	sky.start_weather = load("res://addons/dynamic_sky/presets/clear.tres")
	level.add_child(sky)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(10, 10)
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GROUND
	var catalog := load("res://addons/dynamic_sky/surfaces/deposits/deposit_catalog.tres") as DynamicSkyDepositCatalog
	var parameters := catalog.get_shader_parameters()
	for key in parameters:
		mat.set_shader_parameter(key, parameters[key])
	plane.material = mat
	ground.mesh = plane
	level.add_child(ground)
	var generator := Generated.new()
	var shrubs := Node3D.new()
	generator._build(shrubs, generator.model_for(load(SHRUB)), [
		Transform3D(Basis.IDENTITY, Vector3(-1.35, 0, 0)),
		Transform3D(Basis(Vector3.UP, 1.8), Vector3(1.35, 0, 0))], Transform3D.IDENTITY, false)
	level.add_child(shrubs)
	root.add_child(level)
	for i in 12:
		await RenderingServer.frame_post_draw
	sky.process_mode = Node.PROCESS_MODE_DISABLED
	var ok := true
	var dust := "--dust" in OS.get_cmdline_user_args()
	var kind := "dust" if dust else "snow"
	var previous_red := -1.0
	var leaves: Array[Vector2i] = []
	var previous := 1.0
	for amount in [0.0, 0.5, 1.0]:
		var state := Vector4(0, 0, amount, 0) if dust else Vector4(0, amount, 0, 0)
		ground.set_instance_shader_parameter(&"dynamic_sky_weather", state)
		for batch in shrubs.get_children():
			if batch is MultiMeshInstance3D:
				batch.set_instance_shader_parameter(&"dynamic_sky_weather", state)
		for i in 4:
			await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		var trail := _luminance(frame, 0.48)
		var edge := _luminance(frame, 0.68)
		if amount == 0.0:
			for y in range(frame.get_height() / 6, frame.get_height() * 3 / 4):
				for x in frame.get_width():
					if _green(frame.get_pixel(x, y)):
						leaves.append(Vector2i(x, y))
		var green := 0
		for point in leaves:
			if _green(frame.get_pixelv(point)):
				green += 1
		var remaining := float(green) / maxi(1, leaves.size())
		print(kind, " ", amount, " path ", trail, " edge ", edge, " green ", remaining)
		ok = ok and leaves.size() > 100
		if dust:
			var red := 0.0
			for point in leaves:
				var color := frame.get_pixelv(point)
				red += color.r - color.g
			red /= maxi(1, leaves.size())
			print("Dust leaf red minus green ", red)
			ok = ok and red > previous_red and edge - trail > 0.08 and remaining > 0.01
			previous_red = red
		else:
			ok = ok and remaining > 0.04 and edge - trail > 0.025
			if amount > 0.0:
				ok = ok and remaining < previous - 0.1
			previous = remaining
		if "--capture" in OS.get_cmdline_user_args():
			frame.save_png(OS.get_environment("TEMP").path_join("dread_%s_%d.png" % [kind, roundi(amount * 100)]))
	generator.free()
	level.free()
	print(kind, " render ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _green(color: Color) -> bool:
	return color.g > color.r and color.g > 1.35 * color.b


func _luminance(frame: Image, start: float) -> float:
	var sample := frame.get_region(Rect2i(int(frame.get_width() * start), int(frame.get_height() * 0.85),
			int(frame.get_width() * 0.04), int(frame.get_height() * 0.1)))
	sample.resize(1, 1, Image.INTERPOLATE_LANCZOS)
	return sample.get_pixel(0, 0).get_luminance()
