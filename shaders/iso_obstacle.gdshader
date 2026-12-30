shader_type canvas_item;

// Directional normal lighting for isometric 2.5D walls & bunkers (GL Compatibility).
// Ensures only faces turned toward a headlight/flash are illuminated while backlit
// faces stay naturally dark in shadow.
uniform vec3 face_normal = vec3(0.0, 0.0, 1.0);
uniform float top_grazing = 0.28;

void light() {
	vec3 n = normalize(face_normal);
	// LIGHT_DIRECTION points from the pixel toward the PointLight2D in screen space.
	vec3 ldir = normalize(vec3(LIGHT_DIRECTION.xy, top_grazing));
	float ndotl = max(dot(n, ldir), 0.0);
	LIGHT = vec4(LIGHT_COLOR.rgb * COLOR.rgb * LIGHT_ENERGY * ndotl, LIGHT_COLOR.a);
}
