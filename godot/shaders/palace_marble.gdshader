shader_type spatial;
render_mode specular_schlick_ggx, ambient_light_disabled;

// Marmer Checkered Istana Nusantara 1998 (40cm x 40cm, 4x4 Seamless Baked PBR):
// - 0 EMISSION & ambient_light_disabled: benar-benar gelap total / tidak terlihat jika tidak terpapar cahaya nyata.
// - Memakai peta PBR hasil bake Blender (Albedo, Normal OpenGL, Roughness, AO) pada skala 40 cm per ubin.
// - Breakup debu skala dunia (~8-14 m) memecah pengulangan pola di seluruh gedung 70m x 60m.
// - Cut-off atenuasi tegas di light() agar ekor cahaya ruang sebelah tidak bocor di lantai.

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_rough : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_ao : hint_default_white, filter_linear_mipmap, repeat_enable;

uniform vec4 base_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 vein_tint : source_color = vec4(0.56, 0.52, 0.45, 1.0);
uniform vec3 env_sheen_color : source_color = vec3(0.0);
uniform float tile_size : hint_range(0.1, 4.0) = 0.4;
uniform float gloss_roughness : hint_range(0.15, 0.85) = 0.36;
uniform float env_reflect_strength : hint_range(0.0, 1.5) = 0.0;
uniform float dust_amount : hint_range(0.0, 1.0) = 0.22;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;

varying vec3 v_world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Patch tekstur berisi 4x4 ubin checkered seamless -> 1 patch = 4 * tile_size (1.6m untuk ubin 40cm)
	vec2 patch_uv = v_world_pos.xz / (tile_size * 4.0);

	// Breakup debu & kusam skala besar (ruangan/koridor) agar pola tidak terasa repetitif di lantai 70m x 60m
	float macro_n1 = vnoise(v_world_pos.xz * 0.14);
	float macro_n2 = vnoise(v_world_pos.xz * 0.37 + macro_n1 * 1.4);
	float macro_dust = smoothstep(0.38, 0.84, macro_n1 * 0.65 + macro_n2 * 0.35) * dust_amount;

	vec3 tex_c = texture(tex_albedo, patch_uv).rgb * base_tint.rgb;
	float ao_val = texture(tex_ao, patch_uv).r;
	// Terapkan sedikit debu makro & AO halus pada celah nat/retak
	vec3 col = mix(tex_c, vec3(0.18, 0.17, 0.155), macro_dust * 0.45);
	ALBEDO = col * mix(0.68, 1.0, ao_val);

	// Normal map OpenGL dari Blender (bevel ubin, nat cekung, lippage, retak rambut)
	NORMAL_MAP = texture(tex_normal, patch_uv).rgb;
	NORMAL_MAP_DEPTH = normal_strength;

	// Roughness PBR + modulasi debu makro dan parameter gloss_roughness
	float r_tex = texture(tex_rough, patch_uv).r;
	float r_bias = (gloss_roughness - 0.36) * 0.65;
	ROUGHNESS = clamp(r_tex + r_bias + macro_dust * 0.24, 0.18, 0.96);
	METALLIC = 0.0;
	AO = ao_val;
	AO_LIGHT_AFFECT = 0.35;
	SPECULAR = mix(0.48, 0.24, macro_dust);
	EMISSION = vec3(0.0);
	// 0 EMISSION + ambient_light_disabled: lantai benar-benar hitam/tidak terlihat saat tidak terkena cahaya nyata.
}

void light() {
	// Potong ekor atenuasi lampu yang sangat tipis agar sisa jangkauan lampu tak membekas di ruang sebelah
	float clean_atten = ATTENUATION * smoothstep(0.05, 0.18, ATTENUATION);
	float ndl = max(dot(NORMAL, LIGHT), 0.0);
	DIFFUSE_LIGHT += ALBEDO * LIGHT_COLOR / PI * ndl * clean_atten;

	// Schlick-GGX semi-matte lembut: hanya memantulkan senter / lampu nyata tanpa silau palsu
	vec3 h = normalize(VIEW + LIGHT);
	float ndh = max(dot(NORMAL, h), 0.0);
	float a = max(ROUGHNESS * ROUGHNESS, 0.04);
	float a2 = a * a;
	float denom = (ndh * ndh * (a2 - 1.0) + 1.0);
	float d_term = min(a2 / max(PI * denom * denom, 0.0001), 2.8);
	float fres = 0.04 + 0.96 * pow(1.0 - max(dot(h, VIEW), 0.0), 4.5);
	vec3 spec = LIGHT_COLOR * d_term * fres * ndl * clean_atten * 0.28 * SPECULAR_AMOUNT;
	SPECULAR_LIGHT += spec;
}
