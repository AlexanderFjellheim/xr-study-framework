shader_type spatial;
void fragment() {
	float equator = abs(UV.y - 0.5);
	float seam = min(abs(sin(UV.x * 12.56637)), equator * 12.0);
	ALBEDO = mix(vec3(0.045), vec3(0.9, 0.26, 0.035), smoothstep(0.035, 0.065, seam));
	ROUGHNESS = 0.85;
}
