// Mesh-space layers. UV2 is generated from a detached copy, UV remains the artist's atlas.
varying vec3 ms_point;
varying vec3 ms_axis;
varying vec2 ms_uv;
varying vec2 ms_atlas;
#define DREAD_STACK_VERTEX ms_point = VERTEX; ms_axis = NORMAL; ms_uv = UV; ms_atlas = UV2;

uniform sampler2D ms_masks : filter_linear_mipmap, repeat_disable;
uniform sampler2D ms_runtime_detail : filter_linear_mipmap, repeat_disable;
uniform sampler2D ms_curvature : filter_linear, repeat_disable;
uniform bool ms_leaf_film = false;
uniform vec4 ms_preview = vec4(-1.0);
uniform vec4 ms_config = vec4(0.0); // debug view, selected, solo, flattened
uniform vec2 ms_height;
uniform vec4 ms_events;
uniform vec4 ms_opacity;
uniform vec4 ms_patina;
uniform sampler2D ms_color0 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump0 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr0 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao0 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal0 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels0;
uniform vec4 ms_tint0 : source_color = vec4(1.0);
uniform vec4 ms_finish0; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst0;
uniform vec4 ms_dir0;
uniform vec4 ms_range0;
uniform vec4 ms_rules0; // procedural, noise, scale, coverage
uniform sampler2D ms_color1 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump1 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr1 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao1 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal1 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels1;
uniform vec4 ms_tint1 : source_color = vec4(1.0);
uniform vec4 ms_finish1; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst1;
uniform vec4 ms_dir1;
uniform vec4 ms_range1;
uniform vec4 ms_rules1; // procedural, noise, scale, coverage
uniform sampler2D ms_color2 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump2 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr2 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao2 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal2 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels2;
uniform vec4 ms_tint2 : source_color = vec4(1.0);
uniform vec4 ms_finish2; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst2;
uniform vec4 ms_dir2;
uniform vec4 ms_range2;
uniform vec4 ms_rules2; // procedural, noise, scale, coverage
uniform sampler2D ms_color3 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump3 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr3 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao3 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal3 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels3;
uniform vec4 ms_tint3 : source_color = vec4(1.0);
uniform vec4 ms_finish3; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst3;
uniform vec4 ms_dir3;
uniform vec4 ms_range3;
uniform vec4 ms_rules3; // procedural, noise, scale, coverage

uniform bool ms_second_bank = false;
uniform sampler2D ms_masks2 : filter_linear_mipmap, repeat_disable;
uniform sampler2D ms_runtime_detail2 : filter_linear_mipmap, repeat_disable;
uniform vec4 ms_events2;
uniform vec4 ms_patina2;
uniform vec4 ms_opacity2;
uniform sampler2D ms_color4 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump4 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr4 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao4 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal4 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels4;
uniform vec4 ms_tint4 : source_color = vec4(1.0);
uniform vec4 ms_finish4; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst4;
uniform vec4 ms_dir4;
uniform vec4 ms_range4;
uniform vec4 ms_rules4; // procedural, noise, scale, coverage
uniform sampler2D ms_color5 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump5 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr5 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao5 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal5 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels5;
uniform vec4 ms_tint5 : source_color = vec4(1.0);
uniform vec4 ms_finish5; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst5;
uniform vec4 ms_dir5;
uniform vec4 ms_range5;
uniform vec4 ms_rules5; // procedural, noise, scale, coverage
uniform sampler2D ms_color6 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump6 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr6 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao6 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal6 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels6;
uniform vec4 ms_tint6 : source_color = vec4(1.0);
uniform vec4 ms_finish6; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst6;
uniform vec4 ms_dir6;
uniform vec4 ms_range6;
uniform vec4 ms_rules6; // procedural, noise, scale, coverage
uniform sampler2D ms_color7 : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_bump7 : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_pbr7 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_ao7 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D ms_metal7 : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 ms_channels7;
uniform vec4 ms_tint7 : source_color = vec4(1.0);
uniform vec4 ms_finish7; // roughness, metallic, variant mapping, normal intensity
uniform vec4 ms_uvst7;
uniform vec4 ms_dir7;
uniform vec4 ms_range7;
uniform vec4 ms_rules7; // procedural, noise, scale, coverage

