shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 asphalt_base_color : source_color = vec4(0.145, 0.145, 0.150, 1.0);
uniform vec4 track_wear_tint : source_color = vec4(0.105, 0.105, 0.112, 1.0);
uniform vec4 lane_paint_color : source_color = vec4(0.94, 0.93, 0.89, 1.0);
uniform vec4 shoulder_paint_color : source_color = vec4(0.92, 0.68, 0.16, 1.0);

uniform float base_roughness : hint_range(0.75, 0.96) = 0.87;
uniform float tire_track_roughness : hint_range(0.72, 0.92) = 0.80;
uniform float micro_grain_strength : hint_range(0.0, 2.5) = 0.45;

uniform float aggregate_scale : hint_range(4.0, 120.0) = 18.0;
uniform float seam_interval_meters : hint_range(5.0, 60.0) = 20.0;
uniform float road_width_meters : hint_range(6.0, 120.0) = 16.0;
uniform float lane_count : hint_range(1.0, 4.0) = 2.0;
uniform bool show_lane_markings = true;
uniform bool uk_road_style = true;
uniform bool two_way_road = false;
uniform bool use_detail_textures = false;
uniform sampler2D aggregate_normal_tex : hint_normal, repeat_enable;
uniform sampler2D aggregate_detail_tex : hint_default_white, repeat_enable;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(127.34, 453.21));
	q += dot(q, q + 45.32);
	return fract(q.x * q.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	// Quintic C2-continuous interpolation eliminates grid creases in normal-mapped highlights.
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));

	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float rotated_fbm(vec2 p) {
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	float accum = 0.0;
	float amp = 0.5;
	for (int k = 0; k < 4; k++) {
		accum += amp * value_noise(p);
		p = rot * p * 2.13;
		amp *= 0.5;
	}
	return accum;
}

float dry_asphalt_grain(vec2 metric_uv, float fine_weight) {
	mat2 r0 = mat2(vec2(0.92, 0.39), vec2(-0.39, 0.92));
	mat2 r1 = mat2(vec2(0.54, -0.84), vec2(0.84, 0.54));
	mat2 r2 = mat2(vec2(0.28, 0.96), vec2(-0.96, 0.28));
	mat2 r3 = mat2(vec2(0.76, -0.65), vec2(0.65, 0.76));
	float g_coarse = value_noise(r0 * metric_uv * aggregate_scale);
	float g_med = value_noise(r1 * metric_uv * (aggregate_scale * 2.27));
	float g_fine = value_noise(r2 * metric_uv * (aggregate_scale * 5.43));
	float g_ultra = value_noise(r3 * metric_uv * (aggregate_scale * 13.7));
	float base_mix = g_coarse * 0.52 + g_med * 0.48;
	float hi_mix = g_coarse * 0.32 + g_med * 0.28 + g_fine * 0.24 + g_ultra * 0.16;
	return mix(base_mix, hi_mix, fine_weight);
}

float tar_crack_field(vec2 metric_uv) {
	vec2 warp = vec2(
		rotated_fbm(metric_uv * vec2(0.26, 0.14) + vec2(3.1, 7.4)),
		rotated_fbm(metric_uv * vec2(0.26, 0.14) + vec2(11.7, 2.3))
	);
	float r_a = abs(rotated_fbm(metric_uv * vec2(0.42, 0.16) + warp * 1.15) - 0.5);
	float r_b = abs(rotated_fbm(metric_uv * vec2(0.82, 0.34) - warp * 0.95 + vec2(7.4, 1.9)) - 0.5);
	float field = min(r_a, r_b * 1.28);
	float crack = smoothstep(0.020, 0.004, field);
	float cluster = smoothstep(0.38, 0.62, rotated_fbm(metric_uv * vec2(0.065, 0.032) + vec2(5.2, 9.1)));
	return crack * cluster;
}

