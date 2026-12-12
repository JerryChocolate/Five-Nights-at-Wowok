shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, ambient_light_disabled;

// Pengganti VolumetricFog super ringan (< 0.08 ms): berkas cahaya lembut (God-rays / Light Cone)
// dengan partikel debu melayang halus, turbulensi udara, pudar Fresnel + jarak, dan sinkronisasi
// real-time `energy_scale` mengikuti kedip / padamnya lampu plafon di atasnya.

uniform vec4 shaft_color : source_color = vec4(0.85, 0.92, 1.0, 0.085);
uniform float energy_scale : hint_range(0.0, 2.0) = 1.0;
uniform float fade_power : hint_range(0.5, 4.0) = 1.8;
uniform float rim_softness : hint_range(0.5, 5.0) = 2.2;
uniform float dust_amount : hint_range(0.0, 1.0) = 0.42;
uniform float drift_speed : hint_range(0.0, 1.0) = 0.14;

varying float v_height01;
varying float v_cam_dist;
varying vec3 v_world_pos;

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
	return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
}

void vertex() {
	// CylinderMesh standar Godot memiliki tinggi berpusat di Y=0: atas = +0.5*h, bawah = -0.5*h -> UV.y
	v_height01 = clamp(1.0 - UV.y, 0.0, 1.0);
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cam_dist = distance(v_world_pos, CAMERA_POSITION_WORLD);
}

void fragment() {
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), rim_softness);
	float vert = pow(v_height01, fade_power) * smoothstep(0.0, 0.14, 1.0 - v_height01);
	float near_fade = smoothstep(1.1, 3.4, v_cam_dist);
	float far_fade = 1.0 - smoothstep(26.0, 38.0, v_cam_dist);

	// Kabut debu melayang perlahan + bintik debu mikro di dalam sorot lampu
	vec3 drift = vec3(TIME * drift_speed * 0.45, -TIME * drift_speed, TIME * drift_speed * 0.30);
	float wisp = vnoise3(v_world_pos * 1.15 + drift);
	float motes = pow(vnoise3(v_world_pos * 4.8 - drift * 1.6), 5.0);
	float dust_mod = mix(1.0, 0.72 + wisp * 0.52 + motes * 1.35, dust_amount);

	float intensity = shaft_color.a * energy_scale * edge * vert * near_fade * far_fade * dust_mod;
	ALBEDO = shaft_color.rgb * intensity;
}
