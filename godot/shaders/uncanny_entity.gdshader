shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, unshaded;

// Billboard 2D Uncanny Monster Shader (Night 6)
// Mode 1 (`use_custom_tex = true`): Full-body sprite kustom dari Inspector (transparent atau background hitam).
// Mode 2 (`use_custom_tex = false`): Komposit full-body uncanny dari `portrait_tex` (wajah bertanduk + senyum + kemeja kotak gelap + bara cerutu menyala).

uniform bool use_custom_tex = false;
uniform bool key_black_bg = true;
uniform sampler2D custom_tex : source_color, filter_linear_mipmap;
uniform sampler2D portrait_tex : source_color, filter_linear_mipmap;
uniform vec4 aura_color : source_color = vec4(0.90, 0.08, 0.06, 1.0);
uniform float agitation : hint_range(0.0, 1.0) = 0.25;
uniform float fade_alpha : hint_range(0.0, 1.0) = 1.0;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

float sd_box(vec2 p, vec2 b) {
	vec2 d = abs(p) - b;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

float sd_ellipse(vec2 p, vec2 r) {
	return (length(p / r) - 1.0) * min(r.x, r.y);
}

void vertex() {
	// Y-axis cylindrical billboard so the entity always faces the camera upright
	vec3 cam_right = vec3(VIEW_MATRIX[0][0], VIEW_MATRIX[1][0], VIEW_MATRIX[2][0]);
	vec3 world_up = vec3(0.0, 1.0, 0.0);
	vec3 forward = normalize(cross(cam_right, world_up));
	vec3 right = normalize(cross(world_up, forward));
	mat4 bb_model = mat4(
		vec4(right, 0.0),
		vec4(world_up, 0.0),
		vec4(forward, 0.0),
		MODEL_MATRIX[3]
	);
	MODELVIEW_MATRIX = VIEW_MATRIX * bb_model;
}

void fragment() {
	float t = mod(TIME, 120.0);
	vec2 uv = UV;

	// Horizontal VHS glitch tear & uncanny tremor
	float band = floor(uv.y * 48.0);
	float glitch_gate = step(0.93 - agitation * 0.18, hash11(band + floor(t * 14.0) * 7.1));
	float jitter = (hash11(band + floor(t * 28.0)) - 0.5) * (0.010 + agitation * 0.040) * glitch_gate;
	jitter += sin(uv.y * 28.0 + t * 5.0) * (0.0018 + agitation * 0.0045);
	vec2 guv = vec2(clamp(uv.x + jitter, 0.0, 1.0), uv.y);

	float alpha = 0.0;
	vec3 col = vec3(0.02, 0.005, 0.005);

	if (use_custom_tex) {
		vec4 tex = texture(custom_tex, guv);
		float luma = dot(tex.rgb, vec3(0.299, 0.587, 0.114));
		float max_c = max(tex.r, max(tex.g, tex.b));
		if (key_black_bg) {
			float bg_mask = smoothstep(0.032, 0.095, max_c);
			float border_x = smoothstep(0.0, 0.05, guv.x) * smoothstep(1.0, 0.95, guv.x);
			float border_y = smoothstep(0.0, 0.03, guv.y) * smoothstep(1.0, 0.94, guv.y);
			alpha = tex.a * bg_mask * border_x * border_y;
		} else {
			alpha = tex.a;
		}
		vec3 moody = tex.rgb * mix(0.88, 1.12, agitation);
		col = mix(moody, moody + aura_color.rgb * (0.18 + agitation * 0.28), smoothstep(0.10, 0.55, luma));
	} else {
		// Full-body uncanny composite using portrait_tex (horned smiling face + blood streaks + cigar hand)
		// p.x in [-0.575, +0.575], p.y in [0.0 (feet), 1.0 (top)]
		vec2 p = vec2((guv.x - 0.5) * 1.15, 1.0 - guv.y);

		// 1. Silhouette SDF: horned head + broad collared plaid shirt torso + raised cigar hand + dark trousers
		float d_head = sd_ellipse(p - vec2(0.0, 0.815), vec2(0.138, 0.128));
		// Curved single horn protruding upper-left of forehead (matching reference image!)
		vec2 hp = p - vec2(-0.115, 0.905);
		float h_ang = 0.62;
		vec2 hpr = vec2(hp.x * cos(h_ang) - hp.y * sin(h_ang), hp.x * sin(h_ang) + hp.y * cos(h_ang));
		float d_horn = sd_ellipse(hpr, vec2(0.032, 0.068));

		float d_neck = sd_box(p - vec2(0.0, 0.695), vec2(0.055, 0.038));
		vec2 tp = p - vec2(0.0, 0.515);
		float torso_w = mix(0.175, 0.275, smoothstep(-0.18, 0.16, tp.y));
		float d_torso = sd_box(tp, vec2(torso_w, 0.185)) - 0.035;

		// Raised hand + cigar on viewer's right (matching reference pose)
		float d_hand = sd_ellipse(p - vec2(0.245, 0.635), vec2(0.072, 0.095));
		vec2 lp = p - vec2(0.0, 0.185);
		float leg_w = mix(0.120, 0.170, smoothstep(-0.20, 0.18, lp.y));
		float d_legs = sd_box(lp, vec2(leg_w, 0.205)) - 0.020;

		float d_body = min(min(d_head, d_horn), min(d_neck, min(d_torso, min(d_hand, d_legs))));
		float body_mask = 1.0 - smoothstep(-0.008, 0.022, d_body);
		float rim = smoothstep(0.060, 0.0, abs(d_body)) * (0.42 + agitation * 0.58);
		float foot_fade = smoothstep(0.01, 0.15, p.y);
		alpha = clamp((body_mask + rim * 0.36) * foot_fade, 0.0, 1.0);

		// 2. Dark vintage plaid shirt + shadowy trousers base
		float plaid_x = smoothstep(0.45, 0.55, abs(sin(p.x * 46.0)));
		float plaid_y = smoothstep(0.45, 0.55, abs(sin(p.y * 38.0)));
		float shirt_region = smoothstep(0.32, 0.38, p.y) * (1.0 - smoothstep(0.68, 0.74, p.y));
		vec3 shirt_col = mix(vec3(0.07, 0.018, 0.015), vec3(0.20, 0.055, 0.042), clamp(plaid_x * 0.55 + plaid_y * 0.45, 0.0, 1.0));
		vec3 pants_col = vec3(0.025, 0.008, 0.008);
		col = mix(pants_col, shirt_col, shirt_region);

		// 3. Map the uploaded horned smiling portrait onto the head, upper collar & raised cigar hand
		// Reference portrait: face+horn centered around u=[0.10..0.62], v=[0.02..0.82]; cigar hand around u=[0.66..0.92], v=[0.42..0.96]
		vec2 face_uv = vec2((p.x + 0.195) / 0.44, (0.975 - p.y) / 0.34);
		float face_blend = (1.0 - smoothstep(-0.025, 0.028, min(d_head, d_horn))) *
			step(0.0, face_uv.x) * step(face_uv.x, 1.0) * step(0.0, face_uv.y) * step(face_uv.y, 1.0);
		vec3 face_sample = texture(portrait_tex, clamp(face_uv, vec2(0.002), vec2(0.998))).rgb;
		// Boost sinister crimson contrast slightly so the grin & horn read clearly in thick fog
		face_sample = pow(max(face_sample, vec3(0.0)), vec3(1.08)) * mix(1.02, 1.24, agitation);
		col = mix(col, face_sample, face_blend);

		// Map raised cigar hand from reference image
		vec2 hand_uv = vec2(0.66 + (p.x - 0.165) / 0.20 * 0.28, 0.42 + (0.745 - p.y) / 0.22 * 0.54);
		float hand_blend = (1.0 - smoothstep(-0.020, 0.024, d_hand)) *
			step(0.64, hand_uv.x) * step(hand_uv.x, 0.96) * step(0.40, hand_uv.y) * step(hand_uv.y, 0.98);
		vec3 hand_sample = texture(portrait_tex, clamp(hand_uv, vec2(0.002), vec2(0.998))).rgb;
		col = mix(col, hand_sample * 1.05, hand_blend);

		// 4. Pulsing glowing orange-red cigar ember at the cigar tip!
		float ember_pulse = 0.72 + 0.28 * sin(t * 4.4) + agitation * 0.35;
		float ember_d = length(p - vec2(0.282, 0.692));
		float ember_core = 1.0 - smoothstep(0.004, 0.016, ember_d);
		float ember_glow = 1.0 - smoothstep(0.008, 0.068, ember_d);
		col += vec3(1.6, 0.52, 0.12) * ember_core * ember_pulse;
		col += vec3(0.95, 0.18, 0.04) * ember_glow * 0.45 * ember_pulse;
		alpha = max(alpha, ember_glow * 0.55);

		// Crimson uncanny rim light around silhouette
		col += aura_color.rgb * rim * (0.68 + 0.28 * sin(t * 5.8));
	}

	// Analog scanlines over entity
	float scan = 0.88 + 0.12 * sin(uv.y * 240.0 + t * 8.0);
	col *= scan;

	ALBEDO = col;
	ALPHA = clamp(alpha * fade_alpha, 0.0, 1.0);
	if (ALPHA < 0.04) {
		discard;
	}
}
