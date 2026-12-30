shader_type canvas_item;
// Organic pixel-perfect canopy rustle shader for Godot 4 (GL Compatibility).
// Combines continuous macro sway, out-of-phase traveling leaf waves, and
// 2x2-texel micro-leaf flutter triggered by passing gusts — snapped strictly
// to integer texels so pixel art stays razor-sharp without cardboard stiffness.

uniform float wind_gust : hint_range(0.0, 2.0) = 0.0;
uniform float wind_breeze : hint_range(0.0, 1.5) = 0.25;
uniform float sway_x = 0.0;
uniform float phase_offset = 0.0;
uniform float rustle_amp : hint_range(0.0, 3.0) = 1.0;
uniform float wave_speed : hint_range(0.5, 6.0) = 2.4;
uniform float pin_bottom : hint_range(0.0, 1.0) = 0.85;

void fragment() {
	vec2 texel = TEXTURE_PIXEL_SIZE;
	vec2 px = floor(UV / texel);
	float flex = clamp((pin_bottom - UV.y) / max(pin_bottom, 0.01), 0.0, 1.0);

	// 1. Macro flexible sway driven by spring-mass wind displacement.
	float macro_x = sway_x * (0.35 + 0.65 * flex);

	// 2. Out-of-phase traveling leaf-band wave across the canopy.
	float wave_arg = TIME * wave_speed + px.y * 0.24 - px.x * 0.11 + phase_offset;
	float ripple_x = sin(wave_arg) * (0.45 + wind_breeze * 0.75 + wind_gust * 0.85) * rustle_amp * (0.4 + 0.6 * flex);
	float ripple_y = cos(wave_arg * 0.75 + px.x * 0.18) * (0.28 + wind_gust * 0.42) * rustle_amp * flex;

	// 3. Per-leaf-cluster micro-flutter (2x2 pixel cells twitch independently in gusts).
	vec2 cell = floor(px / 2.0);
	float h = fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
	float flutter = sin(TIME * (wave_speed * 2.1) + h * 6.2831 + phase_offset)
		* smoothstep(0.12, 0.9, wind_gust + wind_breeze * 0.5) * 0.75 * rustle_amp;

	vec2 px_off = round(vec2(macro_x + ripple_x + flutter, ripple_y));
	vec2 sample_uv = (px - px_off + 0.5) * texel;
	if (sample_uv.x < 0.0 || sample_uv.x > 1.0 || sample_uv.y < 0.0 || sample_uv.y > 1.0) {
		COLOR = vec4(0.0);
	} else {
		COLOR = texture(TEXTURE, sample_uv);
	}
}
