shader_type spatial;
render_mode cull_disabled;

uniform vec4 tint : source_color = vec4(0.42, 0.72, 0.82, 0.065);
uniform float edge_opacity : hint_range(0.0, 1.0) = 0.24;

void fragment() {
	float grazing = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 4.0);
	ALBEDO = tint.rgb;
	ROUGHNESS = 0.16;
	SPECULAR = 0.65;
	ALPHA = mix(tint.a, edge_opacity, grazing);
}