float lane_rut_mask(float x_meters, float center_m) {
	float left_tire = exp(-pow((x_meters - (center_m - 0.82)) / 0.50, 2.0));
	float right_tire = exp(-pow((x_meters - (center_m + 0.82)) / 0.50, 2.0));
	return clamp(left_tire + right_tire, 0.0, 1.0);
}

float sd_seg(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 0.00001), 0.0, 1.0);
	return length(pa - ba * h);
}

float stroke_fill(float d, float width) {
	return smoothstep(width + 0.035, width - 0.025, d);
}

float kanji_soku(vec2 g) {
	float d = 10.0;
	// Shinnyo radical (left/bottom)
	d = min(d, sd_seg(g, vec2(-0.72, 0.72), vec2(-0.56, 0.56)));
	d = min(d, sd_seg(g, vec2(-0.82, 0.25), vec2(-0.55, 0.25)));
	d = min(d, sd_seg(g, vec2(-0.55, 0.25), vec2(-0.68, -0.05)));
	d = min(d, sd_seg(g, vec2(-0.68, -0.05), vec2(-0.54, -0.30)));
	d = min(d, sd_seg(g, vec2(-0.54, -0.30), vec2(-0.82, -0.62)));
	d = min(d, sd_seg(g, vec2(-0.85, -0.64), vec2(-0.42, -0.78)));
	d = min(d, sd_seg(g, vec2(-0.42, -0.78), vec2(0.85, -0.82)));
	// Right component
	d = min(d, sd_seg(g, vec2(-0.28, 0.62), vec2(0.76, 0.62)));
	d = min(d, sd_seg(g, vec2(-0.22, 0.34), vec2(0.70, 0.34)));
	d = min(d, sd_seg(g, vec2(-0.22, -0.02), vec2(0.70, -0.02)));
	d = min(d, sd_seg(g, vec2(-0.22, 0.34), vec2(-0.22, -0.02)));
	d = min(d, sd_seg(g, vec2(0.70, 0.34), vec2(0.70, -0.02)));
	d = min(d, sd_seg(g, vec2(0.24, 0.85), vec2(0.24, -0.58)));
	d = min(d, sd_seg(g, vec2(0.24, -0.02), vec2(-0.30, -0.52)));
	d = min(d, sd_seg(g, vec2(0.24, -0.02), vec2(0.80, -0.52)));
	return stroke_fill(d, 0.085);
}

float kanji_do(vec2 g) {
	float d = 10.0;
	d = min(d, sd_seg(g, vec2(0.05, 0.88), vec2(0.05, 0.68)));
	d = min(d, sd_seg(g, vec2(-0.68, 0.66), vec2(0.78, 0.66)));
	d = min(d, sd_seg(g, vec2(-0.66, 0.66), vec2(-0.78, -0.82)));
	d = min(d, sd_seg(g, vec2(-0.42, 0.30), vec2(0.74, 0.30)));
	d = min(d, sd_seg(g, vec2(-0.10, 0.48), vec2(-0.10, 0.02)));
	d = min(d, sd_seg(g, vec2(0.42, 0.48), vec2(0.42, 0.02)));
	d = min(d, sd_seg(g, vec2(-0.10, 0.04), vec2(0.42, 0.04)));
	d = min(d, sd_seg(g, vec2(-0.32, -0.22), vec2(0.58, -0.22)));
	d = min(d, sd_seg(g, vec2(0.58, -0.22), vec2(-0.48, -0.84)));
	d = min(d, sd_seg(g, vec2(-0.20, -0.26), vec2(0.78, -0.84)));
	return stroke_fill(d, 0.085);
}

