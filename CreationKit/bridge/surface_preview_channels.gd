extends RefCounted

const CHANNELS := ["lit", "albedo", "normal", "roughness", "metallic", "ao"]
const CHANNEL_MASKS := [
	Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1),
	Vector4(1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0, 0),
]
const MAP_NAMES := {
	"albedo": ["albedo_texture", "texture_albedo", "albedo_map", "base_color_texture", "base_color_map", "diffuse_texture", "foliage_texture"],
	"normal": ["normal_texture", "texture_normal", "normal_map"],
	"roughness": ["roughness_texture", "texture_roughness", "roughness_map"],
	"metallic": ["metallic_texture", "texture_metallic", "metallic_map", "metalness_map"],
	"ao": ["ao_texture", "texture_ambient_occlusion", "ao_map", "ambient_occlusion_map"],
}
const FILTERS := [
	"filter_nearest", "filter_linear", "filter_nearest_mipmap", "filter_linear_mipmap",
	"filter_nearest_mipmap_anisotropic", "filter_linear_mipmap_anisotropic",
]
const CULL_MODES := ["cull_back", "cull_front", "cull_disabled"]
const SHADER := """
shader_type spatial;
render_mode unshaded, fog_disabled, shadows_disabled, CULL_MODE;

uniform sampler2D color_map : source_color, SAMPLER_HINTS;
uniform sampler2D data_map : SAMPLER_HINTS;
uniform bool color_mapped;
uniform bool data_mapped;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec4 mask = vec4(1.0, 0.0, 0.0, 0.0);
uniform float scalar;
uniform int mode;
uniform bool use_vertex_color;
uniform float alpha_cutoff;

uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset;
uniform vec3 uv2_scale = vec3(1.0);
uniform vec3 uv2_offset;
uniform bool uv1_triplanar;
uniform bool uv2_triplanar;
uniform bool uv1_world;
uniform bool uv2_world;
uniform float uv1_sharpness = 1.0;
uniform float uv2_sharpness = 1.0;
uniform float uv1_rotation;
uniform bool data_uv2;
uniform float data_uv_scale = 1.0;

varying vec3 local_position;
varying vec3 local_normal;
varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	local_position = VERTEX;
	local_normal = NORMAL;
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

vec2 rotate_uv(vec2 uv, float angle) {
	vec2 p = uv - vec2(0.5);
	float c = cos(angle);
	float s = sin(angle);
	return vec2(c * p.x - s * p.y, s * p.x + c * p.y) + vec2(0.5);
}

vec4 read_map(sampler2D tex, vec2 uv, vec3 scale, vec3 offset, bool triplanar,
		bool world, float sharpness, float angle, float extra_scale) {
	if (!triplanar) {
		return texture(tex, rotate_uv((uv * scale.xy + offset.xy) * extra_scale, angle));
	}
	vec3 normal = world ? world_normal : local_normal;
	vec3 weights = pow(max(abs(normal), vec3(0.0001)), vec3(max(sharpness, 0.0001)));
	weights /= weights.x + weights.y + weights.z;
	vec3 pos = ((world ? world_position : local_position) * scale + offset) * extra_scale;
	pos.y = -pos.y;
	return texture(tex, rotate_uv(pos.zy * vec2(-1.0, 1.0), angle)) * weights.x
		+ texture(tex, rotate_uv(pos.xz, angle)) * weights.y
		+ texture(tex, rotate_uv(pos.xy, angle)) * weights.z;
}

void fragment() {
	vec4 base = tint;
	if (color_mapped && (mode == 0 || alpha_cutoff > 0.0)) {
		base *= read_map(color_map, UV, uv1_scale, uv1_offset, uv1_triplanar, uv1_world, uv1_sharpness, uv1_rotation, 1.0);
	}
	if (use_vertex_color) {
		base *= COLOR;
	}
	if (alpha_cutoff > 0.0 && base.a < alpha_cutoff) {
		discard;
	}
	if (mode == 0) {
		ALBEDO = base.rgb;
	} else {
		vec4 data = vec4(scalar);
		if (data_mapped) {
			data = data_uv2
				? read_map(data_map, UV2, uv2_scale, uv2_offset, uv2_triplanar, uv2_world, uv2_sharpness, 0.0, data_uv_scale)
				: read_map(data_map, UV, uv1_scale, uv1_offset, uv1_triplanar, uv1_world, uv1_sharpness, uv1_rotation, data_uv_scale);
		}
		if (mode == 1) {
			// Normal imports may store only X and Y. Recover their positive tangent-space Z component.
			vec2 xy = data_mapped ? data.rg * 2.0 - 1.0 : vec2(0.0);
			ALBEDO = vec3(xy * 0.5 + 0.5, sqrt(max(1.0 - dot(xy, xy), 0.0)) * 0.5 + 0.5);
		} else {
			ALBEDO = vec3(data_mapped ? clamp(dot(data, mask), 0.0, 1.0) : scalar);
		}
	}
}
"""

