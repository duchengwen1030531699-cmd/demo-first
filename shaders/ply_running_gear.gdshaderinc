// Each mask texel is attached to a voxel in the body atlas. The visible
// wheel detail rotates in its own side plane; the belt phase follows its loop.
uniform bool running_gear = false;
uniform sampler2D running_mask : filter_nearest, repeat_disable;
uniform sampler2D hub_texture : source_color, filter_nearest, repeat_disable;
uniform vec4 wheel_turns = vec4(0.0);
uniform vec2 belt_links = vec2(0.0);
uniform float headlight_glow = 0.0;
uniform vec3 ambient_tint = vec3(1.0);

vec3 animate_running_gear(vec3 base, vec2 uv) {
	if (!running_gear) {
		return base;
	}
	vec4 mask = texture(running_mask, uv);
	if (mask.a == 0.0) {
		return base;
	}
	int part = int(round(mask.b * 255.0));
	if (part == 7) {
		if (headlight_glow <= 0.01) {
			return base;
		}
		vec3 lamp_target = vec3(1.0, 0.96, 0.80) / max(ambient_tint, vec3(0.18));
		return mix(base, lamp_target, clamp(headlight_glow, 0.0, 1.0));
	}
	if (part >= 5) {
		float arc = dot(round(mask.rg * 255.0), vec2(256.0, 1.0)) / 65535.0;
		float link = fract(arc * 44.0 + belt_links[part - 5]);
		float edge = step(0.76, link);
		float lip = step(0.59, link) * (1.0 - edge);
		vec3 shoe = base * mix(1.06, 0.42, edge) + lip * vec3(0.085, 0.073, 0.066);
		return mix(base, shoe, mask.a);
	}
	if (part < 1) {
		return base;
	}
	float turn = mask.r - wheel_turns[part - 1];
	float angle = turn * TAU;
	vec2 hub_uv = vec2(0.5) + vec2(cos(angle), -sin(angle)) * mask.g * 0.47;
	vec3 hub = texture(hub_texture, hub_uv).rgb;
	// Let the inset lugs roll but keep the outer shoulder and its lighting fixed.
	float tread = step(0.72, fract(turn * 19.0));
	float lug_band = smoothstep(0.86, 0.91, mask.g) * (1.0 - smoothstep(0.95, 0.99, mask.g));
	vec3 rubber = base * (1.0 - 0.27 * tread * lug_band);
	vec3 spun = mix(hub, rubber, smoothstep(0.81, 0.91, mask.g));
	return mix(base, spun, mask.a);
}
