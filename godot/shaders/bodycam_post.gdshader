shader_type canvas_item;

// Heavy Found-Footage Camcorder 1998 (Gaya Kane Pixels / Sony Hi8 CCD-TRV)
// Dirancang sangat ringan (6 hardware textureLod, 0 loop) sekaligus ampuh menyamarkan aset low-poly/burik:
// 1. Optical Soft-Focus + Hi8 Luma Ringing: melunakkan tepi poligon tajam tanpa efek piksel kotak-kotak.
// 2. True Analog Chroma Subsampling (YIQ/YUV): warna (chroma) meluber lembut horizontal seperti pita Hi8 asli,
//    sementara luminans (Y) tetap cukup terbaca untuk navigasi lorong gelap.
// 3. Crushed Dark Shadows (Toe Curve) + Warm Halation: bayangan gelap pekat menyembunyikan geometri jauh/burik
//    dan membuat sorotan senter serta lampu plafon terasa dramatis.
// 4. Low-Light CCD Auto-Gain Noise: grain sensor kamera 1998 (luma + bintik chroma halus di area gelap).
// 5. Gangguan pita magnetik organik (head-switching, micro-flutter, tracking tear) yang mengganas saat dikejar.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float zoom_amount : hint_range(0.0, 1.0) = 0.0;
uniform float focus_blur : hint_range(0.0, 1.0) = 0.0;
uniform float base_distortion : hint_range(0.0, 0.35) = 0.135;
uniform float base_aberration : hint_range(0.0, 0.02) = 0.0056;
uniform float vignette_strength : hint_range(0.0, 1.2) = 0.58;
uniform float scanline_strength : hint_range(0.0, 0.35) = 0.072;
uniform float vhs_bleed : hint_range(0.0, 0.02) = 0.0042;

uniform float analog_softness : hint_range(0.0, 2.0) = 0.72;
uniform float chroma_smear : hint_range(0.0, 2.0) = 1.15;
uniform float shadow_crush : hint_range(0.0, 1.0) = 0.52;
uniform float lowlight_gain : hint_range(0.0, 1.5) = 0.88;
uniform float halation_strength : hint_range(0.0, 1.0) = 0.36;

const vec3 LUMA_W = vec3(0.299, 0.587, 0.114);

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

vec2 barrel_uv(vec2 uv, float k) {
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	return 0.5 + c * (1.0 + k * r2) * (1.0 - k * 0.245);
}

