shader_type spatial;
render_mode cull_disabled, shadows_disabled, specular_disabled, blend_mix, depth_draw_never;

uniform sampler2D net_mask : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec4 rope_color : source_color = vec4(0.55, 0.58, 0.54, 1.0);
uniform float cells_per_metre : hint_range(1.0, 10.0) = 5.0;
uniform vec4 impacts[4]; // Position in mesh space; w is seconds since impact.
uniform float strengths[4];

void vertex() {
	float displacement = 0.0;
	for (int i = 0; i < 4; i++) {
		float age = impacts[i].w;
		if (age >= 1.4 || strengths[i] <= 0.0) {
			continue;
		}
		float distance_to_hit = distance(VERTEX, impacts[i].xyz);
		float arrival = age - distance_to_hit / 3.5;
		if (arrival > 0.0) {
			displacement += strengths[i] * sin(arrival * 22.0)
				* max(1.0 - arrival / 0.6, 0.0) * (1.0 - age / 1.4);
		}
	}
	// Blender vertex colours pin the panel edges to the frame.
	VERTEX += NORMAL * displacement * COLOR.r;
}

void fragment() {
	vec2 uv = UV * cells_per_metre;
	ALBEDO = rope_color.rgb;
	ROUGHNESS = 1.0;
	// Preserve filtered strand coverage, including values below one MSAA sample.
	ALPHA = texture(net_mask, uv).r;
}
