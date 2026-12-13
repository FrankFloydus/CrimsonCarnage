#ifndef DYNAMIC_SKY_WEATHER_DEPOSITS
#define DYNAMIC_SKY_WEATHER_DEPOSITS

#include "res://addons/dynamic_sky/surfaces/snow_deposition.gdshaderinc"
#include "res://addons/dynamic_sky/surfaces/material_sampling.gdshaderinc"
#include "res://addons/dynamic_sky/surfaces/rain_puddles.gdshaderinc"
#include "res://addons/dynamic_sky/surfaces/rain_contact_normal.gdshaderinc"
#include "res://addons/dynamic_sky/surfaces/radial_material_field.gdshaderinc"

#ifdef DYNAMIC_SKY_PLANT_DEPOSITS
varying vec4 dynamic_sky_deposit_anchor;

float plant_snow_mask(vec3 anchor, float facing, float amount) {
	if (amount <= 0.0) {
		return 0.0;
	}
	vec2 patch_uv = anchor.xz + anchor.y * vec2(0.47, -0.63);
	float crystals = snow_deposit_noise(patch_uv * 56.0);
	float pockets = snow_deposit_noise(patch_uv * 12.0);
	float retention = smoothstep(0.14, 0.91, facing);
	float threshold = mix(pockets, crystals, 0.4) + (1.0 - retention) * 0.26;
	float feather = clamp(0.08 + fwidth(threshold) * 0.45, 0.08, 0.24);
	// Fill exposed leaves early, then close the remaining gaps more slowly.
	float settled = 0.20 + 0.40 * amount * (2.0 - amount);
	return smoothstep(threshold - feather, threshold + feather, settled)
		* retention * smoothstep(0.0, 0.3, amount) * mix(0.62, 0.94, crystals);
}
#endif

instance uniform vec4 dynamic_sky_weather = vec4(0.0);
uniform bool dynamic_sky_weather_enabled = true;

uniform sampler2D deposit_snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_snow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_snow_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_snow_height : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool deposit_snow_has_maps = false;
uniform vec4 deposit_snow_tint : source_color = vec4(1.0);
// Optics packs roughness, metallic, specular and AO strength.
// Geometry packs texture repeats, normal strength, patch repeats and coverage gain.
uniform vec4 deposit_snow_optics = vec4(1.0, 0.0, 0.35, 1.0);
uniform vec4 deposit_snow_geometry = vec4(0.625, 0.58, 0.61, 1.0);
uniform float deposit_snow_height_influence = 0.0;

uniform sampler2D deposit_dust_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_dust_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_dust_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_dust_height : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool deposit_dust_has_maps = false;
uniform vec4 deposit_dust_tint : source_color = vec4(0.67, 0.49, 0.29, 1.0);
uniform vec4 deposit_dust_optics = vec4(0.94, 0.0, 0.35, 1.0);
uniform vec4 deposit_dust_geometry = vec4(0.625, 0.32, 0.45, 1.0);
uniform float deposit_dust_height_influence = 0.0;

uniform sampler2D deposit_wet_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_wet_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_wet_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool deposit_wet_has_maps = false;
uniform vec4 deposit_wet_tint : source_color = vec4(0.754, 0.754, 0.754, 1.0);
uniform vec4 deposit_wet_optics = vec4(0.22, 1.0, 1.0, 1.0);
// Film geometry packs tiling, normal strength, coverage gain and wall coverage.
uniform vec4 deposit_wet_geometry = vec4(1.0, 0.35, 1.0, 0.37);
uniform vec2 deposit_wet_finish = vec2(0.30, 0.10);
uniform float deposit_dust_water_absorption : hint_range(0.0, 1.0) = 1.0;

