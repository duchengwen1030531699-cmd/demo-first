shader_type canvas_item;
// Pixel-art 2D wind sway + entity-reactive bend shader for Godot 4 (GL Compatibility).
// Adapted from CC0 GodotShaders.com 2D wind sway shader
// (https://godotshaders.com/shader/2d-wind-sway/) and MIT dynamic-2d-grass
// tank/character bending concept (https://github.com/mlaass/dynamic-2d-grass).

uniform float sway_strength : hint_range(0.0, 6.0) = 1.1;
uniform float sway_speed : hint_range(0.0, 6.0) = 1.6;
uniform float phase_offset = 0.0;
uniform float bend_amount = 0.0;

void vertex() {
	// UV.y == 0 at top of sprite, UV.y == 1 at pinned ground base.
	float flex = clamp(1.0 - UV.y, 0.0, 1.0);
	flex = flex * flex;
	float wind = sin(TIME * sway_speed + phase_offset) * sway_strength;
	VERTEX.x += round((wind + bend_amount) * flex);
}
