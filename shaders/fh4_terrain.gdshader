shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Schwarzwald (Black Forest) & Alpine Valley multi-biome PBR terrain shader.
// Vibrant emerald alpine meadows, mossy pine-needle forest floors, granite cliff crags,
// and linear-safe camera-relative atmospheric perspective (zero washed-out white peaks).

uniform sampler2D grass_albedo_tex : hint_default_white, repeat_enable;
uniform sampler2D grass_normal_tex : hint_normal, repeat_enable;
uniform sampler2D rock_albedo_tex : hint_default_white, repeat_enable;
uniform sampler2D rock_normal_tex : hint_normal, repeat_enable;

uniform float daytime_factor : hint_range(0.0, 1.0) = 0.0;
uniform vec3 fog_albedo = vec3(0.012, 0.018, 0.030);
uniform float fog_start : hint_range(0.0, 4000.0) = 850.0;
uniform float fog_end : hint_range(0.0, 6000.0) = 2500.0;

varying vec3 world_pos;
varying vec3 world_nrm;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Multi-scale anti-tiling world-space UVs
	vec2 macro_uv = world_pos.xz * 0.0075;
	vec2 mid_uv = world_pos.xz * 0.038;
	vec2 detail_uv = world_pos.xz * 0.19;
	vec2 micro_uv = world_pos.xz * 0.55;

	float g_macro = texture(grass_albedo_tex, macro_uv).r;
	float g_mid = texture(grass_albedo_tex, mid_uv).r;
	float g_fine = texture(grass_albedo_tex, detail_uv).r;
	float g_micro = texture(grass_albedo_tex, micro_uv).r;
	vec3 g_nrm = texture(grass_normal_tex, detail_uv).xyz * 2.0 - 1.0;

	vec2 rock_uv_a = world_pos.xz * 0.030 + vec2(world_pos.y * 0.042, -world_pos.y * 0.034);
	vec2 rock_uv_b = world_pos.xz * 0.090 + vec2(world_pos.y * 0.075, world_pos.y * 0.055);
	float r_tex = texture(rock_albedo_tex, rock_uv_a).r;
	vec3 r_nrm = texture(rock_normal_tex, rock_uv_b).xyz * 2.0 - 1.0;

	// 1. Rich, vibrant Bavarian/Schwarzwald emerald meadow grass with organic wildflower/clover variation
	vec3 deep_meadow = vec3(0.032, 0.102, 0.018) * (0.70 + 0.48 * g_mid) * (0.82 + 0.34 * g_fine);
	vec3 sunlit_clover = vec3(0.078, 0.156, 0.028) * (0.76 + 0.40 * g_fine) * (0.88 + 0.24 * g_micro);
	vec3 dry_sedge = vec3(0.092, 0.105, 0.034) * (0.78 + 0.36 * g_fine);
	vec3 valley_grass = mix(deep_meadow, sunlit_clover, smoothstep(0.28, 0.72, g_macro) * 0.78);
	valley_grass = mix(valley_grass, dry_sedge, smoothstep(0.62, 0.88, g_mid * g_macro * 1.45) * 0.42);

	// 2. Deep Schwarzwald mossy pine-needle forest floor on foothills & western forest
	vec3 forest_moss = vec3(0.022, 0.068, 0.015) * (0.72 + 0.44 * g_mid);
	vec3 pine_needles = vec3(0.064, 0.044, 0.020) * (0.74 + 0.42 * g_fine);
	vec3 forest_floor = mix(forest_moss, pine_needles, smoothstep(0.44, 0.78, g_mid) * 0.62);
	float forest_elev = smoothstep(-16.5, 8.0, world_pos.y);
	float west_woods = smoothstep(-200.0, -490.0, world_pos.x) * 0.60;
	float forest_mask = clamp(max(forest_elev, west_woods) * (0.68 + 0.32 * g_macro), 0.0, 1.0);
	vec3 ground_col = mix(valley_grass, forest_floor, forest_mask * 0.85);

	// 3. Dark Alpine granite cliff rock on steep slopes & high crag summits
	float slope_rock = 1.0 - smoothstep(0.66, 0.88, clamp(world_nrm.y, 0.0, 1.0));
	float peak_rock = smoothstep(56.0, 90.0, world_pos.y) * 0.72;
	float rock_mask = clamp(max(slope_rock, peak_rock), 0.0, 1.0);
	vec3 rock_col = vec3(0.115, 0.115, 0.112) * (0.64 + 0.60 * r_tex);
	vec3 rock_crevice = vec3(0.048, 0.048, 0.052);
	rock_col = mix(rock_crevice, rock_col, smoothstep(0.18, 0.68, r_tex));

	// 4. Pebble alpine lakeshore gravel around Titisee basin (Y < -17.3)
	float shore_mask = smoothstep(-17.3, -18.5, world_pos.y);
	vec3 shore_col = vec3(0.135, 0.118, 0.088) * (0.80 + 0.36 * g_fine);

	vec3 base_col = mix(ground_col, rock_col, rock_mask);
	base_col = mix(base_col, shore_col, shore_mask * 0.85);

	// Physically-based albedo (never crush to black at night so moonlight & village lamps illuminate hills/meadows!)
	base_col *= mix(0.72, 1.0, daytime_factor);

	vec3 blended_n = mix(g_nrm, r_nrm, rock_mask);
	vec3 ts_norm = normalize(vec3(blended_n.x * 0.82, blended_n.y * 0.82, 1.0));

	// Gentle camera-relative Alpine atmospheric perspective
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	float fog = smoothstep(fog_start, fog_end, dist) * 0.50;

	ALBEDO = mix(base_col, fog_albedo, fog);
	METALLIC = 0.0;
	ROUGHNESS = mix(0.92, 0.82, rock_mask);
	SPECULAR = mix(0.14, 0.30, rock_mask);
	NORMAL_MAP = ts_norm * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.72;
}
