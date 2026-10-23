shader_type spatial;
render_mode cull_back, blend_premul_alpha;

uniform vec4 tint : source_color = vec4(0.65, 0.85, 0.88, 1.0);
uniform float index_of_refraction : hint_range(1.0, 2.0) = 1.5;
uniform float thickness : hint_range(0.0, 0.3) = 0.08;
uniform float roughness : hint_range(0.0, 1.0) = 0.06;

void fragment() {
	// The enclosure mesh already has inward-facing normals.
	float incidence = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float f0 = pow((index_of_refraction - 1.0) / (index_of_refraction + 1.0), 2.0);
	// Approximate both glass interfaces without another transparent surface.
	float reflectance = 2.0 * f0 / (1.0 + f0);
	float fresnel = reflectance + (1.0 - reflectance) * pow(1.0 - incidence, 5.0);
	float absorption = 1.0 - exp(-thickness / max(incidence, 0.15));
	float opacity = clamp(fresnel + absorption * 0.25, 0.0, 1.0);
	ALBEDO = tint.rgb * absorption * 0.25;
	METALLIC = 0.0;
	SPECULAR = clamp(reflectance / 0.08, 0.0, 1.0);
	ROUGHNESS = roughness;
	// Preserve specular reflection instead of fading it with the transparent tint.
	PREMUL_ALPHA_FACTOR = opacity;
	ALPHA = opacity;
}