static var _shaders: Dictionary


static func is_supported(channel: String) -> bool:
	return channel in CHANNELS


static func diagnostic(original: Material, channel: String) -> Material:
	if channel == "lit" or not is_supported(channel):
		return original
	var settings := {
		"tint": Color(0.7, 0.7, 0.7, 1.0), "color_map": null, "data_map": null,
		"mode": 0 if channel == "albedo" else (1 if channel == "normal" else 2),
		"scalar": 1.0 if channel in ["roughness", "ao"] else 0.0,
	}
	var sampler := [BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS, BaseMaterial3D.CULL_DISABLED, true]
	if original is BaseMaterial3D:
		_native_settings(original, channel, settings)
		sampler = [original.texture_filter, original.cull_mode, original.get_flag(BaseMaterial3D.FLAG_USE_TEXTURE_REPEAT)]
	elif original is ShaderMaterial and original.shader != null:
		_shader_settings(original, channel, settings)
	settings["color_mapped"] = settings.color_map != null
	settings["data_mapped"] = settings.data_map != null
	var material := ShaderMaterial.new()
	material.shader = _shader(int(sampler[0]), int(sampler[1]), bool(sampler[2]))
	for name: String in settings:
		if settings[name] != null:
			material.set_shader_parameter(name, settings[name])
	return material


static func _native_settings(original: BaseMaterial3D, channel: String, settings: Dictionary) -> void:
	settings["tint"] = original.albedo_color
	settings["color_map"] = original.get_texture(BaseMaterial3D.TEXTURE_ALBEDO)
	settings["use_vertex_color"] = original.get_flag(BaseMaterial3D.FLAG_ALBEDO_FROM_VERTEX_COLOR)
	settings["uv1_scale"] = original.uv1_scale
	settings["uv1_offset"] = original.uv1_offset
	settings["uv1_triplanar"] = original.get_flag(BaseMaterial3D.FLAG_UV1_USE_TRIPLANAR)
	settings["uv1_world"] = original.get_flag(BaseMaterial3D.FLAG_UV1_USE_WORLD_TRIPLANAR)
	settings["uv1_sharpness"] = original.get_uv1_triplanar_blend_sharpness()
	if original.has_method("get_uv1_rotation"):
		settings["uv1_rotation"] = original.call("get_uv1_rotation")
	if original.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		settings["alpha_cutoff"] = original.alpha_scissor_threshold if original.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR else 0.08
	if channel == "normal":
		settings["data_map"] = original.get_texture(BaseMaterial3D.TEXTURE_NORMAL)
		return
	if channel == "albedo":
		return
	var packed := original.get_texture(BaseMaterial3D.TEXTURE_ORM) if original is ORMMaterial3D else null
	var component := 0
	match channel:
		"roughness":
			settings["scalar"] = original.roughness
			settings["data_map"] = original.get_texture(BaseMaterial3D.TEXTURE_ROUGHNESS)
			component = 1 if packed != null else original.get_roughness_texture_channel()
		"metallic":
			settings["scalar"] = original.metallic
			settings["data_map"] = original.get_texture(BaseMaterial3D.TEXTURE_METALLIC)
			component = 2 if packed != null else original.get_metallic_texture_channel()
		"ao":
			settings["data_map"] = original.get_texture(BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION)
			component = 0 if packed != null else original.get_ao_texture_channel()
			if original.get_flag(BaseMaterial3D.FLAG_AO_ON_UV2):
				settings.merge({
					"data_uv2": true, "uv2_scale": original.uv2_scale, "uv2_offset": original.uv2_offset,
					"uv2_triplanar": original.get_flag(BaseMaterial3D.FLAG_UV2_USE_TRIPLANAR),
					"uv2_world": original.get_flag(BaseMaterial3D.FLAG_UV2_USE_WORLD_TRIPLANAR),
					"uv2_sharpness": original.get_uv2_triplanar_blend_sharpness(),
				})
	if packed != null:
		settings["data_map"] = packed
	settings["mask"] = CHANNEL_MASKS[clampi(component, 0, CHANNEL_MASKS.size() - 1)]