float kanji_raku(vec2 g) {
	float d = 10.0;
	// Top grass radical
	d = min(d, sd_seg(g, vec2(-0.76, 0.68), vec2(0.76, 0.68)));
	d = min(d, sd_seg(g, vec2(-0.32, 0.88), vec2(-0.32, 0.48)));
	d = min(d, sd_seg(g, vec2(0.32, 0.88), vec2(0.32, 0.48)));
	// Water dots
	d = min(d, sd_seg(g, vec2(-0.74, 0.32), vec2(-0.56, 0.20)));
	d = min(d, sd_seg(g, vec2(-0.80, -0.06), vec2(-0.60, -0.18)));
	d = min(d, sd_seg(g, vec2(-0.76, -0.78), vec2(-0.56, -0.36)));
	// Right component
	d = min(d, sd_seg(g, vec2(0.02, 0.44), vec2(-0.32, -0.02)));
	d = min(d, sd_seg(g, vec2(0.00, 0.32), vec2(0.48, 0.32)));
	d = min(d, sd_seg(g, vec2(0.48, 0.32), vec2(-0.38, -0.32)));
	d = min(d, sd_seg(g, vec2(-0.08, 0.16), vec2(0.76, -0.34)));
	d = min(d, sd_seg(g, vec2(-0.24, -0.44), vec2(0.54, -0.44)));
	d = min(d, sd_seg(g, vec2(-0.24, -0.82), vec2(0.54, -0.82)));
	d = min(d, sd_seg(g, vec2(-0.24, -0.44), vec2(-0.24, -0.82)));
	d = min(d, sd_seg(g, vec2(0.54, -0.44), vec2(0.54, -0.82)));
	return stroke_fill(d, 0.085);
}

float kanji_tsui(vec2 g) {
	float d = 10.0;
	// Shinnyo radical
	d = min(d, sd_seg(g, vec2(-0.72, 0.72), vec2(-0.56, 0.56)));
	d = min(d, sd_seg(g, vec2(-0.82, 0.25), vec2(-0.55, 0.25)));
	d = min(d, sd_seg(g, vec2(-0.55, 0.25), vec2(-0.68, -0.05)));
	d = min(d, sd_seg(g, vec2(-0.68, -0.05), vec2(-0.54, -0.30)));
	d = min(d, sd_seg(g, vec2(-0.54, -0.30), vec2(-0.82, -0.62)));
	d = min(d, sd_seg(g, vec2(-0.85, -0.64), vec2(-0.42, -0.78)));
	d = min(d, sd_seg(g, vec2(-0.42, -0.78), vec2(0.85, -0.82)));
	// Right stacked boxes
	d = min(d, sd_seg(g, vec2(0.22, 0.86), vec2(0.04, 0.58)));
	d = min(d, sd_seg(g, vec2(-0.18, 0.58), vec2(-0.18, -0.56)));
	d = min(d, sd_seg(g, vec2(-0.18, 0.56), vec2(0.58, 0.56)));
	d = min(d, sd_seg(g, vec2(0.58, 0.56), vec2(0.58, 0.14)));
	d = min(d, sd_seg(g, vec2(-0.18, 0.14), vec2(0.58, 0.14)));
	d = min(d, sd_seg(g, vec2(-0.18, -0.10), vec2(0.66, -0.10)));
	d = min(d, sd_seg(g, vec2(0.66, -0.10), vec2(0.66, -0.54)));
	d = min(d, sd_seg(g, vec2(-0.18, -0.54), vec2(0.66, -0.54)));
	return stroke_fill(d, 0.085);
}

