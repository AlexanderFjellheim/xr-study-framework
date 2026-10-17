shader_type spatial;
render_mode cull_disabled;
uniform float pulse : hint_range(0.0, 1.0) = 0.0;
void vertex() {
	float lower = UV.y;
	VERTEX.xz *= 1.0 + pulse * lower * 0.18 * sin(TIME * 22.0 + UV.y * 5.0);
	VERTEX.y -= pulse * lower * 0.08;
}
void fragment() {
	vec2 weave = vec2(UV.x * 16.0 + UV.y * 8.0, UV.x * 16.0 - UV.y * 8.0);
	vec2 strand = abs(fract(weave) - 0.5);
	if (min(strand.x, strand.y) > 0.07) { discard; }
	ALBEDO = vec3(0.92, 0.95, 1.0);
	ROUGHNESS = 0.9;
}