static func _shader_settings(original: ShaderMaterial, channel: String, settings: Dictionary) -> void:
	settings["color_map"] = _texture_uniform(original, MAP_NAMES.albedo)
	var tint: Variant = _uniform(original, ["base_color", "albedo_color", "albedo_tint", "blade_tint", "tint"])
	settings["tint"] = tint if tint is Color else Color.WHITE
	settings["use_vertex_color"] = _uniform(original, ["tint_vertex_color"]) == true
	var alpha: Variant = _uniform(original, ["alpha_cutoff", "alpha_scissor_threshold", "cutout_threshold"])
	if alpha is float or alpha is int:
		settings["alpha_cutoff"] = clampf(float(alpha), 0.0, 1.0)
	var scale: Variant = _uniform(original, ["uv1_scale", "uv_scale", "tex_scale"])
	if scale is Vector3:
		settings["uv1_scale"] = scale
	elif scale is Vector2:
		settings["uv1_scale"] = Vector3(scale.x, scale.y, 1.0)
	var offset: Variant = _uniform(original, ["uv1_offset", "uv_offset", "tex_offset"])
	if offset is Vector3:
		settings["uv1_offset"] = offset
	elif offset is Vector2:
		settings["uv1_offset"] = Vector3(offset.x, offset.y, 0.0)
	if channel == "albedo":
		return
	settings["data_map"] = _texture_uniform(original, MAP_NAMES[channel])
	var data_scale: Variant = _uniform(original, [channel + "_map_scale"])
	if data_scale is float or data_scale is int:
		settings["data_uv_scale"] = float(data_scale)
	if channel in ["roughness", "metallic", "ao"]:
		var scalar: Variant = _uniform(original, [channel, "ambient_occlusion"] if channel == "ao" else [channel, "surface_" + channel])
		if scalar is float or scalar is int:
			settings["scalar"] = clampf(float(scalar), 0.0, 1.0)
		var packed := _texture_uniform(original, ["orm_texture", "texture_orm", "orm_map"])
		if packed != null and (settings.data_map == null or _uniform(original, ["use_orm_map"]) == true):
			settings["data_map"] = packed
			settings["mask"] = CHANNEL_MASKS[1 if channel == "roughness" else (2 if channel == "metallic" else 0)]
		else:
			var component: Variant = _uniform(original, [channel + "_texture_channel", channel + "_map_channel"])
			if component is int:
				settings["mask"] = CHANNEL_MASKS[clampi(component, 0, CHANNEL_MASKS.size() - 1)]
			elif component is Vector4:
				settings["mask"] = component


static func _uniform(material: ShaderMaterial, names: Array) -> Variant:
	for key: String in names:
		var value: Variant = material.get_shader_parameter(StringName(key))
		if value != null:
			return value
	return null


static func _texture_uniform(material: ShaderMaterial, names: Array) -> Texture2D:
	return _uniform(material, names) as Texture2D


static func _shader(filter: int, cull: int, repeat: bool) -> Shader:
	var key := Vector3i(filter, cull, int(repeat))
	if not _shaders.has(key):
		var result := Shader.new()
		var hints: String = FILTERS[clampi(filter, 0, FILTERS.size() - 1)] + (", repeat_enable" if repeat else ", repeat_disable")
		result.code = SHADER.replace("CULL_MODE", CULL_MODES[clampi(cull, 0, CULL_MODES.size() - 1)]).replace("SAMPLER_HINTS", hints)
		_shaders[key] = result
	return _shaders[key]