// Four XY corners per plane. Keep the low 16 bits identical to LayerRules.
vec4 ms_corners(int seed) {
	ivec4 n = (ivec4(seed) + ivec4(0, 1619, 31337, 32956)) & ivec4(65535);
	n = ((n ^ (n >> ivec4(7))) * 25173) & ivec4(65535);
	n = ((n ^ (n >> ivec4(9))) * 13849) & ivec4(65535);
	return vec4(n) / 65535.0;
}

float ms_volume(vec3 point) {
	ivec3 cell = ivec3(floor(point)) & ivec3(65535);
	int seed = ((cell.x * 1619) & 65535) + cell.y * 31337;
	seed = (seed + cell.z * 6971) & 65535;
	vec3 t = fract(point);
	t = t * t * (3.0 - 2.0 * t);
	vec4 corners = mix(ms_corners(seed), ms_corners(seed + 6971), t.z);
	vec2 rows = mix(corners.xz, corners.yw, t.x);
	return mix(rows.x, rows.y, t.y) - 0.5;
}

float ms_noise(vec3 point, float scale) {
	vec3 p = point * (0.38 * sqrt(max(scale, 0.0)));
	float footprint = max(length(dFdx(p)), length(dFdy(p)));
	// Rotate the finer octave so its grid does not reinforce the broad one.
	vec3 fine = vec3(dot(p, vec3(2.,-2.,1.)), dot(p, vec3(1.,2.,2.)), dot(p, vec3(-2.,-1.,2.))) * 0.9 + vec3(8.7,3.2,5.6);
	float broad = ms_volume(p) * (1.0 - smoothstep(0.35, 1.0, footprint));
	float grain = ms_volume(fine) * (1.0 - smoothstep(0.35, 1.0, footprint * 2.7));
	return clamp(0.5 + broad + 0.55 * grain, 0.0, 1.0);
}

// A negative rule selects an already composed/painted mask. A zero rule
// keeps previously published masks and non-directional layers intact.
float ms_gate(float baked, float detail, vec3 axis, vec3 relief, vec4 direction, vec4 band, vec4 rules, float patina, float response) {
	if (rules.x == 0.0) { return baked; }
	float y = rules.x > 1.5 ? ms_point.y : clamp((ms_point.y - ms_height.x) / max(ms_height.y, 0.00001), 0.0, 1.0);
	float h = smoothstep(band.x - band.z - 0.0001, band.x, y) * (1.0 - smoothstep(band.y, band.y + band.z + 0.0001, y));
	float facing = dot(axis, direction.xyz);
	float slope = smoothstep(direction.w - 0.00001, band.w, facing);
	slope = max(slope, patina * smoothstep(-0.4, 0.0, facing));
	float grain = rules.y > 0.0 ? ms_noise(ms_point, rules.z) : 0.5;
	if (response < 0.5) { return detail * rules.w * mix(1.0, grain, rules.y) * h * slope; }
	// Only an explicit slope above 90 degrees can extend support under a ledge.
	float limit = min(0.0, direction.w);
	float support = smoothstep(limit - 0.02, limit + 0.13, facing);
	float tilt = dot(relief, direction.xyz) - facing;
	float retention = response < 1.5 ? 1.0 : (response < 2.5 ? 0.56 : 0.72);
	float alignment = facing + clamp(tilt * retention, -0.48, 0.48);
	float breakup = (grain - 0.5) * rules.y;
	float margin = alignment - 0.5 * (direction.w + band.w) - breakup;
	float edge = max(0.012, (band.w - direction.w) * 0.5);
	edge = max(edge, min(0.12, fwidth(margin) * 0.55));
	float cover = smoothstep(-edge, edge, margin);
	if (rules.x < 0.0) {
		// Respect erasure and combined operations, including hand-painted additions.
		return baked * clamp(1.0 + (tilt * retention - breakup) * 2.0, 0.0, 1.0);
	}
	float film = patina * smoothstep(-0.4, 0.0, facing) * clamp(1.0 + tilt - breakup, 0.0, 1.0);
	return detail * rules.w * h * max(cover * support, film);
}

float ms_channel(vec4 value, float channel) {
	return channel > 3.5 ? dot(value.rgb, vec3(1.0/3.0)) : value[int(channel)];
}

