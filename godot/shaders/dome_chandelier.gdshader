shader_type spatial;
render_mode cull_back, specular_schlick_ggx;

// Diffuser Lampu Kubah Sidang Paripurna (Arsitektural Frosted Glass + Bingkai Kuningan):
// menggantikan silinder emissive polos yang silau/clipping dengan kisi-kisi konsentris,
// gradasi cahaya tungsten lembut dari pusat ke tepi, dan pantulan kuningan hangat.

uniform vec3 warm_core_color : source_color = vec3(1.0, 0.87, 0.64);
uniform vec3 warm_edge_color : source_color = vec3(0.86, 0.62, 0.34);
uniform vec3 frame_color : source_color = vec3(0.18, 0.14, 0.08);
uniform float emission_strength : hint_range(0.0, 3.0) = 1.12;
uniform float energy_scale : hint_range(0.0, 2.0) = 1.0;
uniform float radial_spokes : hint_range(4.0, 24.0) = 12.0;

varying vec3 v_local_pos;
varying vec3 v_local_nrm;

void vertex() {
	v_local_pos = VERTEX;
	v_local_nrm = NORMAL;
}

void fragment() {
	// CylinderMesh kubah memiliki radius ~2.6m (bawah) - 3.2m (atas)
	vec2 xz = v_local_pos.xz;
	float r = length(xz) / 2.65;
	float r_clamped = clamp(r, 0.0, 1.0);
	float ang = atan(xz.y, xz.x);

	// Hanya permukaan bawah yang memancarkan diffuser; dinding samping jadi bingkai kuningan redup
	float is_bottom = smoothstep(-0.2, -0.75, v_local_nrm.y);

	// Kisi-kisi arsitektural konsentris (3 cincin) + jari-jari simetris
	float ring1 = 1.0 - smoothstep(0.018, 0.036, abs(r_clamped - 0.32));
	float ring2 = 1.0 - smoothstep(0.018, 0.036, abs(r_clamped - 0.64));
	float outer_bezel = smoothstep(0.90, 0.96, r_clamped);
	float spoke_wave = abs(sin(ang * radial_spokes * 0.5));
	float spokes = (1.0 - smoothstep(0.022, 0.048, spoke_wave)) * smoothstep(0.14, 0.24, r_clamped);
	float frame_mask = clamp(max(max(ring1, ring2), max(outer_bezel, spokes)), 0.0, 1.0);

	// Variasi kaca buram halus agar tidak datar seperti warna solid
	float frost = 0.94 + 0.06 * sin(xz.x * 9.0) * cos(xz.y * 9.0);

	// Falloff radial lembut: inti hangat tidak clipping, tepi melunak menuju bingkai
	float radial_falloff = mix(1.0, 0.32, pow(r_clamped, 1.45));
	// Sudut pandang (Fresnel lembut) agar tampak seperti kaca diffuser asli
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float view_soft = mix(0.68, 1.0, pow(ndv, 0.6));

	vec3 glass_col = mix(warm_core_color, warm_edge_color, pow(r_clamped, 1.1)) * frost;
	float glass_emit = (1.0 - frame_mask) * is_bottom * radial_falloff * view_soft * emission_strength * energy_scale;
	// Sisi luar kubah mendapat cahaya rim sangat tipis
	float side_emit = (1.0 - is_bottom) * 0.16 * emission_strength * energy_scale;

	ALBEDO = mix(glass_col * 0.65, frame_color, max(frame_mask, 1.0 - is_bottom));
	METALLIC = mix(0.05, 0.82, max(frame_mask, 1.0 - is_bottom));
	ROUGHNESS = mix(0.32, 0.38, max(frame_mask, 1.0 - is_bottom));
	EMISSION = glass_col * glass_emit + warm_edge_color * side_emit;
}
