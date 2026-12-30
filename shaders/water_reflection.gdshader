shader_type canvas_item;
#include "ply_running_gear.gdshaderinc"
// Pixel-art 2D water reflection distortion shader for Godot 4 (GL Compatibility).
// Adapted from open-source GodotShaders.com 2D water reflection wobble patterns
// (https://godotshaders.com/shader/water-2d-distortion-4-x/).

uniform vec4 tint_color : source_color = vec4(0.30, 0.56, 0.62, 1.0);
uniform float opacity : hint_range(0.0, 1.0) = 0.44;
uniform float wave_speed = 3.2;
uniform float wave_amplitude = 1.1;
uniform float wave_frequency = 0.48;

void vertex() {
	// Quantized horizontal wave wobble per vertex in screen pixel space.
	float wave = sin(VERTEX.y * wave_frequency + TIME * wave_speed) * wave_amplitude;
	VERTEX.x += round(wave);
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	tex.rgb = animate_running_gear(tex.rgb, UV);
	// Combine reflected sprite color with water tint and scanline shimmer.
	float shimmer = 0.82 + 0.18 * step(0.0, sin(FRAGCOORD.y * 0.9 + TIME * wave_speed * 1.4));
	vec3 rgb = mix(tex.rgb, tint_color.rgb, 0.48) * shimmer;
	COLOR = vec4(rgb, tex.a * opacity);
}
