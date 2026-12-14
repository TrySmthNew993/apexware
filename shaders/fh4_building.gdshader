shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// World-space German Fachwerk (half-timbered) & Alpine Stone village architecture shader.
// Uses exact normal-tangent horizontal projection so axis-aligned and rotated buildings
// both have crisp masonry, dark oak timber beams, warm stucco plaster, and cottage windows.

uniform sampler2D stone_albedo_tex : hint_default_white, repeat_enable;
uniform sampler2D stone_normal_tex : hint_normal, repeat_enable;
uniform float window_emission_scale : hint_range(0.0, 2.0) = 1.0;
uniform float daytime_factor : hint_range(0.0, 1.0) = 0.0;
uniform vec3 fog_albedo = vec3(0.012, 0.018, 0.030);

varying vec3 world_pos;
varying vec3 world_nrm;
varying float height_above_base;
varying float house_seed;

float hash_cell(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 19.19);
	return fract(q.x * q.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float col_y_scale = max(length(MODEL_MATRIX[1].xyz), 0.1);
	height_above_base = (VERTEX.y + 0.5) * col_y_scale;
	vec3 inst_center = MODEL_MATRIX[3].xyz;
	house_seed = hash_cell(floor(inst_center.xz * 0.25) + vec2(3.7, 11.3));
}

