shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;

uniform float speed_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float boost_pulse : hint_range(0.0, 1.0) = 0.0;
uniform vec2 blur_center = vec2(0.5, 0.48);
uniform float max_blur_radius : hint_range(0.0, 0.04) = 0.015;
uniform float vignette_strength : hint_range(0.0, 0.7) = 0.34;

void fragment() {
	vec2 radial_vec = SCREEN_UV - blur_center;
	float radial_dist = length(radial_vec);
	float edge_mask = smoothstep(0.24, 0.82, radial_dist);

	float blur_amount = (speed_intensity * 0.85 + boost_pulse * 0.35) * max_blur_radius * edge_mask;
	vec2 step_uv = radial_vec * blur_amount;

	vec3 accum = vec3(0.0);
	const int TAP_COUNT = 8;
	for (int k = 0; k < TAP_COUNT; k++) {
		float frac = float(k) / float(TAP_COUNT - 1);
		vec2 tap_uv = clamp(SCREEN_UV - step_uv * frac, vec2(0.001), vec2(0.999));
		accum += texture(screen_tex, tap_uv).rgb;
	}
	vec3 blurred_rgb = accum / float(TAP_COUNT);

	// Subtle peripheral chromatic fringe during active turbo boost surge.
	float fringe = 0.0020 * boost_pulse * edge_mask;
	if (fringe > 0.0001) {
		vec2 fringe_dir = radial_dist > 0.0001 ? (radial_vec / radial_dist) * fringe : vec2(0.0);
		float r_chan = texture(screen_tex, clamp(SCREEN_UV + fringe_dir, vec2(0.001), vec2(0.999))).r;
		float b_chan = texture(screen_tex, clamp(SCREEN_UV - fringe_dir, vec2(0.001), vec2(0.999))).b;
		blurred_rgb.r = mix(blurred_rgb.r, r_chan, 0.55);
		blurred_rgb.b = mix(blurred_rgb.b, b_chan, 0.55);
	}

	float vig = 1.0 - edge_mask * vignette_strength * clamp(0.45 * speed_intensity + 0.45 * boost_pulse, 0.0, 1.0);
	COLOR = vec4(blurred_rgb * vig, 1.0);
}