float kanji_etsu(vec2 g) {
	float d = 10.0;
	// Left/bottom run radical
	d = min(d, sd_seg(g, vec2(-0.74, 0.42), vec2(-0.12, 0.42)));
	d = min(d, sd_seg(g, vec2(-0.42, 0.78), vec2(-0.42, 0.04)));
	d = min(d, sd_seg(g, vec2(-0.82, 0.04), vec2(-0.02, 0.04)));
	d = min(d, sd_seg(g, vec2(-0.42, 0.04), vec2(-0.42, -0.58)));
	d = min(d, sd_seg(g, vec2(-0.42, -0.26), vec2(-0.08, -0.26)));
	d = min(d, sd_seg(g, vec2(-0.66, -0.18), vec2(-0.84, -0.78)));
	d = min(d, sd_seg(g, vec2(-0.68, -0.44), vec2(-0.20, -0.74)));
	d = min(d, sd_seg(g, vec2(-0.20, -0.74), vec2(0.84, -0.82)));
	// Right halberd
	d = min(d, sd_seg(g, vec2(-0.04, 0.34), vec2(0.76, 0.34)));
	d = min(d, sd_seg(g, vec2(-0.02, 0.34), vec2(-0.02, -0.46)));
	d = min(d, sd_seg(g, vec2(-0.02, -0.46), vec2(0.24, -0.24)));
	d = min(d, sd_seg(g, vec2(0.24, 0.84), vec2(0.76, -0.62)));
	d = min(d, sd_seg(g, vec2(0.76, -0.62), vec2(0.84, -0.34)));
	d = min(d, sd_seg(g, vec2(0.64, 0.08), vec2(0.24, -0.52)));
	d = min(d, sd_seg(g, vec2(0.56, 0.74), vec2(0.72, 0.56)));
	return stroke_fill(d, 0.085);
}

float paint_lane_kanji(vec2 local_p, int lane_idx) {
	// Bounding box check: 1.9m wide, +/-6.4m long vertical kanji stack every 96m.
	if (abs(local_p.x) > 1.05 || abs(local_p.y) > 6.4) {
		return 0.0;
	}
	float gx = local_p.x / 0.92;
	float mask = 0.0;
	if (lane_idx == 0) {
		// Left/slow lane: 速度落 (Slow Down)
		if (abs(local_p.y - 3.9) < 1.65) {
			mask = max(mask, kanji_soku(vec2(gx, (local_p.y - 3.9) / 1.55)));
		} else if (abs(local_p.y) < 1.65) {
			mask = max(mask, kanji_do(vec2(gx, local_p.y / 1.55)));
		} else if (abs(local_p.y + 3.9) < 1.65) {
			mask = max(mask, kanji_raku(vec2(gx, (local_p.y + 3.9) / 1.55)));
		}
	} else {
		// Right/fast lane: 追越 (Passing)
		if (abs(local_p.y - 2.1) < 1.65) {
			mask = max(mask, kanji_tsui(vec2(gx, (local_p.y - 2.1) / 1.55)));
		} else if (abs(local_p.y + 2.1) < 1.65) {
			mask = max(mask, kanji_etsu(vec2(gx, (local_p.y + 2.1) / 1.55)));
		}
	}
	return mask;
}

float paint_forward_arrow(vec2 local_p) {
	// local_p.x in meters across lane center, local_p.y in meters along lane (+Z forward).
	float shaft = smoothstep(0.16, 0.11, abs(local_p.x)) * step(-2.2, local_p.y) * step(local_p.y, 0.75);
	float head_t = clamp((1.95 - local_p.y) / 1.45, 0.0, 1.0);
	float head = smoothstep(head_t * 0.60 + 0.03, head_t * 0.60 - 0.02, abs(local_p.x)) * step(0.50, local_p.y) * step(local_p.y, 1.95);
	return clamp(max(shaft, head), 0.0, 1.0);
}