void fragment() {
	float is_roof = smoothstep(0.65, 0.88, abs(world_nrm.y));

	// Exact horizontal tangent projection perpendicular to wall normal (works at ANY yaw angle).
	vec2 horiz_n = world_nrm.xz;
	float hn_len = max(length(horiz_n), 0.0001);
	vec2 horiz_dir = vec2(-horiz_n.y, horiz_n.x) / hn_len;
	float h = dot(world_pos.xz, horiz_dir);
	float v = height_above_base;

	// Stone masonry / stucco grain normal & albedo variation
	vec2 stone_uv = vec2(h * 0.24, v * 0.28);
	float stone_val = texture(stone_albedo_tex, stone_uv).r;
	vec3 stone_nrm = texture(stone_normal_tex, stone_uv).xyz * 2.0 - 1.0;

	// Warm linear-calibrated German village stucco palette (resists blue sky cast on shadow faces!)
	vec3 pal_a = vec3(0.66, 0.57, 0.42); // Warm Bavarian cream-ivory
	vec3 pal_b = vec3(0.64, 0.46, 0.24); // Schwarzwald golden ochre
	vec3 pal_c = vec3(0.58, 0.34, 0.24); // Warm terracotta rose stucco
	vec3 pal_d = vec3(0.56, 0.49, 0.36); // Alpine honey sandstone
	vec3 plaster_col = mix(mix(pal_a, pal_b, smoothstep(0.0, 0.35, house_seed)),
	                       mix(pal_c, pal_d, smoothstep(0.55, 0.95, house_seed)),
	                       step(0.45, house_seed));
	plaster_col *= (0.86 + 0.24 * stone_val);

	// Ground-floor Alpine stone plinth (lower 2.3m)
	float plinth_mask = (1.0 - smoothstep(2.10, 2.38, v)) * (1.0 - is_roof);
	vec3 plinth_stone = vec3(0.28, 0.25, 0.21) * (0.74 + 0.44 * stone_val);

	// Authentic Fachwerk dark oak timber framing on upper stories (sills, posts, diagonal corner braces)
	float story_h = 3.1;
	float bay_w = 3.2;
	float bay_u = fract(h / bay_w);
	float story_v = fract(v / story_h);
	float upper_mask = smoothstep(2.20, 2.36, v) * (1.0 - is_roof);

	float h_beam = max(smoothstep(0.082, 0.042, story_v), smoothstep(0.918, 0.958, story_v));
	float mid_rail = smoothstep(0.036, 0.015, abs(story_v - 0.28));
	float v_post = max(smoothstep(0.068, 0.032, bay_u), smoothstep(0.932, 0.968, bay_u));
	// Diagonal Fachwerk corner braces
	float bay_idx = floor(h / bay_w);
	float diag_a = smoothstep(0.052, 0.020, abs((bay_u - 0.14) - (story_v - 0.28) * 0.44)) * step(0.28, story_v) * step(story_v, 0.74) * step(bay_u, 0.36);
	float diag_b = smoothstep(0.052, 0.020, abs(((1.0 - bay_u) - 0.14) - (story_v - 0.28) * 0.44)) * step(0.28, story_v) * step(story_v, 0.74) * step(0.64, bay_u);
	float brace_mask = max(diag_a, diag_b) * step(0.35, mod(bay_idx + floor(house_seed * 7.0), 2.0));
	float timber_mask = clamp(max(max(h_beam, v_post), max(mid_rail * 0.85, brace_mask * 0.92)) * upper_mask, 0.0, 1.0);
	vec3 oak_col = vec3(0.095, 0.058, 0.034) * (0.84 + 0.32 * stone_val);

	vec3 wall_col = mix(plaster_col, plinth_stone, plinth_mask);
	wall_col = mix(wall_col, oak_col, timber_mask);

	// Crisp cottage-proportioned windows with wooden shutters (leaving generous warm stucco visible!)
	float win_u0 = 0.35;
	float win_u1 = 0.65;
	float win_v0 = 0.35;
	float win_v1 = 0.76;
	float inside_pane = step(win_u0, bay_u) * step(bay_u, win_u1) * step(win_v0, story_v) * step(story_v, win_v1) * (1.0 - is_roof) * step(0.90, v);

	// White painted window frames & cross mullions
	float frame_e = max(
		max(smoothstep(0.032, 0.012, abs(bay_u - win_u0)), smoothstep(0.032, 0.012, abs(bay_u - win_u1))),
		max(smoothstep(0.032, 0.012, abs(story_v - win_v0)), smoothstep(0.032, 0.012, abs(story_v - win_v1)))
	) * inside_pane;
	float mullion_v = smoothstep(0.024, 0.010, abs(bay_u - 0.50));
	float mullion_h = smoothstep(0.024, 0.010, abs(story_v - 0.56));
	float mullion = clamp(max(frame_e, max(mullion_v, mullion_h)) * inside_pane, 0.0, 1.0);
	float glass_mask = inside_pane * (1.0 - mullion);

	// Traditional Bavarian green or barn-red wooden shutters flanking each cottage window
	float left_shutter = step(0.24, bay_u) * step(bay_u, win_u0) * step(win_v0, story_v) * step(story_v, win_v1);
	float right_shutter = step(win_u1, bay_u) * step(bay_u, 0.76) * step(win_v0, story_v) * step(story_v, win_v1);
	float shutter_mask = clamp(left_shutter + right_shutter, 0.0, 1.0) * (1.0 - is_roof) * step(0.90, v);
	vec3 shutter_col = mix(vec3(0.06, 0.16, 0.08), vec3(0.32, 0.08, 0.06), step(0.48, house_seed));

	// Per-window warm interior glow at night/dusk/dawn
	float win_rand = hash_cell(vec2(bay_idx * 19.3 + house_seed * 41.0, floor(v / story_h) * 7.13));
	float lit_mask = step(0.34, win_rand) * glass_mask;

	vec3 roof_cap = vec3(0.14, 0.13, 0.14) * (0.85 + 0.25 * stone_val);
	vec3 base_col = mix(wall_col, roof_cap, is_roof);
	base_col = mix(base_col, shutter_col, shutter_mask * 0.94);
	base_col = mix(base_col, vec3(0.86, 0.84, 0.78), mullion * 0.90);
	// Physically-based albedo (never crush albedo to black at night — let moonlight, lamps & headlights illuminate walls!)
	base_col *= mix(0.76, 1.0, daytime_factor);

	vec3 glass_day = vec3(0.06, 0.09, 0.13) * mix(0.28, 1.0, daytime_factor);
	ALBEDO = mix(base_col, glass_day, glass_mask * 0.92);
	ROUGHNESS = mix(mix(0.92, 0.76, timber_mask), 0.14, glass_mask);
	METALLIC = mix(0.0, 0.18, glass_mask);
	SPECULAR = mix(0.14, 0.78, glass_mask);

	float nrm_weight = mix(0.62, 0.24, upper_mask * (1.0 - plinth_mask));
	NORMAL_MAP = normalize(vec3(stone_nrm.x * nrm_weight, stone_nrm.y * nrm_weight, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = mix(0.55, 0.06, glass_mask);

	vec3 warm_cottage = vec3(1.0, 0.78, 0.38);
	vec3 soft_amber = vec3(1.0, 0.58, 0.20);
	vec3 win_col = mix(soft_amber, warm_cottage, fract(win_rand * 5.3));
	EMISSION = win_col * lit_mask * mix(0.90, 1.85, fract(win_rand * 11.1)) * window_emission_scale;

	// Gentle camera-relative atmospheric perspective
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	float fog = smoothstep(820.0, 2400.0, dist) * 0.50;
	ALBEDO = mix(ALBEDO, fog_albedo, fog);
	EMISSION *= (1.0 - fog);
}
