shader_type spatial;

uniform vec4 wood_color : source_color = vec4(0.54, 0.30, 0.13, 1.0);
uniform vec4 paint_color : source_color = vec4(0.06, 0.23, 0.30, 1.0);
uniform vec4 line_color : source_color = vec4(0.93, 0.88, 0.70, 1.0);
uniform float line_width = 0.045;

float box_distance(vec2 p, vec2 half_size) {
	vec2 q = abs(p) - half_size;
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0);
}

void fragment() {
	vec2 p = (UV - 0.5) * vec2(10.0, 12.0);
	float end = abs(p.y);
	float boundary = abs(box_distance(p, vec2(3.65, 4.65)));
	float key = box_distance(vec2(p.x, end - 3.4), vec2(1.35, 1.25));
	float centre_circle = abs(length(p) - 1.0);
	float free_throw = abs(length(vec2(p.x, end - 2.15)) - 1.35);
	float arc = abs(length(vec2(p.x, end - 3.0)) - 3.0);
	float lines = min(boundary, min(abs(p.y), centre_circle));
	if (end < 4.65) lines = min(lines, abs(key));
	if (end < 2.15) lines = min(lines, free_throw);
	if (end < 3.0) lines = min(lines, arc);
	float antialias = max(fwidth(lines), 0.005);
	float ink = 1.0 - smoothstep(line_width * 0.5, line_width * 0.5 + antialias, lines);
	float plank = mod(floor((p.x + 5.0) / 0.25), 2.0);
	vec3 base = wood_color.rgb * mix(0.94, 1.04, plank);
	if (key < 0.0 || abs(p.x) > 3.7 || end > 4.7) base = paint_color.rgb;
	ALBEDO = mix(base, line_color.rgb, ink);
	ROUGHNESS = 0.68;
}