uniform sampler2D deposit_puddle_coverage : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D deposit_puddle_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool deposit_puddle_has_coverage = false;
uniform bool deposit_puddle_has_normal = false;
uniform vec4 deposit_puddle_tint : source_color = vec4(0.916, 0.916, 0.916, 1.0);
// Puddle optics packs roughness, specular, normal strength and normal repeats.
uniform vec4 deposit_puddle_optics = vec4(0.055, 0.357, 0.5, 2.0);
uniform vec4 deposit_puddle_placement = vec4(1.20, 0.60, 0.22, 1.0);
uniform vec2 deposit_puddle_ripples = vec2(1.0, 6.0);

TerrainPBR deposit_sample(
	sampler2D albedo_map, sampler2D normal_map, sampler2D orm_map,
	vec3 world_position, vec3 world_normal, float repeats, bool has_maps
) {
	if (has_maps) {
		vec3 point = world_position * repeats;
		vec3 weights = pow(abs(world_normal), vec3(4.0));
		weights /= max(dot(weights, vec3(1.0)), 0.001);
		vec3 signs = step(vec3(0.0), world_normal) * 2.0 - 1.0;
		return terrain_triplanar(albedo_map, normal_map, orm_map, point,
			dFdx(point), dFdy(point), weights, signs, 1.8, 1.0);
	}
	TerrainPBR plain;
	plain.albedo = vec3(1.0);
	plain.deviation = vec3(0.0);
	plain.orm = vec3(1.0);
	return plain;
}

float deposit_relief_coverage(sampler2D height_map, vec2 ground, float coverage, float repeats, float influence) {
	coverage = clamp(coverage, 0.0, 1.0);
	if (influence > 0.0 && coverage > 0.0 && coverage < 1.0) {
		float relief = texture(height_map, ground * repeats).r * 2.0 - 1.0;
		float partial = 4.0 * coverage * (1.0 - coverage);
		coverage = clamp(coverage + relief * influence * partial, 0.0, 1.0);
	}
	return coverage;
}

vec3 deposit_normal(
	vec3 normal_view, vec3 world_up, vec3 slope, mat3 view_from_world, float strength
) {
	vec3 tangent = slope - world_up * dot(slope, world_up);
	return normalize(normal_view + view_from_world * (tangent * strength));
}

void deposit_solid(
	TerrainPBR finish, vec3 tint, vec4 optics, float normal_strength, float coverage,
	vec3 up, mat3 view_from_world, inout vec3 surface_albedo, inout vec3 normal_view,
	inout float surface_roughness, inout float surface_metallic, inout float surface_specular, inout float occlusion
) {
	surface_albedo = mix(surface_albedo, finish.albedo * tint, coverage);
	surface_roughness = mix(surface_roughness, finish.orm.g * optics.x, coverage);
	surface_metallic = mix(surface_metallic, finish.orm.b * optics.y, coverage);
	surface_specular = mix(surface_specular, optics.z, coverage);
	occlusion = mix(occlusion, finish.orm.r, coverage * optics.w);
	// Settled solids replace the substrate detail beneath them as coverage grows.
	vec3 coating_normal = deposit_normal(view_from_world * up, up, finish.deviation, view_from_world, normal_strength);
	normal_view = normalize(mix(normal_view, coating_normal, coverage));
}

vec2 deposit_pool_coverage(vec2 ground, float wetness, float up, float occlusion, float footprint) {
	float repeats = deposit_puddle_placement.x;
	float threshold = deposit_puddle_placement.y;
	float cavity_bias = deposit_puddle_placement.z;
	float coverage = deposit_puddle_placement.w;
	if (coverage <= 0.0) {
		return vec2(0.0);
	}
	vec2 pool;
	if (deposit_puddle_has_coverage) {
		float saturation = smoothstep(0.32, 0.90, wetness);
		float slope = smoothstep(0.91, 0.985, up);
		float basin = texture(deposit_puddle_coverage, ground * repeats).r;
		basin += cavity_bias * smoothstep(0.02, 0.20, 1.0 - occlusion) * 0.26;
		float lip = threshold + mix(0.12, -0.045, saturation);
		float edge = clamp(0.021 + footprint * repeats * 0.70, 0.021, 0.13);
		pool = vec2(smoothstep(lip - edge, lip + edge, basin), smoothstep(lip - edge, lip + 0.16, basin));
		pool *= slope * saturation;
	} else {
		pool = rain_puddle_coverage(ground, repeats, threshold, cavity_bias, occlusion, wetness, up, footprint);
	}
	return clamp(pool * coverage, vec2(0.0), vec2(1.0));
}

