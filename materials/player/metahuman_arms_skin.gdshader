shader_type spatial;
render_mode sss_mode_skin;

uniform sampler2D body_base_color : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D body_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D body_srmf : filter_linear_mipmap_anisotropic, repeat_disable;
uniform float skin_normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float skin_roughness_strength : hint_range(0.0, 2.0) = 1.0;
uniform float fuzz_strength : hint_range(0.0, 1.0) = 0.16;
uniform float subsurface_strength : hint_range(0.0, 1.0) = 0.12;

group_uniforms Grime;
uniform sampler2D arm_side_mask : hint_default_black, filter_nearest, repeat_disable;
uniform sampler2D left_grime_mask : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 left_grime_tint : source_color = vec4(0.26, 0.195, 0.135, 1.0);
uniform float left_grime_strength : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D right_grime_mask : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 right_grime_tint : source_color = vec4(0.26, 0.195, 0.135, 1.0);
uniform float right_grime_strength : hint_range(0.0, 1.0) = 0.0;
group_uniforms;

void fragment() {
	vec3 normal_sample = texture(body_normal, UV).rgb;
	vec4 srmf = texture(body_srmf, UV);
	float roughness_strength = clamp(skin_roughness_strength, 0.0, 2.0);
	vec3 skin_color = texture(body_base_color, UV).rgb;
	float skin_roughness = mix(srmf.g * min(roughness_strength, 1.0), 1.0, max(roughness_strength - 1.0, 0.0));

	float grime = 0.0;
	if (left_grime_strength > 0.0 || right_grime_strength > 0.0) {
		bool is_left = texture(arm_side_mask, UV).r > 0.5;
		float strength = is_left ? left_grime_strength : right_grime_strength;
		float coverage = is_left ? texture(left_grime_mask, UV).r : texture(right_grime_mask, UV).r;
		grime = coverage * clamp(strength, 0.0, 1.0);
		vec3 soil = is_left ? left_grime_tint.rgb : right_grime_tint.rgb;
		// Keep local skin color and texture visible through partial deposits.
		skin_color = mix(skin_color, soil * (0.75 + 0.5 * skin_color), grime);
	}
	ALBEDO = skin_color;
	SPECULAR = srmf.r * (1.0 - 0.35 * grime);
	ROUGHNESS = mix(skin_roughness, max(0.92, skin_roughness), grime);
	METALLIC = srmf.b;
	// MetaHuman's baked tangent normal stores DirectX-style green.
	NORMAL_MAP = vec3(normal_sample.r, 1.0 - normal_sample.g, normal_sample.b);
	NORMAL_MAP_DEPTH = clamp(skin_normal_strength, 0.0, 2.0);
	RIM = srmf.a * fuzz_strength * (1.0 - 0.5 * grime);
	RIM_TINT = 0.55;
	SSS_STRENGTH = subsurface_strength * (1.0 - 0.6 * grime);
}
