shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Shader Prop & Aset 3D Ringan (Found-Footage 1998 Grime, Dust & Matte Breakup)
// Menghilangkan kesan "plastik/polos" pada model .glb low-poly dengan biaya GPU minimal:
// 1. Mempertahankan tekstur albedo, warna, vertex color, & emisi asli setiap material .glb.
// 2. Kotoran (grime) & debu atas (upward dust) prosedural berbasis ruang dunia (0 tekstur tambahan).
// 3. Analytic Contact AO dekat lantai (y < 0.45m) agar furnitur menapak realistis bahkan di preset LOW.
// 4. Micro-roughness breakup agar pantulan senter terlihat matte/usang, bukan plastik mengilap.

uniform sampler2D tex_albedo : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_emission : source_color, hint_default_black, filter_linear_mipmap, repeat_enable;

uniform vec4 albedo_color : source_color = vec4(1.0);
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy : hint_range(0.0, 16.0) = 0.0;
uniform float use_emission_tex : hint_range(0.0, 1.0) = 0.0;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.72;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.0;
uniform float use_vertex_color : hint_range(0.0, 1.0) = 0.0;

uniform vec3 grime_color : source_color = vec3(0.08, 0.075, 0.065);
uniform vec3 dust_color : source_color = vec3(0.32, 0.30, 0.27);
uniform float grime_strength : hint_range(0.0, 1.0) = 0.44;
uniform float dust_strength : hint_range(0.0, 1.0) = 0.28;
uniform float grime_scale : hint_range(0.2, 8.0) = 2.1;
uniform float floor_ao_strength : hint_range(0.0, 1.0) = 0.52;
uniform float under_ao_strength : hint_range(0.0, 1.0) = 1.0;
uniform float desaturate_amount : hint_range(0.0, 0.6) = 0.16;
uniform float min_roughness : hint_range(0.05, 1.0) = 0.46;
uniform float max_metallic : hint_range(0.0, 1.0) = 1.0;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);
	float nxy0 = mix(nx00, nx10, u.y);
	float nxy1 = mix(nx01, nx11, u.y);
	return mix(nxy0, nxy1, u.z);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 base_tex = texture(tex_albedo, UV).rgb;
	vec3 base_col = base_tex * albedo_color.rgb;
	base_col *= mix(vec3(1.0), COLOR.rgb, use_vertex_color);

	// 2-octave 3D world-space noise ringan (bebas seam UV pada model low-poly!)
	vec3 wp = v_world_pos * grime_scale;
	float n_broad = vnoise3(wp);
	float n_fine = vnoise3(wp * 2.75 + vec3(4.2, 1.7, 8.9));
	float grunge = n_broad * 0.65 + n_fine * 0.35;

	// Sedikit desaturasi agar warna aset kartunis/cerah menyatu dengan suasana horor 1998
	float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
	vec3 col = mix(base_col, vec3(luma), desaturate_amount);

	// Kotoran & bercak usang prosedural
	float dirt_mask = smoothstep(0.32, 0.78, grunge) * grime_strength;
	col = mix(col, col * 0.45 + grime_color * 0.55, dirt_mask);

	// Debu tipis menumpuk di permukaan menghadap atas (meja, rak, bahu, kotak)
	float up_mask = smoothstep(0.38, 0.88, v_world_nrm.y);
	float dust_mask = up_mask * smoothstep(0.35, 0.82, n_broad * 0.7 + n_fine * 0.3) * dust_strength;
	col = mix(col, dust_color, dust_mask);

	// Analytic Contact AO dekat lantai (y = 0..0.48m) untuk menambatkan prop di ruang gelap
	float floor_ao = mix(1.0, smoothstep(0.0, 0.48, max(v_world_pos.y, 0.0)), floor_ao_strength);
	// Sedikit menggelapkan permukaan menghadap bawah (bawah meja/kursi)
	float under_ao = mix(1.0, 0.62, smoothstep(-0.15, -0.75, v_world_nrm.y) * under_ao_strength);
	float total_ao = floor_ao * under_ao;

	ALBEDO = col * total_ao;
	AO = total_ao;
	AO_LIGHT_AFFECT = 0.7;

	// Micro-roughness breakup: matikan kilau plastik rata pada .glb murah
	float matte_base = max(roughness_val, min_roughness);
	ROUGHNESS = clamp(matte_base + (grunge - 0.5) * 0.28 + dust_mask * 0.25 + dirt_mask * 0.14, min(min_roughness, 0.36), 0.97);
	METALLIC = min(metallic_val, max_metallic) * (1.0 - dirt_mask * 0.65 - dust_mask * 0.75);
	SPECULAR = mix(0.46, 0.20, clamp(dirt_mask + dust_mask, 0.0, 1.0));

	if (emission_energy > 0.001) {
		vec3 em_tex = texture(tex_emission, UV).rgb;
		EMISSION = mix(emission_color, em_tex * emission_color, use_emission_tex) * emission_energy;
	}
}
