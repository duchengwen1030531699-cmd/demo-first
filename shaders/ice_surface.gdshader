shader_type canvas_item;
// Pixel-art 2D ice sheet shader for Godot 4 (GL Compatibility).
// Adapted from open-source GodotShaders.com 2D pixel ice / frost sheen patterns
// (https://godotshaders.com/shader/frost-and-freeze-for-2d-sprites/).

uniform vec2 ice_center = vec2(256.0, 190.0);
uniform vec2 ice_radii = vec2(44.0, 26.0);
uniform vec4 ice_light : source_color = vec4(0.76, 0.92, 0.96, 0.55);
uniform vec4 ice_deep : source_color = vec4(0.42, 0.65, 0.76, 0.35);
uniform vec4 frost_rim : source_color = vec4(0.92, 0.98, 1.0, 0.78);
uniform float shine_speed = 0.65;
uniform float facet_size = 5.0;

varying vec2 world_pos;

void vertex() {
	world_pos = VERTEX;
}

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.12);
	return fract(p.x * p.y);
}

void fragment() {
	vec2 px = floor(world_pos);
	vec2 rel = (px - ice_center) / max(ice_radii, vec2(1.0));
	float radial = clamp(length(rel), 0.0, 1.0);

	// Pixel-snapped angular crystal facets (calm contrast for clean readability).
	vec2 cell = floor(px / facet_size);
	float facet = hash21(cell);
	vec4 col = mix(ice_deep, ice_light, facet * 0.48 + 0.32);

	// Diagonal sliding reflection sheen across the frozen surface.
	float sweep = mod(TIME * shine_speed, 3.6) - 1.2;
	float diag = (rel.x * 0.65 + rel.y * 0.85) - sweep;
	float sheen = smoothstep(0.22, 0.0, abs(diag)) * 0.42;
	col.rgb += vec3(sheen * 0.85, sheen * 0.95, sheen);
	col.a = clamp(col.a + sheen * 0.3, 0.0, 0.78);

	// Crisp frosted rim along shoreline.
	if (radial > 0.88) {
		float speck = step(0.32, hash21(px));
		col = mix(col, frost_rim, 0.55 * speck + 0.25);
	}

	// Subtle 1px glinting ice crystals (softly blended instead of harsh 2x2 white dots).
	float spark = hash21(px + floor(TIME * 2.0) * 0.19);
	if (spark > 0.995 && radial < 0.88) {
		col = mix(col, vec4(0.90, 0.97, 1.0, clamp(col.a + 0.16, 0.0, 0.85)), 0.55);
	}

	COLOR = col;
}