void dynamic_sky_apply_deposits(
	vec3 world_position, vec3 world_normal, mat3 view_from_world, vec4 weather,
	inout vec3 surface_albedo, inout vec3 normal_view, inout float surface_roughness, inout float surface_metallic,
	inout float surface_specular, inout float occlusion, inout float surface_clearcoat, inout float surface_clearcoat_roughness
) {
	if (!dynamic_sky_weather_enabled || max(max(weather.x, weather.y), weather.z) <= 0.0) {
		return;
	}
	vec3 up = normalize(world_normal);
	float upward = smoothstep(0.38, 0.93, up.y);
	vec2 ground = world_position.xz;

	float dust_amount = deposit_relief_coverage(deposit_dust_height, ground,
		weather.z * deposit_dust_geometry.w, deposit_dust_geometry.x, deposit_dust_height_influence);
	float dust = 0.0;
	if (dust_amount > 0.0) {
		vec3 dust_position = world_position;
		float repeats = deposit_dust_geometry.x;
		float frequency = deposit_dust_geometry.z;
#ifdef DYNAMIC_SKY_PLANT_DEPOSITS
		dust_position = dynamic_sky_deposit_anchor.xyz;
		dust_position.xz += vec2(3.71, 7.13) * dynamic_sky_deposit_anchor.w;
		repeats *= 4.0;
		frequency *= 18.0;
#endif
		// A thin veil settles first. Denser pockets form on exposed, upward faces.
		vec2 uv = (dust_position.xz + dust_position.y * vec2(0.47, -0.63)) * frequency;
		float pockets = snow_deposit_noise(uv * 3.0);
		float grain = snow_deposit_noise(uv * 19.0);
		float pattern = mix(pockets, grain, 0.45);
		float exposure = mix(0.14, 1.0, smoothstep(-0.15, 0.92, up.y));
		float settled = smoothstep(pattern - 0.18, pattern + 0.22, dust_amount * 0.8);
		dust = min(0.90, exposure * dust_amount * mix(0.22, 1.10, settled));
#ifdef DYNAMIC_SKY_PLANT_DEPOSITS
		dust *= smoothstep(0.12, 0.65, grain);
#endif
		if (dust > 0.001) {
			TerrainPBR finish = deposit_sample(deposit_dust_albedo, deposit_dust_normal, deposit_dust_orm,
				dust_position, up, repeats, deposit_dust_has_maps);
			float shade = sqrt(clamp(dot(surface_albedo, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0));
			finish.albedo *= mix(0.62, 1.0, shade) * mix(0.88, 1.12, grain);
			vec3 substrate = normal_view;
			deposit_solid(finish, deposit_dust_tint.rgb, deposit_dust_optics, deposit_dust_geometry.y, dust, up, view_from_world,
				surface_albedo, normal_view, surface_roughness, surface_metallic, surface_specular, occlusion);
			normal_view = deposit_normal(normalize(mix(substrate, view_from_world * up, 0.24 * dust)),
				up, finish.deviation, view_from_world, deposit_dust_geometry.y * dust);
		}
	}

	float snow_amount = deposit_relief_coverage(deposit_snow_height, ground,
		weather.y * deposit_snow_geometry.w, deposit_snow_geometry.x, deposit_snow_height_influence);
	vec3 snow_position = world_position;
	float snow_repeats = deposit_snow_geometry.x;
#ifdef DYNAMIC_SKY_PLANT_DEPOSITS
	// Sample in the plant's resting frame. Two facing leaves at different heights
	// should not inherit the same metre-wide patch of snow.
	snow_position = dynamic_sky_deposit_anchor.xyz;
	snow_position.xz += vec2(3.71, 7.13) * dynamic_sky_deposit_anchor.w;
	snow_repeats *= 5.0;
	float snow = plant_snow_mask(snow_position, up.y, snow_amount);
#else
	float snow = snow_deposition(ground, up.y, snow_amount, 1.0, deposit_snow_geometry.z);
#ifdef DYNAMIC_SKY_TERRAIN_DEPOSITS
	// Leave windows onto painted surfaces even when the simulation saturates.
	if (snow_amount > 0.015) {
		float drift = snow_deposit_noise(ground * 2.4) * 0.65 + snow_deposit_noise(ground * 13.0) * 0.35;
		snow *= mix(0.35, 1.0, snow_amount) * mix(0.42, 0.80, smoothstep(0.18, 0.82, drift));
	}
#endif
#endif
	if (snow > 0.001) {
		TerrainPBR finish = deposit_sample(deposit_snow_albedo, deposit_snow_normal, deposit_snow_orm,
			snow_position, up, snow_repeats, deposit_snow_has_maps);
#if defined(DYNAMIC_SKY_PLANT_DEPOSITS) || defined(DYNAMIC_SKY_TERRAIN_DEPOSITS)
		// Keep the leaf veins and ground relief under the fine snow normal.
		vec3 substrate = normal_view;
		float shade = mix(0.55, 1.0, sqrt(clamp(dot(surface_albedo, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0)));
		finish.albedo *= shade;
#endif
		deposit_solid(finish, deposit_snow_tint.rgb, deposit_snow_optics, deposit_snow_geometry.y, snow, up, view_from_world,
			surface_albedo, normal_view, surface_roughness, surface_metallic, surface_specular, occlusion);
#if defined(DYNAMIC_SKY_PLANT_DEPOSITS) || defined(DYNAMIC_SKY_TERRAIN_DEPOSITS)
		normal_view = deposit_normal(normalize(mix(substrate, view_from_world * up, 0.32 * snow)),
			up, finish.deviation, view_from_world, deposit_snow_geometry.y * snow);
#endif
	}

	float liquid = weather.x * (1.0 - snow * 0.74);
	if (liquid <= 0.0) {
		return;
	}
	float wet = clamp(liquid * mix(deposit_wet_geometry.w, 1.0, upward) * deposit_wet_geometry.z, 0.0, 1.0);
	// Exposed grain-filled patches absorb water. The diffuse wet tint still darkens them.
	float dust_blanket = smoothstep(0.55, 0.92, dust_amount) * upward;
	float absorption = deposit_dust_water_absorption * max(smoothstep(0.32, 0.76, dust), dust_blanket) * (1.0 - snow);
	float free_water = 1.0 - absorption;
	float film_wetness = wet * free_water;
	float puddle_liquid = liquid * free_water;
	float footprint = max(length(dFdx(ground)), length(dFdy(ground)));
	vec2 pool = deposit_pool_coverage(ground, puddle_liquid, up.y, occlusion, footprint);
	float puddle = pool.x;

	vec3 wet_multiplier = deposit_wet_tint.rgb;
	if (film_wetness > 0.0) {
		TerrainPBR finish = deposit_sample(deposit_wet_albedo, deposit_wet_normal, deposit_wet_orm,
			world_position, up, deposit_wet_geometry.x, deposit_wet_has_maps);
		wet_multiplier *= mix(vec3(1.0), finish.albedo, free_water);
		float substrate = smoothstep(0.34, 0.85, surface_roughness);
		float film_roughness = deposit_wet_optics.x * finish.orm.g * mix(0.58, 1.22, substrate);
		surface_roughness = mix(surface_roughness, min(surface_roughness, film_roughness), film_wetness);
		surface_metallic *= mix(1.0, finish.orm.b * deposit_wet_optics.y, film_wetness);
		surface_specular = clamp(surface_specular * mix(1.0, deposit_wet_optics.z, film_wetness), 0.0, 1.0);
		occlusion *= mix(1.0, finish.orm.r, film_wetness * deposit_wet_optics.w);
		normal_view = deposit_normal(normal_view, up, finish.deviation, view_from_world, film_wetness * deposit_wet_geometry.y);
		float film = film_wetness * upward * (1.0 - puddle);
		surface_clearcoat = max(surface_clearcoat, film * deposit_wet_finish.x);
		surface_clearcoat_roughness = mix(surface_clearcoat_roughness, mix(0.34, 0.77, substrate), film);
	}
	surface_albedo *= mix(vec3(1.0), wet_multiplier, wet);

	float rain = weather.w * smoothstep(0.90, 0.985, up.y);
	vec3 contact = vec3(0.0);
	if (film_wetness > 0.0 && deposit_wet_finish.y > 0.0 && rain_contact_gain > 0.0
			&& rain_contact_mapping.z > 0.0 && up.y >= 0.35 && weather.w > 0.01) {
		contact = rain_contact_surface_stamp(world_position, footprint);
		contact.z *= rain_contact_gain * smoothstep(0.05, 0.45, wet) * free_water;
	}
	float film_weight = deposit_wet_finish.y * film_wetness * (1.0 - puddle) * (1.0 - contact.z);
	float ripple_detail = rain_puddle_lod(footprint);
	vec3 impacts = vec3(0.0);
	vec2 film_normal = vec2(0.0);
	if (rain > 0.01 && ripple_detail > 0.0 && (film_weight > 0.0 || puddle > 0.001)) {
		impacts = rain_puddle_impacts(ground, deposit_puddle_ripples.y, rain, footprint, TIME,
			film_weight > 0.0, film_normal);
	}

	if (puddle > 0.001) {
		float ripple_strength = deposit_puddle_ripples.x * mix(0.52, 1.0, pool.y);
		float water_roughness = rain_puddle_filtered_roughness(deposit_puddle_optics.x,
			puddle * puddle_liquid * ripple_strength, ripple_detail, rain_procedural_pool_variance(deposit_puddle_ripples.y, rain));
		surface_albedo *= mix(vec3(1.0), deposit_puddle_tint.rgb, pool.y);
		surface_roughness = mix(surface_roughness, water_roughness, puddle);
		surface_metallic *= 1.0 - puddle;
		surface_specular = mix(surface_specular, deposit_puddle_optics.y, puddle);
		vec2 waves = impacts.xz * ripple_strength;
		if (deposit_puddle_has_normal) {
			vec2 detail = texture(deposit_puddle_normal, ground * deposit_puddle_optics.w).rg * 2.0 - 1.0;
			waves += detail * deposit_puddle_optics.z;
		}
		vec3 water_normal = normalize(view_from_world * vec3(waves.x, 1.0, waves.y));
		normal_view = normalize(mix(normal_view, water_normal, puddle));
	}
	vec3 film_offset = vec3(film_normal.x, 0.0, film_normal.y) * film_weight;
	film_offset += vec3(contact.x, 0.0, contact.y) * contact.z;
	normal_view = deposit_normal(normal_view, up, film_offset, view_from_world, 1.0);
}

// Call after the base material has resolved its view-space normal and PBR values.
#define APPLY_DYNAMIC_SKY_DEPOSITS(position_world, normal_world, weather) dynamic_sky_apply_deposits(position_world, normal_world, mat3(VIEW_MATRIX), weather, ALBEDO, NORMAL, ROUGHNESS, METALLIC, SPECULAR, AO, CLEARCOAT, CLEARCOAT_ROUGHNESS)

#endif
