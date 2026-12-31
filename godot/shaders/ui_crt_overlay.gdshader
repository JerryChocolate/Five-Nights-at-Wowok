shader_type canvas_item;

uniform float scanline_strength : hint_range(0.0, 0.5) = 0.11;
uniform float noise_strength : hint_range(0.0, 0.5) = 0.085;
uniform float glitch_strength : hint_range(0.0, 0.5) = 0.10;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.42;

float h(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	float scan = step(0.5, fract(UV.y * 270.0)) * scanline_strength;
	float noise = h(UV * vec2(640.0, 360.0) + vec2(TIME * 41.0, TIME * 19.0)) * noise_strength;
	float glitch = step(0.994, h(vec2(floor(UV.y * 32.0), floor(TIME * 6.0)))) * glitch_strength;
	float vig = smoothstep(0.38, 0.98, distance(UV, vec2(0.5))) * vignette_strength;
	COLOR = vec4(vec3(noise + glitch), clamp(scan + noise + glitch + vig, 0.0, 0.62));
}
