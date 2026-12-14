shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Procedural Tokyo building facade supporting Night / Day / Sunset / Dawn.
// Window grid is world-space so any scaled instanced box gets consistent ~2.4m x 3.6m cells.

uniform float window_emission_scale : hint_range(0.0, 2.0) = 1.0;
uniform float daytime_factor : hint_range(0.0, 1.0) = 0.0;
uniform float fog_start : hint_range(0.0, 4000.0) = 520.0;
uniform float fog_end : hint_range(0.0, 6000.0) = 1650.0;
uniform vec3 horizon_glow = vec3(1.0, 0.52, 0.14);
uniform vec3 fog_albedo = vec3(0.008, 0.009, 0.013);

varying vec3 world_pos;
varying vec3 world_nrm;

float hash_cell(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 19.19);
	return fract(q.x * q.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 night_facade = vec3(0.022, 0.025, 0.036);
	vec3 day_facade = vec3(0.32, 0.34, 0.38);
	vec3 facade = mix(night_facade, day_facade, daytime_factor);

	float is_roof = smoothstep(0.65, 0.90, abs(world_nrm.y));
	float nrm_x = abs(world_nrm.x);
	float nrm_z = abs(world_nrm.z);
	float use_x = step(nrm_z, nrm_x);
	float h = mix(world_pos.z, world_pos.x, use_x);
	float v = world_pos.y;
	float pu = fract(h / 2.4);
	float pv = fract(v / 3.6);
	float inside_pane = step(0.18, pu) * step(pu, 0.82) * step(0.16, pv) * step(pv, 0.84) * (1.0 - is_roof);
	float col = floor(h / 2.4);
	float row = floor(v / 3.6);
	float win_rand = hash_cell(vec2(col * 53.0, row * 1.37));
	float lit_mask = step(0.36, win_rand) * inside_pane;

	vec3 glass_day = mix(vec3(0.14, 0.20, 0.28), vec3(0.24, 0.32, 0.42), fract(win_rand * 3.7));
	ALBEDO = mix(facade, glass_day, inside_pane * daytime_factor * 0.75);
	ROUGHNESS = mix(0.82, 0.22, inside_pane * daytime_factor);
	METALLIC = mix(0.04, 0.28, inside_pane * daytime_factor);
	SPECULAR = mix(0.35, 0.70, inside_pane);

	vec3 warm_win = vec3(1.0, 0.72, 0.30);
	vec3 cool_win = vec3(0.80, 0.88, 1.0);
	vec3 win_rgb = mix(cool_win, warm_win, fract(win_rand * 7.13));
	float intensity = mix(0.55, 1.65, fract(win_rand * 13.7));
	EMISSION = win_rgb * lit_mask * intensity * window_emission_scale;

	float dist = length(world_pos);
	float fog = smoothstep(fog_start, fog_end, dist);
	ALBEDO = mix(ALBEDO, fog_albedo, fog);
	EMISSION = mix(EMISSION, horizon_glow * 0.12 * window_emission_scale, fog);
}