vec4 ms_sample(sampler2D tex, vec3 point, vec3 weights, vec2 uv, bool atlas) {
	if (atlas) { return texture(tex, uv); }
	return texture(tex, vec2(-point.z, point.y)) * weights.x + texture(tex, point.xz) * weights.y + texture(tex, point.xy) * weights.z;
}

void ms_layer(sampler2D pigment, sampler2D relief, sampler2D pbr, sampler2D ao_tex, sampler2D metal_tex, vec4 channels, vec4 tint, vec4 finish, vec4 st,
		vec3 weights, vec2 substrate, float amount, bool wet, inout float liquid, bool flat_map, inout vec3 color, inout float rough, inout float metal,
		inout float occlusion, inout vec3 n, mat3 frame) {
	if (amount > 0.0001) {
		if (wet) {
			// A water film preserves the substrate grain even on previously published stacks.
			amount *= tint.a;
			bool leaf = finish.z > 1.5;
#if defined(DYNAMIC_SKY_PLANT_DEPOSITS) || defined(CRIMSON_FOLIAGE_LIGHTING_INCLUDED)
			// Earlier published plant films used the default mapping flag.
			leaf = leaf || finish.z > 0.5;
#endif
			if (leaf) {
				// Estimate leaf micro-roughness from the original linear albedo.
				// Bright veins stay more matte than the darker waxy blade.
				float target = clamp(finish.x + mix(-0.06, 0.21, substrate.x), 0.08, 1.0);
				liquid = max(liquid, amount);
				color *= mix(vec3(1.0), tint.rgb, amount * 0.62);
				rough = mix(rough, min(rough, target), amount);
				return;
			}
			// Retain the substrate's roughness contrast even at saturation.
			// Relief and open grain interrupt highlights. Cavities retain water.
			float grain = 0.5 * (smoothstep(0.23, 0.91, rough) + smoothstep(0.65, 1.0, rough));
			float retention = clamp(0.92 - 0.24 * grain - 0.24 * substrate.y
					+ 0.18 * (1.0 - substrate.x) + 0.25 * (1.0 - occlusion), 0.0, 1.0);
			float film = amount * retention;
			float target = finish.x + 0.12 * grain + 0.10 * substrate.y;
			liquid = max(liquid, film);
			color *= mix(vec3(1.0), tint.rgb, mix(amount, film, 0.65));
			rough = mix(rough, min(rough, target), film);
			return;
		}
		vec2 uv = flat_map ? ms_atlas : ms_uv * st.xy + st.zw;
		vec3 point = (ms_point * st.xyx + st.zwz) * vec3(1.0,-1.0,1.0);
		bool atlas = flat_map || finish.z > 0.5;
		vec4 sampled_layer = ms_sample(pigment, point, weights, uv, atlas);
		if (!flat_map) { amount *= sampled_layer.a * tint.a; }
		vec3 albedo_sample = sampled_layer.rgb;
		vec4 packed_sample = ms_sample(pbr, point, weights, uv, atlas);
		color = mix(color, albedo_sample * tint.rgb, amount);
		rough = mix(rough, (flat_map ? packed_sample.g : ms_channel(packed_sample, channels.x)) * finish.x, amount);
		float metallic_value = finish.y;
		if (channels.y >= 0.0 && !flat_map) { metallic_value *= ms_channel(ms_sample(metal_tex, point, weights, uv, atlas), channels.y); }
		metal = mix(metal, flat_map ? packed_sample.b : metallic_value, amount);
		if (flat_map) { occlusion = packed_sample.r; }
		else if (channels.z >= 0.0) { occlusion = mix(occlusion, ms_channel(ms_sample(ao_tex, point, weights, uv, atlas), channels.z), amount); }
		if (finish.w > 0.0) {
			vec2 xy = (ms_sample(relief, point, weights, uv, atlas).xy * 2.0 - 1.0) * finish.w;
			vec3 mapped = frame * vec3(xy, sqrt(max(0.00001, 1.0 - dot(xy,xy))));
			if (dot(mapped,mapped) > 0.0001) { n = normalize(mix(n, normalize(mapped), amount)); }
		}
	}
}

