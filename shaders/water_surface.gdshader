shader_type canvas_item;
// Pixel-art inland water shader for Godot 4 (GL Compatibility).
// Supports calm static rainwater puddles (`caustic_strength = 0`, `foam_strength = 0`)
// as well as gentle freshwater ponds & mossy marshes (muted colors, slow dappling).

uniform vec2 water_center = vec2(40.0, 38.0);
uniform vec2 water_radii = vec2(20.0, 11.5);
uniform vec2 viewport_origin = vec2(192.0, 130.0);
uniform float squash = 0.5;
uniform vec4 organic_phases = vec4(1.0, 2.0, 3.0, 4.0);
uniform float organic_amp = 0.0;

uniform vec4 shallow_color : source_color = vec4(0.22, 0.34, 0.36, 0.42);
uniform vec4 mid_color : source_color = vec4(0.17, 0.29, 0.33, 0.62);
uniform vec4 deep_color : source_color = vec4(0.12, 0.22, 0.27, 0.76);
uniform vec4 caustic_color : source_color = vec4(0.45, 0.62, 0.62, 1.0);
uniform vec4 glint_color : source_color = vec4(0.76, 0.86, 0.86, 1.0);
uniform vec4 edge_color : source_color = vec4(0.32, 0.44, 0.44, 0.68);
uniform float wave_speed = 0.0;
uniform float caustic_strength = 0.0;
uniform float foam_strength = 0.0;
uniform float glint_strength = 0.08;

varying vec2 screen_pt;

void vertex() {
	screen_pt = VERTEX;
}

vec2 hash22(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float voronoi(vec2 st, float t) {
	vec2 i = floor(st);
	vec2 f = fract(st);
	float m_dist = 1.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 neighbor = vec2(float(x), float(y));
			vec2 pt = hash22(i + neighbor);
			pt = 0.5 + 0.35 * sin(t + 6.2831 * pt);
			float d = length(neighbor + pt - f);
			m_dist = min(m_dist, d);
		}
	}
	return m_dist;
}

float organic_scale(float theta) {
	if (organic_amp <= 0.0) {
		return 1.0;
	}
	return 1.0 + organic_amp * (
		0.16 * sin(2.0 * theta + organic_phases.x)
		+ 0.11 * cos(3.0 * theta + organic_phases.y)
		+ 0.07 * sin(5.0 * theta + organic_phases.z)
		+ 0.04 * cos(7.0 * theta + organic_phases.w)
	);
}

void fragment() {
	vec2 px = floor(screen_pt);
	vec2 off = px - viewport_origin;
	vec2 wp = vec2(off.y / max(squash, 0.01) * 0.5 + off.x * 0.5,
	               off.y / max(squash, 0.01) * 0.5 - off.x * 0.5);
	vec2 local = wp - water_center;
	vec2 n = local / max(water_radii, vec2(1.0));
	float r = length(n);
	float theta = atan(n.y, n.x);
	float r_eff = clamp(r / max(organic_scale(theta), 0.35), 0.0, 1.0);

	// Calm stepped depth palette (lets baked mud/pebbles show through near edge).
	vec4 col = deep_color;
	if (r_eff > 0.72) {
		col = shallow_color;
	} else if (r_eff > 0.34) {
		col = mid_color;
	}

	// Subtle static sky sheen band across still puddles / calm lakes.
	float sky_band = smoothstep(0.35, 0.95, 1.0 - abs(n.x * 0.65 + n.y * 0.75 + 0.25));
	col.rgb = mix(col.rgb, glint_color.rgb, sky_band * 0.10);

	// Very subtle dappling only for larger ponds/marshes; puddles remain completely still.
	if (caustic_strength > 0.001) {
		float t = TIME * wave_speed;
		float c1 = voronoi(px * 0.075 + vec2(t * 0.12, -t * 0.08), t);
		float crest = step(0.66, c1);
		if (crest > 0.5 && r_eff < 0.88) {
			col.rgb = mix(col.rgb, caustic_color.rgb, caustic_strength);
		}
	}

	// Thin crisp damp shoreline rim instead of ocean surf foam.
	if (r_eff > 0.91) {
		float tint_mix = mix(0.28, 0.52, foam_strength);
		col = mix(col, edge_color, tint_mix);
	}

	// Sparse delicate reflection glint pixels (none on muddy static puddles when glint_strength <= 0).
	if (glint_strength > 0.001 && r_eff < 0.85) {
		float spark = hash21(floor(px * 0.5) + floor(TIME * 0.8) * 0.17);
		if (spark > 1.0 - glint_strength * 0.03) {
			col.rgb = mix(col.rgb, glint_color.rgb, 0.55);
		}
	}

	COLOR = col;
}
