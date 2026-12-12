shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;

// Kaca Gedung Tua 1998 (Baked PBR Seamless 2048x2048 + Proyeksi World-Space):
// - Terlihat nyata sebagai lembaran kaca tua berdebu & bernoda, tetapi tetap jernih tembus pandang.
// - Custom light() menjaga kilau specular tetap realistis (anti-silau putih/glare blob)
//   sementara debu & noda kaca menyala lembut saat terkena senter atau lampu ruangan.
// - 0 EMISSION + cast_shadow=0 agar senter tembus 100% menerangi ruang sebelah.

uniform sampler2D tex_dust : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_rough : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_opacity : hint_default_white, filter_linear_mipmap, repeat_enable;

uniform vec4 tint_color : source_color = vec4(0.78, 0.90, 0.90, 1.0);
uniform float tile_scale : hint_range(0.5, 6.0) = 2.0;
uniform float grime_opacity : hint_range(0.0, 2.0) = 0.78;
uniform float fresnel_boost : hint_range(0.0, 1.0) = 0.36;
uniform float normal_strength : hint_range(0.0, 1.5) = 0.55;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 wuv;
	if (abs(v_world_nrm.x) > 0.5) {
		wuv = vec2(v_world_pos.z, v_world_pos.y) / tile_scale;
	} else if (abs(v_world_nrm.z) > 0.5) {
		wuv = vec2(v_world_pos.x, v_world_pos.y) / tile_scale;
	} else {
		wuv = v_world_pos.xz / tile_scale;
	}

	vec3 dust_c = texture(tex_dust, wuv).rgb * tint_color.rgb;
	float r_tex = texture(tex_rough, wuv).r;
	float op_tex = texture(tex_opacity, wuv).r;

	float ndv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float fresnel = 0.05 + 0.95 * pow(1.0 - ndv, 3.6);

	ALBEDO = dust_c * 1.35;
	ROUGHNESS = clamp(r_tex * 0.72, 0.04, 0.48);
	METALLIC = 0.0;
	SPECULAR = 0.42;
	NORMAL_MAP = texture(tex_normal, wuv).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	// Jelas terbaca sebagai kaca (alpha 0.08..0.44) namun tetap jernih tembus pandang ke ruang sebelah
	ALPHA = clamp(op_tex * grime_opacity + fresnel * fresnel_boost, 0.08, 0.44);
	EMISSION = vec3(0.0);
}

void light() {
	float ndl = max(dot(NORMAL, LIGHT), 0.0);
	// Debu, noda sidik jari, & garis kondensasi terbaca jelas saat terkena cahaya senter/ruangan
	DIFFUSE_LIGHT += ALBEDO * LIGHT_COLOR / PI * ndl * ATTENUATION * 0.85;

	// Kilau specular kaca realistis & terkendali (clamped agar tidak jadi bola putih yang membutakan)
	vec3 h = normalize(VIEW + LIGHT);
	float ndh = max(dot(NORMAL, h), 0.0);
	float ndv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float spec_fres = mix(0.10, 0.85, pow(1.0 - ndv, 3.0));
	float a = max(ROUGHNESS * ROUGHNESS, 0.025);
	float a2 = a * a;
	float denom = ndh * ndh * (a2 - 1.0) + 1.0;
	float d_term = min(a2 / max(PI * denom * denom, 0.0001), 2.2);
	vec3 spec = LIGHT_COLOR * d_term * spec_fres * ndl * ATTENUATION * 0.28 * SPECULAR_AMOUNT;
	SPECULAR_LIGHT += spec;
}
