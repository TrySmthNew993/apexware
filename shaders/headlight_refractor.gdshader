shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec4 lens_tint : source_color = vec4(0.86, 0.88, 0.90, 1.0);
uniform vec4 housing_chrome_color : source_color = vec4(0.06, 0.065, 0.078, 1.0);
uniform vec4 bulb_emission_color : source_color = vec4(1.0, 0.941, 0.761, 1.0);
uniform float emission_energy : hint_range(0.0, 16.0) = 5.6;

uniform float flute_rib_count : hint_range(6.0, 80.0) = 40.0;
uniform float horizontal_cell_count : hint_range(1.0, 16.0) = 4.0;
uniform float flute_normal_strength : hint_range(0.0, 2.0) = 0.94;
uniform float parallax_depth : hint_range(0.0, 0.35) = 0.13;
uniform float refraction_scatter : hint_range(0.0, 0.25) = 0.08;
uniform float fresnel_power : hint_range(1.0, 8.0) = 3.4;

varying vec3 local_vtx;

void vertex() {
	local_vtx = VERTEX;
}

void fragment() {
	vec2 base_uv = (abs(UV.x) + abs(UV.y) > 0.0001)
		? UV
		: ((abs(UV2.x) + abs(UV2.y) > 0.0001) ? UV2 : (local_vtx.xy * 3.5 + 0.5));

	// Fluted vertical glass ribs + horizontal molded JDM brick dividers.
	float rib_phase = base_uv.x * flute_rib_count * TAU;
	float cell_phase = base_uv.y * horizontal_cell_count * TAU;

	float rib_slope = cos(rib_phase) * flute_normal_strength;
	float cell_slope = sin(cell_phase) * (flute_normal_strength * 0.32);

	vec3 fluted_ts_normal = normalize(vec3(-rib_slope, -cell_slope, 1.0));
	float rib_profile = 0.5 + 0.5 * sin(rib_phase);
	float cell_divider = smoothstep(0.86, 0.98, abs(cos(cell_phase * 0.5)));

	// Tangent-space view projection for recessed S13 parabolic reflector depth parallax.
	vec3 view_dir = normalize(VIEW);
	vec3 norm_vec = normalize(NORMAL);
	vec3 fallback_up = abs(norm_vec.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	vec3 tan_vec = (dot(TANGENT, TANGENT) > 0.001) ? normalize(TANGENT) : normalize(cross(fallback_up, norm_vec));
	vec3 bin_vec = (dot(BINORMAL, BINORMAL) > 0.001) ? normalize(BINORMAL) : normalize(cross(norm_vec, tan_vec));

	vec3 view_ts = vec3(
		dot(view_dir, tan_vec),
		dot(view_dir, bin_vec),
		max(abs(dot(view_dir, norm_vec)), 0.18)
	);

	vec2 prism_deflection = vec2(rib_slope * refraction_scatter, cell_slope * refraction_scatter * 0.45);
	vec2 parallax_uv = base_uv - (view_ts.xy / view_ts.z) * parallax_depth + prism_deflection;

	// Dual recessed parabolic reflector bowls (low-beam / high-beam brick layout).
	vec2 bowl_a_delta = (parallax_uv - vec2(0.32, 0.50)) * vec2(1.45, 1.0);
	vec2 bowl_b_delta = (parallax_uv - vec2(0.70, 0.50)) * vec2(1.45, 1.0);
	float bowl_a_dist = length(bowl_a_delta);
	float bowl_b_dist = length(bowl_b_delta);
	float bowl_dist = min(bowl_a_dist, bowl_b_dist);

	float filament_core = smoothstep(0.18, 0.02, bowl_dist);
	float parabolic_dish = smoothstep(0.46, 0.10, bowl_dist);
	float reflector_rings = 0.72 + 0.28 * cos(bowl_dist * 46.0);

	// Fresnel edge reflection across the outer glass housing.
	float ndotv = clamp(abs(dot(norm_vec, view_dir)), 0.0, 1.0);
	float glass_fresnel = pow(1.0 - ndotv, fresnel_power);

	// When headlights are off, smoky chrome bowls & fluted glass remain physically readable.
	vec3 internal_housing = mix(housing_chrome_color.rgb * 0.35, housing_chrome_color.rgb * 1.45 * reflector_rings, parabolic_dish);
	internal_housing = mix(internal_housing, lens_tint.rgb * 0.55, glass_fresnel * 0.72);
	internal_housing *= (1.0 - cell_divider * 0.42);

	// Caustic rib modulation so illumination flares sharply through vertical glass flutes.
	float caustic_band = 0.48 + 0.52 * rib_profile;
	float internal_glow = (filament_core * 1.95 + parabolic_dish * 0.78 + 0.09) * caustic_band;
	internal_glow *= (1.0 - cell_divider * 0.62);

	ALBEDO = internal_housing;
	METALLIC = mix(0.35, 0.85, parabolic_dish * (1.0 - glass_fresnel));
	ROUGHNESS = mix(0.14, 0.04, glass_fresnel);
	SPECULAR = 0.92;

	NORMAL_MAP = fluted_ts_normal * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;

	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.04;

	EMISSION = bulb_emission_color.rgb * internal_glow * emission_energy;
}
