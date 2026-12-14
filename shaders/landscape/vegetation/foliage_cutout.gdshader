shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap;

#include "foliage_bend.gdshaderinc"
#define DYNAMIC_SKY_PLANT_DEPOSITS
#include "res://addons/dynamic_sky/surfaces/deposits/weather_deposits.gdshaderinc"

group_uniforms Surface;
uniform sampler2D foliage_texture : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 blade_tint : source_color = vec4(1.0);
uniform vec4 base_tint : source_color = vec4(0.72, 0.72, 0.64, 1.0);
uniform float desaturation : hint_range(0.0, 1.0, 0.01) = 0.12;
uniform float pigment_variation : hint_range(0.0, 0.4, 0.01) = 0.0;
uniform float alpha_cutoff : hint_range(0.05, 0.95, 0.01) = 0.40;
uniform float roughness : hint_range(0.0, 1.0, 0.01) = 0.92;
uniform float root_occlusion : hint_range(0.0, 1.0, 0.01) = 0.71;
uniform float up_normal_weight : hint_range(0.0, 1.0, 0.01) = 0.25;
uniform float light_through : hint_range(0.0, 0.5, 0.01) = 0.16;

group_uniforms Weather;
/** Enables Dynamic Sky wetness, snow, and dust on this material. */
uniform bool receive_weather = true;

group_uniforms Wind;
uniform float plant_height : hint_range(0.05, 30.0, 0.01) = 0.50;
uniform float wind_meters : hint_range(0.0, 0.04, 0.001) = 0.04;
uniform float wind_speed : hint_range(0.0, 3.0, 0.01) = 1.0;
uniform float origin_cell_size = 125.0;
/** Plant Variations bakes curve channels into this texture. */
uniform sampler2D wind_height_weights : filter_linear, repeat_disable;
/** Active height curve channels. X controls bend and Y controls flutter. */
uniform vec3 wind_height_channels = vec3(0.0);
group_uniforms;

varying float plant_height_ratio;
varying flat float clump_pigment;

#ifdef DREAD_MESH_LAYERS
#include "res://shaders/materials/mesh_layers.gdshaderinc"
#endif

void vertex() {
#ifdef DREAD_MESH_LAYERS
	DREAD_STACK_VERTEX
#endif
	dynamic_sky_deposit_anchor = vec4(mat3(MODEL_MATRIX) * VERTEX, INSTANCE_CUSTOM.x);
	plant_height_ratio = clamp(VERTEX.y / max(plant_height, 0.01), 0.0, 1.0);
	// Authored yaw and lean vary across plants. The orientation stays constant
	// when the streaming origin shifts, so the pigment cannot jump at cell edges.
	clump_pigment = 0.0;
	if (pigment_variation > 0.0) {
		vec3 heading = normalize(MODEL_MATRIX[0].xyz);
		clump_pigment = sin(dot(heading, vec3(17.311, 11.791, 23.145))) * pigment_variation;
	}
	vec2 wind = foliage_wind_in_mesh(MODEL_MATRIX, TIME * wind_speed, wind_meters, origin_cell_size);
	float bend = plant_height_ratio * plant_height_ratio;
	float normal_height = plant_height_ratio;
	vec2 flutter = vec2(0.0);
	if (wind_height_channels.x > 0.5 || wind_height_channels.y > 0.5) {
		vec2 weights = textureLod(wind_height_weights, vec2(plant_height_ratio, 0.5), 0.0).rg;
		float root_pin = step(0.0001, plant_height_ratio);
		if (wind_height_channels.x > 0.5) {
			bend = weights.x * root_pin;
			float low = textureLod(wind_height_weights, vec2(plant_height_ratio - 0.01, 0.5), 0.0).r;
			float high = textureLod(wind_height_weights, vec2(plant_height_ratio + 0.01, 0.5), 0.0).r;
			normal_height = (high - low) * 25.0 * root_pin;
		}
		if (wind_height_channels.y > 0.5) {
			// Use the wind velocity and existing phase to drive a small independent tip response.
			float phase = TIME * wind_speed * 2.4 + dot(MODEL_MATRIX[3].xz, vec2(0.17, 0.13));
			flutter = vec2(-wind.y, wind.x) * (0.18 * weights.y * root_pin * sin(phase));
		}
	}
	VERTEX.xz += wind * bend + flutter;
	NORMAL = foliage_bent_normal(NORMAL, wind, normal_height, plant_height);
}

void fragment() {
	vec4 cutout = texture(foliage_texture, UV);
	ALPHA = cutout.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;

	float rooted = smoothstep(0.015, 0.58, plant_height_ratio);
	float mesh_tone = mix(0.92, 1.045, COLOR.r);
	float pigment = dot(cutout.rgb, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = mix(cutout.rgb, vec3(pigment), desaturation) * blade_tint.rgb *
			mix(base_tint.rgb, vec3(1.0), rooted) * mesh_tone;
	ALBEDO *= (1.0 + clump_pigment * 0.42) * (vec3(1.0) + clump_pigment * vec3(0.36, -0.11, -0.32));
	AO = mix(root_occlusion, 1.0, rooted);
	ROUGHNESS = roughness;
	SPECULAR = 0.18;

	// The renderer supplies a face-oriented normal for two-sided cards.
	// A modest world-up bias softens the line between intersecting ribbons.
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	NORMAL = normalize(mix(NORMAL, up, up_normal_weight));
	BACKLIGHT = vec3(0.82, 1.0, 0.58) * light_through * mix(0.40, 1.0, rooted);
	#ifdef DREAD_MESH_LAYERS
	{
#else
	if (receive_weather && dynamic_sky_weather_enabled) {
#endif
		vec3 world_position = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		vec3 world_normal = normalize(mat3(INV_VIEW_MATRIX) * NORMAL);
		vec4 weather = dynamic_sky_radial_weather_at(world_position, dynamic_sky_weather);
#ifdef DREAD_MESH_LAYERS
		DREAD_STACK_FRAGMENT(weather)
#endif
		if (receive_weather && any(greaterThan(weather.xyz, vec3(0.0)))) {
			APPLY_DYNAMIC_SKY_DEPOSITS(world_position, world_normal, weather);
		}
	}
}
