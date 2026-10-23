shader_type spatial;

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D roughness_texture : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic;
// Linear data: red stores lines, green stores painted areas.
uniform sampler2D markings_texture : repeat_disable, filter_linear_mipmap_anisotropic;
uniform vec2 texture_tiling = vec2(2.0, 2.0);
uniform vec4 paint_color : source_color = vec4(0.06, 0.23, 0.30, 1.0);
uniform vec4 line_color : source_color = vec4(0.93, 0.88, 0.70, 1.0);
uniform float paint_opacity : hint_range(0.0, 1.0) = 0.75;

varying vec2 markings_uv;

void vertex() {
	// The editable mask covers the enclosure's 10 x 12 metre footprint.
	markings_uv = VERTEX.xz / vec2(10.0, 12.0) + vec2(0.5);
}

void fragment() {
	vec2 tiled_uv = UV * texture_tiling;
	vec2 markings = texture(markings_texture, markings_uv).rg;
	vec3 asphalt = texture(albedo_texture, tiled_uv).rgb;
	vec3 painted = mix(asphalt, paint_color.rgb, paint_opacity * markings.g);
	ALBEDO = mix(painted, line_color.rgb, markings.r);
	NORMAL_MAP = texture(normal_texture, tiled_uv).rgb;
	ROUGHNESS = texture(roughness_texture, tiled_uv).r;
}
