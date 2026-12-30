shader_type canvas_item;

#include "ply_running_gear.gdshaderinc"

varying vec4 draw_color;

void vertex() {
	draw_color = COLOR;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	if (draw_color.a > 0.12) {
		tex.rgb = animate_running_gear(tex.rgb, UV);
	}
	COLOR = tex * draw_color;
}
