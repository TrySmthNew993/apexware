shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec4 base_albedo : source_color = vec4(0.165, 0.060, 0.285, 1.0);
uniform vec4 pearl_shift_color : source_color = vec4(0.420, 0.095, 0.360, 1.0);
uniform float pearl_fresnel_power : hint_range(1.0, 8.0) = 2.8;

uniform float metallic_value : hint_range(0.0, 1.0) = 0.62;
uniform float base_roughness : hint_range(0.02, 0.8) = 0.20;
uniform float specular_level : hint_range(0.0, 1.0) = 0.60;

uniform float clearcoat_level : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_roughness_value : hint_range(0.0, 0.4) = 0.04;

uniform float flake_scale : hint_range(100.0, 3000.0) = 1500.0;
uniform float flake_normal_strength : hint_range(0.0, 0.3) = 0.015;
uniform float flake_sparkle_boost : hint_range(0.0, 0.4) = 0.03;

varying vec3 obj_pos;

vec3 hash33(vec3 p3) {
	vec3 q = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yxz + 33.33);
	return fract((q.xxy + q.yxx) * q.zyx);
}

void vertex() {
	obj_pos = VERTEX;
}

void fragment() {
	float ndotv = clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	float fresnel_grazing = pow(1.0 - ndotv, pearl_fresnel_power);

	// Object-space metallic flake lattice + subtle automotive clearcoat orange-peel micro-wave.
	vec3 flake_cell = floor(obj_pos * flake_scale);
	vec3 flake_rand = hash33(flake_cell);
	float flake_density = smoothstep(0.42, 0.98, flake_rand.z);
	float peel_x = sin(obj_pos.x * 185.0 + obj_pos.z * 95.0);
	float peel_y = cos(obj_pos.z * 175.0 - obj_pos.y * 110.0);

	vec3 paint_rgb = mix(base_albedo.rgb, pearl_shift_color.rgb, fresnel_grazing * 0.82);
	paint_rgb += flake_density * flake_sparkle_boost * (0.45 + 0.55 * pearl_shift_color.rgb);

	vec2 flake_tilt = (flake_rand.xy - 0.5) * 2.0 * flake_normal_strength * flake_density;
	flake_tilt += vec2(peel_x, peel_y) * 0.004;
	vec3 ts_normal = normalize(vec3(flake_tilt.x, flake_tilt.y, 1.0));

	ALBEDO = paint_rgb;
	METALLIC = clamp(metallic_value + flake_density * 0.05, 0.0, 0.72);
	ROUGHNESS = clamp(base_roughness - flake_density * 0.02, 0.12, 0.92);
	SPECULAR = specular_level;

	NORMAL_MAP = ts_normal * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.12;

	// Smooth glossy showroom clearcoat (NFS Underground / Most Wanted hero-car look).
	CLEARCOAT = clearcoat_level;
	CLEARCOAT_ROUGHNESS = clearcoat_roughness_value;
}