void fragment() {
	// UV.x spans [0..1] across road width; UV.y is continuous distance in meters.
	float x_meters = (UV.x - 0.5) * road_width_meters;
	float y_meters = UV.y;
	vec2 metric_uv = vec2(x_meters, y_meters);

	// Distance-attenuated high-frequency micro-aggregate grain (crisp up close, zero grazing-angle aliasing/fireflies).
	float uv_fw = length(fwidth(metric_uv));
	float fine_weight = clamp(1.0 - smoothstep(0.04, 0.30, uv_fw), 0.0, 1.0);
	float detail_nrm_atten = clamp(1.0 - smoothstep(0.03, 0.24, uv_fw), 0.0, 1.0);
	float grain = dry_asphalt_grain(metric_uv, fine_weight);
	if (use_detail_textures) {
		float tex_detail = texture(aggregate_detail_tex, metric_uv * 0.35).r;
		grain = mix(grain, grain * 0.65 + tex_detail * 0.35, 0.55);
	}
	float eps = 0.011;
	float grain_dx = (dry_asphalt_grain(metric_uv + vec2(eps, 0.0), fine_weight) - grain) * detail_nrm_atten;
	float grain_dy = (dry_asphalt_grain(metric_uv + vec2(0.0, eps), fine_weight) - grain) * detail_nrm_atten;

	// Broad dry tarmac tonal variation.
	float macro_patch = rotated_fbm(metric_uv * vec2(0.22, 0.07));

	// Procedural tar-filled cracks via domain-warped FBM fracture lines.
	float crack_mask = tar_crack_field(metric_uv);
	float c_eps = 0.025;
	float crack_dx = tar_crack_field(metric_uv + vec2(c_eps, 0.0)) - crack_mask;
	float crack_dy = tar_crack_field(metric_uv + vec2(0.0, c_eps)) - crack_mask;

	// Longitudinal tire-track wear bands aligned to the 2 active Shutoku lanes (centers +/-2.6m).
	float playable_width = min(road_width_meters - 2.2, lane_count * 5.2);
	float lane_width = playable_width / max(lane_count, 1.0);
	float rut_mask = 0.0;
	for (int i = 0; i < 4; i++) {
		if (float(i) < lane_count) {
			float lane_center = -playable_width * 0.5 + lane_width * (float(i) + 0.5);
			rut_mask = max(rut_mask, lane_rut_mask(x_meters, lane_center));
		}
	}

	// Transverse bridge expansion-joint seams every seam_interval_meters.
	float seam_dist = abs(fract(y_meters / seam_interval_meters + 0.5) - 0.5) * seam_interval_meters;
	float seam_groove = smoothstep(0.085, 0.015, seam_dist);
	float seam_slope_y = (fract(y_meters / seam_interval_meters) < 0.5 ? 1.0 : -1.0) * seam_groove * 0.75;

	// Coarse dry gritty tarmac albedo + tar cracks + expansion joints.
	vec3 road_rgb = mix(asphalt_base_color.rgb, track_wear_tint.rgb, rut_mask * 0.60);
	road_rgb *= 0.84 + 0.20 * grain + 0.10 * macro_patch;
	road_rgb = mix(road_rgb, vec3(0.028, 0.028, 0.032), crack_mask * 0.88);
	road_rgb = mix(road_rgb, vec3(0.030, 0.030, 0.034), seam_groove * 0.60);

	// Strictly dry, matte-coarse asphalt roughness (0.80 - 0.92).
	float rough = mix(base_roughness, tire_track_roughness, rut_mask * 0.85);
	rough += (grain - 0.5) * 0.045 + (macro_patch - 0.5) * 0.05;
	rough = mix(rough, 0.80, crack_mask * 0.65);
	rough = mix(rough, 0.84, seam_groove * 0.55);
	rough = clamp(rough, 0.80, 0.92);

	float paint_spec_boost = 0.0;
	if (show_lane_markings) {
		float shoulder_offset = playable_width * 0.5;
		float outer_left = smoothstep(0.135, 0.065, abs(x_meters + shoulder_offset));
		float outer_right = smoothstep(0.135, 0.065, abs(x_meters - shoulder_offset));
		float is_shoulder = max(outer_left, outer_right);

		// Crisp dashed white lane divider (6m dash, 9m gap), plus double solid center line on 4-lane two-way Autobahns.
		float dash_cycle = mod(y_meters, 15.0);
		float dash_mask = step(dash_cycle, 6.0);
		float divider_mask = 0.0;
		float solid_median_mask = 0.0;
		for (int j = 1; j < 4; j++) {
			if (float(j) < lane_count) {
				float div_x = -playable_width * 0.5 + lane_width * float(j);
				if (two_way_road && lane_count >= 3.5 && j == 2) {
					float m_l = smoothstep(0.115, 0.055, abs(x_meters - (div_x - 0.16)));
					float m_r = smoothstep(0.115, 0.055, abs(x_meters - (div_x + 0.16)));
					solid_median_mask = max(solid_median_mask, max(m_l, m_r));
				} else {
					divider_mask = max(divider_mask, smoothstep(0.110, 0.055, abs(x_meters - div_x)));
				}
			}
		}
		divider_mask = max(divider_mask * dash_mask, solid_median_mask);

		// Forward lane arrows every 48m (bidirectional on two-way roads); Japanese kanji road text only when uk_road_style is false.
		float arrow_mask = 0.0;
		float kanji_mask = 0.0;
		float arrow_y = mod(y_meters + 12.0, 48.0) - 24.0;
		float kanji_y = mod(y_meters + 12.0, 96.0) - 48.0;
		for (int lane_i = 0; lane_i < 4; lane_i++) {
			if (float(lane_i) < lane_count) {
				float lc = -playable_width * 0.5 + lane_width * (float(lane_i) + 0.5);
				float dir_sign = (two_way_road && float(lane_i) < lane_count * 0.5) ? -1.0 : 1.0;
				arrow_mask = max(arrow_mask, paint_forward_arrow(vec2(x_meters - lc, arrow_y * dir_sign)));
				if (!uk_road_style) {
					kanji_mask = max(kanji_mask, paint_lane_kanji(vec2(x_meters - lc, kanji_y), lane_i));
				}
			}
		}

		// High-contrast dry road paint with subtle aggregate wear.
		float paint_wear = smoothstep(0.02, 0.22, grain * 0.45 + macro_patch * 0.55 + 0.14);
		float white_markings = clamp(max(divider_mask, max(arrow_mask, kanji_mask)), 0.0, 1.0);
		float paint_mask = clamp(max(is_shoulder, white_markings) * paint_wear, 0.0, 1.0);
		paint_mask *= (1.0 - crack_mask * 0.45);
		vec3 paint_rgb = mix(lane_paint_color.rgb, shoulder_paint_color.rgb, is_shoulder);
		road_rgb = mix(road_rgb, paint_rgb * (1.0 - rut_mask * 0.08), paint_mask * 0.96);
		rough = mix(rough, 0.80, paint_mask * 0.55);
		paint_spec_boost = paint_mask * 0.28;
	}

	float stone_sparkle = smoothstep(0.58, 0.88, grain) * (0.35 + 0.65 * rut_mask) * detail_nrm_atten;
	vec2 detail_nrm_xy = vec2(0.0);
	if (use_detail_textures) {
		vec3 tex_n = texture(aggregate_normal_tex, metric_uv * 0.42).xyz * 2.0 - 1.0;
		detail_nrm_xy = tex_n.xy * 0.46 * detail_nrm_atten;
	}
	vec3 ts_norm = normalize(vec3(
		-grain_dx * 7.5 * micro_grain_strength - crack_dx * 1.4 * detail_nrm_atten + detail_nrm_xy.x,
		-grain_dy * 7.5 * micro_grain_strength - crack_dy * 1.4 * detail_nrm_atten + seam_slope_y * 0.65 + detail_nrm_xy.y,
		1.0
	));

	ALBEDO = road_rgb;
	METALLIC = 0.0;
	ROUGHNESS = clamp(rough, 0.80, 0.92);
	SPECULAR = clamp(0.32 + stone_sparkle * 0.18 + paint_spec_boost, 0.28, 0.68);

	NORMAL_MAP = ts_norm * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.62;

	CLEARCOAT = 0.0;
	CLEARCOAT_ROUGHNESS = 0.0;
}
