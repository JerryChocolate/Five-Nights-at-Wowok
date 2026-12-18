shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, ambient_light_disabled;

// Berkas cahaya volumetrik super ringan dengan soft depth-fade, Fresnel lembut,
// dan debu melayang halus — tidak pernah memotong dinding/podium secara keras.

uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
uniform vec4 shaft_color : source_color = vec4(1.0, 0.86, 0.64, 0.042);
uniform float energy_scale : hint_range(0.0, 2.0) = 1.0;
uniform float fade_power : hint_range(0.5, 4.0) = 1.9;
uniform float rim_softness : hint_range(0.5, 6.0) = 3.2;
uniform float depth_fade_dist : hint_range(0.1, 4.0) = 1.65;
uniform float dust_amount : hint_range(0.0, 1.0) = 0.45;
uniform float drift_speed : hint_range(0.0, 1.0) = 0.12;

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
	v_height01 = clamp(1.0 - UV.y, 0.0, 1.0);
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cam_dist = distance(v_world_pos, CAMERA_POSITION_WORLD);
}

void fragment() {
	// Soft depth-fade terhadap geometri belakang agar tidak muncul garis potong segitiga keras
	float scene_depth_raw = texture(depth_tex, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, scene_depth_raw, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= max(view_pos.w, 1e-5);
	float linear_scene_depth = -view_pos.z;
	float linear_frag_depth = -VERTEX.z;
	float depth_fade = clamp((linear_scene_depth - linear_frag_depth) / max(depth_fade_dist, 0.05), 0.0, 1.0);
	depth_fade = smoothstep(0.0, 1.0, depth_fade);

	// Fresnel super lembut (melarutkan tepi kerucut ke udara)
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(smoothstep(0.08, 0.95, ndv), rim_softness);

	// Fade halus di ujung atas & bawah kerucut
	float vert = pow(v_height01, fade_power) * smoothstep(0.0, 0.26, 1.0 - v_height01) * smoothstep(0.0, 0.20, v_height01);
	float near_fade = smoothstep(1.2, 3.8, v_cam_dist);
	float far_fade = 1.0 - smoothstep(26.0, 38.0, v_cam_dist);

	// Kabut debu melayang perlahan + bintik debu mikro di dalam sorot lampu
	vec3 drift = vec3(TIME * drift_speed * 0.45, -TIME * drift_speed, TIME * drift_speed * 0.30);
	float wisp = vnoise3(v_world_pos * 1.15 + drift);
	float motes = pow(vnoise3(v_world_pos * 4.8 - drift * 1.6), 5.0);
	float dust_mod = mix(1.0, 0.72 + wisp * 0.50 + motes * 1.25, dust_amount);

	float intensity = shaft_color.a * energy_scale * edge * vert * near_fade * far_fade * depth_fade * dust_mod;
	ALBEDO = shaft_color.rgb * intensity;
}