void ms_apply(inout vec4 weather_values, inout vec3 color, inout float rough, inout float metal,
		inout float occlusion, inout float stack_specular, inout vec3 n, inout vec3 glow, mat3 frame, vec3 relief) {
	vec3 axis = normalize(ms_axis);
	vec3 weights = pow(abs(axis), vec3(4.0));
	weights /= max(dot(weights, vec3(1.0)), 0.00001);
	vec4 mask = texture(ms_masks, ms_atlas);
	vec4 detail = texture(ms_runtime_detail, ms_atlas);
	mask[0] = ms_gate(mask[0], detail[0], axis, relief, ms_dir0, ms_range0, ms_rules0, ms_patina[0], ms_channels0.w);
	mask[1] = ms_gate(mask[1], detail[1], axis, relief, ms_dir1, ms_range1, ms_rules1, ms_patina[1], ms_channels1.w);
	mask[2] = ms_gate(mask[2], detail[2], axis, relief, ms_dir2, ms_range2, ms_rules2, ms_patina[2], ms_channels2.w);
	mask[3] = ms_gate(mask[3], detail[3], axis, relief, ms_dir3, ms_range3, ms_rules3, ms_patina[3], ms_channels3.w);
	vec4 mask2 = vec4(0.0);
	if (ms_second_bank) {
		mask2 = texture(ms_masks2, ms_atlas);
		vec4 detail2 = texture(ms_runtime_detail2, ms_atlas);
		mask2[0] = ms_gate(mask2[0], detail2[0], axis, relief, ms_dir4, ms_range4, ms_rules4, ms_patina2[0], ms_channels4.w);
		mask2[1] = ms_gate(mask2[1], detail2[1], axis, relief, ms_dir5, ms_range5, ms_rules5, ms_patina2[1], ms_channels5.w);
		mask2[2] = ms_gate(mask2[2], detail2[2], axis, relief, ms_dir6, ms_range6, ms_rules6, ms_patina2[2], ms_channels6.w);
		mask2[3] = ms_gate(mask2[3], detail2[3], axis, relief, ms_dir7, ms_range7, ms_rules7, ms_patina2[3], ms_channels7.w);
	}
	int pick = clamp(int(ms_config.y), 0, 7);
	int channel = pick % 4;
	float selected_mask = pick < 4 ? mask[channel] : mask2[channel];
	if (ms_config.x > 0.5) {
		vec3 debug_color = vec3(selected_mask);
		if (ms_config.x == 2.0) { debug_color = axis * 0.5 + 0.5; }
		if (ms_config.x == 3.0) { debug_color = vec3(texture(ms_curvature,ms_atlas).r); }
		if (ms_config.x == 4.0) { debug_color = mix(color * 0.45, vec3(0.05,0.65,0.9),selected_mask*0.85); }
		color = vec3(0.0);
		glow = debug_color;
		weather_values = vec4(0.0);
		return;
	}
	// Published stacks leave weather untouched. Preview can isolate live channels
	// or supply authoring levels independently of the sky and rain ripples.
	if (ms_preview.w > 1.5) { weather_values = vec4(clamp(ms_preview.xyz, vec3(0.0), vec3(1.0)), 0.0); }
	else if (ms_preview.w > 0.5) { weather_values.xyz *= clamp(ms_preview.xyz, vec3(0.0), vec3(1.0)); }
	vec4 activity = vec4(1.0, weather_values.xyz);
	vec4 amount = mask * ms_opacity;
	vec4 amount2 = mask2 * ms_opacity2;
	if (ms_config.z > 0.5) {
		float selected = pick < 4 ? amount[channel] : amount2[channel];
		amount = vec4(0.0);
		amount2 = vec4(0.0);
		if (pick < 4) { amount[channel] = selected; } else { amount2[channel] = selected; }
	}
	// Sample once before any layer can recolor the leaf. Matches mesh_layer_baker.
	vec2 substrate = vec2(smoothstep(0.035, 0.36, dot(color, vec3(0.2126, 0.7152, 0.0722))),
			smoothstep(0.001, 0.075, 1.0 - dot(axis, relief)));
	float liquid = 0.0;
	bool flat_map = ms_config.w > 0.5;
	if (flat_map) { amount = vec4(1.0,0.0,0.0,0.0); }
	// Resolve the substrate first, then deposits in their authored order.
	// Keep original indices for debug views, masks, painting and solo.
	for (int phase = 0; phase < 2; phase++) {
		if (amount[0] > 0.0 && (ms_events[0] > 0.0) == (phase == 1)) {
			ms_layer(ms_color0, ms_bump0, ms_pbr0, ms_ao0, ms_metal0, ms_channels0, ms_tint0, ms_finish0, ms_uvst0, weights, substrate,
				amount[0] * activity[int(ms_events[0])], ms_events[0] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
		}
		if (amount[1] > 0.0 && (ms_events[1] > 0.0) == (phase == 1)) {
			ms_layer(ms_color1, ms_bump1, ms_pbr1, ms_ao1, ms_metal1, ms_channels1, ms_tint1, ms_finish1, ms_uvst1, weights, substrate,
				amount[1] * activity[int(ms_events[1])], ms_events[1] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
		}
		if (amount[2] > 0.0 && (ms_events[2] > 0.0) == (phase == 1)) {
			ms_layer(ms_color2, ms_bump2, ms_pbr2, ms_ao2, ms_metal2, ms_channels2, ms_tint2, ms_finish2, ms_uvst2, weights, substrate,
				amount[2] * activity[int(ms_events[2])], ms_events[2] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
		}
		if (amount[3] > 0.0 && (ms_events[3] > 0.0) == (phase == 1)) {
			ms_layer(ms_color3, ms_bump3, ms_pbr3, ms_ao3, ms_metal3, ms_channels3, ms_tint3, ms_finish3, ms_uvst3, weights, substrate,
				amount[3] * activity[int(ms_events[3])], ms_events[3] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
		}
		if (ms_second_bank) {
			if (amount2[0] > 0.0 && (ms_events2[0] > 0.0) == (phase == 1)) {
				ms_layer(ms_color4, ms_bump4, ms_pbr4, ms_ao4, ms_metal4, ms_channels4, ms_tint4, ms_finish4, ms_uvst4, weights, substrate,
					amount2[0] * activity[int(ms_events2[0])], ms_events2[0] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
			}
			if (amount2[1] > 0.0 && (ms_events2[1] > 0.0) == (phase == 1)) {
				ms_layer(ms_color5, ms_bump5, ms_pbr5, ms_ao5, ms_metal5, ms_channels5, ms_tint5, ms_finish5, ms_uvst5, weights, substrate,
					amount2[1] * activity[int(ms_events2[1])], ms_events2[1] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
			}
			if (amount2[2] > 0.0 && (ms_events2[2] > 0.0) == (phase == 1)) {
				ms_layer(ms_color6, ms_bump6, ms_pbr6, ms_ao6, ms_metal6, ms_channels6, ms_tint6, ms_finish6, ms_uvst6, weights, substrate,
					amount2[2] * activity[int(ms_events2[2])], ms_events2[2] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
			}
			if (amount2[3] > 0.0 && (ms_events2[3] > 0.0) == (phase == 1)) {
				ms_layer(ms_color7, ms_bump7, ms_pbr7, ms_ao7, ms_metal7, ms_channels7, ms_tint7, ms_finish7, ms_uvst7, weights, substrate,
					amount2[3] * activity[int(ms_events2[3])], ms_events2[3] == 1.0, liquid, flat_map, color, rough, metal, occlusion, n, frame);
			}
		}
	}
	// An authored weather layer owns that channel, avoiding a second default coat.
	weather_values.yz *= vec2(1.0) - ms_replaced.yz;
#if defined(DYNAMIC_SKY_PLANT_DEPOSITS) || defined(CRIMSON_FOLIAGE_LIGHTING_INCLUDED)
	// Dry foliage can suppress all specular. A wet film has its own water
	// interface (F0 ~ 0.02), even when the underlying leaf is matte.
	stack_specular = mix(stack_specular, max(stack_specular, 0.355), liquid);
#endif
	if (ms_leaf_film) {
		stack_specular = max(stack_specular, liquid * 0.355);
	}
	weather_values.x = liquid;
}

#define DREAD_STACK_FRAGMENT(w) ms_apply(w, ALBEDO, ROUGHNESS, METALLIC, AO, SPECULAR, NORMAL, EMISSION, mat3(TANGENT, BINORMAL, NORMAL), normalize(transpose(mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX)) * NORMAL));
