@tool
extends RefCounted

# Facing direction, maximum slope, edge softness and noise strength.
const PROFILES := {
	"snow": [Vector3.UP, 78.0, 0.11, 0.29],
	"ice": [Vector3.UP, 88.0, 0.07, 0.12],
	"sand": [Vector3(0.55, 1.0, 0.15), 73.0, 0.18, 0.22],
	"moss": [Vector3(-0.4, 0.8, 0.6), 96.0, 0.13, 0.48],
	"ash": [Vector3.UP, 65.0, 0.21, 0.18],
}


static func _surface(settings: Dictionary) -> BaseMaterial3D:
	var source: Variant = settings.get("texture_set")
	if source is BaseMaterial3D:
		return source
	if source is not String:
		return null
	var path := String(source)
	if not path.begins_with("res://") or path.simplify_path() != path \
			or path.get_extension().to_lower() not in ["tres", "res", "material"] \
			or not ResourceLoader.exists(path, "Material"):
		return null
	return ResourceLoader.load(path, "Material") as BaseMaterial3D


static func validate(settings: Dictionary) -> String:
	if settings.is_empty():
		return ""
	if not PROFILES.has(settings.get("profile", "snow")):
		return "Choose a directional material profile."
	for key in ["coverage", "variation"]:
		var value: Variant = settings.get(key, 0.0)
		if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(value) or value < 0 or value > 1:
			return "Directional material %s must be between 0 and 1." % key
	if not _surface(settings):
		return "Choose an existing PBR Texture Set for the directional material."
	return ""


static func generate(settings: Dictionary, bucket: int = 2) -> DirectionalMaterial:
	if settings.is_empty() or not validate(settings).is_empty():
		return null
	var surface := _surface(settings)
	var profile: String = settings.get("profile", "snow")
	var preset: Array = PROFILES[profile]
	var projection := DirectionalMaterial.new()
	projection.resource_name = "%s (%s)" % [surface.resource_name, profile.capitalize()]
	projection.use_texture_set(surface)
	projection.direction = preset[0]
	projection.maximum_slope_degrees = preset[1]
	projection.edge_softness = preset[2]
	projection.noise_strength = preset[3]
	projection.noise_repeat_metres = maxf(0.25, projection.texture_repeat_metres * 0.5)
	var offset := (clampi(bucket, 0, 4) - 2) * 0.5
	projection.coverage = float(settings.get("coverage", 0.75)) + offset * float(settings.get("variation", 0.2))
	return projection


# One detached model per variation bucket. Never mutate the shared Mesh or its materials.
static func apply(root: Node, settings: Dictionary, seed_value: int) -> void:
	var projection := generate(settings, seed_value)
	if not projection or projection.coverage <= 0.0:
		return
	var targets := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		targets.append(root)
	var variants := {}
	for target in targets:
		var instance := target as MeshInstance3D
		if not instance.mesh:
			continue
		for index in instance.mesh.get_surface_count():
			var base := instance.get_active_material(index)
			if base and base is not BaseMaterial3D:
				continue
			if not variants.has(base):
				var coated := projection.project_onto(base as BaseMaterial3D)
				variants[base] = coated
			if instance.material_override:
				instance.material_override = variants[base]
				break
			instance.set_surface_override_material(index, variants[base])
