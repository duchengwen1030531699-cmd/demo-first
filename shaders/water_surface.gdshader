shader_type canvas_item;
// Pixel-art top-down/isometric water surface shader for Godot 4 (GL Compatibility).
// Adapted from open-source GodotShaders.com 4.x pixel water & shoreline foam patterns
// (https://godotshaders.com/shader/water-2d-distortion-4-x/).

uniform vec2 water_center = vec2(202.0, 169.0);
uniform vec2 water_radii = vec2(28.0, 16.0);
uniform vec4 shallow_color : source_color = vec4(0.24, 0.44, 0.49, 0.80);
uniform vec4 deep_color : source_color = vec4(0.11, 0.23, 0.29, 0.90);
uniform vec4 glint_color : source_color = vec4(0.71, 0.85, 0.82, 0.95);
uniform vec4 foam_color : source_color = vec4(0.62, 0.76, 0.74, 0.85);
uniform float wave_speed = 1.35;

varying vec2 world_pos;

void vertex() {
	world_pos = VERTEX;
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	// Snap coordinates to the 1px game grid for crisp pixel art.
	vec2 px = floor(world_pos);
	vec2 rel = (px - water_center) / max(water_radii, vec2(1.0));
	float radial = clamp(length(rel), 0.0, 1.0);

	// Dual scrolling isometric wave bands.
	float w1 = sin(px.x * 0.26 + px.y * 0.14 + TIME * wave_speed);
	float w2 = sin(px.x * -0.19 + px.y * 0.34 - TIME * wave_speed * 0.75);
	float wave = (w1 + w2) * 0.5;

	// Stepped shallow-to-deep palette matching Switchyard art direction.
	float depth_step = smoothstep(0.15, 0.85, radial);
	vec4 col = mix(deep_color, shallow_color, depth_step);
	if (wave > 0.35) {
		col.rgb = mix(col.rgb, glint_color.rgb, 0.20);
	} else if (wave < -0.45) {
		col.rgb *= 0.86;
	}

	// Subtle shoreline foam band pulsing gently along the inner bank.
	float shore_pulse = 0.86 + sin(TIME * 2.0 + px.x * 0.4 + px.y * 0.2) * 0.05;
	if (radial > shore_pulse) {
		float speck = step(0.35, hash21(px + floor(TIME * 2.0)));
		col = mix(col, foam_color, 0.45 * speck + 0.35);
	}

	// Occasional crisp 1px specular water sparkles.
	vec2 cell = floor(px * 0.5);
	float sparkle_seed = hash21(cell + floor(TIME * 3.0) * 0.13);
	if (sparkle_seed > 0.992 && radial < 0.88) {
		col = glint_color;
	}

	COLOR = col;
}
