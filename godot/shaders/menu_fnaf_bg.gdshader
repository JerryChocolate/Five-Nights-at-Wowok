shader_type canvas_item;

// Background Menu Utama Bergaya FNAF / Midnight Shift:
// - Menampilkan Wowok (`TEXTURE`) dalam grading horor monokrom kontras tinggi + vignette gelap.
// - Saat `flicker_mix > 0.0` (dipicu acak seperti FNAF), melakukan glitch horizontal + static burst
//   dan berganti ke foto close-up Jokowi (`alt_tex`) dengan grading gelap yang menyatu.
// - Dilengkapi analog TV noise, scanline halus, dan tracking tear organik (ringan, 0 loop).

uniform sampler2D alt_tex : source_color, filter_linear_mipmap;
uniform float flicker_mix : hint_range(0.0, 1.0) = 0.0;
uniform float glitch_burst : hint_range(0.0, 1.0) = 0.0;
uniform float noise_strength : hint_range(0.0, 0.5) = 0.14;
uniform float scanline_strength : hint_range(0.0, 0.5) = 0.16;
uniform float vignette_strength : hint_range(0.0, 1.5) = 0.78;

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

void fragment() {
	float t = mod(TIME, 180.0);
	vec2 uv = UV;

	// Napas kamera super halus agar background terasa hidup (bukan gambar statis mati)
	float breathe = 1.0 + sin(t * 0.45) * 0.012;
	vec2 c_uv = (uv - 0.5) / breathe + 0.5;

	// Horizontal glitch tearing saat flicker FNAF aktif + micro-tear sesekali
	float band_id = floor(c_uv.y * 42.0);
	float band_rng = hash11(band_id + floor(t * 28.0) * 17.3) - 0.5;
	float micro_tear = step(0.985, hash11(floor(c_uv.y * 22.0) + floor(t * 11.0) * 9.1)) * 0.012;
	float active_tear = (glitch_burst * 0.055 + micro_tear) * band_rng;

	vec2 uv_main = clamp(c_uv + vec2(active_tear, 0.0), vec2(0.002), vec2(0.998));

	// Sedikit zoom & geser ke kanan untuk foto Jokowi agar wajah sejajar dramatis di kanan-tengah
	vec2 uv_alt = (c_uv - vec2(0.56, 0.50)) * vec2(0.88, 0.88) + vec2(0.50, 0.50);
	uv_alt += vec2(active_tear * 1.4, (hash11(floor(t * 45.0)) - 0.5) * 0.012 * glitch_burst);
	uv_alt = clamp(uv_alt, vec2(0.002), vec2(0.998));

	// Aberasi kromatik tipis saat glitch burst
	float ca = 0.0018 + glitch_burst * 0.010;
	vec3 wowok_col = vec3(
		texture(TEXTURE, clamp(uv_main + vec2(ca, 0.0), vec2(0.002), vec2(0.998))).r,
		texture(TEXTURE, uv_main).g,
		texture(TEXTURE, clamp(uv_main - vec2(ca, 0.0), vec2(0.002), vec2(0.998))).b
	);
	vec3 jokowi_col = vec3(
		texture(alt_tex, clamp(uv_alt + vec2(ca * 1.3, 0.0), vec2(0.002), vec2(0.998))).r,
		texture(alt_tex, uv_alt).g,
		texture(alt_tex, clamp(uv_alt - vec2(ca * 1.3, 0.0), vec2(0.002), vec2(0.998))).b
	);

	// Samakan grading warna Jokowi ke horor monokrom-dingin gelap seperti foto Wowok
	float j_luma = dot(jokowi_col, vec3(0.299, 0.587, 0.114));
	jokowi_col = mix(jokowi_col, vec3(j_luma), 0.78);
	jokowi_col = pow(clamp(jokowi_col, 0.0, 1.0), vec3(1.45)) * vec3(0.90, 0.92, 0.95);

	float w_luma = dot(wowok_col, vec3(0.299, 0.587, 0.114));
	wowok_col = mix(wowok_col, vec3(w_luma), 0.72) * vec3(0.88, 0.90, 0.93);

	vec3 col = mix(wowok_col, jokowi_col, flicker_mix);

	// Kegelapan ekstra di sisi kiri agar tombol menu teks selalu kontras > 4.5:1
	float left_shade = mix(0.24, 1.0, smoothstep(0.08, 0.52, uv.x));
	col *= left_shade;

	// Analog TV Static Noise + Grain (menguat saat transisi flicker FNAF)
	float static_n = hash12(floor(FRAGCOORD.xy * 0.65) + vec2(t * 89.3, t * 53.7));
	float fine_n = hash12(FRAGCOORD.xy + vec2(t * 47.1, t * 71.9)) - 0.5;
	float burst_snow = glitch_burst * 0.34;
	col = mix(col, vec3(static_n), clamp(noise_strength * 0.48 + burst_snow, 0.0, 0.65));
	col += vec3(fine_n) * (noise_strength * 0.65 + glitch_burst * 0.12);

	// Scanline CRT 360p + rolling horizontal hum bar halus
	float scan = sin(uv.y * 360.0 * 3.14159265) * 0.5 + 0.5;
	float roll_bar = smoothstep(0.08, 0.0, abs(fract(uv.y + t * 0.09) - 0.5));
	col *= 1.0 - scanline_strength * (0.35 + 0.65 * scan);
	col += vec3(0.045) * roll_bar * (0.6 + glitch_burst * 1.4);

	// Vignette sinematik pekat di sekeliling layar
	vec2 vc = (uv - 0.5) * vec2(1.12, 1.05);
	float vig = smoothstep(0.28, 0.88, length(vc));
	col *= clamp(1.0 - vig * vignette_strength, 0.0, 1.0);

	// Kedipan redup lampu CRT halus
	float lamp_flicker = 1.0 - 0.04 * sin(t * 17.0) * sin(t * 7.3) - glitch_burst * 0.18;
	col *= clamp(lamp_flicker, 0.55, 1.05);

	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}