void fragment() {
	float t = mod(TIME, 180.0);
	float pulse = sin(TIME * 7.2) * 0.5 + 0.5;

	// Saat zoom optik masuk (telephoto), distorsi barrel lensa wide sedikit merata
	float zoom_flat = mix(1.0, 0.52, zoom_amount);
	float dyn_k = base_distortion * zoom_flat + intensity * (0.065 + 0.025 * pulse);
	float dyn_ca = base_aberration * mix(1.0, 1.38, zoom_amount) + intensity * (0.0072 + 0.0028 * pulse);

	vec2 centered = SCREEN_UV - 0.5;
	vec2 aspect_c = centered * vec2(1.18, 1.0);
	float r = length(aspect_c);
	float r2 = dot(centered, centered);

	vec2 uv_g = barrel_uv(SCREEN_UV, dyn_k);

	// 1. VHS Head-Switching Noise di bibir paling bawah frame (khas rekaman kaset Hi8/VHS 1998)
	float head_switch = smoothstep(0.952 - intensity * 0.028, 0.996, uv_g.y);
	float hs_shift = head_switch * (0.0065 + intensity * 0.014) * sin(t * 47.0 + uv_g.y * 95.0);

	// 2. Gangguan Pita Tracking, Micro-Flutter & Glitch Horizontal
	float row_id = floor(uv_g.y * 280.0);
	float line_rng = hash11(row_id + floor(t * 24.0) * 19.7) - 0.5;
	float scroll_y = fract(uv_g.y + t * (0.13 + intensity * 0.24));
	float track_band = smoothstep(0.065, 0.0, abs(scroll_y - 0.5)) * smoothstep(0.05, 0.42, intensity);
	float tear_gate = step(0.994 - intensity * 0.072, hash11(floor(t * 15.0) * 7.3 + floor(uv_g.y * 16.0))) * smoothstep(0.03, 0.32, intensity);

	// Micro-flutter analog halus bahkan saat AMAN (menyamarkan garis tepi poligon lurus!)
	float calm_wave = sin(uv_g.y * 42.0 + t * 5.2) * 0.00028;
	float h_jitter = calm_wave + line_rng * (0.00048 + track_band * (0.010 + intensity * 0.016) + tear_gate * (0.011 + intensity * 0.020)) + hs_shift;
	uv_g.x += h_jitter;

	// 3. Optical Soft-Focus + Analog Chroma Subsampling (6 hardware textureLod taps, 0 loop)
	float edge_mask = smoothstep(0.12, 0.80, r);
	float base_lod = analog_softness * (0.62 + edge_mask * 0.78) + focus_blur * 2.25 + zoom_amount * edge_mask * 0.55 + intensity * track_band * 1.35;
	float chroma_lod = 1.35 + analog_softness * 0.65 + edge_mask * 0.95 + focus_blur * 1.85;

	vec2 ca_vec = centered * dyn_ca * (0.24 + r2 * 4.2) + vec2(vhs_bleed * chroma_smear * (0.55 + edge_mask * 0.95 + intensity * 1.7), 0.0);
	vec2 uv_c = clamp(uv_g, vec2(0.001), vec2(0.999));
	vec2 uv_r = clamp(uv_g + ca_vec, vec2(0.001), vec2(0.999));
	vec2 uv_b = clamp(uv_g - ca_vec, vec2(0.001), vec2(0.999));
	vec2 uv_ring = clamp(uv_g - vec2(SCREEN_PIXEL_SIZE.x * 2.6, 0.0), vec2(0.001), vec2(0.999));
	vec2 uv_smear = clamp(uv_g + vec2(vhs_bleed * chroma_smear * 1.65, 0.0), vec2(0.001), vec2(0.999));

	vec3 sharp_center = textureLod(screen_tex, uv_c, base_lod).rgb;
	vec3 ring_tap = textureLod(screen_tex, uv_ring, base_lod + 0.35).rgb;
	float chr_r = textureLod(screen_tex, uv_r, chroma_lod).r;
	float chr_b = textureLod(screen_tex, uv_b, chroma_lod).b;
	vec3 smear_tap = textureLod(screen_tex, uv_smear, chroma_lod + 0.85).rgb;
	vec3 glow_tap = textureLod(screen_tex, uv_c, 2.65).rgb;

	// Pisahkan Luma (Y) dan Chroma agar gambar tetap terbaca meski warna meluber ala pita Hi8 4:2:0
	float y_base = dot(sharp_center, LUMA_W);
	float y_ring = dot(ring_tap, LUMA_W);
	// Subtle VHS horizontal edge ringing (ciri khas sinyal video komposit 1998)
	float y_final = clamp(y_base + (y_base - y_ring) * (0.16 * (1.0 - focus_blur * 0.7)), 0.0, 1.0);

	vec3 ca_rgb = vec3(chr_r, sharp_center.g, chr_b);
	vec3 smeared_rgb = mix(ca_rgb, smear_tap, clamp(0.42 * chroma_smear, 0.0, 0.72));
	float smeared_y = dot(smeared_rgb, LUMA_W);
	vec3 analog_chroma = smeared_rgb - vec3(smeared_y);

	// Gabungkan Luma yang jelas dengan Chroma analog yang lembut & sedikit meluber
	vec3 col = max(vec3(y_final) + analog_chroma * mix(0.86, 1.05, edge_mask), vec3(0.0));

	// 4. Analog Halation / Phosphor Bloom hangat di sumber lampu & sorotan senter
	float glow_luma = dot(glow_tap, LUMA_W);
	float halation_mask = smoothstep(0.36, 0.92, glow_luma);
	col += glow_tap * vec3(1.12, 0.86, 0.62) * halation_mask * (halation_strength + zoom_amount * 0.10);

	// 5. Heavy Found-Footage Color Grading + Crushed Dark Shadows (menyembunyikan aset gelap/jauh)
	// Dark-toe crush: area gelap jatuh lebih cepat ke hitam pekat, sementara midtone senter tetap punchy
	vec3 crushed = max(col - vec3(0.022 * shadow_crush), vec3(0.0)) / max(1.0 - 0.022 * shadow_crush, 0.5);
	vec3 s_curve = crushed * crushed * (3.0 - 2.0 * crushed);
	col = mix(crushed, s_curve, 0.34 + shadow_crush * 0.22);

	float post_luma = dot(col, LUMA_W);
	// Sedikit desaturasi + color cast camcorder 1998 (bayangan kehijauan-dingin, highlight kekuningan-hangat)
	col = mix(col, vec3(post_luma), 0.14);
	col *= mix(vec3(0.92, 0.99, 0.96), vec3(1.06, 0.99, 0.88), smoothstep(0.06, 0.62, post_luma));

	// 6. Bintik putih dropout kaset (tipis sesekali di head-switch, intens saat dikejar)
	float dropout = step(0.91 - intensity * 0.11, hash12(vec2(floor(FRAGCOORD.x * 0.25), row_id + floor(t * 60.0)))) * (track_band + head_switch * (0.22 + 0.45 * intensity));
	col += vec3(0.30, 0.29, 0.25) * dropout * (0.40 + intensity * 0.85);

	// 7. Scanline 480i + faint rolling hum bar (sangat tipis agar terasa rekaman listrik 50/60Hz)
	float scan = sin(uv_c.y * 420.0 * 3.14159265) * 0.5 + 0.5;
	float hum_bar = sin(uv_c.y * 6.283185 + t * 1.45) * 0.5 + 0.5;
	col *= 1.0 - scanline_strength * (0.35 + 0.65 * scan) * smoothstep(0.015, 0.32, post_luma);
	col *= 1.0 - 0.028 * hum_bar;

	// 8. Denyut stres merah gelap sinematik di tepi lensa saat dikejar Wowok
	float vig = smoothstep(0.26 - zoom_amount * 0.05, 0.84, r);
	col = mix(col, col * vec3(1.15, 0.20, 0.16), intensity * vig * 0.62);

	// 9. Vignette optik lensa camcorder + sudut bingkai tabung gelap
	float bezel = 1.0 - smoothstep(0.76, 0.89, length(pow(abs(centered * 2.0), vec2(3.6))));
	float eff_vig = vignette_strength + zoom_amount * 0.12 + intensity * 0.22;
	float lens_dark = 1.0 - vig * eff_vig;
	col *= clamp(lens_dark * bezel, 0.0, 1.0);

	// 10. Low-Light CCD Auto-Gain Sensor Noise (luma + chroma speckle lebih terasa di gelap, bersih di sorotan senter)
	vec2 grain_seed = floor(FRAGCOORD.xy * 0.75) + vec2(t * 73.1, t * 41.7);
	float g_luma = hash12(grain_seed) - 0.5;
	float g_chr = hash12(grain_seed + vec2(17.3, 29.1)) - 0.5;
	float dark_boost = mix(1.55, 0.38, smoothstep(0.02, 0.42, post_luma));
	float grain_amp = (0.044 * lowlight_gain * dark_boost + intensity * 0.036);
	col += vec3(g_luma) * grain_amp;
	col += vec3(g_chr, -g_chr * 0.5, -g_chr) * (grain_amp * 0.42 * dark_boost);

	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}
